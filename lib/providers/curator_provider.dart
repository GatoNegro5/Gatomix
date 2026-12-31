import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../core/brand_paths.dart'
    show descubreDir, migrateBrandFile, kDiscoveryDiscardsName, kOldDiscoveryDiscardsName;
import '../core/discovery_dedup_controller.dart';
import '../core/audio_path.dart' show audioPathFoldsCase, sameAudioPath;
import '../core/folder_router.dart'
    show
        ExternalGenre,
        PlaceResult,
        kPorClasificar,
        lookupArtistGenre,
        placeTrackGroup,
        regenialRoot,
        routeIntoRegenial;
import '../core/genre_stations.dart'
    show
        TrackGenre,
        TrackGenreClassifier,
        TrackTagHint,
        isHiddenFallbackSub,
        isStationSub,
        registerSavedTrack,
        stationFold,
        stationSaveDir,
        stationSubOf,
        stationSubOfCanonical,
        stationTrackGenre,
        universalStation;
import '../core/library_guard.dart'
    show libraryCacheRoot, libraryWriteBlocked;
import '../core/radio/radio_one_tap_port.dart';
import '../core/lyric_files.dart' show lrcPathForAudio;
import '../core/mode_session.dart'
    show automixStateName, automixStatePath, liveDjStatePath, readModeDoc, sessionDir;
import '../core/persistent_lists.dart';
import '../core/platform/platform_registry.dart';
import '../core/radio_one_click.dart';
import '../services/smart_discovery_service.dart';
import '../ui/workspaces/yt_workspace.dart' show moveFile;
import 'automix_provider.dart';
import 'db_provider.dart';
import 'nlp_provider.dart';
import 'pipeline_provider.dart' show HeavyWorkGate;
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
}, readTags: true);

// ---- DESCUBRE-DEDUP-EXACT-GENRE: genero exacto antes de bajar e inyectar ----

/// Solo pruebas: enciende la compuerta de genero exacto bajo flutter test.
/// En la app real siempre esta encendida.
@visibleForTesting
bool debugDiscoveryGenreGate = false;

bool discoveryGenreGateOn() =>
    debugDiscoveryGenreGate || Platform.environment['FLUTTER_TEST'] != 'true';

/// Genero activo pedido: estacion y sub canonico (null = estacion completa).
typedef DiscoveryTarget = ({String station, String? sub});

String _gWords(String s) =>
    stationFold(s).replaceAll(RegExp(r'[^a-z0-9&]+'), ' ').trim();

MapEntry<String, String>? _folderGenre(String folder) {
  final List<String> parts = folder
      .replaceAll('\\', '/')
      .split('/')
      .where((String s) => s.trim().isNotEmpty)
      .toList();
  if (parts.isEmpty) return null;
  if (parts.length >= 2) {
    final MapEntry<String, String>? c = stationSubOfCanonical(
      parts[parts.length - 2],
      parts.last,
    );
    if (c != null) return c;
  }
  return stationSubOf(parts.join('/'));
}

/// Genero activo que pide la descarga. null si no se reconoce.
DiscoveryTarget? discoveryTargetOf({
  required String genre,
  String? stationId,
  String? subGenreId,
}) {
  if (stationId != null && universalStation(stationId) != null) {
    final String? s = subGenreId;
    if (s != null && isStationSub(stationId, s) && !isHiddenFallbackSub(s)) {
      return (station: stationId, sub: s);
    }
    return (station: stationId, sub: null);
  }
  final String raw = stationId != null && stationId.startsWith('g:')
      ? stationId.substring(2)
      : genre;
  final MapEntry<String, String>? m = _folderGenre(raw);
  if (m == null) return null;
  return (station: m.key, sub: isHiddenFallbackSub(m.value) ? null : m.value);
}

/// Palabras de genero explicitas que el lexico no cubre.
const List<List<String>> _extraGenreWords = <List<String>>[
  <String>['momento', 'HipHop', 'hip hop'],
  <String>['momento', 'HipHop', 'hiphop'],
  <String>['momento', 'Electrónica', 'edm'],
  <String>['momento', 'R&B', 'r&b'],
  <String>['momento', 'R&B', 'rnb'],
  <String>['tropical', 'Cumbia', 'cumbias'],
  <String>['tropical', 'Bachatas', 'bachatas'],
  <String>['tropical', 'Merengue', 'merengues'],
  <String>['cuchilleras', 'Vallenatos', 'vallenatos'],
  <String>['cuchilleras', 'Boleros', 'boleros'],
];

final RegExp _gYear = RegExp(r'[\(\[]\s*(?:19[5-9]|20[0-4])\d\s*[\)\]]');

/// Genero leido del nombre del candidato (artista del lexico o palabra de
/// genero). Nunca por ano solo ni por BPM. null = sin evidencia.
TrackGenre? discoveryNameGenre(String title) {
  final String t = title.replaceAll(RegExp(r'[\\/]'), ' ').trim();
  if (t.isEmpty) return null;
  final String noYear = t.replaceAll(_gYear, ' ');
  final TrackGenre base = TrackGenreClassifier.classify('$noYear.mp3');
  if (base.known && base.level <= 2) {
    final TrackGenre full = TrackGenreClassifier.classify('$t.mp3');
    return full.known && full.level <= 2 ? full : base;
  }
  final String words = ' ${_gWords(noYear)} ';
  for (final List<String> k in _extraGenreWords) {
    if (words.contains(' ${k[2]} ')) return TrackGenre(k[0], k[1], 2);
  }
  return null;
}

/// Genero de una etiqueta declarada o externa (iTunes/Deezer). Los genericos
/// como "Latin" o "unknown" no cuentan.
TrackGenre? discoveryLabelGenre(String? label, {int? year, String title = ''}) {
  final String l = (label ?? '').replaceAll(RegExp(r'[\\/]'), ' ').trim();
  if (l.isEmpty) return null;
  final MapEntry<String, String>? m = stationSubOf(l);
  if (m == null) return null;
  final String t = title.replaceAll(RegExp(r'[\\/]'), ' ').trim();
  final TrackGenre g = TrackGenreClassifier.classify(
    '${t.isEmpty ? 'tema' : t}.mp3',
    tags: TrackTagHint(genre: l, year: year),
  );
  return g.known && g.level == 1 ? g : TrackGenre(m.key, m.value, 1);
}

