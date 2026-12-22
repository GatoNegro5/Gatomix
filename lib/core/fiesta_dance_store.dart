// 3.2.47 Modo Fiesta bailable: marcas manuales y pulso medido en el espejo
// (folder_cache), nunca junto al audio. Una pasada por pista, cacheada por
// mtime. Sin FFI nuevo: el PCM viene de decodeMonoPcm (el mismo que usa
// Camelot) y el resto del ADN de TrackDna.
import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:isolate';
import 'dart:typed_data';

import 'package:gatomix/src/rust/api/core_dsp.dart' show decodeMonoPcm;

import 'audio_path.dart';
import 'bailable/bailable_list.dart' show kBailableAlways, kBailableNever;
import 'bailable/bailable_store.dart';
import 'fiesta_dance.dart';
import 'gatomix_store.dart';
import 'library_guard.dart';
import '../providers/pipeline_provider.dart' show HeavyWorkGate;
import 'queue_bpm.dart' show memoryBpm;

const String kFiestaMarksName = 'fiesta_dance_marks.json';
const String kFiestaPulseName = 'fiesta_dance_pulse.json';

/// DIF-80: rasgos y probabilidad bailable por pista (espejo).
const String kFiestaFeatsName = 'fiesta_dance_feats.json';

/// Solo pruebas: decodificador falso (sin Rust).
Future<Uint8List> Function(String path, int startSecs, int lengthSecs)?
debugFiestaDanceDecode;

/// Solo pruebas: analisis bailable falso (probabilidad por ruta, sin audio).
Future<double?> Function(String path)? debugFiestaAnalyze;

String _cacheFile(String name) =>
    '${libraryCacheRoot()}${Platform.pathSeparator}$name';

String fiestaMarksPath() => _cacheFile(kFiestaMarksName);
String fiestaPulsePath() => _cacheFile(kFiestaPulseName);
String fiestaFeatsPath() => _cacheFile(kFiestaFeatsName);

int _sizeOf(String path) {
  try {
    return File(path).lengthSync();
  } catch (_) {
    return 0;
  }
}

int _mtimeOf(String path) {
  try {
    return File(path).statSync().modified.millisecondsSinceEpoch;
  } catch (_) {
    return 0;
  }
}

Map<String, dynamic> _readJson(String file) {
  try {
    final File f = File(file);
    if (!f.existsSync()) return <String, dynamic>{};
    final Object? d = jsonDecode(f.readAsStringSync());
    return d is Map<String, dynamic> ? d : <String, dynamic>{};
  } catch (_) {
    return <String, dynamic>{};
  }
}

Future<void> _writeJson(String file, Map<String, dynamic> data) async {
  // Nunca dentro de la biblioteca (el espejo vive fuera de ReGenial).
  if (libraryWriteBlocked(file, what: 'fiesta')) return;
  final File f = File(file);
  await f.parent.create(recursive: true);
  final File tmp = File('$file.tmp');
  await tmp.writeAsString(jsonEncode(data), flush: true);
  await tmp.rename(file);
}

/// Marcas manuales (siempre / nunca) por ruta normalizada + mtime.
class FiestaMarks {
  FiestaMarks._();

  static Map<String, Map<String, Object?>>? _mem;
  static String? _memFile;

  static Map<String, Map<String, Object?>> _load() {
    final String file = fiestaMarksPath();
    if (_mem != null && _memFile == file) return _mem!;
    final Map<String, Map<String, Object?>> out =
        <String, Map<String, Object?>>{};
    final Object? m = _readJson(file)['marks'];
    if (m is Map) {
      for (final MapEntry<dynamic, dynamic> e in m.entries) {
        if (e.key is String && e.value is Map) {
          out[e.key as String] = Map<String, Object?>.from(e.value as Map);
        }
      }
    }
    _mem = out;
    _memFile = file;
    return out;
  }

