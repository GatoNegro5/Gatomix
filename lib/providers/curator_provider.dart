import 'dart:async';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../core/brand_paths.dart'
    show descubreDir, migrateBrandFile, kDiscoveryDiscardsName, kOldDiscoveryDiscardsName;
import '../core/discovery_dedup_controller.dart';
import '../core/folder_router.dart' show routeIntoRegenial;
import '../core/genre_stations.dart'
    show isStationSub, registerSavedTrack, stationSaveDir, stationSubOf;
import '../core/library_guard.dart' show libraryWriteBlocked;
import '../core/lyric_files.dart' show lrcPathForAudio;
import '../core/mode_session.dart'
    show automixStateName, automixStatePath, liveDjStatePath, readModeDoc, sessionDir;
import '../core/persistent_lists.dart';
import '../core/radio_one_click.dart';
import '../services/smart_discovery_service.dart';
import '../ui/workspaces/yt_workspace.dart' show moveFile;
import 'automix_provider.dart';
import 'db_provider.dart';
import 'nlp_provider.dart';
import 'session_provider.dart';

/// 3.1.53 Curator Inbox: estado de la bandeja de revision y acciones del
/// usuario (agregar, descartar, buscar mas, ver despues).

/// Solo pruebas: servicio con buscador y descargador falsos.
@visibleForTesting
SmartDiscoveryService? debugCuratorService;

/// Solo pruebas: registro en la base local sin Isar.
@visibleForTesting
Future<void> Function(String path, String genre)? debugCuratorRegister;

/// 3.2.57 Solo pruebas: _dj_ui.json en %TEMP% (modo de Dj guardado).
/// Bajo `flutter test` sin esto no hay disco (igual que `djUiPath`).
@visibleForTesting
String? debugCuratorDjUiPath;

/// 3.2.57 Solo pruebas: archivo de estado del Hub (`automix.json`) en
/// %TEMP%, de donde se lee `vibeHub.internet`.
@visibleForTesting
String? debugCuratorHubStatePath;

/// Solo pruebas: no programar el worker diario.
@visibleForTesting
bool debugDisableCuratorWorker = false;

/// 3.1.87 Solo pruebas: JSON de descartes de la Radio en %TEMP%.
@visibleForTesting
String? debugDiscoveryDiscardPath;

/// 3.1.87: biblioteca en %TEMP% (pruebas): nada se lee ni escribe en las
/// carpetas reales del usuario.
bool _inTemp(String path) => path
    .replaceAll('\\', '/')
    .toLowerCase()
    .startsWith(Directory.systemTemp.path.replaceAll('\\', '/').toLowerCase());

/// 3.2.44 Solo pruebas: carpeta de Musica falsa para el anti-duplicados.
@visibleForTesting
String? debugDiscoveryMusicRoot;

/// 3.2.44: carpeta de Musica completa que indexa el anti-duplicados (null
/// con la biblioteca en %TEMP% y sin ruta de pruebas: nunca la real).
String? discoveryMusicRoot() {
  final String? o = debugDiscoveryMusicRoot;
  if (o != null) return o;
  final String lib = vibeMusicRoot();
  if (_inTemp(lib)) return null;
  // vibeMusicRoot es `Musica/ReGenial` o, sin ReGenial, `Musica`.
  final String name = lib.replaceAll('\\', '/').split('/').last.toLowerCase();
  return name == 'regenial' ? Directory(lib).parent.path : lib;
}

/// 3.1.87: huellas descartadas (null con la biblioteca en %TEMP% y sin
/// ruta propia: solo en memoria, nunca la carpeta real de sesiones).
String? discoveryDiscardPath() {
  final String? o = debugDiscoveryDiscardPath;
  if (o != null) return o;
  if (_inTemp(vibeMusicRoot())) return null;
  return migrateBrandFile(
    sessionDir(),
    kOldDiscoveryDiscardsName,
    kDiscoveryDiscardsName,
  );
}