/// Coincidencia exacta: misma estacion y mismo sub-genero. Una estacion
/// completa acepta sus sub-generos propios, nunca el cubo "Todas".
bool discoveryGenreMatches(DiscoveryTarget target, TrackGenre g) {
  final String? st = g.stationId;
  final String? sub = g.subGenreId;
  if (st == null || sub == null || g.level > 2) return false;
  if (st != target.station || isHiddenFallbackSub(sub)) return false;
  if (!isStationSub(st, sub)) return false;
  return target.sub == null || target.sub == sub;
}

({String artist, String title}) _splitStem(String stem, String author) {
  final String s = stem.replaceAll(RegExp(r'\s+[\u2013\u2014|]\s+'), ' - ');
  final int cut = s.indexOf(' - ');
  if (cut > 0) {
    return (
      artist: s.substring(0, cut).trim(),
      title: s.substring(cut + 3).trim(),
    );
  }
  return (artist: discoveryChannelArtist(author), title: s.trim());
}

/// Artista de la biblioteca local -> genero de la carpeta donde vive. Voto
/// claro (>= 2 temas y >= 75 %): evidencia propia del usuario.
Map<String, TrackGenre> discoveryLibraryArtists(
  Iterable<String> paths,
  String root,
) {
  final String pre =
      '${root.replaceAll('\\', '/').toLowerCase().replaceAll(RegExp(r'/+$'), '')}/';
  final Map<String, Map<String, int>> votes = <String, Map<String, int>>{};
  final Map<String, TrackGenre> folders = <String, TrackGenre>{};
  for (final String raw in paths) {
    final String p = raw.replaceAll('\\', '/');
    if (!p.toLowerCase().startsWith(pre)) continue;
    final int cut = p.lastIndexOf('/');
    if (cut < pre.length) continue;
    final String dir = p.substring(0, cut);
    final String name = p.substring(cut + 1);
    if (RegExp(r'_[kK]\.').hasMatch(name) || !name.contains(' - ')) continue;
    final TrackGenre g = folders[dir] ??= stationTrackGenre(
      '$dir/0.mp3',
      root: root,
    );
    if (!g.known) continue;
    final String a = _gWords(name.substring(0, name.indexOf(' - ')));
    if (a.length < 2) continue;
    final Map<String, int> v = votes[a] ??= <String, int>{};
    final String k = '${g.stationId}|${g.subGenreId}';
    v[k] = (v[k] ?? 0) + 1;
  }
  final Map<String, TrackGenre> out = <String, TrackGenre>{};
  votes.forEach((String a, Map<String, int> v) {
    int total = 0;
    MapEntry<String, int>? top;
    for (final MapEntry<String, int> e in v.entries) {
      total += e.value;
      if (top == null || e.value > top.value) top = e;
    }
    if (top == null || total < 2 || top.value / total < 0.75) return;
    final List<String> k = top.key.split('|');
    out[a] = TrackGenre(k[0], k[1], 2);
  });
  return out;
}

/// Evidencia local del candidato: declarado, nombre, canal y biblioteca.
List<TrackGenre> _localGenreEvidence(
  String title, {
  String author = '',
  String? declared,
  Map<String, TrackGenre> library = const <String, TrackGenre>{},
}) {
  final List<TrackGenre> out = <TrackGenre>[];
  final ({String artist, String title}) st = _splitStem(title, author);
  final TrackGenre? d = discoveryLabelGenre(declared, title: title);
  if (d != null) out.add(d);
  final bool fromChannel =
      st.artist.isNotEmpty && st.artist == discoveryChannelArtist(author);
  final TrackGenre? n = discoveryNameGenre(
    fromChannel ? '${st.artist} - ${st.title}' : title,
  );
  if (n != null) out.add(n);
  if (st.artist.isNotEmpty) {
    final TrackGenre? l = library[_gWords(st.artist)];
    if (l != null) out.add(l);
  }
  return out;
}

/// Veredicto sobre la evidencia: si alguna contradice el destino o no hay
/// ninguna verificada, null. Si no, "estacion|sub".
String? _genreVerdict(DiscoveryTarget target, List<TrackGenre> ev) {
  String? ok;
  for (final TrackGenre g in ev) {
    if (!g.known) continue;
    // Un cubo "Todas" de la misma estacion no confirma ni contradice.
    if (g.stationId == target.station && isHiddenFallbackSub(g.subGenreId!)) {
      continue;
    }
    if (!discoveryGenreMatches(target, g)) return null;
    ok ??= '${g.stationId}|${g.subGenreId}';
  }
  return ok;
}

/// Crea la compuerta de genero para una busqueda. Si no hay evidencia local
/// consulta el genero externo del artista (con tope y tiempo maximo).
DiscoveryGenreGate discoveryGenreGate({
  Map<String, TrackGenre> library = const <String, TrackGenre>{},
  Future<ExternalGenre?> Function(String artist, String title)? external,
  int maxExternal = 6,
}) {
  int used = 0;
  return (
    DiscoveryCandidate c, {
    required String genre,
    String? stationId,
    String? subGenreId,
  }) async {
    final DiscoveryTarget? target = discoveryTargetOf(
      genre: genre,
      stationId: stationId,
      subGenreId: subGenreId,
    );
    if (target == null) {
      // Carpeta sin estacion: solo vale un genero declarado identico.
      final String want = _gWords(genre);
      final String got = _gWords(c.genre ?? '');
      return want.isNotEmpty && got == want ? 'folder|$want' : null;
    }
    if ((c.genre ?? '').trim().isNotEmpty &&
        discoveryLabelGenre(c.genre, title: c.title) == null) {
      return null;
    }
    final List<TrackGenre> ev = _localGenreEvidence(
      c.title,
      author: c.author,
      declared: c.genre,
      library: library,
    );
    final bool decisive = ev.any(
      (TrackGenre g) =>
          g.known &&
          !(g.stationId == target.station &&
              isHiddenFallbackSub(g.subGenreId!)),
    );
    if (decisive) return _genreVerdict(target, ev);
    final ({String artist, String title}) st = _splitStem(c.title, c.author);
    if (st.artist.isEmpty || used >= maxExternal) return null;
    used++;
    ExternalGenre? x;
    try {
      x = await (external ?? lookupArtistGenre)(
        st.artist,
        st.title,
      ).timeout(const Duration(seconds: 5));
    } catch (_) {}
    if (x == null) return null;
    final TrackGenre? e = discoveryLabelGenre(
      x.genre,
      year: x.year,
      title: c.title,
    );
    if (e == null) return null;
    return _genreVerdict(target, <TrackGenre>[e]);
  };
}

