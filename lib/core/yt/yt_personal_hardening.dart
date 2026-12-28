import 'dart:async';
import 'dart:convert';
import 'dart:io';

import '../edition/app_edition.dart';

/// Mensaje estandar cuando la edicion Store bloquea descargas de YouTube.
const String ytPersonalOnlyErrorMsg =
    'Las descargas de YouTube estan deshabilitadas en esta edicion.';

/// Timeout explicito por defecto para descargas desktop con yt-dlp.
const Duration ytDefaultDownloadTimeout = Duration(minutes: 4);

/// Timeout explicito por defecto para extraccion de URL de vista previa.
const Duration ytDefaultPreviewTimeout = Duration(seconds: 20);

/// Valores anti-ban portables (equivalente a `-t sleep` en yt-dlp).
const String ytSleepRequestsSec = '0.75';
const String ytSleepIntervalSec = '10';
const String ytMaxSleepIntervalSec = '20';

/// Verifica si la edicion actual (o [edition]) permite el flujo personal de YT.
bool ytPersonalHardeningAllowed([AppEdition? edition]) =>
    (edition ?? AppEdition.current).allowYtDownloads;

/// Lanza [UnsupportedError] si [edition] (o [AppEdition.current]) es Store.
void assertYtPersonalAllowed([AppEdition? edition]) {
  if (!ytPersonalHardeningAllowed(edition)) {
    throw UnsupportedError(ytPersonalOnlyErrorMsg);
  }
}

/// Configuracion opcional de cookies para yt-dlp en escritorio.
/// En Windows se recomienda [cookiesFilePath] (`cookies.txt`);
/// [cookiesFromBrowser] queda como alternativa secundaria.
class YtCookieConfig {
  const YtCookieConfig({this.cookiesFilePath, this.cookiesFromBrowser});

  final String? cookiesFilePath;
  final String? cookiesFromBrowser;
}

/// Devuelve la ruta por defecto de `cookies.txt` junto a los binarios de la app.
String ytDefaultCookiesFilePath(String appDataDir) {
  final String sep = appDataDir.contains('\\') ? '\\' : '/';
  final String clean = appDataDir.endsWith('/') || appDataDir.endsWith('\\')
      ? appDataDir.substring(0, appDataDir.length - 1)
      : appDataDir;
  return '$clean${sep}cookies.txt';
}

/// Resuelve los flags de cookies validando existencia del archivo antes de
/// pasar `--cookies`. Si no existe archivo valido, usa `--cookies-from-browser`
/// si fue configurado.
List<String> ytResolveCookieArgs(
  YtCookieConfig? config, {
  bool Function(String path)? fileExists,
}) {
  if (config == null) return const <String>[];
  final bool Function(String) exists =
      fileExists ?? (String p) => File(p).existsSync();

  final String? rawFile = config.cookiesFilePath?.trim();
  if (rawFile != null && rawFile.isNotEmpty && exists(rawFile)) {
    return <String>['--cookies', rawFile];
  }

  final String? rawBrowser = config.cookiesFromBrowser?.trim();
  if (rawBrowser != null && rawBrowser.isNotEmpty) {
    return <String>['--cookies-from-browser', rawBrowser];
  }

  return const <String>[];
}

/// Indica si [path] apunta dentro de `ReGenial` (solo lectura).
bool ytPathTouchesRegenial(String path) {
  final List<String> segments = path
      .replaceAll('\\', '/')
      .split('/')
      .map((String s) => s.trim().toLowerCase())
      .where((String s) => s.isNotEmpty)
      .toList();
  return segments.contains('regenial');
}

/// Devuelve un directorio temporal seguro para `--paths temp:<dir>`,
/// garantizando que nunca quede dentro de `ReGenial`.
String ytSafeTempDir({String? baseTempDir, String subDir = 'gatomix_yt_tmp'}) {
  String root = (baseTempDir ?? Directory.systemTemp.path).trim();
  if (root.isEmpty || ytPathTouchesRegenial(root)) {
    root = Directory.systemTemp.path;
  }
  final String sep = root.contains('\\') ? '\\' : Platform.pathSeparator;
  final String cleanRoot = root.endsWith('/') || root.endsWith('\\')
      ? root.substring(0, root.length - 1)
      : root;
  final String full = '$cleanRoot$sep$subDir';
  final Directory dir = Directory(full);
  if (!dir.existsSync()) {
    dir.createSync(recursive: true);
  }
  return dir.path;
}

