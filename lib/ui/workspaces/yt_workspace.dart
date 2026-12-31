import 'dart:async';
import 'dart:io';

import 'package:flutter/services.dart';
import 'package:gatomix/core/yt_chunked_download.dart';
import 'package:gatomix/core/master_profile.dart';
import 'package:gatomix/services/karaoke_engine.dart';
import 'package:gatomix/services/master_track.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:youtube_explode_dart/youtube_explode_dart.dart';
import 'package:file_selector/file_selector.dart';
import 'package:media_kit/media_kit.dart';

import '../../core/gatomix_store.dart';
import '../../core/lyric_match.dart';
import '../../core/lrc_timeline.dart';
import '../../core/net/safe_download.dart';
import '../../core/splice_retry.dart';
import '../../core/edition/app_edition.dart';
import '../../core/yt/yt_personal_hardening.dart';
import '../../core/yt/yt_encoding_progress.dart';
import '../../features/descargas_yt/yt_encoding_progress_panel.dart';
import '../../core/folder_router.dart';
import '../../services/smart_discovery_service.dart' show discoveryFreePath;
import '../../core/track_name_clean.dart';

import 'package:gatomix/src/rust/api/core_dsp.dart' as rust_dsp;
import 'package:gatomix/src/rust/api/core_metadata.dart' as rust_meta;

import '../../providers/nlp_provider.dart';
import '../../services/lyric_retry_queue.dart';
import '../../providers/dsp_provider.dart';
import '../../providers/db_provider.dart';

/// Bitrate de la transcodificación AAC→MP3. Una fuente de 128 no se infla a 320.
/// 3.2.32: temporal crudo unico por video (antes `raw_vr_audio.m4a` fijo:
/// dos descargas seguidas podian compartirlo).
String ytRawTempPath(String tempDir, String videoId) {
  final String safe = videoId.replaceAll(RegExp(r'[^A-Za-z0-9_-]'), '_');
  return '$tempDir${Platform.pathSeparator}raw_$safe.m4a';
}

int mp3KbpsForSource(int sourceKbps) {
  if (sourceKbps <= 0) return 192;
  if (sourceKbps <= 160) return 192;
  if (sourceKbps >= 256) return 320;
  return 256;
}

/// Letra bajada por la app. `[gmx_manual:1]` se queda manual y no se desplaza.
bool ytLyricCountsAsAuto(String content) =>
    content.trim().isNotEmpty && !lrcIsManual(content);

void registerYtAutoLyric(String lrcPath) {
  final File f = File(lrcPath);
  if (!f.existsSync()) return;
  if (!ytLyricCountsAsAuto(f.readAsStringSync())) return;
  final Map<String, dynamic> map = readLyricsAuto(f.parent.path);
  map[f.uri.pathSegments.last] = f.lengthSync();
  writeLyricsAuto(f.parent.path, map);
}

/// Mueve [src] a [dst]. En el mismo volumen basta `rename`. Si el sistema
/// responde `FileSystemException` (EXDEV al salir de `systemTemp` en Android),
/// copia y borra el origen.
const MethodChannel ytNewPipeChannel = MethodChannel('gatomix/newpipe');
const EventChannel ytNewPipeProgress = EventChannel('gatomix/newpipe/progress');

const Duration ytPreviewTimeout = Duration(seconds: 15);

String ytPreviewFailureText(Object error) {
  final String raw;
  if (error is PlatformException) {
    final String? message = error.message;
    raw = (message == null || message.isEmpty) ? error.code : message;
  } else {
    raw = error.toString().replaceAll('Exception: ', '').split('\n').first;
  }
  return 'No se pudo cargar la vista previa: $raw';
}

/// Solo pruebas: fuerza la edicion para validar la compuerta de YouTube.
/// Null = usar [AppEdition.current] (produccion).
@visibleForTesting
AppEdition? debugYtEdition;

/// true si las descargas/busquedas de YouTube estan permitidas en la edicion activa.
bool ytDownloadsAllowed() =>
    (debugYtEdition ?? AppEdition.current).allowYtDownloads;

const String _ytStoreDisabledMsg =
    'Descargas de YouTube desactivadas en edicion store.';

Future<String> ytNewPipeAudioUrl(String videoId) async {
  if (!ytDownloadsAllowed()) {
    throw UnsupportedError(_ytStoreDisabledMsg);
  }
  final Object? raw = await ytNewPipeChannel.invokeMethod('getAudioUrl', {
    'videoId': videoId,
  });
  if (raw is! Map) {
    throw Exception('NewPipe no devolvió la URL de audio');
  }
  final Object? url = raw['url'];
  if (url is! String || url.isEmpty) {
    throw Exception('NewPipe no devolvió la URL de audio');
  }
  return url;
}

Future<void> ytNewPipeDownload({
  required String videoId,
  required String destPath,
  void Function(int done, int total)? onProgress,
}) async {
  if (!ytDownloadsAllowed()) {
    throw UnsupportedError(_ytStoreDisabledMsg);
  }
  StreamSubscription<dynamic>? sub;
  if (onProgress != null) {
    sub = ytNewPipeProgress.receiveBroadcastStream().listen((Object? event) {
      if (event is! Map) return;
      final int done = (event['done'] as num?)?.toInt() ?? 0;
      final int total = (event['total'] as num?)?.toInt() ?? 0;
      if (total > 0) onProgress(done, total);
    });
  }
  try {
    await ytNewPipeChannel.invokeMethod('download', {
      'videoId': videoId,
      'destPath': destPath,
    });
  } finally {
    await sub?.cancel();
  }
}

void moveFile(
  String src,
  String dst, {
  void Function(String src, String dst)? rename,
}) {
  try {
    if (rename != null) {
      rename(src, dst);
    } else {
      File(src).renameSync(dst);
    }
  } on FileSystemException {
    final File out = File(dst);
    if (out.existsSync()) out.deleteSync();
    File(src).copySync(dst);
    final File from = File(src);
    if (from.existsSync()) from.deleteSync();
  }
}

// =====================================================================
// MÓDULO 2: BÚSQUEDA, EXTRACCIÓN Y AUTO-MASTER YT
// =====================================================================
class YoutubeSearchAndDownloadWorkspace extends ConsumerStatefulWidget {
  const YoutubeSearchAndDownloadWorkspace({super.key});

  @override
  ConsumerState<YoutubeSearchAndDownloadWorkspace> createState() =>
      _YoutubeSearchAndDownloadWorkspaceState();
}

