import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:math';

import 'package:flutter/foundation.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../core/audio_path.dart' show isKaraokeAudioPath;
import '../core/discovery_dedup_controller.dart';
import '../core/brand_paths.dart'
    show
        migrateBrandFile,
        descubreDir,
        kDescubreName,
        kGenreSessionsName,
        kOldGenreSessionsName;
import '../core/dj_trace.dart' show djTrace;
import '../core/fiesta_dance.dart';
import '../core/fiesta_dance_store.dart';
import '../core/fiesta_pro/fiesta_pro_core.dart';
import '../core/fiesta_pro/fiesta_pro_summary.dart';
import '../core/library_guard.dart'
    show debugLibraryCacheRoot, libraryCacheRoot;
import '../core/bpm_backfill_worker.dart'
    show fillTrackDnaIfStale, measureAndStampBpm, stampBackfill;
import '../core/gatomix_store.dart'
    show TrackDnaEntry, saveTrackDna, warmTrackDnaFor;
import '../core/track_energy.dart' show EnergyScale;
import '../core/folder_sets.dart';
import '../core/gatomix_radio.dart' show warmHarmonicDna, kDnaWarmWait;
import '../core/genre_stations.dart';
import '../features/estaciones/discogs_artist_index.dart';
import '../core/livedj_order.dart'
    show camelotCompatible, camelotFromPath;
import '../core/station_key.dart' show stationKeyOf;
import '../core/similitud/similitud_service.dart';
import '../core/queue_bpm.dart'
    show memoryBpm, preloadQueueBpmAsync, preloadQueueBpmFromStore;
import '../core/mode_session.dart';
import '../core/platform/platform_registry.dart';
import '../core/persistent_lists.dart';
import '../core/radio_listen.dart';
import '../ui/mobile/music_picker_screen.dart'
    show musicPickerShowsFile, musicPickerTechFolder;
import '../services/smart_discovery_service.dart'
    show CuratorEntry, CuratorStatus;
import '../services/track_tags.dart' show TrackTags;
import '../services/id3_title_artist.dart' show loadId3TitleArtist;
import 'curator_provider.dart';
import 'dj_ui_provider.dart'
    show DjMode, DjUiState, djUiPath, djUiProvider, readDjUi;
import 'livedj_provider.dart';
import 'pipeline_provider.dart' show HeavyWorkGate;
import 'session_provider.dart';
import '../core/radio/loose_genre_action_port.dart';
import '../core/radio/radio_one_tap_port.dart';
import '../features/estaciones/loose_change_genre_action.dart';

/// 3.1.54 Super-Vibe Hub: categorias maestras (carpetas de genero de primer
/// nivel bajo vibeMusicRoot) con casillas. Es la vista por defecto de Live
/// DJ; el modo clasico vuelve al arbol de carpetas. Solo lectura de la
/// biblioteca: el Hub nunca escribe en ella.

/// Solo pruebas: escaneo de generos y reproduccion sin tocar Live DJ real.
@visibleForTesting
Future<List<VibeGenre>> Function(String root)? debugVibeHubScan;
@visibleForTesting
Future<void> Function(List<File> files)? debugVibeHubPlay;
@visibleForTesting
String? debugVibeHubStatePath;

/// LOOSE-1a Solo pruebas: carpeta Descargas del sistema falsa.
@visibleForTesting
String? Function()? debugDownloadsDirOverride;

/// LOOSE-1a Solo pruebas: umbral minimo (bytes) para pistas de raices extra.
@visibleForTesting
int? debugExtraRootMinBytes;

/// LOOSE-2b Solo pruebas: indice Discogs pequeno en lugar del asset.
@visibleForTesting
DiscogsArtistIndex? debugDiscogsIndexOverride;

/// LOOSE-2c Solo pruebas: cargador async de Discogs para controlar fase 2.
@visibleForTesting
Future<DiscogsArtistIndex?> Function()? debugDiscogsLoader;

/// LOOSE-2b Solo pruebas: intentos de cargar el asset Discogs.
@visibleForTesting
int debugDiscogsLoadAttempts = 0;

DiscogsArtistIndex? _discogsIndex;
Future<DiscogsArtistIndex?>? _discogsLoading;
bool _discogsFailed = false;

/// LOOSE-2b: indice Discogs bajo demanda, una sola carga por proceso. Si
/// falla (asset ausente), queda en null y no se reintenta.
Future<DiscogsArtistIndex?> _loadDiscogsIndex() {
  final Future<DiscogsArtistIndex?> Function()? loader = debugDiscogsLoader;
  if (loader != null) return loader();
  final DiscogsArtistIndex? o = debugDiscogsIndexOverride;
  if (o != null) return Future<DiscogsArtistIndex?>.value(o);
  final DiscogsArtistIndex? hit = _discogsIndex;
  if (hit != null) return Future<DiscogsArtistIndex?>.value(hit);
  if (_discogsFailed) return Future<DiscogsArtistIndex?>.value();
  return _discogsLoading ??= () async {
    debugDiscogsLoadAttempts++;
    try {
      final DiscogsArtistIndex idx = await DiscogsArtistIndex.loadFromAsset();
      _discogsIndex = idx;
      return idx;
    } catch (_) {
      _discogsFailed = true;
      return null;
    } finally {
      _discogsLoading = null;
    }
  }();
}

/// LOOSE-1a: tamano minimo por defecto de una pista de raiz extra (512 KB).
const int kExtraRootMinBytes = 512 * 1024;

/// LOOSE-1a: carpeta Descargas del sistema; null en iPhone (sandbox).
String? systemDownloadsDir() {
  final String? Function()? o = debugDownloadsDirOverride;
  if (o != null) return o();
  final Map<String, String> env = PlatformRegistry.environment;
  final String sep = Platform.pathSeparator;
  switch (PlatformRegistry.os) {
    case TargetOs.windows:
      final String? p = env['USERPROFILE'];
      return (p == null || p.isEmpty) ? null : '$p${sep}Downloads';
    case TargetOs.macos:
      final String? h = env['HOME'];
      return (h == null || h.isEmpty) ? null : '$h${sep}Downloads';
    case TargetOs.android:
      return '/storage/emulated/0/Download';
    case TargetOs.ios:
    case TargetOs.linux:
    case TargetOs.other:
      return null;
  }
}

/// 3.1.61 Solo pruebas: estaciones sin Live DJ real ni biblioteca.
@visibleForTesting
String? debugStationSessionsPath;
@visibleForTesting
Future<void> Function(StationPlan plan)? debugStationPlay;
@visibleForTesting
StationLive Function()? debugStationLive;

/// 3.2.58 Solo pruebas: lo que devolveria `loadStation` de Live DJ tras
/// [debugStationPlay] (false = rechazada por una mezcla en curso).
@visibleForTesting
bool Function(StationPlan plan)? debugStationLoadOk;

/// 3.2.58 Solo pruebas: cada cuanto se reintenta la estacion pendiente
/// (en la app real son [kPendingRetryEvery]).
@visibleForTesting
Duration? debugPendingRetryEvery;
@visibleForTesting
Future<List<String>> Function(List<String> subGenres)? debugStationCollect;
@visibleForTesting
Random? debugStationRng;

/// 3.1.67 Solo pruebas: Auto-Curador falso (sin red). Devuelve las rutas de
/// los temas nuevos que llegaron para [feed].
@visibleForTesting
Future<List<String>> Function(String key, StationFeed feed, int count)?
debugStationFeed;

/// 3.2.44 Solo pruebas: relleno de la Radio sin Live DJ real (rutas que
/// entrarian a la cola).
@visibleForTesting
Future<void> Function(List<String> paths)? debugStationAppend;

/// 3.2.44 Solo pruebas: Por carpetas sin Live DJ real.
@visibleForTesting
Future<void> Function(StationPlan plan)? debugFolderPlay;

/// 3.2.58 Solo pruebas: lo que devolveria `loadStation` tras
/// [debugFolderPlay] (false = rechazada por una mezcla en curso).
@visibleForTesting
bool Function(StationPlan plan)? debugFolderLoadOk;

/// Similitud C7: estacion "desde esta cancion" (clave propia en las sesiones).
const String kSimilarStationKey = 'similar';

/// Canciones parecidas con que arranca la estacion.
const int kSimilarStationSize = 40;

/// Solo pruebas: parecidas sin almacen real (semilla, cuantas, excluidas).
@visibleForTesting
Future<List<String>> Function(String seed, int n, List<String> exclude)?
debugSimilarTo;

/// 3.2.44 Solo pruebas: archivo de la sesion Por carpetas.
@visibleForTesting
String? debugFolderListenPath;

/// 3.2.44 Solo pruebas: subcarpetas separadas (padre -> hijo -> canciones).
@visibleForTesting
Map<String, Map<String, int>>? debugStationSplit;

/// 3.2.47 Solo pruebas: lo medido de cada pista y las marcas manuales de
/// Fiesta (sin ADN real ni espejo), y los grupos de Fiesta que sonarian
/// (sin Live DJ real).
@visibleForTesting
DanceInputs? Function(String path)? debugFiestaInputs;
@visibleForTesting
FiestaMark? Function(String path)? debugFiestaMarks;
@visibleForTesting
void Function(Map<String, List<String>> groups)? debugFiestaGroups;

/// 3.2.47 Revisar Fiesta: una pista de la estacion activa con su puntaje
/// bailable (null = sin medir), si suena en Fiesta y su marca manual.
class FiestaReviewRow {
  const FiestaReviewRow({
    required this.sub,
    required this.path,
    required this.plays,
    this.score,
    this.why,
    this.mark,
  });

  final String sub;
  final String path;
  final bool plays;
  final double? score;
  final FiestaWhy? why;
  final FiestaMark? mark;
}

/// #13B: ruta de persistencia de FiestaProState en pruebas (%TEMP%).
@visibleForTesting
String? debugFiestaProStatePath;

/// #13B: `gatomix_fiesta_pro_state.json` en `<libraryCacheRoot>` (o ruta
/// inyectada en pruebas; null bajo `flutter test` sin cache root de pruebas).
String? fiestaProStatePath() {
  final String? o = debugFiestaProStatePath;
  if (o != null) return o;
  if (Platform.environment.containsKey('FLUTTER_TEST') &&
      debugLibraryCacheRoot == null) {
    return null;
  }
  return '${libraryCacheRoot()}${Platform.pathSeparator}'
      'gatomix_fiesta_pro_state.json';
}

/// 3.2.44: `gatomix_folder_listen.json` junto a las sesiones de estacion
/// (null bajo `flutter test` sin ruta de pruebas: nunca la real).
String? folderListenPath() {
  final String sep = Platform.pathSeparator;
  final String? o = debugFolderListenPath;
  if (o != null) return o;
  final String? st = debugStationSessionsPath;
  if (st != null) {
    return '${File(st).parent.path}${sep}gatomix_folder_listen.json';
  }
  if (Platform.environment.containsKey('FLUTTER_TEST')) return null;
  return '${File(genreSessionsPath()).parent.path}${sep}gatomix_folder_listen.json';
}

/// 3.2.44: subcarpetas de 2do nivel de cada carpeta de estacion con sus
/// canciones (mismo filtro que [VibeHubNotifier.collect]) y las que se
/// separan con sub-genero propio (ver [stationSplitChildren]). Solo lectura.
Future<Map<String, Map<String, int>>> scanStationSplit(
  String root,
  List<VibeGenre> genres,
) async {
  final String sep = Platform.pathSeparator;
  final Map<String, Map<String, int>> kids = <String, Map<String, int>>{};
  for (final VibeGenre g in genres) {
    if (stationSubOf(g.name) == null) continue;
    final Directory top = Directory('$root$sep${g.name}');
    if (!await top.exists()) continue;
    try {
      await for (final FileSystemEntity e in top.list(followLinks: false)) {
        if (e is! Directory || musicPickerTechFolder(e.path)) continue;
        final String name = e.path.split(sep).last;
        if (name.startsWith('.')) continue;
        int n = 0;
        try {
          await for (final FileSystemEntity f in e.list(
            recursive: true,
            followLinks: false,
          )) {
            if (f is! File || !musicPickerShowsFile(f.path)) continue;
            if (musicPickerTechFolder(f.parent.path)) continue;
            n++;
          }
        } catch (_) {}
        if (n > 0) (kids[g.name] ??= <String, int>{})[name] = n;
      }
    } catch (_) {}
  }
  return stationSplitChildren(kids);
}

/// Estacion con menos pistas que esto: el curador busca temas nuevos.
const int kStationShortTracks = 25;

/// 3.2.58: Live DJ no cambia la cola a mitad de una mezcla (en pausa): la
/// estacion pedida no entra y se avisa.
const String kStationMixBusyMessage =
    'Hay una mezcla en curso: la estación cambia al terminar';

/// 3.2.58: cada cuanto se reintenta una estacion que Live DJ rechazo, y
/// cuantas veces (4 s x 45 = 3 min: mas que cualquier mezcla).
const Duration kPendingRetryEvery = Duration(seconds: 4);
const int kPendingRetryMax = 45;

/// 3.2.58: lo mismo para Por carpetas (no se reintenta sola).
const String kFolderMixBusyMessage =
    'Hay una mezcla en curso: elige la carpeta de nuevo al terminar';

/// 3.1.72 Solo pruebas: pausa/reanuda falsa del boton Play de la estacion
/// (sin decks reales).
@visibleForTesting
Future<void> Function()? debugStationToggle;

/// 3.2.46 Solo pruebas: nuevas que salen de la cola al pasar a "solo mi
/// biblioteca" (sin Live DJ real).
@visibleForTesting
void Function(List<String> paths)? debugDiscoveryDrop;

/// 3.2.57 Solo pruebas: bajo `flutter test` el vigilante de la cola de Live DJ
/// (nuevas de DESCUBRE fuera de Radio) esta apagado, para no crear el motor
/// real; las pruebas que lo ejercitan lo encienden con un Live DJ falso.
@visibleForTesting
bool debugDescubreQueueWatch = false;

/// #11A Solo pruebas: enciende el seguimiento de la sesion restaurada.
@visibleForTesting
bool debugResumeTracker = false;

/// #11B: lo medido de una nueva de DESCUBRE antes de entrar a la cola.
typedef DiscoveryPreDnaSample = ({
  double bpm,
  TrackDnaEntry dna,
  double? danceProb,
});

/// #11B Solo pruebas: medidor determinista de BPM + ADN (y bailable) de una
/// nueva de DESCUBRE. null = medicion fallida. El Hub guarda el resultado
/// en el store con los mismos helpers del backfill.
@visibleForTesting
Future<DiscoveryPreDnaSample?> Function(String path)? debugDiscoveryPreDna;

/// #11B Solo pruebas: tope de espera de la medicion previa.
@visibleForTesting
Duration? debugDiscoveryPreDnaTimeout;

/// #11B: tope de espera de la medicion previa de UNA nueva de DESCUBRE.
const Duration kDiscoveryPreDnaTimeout = Duration(seconds: 20);

/// #11B: bajo `flutter test` (MP3 de mentira, sin Rust) la medicion previa
/// solo corre con [debugDiscoveryPreDna].
bool get _discoveryPreDnaOn =>
    debugDiscoveryPreDna != null ||
    !Platform.environment.containsKey('FLUTTER_TEST');

/// 3.1.72 Radio Descubrimiento: 1 tema nuevo cada [kDiscoveryEvery] pistas
/// de la cola (2 locales y 1 nueva).
const int kDiscoveryEvery = 3;

/// 3.2.46: las nuevas del genero que suena entraban al frente de la cola de
/// Radio (una tras otra, despues de lo que el candado fija).
/// 2026-12-09 (Gabriel pt690u): reemplazado: con Nuevas de Internet activa
/// las nuevas ALTERNAN con las carpetas, 1 de la biblioteca y 1 nueva
/// (every 2 en interleaveDiscovery).
const int kDiscoveryAlternate = 2;

/// 3.2.46: nuevas de DESCUBRE para la Radio de [station]: solo las
/// pendientes de ESA estacion (las de otros generos quedan en Revisar), sin
/// las ya usadas y que existan en disco. En el orden en que llegaron.
/// #15: claves normalizadas de pistas excluidas de [pumpDiscovery] en el ciclo
/// activo de una estacion: usadas en memoria, encoladas en este ciclo,
/// reproducidas en [GenreSession] o [PersistentList], y las que suenan o
/// esperan actualmente en sesion o Live DJ.
Set<String> discoveryCycleExcludedKeys({
  Iterable<String> usedInMemory = const <String>[],
  Iterable<String> queuedInCycle = const <String>[],
  GenreSession? session,
  PersistentList? persistentList,
  String? liveCurrent,
  Iterable<String> liveQueue = const <String>[],
}) {
  final Set<String> out = <String>{};
  void addAll(Iterable<String>? paths) {
    if (paths == null) return;
    for (final String p in paths) {
      if (p.isNotEmpty) out.add(stationPathKey(p));
    }
  }

  addAll(usedInMemory);
  addAll(queuedInCycle);
  if (session != null) {
    addAll(session.playedPaths);
    if (session.currentTrackPath != null &&
        session.currentTrackPath!.isNotEmpty) {
      out.add(stationPathKey(session.currentTrackPath!));
    }
    addAll(session.remainingQueuePaths);
  }
  if (persistentList != null) {
    addAll(persistentList.played);
    if (persistentList.currentPath != null &&
        persistentList.currentPath!.isNotEmpty) {
      out.add(stationPathKey(persistentList.currentPath!));
    }
  }
  if (liveCurrent != null && liveCurrent.isNotEmpty) {
    out.add(stationPathKey(liveCurrent));
  }
  addAll(liveQueue);
  return out;
}

List<String> stationNewArrivals(
  Iterable<CuratorEntry> pending,
  String station, {
  Set<String> used = const <String>{},
  Iterable<String>? allowedSubs,
  bool Function(String path)? exists,
}) {
  final bool Function(String) ok = exists ?? (String p) => File(p).existsSync();
  final Set<String>? allow = allowedSubs == null
      ? null
      : <String>{
          for (final String s in allowedSubs)
            if (!isHiddenFallbackSub(s)) s,
        };
  final bool filterSub = allow != null && allow.isNotEmpty;
  final List<String> out = <String>[];
  for (final CuratorEntry e in pending) {
    if (e.stationId != station ||
        used.contains(e.file) ||
        used.contains(stationPathKey(e.file))) {
      continue;
    }
    if (e.file.isEmpty || !ok(e.file) || out.contains(e.file)) continue;
    // 2026-12-24 (Gabriel 16:06): visto dinamico en Internet: si el
    // sub-genero esta desmarcado, nunca entra a la cola.
    if (filterSub) {
      final String? esub = e.subGenreId;
      if (esub != null &&
          esub.isNotEmpty &&
          !isHiddenFallbackSub(esub) &&
          !allow.contains(esub)) {
        continue;
      }
    }
    // 3.2.58: ademas de la estacion que la busco, el nombre no puede ser de
    // OTRO genero segun el clasificador (Gabriel pt687u: no mezclar generos).
    final TrackGenre? realG = _descubreNameGenre(e.file);
    final String? real = realG?.stationId;
    if (real != null && real != station && universalStation(station) != null) {
      continue;
    }
    if (filterSub &&
        realG != null &&
        realG.stationId == station &&
        realG.subGenreId != null &&
        !isHiddenFallbackSub(realG.subGenreId!) &&
        !allow.contains(realG.subGenreId)) {
      continue;
    }
    out.add(e.file);
  }
  return out;
}

TrackGenre? _descubreNameGenre(String path) {
  try {
    final TrackGenre g = TrackGenreClassifier.classify(path);
    return g.known ? g : null;
  } catch (_) {
    return null;
  }
}

/// 3.2.58: las nuevas de la bandeja que llegaron despues de [before] (ids ya
/// conocidos) y que el curador busco para la estacion [key]. Una busqueda
/// ajena (la diaria, otra estacion) que termine en medio no entra a la cola.
List<String> stationFreshArrivals(
  Set<String> before,
  Iterable<CuratorEntry> pending,
  String key, {
  Iterable<String>? allowedSubs,
  bool Function(String path)? exists,
}) {
  final bool Function(String) ok = exists ?? (String p) => File(p).existsSync();
  final Set<String>? allow = allowedSubs == null
      ? null
      : <String>{
          for (final String s in allowedSubs)
            if (!isHiddenFallbackSub(s)) s,
        };
  final bool filterSub = allow != null && allow.isNotEmpty;
  final List<String> out = <String>[];
  for (final CuratorEntry e in pending) {
    if (before.contains(e.id) || e.stationId != key || !ok(e.file)) continue;
    if (filterSub) {
      final String? esub = e.subGenreId;
      if (esub != null &&
          esub.isNotEmpty &&
          !isHiddenFallbackSub(esub) &&
          !allow.contains(esub)) {
        continue;
      }
      final TrackGenre? realG = _descubreNameGenre(e.file);
      if (realG != null &&
          realG.stationId == key &&
          realG.subGenreId != null &&
          !isHiddenFallbackSub(realG.subGenreId!) &&
          !allow.contains(realG.subGenreId)) {
        continue;
      }
    }
    out.add(e.file);
  }
  return out;
}

String genreSessionsPath() =>
    debugStationSessionsPath ??
    migrateBrandFile(sessionDir(), kOldGenreSessionsName, kGenreSessionsName);

/// Lo que suena en Live DJ (pista, segundo y cola restante).
class StationLive {
  const StationLive(this.current, this.positionMs, this.queue);
  final String? current;
  final int positionMs;
  final List<String> queue;
}

/// Datos del modal de reingreso: "Estabas escuchando ...".
class StationResumeInfo {
  const StationResumeInfo(
    this.key,
    this.title,
    this.trackPath,
    this.positionMs,
  );
  final String key;
  final String title;
  final String trackPath;
  final int positionMs;

  String get trackTitle => stationTrackTitle(trackPath);
  String get clock => stationClock(positionMs);
}

/// isClassicFolderView: false (por defecto al abrir) = Hub Smart Vibe;
/// true = arbol de carpetas tradicional. No se guarda: cada arranque abre
/// en Smart Vibe.
final liveDjClassicFolderViewProvider = StateProvider<bool>((ref) => false);

/// PENDIENTE-2A (Gabriel pt24u): origen de la cola agotada en Automix.
enum AutomixQueueEndKind { genre, folder }

/// PENDIENTE-2A: marcador de fin de cola en Automix (para que 2B abra el
/// dialogo una sola vez y [VibeHubNotifier.rearmAutomixQueue] rearme con nuevo
/// barajado).
class AutomixQueueEnd {
  const AutomixQueueEnd({
    required this.kind,
    required this.target,
    this.subGenres = const <String>[],
    required this.seq,
  });

  final AutomixQueueEndKind kind;

  /// Clave de estacion (p. ej. 'rock', 'similar') o ruta de carpeta madre.
  final String target;

  /// Sub-generos activos (solo cuando [kind] == [AutomixQueueEndKind.genre]).
  final List<String> subGenres;

  /// Secuencia monotona para distinguir fines de cola sucesivos.
  final int seq;
}

class VibeHubState {
  const VibeHubState({
    this.genres = const <VibeGenre>[],
    this.stations = const <GenreStation>[],
    this.activeStation,
    this.checked = const <String>{},
    this.loading = false,
    this.busy = false,
    this.message,
    this.discoveryOn = false,
    this.fiestaMode = false,
    this.listenTab = kListenTabGenres,
    this.folderMessage,
    this.folderBrowse,
    this.radioInternet = true,
    this.fiestaDance = FiestaDanceMode.auto,
    this.automixEnd,
    this.includeDownloads = false,
    this.extraMusicRoots = const <String>[],
  });

  /// LOOSE-1a: incluir la carpeta Descargas del sistema (`vibeHub`).
  final bool includeDownloads;

  /// LOOSE-1a: otras carpetas de musica fuera de la biblioteca.
  final List<String> extraMusicRoots;

  /// 3.2.47: filtro bailable del Modo Fiesta (Auto | Manual | Todas). Se
  /// guarda en `vibeHub.fiestaDance`. Automix y Radio no lo usan.
  final FiestaDanceMode fiestaDance;

  /// DIF-79: el boton Lenta sirve (Todas no aplica marcas).
  bool get fiestaBansApply => fiestaDance != FiestaDanceMode.todas;

  /// 3.2.46: origen de la Radio: true = tambien nuevas de internet (curador,
  /// del genero que suena); false = solo mi biblioteca. Se guarda.
  final bool radioInternet;

  final List<VibeGenre> genres;

  /// 3.2.44: pestana del panel izquierdo: Por generos o Por carpetas.
  final String listenTab;

  /// 3.2.44 Por carpetas: aviso cuando la cola se acabo.
  final String? folderMessage;

  /// PENDIENTE-2A: fin de cola en Automix (null = no aplica o ya consumido).
  final AutomixQueueEnd? automixEnd;

  /// 3.2.44 Por carpetas: carpeta abierta en el navegador (null = ReGenial).
  final String? folderBrowse;

  /// 3.2.29 Modo Fiesta: una estacion con 2 o mas generos (Bailables,
  /// Tropical...) suena con su cola COMPLETA y los generos intercalados
  /// (2026-12-09: sin sets de 8), con su lista persistente sin repetir.
  /// Se guarda en el estado del modo (`vibeHub.fiesta`).
  final bool fiestaMode;

  /// 3.1.72: 🔥 RADIO DESCUBRIMIENTO (AUTO-NUEVAS). Apagada: solo la
  /// biblioteca local. Encendida: intercala en la cola de la estacion activa
  /// temas nuevos del curador, tocados desde su bandeja (fuera de la
  /// biblioteca); solo entran a la biblioteca con Aceptar.
  final bool discoveryOn;

