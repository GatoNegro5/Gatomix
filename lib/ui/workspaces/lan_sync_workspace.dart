import 'dart:io';
import '../../core/lyric_approx.dart';
import '../widgets/approx_lyric_icon.dart';
import 'dart:async';
import 'dart:convert';
import '../../djiphone/iphone_library.dart';
import 'karaoke_workspace.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:mime/mime.dart';
import 'package:http/http.dart' as http;
import 'package:permission_handler/permission_handler.dart';
import '../../core/bailable/bailable_lan.dart';
import '../../core/lan_sync_plan.dart';
import '../../core/platform/platform_registry.dart' show PlatformRegistry;
import '../../core/library_guard.dart' show libraryWriteBlocked;
import '../../core/safe_media_path.dart';
import '../../core/gatomix_store.dart'
    show
        GatomixStore,
        TrackDnaEntry,
        TrackDnaItem,
        TrackMusic,
        readTrackDna,
        refreshTrackDnaDir,
        saveTrackDnaBatch,
        saveTrackMusicBatch;
import '../../core/queue_bpm.dart' show knownBpm;
import '../../providers/directory_provider.dart'
    show directoryProvider, liveDjDirectoryProvider;

/// Destino remoto de la raíz Música. El servidor ya resuelve `ROOT`.
const String lanMusicRootToken = 'ROOT';
const String lanMusicRootLabel = 'Música (raíz)';

const Duration lanSendTimeout = Duration(seconds: 60);
const List<Duration> lanSendBackoff = <Duration>[
  Duration(seconds: 1),
  Duration(seconds: 2),
  Duration(seconds: 4),
];
const int lanSendMaxAttempts = 4;

/// 3.1.05: ultima IP que respondio `/api/whoami` en esta sesion.
String? _lanLastPeerIp;

enum LanFileResult { copied, existed, failed }

class LanJobCounts {
  int copied = 0;
  int existed = 0;
  int failed = 0;

  void add(LanFileResult result) {
    switch (result) {
      case LanFileResult.copied:
        copied++;
      case LanFileResult.existed:
        existed++;
      case LanFileResult.failed:
        failed++;
    }
  }
}

LanFileResult lanClassifyStatus(int status, {bool alreadyThere = false}) {
  if (alreadyThere) return LanFileResult.existed;
  if (status == 200) return LanFileResult.copied;
  return LanFileResult.failed;
}

String? lanFailureNotice(int status, String name) {
  if (status == 403) return 'Permiso de almacenamiento denegado: $name';
  if (status == 500) return 'Falló la escritura remota: $name';
  if (status != 200) return 'Falló el envío: $name ($status)';
  return null;
}

String lanFinalLog({
  required bool mobile,
  required int copied,
  required int existed,
  required int failed,
  required int skippedMixed,
}) {
  if (!mobile) {
    return "✅ Job Finalizado. Éxito: $copied | Saltados/Fallos: $skippedMixed";
  }
  if (failed > 0) {
    return "Job Finalizado con $failed fallidos. Copiados: $copied | Ya existían: $existed | Fallidos: $failed";
  }
  return "Job Finalizado. Copiados: $copied | Ya existían: $existed | Fallidos: 0";
}

bool lanFinalIsRed({required bool mobile, required int failed}) =>
    mobile && failed > 0;

/// 3.1.21 (Pendiente 22d): el barrido pasivo de 254 IP solo corre con la
/// pestana LAN Sync visible (`TickerMode`), montada y sin cierre pedido. En
/// movil ademas necesita el servidor arriba. El servidor sigue escuchando.
bool lanPassiveSweepAllowed({
  required bool mounted,
  required bool sweeping,
  required bool visible,
  required bool mobile,
  required bool serverUp,
}) => mounted && sweeping && visible && (!mobile || serverUp);

int lanUploadHttpStatus({
  required bool mobile,
  required bool denied,
  required bool writeFailed,
}) {
  if (!mobile) return 200;
  if (denied) return 403;
  if (writeFailed) return 500;
  return 200;
}

bool lanUploadBlocked({required bool mobile, required bool storageGranted}) {
  if (!mobile) return false;
  return !storageGranted;
}

/// 100 % solo al cerrar el job. A mitad de archivo el avance es lo ya terminado.
double lanTransferProgress({
  required bool mobile,
  required int completed,
  required int total,
  required bool jobFinished,
  required bool cancelled,
}) {
  if (!mobile) {
    if (jobFinished) return 1;
    if (total <= 0) return 0;
    return completed / total;
  }
  if (cancelled || !jobFinished) {
    if (total <= 0) return 0;
    return completed / total;
  }
  return 1;
}

/// 3.1.36: igual en las 4 plataformas ([mobile] ya no cambia nada): la
/// carpeta referencia de musica primero, sin carpetas auxiliares.
List<String> orderRemoteFolders(List<String> folders, {required bool mobile}) =>
    lanDestFolders(folders, lanMusicRootToken);

/// 3.1.36: siempre la carpeta referencia de musica del receptor.
String? defaultRemoteSelection(List<String> folders, {required bool mobile}) =>
    lanMusicRootToken;

String lanRemoteLabel(String path) {
  if (path == lanMusicRootToken) return lanMusicRootLabel;
  return path.split('/').last;
}

List<String> withMusicRootFirst(List<String> visible, {required bool mobile}) {
  final List<String> rest = visible
      .where((String p) => p != lanMusicRootToken && !lanIsHiddenDest(p))
      .toList();
  return <String>[lanMusicRootToken, ...rest];
}

String? pickLanIpv4(
  List<({String name, List<String> addresses})> interfaces, {
  required bool preferWlan,
}) {
  String? first;
  String? wlan;
  for (final ({String name, List<String> addresses}) interface in interfaces) {
    final String name = interface.name.toLowerCase();
    if (name.contains('virtual') || name == 'lo') continue;
    if (interface.addresses.isEmpty) continue;
    final String address = interface.addresses.first;
    // 3.1.05: 169.254.x (sin DHCP) no es la LAN.
    if (address.startsWith('169.254.')) continue;
    first ??= address;
    if (preferWlan && lanIsWlanName(name)) {
      wlan ??= address;
    }
  }
  if (preferWlan && wlan != null) return wlan;
  return first;
}

/// Un intento y 3 reintentos. Las esperas son 1 s, 2 s y 4 s.
/// 403 no se reintenta. 200 termina. El resto y los errores de red sí.
Future<int> lanSendWithRetry(
  Future<int> Function() attempt, {
  Duration timeout = lanSendTimeout,
  List<Duration> backoff = lanSendBackoff,
  int maxAttempts = lanSendMaxAttempts,
  Future<void> Function(Duration delay)? wait,
  LanCancelToken? cancel,
}) async {
  final Future<void> Function(Duration delay) pause =
      wait ?? (Duration delay) => Future<void>.delayed(delay);
  Object? lastError;
  for (var attemptIndex = 0; attemptIndex < maxAttempts; attemptIndex++) {
    if (cancel != null && cancel.isCancelled) {
      throw const LanCancelledException();
    }
    if (attemptIndex > 0) {
      final Duration backoffDelay = backoff[attemptIndex - 1];
      if (cancel != null) {
        await cancel.delay(backoffDelay);
        if (cancel.isCancelled) throw const LanCancelledException();
      } else {
        await pause(backoffDelay);
      }
    }
    try {
      final int code = await attempt().timeout(timeout);
      if (cancel != null && cancel.isCancelled) {
        throw const LanCancelledException();
      }
      if (code == 200 || code == 403 || attemptIndex == maxAttempts - 1) {
        return code;
      }
    } catch (e) {
      if (cancel != null && cancel.isCancelled) {
        throw const LanCancelledException();
      }
      lastError = e;
      if (attemptIndex == maxAttempts - 1) rethrow;
    }
  }
  throw lastError ?? StateError('lan send');
}

/// KILL SWITCH: cancelacion cooperativa de un Job LAN. Al cancelar cierra
/// los clientes HTTP registrados (corta la peticion en vuelo) y despierta
/// las esperas de backoff, sin esperar al siguiente archivo.
class LanCancelToken {
  bool _cancelled = false;
  final List<void Function()> _onCancel = <void Function()>[];
  final List<Completer<void>> _sleepers = <Completer<void>>[];

  bool get isCancelled => _cancelled;

  void cancel() {
    if (_cancelled) return;
    _cancelled = true;
    final List<void Function()> hooks = List<void Function()>.of(_onCancel);
    _onCancel.clear();
    for (final void Function() hook in hooks) {
      try {
        hook();
      } catch (_) {}
    }
    for (final Completer<void> sleeper in List<Completer<void>>.of(_sleepers)) {
      if (!sleeper.isCompleted) sleeper.complete();
    }
    _sleepers.clear();
  }

  /// Ejecuta [hook] al cancelar (o ya mismo si ya esta cancelado).
  void onCancel(void Function() hook) {
    if (_cancelled) {
      try {
        hook();
      } catch (_) {}
      return;
    }
    _onCancel.add(hook);
  }

  /// Espera [duration] o hasta la cancelacion, lo que ocurra primero.
  Future<void> delay(Duration duration) async {
    if (_cancelled || duration <= Duration.zero) return;
    final Completer<void> sleeper = Completer<void>();
    _sleepers.add(sleeper);
    final Timer timer = Timer(duration, () {
      if (!sleeper.isCompleted) sleeper.complete();
    });
    await sleeper.future;
    timer.cancel();
    _sleepers.remove(sleeper);
  }
}

class LanCancelledException implements Exception {
  const LanCancelledException();

  @override
  String toString() => 'LanCancelledException';
}

/// Carpeta remota real (parametro `dir` de `/api/files`) donde cae un
/// archivo PUSH: el destino elegido mas la subcarpeta espejo [relativeFolder],
/// igual que arma el receptor (`dir` + `rel`).
String lanPushListDir(String? selectedRemote, String relativeFolder) {
  final String selected = (selectedRemote == null || selectedRemote.isEmpty)
      ? lanMusicRootToken
      : selectedRemote;
  final String rel = relativeFolder
      .replaceAll('\\', '/')
      .replaceAll(RegExp(r'^/+|/+$'), '');
  if (rel.isEmpty) return selected;
  final String base = lanStripRoot(
    selected,
  ).replaceAll('\\', '/').replaceAll(RegExp(r'^/+|/+$'), '');
  if (base.isEmpty) return rel;
  return '$base/$rel';
}

/// Lista `GET /api/files?dir=[dir]` del receptor. Ante error o respuesta
/// distinta de 200 devuelve vacio: no se salta nada y se envia como antes.
Future<List<dynamic>> lanFetchRemoteFileList(
  http.Client client,
  String ip,
  int port,
  String dir, {
  Duration timeout = const Duration(seconds: 4),
}) async {
  try {
    final http.Response response = await client
        .get(
          Uri.parse(
            'http://$ip:$port/api/files?dir=${Uri.encodeComponent(dir)}',
          ),
        )
        .timeout(timeout);
    if (response.statusCode != 200) return <dynamic>[];
    final Object? decoded = jsonDecode(response.body);
    if (decoded is List) return decoded;
  } catch (_) {}
  return <dynamic>[];
}

/// PUSH no destructivo: no se suben bytes si el archivo ya esta en la lista
/// remota de SU carpeta destino con tamano > 0 y `ow=0` (misma regla que el
/// salto existente). Los `.lrc` nunca se saltan (aproximada -> confirmada).
bool lanPushSkipBytes({
  required Iterable<dynamic> remote,
  required String fileName,
  required bool overwrite,
  required bool isLrc,
}) {
  if (overwrite || isLrc) return false;
  return lanRemoteHas(remote, fileName) &&
      lanRemoteHasNonEmpty(remote, fileName);
}

/// 3.1.07: un intento de subida (escritorio). Arma el multipart en cada
/// intento y vacia la respuesta para que el socket vuelva al pool (Keep-Alive).
Future<int> lanUploadOnce(http.Client client, Uri uri, String path) async {
  final http.MultipartRequest request = http.MultipartRequest('POST', uri);
  request.files.add(await http.MultipartFile.fromPath('file', path));
  final http.StreamedResponse response = await client.send(request);
  final int status = response.statusCode;
  await response.stream.drain<void>();
  return status;
}

/// #14: subida binaria directa sin MultipartRequest/MimeMultipartTransformer
/// (Keep-Alive, streaming con backpressure, sin copiar a RAM).
Future<int> lanUploadRawOnce(
  HttpClient client,
  Uri uri,
  String path, {
  String? fileName,
}) async {
  final File file = File(path);
  final int length = await file.length();
  final String name = fileName ?? lanBaseName(path);
  final HttpClientRequest request = await client.postUrl(uri);
  request.headers.contentType = ContentType.binary;
  request.contentLength = length;
  request.headers.set('x-lan-filename', Uri.encodeComponent(name));
  await request.addStream(file.openRead());
  final HttpClientResponse response = await request.close();
  final int status = response.statusCode;
  await response.drain<void>();
  return status;
}

/// #14: descarga directa en PULL con escritura atomica `.part`, backpressure,
/// timeout de inactividad y limpieza garantizada del `.part` ante corte/error.
Future<int> lanDownloadOnce(
  HttpClient client,
  Uri uri,
  File saveFile, {
  required bool overwrite,
  required bool isLrc,
  void Function(bool written)? onWritten,
  Duration idleTimeout = lanUploadIdleTimeout,
}) async {
  onWritten?.call(false);
  final HttpClientRequest request = await client.getUrl(uri);
  final HttpClientResponse response = await request.close();
  final int status = response.statusCode;
  if (status != 200) {
    await response.drain<void>();
    return status;
  }
  if (isLrc) {
    final List<int> bytes = <int>[];
    await for (final List<int> c in response) {
      bytes.addAll(c);
    }
    final bool written = await lanApplyPulledLrc(
      saveFile: saveFile,
      bytes: bytes,
      overwrite: overwrite,
    );
    onWritten?.call(written);
    return 200;
  }
  final File tmp = File('${saveFile.path}$lanPartSuffix');
  final IOSink sink = tmp.openWrite();
  try {
    await lanPipeUploadPart(response, sink, idleTimeout: idleTimeout);
    await sink.close();
  } catch (_) {
    try {
      await sink.close();
    } catch (_) {}
    try {
      if (tmp.existsSync()) tmp.deleteSync();
    } catch (_) {}
    rethrow;
  }
  final bool existsNow = saveFile.existsSync();
  final int sizeNow = existsNow ? saveFile.lengthSync() : 0;
  if (!lanShouldWriteExisting(
    exists: existsNow,
    existingSize: sizeNow,
    overwrite: overwrite,
  )) {
    try {
      if (tmp.existsSync()) await tmp.delete();
    } catch (_) {}
    onWritten?.call(false);
    return 200;
  }
  await tmp.rename(saveFile.path);
  onWritten?.call(true);
  return 200;
}

/// 3.1.17: guarda en el `.gatomix.json` del receptor el BPM que llego por
/// LAN Sync, con la ruta local y el mtime del archivo ya escrito. Gana el
/// destino ([lanBpmToSave]); solo `.mp3`. Un fallo no corta la transferencia.
Future<void> lanSaveIncomingBpm(Map<String, Object?> incoming) async {
  final List<TrackMusic> items = <TrackMusic>[];
  incoming.forEach((String path, Object? raw) {
    if (!path.toLowerCase().endsWith('.mp3')) return;
    final double bpm = lanBpmToSave(localBpm: knownBpm(path), incoming: raw);
    if (bpm > 0) items.add((path: path, bpm: bpm, camelot: null));
  });
  if (items.isEmpty) return;
  try {
    await saveTrackMusicBatch(items, stampMtime: true);
  } catch (e) {
    debugPrint('[LAN] BPM no guardado: $e');
  }
}

/// Tope del payload `dna` en la URL/JSON (sin ruta).
const int kLanDnaMaxChars = 1200;

/// Revision incremental que sube al terminar una transferencia LAN Sync para
/// disparar refresco general de biblioteca/energia/letras.
final ValueNotifier<int> lanSyncLibraryRevision = ValueNotifier<int>(0);

/// Empaqueta el ADN acustico (`energy`, `energyRaw`, `energyLevel`,
/// `camelot`, etc.) de [path] en base64url sin ruta, o '' si no hay datos.
String lanDnaPack(String path) {
  try {
    final TrackDnaEntry? e = readTrackDna(path);
    if (e == null || e.isEmpty) return '';
    final Map<String, dynamic> j = e.toJson();
    if (j.isEmpty) return '';
    final String s = base64Url.encode(utf8.encode(jsonEncode(j)));
    return s.length <= kLanDnaMaxChars ? s : '';
  } catch (_) {
    return '';
  }
}

/// Parametro `&dna=` para `/api/upload` ('' sin datos). Un receptor viejo lo ignora.
String lanDnaQuery(String path) {
  final String s = lanDnaPack(path);
  return s.isEmpty ? '' : '&dna=$s';
}

/// Desempaqueta [raw] (texto de [lanDnaPack]) a [TrackDnaEntry]; null si invalido.
TrackDnaEntry? lanDnaUnpack(Object? raw) {
  if (raw is! String || raw.isEmpty || raw.length > kLanDnaMaxChars) {
    return null;
  }
  try {
    final Object? j = jsonDecode(utf8.decode(base64Url.decode(raw)));
    if (j is! Map) return null;
    final TrackDnaEntry? e = TrackDnaEntry.fromJson(j);
    return (e == null || e.isEmpty) ? null : e;
  } catch (_) {
    return null;
  }
}

/// Fusiona en el store local del receptor el ADN recibido por pista
/// ([incoming] = ruta LOCAL ya escrita -> texto de [lanDnaPack]).
/// Por defecto [overwrite] es false (no pisa ADN existente).
Future<int> lanSaveIncomingDna(
  Map<String, Object?> incoming, {
  bool overwrite = false,
}) async {
  final List<TrackDnaItem> items = <TrackDnaItem>[];
  incoming.forEach((String path, Object? raw) {
    if (!path.toLowerCase().endsWith('.mp3')) return;
    final TrackDnaEntry? e = lanDnaUnpack(raw);
    if (e != null) items.add((path: path, dna: e));
  });
  if (items.isEmpty) return 0;
  try {
    return await saveTrackDnaBatch(
      items,
      overwrite: overwrite,
      stampMtime: true,
    );
  } catch (e) {
    debugPrint('[LAN] DNA no guardado: $e');
    return 0;
  }
}

/// Dispara recarga real tras finalizar una transferencia LAN Sync:
/// letras ([approxLyricRevision]), store/BPM/tonalidad ([GatomixStore.generation]),
/// cache de energia/DNA ([refreshTrackDnaDir]) y biblioteca ([lanSyncLibraryRevision]).
Future<void> lanNotifySyncReload({
  Iterable<String> touchedDirs = const <String>[],
  bool bumpLyrics = true,
  bool bumpStore = true,
}) async {
  if (bumpLyrics) approxLyricRevision.value++;
  if (bumpStore) GatomixStore.generation++;
  final Set<String> seen = <String>{};
  for (final String dir in touchedDirs) {
    if (dir.isEmpty || !seen.add(dir)) continue;
    await refreshTrackDnaDir(dir);
  }
  lanSyncLibraryRevision.value++;
}

/// Aplica la regla segura de PULL para `.lrc`: una letra confirmada reemplaza
/// una aproximada (`[gmx_approx]`) aunque [overwrite] sea false, pero una
/// confirmada existente nunca se pisa con [overwrite] == false ni por otra
/// aproximada. Devuelve true si se escribio el archivo.
Future<bool> lanApplyPulledLrc({
  required File saveFile,
  required List<int> bytes,
  required bool overwrite,
}) async {
  final String? existing = saveFile.existsSync()
      ? await saveFile.readAsString().catchError((_) => '')
      : null;
  if (!lrcSyncShouldReplace(
    existing: existing,
    incoming: utf8.decode(bytes, allowMalformed: true),
    overwrite: overwrite,
  )) {
    return false;
  }
  await saveFile.writeAsBytes(bytes);
  approxLyricRevision.value++;
  return true;
}