class _YoutubeSearchAndDownloadWorkspaceState
    extends ConsumerState<YoutubeSearchAndDownloadWorkspace> {
  final TextEditingController _searchController = TextEditingController();
  final YoutubeExplode _yt = YoutubeExplode();

  List<Video> _results = [];
  bool _isProcessing = false;
  String _statusText =
      "Sistemas en línea. Busca un artista o pega URL directa.";

  // Controles de I/O y Pipeline
  String _selectedFolderPath = '';
  bool _autoMasterize = true;

  // 3.2.34: destino "Automatico" (ReGenial por artista/genero) por defecto;
  // la carpeta a mano se recuerda. Descargas queda como bandeja de trabajo.
  bool _autoDest = true;
  String _stagingPath = '';

  // 🛠️ INYECCIÓN: Motor de Streaming para Preview
  // #23A: se crea en initState (el host de pruebas no usa media_kit).
  late final Player _previewPlayer;
  String? _previewingVideoId;
  bool _isPreviewLoading = false;
  bool _isPreviewPlaying = false;
  YtCancelToken? _activeYtCancel;

  // #23A: panel de progreso, bloqueo de entrada y cancelacion del flujo YT.
  bool _ytFlowActive = false;
  bool _ytCancelRequested = false;
  String _ytStage = kYtStageDownloading;
  DateTime? _ytStageStarted;
  Timer? _ytTicker;
  int _ytInputDurationMs = 0;
  int _ytEncodeKbps = 0;
  String? _ytEncodeOut;
  int? _ytPartBytes;
  double? _ytDownloadFraction;
  String? _ytSavedPath;
  bool _ytSavedToRegenial = false;
  bool _ytPipelineFailed = false;

  /// Solo pruebas: el host de prueba no toca carpetas ni media_kit.
  bool get debugSkipYtBoot => false;

  @override
  void initState() {
    super.initState();
    if (debugSkipYtBoot) return;
    _previewPlayer = Player();
    _initDefaultPath();

    _previewPlayer.stream.playing.listen((playing) {
      if (mounted) {
        setState(() {
          _isPreviewPlaying = playing;
        });
      }
    });
  }

  @override
  void dispose() {
    _searchController.dispose();
    _yt.close();
    _activeYtCancel?.cancel();
    _activeYtCancel = null;
    _ytTicker?.cancel();
    _ytTicker = null;
    if (!debugSkipYtBoot) _previewPlayer.dispose();
    super.dispose();
  }

  void _initDefaultPath() {
    String baseMusicPath = '';
    if (Platform.isWindows) {
      final userProfile = Platform.environment['USERPROFILE'];
      baseMusicPath = userProfile != null
          ? '$userProfile\\Music\\Descargas'
          : 'C:\\Music\\Descargas';
    } else if (Platform.isMacOS || Platform.isLinux) {
      baseMusicPath = '${Platform.environment['HOME']}/Music/Descargas';
    } else {
      baseMusicPath = '/storage/emulated/0/Music/Descargas';
    }

    final baseDir = Directory(baseMusicPath);
    var status = _statusText;
    try {
      if (!baseDir.existsSync()) {
        baseDir.createSync(recursive: true);
      }
    } catch (e) {
      if (Platform.isAndroid || Platform.isIOS) {
        status = 'No se pudo crear la carpeta de descargas: $e';
      } else {
        rethrow;
      }
    }

    final YtDestination saved = loadYtDestination();
    setState(() {
      _stagingPath = baseDir.path;
      _autoDest = saved.auto || saved.folder.isEmpty;
      _selectedFolderPath = !_autoDest && Directory(saved.folder).existsSync()
          ? saved.folder
          : baseDir.path;
      if (!_autoDest && _selectedFolderPath == baseDir.path) _autoDest = true;
      _statusText = status;
    });
  }

  /// 3.2.34: Automatico o una carpeta a mano (se recuerda).
  Future<void> _chooseDestination() async {
    final String? pick = await showDialog<String>(
      context: context,
      builder: (BuildContext ctx) => SimpleDialog(
        title: const Text('Destino de las descargas'),
        children: <Widget>[
          SimpleDialogOption(
            onPressed: () => Navigator.pop(ctx, 'auto'),
            child: const Text('Automático (carpeta de ReGenial)'),
          ),
          SimpleDialogOption(
            onPressed: () => Navigator.pop(ctx, 'manual'),
            child: const Text('Elegir carpeta...'),
          ),
        ],
      ),
    );
    if (pick == 'auto') {
      setState(() {
        _autoDest = true;
        _selectedFolderPath = _stagingPath;
      });
      saveYtDestination(const YtDestination(true, ''));
    } else if (pick == 'manual') {
      await _showFolderSelectionDialog();
    }
  }

  Future<void> _showFolderSelectionDialog() async {
    try {
      final String? selectedDirectory = await getDirectoryPath(
        confirmButtonText: 'Seleccionar Carpeta',
      );

      if (selectedDirectory != null) {
        setState(() {
          _selectedFolderPath = selectedDirectory;
          _autoDest = false;
        });
        saveYtDestination(YtDestination(false, selectedDirectory));
      }
    } catch (e) {
      debugPrint("🔴 Error invocando el explorador nativo: $e");
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text(
              '🔴 Fallo al abrir el explorador de archivos nativo: $e',
            ),
            backgroundColor: Colors.redAccent,
          ),
        );
      }
    }
  }

  // ---------------------------------------------------------
  // 🛠️ MÓDULO DE TELEMETRÍA Y COMPENSACIÓN VECTORIAL
  // ---------------------------------------------------------

  Future<String> _resolveBinary(String name) async {
    if (Platform.isAndroid || Platform.isIOS) return name;
    if (Platform.isMacOS || Platform.isLinux) {
      if (File('/opt/homebrew/bin/$name').existsSync()) {
        return '/opt/homebrew/bin/$name';
      }
      if (File('/usr/local/bin/$name').existsSync()) {
        return '/usr/local/bin/$name';
      }
      return name;
    }

    final exeName = '$name.exe';
    final projectDir = Directory.current.path;
    final exeDir = File(Platform.resolvedExecutable).parent.path;
    final tempDir = Directory.systemTemp.path;

    final List<String> searchPaths = [
      '$projectDir\\$exeName',
      '$exeDir\\$exeName',
      '$projectDir\\windows\\$exeName',
      '$tempDir\\$exeName',
    ];

    for (final path in searchPaths) {
      if (File(path).existsSync()) return path;
    }

    if (name == 'yt-dlp') {
      if (!ytDownloadsAllowed()) {
        throw UnsupportedError(_ytStoreDisabledMsg);
      }
      final targetPath = '$tempDir\\$exeName';
      setState(() => _statusText = "Descargando yt-dlp.exe (Setup inicial)...");
      await downloadFileRobust(
        'https://github.com/yt-dlp/yt-dlp/releases/latest/download/yt-dlp.exe',
        targetPath,
      );
      return targetPath;
    }

    throw Exception(
      "🛑 FALTA BINARIO: No se encontró '$exeName'.\n"
      "👉 Por favor, pega '$exeName' en la raíz de tu proyecto:\n$projectDir",
    );
  }

  // ignore: unused_element
  Future<int> _getAudioDurationMs(String path) async {
    try {
      // Rust/symphonia: sin ffprobe, igual en las 4 plataformas.
      return (await rust_dsp.exactDurationMs(inputPath: path)).toInt();
    } catch (_) {
      return 0;
    }
  }

  String _ytStageLabel(String stage) {
    switch (stage) {
      case 'METADATA_CLEANUP':
        return '⚙️ Arreglando el nombre...';
      case 'LYRICS':
        return '📝 Bajando y confirmando la letra...';
      case 'DSP_ANALYSIS':
        return '🔊 Quitando silencios, BPM y −14 LUFS...';
      case 'WATERMARK_ID3':
        return '🔐 Guardando marcas...';
      default:
        return '⚙️ Masterizando...';
    }
  }

  // El pipeline desplaza con los ms exactos de Rust (MasterTrack).
  // ignore: unused_element
  Future<void> _offsetLrcTimeline(String lrcPath, int trimmedMs) async {
    final file = File(lrcPath);
    if (!file.existsSync() || trimmedMs <= 0) return;

    try {
      final lines = await file.readAsLines();
      final regex = RegExp(r'\[(\d{2}):(\d{2})\.(\d{2,3})\](.*)');
      final newLines = <String>[];

      for (var line in lines) {
        final match = regex.firstMatch(line);
        if (match != null) {
          final min = int.parse(match.group(1)!);
          final sec = int.parse(match.group(2)!);
          int ms = int.parse(match.group(3)!);
          if (match.group(3)!.length == 2) ms *= 10;

          int totalMs = (min * 60000) + (sec * 1000) + ms - trimmedMs;
          if (totalMs < 0) totalMs = 0;

          final newMin = (totalMs ~/ 60000).toString().padLeft(2, '0');
          final newSec = ((totalMs % 60000) ~/ 1000).toString().padLeft(2, '0');
          final newMs = ((totalMs % 1000) ~/ 10).toString().padLeft(2, '0');
          final text = match.group(4)!;

          newLines.add('[$newMin:$newSec.$newMs]$text');
        } else {
          newLines.add(line);
        }
      }
      await file.writeAsString(newLines.join('\n'));
      debugPrint("✅ Vector LRC compensado en -$trimmedMs ms.");
    } catch (e) {
      debugPrint("🔴 Error realineando LRC: $e");
    }
  }

  // 🛠️ FIX ARQUITECTÓNICO: Control de estado seguro para media_kit (Anti-Deadlock)
  // #23A: progreso, bloqueo y cancelacion del flujo de descarga YT.
  bool get _ytInputLocked => _isProcessing || _ytFlowActive;

  void _ytBeginFlow() {
    _ytCancelRequested = false;
    _ytFlowActive = true;
    _ytStage = kYtStageDownloading;
    _ytStageStarted = DateTime.now();
    _ytInputDurationMs = 0;
    _ytEncodeKbps = 0;
    _ytEncodeOut = null;
    _ytPartBytes = null;
    _ytDownloadFraction = null;
    _ytSavedPath = null;
    _ytSavedToRegenial = false;
    _ytPipelineFailed = false;
    _ytTicker?.cancel();
    _ytTicker = Timer.periodic(const Duration(milliseconds: 500), (_) {
      if (!mounted || !_ytFlowActive) return;
      final String? out = _ytEncodeOut;
      final int? bytes = out == null ? null : ytReadRustPartBytes(out);
      setState(() => _ytPartBytes = bytes);
    });
  }

  void _ytEndFlow() {
    _ytTicker?.cancel();
    _ytTicker = null;
    _ytFlowActive = false;
    _ytEncodeOut = null;
    _ytPartBytes = null;
  }

  void _ytSetStage(String stage) {
    if (_ytStage == stage) return;
    _ytStage = stage;
    _ytStageStarted = DateTime.now();
    if (stage != kYtStageEncoding) _ytPartBytes = null;
  }

  void _ytCancelFlow() {
    if (!_ytFlowActive || _ytCancelRequested) return;
    _ytCancelRequested = true;
    // Descarga de escritorio: mata yt-dlp. En la fase Rust no se puede
    // cortar: se descarta el resultado cuando Rust termina.
    _activeYtCancel?.cancel();
    _ytStage = kYtStageCancelling;
    if (mounted) {
      setState(
        () => _statusText =
            "Cancelando... se descarta al terminar la etapa en curso.",
      );
    }
  }

  void _ytThrowIfCancelled() {
    if (_ytCancelRequested) throw const _YtFlowCancelled();
  }

  static void _ytDeleteQuiet(String path) {
    try {
      if (File(path).existsSync()) File(path).deleteSync();
    } catch (_) {}
  }

  /// Borra el MP3 de ESTA descarga (y su .lrc) si quedo fuera de ReGenial.
  void _ytDiscardSaved() {
    final String? p = _ytSavedPath;
    if (p == null || _ytSavedToRegenial) return;
    _ytDeleteQuiet(p);
    _ytDeleteQuiet(
      p.replaceAll(RegExp(r'\.mp3$', caseSensitive: false), '.lrc'),
    );
    _ytSavedPath = null;
  }

  Duration get _ytStageElapsed {
    final DateTime? s = _ytStageStarted;
    if (s == null) return Duration.zero;
    final Duration d = DateTime.now().difference(s);
    return d.isNegative ? Duration.zero : d;
  }

  double? get _ytPanelProgress {
    if (_ytStage == kYtStageEncoding) {
      return ytPartFraction(
        partBytes: _ytPartBytes,
        inputDurationMs: _ytInputDurationMs,
        bitrateKbps: _ytEncodeKbps,
      );
    }
    if (_ytStage == kYtStageDownloading) return _ytDownloadFraction;
    return null;
  }

  String? get _ytPanelEta {
    if (_ytCancelRequested || _ytInputDurationMs <= 0) return null;
    final double factor = _ytStage == kYtStagePost
        ? kYtPostDurationFactor
        : kYtEncodeDurationFactor;
    final int? ms = ytApproxEtaMs(
      inputDurationMs: _ytInputDurationMs,
      elapsed: _ytStageElapsed,
      fraction: _ytStage == kYtStageEncoding ? _ytPanelProgress : null,
      factor: factor,
    );
    if (ms == null) return null;
    return ytFormatMmSs(Duration(milliseconds: ms));
  }

  Widget _ytProgressPanel() => YtEncodingProgressPanel(
    stage: _ytCancelRequested ? kYtStageCancelling : _ytStage,
    elapsedLabel: ytFormatMmSs(_ytStageElapsed),
    etaLabel: _ytPanelEta,
    progress: _ytPanelProgress,
    cancelling: _ytCancelRequested,
    onCancel: _ytCancelFlow,
  );

  Future<void> _handleInput(String input) async {
    if (!ytDownloadsAllowed()) {
      setState(() => _statusText = _ytStoreDisabledMsg);
      return;
    }
    if (_ytInputLocked) return;

    if (_previewingVideoId != null) {
      try {
        await _previewPlayer.stop();
      } catch (_) {}
      setState(() {
        _previewingVideoId = null;
        _isPreviewPlaying = false;
      });
    }

    if (input.isEmpty) return;
    if (input.startsWith('http')) {
      await _executeDirectDownload(input);
    } else {
      await _executeSearch(input);
    }
  }

  Future<void> _executeSearch(String query) async {
    if (!ytDownloadsAllowed()) {
      setState(() => _statusText = _ytStoreDisabledMsg);
      return;
    }
    setState(() {
      _isProcessing = true;
      _statusText = "Buscando '$query' en los servidores de YouTube...";
      _results.clear();
    });

    try {
      final searchResult = await _yt.search.search('$query official audio');
      setState(() {
        _results = searchResult.take(15).toList();
        _statusText = "Resultados listos. Clic en 'Ingestar' para descargar.";
      });
    } catch (e) {
      setState(() => _statusText = "🔴 ERROR de Búsqueda: $e");
    } finally {
      setState(() => _isProcessing = false);
    }
  }

  Future<void> _togglePreview(String videoId) async {
    if (!ytDownloadsAllowed()) {
      setState(() => _statusText = _ytStoreDisabledMsg);
      return;
    }
    if (_previewingVideoId == videoId) {
      if (_isPreviewPlaying) {
        await _previewPlayer.pause();
      } else {
        await _previewPlayer.play();
      }
      return;
    }

    if (_previewingVideoId != null) {
      try {
        await _previewPlayer.stop();
      } catch (_) {}
    }

    final bool mobilePreview = Platform.isAndroid || Platform.isIOS;
    setState(() {
      _previewingVideoId = videoId;
      _isPreviewLoading = true;
      if (mobilePreview) {
        _statusText = 'Cargando vista previa…';
      }
    });

    try {
      final ytdlpPath = await _resolveBinary('yt-dlp');
      final targetUrl = 'https://youtube.com/watch?v=$videoId';

      Future<void> openPreview() async {
        // 🛠️ FIX ARQUITECTÓNICO: Extracción estricta sin advertencias de consola
        String directStreamUrl;
        if (Platform.isAndroid) {
          directStreamUrl = await ytNewPipeAudioUrl(videoId);
        } else if (Platform.isIOS) {
          // iOS: sin binarios; la URL directa sale de youtube_explode_dart.
          final manifest = await _yt.videos.streamsClient.getManifest(
            VideoId(videoId),
          );
          directStreamUrl = manifest.audioOnly
              .withHighestBitrate()
              .url
              .toString();
        } else {
          final String binDir = File(ytdlpPath).parent.path;
          final String? denoPath = ytResolveDenoExecutable(
            appDataDir: binDir,
            isWindows: Platform.pathSeparator == '\\',
          );
          final YtCookieConfig cookieCfg = YtCookieConfig(
            cookiesFilePath: ytDefaultCookiesFilePath(binDir),
          );
          final List<String> previewArgs = ytDlpPersonalPreviewArgs(
            url: targetUrl,
            denoPath: denoPath,
            cookies: cookieCfg,
            edition: debugYtEdition ?? AppEdition.current,
          );
          final YtManagedProcessResult process = await ytRunManagedProcess(
            startProcess: () async =>
                IoYtProcessHandle(await Process.start(ytdlpPath, previewArgs)),
            timeout: ytPreviewTimeout,
          );

          if (process.exitCode != 0) {
            final YtStderrDiagnosis diag = ytDiagnoseStderr(process.stderr);
            if (diag.kind == YtStderrFailureKind.rateLimit429 ||
                diag.kind == YtStderrFailureKind.botCheck) {
              throw Exception(diag.userMessage);
            }
            throw Exception("yt-dlp: ${process.stderr.trim()}");
          }

          // Filtramos la basura y nos quedamos solo con la línea HTTP
          final outputLines = process.stdout.trim().split('\n');
          directStreamUrl = outputLines.lastWhere(
            (line) => line.trim().startsWith('http'),
            orElse: () => '',
          );

          if (directStreamUrl.isEmpty) {
            throw Exception(
              "No se extrajo una URL válida. Salida: ${process.stdout}",
            );
          }
        }

        // 🛠️ INYECCIÓN: Disfrazamos al motor nativo como si fuera Google Chrome
        // Esto evita el HTTP 403 Forbidden directo de los servidores de caché de YouTube
        await _previewPlayer.open(
          Media(
            directStreamUrl,
            httpHeaders: {
              'User-Agent':
                  'Mozilla/5.0 (Windows NT 10.0; Win64; x64) AppleWebKit/537.36 (KHTML, like Gecko) Chrome/120.0.0.0 Safari/537.36',
            },
          ),
          play: true,
        );
      }

      if (mobilePreview) {
        await openPreview().timeout(ytPreviewTimeout);
        if (mounted) {
          setState(
            () => _statusText =
                "Resultados listos. Clic en 'Ingestar' para descargar.",
          );
        }
      } else {
        await openPreview();
      }
    } catch (e) {
      debugPrint("🔴 [Preview Error]: $e");
      if (mounted) {
        final String shown = mobilePreview
            ? ytPreviewFailureText(e)
            : '🔴 Fallo de Preview: ${e.toString().replaceAll('Exception: ', '').split('\n').first}';
        if (mobilePreview) {
          setState(() => _statusText = shown);
        }
        // Ahora sí imprimiremos en pantalla la verdadera razón si falla
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text(shown), backgroundColor: Colors.redAccent),
        );
        setState(() {
          _previewingVideoId = null;
          _isPreviewPlaying = false;
        });
      }
    } finally {
      if (mounted) {
        setState(() {
          _isPreviewLoading = false;
        });
      }
    }
  }

  int _ytRefresh = 0;

  Future<void> _executeDirectDownload(String targetUrl) async {
    if (!ytDownloadsAllowed()) {
      setState(() => _statusText = _ytStoreDisabledMsg);
      return;
    }
    // 🛠️ FIX ARQUITECTÓNICO: Detener preview de forma segura antes del I/O
    if (_previewingVideoId != null) {
      try {
        await _previewPlayer.stop();
      } catch (_) {}
      setState(() {
        _previewingVideoId = null;
        _isPreviewPlaying = false;
      });
    }

    if (_selectedFolderPath.isEmpty) {
      setState(
        () => _statusText =
            "🔴 ERROR: Selecciona una carpeta de destino primero.",
      );
      return;
    }

    setState(() {
      _isProcessing = true;
      _ytBeginFlow();
      _statusText = "Iniciando motor híbrido (Extracción + MP3 Rust)...";
    });

    String? rawToClean;
    String? tempM4aToClean;
    String? tempMp3ToClean;
    String? tempLrcToClean;
    try {
      final ytdlpPath = await _resolveBinary('yt-dlp');
      final downloadPath = _selectedFolderPath;
      if (!Directory(downloadPath).existsSync()) {
        Directory(downloadPath).createSync(recursive: true);
      }

      setState(
        () => _statusText = "Resolviendo manifiesto para nombrar archivo...",
      );
      final videoId = VideoId(targetUrl);
      var npKbps = 0;
      final String trackStem;
      if (Platform.isAndroid) {
        final Object? raw = await ytNewPipeChannel.invokeMethod('getAudioUrl', {
          'videoId': videoId.value,
        });
        if (raw is! Map) {
          throw Exception('NewPipe no devolvió la URL de audio');
        }
        final Object? title = raw['title'];
        if (title is! String || title.trim().isEmpty) {
          throw Exception('NewPipe no devolvió el título');
        }
        final Object? br = raw['averageBitrate'];
        if (br is num) npKbps = br.round();
        trackStem = ytTitleToStem(title);
      } else {
        final video = await _yt.videos.get(videoId);
        trackStem = ytTitleToStem(video.title);
      }

      final tempDir = Directory.systemTemp;
      final String sep = Platform.pathSeparator;
      // 3.2.32: temporales unicos por video (antes raw_vr_audio.m4a fijo y
      // compartido entre descargas); se borran al terminar o fallar.
      final tempRawPath = ytRawTempPath(tempDir.path, videoId.value);
      rawToClean = tempRawPath;
      final tempM4aPath = '${tempDir.path}$sep$trackStem.${videoId.value}.m4a';
      final tempMp3Path = '${tempDir.path}$sep$trackStem.${videoId.value}.mp3';
      final tempLrcPath = '${tempDir.path}$sep$trackStem.lrc';
      tempM4aToClean = tempM4aPath;
      tempMp3ToClean = tempMp3Path;
      tempLrcToClean = tempLrcPath;

      // 3.2.33: bajar la fuente es reutilizable: si el MP3 sale empalmado se
      // borra todo y se vuelve a bajar (retryOnSplice), sin avisos.
      Future<int> fetchRaw() async {
        if (File(tempRawPath).existsSync()) File(tempRawPath).deleteSync();
        if (File(tempM4aPath).existsSync()) File(tempM4aPath).deleteSync();

        setState(
          () => _statusText = "Descargando stream crudo de máxima calidad...",
        );

        int sourceKbps = 0;
        if (Platform.isAndroid) {
          await ytNewPipeDownload(
            videoId: videoId.value,
            destPath: tempRawPath,
            onProgress: (done, t) {
              if (!mounted) return;
              setState(
                () {
                  if (t > 0) _ytDownloadFraction = done / t;
                  _statusText =
                      "Descargando audio... ${(done * 100 / t).floor()}% "
                      "(${(done / 1048576).toStringAsFixed(1)} de "
                      "${(t / 1048576).toStringAsFixed(1)} MB)";
                },
              );
            },
          );
          if (!File(tempRawPath).existsSync() ||
              File(tempRawPath).lengthSync() == 0) {
            throw Exception("Fallo al bajar el audio (archivo vacío).");
          }
          sourceKbps = npKbps;
        } else if (Platform.isIOS) {
          // iOS: no se pueden ejecutar binarios (yt-dlp → "permission
          // denied"). Se baja el AAC/M4A con youtube_explode_dart.
          final manifest = await _yt.videos.streamsClient.getManifest(videoId);
          final m4a = manifest.audioOnly
              .where((s) => s.container == StreamContainer.mp4)
              .toList();
          if (m4a.isEmpty) {
            throw Exception("Sin stream AAC/M4A disponible para este video.");
          }
          m4a.sort((a, b) => b.bitrate.compareTo(a.bitrate));
          sourceKbps = (m4a.first.bitrate.bitsPerSecond / 1000).round();
          // 1.0.14: por trozos en paralelo (como yt-dlp) con timeout y
          // reintentos; la petición única de youtube_explode la estrangula
          // YouTube y en Android tardaba >10 min sin progreso.
          final best = m4a.first;
          final total = best.size.totalBytes;
          // 3.1.0 no tiene `YoutubeApiClient.web`: el cliente WEB es `safari`.
          // Orden de reintento tras un 403 a mitad: androidVr, ios, tv.
          // Tope: 3 clientes. El trozo ya bajado no se vuelve a pedir.
          // `ios` no es constante: no puede ir en un `const`.
          final List<List<YoutubeApiClient>> resumeClients =
              <List<YoutubeApiClient>>[
                <YoutubeApiClient>[YoutubeApiClient.androidVr],
                <YoutubeApiClient>[YoutubeApiClient.ios],
                <YoutubeApiClient>[YoutubeApiClient.tv],
              ];
          await ytChunkedDownload(
            url: best.url,
            deadline: const Duration(minutes: 3),
            totalBytes: total,
            outPath: tempRawPath,
            chunkSize: 1024 * 1024,
            maxRefreshes: resumeClients.length,
            resumeHeldRanges: true,
            refreshUrl: () async {
              if (_ytRefresh >= resumeClients.length) return null;
              final List<YoutubeApiClient> plan = resumeClients[_ytRefresh++];
              try {
                final fresh = await _yt.videos.streamsClient.getManifest(
                  videoId,
                  ytClients: plan,
                );
                for (final s in fresh.audioOnly) {
                  if (s.tag == best.tag &&
                      (s.size.totalBytes == total || s.size.totalBytes <= 0)) {
                    return s.url;
                  }
                }
                for (final s in fresh.audioOnly) {
                  if (s.container == StreamContainer.mp4 &&
                      s.size.totalBytes == total) {
                    return s.url;
                  }
                }
              } catch (_) {}
              return null;
            },
            onProgress: (done, t) {
              if (!mounted) return;
              setState(
                () {
                  if (t > 0) _ytDownloadFraction = done / t;
                  _statusText =
                      "Descargando audio... ${(done * 100 / t).floor()}% "
                      "(${(done / 1048576).toStringAsFixed(1)} de "
                      "${(t / 1048576).toStringAsFixed(1)} MB)";
                },
              );
            },
          );
          if (!File(tempRawPath).existsSync() ||
              File(tempRawPath).lengthSync() == 0) {
            throw Exception("Fallo al bajar el audio (archivo vacío).");
          }
        } else {
          final String binDir = File(ytdlpPath).parent.path;
          final String safeTmp = ytSafeTempDir(baseTempDir: tempDir.path);
          final String? denoPath = ytResolveDenoExecutable(
            appDataDir: binDir,
            isWindows: Platform.pathSeparator == '\\',
          );
          final YtCookieConfig cookieCfg = YtCookieConfig(
            cookiesFilePath: ytDefaultCookiesFilePath(binDir),
          );
          final List<String> dlArgs = ytDlpPersonalDownloadArgs(
            output: tempRawPath,
            url: targetUrl,
            tempDir: safeTmp,
            denoPath: denoPath,
            cookies: cookieCfg,
            edition: debugYtEdition ?? AppEdition.current,
          );
          final YtCancelToken cancelToken = YtCancelToken();
          _activeYtCancel = cancelToken;
          final YtManagedProcessResult res;
          try {
            res = await ytRunManagedProcess(
              startProcess: () async =>
                  IoYtProcessHandle(await Process.start(ytdlpPath, dlArgs)),
              timeout: ytDefaultDownloadTimeout,
              cancelToken: cancelToken,
            );
          } finally {
            if (identical(_activeYtCancel, cancelToken)) {
              _activeYtCancel = null;
            }
          }

          if (res.exitCode != 0) {
            final YtStderrDiagnosis diag = ytDiagnoseStderr(res.stderr);
            if (diag.kind == YtStderrFailureKind.rateLimit429 ||
                diag.kind == YtStderrFailureKind.botCheck) {
              throw Exception(diag.userMessage);
            }
            throw Exception("Fallo CLI Extractor. Traza: ${res.stderr}");
          }

          final String? reportedPath = ytParseAfterMoveFilepath(
            res.stdout,
            fileExists: (String p) => File(p).existsSync(),
          );
          final String actualRawPath =
              (reportedPath != null && File(reportedPath).existsSync())
              ? reportedPath
              : tempRawPath;
          rawToClean = actualRawPath;

          if (!File(actualRawPath).existsSync()) {
            throw Exception("Fallo CLI Extractor. Traza: ${res.stderr}");
          }
          sourceKbps = ytParseAbrFromStdout(res.stdout);
        }

        final String moveSource = rawToClean ?? tempRawPath;
        if (moveSource != tempM4aPath) {
          if (File(tempM4aPath).existsSync()) File(tempM4aPath).deleteSync();
          moveFile(moveSource, tempM4aPath);
        }
        return sourceKbps;
      }

      int sourceKbps = await fetchRaw();
      _ytThrowIfCancelled();
      _ytInputDurationMs = await _getAudioDurationMs(tempM4aPath);

      // 3.1.94: sin LRCLIB ni subtitulos de YouTube: letra local (Whisper,
      // escritorio) solo si no hay .lrc. En movil no hay letra automatica.
      if (!File(tempLrcPath).existsSync()) {
        setState(() => _statusText = "Generando letra local (Whisper)...");
        await ref
            .read(nlpWorkerProvider)
            .generateLocalLyricsOffline(tempM4aPath, lrcPath: tempLrcPath);
      }

      String prelimLrc = "";
      if (File(tempLrcPath).existsSync()) {
        prelimLrc = File(tempLrcPath).readAsStringSync();
      }

      if (!mounted) return;
      _ytThrowIfCancelled();
      final result = await showDialog<Map<String, String>>(
        context: context,
        barrierDismissible: false,
        builder: (ctx) => PreIngestModal(
          initialTitle: trackStem,
          initialLrc: prelimLrc,
          audioPath: tempM4aPath,
        ),
      );

      if (result == null) {
        try {
          if (File(tempM4aPath).existsSync()) File(tempM4aPath).deleteSync();
          if (File(tempMp3Path).existsSync()) File(tempMp3Path).deleteSync();
          if (File(tempLrcPath).existsSync()) File(tempLrcPath).deleteSync();
        } catch (_) {}
        setState(() => _statusText = "Descarga descartada por el usuario.");
        return;
      }

      _ytThrowIfCancelled();
      _ytEncodeOut = tempMp3Path;
      _ytEncodeKbps = mp3KbpsForSource(sourceKbps);
      _ytSetStage(kYtStageEncoding);
      setState(
        () => _statusText =
            "Codificando a MP3 ${mp3KbpsForSource(sourceKbps)}k (motor Rust/LAME)...",
      );
      // 3.2.33: el motor rechaza un MP3 empalmado (duracion o detector); se
      // borra, se baja de nuevo y se recodifica (max. 2 veces), sin avisos.
      try {
        await retryOnSplice<void>(
          run: () async {
            _ytThrowIfCancelled();
            await rust_dsp.encodeToMp3(
              inputPath: tempM4aPath,
              outputPath: tempMp3Path,
              bitrateKbps: mp3KbpsForSource(sourceKbps),
              master: _autoMasterize,
            );
            // Cancelado durante la codificacion: se descarta al volver Rust.
            _ytThrowIfCancelled();
          },
          redo: (int attempt) async {
            // Cancelado: no se vuelve a bajar ni a recodificar.
            _ytThrowIfCancelled();
            debugPrint('[EMPALME] reintento $attempt: ${videoId.value}');
            for (final String p in <String>[tempMp3Path, tempM4aPath]) {
              try {
                if (File(p).existsSync()) File(p).deleteSync();
              } catch (_) {}
            }
            sourceKbps = await fetchRaw();
          },
        );
      } catch (e) {
        if (e is _YtFlowCancelled) rethrow;
        if (!isSpliceError(e)) throw Exception("Fallo en el codificador MP3: $e");
        // Agotado: no se instala nada; una linea discreta y el registro.
        logSpliceEvent('YT ${videoId.value} $trackStem', e);
        for (final String p in <String>[tempMp3Path, tempM4aPath, tempLrcPath]) {
          try {
            if (File(p).existsSync()) File(p).deleteSync();
          } catch (_) {}
        }
        if (mounted) {
          setState(
            () => _statusText =
                "No instalada: $trackStem (empalme persistente, ver gatomix_empalmes.log)",
          );
        }
        return;
      }
      try {
        if (File(tempM4aPath).existsSync()) File(tempM4aPath).deleteSync();
      } catch (_) {}

      _ytThrowIfCancelled();
      setState(() => _statusText = "Inyectando archivo final al destino...");
      final cleanName = result['fileName']!
          .replaceAll(RegExp(r'[\\/:*?"<>|]'), '')
          .trim();
      final finalLrcContent = result['lrcContent']!;

      // 3.2.34: nunca pisa un archivo existente (antes se sobrescribia).
      final bool routeAfter = _autoDest;
      final String workDir = routeAfter && _stagingPath.isNotEmpty
          ? _stagingPath
          : downloadPath;
      final finalMp3Path = discoveryFreePath(workDir, cleanName);
      final finalLrcPath = finalMp3Path.replaceAll(
        RegExp(r'\.mp3$', caseSensitive: false),
        '.lrc',
      );

      // YT-PERSONAL-ID3-NO-FFMPEG: TIT2/TPE1 con processMetadata (Rust/id3)
      // sobre el MP3 temporal, despues de encodeToMp3 (que ya aplico el
      // master si _autoMasterize) y ANTES de moverlo al destino. Solo
      // AppEdition.personal. No fatal: un fallo de etiquetado nunca aborta
      // una descarga valida. Nunca escribe dentro de ReGenial.
      String mp3ToInstall = tempMp3Path;
      if (ytPersonalHardeningAllowed(debugYtEdition ?? AppEdition.current)) {
        try {
          mp3ToInstall = await ytTagPersonalMp3BeforeInstall(
            tempMp3Path: tempMp3Path,
            cleanName: cleanName,
            edition: debugYtEdition ?? AppEdition.current,
            processMetadata: (String inputPath) =>
                rust_meta.processMetadata(inputPath: inputPath),
          );
        } catch (e) {
          debugPrint('[YT-ID3] etiquetado omitido (no fatal): $e');
        }
      }
      if (!File(mp3ToInstall).existsSync() && File(tempMp3Path).existsSync()) {
        mp3ToInstall = tempMp3Path;
      }

      _ytThrowIfCancelled();
      moveFile(mp3ToInstall, finalMp3Path);
      _ytSavedPath = finalMp3Path;
      String lrcNote = '';
      try {
        if (finalLrcContent.trim().isNotEmpty) {
          File(finalLrcPath).writeAsStringSync(finalLrcContent);
          registerYtAutoLyric(finalLrcPath);
        } else {
          if (File(finalLrcPath).existsSync()) File(finalLrcPath).deleteSync();
        }
      } catch (e) {
        if (Platform.isAndroid || Platform.isIOS) {
          lrcNote = 'No se pudo escribir la letra (.lrc): $e';
        } else {
          rethrow;
        }
      }

      try {
        if (File(tempLrcPath).existsSync()) File(tempLrcPath).deleteSync();
      } catch (_) {}

      _searchController.clear();

      if (_autoMasterize) {
        _ytSetStage(kYtStagePost);
        await _runSingleTrackPipeline(finalMp3Path, route: routeAfter);
      } else {
        setState(
          () => _statusText =
              "✅ ¡Extracción Completada! MP3 ($cleanName) guardado.",
        );
        if (routeAfter) await _routeFinished(finalMp3Path);
      }
      if (_ytCancelRequested) {
        // Cancelado durante el post-proceso: no se enruta (cubierto dentro
        // del pipeline) y se borra el MP3 de esta descarga si no llego a
        // ReGenial.
        _ytDiscardSaved();
        if (mounted) {
          setState(
            () => _statusText = "Descarga cancelada. No se guardó el MP3.",
          );
        }
      } else if (!_ytPipelineFailed && _ytSavedPath != null && mounted) {
        final String saved = _ytSavedPath!;
        setState(
          () => _statusText = _ytSavedToRegenial
              ? "$_statusText\nGuardado en: $saved"
              : "✅ Guardado en: $saved",
        );
      }
      if (lrcNote.isNotEmpty && mounted) {
        setState(() => _statusText = lrcNote);
        ScaffoldMessenger.maybeOf(
          context,
        )?.showSnackBar(SnackBar(content: Text(lrcNote)));
      }
    } catch (e) {
      if (e is _YtFlowCancelled ||
          e is YtProcessCancelledException ||
          _ytCancelRequested) {
        for (final String? p in <String?>[
          tempM4aToClean,
          tempMp3ToClean,
          tempLrcToClean,
        ]) {
          if (p != null) _ytDeleteQuiet(p);
        }
        _ytDiscardSaved();
        if (mounted) {
          setState(
            () => _statusText = "Descarga cancelada. No se guardó el MP3.",
          );
        }
        return;
      }
      debugPrint("🔴 Error en Pipeline Híbrido: $e");
      final bool mobileYt = Platform.isAndroid || Platform.isIOS;
      setState(
        () => _statusText = mobileYt
            ? '$e'
            : ytIsRateLimit(e)
            ? "🟠 $ytRateLimitMsg"
            : e is YtDownloadStalled
            ? "🟠 ${e.toString()}"
            : "🔴 ERROR FATAL: ${e.toString().replaceAll('Exception: ', '')}",
      );
    } finally {
      _ytEndFlow();
      final String? raw = rawToClean;
      if (raw != null) {
        try {
          if (File(raw).existsSync()) File(raw).deleteSync();
        } catch (_) {}
      }
      setState(() => _isProcessing = false);
    }
  }

  /// 3.2.34: coloca la pista terminada (mp3, .lrc, palabras y _K) en su
  /// carpeta de ReGenial; con confianza baja va a Por clasificar con una
  /// sugerencia de un toque. Sin ReGenial queda donde esta.
  Future<void> _routeFinished(String path, {int? retryTrimMs}) async {
    if (_ytCancelRequested) return;
    final DatabaseService db = ref.read(dbServiceProvider);
    final LyricRetryQueue retry = ref.read(lyricRetryQueueProvider);
    String fin = path;
    try {
      final out = await routeIntoRegenial(
        path,
        retarget: db.retargetTrackMetadata,
      );
      if (out != null) {
        fin = out.$1.path;
        _ytSavedToRegenial = true;
        if (mounted) {
          setState(
            () => _statusText = out.$2.confident
                ? "✅ Guardada en ReGenial › ${out.$2.rel}"
                : "✅ Guardada en ReGenial › $kPorClasificar",
          );
        }
      }
    } catch (e) {
      debugPrint('[DESTINO] $path: $e');
      if (mounted) setState(() => _statusText = "Quedó en Descargas: $e");
    }
    _ytSavedPath = fin;
    if (retryTrimMs != null) {
      await retry.enqueue(mp3Path: fin, trimmedMs: retryTrimMs);
    }
    if (mounted && _ytSavedToRegenial) {
      setState(() => _statusText = "$_statusText\nGuardado en: $fin");
    }
  }

  Future<void> _runSingleTrackPipeline(
    String initialPath, {
    bool route = false,
  }) async {
    String currentPath = initialPath;

    try {
      _ytSetStage(kYtStagePost);
      setState(() => _statusText = "⚙️ Nombre, letra, corte y −14 LUFS...");
      final outcome = await MasterTrack.run(
        ref: ref,
        path: currentPath,
        withLyrics: true,
        writeCues: false,
        onStage: (String stage) {
          if (!mounted) return;
          setState(() => _statusText = _ytStageLabel(stage));
        },
      );
      currentPath = outcome.path;
      _ytSavedPath = currentPath;
      if (outcome.detail.isNotEmpty && mounted) {
        setState(() => _statusText = outcome.detail);
      }

      // Megamix (>16 MB): corte + −14 + BPM de entrada. Sin letra y sin _K.
      final double fileSizeMB = File(currentPath).lengthSync() / (1024 * 1024);
      final bool isHeavyMix = fileSizeMB > 16.0;

      final lrcPath = currentPath.replaceAll(
        RegExp(r'\.mp3$|\.webm$', caseSensitive: false),
        '.lrc',
      );

      final marks = await rust_dsp.readGmxMarks(inputPath: currentPath);
      final bool lyricsOk =
          isHeavyMix ||
          marks.lyr == 'SYNC' ||
          marks.lyr == 'PLAIN' ||
          marks.lyr == 'MANUAL' ||
          marks.lyr == 'APPROX' ||
          marks.lyr == 'NA' ||
          marks.lyr == 'NONE';
      if (marks.trimMs >= 0 && marks.lufsDone && marks.bpmOk && lyricsOk) {
        setState(() => _statusText = "🔐 Inyectando Sello Watermark...");
        await rust_dsp.injectWatermark(inputPath: currentPath);
      }

      setState(() => _statusText = "🎛️ Asignando Curvas ISAR...");
      final rawGenre = await rust_dsp.readAudioGenre(inputPath: currentPath);

      String assignedProfile = 'constant_power';
      int assignedDuration = 6000;

      final Map<String, Map<String, dynamic>> mixProfiles = {
        'reggaeton': {'curve': 'eq_kill', 'durationMs': 4000},
        'salsa': {'curve': 'sharp', 'durationMs': 2000},
        'merengue': {'curve': 'sharp', 'durationMs': 2500},
        'balada': {'curve': 'linear', 'durationMs': 8000},
        'rock': {'curve': 'constant_power', 'durationMs': 3500},
        'cumbia': {'curve': 'constant_power', 'durationMs': 3000},
        'electro': {'curve': 'eq_kill', 'durationMs': 7000},
        'latin': {'curve': 'constant_power', 'durationMs': 4500},
        'pop': {'curve': 'constant_power', 'durationMs': 4000},
      };

      if (rawGenre.isNotEmpty && rawGenre != 'desconocido') {
        for (final key in mixProfiles.keys) {
          if (rawGenre.contains(key)) {
            assignedProfile = mixProfiles[key]!['curve'] as String;
            assignedDuration = mixProfiles[key]!['durationMs'] as int;
            break;
          }
        }
      }

      setState(() => _statusText = "🎯 Calculando Cues...");
      final existingMeta = await ref
          .read(dbServiceProvider)
          .getTrackMetadata(currentPath);
      int? calculatedCueIn;
      int? calculatedMixOut;

      final lrcFile = File(lrcPath);
      if (lrcFile.existsSync()) {
        try {
          final lines = await lrcFile.readAsLines();
          final regex = RegExp(r'\[(\d{2}):(\d{2})\.(\d{2,3})\](.*)');
          int firstVocalMs = -1;
          int lastVocalMs = -1;

          for (var line in lines) {
            final match = regex.firstMatch(line);
            if (match != null) {
              final text = match.group(4)!.trim().toLowerCase();
              bool isGarbage = false;
              if (text.length < 4 ||
                  text.contains('🎵') ||
                  text.contains('♪') ||
                  text.startsWith('(') ||
                  text.startsWith('[')) {
                isGarbage = true;
              } else if (text.contains('instrumental') ||
                  text.contains('sync') ||
                  text.contains('lyric') ||
                  text.contains('letra no encontrada') ||
                  text.contains('error de conexión') ||
                  text.contains(' - ')) {
                isGarbage = true;
              }

              if (!isGarbage) {
                final min = int.parse(match.group(1)!);
                final sec = int.parse(match.group(2)!);
                int ms = int.parse(match.group(3)!);
                if (match.group(3)!.length == 2) ms *= 10;

                int currentMs = (min * 60000) + (sec * 1000) + ms;
                if (firstVocalMs == -1) firstVocalMs = currentMs;
                lastVocalMs = currentMs;
              }
            }
          }

          if (firstVocalMs != -1) {
            int optimalBuffer = assignedDuration + 4000;
            calculatedCueIn = (firstVocalMs >= optimalBuffer)
                ? (firstVocalMs - optimalBuffer)
                : 0;
            calculatedMixOut = lastVocalMs + 4000;
          }
        } catch (_) {}
      }

      await ref
          .read(dbServiceProvider)
          .saveTrackMetadata(
            path: currentPath,
            mixProfile: assignedProfile,
            durationMs: assignedDuration,
            genre: rawGenre,
            cueInMs: existingMeta?.cueInMs ?? calculatedCueIn ?? 0,
            mixOutMs: existingMeta?.mixOutMs ?? calculatedMixOut,
          );

      setState(() => _statusText = "🥁 Indexando Caché Estática...");

      await Future.delayed(const Duration(milliseconds: 500));

      final parentDir = Directory(currentPath).parent.path;
      await ref.read(dspWorkerProvider).generateStaticBpmCache(parentDir);

      // 🛠️ INYECCIÓN KRAEOKE FIRE-AND-FORGET POST-MASTERIZACIÓN (BYPASS APLICADO)
      final bool lyricRetry =
          outcome.lyric == LyricStatus.retry && marks.lyr == 'RETRY';
      if (_ytCancelRequested) return;
      if (route) {
        // 3.2.34: la _K se hace aqui (fuera de ReGenial) y luego el grupo
        // entero va a su carpeta.
        final int? retryMs = lyricRetry ? outcome.trimHeadMs : null;
        if (!isHeavyMix && MasterProfile.current().allowKaraoke) {
          setState(
            () => _statusText =
                "✅ Automix listo. 🤖 Karaoke en 2do plano; luego a ReGenial...",
          );
          final String done = currentPath;
          unawaited(
            KaraokeEngine.run(
              done,
              onStatus: (s) => debugPrint("🔵 [KARAOKE]: $s"),
            ).catchError((Object _) => 0).whenComplete(
              () => _routeFinished(done, retryTrimMs: retryMs),
            ),
          );
        } else {
          await _routeFinished(currentPath, retryTrimMs: retryMs);
        }
        return;
      }
      if (!isHeavyMix && MasterProfile.current().allowKaraoke) {
        setState(
          () => _statusText =
              "✅ Automix listo. 🤖 Generando Karaoke en 2do plano...",
        );
        KaraokeAIEngine.spawnBackgroundExtraction(currentPath);
      } else if (!isHeavyMix) {
        setState(
          () => _statusText =
              "✅ Automix listo. Karaoke _K solo en Windows y Mac.",
        );
      } else {
        setState(
          () => _statusText = "✅ Automix listo. (Karaoke IA omitido por peso)",
        );
      }
      if (lyricRetry) {
        await ref
            .read(lyricRetryQueueProvider)
            .enqueue(mp3Path: currentPath, trimmedMs: outcome.trimHeadMs);
        if (mounted) {
          setState(() => _statusText = kLyricServerBusyNotice);
        }
      }
    } catch (e) {
      _ytPipelineFailed = true;
      setState(
        () => _statusText = "⚠️ Descargado, pero falló el Auto-Master: $e",
      );
    }
  }

  /// 3.2.34: texto de estado (antes en linea en build).
  Widget _statusTextWidget() => Text(
            _statusText,
            style: TextStyle(
              color: _statusText == kLyricServerBusyNotice
                  ? Colors.amber
                  : _statusText.contains("ERROR") ||
                        _statusText.startsWith(
                          'No se pudo cargar la vista previa:',
                        )
                  ? Colors.redAccent
                  : const Color(0xFF39FF14),
              fontFamily: 'Consolas',
              fontSize: 13,
            ),
            maxLines: 3,
            overflow: TextOverflow.ellipsis,
          );

  @override
  Widget build(BuildContext context) {
    return LayoutBuilder(
      builder: (context, constraints) {
        final bool isMobileLandscape = constraints.maxHeight < 500;

        final Widget configBar = Container(
          padding: EdgeInsets.symmetric(
            horizontal: isMobileLandscape ? 8 : 15,
            vertical: isMobileLandscape ? 4 : 12,
          ),
          decoration: BoxDecoration(
            color: const Color(0xFF1A1A1A),
            border: Border.all(
              color: const Color(0xFF00FFFF).withValues(alpha: 0.5),
            ),
            borderRadius: BorderRadius.circular(8),
          ),
          child: Row(
            children: [
              const Icon(Icons.folder_open, color: Color(0xFF00FFFF), size: 20),
              const SizedBox(width: 10),
              const Text(
                "Destino:",
                style: TextStyle(
                  color: Colors.white70,
                  fontWeight: FontWeight.bold,
                ),
              ),
              const SizedBox(width: 15),
              Expanded(
                child: InkWell(
                  onTap: _ytInputLocked ? null : _chooseDestination,
                  borderRadius: BorderRadius.circular(4),
                  child: Container(
                    padding: const EdgeInsets.symmetric(
                      horizontal: 10,
                      vertical: 6,
                    ),
                    decoration: BoxDecoration(
                      color: Colors.black54,
                      border: Border.all(color: Colors.white10),
                      borderRadius: BorderRadius.circular(4),
                    ),
                    child: Row(
                      children: [
                        Expanded(
                          child: Text(
                            _autoDest
                                ? "Automático (ReGenial por artista y género)"
                                : _selectedFolderPath.isEmpty
                                ? "Seleccionar carpeta..."
                                : _selectedFolderPath,
                            style: const TextStyle(
                              color: Color(0xFF00FFFF),
                              fontFamily: 'Consolas',
                              fontSize: 13,
                            ),
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                          ),
                        ),
                        const SizedBox(width: 8),
                        const Icon(
                          Icons.arrow_drop_down,
                          color: Color(0xFF00FFFF),
                        ),
                      ],
                    ),
                  ),
                ),
              ),
              Container(
                width: 1,
                height: 30,
                color: Colors.white24,
                margin: const EdgeInsets.symmetric(horizontal: 15),
              ),
              Tooltip(
                message:
                    "Ejecuta limpieza, NDK Trim, Sello de agua y descarga letras automáticamente.",
                child: Row(
                  children: [
                    const Icon(
                      Icons.auto_awesome,
                      color: Color(0xFF39FF14),
                      size: 18,
                    ),
                    const SizedBox(width: 8),
                    const Text(
                      "Auto-Master",
                      style: TextStyle(color: Colors.white, fontSize: 13),
                    ),
                    Switch(
                      value: _autoMasterize,
                      activeThumbColor: const Color(0xFF39FF14),
                      inactiveThumbColor: Colors.white54,
                      inactiveTrackColor: Colors.white10,
                      onChanged: _ytInputLocked
                          ? null
                          : (val) => setState(() => _autoMasterize = val),
                    ),
                  ],
                ),
              ),
            ],
          ),
        );

        final Widget searchBar = Row(
          children: [
            Expanded(
              child: TextField(
                controller: _searchController,
                enabled: !_ytInputLocked,
                style: const TextStyle(color: Colors.white),
                decoration: InputDecoration(
                  isDense: isMobileLandscape,
                  hintText:
                      "Nombre de canción o https://www.youtube.com/watch?v=...",
                  hintStyle: const TextStyle(color: Colors.white38),
                  filled: true,
                  fillColor: Colors.black,
                  border: OutlineInputBorder(
                    borderSide: const BorderSide(color: Color(0xFF00FFFF)),
                    borderRadius: BorderRadius.circular(4.0),
                  ),
                  suffixIcon: IconButton(
                    icon: const Icon(Icons.search, color: Color(0xFF00FFFF)),
                    onPressed: _ytInputLocked
                        ? null
                        : () => _handleInput(_searchController.text.trim()),
                  ),
                ),
                onSubmitted: _ytInputLocked
                    ? null
                    : (val) => _handleInput(val.trim()),
              ),
            ),
          ],
        );

        final Widget statusBar = Container(
          width: double.infinity,
          padding: EdgeInsets.all(isMobileLandscape ? 6 : 15),
          decoration: BoxDecoration(
            color: Colors.black,
            border: Border.all(color: const Color(0xFF333333)),
            borderRadius: BorderRadius.circular(4),
          ),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: <Widget>[
              _statusTextWidget(),
              if (_ytFlowActive) _ytProgressPanel(),
              // 3.2.34: sugerencia discreta de carpeta (un toque mueve).
              ValueListenableBuilder<RouteSuggestion?>(
                valueListenable: folderRouteSuggestion,
                builder: (BuildContext c, RouteSuggestion? s, Widget? _) =>
                    s == null
                    ? const SizedBox.shrink()
                    : Padding(
                        padding: const EdgeInsets.only(top: 4),
                        child: ActionChip(
                          visualDensity: VisualDensity.compact,
                          label: Text(
                            'Sugerencia: ${s.rel} · Mover',
                            style: const TextStyle(fontSize: 11),
                            overflow: TextOverflow.ellipsis,
                          ),
                          onPressed: () => acceptRouteSuggestion(
                            s,
                            retarget: ref
                                .read(dbServiceProvider)
                                .retargetTrackMetadata,
                          ),
                        ),
                      ),
              ),
            ],
          ),
        );

        final Widget resultsList = ListView.builder(
          itemCount: _results.length,
          itemBuilder: (context, index) {
            final video = _results[index];
            final bool isThisPreviewing = _previewingVideoId == video.id.value;

            return Container(
              margin: const EdgeInsets.only(bottom: 10),
              decoration: BoxDecoration(
                color: Colors.black45,
                borderRadius: BorderRadius.circular(8),
                border: Border.all(color: Colors.white10),
              ),
              child: ListTile(
                leading: const Icon(
                  Icons.youtube_searched_for,
                  color: Color(0xFF00FFFF),
                ),
                title: Text(
                  video.title,
                  style: const TextStyle(
                    color: Colors.white,
                    fontWeight: FontWeight.bold,
                  ),
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                ),
                subtitle: Text(
                  "${video.author} • ${video.duration?.inMinutes ?? 0}:${((video.duration?.inSeconds ?? 0) % 60).toString().padLeft(2, '0')}",
                  style: const TextStyle(color: Colors.white54, fontSize: 12),
                ),
                trailing: Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    // 🛠️ INYECCIÓN UI: Botón de Escucha Previa (Preview)
                    if (_isPreviewLoading && isThisPreviewing)
                      const Tooltip(
                        message: 'Cargando vista previa…',
                        child: SizedBox(
                          width: 24,
                          height: 24,
                          child: CircularProgressIndicator(
                            color: Color(0xFF39FF14),
                            strokeWidth: 2,
                          ),
                        ),
                      )
                    else
                      IconButton(
                        icon: Icon(
                          isThisPreviewing && _isPreviewPlaying
                              ? Icons.pause_circle_filled
                              : Icons.play_circle_fill,
                        ),
                        color: const Color(0xFF39FF14),
                        iconSize: 30,
                        tooltip: isThisPreviewing && _isPreviewPlaying
                            ? "Pausar"
                            : "Escuchar Previo",
                        onPressed: _ytInputLocked
                            ? null
                            : () => _togglePreview(video.id.value),
                      ),
                    const SizedBox(width: 10),
                    ElevatedButton.icon(
                      icon: const Icon(Icons.download),
                      label: const Text("Ingestar"),
                      style: ElevatedButton.styleFrom(
                        backgroundColor: const Color(0xFF00FFFF),
                        foregroundColor: Colors.black,
                      ),
                      onPressed: _ytInputLocked
                          ? null
                          : () => _executeDirectDownload(
                              'https://youtube.com/watch?v=${video.id.value}',
                            ),
                    ),
                  ],
                ),
              ),
            );
          },
        );

        if (isMobileLandscape) {
          return Padding(
            padding: const EdgeInsets.fromLTRB(8, 4, 8, 4),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                const Text(
                  "Buscador Global & Extracción",
                  style: TextStyle(
                    fontSize: 16,
                    fontWeight: FontWeight.bold,
                    color: Color(0xFF00FFFF),
                  ),
                ),
                const SizedBox(height: 2),
                const Text(
                  "Busca pistas en la red o pega una URL para inyectarla directamente al disco duro en formato MP3 (320kbps).",
                  style: TextStyle(color: Colors.white54, fontSize: 11),
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                ),
                const SizedBox(height: 4),
                configBar,
                const SizedBox(height: 6),
                searchBar,
                const SizedBox(height: 6),
                statusBar,
                const SizedBox(height: 6),
                if (_results.isNotEmpty)
                  Expanded(child: resultsList)
                else
                  const Spacer(),
              ],
            ),
          );
        }

        return Padding(
          padding: const EdgeInsets.all(30.0),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              const Text(
                "Buscador Global & Extracción",
                style: TextStyle(
                  fontSize: 24,
                  fontWeight: FontWeight.bold,
                  color: Color(0xFF00FFFF),
                ),
              ),
              const SizedBox(height: 10),
              const Text(
                "Busca pistas en la red o pega una URL para inyectarla directamente al disco duro en formato MP3 (320kbps).",
                style: TextStyle(color: Colors.white54),
              ),
              const SizedBox(height: 25),
              configBar,
              const SizedBox(height: 20),
              searchBar,
              const SizedBox(height: 20),
              statusBar,
              const SizedBox(height: 20),
              if (_results.isNotEmpty) Expanded(child: resultsList),
            ],
          ),
        );
      },
    );
  }
}