  /// 3.1.61 Macro-generos (estaciones) armados desde [genres].
  final List<GenreStation> stations;

  /// Estacion que suena (clave del JSON de sesiones).
  final String? activeStation;

  /// Nombres de categoria marcados (se guardan en el estado de modo).
  final Set<String> checked;
  final bool loading;
  final bool busy;
  final String? message;

  VibeHubState copyWith({
    List<VibeGenre>? genres,
    List<GenreStation>? stations,
    String? activeStation,
    Set<String>? checked,
    bool? loading,
    bool? busy,
    String? message,
    bool clearMessage = false,
    bool? discoveryOn,
    bool? fiestaMode,
    String? listenTab,
    String? folderMessage,
    bool clearFolderMessage = false,
    String? folderBrowse,
    bool clearFolderBrowse = false,
    bool? radioInternet,
    FiestaDanceMode? fiestaDance,
    AutomixQueueEnd? automixEnd,
    bool clearAutomixEnd = false,
    bool? includeDownloads,
    List<String>? extraMusicRoots,
  }) => VibeHubState(
    includeDownloads: includeDownloads ?? this.includeDownloads,
    extraMusicRoots: extraMusicRoots ?? this.extraMusicRoots,
    radioInternet: radioInternet ?? this.radioInternet,
    fiestaDance: fiestaDance ?? this.fiestaDance,
    genres: genres ?? this.genres,
    stations: stations ?? this.stations,
    activeStation: activeStation ?? this.activeStation,
    checked: checked ?? this.checked,
    loading: loading ?? this.loading,
    busy: busy ?? this.busy,
    message: clearMessage ? null : (message ?? this.message),
    discoveryOn: discoveryOn ?? this.discoveryOn,
    fiestaMode: fiestaMode ?? this.fiestaMode,
    listenTab: listenTab ?? this.listenTab,
    folderMessage: clearFolderMessage
        ? null
        : (folderMessage ?? this.folderMessage),
    folderBrowse: clearFolderBrowse
        ? null
        : (folderBrowse ?? this.folderBrowse),
    automixEnd: clearAutomixEnd ? null : (automixEnd ?? this.automixEnd),
  );
}

/// 3.1.70: cada cuantos segundos se guarda el segundo de la estacion.
const int kStationSaveEverySec = 5;

/// 3.2.31: las pruebas capturan la traza de cambios de estacion.
@visibleForTesting
void Function(String msg)? debugStationTrace;

/// 3.2.31: cada cambio de estacion queda en gatomix_livedj_trace.txt con su
/// origen (quien llamo), para cazar cualquier cambio "fantasma".
void _stationTrace(String msg) {
  final void Function(String)? h = debugStationTrace;
  if (h != null) {
    h(msg);
    return;
  }
  // Las pruebas no ensucian la traza real de %TEMP%.
  if (Platform.environment.containsKey('FLUTTER_TEST')) return;
  djTrace(msg);
}

final RegExp _callerRe = RegExp(r'\((?:package:[^/]+/)?([^()]+?:\d+)');

/// 3.2.31: hasta 3 llamadores fuera de este archivo (origen del cambio).
String stationCallers(StackTrace st) {
  final List<String> out = <String>[];
  for (final String l in st.toString().split('\n')) {
    final RegExpMatch? m = _callerRe.firstMatch(l);
    if (m == null) continue;
    final String f = m.group(1)!;
    if (f.contains('vibe_hub_provider.dart') || f.startsWith('dart:')) continue;
    out.add(f.split('/').last);
    if (out.length == 3) break;
  }
  return out.isEmpty ? '?' : out.join('<');
}

class VibeHubNotifier extends Notifier<VibeHubState> {
  String _path() => debugVibeHubStatePath ?? automixStatePath();

  @override
  VibeHubState build() {
    final Set<String> checked = <String>{};
    bool fiesta = false;
    String tab = kListenTabGenres;
    bool internet = true;
    FiestaDanceMode dance = FiestaDanceMode.auto;
    bool includeDl = false;
    List<String> extraRoots = const <String>[];
    try {
      final Object? v = readModeDoc(_path())['vibeHub'];
      if (v is Map && v['fiesta'] == true) fiesta = true;
      if (v is Map && v['internet'] == false) internet = false;
      if (v is Map) dance = fiestaDanceModeFrom(v['fiestaDance']);
      final Object? ft = v is Map ? v['fiestaTheme'] : null;
      if (ft is Map && ft['key'] is String && ft['subs'] is List) {
        _fiestaTheme = (
          key: ft['key'] as String,
          subs: List<String>.unmodifiable(<String>[
            for (final Object? x in ft['subs'] as List)
              if (x is String) x,
          ]),
        );
      }
      if (v is Map) tab = listenTabOf(v['tab']);
      if (v is Map && v['includeDownloads'] == true) includeDl = true;
      if (v is Map && v['extraMusicRoots'] is List) {
        extraRoots = List<String>.unmodifiable(<String>[
          for (final Object? x in v['extraMusicRoots'] as List)
            if (x is String && x.isNotEmpty) x,
        ]);
      }
      if (v is Map && v['checked'] is List) {
        for (final Object? g in v['checked'] as List) {
          if (g is String && g.isNotEmpty) checked.add(g);
        }
      }
    } catch (_) {}
    if (checked.isEmpty) {
      final String? a = ref.read(vibeProvider).active;
      if (a != null && a.isNotEmpty) checked.add(a);
    }
    // 3.2.44: un Modo Fiesta guardado solo vale si el modo de Dj guardado
    // es Fiesta (Radio y Automix lo ignoran).
    if (fiesta) {
      try {
        final String? up = djUiPath();
        if (up != null &&
            File(up).existsSync() &&
            readDjUi(up).mode != DjMode.fiesta) {
          fiesta = false;
        }
      } catch (_) {}
    }
    // 3.2.57: fuera de Radio la cola de Live DJ no guarda nuevas de DESCUBRE.
    // Se registra en un microtask: el motor de Live DJ no se crea dentro del
    // build del Hub. Bajo `flutter test` solo si la prueba lo enciende.
    if (!Platform.environment.containsKey('FLUTTER_TEST') ||
        debugDescubreQueueWatch) {
      scheduleMicrotask(_watchDescubreQueue);
    }
    _disposed = false;
    ref.onDispose(() {
      _disposed = true;
      _classifyGen++;
    });
    // #11A: la sesion restaurada de Live DJ anota progreso y se rellena
    // aunque no pase por _startPlan (tambien en iPhone, sin aviso de inicio).
    if (!Platform.environment.containsKey('FLUTTER_TEST')) {
      scheduleMicrotask(() => unawaited(_armResumeTracker()));
    }
    // LOOSE-3b: accion Cambiar genero de pistas sueltas para Radio (puerto core).
    LooseGenreActionPort.register(
      (p, c) {
        // LOOSE-3d: sin pista suelta, el slot es solo el child (null si no
        // hay DESCUBRE): RadioScreen no monta radio-track-actions (0 dp).
        if (p == null || p.isEmpty || !isLooseTrack(p)) return c;
        return LooseChangeGenreAction(path: p, child: c);
      },
    );
    // #22: inyectar pistas aceptadas por 1-toque diferido en la estacion activa.
    RadioOneTapPort.registerInjectAccepted((String st, String sub, String p) {
      if (!_disposed) injectAccepted(st, sub, p);
    });
    return VibeHubState(
      checked: checked,
      fiestaMode: fiesta,
      listenTab: tab,
      folderBrowse: _folder.browse,
      radioInternet: internet,
      fiestaDance: dance,
      includeDownloads: includeDl,
      extraMusicRoots: extraRoots,
    );
  }

  // ---- 3.2.44 Por carpetas y subcarpetas con sub-genero propio ----

  /// Padre -> (subcarpeta relativa -> canciones) separadas por sub-genero.
  Map<String, Map<String, int>> _split = const <String, Map<String, int>>{};

  FolderListenSession? _folderCache;

  FolderListenSession get _folder {
    final FolderListenSession? c = _folderCache;
    if (c != null) return c;
    final String? p = folderListenPath();
    return _folderCache = p == null
        ? const FolderListenSession()
        : FolderListenSession.read(p);
  }

  Future<void> _folderWrite = Future<void>.value();

  Future<void> _saveFolder(FolderListenSession f) {
    _folderCache = f;
    final String? p = folderListenPath();
    if (p == null) return Future<void>.value();
    _folderWrite = _folderWrite
        .catchError((Object _) {})
        .then((_) => f.write(p))
        .catchError((Object _) {});
    return _folderWrite;
  }

  /// true mientras suena una carpeta de Por carpetas.
  bool _folderListening = false;
  bool _folderTracking = false;
  int _folderSaveMs = -1;

  /// Carpetas (nombre, canciones) de la biblioteca con las subcarpetas
  /// separadas como entradas propias.
  List<MapEntry<String, int>> _libraryEntries(List<VibeGenre> genres) =>
      stationLibraryEntries(<MapEntry<String, int>>[
        for (final VibeGenre g in genres)
          MapEntry<String, int>(g.name, g.count),
      ], _split);

  /// 3.1.67: canciones de carpetas genericas clasificadas una a una.
  TrackGenreBuckets _virtual = TrackGenreBuckets();

  /// 3.1.67: sube con cada estacion elegida; un auto-arranque del curador
  /// viejo no pisa una eleccion nueva.
  int _playEpoch = 0;

  /// 3.2.58: estacion que Live DJ rechazo por una mezcla en curso; entra
  /// sola al volver a sonar (ver [notePendingLive]). Vale solo mientras
  /// [_playEpoch] no cambie (otra eleccion la cancela).
  ({String key, List<String> subs, int epoch})? _pendingStation;
  bool _pendingWatch = false;

  void _dropPendingStation(String why) {
    _pendingTimer?.cancel();
    _pendingTimer = null;
    if (_pendingStation == null) return;
    _stationTrace('ESTACION pendiente ${_pendingStation!.key} cancelada: $why');
    _pendingStation = null;
  }

  Timer? _pendingTimer;
  int _pendingTries = 0;
  bool _pendingRetrying = false;
  bool _pendingDisposeHooked = false;

  /// Pista y si suena, sin tocar el motor en pruebas.
  (String?, bool) _liveNow() {
    final StationLive? fake = debugStationLive?.call();
    if (debugStationPlay != null || fake != null) {
      return (fake?.current, fake?.current != null);
    }
    final LiveDjState s = ref.read(liveDjProvider);
    return (s.currentTrackPath, s.isPlaying);
  }

  /// 3.2.58: Live DJ solo espera 30 s a que acabe un cruce y un cruce dura
  /// mas; la pista actual ya cambio al empezar, asi que al acabar no hay
  /// ningun evento. Mientras haya una estacion pendiente se reintenta cada
  /// [kPendingRetryEvery] (hasta [kPendingRetryMax] veces).
  void _schedulePendingRetry() {
    _pendingTimer?.cancel();
    _pendingTimer = null;
    if (_pendingStation == null || _pendingTries >= kPendingRetryMax) return;
    if (!_pendingDisposeHooked) {
      _pendingDisposeHooked = true;
      ref.onDispose(() => _pendingTimer?.cancel());
    }
    _pendingTimer = Timer(debugPendingRetryEvery ?? kPendingRetryEvery, () {
      _pendingTimer = null;
      final ({String key, List<String> subs, int epoch})? p = _pendingStation;
      if (p == null) return;
      if (p.epoch != _playEpoch) {
        _dropPendingStation('otra eleccion');
        return;
      }
      final (String? cur, bool playing) = _liveNow();
      if (cur == null) {
        _dropPendingStation('musica parada');
        return;
      }
      if (!playing || state.busy || _loading) {
        _pendingTries++;
        _schedulePendingRetry();
        return;
      }
      unawaited(
        notePendingLive(current: cur, playing: playing).then((int n) {
          // Rechazada otra vez: playStation ya la dejo pendiente y cuenta.
          if (n == 0 && _pendingStation != null && _pendingTimer == null) {
            _pendingTries++;
            _schedulePendingRetry();
          }
        }).catchError((Object _) {}),
      );
    });
  }

  /// Escucha publica de Live DJ (pista y play/pausa) para el reintento.
  void _ensurePendingWatch() {
    if (_pendingWatch || debugStationPlay != null) return;
    _pendingWatch = true;
    ref.listen<(String?, bool)>(
      liveDjProvider.select(
        (LiveDjState s) => (s.currentTrackPath, s.isPlaying),
      ),
      ((String?, bool)? prev, (String?, bool) next) {
        if (_pendingStation == null) return;
        unawaited(
          notePendingLive(
            current: next.$1,
            playing: next.$2,
          ).catchError((Object _) => 0),
        );
      },
    );
  }

  /// Similitud C7: semilla de la estacion parecida (solo en memoria).
  String? _similarSeed;

  /// Lee las categorias de la raiz (sin bloquear la UI: listado async).
  Future<void> refresh() async {
    if (state.loading) return;
    state = state.copyWith(loading: true, clearMessage: true);
    final Completer<void> done = _libraryLoad = Completer<void>();
    try {
      List<VibeGenre> genres = const <VibeGenre>[];
      _scanFailed = false;
      try {
        genres = await (debugVibeHubScan ?? scanVibeGenres)(vibeMusicRoot());
      } catch (_) {
        _scanFailed = true;
      }
      await _applyGenres(
        genres,
        vibeMusicRoot(),
        classify: debugVibeHubScan == null,
      );
    } finally {
      _endLibraryLoad(done);
    }
  }

  /// #11A: carga de la biblioteca en curso (refresh o adoptGenres).
  Completer<void>? _libraryLoad;
  bool _scanFailed = false;

  void _endLibraryLoad(Completer<void> done) {
    if (identical(_libraryLoad, done)) _libraryLoad = null;
    done.complete();
  }

  /// #11A: espera la carga en curso antes de armar el pool de una estacion.
  Future<void> _awaitLibrary() async {
    final Completer<void>? c = _libraryLoad;
    if (c != null) await c.future;
  }

  /// #11A: pistas sueltas aun en la fase 2 de clasificacion.
  Set<String> _phase2Pending = const <String>{};

  /// #11A: la biblioteca no quedo cargada del todo.
  bool get _libraryIncomplete =>
      debugStationCollect == null &&
      (_libraryLoad != null || state.loading || _scanFailed);

  bool _disposed = false;
  int _classifyGen = 0;
  Future<void> _loosePhase2 = Future<void>.value();

  /// LOOSE-2c Solo pruebas: espera la fase 2 en segundo plano.
  @visibleForTesting
  Future<void> get looseClassifySettled => _loosePhase2;

  /// 3.1.67: el arranque ya escaneo la biblioteca: el Hub la reusa y no
  /// vuelve a recorrer el disco antes de sonar.
  Future<void> adoptGenres(List<VibeGenre> genres, {String? root}) async {
    state = state.copyWith(loading: true, clearMessage: true);
    final Completer<void> done = _libraryLoad = Completer<void>();
    _scanFailed = false;
    try {
      await _applyGenres(
        genres,
        root ?? vibeMusicRoot(),
        classify: true,
        deferDiscogs: true,
      );
    } finally {
      _endLibraryLoad(done);
    }
  }

  Future<void> _applyGenres(
    List<VibeGenre> genres,
    String root, {
    required bool classify,
    bool deferDiscogs = false,
  }) async {
    final int gen = ++_classifyGen;
    TrackGenreBuckets virt = TrackGenreBuckets();
    ({List<String> paths, List<String> pending})? phase2;
    if (classify) {
      try {
        final res = await _classifyLoose(
          root,
          genres,
          deferDiscogs: deferDiscogs,
        );
        virt = res.buckets;
        phase2 = res.phase2;
      } catch (_) {}
    }
    if (_disposed || _classifyGen != gen) return;
    _virtual = virt;
    // 3.2.44: subcarpetas con sub-genero propio (New Wave y Punk -> Punk).
    Map<String, Map<String, int>> split = const <String, Map<String, int>>{};
    final Map<String, Map<String, int>>? dbgSplit = debugStationSplit;
    if (dbgSplit != null) {
      split = dbgSplit;
    } else if (classify) {
      try {
        split = await scanStationSplit(root, genres);
      } catch (_) {}
    }
    if (_disposed || _classifyGen != gen) return;
    _split = split;
    final Set<String> names = <String>{
      for (final VibeGenre g in genres) g.name.toLowerCase(),
    };
    state = state.copyWith(
      genres: genres,
      stations: groupStations(_libraryEntries(genres), extra: virt.counts()),
      checked: <String>{
        for (final String c in state.checked)
          if (names.contains(c.toLowerCase())) c,
      },
      loading: false,
    );
    if (phase2 != null) {
      final Future<void> f = _runLoosePhase2(
        gen,
        root,
        genres,
        phase2.paths,
        phase2.pending,
      );
      _loosePhase2 = f;
      final Set<String> pend = _phase2Pending = <String>{
        for (final String p in phase2.paths) stationPathKey(p),
      };
      unawaited(
        f.whenComplete(() {
          if (identical(_phase2Pending, pend)) {
            _phase2Pending = const <String>{};
          }
        }),
      );
    }
  }

  /// 3.1.67: canciones de carpetas sin genero en el nombre (Descargas, Mix,
  /// raices canonicas `<Estacion>/`) y sueltas en la raiz, clasificadas una
  /// a una con el indice rapido (solo las nuevas pasan por la cascada).
  /// Solo lectura de la biblioteca: el indice vive en la carpeta de datos.
  Future<
    ({
      TrackGenreBuckets buckets,
      ({List<String> paths, List<String> pending})? phase2,
    })
  >
  _classifyLoose(
    String root,
    List<VibeGenre> genres, {
    bool deferDiscogs = false,
  }) async {
    final String sep = Platform.pathSeparator;
    final List<String> paths = <String>[];
    Future<void> walk(Directory d, bool deep) async {
      if (!await d.exists()) return;
      try {
        await for (final FileSystemEntity f in d.list(
          recursive: deep,
          followLinks: false,
        )) {
          if (f is! File || !musicPickerShowsFile(f.path)) continue;
          if (musicPickerTechFolder(f.parent.path)) continue;
          paths.add(f.path);
        }
      } catch (_) {}
    }

    for (final VibeGenre g in genres) {
      if (stationSubOf(g.name) != null) continue;
      if (stationFold(g.name).contains('karaoke')) continue;
      await walk(Directory('$root$sep${g.name}'), true);
    }
    await walk(Directory(root), false);
    // LOOSE-1a: raices extra (Descargas del sistema y extraMusicRoots),
    // recursivas, con filtro de tamano solo aqui. Solo lectura.
    final List<String> extraRoots = <String>[
      if (state.includeDownloads)
        if (systemDownloadsDir() case final String d) d,
      ...state.extraMusicRoots,
    ];
    if (extraRoots.isNotEmpty) {
      final String rootKey = stationPathKey(root);
      final Set<String> seen = <String>{
        for (final String p in paths) stationPathKey(p),
      };
      final Set<String> rootsSeen = <String>{};
      final int minBytes = debugExtraRootMinBytes ?? kExtraRootMinBytes;
      Future<void> walkExtra(Directory d) async {
        final List<FileSystemEntity> kids;
        try {
          if (!await d.exists()) return;
          kids = await d.list(followLinks: false).toList();
        } catch (_) {
          return;
        }
        for (final FileSystemEntity f in kids) {
          if (f is Directory) {
            await walkExtra(f);
            continue;
          }
          if (f is! File || !musicPickerShowsFile(f.path)) continue;
          if (!seen.add(stationPathKey(f.path))) continue;
          try {
            if (await f.length() < minBytes) continue;
          } catch (_) {
            continue;
          }
          paths.add(f.path);
        }
      }

      for (final String e in extraRoots) {
        if (e.trim().isEmpty) continue;
        final String k = stationPathKey(e).replaceAll(RegExp(r'/$'), '');
        if (k == rootKey || k.startsWith('$rootKey/')) continue;
        if (!rootsSeen.add(k)) continue;
        await walkExtra(Directory(e));
      }
    }
    if (paths.isEmpty) return (buckets: TrackGenreBuckets(), phase2: null);
    paths.sort();
    final TrackGenreIndex idx = TrackGenreIndex.read(trackGenreIndexPath());
    // LOOSE-2b: Discogs solo si hay sueltos pendientes (sin entrada vigente
    // en el indice, igual que decide classifyTracks). Si no, ni se carga el
    // asset ni se leen cabeceras ID3.
    final List<String> pending = <String>[];
    for (final String p in paths) {
      int mt = 0;
      try {
        mt = (await File(p).stat()).modified.millisecondsSinceEpoch;
      } catch (_) {}
      if (idx.lookup(p, mt) == null) pending.add(p);
    }
    // LOOSE-2c: fase base inmediata sin esperar Discogs ni ID3.
    if (deferDiscogs && pending.isNotEmpty) {
      final TrackGenreBuckets b = await classifyTracks(
        paths,
        root: root,
        index: idx,
        bpmOf: (String p) => TrackTags.peek(p)?.bpm ?? 0,
      );
      _dropUnknownExtra(b, root);
      return (buckets: b, phase2: (paths: paths, pending: pending));
    }
    DiscogsArtistIndex? discogs;
    final Map<String, String> id3Artist = <String, String>{};
    final Map<String, String> id3Title = <String, String>{};
    if (pending.isNotEmpty) {
      discogs = await _loadDiscogsIndex();
      if (discogs != null) {
        for (final String p in pending) {
          try {
            final n = await loadId3TitleArtist(p);
            if (n.artist.trim().isNotEmpty) id3Artist[p] = n.artist.trim();
            if (n.title.trim().isNotEmpty) id3Title[p] = n.title.trim();
          } catch (_) {}
        }
      }
    }
    final TrackGenreBuckets b = await classifyTracks(
      paths,
      root: root,
      index: idx,
      bpmOf: (String p) => TrackTags.peek(p)?.bpm ?? 0,
      discogsLookup: discogs?.lookup,
      id3ArtistOf: discogs == null ? null : (String p) => id3Artist[p],
      id3TitleOf: discogs == null ? null : (String p) => id3Title[p],
    );
    _dropUnknownExtra(b, root);
    if (idx.dirty) {
      try {
        await idx.write();
      } catch (_) {}
    }
    return (buckets: b, phase2: null);
  }

  /// De Descargas y raices extra solo entran canciones con genero especifico;
  /// las pistas sin clasificar (unknown) fuera de la biblioteca raiz se omiten.
  void _dropUnknownExtra(TrackGenreBuckets b, String root) {
    final String rootKey = stationPathKey(root).replaceAll(RegExp(r'/$'), '');
    final String prefix = '$rootKey/';
    b.unknown.removeWhere(
      (String p) => !stationPathKey(p).startsWith(prefix),
    );
  }

  /// LOOSE-2c: fase 2 en segundo plano (Discogs + ID3), protegida por
  /// generacion/dispose y sin pisar generos manual:true.
  Future<void> _runLoosePhase2(
    int gen,
    String root,
    List<VibeGenre> genres,
    List<String> paths,
    List<String> pending,
  ) async {
    try {
      if (_disposed || _classifyGen != gen) return;
      final DiscogsArtistIndex? discogs = await _loadDiscogsIndex();
      if (_disposed || _classifyGen != gen) return;
      final Map<String, String> id3Artist = <String, String>{};
      final Map<String, String> id3Title = <String, String>{};
      if (discogs != null) {
        for (final String p in pending) {
          try {
            final n = await loadId3TitleArtist(p);
            if (_disposed || _classifyGen != gen) return;
            if (n.artist.trim().isNotEmpty) id3Artist[p] = n.artist.trim();
            if (n.title.trim().isNotEmpty) id3Title[p] = n.title.trim();
          } catch (_) {}
        }
      }
      if (_disposed || _classifyGen != gen) return;
      final TrackGenreIndex idx = TrackGenreIndex.read(trackGenreIndexPath());
      // LOOSE-2c-FIX-B: copia de lo leido al inicio, para detectar despues
      // que entradas cambiaron en disco mientras corria la fase 2.
      final TrackGenreIndex initial = TrackGenreIndex.read(
        trackGenreIndexPath(),
      );
      final TrackGenreBuckets b = await classifyTracks(
        paths,
        root: root,
        index: idx,
        bpmOf: (String p) => TrackTags.peek(p)?.bpm ?? 0,
        discogsLookup: discogs?.lookup,
        id3ArtistOf: discogs == null ? null : (String p) => id3Artist[p],
        id3TitleOf: discogs == null ? null : (String p) => id3Title[p],
      );
      if (_disposed || _classifyGen != gen) return;
      final TrackGenreIndex latest = TrackGenreIndex.read(
        trackGenreIndexPath(),
      );
      for (final String p in paths) {
        if (!latest.isManual(p)) continue;
        final TrackGenre? manual = latest.lookup(p, 0);
        if (manual == null) continue;
        b.movePath(p, manual);
        idx.put(p, 0, manual, manual: true);
      }
      // LOOSE-2c-FIX-B: justo antes de escribir, releer el indice fresco y
      // escribir sobre el: se conservan las entradas manual:true y cualquier
      // otra escritura que llego al disco despues de la lectura inicial; el
      // resultado de la fase 2 solo se aplica a las pistas que nadie cambio.
      if (_disposed || _classifyGen != gen) return;
      final TrackGenreIndex fresh = TrackGenreIndex.read(
        trackGenreIndexPath(),
      );
      bool sameGenre(TrackGenre? x, TrackGenre? y) =>
          x == null || y == null
          ? x == null && y == null
          : x.stationId == y.stationId &&
                x.subGenreId == y.subGenreId &&
                x.level == y.level;
      for (final String p in paths) {
        if (fresh.isManual(p)) {
          final TrackGenre? manual = fresh.lookup(p, 0);
          if (manual != null) b.movePath(p, manual);
          continue;
        }
        int mt = 0;
        try {
          mt = File(p).statSync().modified.millisecondsSinceEpoch;
        } catch (_) {}
        final TrackGenre? onDisk = fresh.lookup(p, mt);
        if (fresh.isManual(p) != initial.isManual(p) ||
            !sameGenre(onDisk, initial.lookup(p, mt))) {
          // Escritura concurrente no manual: se deja intacta.
          if (onDisk != null) b.movePath(p, onDisk);
          continue;
        }
        final TrackGenre? computed = idx.lookup(p, mt) ?? idx.lookup(p, 0);
        if (computed != null && !sameGenre(computed, onDisk)) {
          fresh.put(p, mt, computed);
        }
      }
      if (fresh.dirty) {
        try {
          await fresh.write();
        } catch (_) {}
      }
      if (_disposed || _classifyGen != gen) return;
      _dropUnknownExtra(b, root);
      _virtual = b;
      state = state.copyWith(
        stations: groupStations(_libraryEntries(genres), extra: b.counts()),
      );
    } catch (_) {}
  }