  /// Marca de [path] (null = sin marca; decide el puntaje). DIF-82: las
  /// canciones de Musica viven en la lista que viaja con la musica
  /// (`.gatomix_bailable.json`); fuera de Musica sigue el espejo viejo.
  static FiestaMark? of(String path) {
    final BailableRoot? list = BailableStore.forPath(path);
    if (list != null) {
      final String? m = list.markOf(path);
      if (m == kBailableAlways) return FiestaMark.always;
      if (m == kBailableNever) return FiestaMark.never;
      return null;
    }
    final Object? v = _load()[audioPathKey(path)]?['mark'];
    if (v == 'always') return FiestaMark.always;
    if (v == 'never') return FiestaMark.never;
    return null;
  }

  /// Pone o quita (null) la marca de [path] y la guarda en el espejo.
  static Future<void> set(String path, FiestaMark? mark) async {
    final BailableRoot? list = BailableStore.forPath(path);
    if (list != null) {
      list.setMark(
        path,
        mark == null
            ? null
            : (mark == FiestaMark.always ? kBailableAlways : kBailableNever),
      );
      await list.flush();
      return;
    }
    final Map<String, Map<String, Object?>> m = _load();
    final String k = audioPathKey(path);
    if (mark == null) {
      m.remove(k);
    } else {
      m[k] = <String, Object?>{
        'mark': mark == FiestaMark.always ? 'always' : 'never',
        'path': path,
        'mtimeMs': _mtimeOf(path),
      };
    }
    await _writeJson(fiestaMarksPath(), <String, dynamic>{
      'schema': 1,
      'marks': m,
    });
  }

  /// Solo pruebas.
  static void debugReset() {
    _mem = null;
    _memFile = null;
    BailableStore.debugReset();
  }
}

/// Pulso medido por pista (cache por mtime en el espejo).
class FiestaPulseCache {
  FiestaPulseCache._();

  static Map<String, Map<String, Object?>>? _mem;
  static String? _memFile;
  static Timer? _saveTimer;

  static Map<String, Map<String, Object?>> _load() {
    final String file = fiestaPulsePath();
    if (_mem != null && _memFile == file) return _mem!;
    final Map<String, Map<String, Object?>> out =
        <String, Map<String, Object?>>{};
    final Object? m = _readJson(file)['tracks'];
    if (m is Map) {
      for (final MapEntry<dynamic, dynamic> e in m.entries) {
        if (e.key is String && e.value is Map) {
          out[e.key as String] = Map<String, Object?>.from(e.value as Map);
        }
      }
    }
    _mem = out;
    _memFile = file;
    return out;
  }

  /// Pulso guardado de [path] si sigue fresco ([mtimeMs] 0 = no comparar).
  static DancePulse? peek(String path, {int mtimeMs = 0}) {
    final Map<String, Object?>? e = _load()[audioPathKey(path)];
    if (e == null) return null;
    final Object? m = e['mtimeMs'];
    if (mtimeMs > 0 && m is num && m.toInt() != mtimeMs) return null;
    return DancePulse.fromJson(e);
  }

  static void put(String path, DancePulse p, int mtimeMs) {
    _load()[audioPathKey(path)] = <String, Object?>{
      ...p.toJson(),
      'mtimeMs': mtimeMs,
    };
    _saveTimer?.cancel();
    _saveTimer = Timer(const Duration(seconds: 2), () => unawaited(flush()));
  }

  static Future<void> flush() async {
    _saveTimer?.cancel();
    _saveTimer = null;
    final Map<String, Map<String, Object?>>? m = _mem;
    if (m == null) return;
    try {
      await _writeJson(fiestaPulsePath(), <String, dynamic>{
        'schema': 1,
        'tracks': m,
      });
    } catch (_) {}
  }

  /// Solo pruebas.
  static void debugReset() {
    _saveTimer?.cancel();
    _saveTimer = null;
    _mem = null;
    _memFile = null;
  }
}

/// DIF-80: rasgos del audio y probabilidad bailable por pista (cache por
/// mtime y version del modelo en el espejo).
class FiestaFeatureCache {
  FiestaFeatureCache._();

  static Map<String, Map<String, Object?>>? _mem;
  static String? _memFile;
  static Timer? _saveTimer;

  static Map<String, Map<String, Object?>> _load() {
    final String file = fiestaFeatsPath();
    if (_mem != null && _memFile == file) return _mem!;
    final Map<String, Map<String, Object?>> out =
        <String, Map<String, Object?>>{};
    final Object? m = _readJson(file)['tracks'];
    if (m is Map) {
      for (final MapEntry<dynamic, dynamic> e in m.entries) {
        if (e.key is String && e.value is Map) {
          out[e.key as String] = Map<String, Object?>.from(e.value as Map);
        }
      }
    }
    _mem = out;
    _memFile = file;
    return out;
  }