/// 3.1.87: anti-duplicados de la Radio Descubrimiento (biblioteca local +
/// descartes, O(1)).
final discoveryDedupProvider = Provider<DiscoveryDedupController>(
  (ref) => DiscoveryDedupController(discardPath: discoveryDiscardPath()),
);

/// 3.1.87: arma una vez el indice de huellas de la biblioteca (listado
/// async y huellas en isolate; solo lectura) y de la carpeta de guardado de
/// la Radio. 3.2.10: tambien [descubre] (`Musica/DESCUBRE`, la bandeja):
/// la Radio no vuelve a bajar lo que ya espera ahi. El indice se arma antes
/// de bajar: un tema recien bajado no se bloquea a si mismo.
Future<void> ensureDiscoveryLibrary(
  DiscoveryDedupController d, {
  String? descubre,
  bool excludeInbox = false,
}) => d.ensureLibrary(() async {
  final List<String> all = await listLibraryAudioAsync(<String>[
    vibeMusicRoot(),
    // 3.2.44: toda la carpeta de Musica (ReGenial incluido): el curador
    // nunca baja lo que ya existe en ella.
    ?discoveryMusicRoot(),
    if (!_inTemp(vibeMusicRoot()) || _inTemp(radioFallbackRoot()))
      radioFallbackRoot(),
    if (descubre != null && (!_inTemp(vibeMusicRoot()) || _inTemp(descubre)))
      descubre,
  ]);
  // 3.2.58: [excludeInbox] deja fuera la bandeja (`Musica/DESCUBRE`): para
  // saber que pendientes ya estan en la biblioteca, sus propios archivos no
  // cuentan (el anti-duplicados normal si la incluye: lo que espera en ella
  // tampoco se vuelve a bajar).
  final String? inbox = descubre ?? descubreDir();
  if (!excludeInbox || inbox == null) return all;
  final String pre = '${inbox.replaceAll('\\', '/').toLowerCase()}/';
  return <String>[
    for (final String p in all)
      if (!p.replaceAll('\\', '/').toLowerCase().startsWith(pre)) p,
  ];
});

/// Solo pruebas: archivos `persistent_lists.json` donde inyectar.
@visibleForTesting
List<String>? debugCuratorListsPaths;

/// 3.2.10: archivos de listas persistentes (Automix y Live DJ). Con la
/// biblioteca en %TEMP% y sin ruta de pruebas no hay ninguno.
List<String> _persistentListsPaths() {
  final List<String>? o = debugCuratorListsPaths;
  if (o != null) return o;
  final String? fixed = debugPersistentListsPath;
  if (fixed != null) return <String>[fixed];
  if (_inTemp(vibeMusicRoot())) return const <String>[];
  return <String>{
    persistentListsPathNear(automixStatePath()),
    persistentListsPathNear(liveDjStatePath()),
  }.toList();
}

/// 3.2.10: suma [path] al final de las pendientes de las listas que YA
/// existen en [store] (Automix y Live DJ): `genre:<stationId>` y las
/// `folder:` que contienen su carpeta (salvo [skipFolder], la bandeja).
/// No reinicia nada: sonadas, actual y segundo quedan igual. Devuelve
/// `espacio|clave` de cada lista tocada.
List<String> persistentInjectTrack(
  PersistentListsStore store,
  String path, {
  String? stationId,
  String? skipFolder,
}) {
  final List<String> out = <String>[];
  final String pk = persistentPathKey(path);
  final int cut = pk.lastIndexOf('/');
  final String dirKey = cut <= 0 ? pk : pk.substring(0, cut);
  final String? genreKey = stationId == null || stationId.isEmpty
      ? null
      : persistentGenreKey(stationId);
  final String? skip = skipFolder == null
      ? null
      : persistentFolderKey(skipFolder);
  for (final String space in <String>[
    kPersistentSpaceAutomix,
    kPersistentSpaceLiveDj,
  ]) {
    for (final MapEntry<String, PersistentList> e
        in store.listsOf(space).entries) {
      final String key = e.key;
      bool match = key == genreKey;
      if (!match && key.startsWith('folder:') && key != skip) {
        final String f = key.substring('folder:'.length);
        match = dirKey == f || dirKey.startsWith('$f/');
      }
      if (!match) continue;
      final PersistentList l = e.value;
      if (l.order.any((String p) => persistentPathKey(p) == pk)) continue;
      store.put(
        space,
        key,
        PersistentList(
          order: <String>[...l.order, path],
          played: l.played,
          currentPath: l.currentPath,
          positionMs: l.positionMs,
          updatedAtMs: l.updatedAtMs,
          meta: l.meta,
        ),
      );
      out.add('$space|$key');
    }
  }
  return out;
}