/// Busca el ejecutable `deno` (`deno.exe` en Windows, `deno` en macOS/Linux)
/// en [appDataDir] (junto a `yt-dlp`) y rutas adicionales opcionales.
/// Devuelve la ruta absoluta si existe, o `null` sin bloquear descargas.
String? ytResolveDenoExecutable({
  required String appDataDir,
  bool? isWindows,
  List<String> extraSearchDirs = const <String>[],
  bool Function(String path)? fileExists,
}) {
  final bool win = isWindows ?? (Platform.pathSeparator == '\\');
  final String exeName = win ? 'deno.exe' : 'deno';
  final bool Function(String) exists =
      fileExists ?? (String p) => File(p).existsSync();

  final List<String> dirs = <String>[appDataDir, ...extraSearchDirs];
  for (final String rawDir in dirs) {
    final String dir = rawDir.trim();
    if (dir.isEmpty) continue;
    final String sep = dir.contains('\\') ? '\\' : (win ? '\\' : '/');
    final String cleanDir = dir.endsWith('/') || dir.endsWith('\\')
        ? dir.substring(0, dir.length - 1)
        : dir;
    final String candidate = '$cleanDir$sep$exeName';
    if (exists(candidate)) {
      return File(candidate).absolute.path;
    }
  }
  return null;
}

/// Aplica `chmod 0755` a un binario recien descargado/instalado en sistemas
/// tipo Unix (macOS/Linux). En Windows no hace nada.
Future<bool> ytEnsureExecutablePermissions(
  String binaryPath, {
  required bool isUnix,
  Future<ProcessResult> Function(String executable, List<String> arguments)?
  runProcess,
}) async {
  if (!isUnix) return true;
  final runner = runProcess ?? Process.run;
  try {
    final ProcessResult res = await runner('chmod', <String>[
      '0755',
      binaryPath,
    ]);
    return res.exitCode == 0;
  } catch (_) {
    return false;
  }
}

/// URL oficial de descarga de `deno` segun plataforma (para soporte opcional).
String ytDenoReleaseZipUrl({required bool isWindows, bool isArm64 = false}) {
  if (isWindows) {
    return 'https://github.com/denoland/deno/releases/latest/download/deno-x86_64-pc-windows-msvc.zip';
  }
  final String arch = isArm64 ? 'aarch64' : 'x86_64';
  return 'https://github.com/denoland/deno/releases/latest/download/deno-$arch-apple-darwin.zip';
}

/// Construye argumentos endurecidos de `yt-dlp` para descarga de audio en
/// `AppEdition.personal` (Win/Mac). Bloquea `AppEdition.store`.
List<String> ytDlpPersonalDownloadArgs({
  required String output,
  required String url,
  required String tempDir,
  String? denoPath,
  YtCookieConfig? cookies,
  bool enableAntiBanSleep = true,
  bool verifyDenoExists = true,
  bool Function(String path)? fileExists,
  AppEdition? edition,
}) {
  assertYtPersonalAllowed(edition);
  final bool Function(String) exists =
      fileExists ?? (String p) => File(p).existsSync();

  final String safeTemp = ytPathTouchesRegenial(tempDir)
      ? ytSafeTempDir()
      : tempDir;

  final List<String> args = <String>[
    '--ignore-config',
    '--no-mtime',
    '--rm-cache-dir',
    '--paths',
    'temp:$safeTemp',
  ];

  if (enableAntiBanSleep) {
    args.addAll(<String>[
      '--sleep-requests',
      ytSleepRequestsSec,
      '--sleep-interval',
      ytSleepIntervalSec,
      '--max-sleep-interval',
      ytMaxSleepIntervalSec,
    ]);
  }

  final String? cleanDeno = denoPath?.trim();
  if (cleanDeno != null &&
      cleanDeno.isNotEmpty &&
      (!verifyDenoExists || exists(cleanDeno))) {
    args.addAll(<String>[
      '--js-runtimes',
      'deno:${File(cleanDeno).absolute.path}',
    ]);
  }

  args.addAll(ytResolveCookieArgs(cookies, fileExists: exists));

  args.addAll(<String>[
    '-f',
    'bestaudio[ext=m4a]/141/140/bestaudio',
    '--no-simulate',
    '--print',
    '%(abr)s',
    '--print',
    'after_move:filepath',
    '-o',
    output,
    url,
  ]);

  return args;
}