  /// Probabilidad bailable guardada de [path] (null = sin analizar con
  /// este modelo o el archivo cambio; [mtimeMs] 0 = no comparar).
  static double? peekProb(String path, {int mtimeMs = 0, int size = 0}) {
    // DIF-82: en Musica manda la lista (ruta relativa + tamano, no mtime).
    final BailableRoot? list = BailableStore.forPath(path);
    if (list != null) {
      return list.probOf(path, model: kFiestaModelVersion, size: size);
    }
    final Map<String, Object?>? e = _load()[audioPathKey(path)];
    if (e == null) return null;
    final Object? m = e['mtimeMs'];
    if (mtimeMs > 0 && m is num && m.toInt() != mtimeMs) return null;
    final Object? v = e['model'];
    if (v is! num || v.toInt() != kFiestaModelVersion) return null;
    final Object? p = e['prob'];
    return p is num ? p.toDouble() : null;
  }

  static void put(
    String path,
    Map<String, double> feats,
    double prob,
    int mtimeMs,
  ) {
    final BailableRoot? list = BailableStore.forPath(path);
    if (list != null) {
      list.put(path, feats, prob, model: kFiestaModelVersion, size: _sizeOf(path));
      return;
    }
    _load()[audioPathKey(path)] = <String, Object?>{
      ...feats,
      'prob': prob,
      'model': kFiestaModelVersion,
      'mtimeMs': mtimeMs,
    };
    _saveTimer?.cancel();
    _saveTimer = Timer(const Duration(seconds: 2), () => unawaited(flush()));
  }

  static Future<void> flush() async {
    _saveTimer?.cancel();
    _saveTimer = null;
    try {
      await BailableStore.flushAll();
    } catch (_) {}
    final Map<String, Map<String, Object?>>? m = _mem;
    if (m == null) return;
    try {
      await _writeJson(fiestaFeatsPath(), <String, dynamic>{
        'schema': 1,
        'tracks': m,
      });
    } catch (_) {}
  }

  /// Solo pruebas.
  static void debugReset() {
    _saveTimer?.cancel();
    _saveTimer = null;
    _mem = null;
    _memFile = null;
    BailableStore.debugReset();
  }
}

/// DIF-80: analiza [path] con el modelo bailable (ventanas
/// [kFiestaFeatureStarts], una sola pasada; cacheado por mtime). Devuelve
/// la probabilidad o null si no se pudo decodificar. DIF-81: [offMain]
/// calcula los rasgos (Dart puro) en otro isolate para no trabar la
/// pantalla (analisis en segundo plano); el resultado es el mismo.
Future<double?> analyzeFiestaFeatures(
  String path, {
  bool offMain = false,
}) async {
  final int mt = _mtimeOf(path);
  final double? cached = FiestaFeatureCache.peekProb(
    path,
    mtimeMs: mt,
    size: _sizeOf(path),
  );
  if (cached != null) return cached;
  final Future<double?> Function(String)? fake = debugFiestaAnalyze;
  if (fake != null) {
    final double? p = await fake(path);
    if (p != null) FiestaFeatureCache.put(path, const <String, double>{}, p, mt);
    return p;
  }
  final List<Uint8List> wins = <Uint8List>[];
  for (final int start in kFiestaFeatureStarts) {
    try {
      // FIESTA-HEAVY-GATE: cada ventana hace cola en el candado de trabajos
      // pesados (BPM, DNA, prep); se suelta entre ventanas.
      final Uint8List pcm = await HeavyWorkGate.run(
        'fiesta-dance',
        () =>
            debugFiestaDanceDecode?.call(path, start, kDanceWindowSecs) ??
            decodeMonoPcm(
              inputPath: path,
              startSecs: start,
              lengthSecs: kDanceWindowSecs,
              targetRate: kDancePcmRate,
            ),
      );
      if (pcm.isNotEmpty) wins.add(pcm);
    } catch (_) {}
  }
  final Map<String, double>? f = offMain
      ? await Isolate.run(() => fiestaFeaturesFromPcm(wins, kDancePcmRate))
      : fiestaFeaturesFromPcm(wins, kDancePcmRate);
  if (f == null) return null;
  final double p = fiestaDanceProb(f);
  FiestaFeatureCache.put(path, f, p, mt);
  return p;
}