  Future<void> toggle(String genre) async {
    final Set<String> next = Set<String>.from(state.checked);
    if (!next.remove(genre)) next.add(genre);
    state = state.copyWith(checked: next, clearMessage: true);
    await _save();
  }

  Future<void> setAll(bool on) async {
    state = state.copyWith(
      checked: on
          ? <String>{for (final VibeGenre g in state.genres) g.name}
          : <String>{},
      clearMessage: true,
    );
    await _save();
  }

  Future<void> _save() async {
    try {
      await patchModeDoc(_path(), <String, dynamic>{
        'vibeHub': <String, dynamic>{
          'checked': (state.checked.toList()..sort()),
          'fiesta': state.fiestaMode,
          'tab': state.listenTab,
          'internet': state.radioInternet,
          'fiestaDance': state.fiestaDance.name,
          'includeDownloads': state.includeDownloads,
          'extraMusicRoots': state.extraMusicRoots,
          if (_fiestaTheme != null)
            'fiestaTheme': <String, dynamic>{
              'key': _fiestaTheme!.key,
              'subs': _fiestaTheme!.subs,
            },
        },
      });
    } catch (_) {}
  }

  /// Pistas de las categorias marcadas, en orden de ruta. Solo lectura.
  Future<List<File>> collect() => _collectFrom(state.checked);

  Future<List<File>> _collectFrom(Iterable<String> genres) async {
    final String root = vibeMusicRoot();
    final List<File> out = <File>[];
    for (final String g in (genres.toList()..sort())) {
      final Directory d = Directory('$root${Platform.pathSeparator}$g');
      if (!await d.exists()) continue;
      try {
        await for (final FileSystemEntity f in d.list(
          recursive: true,
          followLinks: false,
        )) {
          if (f is! File || !musicPickerShowsFile(f.path)) continue;
          if (musicPickerTechFolder(f.parent.path)) continue;
          out.add(f);
        }
      } catch (_) {}
    }
    out.sort((File a, File b) => a.path.compareTo(b.path));
    return out;
  }

  /// Carga las categorias marcadas en la cola de Live DJ, aplica el Shuffle
  /// armonico existente y arranca si no habia nada sonando.
  Future<int> play() async {
    if (state.busy || state.checked.isEmpty) return 0;
    _dropPendingStation('play de lo marcado');
    state = state.copyWith(busy: true, clearMessage: true);
    int n = 0;
    try {
      final List<File> files = await collect();
      n = files.length;
      if (files.isEmpty) {
        state = state.copyWith(message: 'Sin canciones en lo marcado');
        return 0;
      }
      final Future<void> Function(List<File>)? hook = debugVibeHubPlay;
      if (hook != null) {
        await hook(files);
      } else {
        final LiveDjNotifier dj = ref.read(liveDjProvider.notifier);
        dj.addAllTracks(files);
        // Primero arranca (si no sonaba nada) y luego el Shuffle armonico,
        // que ancla el orden a la pista que suena.
        if (ref.read(liveDjProvider).currentTrackPath == null) {
          await dj.togglePlayPause();
        }
        if (ref.read(liveDjProvider).mixStrategy ==
            LiveDjMixStrategy.sequential) {
          dj.shuffleQueue();
        }
      }
      state = state.copyWith(message: '$n canciones en la cola');
    } finally {
      state = state.copyWith(busy: false);
    }
    return n;
  }

  // ---- 3.1.61 Estaciones con sesion persistente por genero ----

  GenreSessionDoc? _doc;
  Future<void> _write = Future<void>.value();
  Future<void> _noteWrite = Future<void>.value();
  bool _tracking = false;
  bool _loading = false;

  // 3.2.6: el progreso de cada estacion vive en persistent_lists.json
  // (genre:<estacion>, lista completa). gatomix_genre_sessions.json queda
  // como puente: vistos y estacion elegida, espejo para versiones viejas y
  // migracion de lectura cuando la lista aun no existe.
  PersistentLists? _listsView;

  PersistentLists get _lists => _listsView ??= PersistentLists(
    PersistentListsStore.at(persistentListsPathNear(genreSessionsPath())),
    kPersistentSpaceLiveDj,
  );

  GenreSessionDoc get _stationsDoc => _doc ??= _readStations();

  GenreSessionDoc _readStations() {
    final GenreSessionDoc d = GenreSessionDoc.read(genreSessionsPath());
    for (final MapEntry<String, PersistentList> e in _lists.lists.entries) {
      if (!e.key.startsWith('genre:')) continue;
      final Object? st = e.value.meta['station'];
      if (st is! String || st.isEmpty) continue;
      d.stations[st] = stationFromPersistent(e.value, base: d.stations[st]);
    }
    return d;
  }

  /// Guarda [key] (o la activa) en su lista completa y el espejo viejo. La
  /// sesion en memoria queda igual a la lista (pendientes conservadas).
  Future<void> _saveStations([String? key]) {
    final GenreSessionDoc d = _stationsDoc;
    final String path = genreSessionsPath();
    final PersistentLists lists = _lists;
    final String? k = key ?? d.active;
    final GenreSession? s = k == null ? null : d.stations[k];
    if (k != null && s != null) {
      final PersistentList l = lists.upsertStation(k, s);
      d.stations[k] = stationFromPersistent(l, base: s);
    }
    _write = _write.catchError((_) {}).then((_) async {
      await d.write(path);
      await lists.flush();
    });
    return _write;
  }

  /// 3.2.6: la estacion solo anota progreso si la lista activa de Live DJ
  /// es la suya (una carpeta activa no la contamina).
  bool _stationTracked(String key) {
    final String? a = _lists.activeKey;
    return a == null || a == persistentGenreKey(key);
  }

  /// 3.2.6: lista persistente activa de Live DJ (`genre:` o `folder:`).
  String? get activePersistentListKey => _lists.activeKey;

  /// 3.2.6: reinicio intencional de la lista activa (boton en 3.2.7): borra
  /// solo esa clave; la estacion conserva sus vistos y el siguiente Play
  /// arma un orden nuevo.
  Future<bool> resetActivePersistentList() async {
    final PersistentLists lists = _lists;
    final GenreSessionDoc d = _stationsDoc;
    final String? st = d.active;
    final String? key =
        lists.activeKey ?? (st == null ? null : persistentGenreKey(st));
    if (key == null) return false;
    final bool had = lists.reset(key);
    _discoveryUsed.clear();
    if (key.startsWith('genre:')) {
      for (final String k in d.stations.keys.toList()) {
        if (persistentGenreKey(k) != key) continue;
        d.stations[k] = GenreSession(
          subGenresChecked: d.stations[k]!.subGenresChecked,
        );
      }
    }
    final String path = genreSessionsPath();
    _write = _write.catchError((_) {}).then((_) async {
      await d.write(path);
      await lists.flush();
    });
    await _write;
    return had;
  }

  /// 3.2.7: la estacion tiene progreso guardado (pista, cola o sonadas).
  /// Solo lectura: muestra "Reiniciar lista" en el Hub.
  bool hasStationProgress(String station) {
    final GenreSession? s = _stationsDoc.stations[station];
    if (s != null &&
        (s.currentTrackPath != null ||
            s.remainingQueuePaths.isNotEmpty ||
            s.playedPaths.isNotEmpty)) {
      return true;
    }
    return _lists.has(persistentGenreKey(station));
  }

  /// 3.2.7: "Reiniciar lista" de [station]: borra solo su lista
  /// (`genre:<estacion>`) y su progreso; conserva los vistos. Si suena en
  /// Live DJ (o [replay] es true) vuelve a sonar desde cero con un orden
  /// nuevo; si no, el siguiente Play arma el orden nuevo.
  Future<bool> resetStationList(String station, {bool? replay}) async {
    if (state.busy) return false;
    final PersistentLists lists = _lists;
    await lists.store.load();
    final GenreSessionDoc d = _stationsDoc;
    final String key = persistentGenreKey(station);
    final GenreSession? s = d.stations[station];
    bool live = false;
    if (s != null && d.active == station && _stationTracked(station)) {
      final String? c = _live().current;
      if (c != null) {
        final String k = stationPathKey(c);
        live =
            (s.currentTrackPath != null &&
                stationPathKey(s.currentTrackPath!) == k) ||
            s.remainingQueuePaths.any((String p) => stationPathKey(p) == k);
      }
    }
    final bool had = lists.reset(key) || s != null;
    // t692u: la cola se rearma desde cero: las nuevas ya puestas en ella
    // vuelven a poder entrar (la lista borrada ya no guarda lo anotado).
    _discoveryUsed.clear();
    for (final String k in d.stations.keys.toList()) {
      if (persistentGenreKey(k) != key) continue;
      d.stations[k] = GenreSession(
        subGenresChecked: d.stations[k]!.subGenresChecked,
      );
    }
    final String path = genreSessionsPath();
    _write = _write.catchError((_) {}).then((_) async {
      await d.write(path);
      await lists.flush();
    });
    await _write;
    state = state.copyWith(
      message: '${stationTitleOf(station)}: lista reiniciada',
    );
    if (!(replay ?? live)) return had;
    final List<String> subs = s != null && s.subGenresChecked.isNotEmpty
        ? s.subGenresChecked
        : <String>[if (station.startsWith('g:')) station.substring(2)];
    // Sin estacion activa playStation no congela lo que suena encima del
    // reinicio (freezeActive).
    if (d.active == station) d.active = null;
    final int n = await playStation(station, subs);
    if (n == 0 && d.active == null) d.active = station;
    return true;
  }

  @visibleForTesting
  Future<void> get stationsSettled => _write;

  StationLive _live() {
    final StationLive Function()? hook = debugStationLive;
    if (hook != null) return hook();
    final LiveDjState s = ref.read(liveDjProvider);
    return StationLive(s.currentTrackPath, s.position.inMilliseconds, <String>[
      for (final File f in s.queue) f.path,
    ]);
  }

  /// Congela en disco la estacion activa con lo que suena ahora.
  Future<void> freezeActive() async {
    final Completer<void> checked = Completer<void>();
    _freezeChecked = checked.future;
    final Future<void> run = _freezeActive(checked);
    unawaited(
      run.catchError((Object _) {}).whenComplete(() {
        if (!checked.isCompleted) checked.complete();
      }),
    );
    await run;
  }

  /// #11A / #18: termina cuando freezeActive ya consolido la sesion saliente
  /// en memoria y encolo su guardado en [_write] (sin bloquear en disco).
  Future<void> _freezeChecked = Future<void>.value();

  Future<void> _freezeActive(Completer<void> checked) async {
    await _noteWrite.catchError((Object _) {});
    if (_disposed) return;
    final GenreSessionDoc d = _stationsDoc;
    final String? key = d.active;
    final GenreSession? s = key == null ? null : d.stations[key];
    if (key == null || s == null || !_stationTracked(key)) return;
    final StationLive l = _live();
    if (l.current == null) return;
    // #11A: solo si lo que suena es de esta estacion (_stationOwns). Sin
    // biblioteca cargada vale lo que la propia sesion ya tiene.
    final Set<String> mine = <String>{
      if (s.currentTrackPath != null) stationPathKey(s.currentTrackPath!),
      for (final String p in s.remainingQueuePaths) stationPathKey(p),
    };
    bool Function(String) owns = (String p) => mine.contains(stationPathKey(p));
    if (!stationLiveBelongs(l.current, l.queue, owns) &&
        (state.genres.isNotEmpty || !_virtual.isEmpty)) {
      try {
        owns = await _stationOwns(key, s.subGenresChecked);
      } catch (_) {}
      if (_disposed) return;
    }
    if (!stationLiveBelongs(l.current, l.queue, owns)) return;
    // #17: consolidar playedPaths con pistas que ya salieron del deck
    // (p. ej. cambio rapido de estacion antes de que noteTrackChange guarde).
    final GenreSession latest = d.stations[key] ?? s;
    final Set<String> liveKeys = <String>{
      stationPathKey(l.current!),
      for (final String p in l.queue) stationPathKey(p),
    };
    final List<String> played = List<String>.from(latest.playedPaths);
    final Set<String> playedKeys = <String>{
      for (final String p in played) stationPathKey(p),
    };
    void markConsumed(String? p) {
      if (p == null || p.isEmpty) return;
      final String pk = stationPathKey(p);
      if (!liveKeys.contains(pk) && playedKeys.add(pk)) {
        played.add(p);
      }
    }

    markConsumed(s.currentTrackPath);
    markConsumed(latest.currentTrackPath);
    final int curInPrev = s.remainingQueuePaths.indexWhere(
      (String p) => stationPathKey(p) == stationPathKey(l.current!),
    );
    if (curInPrev > 0) {
      for (int i = 0; i < curInPrev; i++) {
        markConsumed(s.remainingQueuePaths[i]);
      }
    }
    d.stations[key] = latest.copyWith(
      currentTrackPath: l.current,
      positionMs: l.positionMs,
      remainingQueuePaths: l.queue,
      playedPaths: played,
    );
    final Future<void> saved = _saveStations(key);
    checked.complete();
    await saved;
  }

  Future<List<String>> _stationTracks(List<String> subs) async {
    final Future<List<String>> Function(List<String>)? hook =
        debugStationCollect;
    if (hook != null) return hook(subs);
    return <String>[for (final File f in await _collectFrom(subs)) f.path];
  }

  /// Toca una estacion: arma la cola de los sub-generos en visto sin las
  /// sonadas, baraja, suena de una en Live DJ y, si ya tenia sesion, sigue
  /// en su pista y segundo. Devuelve las pistas de la estacion.
  Future<int> playStation(String key, List<String> subGenres) async {
    _stationTrace(
      'ESTACION play $key desde=${state.activeStation ?? '-'} '
      'subs=${subGenres.length} busy=${state.busy} '
      'origen=${stationCallers(StackTrace.current)}',
    );
    if (subGenres.isEmpty) return 0;
    if (state.busy) {
      // 3.2.58: un toque con la carga en curso no se pierde: el ultimo gana
      // y entra apenas termina esta (antes sonaba lo mismo y parecia que la
      // app no hacia caso).
      _queuedTap = (key: key, subs: List<String>.unmodifiable(subGenres));
      return 0;
    }
    state = state.copyWith(busy: true, clearMessage: true);
    _loading = true;
    final int epoch = ++_playEpoch;
    try {
      // 3.2.6: listas persistentes cargadas (en otro isolate si es grande).
      await _lists.store.load();
      await _awaitLibrary();
      // #17 / #18: consolidar la estacion saliente en memoria y encolar su
      // guardado en [_write] ANTES de planificar y cargar la nueva (elimina
      // carreras entre estaciones sin frenar el arranque en I/O de disco;
      // [frozen] completo se espera tras [_startPlan]).
      final Future<void> frozen = freezeActive();
      await _freezeChecked;
      List<String> all = await _stationPool(key, subGenres);
      // #11A: biblioteca a medio cargar: ni toda la biblioteca ni pisar la
      // sesion guardada.
      if (_libraryIncomplete) {
        await frozen;
        state = state.copyWith(
          message:
              '${stationTitleOf(key)}: la biblioteca aún no está lista; '
              'prueba de nuevo',
        );
        return 0;
      }
      final GenreSession? savedNow = _stationsDoc.stations[key];
      if (_phase2Pending.isNotEmpty && savedNow != null) {
        final Set<String> have = <String>{
          for (final String p in all) stationPathKey(p),
        };
        all = <String>[
          ...all,
          for (final String p in <String>[
            ?savedNow.currentTrackPath,
            ...savedNow.remainingQueuePaths,
            ...savedNow.playedPaths,
          ])
            if (_phase2Pending.contains(stationPathKey(p)) &&
                have.add(stationPathKey(p)))
              p,
        ];
      }
      // 3.2.44: filtro sin canciones locales: suena la estacion completa y,
      // si tampoco hay, toda la biblioteca. El curador solo suma aparte.
      String? fallback;
      if (all.isEmpty) {
        final List<String> visAll = stationVisibleSubsOf(key);
        final List<String> visChecked = stationVisibleSubs(subGenres);
        final bool partialFilter =
            visAll.isNotEmpty &&
            visChecked.isNotEmpty &&
            visChecked.length < visAll.length;
        // 2026-12-24 (Gabriel 16:06): un filtro parcial sin canciones locales
        // NUNCA vuelve a meter sub-generos desmarcados; usa solo los marcados
        // mas Internet filtrado.
        if (!partialFilter) {
          final List<String> whole = stationAllSubs(key);
          if (whole.isNotEmpty) all = await _stationPool(key, whole);
          if (all.isNotEmpty) {
            fallback =
                '${stationTitleOf(key)}: sin canciones locales de '
                '${subGenres.join(', ')}; suena la estación completa';
          } else {
            all = await _libraryPool();
            if (all.isNotEmpty) {
              fallback =
                  '${stationTitleOf(key)}: sin canciones locales; suena toda '
                  'tu biblioteca';
            }
          }
        }
      }
      // Gabriel 2026-12-10: la estacion Fiesta MIX (tambien en Automix) y
      // Fiesta nunca suenan Rock, Baladas, Vallenatos ni lentas (tampoco por
      // el respaldo de estacion completa o biblioteca).
      if (key == 'fiesta' || state.fiestaMode) {
        all = <String>[
          for (final String p in all)
            if (!_fiestaOff(p)) p,
        ];
      }
      if (all.isEmpty) {
        await frozen;
        // 3.2.46: origen "solo mi biblioteca": nada se baja.
        if (!state.radioInternet) {
          state = state.copyWith(
            activeStation: key,
            message:
                '${stationTitleOf(key)}: no hay canciones en tu biblioteca. '
                'Marca "Nuevas de internet" para que el curador traiga temas.',
          );
          return 0;
        }
        // 3.1.87: 0 canciones en toda la biblioteca: Radio Descubrimiento
        // encendida para este genero, sin error de carpeta vacia.
        await _autoDiscovery(key);
        _autoStartFromCurator(key, subGenres, epoch);
        return 0;
      }
      // 3.2.29 Modo Fiesta: 2 o mas generos -> cola completa intercalada
      // (2026-12-09, Gabriel pt691u: sin sets de 8).
      // 3.2.47: solo lo bailable (puntaje, piso de energia y marcas); la
      // cola, el candado y Automix no cambian.
      if (state.fiestaMode &&
          (debugStationPlay == null || debugFiestaGroups != null)) {
        // Gabriel 2026-12-10: nunca Rock, Baladas, Vallenatos ni lentas (antes
        // y despues del filtro bailable, en Auto, Manual y Todas).
        final Map<String, List<String>> groups = _fiestaParty(
          await _fiestaDance(
            _fiestaParty(
              kFiestaOffStations.contains(key)
                  ? const <String, List<String>>{}
                  : fiestaGroups(all),
            ),
          ),
        );
        int dance = 0;
        for (final List<String> g in groups.values) {
          dance += g.length;
        }
        final String how = kFiestaDanceLabels[state.fiestaDance]!;
        if (dance == 0) {
          await frozen;
          if (_fiestaPending > 0) {
            // DIF-80: nada analizado aun; arranca solo al terminar.
            _fiestaWaiting = true;
            _fiestaTheme = (
              key: key,
              subs: List<String>.unmodifiable(subGenres),
            );
          }
          state = state.copyWith(
            activeStation: key,
            message: _fiestaPending > 0
                ? 'Modo Fiesta: analizando $_fiestaPending canciones de '
                      '${stationTitleOf(key)} para saber cuáles se bailan; '
                      'arranca sola apenas estén.'
                : 'Modo Fiesta ($how): ninguna canción de '
                      '${stationTitleOf(key)} se baila. Márcalas con '
                      'Bailable en Revisar Fiesta o elige Todas.',
          );
          return 0;
        }
        final String note = dance < all.length
            ? ' ($how: $dance bailables de ${all.length})'
            : '';
        final void Function(Map<String, List<String>>)? hook =
            debugFiestaGroups;
        if (hook != null) {
          hook(groups);
          await frozen;
          state = state.copyWith(
            activeStation: key,
            message: 'Modo Fiesta: ${stationTitleOf(key)}$note',
          );
          return dance;
        }
        // DIF-80 (Gabriel pt699u/t700u): TODO tema de Fiesta (tambien de un
        // solo genero) suena con SU cola propia; nunca con la sesion de la
        // Radio ni la lista de Automix.
        final bool ok = await _playFiesta(key, subGenres, groups);
        // #13B / #CI-FIX-3293: el guardado a disco sigue en [_write] sin
        // frenar el retorno del picker ni de la cabina.
        unawaited(frozen.catchError((Object _) {}));
        if (!ok) {
          _pendingStation = (
            key: key,
            subs: List<String>.unmodifiable(subGenres),
            epoch: epoch,
          );
          _pendingTries = _pendingRetrying ? _pendingTries + 1 : 0;
          _ensurePendingWatch();
          _schedulePendingRetry();
          state = state.copyWith(message: kStationMixBusyMessage);
          return 0;
        }
        _fiestaTheme = (key: key, subs: List<String>.unmodifiable(subGenres));
        state = state.copyWith(
          activeStation: key,
          message:
              'Modo Fiesta: ${stationTitleOf(key)}, cola propia del '
              'tema$note',
        );
        unawaited(_save().catchError((Object _) {}));
        return dance;
      }
      final GenreSessionDoc d = _stationsDoc;
      // 3.2.28: BPM y ADN de una ventana de la estacion antes del orden,
      // con tope de espera; lo que no llegue ordena por la cache en memoria.
      if (debugStationCollect == null) {
        // 3.2.45: BPM guardado de casi toda la estacion (barato, sin MP3).
        try {
          preloadQueueBpmFromStore(
            stationWarmWindow(all, d.stations[key], limit: kStationStoreWarm),
          );
        } catch (_) {}
        await _warmStation(stationWarmWindow(all, d.stations[key]));
      }
      final bool Function(String)? extra = await _savedDescubre(
        key,
        subGenres,
        d.stations[key],
      );
      final StationPlan plan = planStation(
        all,
        d.stations[key],
        keepExtra: extra,
        rng: debugStationRng,
        exists: debugStationCollect != null
            ? null
            : (String p) => File(p).existsSync(),
        // 3.2.28: energia pareja (BPM en memoria, Camelot del nombre, ADN).
        bpmOf: memoryBpm,
        keyOf: camelotFromPath,
        dnaOf: radioEnergyDnaOf,
        energyContinuity: true,
      );
      final bool loaded = await _startPlan(key, subGenres, plan);
      // #CI-FIX-3293: el guardado a disco sigue en la cadena [_write] (orden
      // serializado; [stationsSettled] lo espera), sin frenar el retorno.
      unawaited(frozen.catchError((Object _) {}));
      if (!loaded) {
        // 3.2.58: Live DJ rechazo la cola (mezcla en curso): nada cambia y
        // la estacion queda pendiente hasta que vuelva a sonar.
        _pendingStation = (
          key: key,
          subs: List<String>.unmodifiable(subGenres),
          epoch: epoch,
        );
        _pendingTries = _pendingRetrying ? _pendingTries + 1 : 0;
        _ensurePendingWatch();
        _schedulePendingRetry();
        state = state.copyWith(message: kStationMixBusyMessage);
        return 0;
      }
      state = state.copyWith(
        activeStation: key,
        message: fallback ?? '${stationTitleOf(key)}: ${all.length} canciones',
      );
      if (all.length < kStationShortTracks) {
        _feedShortStation(key, subGenres);
      }
      unawaited(refillStationIfLow().catchError((Object _) => 0));
      if (state.discoveryOn) {
        unawaited(pumpDiscovery().catchError((Object _) => 0));
      }
      return all.length;
    } finally {
      _loading = false;
      state = state.copyWith(busy: false);
      final ({String key, List<String> subs})? tap = _queuedTap;
      _queuedTap = null;
      if (tap != null &&
          (tap.key != key ||
              fiestaThemeSub(tap.subs) != fiestaThemeSub(subGenres))) {
        scheduleMicrotask(() {
          unawaited(playStation(tap.key, tap.subs).catchError((Object _) => 0));
        });
      }
    }
  }

  /// 3.2.58: ultimo toque de estacion recibido con otra carga en curso.
  ({String key, List<String> subs})? _queuedTap;