// ==========================================
// 🛠️ NUEVO COMPONENTE: MODAL DE PRE-INGESTA (Con Motor de Preview)
// ==========================================
class PreIngestModal extends StatefulWidget {
  final String initialTitle;
  final String initialLrc;
  final String audioPath;

  const PreIngestModal({
    super.key,
    required this.initialTitle,
    required this.initialLrc,
    required this.audioPath,
  });

  @override
  State<PreIngestModal> createState() => _PreIngestModalState();
}

class _PreIngestModalState extends State<PreIngestModal> {
  late TextEditingController _titleController;
  late TextEditingController _lrcController;
  late final Player _player;
  bool _isPlaying = false;

  @override
  void initState() {
    super.initState();
    String cleanTitle = widget.initialTitle
        .replaceAll(RegExp(r'\(.*?\)'), '')
        .replaceAll(RegExp(r'\[.*?\]'), '')
        .replaceAll(RegExp(r'official video', caseSensitive: false), '')
        .replaceAll(RegExp(r'official audio', caseSensitive: false), '')
        .replaceAll(RegExp(r'lyric video', caseSensitive: false), '')
        .trim();

    _titleController = TextEditingController(text: cleanTitle);
    _lrcController = TextEditingController(text: widget.initialLrc);

    _player = Player();
    _player.open(Media(widget.audioPath), play: false);
    _player.stream.playing.listen((playing) {
      if (mounted) {
        setState(() {
          _isPlaying = playing;
        });
      }
    });
  }