/// true si el tema [e] de DESCUBRE tiene verificado su genero exacto y
/// puede inyectarse en la cola.
bool discoveryEntryGenreOk(
  CuratorEntry e, {
  Map<String, TrackGenre> library = const <String, TrackGenre>{},
}) {
  final DiscoveryTarget? target = discoveryTargetOf(
    genre: e.genre,
    stationId: e.stationId,
    subGenreId: e.subGenreId,
  );
  final String? v = e.verifiedGenre;
  if (target == null) return v != null && v == 'folder|${_gWords(e.genre)}';
  if (v != null) {
    final int cut = v.indexOf('|');
    if (cut > 0) {
      return discoveryGenreMatches(
        target,
        TrackGenre(v.substring(0, cut), v.substring(cut + 1), 1),
      );
    }
  }
  return _genreVerdict(
        target,
        _localGenreEvidence(e.title, library: library),
      ) !=
      null;
}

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

/// PENDIENTE-1A (Gabriel t17u-t19u): carpeta real de ReGenial elegida en
/// Aceptar de la Radio ([label] relativo a ReGenial, "Salsa / Salsa Dura").
class RegenialAcceptFolder {
  const RegenialAcceptFolder(this.path, this.label);
  final String path;
  final String label;
}

/// PENDIENTE-1A: resultado de Aceptar con carpeta elegida.
class RegenialAcceptResult {
  const RegenialAcceptResult({
    required this.path,
    required this.folder,
    required this.lyricsPending,
    required this.tempDeleted,
  });
  final String path;
  final String folder;

  /// Movil: la letra se genera despues en la PC (Whisper local).
  final bool lyricsPending;
  final bool tempDeleted;
}

List<String> _acceptSegs(String path, {bool fold = true}) {
  final List<String> out = <String>[];
  for (final String s in path.replaceAll('\\', '/').split('/')) {
    if (s.isEmpty || s == '.') continue;
    if (s == '..') {
      if (out.isNotEmpty) out.removeLast();
      continue;
    }
    out.add(fold && audioPathFoldsCase() ? s.toLowerCase() : s);
  }
  return out;
}

/// Carpeta oculta, tecnica, Por clasificar o Descargas: nunca destino.
bool _acceptExcluded(String name) {
  final String n = name.trim().toLowerCase();
  return n.isEmpty ||
      n.startsWith('.') ||
      n.startsWith('_') ||
      n == kPorClasificar.toLowerCase() ||
      n == 'descargas';
}

/// PENDIENTE-1A: null si [destDir] es destino valido de Aceptar: DENTRO de
/// [root] por frontera de carpeta (equivale a `p.isWithin`; nunca
/// startsWith: `ReGenial_TempAI/` no es ReGenial), fuera de Por clasificar,
/// ocultas y tecnicas, y existente. Si no, el motivo (visible).
String? regenialAcceptDirError(
  String? root,
  String destDir, {
  Directory? musicRootOverride,
}) {
  if (root == null || root.isEmpty) {
    // RADIO-ACCEPT-SAVE-MUSIC-ROOT: sin ReGenial, destino valido = la raiz
    // Musica de la plataforma o una carpeta dentro de ella.
    return _musicAcceptDirError(destDir, musicRootOverride);
  }
  final List<String> r = _acceptSegs(root);
  final List<String> d = _acceptSegs(destDir);
  bool within = d.length > r.length;
  for (int i = 0; within && i < r.length; i++) {
    if (r[i] != d[i]) within = false;
  }
  if (!within) return 'La carpeta no esta dentro de ReGenial: $destDir';
  for (final String s in d.sublist(r.length)) {
    if (_acceptExcluded(s)) return 'Carpeta no permitida para Aceptar: $s';
  }
  if (!Directory(destDir).existsSync()) {
    return 'La carpeta no existe: $destDir';
  }
  return null;
}

/// PENDIENTE-1A: carpetas reales de ReGenial (primer nivel y sus
/// subcarpetas directas) para el selector de Aceptar. Sin ReGenial: error
/// visible, sin respaldo a Descargas.
Future<List<RegenialAcceptFolder>> regenialAcceptFolders({
  Directory? musicRootOverride,
}) async {
  final String? root = regenialRoot();
  if (root == null) {
    // RADIO-ACCEPT-MUSIC-ROOT: sin ReGenial, destinos = subcarpetas de la
    // raiz Musica de la plataforma (hasta 4 niveles).
    return _musicAcceptFolders(musicRootOverride);
  }
  Future<List<Directory>> subs(String dir) async {
    final List<Directory> out = <Directory>[];
    await for (final FileSystemEntity e in Directory(
      dir,
    ).list(followLinks: false)) {
      if (e is! Directory) continue;
      final String name = e.path.replaceAll('\\', '/').split('/').last;
      if (!_acceptExcluded(name)) out.add(e);
    }
    out.sort(
      (Directory a, Directory b) =>
          a.path.toLowerCase().compareTo(b.path.toLowerCase()),
    );
    return out;
  }

  String nameOf(String p) => p.replaceAll('\\', '/').split('/').last;
  final List<RegenialAcceptFolder> out = <RegenialAcceptFolder>[];
  for (final Directory top in await subs(root)) {
    out.add(RegenialAcceptFolder(top.path, nameOf(top.path)));
    for (final Directory sub in await subs(top.path)) {
      out.add(
        RegenialAcceptFolder(
          sub.path,
          '${nameOf(top.path)} / ${nameOf(sub.path)}',
        ),
      );
    }
  }
  return out;
}