  /// Similitud C7 (Gabriel pt569u): "Estacion desde esta cancion". Las
  /// parecidas salen del servicio de similitud y la cola se arma con
  /// [planStation] y [_startPlan] de siempre (la semilla suena primero; si
  /// ya suena musica, Live DJ no corta). Devuelve el aviso para la vista.
  Future<String> playSimilarStation(String seedPath) async {
    _stationTrace('ESTACION parecida a $seedPath busy=${state.busy}');
    if (state.busy) return 'La Radio está ocupada; prueba en un momento';
    if (isKaraokeAudioPath(seedPath)) {
      return 'Las pistas de karaoke no arman estaciones';
    }
    state = state.copyWith(busy: true, clearMessage: true);
    _loading = true;
    ++_playEpoch;
    try {
      await _lists.store.load();
      final Future<void> frozen = freezeActive();
      final bool fake = debugSimilarTo != null;
      List<String> hits = await _similarPaths(
        seedPath,
        kSimilarStationSize,
        <String>[seedPath],
      );
      if (!fake) {
        hits = <String>[
          for (final String p in hits)
            if (File(p).existsSync()) p,
        ];
      }
      if (hits.isEmpty) {
        await frozen;
        const String msg =
            'Esta canción aún no tiene su huella de sonido: importa el '
            'paquete o espera a que el teléfono la calcule';
        state = state.copyWith(message: msg);
        return msg;
      }
      if (!fake) await _warmStation(<String>[seedPath, ...hits]);
      final StationPlan plan = planStation(
        <String>[seedPath, ...hits],
        GenreSession(currentTrackPath: seedPath),
        rng: debugStationRng,
        exists: fake ? null : (String p) => File(p).existsSync(),
        bpmOf: memoryBpm,
        keyOf: camelotFromPath,
        dnaOf: radioEnergyDnaOf,
        energyContinuity: true,
      );
      _similarSeed = seedPath;
      final bool loaded = await _startPlan(
        kSimilarStationKey,
        const <String>[],
        plan,
      );
      await frozen;
      if (!loaded) {
        state = state.copyWith(message: kStationMixBusyMessage);
        return kStationMixBusyMessage;
      }
      final String name = seedPath
          .split(RegExp(r'[\\/]'))
          .last
          .replaceFirst(RegExp(r'\.[^.]+$'), '');
      final String msg =
          'Estación desde $name: ${hits.length} canciones parecidas';
      state = state.copyWith(activeStation: kSimilarStationKey, message: msg);
      return msg;
    } catch (e) {
      final String msg = 'No se pudo armar la estación: $e';
      state = state.copyWith(message: msg);
      return msg;
    } finally {
      _loading = false;
      state = state.copyWith(busy: false);
    }
  }

  /// Parecidas a [seed] sin [exclude] (BPM y Camelot de siempre; lo que
  /// falte lo pone el paquete).
  Future<List<String>> _similarPaths(
    String seed,
    int n,
    List<String> exclude,
  ) async {
    final Future<List<String>> Function(String, int, List<String>)? hook =
        debugSimilarTo;
    if (hook != null) return hook(seed, n, exclude);
    final SimilitudService s = await SimilitudService.shared();
    return s.similarTo(
      seed,
      n: n,
      exclude: exclude,
      bpmOf: memoryBpm,
      camelotOf: stationKeyOf,
      keyCompatible: camelotCompatible,
      artistOf: stationArtistKey,
    );
  }

  /// Relleno de la estacion parecida: mas parecidas a la semilla (o a la que
  /// suena, si la app se reinicio), sin lo sonado ni la cola, en el orden de
  /// relleno de siempre ([stationRefillOrder]).
  Future<int> _refillSimilar(String key, GenreSession s, StationLive l) async {
    final bool automix = _savedModeIsAutomix();
    final String? seed = _similarSeed ?? l.current;
    if (seed == null) return 0;
    final GenreSessionDoc d = _stationsDoc;
    final int want = kStationRefillBatch;
    List<String> pick = await _similarPaths(seed, want * kStationRefillPool, <String>[
      seed,
      ?l.current,
      ...l.queue,
      ...s.playedPaths,
    ]);
    final bool fake = debugSimilarTo != null;
    if (!fake) {
      pick = <String>[
        for (final String p in pick)
          if (File(p).existsSync()) p,
      ];
    }
    bool rearmed = false;
    if (pick.isEmpty && automix && l.queue.isEmpty) {
      // Gabriel 2026-12-24 20:46: Automix rearma la misma estacion
      // parecida, barajada de otra manera; nunca para ni avisa fin de cola.
      pick = await _similarPaths(seed, want * kStationRefillPool, <String>[
        seed,
        ?l.current,
        ...l.queue,
      ]);
      if (!fake) {
        pick = <String>[
          for (final String p in pick)
            if (File(p).existsSync()) p,
        ];
      }
      rearmed = pick.isNotEmpty;
    }
    if (pick.isEmpty) return 0;
    final String? after = l.queue.isNotEmpty ? l.queue.last : l.current;
    if (!fake && debugStationCollect == null) {
      await _warmStation(<String>[?after, ...pick]);
    }
    if (rearmed) {
      pick = _automixRearmShuffle(
        pick,
        played: s.playedPaths,
        last: l.current,
        rng: debugStationRng ?? Random(),
      );
      if (pick.length > want) pick = pick.sublist(0, want);
    } else {
    pick = stationRefillOrder(
      pick,
      debugStationRng ?? Random(),
      after: after,
      count: want,
      bpmOf: memoryBpm,
      keyOf: camelotFromPath,
      dnaOf: radioEnergyDnaOf,
      energyContinuity: true,
    );
    }
    // Gabriel 2026-12-10: el relleno de Fiesta MIX tampoco trae Rock,
    // Baladas, Vallenatos ni lentas (el respaldo de biblioteca si podia).
    if (key == 'fiesta') {
      pick = <String>[
        for (final String p in pick)
          if (!_fiestaOff(p)) p,
      ];
    }
    if (pick.isEmpty || d.active != key) return 0;
    final Future<void> Function(List<String>)? hook = debugStationAppend;
    if (hook != null) {
      await hook(pick);
    } else {
      final LiveDjNotifier dj = ref.read(liveDjProvider.notifier);
      dj.addAllTracks(<File>[for (final String p in pick) File(p)]);
      final LiveDjState now = ref.read(liveDjProvider);
      if (!now.isPlaying && now.currentTrackPath == null) {
        await dj.togglePlayPause();
      }
    }
    final GenreSession cur = d.stations[key] ?? s;
    d.stations[key] = cur.copyWith(
      remainingQueuePaths: <String>[...l.queue, ...pick],
    );
    await _saveStations(key);
    return pick.length;
  }

  /// 3.2.28: calienta BPM (sin leer TBPM en el UI isolate) y ADN de [win]
  /// con tope [kDnaWarmWait]. Nunca falla.
  Future<void> _warmStation(List<String> win) async {
    if (win.isEmpty) return;
    try {
      // 3.2.45: BPM guardado (nombre y `.gatomix.json`, sin abrir MP3) de
      // toda la ventana: menos pistas sin BPM que se cuelen como comodin.
      preloadQueueBpmFromStore(win);
    } catch (_) {}
    try {
      await Future.wait<void>(<Future<void>>[
        preloadQueueBpmAsync(win),
        warmHarmonicDna(win),
      ]).timeout(kDnaWarmWait, onTimeout: () => const <void>[]);
    } catch (_) {}
  }

  /// 3.2.29 Modo Fiesta: cola de [key] en Live DJ (sin cortar si ya suena
  /// musica). 2026-12-09 (Gabriel pt691u): ya no por sets de 8 de un genero;
  /// es la cola COMPLETA con los generos intercalados ([fiestaQueueFor]) en
  /// la lista persistente `fiesta:<estacion>/todos`: retoma donde quedo y
  /// solo al acabarse entera se baraja de nuevo.
  /// DIF-80 (Gabriel pt699u/t700u): cada tema ([subs]) tiene SU lista
  /// `fiesta:<estacion>/<tema>`: al dejarlo guarda pista y orden, la que
  /// sigue sonando queda como sonada en el y al volver sigue exacto donde
  /// quedo (tambien tras reiniciar). La lista activa ya no es la de la
  /// Radio (`genre:`), asi Fiesta no toca la sesion de la Radio.
  String? _fiestaSub;

  final Map<String, FiestaProState> _fiestaProStates =
      <String, FiestaProState>{};
  String? _fiestaProLoadedPath;
  Future<void> _fiestaProWrite = Future<void>.value();

  @visibleForTesting
  Future<void> get fiestaProSettled => _fiestaProWrite;

  void _loadFiestaProStates() {
    final String? path = fiestaProStatePath();
    if (path == null) return;
    if (_fiestaProLoadedPath == path) return;
    _fiestaProLoadedPath = path;
    _fiestaProStates.clear();
    try {
      final File f = File(path);
      if (!f.existsSync()) return;
      final Object? decoded = jsonDecode(f.readAsStringSync());
      if (decoded is! Map) return;
      final Object? rawStates = decoded['states'];
      if (rawStates is! Map) return;
      for (final MapEntry<Object?, Object?> e in rawStates.entries) {
        final String sid = e.key?.toString() ?? '';
        if (sid.isEmpty) continue;
        _fiestaProStates[sid] = FiestaProState.fromJson(
          e.value,
          fallbackSourceId: sid,
        );
      }
    } catch (_) {}
  }

  Future<void> _saveFiestaProStates() {
    final String? path = fiestaProStatePath();
    if (path == null) return Future<void>.value();
    final Map<String, Object?> payload = <String, Object?>{
      'version': 1,
      'states': <String, Object?>{
        for (final MapEntry<String, FiestaProState> e
            in _fiestaProStates.entries)
          e.key: e.value.toJson(),
      },
    };
    final String jsonText = jsonEncode(payload);
    _fiestaProWrite = _fiestaProWrite.then((_) async {
      try {
        final File target = File(path);
        target.parent.createSync(recursive: true);
        final File tmp = File(
          '$path.tmp.$pid.${DateTime.now().microsecondsSinceEpoch}',
        );
        tmp.writeAsStringSync(jsonText, flush: true);
        try {
          tmp.renameSync(path);
        } catch (_) {
          if (target.existsSync()) {
            try {
              target.deleteSync();
            } catch (_) {}
          }
          tmp.renameSync(path);
        }
      } catch (_) {}
    });
    return _fiestaProWrite;
  }

  FiestaProCoreTrack _fiestaProTrackFor(String path, {String? subgenre}) {
    final DanceInputs? inp = (debugFiestaInputs ?? fiestaDanceInputsOf)(path);
    final FiestaMark? m = (debugFiestaMarks ?? FiestaMarks.of)(path);
    final double memBpm = memoryBpm(path);
    final double? bpm = (inp != null && inp.bpm > 0)
        ? inp.bpm
        : (memBpm > 0 ? memBpm : null);
    return FiestaProCoreTrack(
      path: path,
      bpm: bpm,
      energyRaw: inp?.energyRaw,
      danceProb: inp?.prob,
      subgenre: subgenre,
      mark: switch (m) {
        FiestaMark.always => FiestaProMark.always,
        FiestaMark.never => FiestaProMark.never,
        null => null,
      },
    );
  }

  /// #13B: Modo Fiesta cableado a FiestaProPlanner (setSize = kFolderSetSize = 8,
  /// persistencia atomica en gatomix_fiesta_pro_state.json, respaldo fiestaSetFor).
  Future<bool> _playFiesta(
    String key,
    List<String> subs,
    Map<String, List<String>> groups,
  ) async {
    final LiveDjNotifier dj = ref.read(liveDjProvider.notifier);
    final PersistentLists lists = dj.setLists;
    await lists.store.load();
    _loadFiestaProStates();

    final String sourceId = '${key.trim().toLowerCase()}/${fiestaThemeSub(subs)}';
    final FiestaEnergyFilterPolicy policy = FiestaEnergyFilterPolicy(
      minDanceProb: kFiestaDanceProbMin,
      minEnergyRaw: kFiestaEnergyFloor,
      allowPartialMetadataFallback: false,
      allowMixPathBypass: true,
      bypassAll: state.fiestaDance == FiestaDanceMode.todas,
    );
    final List<FiestaProCoreTrack> fullPool = <FiestaProCoreTrack>[
      for (final MapEntry<String, List<String>> e in groups.entries)
        for (final String p in e.value)
          _fiestaProTrackFor(p, subgenre: e.key),
    ];

    Future<TrackSet> next(List<String> exclude) async {
      final Set<String> ex = exclude.toSet();
      final List<FiestaProCoreTrack> available = <FiestaProCoreTrack>[
        for (final FiestaProCoreTrack t in fullPool)
          if (!ex.contains(t.path)) t,
      ];
      final List<FiestaProCoreTrack> planPool =
          available.isNotEmpty ? available : fullPool;
      final FiestaProState prevState =
          _fiestaProStates[sourceId] ?? FiestaProState(sourceId: sourceId);
      final String? curPath = ref.read(liveDjProvider).currentTrackPath;
      final FiestaProCoreTrack? prevTrack =
          curPath == null ? null : _fiestaProTrackFor(curPath);

      final FiestaProCoreSetPlan plan = planNextFiestaProSetCore(
        pool: planPool,
        state: prevState,
        setSize: kFolderSetSize,
        rootPath: null,
        previousTrack: prevTrack,
        policy: policy,
        isOffPartyPath: _fiestaOff,
        isOffPartyName: fiestaOffPartyName,
        isMixPath: isFiestaMixPath,
        rng: debugStationRng,
      );

      if (!plan.isEmpty) {
        _fiestaProStates[sourceId] = plan.nextState;
        _fiestaSub = plan.groupName;
        unawaited(_saveFiestaProStates().catchError((Object _) {}));
        final List<String> paths = <String>[
          for (final FiestaProCoreTrack t in plan.tracks) t.path,
        ];
        final FiestaCabinFxPlan? fxPlan =
            plan.entryTransition ??
            (plan.internalTransitions.isNotEmpty
                ? plan.internalTransitions.first
                : null);
        ref.read(fiestaProSummaryProvider.notifier).state =
            FiestaProActiveSummary(
              stationKey: key,
              blockName: plan.groupName,
              trackIndex: 1,
              setSize: kFolderSetSize,
              suggestedFx: fxPlan?.fx ?? FiestaCabinFx.blendBassSwap,
              fxReason: fxPlan?.reason,
              setPaths: List<String>.unmodifiable(paths),
              internalFx: List<FiestaCabinFx>.unmodifiable(<FiestaCabinFx>[
                for (final FiestaCabinFxPlan fx in plan.internalTransitions)
                  fx.fx,
              ]),
            );
        return TrackSet(fiestaListKey(key, plan.groupName), paths);
      }

      // Respaldo heredado (conserva contrato fiestaSetFor).
      final TrackSet s = await fiestaSetFor(
        lists,
        key,
        groups,
        current: _fiestaSub,
        exclude: exclude,
      );
      if (!s.isEmpty) _fiestaSub = fiestaSubOfKey(s.owner);
      lists.saveSoon();
      return s;
    }

    final LiveDjState live = ref.read(liveDjProvider);
    final TrackSet first = await next(<String>[
      if (live.isPlaying && live.currentTrackPath != null)
        live.currentTrackPath!,
    ]);
    if (first.isEmpty) return false;
    final bool ok = await dj.playSet(
      first,
      next: next,
      activeKey: persistentFiestaKey(key),
    );
    if (ok) {
      lists.saveSoon();
      _ensureFiestaTracker();
    }
    return ok;
  }

  /// DIF-80: canciones del ultimo tema aun sin analizar (no entran todavia).
  int _fiestaPending = 0;
  bool _fiestaMeasuring = false;
  final Set<String> _fiestaTodo = <String>{};

  /// DIF-80: el tema no sono porque nada estaba analizado; al terminar el
  /// analisis arranca solo.
  bool _fiestaWaiting = false;

  /// DIF-80: analiza en segundo plano todo [todo] y, al terminar, vuelve a
  /// armar el tema de Fiesta activo con lo ya analizado.
  Future<void> _measureFiesta(List<String> todo) async {
    _fiestaTodo.addAll(todo);
    if (_fiestaMeasuring) return;
    _fiestaMeasuring = true;
    int done = 0;
    try {
      while (_fiestaTodo.isNotEmpty) {
        final List<String> batch = _fiestaTodo.toList();
        _fiestaTodo.clear();
        done += await measureFiestaDance(batch);
      }
    } catch (_) {
    } finally {
      _fiestaMeasuring = false;
    }
    if (done == 0 || !state.fiestaMode) return;
    final String? st = state.activeStation;
    if (st == null) return;
    final List<String> subs = stationSubsChecked(st);
    if (subs.isEmpty) return;
    final bool start = _fiestaWaiting;
    _fiestaWaiting = false;
    if (start || ref.read(liveDjProvider).isPlaying) {
      state = state.copyWith(
        message: 'Fiesta: $done canciones analizadas; ya entran las bailables',
      );
      unawaited(playStation(st, subs).catchError((Object _) => 0));
    }
  }

  /// DIF-80: tema de Fiesta que suena (estacion y generos); se guarda.
  ({String key, List<String> subs})? _fiestaTheme;

  bool _fiestaTracking = false;
  int _fiestaSaveMs = -1;

  /// DIF-80: la lista del tema de Fiesta activo sigue lo que suena (pista,
  /// segundo, la anterior como sonada y el orden de la cola). Publico para
  /// las pruebas.
  void noteFiestaPlayback({
    required String? current,
    required int positionMs,
    required List<String> queue,
    bool force = false,
  }) {
    final PersistentLists lists = ref.read(liveDjProvider.notifier).setLists;
    final String? key = lists.activeKey;
    if (current == null ||
        key == null ||
        !key.startsWith('fiesta:') ||
        !lists.store.isLoaded) {
      return;
    }
    final int now = DateTime.now().millisecondsSinceEpoch;
    if (!force &&
        _fiestaSaveMs >= 0 &&
        now - _fiestaSaveMs < kStationSaveEverySec * 1000) {
      return;
    }
    _fiestaSaveMs = now;
    final FiestaProActiveSummary? summary = ref.read(fiestaProSummaryProvider);
    if (summary != null && summary.setPaths.isNotEmpty) {
      final int idx = summary.setPaths.indexOf(current);
      if (idx >= 0) {
        final int nextIdx = idx + 1;
        final FiestaCabinFx? fx = idx < summary.internalFx.length
            ? summary.internalFx[idx]
            : summary.suggestedFx;
        if (summary.trackIndex != nextIdx || summary.suggestedFx != fx) {
          ref.read(fiestaProSummaryProvider.notifier).state = summary.copyWith(
            trackIndex: nextIdx,
            suggestedFx: fx,
          );
        }
      }
    }
    if (lists.noteState(
      key,
      current: current,
      positionMs: positionMs,
      upcoming: queue,
    )) {
      lists.saveSoon();
    }
  }

  void _ensureFiestaTracker() {
    if (_fiestaTracking) return;
    _fiestaTracking = true;
    void check({required bool force}) {
      final LiveDjState s = ref.read(liveDjProvider);
      noteFiestaPlayback(
        current: s.currentTrackPath,
        positionMs: s.position.inMilliseconds,
        queue: <String>[for (final File f in s.queue) f.path],
        force: force,
      );
    }

    ref.listen<String?>(
      liveDjProvider.select((LiveDjState s) => s.currentTrackPath),
      (String? a, String? b) => check(force: true),
    );
    ref.listen<bool>(
      liveDjProvider.select((LiveDjState s) => s.isPlaying),
      (bool? a, bool b) => check(force: true),
    );
    ref.listen<int>(
      liveDjProvider.select((LiveDjState s) => s.position.inSeconds),
      (int? a, int b) => check(force: false),
    );
  }

  /// DIF-80: "Reiniciar lista" en Fiesta: borra solo la cola del tema que
  /// suena y lo vuelve a sonar entero con un orden nuevo.
  Future<bool> restartFiestaList() async {
    final ({String key, List<String> subs})? t = _fiestaTheme;
    final PersistentLists lists = ref.read(liveDjProvider.notifier).setLists;
    await lists.store.load();
    final String? key = lists.activeKey;
    if (t == null || key == null || !key.startsWith('fiesta:')) return false;
    lists.reset(key);
    await lists.flush();
    final String prefix = '${t.key.trim().toLowerCase()}/';
    _fiestaProStates.removeWhere((String k, FiestaProState _) => k.startsWith(prefix));
    unawaited(_saveFiestaProStates().catchError((Object _) {}));
    return await playStation(t.key, t.subs) > 0;
  }

  /// 3.2.29: enciende o apaga el Modo Fiesta (se guarda). Con una estacion
  /// sonando se aplica ya, sin cortar la pista actual.
  Future<void> setFiestaMode(bool on) async {
    if (state.fiestaMode == on) return;
    _clearAutomixEnd();
    if (!on) {
      ref.read(fiestaProSummaryProvider.notifier).state = null;
    }
    state = state.copyWith(
      fiestaMode: on,
      message: on
          ? 'Modo Fiesta: cola completa con los géneros intercalados'
          : 'Modo Fiesta apagado: estacion mezclada como siempre',
    );
    await _save();
    final String? st = state.activeStation;
    if (st == null || debugStationPlay != null) return;
    final List<String> subs =
        _stationsDoc.stations[st]?.subGenresChecked ?? const <String>[];
    if (subs.isEmpty || !ref.read(liveDjProvider).isPlaying) return;
    unawaited(playStation(st, subs).catchError((Object _) => 0));
  }

  /// DIF-79 boton Lenta de Fiesta: [path] nunca mas entra a Fiesta (marca
  /// nunca en el espejo; Auto y Manual la respetan).
  Future<void> banFromFiesta(String path) =>
      setFiestaMark(path, FiestaMark.never);

  /// DIF-80 boton Bailable: [path] SIEMPRE entra a Fiesta (marca siempre;
  /// lo contrario de Lenta).
  Future<void> forceIntoFiesta(String path) =>
      setFiestaMark(path, FiestaMark.always);

  /// DIF-79: sub-generos marcados de la estacion [key] (vacio si no hay
  /// sesion). Solo lectura; lo usan los temas de Fiesta del telefono.
  List<String> stationSubsChecked(String key) {
    final ({String key, List<String> subs})? t = _fiestaTheme;
    if (state.fiestaMode && t != null && t.key == key) return t.subs;
    return List<String>.unmodifiable(
      _stationsDoc.stations[key]?.subGenresChecked ?? const <String>[],
    );
  }

  Future<void> toggleFiestaMode() => setFiestaMode(!state.fiestaMode);

  /// 3.2.47: filtro bailable de Fiesta. Se guarda y, con Fiesta sonando,
  /// se aplica sin cortar la pista actual.
  Future<void> setFiestaDance(FiestaDanceMode mode) async {
    if (state.fiestaDance == mode) return;
    state = state.copyWith(
      fiestaDance: mode,
      message: switch (mode) {
        FiestaDanceMode.auto =>
          'Fiesta Auto: solo lo bailable; fuera las lentas y las flojas de '
              'energía',
        FiestaDanceMode.manual =>
          'Fiesta Manual: solo las que marcaste con el visto',
        FiestaDanceMode.todas =>
          'Fiesta Todas: suenan todas las canciones de la estación',
      },
    );
    await _save();
    _replayFiesta();
  }

  /// 3.2.47: aplica las marcas de Revisar Fiesta (al cerrar el dialogo).
  void refreshFiesta() => _replayFiesta();

  void _replayFiesta() {
    final String? st = state.activeStation;
    if (!state.fiestaMode || st == null || debugStationPlay != null) return;
    final List<String> subs = stationSubsChecked(st);
    if (subs.isEmpty || !ref.read(liveDjProvider).isPlaying) return;
    unawaited(playStation(st, subs).catchError((Object _) => 0));
  }

  /// Gabriel 2026-12-10: Fiesta sin Rock, Baladas, Vallenatos ni lentas:
  /// carpeta, artista/titulo conocido (TrackGenreClassifier) y marca Lenta.
  MapEntry<String, String>? _fiestaGenreOf(String path) {
    final TrackGenre g = TrackGenreClassifier.classify(
      path.replaceAll('\\', '/').split('/').last,
    );
    return g.known ? MapEntry<String, String>(g.stationId!, g.subGenreId!) : null;
  }

  /// DIF-87 (Gabriel 2026-12-10): genero de cada pista para los bloques de
  /// Fiesta, solo de estas fuentes y en este orden: 1) subcarpeta de genero
  /// (el grupo de [fiestaGroups]); 2) etiqueta ID3 del mp3; 3) artista o
  /// titulo conocido. Sin genero: 'Otros' (su propio bloque). Los mix largos
  /// (archivo > 30 MB, ~15 min o mas) van aparte, de a uno.
  Future<Map<String, List<String>>> _fiestaBlockGroups(
    Map<String, List<String>> groups,
  ) async {
    final Set<String> generic = <String>{kFiestaOtherSub};
    for (final UniversalStation st in kUniversalStations) {
      if (st.key != 'fiesta') continue;
      for (final StationSub sub in st.subs) {
        // Guaracha es un genero de carpeta; el resto de Fiesta MIX no.
        if (sub.label.contains('Guaracha')) continue;
        generic..add(sub.label)..add(sub.terms);
      }
    }
    final Map<String, List<String>> out = <String, List<String>>{};
    for (final MapEntry<String, List<String>> e in groups.entries) {
      final bool byFolder = !generic.contains(e.key);
      for (final String p in e.value) {
        String g = e.key;
        if (_fiestaLongMix(p)) {
          g = kFiestaLongMixSub;
        } else if (!byFolder) {
          final String? tag = await TrackTags.genreOf(p);
          // Item 4: etiqueta Rock/Balada/Vallenato/lenta -> fuera de Fiesta.
          if (tag != null && fiestaOffPartyName(tag)) continue;
          final MapEntry<String, String>? art = _fiestaGenreOf(p);
          g = tag ??
              (art != null && art.key != 'fiesta' ? art.value : null) ??
              kFiestaUnknownSub;
        }
        out.putIfAbsent(g, () => <String>[]).add(p);
      }
    }
    return out;
  }