/// Construye argumentos endurecidos de `yt-dlp` para vista previa (URL directa)
/// en `AppEdition.personal` (Win/Mac). Bloquea `AppEdition.store`.
List<String> ytDlpPersonalPreviewArgs({
  required String url,
  String? denoPath,
  YtCookieConfig? cookies,
  bool verifyDenoExists = true,
  bool Function(String path)? fileExists,
  AppEdition? edition,
}) {
  assertYtPersonalAllowed(edition);
  final bool Function(String) exists =
      fileExists ?? (String p) => File(p).existsSync();

  final List<String> args = <String>[
    '--ignore-config',
    '--no-mtime',
    '--no-warnings',
  ];

  final String? cleanDeno = denoPath?.trim();
  if (cleanDeno != null &&
      cleanDeno.isNotEmpty &&
      (!verifyDenoExists || exists(cleanDeno))) {
    args.addAll(<String>[
      '--js-runtimes',
      'deno:${File(cleanDeno).absolute.path}',
    ]);
  }

  args.addAll(ytResolveCookieArgs(cookies, fileExists: exists));

  args.addAll(<String>['--print', 'url', '-f', 'bestaudio', url]);
  return args;
}

final RegExp _numericLineRe = RegExp(r'^\d+(?:\.\d+)?$');
final RegExp _windowsDriveRe = RegExp(r'^[A-Za-z]:[\\/]');
final RegExp _mediaExtRe = RegExp(
  r'\.(m4a|mp3|webm|opus|mp4|ogg|wav|flac|aac|mkv)$',
  caseSensitive: false,
);

bool _isStdoutNoiseLine(String line) {
  if (line.isEmpty) return true;
  if (line.startsWith('[') ||
      line.startsWith('WARNING:') ||
      line.startsWith('ERROR:') ||
      line.startsWith('Deleting original file') ||
      line.startsWith('http://') ||
      line.startsWith('https://')) {
    return true;
  }
  if (line == 'NA' || line == 'None' || _numericLineRe.hasMatch(line)) {
    return true;
  }
  return false;
}

bool _looksLikeFilePath(String line) {
  if (_windowsDriveRe.hasMatch(line)) return true;
  if (line.startsWith('/')) return true;
  if ((line.contains('/') || line.contains('\\')) &&
      !line.contains('  ') &&
      _mediaExtRe.hasMatch(line)) {
    return true;
  }
  return _mediaExtRe.hasMatch(line) && !line.contains(' ');
}

/// Parsea la ruta final emitida por `--print after_move:filepath` desde
/// [stdout], ignorando ruido previo o posterior (logs `[download]`, warnings,
/// lineas de ABR, etc.).
String? ytParseAfterMoveFilepath(
  String stdout, {
  bool Function(String path)? fileExists,
}) {
  final List<String> lines = stdout
      .split(RegExp(r'\r?\n'))
      .map((String l) => l.trim())
      .where((String l) => l.isNotEmpty)
      .toList();

  final List<String> candidates = <String>[];
  for (final String line in lines) {
    if (_isStdoutNoiseLine(line)) continue;
    if (_looksLikeFilePath(line)) {
      candidates.add(line);
    }
  }
  if (candidates.isEmpty) return null;

  if (fileExists != null) {
    for (int i = candidates.length - 1; i >= 0; i--) {
      if (fileExists(candidates[i])) return candidates[i];
    }
  }
  return candidates.last;
}

/// Parsea el bitrate `%(abr)s` desde stdout ignorando ruido y rutas de archivo.
int ytParseAbrFromStdout(String stdout) {
  final List<String> lines = stdout
      .split(RegExp(r'\r?\n'))
      .map((String l) => l.trim())
      .where((String l) => l.isNotEmpty)
      .toList();
  for (int i = lines.length - 1; i >= 0; i--) {
    if (_numericLineRe.hasMatch(lines[i])) {
      final double? parsed = double.tryParse(lines[i]);
      if (parsed != null && parsed > 0) return parsed.round();
    }
  }
  return 0;
}

/// Clasificacion de fallos recuperables/conocidos en stderr de `yt-dlp`.
enum YtStderrFailureKind { none, rateLimit429, botCheck, other }

/// Resultado del diagnostico de stderr de `yt-dlp`.
class YtStderrDiagnosis {
  const YtStderrDiagnosis({
    required this.kind,
    required this.userMessage,
    required this.retryable,
  });

  final YtStderrFailureKind kind;
  final String userMessage;
  final bool retryable;
}