class CuratorState {
  const CuratorState({
    this.entries = const <CuratorEntry>[],
    this.lastRun = const <String, String>{},
    this.busy = false,
    this.message,
    this.libraryDuplicates = const <String, String>{},
  });

  final List<CuratorEntry> entries;
  final Map<String, String> lastRun;
  final bool busy;
  final String? message;

  /// 3.2.58: pendientes cuyo tema ya esta en la biblioteca (id -> ruta de la
  /// biblioteca). No se borran: solo dejan de verse en Revisar y de entrar a
  /// la cola de la Radio (ver [CuratorNotifier.findLibraryDuplicates]).
  final Map<String, String> libraryDuplicates;

  /// Todos los pendientes, tambien los repetidos de la biblioteca.
  List<CuratorEntry> get allPending => <CuratorEntry>[
    for (final CuratorEntry e in entries)
      if (e.status == CuratorStatus.pending) e,
  ];

  /// Lo que hay por revisar: pendientes que NO estan ya en la biblioteca.
  List<CuratorEntry> get pending => <CuratorEntry>[
    for (final CuratorEntry e in allPending)
      if (!libraryDuplicates.containsKey(e.id)) e,
  ];

  CuratorState copyWith({
    List<CuratorEntry>? entries,
    Map<String, String>? lastRun,
    bool? busy,
    String? message,
    Map<String, String>? libraryDuplicates,
  }) => CuratorState(
    entries: entries ?? this.entries,
    lastRun: lastRun ?? this.lastRun,
    busy: busy ?? this.busy,
    message: message,
    libraryDuplicates: libraryDuplicates ?? this.libraryDuplicates,
  );
}

/// 3.2.57: `_dj_ui.json` (modo de Dj guardado). Copia de `djUiPath` de
/// `dj_ui_provider.dart` sin importarlo (guardia de dependencias): bajo
/// `flutter test` no hay disco salvo la ruta de pruebas.
String? _curatorSavedDjUiPath() {
  final String? dbg = debugCuratorDjUiPath;
  if (dbg != null) return dbg;
  if (Platform.environment['FLUTTER_TEST'] == 'true') return null;
  try {
    return '${sessionDir()}${Platform.pathSeparator}_dj_ui.json';
  } catch (_) {
    return null;
  }
}

/// 3.2.57: archivo de estado del Hub (`automix.json`), el mismo que usa
/// `VibeHubNotifier` para guardar `vibeHub.internet`. Sin migracion: solo
/// se lee.
String? _curatorHubStatePath() {
  final String? dbg = debugCuratorHubStatePath;
  if (dbg != null) return dbg;
  try {
    return '${sessionDir()}${Platform.pathSeparator}$automixStateName';
  } catch (_) {
    return null;
  }
}