  @override
  void dispose() {
    _titleController.dispose();
    _lrcController.dispose();
    _player.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final isMobile = MediaQuery.of(context).size.width < 600;
    return AlertDialog(
      backgroundColor: const Color(0xFF121212),
      shape: RoundedRectangleBorder(
        side: const BorderSide(color: Color(0xFF00FFFF)),
        borderRadius: BorderRadius.circular(8),
      ),
      title: Row(
        mainAxisAlignment: MainAxisAlignment.spaceBetween,
        children: [
          const Text(
            "Laboratorio Pre-Ingesta",
            style: TextStyle(
              color: Color(0xFF00FFFF),
              fontWeight: FontWeight.bold,
            ),
          ),
          IconButton(
            icon: Icon(
              _isPlaying ? Icons.pause_circle_filled : Icons.play_circle_fill,
            ),
            color: const Color(0xFF39FF14),
            iconSize: 32,
            tooltip: _isPlaying ? "Pausar Preview" : "Auditar Audio",
            onPressed: () {
              _isPlaying ? _player.pause() : _player.play();
            },
          ),
        ],
      ),
      content: SizedBox(
        width: isMobile ? MediaQuery.of(context).size.width * 0.9 : 600,
        height: isMobile ? MediaQuery.of(context).size.height * 0.7 : 500,
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            const Text(
              "1. Renombrar Archivo (Sin extensión)",
              style: TextStyle(color: Colors.white70, fontSize: 12),
            ),
            const SizedBox(height: 8),
            TextField(
              controller: _titleController,
              style: const TextStyle(
                color: Colors.white,
                fontFamily: 'Consolas',
              ),
              decoration: const InputDecoration(
                filled: true,
                fillColor: Colors.black,
                border: OutlineInputBorder(),
                focusedBorder: OutlineInputBorder(
                  borderSide: BorderSide(color: Color(0xFF00FFFF)),
                ),
              ),
            ),
            const SizedBox(height: 15),
            const Text(
              "2. Revisión de Letra Sincronizada (.lrc)",
              style: TextStyle(color: Colors.white70, fontSize: 12),
            ),
            const SizedBox(height: 8),
            Expanded(
              child: TextField(
                controller: _lrcController,
                maxLines: null,
                expands: true,
                style: const TextStyle(
                  color: Colors.white,
                  fontSize: 12,
                  fontFamily: 'Consolas',
                ),
                decoration: const InputDecoration(
                  filled: true,
                  fillColor: Color(0xFF0A0A0A),
                  border: OutlineInputBorder(),
                  hintText:
                      "Pista sin letra detectada. Puedes pegar un LRC externo aquí.",
                  hintStyle: TextStyle(color: Colors.white24),
                ),
              ),
            ),
          ],
        ),
      ),
      actions: [
        TextButton(
          onPressed: () {
            _player.stop();
            Navigator.pop(context, null);
          },
          child: const Text(
            "Descartar Descarga",
            style: TextStyle(color: Colors.redAccent),
          ),
        ),
        ElevatedButton.icon(
          onPressed: () {
            _player.stop();
            Navigator.pop(context, {
              'fileName': _titleController.text.trim(),
              'lrcContent': _lrcController.text,
            });
          },
          icon: const Icon(Icons.download),
          label: const Text("Aprobar e Inyectar"),
          style: ElevatedButton.styleFrom(
            backgroundColor: const Color(0xFF00FFFF),
            foregroundColor: Colors.black,
          ),
        ),
      ],
    );
  }
}

