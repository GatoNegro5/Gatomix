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
import 'lyrics_queue_verifier.dart';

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

/// DIF-93: deja el `.lrc` generado JUNTO al mp3 (`<base>.lrc`), que es donde
/// LAN Sync busca los hermanos de la pista (`lanCompanions`) y por donde
/// siempre viajaron las letras de ReGenial (en disco: 879 `.lrc` junto al mp3,
/// 0 en el espejo). Solo CREA un archivo nuevo: si ya hay un `.lrc` junto al
/// mp3 o en el espejo de la biblioteca, no escribe nada (nunca pisa). No toca
/// el mp3 ni otros datos. true si la cancion quedo con letra.
Future<bool> lyricsPlaceBesideAudio(String lrcPath, String mp3) async {
  final File beside = File(lyricsLrcPathOf(mp3));
  if (beside.existsSync()) return true;
  if (lyricsHasLrc(mp3)) return true; // letra en el espejo: no se duplica
  try {
    final List<int> bytes = File(lrcPath).readAsBytesSync();
    if (bytes.isEmpty) return false;
    // Creacion exclusiva: falla si otro proceso lo creo mientras tanto.
    final RandomAccessFile raf = beside.openSync(
      mode: FileMode.writeOnlyAppend,
    );
    try {
      if (raf.lengthSync() > 0) return true;
      raf.writeFromSync(bytes);
      raf.flushSync();
    } finally {
      raf.closeSync();
    }
    return beside.existsSync() && beside.lengthSync() == bytes.length;
  } catch (_) {
    return false;
  }
}

/// Carpeta de la correctora v2: GATOMIX_DESFASE_V2_DIR o
/// USERPROFILE/Music/Laboratorio/Programa_Desfase_v2. null si no hay usuario.
String? desfaseV2ProgramDir([Map<String, String>? env]) {
  final Map<String, String> e = env ?? Platform.environment;
  final String? o = e['GATOMIX_DESFASE_V2_DIR'];
  if (o != null && o.isNotEmpty) return o;
  final String? home = e['USERPROFILE'] ?? e['HOME'];
  if (home == null || home.isEmpty) return null;
  final String s = Platform.pathSeparator;
  return '$home${s}Music${s}Laboratorio${s}Programa_Desfase_v2';
}

/// Lanza desfase_v2_cli.py en Windows (1 pista a la vez en segundo plano).
/// En Android/iOS/macOS discover() devuelve null (Android consume .lrc + JSON
/// por Sync LAN).
class DesfaseV2Program implements LyricsDesfaseProgram {
  DesfaseV2Program({
    required this.python,
    required this.script,
    this.threads = 4,
    this.noFallback = false,
  });

  final String python;
  final String script;
  final int threads;
  final bool noFallback;

  Process? _proc;

  /// Solo habilitado en Windows (spec_cola_letras_v1.md §5-§6).
  static DesfaseV2Program? discover(
    TargetOs os, {
    String? dir,
    bool noFallback = false,
  }) {
    if (os != TargetOs.windows) return null;
    final String? base = dir ?? desfaseV2ProgramDir();
    if (base == null) return null;
    final String s = Platform.pathSeparator;
    final String script = '$base${s}desfase_v2_cli.py';
    if (!File(script).existsSync()) return null;
    final List<String> pyCandidates = <String>[
      '$base$s.venv${s}Scripts${s}python.exe',
      '$base${s}venv${s}Scripts${s}python.exe',
      '${Directory(base).parent.path}${s}Programa_Letras$s.venv${s}Scripts${s}python.exe',
    ];
    String? py;
    for (final String c in pyCandidates) {
      if (File(c).existsSync()) {
        py = c;
        break;
      }
    }
    if (py == null) return null;
    return DesfaseV2Program(
      python: py,
      script: script,
      noFallback: noFallback,
    );
  }

  static LyricsDesfaseResult? _parseJsonPayload(String raw, double secs) {
    try {
      final Object? d = jsonDecode(raw);
      if (d is! Map) return null;
      final LyricsTrackEstado estado =
          LyricsTrackEstado.parse(d['estado']) ?? LyricsTrackEstado.noArreglable;
      final String motivo = d['motivo'] is String ? d['motivo'] as String : '';
      final Object? det = d['detalle'];
      final String detailStatus =
          det is Map && det['status'] is String ? det['status'] as String : '';
      final String verificado = d['verificado'] is String
          ? d['verificado'] as String
          : DateTime.now().toIso8601String();
      return LyricsDesfaseResult(
        estado: estado,
        motivo: motivo,
        detailStatus: detailStatus,
        verificado: verificado,
        seconds: secs,
      );
    } catch (_) {
      return null;
    }
  }

  @override
  Future<LyricsDesfaseResult> run(
    String mp3,
    String lrc, {
    required Duration timeout,
  }) async {
    final String? exempt = lyricsExemptReason(mp3);
    if (exempt != null) {
      return LyricsDesfaseResult(
        estado: LyricsTrackEstado.exentaMix,
        motivo: exempt,
        detailStatus: 'MIX_SIN_LETRA',
        verificado: DateTime.now().toIso8601String(),
        seconds: 0,
      );
    }
    final Stopwatch sw = Stopwatch()..start();
    final String s = Platform.pathSeparator;
    final File stateFile = File(
      '${Directory.systemTemp.path}${s}gatomix_desfase_v2_${pid}_${DateTime.now().microsecondsSinceEpoch}.json',
    );
    try {
      final List<String> args = <String>[
        script,
        '--mp3',
        mp3,
        '--lrc',
        lrc,
        '--out-lrc',
        lrc,
        '--estado-json',
        stateFile.path,
        '--cpu-threads',
        '$threads',
        if (noFallback) '--no-fallback',
      ];
      final Process p = await Process.start(
        python,
        args,
        workingDirectory: File(script).parent.path,
      );
      _proc = p;
      final Future<String> stdoutFuture = p.stdout.transform(utf8.decoder).join();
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
      String stdoutText = '';
      try {
        stdoutText = await stdoutFuture;
      } catch (_) {}
      if (code == -1) {
        return LyricsDesfaseResult(
          estado: LyricsTrackEstado.noArreglable,
          motivo: 'timeout',
          detailStatus: 'ERROR',
          verificado: DateTime.now().toIso8601String(),
          seconds: secs,
        );
      }
      if (stateFile.existsSync()) {
        final LyricsDesfaseResult? parsed = _parseJsonPayload(
          stateFile.readAsStringSync(),
          secs,
        );
        if (parsed != null) return parsed;
      }
      final LyricsDesfaseResult? fromStdout = _parseJsonPayload(
        stdoutText.trim(),
        secs,
      );
      if (fromStdout != null) return fromStdout;
      return LyricsDesfaseResult(
        estado: LyricsTrackEstado.noArreglable,
        motivo: code == 0 ? 'sin_respuesta_json' : 'error_cli_$code',
        detailStatus: 'ERROR',
        verificado: DateTime.now().toIso8601String(),
        seconds: secs,
      );
    } catch (_) {
      _proc = null;
      return LyricsDesfaseResult(
        estado: LyricsTrackEstado.noArreglable,
        motivo: 'error_ejecucion',
        detailStatus: 'ERROR',
        verificado: DateTime.now().toIso8601String(),
        seconds: sw.elapsedMilliseconds / 1000,
      );
    } finally {
      try {
        if (stateFile.existsSync()) stateFile.deleteSync();
      } catch (_) {}
    }
  }

  @override
  void cancel() {
    final Process? p = _proc;
    _proc = null;
    p?.kill();
  }
}