/// RADIO-ACCEPT-MUSIC-ROOT: carpetas tecnicas/internas que nunca son destino
/// cuando no existe ReGenial (comparacion sin mayusculas).
const Set<String> _musicAcceptExcluded = <String>{
  'descubre',
  'djplaylists',
  'folder_cache',
  'laboratorio',
  'descargas',
  'gatomix_respaldo',
};

/// RADIO-ACCEPT-MUSIC-ROOT: sin ReGenial, subcarpetas de usuario de la raiz
/// Musica hasta 4 niveles (p. ej. Musica\mis temas\80s\Pop), sin ocultas
/// (empiezan por '.') ni tecnicas. Sin subcarpetas de usuario devuelve la
/// propia Musica. Si Musica no existe o no se puede leer, error claro.
Future<List<RegenialAcceptFolder>> _musicAcceptFolders(
  Directory? musicRootOverride,
) async {
  final String base = musicRootOverride?.path ?? vibeMusicRoot();
  if (base.isEmpty || !Directory(base).existsSync()) {
    throw StateError('No se encontro la carpeta Musica: $base');
  }
  String nameOf(String p) => p.replaceAll('\\', '/').split('/').last;
  Future<List<Directory>> subs(String dir) async {
    final List<Directory> out = <Directory>[];
    await for (final FileSystemEntity e in Directory(
      dir,
    ).list(followLinks: false)) {
      if (e is! Directory) continue;
      final String name = nameOf(e.path);
      if (name.startsWith('.') ||
          _musicAcceptExcluded.contains(name.trim().toLowerCase())) {
        continue;
      }
      out.add(e);
    }
    out.sort(
      (Directory a, Directory b) =>
          a.path.toLowerCase().compareTo(b.path.toLowerCase()),
    );
    return out;
  }

  final List<RegenialAcceptFolder> out = <RegenialAcceptFolder>[];
  Future<void> walk(String dir, List<String> prefix, int level) async {
    for (final Directory d in await subs(dir)) {
      final List<String> segs = <String>[...prefix, nameOf(d.path)];
      out.add(RegenialAcceptFolder(d.path, segs.join(' / ')));
      if (level < 4) await walk(d.path, segs, level + 1);
    }
  }

  try {
    await walk(base, const <String>[], 1);
  } on FileSystemException catch (e) {
    throw StateError('No se pudo leer la carpeta Musica: $base (${e.message})');
  }
  if (out.isEmpty) out.add(RegenialAcceptFolder(base, nameOf(base)));
  return out;
}

/// RADIO-ACCEPT-SAVE-MUSIC-ROOT: sin ReGenial, null si [destDir] es la raiz
/// Musica ([musicRootOverride] o [vibeMusicRoot]) o esta dentro de ella por
/// frontera de carpeta, la raiz existe, ningun segmento bajo ella es oculto
/// (empieza por '.') ni tecnico ([_musicAcceptExcluded], sin mayusculas), y
/// el destino existe. Si no, el motivo (visible).
String? _musicAcceptDirError(String destDir, Directory? musicRootOverride) {
  final String base = musicRootOverride?.path ?? vibeMusicRoot();
  if (base.isEmpty || !Directory(base).existsSync()) {
    return 'No se encontro la carpeta Musica: $base';
  }
  final List<String> r = _acceptSegs(base);
  final List<String> d = _acceptSegs(destDir);
  bool within = d.length >= r.length;
  for (int i = 0; within && i < r.length; i++) {
    if (r[i] != d[i]) within = false;
  }
  if (!within) return 'La carpeta no esta dentro de Musica: $destDir';
  for (final String s in d.sublist(r.length)) {
    final String n = s.trim().toLowerCase();
    if (n.startsWith('.') || _musicAcceptExcluded.contains(n)) {
      return 'Carpeta tecnica reservada para Aceptar: $s';
    }
  }
  if (!Directory(destDir).existsSync()) {
    return 'La carpeta no existe: $destDir';
  }
  return null;
}

/// RADIO-ACCEPT-SAVE-MUSIC-ROOT: etiqueta del destino sin ReGenial, relativa
/// a la raiz Musica (si el destino es la propia Musica, su nombre).
String _musicAcceptFolderLabel(String destDir) {
  final List<String> d = _acceptSegs(destDir, fold: false);
  final int n = _acceptSegs(vibeMusicRoot()).length;
  if (d.length <= n) return d.isEmpty ? destDir : d.last;
  return d.sublist(n).join(' / ');
}

/// RADIO-ACCEPT-MUSIC-ROOT: cierto si existe la carpeta ReGenial.
bool acceptRegenialExists() => regenialRoot() != null;

/// DESCUBRE-2: mejor carpeta EXISTENTE de [folders] (las de
/// [regenialAcceptFolders]) para la pista pendiente, segun su estacion y
/// sub-genero (o su [genre] si no los trae). Solo consulta: no toca disco.
/// Usa el mismo mapeo carpeta -> estacion/sub que las estaciones
/// ([stationSubOf]). Sin coincidencia clara devuelve null (nunca lanza).
String? suggestAcceptFolder({
  required List<RegenialAcceptFolder> folders,
  String? stationId,
  String? subGenreId,
  String? genre,
}) {
  try {
    String? st = stationId;
    String? sub = subGenreId;
    if (st == null || sub == null || !isStationSub(st, sub)) {
      final String g = (genre ?? '').trim();
      if (g.isEmpty) return null;
      final MapEntry<String, String>? m = stationSubOf(g);
      if (m == null) return null;
      st = m.key;
      sub = m.value;
    }
    for (final RegenialAcceptFolder f in folders) {
      final MapEntry<String, String>? m = stationSubOf(
        f.label.replaceAll(' / ', '/'),
      );
      if (m == null || m.key != st) continue;
      if (m.value == sub) return f.path;
    }
    return null;
  } catch (_) {
    return null;
  }
}