class KaraokeAIEngine {
  static void spawnBackgroundExtraction(String path) {
    final isFile = File(path).existsSync();
    final isDir = Directory(path).existsSync();

    // 1. Verificamos que la ruta exista física en el disco
    if (!isFile && !isDir) {
      debugPrint("🔴 [AI ENGINE] Ruta ignorada (No existe): $path");
      return;
    }

    // 2. Si es archivo, exigimos MP3. Si es carpeta, lo dejamos pasar libremente.
    if (isFile && !path.toLowerCase().endsWith('.mp3')) {
      debugPrint("🔴 [AI ENGINE] Archivo ignorado (No es MP3): $path");
      return;
    }

    debugPrint("🤖 [AI ENGINE] Karaoke IA (Rust/ONNX) en: $path");
    KaraokeEngine.run(
      path,
      onStatus: (s) => debugPrint("🔵 [KARAOKE]: $s"),
    ).whenComplete(() => debugPrint("✅ [AI ENGINE] Extracción IA terminada"));
  }
}

/// #23A: cancelacion pedida por el usuario durante el flujo YT.
class _YtFlowCancelled implements Exception {
  const _YtFlowCancelled();
}

/// #23A: host de pruebas. Muestra la pantalla real sin tocar carpetas ni
/// media_kit, y permite fijar la etapa del flujo.
@visibleForTesting
class YtDownloadUxTestHost extends YoutubeSearchAndDownloadWorkspace {
  const YtDownloadUxTestHost({super.key, this.postProcess = false});

  final bool postProcess;

  @override
  ConsumerState<YoutubeSearchAndDownloadWorkspace> createState() =>
      _YtDownloadUxTestState();
}

class _YtDownloadUxTestState extends _YoutubeSearchAndDownloadWorkspaceState {
  @override
  bool get debugSkipYtBoot => true;

  @override
  void initState() {
    super.initState();
    final YtDownloadUxTestHost host = widget as YtDownloadUxTestHost;
    if (host.postProcess) {
      _isProcessing = true;
      _ytFlowActive = true;
      _ytStage = kYtStagePost;
      _ytStageStarted = DateTime.now();
      _statusText = kYtStagePost;
    }
  }
}