final RegExp _rateLimit429Re = RegExp(
  r'(http\s*error\s*429|\b429\b[^\n]*too\s+many\s+requests|too\s+many\s+requests|\berror\s*429\b)',
  caseSensitive: false,
);

final RegExp _botCheckRe = RegExp(
  r"(confirm\s+you['’]re\s+not\s+a\s+bot|sign\s+in\s+to\s+confirm|not\s+a\s+bot)",
  caseSensitive: false,
);

/// Analiza [stderr] de `yt-dlp` para detectar HTTP 429 y verificacion anti-bot,
/// devolviendo un mensaje claro en espanol con guia accionable.
YtStderrDiagnosis ytDiagnoseStderr(String stderr) {
  final String text = stderr.trim();
  if (text.isEmpty) {
    return const YtStderrDiagnosis(
      kind: YtStderrFailureKind.none,
      userMessage: '',
      retryable: false,
    );
  }
  if (_rateLimit429Re.hasMatch(text)) {
    return const YtStderrDiagnosis(
      kind: YtStderrFailureKind.rateLimit429,
      userMessage:
          'YouTube limito temporalmente las solicitudes (HTTP 429 · Too Many Requests). '
          'Haz una pausa de unos minutos o configura un archivo cookies.txt valido antes de reintentar.',
      retryable: true,
    );
  }
  if (_botCheckRe.hasMatch(text)) {
    return const YtStderrDiagnosis(
      kind: YtStderrFailureKind.botCheck,
      userMessage:
          'YouTube solicito verificacion anti-bot ("Sign in to confirm you\'re not a bot"). '
          'Configura un archivo cookies.txt valido (opcion recomendada en Windows) o haz una pausa e intenta mas tarde.',
      retryable: false,
    );
  }
  return YtStderrDiagnosis(
    kind: YtStderrFailureKind.other,
    userMessage: text,
    retryable: false,
  );
}

/// Calcula backoff exponencial acotado para reintentos en lotes.
/// `attempt = 0` devuelve [baseDelay], `attempt = 1` devuelve `2 * baseDelay`,
/// y nunca supera [maxDelay].
Duration ytComputeBackoffDelay(
  int attempt, {
  Duration baseDelay = const Duration(seconds: 5),
  Duration maxDelay = const Duration(seconds: 120),
}) {
  if (attempt <= 0) {
    return baseDelay <= maxDelay ? baseDelay : maxDelay;
  }
  final int safeExp = attempt > 20 ? 20 : attempt;
  final int factor = 1 << safeExp;
  final int rawMs = baseDelay.inMilliseconds * factor;
  final int capMs = maxDelay.inMilliseconds;
  return Duration(milliseconds: rawMs > capMs ? capMs : rawMs);
}

/// Token de cancelacion cooperativa para procesos `yt-dlp`.
class YtCancelToken {
  final Completer<void> _completer = Completer<void>();

  bool get isCancelled => _completer.isCompleted;
  Future<void> get onCancel => _completer.future;

  void cancel() {
    if (!_completer.isCompleted) {
      _completer.complete();
    }
  }
}

/// Excepcion lanzada cuando el usuario o el ciclo de vida cancela un proceso.
class YtProcessCancelledException implements Exception {
  const YtProcessCancelledException([
    this.message = 'Operacion de YouTube cancelada.',
  ]);
  final String message;

  @override
  String toString() => message;
}

/// Excepcion lanzada cuando un proceso `yt-dlp` excede su timeout explicito.
class YtProcessTimeoutException implements Exception {
  const YtProcessTimeoutException(this.timeout);
  final Duration timeout;

  @override
  String toString() =>
      'Tiempo de espera agotado (${timeout.inSeconds}s) al ejecutar yt-dlp.';
}

/// Interfaz minima de proceso para permitir pruebas sin binarios reales.
abstract class YtProcessHandle {
  Stream<List<int>> get stdout;
  Stream<List<int>> get stderr;
  Future<int> get exitCode;
  bool kill([ProcessSignal signal = ProcessSignal.sigterm]);
}

/// Adaptador de [Process] real de `dart:io` a [YtProcessHandle].
class IoYtProcessHandle implements YtProcessHandle {
  IoYtProcessHandle(this._process);
  final Process _process;

  @override
  Stream<List<int>> get stdout => _process.stdout;

  @override
  Stream<List<int>> get stderr => _process.stderr;

  @override
  Future<int> get exitCode => _process.exitCode;

  @override
  bool kill([ProcessSignal signal = ProcessSignal.sigterm]) =>
      _process.kill(signal);
}