/// PENDIENTE-1A: aviso visible de Aceptar.
String regenialAcceptNotice(RegenialAcceptResult r) {
  final String base = r.lyricsPending
      ? 'Guardada en ${r.folder} · letra pendiente (se genera en la PC)'
      : 'Guardada en ${r.folder} · letra en proceso (Whisper local)';
  return r.tempDeleted ? base : '$base · el temporal no se pudo borrar aun';
}

class CuratorNotifier extends Notifier<CuratorState> {
  late SmartDiscoveryService _service;
  late CuratorInboxStore _store;
  Timer? _daily;

  /// PENDIENTE-1C: cierto tras dispose; la espera de Aceptar sale limpia.
  bool _disposed = false;

  /// #16 Solo pruebas: fuerza modo movil (Android/iPhone) o escritorio (Win/Mac).
  @visibleForTesting
  static bool? debugIsMobile;

  /// #16 Solo pruebas: masterizador inyectable (sin Rust real en pruebas).
  @visibleForTesting
  static RadioMasterRunner? debugMasterRunner;

  /// #16 Solo pruebas: compuerta inyectable (en produccion HeavyWorkGate.run).
  @visibleForTesting
  static RadioDeferredGate? debugMasterGate;

  /// #16 Solo pruebas: espera segura tras cambio de pista antes de guardar/borrar.
  @visibleForTesting
  static Duration debugReleaseDelay = const Duration(milliseconds: 600);

  /// #16B Solo pruebas: cooldown post-cruce en Win/Mac antes de drenar
  /// pendingMaster (evita correr masterizado durante cruces de 6-16 s).
  @visibleForTesting
  static Duration debugDesktopMasterDelay = const Duration(seconds: 18);

  /// #16 Solo pruebas: intervalo de reintento al borrar temporales.
  @visibleForTesting
  static Duration debugDeleteRetryEvery = const Duration(seconds: 4);

  /// #16 Solo pruebas: cantidad de reintentos al borrar temporales.
  @visibleForTesting
  static int debugDeleteAttempts = 8;

  /// #22 Solo pruebas: ruta del JSON persistente de deferredAccepts en %TEMP%.
  @visibleForTesting
  static String? debugDeferredAcceptsPath;

  static const String _kDeferredAcceptsFileName =
      'gatomix_radio_deferred_accepts.json';

  String _deferredAcceptsStorePath() {
    final String? o = debugDeferredAcceptsPath;
    if (o != null && o.isNotEmpty) return o;
    final String? base = debugRadioDeferredPath;
    if (base != null && base.isNotEmpty) {
      return '${File(base).parent.path}${Platform.pathSeparator}$_kDeferredAcceptsFileName';
    }
    return '${libraryCacheRoot()}${Platform.pathSeparator}$_kDeferredAcceptsFileName';
  }

  /// #16: mapa entry.id -> carpeta destino segura de Aceptar diferido
  /// (vive en el provider para sobrevivir al desmontaje del widget).
  final ValueNotifier<Map<String, String>> deferredAccepts =
      ValueNotifier<Map<String, String>>(const <String, String>{});

  late RadioDeferredStore _deferredStore;
  RadioDeferredStore get deferredStore => _deferredStore;

  /// #16: masterizador inyectable en produccion (sin acoplar core ni UI).
  static RadioMasterRunner? masterRunner;
  void Function()? _detachTrackWatcher;
  int _trackChangeGen = 0;