/// Construye el registro ligero de metadatos para un `.mp3` saltado en PUSH,
/// o null si no es `.mp3` o no tiene BPM/bailable/DNA que aportar.
Map<String, Object?>? lanBuildSkippedMp3Meta({
  required File file,
  required String relFolder,
  required String fileName,
}) {
  if (!file.path.toLowerCase().endsWith('.mp3')) return null;
  final double bpm = lanBpm(knownBpm(file.path));
  final String bl = lanBailablePack(file.path);
  final String dna = lanDnaPack(file.path);
  if (bpm <= 0 && bl.isEmpty && dna.isEmpty) return null;
  return <String, Object?>{
    'rel': relFolder,
    'name': fileName,
    if (bpm > 0) 'bpm': bpm,
    if (bl.isNotEmpty) 'bl': bl,
    if (dna.isNotEmpty) 'dna': dna,
  };
}

/// Aplica backfill no destructivo de metadatos (BPM, bailable y DNA) sobre
/// archivos `.mp3` ya existentes en disco sin modificar sus bytes ni su mtime.
/// Bloquea con 403 escrituras sobre `ReGenial` en escritorio y `_K` en movil.
Future<({int status, String message, int updated, Set<String> touchedDirs})>
lanApplyMetaBatch({
  required String baseDir,
  required String dirRel,
  required List<Map<String, Object?>> items,
  required bool mobile,
  required bool overwrite,
  bool Function(String path)? writeBlocked,
}) async {
  final bool Function(String path) isBlocked =
      writeBlocked ?? (String p) => libraryWriteBlocked(p, what: 'lan_meta');
  if (lanUnsafeRel(dirRel)) {
    return (
      status: 400,
      message: 'ruta invalida',
      updated: 0,
      touchedDirs: <String>{},
    );
  }
  if (!mobile && (lanUnderReGenial(dirRel) || isBlocked(baseDir))) {
    return (
      status: 403,
      message: 'ReGenial es de solo lectura',
      updated: 0,
      touchedDirs: <String>{},
    );
  }

  final Map<String, Object?> metaBpm = <String, Object?>{};
  final Map<String, Object?> metaBl = <String, Object?>{};
  final Map<String, Object?> metaDna = <String, Object?>{};
  final Set<String> touchedDirs = <String>{};
  final Map<String, List<String>> dirNames = <String, List<String>>{};
  int matched = 0;

  for (final Map<String, Object?> item in items) {
    final String rel = '${item['rel'] ?? ''}';
    final String name = '${item['name'] ?? ''}';
    if (name.isEmpty || lanUnsafeRel(rel) || lanUnsafeRel(name)) continue;
    final String combinedRel = rel.isEmpty
        ? dirRel
        : (dirRel.isEmpty || dirRel == 'ROOT' ? rel : '$dirRel/$rel');
    final String finalDirPath = rel.isEmpty
        ? baseDir
        : '$baseDir${Platform.pathSeparator}${rel.replaceAll('\\', '/').replaceAll('/', Platform.pathSeparator)}';
    if (!mobile && (lanUnderReGenial(combinedRel) || isBlocked(finalDirPath))) {
      return (
        status: 403,
        message: 'ReGenial es de solo lectura',
        updated: 0,
        touchedDirs: <String>{},
      );
    }
    if (mobile && lanIsKaraokeFile(lanBaseName(name))) {
      return (
        status: 403,
        message: 'karaoke _K solo entre computadoras',
        updated: 0,
        touchedDirs: <String>{},
      );
    }
    if (lanIsBlockedAudio(name) || !name.toLowerCase().endsWith('.mp3')) {
      continue;
    }
    final Directory dir = Directory(finalDirPath);
    if (!dir.existsSync()) continue;
    final List<String> present = dirNames.putIfAbsent(
      dir.path,
      () => dir
          .listSync(followLinks: false)
          .whereType<File>()
          .map((File e) => lanBaseName(e.path))
          .toList(),
    );
    final String resolved = lanResolveName(present, name);
    final String savePath = '${dir.path}${Platform.pathSeparator}$resolved';
    if (mobile && lanIsKaraokeFile(lanBaseName(savePath))) {
      return (
        status: 403,
        message: 'karaoke _K solo entre computadoras',
        updated: 0,
        touchedDirs: <String>{},
      );
    }
    final File f = File(savePath);
    if (!f.existsSync() || f.lengthSync() <= 0) continue;
    bool hasAny = false;
    if (item['bpm'] != null) {
      metaBpm[savePath] = item['bpm'];
      hasAny = true;
    }
    if (item['bl'] != null) {
      metaBl[savePath] = item['bl'];
      hasAny = true;
    }
    if (item['dna'] != null) {
      metaDna[savePath] = item['dna'];
      hasAny = true;
    }
    if (hasAny) {
      touchedDirs.add(f.parent.path);
      matched++;
    }
  }

  if (metaBpm.isNotEmpty) await lanSaveIncomingBpm(metaBpm);
  if (metaBl.isNotEmpty) await lanSaveIncomingBailable(metaBl);
  if (metaDna.isNotEmpty) {
    await lanSaveIncomingDna(metaDna, overwrite: overwrite);
  }
  return (
    status: 200,
    message: 'OK',
    updated: matched,
    touchedDirs: touchedDirs,
  );
}

/// Envia backfill de metadatos a `/api/meta` en lotes secuenciales de maximo
/// [chunkSize] items (100 por defecto). Un receptor viejo que responda 404/405
/// corta de inmediato sin marcar fallo ni enviar lotes restantes.
Future<bool> lanSendMetaBackfill(
  http.Client client,
  Uri uri,
  Map<String, Object?> payload, {
  Duration timeout = const Duration(seconds: 10),
  int chunkSize = 100,
}) async {
  final Object? rawItems = payload['items'];
  final List<Map<String, Object?>> batches = <Map<String, Object?>>[];
  if (rawItems is List && chunkSize > 0 && rawItems.length > chunkSize) {
    for (int i = 0; i < rawItems.length; i += chunkSize) {
      final int end =
          i + chunkSize < rawItems.length ? i + chunkSize : rawItems.length;
      batches.add(<String, Object?>{
        ...payload,
        'items': rawItems.sublist(i, end),
      });
    }
  } else {
    batches.add(payload);
  }
  for (final Map<String, Object?> batch in batches) {
    try {
      final http.Response response = await client
          .post(
            uri,
            headers: const <String, String>{'content-type': 'application/json'},
            body: jsonEncode(batch),
          )
          .timeout(timeout);
      if (response.statusCode == 404 || response.statusCode == 405) {
        return false;
      }
      if (response.statusCode != 200) return false;
    } catch (_) {
      return false;
    }
  }
  return true;
}

/// Sin datos del emisor durante este tiempo, la subida se da por cortada.
const Duration lanUploadIdleTimeout = Duration(seconds: 20);

/// Copia [part] a [sink]. Lanza si el stream falla o si pasan [idleTimeout]
/// sin recibir datos (conexion cortada que el socket no avisa).
Future<void> lanPipeUploadPart(
  Stream<List<int>> part,
  IOSink sink, {
  Duration idleTimeout = lanUploadIdleTimeout,
}) async {
  final StreamController<List<int>> controller = StreamController<List<int>>();
  StreamSubscription<List<int>>? sub;
  Timer? idle;
  void arm() {
    idle?.cancel();
    idle = Timer(idleTimeout, () {
      if (!controller.isClosed) {
        controller.addError(TimeoutException('lan upload idle'));
        unawaited(controller.close());
      }
      unawaited(sub?.cancel());
    });
  }

  controller.onListen = () {
    arm();
    sub = part.listen(
      (List<int> chunk) {
        arm();
        if (!controller.isClosed) controller.add(chunk);
      },
      onError: (Object e, StackTrace st) {
        idle?.cancel();
        if (!controller.isClosed) {
          controller.addError(e, st);
          unawaited(controller.close());
        }
      },
      onDone: () {
        idle?.cancel();
        if (!controller.isClosed) unawaited(controller.close());
      },
      cancelOnError: true,
    );
  };
  controller.onPause = () => sub?.pause();
  controller.onResume = () => sub?.resume();
  controller.onCancel = () async {
    idle?.cancel();
    await sub?.cancel();
  };

  try {
    await sink.addStream(controller.stream);
    await sink.flush();
  } finally {
    idle?.cancel();
    try {
      await sub?.cancel();
    } catch (_) {}
    if (!controller.isClosed) {
      try {
        await controller.close();
      } catch (_) {}
    }
  }
}

/// Resuelve escritura no destructiva en `POST /api/upload`. Si el archivo ya
/// existe con tamanio > 0 y `overwrite == false`, drena el stream sin tocar
/// disco, pero conserva la ruta de los `.mp3` en [receivedMp3] y su carpeta
/// en [receivedDirs] para fusionar `bpm`/`bl`/`dna` sin sobrescribir audio.
Future<bool> lanReceiveUploadFile({
  required String savePath,
  required Stream<List<int>> part,
  required bool overwrite,
  required List<String> receivedMp3,
  required Set<String> receivedDirs,
  Duration idleTimeout = lanUploadIdleTimeout,
}) async {
  final File dest = File(savePath);
  final bool destExists = dest.existsSync();
  final int destSize = destExists ? dest.lengthSync() : 0;
  if (!lanShouldWriteExisting(
    exists: destExists,
    existingSize: destSize,
    overwrite: overwrite,
  )) {
    await part.drain<void>();
    if (savePath.toLowerCase().endsWith('.mp3') && destSize > 0) {
      receivedMp3.add(savePath);
      receivedDirs.add(dest.parent.path);
    }
    return false;
  }
  // 3.1.05: escritura atomica; un .part viejo se sobrescribe.
  // KILL SWITCH: si el emisor corta el cuerpo (o deja de enviar), se cierra
  // y borra el temporal; nunca se renombra un archivo final parcial.
  final File tmp = File('$savePath$lanPartSuffix');
  final IOSink sink = tmp.openWrite();
  try {
    await lanPipeUploadPart(part, sink, idleTimeout: idleTimeout);
    await sink.close();
  } catch (_) {
    try {
      await sink.close();
    } catch (_) {}
    try {
      if (tmp.existsSync()) tmp.deleteSync();
    } catch (_) {}
    rethrow;
  }
  await tmp.rename(savePath);
  receivedDirs.add(dest.parent.path);
  if (savePath.toLowerCase().endsWith('.mp3')) {
    receivedMp3.add(savePath);
  }
  return true;
}

/// Aplica `bpm`, `bl` y `dna` del query de `POST /api/upload` sobre los `.mp3`
/// recibidos o existentes, respetando `ow == '1'` para no sobrescribir datos.
Future<void> lanApplyUploadMeta({
  required List<String> receivedMp3,
  required Map<String, String> query,
}) async {
  if (receivedMp3.isEmpty) return;
  if (query['bpm'] != null) {
    await lanSaveIncomingBpm(<String, Object?>{
      for (final String p in receivedMp3) p: query['bpm'],
    });
  }
  if (query['bl'] != null) {
    await lanSaveIncomingBailable(<String, Object?>{
      for (final String p in receivedMp3) p: query['bl'],
    });
  }
  if (query['dna'] != null) {
    await lanSaveIncomingDna(
      <String, Object?>{
        for (final String p in receivedMp3) p: query['dna'],
      },
      overwrite: query['ow'] == '1',
    );
  }
}

/// #14: acumula metadatos y carpetas recibidas durante una rafaga de
/// `POST /api/upload` para persistir y refrescar UNA sola vez al cerrar el
/// lote (`/api/sync_complete` o temporizador de respaldo), evitando bloqueos
/// sincronos y escrituras repetidas de `.gatomix.json` / `.gatomix_bailable.json`
/// por cada cancion.
class LanUploadBatchAccumulator {
  final Map<String, Object?> _bpm = <String, Object?>{};
  final Map<String, Object?> _bl = <String, Object?>{};
  final Map<String, Object?> _dna = <String, Object?>{};
  bool _dnaOverwrite = false;
  final Set<String> _touchedDirs = <String>{};
  bool _receivedLrc = false;
  bool _receivedMp3 = false;
  final Map<String, List<String>> _dirNamesCache = <String, List<String>>{};
  int _inFlight = 0;
  Timer? _fallbackTimer;

  bool get isActive => _inFlight > 0 || _fallbackTimer != null;

  bool get hasPending =>
      _bpm.isNotEmpty ||
      _bl.isNotEmpty ||
      _dna.isNotEmpty ||
      _touchedDirs.isNotEmpty ||
      _receivedLrc ||
      _receivedMp3;

  void beginRequest() {
    _inFlight++;
    _fallbackTimer?.cancel();
    _fallbackTimer = null;
  }

  void endRequest() {
    if (_inFlight > 0) _inFlight--;
  }

  Future<List<String>> listDirNames(Directory dir) async {
    final List<String>? cached = _dirNamesCache[dir.path];
    if (cached != null) return cached;
    final List<String> present = await dir
        .list(followLinks: false)
        .where((FileSystemEntity e) => e is File)
        .map((FileSystemEntity e) => lanBaseName(e.path))
        .toList();
    _dirNamesCache[dir.path] = present;
    return present;
  }

  void rememberWrittenName(String dirPath, String fileName) {
    final List<String>? cached = _dirNamesCache[dirPath];
    if (cached == null) return;
    final String lower = fileName.toLowerCase();
    if (!cached.any((String n) => n.toLowerCase() == lower)) {
      cached.add(fileName);
    }
  }

  void recordUpload({
    required List<String> receivedMp3,
    required Set<String> receivedDirs,
    required bool receivedLrc,
    required Map<String, String> query,
  }) {
    if (receivedDirs.isNotEmpty) _touchedDirs.addAll(receivedDirs);
    if (receivedLrc) _receivedLrc = true;
    if (receivedMp3.isNotEmpty) {
      _receivedMp3 = true;
      final String? bpm = query['bpm'];
      final String? bl = query['bl'];
      final String? dna = query['dna'];
      if (query['ow'] == '1') _dnaOverwrite = true;
      for (final String p in receivedMp3) {
        if (bpm != null) _bpm[p] = bpm;
        if (bl != null) _bl[p] = bl;
        if (dna != null) _dna[p] = dna;
      }
    }
  }

  void scheduleFallbackFlush(
    Duration delay,
    Future<void> Function() onFlush,
  ) {
    _fallbackTimer?.cancel();
    _fallbackTimer = Timer(delay, () {
      _fallbackTimer = null;
      unawaited(onFlush());
    });
  }

  void cancelFallbackFlush() {
    _fallbackTimer?.cancel();
    _fallbackTimer = null;
  }

  Future<bool> flush({
    Iterable<String> extraDirs = const <String>[],
    bool forceReload = false,
    Future<void> Function(
      Map<String, Object?> bpm,
      Map<String, Object?> bl,
      Map<String, Object?> dna,
      bool dnaOverwrite,
    )?
    saveMeta,
    Future<void> Function(Set<String> dirs, bool bumpLyrics, bool bumpStore)?
    reload,
    void Function()? scanFolders,
    void Function()? reloadFolder,
  }) async {
    cancelFallbackFlush();
    final Map<String, Object?> bpm = Map<String, Object?>.of(_bpm);
    final Map<String, Object?> bl = Map<String, Object?>.of(_bl);
    final Map<String, Object?> dna = Map<String, Object?>.of(_dna);
    final bool dnaOw = _dnaOverwrite;
    final Set<String> dirs = <String>{..._touchedDirs, ...extraDirs};
    final bool bumpLyrics = _receivedLrc;
    final bool bumpStore = _receivedMp3 || bpm.isNotEmpty || dna.isNotEmpty;

    _bpm.clear();
    _bl.clear();
    _dna.clear();
    _dnaOverwrite = false;
    _touchedDirs.clear();
    _receivedLrc = false;
    _receivedMp3 = false;
    _dirNamesCache.clear();

    final bool hadWork =
        bpm.isNotEmpty ||
        bl.isNotEmpty ||
        dna.isNotEmpty ||
        dirs.isNotEmpty ||
        bumpLyrics ||
        bumpStore;
    if (!hadWork && !forceReload) return false;

    if (bpm.isNotEmpty || bl.isNotEmpty || dna.isNotEmpty) {
      if (saveMeta != null) {
        await saveMeta(bpm, bl, dna, dnaOw);
      } else {
        if (bpm.isNotEmpty) await lanSaveIncomingBpm(bpm);
        if (bl.isNotEmpty) await lanSaveIncomingBailable(bl);
        if (dna.isNotEmpty) await lanSaveIncomingDna(dna, overwrite: dnaOw);
      }
    }
    if (reload != null) {
      await reload(dirs, bumpLyrics || forceReload, bumpStore || forceReload);
    } else {
      await lanNotifySyncReload(
        touchedDirs: dirs,
        bumpLyrics: bumpLyrics || forceReload,
        bumpStore: bumpStore || forceReload,
      );
    }
    scanFolders?.call();
    reloadFolder?.call();
    return true;
  }
}

class LanSyncWorkspace extends ConsumerStatefulWidget {
  const LanSyncWorkspace({super.key});

  @override
  ConsumerState<LanSyncWorkspace> createState() => _LanSyncWorkspaceState();
}