/// 3.2.47: reutiliza el PCM ya decodificado para Camelot ([pcm] s16le mono
/// a [rate]) y guarda el pulso de esa ventana si no habia uno fresco.
void noteDancePcm(String path, Uint8List pcm, int rate) {
  try {
    final int mt = _mtimeOf(path);
    if (FiestaPulseCache.peek(path, mtimeMs: mt) != null) return;
    final DancePulse? p = dancePulseFromPcm(pcm, rate);
    if (p != null) FiestaPulseCache.put(path, p, mt);
  } catch (_) {}
}

/// Mide el pulso de [path] con dos ventanas (una sola pasada; cacheado por
/// mtime). null si no se pudo decodificar.
Future<DancePulse?> analyzeDancePulse(String path) async {
  final int mt = _mtimeOf(path);
  final DancePulse? cached = FiestaPulseCache.peek(path, mtimeMs: mt);
  if (cached != null) return cached;
  final List<DancePulse> wins = <DancePulse>[];
  // Ventanas a 40 s y 100 s (cuerpo de la cancion; sin intro ni final).
  for (final int start in <int>[40, 100]) {
    try {
      final Uint8List pcm =
          await (debugFiestaDanceDecode?.call(path, start, kDanceWindowSecs) ??
              decodeMonoPcm(
                inputPath: path,
                startSecs: start,
                lengthSecs: kDanceWindowSecs,
                targetRate: kDancePcmRate,
              ));
      final DancePulse? p = dancePulseFromPcm(pcm, kDancePcmRate);
      if (p != null) wins.add(p);
    } catch (_) {}
  }
  final DancePulse? p = DancePulse.combine(wins);
  if (p != null) FiestaPulseCache.put(path, p, mt);
  return p;
}

/// Lo medido de [path] desde memoria (ADN cargado, BPM en memoria, pulso
/// cacheado). null si no hay nada medido todavia.
DanceInputs? fiestaDanceInputsOf(String path) {
  final TrackDnaEntry? d = peekTrackDna(path);
  final DancePulse? p = FiestaPulseCache.peek(path);
  final double? prob = FiestaFeatureCache.peekProb(path);
  if (d == null && p == null && prob == null) return null;
  return DanceInputs(
    prob: prob,
    pulse: p,
    beatDensity: d?.beatDensity,
    rms: d?.energy,
    bass: d?.bassRatio,
    brightness: d?.brightness,
    energyRaw: d?.energyRaw,
    bpm: memoryBpm(path),
  );
}

/// Carga a memoria el ADN de las carpetas de [paths] (solo lectura).
Future<void> warmFiestaDance(Iterable<String> paths) async {
  // DIF-82: otro dispositivo pudo pisar la lista o dejar copias `(1)`.
  try {
    await BailableStore.refreshAll();
  } catch (_) {}
  await warmTrackDnaFor(paths);
}

/// En segundo plano: analiza con el modelo bailable TODAS las pistas de
/// [paths] que aun no lo tienen (DIF-80: sin tope de 48; [cap] solo para
/// pruebas). Escribe solo en el espejo. [onProgress] recibe hechas/total.
/// Devuelve cuantas analizo.
Future<int> measureFiestaDance(
  List<String> paths, {
  int? cap,
  void Function(int done, int total)? onProgress,
}) async {
  final List<String> todo = <String>[
    for (final String p in paths)
      if (!isKaraokeAudioPath(p) && FiestaFeatureCache.peekProb(p) == null) p,
  ];
  int n = 0;
  for (final String p in todo) {
    if (cap != null && n >= cap) break;
    try {
      if (await analyzeFiestaFeatures(p) != null) n++;
    } catch (_) {}
    onProgress?.call(n, todo.length);
    if (n % 20 == 0) await FiestaFeatureCache.flush();
  }
  await FiestaFeatureCache.flush();
  return n;
}
