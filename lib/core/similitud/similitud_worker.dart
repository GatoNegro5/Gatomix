// Similitud C8 (Gabriel pt569u, 2026-12-04): calculo en segundo plano de los
// vectores de sonido en el telefono. Primero importa el paquete de la laptop
// si esta (Gabriel: lo que trae no se vuelve a calcular); luego, de a UNA
// cancion, calcula solo las que faltan (los demas usuarios, desde cero).
// Se detiene con bateria baja sin cargar, con el telefono caliente o
// mientras suena musica (no compite con la mezcla). `_K` nunca entra.
import 'dart:async';
import 'dart:io';

import 'package:flutter/foundation.dart' show debugPrint, visibleForTesting;

import '../audio_path.dart';
import 'similitud_service.dart';
import 'similitud_store.dart';

/// Recortes por cancion: 13 (por defecto) o 5 (rapido).
const int kSimClipsDefault = 13;
const int kSimClipsFast = 5;

/// Bateria minima (sin cargador) para calcular.
const int kSimMinBattery = 30;

class SimHealth {
  const SimHealth({this.battery, this.charging = false, this.hot = false});

  /// Porcentaje (null = el sistema no lo dio).
  final int? battery;
  final bool charging;
  final bool hot;
}

/// Recortes medidos de una cancion (embeddings L2 y su RMS en dB).
class SimClipsData {
  const SimClipsData(this.clips, this.rmsDb);
  final List<List<double>> clips;
  final List<double> rmsDb;
}

typedef SimEmbedFn = Future<SimClipsData> Function(String path, int recortes);

enum SimPause { none, battery, hot, playing, stopped }

class SimWorkerReport {
  SimImportResult? imported;
  int computed = 0;
  int failed = 0;
  int pending = 0;
  SimPause pausedBy = SimPause.none;
}

class SimilitudWorker {
  SimilitudWorker({
    required this.service,
    required this.roots,
    this.embed,
    this.health,
    this.isPlaying,
    this.recortes = kSimClipsDefault,
    this.gap = const Duration(seconds: 3),
    this.pauseWait = const Duration(minutes: 5),
    this.idleWait = const Duration(minutes: 30),
  });

  final SimilitudService service;
  final List<String> Function() roots;

  /// null = solo importa el paquete (sin modelo no se calcula nada).
  final SimEmbedFn? embed;
  final Future<SimHealth> Function()? health;
  final bool Function()? isPlaying;
  final int recortes;
  final Duration gap;
  final Duration pauseWait;
  final Duration idleWait;

  bool _stopped = false;
  bool _running = false;
  String? _importedStamp;

  /// Paquete en una raiz o en su carpeta padre (las rutas del paquete son
  /// relativas a la carpeta donde esta).
  File? findPackage() {
    final String sep = Platform.pathSeparator;
    for (final String r in roots()) {
      for (final Directory d in <Directory>[
        Directory(r),
        Directory(r).parent,
      ]) {
        final File f = File('${d.path}$sep$kSimPackageFile');
        try {
          if (f.existsSync()) return f;
        } catch (_) {}
      }
    }
    return null;
  }

  /// Importa el paquete si esta y cambio desde la ultima vez. Nunca lanza.
  Future<SimImportResult?> importIfPresent() async {
    final File? f = findPackage();
    if (f == null) return null;
    String stamp;
    try {
      final FileStat st = f.statSync();
      stamp = '${f.path}|${st.size}|${st.modified.millisecondsSinceEpoch}';
    } catch (_) {
      return null;
    }
    if (stamp == _importedStamp) return null;
    final SimImportResult r = await service.importPackageFile(
      f,
      musicRoot: f.parent.path,
    );
    if (r.error == null) _importedStamp = stamp;
    debugPrint(
      '[SIMILITUD] paquete: importadas ${r.imported}, ya estaban ${r.kept}, '
      'tamano distinto ${r.sizeMismatch}, faltan ${r.missing}, _K ${r.rejectedKaraoke}'
      '${r.error == null ? '' : ', error ${r.error}'}',
    );
    return r;
  }

  /// MP3 de la biblioteca sin vector (o con otro tamano), sin `_K`.
  List<String> pending() {
    final List<String> out = <String>[];
    final Set<String> seen = <String>{};
    for (final String r in roots()) {
      final Directory d = Directory(r);
      if (!d.existsSync()) continue;
      try {
        for (final FileSystemEntity e in d.listSync(
          recursive: true,
          followLinks: false,
        )) {
          if (e is! File) continue;
          final String p = e.path;
          if (!p.toLowerCase().endsWith('.mp3') || isKaraokeAudioPath(p)) {
            continue;
          }
          if (p
              .replaceAll('\\', '/')
              .split('/')
              .any((String s) => s.startsWith('.'))) {
            continue;
          }
          if (!seen.add(audioPathKey(p))) continue;
          int size;
          try {
            size = e.lengthSync();
          } catch (_) {
            continue;
          }
          if (!service.hasVector(p, bytes: size)) out.add(p);
        }
      } catch (e) {
        debugPrint('[SIMILITUD] no se pudo listar $r: $e');
      }
    }
    out.sort();
    return out;
  }

  Future<SimPause> checkPause() async {
    if (_stopped) return SimPause.stopped;
    if (isPlaying?.call() ?? false) return SimPause.playing;
    final SimHealth? h = await health?.call();
    if (h != null) {
      if (h.hot) return SimPause.hot;
      final int? b = h.battery;
      if (b != null && !h.charging && b < kSimMinBattery) {
        return SimPause.battery;
      }
    }
    return SimPause.none;
  }

  /// Una pasada: importa (si hay paquete) y calcula de a una las que faltan
  /// hasta [max] o hasta una pausa.
  Future<SimWorkerReport> runBatch({int max = 1 << 30}) async {
    final SimWorkerReport rep = SimWorkerReport();
    rep.imported = await importIfPresent();
    final List<String> todo = pending();
    rep.pending = todo.length;
    final SimEmbedFn? run = embed;
    if (run == null) return rep;
    for (final String p in todo) {
      if (rep.computed + rep.failed >= max) break;
      final SimPause why = await checkPause();
      if (why != SimPause.none) {
        rep.pausedBy = why;
        break;
      }
      try {
        final int size = File(p).lengthSync();
        final SimClipsData c = await run(p, recortes);
        final bool ok = await service.addComputed(
          p,
          bytes: size,
          clips: c.clips,
          rmsDb: c.rmsDb,
        );
        ok ? rep.computed++ : rep.failed++;
      } catch (e) {
        rep.failed++;
        debugPrint('[SIMILITUD] $p: $e');
      }
      if (gap > Duration.zero) await Future<void>.delayed(gap);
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
          final SimWorkerReport r = await runBatch();
          if (r.computed > 0 || r.pausedBy != SimPause.none) {
            debugPrint(
              '[SIMILITUD] calculadas ${r.computed}, fallidas ${r.failed}, '
              'pendientes ${r.pending}, pausa ${r.pausedBy.name}',
            );
          }
          if (_stopped) break;
          await Future<void>.delayed(
            r.pausedBy == SimPause.none ? idleWait : pauseWait,
          );
        }
      } catch (e) {
        debugPrint('[SIMILITUD] trabajador detenido: $e');
      } finally {
        _running = false;
      }
    }());
  }

  void stop() => _stopped = true;

  @visibleForTesting
  bool get running => _running;
}