/// 3.2.57 (Gabriel pt676u): solo RADIO baja canciones nuevas de internet.
/// Cierto solo si el modo de Dj guardado es Radio y "Nuevas de internet"
/// (`vibeHub.internet`) no esta apagada.
bool _curatorDownloadAllowed() {
  final String? ui = _curatorSavedDjUiPath();
  if (ui == null) return false;
  if (readModeDoc(ui)['mode'] != 'radio') return false;
  final String? hub = _curatorHubStatePath();
  if (hub == null) return true;
  final Object? v = readModeDoc(hub)['vibeHub'];
  return !(v is Map && v['internet'] == false);
}

class CuratorNotifier extends Notifier<CuratorState> {
  late SmartDiscoveryService _service;
  late CuratorInboxStore _store;
  Timer? _daily;

  @override
  CuratorState build() {
    _service = debugCuratorService ?? SmartDiscoveryService();
    _store = CuratorInboxStore(_service.inboxDir);
    ref.onDispose(() => _daily?.cancel());
    final CuratorInboxData d = _store.load();
    // Un pendiente cuyo archivo ya no existe no se muestra.
    final List<CuratorEntry> entries = <CuratorEntry>[
      for (final CuratorEntry e in d.entries)
        if (e.status != CuratorStatus.pending || File(e.file).existsSync()) e,
    ];
    // 3.2.58: en la app real, al abrir se revisa la bandeja contra Musica.
    if (Platform.environment['FLUTTER_TEST'] != 'true') {
      scheduleMicrotask(
        () => unawaited(
          findLibraryDuplicates().then((_) {}).catchError((Object _) {}),
        ),
      );
    }
    return CuratorState(entries: entries, lastRun: d.lastRun);
  }

  /// 3.2.58 (Gabriel pt687u): "hay varias canciones en por revisar que ya
  /// tengo en la carpeta". Compara cada pendiente con la biblioteca (Musica
  /// completa sin DESCUBRE) por artista y titulo y devuelve
  /// `ruta en DESCUBRE -> ruta en la biblioteca`. Los repetidos dejan de
  /// salir en Revisar y en la cola de la Radio; NO se borra ni se mueve nada.
  Future<Map<String, String>> findLibraryDuplicates() async {
    final DiscoveryDedupController lib = DiscoveryDedupController();
    await ensureDiscoveryLibrary(
      lib,
      descubre: _service.inboxDir,
      excludeInbox: true,
    );
    final Map<String, String> byPath = <String, String>{};
    final Map<String, String> byId = <String, String>{};
    for (final CuratorEntry e in state.allPending) {
      if (e.file.isEmpty) continue;
      final String? hit = lib.libraryMatch(filename: e.file);
      if (hit == null || hit.isEmpty) continue;
      byPath[e.file] = hit;
      byId[e.id] = hit;
    }
    state = state.copyWith(message: state.message, libraryDuplicates: byId);
    return byPath;
  }

  void _persist(CuratorState s) {
    state = s;
    try {
      _store.save(CuratorInboxData(entries: s.entries, lastRun: s.lastRun));
    } catch (e) {
      debugPrint('[CURATOR] no se pudo guardar: $e');
    }
  }

  String? get _vibe => ref.read(vibeProvider).active;

  /// 3.1.67: carpeta destino de [genre]; acepta rutas canonicas relativas
  /// `<Estacion>/<Sub>` (p. ej. `Tropical/Salsa`).
  String _dirOf(String genre) =>
      '${vibeMusicRoot()}${Platform.pathSeparator}'
      '${genre.replaceAll('/', Platform.pathSeparator)}';

  /// Corrida diaria tras [delay] (la app sigue arrancando mientras tanto).
  void startDailyWorker({Duration delay = const Duration(seconds: 90)}) {
    if (debugDisableCuratorWorker) return;
    _daily?.cancel();
    _daily = Timer(delay, () => unawaited(runDaily()));
  }