class _LanSyncWorkspaceState extends ConsumerState<LanSyncWorkspace>
    with SingleTickerProviderStateMixin {
  String _localIp = "Buscando red...";
  final int _restPort = 55055;

  HttpServer? _server;
  bool _isSweeping = true;
  bool _isManualSweeping = false;

  final Map<String, String> _discoveredDevices = {};
  String? _selectedDeviceIp;
  String? _selectedDeviceName;

  List<String> _localFolderPaths = [];
  final Set<String> _expandedLocalPaths = {};
  String? _selectedLocalPath;
  List<File> _currentLocalFiles = [];
  final Set<String> _selectedFilesToTransfer = {};

  List<String> _remoteFolderPaths = [];
  final Set<String> _expandedRemotePaths = {};
  String? _selectedRemotePath;

  // 🛠️ REFACTOR ESTRUCTURAL: Ahora soporta metadata estructurada JSON
  List<dynamic> _currentRemoteFiles = [];

  bool _isTransferring = false;
  bool _cancelRequested = false;
  LanCancelToken? _jobCancel;
  bool _overwriteExisting = false;
  bool _isPushMode = true;
  bool _sendKaraoke = true; // 3.1.15: enviar/extraer tambien los _K.mp3

  /// DIF-94: plataforma (`os` de `/api/whoami`) de cada equipo remoto.
  final Map<String, String> _peerOs = <String, String>{};

  /// #14: pares que anuncian `raw_upload: true` en `/api/whoami`.
  final Map<String, bool> _peerRawUpload = <String, bool>{};

  String get _localOs => PlatformRegistry.os.name;

  /// DIF-94: el destino de esta transferencia admite karaoke `_K`.
  bool get _karaokeDestOk => lanKaraokeAllowed(
    push: _isPushMode,
    localOs: _localOs,
    peerOs: _selectedDeviceIp == null ? null : _peerOs[_selectedDeviceIp!],
  );

  /// DIF-94: se envian/extraen `_K` solo si el usuario lo dejo activo Y el
  /// destino es una computadora.
  bool get _karaokeOn => _sendKaraoke && _karaokeDestOk;

  /// DIF-94: nombre de un archivo remoto.
  static String _remoteName(dynamic r) => r is Map ? '${r['name']}' : '$r';
  double _transferProgress = 0.0;
  String _currentLog = "Iniciando protocolos de seguridad y red...";
  int _totalFiles = 0;
  int _currentFileIndex = 0;
  int _successfulTransfers = 0;
  int _skippedTransfers = 0;
  int _existedTransfers = 0;
  int _failedTransfers = 0;
  final List<File> _retryPush = <File>[];
  final List<String> _retryPull = <String>[];
  bool _lanFinalRed = false;

  bool get _lanMobile => Platform.isAndroid || Platform.isIOS;

  final Set<String> _recentReceivedDirs = <String>{};
  final LanUploadBatchAccumulator _uploadBatch = LanUploadBatchAccumulator();

  Future<void> _flushPendingReceivedBatch({bool showModal = false}) async {
    final Set<String> extra = <String>{
      ..._recentReceivedDirs,
      ?_selectedLocalPath,
    };
    _recentReceivedDirs.clear();
    await _uploadBatch.flush(
      extraDirs: extra,
      forceReload: showModal,
      reload: (Set<String> dirs, bool bumpLyrics, bool bumpStore) =>
          _triggerLibraryReload(
            touchedDirs: dirs,
            bumpLyrics: bumpLyrics,
            bumpStore: bumpStore,
          ),
      scanFolders: () {
        if (mounted) _scanLocalMusicFolders();
      },
      reloadFolder: () {
        if (mounted && _selectedLocalPath != null) {
          _loadFilesInFolder(_selectedLocalPath!);
        }
      },
    );
    if (showModal && mounted) _showDidacticSuccessModal();
    if (_passiveOk) _startNetworkSweeper();
  }

  Future<void> _triggerLibraryReload({
    Iterable<String> touchedDirs = const <String>[],
    bool bumpLyrics = true,
    bool bumpStore = true,
  }) async {
    await lanNotifySyncReload(
      touchedDirs: touchedDirs,
      bumpLyrics: bumpLyrics,
      bumpStore: bumpStore,
    );
    if (!mounted) return;
    try {
      await ref.read(directoryProvider.notifier).refreshCurrentPath();
    } catch (_) {}
    try {
      await ref.read(liveDjDirectoryProvider.notifier).refreshCurrentPath();
    } catch (_) {}
  }

  // 🎤 KARAOKE STATE MANAGER
  final List<Map<String, dynamic>> _karaokeQueue = [];
  final Map<String, int> _currentVotes = {'🔥': 0, '💩': 0, '👏': 0};

  late AnimationController _radarController;

  // 3.1.21: visibilidad de la pestana (TickerStack) y un solo bucle pasivo.
  bool _lanVisible = false;
  bool _sweeperRunning = false;

  bool get _passiveOk =>
      !_isTransferring &&
      !_uploadBatch.isActive &&
      lanPassiveSweepAllowed(
        mounted: mounted,
        sweeping: _isSweeping,
        visible: _lanVisible,
        mobile: _lanMobile,
        serverUp: _server != null,
      );

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final bool v = TickerMode.valuesOf(context).enabled;
    if (v == _lanVisible) return;
    _lanVisible = v;
    if (v) _startNetworkSweeper(); // al volver a la pestana
  }

  @override
  void initState() {
    super.initState();
    _radarController = AnimationController(
      vsync: this,
      duration: const Duration(seconds: 2),
    ); // 3.1.18: gira solo durante un barrido (_radarSpin).

    _bootSequence();
  }

  @override
  void dispose() {
    _uploadBatch.cancelFallbackFlush();
    _radarController.dispose();
    _isSweeping = false;
    _server?.close(force: true);
    super.dispose();
  }

  // 🛠️ UTILIDADES DE FORMATEO (Explorador Profesional)
  String _formatSize(int bytes) {
    if (bytes < 1024) return "$bytes B";
    if (bytes < 1024 * 1024) return "${(bytes / 1024).toStringAsFixed(1)} KB";
    return "${(bytes / (1024 * 1024)).toStringAsFixed(2)} MB";
  }

  String _formatDate(int millis) {
    final d = DateTime.fromMillisecondsSinceEpoch(millis);
    return "${d.year}-${d.month.toString().padLeft(2, '0')}-${d.day.toString().padLeft(2, '0')} ${d.hour.toString().padLeft(2, '0')}:${d.minute.toString().padLeft(2, '0')}";
  }

  String _getBaseMusicPath() {
    if (Platform.isIOS) return IphoneLibrary.musicRoot;
    return Platform.isWindows
        ? '${Platform.environment['USERPROFILE']}\\Music'
        : (Platform.isAndroid
              ? '/storage/emulated/0/Music'
              : '${Platform.environment['HOME']}/Music');
  }

  Future<void> _bootSequence() async {
    if (_lanMobile) {
      _scanLocalMusicFolders();
      await _bootRestServer();
      if (_server != null) _startNetworkSweeper();
      await _ensurePermissionsAndFirewall();
      if (_server == null) {
        await _bootRestServer();
        if (_server != null) _startNetworkSweeper();
      }
      return;
    }
    await _ensurePermissionsAndFirewall();
    _scanLocalMusicFolders();
    await _bootRestServer();
    _startNetworkSweeper();
  }

  Future<void> _ensurePermissionsAndFirewall() async {
    if (Platform.isAndroid) {
      setState(() => _currentLog = "⚙️ Solicitando permisos de Android...");
      await Permission.audio.request();
      await Permission.storage.request();
      if (await Permission.manageExternalStorage.isDenied) {
        await Permission.manageExternalStorage.request();
      }
    }

    if (Platform.isWindows) {
      try {
        setState(() => _currentLog = "⚙️ Auditando Windows Defender...");
        // 3.2.35: regla GatoMix; las viejas (DiFogo y marca anterior) se
        // borran si existen, sin duplicar. Es por puerto, no por exe.
        const oldRules = <String>[
          'DJ'
              'Studio'
              ' REST Server',
          'DiFogo REST Server',
        ];
        const newRule = 'GatoMix REST Server';
        final List<String> hadOld = <String>[];
        for (final String oldRule in oldRules) {
          final oldCmd = await Process.run('powershell', [
            '-Command',
            'Get-NetFirewallRule -DisplayName "$oldRule" -ErrorAction SilentlyContinue',
          ]);
          if (oldCmd.stdout.toString().contains(oldRule)) hadOld.add(oldRule);
        }
        final newCmd = await Process.run('powershell', [
          '-Command',
          'Get-NetFirewallRule -DisplayName "$newRule" -ErrorAction SilentlyContinue',
        ]);
        final hasNew = newCmd.stdout.toString().contains(newRule);
        if (hadOld.isNotEmpty || !hasNew) {
          setState(
            () => _currentLog = "⚠️ Escalando privilegios (Acepte el UAC)...",
          );
          final script = StringBuffer();
          for (final String oldRule in hadOld) {
            script.write(
              "Remove-NetFirewallRule -DisplayName '$oldRule' -ErrorAction SilentlyContinue; ",
            );
          }
          if (!hasNew) {
            script.write(
              "New-NetFirewallRule -DisplayName '$newRule' -Direction Inbound -LocalPort $_restPort -Protocol TCP -Action Allow",
            );
          }
          final addCmd =
              '''
          Start-Process powershell -Verb runAs -WindowStyle Hidden -ArgumentList "-Command ${script.toString().trim()}"
          ''';
          await Process.run('powershell', ['-Command', addCmd]);
          await Future.delayed(const Duration(seconds: 2));
        }
      } catch (_) {}
    }
    setState(() => _currentLog = "✅ Permisos nativos asegurados.");
  }

  List<String> _crawlFolders(Directory dir, int currentDepth, int maxDepth) {
    if (currentDepth > maxDepth) return [];
    List<String> paths = [];
    try {
      final entities = dir.listSync(recursive: false, followLinks: false);
      for (var e in entities) {
        if (e is Directory) {
          final name = e.path.split(Platform.pathSeparator).last;
          if (!name.startsWith('.') && !name.startsWith('\$')) {
            paths.add(e.path);
            paths.addAll(_crawlFolders(e, currentDepth + 1, maxDepth));
          }
        }
      }
    } catch (_) {}
    return paths;
  }

  void _showDidacticSuccessModal() {
    showDialog(
      context: context,
      barrierDismissible: false,
      builder: (BuildContext ctx) {
        return AlertDialog(
          backgroundColor: const Color(0xFF101010),
          shape: RoundedRectangleBorder(
            side: const BorderSide(color: Color(0xFF39FF14), width: 3),
            borderRadius: BorderRadius.circular(20),
          ),
          title: const Column(
            children: [
              Icon(Icons.rocket_launch, color: Color(0xFF39FF14), size: 60),
              SizedBox(height: 15),
              Text(
                "¡CLONACIÓN EXITOSA!",
                textAlign: TextAlign.center,
                style: TextStyle(
                  color: Color(0xFF39FF14),
                  fontWeight: FontWeight.w900,
                  fontSize: 24,
                ),
              ),
            ],
          ),
          content: const Text(
            "La base de datos (Laptop) ha terminado de transmitir la música. \n\nHe refrescado automáticamente la memoria de este dispositivo.\n\n🎵 La pista de baile está lista.",
            textAlign: TextAlign.center,
            style: TextStyle(color: Colors.white, fontSize: 16, height: 1.5),
          ),
          actions: [
            Center(
              child: ElevatedButton(
                style: ElevatedButton.styleFrom(
                  backgroundColor: const Color(0xFF39FF14),
                  foregroundColor: Colors.black,
                  padding: const EdgeInsets.symmetric(
                    horizontal: 40,
                    vertical: 15,
                  ),
                ),
                onPressed: () => Navigator.of(ctx).pop(),
                child: const Text(
                  "¡ENTENDIDO!",
                  style: TextStyle(fontWeight: FontWeight.bold, fontSize: 18),
                ),
              ),
            ),
          ],
        );
      },
    );
  }

  void _scanLocalMusicFolders() {
    final baseDir = Directory(_getBaseMusicPath());
    if (baseDir.existsSync()) {
      final paths = _crawlFolders(baseDir, 0, 4);
      paths.sort((a, b) => a.toLowerCase().compareTo(b.toLowerCase()));
      setState(() => _localFolderPaths = paths);
    }
  }

  void _loadFilesInFolder(String path) {
    setState(() {
      _selectedLocalPath = path;
      try {
        _currentLocalFiles = Directory(path)
            .listSync(recursive: false, followLinks: false)
            .whereType<File>()
            .where((f) {
              return lanSyncable(f.path);
            })
            .toList();
        _currentLocalFiles.sort(
          (a, b) => a.uri.pathSegments.last.toLowerCase().compareTo(
            b.uri.pathSegments.last.toLowerCase(),
          ),
        );
      } catch (_) {
        _currentLocalFiles = [];
      }
      _selectedFilesToTransfer.clear();
    });
  }

  List<File> _getFilesRecursively(Directory dir, [int depth = 0]) {
    if (depth > 5) return [];
    List<File> result = [];
    try {
      final entities = dir.listSync(recursive: false, followLinks: false);
      for (var e in entities) {
        if (e is File) {
          if (lanSyncable(e.path) &&
              (_karaokeOn || !lanIsKaraokeFile(e.path))) {
            result.add(e);
          }
        } else if (e is Directory) {
          final name = e.path.split(Platform.pathSeparator).last;
          if (!name.startsWith('.') && !name.startsWith('\$')) {
            result.addAll(_getFilesRecursively(e, depth + 1));
          }
        }
      }
    } catch (_) {}
    return result;
  }

  void _toggleSelectAllFiles() {
    setState(() {
      if (_selectedFilesToTransfer.length == _currentLocalFiles.length) {
        _selectedFilesToTransfer.clear();
      } else {
        _selectedFilesToTransfer.addAll(_currentLocalFiles.map((f) => f.path));
      }
    });
  }

  Future<bool> _lanStorageGranted() async {
    if (!Platform.isAndroid) return true;
    if (await Permission.manageExternalStorage.isGranted) return true;
    if (await Permission.storage.isGranted) return true;
    if (await Permission.audio.isGranted) return true;
    return false;
  }

  // 🛠️ API CORE: Endpoints de Aniquilación y Metadata Inyectados
  Future<void> _bootRestServer() async {
    try {
      final interfaces = await NetworkInterface.list(
        type: InternetAddressType.IPv4,
      );
      // 3.1.05: escritorio y movil eligen la IP igual (prefiere Wi-Fi).
      final String? ip = pickLanIpv4(<({String name, List<String> addresses})>[
        for (final NetworkInterface interface in interfaces)
          (
            name: interface.name,
            addresses: <String>[
              for (final InternetAddress address in interface.addresses)
                address.address,
            ],
          ),
      ], preferWlan: true);
      if (ip != null) _localIp = ip;

      _server = await HttpServer.bind(InternetAddress.anyIPv4, _restPort);
      _server!.listen(_handleRestRequests);
      setState(
        () => _currentLog = "✅ Servidor REST activo en $_localIp:$_restPort",
      );
    } catch (e) {
      setState(() => _currentLog = "🔴 Error bind puerto $_restPort: $e");
    }
  }

  String _resolvePath(String relativePath) {
    String base = _getBaseMusicPath();
    if (relativePath.isEmpty || relativePath == 'ROOT') return base;
    if (relativePath.startsWith('ROOT/')) {
      relativePath = relativePath.substring(5);
    }
    return '$base${Platform.pathSeparator}${relativePath.replaceAll('/', Platform.pathSeparator)}';
  }

  void _handleRestRequests(HttpRequest request) async {
    final path = request.uri.path;
    final query = request.uri.queryParameters;

    try {
      if (request.method == 'GET' && path == '/api/whoami') {
        final osInfo = Platform.operatingSystem.toUpperCase();
        final hostInfo = Platform.localHostname;
        request.response
          ..headers.contentType = ContentType.json
          ..write(
            jsonEncode({
              "name": "$osInfo - $hostInfo",
              // DIF-94: plataforma del receptor (decide si viajan los _K).
              "os": Platform.operatingSystem,
              // #14: habilita subida binaria directa sin overhead multipart.
              "raw_upload": true,
            }),
          )
          ..close();
        return;
      }

      if (request.method == 'GET' && path == '/api/tree') {
        final baseMusicPath = _getBaseMusicPath();
        final folderNames = _localFolderPaths.map((p) {
          String rel = p.replaceFirst(baseMusicPath, '');
          if (rel.startsWith(Platform.pathSeparator)) rel = rel.substring(1);
          return rel.replaceAll('\\', '/');
        }).toList();
        folderNames.removeWhere((n) => n.isEmpty);
        request.response
          ..headers.contentType = ContentType.json
          ..write(jsonEncode(folderNames))
          ..close();
        return;
      }

      if (request.method == 'GET' && path == '/api/files') {
        final targetPath = _resolvePath(query['dir'] ?? 'ROOT');
        List<Map<String, dynamic>> filesMetadata = [];
        final dir = Directory(targetPath);

        if (dir.existsSync()) {
          for (var f in dir.listSync(recursive: false).whereType<File>()) {
            if (lanSyncable(f.path)) {
              // 3.1.17: BPM ya resuelto (sin decodificar), nunca la ruta.
              final double bpm = f.path.toLowerCase().endsWith('.mp3')
                  ? lanBpm(knownBpm(f.path))
                  : 0;
              // DIF-82: analisis + marca bailable (sin ruta); '' si no hay.
              final String bl = f.path.toLowerCase().endsWith('.mp3')
                  ? lanBailablePack(f.path)
                  : '';
              // ADN acustico (energia, energyRaw, energyLevel, camelot), sin ruta.
              final String dna = f.path.toLowerCase().endsWith('.mp3')
                  ? lanDnaPack(f.path)
                  : '';
              filesMetadata.add({
                "name": f.uri.pathSegments.last,
                "size_bytes": f.lengthSync(),
                "modified_ms": f.lastModifiedSync().millisecondsSinceEpoch,
                if (bpm > 0) "bpm": bpm,
                if (bl.isNotEmpty) 'bl': bl,
                if (dna.isNotEmpty) 'dna': dna,
              });
            }
          }
        }
        request.response
          ..headers.contentType = ContentType.json
          ..write(jsonEncode(filesMetadata))
          ..close();
        return;
      }

      // 🔍 NUEVO: Catálogo Recursivo para el Motor de Búsqueda del Karaoke
      if (request.method == 'GET' && path == '/api/catalog') {
        final targetPath = _resolvePath('ReGenial');
        List<Map<String, dynamic>> fullCatalog = [];
        final dir = Directory(targetPath);

        if (dir.existsSync()) {
          for (var f in dir.listSync(recursive: true).whereType<File>()) {
            if (f.path.toLowerCase().endsWith('.mp3')) {
              // Extraer nombre y género (nombre de la carpeta padre)
              final fileName = f.uri.pathSegments.last;
              final parentFolder = f.parent.uri.pathSegments.last;

              fullCatalog.add({
                "name": fileName.replaceAll('.mp3', ''),
                "genre": parentFolder,
                "path": f.path, // Ruta absoluta para el reproductor
              });
            }
          }
        }
        request.response
          ..headers.contentType = ContentType.json
          ..write(jsonEncode(fullCatalog))
          ..close();
        return;
      }

      if (request.method == 'GET' && path == '/api/download') {
        if (lanUnsafeRel(query['file'] ?? '')) {
          request.response
            ..statusCode = 400
            ..close();
          return;
        }
        final targetPath = _resolvePath(query['file'] ?? '');
        final file = File(targetPath);
        if (file.existsSync()) {
          final isAudio = targetPath.toLowerCase().endsWith('.mp3');
          request.response
            ..headers.contentType = isAudio
                ? ContentType('audio', 'mpeg')
                : ContentType('text', 'plain')
            ..headers.add('content-length', file.lengthSync().toString());
          try {
            await request.response.addStream(file.openRead());
            await request.response.close();
          } catch (_) {
            try {
              await request.response.close();
            } catch (_) {}
          }
        } else {
          request.response
            ..statusCode = 404
            ..close();
        }
        return;
      }

      if (request.method == 'POST' && path == '/api/upload') {
        final bool lanMobile = Platform.isAndroid || Platform.isIOS;
        if (lanUploadBlocked(
          mobile: lanMobile,
          storageGranted: lanMobile ? await _lanStorageGranted() : true,
        )) {
          request.response
            ..statusCode = lanUploadHttpStatus(
              mobile: true,
              denied: true,
              writeFailed: false,
            )
            ..write('permiso de almacenamiento')
            ..close();
          return;
        }
        var writeFailed = false;
        Object? writeError;
        final relFolder = query['rel'] ?? '';
        // 3.1.36: sin `..`; en Windows/Mac nunca se escribe en Musica/ReGenial.
        final String wantRel =
            '${lanStripRoot(query['dir'] ?? 'ROOT')}/$relFolder';
        if (lanUnsafeRel(query['dir'] ?? 'ROOT') || lanUnsafeRel(relFolder)) {
          request.response
            ..statusCode = 400
            ..write('ruta invalida')
            ..close();
          return;
        }
        if (!lanMobile && lanUnderReGenial(wantRel)) {
          request.response
            ..statusCode = 403
            ..write('ReGenial es de solo lectura')
            ..close();
          return;
        }
        final targetDir = _resolvePath(query['dir'] ?? 'ROOT');

        String finalDirPath = targetDir;
        if (relFolder.isNotEmpty) {
          finalDirPath =
              '$targetDir${Platform.pathSeparator}${relFolder.replaceAll('\\', '/').replaceAll('/', Platform.pathSeparator)}';
        }

        final dir = Directory(finalDirPath);
        try {
          if (!dir.existsSync()) dir.createSync(recursive: true);
        } catch (e) {
          if (lanMobile) {
            request.response
              ..statusCode = lanUploadHttpStatus(
                mobile: true,
                denied: false,
                writeFailed: true,
              )
              ..write('escritura: $e')
              ..close();
            return;
          }
          rethrow;
        }

        final boundary = request.headers.contentType?.parameters['boundary'];
        final String? rawHeaderName = request.headers.value('x-lan-filename');
        final String? rawName = rawHeaderName != null && rawHeaderName.isNotEmpty
            ? Uri.decodeComponent(rawHeaderName)
            : query['name'];
        // 3.1.17: mp3 recibidos; su BPM llega en `?bpm=` de la URL.
        final List<String> receivedMp3 = <String>[];
        final Set<String> receivedDirs = <String>{};
        bool receivedLrc = false;
        Future<int?> handleIncomingFile(
          String incomingName,
          Stream<List<int>> part,
        ) async {
          if (incomingName.isEmpty || lanUnsafeRel(incomingName)) {
            await part.drain<void>();
            request.response
              ..statusCode = 400
              ..write('nombre invalido')
              ..close();
            return 400;
          }
          final List<String> present = await _uploadBatch.listDirNames(dir);
          final String resolvedName = lanResolveName(present, incomingName);
          final String savePath =
              '${dir.path}${Platform.pathSeparator}$resolvedName';
          // DIF-94: un telefono (Android/iPhone) no recibe karaoke _K
          // de un emisor viejo. No se escribe nada ni se borra nada.
          if (lanMobile && lanIsKaraokeFile(lanBaseName(savePath))) {
            await part.drain<void>();
            request.response
              ..statusCode = 403
              ..write('karaoke _K solo entre computadoras')
              ..close();
            return 403;
          }
          // Audio estrictamente .mp3 y solo archivos sincronizables.
          if (lanIsBlockedAudio(lanBaseName(savePath)) ||
              !lanSyncable(lanBaseName(savePath))) {
            await part.drain<void>();
            request.response
              ..statusCode = 403
              ..write('tipo de archivo no permitido')
              ..close();
            return 403;
          }
          final bool allowOverwrite = query['ow'] == '1';
          if (savePath.toLowerCase().endsWith('.lrc')) {
            // 1.0.20+38: la letra confirmada gana; nunca vuelve a
            // aproximada ([gmx_approx]).
            final bytes = <int>[];
            await for (final c in part) {
              bytes.addAll(c);
            }
            final incoming = utf8.decode(bytes, allowMalformed: true);
            final dest = File(savePath);
            final existing = dest.existsSync()
                ? await dest.readAsString().catchError((_) => '')
                : null;
            if (lrcSyncShouldReplace(
              existing: existing,
              incoming: incoming,
              overwrite: allowOverwrite,
            )) {
              await dest.writeAsBytes(bytes);
              _uploadBatch.rememberWrittenName(dir.path, resolvedName);
              approxLyricRevision.value++;
              receivedLrc = true;
              receivedDirs.add(dest.parent.path);
            }
            return null;
          }
          // Defensa en profundidad: no destructivo por defecto (ow != 1).
          final bool wrote = await lanReceiveUploadFile(
            savePath: savePath,
            part: part,
            overwrite: allowOverwrite,
            receivedMp3: receivedMp3,
            receivedDirs: receivedDirs,
          );
          if (wrote) {
            _uploadBatch.rememberWrittenName(dir.path, resolvedName);
          }
          return null;
        }

        if (boundary != null || (rawName != null && rawName.isNotEmpty)) {
          _uploadBatch.beginRequest();
          try {
            if (boundary != null) {
              final transformer = MimeMultipartTransformer(boundary);
              final bodyStream =
                  request.cast<List<int>>().transform(transformer);

              await for (final part in bodyStream) {
                final contentDisposition = part.headers['content-disposition'];
                if (contentDisposition != null &&
                    contentDisposition.contains('filename=')) {
                  final match = RegExp(
                    r'filename="([^"]+)"',
                  ).firstMatch(contentDisposition);
                  if (match != null) {
                    try {
                      final int? early = await handleIncomingFile(
                        match.group(1)!,
                        part,
                      );
                      if (early != null) return;
                    } catch (e) {
                      if (lanMobile) {
                        writeFailed = true;
                        writeError = e;
                        break;
                      }
                      rethrow;
                    }
                  }
                }
              }
            } else {
              try {
                final int? early = await handleIncomingFile(
                  rawName!,
                  request.cast<List<int>>(),
                );
                if (early != null) return;
              } catch (e) {
                if (lanMobile) {
                  writeFailed = true;
                  writeError = e;
                } else {
                  rethrow;
                }
              }
            }
          } finally {
            _uploadBatch.endRequest();
          }
          if (writeFailed && lanMobile) {
            request.response
              ..statusCode = lanUploadHttpStatus(
                mobile: true,
                denied: false,
                writeFailed: true,
              )
              ..write('escritura: $writeError')
              ..close();
            return;
          }
          request.response
            ..statusCode = 200
            ..write("OK")
            ..close();
          // #14: acumular metadatos y diferir recarga/escaneo al cierre del lote.
          _uploadBatch.recordUpload(
            receivedMp3: receivedMp3,
            receivedDirs: receivedDirs,
            receivedLrc: receivedLrc,
            query: query,
          );
          if (receivedDirs.isNotEmpty) {
            _recentReceivedDirs.addAll(receivedDirs);
          }
          _uploadBatch.scheduleFallbackFlush(
            const Duration(seconds: 3),
            () => _flushPendingReceivedBatch(showModal: false),
          );
          return;
        }
      }

      if (request.method == 'POST' && path == '/api/meta') {
        final String rawBody = await utf8.decoder.bind(request).join();
        Map<String, Object?> bodyMap = const <String, Object?>{};
        if (rawBody.trim().isNotEmpty) {
          try {
            final Object? decoded = jsonDecode(rawBody);
            if (decoded is Map) {
              bodyMap = decoded.map(
                (dynamic k, dynamic v) => MapEntry('$k', v as Object?),
              );
            }
          } catch (_) {
            request.response
              ..statusCode = 400
              ..write('json invalido')
              ..close();
            return;
          }
        }
        final String dirParam = '${bodyMap['dir'] ?? query['dir'] ?? 'ROOT'}';
        final String owParam = '${bodyMap['ow'] ?? query['ow'] ?? '0'}';
        final List<Map<String, Object?>> items = <Map<String, Object?>>[];
        final Object? rawItems = bodyMap['items'];
        if (rawItems is List) {
          for (final Object? entry in rawItems) {
            if (entry is Map) {
              items.add(
                entry.map(
                  (dynamic k, dynamic v) => MapEntry('$k', v as Object?),
                ),
              );
            }
          }
        } else if ((bodyMap['name'] ?? query['name']) != null) {
          items.add(<String, Object?>{
            'rel': bodyMap['rel'] ?? query['rel'] ?? '',
            'name': bodyMap['name'] ?? query['name'],
            if ((bodyMap['bpm'] ?? query['bpm']) != null)
              'bpm': bodyMap['bpm'] ?? query['bpm'],
            if ((bodyMap['bl'] ?? query['bl']) != null)
              'bl': bodyMap['bl'] ?? query['bl'],
            if ((bodyMap['dna'] ?? query['dna']) != null)
              'dna': bodyMap['dna'] ?? query['dna'],
          });
        }
        final ({int status, String message, int updated, Set<String> touchedDirs})
        res = await lanApplyMetaBatch(
          baseDir: _resolvePath(dirParam),
          dirRel: dirParam,
          items: items,
          mobile: _lanMobile,
          overwrite: owParam == '1',
        );
        request.response
          ..statusCode = res.status
          ..write(res.message)
          ..close();
        if (res.status == 200 && res.touchedDirs.isNotEmpty) {
          await _triggerLibraryReload(
            touchedDirs: res.touchedDirs,
            bumpLyrics: false,
            bumpStore: true,
          );
        }
        return;
      }

      if (request.method == 'DELETE' && path == '/api/delete') {
        final String target = query['target'] ?? '';
        // 3.1.36: sin `..` ni raiz; en Windows/Mac nunca dentro de ReGenial.
        final bool mobileRx = Platform.isAndroid || Platform.isIOS;
        if (lanUnsafeRel(target) || lanStripRoot(target).isEmpty) {
          request.response
            ..statusCode = 400
            ..write('ruta invalida')
            ..close();
          return;
        }
        if (!mobileRx && lanUnderReGenial(target)) {
          request.response
            ..statusCode = 403
            ..write('ReGenial es de solo lectura')
            ..close();
          return;
        }
        final targetPath = _resolvePath(target);
        final type = query['type'];

        if (type == 'file') {
          final file = File(targetPath);
          if (file.existsSync()) file.deleteSync();
        } else if (type == 'folder') {
          final dir = Directory(targetPath);
          if (dir.existsSync()) dir.deleteSync(recursive: true);
        }

        request.response
          ..statusCode = 200
          ..write(jsonEncode({"status": "DELETED"}))
          ..close();
        _scanLocalMusicFolders();
        return;
      }

      if (request.method == 'DELETE' && path == '/api/wipe') {
        // 3.1.36: WIPE nunca en Windows/Mac. En el celular borra solo
        // Musica/<carpeta clonada>; DjPlaylists, Descargas, LAB y
        // .gatomix.json quedan siempre. Sin `folder` valido no borra nada.
        if (!(Platform.isAndroid || Platform.isIOS)) {
          request.response
            ..statusCode = 403
            ..write('WIPE solo en celular')
            ..close();
          return;
        }
        final String? wipeRel = lanWipeTarget(query['folder']);
        if (wipeRel == null) {
          request.response
            ..statusCode = 400
            ..write('carpeta a reemplazar invalida')
            ..close();
          return;
        }
        final Directory wipeDir = Directory(_resolvePath(wipeRel));
        if (wipeDir.existsSync()) {
          wipeDir.deleteSync(recursive: true);
        }

        request.response
          ..statusCode = 200
          ..write(jsonEncode({"status": "WIPED_CLEAN"}))
          ..close();
        _scanLocalMusicFolders();
        return;
      }

      if (request.method == 'POST' && path == '/api/sync_complete') {
        request.response
          ..statusCode = 200
          ..write("OK")
          ..close();
        Future.microtask(() => _flushPendingReceivedBatch(showModal: true));
        return;
      }

      // 🎤 KARAOKE WEB INTERFACE (FRONT-END SPA)
      if (request.method == 'GET' && path == '/karaoke') {
        const String htmlPayload = r'''
<!DOCTYPE html>
<html lang="es">
<head>
  <meta charset="UTF-8">
  <meta name="viewport" content="width=device-width, initial-scale=1.0, maximum-scale=1.0, user-scalable=no">
  <title>GatoMix Karaoke</title>
  <style>
    :root { --bg: #0a0a0a; --neon: #39ff14; --dark: #1a1a1a; --text: #fff; --subtext: #888; }
    body { background: var(--bg); color: var(--text); font-family: -apple-system, BlinkMacSystemFont, 'Segoe UI', Roboto, Helvetica, Arial, sans-serif; margin: 0; padding: 20px; }
    h2 { text-align: center; margin-bottom: 25px; display: flex; align-items: center; justify-content: center; gap: 10px; }
    
    .input-group { margin-bottom: 15px; }
    input { width: 100%; padding: 16px; background: var(--dark); color: var(--neon); border: 1px solid #333; border-radius: 12px; font-size: 16px; box-sizing: border-box; outline: none; transition: border-color 0.2s; }
    input:focus { border-color: var(--neon); }
    input::placeholder { color: #555; }
    
    .catalog-container { background: var(--dark); border-radius: 12px; border: 1px solid #333; overflow: hidden; display: flex; flex-direction: column; margin-bottom: 20px; }
    .search-box { padding: 15px; border-bottom: 1px solid #333; background: #111; }
    .search-box input { padding: 12px; border-radius: 8px; background: #000; border: 1px solid #222; }
    
    .song-list { max-height: 40vh; overflow-y: auto; padding: 5px; }
    .song-list::-webkit-scrollbar { width: 6px; }
    .song-list::-webkit-scrollbar-thumb { background: #333; border-radius: 4px; }
    
    .song-item { padding: 15px; border-bottom: 1px solid #222; cursor: pointer; transition: background 0.2s; border-radius: 8px; }
    .song-item:active { background: #222; }
    .song-item.selected { background: rgba(57, 255, 20, 0.1); border: 1px solid var(--neon); }
    .song-title { font-weight: bold; font-size: 15px; margin-bottom: 4px; }
    .song-genre { font-size: 12px; color: var(--subtext); text-transform: uppercase; letter-spacing: 1px; }
    .empty-state { text-align: center; padding: 30px; color: var(--subtext); }

    button { width: 100%; padding: 18px; border: none; border-radius: 12px; font-size: 16px; font-weight: bold; cursor: pointer; transition: transform 0.1s; }
    button:active { transform: scale(0.98); }
    .btn-primary { background: var(--neon); color: #000; margin-bottom: 15px; box-shadow: 0 4px 15px rgba(57, 255, 20, 0.2); }
    .btn-primary:disabled { background: #333; color: #666; box-shadow: none; cursor: not-allowed; }
    .btn-secondary { background: transparent; border: 1px solid #444; color: #aaa; }
    
    .votes { display: flex; justify-content: space-between; margin-top: 20px; gap: 10px; }
    .vote-btn { flex: 1; background: var(--dark); font-size: 28px; padding: 15px 0; border: 1px solid #333; border-radius: 12px; }
  </style>
</head>
<body>
  <div id="catalogView">
  <h2>🎤 Selecciona tu pista</h2>
  
  <div class="input-group">
    <input type="text" id="userName" placeholder="¿Quién canta? (Tu nombre)" oninput="validateForm()">
  </div>

  <div class="catalog-container">
    <div class="search-box">
      <input type="text" id="searchInput" placeholder="🔍 Buscar por canción, artista o género..." oninput="filterCatalog()">
    </div>
    <div class="song-list" id="resultsList">
      <div class="empty-state">Cargando biblioteca...</div>
    </div>
  </div>

  <button class="btn-primary" id="sendBtn" onclick="sendToQueue()" disabled>ENVIAR A LA COLA</button>
  <button class="btn-secondary" onclick="requestWishlist()">¿No está tu canción? Pídela aquí</button>
  </div>

  <div id="voteView" style="display:none;">
    <h2>CALIFICACIÓN</h2>
    <p id="voteSinger" style="text-align:center;color:#00ffff;font-weight:bold;"></p>
    <p id="voteTimer" style="text-align:center;color:#39ff14;font-size:42px;margin:10px 0;"></p>
    <div class="votes">
      <button class="vote-btn" onclick="vote('👏')">👏</button>
      <button class="vote-btn" onclick="vote('🔥')">🔥</button>
      <button class="vote-btn" onclick="vote('💩')">💩</button>
    </div>
  </div>

  <script>
    let catalog = [];
    let selectedSongPath = null;

    // Inicialización
    fetch('/api/catalog')
      .then(r => r.json())
      .then(data => {
        catalog = data;
        renderList(catalog);
      })
      .catch(e => {
        document.getElementById('resultsList').innerHTML = '<div class="empty-state">Error conectando con la base de datos.</div>';
      });

    // Motor de búsqueda en memoria
    function filterCatalog() {
      const q = document.getElementById('searchInput').value.toLowerCase();
      const filtered = catalog.filter(s => 
        s.name.toLowerCase().includes(q) || 
        s.genre.toLowerCase().includes(q)
      );
      renderList(filtered);
    }

    // Renderizado del DOM
    function renderList(items) {
      const list = document.getElementById('resultsList');
      if (items.length === 0) {
        list.innerHTML = '<div class="empty-state">No se encontraron resultados.</div>';
        return;
      }
      
      list.innerHTML = items.map((song, index) => `
        <div class="song-item ${song.path === selectedSongPath ? 'selected' : ''}" onclick="selectSong('${encodeURIComponent(song.path)}')">
          <div class="song-title">${song.name}</div>
          <div class="song-genre">📂 ${song.genre}</div>
        </div>
      `).join('');
    }

    // Lógica de Selección
    function selectSong(encodedPath) {
      selectedSongPath = decodeURIComponent(encodedPath);
      filterCatalog(); // Re-render para aplicar el estilo 'selected'
      validateForm();
    }

    // Validador de formulario reactivo
    function validateForm() {
      const user = document.getElementById('userName').value.trim();
      const btn = document.getElementById('sendBtn');
      if (user.length > 0 && selectedSongPath) {
        btn.disabled = false;
      } else {
        btn.disabled = true;
      }
    }

    // Acciones de Red
    function sendToQueue() {
      const user = document.getElementById('userName').value.trim();
      if(!user || !selectedSongPath) return;
      
      fetch('/api/queue/add?user=' + encodeURIComponent(user) + '&song=' + encodeURIComponent(selectedSongPath), { method: 'POST' })
        .then(() => {
          alert('¡Agregada a la cola!');
          selectedSongPath = null;
          document.getElementById('searchInput').value = '';
          filterCatalog();
          validateForm();
        })
        .catch(e => alert('Error de conexión.'));
    }

    function requestWishlist() {
      const requested = prompt("¿Qué canción o artista te gustaría cantar la próxima vez?");
      if(requested && requested.trim().length > 0) {
        fetch('/api/wishlist?song=' + encodeURIComponent(requested.trim()), { method: 'POST' })
          .then(() => alert('¡Anotado! La descargaremos para la próxima.'))
          .catch(e => alert('Error de conexión.'));
      }
    }

    function vote(type) {
      fetch('/api/vote?type=' + encodeURIComponent(type), { method: 'POST' });
    }

    function applyPhase(state) {
      const voting = state.phase === 'voting';
      document.getElementById('catalogView').style.display = voting ? 'none' : 'block';
      document.getElementById('voteView').style.display = voting ? 'block' : 'none';
      if (!voting) return;
      document.getElementById('voteSinger').textContent =
        (state.singer || 'Cantante') + ' — ' + (state.track || '');
      document.getElementById('voteTimer').textContent = (state.seconds_left || 0) + 's';
    }

    function pollStage() {
      fetch('/api/karaoke/state')
        .then(r => r.json())
        .then(applyPhase)
        .catch(() => {});
    }
    pollStage();
    setInterval(pollStage, 800);
  </script>
</body>
</html>
''';

        request.response
          ..headers.contentType = ContentType.html
          ..write(htmlPayload)
          ..close();
        return;
      }

      // 🎤 ENDPOINTS DEL KARAOKE CONECTADOS AL SINGLETON
      if (request.method == 'POST' && path == '/api/queue/add') {
        final user = query['user'] ?? 'Anónimo';
        final song = query['song'] ?? '';
        // 3.2.24: solo audio dentro de la biblioteca (o la Musica de LAN
        // Sync); ruta arbitraria, relativa o con `..` -> 403.
        if (song.isNotEmpty &&
            !isSafeMediaPath(
              song,
              roots: safeMediaRoots(extra: <String>[_getBaseMusicPath()]),
              allowedExts: kSafeMediaAudioExts,
            )) {
          request.response
            ..statusCode = HttpStatus.forbidden
            ..close();
          return;
        }
        if (song.isNotEmpty) KaraokeCore().addToQueue(user, song);
        request.response
          ..statusCode = 200
          ..write("OK")
          ..close();
        return;
      }

      if (request.method == 'POST' && path == '/api/vote') {
        final type = query['type'];
        if (type != null) KaraokeCore().addVote(type);
        request.response
          ..statusCode = 200
          ..write("OK")
          ..close();
        return;
      }

      if (request.method == 'GET' && path == '/api/karaoke/state') {
        request.response
          ..statusCode = 200
          ..headers.contentType = ContentType.json
          ..write(jsonEncode(KaraokeCore().publicState()))
          ..close();
        return;
      }

      // 📝 ENDPOINT: Persistencia de Wishlist
      if (request.method == 'POST' && path == '/api/wishlist') {
        final song = query['song'] ?? '';
        if (song.isNotEmpty) {
          try {
            // 3.2.17: pasa por library_guard: dentro de ReGenial no escribe.
            final targetPath = _resolvePath('ReGenial');
            if (!appendWishlistLine(targetPath, song)) {
              debugPrint('wishlist bloqueada (biblioteca solo lectura)');
            }
          } catch (e) {
            debugPrint("🔴 Error escribiendo en wishlist: $e");
          }
        }
        request.response
          ..statusCode = 200
          ..write("OK")
          ..close();
        return;
      }

      request.response
        ..statusCode = 404
        ..close();
    } catch (e) {
      debugPrint("🔴 [REST API FATAL ERROR]: $e");
      request.response
        ..statusCode = 500
        ..close();
    }
  }

  // 3.1.18: el radar solo gira mientras hay un barrido activo (pasivo o
  // manual); entre barridos queda quieto y no pide cuadros.
  int _radarBusy = 0;

  void _radarSpin(bool on) {
    _radarBusy = on ? _radarBusy + 1 : (_radarBusy > 0 ? _radarBusy - 1 : 0);
    if (!mounted) return;
    if (_radarBusy > 0) {
      if (!_radarController.isAnimating) _radarController.repeat();
    } else {
      _radarController.stop();
    }
  }

  Future<void> _startNetworkSweeper() async {
    if (_sweeperRunning || !_passiveOk) return;
    final subnetParts = _localIp.split('.');
    if (subnetParts.length != 4) return;
    final subnet = '${subnetParts[0]}.${subnetParts[1]}.${subnetParts[2]}';
    _sweeperRunning = true;
    try {
      await _passiveSweepLoop(subnet);
    } finally {
      _sweeperRunning = false;
    }
  }

  Future<void> _passiveSweepLoop(String subnet) async {
    while (_passiveOk) {
      _radarSpin(true);
      // 3.1.05: primero el ultimo equipo que respondio (400 ms).
      final String? lastPeer = _lanLastPeerIp;
      if (lastPeer != null && lastPeer != _localIp) {
        await _probeDeviceHttp(
          lastPeer,
          timeout: const Duration(milliseconds: 400),
        );
      }
      for (int i = 1; i <= 254; i += 50) {
        if (!_passiveOk) break; // 3.1.21: salir de la pestana corta el barrido
        List<Future<void>> batch = [];

        for (int j = 0; j < 50; j++) {
          int target = i + j;
          if (target > 254) break;
          final targetIp = '$subnet.$target';
          if (targetIp == _localIp) continue;
          batch.add(_probeDeviceHttp(targetIp));
        }

        await Future.wait(batch);
      }
      _radarSpin(false);
      await Future.delayed(const Duration(seconds: 5));
    }
  }

  Future<void> _forceNetworkSweep() async {
    if (_isManualSweeping) return;
    setState(() {
      _isManualSweeping = true;
      _currentLog = "📡 Disparando escaneo de radar (Batches de 50 nodos)...";
    });

    _radarSpin(true);
    final subnetParts = _localIp.split('.');
    if (subnetParts.length == 4) {
      final subnet = '${subnetParts[0]}.${subnetParts[1]}.${subnetParts[2]}';
      // 3.1.05: primero el ultimo equipo que respondio (400 ms).
      final String? lastPeer = _lanLastPeerIp;
      if (lastPeer != null && lastPeer != _localIp) {
        await _probeDeviceHttp(
          lastPeer,
          timeout: const Duration(milliseconds: 400),
        );
      }
      for (int i = 1; i <= 254; i += 50) {
        if (!mounted) break;
        List<Future<void>> batch = [];
        for (int j = 0; j < 50; j++) {
          int target = i + j;
          if (target > 254) break;
          final targetIp = '$subnet.$target';
          if (targetIp == _localIp) continue;
          batch.add(_probeDeviceHttp(targetIp));
        }
        await Future.wait(batch);
      }
    }

    _radarSpin(false);
    if (mounted) {
      setState(() {
        _isManualSweeping = false;
        _currentLog =
            "✅ Barrido de radar completado. Nodos activos: ${_discoveredDevices.length}";
      });
    }
  }

  Future<void> _probeDeviceHttp(
    String targetIp, {
    Duration timeout = const Duration(milliseconds: 1500),
  }) async {
    try {
      final response = await http
          .get(Uri.parse('http://$targetIp:$_restPort/api/whoami'))
          .timeout(timeout);

      if (response.statusCode == 200) {
        _lanLastPeerIp = targetIp; // 3.1.05: fast-path de reconexion
        final data = jsonDecode(response.body);
        final String? peerOs = lanPeerOsFromWhoami(data);
        if (peerOs != null) _peerOs[targetIp] = peerOs;
        if (data is Map) {
          _peerRawUpload[targetIp] = data['raw_upload'] == true;
        }
        if (mounted && _discoveredDevices[targetIp] != data['name']) {
          setState(() => _discoveredDevices[targetIp] = data['name']);
        }
      }
    } catch (_) {}
  }

  void _promptManualConnection() {
    final ipController = TextEditingController();
    showDialog(
      context: context,
      builder: (ctx) => AlertDialog(
        backgroundColor: const Color(0xFF121212),
        shape: RoundedRectangleBorder(
          side: const BorderSide(color: Color(0xFF00FFFF)),
          borderRadius: BorderRadius.circular(8),
        ),
        title: const Text(
          "Conexión Manual REST",
          style: TextStyle(color: Color(0xFF00FFFF)),
        ),
        content: TextField(
          controller: ipController,
          style: const TextStyle(color: Colors.white, fontFamily: 'Consolas'),
          decoration: const InputDecoration(
            hintText: "Ej: 192.168.1.8",
            hintStyle: TextStyle(color: Colors.white24),
          ),
        ),
        actions: [
          ElevatedButton(
            onPressed: () {
              final ip = ipController.text.trim();
              if (ip.isNotEmpty) {
                Navigator.pop(ctx);
                setState(() {
                  _discoveredDevices[ip] = "Dispositivo Manual";
                  _selectedDeviceIp = ip;
                  _selectedDeviceName = "Dispositivo Manual";
                });
                _fetchRemoteDirectoryTree(ip);
                _probeDeviceHttp(ip);
              }
            },
            child: const Text("ENLAZAR"),
          ),
        ],
      ),
    );
  }

  Future<void> _fetchRemoteDirectoryTree(
    String targetIp, {
    bool preservePushSummary = false,
  }) async {
    setState(() {
      if (!preservePushSummary) {
        _currentLog = "📡 Solicitando árbol de directorios a $targetIp...";
      }
    });
    try {
      final response = await http
          .get(Uri.parse('http://$targetIp:$_restPort/api/tree'))
          .timeout(const Duration(seconds: 4));
      if (response.statusCode == 200) {
        final List<dynamic> jsonList = jsonDecode(response.body);
        final folders = jsonList.map((e) => e.toString()).toList();
        if (mounted) {
          setState(() {
            folders.sort((a, b) => a.toLowerCase().compareTo(b.toLowerCase()));
            _remoteFolderPaths = orderRemoteFolders(folders, mobile: false);
            if (!preservePushSummary) {
              _currentLog =
                  "✅ Árbol remoto obtenido: ${folders.length} carpetas.";
            }
            if (_selectedRemotePath == null) {
              final String? sel = defaultRemoteSelection(
                folders,
                mobile: _lanMobile,
              );
              if (sel != null) {
                _selectedRemotePath = sel;
                _fetchRemoteFiles(
                  targetIp,
                  sel,
                  preservePushSummary: preservePushSummary,
                );
              } else {
                if (!preservePushSummary) {
                  _currentLog =
                      "⚠️ HTTP 200 OK: La app remota respondió, pero su carpeta Music está VACÍA o no diste permiso en pantalla.";
                }
              }
            }
          });
        }
      } else {
        setState(
          () => _currentLog =
              "🔴 ERROR HTTP ${response.statusCode}: ${response.body}",
        );
      }
    } catch (e) {
      setState(() {
        _remoteFolderPaths = [];
        _selectedRemotePath = null;
        _currentLog = "🔴 TRACKER EXCEPTION (Tree): $e";
      });
    }
  }

  Future<void> _fetchRemoteFiles(
    String targetIp,
    String remotePath, {
    bool preservePushSummary = false,
  }) async {
    setState(() {
      _currentRemoteFiles = [];
      if (!preservePushSummary) {
        _currentLog = "📡 Solicitando metadata estructurada de $remotePath...";
      }
    });
    try {
      final response = await http
          .get(
            Uri.parse(
              'http://$targetIp:$_restPort/api/files?dir=${Uri.encodeComponent(remotePath)}',
            ),
          )
          .timeout(const Duration(seconds: 4));
      if (response.statusCode == 200) {
        // 🛠️ REFACTOR ESTRUCTURAL: Parseo del JSON de Alto Nivel
        final List<dynamic> jsonList = jsonDecode(response.body);
        if (mounted) {
          setState(() {
            jsonList.sort(
              (a, b) => a['name'].toString().toLowerCase().compareTo(
                b['name'].toString().toLowerCase(),
              ),
            );
            _currentRemoteFiles = jsonList;
            if (!preservePushSummary) {
              _currentLog =
                  "✅ ${jsonList.length} archivos obtenidos con metadata de $remotePath.";
            }
          });
        }
      } else {
        setState(() => _currentLog = "🔴 ERROR HTTP ${response.statusCode}");
      }
    } catch (e) {
      setState(() => _currentLog = "🔴 TRACKER EXCEPTION (Files): $e");
    }
  }

  // 🛠️ CONTROLADORES CRUD LOCAL Y REMOTO
  void _deleteLocalFile(File file) {
    try {
      file.deleteSync();
      _loadFilesInFolder(_selectedLocalPath!);
      setState(() => _currentLog = "✅ Archivo local eliminado.");
    } catch (e) {
      setState(() => _currentLog = "🔴 Error al borrar local: $e");
    }
  }

  Future<void> _deleteRemoteFile(String fileName) async {
    if (_selectedDeviceIp == null || _selectedRemotePath == null) return;
    try {
      setState(
        () => _currentLog = "🗑️ Solicitando borrado remoto de $fileName...",
      );
      final response = await http
          .delete(
            Uri.parse(
              'http://$_selectedDeviceIp:$_restPort/api/delete?target=${Uri.encodeComponent("$_selectedRemotePath/$fileName")}&type=file',
            ),
          )
          .timeout(const Duration(seconds: 4));

      if (response.statusCode == 200) {
        _fetchRemoteFiles(_selectedDeviceIp!, _selectedRemotePath!);
      }
    } catch (e) {
      setState(() => _currentLog = "🔴 ERROR de red en borrado: $e");
    }
  }

  void _promptWipeConfirmation() {
    if (_selectedDeviceIp == null) return;
    final String sel = _selectedLocalPath ?? '';
    final String wipeFolder =
        lanRelUnder(_getBaseMusicPath(), sel) ?? lanBaseName(sel);
    final String? exactTarget = lanWipeTarget(wipeFolder);
    final String targetLabel = exactTarget == null
        ? 'ninguna carpeta válida (operación bloqueada)'
        : 'Music/$exactTarget';

    showDialog(
      context: context,
      builder: (ctx) => AlertDialog(
        backgroundColor: const Color(0xFF1A0505), // Tono alerta
        shape: RoundedRectangleBorder(
          side: const BorderSide(color: Colors.redAccent, width: 2),
          borderRadius: BorderRadius.circular(8),
        ),
        title: const Row(
          children: [
            Icon(
              Icons.warning_amber_rounded,
              color: Colors.redAccent,
              size: 28,
            ),
            SizedBox(width: 10),
            Text(
              "WIPE & PUSH ATÓMICO",
              style: TextStyle(
                color: Colors.redAccent,
                fontWeight: FontWeight.bold,
              ),
            ),
          ],
        ),
        content: Text(
          "⚠️ ESTA ACCIÓN ES DESTRUCTIVA.\n\n"
          "Se vaciará únicamente la carpeta destino [$targetLabel] en el nodo [$_selectedDeviceName] "
          "y será reemplazada por el contenido de tu carpeta origen.\n"
          "El resto de la biblioteca y configuraciones del receptor no se borran.\n\n"
          "¿Proceder con el reemplazo de [$targetLabel]?",
          style: const TextStyle(color: Colors.white70),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx),
            child: const Text(
              "CANCELAR",
              style: TextStyle(color: Colors.white54),
            ),
          ),
          ElevatedButton(
            style: ElevatedButton.styleFrom(
              backgroundColor: Colors.redAccent,
              foregroundColor: Colors.white,
            ),
            onPressed: () {
              Navigator.pop(ctx);
              _executeRemoteWipe();
            },
            child: const Text("ANIQUILAR Y REEMPLAZAR"),
          ),
        ],
      ),
    );
  }

  Future<void> _executeRemoteWipe() async {
    setState(() {
      _isTransferring = true;
      _currentLog = "☢️ EJECUTANDO HARD RESET DEL FILESYSTEM REMOTO...";
      // 🛠️ FIX 1: Purgar el estado de destino. Obliga al Push a ir a la RAÍZ (Music/)
      _selectedRemotePath = null;
    });

    try {
      // 3.1.36: solo la carpeta que se clona, en su ruta espejo.
      final String sel = _selectedLocalPath ?? '';
      final String wipeFolder =
          lanRelUnder(_getBaseMusicPath(), sel) ?? lanBaseName(sel);
      final response = await http
          .delete(
            Uri.parse(
              'http://$_selectedDeviceIp:$_restPort/api/wipe?folder=${Uri.encodeComponent(wipeFolder)}',
            ),
          )
          .timeout(const Duration(seconds: 10));

      if (response.statusCode == 200) {
        setState(() {
          _currentLog = "✅ WIPE COMPLETADO. Iniciando clonación PUSH masiva...";
        });
        _isPushMode = true;
        _executeTransferJob(true);
      } else {
        setState(() {
          _isTransferring = false;
          _currentLog = "🔴 ERROR EN WIPE: Código ${response.statusCode}";
        });
      }
    } catch (e) {
      setState(() {
        _isTransferring = false;
        _currentLog = "🔴 FALLO DE RED EN WIPE: $e";
      });
    }
  }

  Future<void> _executeTransferJob(
    bool isDirectoryClone, {
    List<File>? onlyPush,
    List<String>? onlyPull,
  }) async {
    setState(() {
      _isTransferring = true;
      _cancelRequested = false;
      _jobCancel = LanCancelToken();
      _transferProgress = 0.0;
      _currentFileIndex = 0;
      _successfulTransfers = 0;
      _skippedTransfers = 0;
      _existedTransfers = 0;
      _failedTransfers = 0;
      _lanFinalRed = false;
      _retryPush.clear();
      _retryPull.clear();
      _currentLog = "Iniciando Job REST (Evaluando metadatos y colisiones)...";
    });

    if (_isPushMode) {
      late List<File> files;
      if (onlyPush != null) {
        files = List<File>.from(onlyPush);
      } else {
        // DIF-93: la cola PUSH se arma en [lanPushQueue] (probable en pruebas).
        files = await lanPushQueue(
          selected: _selectedFilesToTransfer.toList(),
          directoryClone: isDirectoryClone,
          selectedLocalPath: _selectedLocalPath!,
          musicBase: _getBaseMusicPath(),
          sendKaraoke: _karaokeOn,
        );
      }
      // DIF-94: destino telefono (o remoto desconocido): ningun _K viaja,
      // tampoco uno elegido a mano ni un reintento.
      if (!_karaokeOn) {
        files = files
            .where((File f) => !lanIsKaraokeFile(lanBaseName(f.path)))
            .toList();
      }
      setState(() => _totalFiles = files.length);

      final localBaseDirPath = Directory(_selectedLocalPath!).path;

      final http.Client lanClient = http.Client(); // 3.1.05: Keep-Alive
      final bool useRawUpload =
          _selectedDeviceIp != null &&
          _peerRawUpload[_selectedDeviceIp!] == true;
      final HttpClient? rawClient = useRawUpload ? HttpClient() : null;
      // KILL SWITCH: cerrar el cliente corta la peticion HTTP en vuelo.
      _jobCancel?.onCancel(() {
        lanClient.close();
        rawClient?.close(force: true);
      });
      final LanCancelToken? pushCancel = _jobCancel;
      // Lista remota por carpeta destino real (cache por carpeta).
      final Map<String, List<dynamic>> remoteByDir = <String, List<dynamic>>{};
      final Stopwatch lanWatch = Stopwatch()..start();
      int sentBytes = 0;
      final List<Map<String, Object?>> skippedMeta = <Map<String, Object?>>[];
      for (int i = 0; i < files.length; i++) {
        if (_cancelRequested) break;
        final file = files[i];
        final fileName = file.uri.pathSegments.last;

        String relativeFolder = '';
        if (isDirectoryClone) {
          // 3.1.36: estructura espejo desde la raiz de Musica local.
          relativeFolder = lanMirrorFolder(
            musicBase: _getBaseMusicPath(),
            selectedPath: localBaseDirPath,
            filePath: file.path,
          );
        }

        setState(() {
          _currentFileIndex = i + 1;
          if (!_lanMobile) {
            _transferProgress = (_currentFileIndex - 1) / _totalFiles;
          }
        });

        final bool isLrc = fileName.toLowerCase().endsWith('.lrc');
        // Con destino "Musica (raiz)" (ROOT) la lista remota cargada es la de
        // la raiz; se consulta la subcarpeta destino real de este archivo.
        final String destDir = lanPushListDir(
          _selectedRemotePath,
          relativeFolder,
        );
        final String selectedDir = _selectedRemotePath ?? lanMusicRootToken;
        List<dynamic> remoteHere = _currentRemoteFiles;
        if (destDir != selectedDir) {
          final List<dynamic>? cached = remoteByDir[destDir];
          if (cached != null) {
            remoteHere = cached;
          } else {
            remoteHere = await lanFetchRemoteFileList(
              lanClient,
              _selectedDeviceIp!,
              _restPort,
              destDir,
            );
            if (_cancelRequested) break;
            remoteByDir[destDir] = remoteHere;
          }
        }
        final bool skipBytes = lanPushSkipBytes(
          remote: remoteHere,
          fileName: fileName,
          overwrite: _overwriteExisting,
          isLrc: isLrc,
        );
        if (skipBytes || lanRemoteHas(remoteHere, fileName)) {
          if (skipBytes) {
            setState(() {
              _currentLog = "⏩ SALTADO (Ya existe): $fileName";
              if (_lanMobile) {
                _existedTransfers++;
                _transferProgress = lanTransferProgress(
                  mobile: true,
                  completed: i + 1,
                  total: _totalFiles,
                  jobFinished: false,
                  cancelled: false,
                );
              } else {
                _skippedTransfers++;
              }
            });
            final Map<String, Object?>? meta = lanBuildSkippedMp3Meta(
              file: file,
              relFolder: relativeFolder,
              fileName: fileName,
            );
            if (meta != null) skippedMeta.add(meta);
            continue;
          } else {
            setState(() => _currentLog = "🔄 REEMPLAZANDO: $fileName");
          }
        } else {
          setState(() => _currentLog = "⬆️ ENVIANDO: $fileName");
        }

        // 3.1.17: BPM resuelto en la URL (no en el multipart).
        final String bpmQuery = file.path.toLowerCase().endsWith('.mp3')
            ? lanBpmQuery(knownBpm(file.path))
            : '';
        // DIF-82: lista bailable de la pista (analisis + marca), sin ruta.
        final String blQuery = file.path.toLowerCase().endsWith('.mp3')
            ? lanBailableQuery(file.path)
            : '';
        // ADN acustico (energia, energyRaw, energyLevel, camelot), sin ruta.
        final String dnaQuery = file.path.toLowerCase().endsWith('.mp3')
            ? lanDnaQuery(file.path)
            : '';
        final Uri uploadUri = Uri.parse(
          'http://$_selectedDeviceIp:$_restPort/api/upload?dir=${Uri.encodeComponent(_selectedRemotePath ?? "ROOT")}&rel=${Uri.encodeComponent(relativeFolder)}&ow=${_overwriteExisting ? 1 : 0}$bpmQuery$blQuery$dnaQuery${useRawUpload ? "&raw=1&name=${Uri.encodeComponent(fileName)}" : ""}',
        );
        if (_lanMobile) {
          try {
            final int code = await lanSendWithRetry(
              () => useRawUpload
                  ? lanUploadRawOnce(
                      rawClient!,
                      uploadUri,
                      file.path,
                      fileName: fileName,
                    )
                  : lanUploadOnce(lanClient, uploadUri, file.path),
              cancel: pushCancel,
            );
            final LanFileResult result = lanClassifyStatus(code);
            if (result == LanFileResult.copied) {
              _successfulTransfers++;
              sentBytes += file.lengthSync();
            } else {
              _failedTransfers++;
              _retryPush.add(file);
              final String? notice = lanFailureNotice(code, fileName);
              if (notice != null) {
                _currentLog = notice;
                if (code == 403 || code == 500) {
                  if (!mounted) return;
                  ScaffoldMessenger.maybeOf(
                    context,
                  )?.showSnackBar(SnackBar(content: Text(notice)));
                }
              }
            }
          } catch (_) {
            if (_cancelRequested) break;
            _failedTransfers++;
            _retryPush.add(file);
            _currentLog = 'Falló el envío: $fileName';
          }
          if (mounted) {
            setState(() {
              _transferProgress = lanTransferProgress(
                mobile: true,
                completed: i + 1,
                total: _totalFiles,
                jobFinished: false,
                cancelled: false,
              );
            });
          }
        } else {
          // 3.1.07: reintento transparente (1 + 3, esperas 1/2/4 s) sobre el
          // mismo cliente; solo cuenta en Saltados/Fallos si fallan todos.
          try {
            final int code = await lanSendWithRetry(
              () => useRawUpload
                  ? lanUploadRawOnce(
                      rawClient!,
                      uploadUri,
                      file.path,
                      fileName: fileName,
                    )
                  : lanUploadOnce(lanClient, uploadUri, file.path),
              cancel: pushCancel,
            );
            if (code == 200) {
              _successfulTransfers++;
              sentBytes += file.lengthSync();
            } else {
              _skippedTransfers++;
            }
          } catch (_) {
            if (_cancelRequested) break;
            _skippedTransfers++;
          }
        }
      }
      if (skippedMeta.isNotEmpty && !_cancelRequested) {
        await lanSendMetaBackfill(
          lanClient,
          Uri.parse('http://$_selectedDeviceIp:$_restPort/api/meta'),
          <String, Object?>{
            'dir': _selectedRemotePath ?? 'ROOT',
            'ow': '0',
            'items': skippedMeta,
          },
        );
      }
      lanClient.close();
      rawClient?.close();
      final double lanSecs = lanWatch.elapsedMilliseconds / 1000.0;
      final double lanMb = sentBytes / (1024 * 1024);
      debugPrint(
        "[LAN] Envio: ${lanMb.toStringAsFixed(1)} MB en ${lanSecs.toStringAsFixed(1)} s (${lanSecs > 0 ? (lanMb / lanSecs).toStringAsFixed(2) : '0'} MB/s)",
      );

      // 📡 WEBHOOK TRIGGER (Notificamos a la App destino que terminó)
      if (_successfulTransfers > 0 && !_cancelRequested) {
        try {
          await http
              .post(
                Uri.parse(
                  'http://$_selectedDeviceIp:$_restPort/api/sync_complete',
                ),
              )
              .timeout(const Duration(seconds: 5));
        } catch (e) {
          debugPrint("🔴 Error notificando finalización al remoto: $e");
        }
      }
    } else {
      List<dynamic> files = onlyPull != null
          ? <dynamic>[
              for (final String name in onlyPull)
                <String, dynamic>{'name': name},
            ]
          : _remoteToPull();
      // DIF-94: este equipo es un telefono: no se extrae ningun _K.
      if (!_karaokeOn) {
        files = files
            .where((dynamic r) => !lanIsKaraokeFile(_remoteName(r)))
            .toList();
      }
      setState(() => _totalFiles = files.length);

      // En escritorio, ReGenial es 100 % solo lectura tambien en PULL.
      final String localBase = _getBaseMusicPath();
      final String? localRel = lanRelUnder(localBase, _selectedLocalPath!);
      if (!_lanMobile &&
          ((localRel != null && lanUnderReGenial(localRel)) ||
              libraryWriteBlocked(_selectedLocalPath!, what: 'lan_pull'))) {
        setState(() {
          _isTransferring = false;
          _lanFinalRed = true;
          _currentLog = '🔒 ReGenial es de solo lectura (PULL bloqueado).';
        });
        return;
      }

      final localDir = Directory(_selectedLocalPath!);
      final HttpClient client = HttpClient(); // 3.1.05: Keep-Alive
      _jobCancel?.onCancel(() => client.close(force: true));
      final LanCancelToken? pullCancel = _jobCancel;
      // 3.1.17: BPM de `/api/files` por pista recibida (ruta local).
      final Map<String, Object?> pulledBpm = <String, Object?>{};
      final Map<String, Object?> pulledBl = <String, Object?>{};
      final Map<String, Object?> pulledDna = <String, Object?>{};
      List<String> localNames = <String>[];
      try {
        localNames = await localDir
            .list(followLinks: false)
            .where((e) => e is File)
            .map((e) => lanBaseName(e.path))
            .toList();
      } catch (_) {}
      for (int i = 0; i < files.length; i++) {
        if (_cancelRequested) break;
        final fileName = files[i]['name'];

        setState(() {
          _currentFileIndex = i + 1;
          if (!_lanMobile) {
            _transferProgress = (_currentFileIndex - 1) / _totalFiles;
          }
        });

        if (lanIsBlockedAudio('$fileName') || !lanSyncable('$fileName')) {
          setState(() {
            _currentLog = "⏩ OMITIDO (No permitido): $fileName";
            if (_lanMobile) {
              _existedTransfers++;
            } else {
              _skippedTransfers++;
            }
          });
          continue;
        }
        final saveFile = File(
          '${localDir.path}${Platform.pathSeparator}${lanResolveName(localNames, '$fileName')}',
        );

        final bool isLrc = '$fileName'.toLowerCase().endsWith('.lrc');
        final bool destExists = saveFile.existsSync();
        final int destSize = destExists ? saveFile.lengthSync() : 0;
        if (destExists) {
          if (!isLrc &&
              !lanShouldWriteExisting(
                exists: destExists,
                existingSize: destSize,
                overwrite: _overwriteExisting,
              )) {
            setState(() {
              _currentLog = "⏩ SALTADO (Ya existe): $fileName";
              if (_lanMobile) {
                _existedTransfers++;
                _transferProgress = lanTransferProgress(
                  mobile: true,
                  completed: i + 1,
                  total: _totalFiles,
                  jobFinished: false,
                  cancelled: false,
                );
              } else {
                _skippedTransfers++;
              }
            });
            if (saveFile.path.toLowerCase().endsWith('.mp3') && destSize > 0) {
              final Map<dynamic, dynamic> row =
                  files[i] as Map<dynamic, dynamic>;
              if (row['bpm'] != null) pulledBpm[saveFile.path] = row['bpm'];
              if (row['bl'] != null) pulledBl[saveFile.path] = row['bl'];
              if (row['dna'] != null) pulledDna[saveFile.path] = row['dna'];
            }
            continue;
          } else {
            setState(() => _currentLog = "🔄 REEMPLAZANDO: $fileName");
          }
        } else {
          setState(() => _currentLog = "⬇️ EXTRAYENDO: $fileName");
        }

        try {
          final Uri downloadUri = Uri.parse(
            'http://$_selectedDeviceIp:$_restPort/api/download?file=${Uri.encodeComponent("$_selectedRemotePath/$fileName")}',
          );
          bool wrote = false;
          final int statusCode = await lanSendWithRetry(
            () => lanDownloadOnce(
              client,
              downloadUri,
              saveFile,
              overwrite: _overwriteExisting,
              isLrc: isLrc,
              onWritten: (bool w) => wrote = w,
            ),
            cancel: pullCancel,
          );
          if (statusCode == 200) {
            if (wrote) {
              _successfulTransfers++;
              if (!isLrc) {
                final Object? remoteBpm = (files[i] as Map)['bpm'];
                if (remoteBpm != null) pulledBpm[saveFile.path] = remoteBpm;
                final Object? remoteBl = (files[i] as Map)['bl'];
                if (remoteBl != null) pulledBl[saveFile.path] = remoteBl;
                final Object? remoteDna = (files[i] as Map)['dna'];
                if (remoteDna != null) pulledDna[saveFile.path] = remoteDna;
              }
            } else {
              if (!isLrc &&
                  saveFile.path.toLowerCase().endsWith('.mp3') &&
                  saveFile.existsSync() &&
                  saveFile.lengthSync() > 0) {
                final Map<dynamic, dynamic> row =
                    files[i] as Map<dynamic, dynamic>;
                if (row['bpm'] != null) pulledBpm[saveFile.path] = row['bpm'];
                if (row['bl'] != null) pulledBl[saveFile.path] = row['bl'];
                if (row['dna'] != null) pulledDna[saveFile.path] = row['dna'];
              }
              if (_lanMobile) {
                _existedTransfers++;
              } else {
                _skippedTransfers++;
              }
            }
          } else if (_lanMobile) {
            _failedTransfers++;
            _retryPull.add('$fileName');
            final String? notice = lanFailureNotice(statusCode, '$fileName');
            if (notice != null) {
              _currentLog = notice;
              if (statusCode == 403 || statusCode == 500) {
                if (!mounted) return;
                ScaffoldMessenger.maybeOf(
                  context,
                )?.showSnackBar(SnackBar(content: Text(notice)));
              }
            }
          } else {
            _skippedTransfers++;
          }
        } catch (_) {
          if (_cancelRequested) break;
          if (_lanMobile) {
            _failedTransfers++;
            _retryPull.add('$fileName');
            _currentLog = 'Falló el envío: $fileName';
          } else {
            _skippedTransfers++;
          }
        }

        if (_lanMobile && mounted) {
          setState(() {
            _transferProgress = lanTransferProgress(
              mobile: true,
              completed: i + 1,
              total: _totalFiles,
              jobFinished: false,
              cancelled: false,
            );
          });
        }
      }
      client.close();
      if (pulledBpm.isNotEmpty) await lanSaveIncomingBpm(pulledBpm);
      if (pulledBl.isNotEmpty) await lanSaveIncomingBailable(pulledBl);
      if (pulledDna.isNotEmpty) {
        await lanSaveIncomingDna(pulledDna, overwrite: _overwriteExisting);
      }
      await _triggerLibraryReload(touchedDirs: <String>[localDir.path]);
      _scanLocalMusicFolders();
      _loadFilesInFolder(_selectedLocalPath!);
    }

    setState(() {
      _transferProgress = _lanMobile
          ? lanTransferProgress(
              mobile: true,
              completed: _currentFileIndex,
              total: _totalFiles,
              jobFinished: true,
              cancelled: _cancelRequested,
            )
          : 1.0;
      _isTransferring = false;
      _lanFinalRed = lanFinalIsRed(
        mobile: _lanMobile,
        failed: _failedTransfers,
      );
      _currentLog = lanFinalLog(
        mobile: _lanMobile,
        copied: _successfulTransfers,
        existed: _existedTransfers,
        failed: _failedTransfers,
        skippedMixed: _skippedTransfers,
      );
      _selectedFilesToTransfer.clear();
    });

    if (_selectedDeviceIp != null) {
      // #11E: el refresco automático posterior a PUSH conserva su resumen.
      _fetchRemoteDirectoryTree(
        _selectedDeviceIp!,
        preservePushSummary: _isPushMode,
      );
    }
    if (_passiveOk) _startNetworkSweeper();
  }

  /// 3.1.15: lo que se extrae del remoto, con o sin los _K.mp3.
  List<dynamic> _remoteToPull() => _currentRemoteFiles
      .where((dynamic r) => _karaokeOn || !lanIsKaraokeFile('${r['name']}'))
      .toList();

  void _retryFailed() {
    final List<File> push = List<File>.from(_retryPush);
    final List<String> pull = List<String>.from(_retryPull);
    if (push.isNotEmpty) {
      _executeTransferJob(false, onlyPush: push);
    } else if (pull.isNotEmpty) {
      _executeTransferJob(false, onlyPull: pull);
    }
  }

  void _promptTransferConfirmation() {
    if (_selectedDeviceIp == null ||
        _selectedRemotePath == null ||
        _selectedLocalPath == null) {
      return;
    }

    bool isDirectoryClone = _selectedFilesToTransfer.isEmpty;
    int targetFilesCount = _isPushMode
        ? (isDirectoryClone
              ? _getFilesRecursively(Directory(_selectedLocalPath!)).length
              : _selectedFilesToTransfer.length)
        : _remoteToPull().length;

    if (targetFilesCount == 0) return;

    showDialog(
      context: context,
      builder: (ctx) => AlertDialog(
        backgroundColor: const Color(0xFF121212),
        shape: RoundedRectangleBorder(
          side: BorderSide(
            color: _isPushMode
                ? const Color(0xFF39FF14)
                : const Color(0xFF00FFFF),
          ),
        ),
        title: Text(
          _isPushMode ? "INICIAR PUSH" : "INICIAR PULL",
          style: const TextStyle(
            color: Colors.white,
            fontWeight: FontWeight.bold,
          ),
        ),
        content: Text(
          "Procesando ~$targetFilesCount pistas vía API REST.\nHost: $_selectedDeviceName",
          style: const TextStyle(color: Colors.white70),
        ),
        actions: [
          ElevatedButton(
            style: ElevatedButton.styleFrom(
              backgroundColor: _isPushMode
                  ? const Color(0xFF39FF14)
                  : const Color(0xFF00FFFF),
              foregroundColor: Colors.black,
            ),
            onPressed: () {
              Navigator.pop(ctx);
              _executeTransferJob(isDirectoryClone);
            },
            child: const Text("AUTORIZAR"),
          ),
        ],
      ),
    );
  }

  Widget _buildTransferOverlay() {
    if (!_isTransferring &&
        _transferProgress == 0.0 &&
        _successfulTransfers == 0 &&
        _skippedTransfers == 0 &&
        _existedTransfers == 0 &&
        _failedTransfers == 0) {
      return const SizedBox.shrink();
    }
    return Positioned.fill(
      child: Container(
        color: Colors.black.withValues(alpha: 0.90),
        child: Center(
          child: Container(
            width: 400,
            padding: const EdgeInsets.all(25),
            decoration: BoxDecoration(
              color: const Color(0xFF0A0A0A),
              border: Border.all(
                color: _isPushMode
                    ? const Color(0xFF39FF14)
                    : const Color(0xFF00FFFF),
              ),
              borderRadius: BorderRadius.circular(8),
            ),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                Text(
                  _isTransferring
                      ? "REST I/O EN PROGRESO"
                      : "OPERACIÓN FINALIZADA",
                  style: const TextStyle(
                    color: Colors.white,
                    fontWeight: FontWeight.bold,
                  ),
                ),
                const SizedBox(height: 20),
                Text(
                  _currentLog,
                  style: TextStyle(
                    color: _lanFinalRed
                        ? Colors.redAccent
                        : (_isPushMode
                              ? const Color(0xFF39FF14)
                              : const Color(0xFF00FFFF)),
                    fontFamily: 'Consolas',
                    fontSize: 11,
                  ),
                ),
                const SizedBox(height: 20),
                LinearProgressIndicator(
                  value: _transferProgress,
                  color: _isPushMode
                      ? const Color(0xFF39FF14)
                      : const Color(0xFF00FFFF),
                ),
                const SizedBox(height: 25),
                if (_isTransferring)
                  ElevatedButton(
                    onPressed: () {
                      _jobCancel?.cancel();
                      setState(() => _cancelRequested = true);
                    },
                    style: ElevatedButton.styleFrom(
                      backgroundColor: Colors.redAccent,
                    ),
                    child: const Text("KILL SWITCH"),
                  )
                else
                  Column(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      if (_lanMobile &&
                          (_retryPush.isNotEmpty || _retryPull.isNotEmpty))
                        Padding(
                          padding: const EdgeInsets.only(bottom: 12),
                          child: ElevatedButton(
                            onPressed: _retryFailed,
                            style: ElevatedButton.styleFrom(
                              backgroundColor: Colors.redAccent,
                              foregroundColor: Colors.white,
                              minimumSize: const Size(48, 48),
                            ),
                            child: const Text(
                              'Reintentar fallidos',
                              style: TextStyle(fontSize: 14),
                            ),
                          ),
                        ),
                      ElevatedButton(
                        onPressed: () => setState(() {
                          _transferProgress = 0.0;
                          _successfulTransfers = 0;
                          _skippedTransfers = 0;
                          _existedTransfers = 0;
                          _failedTransfers = 0;
                          _lanFinalRed = false;
                          _retryPush.clear();
                          _retryPull.clear();
                        }),
                        child: const Text("CERRAR TERMINAL"),
                      ),
                    ],
                  ),
              ],
            ),
          ),
        ),
      ),
    );
  }

  Widget _buildLocalTree(
    List<String> visibleLocalPaths,
    String basePath, {
    bool showHeader = true,
    bool compact = false,
  }) {
    return Material(
      color: const Color(0xFF0A0A0A),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          if (showHeader)
            Container(
              padding: compact
                  ? const EdgeInsets.symmetric(horizontal: 6, vertical: 4)
                  : const EdgeInsets.all(10),
              color: Colors.black,
              child: const Text(
                "ORIGEN (Local)",
                style: TextStyle(
                  color: Colors.white,
                  fontWeight: FontWeight.bold,
                  fontSize: 11,
                ),
              ),
            ),
          Expanded(
            child: ListView.builder(
              itemCount: visibleLocalPaths.length,
              itemBuilder: (context, index) {
                final path = visibleLocalPaths[index];
                final isSelected = _selectedLocalPath == path;
                String rel = path.replaceFirst(basePath, '');
                if (rel.startsWith(Platform.pathSeparator)) {
                  rel = rel.substring(1);
                }
                final depth = rel.isEmpty
                    ? 0
                    : rel.split(Platform.pathSeparator).length - 1;
                final hasChildren = _localFolderPaths.any(
                  (p) =>
                      p.startsWith(path + Platform.pathSeparator) && p != path,
                );
                final isExpanded = _expandedLocalPaths.contains(path);

                return ListTile(
                  dense: true,
                  visualDensity: compact
                      ? VisualDensity.compact
                      : const VisualDensity(vertical: -4),
                  minLeadingWidth: compact ? 16 : null,
                  horizontalTitleGap: compact ? 6 : null,
                  contentPadding: EdgeInsets.only(
                    left: compact
                        ? 6.0 + (depth * 8.0)
                        : 10.0 + (depth * 15.0),
                    right: compact ? 4.0 : 10.0,
                  ),
                  tileColor: isSelected
                      ? const Color(0xFF00FFFF).withValues(alpha: 0.1)
                      : null,
                  leading: Icon(
                    hasChildren
                        ? (isExpanded ? Icons.folder_open : Icons.folder)
                        : Icons.folder,
                    color: isSelected
                        ? const Color(0xFF00FFFF)
                        : Colors.white38,
                    size: compact ? 16 : 18,
                  ),
                  title: Text(
                    path == basePath
                        ? lanMusicRootLabel
                        : path.split(Platform.pathSeparator).last,
                    style: TextStyle(
                      color: isSelected ? Colors.white : Colors.white70,
                      fontSize: compact ? 12 : 13,
                    ),
                    maxLines: 1,
                    overflow: compact ? TextOverflow.ellipsis : null,
                  ),
                  onTap: () {
                    setState(() {
                      if (hasChildren) {
                        isExpanded
                            ? _expandedLocalPaths.remove(path)
                            : _expandedLocalPaths.add(path);
                      }
                      _loadFilesInFolder(path);
                    });
                  },
                );
              },
            ),
          ),
        ],
      ),
    );
  }

  // 🛠️ REFACTOR ESTRUCTURAL: Explorador Local Avanzado (Metadata + Menú Contextual)
  Widget _buildLocalFiles({bool compact = false}) {
    return Material(
      color: const Color(0xFF101010),
      child: Column(
        children: [
          Container(
            padding: compact ? const EdgeInsets.all(3) : const EdgeInsets.all(5),
            color: const Color(0xFF1A1A1A),
            child: Row(
              mainAxisAlignment: MainAxisAlignment.spaceBetween,
              children: [
                if (compact)
                  Flexible(
                    child: Text(
                      "${_selectedFilesToTransfer.length} seleccionados",
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: const TextStyle(
                        color: Color(0xFF00FFFF),
                        fontSize: 10,
                      ),
                    ),
                  )
                else
                  Text(
                    "${_selectedFilesToTransfer.length} seleccionados",
                    style: const TextStyle(
                      color: Color(0xFF00FFFF),
                      fontSize: 10,
                    ),
                  ),
                TextButton(
                  onPressed: _toggleSelectAllFiles,
                  child: const Text(
                    "Marcar Todo",
                    style: TextStyle(color: Colors.white, fontSize: 10),
                  ),
                ),
              ],
            ),
          ),
          Expanded(
            child: ListView.builder(
              itemCount: _currentLocalFiles.length,
              itemBuilder: (context, index) {
                final file = _currentLocalFiles[index];
                final isSelected = _selectedFilesToTransfer.contains(file.path);

                final size = _formatSize(file.lengthSync());
                final date = _formatDate(
                  file.lastModifiedSync().millisecondsSinceEpoch,
                );

                return ListTile(
                  dense: true,
                  visualDensity: compact
                      ? VisualDensity.compact
                      : const VisualDensity(vertical: 2),
                  minLeadingWidth: compact ? 24 : null,
                  horizontalTitleGap: compact ? 4 : null,
                  contentPadding: compact
                      ? const EdgeInsets.symmetric(horizontal: 4)
                      : null,
                  leading: Checkbox(
                    visualDensity: compact ? VisualDensity.compact : null,
                    materialTapTargetSize: compact
                        ? MaterialTapTargetSize.shrinkWrap
                        : null,
                    value: isSelected,
                    activeColor: const Color(0xFF00FFFF),
                    onChanged: (v) => setState(
                      () => v == true
                          ? _selectedFilesToTransfer.add(file.path)
                          : _selectedFilesToTransfer.remove(file.path),
                    ),
                  ),
                  title: Text(
                    file.uri.pathSegments.last,
                    style: TextStyle(
                      color: isSelected ? Colors.white : Colors.white70,
                      fontSize: compact ? 12 : 13,
                      fontWeight: FontWeight.w500,
                    ),
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                  ),
                  subtitle: Text(
                    "$date  •  $size",
                    style: const TextStyle(color: Colors.white38, fontSize: 10),
                  ),
                  trailing: PopupMenuButton<String>(
                    icon: const Icon(
                      Icons.more_vert,
                      color: Colors.white54,
                      size: 18,
                    ),
                    color: const Color(0xFF1A1A1A),
                    onSelected: (value) {
                      if (value == 'delete') _deleteLocalFile(file);
                    },
                    itemBuilder: (BuildContext context) =>
                        <PopupMenuEntry<String>>[
                          const PopupMenuItem<String>(
                            value: 'delete',
                            child: Row(
                              children: [
                                Icon(
                                  Icons.delete_outline,
                                  color: Colors.redAccent,
                                  size: 18,
                                ),
                                SizedBox(width: 10),
                                Text(
                                  "Eliminar",
                                  style: TextStyle(color: Colors.white),
                                ),
                              ],
                            ),
                          ),
                        ],
                  ),
                  onTap: () => setState(
                    () => isSelected
                        ? _selectedFilesToTransfer.remove(file.path)
                        : _selectedFilesToTransfer.add(file.path),
                  ),
                );
              },
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildRemoteTree(
    List<String> visibleRemotePaths, {
    bool compact = false,
  }) {
    if (_selectedDeviceIp == null) {
      return Material(
        color: const Color(0xFF0A0A0A),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Container(
              padding: compact
                  ? const EdgeInsets.symmetric(horizontal: 6, vertical: 4)
                  : const EdgeInsets.symmetric(horizontal: 10, vertical: 8),
              color: Colors.black,
              child: Row(
                mainAxisAlignment: MainAxisAlignment.spaceBetween,
                children: [
                  if (compact)
                    Flexible(
                      child: Text(
                        "NODOS REST",
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(
                          color: Colors.white,
                          fontWeight: FontWeight.bold,
                          fontSize: 11,
                        ),
                      ),
                    )
                  else
                    const Text(
                      "NODOS REST",
                      style: TextStyle(
                        color: Colors.white,
                        fontWeight: FontWeight.bold,
                        fontSize: 11,
                      ),
                    ),
                  Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      if (_isManualSweeping)
                        const SizedBox(
                          width: 14,
                          height: 14,
                          child: CircularProgressIndicator(
                            color: Color(0xFF39FF14),
                            strokeWidth: 2,
                          ),
                        )
                      else
                        IconButton(
                          padding: EdgeInsets.zero,
                          constraints: const BoxConstraints(),
                          icon: Icon(
                            Icons.search,
                            color: const Color(0xFF39FF14),
                            size: compact ? 16 : 18,
                          ),
                          tooltip: "Radar: Escaneo Rápido de Red",
                          onPressed: _forceNetworkSweep,
                        ),
                      const SizedBox(width: 12),
                      IconButton(
                        padding: EdgeInsets.zero,
                        constraints: const BoxConstraints(),
                        icon: Icon(
                          Icons.add_link,
                          color: const Color(0xFF00FFFF),
                          size: compact ? 16 : 18,
                        ),
                        tooltip: "Conexión Manual",
                        onPressed: _promptManualConnection,
                      ),
                    ],
                  ),
                ],
              ),
            ),
            Expanded(
              child: ListView.builder(
                itemCount: _discoveredDevices.length,
                itemBuilder: (context, index) {
                  final ip = _discoveredDevices.keys.elementAt(index);
                  final name = _discoveredDevices[ip]!;
                  return ListTile(
                    dense: compact,
                    visualDensity: compact ? VisualDensity.compact : null,
                    minLeadingWidth: compact ? 16 : null,
                    horizontalTitleGap: compact ? 6 : null,
                    contentPadding: compact
                        ? const EdgeInsets.symmetric(horizontal: 6)
                        : null,
                    leading: Icon(
                      Icons.computer,
                      color: const Color(0xFF39FF14),
                      size: compact ? 16 : null,
                    ),
                    title: Text(
                      name,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(
                        color: Colors.white,
                        fontSize: compact ? 12 : 13,
                      ),
                    ),
                    subtitle: Text(
                      ip,
                      style: const TextStyle(
                        color: Colors.white38,
                        fontSize: 11,
                      ),
                    ),
                    onTap: () => setState(() {
                      _selectedDeviceIp = ip;
                      _selectedDeviceName = name;
                      _fetchRemoteDirectoryTree(ip);
                    }),
                  );
                },
              ),
            ),
          ],
        ),
      );
    }

    return Material(
      color: const Color(0xFF0A0A0A),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Container(
            padding: compact ? const EdgeInsets.all(2) : const EdgeInsets.all(6),
            color: Colors.black,
            child: Row(
              children: [
                IconButton(
                  padding: compact ? EdgeInsets.zero : null,
                  constraints: compact ? const BoxConstraints() : null,
                  visualDensity: compact ? VisualDensity.compact : null,
                  icon: Icon(
                    Icons.arrow_back,
                    color: Colors.white,
                    size: compact ? 16 : 24,
                  ),
                  onPressed: () => setState(() {
                    _selectedDeviceIp = null;
                    _selectedRemotePath = null;
                    _currentRemoteFiles.clear();
                  }),
                ),
                if (compact)
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        const Text(
                          "DESTINO",
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: TextStyle(color: Colors.white, fontSize: 10),
                        ),
                        Text(
                          _selectedDeviceName!,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: const TextStyle(
                            color: Color(0xFF39FF14),
                            fontSize: 11,
                          ),
                        ),
                      ],
                    ),
                  )
                else
                  Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      const Text(
                        "DESTINO",
                        style: TextStyle(color: Colors.white, fontSize: 10),
                      ),
                      Text(
                        _selectedDeviceName!,
                        style: const TextStyle(
                          color: Color(0xFF39FF14),
                          fontSize: 12,
                        ),
                      ),
                    ],
                  ),
              ],
            ),
          ),
          Expanded(
            child: ListView.builder(
              itemCount: visibleRemotePaths.length,
              itemBuilder: (context, index) {
                final path = visibleRemotePaths[index];
                final isSelected = _selectedRemotePath == path;
                final depth = path.split('/').length - 1;
                final hasChildren = _remoteFolderPaths.any(
                  (p) => p.startsWith('$path/'),
                );
                final isExpanded = _expandedRemotePaths.contains(path);

                return ListTile(
                  dense: true,
                  visualDensity: compact
                      ? VisualDensity.compact
                      : const VisualDensity(vertical: -4),
                  minLeadingWidth: compact ? 16 : null,
                  horizontalTitleGap: compact ? 6 : null,
                  contentPadding: EdgeInsets.only(
                    left: compact
                        ? 6.0 + (depth * 8.0)
                        : 10.0 + (depth * 15.0),
                    right: compact ? 4.0 : 10.0,
                  ),
                  tileColor: isSelected
                      ? const Color(0xFF39FF14).withValues(alpha: 0.1)
                      : null,
                  leading: Icon(
                    hasChildren
                        ? (isExpanded ? Icons.folder_open : Icons.folder)
                        : Icons.folder,
                    color: isSelected
                        ? const Color(0xFF39FF14)
                        : Colors.white38,
                    size: compact ? 16 : 18,
                  ),
                  title: Text(
                    lanRemoteLabel(path),
                    style: TextStyle(
                      color: isSelected ? Colors.white : Colors.white70,
                      fontSize: compact ? 12 : 13,
                    ),
                    maxLines: 1,
                    overflow: compact ? TextOverflow.ellipsis : null,
                  ),
                  onTap: () {
                    setState(() {
                      if (hasChildren) {
                        isExpanded
                            ? _expandedRemotePaths.remove(path)
                            : _expandedRemotePaths.add(path);
                      }
                      _selectedRemotePath = path;
                    });
                    _fetchRemoteFiles(_selectedDeviceIp!, path);
                  },
                );
              },
            ),
          ),
        ],
      ),
    );
  }

  // 🛠️ REFACTOR ESTRUCTURAL: Explorador Remoto Avanzado (JSON + Menú Contextual)
  Widget _buildRemoteFiles({bool compact = false}) {
    return Material(
      color: const Color(0xFF101010),
      child: Column(
        children: [
          Container(
            padding: compact
                ? const EdgeInsets.symmetric(horizontal: 4, vertical: 3)
                : const EdgeInsets.all(12),
            color: const Color(0xFF1A1A1A),
            child: Row(
              mainAxisAlignment: MainAxisAlignment.spaceBetween,
              children: [
                if (compact)
                  Flexible(
                    child: Text(
                      "${_currentRemoteFiles.length} remotos",
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: const TextStyle(
                        color: Color(0xFF39FF14),
                        fontSize: 10,
                      ),
                    ),
                  )
                else
                  Text(
                    "${_currentRemoteFiles.length} remotos",
                    style: const TextStyle(
                      color: Color(0xFF39FF14),
                      fontSize: 10,
                    ),
                  ),
                // Botón Auxiliar de Wipe Integrado en la Vista Remota
                if (_selectedDeviceIp != null)
                  InkWell(
                    onTap: _promptWipeConfirmation,
                    child: const Row(
                      children: [
                        Icon(
                          Icons.warning_amber_rounded,
                          color: Colors.redAccent,
                          size: 14,
                        ),
                        SizedBox(width: 4),
                        Text(
                          "Wipe Device",
                          style: TextStyle(
                            color: Colors.redAccent,
                            fontSize: 10,
                          ),
                        ),
                      ],
                    ),
                  ),
              ],
            ),
          ),
          Expanded(
            child: ListView.builder(
              itemCount: _currentRemoteFiles.length,
              itemBuilder: (context, index) {
                final fileMeta = _currentRemoteFiles[index];
                final fileName = fileMeta['name'];
                final size = _formatSize(fileMeta['size_bytes']);
                final date = _formatDate(fileMeta['modified_ms']);

                return ListTile(
                  dense: true,
                  visualDensity: compact
                      ? VisualDensity.compact
                      : const VisualDensity(vertical: 2),
                  minLeadingWidth: compact ? 16 : null,
                  horizontalTitleGap: compact ? 6 : null,
                  contentPadding: compact
                      ? const EdgeInsets.symmetric(horizontal: 4)
                      : null,
                  leading: Icon(
                    Icons.audiotrack,
                    color: const Color(0xFF39FF14),
                    size: compact ? 16 : 20,
                  ),
                  title: Text(
                    fileName,
                    style: TextStyle(
                      color: Colors.white70,
                      fontSize: compact ? 12 : 13,
                      fontWeight: FontWeight.w500,
                    ),
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                  ),
                  subtitle: Text(
                    "$date  •  $size",
                    style: const TextStyle(color: Colors.white38, fontSize: 10),
                  ),
                  trailing: PopupMenuButton<String>(
                    icon: const Icon(
                      Icons.more_vert,
                      color: Colors.white54,
                      size: 18,
                    ),
                    color: const Color(0xFF1A1A1A),
                    onSelected: (value) {
                      if (value == 'delete') _deleteRemoteFile(fileName);
                    },
                    itemBuilder: (BuildContext context) =>
                        <PopupMenuEntry<String>>[
                          const PopupMenuItem<String>(
                            value: 'delete',
                            child: Row(
                              children: [
                                Icon(
                                  Icons.delete_outline,
                                  color: Colors.redAccent,
                                  size: 18,
                                ),
                                SizedBox(width: 10),
                                Text(
                                  "Eliminar Remoto",
                                  style: TextStyle(color: Colors.white),
                                ),
                              ],
                            ),
                          ),
                        ],
                  ),
                );
              },
            ),
          ),
        ],
      ),
    );
  }

  /// 3.1.37: LAN Sync en celular: LED + IP/nodos, ORIGEN|DESTINO (por el
  /// TabController), PUSH/PULL/_K/WIPE y TRANSFERIR en una barra de 44 px;
  /// las pastillas se desplazan en horizontal si no caben (< 700 dp).
  Widget _buildCompactLan(
    List<String> visibleLocalPaths,
    List<String> visibleRemotePaths,
    String basePath,
  ) {
    final bool canTransfer =
        _selectedDeviceIp != null &&
        _selectedRemotePath != null &&
        _selectedLocalPath != null &&
        !_isTransferring;
    final bool canWipe =
        _selectedDeviceIp != null &&
        !_isTransferring &&
        _selectedLocalPath != basePath;
    final Color modeColor = _isPushMode
        ? const Color(0xFF39FF14)
        : const Color(0xFF00FFFF);
    return DefaultTabController(
      length: 2,
      child: Builder(
        builder: (BuildContext tabContext) {
          final TabController tabs = DefaultTabController.of(tabContext);
          return Column(
            children: [
              Container(
                height: 44,
                padding: const EdgeInsets.symmetric(horizontal: 6),
                decoration: BoxDecoration(
                  color: const Color(0xFF050505),
                  border: Border(
                    bottom: BorderSide(
                      color: const Color(0xFF00FFFF).withValues(alpha: 0.3),
                    ),
                  ),
                ),
                child: Row(
                  children: [
                    Icon(
                      Icons.circle,
                      size: 10,
                      color: _discoveredDevices.isEmpty
                          ? Colors.white24
                          : const Color(0xFF39FF14),
                    ),
                    const SizedBox(width: 6),
                    ConstrainedBox(
                      constraints: const BoxConstraints(maxWidth: 120),
                      child: Text(
                        '$_localIp \u00b7 ${_discoveredDevices.length}',
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: const TextStyle(
                          color: Colors.white54,
                          fontSize: 11,
                        ),
                      ),
                    ),
                    const SizedBox(width: 6),
                    Expanded(
                      child: SingleChildScrollView(
                        scrollDirection: Axis.horizontal,
                        child: AnimatedBuilder(
                          animation: tabs,
                          builder: (BuildContext context, Widget? _) => Row(
                            children: [
                              _lanPill(
                                'ORIGEN',
                                tabs.index == 0,
                                Colors.white,
                                () => tabs.animateTo(0),
                              ),
                              _lanPill(
                                'DESTINO',
                                tabs.index == 1,
                                Colors.white,
                                () => tabs.animateTo(1),
                              ),
                              const SizedBox(width: 8),
                              _lanPill(
                                'PUSH',
                                _isPushMode,
                                const Color(0xFF39FF14),
                                () => setState(() => _isPushMode = true),
                              ),
                              _lanPill(
                                'PULL',
                                !_isPushMode,
                                const Color(0xFF00FFFF),
                                () => setState(() => _isPushMode = false),
                              ),
                              // DIF-94: sin opcion _K si el destino es telefono.
                              if (_karaokeDestOk)
                                _lanPill(
                                  '_K',
                                  _sendKaraoke,
                                  const Color(0xFFFF00FF),
                                  _isTransferring
                                      ? null
                                      : () => setState(
                                          () => _sendKaraoke = !_sendKaraoke,
                                        ),
                                ),
                              _lanPill(
                                'WIPE',
                                false,
                                Colors.redAccent,
                                canWipe ? _promptWipeConfirmation : null,
                              ),
                            ],
                          ),
                        ),
                      ),
                    ),
                    const SizedBox(width: 6),
                    SizedBox(
                      height: 32,
                      child: ElevatedButton.icon(
                        onPressed: canTransfer
                            ? _promptTransferConfirmation
                            : null,
                        style: ElevatedButton.styleFrom(
                          backgroundColor: modeColor,
                          foregroundColor: Colors.black,
                          padding: const EdgeInsets.symmetric(horizontal: 10),
                          minimumSize: const Size(0, 32),
                          tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                          visualDensity: VisualDensity.compact,
                        ),
                        icon: Icon(
                          _isPushMode ? Icons.upload : Icons.download,
                          size: 16,
                        ),
                        label: const Text(
                          'TRANSFERIR',
                          style: TextStyle(
                            fontSize: 11,
                            fontWeight: FontWeight.bold,
                          ),
                        ),
                      ),
                    ),
                  ],
                ),
              ),
              Expanded(
                child: TabBarView(
                  children: [
                    Row(
                      children: [
                        Expanded(
                          child: _buildLocalTree(
                            visibleLocalPaths,
                            basePath,
                            showHeader: false,
                          ),
                        ),
                        Expanded(child: _buildLocalFiles()),
                      ],
                    ),
                    Row(
                      children: [
                        Expanded(child: _buildRemoteTree(visibleRemotePaths)),
                        Expanded(child: _buildRemoteFiles()),
                      ],
                    ),
                  ],
                ),
              ),
            ],
          );
        },
      ),
    );
  }

  /// 3.1.37: pastilla de 28 px de la cabecera compacta (toque en 44 px de alto).
  Widget _lanPill(
    String label,
    bool selected,
    Color color,
    VoidCallback? onTap,
  ) {
    final bool enabled = onTap != null;
    return InkWell(
      onTap: onTap,
      child: SizedBox(
        height: 44,
        child: Padding(
          padding: const EdgeInsets.only(right: 4),
          child: Center(
            child: Container(
              height: 28,
              alignment: Alignment.center,
              padding: const EdgeInsets.symmetric(horizontal: 10),
              decoration: BoxDecoration(
                color: selected ? color.withValues(alpha: 0.2) : Colors.black,
                borderRadius: BorderRadius.circular(14),
                border: Border.all(
                  color: selected
                      ? color
                      : (enabled
                            ? color.withValues(alpha: 0.4)
                            : Colors.white10),
                ),
              ),
              child: Text(
                label,
                style: TextStyle(
                  color: enabled
                      ? (selected ? Colors.white : Colors.white70)
                      : Colors.white24,
                  fontSize: 11,
                  fontWeight: selected ? FontWeight.bold : FontWeight.normal,
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }


  /// #20: Comparte Musica en celular horizontal: barra compacta de 36 px
  /// (PUSH/PULL/_K/WIPE y TRANSFERIR) y las 4 columnas a la vez.
  Widget _buildLandscapeFourColumns(
    List<String> visibleLocalPaths,
    List<String> visibleRemotePaths,
    String basePath,
  ) {
    final bool canTransfer =
        _selectedDeviceIp != null &&
        _selectedRemotePath != null &&
        _selectedLocalPath != null &&
        !_isTransferring;
    final bool canWipe =
        _selectedDeviceIp != null &&
        !_isTransferring &&
        _selectedLocalPath != basePath;
    final Color modeColor = _isPushMode
        ? const Color(0xFF39FF14)
        : const Color(0xFF00FFFF);
    return Column(
      children: [
        Container(
          height: 36,
          padding: const EdgeInsets.symmetric(horizontal: 6),
          decoration: BoxDecoration(
            color: const Color(0xFF050505),
            border: Border(
              bottom: BorderSide(
                color: const Color(0xFF00FFFF).withValues(alpha: 0.3),
              ),
            ),
          ),
          child: Row(
            children: [
              Icon(
                Icons.circle,
                size: 10,
                color: _discoveredDevices.isEmpty
                    ? Colors.white24
                    : const Color(0xFF39FF14),
              ),
              const SizedBox(width: 6),
              ConstrainedBox(
                constraints: const BoxConstraints(maxWidth: 120),
                child: Text(
                  '$_localIp · ${_discoveredDevices.length}',
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: const TextStyle(color: Colors.white54, fontSize: 11),
                ),
              ),
              const SizedBox(width: 6),
              Expanded(
                child: SingleChildScrollView(
                  scrollDirection: Axis.horizontal,
                  child: Row(
                    children: [
                      _lanPill(
                        'PUSH',
                        _isPushMode,
                        const Color(0xFF39FF14),
                        () => setState(() => _isPushMode = true),
                      ),
                      _lanPill(
                        'PULL',
                        !_isPushMode,
                        const Color(0xFF00FFFF),
                        () => setState(() => _isPushMode = false),
                      ),
                      if (_karaokeDestOk)
                        _lanPill(
                          '_K',
                          _sendKaraoke,
                          const Color(0xFFFF00FF),
                          _isTransferring
                              ? null
                              : () => setState(
                                  () => _sendKaraoke = !_sendKaraoke,
                                ),
                        ),
                      _lanPill(
                        'WIPE',
                        false,
                        Colors.redAccent,
                        canWipe ? _promptWipeConfirmation : null,
                      ),
                    ],
                  ),
                ),
              ),
              const SizedBox(width: 6),
              SizedBox(
                height: 28,
                child: ElevatedButton.icon(
                  onPressed: canTransfer ? _promptTransferConfirmation : null,
                  style: ElevatedButton.styleFrom(
                    backgroundColor: modeColor,
                    foregroundColor: Colors.black,
                    padding: const EdgeInsets.symmetric(horizontal: 8),
                    minimumSize: const Size(0, 28),
                    tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                    visualDensity: VisualDensity.compact,
                  ),
                  icon: Icon(
                    _isPushMode ? Icons.upload : Icons.download,
                    size: 14,
                  ),
                  label: const Text(
                    'TRANSFERIR',
                    style: TextStyle(fontSize: 11, fontWeight: FontWeight.bold),
                  ),
                ),
              ),
            ],
          ),
        ),
        Expanded(
          child: Row(
            children: [
              Expanded(
                flex: 3,
                child: KeyedSubtree(
                  key: const ValueKey<String>('lan20-col-origen'),
                  child: _buildLocalTree(
                    visibleLocalPaths,
                    basePath,
                    compact: true,
                  ),
                ),
              ),
              const VerticalDivider(width: 1, color: Colors.white10),
              Expanded(
                flex: 4,
                child: KeyedSubtree(
                  key: const ValueKey<String>('lan20-col-origen-pistas'),
                  child: _buildLocalFiles(compact: true),
                ),
              ),
              const VerticalDivider(width: 1, color: Colors.white10),
              Expanded(
                flex: 3,
                child: KeyedSubtree(
                  key: const ValueKey<String>('lan20-col-destino'),
                  child: _buildRemoteTree(visibleRemotePaths, compact: true),
                ),
              ),
              const VerticalDivider(width: 1, color: Colors.white10),
              Expanded(
                flex: 4,
                child: KeyedSubtree(
                  key: const ValueKey<String>('lan20-col-destino-pistas'),
                  child: _buildRemoteFiles(compact: true),
                ),
              ),
            ],
          ),
        ),
      ],
    );
  }

  @override
  Widget build(BuildContext context) {
    final basePath = _getBaseMusicPath();

    // 3.1.37: la raiz de Musica primero en ORIGEN (igual que en DESTINO).
    List<String> visibleLocalPaths = [basePath];
    for (String path in _localFolderPaths) {
      String rel = path.replaceFirst(basePath, '');
      if (rel.startsWith(Platform.pathSeparator)) rel = rel.substring(1);
      List<String> parts = rel.split(Platform.pathSeparator);
      if (parts.length <= 1) {
        visibleLocalPaths.add(path);
      } else {
        bool allExpanded = true;
        String cp = basePath;
        for (int i = 0; i < parts.length - 1; i++) {
          cp += Platform.pathSeparator + parts[i];
          if (!_expandedLocalPaths.contains(cp)) {
            allExpanded = false;
            break;
          }
        }
        if (allExpanded) visibleLocalPaths.add(path);
      }
    }

    List<String> visibleRemotePaths = [];
    for (String path in _remoteFolderPaths) {
      List<String> parts = path.split('/');
      if (parts.length <= 1) {
        visibleRemotePaths.add(path);
      } else {
        bool allExpanded = true;
        String cp = '';
        for (int i = 0; i < parts.length - 1; i++) {
          cp += (i == 0 ? '' : '/') + parts[i];
          if (!_expandedRemotePaths.contains(cp)) {
            allExpanded = false;
            break;
          }
        }
        if (allExpanded) visibleRemotePaths.add(path);
      }
    }
    visibleRemotePaths = withMusicRootFirst(
      visibleRemotePaths,
      mobile: _lanMobile,
    );

    return LayoutBuilder(
      builder: (context, constraints) {
        final bool isMobile = constraints.maxWidth < 850;
        // #20: celular horizontal con ancho >= 640 dp: las 4 columnas,
        // compactas. Vertical y escritorio conservan su rama de siempre.
        final Size lanSize = MediaQuery.sizeOf(context);
        if (lanSize.width >= 640 &&
            lanSize.width > lanSize.height &&
            (_lanMobile || lanSize.height < 500)) {
          return Stack(
            children: [
              _buildLandscapeFourColumns(
                visibleLocalPaths,
                visibleRemotePaths,
                basePath,
              ),
              _buildTransferOverlay(),
            ],
          );
        }
        // 3.1.37: celular (o alto < 500): cabecera unica de 44 px.
        if (_lanMobile || MediaQuery.sizeOf(context).height < 500) {
          return Stack(
            children: [
              _buildCompactLan(visibleLocalPaths, visibleRemotePaths, basePath),
              _buildTransferOverlay(),
            ],
          );
        }
        Widget headerTelemetry = Container(
          padding: const EdgeInsets.all(10),
          decoration: BoxDecoration(
            color: const Color(0xFF050505),
            border: Border(
              bottom: BorderSide(
                color: const Color(0xFF00FFFF).withValues(alpha: 0.3),
              ),
            ),
          ),
          child: Row(
            mainAxisAlignment: MainAxisAlignment.spaceBetween,
            children: [
              Row(
                children: [
                  RotationTransition(
                    turns: _radarController,
                    child: const Icon(
                      Icons.radar,
                      color: Color(0xFF00FFFF),
                      size: 24,
                    ),
                  ),
                  const SizedBox(width: 15),
                  Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      const Text(
                        "RED P2P REST",
                        style: TextStyle(
                          color: Color(0xFF00FFFF),
                          fontWeight: FontWeight.bold,
                          fontSize: 14,
                        ),
                      ),
                      Text(
                        "$_localIp | Nodos: ${_discoveredDevices.length}",
                        style: const TextStyle(
                          color: Colors.white38,
                          fontSize: 10,
                        ),
                      ),
                    ],
                  ),
                ],
              ),
              if (!isMobile)
                Row(
                  children: [
                    const Text(
                      "Sobrescribir",
                      style: TextStyle(color: Colors.white54, fontSize: 11),
                    ),
                    Switch(
                      value: _overwriteExisting,
                      activeThumbColor: const Color(0xFFFF007F),
                      onChanged: _isTransferring
                          ? null
                          : (v) => setState(() => _overwriteExisting = v),
                    ),
                  ],
                ),
            ],
          ),
        );

        return Stack(
          children: [
            Column(
              children: [
                headerTelemetry,
                Container(
                  color: const Color(0xFF101010),
                  padding: const EdgeInsets.all(8),
                  child: Row(
                    mainAxisAlignment: MainAxisAlignment.center,
                    children: [
                      ChoiceChip(
                        selectedColor: const Color(
                          0xFF39FF14,
                        ).withValues(alpha: 0.2),
                        backgroundColor: Colors.black,
                        side: BorderSide(
                          color: _isPushMode
                              ? const Color(0xFF39FF14)
                              : Colors.white10,
                        ),
                        label: const Text(
                          "ENVIAR PUSH",
                          style: TextStyle(color: Colors.white, fontSize: 11),
                        ),
                        selected: _isPushMode,
                        onSelected: (v) => setState(() => _isPushMode = true),
                      ),
                      const SizedBox(width: 10),
                      ChoiceChip(
                        selectedColor: const Color(
                          0xFF00FFFF,
                        ).withValues(alpha: 0.2),
                        backgroundColor: Colors.black,
                        side: BorderSide(
                          color: !_isPushMode
                              ? const Color(0xFF00FFFF)
                              : Colors.white10,
                        ),
                        label: const Text(
                          "EXTRAER PULL",
                          style: TextStyle(color: Colors.white, fontSize: 11),
                        ),
                        selected: !_isPushMode,
                        onSelected: (v) => setState(() => _isPushMode = false),
                      ),
                      const SizedBox(width: 10),
                      // 3.1.15: transferir con o sin las pistas karaoke (_K.mp3).
                      // DIF-94: sin opcion _K si el destino es telefono.
                      if (_karaokeDestOk) ...<Widget>[
                        FilterChip(
                          selectedColor: const Color(
                            0xFFFF00FF,
                          ).withValues(alpha: 0.2),
                          backgroundColor: Colors.black,
                          label: const Text(
                            "CON _K",
                            style: TextStyle(color: Colors.white, fontSize: 11),
                          ),
                          selected: _sendKaraoke,
                          onSelected: _isTransferring
                              ? null
                              : (v) => setState(() => _sendKaraoke = v),
                        ),
                        const SizedBox(width: 25),
                      ],
                      // 🛠️ BOTÓN DE WIPE RÁPIDO
                      ElevatedButton.icon(
                        onPressed:
                            _selectedDeviceIp != null &&
                                !_isTransferring &&
                                _selectedLocalPath != basePath
                            ? _promptWipeConfirmation
                            : null,
                        style: ElevatedButton.styleFrom(
                          backgroundColor: Colors.transparent,
                          foregroundColor: Colors.redAccent,
                          side: const BorderSide(color: Colors.redAccent),
                          padding: const EdgeInsets.symmetric(
                            horizontal: 12,
                            vertical: 8,
                          ),
                        ),
                        icon: const Icon(Icons.delete_sweep, size: 16),
                        label: const Text(
                          "WIPE & PUSH",
                          style: TextStyle(fontSize: 11),
                        ),
                      ),
                    ],
                  ),
                ),
                Expanded(
                  child: isMobile
                      ? DefaultTabController(
                          length: 2,
                          child: Column(
                            children: [
                              const TabBar(
                                labelColor: Colors.white,
                                unselectedLabelColor: Colors.white38,
                                indicatorColor: Color(0xFF00FFFF),
                                tabs: [
                                  Tab(text: "ORIGEN (Local)"),
                                  Tab(text: "DESTINO (Remoto)"),
                                ],
                              ),
                              Expanded(
                                child: TabBarView(
                                  children: [
                                    Row(
                                      children: [
                                        Expanded(
                                          child: _buildLocalTree(
                                            visibleLocalPaths,
                                            basePath,
                                          ),
                                        ),
                                        Expanded(child: _buildLocalFiles()),
                                      ],
                                    ),
                                    Row(
                                      children: [
                                        Expanded(
                                          child: _buildRemoteTree(
                                            visibleRemotePaths,
                                          ),
                                        ),
                                        Expanded(child: _buildRemoteFiles()),
                                      ],
                                    ),
                                  ],
                                ),
                              ),
                              Container(
                                width: double.infinity,
                                color: const Color(0xFF050505),
                                padding: const EdgeInsets.all(10),
                                child: ElevatedButton.icon(
                                  onPressed:
                                      (_selectedDeviceIp != null &&
                                          _selectedRemotePath != null &&
                                          _selectedLocalPath != null &&
                                          !_isTransferring)
                                      ? _promptTransferConfirmation
                                      : null,
                                  style: ElevatedButton.styleFrom(
                                    backgroundColor: _isPushMode
                                        ? const Color(0xFF39FF14)
                                        : const Color(0xFF00FFFF),
                                    foregroundColor: Colors.black,
                                    padding: const EdgeInsets.symmetric(
                                      vertical: 15,
                                    ),
                                  ),
                                  icon: Icon(
                                    _isPushMode ? Icons.upload : Icons.download,
                                  ),
                                  label: Text(
                                    _isPushMode
                                        ? "TRANSFERIR (PUSH)"
                                        : "TRANSFERIR (PULL)",
                                    style: const TextStyle(
                                      fontWeight: FontWeight.bold,
                                    ),
                                  ),
                                ),
                              ),
                            ],
                          ),
                        )
                      : Row(
                          children: [
                            Expanded(
                              flex: 3,
                              child: _buildLocalTree(
                                visibleLocalPaths,
                                basePath,
                              ),
                            ),
                            const VerticalDivider(
                              width: 1,
                              color: Colors.white10,
                            ),
                            Expanded(flex: 4, child: _buildLocalFiles()),
                            const VerticalDivider(
                              width: 1,
                              color: Colors.white10,
                            ),
                            Expanded(
                              flex: 1,
                              child: Container(
                                color: const Color(0xFF050505),
                                child: Center(
                                  child: ElevatedButton(
                                    onPressed:
                                        (_selectedDeviceIp != null &&
                                            _selectedRemotePath != null &&
                                            _selectedLocalPath != null &&
                                            !_isTransferring)
                                        ? _promptTransferConfirmation
                                        : null,
                                    style: ElevatedButton.styleFrom(
                                      backgroundColor: _isPushMode
                                          ? const Color(0xFF39FF14)
                                          : const Color(0xFF00FFFF),
                                      foregroundColor: Colors.black,
                                      shape: const CircleBorder(),
                                      padding: const EdgeInsets.all(20),
                                    ),
                                    child: Icon(
                                      _isPushMode
                                          ? Icons.double_arrow
                                          : Icons.keyboard_double_arrow_left,
                                      size: 28,
                                    ),
                                  ),
                                ),
                              ),
                            ),
                            const VerticalDivider(
                              width: 1,
                              color: Colors.white10,
                            ),
                            Expanded(
                              flex: 3,
                              child: _buildRemoteTree(visibleRemotePaths),
                            ),
                            const VerticalDivider(
                              width: 1,
                              color: Colors.white10,
                            ),
                            Expanded(flex: 4, child: _buildRemoteFiles()),
                          ],
                        ),
                ),
              ],
            ),
            _buildTransferOverlay(),
          ],
        );
      },
    );
  }

  Map<Duration, String> _parseLrcFile(File lrcFile) {
    if (!lrcFile.existsSync()) return {};

    final Map<Duration, String> lyrics = {};
    final lines = lrcFile.readAsLinesSync();

    final RegExp timeRegex = RegExp(r'\[(\d{2}):(\d{2})\.(\d{2,3})\](.*)');

    for (var line in lines) {
      final match = timeRegex.firstMatch(line);
      if (match != null) {
        final int minutes = int.parse(match.group(1)!);
        final int seconds = int.parse(match.group(2)!);
        final String msStr = match.group(3)!;

        final int milliseconds = msStr.length == 2
            ? int.parse(msStr) * 10
            : int.parse(msStr);

        final duration = Duration(
          minutes: minutes,
          seconds: seconds,
          milliseconds: milliseconds,
        );
        final text = match.group(4)!.trim();

        if (text.isNotEmpty) {
          lyrics[duration] = text;
        }
      }
    }
    return lyrics;
  }
}

/// 3.2.17: pedido de la wishlist LAN a `wishlist_pedidos.txt` en [dir], solo
/// si library_guard lo permite: dentro de la biblioteca (ReGenial) no se
/// escribe nada. Devuelve true si escribio la linea.
bool appendWishlistLine(String dir, String song, {DateTime? now}) {
  final String path = '$dir${Platform.pathSeparator}wishlist_pedidos.txt';
  if (libraryWriteBlocked(path, what: 'wishlist')) return false;
  final File file = File(path);
  if (!file.existsSync()) file.createSync(recursive: true);
  final String timestamp = (now ?? DateTime.now()).toString().split('.').first;
  file.writeAsStringSync('[$timestamp] - $song\n', mode: FileMode.append);
  return true;
}

/// DIF-93: archivos que arma la cola PUSH de LAN Sync (lo que se envia).
/// Clon de carpeta: todo lo sincronizable, recursivo, sin auxiliares.
/// Seleccion: cada archivo elegido mas sus hermanos de la misma carpeta
/// (`.lrc`, `.txt`, `_K` si [sendKaraoke]), sin distinguir mayusculas.
/// Con [sendKaraoke] en false no entra ningun karaoke `_K`.
Future<List<File>> lanPushQueue({
  required List<String> selected,
  required bool directoryClone,
  required String selectedLocalPath,
  required String musicBase,
  required bool sendKaraoke,
}) async {
  final Set<String> pushQueue = <String>{};
  if (directoryClone) {
    pushQueue.addAll(
      lanSyncFilesRecursively(Directory(selectedLocalPath), sendKaraoke)
          .map((File f) => f.path)
          .where(
            (String p) => !lanSkipOnClone(
              musicBase: musicBase,
              selectedPath: selectedLocalPath,
              filePath: p,
            ),
          ),
    );
  } else {
    final Map<String, List<String>> dirNames = <String, List<String>>{};
    for (final String path in selected) {
      pushQueue.add(path);
      if (path.toLowerCase().endsWith('.mp3')) {
        // 3.1.05: hermanos .lrc/.txt/_K sin distinguir mayusculas; nunca .part.
        final Directory parent = File(path).parent;
        if (!dirNames.containsKey(parent.path)) {
          List<String> names = <String>[];
          try {
            names = await parent
                .list(followLinks: false)
                .where((e) => e is File)
                .map((e) => lanBaseName(e.path))
                .toList();
          } catch (_) {}
          dirNames[parent.path] = names;
        }
        for (final String name in lanCompanions(
          lanBaseName(path),
          dirNames[parent.path]!,
          withKaraoke: sendKaraoke,
        )) {
          pushQueue.add('${parent.path}${Platform.pathSeparator}$name');
        }
      }
    }
  }
  // DIF-94: destino telefono (o remoto desconocido): ningun _K viaja,
  // tampoco uno elegido a mano.
  return <File>[
    for (final String p in pushQueue)
      if (sendKaraoke || !lanIsKaraokeFile(lanBaseName(p))) File(p),
  ];
}

/// Archivos sincronizables de [dir] y subcarpetas (profundidad 5), sin
/// carpetas ocultas. Sin [sendKaraoke] no incluye karaoke `_K`.
List<File> lanSyncFilesRecursively(
  Directory dir,
  bool sendKaraoke, [
  int depth = 0,
]) {
  if (depth > 5) return <File>[];
  final List<File> result = <File>[];
  try {
    final List<FileSystemEntity> entities = dir.listSync(
      recursive: false,
      followLinks: false,
    );
    final Set<String> mp3Bases = <String>{
      for (final FileSystemEntity e in entities)
        if (e is File && e.path.toLowerCase().endsWith('.mp3'))
          lanBaseName(e.path).toLowerCase().substring(
            0,
            lanBaseName(e.path).length - 4,
          ),
    };
    for (final FileSystemEntity e in entities) {
      if (e is File) {
        final String name = lanBaseName(e.path);
        if (!lanSyncable(name)) continue;
        if (!sendKaraoke && lanIsKaraokeFile(name)) continue;
        if (depth == 0 &&
            lanIsRootTechnicalTxt(name, atRoot: true) &&
            !mp3Bases.contains(
              name.toLowerCase().substring(0, name.length - 4),
            )) {
          continue;
        }
        result.add(e);
      } else if (e is Directory) {
        final String name = e.path.split(Platform.pathSeparator).last;
        if (!name.startsWith('.') && !name.startsWith(r'$')) {
          result.addAll(lanSyncFilesRecursively(e, sendKaraoke, depth + 1));
        }
      }
    }
  } catch (_) {}
  return result;
}

/// #11E: banco de pruebas que ejecuta la transferencia y el refresco reales
/// sin iniciar servidor, radar ni escaneo de la biblioteca.
@visibleForTesting
class LanSyncSummaryTestDriver {
  late _LanSyncSummaryTestState _state;

  Future<void> push(List<File> files) =>
      _state._executeTransferJob(false, onlyPush: files);

  Future<void> refresh() =>
      _state._fetchRemoteDirectoryTree(_state._selectedDeviceIp!);

  void manualConnect() => _state._promptManualConnection();

  void selectRemotePath(String? path) => _state._selectedRemotePath = path;

  List<String> get remoteFolders => _state._remoteFolderPaths;

  List<dynamic> get remoteFiles => _state._currentRemoteFiles;
}

@visibleForTesting
class LanSyncSummaryTestHost extends LanSyncWorkspace {
  const LanSyncSummaryTestHost({
    super.key,
    required this.driver,
    required this.localPath,
    required this.remotePath,
    required this.remoteFiles,
  });

  final LanSyncSummaryTestDriver driver;
  final String localPath;
  final String? remotePath;
  final List<dynamic> remoteFiles;

  @override
  ConsumerState<LanSyncWorkspace> createState() => _LanSyncSummaryTestState();
}

class _LanSyncSummaryTestState extends _LanSyncWorkspaceState {
  @override
  Future<void> _bootSequence() async {
    final LanSyncSummaryTestHost host = widget as LanSyncSummaryTestHost;
    host.driver._state = this;
    _selectedDeviceIp = 'lan-test.invalid';
    _selectedLocalPath = host.localPath;
    _selectedRemotePath = host.remotePath;
    _currentRemoteFiles = List<dynamic>.of(host.remoteFiles);
  }

  @override
  Future<void> _startNetworkSweeper() async {}

  @override
  Widget build(BuildContext context) => Text(_currentLog);
}

/// #20: banco de pruebas de la vista real de Comparte Musica sin iniciar
/// servidor, radar ni escaneo de la biblioteca.
@visibleForTesting
class LanSyncLandscapeTestHost extends LanSyncWorkspace {
  const LanSyncLandscapeTestHost({super.key});

  @override
  ConsumerState<LanSyncWorkspace> createState() => _LanSyncLandscapeTestState();
}

class _LanSyncLandscapeTestState extends _LanSyncWorkspaceState {
  @override
  Future<void> _bootSequence() async {}

  @override
  Future<void> _startNetworkSweeper() async {}
}
