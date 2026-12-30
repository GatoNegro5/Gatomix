import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'audio_path.dart' show sameAudioPath;
import 'discovery_dedup_controller.dart';
import 'library_guard.dart';
import 'platform/platform_registry.dart';

/// 3.1.87: curaduria en 1 clic de la pista de Radio Descubrimiento que
/// suena (temporal, aun no guardada): Guardar y Descartar.

/// Baja la letra `.lrc` de [audioPath] y la deja junto al audio.
typedef RadioLyricFetcher = Future<void> Function(String audioPath);

/// #16: masterizador inyectable para drenar `pendingMaster` sin acoplar
/// `lib/core/` a `lib/services/` ni a Rust real en pruebas.
typedef RadioMasterRunner = Future<void> Function(String audioPath);

void _tryDeleteStageFile(String path) {
  try {
    final File f = File(path);
    if (f.existsSync()) f.deleteSync();
  } catch (_) {}
}

void _cleanStageArtifacts(String audioPath) {
  final String stagePath = '$audioPath.gmxstage.mp3';
  _tryDeleteStageFile(stagePath);
  _tryDeleteStageFile('$stagePath.gmxside');
  try {
    final File stageFile = File(stagePath);
    final Directory dir = stageFile.parent;
    if (!dir.existsSync()) return;
    final String baseName = stageFile.path.split(RegExp(r'[/\\]')).last;
    final String prefix = '$baseName.';
    for (final FileSystemEntity e in dir.listSync(followLinks: false)) {
      if (e is! File) continue;
      final String name = e.path.split(RegExp(r'[/\\]')).last;
      if (name.startsWith(prefix) && name.endsWith('.gmxpart')) {
        _tryDeleteStageFile(e.path);
      }
    }
  } catch (_) {}
}

/// #18: envuelve el masterizado sobre una copia en la misma carpeta
/// (`$audioPath.gmxstage.mp3`) para que Rust `masterRewrite`/`id3` nunca toquen
/// ni renombren el archivo original. Solo reemplaza [audioPath] con un rename
/// si la copia existe y tiene tamano > 0; en `finally` limpia restos.
Future<void> runStagedMaster(
  String audioPath,
  Future<void> Function(String stagedPath) runOnStage,
) async {
  if (audioPath.isEmpty) return;
  if (libraryWriteBlocked(audioPath, what: 'RADIO_MASTER')) return;
  final File original = File(audioPath);
  if (!original.existsSync()) return;
  final String stagePath = '$audioPath.gmxstage.mp3';
  _cleanStageArtifacts(audioPath);
  await original.copy(stagePath);
  try {
    await runOnStage(stagePath);
    final File stage = File(stagePath);
    if (stage.existsSync() && stage.lengthSync() > 0) {
      await stage.rename(audioPath);
    }
  } finally {
    _cleanStageArtifacts(audioPath);
  }
}

/// #16: compuerta inyectable (en produccion `HeavyWorkGate.run`).
typedef RadioDeferredGate =
    Future<void> Function(String tag, Future<void> Function() job);

/// Solo pruebas: carpeta de respaldo (en lugar de `Musica/Descargas`).
String? debugRadioFallbackRoot;

/// #16 Solo pruebas: ruta del JSON persistente de colas diferidas en `%TEMP%`.
String? debugRadioDeferredPath;

/// Nombre canonico del JSON ligero de colas diferidas de Radio 1-toque.
const String kRadioDeferredFileName = 'gatomix_radio_deferred.json';

/// Ruta persistente del JSON de colas diferidas (`pendingDeletes` y
/// `pendingMaster`), siempre en el cache de la app (nunca en ReGenial).
String radioDeferredStorePath() {
  final String? o = debugRadioDeferredPath;
  if (o != null && o.isNotEmpty) return o;
  return '${libraryCacheRoot()}${Platform.pathSeparator}$kRadioDeferredFileName';
}

/// Carpeta propia de la app en Musica (`Descargas`, fuera del blindaje de
/// [isLibraryPath]): destino cuando la carpeta del genero cae en la
/// biblioteca protegida (ReGenial). DIF-48 paso 2: la calcula el adaptador
/// de plataforma (raiz Music unica).
String radioFallbackRoot() {
  final String? o = debugRadioFallbackRoot;
  if (o != null) return o;
  return PlatformRegistry.paths.musicDownloadsRoot();
}

/// Carpeta destino para Guardar desde la Radio: si [libraryDir] cae dentro
/// de la biblioteca protegida (ReGenial), redirige a [fallbackDir] para
/// mantener el blindaje de solo lectura sin negar el boton.
String radioSaveDir({
  required String libraryDir,
  required String fallbackDir,
}) => isLibraryPath(libraryDir) ? fallbackDir : libraryDir;

/// Ruta libre `stem.mp3`, `stem (2).mp3`... (consulta async).
Future<String> radioFreePath(
  String dir,
  String stem, {
  String ext = '.mp3',
}) async {
  final String sep = Platform.pathSeparator;
  String p = '$dir$sep$stem$ext';
  int n = 2;
  while (await File(p).exists()) {
    p = '$dir$sep$stem ($n)$ext';
    n++;
  }
  return p;
}