/// Resultado de ejecutar un proceso `yt-dlp` gestionado.
class YtManagedProcessResult {
  const YtManagedProcessResult({
    required this.exitCode,
    required this.stdout,
    required this.stderr,
  });

  final int exitCode;
  final String stdout;
  final String stderr;
}

/// Ejecuta un proceso gestionado con timeout explicito y cancelacion limpia
/// (`process.kill()`), liberando suscripciones para no colgar la UI.
Future<YtManagedProcessResult> ytRunManagedProcess({
  required Future<YtProcessHandle> Function() startProcess,
  required Duration timeout,
  YtCancelToken? cancelToken,
}) async {
  if (cancelToken != null && cancelToken.isCancelled) {
    throw const YtProcessCancelledException();
  }

  final YtProcessHandle proc = await startProcess();
  final StringBuffer outBuf = StringBuffer();
  final StringBuffer errBuf = StringBuffer();

  // Completers de EOF: en Windows el pipe puede entregar el ultimo chunk
  // de stdout/stderr despues de que exitCode ya completo.
  final Completer<void> outDone = Completer<void>();
  final Completer<void> errDone = Completer<void>();

  final StreamSubscription<List<int>> outSub = proc.stdout.listen(
    (List<int> bytes) => outBuf.write(utf8.decode(bytes, allowMalformed: true)),
    onError: (_) {
      if (!outDone.isCompleted) outDone.complete();
    },
    onDone: () {
      if (!outDone.isCompleted) outDone.complete();
    },
  );
  final StreamSubscription<List<int>> errSub = proc.stderr.listen(
    (List<int> bytes) => errBuf.write(utf8.decode(bytes, allowMalformed: true)),
    onError: (_) {
      if (!errDone.isCompleted) errDone.complete();
    },
    onDone: () {
      if (!errDone.isCompleted) errDone.complete();
    },
  );

  bool timedOut = false;
  bool cancelled = false;
  final Completer<int> done = Completer<int>();

  final Timer timer = Timer(timeout, () {
    if (!done.isCompleted) {
      timedOut = true;
      try {
        proc.kill();
      } catch (_) {}
      done.completeError(YtProcessTimeoutException(timeout));
    }
  });

  if (cancelToken != null) {
    unawaited(
      cancelToken.onCancel.then((_) {
        if (!done.isCompleted) {
          cancelled = true;
          try {
            proc.kill();
          } catch (_) {}
          done.completeError(const YtProcessCancelledException());
        }
      }),
    );
  }

  unawaited(
    proc.exitCode.then(
      (int code) {
        if (!done.isCompleted) {
          done.complete(code);
        }
      },
      onError: (Object err, StackTrace st) {
        if (!done.isCompleted) {
          done.completeError(err, st);
        }
      },
    ),
  );

  try {
    final int code = await done.future;
    // Espera el EOF real de stdout/stderr si el proceso termino de forma normal.
    // En timeout o cancelacion no se espera: proc.kill() ya fue inmediato.
    if (!timedOut && !cancelled) {
      await Future.wait(<Future<void>>[outDone.future, errDone.future]).timeout(
        const Duration(seconds: 2),
        onTimeout: () => <void>[],
      );
    }
    return YtManagedProcessResult(
      exitCode: code,
      stdout: outBuf.toString(),
      stderr: errBuf.toString(),
    );
  } finally {
    timer.cancel();
    await outSub.cancel();
    await errSub.cancel();
  }
}


// =====================================================================
// YT-PERSONAL-ID3-NO-FFMPEG: artista/titulo para etiquetar el MP3 final
// con processMetadata (Rust/id3), sin FFmpeg.
// =====================================================================

/// Artista y titulo normalizados antes de escribir TIT2/TPE1.
class YtId3Names {
  const YtId3Names({
    required this.artist,
    required this.title,
    required this.fileStem,
  });

  final String artist;
  final String title;

  /// Nombre (sin extension) que vera processMetadata: "Artista - Titulo",
  /// o solo el titulo si no hay separador.
  final String fileStem;
}

String _ytId3Collapse(String s) => s.replaceAll(RegExp(r'\s+'), ' ').trim();

String _ytId3TitleCase(String text) {
  final String t = _ytId3Collapse(text);
  if (t.isEmpty) return '';
  return t
      .split(' ')
      .map((String w) {
        if (w.isEmpty) return w;
        return w[0].toUpperCase() + w.substring(1).toLowerCase();
      })
      .join(' ');
}