  static bool _fiestaLongMix(String p) {
    try {
      return File(p).lengthSync() > 30 * 1024 * 1024;
    } catch (_) {
      return false;
    }
  }

  bool _fiestaOff(String p) => fiestaOffParty(
    p,
    genreOf: _fiestaGenreOf,
    markOf: debugFiestaMarks ?? FiestaMarks.of,
  );

  Map<String, List<String>> _fiestaParty(Map<String, List<String>> groups) =>
      fiestaPartyOnly(
        groups,
        genreOf: _fiestaGenreOf,
        markOf: debugFiestaMarks ?? FiestaMarks.of,
      );

  /// 3.2.47: grupos de Fiesta que suenan segun el filtro bailable. Sin
  /// medir aun: en segundo plano se mide (solo el espejo) para la proxima.
  Future<Map<String, List<String>>> _fiestaDance(
    Map<String, List<String>> groups,
  ) async {
    final FiestaDanceMode mode = state.fiestaDance;
    if (mode == FiestaDanceMode.todas) return groups;
    final List<String> paths = <String>[
      for (final List<String> g in groups.values) ...g,
    ];
    final DanceInputs? Function(String)? fake = debugFiestaInputs;
    if (fake == null) {
      try {
        await warmFiestaDance(paths).timeout(kDnaWarmWait);
      } catch (_) {}
    }
    final FiestaMark? Function(String) markOf =
        debugFiestaMarks ?? FiestaMarks.of;
    final FiestaSelection sel = fiestaDanceSelect(
      groups,
      mode: mode,
      inputsOf: fake ?? fiestaDanceInputsOf,
      markOf: markOf,
    );
    // DIF-80: lo aun no analizado no entra; se analiza TODO en segundo plano
    // y al terminar el tema se vuelve a armar (sin cortar la que suena).
    _fiestaPending = 0;
    if (fake == null && debugStationPlay == null) {
      final List<String> todo = <String>[
        for (final String p in paths)
          if (sel.why[p] == FiestaWhy.unmeasured) p,
      ];
      _fiestaPending = todo.length;
      if (todo.isNotEmpty) unawaited(_measureFiesta(todo));
    }
    // DIF-79 (pt696u): en Auto la MIX del tema siempre cuenta como bailable
    // (salvo marca nunca / Lenta); Manual y Todas no cambian.
    if (mode == FiestaDanceMode.auto) {
      return fiestaKeepMixes(groups, sel.groups, markOf: markOf);
    }
    return sel.groups;
  }

  /// 3.2.47 Revisar Fiesta: pistas de la estacion activa por genero con su
  /// puntaje, si suenan y la marca manual. Solo lectura de la biblioteca.
  Future<List<FiestaReviewRow>> fiestaReview() async {
    final String? key = state.activeStation;
    if (key == null) return const <FiestaReviewRow>[];
    List<String> subs = stationSubsChecked(key);
    if (subs.isEmpty) subs = stationAllSubs(key);
    final List<String> all = await _stationPool(key, subs);
    final Map<String, List<String>> groups = fiestaGroups(all);
    final DanceInputs? Function(String) inputsOf =
        debugFiestaInputs ?? fiestaDanceInputsOf;
    final FiestaMark? Function(String) markOf =
        debugFiestaMarks ?? FiestaMarks.of;
    if (debugFiestaInputs == null) {
      try {
        await warmFiestaDance(all).timeout(kDnaWarmWait);
      } catch (_) {}
    }
    final bool todas = state.fiestaDance == FiestaDanceMode.todas;
    final FiestaSelection sel = fiestaDanceSelect(
      groups,
      mode: todas ? FiestaDanceMode.auto : state.fiestaDance,
      inputsOf: inputsOf,
      markOf: markOf,
    );
    final Set<String> plays = <String>{
      for (final List<String> g in sel.groups.values) ...g,
    };
    final List<FiestaReviewRow> rows = <FiestaReviewRow>[
      for (final MapEntry<String, List<String>> e in groups.entries)
        for (final String p in e.value)
          FiestaReviewRow(
            sub: e.key,
            path: p,
            plays: todas || plays.contains(p),
            score: () {
              final DanceInputs? i = inputsOf(p);
              // DIF-80: el puntaje que decide es la probabilidad bailable.
              if (i?.prob != null) return 100 * i!.prob!;
              return i == null ? null : danceScore(i, sub: e.key);
            }(),
            why: sel.why[p],
            mark: markOf(p),
          ),
    ];
    rows.sort((FiestaReviewRow a, FiestaReviewRow b) {
      final int c = a.sub.compareTo(b.sub);
      if (c != 0) return c;
      return (b.score ?? -1).compareTo(a.score ?? -1);
    });
    return rows;
  }

  /// 3.2.47: marca manual de Fiesta (siempre / nunca / null = quitar). Solo
  /// en el espejo (folder_cache); nunca en la biblioteca.
  Future<void> setFiestaMark(String path, FiestaMark? mark) =>
      FiestaMarks.set(path, mark);

  /// Arma la sesion de [key] con [plan] y la hace sonar en Live DJ ya.
  /// 3.2.58: devuelve false si Live DJ rechazo la cola (mezcla en curso en
  /// pausa): la estacion activa, la lista persistente activa y la sesion
  /// guardada de [key] vuelven a como estaban.
  Future<bool> _startPlan(
    String key,
    List<String> subGenres,
    StationPlan plan,
  ) async {
    _refillHeld = false;
    _clearAutomixEnd();
    final GenreSessionDoc d = _stationsDoc;
    final List<String> queue = List<String>.from(plan.queue);
    final String? current =
        plan.currentTrackPath ?? (queue.isEmpty ? null : queue.removeAt(0));
    final String? prevActive = d.active;
    final String? prevListKey = _lists.activeKey;
    final GenreSession? prevSession = d.stations[key];
    final String listKey = persistentGenreKey(key);
    // t692u: la cola de la estacion se acabo y se rearma (planStation
    // reinicia lo sonado y baraja todo): las nuevas ya puestas vuelven a
    // poder entrar.
    if (prevSession != null &&
        prevSession.playedPaths.isNotEmpty &&
        plan.played.isEmpty &&
        !plan.resumed) {
      _writeStationQueued(key, const <String>[]);
      _discoveryUsed.clear();
    }
    final PersistentList? prevList = _lists.get(listKey);
    if (d.active != key) {
      _stationTrace('ESTACION activa ${d.active ?? '-'} -> $key');
    }
    d.active = key;
    _lists.activeKey = listKey;
    d.stations[key] = GenreSession(
      subGenresChecked: List<String>.from(subGenres),
      currentTrackPath: current,
      positionMs: plan.positionMs,
      remainingQueuePaths: queue,
      playedPaths: plan.played,
    ).copyWith();
    final Future<void> saved = _saveStations(key);
    final StationPlan run = StationPlan(
      currentTrackPath: current,
      positionMs: plan.positionMs,
      queue: queue,
      played: plan.played,
      resumed: plan.resumed,
    );
    final Future<void> Function(StationPlan)? hook = debugStationPlay;
    bool loaded = true;
    if (hook != null) {
      await hook(run);
      loaded = debugStationLoadOk?.call(run) ?? true;
    } else {
      loaded = await ref
          .read(liveDjProvider.notifier)
          .loadStation(
            currentPath: current,
            positionMs: plan.positionMs,
            queue: <File>[for (final String p in queue) File(p)],
            // #11C2: en Radio la cola conserva su orden exacto.
            lockOrder: _savedModeIsRadio(),
          );
      _ensureTracker();
    }
    await saved;
    if (!loaded) {
      _stationTrace('ESTACION $key rechazada por Live DJ (mezcla en curso)');
      d.active = prevActive;
      _lists.activeKey = prevListKey;
      if (prevList == null) {
        _lists.reset(listKey);
      } else {
        _lists.store.put(_lists.space, listKey, prevList);
      }
      if (prevSession == null) {
        d.stations.remove(key);
      } else {
        d.stations[key] = prevSession;
      }
      await _saveStations(key);
      return false;
    }
    // 3.2.44: suena una estacion: la carpeta de Por carpetas queda guardada
    // pero ya no es la que suena.
    _leaveFolder();
    return true;
  }

  /// 3.1.67: pistas de las carpetas de genero mas las clasificadas una a
  /// una (carpetas genericas), sin repetir.
  List<String> _withVirtual(
    List<String> fromFolders,
    String key,
    List<String> subs,
  ) {
    final List<String> extra = _virtual.tracksFor(key, subs);
    if (extra.isEmpty) return fromFolders;
    final Set<String> seen = <String>{
      for (final String p in fromFolders) stationPathKey(p),
    };
    return <String>[
      ...fromFolders,
      for (final String p in extra)
        if (seen.add(stationPathKey(p))) p,
    ];
  }

  /// 3.1.67: estacion con 0 canciones locales: el curador busca ya el
  /// sub-genero en visto mas corto y la primera pista que llega entra a la
  /// cola de Live DJ y suena sola. El tema queda en la bandeja: [Agregar]
  /// lo guarda en su carpeta canonica; nada se escribe en la biblioteca
  /// sin el usuario.
  void _autoStartFromCurator(String key, List<String> subs, int epoch) {
    Future<void> run() async {
      final List<String> first = await _dedupRadio(
        await _fetchFeed(key, subs, 1),
      );
      if (first.isEmpty || epoch != _playEpoch) return;
      _loading = true;
      bool loaded = false;
      try {
        loaded = await _startPlan(
          key,
          subs,
          StationPlan(
            currentTrackPath: first.first,
            positionMs: 0,
            queue: first.sublist(1),
            played: const <String>[],
            resumed: false,
          ),
        );
      } finally {
        _loading = false;
      }
      if (!loaded) {
        state = state.copyWith(message: kStationMixBusyMessage);
        return;
      }
      state = state.copyWith(
        activeStation: key,
        message: '${stationTitleOf(key)}: sonando lo nuevo del curador',
      );
      final List<String> more = await _dedupRadio(
        await _fetchFeed(key, subs, 2),
      );
      if (more.isEmpty || epoch != _playEpoch || debugStationPlay != null) {
        return;
      }
      ref.read(liveDjProvider.notifier).addAllTracks(<File>[
        for (final String p in more) File(p),
      ]);
    }

    unawaited(run().catchError((Object _) {}));
  }

  /// 3.1.87: genero sin canciones locales: enciende la Radio Descubrimiento
  /// para [key] (apaga la radio de generos vieja, como [setDiscovery]).
  Future<void> _autoDiscovery(String key) async {
    state = state.copyWith(
      discoveryOn: true,
      activeStation: key,
      message:
          '${stationTitleOf(key)}: sin canciones locales, Radio '
          'Descubrimiento busca temas nuevos',
    );
    if (debugStationPlay != null || debugStationFeed != null) return;
    try {
      if (ref.read(liveDjProvider).radioOn) {
        await ref.read(liveDjProvider.notifier).toggleRadio();
      }
    } catch (_) {}
  }

  /// 3.1.87: Mix con Letra con un genero sin canciones locales: Radio
  /// Descubrimiento de ese genero y sus primeros temas (rutas temporales de
  /// la bandeja, ya sin duplicados de la biblioteca ni descartes).
  Future<List<String>> startZeroLocalRadio(
    String key,
    List<String> subs,
  ) async {
    await _autoDiscovery(key);
    return _dedupRadio(await _fetchFeed(key, subs, 2));
  }

  /// 3.1.87: quita los temas que el usuario ya tiene o ya descarto (huella
  /// normalizada, O(1) por tema) antes de que entren a la cola.
  Future<List<String>> _dedupRadio(List<String> paths) async {
    if (paths.isEmpty) return paths;
    final DiscoveryDedupController d = ref.read(discoveryDedupProvider);
    try {
      await ensureDiscoveryLibrary(d);
    } catch (_) {}
    // 3.2.59: la bandeja DESCUBRE esta en el indice: una nueva no se bloquea
    // a si misma; solo si esta en la biblioteca fuera de DESCUBRE o descartada.
    final String? inbox = descubreDir();
    return <String>[
      for (final String p in paths)
        if (!d.blocksOutsideInbox(p, inbox: inbox)) p,
    ];
  }

  StationFeed? _feedFor(String key, List<String> subs) => stationFeedFor(
    key,
    subs,
    <String, int>{for (final VibeGenre g in state.genres) g.name: g.count},
    extra: _virtual.counts(),
  );

  /// Temas nuevos del curador para [key] (rutas en la bandeja).
  Future<List<String>> _fetchFeed(
    String key,
    List<String> subs,
    int count,
  ) async {
    final StationFeed? f = _feedFor(key, subs);
    if (f == null) return const <String>[];
    final Future<List<String>> Function(String, StationFeed, int)? hook =
        debugStationFeed;
    if (hook != null) return hook(key, f, count);
    if (debugStationPlay != null) return const <String>[];
    final Set<String> before = <String>{
      for (final CuratorEntry e in ref.read(curatorProvider).entries) e.id,
    };
    await ref
        .read(curatorProvider.notifier)
        .discover(
          count: count,
          genre: f.folder,
          query: f.query,
          stationId: key,
          subGenreId: f.sub,
        );
    return stationFreshArrivals(
      before,
      ref.read(curatorProvider).pending,
      key,
      allowedSubs: subs,
    );
  }

  /// 3.1.64: sub-generos canonicos a carpetas locales (solo interno).
  Future<List<String>> _stationFolders(String key, List<String> subs) async {
    if (state.genres.isEmpty &&
        _virtual.isEmpty &&
        subs.any((String s) => isStationSub(key, s))) {
      await refresh();
    }
    return stationFolders(key, subs, <String>[
      for (final MapEntry<String, int> e in _libraryEntries(state.genres))
        e.key,
    ]);
  }

  /// Estacion corta: el curador busca temas del sub-genero en visto con
  /// menos canciones, con sus terminos canonicos (llegan a la bandeja de
  /// revision; agregar sigue siendo del usuario).
  void _feedShortStation(String key, List<String> subs) {
    // 3.2.46: Radio con origen "solo mi biblioteca": no se baja nada.
    if (state.discoveryOn && !state.radioInternet) return;
    final Future<List<String>> Function(String, StationFeed, int)? hook =
        debugStationFeed;
    if (debugStationPlay != null && hook == null) return;
    final StationFeed? f = _feedFor(key, subs);
    if (f == null) return;
    if (hook != null) {
      unawaited(hook(key, f, 3).catchError((Object _) => <String>[]));
      return;
    }
    unawaited(
      ref
          .read(curatorProvider.notifier)
          .discover(
            count: 3,
            genre: f.folder,
            query: f.query,
            stationId: key,
            subGenreId: f.sub,
          )
          .catchError((Object _) => 0),
    );
  }

  /// Cambio de pista en Live DJ: la anterior queda como sonada.
  Future<void> noteTrackChange(
    String? previous,
    String? next,
    List<String> queue,
  ) async {
    final GenreSessionDoc d = _stationsDoc;
    final String? key = d.active;
    final GenreSession? s = key == null ? null : d.stations[key];
    if (key == null || s == null || !_stationTracked(key)) return;
    // 3.2.58: solo pistas de la estacion (la que sonaba o la que entra
    // estan en su sesion); otra musica en Live DJ no la contamina.
    bool inSession(String? p) {
      if (p == null) return false;
      final String k = stationPathKey(p);
      return (s.currentTrackPath != null &&
              stationPathKey(s.currentTrackPath!) == k) ||
          s.remainingQueuePaths.any((String q) => stationPathKey(q) == k);
    }

    final String? pk = previous == null ? null : stationPathKey(previous);
    final bool prevDiscovery =
        pk != null &&
        (_stationQueuedKeys(key).contains(pk) ||
            _discoveryUsed.any((String p) => stationPathKey(p) == pk));
    if (!inSession(previous) && !prevDiscovery && !inSession(next)) return;
    // 3.2.6: fin sin siguiente (cola vaciada): la anterior queda sonada y
    // las pendientes guardadas se conservan (antes quedaban en cero).
    final List<String> keep = next == null && queue.isEmpty
        ? <String>[
            for (final String p in s.remainingQueuePaths)
              if (stationPathKey(p) != pk) p,
          ]
        : queue;
    // #11A / #15: la pista que venia sonando de la estacion anterior no se anota
    // como sonada en esta, pero toda pista de DESCUBRE de este ciclo si queda
    // registrada en playedPaths al terminar.
    final bool ownPrevious = inSession(previous) || prevDiscovery;
    d.stations[key] = stationTrackChanged(
      s,
      previous: ownPrevious ? previous : null,
      next: next,
      queue: keep,
    );
    await _saveStations(key);
  }

  int _lastTickSaveMs = -1;

  /// 3.1.70: guarda en la sesion activa la pista, el segundo y la cola que
  /// suenan (pausa, o cada [kStationSaveEverySec] segundos). Solo si la
  /// pista es de la estacion: otra musica en Live DJ no la pisa.
  Future<void> notePlaybackTick(
    String? current,
    int positionMs,
    List<String> queue, {
    bool force = false,
  }) async {
    if (_loading || current == null) return;
    final GenreSessionDoc d = _stationsDoc;
    final String? key = d.active;
    final GenreSession? s = key == null ? null : d.stations[key];
    if (key == null || s == null || !_stationTracked(key)) return;
    final String k = stationPathKey(current);
    final bool mine =
        (s.currentTrackPath != null &&
            stationPathKey(s.currentTrackPath!) == k) ||
        s.remainingQueuePaths.any((String p) => stationPathKey(p) == k);
    if (!mine) return;
    final int now = DateTime.now().millisecondsSinceEpoch;
    if (!force &&
        _lastTickSaveMs >= 0 &&
        now - _lastTickSaveMs < kStationSaveEverySec * 1000) {
      return;
    }
    _lastTickSaveMs = now;
    d.stations[key] = s.copyWith(
      currentTrackPath: current,
      positionMs: positionMs < 0 ? 0 : positionMs,
      remainingQueuePaths: List<String>.from(queue),
    );
    await _saveStations(key);
  }

  /// #11A: engancha el seguimiento de la estacion guardada sin pasar por
  /// [_startPlan]. Bajo pruebas solo con [debugResumeTracker].
  Future<void> _armResumeTracker() async {
    if (_tracking || _disposed || debugStationPlay != null) return;
    if (Platform.environment.containsKey('FLUTTER_TEST') &&
        !debugResumeTracker) {
      return;
    }
    try {
      await _lists.store.load();
      if (_tracking || _disposed) return;
      final GenreSessionDoc d = _stationsDoc;
      final String? key = d.active;
      if (key == null || d.stations[key] == null || !_stationTracked(key)) {
        return;
      }
      _ensureTracker();
    } catch (_) {}
  }

  void _ensureTracker() {
    if (_tracking) return;
    _tracking = true;
    ref.listen<String?>(
      liveDjProvider.select((LiveDjState s) => s.currentTrackPath),
      (String? prev, String? next) {
        if (_loading || prev == next || prev == null) return;
        final List<String> qSnap = <String>[
          for (final File f in ref.read(liveDjProvider).queue) f.path,
        ];
        _noteWrite = _noteWrite
            .catchError((Object _) {})
            .then((_) => noteTrackChange(prev, next, qSnap));
        unawaited(_noteWrite);
        if (state.discoveryOn && _discoveryDry()) {
          unawaited(pumpDiscovery().catchError((Object _) => 0));
        }
      },
    );
    // 3.2.44: la Radio nunca para: con 2 o menos en cola entran mas.
    ref.listen<int>(liveDjProvider.select((LiveDjState s) => s.queue.length), (
      int? prev,
      int next,
    ) {
      if (prev != null && next > prev) _refillHeld = false;
      if (next <= kStationRefillAt) {
        unawaited(refillStationIfLow().catchError((Object _) => 0));
      }
    });
    // 3.1.70: pausa y segundo a disco (con limite), para volver al genero
    // o reabrir la app en la misma pista y segundo.
    void tick({required bool force}) {
      final LiveDjState s = ref.read(liveDjProvider);
      unawaited(
        notePlaybackTick(
          s.currentTrackPath,
          s.position.inMilliseconds,
          <String>[for (final File f in s.queue) f.path],
          force: force,
        ),
      );
    }

    ref.listen<bool>(liveDjProvider.select((LiveDjState s) => s.isPlaying), (
      bool? prev,
      bool next,
    ) {
      if (prev == true && !next) tick(force: true);
    });
    ref.listen<int>(
      liveDjProvider.select((LiveDjState s) => s.position.inSeconds),
      (int? prev, int next) {
        if (prev != next) tick(force: false);
      },
    );
  }

  /// Reingreso: estacion activa con su pista y segundo. Toma la posicion
  /// del ultimo guardado de Live DJ si es de esta estacion.
  StationResumeInfo? resumeInfo() {
    unawaited(_armResumeTracker());
    final GenreSessionDoc d = _stationsDoc;
    final String? key = d.active;
    GenreSession? s = key == null ? null : d.stations[key];
    if (key == null || s == null) return null;
    StationLive? l;
    if (debugStationLive != null) {
      l = debugStationLive!();
    } else {
      try {
        final Map<String, dynamic> doc = readModeDoc(liveDjStatePath());
        final Object? cur = doc['currentTrackPath'];
        final Object? pos = doc['positionMs'];
        l = StationLive(
          cur is String && cur.isNotEmpty ? cur : null,
          pos is int ? pos : 0,
          <String>[
            for (final Object? q
                in (doc['queue'] as List?) ?? const <Object?>[])
              if (q is String) q,
          ],
        );
      } catch (_) {}
    }
    final String? lc = l?.current;
    if (l != null && lc != null) {
      final String k = stationPathKey(lc);
      final bool mine =
          (s.currentTrackPath != null &&
              stationPathKey(s.currentTrackPath!) == k) ||
          s.remainingQueuePaths.any((String p) => stationPathKey(p) == k);
      if (mine) {
        s = s.copyWith(
          currentTrackPath: lc,
          positionMs: l.positionMs,
          remainingQueuePaths: l.queue,
        );
        d.stations[key] = s;
      }
    }
    final String? cur = s.currentTrackPath;
    if (cur == null) return null;
    return StationResumeInfo(key, stationTitleOf(key), cur, s.positionMs);
  }

  /// [Seguir escuchando]: misma pista, mismo segundo, misma cola.
  /// 3.2.44: primero la pista, el segundo y la cola guardados si los
  /// archivos existen (aunque la pista sea de DESCUBRE o el filtro ya no
  /// tenga canciones); si no queda nada, la estacion como siempre.
  Future<int> resumeActive() async {
    final GenreSessionDoc d = _stationsDoc;
    final String? key = d.active;
    final GenreSession? s = key == null ? null : d.stations[key];
    if (key == null || s == null) return 0;
    final List<String> subs = s.subGenresChecked.isEmpty
        ? <String>[if (key.startsWith('g:')) key.substring(2)]
        : s.subGenresChecked;
    final String? cur = s.currentTrackPath;
    // 3.2.58: solo pistas de la estacion (toda la estacion, no el filtro) o
    // nuevas de DESCUBRE; una sesion contaminada no sigue con otra musica.
    final bool Function(String) own = state.busy || cur == null
        ? (String p) => true
        : await _stationOwns(key, subs);
    if (!state.busy && cur != null && File(cur).existsSync() && own(cur)) {
      // 3.2.57: fuera de Radio la cola guardada no trae nuevas de DESCUBRE.
      final Set<String> noNew = _descubreKeysOutsideRadio();
      final List<String> queue = <String>[
        for (final String p in s.remainingQueuePaths)
          if (stationPathKey(p) != stationPathKey(cur) &&
              !noNew.contains(_descubreKey(p)) &&
              own(p) &&
              File(p).existsSync())
            p,
      ];
      state = state.copyWith(busy: true, clearMessage: true);
      _loading = true;
      ++_playEpoch;
      bool loaded = false;
      try {
        await _lists.store.load();
        loaded = await _startPlan(
          key,
          subs,
          StationPlan(
            currentTrackPath: cur,
            positionMs: s.positionMs,
            queue: queue,
            played: s.playedPaths,
            resumed: true,
          ),
        );
        state = state.copyWith(
          activeStation: loaded ? key : null,
          listenTab: loaded ? kListenTabGenres : null,
          message: loaded
              ? '${stationTitleOf(key)}: sigue donde quedó'
              : kStationMixBusyMessage,
        );
      } finally {
        _loading = false;
        state = state.copyWith(busy: false);
      }
      if (!loaded) return 0;
      unawaited(refillStationIfLow().catchError((Object _) => 0));
      return 1 + queue.length;
    }
    return playStation(key, subs);
  }

  // ---- 3.2.44 Reingreso al mismo modo (Automix, Fiesta, Radio) ----

  /// Lo que Live DJ guardo al salir (pista, segundo y cola). Solo lectura.
  StationLive? savedLiveSnapshot() {
    if (debugStationLive != null) return debugStationLive!();
    // Bajo pruebas sin gancho no se lee la sesion real de Live DJ.
    if (Platform.environment.containsKey('FLUTTER_TEST')) return null;
    try {
      final Map<String, dynamic> doc = readModeDoc(liveDjStatePath());
      final Object? cur = doc['currentTrackPath'];
      final Object? pos = doc['positionMs'];
      return StationLive(
        cur is String && cur.isNotEmpty ? cur : null,
        pos is int ? pos : 0,
        <String>[
          for (final Object? q in (doc['queue'] as List?) ?? const <Object?>[])
            if (q is String) q,
        ],
      );
    } catch (_) {
      return null;
    }
  }

