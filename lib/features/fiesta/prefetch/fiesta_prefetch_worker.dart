// DIF-81 (Gabriel pt702u, 2026-12-09): el telefono analiza en segundo plano
// el puntaje bailable de TODA la carpeta Musica para que Fiesta ya lo
// encuentre hecho al abrir un tema (sin "analizando..."): solo con el
// cargador puesto, sin calor, sin musica sonando (no compite con la mezcla)
// y de a UNA cancion con pausa entre una y otra. Reanudable: lo ya analizado
// vive en la misma cache del espejo que usa Fiesta (FiestaFeatureCache, por
// ruta + mtime + version del modelo) y lo que no se pudo decodificar se
// anota por ruta + tamano + mtime para no reintentarlo hasta que cambie.
// Cada vuelta vuelve a listar la carpeta: las canciones nuevas entran solas.
// Solo LEE la biblioteca; escribe solo en el espejo (folder_cache). Nunca
// borra, mueve ni edita canciones: "no pasa" = no entra a la cola de Fiesta.
import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter/foundation.dart' show debugPrint, visibleForTesting;

import '../../../core/audio_path.dart';
import '../../../core/fiesta_dance_store.dart';
import '../../../core/library_guard.dart';

/// Audio que se analiza (las mismas extensiones que la biblioteca entrega).
const Set<String> kFiestaPrefetchExts = <String>{
  '.mp3',
  '.m4a',
  '.flac',
  '.wav',
  '.ogg',
  '.aac',
};

/// Carpetas propias de la app o del laboratorio dentro de Musica: no son
/// biblioteca de Fiesta.
const Set<String> kFiestaPrefetchSkipDirs = <String>{
  'laboratorio',
  'djplaylists',
  'gatomix_lab',
  'difogo_lab',
  'djstudio_lab',
};

/// Con el cargador puesto pero la bateria por debajo de esto, se espera a
/// que cargue un poco (como "bateria no baja" de Android).
const int kFiestaPrefetchMinBattery = 15;

/// Archivo del estado propio (fallidas) en el espejo.
const String kFiestaPrefetchStateName = 'fiesta_prefetch_state.json';

String fiestaPrefetchStatePath() =>
    '${libraryCacheRoot()}${Platform.pathSeparator}$kFiestaPrefetchStateName';

class FiestaPrefetchHealth {
  const FiestaPrefetchHealth({
    this.battery,
    this.charging = false,
    this.hot = false,
  });

  /// Porcentaje (null = el sistema no lo dio).
  final int? battery;
  final bool charging;
  final bool hot;
}

enum FiestaPrefetchPause {
  none,
  notCharging,
  lowBattery,
  hot,
  playing,
  stopped,
}

class FiestaPrefetchReport {
  int analyzed = 0;
  int failed = 0;

  /// Pendientes al empezar la vuelta.
  int pending = 0;
  FiestaPrefetchPause pausedBy = FiestaPrefetchPause.none;
}

typedef FiestaAnalyzeFn = Future<double?> Function(String path);

/// Firma de un archivo para las fallidas (cambia si se reemplaza).
String fiestaPrefetchStamp(int size, int mtimeMs) => '$size|$mtimeMs';

class FiestaPrefetchWorker {
  FiestaPrefetchWorker({
    required this.roots,
    FiestaAnalyzeFn? analyze,
    bool Function(String path, int mtimeMs)? isAnalyzed,
    this.health,
    this.isPlaying,
    Future<void> Function()? flush,
    this.gap = const Duration(seconds: 2),
    this.pauseWait = const Duration(minutes: 2),
    this.idleWait = const Duration(minutes: 20),
    this.flushEvery = 10,
  }) : analyze =
           analyze ?? ((String p) => analyzeFiestaFeatures(p, offMain: true)),
       isAnalyzed =
           isAnalyzed ??
           ((String p, int mt) =>
               FiestaFeatureCache.peekProb(p, mtimeMs: mt) != null),
       flush = flush ?? FiestaFeatureCache.flush;

  final List<String> Function() roots;
  final FiestaAnalyzeFn analyze;
  final bool Function(String path, int mtimeMs) isAnalyzed;

  /// null = no se sabe si carga: no se analiza (solo con cargador).
  final Future<FiestaPrefetchHealth> Function()? health;
  final bool Function()? isPlaying;
  final Future<void> Function() flush;
  final Duration gap;
  final Duration pauseWait;
  final Duration idleWait;
  final int flushEvery;

  bool _stopped = false;
  bool _running = false;
  Map<String, String>? _failed;

  /// Ultimo reporte (diagnostico).
  FiestaPrefetchReport? last;

  Map<String, String> _failedMap() {
    final Map<String, String>? m = _failed;
    if (m != null) return m;
    final Map<String, String> out = <String, String>{};
    try {
      final File f = File(fiestaPrefetchStatePath());
      if (f.existsSync()) {
        final Object? d = jsonDecode(f.readAsStringSync());
        final Object? raw = d is Map ? d['failed'] : null;
        if (raw is Map) {
          for (final MapEntry<dynamic, dynamic> e in raw.entries) {
            if (e.key is String && e.value is String) {
              out[e.key as String] = e.value as String;
            }
          }
        }
      }
    } catch (_) {}
    return _failed = out;
  }

  Future<void> _saveFailed() async {
    final String file = fiestaPrefetchStatePath();
    if (libraryWriteBlocked(file, what: 'fiesta')) return;
    try {
      final File f = File(file);
      await f.parent.create(recursive: true);
      final File tmp = File('$file.tmp');
      await tmp.writeAsString(
        jsonEncode(<String, Object>{'schema': 1, 'failed': _failedMap()}),
        flush: true,
      );
      await tmp.rename(file);
    } catch (_) {}
  }