/// Extrae artista y titulo del nombre limpio aprobado en la descarga.
/// Separador "Artista - Titulo" (con espacios). Sin guion: artista "Unknown".
/// Las colaboraciones (ft., feat., x, vs.) quedan dentro del artista porque
/// solo se corta en " - ".
YtId3Names ytExtractId3ArtistTitle(String cleanName) {
  String name = cleanName.trim();
  name = name.replaceAll(RegExp(r'\.mp3$', caseSensitive: false), '');
  name = name.replaceAll(RegExp(r'[\\/:*?"<>|]'), '');
  name = name.replaceAll('_', ' ');
  name = _ytId3Collapse(name);

  final List<String> parts = name.split(RegExp(r'\s+-\s+'));
  String artist = 'Unknown';
  String title = name;
  if (parts.length >= 2 &&
      parts.first.trim().isNotEmpty &&
      parts.sublist(1).join(' - ').trim().isNotEmpty) {
    artist = parts.first.trim();
    title = parts.sublist(1).join(' - ').trim();
  }
  artist = _ytId3TitleCase(artist);
  title = _ytId3TitleCase(title).replaceAll(RegExp(r'[.\-_]+$'), '');
  if (artist.isEmpty) artist = 'Unknown';

  final String stem = artist != 'Unknown' ? '$artist - $title' : title;
  return YtId3Names(artist: artist, title: title, fileStem: stem);
}

typedef YtProcessMetadataFn = Future<List<String>> Function(String inputPath);

String _ytJoinPath(String dir, String name) {
  final String sep = dir.contains('\\') ? '\\' : Platform.pathSeparator;
  return '$dir$sep$name';
}

/// Etiqueta [tempMp3Path] (temporal, antes de moverlo al destino) con
/// TIT2/TPE1 usando [processMetadata]. Solo en AppEdition.personal.
/// Nunca lanza: si algo falla devuelve la ruta del MP3 que siga existiendo,
/// para que un error de etiquetado no aborte una descarga valida.
/// processMetadata puede renombrar el archivo; se sigue el nombre devuelto.
Future<String> ytTagPersonalMp3BeforeInstall({
  required String tempMp3Path,
  required String cleanName,
  required YtProcessMetadataFn processMetadata,
  AppEdition? edition,
}) async {
  if (!ytPersonalHardeningAllowed(edition)) {
    return tempMp3Path;
  }
  String current = tempMp3Path;
  try {
    if (ytPathTouchesRegenial(tempMp3Path)) {
      return tempMp3Path;
    }
    final File src = File(tempMp3Path);
    if (!src.existsSync()) {
      return tempMp3Path;
    }
    final YtId3Names names = ytExtractId3ArtistTitle(cleanName);
    String tagName = '${names.fileStem}.mp3'
        .replaceAll(RegExp(r'[\\/:*?"<>|]'), '')
        .trim();
    if (names.fileStem.isEmpty || tagName == '.mp3') {
      tagName = src.uri.pathSegments.last;
    }

    final String parent = src.parent.path;
    String workParent = parent;
    String tagPath = _ytJoinPath(parent, tagName);
    final bool samePath = tagPath.toLowerCase() == tempMp3Path.toLowerCase();
    if (!samePath && File(tagPath).existsSync()) {
      final Directory sub = Directory(
        _ytJoinPath(
          parent,
          'gatomix_yt_id3_${DateTime.now().microsecondsSinceEpoch}',
        ),
      );
      sub.createSync(recursive: true);
      workParent = sub.path;
      tagPath = _ytJoinPath(workParent, tagName);
    }
    if (ytPathTouchesRegenial(tagPath)) {
      return tempMp3Path;
    }
    if (tagPath.toLowerCase() != tempMp3Path.toLowerCase()) {
      src.renameSync(tagPath);
      current = tagPath;
    } else {
      tagPath = tempMp3Path;
      current = tempMp3Path;
    }

    final List<String> out = await processMetadata(tagPath);
    if (out.isNotEmpty && out.first.trim().isNotEmpty) {
      final String renamed = _ytJoinPath(workParent, out.first.trim());
      if (File(renamed).existsSync()) {
        return renamed;
      }
    }
    if (File(tagPath).existsSync()) return tagPath;
    if (File(tempMp3Path).existsSync()) return tempMp3Path;
    return current;
  } catch (e) {
    if (File(current).existsSync()) return current;
    if (File(tempMp3Path).existsSync()) return tempMp3Path;
    return current;
  }
}