  /// Una vez por dia y por genero: baja hasta [kDiscoveryDailyCount] temas.
  Future<int> runDaily({DateTime? now}) async {
    final String? g = _vibe;
    if (g == null) return 0;
    final String today = discoveryDay(now ?? _service.now());
    if (state.lastRun[g] == today) return 0;
    final int added = await discover(count: kDiscoveryDailyCount);
    // Un fallo de red no gasta el dia: se reintenta en el proximo arranque.
    if (!(state.message ?? '').startsWith('No se pudo')) {
      _persist(
        state.copyWith(lastRun: <String, String>{...state.lastRun, g: today}),
      );
    }
    return added;
  }

  /// [Buscar Mas]: pide temas nuevos del genero activo ahora mismo.
  /// 3.1.61: [genre] (sub-genero de una estacion corta) sin tocar el candado.
  /// 3.1.64: [query] son los terminos canonicos del sub-genero; [genre]
  /// sigue siendo la carpeta destino al aceptar.
  /// 3.1.68: [stationId] y [subGenreId] viajan con cada tema a la bandeja
  /// para agruparlo por genero y guardarlo en su carpeta canonica.
  Future<int> discover({
    int count = 1,
    String? genre,
    String? query,
    String? stationId,
    String? subGenreId,
  }) async {
    final String? g = genre ?? _vibe;
    if (g == null) {
      state = state.copyWith(message: 'Elige un genero para buscar temas.');
      return 0;
    }
    if (state.busy) return 0;
    final int room =
        kDiscoveryMaxPending -
        state.allPending.where((CuratorEntry e) => e.genre == g).length;
    if (room <= 0) {
      state = state.copyWith(message: 'La bandeja de $g ya esta llena.');
      return 0;
    }
    // 3.2.57: fuera de Radio (o con "Nuevas de internet" apagada) no se baja.
    if (!_curatorDownloadAllowed()) return 0;
    state = state.copyWith(busy: true);
    try {
      final DiscoveryDedupController dedup = ref.read(discoveryDedupProvider);
      await ensureDiscoveryLibrary(dedup, descubre: _service.inboxDir);
      // 3.2.10: tampoco lo que ya espera en DESCUBRE (pendientes).
      // 3.2.58: con la misma lectura artista/titulo que la biblioteca.
      final DiscoveryDedupController waiting = DiscoveryDedupController();
      for (final CuratorEntry e in state.allPending) {
        waiting.addLibraryPath(e.file);
      }
      final List<CuratorEntry> got = await _service.discover(
        skipTitle: (String title) =>
            dedup.blocksCandidate(filename: title) ||
            waiting.blocksCandidate(filename: title),
        genre: g,
        count: count < room ? count : room,
        // 3.2.44: tampoco los ids de la lista negra (eliminados).
        knownIds: <String>{
          for (final CuratorEntry e in state.entries) e.id,
          ...dedup.discardedIds,
        },
        genreDir: _dirOf(g),
        query: query,
        stationId: stationId,
        subGenreId: subGenreId,
      );
      _persist(
        state.copyWith(
          entries: <CuratorEntry>[...state.entries, ...got],
          busy: false,
          message: got.isEmpty ? 'No hubo temas nuevos de $g.' : null,
        ),
      );
      return got.length;
    } catch (e) {
      debugPrint('[CURATOR] busqueda fallida: $e');
      state = state.copyWith(busy: false, message: 'No se pudo buscar: $e');
      return 0;
    }
  }

  CuratorEntry? _find(String id) {
    for (final CuratorEntry e in state.entries) {
      if (e.id == id && e.status == CuratorStatus.pending) return e;
    }
    return null;
  }

  void _replace(CuratorEntry next) {
    _persist(
      state.copyWith(
        entries: <CuratorEntry>[
          for (final CuratorEntry e in state.entries)
            e.id == next.id ? next : e,
        ],
      ),
    );
  }

  /// 3.2.10: carpeta DESCUBRE (la bandeja) de este servicio.
  String get inboxDir => _service.inboxDir;