  static bool _isAudio(String p) {
    final String low = p.toLowerCase();
    final int dot = low.lastIndexOf('.');
    return dot > 0 && kFiestaPrefetchExts.contains(low.substring(dot));
  }

  static bool _skipDir(String p) {
    for (final String s in p.replaceAll('\\', '/').split('/')) {
      if (s.startsWith('.')) return true;
      if (kFiestaPrefetchSkipDirs.contains(s.toLowerCase())) return true;
    }
    return false;
  }

  /// Audio de la biblioteca aun sin analizar con el modelo actual (ni
  /// fallido con la misma firma), sin `_K`. Se lista de nuevo cada vez: lo
  /// nuevo aparece solo y lo ya hecho se salta.
  List<String> pending() {
    final List<String> out = <String>[];
    final Set<String> seen = <String>{};
    final Map<String, String> failed = _failedMap();
    for (final String r in roots()) {
      final Directory d = Directory(r);
      try {
        if (!d.existsSync()) continue;
        for (final FileSystemEntity e in d.listSync(
          recursive: true,
          followLinks: false,
        )) {
          if (e is! File) continue;
          final String p = e.path;
          if (!_isAudio(p) || isKaraokeAudioPath(p)) continue;
          if (_skipDir(p.substring(r.length))) continue;
          final String k = audioPathKey(p);
          if (!seen.add(k)) continue;
          int size;
          int mt;
          try {
            final FileStat st = e.statSync();
            size = st.size;
            mt = st.modified.millisecondsSinceEpoch;
          } catch (_) {
            continue;
          }
          if (isAnalyzed(p, mt)) continue;
          if (failed[k] == fiestaPrefetchStamp(size, mt)) continue;
          out.add(p);
        }
      } catch (e) {
        debugPrint('[FIESTA-PREFETCH] no se pudo listar $r: $e');
      }
    }
    out.sort();
    return out;
  }

  /// Motivo para no analizar ahora (none = se puede).
  Future<FiestaPrefetchPause> checkPause() async {
    if (_stopped) return FiestaPrefetchPause.stopped;
    if (isPlaying?.call() ?? false) return FiestaPrefetchPause.playing;
    FiestaPrefetchHealth? h;
    try {
      h = await health?.call();
    } catch (_) {
      h = null;
    }
    if (h == null || !h.charging) return FiestaPrefetchPause.notCharging;
    if (h.hot) return FiestaPrefetchPause.hot;
    final int? b = h.battery;
    if (b != null && b < kFiestaPrefetchMinBattery) {
      return FiestaPrefetchPause.lowBattery;
    }
    return FiestaPrefetchPause.none;
  }

  /// Una vuelta: lista lo pendiente y lo analiza de a una hasta [max] o
  /// hasta una pausa (se revisa ANTES de cada cancion). Guarda cada
  /// [flushEvery] y al salir, para retomar donde quedo.
  Future<FiestaPrefetchReport> runBatch({int max = 1 << 30}) async {
    final FiestaPrefetchReport rep = FiestaPrefetchReport();
    last = rep;
    final FiestaPrefetchPause first = await checkPause();
    if (first != FiestaPrefetchPause.none) {
      rep.pausedBy = first;
      return rep;
    }
    final List<String> todo = pending();
    rep.pending = todo.length;
    bool failedDirty = false;
    try {
      for (final String p in todo) {
        if (rep.analyzed + rep.failed >= max) break;
        final FiestaPrefetchPause why = await checkPause();
        if (why != FiestaPrefetchPause.none) {
          rep.pausedBy = why;
          break;
        }
        double? prob;
        try {
          prob = await analyze(p);
        } catch (e) {
          debugPrint('[FIESTA-PREFETCH] $p: $e');
        }
        if (prob != null) {
          rep.analyzed++;
          if (rep.analyzed % flushEvery == 0) await flush();
        } else {
          rep.failed++;
          try {
            final FileStat st = File(p).statSync();
            _failedMap()[audioPathKey(p)] = fiestaPrefetchStamp(
              st.size,
              st.modified.millisecondsSinceEpoch,
            );
            failedDirty = true;
          } catch (_) {}
        }
        if (gap > Duration.zero) await Future<void>.delayed(gap);
      }
    } finally {
      if (rep.analyzed > 0) await flush();
      if (failedDirty) await _saveFailed();
    }
    return rep;
  }

  /// Bucle en segundo plano (una sola vez por proceso). Nunca lanza.
  void start({Duration delay = const Duration(minutes: 1)}) {
    if (_running) return;
    _running = true;
    _stopped = false;
    unawaited(() async {
      try {
        await Future<void>.delayed(delay);
        while (!_stopped) {
          final FiestaPrefetchReport r = await runBatch();
          if (r.analyzed > 0 || r.failed > 0) {
            debugPrint(
              '[FIESTA-PREFETCH] analizadas ${r.analyzed}, fallidas '
              '${r.failed}, pendientes ${r.pending}, pausa ${r.pausedBy.name}',
            );
          }
          if (_stopped) break;
          await Future<void>.delayed(
            r.pausedBy == FiestaPrefetchPause.none ? idleWait : pauseWait,
          );
        }
      } catch (e) {
        debugPrint('[FIESTA-PREFETCH] trabajador detenido: $e');
      } finally {
        _running = false;
      }
    }());
  }

  void stop() => _stopped = true;

  @visibleForTesting
  bool get running => _running;

  @visibleForTesting
  void debugForgetFailed() => _failed = null;
}