  /// Live DJ ya restauro su sesion al abrir: la hace sonar donde quedo
  /// (API publica: togglePlayPause). false si no hay pista.
  Future<bool> _resumeLiveDeck() async {
    final LiveDjNotifier dj = ref.read(liveDjProvider.notifier);
    for (int i = 0; i < 30; i++) {
      if (ref.read(liveDjProvider).currentTrackPath != null) break;
      await Future<void>.delayed(const Duration(milliseconds: 100));
    }
    final LiveDjState ls = ref.read(liveDjProvider);
    if (ls.currentTrackPath == null) return false;
    if (!ls.isPlaying) await dj.togglePlayPause();
    return true;
  }

  /// Automix (fuente carpeta o sin estacion): sigue lo que Live DJ guardo y,
  /// con [folder], vuelven sus sets de carpeta (playFolderList) sin cortar.
  Future<int> resumeAutomixLive({String? folder}) async {
    _dropPendingStation('Automix');
    if (debugStationPlay != null) return 0;
    if (!await _resumeLiveDeck()) return 0;
    if (folder != null &&
        !folder.contains('|') &&
        Directory(folder).existsSync()) {
      final List<File> files = <File>[
        for (final String p in await listLibraryAudioAsync(<String>[folder]))
          if (!isKaraokeAudioPath(p)) File(p),
      ];
      if (files.isNotEmpty) {
        await ref.read(liveDjProvider.notifier).playFolderList(folder, files);
      }
    }
    return 1 + ref.read(liveDjProvider).queue.length;
  }

  /// Fiesta: sigue la pista guardada y vuelven los sets por genero de la
  /// estacion (sin cortar la que suena).
  Future<int> resumeFiesta() async {
    final GenreSessionDoc d = _stationsDoc;
    final String? key = d.active;
    final GenreSession? s = key == null ? null : d.stations[key];
    if (key == null || s == null) return 0;
    final List<String> subs = s.subGenresChecked.isEmpty
        ? stationAllSubs(key)
        : s.subGenresChecked;
    if (debugStationPlay == null) await _resumeLiveDeck();
    return playStation(key, subs);
  }

  // ---- 3.2.44 Radio que nunca para (relleno desde el Hub) ----

  bool _refilling = false;

  /// Gabriel 2026-12-10: 'Borrar Cola' del usuario. Mientras siga puesto, el
  /// relleno no vuelve a llenar la cola vaciada a mano (antes entraban 10
  /// nuevas al instante y parecia que el boton no borraba). Se suelta con
  /// una estacion nueva ([_startPlan]) o cuando la cola vuelve a crecer.
  bool _refillHeld = false;

  /// El boton 'Borrar Cola' lo llama justo antes de vaciar la cola.
  void holdRefillForUserClear() {
    _refillHeld = true;
    _clearAutomixEnd();
  }

  /// PENDIENTE-2A: modo guardado Automix (sin Modo Fiesta).
  bool _savedModeIsAutomix() =>
      !state.fiestaMode && readDjUi(djUiPath()).mode == DjMode.automix;

  int _automixEndSeq = 0;
  AutomixQueueEnd? _lastAutomixEnd;

  /// PENDIENTE-2A: marcador de fin de cola en Automix (solo lectura).
  AutomixQueueEnd? get automixEnd => state.automixEnd;

  void _setAutomixEnd(
    AutomixQueueEndKind kind,
    String target, {
    List<String> subGenres = const <String>[],
  }) {
    final AutomixQueueEnd? cur = state.automixEnd;
    if (cur != null && cur.kind == kind && cur.target == target) return;
    final AutomixQueueEnd next = AutomixQueueEnd(
      kind: kind,
      target: target,
      subGenres: List<String>.unmodifiable(subGenres),
      seq: ++_automixEndSeq,
    );
    _lastAutomixEnd = next;
    state = state.copyWith(automixEnd: next);
  }

  /// PENDIENTE-2A: limpia el marcador al mostrar o descartar el dialogo.
  void consumeAutomixEnd() {
    if (state.automixEnd != null) {
      state = state.copyWith(clearAutomixEnd: true);
    }
  }

  void _clearAutomixEnd() {
    _lastAutomixEnd = null;
    if (state.automixEnd != null) {
      state = state.copyWith(clearAutomixEnd: true);
    }
  }

  /// PENDIENTE-2A: arma de nuevo con nuevo barajado la estacion o carpeta
  /// madre agotada en Automix, limpia [automixEnd] y arranca reproduccion.
  Future<int> rearmAutomixQueue() async {
    final AutomixQueueEnd? end = state.automixEnd ?? _lastAutomixEnd;
    if (end == null) return 0;
    _clearAutomixEnd();
    _refillHeld = false;
    _motherCycleFor = null;
    if (end.kind == AutomixQueueEndKind.folder) {
      await _lists.store.load();
      _lists.reset(persistentFolderKey(end.target));
      await _lists.flush();
      return playMotherFolder(end.target);
    }
    if (end.target == kSimilarStationKey) {
      final String? seed = _similarSeed ?? _live().current;
      if (seed == null) return 0;
      await playSimilarStation(seed);
      return _stationsDoc
              .stations[kSimilarStationKey]
              ?.remainingQueuePaths
              .length ??
          0;
    }
    final GenreSessionDoc d = _stationsDoc;
    final GenreSession? prev = d.stations[end.target];
    final List<String> subs = end.subGenres.isNotEmpty
        ? end.subGenres
        : (prev != null && prev.subGenresChecked.isNotEmpty
              ? prev.subGenresChecked
              : <String>[
                  if (end.target.startsWith('g:')) end.target.substring(2),
                ]);
    if (subs.isEmpty) return 0;
    await _lists.store.load();
    _lists.reset(persistentGenreKey(end.target));
    d.stations[end.target] = GenreSession(
      subGenresChecked: List<String>.from(subs),
    );
    if (d.active == end.target) d.active = null;
    return playStation(end.target, subs);
  }

  /// Gabriel 2026-12-24 20:46: rearmado de Automix en el MISMO genero con
  /// otro shuffle. [pick] no repite el orden en que esas pistas sonaron la
  /// ultima vez ni empieza por [last] (la ultima que sono o la ultima de la
  /// cola). Con una sola pista no hay otro orden posible.
  List<String> _automixRearmShuffle(
    List<String> pick, {
    required List<String> played,
    required String? last,
    required Random rng,
  }) {
    if (pick.length < 2) return pick;
    String k(String x) =>
        x.replaceAll('\\', '/').replaceAll(RegExp('/+'), '/').toLowerCase();
    final Map<String, int> lastAt = <String, int>{};
    for (int i = 0; i < played.length; i++) {
      lastAt[k(played[i])] = i;
    }
    final List<String> prev = List<String>.from(pick)
      ..sort(
        (String a, String b) =>
            (lastAt[k(a)] ?? -1).compareTo(lastAt[k(b)] ?? -1),
      );
    bool sameAsPrev(List<String> xs) {
      for (int i = 0; i < xs.length; i++) {
        if (k(xs[i]) != k(prev[i])) return false;
      }
      return true;
    }

    bool startsWithLast(List<String> xs) =>
        last != null && k(xs.first) == k(last);
    final List<String> out = List<String>.from(pick);
    for (int a = 0; a < 12 && (sameAsPrev(out) || startsWithLast(out)); a++) {
      out.shuffle(rng);
    }
    if (startsWithLast(out)) {
      final int j = out.indexWhere((String x) => k(x) != k(last!));
      if (j > 0) {
        final String t = out[0];
        out[0] = out[j];
        out[j] = t;
      }
    }
    if (sameAsPrev(out)) {
      // Rotar un puesto: cambia el orden y, si el ultimo es [last], no
      // queda primero salvo que todas sean [last].
      final String h = out.removeAt(0);
      out.add(h);
      if (startsWithLast(out)) {
        final int j = out.indexWhere((String x) => k(x) != k(last!));
        if (j > 0) {
          final String t = out[0];
          out[0] = out[j];
          out[j] = t;
        }
      }
    }
    return out;
  }

  /// Radio por generos: con [kStationRefillAt] o menos en cola agrega
  /// [kStationRefillBatch] temas de los generos activos (sin repetir hasta
  /// agotar y luego los recicla; nunca otro genero ni carpeta) con la API publica de Live DJ (addAllTracks).
  /// No corre en Por carpetas, Modo Fiesta, sets de carpeta ni con la radio
  /// propia de Live DJ. Devuelve cuantos entraron.
  Future<int> refillStationIfLow() async {
    if (_refilling || _loading || _folderListening) return 0;
    if (_refillHeld) return 0;
    if (state.fiestaMode) return 0;
    final GenreSessionDoc d = _stationsDoc;
    final String? key = d.active;
    final GenreSession? s = key == null ? null : d.stations[key];
    if (key == null || s == null || !_stationTracked(key)) return 0;
    final bool real = debugStationAppend == null;
    if (real) {
      if (debugStationPlay != null) return 0;
      final LiveDjState ls = ref.read(liveDjProvider);
      if (ls.radioOn || ref.read(liveDjProvider.notifier).setModeActive) {
        return 0;
      }
    }
    final StationLive l = _live();
    if (l.queue.length > kStationRefillAt) return 0;
    _refilling = true;
    try {
      if (key == kSimilarStationKey) return await _refillSimilar(key, s, l);
      final List<String> subs = s.subGenresChecked.isEmpty
          ? <String>[if (key.startsWith('g:')) key.substring(2)]
          : s.subGenresChecked;
      final List<String> exclude = <String>[?l.current, ...l.queue];
      final int want = kStationRefillBatch;
      final List<List<String>> tiers = <List<String>>[
        await _stationPool(key, subs),
      ];
      List<String> pick = stationRefillPick(
        tiers,
        played: s.playedPaths,
        exclude: exclude,
        count: want,
        allowReplay: false,
        rng: debugStationRng,
      );
      final bool automix = _savedModeIsAutomix();
      bool rearmed = false;
      bool newDeck = false;
      if (_libraryIncomplete) return 0;
      if (automix) {
        // Gabriel 2026-12-24 20:46: "se rearma en el mismo genero pero de
        // otra manera shuffle, Radio nunca para". Agotados los generos
        // activos (y sin pendientes ya en cola), Automix rearma ESOS MISMOS
        // generos y filtros, barajados de otra manera; nunca otro genero,
        // otra carpeta ni la biblioteca, y sin aviso de fin de cola.
        if (pick.isEmpty && l.queue.isEmpty) {
          pick = stationRefillPick(
            tiers,
            played: s.playedPaths,
            exclude: exclude,
            count: want,
            rng: debugStationRng,
          );
          rearmed = pick.isNotEmpty;
        }
      } else if (readDjUi(djUiPath()).mode == DjMode.radio) {
        // #11A: mientras queden no sonadas solo entran esas; agotados los
        // sub-generos activos empieza un ciclo completo nuevo.
        if (pick.isEmpty) {
          final List<String> pool = tiers.first;
          if (debugStationCollect == null && pool.isNotEmpty) {
            try {
              preloadQueueBpmFromStore(
                stationWarmWindow(pool, s, limit: kStationStoreWarm),
              );
            } catch (_) {}
          }
          pick = stationNewDeck(
            pool,
            debugStationRng ?? Random(),
            current: l.current,
            queue: l.queue,
            played: s.playedPaths,
            bpmOf: memoryBpm,
            camelotOf: camelotFromPath,
            dnaOf: radioEnergyDnaOf,
            energyContinuity: true,
          );
          newDeck = pick.isNotEmpty;
        }
      } else if (pick.length < want) {
        // DIF-91 (filtro, no orden): en Radio nunca entra otro genero ni el resto de la biblioteca.
        if (readDjUi(djUiPath()).mode != DjMode.radio) {
          final List<String> whole = stationAllSubs(key);
          if (whole.isNotEmpty) tiers.add(await _stationPool(key, whole));
          tiers.add(await _libraryPool());
        }
        pick = stationRefillPick(
          tiers,
          played: s.playedPaths,
          exclude: exclude,
          count: want,
          rng: debugStationRng,
        );
      }
      if (pick.isEmpty || d.active != key) return 0;
      if (rearmed) {
        pick = _automixRearmShuffle(
          pick,
          played: s.playedPaths,
          last: l.current,
          rng: debugStationRng ?? Random(),
        );
      }
      // 2026-12-24 (Gabriel 10:35): en Radio el relleno se ordena desde la
      // ultima de la cola con la misma prioridad (energia primero, luego
      // BPM). Mismas pistas elegidas, solo cambia su orden. Automix igual.
      if (!automix && !newDeck && pick.length > 1) {
        final String? afterFill = l.queue.isNotEmpty ? l.queue.last : l.current;
        pick = stationRefillOrder(
          pick,
          debugStationRng ?? Random(),
          after: afterFill,
          count: pick.length,
          bpmOf: memoryBpm,
          keyOf: camelotFromPath,
          dnaOf: radioEnergyDnaOf,
          energyContinuity: true,
        );
      }
      if (_disposed) return 0;
      final Future<void> Function(List<String>)? hook = debugStationAppend;
      if (hook != null) {
        await hook(pick);
      } else {
        final LiveDjNotifier dj = ref.read(liveDjProvider.notifier);
        dj.addAllTracks(<File>[
          for (final String p in pick) File(p),
        ], preserveOrder: _savedModeIsRadio());
        final LiveDjState now = ref.read(liveDjProvider);
        if (!automix && !now.isPlaying && now.currentTrackPath == null) {
          await dj.togglePlayPause();
        }
      }
      if (_disposed) return 0;
      final GenreSession cur = d.stations[key] ?? s;
      if (newDeck) {
        // Ciclo nuevo: solo queda en curso la que suena (si es del genero).
        final String? now = l.current;
        final bool nowOwn =
            now != null &&
            (_inDescubre(now) ||
                tiers.first.any(
                  (String p) => stationPathKey(p) == stationPathKey(now),
                ));
        d.stations[key] = cur.copyWith(
          currentTrackPath: nowOwn ? now : null,
          positionMs: nowOwn ? l.positionMs : null,
          remainingQueuePaths: <String>[...l.queue, ...pick],
          playedPaths: const <String>[],
        );
        _writeStationQueued(key, const <String>[]);
        _discoveryUsed.clear();
      } else {
        d.stations[key] = cur.copyWith(
          remainingQueuePaths: <String>[...l.queue, ...pick],
        );
      }
      await _saveStations(key);
      return pick.length;
    } finally {
      _refilling = false;
    }
  }

  /// Toda la biblioteca (carpetas de genero), ultimo recurso de la Radio.
  Future<List<String>> _libraryPool() =>
      _stationTracks(<String>[for (final VibeGenre g in state.genres) g.name]);

  // ---- 3.2.44 Por carpetas (sin relleno: al acabar la cola se detiene) ----

  /// Cambia la pestana del panel (se guarda).
  Future<void> setListenTab(String tab) async {
    final String t = listenTabOf(tab);
    if (state.listenTab == t) return;
    state = state.copyWith(listenTab: t);
    await _save();
  }

  /// Carpeta abierta en el navegador de Por carpetas (se guarda).
  Future<void> setFolderBrowse(String? dir) async {
    state = dir == null
        ? state.copyWith(clearFolderBrowse: true)
        : state.copyWith(folderBrowse: dir);
    await _saveFolder(
      dir == null
          ? _folder.copyWith(clearBrowse: true)
          : _folder.copyWith(browse: dir),
    );
  }

  /// true si suena una carpeta de Por carpetas.
  bool get folderListening => _folderListening;

  /// Sesion guardada de Por carpetas (solo lectura).
  FolderListenSession get folderSession => _folder;

  void _leaveFolder() {
    if (state.folderMessage != null) {
      state = state.copyWith(clearFolderMessage: true);
    }
    if (!_folderListening && !_folder.active) return;
    _folderListening = false;
    unawaited(_saveFolder(_folder.copyWith(active: false)));
  }

  /// [Reproducir carpeta en Shuffle]: todas las canciones de [dir] (con sus
  /// subcarpetas) barajadas a la cola de Live DJ. Sin relleno: al acabarse
  /// la cola no suena nada mas y sale [kFolderQueueEndMessage].
  Future<int> playFolderShuffle(String dir) async {
    if (state.busy) return 0;
    state = state.copyWith(busy: true, clearMessage: true);
    try {
      final List<String> all = <String>[
        for (final String p in await listLibraryAudioAsync(<String>[dir]))
          if (!isKaraokeAudioPath(p) && musicPickerShowsFile(p)) p,
      ]..shuffle(debugStationRng ?? Random());
      final List<String> q = folderSetQueue(set: all);
      if (q.isEmpty) {
        state = state.copyWith(message: 'Sin canciones en esta carpeta');
        return 0;
      }
      await _lists.store.load();
      // #CI-FIX-3293: consolidar la estacion saliente en memoria antes de
      // armar la carpeta; su guardado a disco no frena el retorno.
      final Future<void> frozen = freezeActive();
      await _freezeChecked;
      ++_playEpoch;
      final _FolderUndo undo = _folderUndo();
      // La carpeta pasa a activa: la estacion no anota ni se rellena.
      _lists.activeKey = persistentFolderKey(dir);
      _folderListening = true;
      _clearAutomixEnd();
      final String name = dir.split(Platform.pathSeparator).last;
      state = state.copyWith(
        listenTab: kListenTabFolders,
        clearFolderMessage: true,
        message: '$name: ${q.length} canciones en Shuffle',
      );
      // #CI-FIX-3293: guardados encolados (cadenas [_write]/[_folderWrite]);
      // no frenan el arranque ni el retorno.
      unawaited(_save().catchError((Object _) {}));
      unawaited(
        _saveFolder(
        _folder.copyWith(
          folder: dir,
          current: q.first,
          positionMs: 0,
          queue: q.sublist(1),
          active: true,
          mother: false,
        ),
        ).catchError((Object _) {}),
      );
      if (!await _startFolder(q.first, 0, q.sublist(1))) {
        await _undoFolder(undo);
        return 0;
      }
      unawaited(frozen.catchError((Object _) {}));
      return q.length;
    } finally {
      state = state.copyWith(busy: false);
    }
  }

  // ---- 2026-12-09 Por carpetas en Automix y Fiesta: carpetas madre ----

  /// Pista que suena en Live DJ (null si nada suena).
  String? _playingNow() {
    final StationLive Function()? hook = debugStationLive;
    if (hook != null) return hook().current;
    final LiveDjState s = ref.read(liveDjProvider);
    return s.isPlaying ? s.currentTrackPath : null;
  }

  /// Orden de una lista nueva de carpeta madre (las pruebas fijan la semilla).
  List<String> _motherOrder(List<String> xs) {
    final Random? r = debugStationRng;
    return r == null ? folderSetBuildOrder(xs) : (List<String>.from(xs)..shuffle(r));
  }

  /// Canciones de [mother] con sus subcarpetas en ✓ (sin las de ✗, sin _K).
  Future<List<String>> _motherTracks(String mother) async {
    final List<String> listed = <String>[
      for (final String p in await listLibraryAudioAsync(<String>[mother]))
        if (!isKaraokeAudioPath(p) && musicPickerShowsFile(p)) p,
    ];
    return motherFolderTracks(
      listed,
      motherExcludedOf(_folder.excluded, mother),
    );
  }

  /// Subcarpetas en ✗ de [mother] (Por carpetas en Automix y Fiesta).
  List<String> motherExcluded(String mother) =>
      motherExcludedOf(_folder.excluded, mother);

  /// ✓/✗ de [sub] dentro de [mother]; se guarda. Si esa madre es la que
  /// suena, su cola se ajusta sin rearmarse (salen las de ✗, las de ✓ nuevas
  /// van al final).
  /// true si la subcarpeta [sub] de [mother] esta en ✗.
  bool motherSubOff(String mother, String sub) =>
      motherSubExcluded(_folder.excluded, mother, sub);

  Future<void> toggleMotherSub(String mother, String sub) async {
    final Map<String, List<String>> next = motherToggleExcluded(
      _folder.excluded,
      mother,
      sub,
    );
    // La marca se ve al instante; el guardado sigue detras.
    final Future<void> saved = _saveFolder(_folder.copyWith(excluded: next));
    final bool off = motherSubExcluded(next, mother, sub);
    final String name = sub.split(RegExp(r'[\\/]')).last;
    state = state.copyWith(
      message: off ? '$name: fuera de la cola' : '$name: dentro de la cola',
    );
    await saved;
    final String? playingDir = _folder.folder;
    if (_folderListening &&
        _folder.mother &&
        playingDir != null &&
        persistentFolderKey(playingDir) == persistentFolderKey(mother)) {
      await playMotherFolder(mother);
    }
  }

  /// 2026-12-09 (Gabriel pt691u) Por carpetas en Automix y Fiesta: [mother]
  /// es una carpeta madre (Actualidad Español, Música del Momento...). Arma
  /// su cola COMPLETA una sola vez (todas las canciones de sus subcarpetas
  /// en ✓, barajadas) en su lista `folder:<madre>`. Cambiar a otra madre
  /// cambia a la cola de esa; volver sigue donde iba sin rearmar. Solo al
  /// acabarse entera se baraja de nuevo ([_nextMotherCycle]). Con musica
  /// sonando no corta. Radio sigue con [playFolderShuffle].
  Future<int> playMotherFolder(String mother) async {
    if (state.busy) return 0;
    state = state.copyWith(busy: true, clearMessage: true);
    try {
      final List<String> all = await _motherTracks(mother);
      if (all.isEmpty) {
        state = state.copyWith(message: 'Sin canciones en esta carpeta');
        return 0;
      }
      await _lists.store.load();
      // #CI-FIX-3293: consolidar la estacion saliente en memoria antes de
      // armar la carpeta; su guardado a disco no frena el retorno.
      final Future<void> frozen = freezeActive();
      await _freezeChecked;
      ++_playEpoch;
      final _FolderUndo undo = _folderUndo();
      final String key = persistentFolderKey(mother);
      final String? playing = _playingNow();
      final String? prevKey = _lists.activeKey;
      // La que suena queda sonada en la carpeta que deja: al volver no se
      // repite.
      if (playing != null &&
          prevKey != null &&
          prevKey != key &&
          prevKey.startsWith('folder:')) {
        _lists.markPlayed(prevKey, playing);
      }
      final ({String? current, int positionMs, List<String> queue}) plan =
          motherFolderPlan(
            _lists,
            key,
            all,
            exclude: <String>[?playing],
            buildOrder: _motherOrder,
          );
      final String? first = plan.current;
      if (first == null) {
        state = state.copyWith(message: 'Sin canciones en esta carpeta');
        return 0;
      }
      _lists.activeKey = key;
      _lists.saveSoon();
      _folderListening = true;
      _refillHeld = false;
      _clearAutomixEnd();
      _motherCycleFor = null;
      final int n = 1 + plan.queue.length;
      final String name = mother.split(RegExp(r'[\\/]')).last;
      state = state.copyWith(
        listenTab: kListenTabFolders,
        clearFolderMessage: true,
        message: '$name: $n canciones en la cola (completa)',
      );
      // #CI-FIX-3293: guardados encolados (cadenas [_write]/[_folderWrite]);
      // no frenan el arranque ni el retorno.
      unawaited(_save().catchError((Object _) {}));
      unawaited(
        _saveFolder(
        _folder.copyWith(
          folder: mother,
          current: first,
          positionMs: plan.positionMs,
          queue: plan.queue,
          active: true,
          mother: true,
        ),
        ).catchError((Object _) {}),
      );
      if (!await _startFolder(first, plan.positionMs, plan.queue)) {
        await _undoFolder(undo);
        return 0;
      }
      unawaited(frozen.catchError((Object _) {}));
      return n;
    } finally {
      state = state.copyWith(busy: false);
    }
  }

  /// Ultima de la cola de la madre sonando: [current] ya cerro la vuelta.
  String? _motherCycleFor;

  /// La cola de la madre se acabo (suena la ultima): ciclo nuevo con otro
  /// shuffle ("shuffle 2"), sin la que suena, al final de la cola.
  Future<int> _nextMotherCycle(String mother, String current) async {
    final List<String> all = await _motherTracks(mother);
    if (all.isEmpty) return 0;
    await _lists.store.load();
    final String key = persistentFolderKey(mother);
    final List<String> next = nextListSet(
      _lists,
      key,
      all,
      buildOrder: _motherOrder,
      exclude: <String>[current],
    );
    if (next.isEmpty || !_folderListening || _folder.folder != mother) {
      return 0;
    }
    _lists.saveSoon();
    final Future<void> Function(List<String>)? hook = debugStationAppend;
    if (hook != null) {
      await hook(next);
    } else {
      ref.read(liveDjProvider.notifier).addAllTracks(<File>[
        for (final String p in next) File(p),
      ]);
    }
    await _saveFolder(_folder.copyWith(queue: next));
    return next.length;
  }

  /// Por carpetas al reabrir: misma carpeta, pista, segundo y cola si los
  /// archivos existen. Devuelve las pistas que quedaron (0 = nada).
  Future<int> resumeFolderListen() async {
    _dropPendingStation('Por carpetas');
    final FolderListenSession f = _folder;
    final String? dir = f.folder;
    final String? cur = f.current != null && File(f.current!).existsSync()
        ? f.current
        : null;
    final List<String> queue = <String>[
      for (final String p in f.queue)
        if (File(p).existsSync()) p,
    ];
    if (dir == null || (cur == null && queue.isEmpty)) return 0;
    await _lists.store.load();
    final _FolderUndo undo = _folderUndo();
    _lists.activeKey = persistentFolderKey(dir);
    _folderListening = true;
    state = state.copyWith(
      listenTab: kListenTabFolders,
      clearFolderMessage: true,
      message: '${dir.split(Platform.pathSeparator).last}: sigue donde quedó',
    );
    await _saveFolder(f.copyWith(active: true));
    if (!await _startFolder(cur, cur == null ? 0 : f.positionMs, queue)) {
      await _undoFolder(undo);
      return 0;
    }
    return (cur == null ? 0 : 1) + queue.length;
  }