  /// [Agregar]: mueve el MP3 a la carpeta del genero, lo registra en la base
  /// local y lo suma a la cola de Automix. 3.2.10 (parche de seguridad): la
  /// carpeta sale de [radioSaveDir] y pasa por [libraryWriteBlocked] igual
  /// que Guardar en 1 clic: JAMAS escribe en ReGenial (va a
  /// `Musica/Descargas/<Estacion>/<Sub>`). Sale de DESCUBRE, letra en 2do
  /// plano e inyeccion en las listas persistentes que ya existen.
  Future<String?> accept(String id) async {
    final CuratorEntry? e = _find(id);
    if (e == null || !File(e.file).existsSync()) return null;
    // 3.2.34: a su carpeta real de ReGenial (colocacion segura); sin
    // ReGenial, el respaldo de siempre (Musica/Descargas/<Estacion>/<Sub>).
    String? dst = await _placeInRegenial(e, keepSource: false);
    if (dst == null) {
      final String dir = radioSaveDir(
        libraryDir: _destOf(e),
        fallbackDir: _fallbackOf(e),
      );
      if (libraryWriteBlocked(dir, what: 'ACEPTAR')) return null;
      Directory(dir).createSync(recursive: true);
      dst = discoveryFreePath(dir, discoverySafeName(e.title));
      if (libraryWriteBlocked(dst, what: 'ACEPTAR')) return null;
      moveFile(e.file, dst);
    }
    // 3.1.88: igual que Guardar en 1 clic: huella al anti-duplicados y
    // letra `.lrc` en 2do plano (sin esperar).
    ref.read(discoveryDedupProvider).addLibraryPath(dst);
    lastAcceptLyrics = radioStartLyrics(dst, _lyricJob);
    try {
      final Future<void> Function(String, String)? reg = debugCuratorRegister;
      if (reg != null) {
        await reg(dst, e.genre);
      } else {
        await ref
            .read(dbServiceProvider)
            .saveTrackMetadata(path: dst, genre: e.genre);
      }
    } catch (err) {
      debugPrint('[CURATOR] base local: $err');
    }
    // 3.1.67: estacion y sub-genero al indice por cancion apenas se guarda.
    if (debugCuratorRegister == null || trackGenreIndexInTemp()) {
      try {
        await registerSavedTrack(
          trackGenreIndexPath(),
          vibeMusicRoot(),
          dst,
          stationId: e.stationId,
          subGenreId: e.subGenreId,
        );
      } catch (err) {
        debugPrint('[CURATOR] indice de generos: $err');
      }
    }
    await _injectPersistent(dst, e);
    ref.read(automixQueueProvider.notifier).addTrack(File(dst));
    _replace(e.copyWith(status: CuratorStatus.accepted, finalPath: dst));
    return dst;
  }

  /// 3.2.34: coloca el tema en ReGenial con [routeIntoRegenial] (estacion y
  /// sub de DESCUBRE, indice de artistas). null = sin ReGenial o fallo: el
  /// que llama usa el respaldo de siempre.
  Future<String?> _placeInRegenial(
    CuratorEntry e, {
    required bool keepSource,
  }) async {
    try {
      final out = await routeIntoRegenial(
        e.file,
        stationId: e.stationId,
        subGenreId: e.subGenreId,
        genreHint: e.genre,
        keepSource: keepSource,
        name: discoverySafeName(e.title),
      );
      return out?.$1.path;
    } catch (err) {
      debugPrint('[CURATOR] ReGenial: $err');
      return null;
    }
  }

  /// 3.2.10: carpeta de respaldo fuera de ReGenial (`Musica/Descargas`):
  /// `<Estacion>/<Sub>` canonica o la del genero.
  String _fallbackOf(CuratorEntry e) {
    final String? st = e.stationId;
    final String? sub = e.subGenreId;
    return st != null && sub != null && isStationSub(st, sub)
        ? stationSaveDir(radioFallbackRoot(), st, sub)
        : '${radioFallbackRoot()}${Platform.pathSeparator}'
              '${e.genre.replaceAll('/', Platform.pathSeparator)}';
  }

