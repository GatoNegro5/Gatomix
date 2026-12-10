// DIF-92 (item 8b): lanza el programa OFICIAL de letras (GatoMix Letras v2,
// faster-whisper large-v3-turbo, 100 % local) como proceso externo para UNA
// cancion. No lo duplica ni lo cambia. Usa su propia bandera --baja
// (prioridad baja, para no trabar el audio) y su propio estado.json, de donde
// lee el resultado (el programa sale con codigo 0 aunque la cancion quede en
// REVISAR o ERROR). Nunca usa red y nunca pasa nada de karaoke.
import 'dart:async';
import 'dart:convert';
import 'dart:io';

import '../library_guard.dart';
import '../platform/platform_registry.dart' show TargetOs;
import 'lyrics_prefetch_worker.dart';

/// Carpeta del programa oficial: `GATOMIX_LETRAS_DIR` o
/// `<usuario>/Music/Laboratorio/Programa_Letras`. null si no hay usuario.
String? lyricsProgramDir([Map<String, String>? env]) {
  final Map<String, String> e = env ?? Platform.environment;
  final String? o = e['GATOMIX_LETRAS_DIR'];
  if (o != null && o.isNotEmpty) return o;
  final String? home = e['USERPROFILE'] ?? e['HOME'];
  if (home == null || home.isEmpty) return null;
  final String s = Platform.pathSeparator;
  return '$home${s}Music${s}Laboratorio${s}Programa_Letras';
}

class OfficialLyricsProgram implements LyricsProgram {
  OfficialLyricsProgram({
    required this.python,
    required this.script,
    required this.outDir,
    this.threads = 4,
  });

  /// Python del programa (su `.venv`).
  final String python;
  final String script;

  /// Carpeta de salida de los `.lrc` (nunca la biblioteca ni C:\GatoMix: el
  /// programa se niega a escribir ahi).
  final String outDir;
  final int threads;

  Process? _proc;

  /// El programa instalado en esta maquina, o null si no esta (macOS no lo
  /// trae: no hace nada).
  static OfficialLyricsProgram? discover(TargetOs os, {String? dir}) {
    if (!lyricsPrefetchEnabledOn(os)) return null;
    final String? base = dir ?? lyricsProgramDir();
    if (base == null) return null;
    final String s = Platform.pathSeparator;
    final String script = '$base${s}gatomix_letras.py';
    final String py = os == TargetOs.windows
        ? '$base$s.venv${s}Scripts${s}python.exe'
        : '$base$s.venv${s}bin${s}python';
    if (!File(script).existsSync() || !File(py).existsSync()) return null;
    return OfficialLyricsProgram(
      python: py,
      script: script,
      outDir: '${Directory(base).parent.path}${s}letras_proactivas',
    );
  }

  String get _statePath => '$outDir${Platform.pathSeparator}estado.json';

  static String _norm(String p) => p.replaceAll('/', '\\').toLowerCase();

  /// `ok` / `revisar` / `ok_existente` / `error` de [mp3] en el estado.json.
  String? stateOf(String mp3) {
    try {
      final Object? d = jsonDecode(File(_statePath).readAsStringSync());
      final Object? songs = d is Map ? d['canciones'] : null;
      if (songs is! Map) return null;
      final String want = _norm(mp3);
      for (final MapEntry<dynamic, dynamic> e in songs.entries) {
        if (e.key is String && _norm(e.key as String) == want) {
          final Object? v = e.value;
          final Object? st = v is Map ? v['estado'] : null;
          return st is String ? st.toLowerCase() : null;
        }
      }
    } catch (_) {}
    return null;
  }

  @override
  Future<LyricsProgramResult> run(
    String mp3, {
    required Duration timeout,
  }) async {
    if (lyricsIsKaraoke(mp3)) {
      return const LyricsProgramResult(LyricsOutcome.error);
    }
    final Stopwatch sw = Stopwatch()..start();
    try {
      Directory(outDir).createSync(recursive: true);
      final Process p = await Process.start(python, <String>[
        script,
        '--archivo',
        mp3,
        '--salida',
        outDir,
        '--estado',
        _statePath,
        '--hilos',
        '$threads',
        '--baja',
      ], workingDirectory: File(script).parent.path);
      _proc = p;
      unawaited(p.stdout.drain<void>());
      unawaited(p.stderr.drain<void>());
      final int code = await p.exitCode.timeout(
        timeout,
        onTimeout: () {
          p.kill();
          return -1;
        },
      );
      _proc = null;
      final double secs = sw.elapsedMilliseconds / 1000;
      if (code != 0) {
        return LyricsProgramResult(LyricsOutcome.error, seconds: secs);
      }
      final String? st = stateOf(mp3);
      final String name = mp3.split(RegExp(r'[\\/]')).last;
      final String stem = name.substring(0, name.lastIndexOf('.'));
      final String lrc = '$outDir${Platform.pathSeparator}$stem.lrc';
      if (st == 'ok' && File(lrc).existsSync()) {
        return LyricsProgramResult(
          LyricsOutcome.ok,
          lrcPath: lrc,
          seconds: secs,
        );
      }
      if (st == 'revisar' || st == 'ok_existente') {
        return LyricsProgramResult(LyricsOutcome.revisar, seconds: secs);
      }
      return LyricsProgramResult(LyricsOutcome.error, seconds: secs);
    } catch (_) {
      _proc = null;
      return LyricsProgramResult(
        LyricsOutcome.error,
        seconds: sw.elapsedMilliseconds / 1000,
      );
    }
  }

  @override
  void cancel() {
    final Process? p = _proc;
    _proc = null;
    p?.kill();
  }
}

/// Hay letra de [mp3]: la de junto al audio o la del espejo.
bool lyricsHasLrc(String mp3) =>
    lrcReadFile(mp3, lyricsLrcPathOf(mp3)).existsSync();

/// Deja el `.lrc` generado donde la app lo lee: el espejo local de la
/// biblioteca (la biblioteca es de solo lectura) o junto al audio fuera de
/// ella; nunca pisa una letra que ya exista. true si quedo una letra.
Future<bool> lyricsPlaceInMirror(String lrcPath, String mp3) async {
  final File dst = lrcWriteFile(mp3, lyricsLrcPathOf(mp3));
  if (dst.existsSync()) return true;
  try {
    dst.parent.createSync(recursive: true);
    final File tmp = File('${dst.path}.tmp');
    tmp.writeAsBytesSync(File(lrcPath).readAsBytesSync(), flush: true);
    tmp.renameSync(dst.path);
    return dst.existsSync();
  } catch (_) {
    return false;
  }
}