  /// Datos del aviso de reingreso de Por carpetas (null si no hay nada).
  StationResumeInfo? folderResumeInfo() {
    final FolderListenSession f = _folder;
    final String? dir = f.folder;
    if (dir == null || !f.hasSomething) return null;
    final String? cur = f.current != null && File(f.current!).existsSync()
        ? f.current
        : f.queue.firstWhere(
            (String p) => File(p).existsSync(),
            orElse: () => '',
          );
    if (cur == null || cur.isEmpty) return null;
    return StationResumeInfo(
      kListenTabFolders,
      'Por carpetas · ${dir.split(Platform.pathSeparator).last}',
      cur,
      cur == f.current ? f.positionMs : 0,
    );
  }

  /// 3.2.58: lo que cambia al pasar a Por carpetas, para volver atras si
  /// Live DJ rechaza la cola (mezcla en curso en pausa).
  _FolderUndo _folderUndo() => (
    listKey: _lists.activeKey,
    listening: _folderListening,
    folder: _folder,
    tab: state.listenTab,
  );

  Future<void> _undoFolder(_FolderUndo u) async {
    _stationTrace('CARPETA rechazada por Live DJ (mezcla en curso)');
    _lists.activeKey = u.listKey;
    _folderListening = u.listening;
    state = state.copyWith(listenTab: u.tab, message: kFolderMixBusyMessage);
    await _save();
    await _saveFolder(u.folder);
  }

  /// false si Live DJ rechazo la cola (3.2.58).
  Future<bool> _startFolder(String? cur, int pos, List<String> queue) async {
    final Future<void> Function(StationPlan)? hook = debugFolderPlay;
    final StationPlan plan = StationPlan(
      currentTrackPath: cur,
      positionMs: pos,
      queue: queue,
      played: const <String>[],
      resumed: pos > 0,
    );
    if (hook != null) {
      await hook(plan);
      return debugFolderLoadOk?.call(plan) ?? true;
    }
    // loadStation limpia los sets de Live DJ: la cola no se rellena sola.
    final bool loaded = await ref
        .read(liveDjProvider.notifier)
        .loadStation(
          currentPath: cur,
          positionMs: pos,
          queue: <File>[for (final String p in queue) File(p)],
        );
    if (loaded) _ensureFolderTracker();
    return loaded;
  }

  /// Por carpetas: guarda pista, segundo y cola mientras suena y avisa
  /// cuando la cola se acabo (no rellena nada).
  void _ensureFolderTracker() {
    if (_folderTracking) return;
    _folderTracking = true;
    void check({required bool force}) {
      final LiveDjState s = ref.read(liveDjProvider);
      noteFolderPlayback(
        playing: s.isPlaying,
        current: s.currentTrackPath,
        positionMs: s.position.inMilliseconds,
        durationMs: s.duration.inMilliseconds,
        queue: <String>[for (final File f in s.queue) f.path],
        force: force,
      );
    }

    ref.listen<String?>(
      liveDjProvider.select((LiveDjState s) => s.currentTrackPath),
      (String? a, String? b) => check(force: true),
    );
    ref.listen<bool>(
      liveDjProvider.select((LiveDjState s) => s.isPlaying),
      (bool? a, bool b) => check(force: true),
    );
    ref.listen<int>(
      liveDjProvider.select((LiveDjState s) => s.position.inSeconds),
      (int? a, int b) => check(force: false),
    );
  }

  /// 3.2.44 Por carpetas: anota lo que suena (cada [kStationSaveEverySec] s
  /// o con [force]) y, si la cola se acabo, deja el aviso. Publico para las
  /// pruebas (sin decks).
  void noteFolderPlayback({
    required bool playing,
    required String? current,
    required int positionMs,
    required int durationMs,
    required List<String> queue,
    bool force = false,
  }) {
    if (!_folderListening) return;
    final String? dir = _folder.folder;
    final String? a = _lists.activeKey;
    if (dir == null || (a != null && a != persistentFolderKey(dir))) {
      // Otra lista tomo Live DJ (estacion o set): la carpeta queda guardada.
      _leaveFolder();
      return;
    }
    // 2026-12-09: madre de Automix/Fiesta con la ultima sonando: la cola se
    // arma de nuevo (otro shuffle) en vez de detenerse. Gabriel 2026-12-24
    // 20:46: Automix tambien se rearma (salvo Borrar Cola) y no avisa fin.
    if (_folder.mother &&
        queue.isEmpty &&
        current != null &&
        _motherCycleFor != current) {
      _motherCycleFor = current;
      if (!(_savedModeIsAutomix() && _refillHeld)) {
        unawaited(_nextMotherCycle(dir, current).catchError((Object _) => 0));
      }
    }
    if (folderQueueEnded(
      listening: true,
      playing: playing,
      queueLength: queue.length,
      current: current,
      positionMs: positionMs,
      durationMs: durationMs,
    )) {
      if (state.folderMessage != kFolderQueueEndMessage) {
        state = state.copyWith(
          folderMessage: kFolderQueueEndMessage,
          message: kFolderQueueEndMessage,
        );
      }
      unawaited(
        _saveFolder(
          _folder.copyWith(
            clearCurrent: true,
            positionMs: 0,
            queue: const <String>[],
          ),
        ),
      );
      return;
    }
    if (current == null) return;
    final int now = DateTime.now().millisecondsSinceEpoch;
    if (!force &&
        _folderSaveMs >= 0 &&
        now - _folderSaveMs < kStationSaveEverySec * 1000) {
      return;
    }
    _folderSaveMs = now;
    if (state.folderMessage != null) {
      state = state.copyWith(clearFolderMessage: true);
    }
    unawaited(
      _saveFolder(
        _folder.copyWith(
          current: current,
          positionMs: positionMs < 0 ? 0 : positionMs,
          queue: queue,
        ),
      ),
    );
  }

  /// Escritura pendiente de la sesion Por carpetas (pruebas).
  @visibleForTesting
  Future<void> get folderSettled => _folderWrite;

  /// LOOSE-3a: true si [path] es una pista suelta clasificada (esta en
  /// _virtual), comparando la ruta normalizada como los buckets.
  bool isLooseTrack(String path) => _virtual.containsPath(path);

  /// LOOSE-3a: "Cambiar genero" de una pista suelta. Guarda la eleccion en
  /// el indice con manual: true y la mueve dentro de _virtual. No toca el
  /// .mp3 (solo stat), ni la cola activa, ni _stationPool. false si el
  /// destino no es valido o la pista no es suelta (sin cambios).
  Future<bool> setManualGenre(
    String path,
    String stationId,
    String subGenreId,
  ) async {
    if (!isStationSub(stationId, subGenreId)) return false;
    if (!_virtual.containsPath(path)) return false;
    int mt = 0;
    try {
      mt = File(path).statSync().modified.millisecondsSinceEpoch;
    } catch (_) {}
    final TrackGenreIndex idx = TrackGenreIndex.read(trackGenreIndexPath());
    idx.put(path, mt, TrackGenre(stationId, subGenreId, 0), manual: true);
    try {
      await idx.write();
    } catch (_) {
      return false;
    }
    _virtual.movePath(path, TrackGenre(stationId, subGenreId, 0));
    state = state.copyWith(
      stations: groupStations(
        _libraryEntries(state.genres),
        extra: _virtual.counts(),
      ),
    );
    return true;
  }

  /// 3.1.68: un tema aceptado en la bandeja entra ya a su estacion: queda
  /// entre las canciones clasificadas y, si esa estacion es la que suena
  /// con ese sub-genero en visto, va a la cola de Live DJ.
  void injectAccepted(String stationId, String subGenreId, String path) {
    _virtual.add(path, TrackGenre(stationId, subGenreId, 0));
    state = state.copyWith(
      stations: groupStations(
        _libraryEntries(state.genres),
        extra: _virtual.counts(),
      ),
    );
    final String? active = state.activeStation ?? _stationsDoc.active;
    if (active != stationId) return;
    final List<String> subs =
        _stationsDoc.stations[stationId]?.subGenresChecked ?? const <String>[];
    if (subs.isNotEmpty && !subs.contains(subGenreId)) return;
    if (debugStationPlay != null) return;
    if (_discoveryPreDnaOn) {
      unawaited(
        _injectAcceptedMeasured(stationId, path).catchError((Object _) {}),
      );
      return;
    }
    ref.read(liveDjProvider.notifier).addAllTracks(<File>[File(path)]);
  }

  /// 3.1.68 [Buscar Nueva Musica para mis Generos Activos]: el curador busca
  /// temas de los sub-generos en visto de la estacion activa (los mas cortos
  /// primero, hasta [maxSubs]); sin estacion, del genero bloqueado. Devuelve
  /// cuantos temas llegaron a la bandeja.
  Future<int> searchActiveGenres({int perSub = 2, int maxSubs = 3}) async {
    final String? key = state.activeStation ?? _stationsDoc.active;
    final List<String> subs = <String>[
      if (key != null)
        for (final String g
            in _stationsDoc.stations[key]?.subGenresChecked ?? const <String>[])
          if (isStationSub(key, g)) g,
    ];
    if (key == null || subs.isEmpty) {
      if (debugStationFeed != null || debugStationPlay != null) return 0;
      return ref.read(curatorProvider.notifier).discover(count: perSub);
    }
    Map<String, int> counts = const <String, int>{};
    for (final GenreStation s in state.stations) {
      if (s.key == key) counts = s.subCounts;
    }
    subs.sort(
      (String a, String b) => (counts[a] ?? 0).compareTo(counts[b] ?? 0),
    );
    int n = 0;
    for (final String sub in subs.take(maxSubs)) {
      n += (await _fetchFeed(key, <String>[sub], perSub)).length;
    }
    return n;
  }

  /// 3.1.86: pistas de [key] con [subs] (carpetas de genero mas las
  /// clasificadas), sin sonar nada. Mix con Letra arma con esto su cola por
  /// genero.
  Future<List<String>> stationTracksFor(String key, List<String> subs) async =>
      _stationPool(key, subs);

  /// 3.2.2: pistas de [key] con [subs]: carpetas de genero + clasificadas
  /// una a una y, si el filtro tiene sub-generos especificos sin "Todas",
  /// tambien las de carpetas generales (`Rock Mix/`, bucket Todas de
  /// `Rock/Todas`) cuyo sub-genero real por artista/diccionario esta en
  /// visto. Sin repetir. Con "Todas" en visto o sin filtro, como siempre.
  /// 3.2.58: la pista es de la estacion [key] (cualquier sub-genero, o las
  /// sueltas del filtro [checked]) o es una nueva de DESCUBRE. Sin pistas en
  /// la biblioteca (o la estacion parecida) no se filtra nada.
  Future<bool Function(String)> _stationOwns(
    String key,
    List<String> checked,
  ) async {
    if (key == kSimilarStationKey) return (String p) => true;
    final List<String> subs = key.startsWith('g:')
        ? <String>[key.substring(2)]
        : stationAllSubs(key);
    if (subs.isEmpty) return (String p) => true;
    final Set<String> pool = <String>{
      for (final String p in await _stationPool(key, subs)) stationPathKey(p),
      if (checked.isNotEmpty)
        for (final String p in await _stationPool(key, checked))
          stationPathKey(p),
    };
    if (pool.isEmpty) return (String p) => true;
    final String descubre = kDescubreName.toLowerCase();
    // 3.2.58: una nueva de DESCUBRE solo es de la estacion si el curador la
    // busco para ella; la que tiene otro dueno no vuelve a su cola.
    final Map<String, String?> owner = <String, String?>{
      for (final CuratorEntry e in ref.read(curatorProvider).allPending)
        if (e.file.isNotEmpty) _descubreKey(e.file): e.stationId,
    };
    // #11A: al restaurar rige la misma compuerta de genero exacto que al
    // inyectar; una entrada vieja o sin ficha no vuelve a la cola.
    final bool gate = discoveryGenreGateOn();
    final Map<String, CuratorEntry> entries = <String, CuratorEntry>{};
    Map<String, TrackGenre> artists = const <String, TrackGenre>{};
    if (gate) {
      for (final CuratorEntry e in ref.read(curatorProvider).entries) {
        if (e.file.isNotEmpty && e.status != CuratorStatus.rejected) {
          entries[_descubreKey(e.file)] = e;
        }
      }
      if (entries.values.any((CuratorEntry e) => e.verifiedGenre == null)) {
        try {
          final List<String> lib = ref.read(discoveryDedupProvider).libraryPaths;
          if (lib.isNotEmpty) {
            artists = discoveryLibraryArtists(lib, vibeMusicRoot());
          }
        } catch (_) {}
      }
    }
    final Map<String, bool> verdict = <String, bool>{};
    bool genreOk(String k) => verdict[k] ??= () {
      final CuratorEntry? e = entries[k];
      if (e == null) return false;
      final DiscoveryTarget? t = discoveryTargetOf(
        genre: e.genre,
        stationId: e.stationId,
        subGenreId: e.subGenreId,
      );
      if (t != null && t.station != key && universalStation(key) != null) {
        return false;
      }
      return discoveryEntryGenreOk(e, library: artists);
    }();
    return (String p) {
      if (pool.contains(stationPathKey(p))) return true;
      final bool inDescubre = p
          .split(RegExp(r'[\\/]'))
          .any((String seg) => seg.toLowerCase() == descubre);
      if (!inDescubre) return false;
      final String? st = owner[_descubreKey(p)];
      if (gate) return (st == null || st == key) && genreOk(_descubreKey(p));
      return st == null || st == key;
    };
  }

  bool _inDescubre(String p) {
    final String descubre = kDescubreName.toLowerCase();
    return p
        .split(RegExp(r'[\\/]'))
        .any((String seg) => seg.toLowerCase() == descubre);
  }

  /// #11A: nuevas de DESCUBRE guardadas en [s] que siguen siendo de [key].
  Future<bool Function(String)?> _savedDescubre(
    String key,
    List<String> subs,
    GenreSession? s,
  ) async {
    if (s == null) return null;
    final bool any = <String>[
      ?s.currentTrackPath,
      ...s.remainingQueuePaths,
    ].any(_inDescubre);
    if (!any || !_descubreAllowedNow()) return null;
    try {
      final bool Function(String) owns = await _stationOwns(key, subs);
      return (String p) => _inDescubre(p) && owns(p);
    } catch (_) {
      return null;
    }
  }

  Future<List<String>> _stationPool(String key, List<String> subs) async {
    await _awaitLibrary();
    subs = stationExpandWithFallback(key, subs);
    final List<String> own = await _stationFolders(key, subs);
    final List<String> base = _withVirtual(
      stationDropSplit(await _stationTracks(own), own, _split, vibeMusicRoot()),
      key,
      subs,
    );
    if (!stationFiltersSpecificSubs(key, subs)) return base;
    final List<String> folders = stationFallbackFolders(key, subs, <String>[
      for (final VibeGenre g in state.genres) g.name,
    ]);
    final List<String> loose = <String>[
      if (folders.isNotEmpty) ...await _stationTracks(folders),
      ...?_virtual.byStation[key]?[stationFallbackSub(key)],
    ];
    if (loose.isEmpty) return base;
    return mergeStationTracks(
      base,
      stationRefinedTracks(key, subs, loose, root: vibeMusicRoot()),
    );
  }

  Future<int> _subFilterChain = Future<int>.value(0);

  /// 3.2.17 filtro en vivo de sub-generos de la estacion que suena: al
  /// desmarcar uno, sus pendientes salen ya de la cola de Live DJ y de la
  /// lista persistente activa (la que suena y la entrante de un cruce se
  /// quedan); al volver a marcarlo, sus pistas aun no sonadas vuelven a la
  /// cola sin reiniciar la lista. Los toques se aplican en orden. Devuelve
  /// pistas quitadas mas agregadas.
  Future<int> applyLiveSubFilter(String key, List<String> checked) {
    final List<String> subs = List<String>.from(checked);
    final Future<int> run = _subFilterChain
        .catchError((Object _) => 0)
        .then((_) => _applyLiveSubFilter(key, subs));
    _subFilterChain = run;
    return run;
  }

  Future<int> _applyLiveSubFilter(String key, List<String> checked) async {
    if (checked.isEmpty || state.busy || _loading) return 0;
    final GenreSessionDoc d = _stationsDoc;
    final GenreSession? s = d.stations[key];
    if (d.active != key || s == null || !_stationTracked(key)) return 0;
    final List<String> prev = s.subGenresChecked;
    final List<String> off = <String>[
      for (final String g in prev)
        if (!checked.contains(g)) g,
    ];
    final List<String> on = <String>[
      for (final String g in checked)
        if (!prev.contains(g)) g,
    ];
    if (off.isEmpty && on.isEmpty) return 0;
    final int epoch = _playEpoch;
    final List<String> keptPool = await _stationPool(key, checked);
    final List<String> offPool = off.isEmpty
        ? const <String>[]
        : await _stationPool(key, off);
    final List<String> onPool = on.isEmpty
        ? const <String>[]
        : await _stationPool(key, on);
    if (epoch != _playEpoch || d.active != key || state.busy || _loading) {
      return 0;
    }
    final GenreSession now = d.stations[key] ?? s;
    final StationLive live = _live();
    // 2026-12-24: tambien sacar de la cola pistas de DESCUBRE (Internet) que
    // pertenezcan a un sub-genero recien desmarcado.
    final List<String> fullOffPool = <String>[...offPool];
    if (off.isNotEmpty && live.queue.isNotEmpty) {
      final Set<String> offSet = off.toSet();
      final Map<String, CuratorEntry> byFile = <String, CuratorEntry>{};
      try {
        for (final CuratorEntry e in ref.read(curatorProvider).entries) {
          if (e.file.isNotEmpty) byFile[stationPathKey(e.file)] = e;
        }
      } catch (_) {}
      for (final String p in live.queue) {
        final CuratorEntry? ce = byFile[stationPathKey(p)];
        if (ce != null &&
            ce.stationId == key &&
            ce.subGenreId != null &&
            offSet.contains(ce.subGenreId)) {
          fullOffPool.add(p);
          continue;
        }
        final TrackGenre? g = _descubreNameGenre(p);
        if (g != null &&
            g.stationId == key &&
            g.subGenreId != null &&
            offSet.contains(g.subGenreId)) {
          fullOffPool.add(p);
        }
      }
    }
    final StationSubFilter plan = stationSubFilterPlan(
      queue: live.queue,
      current: live.current,
      played: now.playedPaths,
      offPool: fullOffPool,
      onPool: onPool,
      keptPool: keptPool,
    );
    final Set<String> dropKeys = <String>{
      for (final String p in plan.drop) stationPathKey(p),
    };
    // 2026-12-24 (Gabriel 16:06): al volver a marcar un sub-genero, reinsertar
    // respetando el orden vigente (energia primero, luego BPM).
    List<String> addOrdered = plan.add;
    if (addOrdered.length > 1) {
      if (debugStationCollect == null) {
        try {
          preloadQueueBpmFromStore(addOrdered);
        } catch (_) {}
      }
      final List<String> preAfter = <String>[
        for (final String p in live.queue)
          if (!dropKeys.contains(stationPathKey(p))) p,
      ];
      final String? afterAnchor =
          preAfter.isNotEmpty ? preAfter.last : live.current;
      addOrdered = stationRefillOrder(
        addOrdered,
        debugStationRng ?? Random(),
        after: afterAnchor,
        count: addOrdered.length,
        bpmOf: memoryBpm,
        keyOf: camelotFromPath,
        dnaOf: radioEnergyDnaOf,
        energyContinuity: true,
      );
    }
    final bool realDj = debugStationLive == null && debugStationPlay == null;
    if (realDj) {
      final LiveDjNotifier dj = ref.read(liveDjProvider.notifier);
      if (plan.drop.isNotEmpty) dj.dropTracksLive(plan.drop);
      if (addOrdered.isNotEmpty) {
        dj.addAllTracks(<File>[for (final String p in addOrdered) File(p)]);
      }
    }
    final List<String> after = realDj
        ? _live().queue
        : <String>[
            for (final String p in live.queue)
              if (!dropKeys.contains(stationPathKey(p))) p,
          ];
    final Set<String> still = <String>{
      for (final String p in after) stationPathKey(p),
    };
    final Set<String> keptKeys = <String>{
      for (final String p in keptPool) stationPathKey(p),
    };
    final String? ck = live.current == null
        ? null
        : stationPathKey(live.current!);
    _dropFromPersistentList(key, <String>{
      for (final String p in offPool)
        if (!keptKeys.contains(stationPathKey(p)) &&
            !still.contains(stationPathKey(p)) &&
            stationPathKey(p) != ck)
          persistentPathKey(p),
    });
    final Set<String> seen = <String>{};
    d.stations[key] = now.copyWith(
      subGenresChecked: List<String>.from(checked),
      remainingQueuePaths: <String>[
        for (final String p in <String>[...after, ...addOrdered])
          if (seen.add(stationPathKey(p))) p,
      ],
    );
    await _saveStations(key);
    return plan.drop.length + plan.add.length;
  }

  /// 3.2.17: saca de la lista persistente de [station] las pendientes de
  /// [gone] (claves `persistentPathKey`); sonadas y actual se conservan.
  void _dropFromPersistentList(String station, Set<String> gone) {
    if (gone.isEmpty) return;
    final PersistentLists lists = _lists;
    final String lk = persistentGenreKey(station);
    final PersistentList? l = lists.get(lk);
    if (l == null) return;
    final Set<String> keep = <String>{
      ...l.playedKeys,
      if (l.currentPath != null) persistentPathKey(l.currentPath!),
    };
    final List<String> order = <String>[
      for (final String p in l.order)
        if (keep.contains(persistentPathKey(p)) ||
            !gone.contains(persistentPathKey(p)))
          p,
    ];
    if (order.length == l.order.length) return;
    lists.store.put(
      lists.space,
      lk,
      PersistentList(
        order: order,
        played: l.played,
        currentPath: l.currentPath,
        positionMs: l.positionMs,
        updatedAtMs: l.updatedAtMs,
        meta: l.meta,
      ),
    );
  }

  /// Sesion guardada de [key] (sub-generos en visto, pista, segundo).
  GenreSession? stationSession(String key) => _stationsDoc.stations[key];

  /// 3.1.69: estacion de la ultima seleccion (la que suena o la guardada);
  /// null la primera vez.
  String? savedActiveStation() => state.activeStation ?? _stationsDoc.active;

  /// 3.1.72: boton Play redondo a la izquierda de cada estacion. Si [key] ya
  /// es la estacion activa con algo cargado, pausa o reanuda (-1); si no,
  /// suena esa estacion en Shuffle (playStation congela antes la anterior
  /// con su pista y segundo) y devuelve sus pistas.
  Future<int> tapStation(String key, List<String> subGenres) async {
    final bool loaded =
        debugStationToggle != null ||
        ref.read(liveDjProvider).currentTrackPath != null;
    if (key == state.activeStation && loaded && !_folderListening) {
      await toggleStationPause();
      return -1;
    }
    return playStation(key, subGenres);
  }

  /// 3.2.58: Live DJ cambio (pista o play/pausa): reintenta la estacion que
  /// rechazo por una mezcla en curso. El rechazo solo pasa en pausa a mitad
  /// del cruce, asi que se reintenta al volver a sonar (sonando, Live DJ
  /// espera a que termine la mezcla). Devuelve las canciones de la estacion
  /// si entro, 0 si no habia nada pendiente o aun no toca.
  Future<int> notePendingLive({
    required String? current,
    required bool playing,
  }) async {
    final ({String key, List<String> subs, int epoch})? p = _pendingStation;
    if (p == null) return 0;
    if (p.epoch != _playEpoch) {
      _dropPendingStation('otra eleccion');
      return 0;
    }
    if (current == null) {
      _dropPendingStation('musica parada');
      return 0;
    }
    // Sigue en pausa (a mitad del cruce): Live DJ la volveria a rechazar.
    if (!playing) return 0;
    if (state.busy || _loading) return 0;
    _pendingStation = null;
    _pendingTimer?.cancel();
    _pendingTimer = null;
    _stationTrace('ESTACION pendiente ${p.key}: reintento');
    _pendingRetrying = true;
    try {
      return await playStation(p.key, p.subs);
    } finally {
      _pendingRetrying = false;
    }
  }

  /// 3.1.72: pausa o reanuda la estacion que suena (Live DJ).
  Future<void> toggleStationPause() async {
    final Future<void> Function()? hook = debugStationToggle;
    if (hook != null) {
      await hook();
      return;
    }
    if (ref.read(liveDjProvider).currentTrackPath == null) return;
    unawaited(_armResumeTracker());
    await ref.read(liveDjProvider.notifier).togglePlayPause();
  }

  /// t692u (Gabriel 2026-12-09): nuevas de DESCUBRE ya puestas en la cola de
  /// cada estacion (clave de ruta -> ruta). Se guarda en la lista persistente
  /// de la estacion (`genre:<estacion>`, meta `descubreQueued`): cambiar de
  /// estacion o de modo y volver, o reabrir la app, no la vuelve a poner.
  /// Solo se reinicia cuando la cola de esa estacion se acaba y se rearma
  /// (o con "Reiniciar lista", que borra su lista).
  static const String _kDescubreQueuedMeta = 'descubreQueued';

  Future<void> _ensureListsLoaded() async {
    try {
      await _lists.store.load();
    } catch (_) {}
  }

  Set<String> _stationQueuedKeys(String station) {
    final Object? raw =
        _lists.get(persistentGenreKey(station))?.meta[_kDescubreQueuedMeta];
    return <String>{
      if (raw is List)
        for (final Object? e in raw)
          if (e is String && e.isNotEmpty) stationPathKey(e),
    };
  }