  /// 3.2.10: el tema guardado entra al final de las pendientes de su lista
  /// persistente (`genre:<estacion>` o la carpeta) si ya existe; nunca
  /// reinicia el progreso. Un fallo no corta el guardado.
  Future<void> _injectPersistent(String path, CuratorEntry e) async {
    final String? station = e.stationId ?? stationSubOf(e.genre)?.key;
    for (final String p in _persistentListsPaths()) {
      try {
        final PersistentListsStore store = PersistentListsStore.at(p);
        await store.load();
        final List<String> hit = persistentInjectTrack(
          store,
          path,
          stationId: station,
          skipFolder: _service.inboxDir,
        );
        if (hit.isNotEmpty) await store.flush();
      } catch (err) {
        debugPrint('[CURATOR] listas persistentes: $err');
      }
    }
  }

  /// 3.1.68: destino del tema: con estacion y sub-genero, la carpeta que ya
  /// alimenta ese sub-genero o la canonica `<Estacion>/<Sub>`
  /// ([stationSaveDir]); temas de antes, la carpeta de su genero.
  String _destOf(CuratorEntry e) {
    final String? st = e.stationId;
    final String? sub = e.subGenreId;
    if (st == null || sub == null || !isStationSub(st, sub)) {
      return _dirOf(e.genre);
    }
    final MapEntry<String, String>? m = stationSubOf(e.genre);
    final bool mine = m != null && m.key == st && m.value == sub;
    return stationSaveDir(
      vibeMusicRoot(),
      st,
      sub,
      library: mine ? <String, int>{e.genre: 1} : const <String, int>{},
    );
  }

  /// 3.1.68 [Aceptar todo este genero]: acepta [ids] en orden (mismo
  /// camino que [accept]). Devuelve las rutas guardadas.
  Future<List<String>> acceptAll(List<String> ids) async {
    final List<String> out = <String>[];
    for (final String id in ids) {
      final String? dst = await accept(id);
      if (dst != null) out.add(dst);
    }
    return out;
  }

  /// [Eliminar]: borra el archivo de DESCUBRE (definitivo, sin cuarentena:
  /// 3.2.44 por pedido del usuario); el id queda para no volver a bajarlo.
  /// 3.1.87: su huella queda en el anti-duplicados de la Radio. 3.2.44: y su
  /// id de video en la lista negra persistente.
  void reject(String id) {
    final CuratorEntry? e = _find(id);
    if (e == null) return;
    try {
      if (File(e.file).existsSync()) File(e.file).deleteSync();
    } catch (err) {
      debugPrint('[CURATOR] no se pudo borrar: $err');
    }
    _replace(e.copyWith(status: CuratorStatus.rejected));
    unawaited(
      ref
          .read(discoveryDedupProvider)
          .discard(title: e.title, filename: e.file, id: e.id)
          .catchError((Object _) => false),
    );
  }

  /// 3.1.87: tema pendiente de la bandeja que es [path] (pista temporal de
  /// la Radio Descubrimiento); null si [path] no es de la Radio.
  CuratorEntry? radioEntryFor(String? path) {
    if (path == null || path.isEmpty) return null;
    final String k = path.replaceAll('\\', '/').toLowerCase();
    for (final CuratorEntry e in state.entries) {
      if (e.status != CuratorStatus.pending) continue;
      if (e.file.replaceAll('\\', '/').toLowerCase() == k) return e;
    }
    return null;
  }

  /// 3.1.87 Solo pruebas: letra falsa (sin red).
  @visibleForTesting
  static RadioLyricFetcher? debugLyricFetcher;

  /// 3.1.88: job de letra del ultimo Aceptar (diagnostico y pruebas).
  Future<void> lastAcceptLyrics = Future<void>.value();

  /// Letra en 2do plano: la falsa de las pruebas, ninguna en pruebas con
  /// registro falso (sin red), o la real.
  RadioLyricFetcher? get _lyricJob =>
      debugLyricFetcher ??
      (debugCuratorRegister != null ? null : _fetchLyricFor);