/// Resultado de [radioSaveTrack]: ruta ya guardada y tarea de letra en
/// segundo plano (terminada al instante si no se paso buscador).
class RadioSaveResult {
  final String path;
  final Future<void> lyrics;
  const RadioSaveResult(this.path, this.lyrics);
}

/// Copia [tempPath] (sin borrarlo: el deck aun lo lee) a [targetDir] con
/// nombre seguro [stem] y dispara [fetchLyrics] en segundo plano si se dio.
/// Si [targetDir] cae en la biblioteca protegida (ReGenial), bloquea.
Future<RadioSaveResult> radioSaveTrack({
  required String tempPath,
  required String targetDir,
  required String stem,
  RadioLyricFetcher? fetchLyrics,
}) async {
  if (libraryWriteBlocked(targetDir, what: 'RADIO')) {
    throw StateError('BIBLIOTECA SOLO LECTURA: destino bloqueado ($targetDir)');
  }
  final File src = File(tempPath);
  if (!src.existsSync()) {
    throw StateError('Temporal no encontrado: $tempPath');
  }
  final int dot = tempPath.lastIndexOf('.');
  final String ext = dot > tempPath.lastIndexOf(RegExp(r'[/\\]'))
      ? tempPath.substring(dot)
      : '.mp3';
  await Directory(targetDir).create(recursive: true);
  final String dst = await radioFreePath(targetDir, stem, ext: ext);
  final String tmpDst = '$dst.part';
  await src.copy(tmpDst);
  await File(tmpDst).rename(dst);
  return RadioSaveResult(dst, radioStartLyrics(dst, fetchLyrics));
}

/// 3.1.88: lanza sin esperar (`unawaited`) la letra de [audioPath]; un
/// fallo no sube (incluidas excepciones sincronas). Lo usan Guardar en 1 clic
/// y Aceptar de la bandeja.
Future<void> radioStartLyrics(String audioPath, RadioLyricFetcher? fetch) {
  if (fetch == null) return Future<void>.value();
  final Future<void> job = Future<void>(
    () => fetch(audioPath),
  ).catchError((Object _) {});
  unawaited(job);
  return job;
}

/// Borra un temporal de la Radio Descubrimiento reintentando mientras el
/// deck suelta el descriptor de archivo (Windows lo retiene unos segundos
/// durante el cruce).
Future<bool> radioDeleteTemp(
  String tempPath, {
  int attempts = 8,
  Duration every = const Duration(seconds: 4),
}) async {
  if (libraryWriteBlocked(tempPath, what: 'RADIO_TEMP')) return false;
  final File f = File(tempPath);
  for (int i = 0; i < attempts; i++) {
    try {
      if (!await f.exists()) return true;
      await f.delete();
      return true;
    } catch (_) {}
    if (i + 1 < attempts) await Future<void>.delayed(every);
  }
  return !await f.exists();
}

/// [Descartar] en 1 clic: registra en [dedup] (para que no vuelva a bajar),
/// salta de pista con [skip] y borra el temporal cuando el deck lo suelta.
Future<bool> radioDiscardTrack({
  required DiscoveryDedupController dedup,
  required String tempPath,
  required String title,
  required Future<void> Function() skip,
  String id = '',
  int deleteAttempts = 8,
  Duration retryEvery = const Duration(seconds: 4),
}) async {
  await dedup.discard(title: title, filename: tempPath, id: id);
  await skip();
  return radioDeleteTemp(
    tempPath,
    attempts: deleteAttempts,
    every: retryEvery,
  );
}

/// #16: Cola ligera persistente en JSON con escritura atomica (`.tmp` +
/// `renameSync`) para temporales pendientes de borrado (`pendingDeletes`) y
/// pistas aceptadas fuera de ReGenial pendientes de masterizado
/// (`pendingMaster`).
class RadioDeferredStore {
  final String path;
  final List<String> _pendingDeletes = <String>[];
  final List<String> _pendingMaster = <String>[];
  bool _drainingDeletes = false;
  bool _drainingMaster = false;

  RadioDeferredStore([String? path]) : path = path ?? radioDeferredStorePath();

  List<String> get pendingDeletes => List<String>.unmodifiable(_pendingDeletes);
  List<String> get pendingMaster => List<String>.unmodifiable(_pendingMaster);

  bool _containsPath(List<String> list, String candidate) =>
      list.any((String e) => sameAudioPath(e, candidate));