  @override
  CuratorState build() {
    _service = debugCuratorService ?? SmartDiscoveryService();
    _store = CuratorInboxStore(_service.inboxDir);
    _deferredStore = RadioDeferredStore()..load();
    _disposed = false;
    _detachTrackWatcher = null;
    deferredAccepts.value = const <String, String>{};
    // DESCUBRE-DEDUP-EXACT-GENRE: antes de inyectar en la cola, una nueva de
    // DESCUBRE sin genero exacto verificado se queda en Revisar.
    if (discoveryGenreGateOn()) {
      final DiscoveryDedupController d = ref.read(discoveryDedupProvider);
      d.inboxGenreBlocks = (String path) {
        if (_disposed) return false;
        for (final CuratorEntry e in state.allPending) {
          if (sameAudioPath(e.file, path)) {
            return !discoveryEntryGenreOk(e, library: _libraryArtists(d));
          }
        }
        return false;
      };
    }
    final CuratorInboxData d = _store.load();
    // Un pendiente cuyo archivo ya no existe no se muestra.
    final List<CuratorEntry> entries = <CuratorEntry>[
      for (final CuratorEntry e in d.entries)
        if (e.status != CuratorStatus.pending || File(e.file).existsSync()) e,
    ];
    _loadDeferredAccepts(entries);
    final RadioOneTapDelegate oneTap = _buildOneTapDelegate();
    RadioOneTapPort.registerDelegate(oneTap);
    ref.onDispose(() {
      _disposed = true;
      _daily?.cancel();
      _detachTrackWatcher?.call();
      _detachTrackWatcher = null;
      RadioOneTapPort.clearDelegate(oneTap);
    });
    // 3.2.58 / #16: en la app real, al abrir se revisa la bandeja contra Musica
    // y se drenan temporales huerfanos de pendingDeletes (cierre a mitad de cruce).
    if (Platform.environment['FLUTTER_TEST'] != 'true') {
      scheduleMicrotask(
        () => unawaited(
          _deferredStore
              .drainDeletes(
                attempts: debugDeleteAttempts,
                retryEvery: debugDeleteRetryEvery,
              )
              .then((_) {})
              .catchError((Object _) {}),
        ),
      );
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
    RadioOneTapPort.notifyEntriesChanged();
  }

  RadioOneTapDelegate _buildOneTapDelegate() => RadioOneTapDelegate(
    pendingForPath: (String path) {
      if (_disposed || path.isEmpty) return null;
      for (final CuratorEntry x in state.entries) {
        if (x.status == CuratorStatus.pending && sameAudioPath(x.file, path)) {
          return RadioPendingTrackInfo(
            id: x.id,
            title: x.title,
            file: x.file,
            stationId: x.stationId,
            subGenreId: x.subGenreId,
            genre: x.genre,
          );
        }
      }
      return null;
    },
    deferredAccepts: deferredAccepts,
    toggleDeferredAccept: (String id) => toggleDeferredAccept(id),
    setDeferredAcceptDir: setDeferredAcceptDir,
    discardOneClick: discardOneClickFromRadio,
    ensureTrackWatcher: ensureTrackWatcher,
    handleTrackChanged: handleTrackChanged,
    drainPendingMaster: drainPendingMaster,
    loadFolders: () async => <RadioAcceptFolderOption>[
      for (final RegenialAcceptFolder f in await regenialAcceptFolders())
        RadioAcceptFolderOption(f.path, f.label),
    ],
    suggestFolder:
        (List<RadioAcceptFolderOption> folders, RadioPendingTrackInfo e) =>
            suggestAcceptFolder(
              folders: <RegenialAcceptFolder>[
                for (final RadioAcceptFolderOption f in folders)
                  RegenialAcceptFolder(f.path, f.label),
              ],
              stationId: e.stationId,
              subGenreId: e.subGenreId,
              genre: e.genre,
            ),
    hasRegenial: acceptRegenialExists,
  );

  String? get _vibe => ref.read(vibeProvider).active;

  Map<String, TrackGenre>? _artists;
  int _artistsOf = -1;

  Map<String, TrackGenre> _libraryArtists(DiscoveryDedupController d) {
    final List<String> paths = d.libraryPaths;
    if (_artists == null || _artistsOf != paths.length) {
      _artistsOf = paths.length;
      _artists = discoveryLibraryArtists(paths, vibeMusicRoot());
    }
    return _artists!;
  }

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
        genreGate: discoveryGenreGateOn()
            ? discoveryGenreGate(library: _libraryArtists(dedup))
            : null,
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

  /// PENDIENTE-1A: Aceptar en curso (id): el boton queda deshabilitado.
  final ValueNotifier<Set<String>> pendingAccepts = ValueNotifier<Set<String>>(
    const <String>{},
  );

  bool isAcceptPending(String id) => pendingAccepts.value.contains(id);

  void _setAcceptPending(String id, bool on) {
    final Set<String> next = <String>{...pendingAccepts.value};
    on ? next.add(id) : next.remove(id);
    pendingAccepts.value = next;
  }

  /// PENDIENTE-1A (Gabriel t17u-t19u): Aceptar con carpeta elegida de
  /// ReGenial. Espera el cruce natural (`currentTrackPath() != src &&
  /// !isCrossfading()`, sin forceNext), copia verificada con
  /// [placeTrackGroup] (`keepSource: true`, nunca pisa) y solo entonces borra
  /// el temporal. Falla: el temporal queda y sube el error real (sin
  /// Descargas ni Por clasificar). null = cancelado por Eliminar.
  Future<RegenialAcceptResult?> acceptToFolder(
    String id, {
    required String destDir,
    required bool Function() isCrossfading,
    required String? Function() currentTrackPath,
    Duration poll = const Duration(milliseconds: 500),
  }) async {
    if (isAcceptPending(id)) {
      throw StateError('Ya se esta guardando esta cancion');
    }
    final CuratorEntry? e0 = _find(id);
    if (e0 == null || e0.status != CuratorStatus.pending) {
      throw StateError('La cancion ya no esta pendiente');
    }
    final String src = e0.file;
    final String? root = regenialRoot();
    final String? bad = regenialAcceptDirError(root, destDir);
    if (bad != null) throw StateError(bad);
    _setAcceptPending(id, true);
    try {
      while (sameAudioPath(currentTrackPath(), src) || isCrossfading()) {
        // PENDIENTE-1C: contenedor cerrado mientras esperaba: salir sin
        // leer estado (lanzaria), sin copiar ni borrar el temporal.
        if (_disposed) return null;
        if (_find(id)?.status != CuratorStatus.pending) return null;
        await Future<void>.delayed(poll);
      }
      if (_disposed) return null;
      final CuratorEntry? e = _find(id);
      if (e == null || e.status != CuratorStatus.pending) return null;
      if (!File(src).existsSync()) throw StateError('No existe: $src');
      final String? again = regenialAcceptDirError(root, destDir);
      if (again != null) throw StateError(again);
      final PlaceResult placed = await placeTrackGroup(
        src: src,
        destDir: destDir,
        keepSource: true,
        name: discoverySafeName(e.title),
      );
      final String path = placed.path;
      ref.read(discoveryDedupProvider).addLibraryPath(path);
      try {
        final Future<void> Function(String, String)? reg = debugCuratorRegister;
        if (reg != null) {
          await reg(path, e.genre);
        } else {
          await ref
              .read(dbServiceProvider)
              .saveTrackMetadata(path: path, genre: e.genre);
        }
      } catch (err) {
        debugPrint('[CURATOR] base local: $err');
      }
      if (debugCuratorRegister == null || trackGenreIndexInTemp()) {
        try {
          await registerSavedTrack(
            trackGenreIndexPath(),
            vibeMusicRoot(),
            path,
            stationId: e.stationId,
            subGenreId: e.subGenreId,
          );
        } catch (err) {
          debugPrint('[CURATOR] indice de generos: $err');
        }
      }
      await _injectPersistent(path, e);
      _replace(e.copyWith(status: CuratorStatus.accepted, finalPath: path));
      // Copia verificada: recien ahora se borra el temporal.
      final bool gone = await radioDeleteTemp(src);
      if (!gone) debugPrint('[CURATOR] temporal sin borrar: $src');
      final TargetOs os = PlatformRegistry.os;
      final bool mobile = os == TargetOs.android || os == TargetOs.ios;
      final RadioLyricFetcher? job = mobile ? null : _lyricJob;
      if (job != null) {
        lastAcceptLyrics = Future<void>(() => job(path)).catchError((
          Object err,
        ) {
          debugPrint('[CURATOR] letra local: $err');
        });
        unawaited(lastAcceptLyrics);
      }
      final String folder = root == null
          // RADIO-ACCEPT-SAVE-MUSIC-ROOT: sin ReGenial, relativa a Musica.
          ? _musicAcceptFolderLabel(destDir)
          : _acceptSegs(
        destDir,
        fold: false,
      ).sublist(_acceptSegs(root).length).join(' / ');
      return RegenialAcceptResult(
        path: path,
        folder: folder,
        lyricsPending: mobile,
        tempDeleted: gone,
      );
    } finally {
      // pendingAccepts no se libera en dispose: limpiarlo es seguro.
      _setAcceptPending(id, false);
    }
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

  /// #16: cierto en Android/iPhone (o cuando [debugIsMobile] lo fuerza).
  bool get _isMobile =>
      debugIsMobile ??
      (PlatformRegistry.os == TargetOs.android ||
          PlatformRegistry.os == TargetOs.ios);

  /// #16: registra el callback de masterizado de escritorio provisto por la UI
  /// (en pruebas prevalece [debugMasterRunner]).
  /// #16: enlaza el listener de pista actual a nivel de ProviderContainer
  /// (sobrevive al desmontaje del widget y evita acoplar curator -> livedj).
  void ensureTrackWatcher(void Function() Function() attach) {
    if (_detachTrackWatcher != null || _disposed) return;
    try {
      _detachTrackWatcher = attach();
    } catch (_) {}
  }

  /// #16: resuelve la carpeta destino segura de la estacion/subgenero activo
  /// respetando [libraryWriteBlocked] (ReGenial 100 % solo lectura).
  String? resolveRadioAcceptDir(CuratorEntry e) {
    final String dir = radioSaveDir(
      libraryDir: _destOf(e),
      fallbackDir: _fallbackOf(e),
    );
    if (dir.isEmpty || libraryWriteBlocked(dir, what: 'RADIO')) return null;
    return dir;
  }

  String? deferredAcceptDirFor(String id) => deferredAccepts.value[id];

  bool isDeferredAccept(String id) => deferredAccepts.value.containsKey(id);

  void _loadDeferredAccepts(List<CuratorEntry> entries) {
    final Set<String> pendingIds = <String>{
      for (final CuratorEntry e in entries)
        if (e.status == CuratorStatus.pending) e.id,
    };
    final File f = File(_deferredAcceptsStorePath());
    if (!f.existsSync()) {
      deferredAccepts.value = const <String, String>{};
      pendingAccepts.value = const <String>{};
      return;
    }
    try {
      final Object? raw = jsonDecode(f.readAsStringSync());
      if (raw is! Map) return;
      final Object? map = raw['deferredAccepts'];
      if (map is! Map) return;
      final Map<String, String> loaded = <String, String>{};
      for (final MapEntry<Object?, Object?> kv in map.entries) {
        final Object? k = kv.key;
        final Object? v = kv.value;
        if (k is String &&
            v is String &&
            v.isNotEmpty &&
            pendingIds.contains(k) &&
            !libraryWriteBlocked(v, what: 'RADIO')) {
          loaded[k] = v;
        }
      }
      deferredAccepts.value = Map<String, String>.unmodifiable(loaded);
      pendingAccepts.value = Set<String>.unmodifiable(loaded.keys);
    } catch (_) {
      deferredAccepts.value = const <String, String>{};
      pendingAccepts.value = const <String>{};
    }
  }

  void _saveDeferredAccepts(Map<String, String> data) {
    try {
      final String p = _deferredAcceptsStorePath();
      final File target = File(p);
      target.parent.createSync(recursive: true);
      final File tmp = File('$p.tmp');
      final String body = jsonEncode(<String, Object>{
        'version': 1,
        'deferredAccepts': data,
      });
      tmp.writeAsStringSync(body, flush: true);
      tmp.renameSync(p);
    } catch (err) {
      debugPrint('[CURATOR] #22 no se pudo persistir deferredAccepts: $err');
    }
  }

  void _setDeferredAcceptMap(Map<String, String> next) {
    final Map<String, String> frozen = Map<String, String>.unmodifiable(next);
    deferredAccepts.value = frozen;
    _saveDeferredAccepts(frozen);
  }

  /// #16: [Aceptar] en 1 toque sobre la pista DESCUBRE sonando.
  /// - Si ya estaba marcada y [destDir] es null, la cancela (toggle).
  /// - Si no estaba marcada, resuelve carpeta segura (o redirige fuera de
  ///   ReGenial) sin cortar audio ni abrir dialogo. Devuelve la carpeta elegida
  ///   o null si se cancelo o no se pudo inferir destino.
  String? toggleDeferredAccept(String id, {String? destDir}) {
    final CuratorEntry? e = _find(id);
    if (e == null || e.status != CuratorStatus.pending) return null;
    if (destDir == null && isDeferredAccept(id)) {
      cancelDeferredAccept(id);
      return null;
    }
    final String? target = destDir != null
        ? radioSaveDir(libraryDir: destDir, fallbackDir: _fallbackOf(e))
        : resolveRadioAcceptDir(e);
    if (target == null ||
        target.isEmpty ||
        libraryWriteBlocked(target, what: 'RADIO')) {
      return null;
    }
    final Map<String, String> next = Map<String, String>.from(
      deferredAccepts.value,
    );
    next[id] = target;
    _setDeferredAcceptMap(next);
    _setAcceptPending(id, true);
    return target;
  }

  /// #16: cambia la carpeta destino de un Aceptar pendiente antes del cruce,
  /// siempre redirigiendo fuera de ReGenial si cayera en ruta protegida.
  String? setDeferredAcceptDir(String id, String destDir) {
    final CuratorEntry? e = _find(id);
    if (e == null || e.status != CuratorStatus.pending) return null;
    final String safe = radioSaveDir(
      libraryDir: destDir,
      fallbackDir: _fallbackOf(e),
    );
    if (safe.isEmpty || libraryWriteBlocked(safe, what: 'RADIO')) return null;
    final Map<String, String> next = Map<String, String>.from(
      deferredAccepts.value,
    );
    next[id] = safe;
    _setDeferredAcceptMap(next);
    _setAcceptPending(id, true);
    return safe;
  }

  /// #16: cancela un Aceptar pendiente antes del cruce.
  bool cancelDeferredAccept(String id) {
    if (!deferredAccepts.value.containsKey(id)) return false;
    final Map<String, String> next = Map<String, String>.from(
      deferredAccepts.value,
    )..remove(id);
    _setDeferredAcceptMap(next);
    _setAcceptPending(id, false);
    return true;
  }

  /// #16: [Eliminar] en 1 toque sobre la pista DESCUBRE sonando (sin dialogo):
  /// 1) Cancela Aceptar pendiente si existia.
  /// 2) Registra huella inmediata en gatomix_discovery_discards.json.
  /// 3) Encola el temporal en pendingDeletes (JSON atomico).
  /// 4) Dispara mezcla suave via [onSkip] (forceNext).
  /// 5) El borrado fisico con [radioDeleteTemp] ocurre SOLO tras cambiar
  ///    `currentTrackPath` (sin miembros @visibleForTesting de LiveDJ).
  Future<void> discardOneClickFromRadio(
    String id, {
    required Future<void> Function() onSkip,
    String? currentTrackPath,
  }) async {
    final CuratorEntry? e = _find(id);
    if (e == null) return;
    cancelDeferredAccept(id);
    _replace(e.copyWith(status: CuratorStatus.rejected));
    await ref
        .read(discoveryDedupProvider)
        .discard(title: e.title, filename: e.file, id: e.id);
    _deferredStore.enqueueDelete(e.file);
    await onSkip();
    if (currentTrackPath != null && !sameAudioPath(currentTrackPath, e.file)) {
      await handleTrackChanged(currentTrackPath);
    }
  }

  /// #16: ejecuta los Aceptar diferidos y borrados pendientes de pistas que
  /// ya soltaron el deck (currentTrackPath != trackPath).
  Future<void> handleTrackChanged(String? currentTrackPath) async {
    if (_disposed) return;
    final int gen = ++_trackChangeGen;
    final Map<String, String> snapshot = Map<String, String>.from(
      deferredAccepts.value,
    );
    final List<MapEntry<CuratorEntry, String>> ready =
        <MapEntry<CuratorEntry, String>>[];
    for (final MapEntry<String, String> pair in snapshot.entries) {
      final CuratorEntry? e = _find(pair.key);
      if (e == null || e.status != CuratorStatus.pending) {
        cancelDeferredAccept(pair.key);
        continue;
      }
      if (!sameAudioPath(currentTrackPath, e.file)) {
        ready.add(MapEntry<CuratorEntry, String>(e, pair.value));
      }
    }
    for (final MapEntry<CuratorEntry, String> item in ready) {
      cancelDeferredAccept(item.key.id);
    }
    if (ready.isNotEmpty && debugReleaseDelay > Duration.zero) {
      await Future<void>.delayed(debugReleaseDelay);
    }
    if (_disposed) return;

    bool queuedDesktopMaster = false;
    for (final MapEntry<CuratorEntry, String> item in ready) {
      final CuratorEntry e = item.key;
      final String chosenDir = item.value;
      if (!File(e.file).existsSync()) continue;
      final String safeDir = radioSaveDir(
        libraryDir: chosenDir,
        fallbackDir: _fallbackOf(e),
      );
      if (libraryWriteBlocked(safeDir, what: 'RADIO')) continue;
      final RadioSaveResult saved = await radioSaveTrack(
        tempPath: e.file,
        targetDir: safeDir,
        stem: discoverySafeName(e.title),
        fetchLyrics: _isMobile ? null : _lyricJob,
      );
      ref.read(discoveryDedupProvider).addLibraryPath(saved.path);
      try {
        final Future<void> Function(String, String)? reg = debugCuratorRegister;
        if (reg != null) {
          await reg(saved.path, e.genre);
        } else {
          await ref
              .read(dbServiceProvider)
              .saveTrackMetadata(path: saved.path, genre: e.genre);
        }
      } catch (err) {
        debugPrint('[CURATOR] #16 no se pudo registrar en BD: $err');
      }
      if (debugCuratorRegister == null || trackGenreIndexInTemp()) {
        try {
          await registerSavedTrack(
            trackGenreIndexPath(),
            vibeMusicRoot(),
            saved.path,
            stationId: e.stationId,
            subGenreId: e.subGenreId,
          );
        } catch (err) {
          debugPrint('[CURATOR] #16 no se pudo registrar en indice: $err');
        }
      }
      await _injectPersistent(saved.path, e);
      _replace(
        e.copyWith(status: CuratorStatus.accepted, finalPath: saved.path),
      );
      // #22: inyectar en la estacion activa en memoria via puerto core/radio.
      final MapEntry<String, String>? fallbackSub = stationSubOf(e.genre);
      final String? st = e.stationId ?? fallbackSub?.key;
      final String? sub = e.subGenreId ?? fallbackSub?.value;
      if (st != null && sub != null) {
        RadioOneTapPort.notifyAccepted(st, sub, saved.path);
      }
      _deferredStore.enqueueDelete(e.file);
      _deferredStore.enqueueMaster(saved.path);
      if (!_isMobile) queuedDesktopMaster = true;
    }

    await _deferredStore.drainDeletes(
      canDelete: (String p) => !sameAudioPath(currentTrackPath, p),
      attempts: debugDeleteAttempts,
      retryEvery: debugDeleteRetryEvery,
    );

    if (queuedDesktopMaster && !_isMobile) {
      if (debugDesktopMasterDelay > Duration.zero) {
        await Future<void>.delayed(debugDesktopMasterDelay);
        if (_disposed || _trackChangeGen != gen) return;
      }
      await drainPendingMaster(isPlaying: false);
    }
  }

  /// #16: drena pendingMaster respetando plataforma, compuerta y ReGenial.
  Future<int> drainPendingMaster({bool isPlaying = false}) async {
    final RadioMasterRunner? runner = debugMasterRunner ?? masterRunner;
    if (runner == null) return 0;
    final RadioDeferredGate gate =
        debugMasterGate ??
        (String tag, Future<void> Function() job) =>
            HeavyWorkGate.run<void>(tag, job);
    return _deferredStore.drainMaster(
      runMaster: runner,
      gate: gate,
      mobile: _isMobile,
      canRun: () => !_disposed && (!_isMobile || !isPlaying),
    );
  }
}

final curatorProvider = NotifierProvider<CuratorNotifier, CuratorState>(
  CuratorNotifier.new,
);