  /// Letra de [audioPath] en 2do plano, junto al audio (o en el espejo si
  /// el audio estuviera en la biblioteca protegida). 3.1.94: sin red; Whisper
  /// local en el HeavyWorkGate (serializado); si el archivo ya no esta al
  /// tocarle el turno, no corre.
  Future<void> _fetchLyricFor(String audioPath) async {
    await ref
        .read(nlpWorkerProvider)
        .generateLocalLyricsOffline(
          audioPath,
          lrcPath: lrcPathForAudio(audioPath),
          shouldRun: () => File(audioPath).existsSync(),
        );
  }

  /// 3.1.87 [Guardar] en 1 clic: copia la pista de la Radio que suena a
  /// `<Biblioteca>/<Estacion>/<SubGenero>` (si esa carpeta es la biblioteca
  /// protegida, a `Musica/Descargas/<Estacion>/<SubGenero>`), la registra
  /// como de la biblioteca y baja su `.lrc` en 2do plano sin pausar.
  Future<String?> saveFromRadio(String id) async {
    final CuratorEntry? e = _find(id);
    if (e == null || !File(e.file).existsSync()) return null;
    // 3.2.34: copia (el deck sigue en el temporal) a su carpeta de ReGenial.
    final String? placed = await _placeInRegenial(e, keepSource: true);
    final RadioSaveResult r;
    if (placed != null) {
      r = RadioSaveResult(placed, radioStartLyrics(placed, _lyricJob));
    } else {
      final String dir = radioSaveDir(
        libraryDir: _destOf(e),
        fallbackDir: _fallbackOf(e),
      );
      r = await radioSaveTrack(
        tempPath: e.file,
        targetDir: dir,
        stem: discoverySafeName(e.title),
        fetchLyrics: _lyricJob,
      );
    }
    ref.read(discoveryDedupProvider).addLibraryPath(r.path);
    try {
      final Future<void> Function(String, String)? reg = debugCuratorRegister;
      if (reg != null) {
        await reg(r.path, e.genre);
      } else {
        await ref
            .read(dbServiceProvider)
            .saveTrackMetadata(path: r.path, genre: e.genre);
      }
    } catch (err) {
      debugPrint('[CURATOR] base local: $err');
    }
    if (debugCuratorRegister == null || trackGenreIndexInTemp()) {
      try {
        await registerSavedTrack(
          trackGenreIndexPath(),
          vibeMusicRoot(),
          r.path,
          stationId: e.stationId,
          subGenreId: e.subGenreId,
        );
      } catch (err) {
        debugPrint('[CURATOR] indice de generos: $err');
      }
    }
    // 3.2.10: a su lista persistente (si ya existe) sin reiniciar progreso.
    await _injectPersistent(r.path, e);
    _replace(e.copyWith(status: CuratorStatus.accepted, finalPath: r.path));
    // El temporal sigue abierto en el deck: se borra cuando lo suelte.
    unawaited(radioDeleteTemp(e.file).catchError((Object _) => false));
    return r.path;
  }

  /// 3.1.87 [Descartar] en 1 clic: bloquea la huella, salta a la siguiente
  /// con [skip] (siguiente normal del motor, con cruce) y borra el temporal.
  Future<bool> discardFromRadio(
    String id, {
    required Future<void> Function() skip,
  }) async {
    final CuratorEntry? e = _find(id);
    if (e == null) return false;
    _replace(e.copyWith(status: CuratorStatus.rejected));
    return radioDiscardTrack(
      tempPath: e.file,
      title: e.title,
      id: e.id,
      dedup: ref.read(discoveryDedupProvider),
      skip: skip,
    );
  }
}

final curatorProvider = NotifierProvider<CuratorNotifier, CuratorState>(
  CuratorNotifier.new,
);