  /// Carga el JSON desde disco; si no existe o esta dañado, inicia vacio.
  void load() {
    _pendingDeletes.clear();
    _pendingMaster.clear();
    final File f = File(path);
    if (!f.existsSync()) return;
    try {
      final Object? raw = jsonDecode(f.readAsStringSync());
      if (raw is! Map) return;
      final Object? dels = raw['pendingDeletes'];
      if (dels is List) {
        for (final Object? item in dels) {
          if (item is String &&
              item.isNotEmpty &&
              !_containsPath(_pendingDeletes, item)) {
            _pendingDeletes.add(item);
          }
        }
      }
      final Object? masters = raw['pendingMaster'];
      if (masters is List) {
        for (final Object? item in masters) {
          if (item is String &&
              item.isNotEmpty &&
              !_containsPath(_pendingMaster, item)) {
            _pendingMaster.add(item);
          }
        }
      }
    } catch (_) {
      _pendingDeletes.clear();
      _pendingMaster.clear();
    }
  }

  /// Escritura atomica via `<path>.tmp` + `renameSync`.
  void save() {
    final File target = File(path);
    target.parent.createSync(recursive: true);
    final File tmp = File('$path.tmp');
    final String body = jsonEncode(<String, Object>{
      'version': 1,
      'pendingDeletes': _pendingDeletes,
      'pendingMaster': _pendingMaster,
    });
    tmp.writeAsStringSync(body, flush: true);
    tmp.renameSync(path);
  }

  bool enqueueDelete(String tempPath) {
    if (tempPath.isEmpty) return false;
    if (libraryWriteBlocked(tempPath, what: 'RADIO_DEFERRED_DELETE')) {
      return false;
    }
    if (_containsPath(_pendingDeletes, tempPath)) return false;
    _pendingDeletes.add(tempPath);
    save();
    return true;
  }

  bool removeDelete(String tempPath) {
    final int before = _pendingDeletes.length;
    _pendingDeletes.removeWhere((String e) => sameAudioPath(e, tempPath));
    if (_pendingDeletes.length == before) return false;
    save();
    return true;
  }

  bool enqueueMaster(String audioPath) {
    if (audioPath.isEmpty) return false;
    if (libraryWriteBlocked(audioPath, what: 'RADIO_DEFERRED_MASTER')) {
      return false;
    }
    if (_containsPath(_pendingMaster, audioPath)) return false;
    _pendingMaster.add(audioPath);
    save();
    return true;
  }

  bool removeMaster(String audioPath) {
    final int before = _pendingMaster.length;
    _pendingMaster.removeWhere((String e) => sameAudioPath(e, audioPath));
    if (_pendingMaster.length == before) return false;
    save();
    return true;
  }

  /// Drena `pendingDeletes` con [radioDeleteTemp] para las rutas permitidas
  /// por [canDelete] (por defecto todas: util al arrancar la app).
  Future<int> drainDeletes({
    bool Function(String path)? canDelete,
    int attempts = 8,
    Duration retryEvery = const Duration(seconds: 4),
  }) async {
    if (_drainingDeletes) return 0;
    _drainingDeletes = true;
    int cleaned = 0;
    try {
      final List<String> snapshot = List<String>.from(_pendingDeletes);
      for (final String p in snapshot) {
        if (libraryWriteBlocked(p, what: 'RADIO_DEFERRED_DELETE')) {
          removeDelete(p);
          continue;
        }
        if (canDelete != null && !canDelete(p)) continue;
        final bool ok = await radioDeleteTemp(
          p,
          attempts: attempts,
          every: retryEvery,
        );
        if (ok) {
          removeDelete(p);
          cleaned++;
        }
      }
      // #18: limpiar restos huerfanos de staging asociados a pendingMaster.
      for (final String p in List<String>.from(_pendingMaster)) {
        if (p.isEmpty || libraryWriteBlocked(p, what: 'RADIO_MASTER')) continue;
        _cleanStageArtifacts(p);
      }
    } finally {
      _drainingDeletes = false;
    }
    return cleaned;
  }

  /// Drena `pendingMaster` validando [libraryWriteBlocked] antes de cada ruta.
  /// - En movil ([mobile] == true): solo corre si [canRun] permite (pausa),
  ///   nunca en vivo.
  /// - En escritorio ([mobile] == false): ejecuta [runMaster] bajo [gate]
  ///   (e.g. `HeavyWorkGate.run`) si [canRun] permite (sin cruce activo).
  Future<int> drainMaster({
    required RadioMasterRunner runMaster,
    RadioDeferredGate? gate,
    bool Function()? canRun,
    bool mobile = false,
  }) async {
    if (_drainingMaster) return 0;
    if (mobile && (canRun == null || !canRun())) return 0;
    _drainingMaster = true;
    int processed = 0;
    try {
      final List<String> snapshot = List<String>.from(_pendingMaster);
      for (final String p in snapshot) {
        if (canRun != null && !canRun()) break;
        if (libraryWriteBlocked(p, what: 'RADIO_DEFERRED_MASTER')) {
          removeMaster(p);
          continue;
        }
        if (!File(p).existsSync()) {
          removeMaster(p);
          continue;
        }
        Future<void> job() => runMaster(p);
        try {
          if (gate != null) {
            await gate('radio_master', job);
          } else {
            await job();
          }
          removeMaster(p);
          processed++;
        } catch (_) {
          // Conserva la ruta en pendingMaster para reintento posterior.
        }
      }
    } finally {
      _drainingMaster = false;
    }
    return processed;
  }
}
