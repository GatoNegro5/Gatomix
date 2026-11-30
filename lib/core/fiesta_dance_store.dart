// 3.2.47 Modo Fiesta bailable: marcas manuales y pulso medido en el espejo
// (folder_cache), nunca junto al audio. Una pasada por pista, cacheada por
// mtime. Sin FFI nuevo: el PCM viene de decodeMonoPcm (el mismo que usa
// Camelot) y el resto del ADN de TrackDna.
import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:gatomix/src/rust/api/core_dsp.dart' show decodeMonoPcm;

import 'audio_path.dart';
import 'fiesta_dance.dart';
import 'gatomix_store.dart';
import 'library_guard.dart';
import 'queue_bpm.dart' show memoryBpm;
import 'track_energy.dart' show fillTrackEnergyIfStale;

const String kFiestaMarksName = 'fiesta_dance_marks.json';
const String kFiestaPulseName = 'fiesta_dance_pulse.json';

/// Solo pruebas: decodificador falso (sin Rust).
Future<Uint8List> Function(String path, int startSecs, int lengthSecs)?
debugFiestaDanceDecode;

String _cacheFile(String name) =>
    '${libraryCacheRoot()}${Platform.pathSeparator}$name';

String fiestaMarksPath() => _cacheFile(kFiestaMarksName);
String fiestaPulsePath() => _cacheFile(kFiestaPulseName);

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

  /// Marca de [path] (null = sin marca; decide el puntaje).
  static FiestaMark? of(String path) {
    final Object? v = _load()[audioPathKey(path)]?['mark'];
    if (v == 'always') return FiestaMark.always;
    if (v == 'never') return FiestaMark.never;
    return null;
  }

  /// Pone o quita (null) la marca de [path] y la guarda en el espejo.
  static Future<void> set(String path, FiestaMark? mark) async {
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
  if (d == null && p == null) return null;
  return DanceInputs(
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
  await warmTrackDnaFor(paths);
}

/// En segundo plano: mide hasta [cap] pistas de [paths] sin ADN o sin
/// pulso (escribe solo en el espejo). Devuelve cuantas midio.
Future<int> measureFiestaDance(List<String> paths, {int cap = 48}) async {
  int n = 0;
  for (final String p in paths) {
    if (n >= cap) break;
    if (isKaraokeAudioPath(p)) continue;
    final bool noDna = peekTrackDna(p)?.energyRaw == null;
    final bool noPulse = FiestaPulseCache.peek(p) == null;
    if (!noDna && !noPulse) continue;
    try {
      if (noDna) await fillTrackEnergyIfStale(p);
      if (noPulse) await analyzeDancePulse(p);
      n++;
    } catch (_) {}
  }
  await FiestaPulseCache.flush();
  return n;
}