  void _writeStationQueued(String station, List<String> paths) {
    final String key = persistentGenreKey(station);
    final PersistentList l =
        _lists.get(key) ??
        const PersistentList(order: <String>[], meta: <String, Object?>{});
    _lists.store.put(
      _lists.space,
      key,
      PersistentList(
        order: l.order,
        played: l.played,
        currentPath: l.currentPath,
        positionMs: l.positionMs,
        updatedAtMs: l.updatedAtMs,
        meta: <String, Object?>{...l.meta, _kDescubreQueuedMeta: paths},
      ),
    );
    _lists.saveSoon();
  }

  void _markStationQueued(String station, Iterable<String> paths) {
    final PersistentList? l = _lists.get(persistentGenreKey(station));
    final Object? raw = l?.meta[_kDescubreQueuedMeta];
    final List<String> out = <String>[
      if (raw is List)
        for (final Object? e in raw)
          if (e is String && e.isNotEmpty) e,
    ];
    final Set<String> seen = <String>{
      for (final String p in out) stationPathKey(p),
    };
    bool changed = false;
    for (final String p in paths) {
      if (seen.add(stationPathKey(p))) {
        out.add(p);
        changed = true;
      }
    }
    if (changed) _writeStationQueued(station, out);
  }
  /// Rutas del curador ya intercaladas por la Radio Descubrimiento.
  final Set<String> _discoveryUsed = <String>{};

  @visibleForTesting
  Set<String> get discoveryUsed => _discoveryUsed;

  /// 3.1.72: enciende o apaga la Radio Descubrimiento. Encendida apaga la
  /// radio de generos vieja (no conviven) e intercala ya los temas nuevos.
  Future<int> setDiscovery(bool on) async {
    state = state.copyWith(
      discoveryOn: on,
      message: on
          ? 'Radio Descubrimiento: temas nuevos entre los tuyos'
          : 'Radio Descubrimiento apagada: solo tu biblioteca',
    );
    if (!on) {
      // 3.2.57: al salir de Radio las nuevas ya puestas salen de la cola.
      _dropDescubreFromQueueIfNotRadio();
      return 0;
    }
    if (debugStationPlay == null && ref.read(liveDjProvider).radioOn) {
      await ref.read(liveDjProvider.notifier).toggleRadio();
    }
    return pumpDiscovery();
  }

  Future<int> toggleDiscovery() => setDiscovery(!state.discoveryOn);

  /// 3.2.46: casilla de la Radio "Nuevas de internet" (se guarda). Apagada:
  /// solo la biblioteca; las nuevas que esperaban en la cola salen (siguen
  /// en Revisar). Encendida con la Radio: entran ya alternadas con las del genero
  /// que suena.
  /// LOOSE-1a: incluye (o retira) la carpeta Descargas del sistema. Se
  /// guarda en `vibeHub.includeDownloads` y se vuelve a escanear.
  Future<void> setIncludeDownloads(bool on) async {
    if (state.includeDownloads == on) return;
    state = state.copyWith(includeDownloads: on);
    await _save();
    await _rescanLoose();
  }

  /// LOOSE-1a: otras carpetas de musica fuera de la biblioteca. Se guarda en
  /// `vibeHub.extraMusicRoots` y se vuelve a escanear.
  Future<void> setExtraMusicRoots(List<String> roots) async {
    state = state.copyWith(extraMusicRoots: List<String>.unmodifiable(roots));
    await _save();
    await _rescanLoose();
  }

  Future<void> _rescanLoose() async {
    for (int i = 0; i < 100 && state.loading; i++) {
      await Future<void>.microtask(() {});
    }
    await refresh();
  }

  Future<int> setRadioInternet(bool on) async {
    if (state.radioInternet == on) return 0;
    state = state.copyWith(
      radioInternet: on,
      message: on
          ? 'Radio: tu biblioteca + nuevas de internet del género que suena'
          : 'Radio: solo tu biblioteca (las nuevas siguen en Revisar)',
    );
    await _save();
    if (!on) {
      final List<String> drop = _discoveryUsed.toList();
      _discoveryUsed.clear();
      if (drop.isNotEmpty) {
        final void Function(List<String>)? hook = debugDiscoveryDrop;
        if (hook != null) {
          hook(drop);
        } else if (debugStationPlay == null) {
          try {
            ref.read(liveDjProvider.notifier).dropTracksLive(drop);
          } catch (_) {}
        }
      }
      // 3.2.58: apagada en Radio = cero nuevas en la cola (tambien las que
      // este Hub no puso: cola restaurada, Seguir escuchando...).
      _dropDescubreFromQueueIfNotRadio();
      return 0;
    }
    return state.discoveryOn ? pumpDiscovery() : 0;
  }

  /// 3.2.30: al reabrir Dj en modo Radio vuelve solo la bandera (sin
  /// bombear temas ni sonar); el primer tema nuevo entra al tocar estacion.
  void restoreDiscoveryFlag(bool on) {
    if (state.discoveryOn == on) return;
    state = state.copyWith(discoveryOn: on);
  }

  /// Cierto si en las proximas pistas de la cola ya no hay tema nuevo.
  bool _discoveryDry() {
    final List<File> q = ref.read(liveDjProvider).queue;
    for (final File f in q.take(kDiscoveryEvery + 1)) {
      if (_discoveryUsed.contains(f.path)) return false;
    }
    return true;
  }

  // ---- 3.2.57 Descubre solo suena en Radio (Automix y Fiesta, nunca) ----

  bool _dropBusy = false;
  bool _dropQueued = false;

  /// Ruta comparable (igual que isDescubrePending).
  String _descubreKey(String p) => p.replaceAll('\\', '/').toLowerCase();

  /// Rutas de las nuevas de DESCUBRE pendientes en el curador.
  Set<String> _pendingDescubreKeys() => <String>{
    for (final CuratorEntry e in ref.read(curatorProvider).pending)
      if (e.file.isNotEmpty) _descubreKey(e.file),
  };

  /// El modo de Dj guardado es Radio (se lee del archivo, no de djUiProvider:
  /// ese provider ya lee este Hub).
  bool _savedModeIsRadio() => readDjUi(djUiPath()).mode == DjMode.radio;

  /// 3.2.58: las nuevas pueden sonar solo en Radio y con "Nuevas de internet"
  /// encendida.
  bool _descubreAllowedNow() => _savedModeIsRadio() && state.radioInternet;

  /// Nuevas pendientes que NO pueden sonar ahora: todas fuera de Radio o con
  /// "Nuevas de internet" apagada; en Radio encendida, ninguna.
  Set<String> _descubreKeysOutsideRadio() {
    final Set<String> keys = _pendingDescubreKeys();
    if (keys.isEmpty || _descubreAllowedNow()) return const <String>{};
    return keys;
  }

  /// Saca de la cola de Live DJ las nuevas de DESCUBRE cuando el modo de Dj
  /// guardado no es Radio (API publica dropTracksLive: la que suena y la
  /// entrante de un cruce no se tocan). Solo actua si hay una en la cola.
  /// Devuelve cuantas salieron.
  int _dropDescubreFromQueueIfNotRadio() {
    if (_dropBusy) return 0;
    final Set<String> pending = _pendingDescubreKeys();
    if (pending.isEmpty) return 0;
    final List<String> drop = <String>[
      for (final String p in _live().queue)
        if (pending.contains(_descubreKey(p))) p,
    ];
    if (drop.isEmpty || _descubreAllowedNow()) return 0;
    _dropBusy = true;
    try {
      _discoveryUsed.removeAll(drop);
      if (debugStationPlay != null) return 0;
      return ref.read(liveDjProvider.notifier).dropTracksLive(drop);
    } finally {
      _dropBusy = false;
    }
  }

  /// Vigila la cola de Live DJ: cada cambio (cola restaurada al abrir, otra
  /// lista, una nueva que entra) se revisa una vez, fuera del cambio mismo
  /// (microtask), y la baja no se vuelve a llamar a si misma.
  void _watchDescubreQueue() {
    bool alive = true;
    ref.onDispose(() => alive = false);
    void queueDrop() {
      if (_dropQueued) return;
      _dropQueued = true;
      scheduleMicrotask(() {
        _dropQueued = false;
        if (alive) _dropDescubreFromQueueIfNotRadio();
      });
    }

    ref.listen<List<File>>(
      liveDjProvider.select((LiveDjState s) => s.queue),
      (List<File>? _, List<File> _) => queueDrop(),
    );
    // La cola ya pudo restaurarse antes de vigilar.
    queueDrop();
  }

  /// 3.1.72: intercala en la cola de Live DJ los temas nuevos del curador de
  /// la estacion activa (los pendientes de su bandeja y, si faltan, pide
  /// mas). Los archivos siguen en la bandeja del curador, fuera de la
  /// biblioteca: nada se escribe en ReGenial sin Aceptar.
  Future<int>? _pumpChain;

  /// 3.2.59: un solo bombeo a la vez. Dos bombeos a la vez (el de
  /// playStation y otro) leian `_discoveryUsed` antes de que el primero lo
  /// anotara y metian la misma nueva dos veces.
  Future<int> pumpDiscovery() {
    final Future<int>? prev = _pumpChain;
    final Future<int> run = (prev ?? Future<int>.value(0))
        .catchError((Object _) => 0)
        .then((int _) => _pumpDiscoveryOnce());
    _pumpChain = run;
    run.whenComplete(() {
      if (identical(_pumpChain, run)) _pumpChain = null;
    }).catchError((Object _) => 0);
    return run;
  }

  /// #11B: nuevas cuya medicion previa fallo en esta sesion.
  final Set<String> _preDnaFailed = <String>{};

  bool _hasPreDna(String p) {
    if (memoryBpm(p) <= 0) return false;
    try {
      return radioEnergyDnaOf(p)?.energyLevel != null;
    } catch (_) {
      return false;
    }
  }

  /// #11B: deja BPM y ADN de [p] guardados en el store antes de calcular su
  /// posicion en la cola. Mismo pipeline Rust del backfill
  /// ([measureAndStampBpm] + [fillTrackDnaIfStale], un trabajo pesado a la
  /// vez). Con [dance] tambien mide la probabilidad bailable (regla doble de
  /// Musica del Momento). Nunca lanza; false si no se pudo medir a tiempo.
  Future<bool> _ensureDiscoveryPreDna(String p, {bool dance = false}) async {
    bool danceOk() {
      if (!dance) return true;
      try {
        return FiestaFeatureCache.peekProb(p) != null;
      } catch (_) {
        return false;
      }
    }

    if (_hasPreDna(p) && danceOk()) return true;
    final String k = stationPathKey(p);
    if (_preDnaFailed.contains(k)) return false;
    bool expired = false;
    Future<void> run() async {
      final Future<DiscoveryPreDnaSample?> Function(String)? fake =
          debugDiscoveryPreDna;
      if (fake != null) {
        final DiscoveryPreDnaSample? s = await fake(p);
        if (s == null || expired) return;
        final double bpm = TrackTags.musicalBpm(s.bpm);
        if (bpm <= 0) return;
        stampBackfill(p, bpm);
        TrackTags.rememberBpm(p, bpm);
        await saveTrackDna(p, s.dna);
        final double? prob = s.danceProb;
        if (prob != null) {
          FiestaFeatureCache.put(p, const <String, double>{}, prob, 0);
          await FiestaFeatureCache.flush();
        }
        return;
      }
      if (memoryBpm(p) <= 0) {
        final double bpm = TrackTags.musicalBpm(
          await HeavyWorkGate.run('bpm-backfill', () => measureAndStampBpm(p)),
        );
        if (bpm <= 0) return;
        TrackTags.rememberBpm(p, bpm);
      }
      if (expired) return;
      if (!_hasPreDna(p)) await fillTrackDnaIfStale(p);
      if (expired) return;
      if (!danceOk()) {
        await analyzeFiestaFeatures(p, offMain: true);
        await FiestaFeatureCache.flush();
      }
    }

    try {
      await run().timeout(
        debugDiscoveryPreDnaTimeout ?? kDiscoveryPreDnaTimeout,
        onTimeout: () {
          expired = true;
        },
      );
    } catch (_) {}
    final bool ok = !expired && _hasPreDna(p) && danceOk();
    if (!ok) _preDnaFailed.add(k);
    return ok;
  }

  /// #11B: solo las nuevas que ya tienen (o acaban de medir) BPM y ADN. Las
  /// que fallan se omiten y quedan pendientes en DESCUBRE.
  Future<List<String>> _preDnaReady(String key, List<String> paths) async {
    try {
      await warmTrackDnaFor(paths);
      EnergyScale.load();
      preloadQueueBpmFromStore(paths);
    } catch (_) {}
    final bool doubleRule = internetDoubleRuleFor(key);
    final Map<String, CuratorEntry> byFile = <String, CuratorEntry>{
      if (doubleRule)
        for (final CuratorEntry e in ref.read(curatorProvider).entries)
          stationPathKey(e.file): e,
    };
    final List<String> out = <String>[];
    for (final String p in paths) {
      if (_disposed) return <String>[];
      if (doubleRule) {
        final CuratorEntry? e = byFile[stationPathKey(p)];
        final MapEntry<String, String>? sub = e == null
            ? null
            : stationSubOfCurator(
                stationId: e.stationId,
                subGenreId: e.subGenreId,
                genre: e.genre,
                title: e.title,
              );
        // Otro sub-genero: la regla doble lo deja fuera sin medirlo.
        final InternetDoubleRule pre = internetDoubleRuleCheck(
          key,
          p,
          sub: sub,
          level: null,
          danceProb: null,
        );
        if (pre == InternetDoubleRule.otherSub) continue;
      }
      if (await _ensureDiscoveryPreDna(p, dance: doubleRule)) out.add(p);
    }
    return out;
  }

  /// #11B: un tema aceptado entra a la cola con su BPM y ADN ya medidos.
  Future<void> _injectAcceptedMeasured(String stationId, String path) async {
    try {
      await warmTrackDnaFor(<String>[path]);
      EnergyScale.load();
      preloadQueueBpmFromStore(<String>[path]);
    } catch (_) {}
    if (!await _ensureDiscoveryPreDna(path)) return;
    if (_disposed) return;
    if ((state.activeStation ?? _stationsDoc.active) != stationId) return;
    ref.read(liveDjProvider.notifier).addAllTracks(<File>[File(path)]);
  }

  Future<int> _pumpDiscoveryOnce() async {
    // 3.2.46: con origen "solo mi biblioteca" no entra nada de internet.
    if (!state.discoveryOn || !state.radioInternet) return 0;
    final String? key = state.activeStation ?? _stationsDoc.active;
    if (key == null) return 0;
    final List<String> subs =
        _stationsDoc.stations[key]?.subGenresChecked ?? const <String>[];
    // t692u / #15: lo ya puesto, sonando o reproducido en este ciclo de ESTA
    // estacion no vuelve a entrar hasta que reinicie la cola/ciclo.
    await _ensureListsLoaded();
    final StationLive liveNow =
        _live();
    final Set<String> used = discoveryCycleExcludedKeys(
      usedInMemory: _discoveryUsed,
      queuedInCycle: _stationQueuedKeys(key),
      session: _stationsDoc.stations[key],
      persistentList: _lists.get(persistentGenreKey(key)),
      liveCurrent: liveNow.current,
      liveQueue: liveNow.queue,
    );
    final List<String> ready = <String>[];
    if (debugStationFeed == null && debugStationPlay == null) {
      // 3.2.46: solo las del genero que suena (las otras quedan en Revisar).
      ready.addAll(
        stationNewArrivals(
          ref.read(curatorProvider).pending,
          key,
          used: used,
          allowedSubs: subs,
        ),
      );
    }
    if (ready.length < 2) {
      for (final String p in await _fetchFeed(key, subs, 2)) {
        if (!used.contains(p) &&
            !used.contains(stationPathKey(p)) &&
            !ready.contains(p)) {
          ready.add(p);
        }
      }
    }
    // 3.1.87: nada que el usuario ya tenga o ya descarto entra a la cola.
    ready.removeWhere((String p) => used.contains(stationPathKey(p)));
        final List<String> fresh = await _dedupRadio(ready);
    ready
      ..clear()
      ..addAll(fresh);
    if (ready.isEmpty || !state.discoveryOn) return 0;
    // #11B: BPM y ADN medidos y guardados ANTES de la regla doble y del
    // reparto, tambien cuando llega una sola nueva.
    if (_discoveryPreDnaOn) {
      final List<String> measured = await _preDnaReady(key, ready);
      if (_disposed || !state.radioInternet) return 0;
      if ((state.activeStation ?? _stationsDoc.active) != key) return 0;
      ready
        ..clear()
        ..addAll(measured);
      if (ready.isEmpty || !state.discoveryOn) return 0;
    }
    // 2026-12-24 (Gabriel 11:21): regla doble SOLO en Musica del Momento.
    // Una nueva de Internet entra solo si su sub-genero es propio de la
    // estacion (Pop, Reggaeton, HipHop, Electronica, R&B) y no es balada
    // (nivel de energia <= 2 Y probabilidad bailable < 0,5). Si falta el
    // nivel o la probabilidad se leen del disco antes de decidir; si sigue
    // sin datos, no entra todavia. Lo que no entra queda pendiente en
    // DESCUBRE (no se borra ni se marca como usado).
    if (internetDoubleRuleFor(key)) {
      try {
        await warmTrackDnaFor(ready);
      } catch (_) {}
      try {
        EnergyScale.load();
      } catch (_) {}
      final Map<String, CuratorEntry> byFile = <String, CuratorEntry>{
        for (final CuratorEntry e in ref.read(curatorProvider).entries)
          stationPathKey(e.file): e,
      };
      final List<String> pass = <String>[];
      for (final String p in ready) {
        final CuratorEntry? e = byFile[stationPathKey(p)];
        final MapEntry<String, String>? sub = e == null
            ? null
            : stationSubOfCurator(
                stationId: e.stationId,
                subGenreId: e.subGenreId,
                genre: e.genre,
                title: e.title,
              );
        double? prob;
        try {
          prob = FiestaFeatureCache.peekProb(p);
        } catch (_) {}
        final InternetDoubleRule v = internetDoubleRuleCheck(
          key,
          p,
          sub: sub,
          level: radioEnergyDnaOf(p)?.energyLevel,
          danceProb: prob,
        );
        if (v == InternetDoubleRule.allow) pass.add(p);
      }
      ready
        ..clear()
        ..addAll(pass);
      if (ready.isEmpty || !state.discoveryOn) return 0;
    }
    _discoveryUsed.addAll(ready);
    _markStationQueued(key, ready);
    // 2026-12-09 (Gabriel pt690u): las nuevas ALTERNAN con la biblioteca (1 de
    // la biblioteca, 1 nueva), despues de lo que fija el candado; API publica.
    // 3.2.84 (Gabriel 2026-12-24): misma cantidad y mismas posiciones; solo
    // se elige que nueva va en cada hueco para que encaje en BPM y energia
    // con sus vecinas (sin saltos tipo 115 -> 87).
    List<String> ordered = ready;
    // 2026-12-24: nivel de energia y BPM de las nuevas cargados del disco
    // antes de repartirlas; sin ellos discoveryOrderForSlots empataba y
    // dejaba el orden de llegada (Risk It All, balada, tras Ras Tas Tas).
    // #11B: tambien con una sola nueva (sin el atajo de `length > 1`).
    try {
      await warmTrackDnaFor(ready);
      EnergyScale.load();
      preloadQueueBpmFromStore(ready);
    } catch (_) {}
    try {
      final List<String> fresh = liveDjFreshTracks(
        ref.read(liveDjProvider).queue,
        <File>[for (final String p in ready) File(p)],
        ref.read(liveDjProvider).currentTrackPath,
      ).map((File f) => f.path).toList();
      final List<String> queue = _live().queue;
      if (_discoveryPreDnaOn) {
        // Vecinas de los huecos con sus datos del store en memoria.
        final List<String> near = queue.take(fresh.length + 2).toList();
        try {
          await warmTrackDnaFor(near);
          preloadQueueBpmFromStore(near);
        } catch (_) {}
      }
      ordered = discoveryOrderForSlots(
        queue,
        fresh,
        every: kDiscoveryAlternate,
        bpmOf: memoryBpm,
        levelOf: (String p) => radioEnergyDnaOf(p)?.energyLevel,
      );
    } catch (_) {
      ordered = ready;
    }
    return ref.read(liveDjProvider.notifier).interleaveDiscovery(<File>[
      for (final String p in ordered) File(p),
    ], every: kDiscoveryAlternate);
  }
}

/// 3.1.72: Live DJ sonando (para el Play/Pausa de cada estacion). Sin
/// decks disponibles (p. ej. pruebas sin media_kit) es false.
final stationLivePlayingProvider = Provider<bool>((ref) {
  try {
    return ref.watch(liveDjProvider.select((LiveDjState s) => s.isPlaying));
  } catch (_) {
    return false;
  }
});

final vibeHubProvider = NotifierProvider<VibeHubNotifier, VibeHubState>(
  VibeHubNotifier.new,
);

/// true si el modo Dj activo es Radio. Lo leen las vistas de Por carpetas
/// (carpetas no importa a dj; el Hub ya lo hace) para que el aviso "Sin
/// subcarpetas: reproduce esta carpeta" sea solo de Radio.
final hubRadioModeProvider = Provider<bool>(
  (Ref ref) =>
      ref.watch(djUiProvider.select((DjUiState u) => u.mode)) == DjMode.radio,
);

/// 3.2.44: todos los sub-generos de la estacion [key] (estacion completa).
List<String> stationAllSubs(String key) => <String>[
  for (final StationSub s
      in universalStation(key)?.subs ?? const <StationSub>[])
    s.label,
];

/// 3.2.2: true si [subs] filtra sub-generos especificos de [key] sin su
/// bucket general ("Todas"): hay que buscar en las carpetas generales.
bool stationFiltersSpecificSubs(String key, List<String> subs) {
  final String? all = stationFallbackSub(key);
  if (all == null || subs.contains(all)) return false;
  return subs.any((String s) => isStationSub(key, s));
}

/// 3.2.2: carpetas de la biblioteca que caen en el bucket general de [key]
/// (p. ej. `Rock Mix` -> Rock > Todas). Vacio si no hace falta refinar.
List<String> stationFallbackFolders(
  String key,
  List<String> subs,
  Iterable<String> library,
) {
  if (!stationFiltersSpecificSubs(key, subs)) return const <String>[];
  final String? all = stationFallbackSub(key);
  return <String>[
    for (final String f in library)
      if (stationSubOf(f) case final MapEntry<String, String> m
          when m.key == key && m.value == all)
        f,
  ];
}

/// 3.2.2: de [tracks] (carpetas generales / bucket Todas), las que el
/// diccionario de artistas y palabras clave pone en uno de los
/// sub-generos especificos de [subs] (ver [stationTrackGenre]).
List<String> stationRefinedTracks(
  String key,
  List<String> subs,
  Iterable<String> tracks, {
  String? root,
}) {
  final Set<String> want = <String>{
    for (final String s in subs)
      if (isStationSub(key, s) && s != stationFallbackSub(key)) s,
  };
  if (want.isEmpty) return const <String>[];
  final List<String> out = <String>[];
  for (final String p in tracks) {
    final TrackGenre g = stationTrackGenre(p, root: root);
    if (g.stationId == key && want.contains(g.subGenreId)) out.add(p);
  }
  return out;
}

/// 3.2.17: resultado del filtro en vivo de sub-generos.
class StationSubFilter {
  const StationSubFilter(this.drop, this.add);

  /// Pendientes de la cola que salen (sub-genero desmarcado).
  final List<String> drop;

  /// Pistas del sub-genero remarcado que aun no sonaron ni estan en cola.
  final List<String> add;
}

/// 3.2.17: que sale y que vuelve al desmarcar/marcar sub-generos de la
/// estacion que suena. Sale de [queue] lo de [offPool] que no esta en
/// [keptPool] (otro sub-genero en visto lo sigue pidiendo); la que suena
/// ([current]) nunca esta en la cola. Vuelve de [onPool] lo que no sono
/// ([played]), no suena y no esta en la cola. Sin I/O.
StationSubFilter stationSubFilterPlan({
  required List<String> queue,
  required String? current,
  required List<String> played,
  required List<String> offPool,
  required List<String> onPool,
  required List<String> keptPool,
}) {
  final Set<String> kept = <String>{
    for (final String p in keptPool) stationPathKey(p),
  };
  final Set<String> off = <String>{
    for (final String p in offPool)
      if (!kept.contains(stationPathKey(p))) stationPathKey(p),
  };
  final String? ck = current == null ? null : stationPathKey(current);
  final List<String> drop = <String>[
    for (final String p in queue)
      if (off.contains(stationPathKey(p)) && stationPathKey(p) != ck) p,
  ];
  final Set<String> dropKeys = <String>{
    for (final String p in drop) stationPathKey(p),
  };
  final Set<String> seen = <String>{
    for (final String p in queue)
      if (!dropKeys.contains(stationPathKey(p))) stationPathKey(p),
    ?ck,
    for (final String p in played) stationPathKey(p),
  };
  final List<String> add = <String>[
    for (final String p in onPool)
      if (seen.add(stationPathKey(p))) p,
  ];
  return StationSubFilter(drop, add);
}

/// 3.2.2: [base] mas [extra] sin repetir (por [stationPathKey]).
List<String> mergeStationTracks(List<String> base, Iterable<String> extra) {
  final Set<String> seen = <String>{
    for (final String p in base) stationPathKey(p),
  };
  return <String>[
    ...base,
    for (final String p in extra)
      if (seen.add(stationPathKey(p))) p,
  ];
}

/// 3.2.58: estado previo de Por carpetas (ver `_folderUndo`).
typedef _FolderUndo = ({
  String? listKey,
  bool listening,
  FolderListenSession folder,
  String tab,
});
