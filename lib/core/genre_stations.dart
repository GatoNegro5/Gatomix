import 'dart:io';
import 'dart:math';

import 'gatomix_store.dart' show peekTrackDna, warmTrackDnaFor, TrackDnaEntry;
import 'queue_bpm.dart' show knownBpm;
import 'track_energy.dart' show EnergyScale, levelFromStored;
import 'livedj_order.dart'
    show buildHarmonicShuffle, HarmonicDna, harmonicDnaOf;
import 'session_store.dart';
export 'brand_paths.dart' show kTrackGenreIndexName, kOldTrackGenreIndexName;

/// 3.1.61 Estaciones DiFogo (3.1.64: catalogo universal de 7 estaciones con
/// sub-generos canonicos, sin nombres de carpeta), y la sesion persistente de cada
/// estacion (pista, segundo, cola restante y ya sonadas). Dart puro: no
/// toca el motor de audio ni la biblioteca.

class GenreStation {
  const GenreStation(
    this.key,
    this.title,
    this.subGenres,
    this.count, {
    this.folders = const <String, List<String>>{},
    this.subCounts = const <String, int>{},
  });

  /// Clave estable en el JSON (una de las 7 estaciones universales).
  final String key;
  final String title;

  /// 3.1.64: sub-generos canonicos visibles (nunca nombres de carpeta).
  final List<String> subGenres;
  final int count;

  /// Carpetas locales que alimentan cada sub-genero (solo interno).
  final Map<String, List<String>> folders;

  /// Canciones locales por sub-genero.
  final Map<String, int> subCounts;
}

/// Sub-genero canonico y los terminos que usa el Auto-Curador.
class StationSub {
  const StationSub(this.label, this.terms);
  final String label;
  final String terms;
}

class UniversalStation {
  const UniversalStation(this.key, this.title, this.subs);
  final String key;
  final String title;
  final List<StationSub> subs;
}

/// 3.1.64: catalogo universal fijo de DiFogo, en este orden. No depende de
/// como se llamen las carpetas del disco.
const List<UniversalStation> kUniversalStations = <UniversalStation>[
  UniversalStation('momento', 'Música del Momento', <StationSub>[
    StationSub('Pop', 'Pop Rock Pop Latino Pop Inglés hits'),
    StationSub('Reggaetón', 'Reggaetón hits'),
    StationSub('HipHop', 'Hip Hop Rap hits'),
    StationSub('Electrónica', 'Electrónica EDM hits'),
    StationSub('R&B', 'R&B hits'),
  ]),
  UniversalStation('ochenteras', 'Ochenteras', <StationSub>[
    StationSub('Disco', 'Disco 80s hits'),
    StationSub('Punk', 'Punk 80s'),
    StationSub('Pop', 'Pop 80s hits'),
    StationSub('Rock', 'Rock 80s hits'),
    StationSub('HipHop', 'Hip Hop 80s'),
    StationSub('Eurodance', 'Eurodance Dance 80s'),
    // 3.1.68: bucket de respaldo (canciones sin match en el lexico).
    StationSub('Todas', 'Ochenteras 80s hits'),
  ]),
  UniversalStation('tropical', 'Tropical', <StationSub>[
    StationSub('Salsa', 'Salsa'),
    StationSub('Cumbia', 'Cumbia'),
    StationSub('Merengue', 'Merengue'),
    StationSub('Bachatas', 'Bachata'),
    StationSub('Todas', 'Música tropical bailable'),
  ]),
  UniversalStation('fiesta', 'Fiesta MIX', <StationSub>[
    StationSub('Crossover & Hora Loca', 'Crossover Hora Loca'),
    StationSub('Electro Fiesta & Guaracha', 'Guaracha Electro Fiesta'),
    StationSub('Hits Bailables', 'Hits bailables'),
    StationSub('Mix', 'DJ Mix fiesta'),
    StationSub('Todas', 'Fiesta mix'),
  ]),
  UniversalStation('rock', 'Rock', <StationSub>[
    StationSub('Rock Clásico Español', 'Rock clásico en español'),
    StationSub('Rock Clásico en Inglés', 'Classic Rock'),
    StationSub('Heavy Metal', 'Heavy Metal'),
    StationSub('Grunge', 'Grunge'),
    StationSub('Todas', 'Rock'),
  ]),
  UniversalStation('baladas', 'Baladas', <StationSub>[
    StationSub('En Inglés', 'Baladas en inglés love songs'),
    StationSub('En Español', 'Baladas románticas en español'),
    StationSub('Todas', 'Baladas románticas'),
  ]),
  UniversalStation('nacional', 'Música Nacional Bailable', <StationSub>[
    StationSub('Cumbia & Chicha Nacional', 'Cumbia Chicha Ecuador'),
    StationSub('Paseíto & Sanjuanito', 'Paseíto Sanjuanito Ecuador'),
    StationSub('Tecnocumbia', 'Tecnocumbia Ecuador'),
    StationSub('Todas', 'Música nacional bailable Ecuador'),
  ]),
  UniversalStation('cuchilleras', 'Cuchilleras', <StationSub>[
    StationSub('Vallenatos', 'Vallenato'),
    StationSub('Boleros', 'Bolero'),
    StationSub('Valses', 'Vals'),
    StationSub('Rancheras', 'Ranchera'),
  ]),
];

/// 3.1.68: estaciones que recibieron el sub-genero "Todas".
const List<String> kTodasAddedIn3168 = <String>[
  'ochenteras',
  'tropical',
  'baladas',
];

// Claves de la 3.1.61/62 que pueden seguir en sesiones guardadas.
const Map<String, String> _legacyTitles = <String, String>{
  'actualidad': 'Actualidad',
  'romanticas': 'Románticas & Baladas',
  'rockpop': 'Rock & Pop',
};

String stationFold(String s) {
  // 3.2.1: tambien dieresis y acentos europeos (Mago de Oz, Motorhead,
  // Motley Crue) y marcas combinadas sueltas (nombres NFD de macOS).
  const String from = 'áéíóúüñÁÉÍÓÚÜÑäöëïàèìòùâêîôûçÄÖËÏÀÈÌÒÙÂÊÎÔÛÇ';
  const String to = 'aeiouunaeiouunaoeiaeiouaeioucaoeiaeiouaeiouc';
  final StringBuffer b = StringBuffer();
  for (final int r in s.runes) {
    if (r >= 0x0300 && r <= 0x036F) continue;
    final String c = String.fromCharCode(r);
    final int i = from.indexOf(c);
    b.write(i < 0 ? c : to[i]);
  }
  return b.toString().toLowerCase();
}

bool _has(String f, List<String> words) => words.any(f.contains);

final RegExp _rapWord = RegExp(r'(^|[^a-z])(rap|hip)');

/// 3.1.64: estacion y sub-genero canonico de una carpeta local, por reglas
/// sobre su nombre; null si no encaja en ninguna (no se muestra).
/// 3.1.67: null tambien para carpetas genericas (Descargas, Mix...) y para
/// las raices canonicas `<Estacion>/`: sus canciones se clasifican una a una.
MapEntry<String, String>? stationSubOf(String folder) {
  final String slug = stationSlug(folder).toLowerCase();
  for (final UniversalStation u in kUniversalStations) {
    if (stationSlug(u.title).toLowerCase() == slug) return null;
  }
  final MapEntry<String, String>? raw = _stationSubOfRaw(folder);
  if (isGenericMusicFolder(folder) && raw == null) {
    return null;
  }
  return raw;
}

/// #11D: estacion y sub-genero propios de la subcarpeta [child] que esta
/// dentro de una carpeta Actualidad* ([parentFold] = padre ya plegado).
/// null si el nombre de la subcarpeta no dice genero: hereda del padre.
MapEntry<String, String>? _actualidadOwnSub(String child, String parentFold) {
  final String leaf = child.split(RegExp(r'[\\/]')).last.trim();
  if (leaf.isEmpty || stationFold(leaf).contains('actualidad')) return null;
  MapEntry<String, String>? own = _stationSubOfRaw(leaf);
  // Eurodance (p. ej. "Eurodance 90s") es de epoca/dance aunque no diga
  // 80: Ochenteras > Eurodance, igual que el lexico de artistas.
  if (own == null && stationFold(leaf).contains('eurodance')) {
    own = const MapEntry<String, String>('ochenteras', 'Eurodance');
  }
  if (own == null) return null;
  // Rock sin idioma en la subcarpeta (Pop Rock): lo da el padre
  // (Actualidad Ingles / Actualidad Espanol).
  if (own.key == 'rock' && own.value == 'Todas') {
    if (_has(parentFold, <String>['ingl', 'english'])) {
      return const MapEntry<String, String>('rock', 'Rock Clásico en Inglés');
    }
    if (parentFold.contains('espan')) {
      return const MapEntry<String, String>('rock', 'Rock Clásico Español');
    }
  }
  return own;
}

/// #11D: si [segs] (ruta plegada) tiene una carpeta Actualidad* por encima
/// de su ultimo tramo, la clasificacion propia de la subcarpeta reconocible
/// mas cercana al archivo; null si ninguna lo es (manda la ruta completa).
MapEntry<String, String>? _actualidadChildSub(List<String> segs) {
  if (segs.length < 2) return null;
  int act = -1;
  for (int i = 0; i < segs.length - 1; i++) {
    if (segs[i].contains('actualidad')) act = i;
  }
  if (act < 0) return null;
  final String parentFold = segs.sublist(0, act + 1).join('/');
  for (int j = segs.length - 1; j > act; j--) {
    final MapEntry<String, String>? own = _actualidadOwnSub(
      segs[j],
      parentFold,
    );
    if (own != null) return own;
  }
  return null;
}

MapEntry<String, String>? _stationSubOfRaw(String folder) {
  final String f = stationFold(folder);
  MapEntry<String, String> m(String k, String s) =>
      MapEntry<String, String>(k, s);
  // 3.2.58: ruta `Padre/Hijo` cuyo ultimo tramo dice balada/romant: manda
  // ese tramo aunque el padre diga 80 (`80s Espanol/Baladas y Pop`).
  final List<String> segs = f.split(RegExp(r'[\\/]'));
  // 2026-12-24 (Gabriel 16:10): carpeta Mix (y sus subcarpetas) es
  // exclusiva de Fiesta MIX; nunca entra a otra estacion ni a sueltas.
  if (segs.any((String seg) => seg.trim() == 'mix')) {
    return m('fiesta', 'Mix');
  }
  // #11D: una carpeta contenedora Actualidad* no impone momento/Pop a una
  // subcarpeta cuyo propio nombre ya dice su estacion o sub-genero.
  final MapEntry<String, String>? bajoActualidad = _actualidadChildSub(segs);
  if (bajoActualidad != null) return bajoActualidad;
  if (segs.length > 1 && _has(segs.last, <String>['balada', 'romant'])) {
    final bool en =
        _has(segs.last, <String>['ingl', 'english']) ||
        (!segs.last.contains('espan') && _has(f, <String>['ingl', 'english']));
    return en ? m('baladas', 'En Inglés') : m('baladas', 'En Español');
  }
  if (_has(f, <String>[
    'nacional',
    'chicha',
    'sanjuan',
    'paseit',
    'tecnocumbia',
  ])) {
    if (f.contains('tecno')) return m('nacional', 'Tecnocumbia');
    if (_has(f, <String>['sanjuan', 'paseit'])) {
      return m('nacional', 'Paseíto & Sanjuanito');
    }
    if (_has(f, <String>['chicha', 'cumbia'])) {
      return m('nacional', 'Cumbia & Chicha Nacional');
    }
    return m('nacional', 'Todas');
  }
  if (_has(f, <String>['80', 'ochent'])) {
    if (f.contains('disco')) return m('ochenteras', 'Disco');
    if (f.contains('punk')) return m('ochenteras', 'Punk');
    if (_has(f, <String>['euro', 'dance'])) return m('ochenteras', 'Eurodance');
    if (_rapWord.hasMatch(f)) return m('ochenteras', 'HipHop');
    if (f.contains('rock')) return m('ochenteras', 'Rock');
    return m('ochenteras', 'Pop');
  }
  if (_has(f, <String>[
    'fiesta',
    'guarach',
    'crossover',
    'hora loca',
    'bailable',
  ])) {
    if (_has(f, <String>['crossover', 'hora loca'])) {
      return m('fiesta', 'Crossover & Hora Loca');
    }
    if (_has(f, <String>['guarach', 'electro'])) {
      return m('fiesta', 'Electro Fiesta & Guaracha');
    }
    if (_has(f, <String>['bailable', 'hits'])) {
      return m('fiesta', 'Hits Bailables');
    }
    return m('fiesta', 'Todas');
  }
  if (f.contains('salsa')) return m('tropical', 'Salsa');
  if (f.contains('cumbia')) return m('tropical', 'Cumbia');
  if (f.contains('merengue')) return m('tropical', 'Merengue');
  if (f.contains('bachat')) return m('tropical', 'Bachatas');
  if (f.contains('vallenato')) return m('cuchilleras', 'Vallenatos');
  if (f.contains('bolero')) return m('cuchilleras', 'Boleros');
  if (f.contains('vals')) return m('cuchilleras', 'Valses');
  if (f.contains('rancher')) return m('cuchilleras', 'Rancheras');
  if (_has(f, <String>['balada', 'romant'])) {
    return _has(f, <String>['ingl', 'english'])
        ? m('baladas', 'En Inglés')
        : m('baladas', 'En Español');
  }
  if (_has(f, <String>['rock', 'metal', 'grunge', 'espanola'])) {
    if (f.contains('metal')) return m('rock', 'Heavy Metal');
    if (f.contains('grunge')) return m('rock', 'Grunge');
    if (_has(f, <String>['ingl', 'english'])) {
      return m('rock', 'Rock Clásico en Inglés');
    }
    if (f.contains('espan')) return m('rock', 'Rock Clásico Español');
    return m('rock', 'Todas');
  }
  if (_has(f, <String>[
        'actualidad',
        'pop',
        'reggaeton',
        'electr',
        'r&b',
        'rnb',
        'nuev',
        'urban',
      ]) ||
      _rapWord.hasMatch(f)) {
    if (f.contains('reggaeton')) return m('momento', 'Reggaetón');
    if (_rapWord.hasMatch(f)) return m('momento', 'HipHop');
    if (f.contains('electr')) return m('momento', 'Electrónica');
    if (_has(f, <String>['r&b', 'rnb'])) return m('momento', 'R&B');
    if (_has(f, <String>['actualidad', 'pop', 'urban'])) {
      return m('momento', 'Pop');
    }
    return null;
  }
  return null;
}

UniversalStation? universalStation(String key) {
  for (final UniversalStation u in kUniversalStations) {
    if (u.key == key) return u;
  }
  return null;
}

/// true si [label] es un sub-genero canonico de la estacion [key].
bool isStationSub(String key, String label) =>
    universalStation(key)?.subs.any((StationSub s) => s.label == label) ??
    false;

/// true si [label] es el sub-genero interno de respaldo ("Todas"), oculto en
/// el panel pero incluido por dentro cuando suena la estacion completa.
bool isHiddenFallbackSub(String label) =>
    label == 'Todas' || label.startsWith('Todas ');

/// Sub-generos visibles (sin el respaldo interno "Todas").
List<String> stationVisibleSubs(Iterable<String> subs) => <String>[
  for (final String s in subs)
    if (!isHiddenFallbackSub(s)) s,
];

/// Sub-generos visibles canonicos de la estacion [key].
List<String> stationVisibleSubsOf(String key) => <String>[
  for (final StationSub s
      in universalStation(key)?.subs ?? const <StationSub>[])
    if (!isHiddenFallbackSub(s.label)) s.label,
];

/// Expande [subs] con el respaldo interno ("Todas") cuando todos los
/// sub-generos visibles de [key] estan marcados, para no dejar huerfanas
/// carpetas sin sub-genero (como Fiesta/ o Nacional/).
List<String> stationExpandWithFallback(String key, List<String> subs) {
  final String? fb = stationFallbackSub(key);
  if (fb == null || subs.contains(fb)) return subs;
  final List<String> vis = stationVisibleSubsOf(key);
  if (vis.isEmpty) return subs;
  if (vis.every(subs.contains)) return <String>[...subs, fb];
  return subs;
}

/// Arma las 7 estaciones universales (siempre todas, en orden) con las
/// carpetas (nombre, canciones) mapeadas a cada sub-genero.
/// 3.1.67: [extra] suma las canciones clasificadas una a una (carpetas
/// genericas) por estacion y sub-genero.
List<GenreStation> groupStations(
  List<MapEntry<String, int>> folders, {
  Map<String, Map<String, int>> extra = const <String, Map<String, int>>{},
}) {
  final Map<String, Map<String, List<MapEntry<String, int>>>> by =
      <String, Map<String, List<MapEntry<String, int>>>>{};
  for (final MapEntry<String, int> f in folders) {
    final MapEntry<String, String>? s = stationSubOf(f.key);
    if (s == null) continue;
    ((by[s.key] ??= <String, List<MapEntry<String, int>>>{})[s.value] ??=
            <MapEntry<String, int>>[])
        .add(f);
  }
  int byName(MapEntry<String, int> a, MapEntry<String, int> b) =>
      stationFold(a.key).compareTo(stationFold(b.key));
  final List<GenreStation> out = <GenreStation>[];
  for (final UniversalStation u in kUniversalStations) {
    final Map<String, List<MapEntry<String, int>>> g =
        by[u.key] ?? const <String, List<MapEntry<String, int>>>{};
    final Map<String, List<String>> fol = <String, List<String>>{};
    final Map<String, int> counts = <String, int>{};
    int total = 0;
    for (final StationSub s in u.subs) {
      final List<MapEntry<String, int>> l = List<MapEntry<String, int>>.from(
        g[s.label] ?? const <MapEntry<String, int>>[],
      )..sort(byName);
      fol[s.label] = <String>[for (final MapEntry<String, int> e in l) e.key];
      final int c =
          l.fold<int>(0, (int a, MapEntry<String, int> e) => a + e.value) +
          (extra[u.key]?[s.label] ?? 0);
      counts[s.label] = c;
      total += c;
    }
    out.add(
      GenreStation(
        u.key,
        u.title,
        <String>[for (final StationSub s in u.subs) s.label],
        total,
        folders: fol,
        subCounts: counts,
      ),
    );
  }
  return out;
}

/// 3.2.44: subcarpetas de 2do nivel con sub-genero propio. [children] es
/// carpeta de 1er nivel -> (subcarpeta -> canciones). Una subcarpeta se
/// separa de su padre si su ruta `Padre<sep>Hijo` cae en la MISMA estacion
/// con OTRO sub-genero (p. ej. `80s Ingles<sep>New Wave y Punk` -> Punk).
/// Devuelve padre -> (ruta relativa del hijo -> canciones).
Map<String, Map<String, int>> stationSplitChildren(
  Map<String, Map<String, int>> children,
) {
  final String sep = Platform.pathSeparator;
  final Map<String, Map<String, int>> out = <String, Map<String, int>>{};
  children.forEach((String top, Map<String, int> kids) {
    final MapEntry<String, String>? p = stationSubOf(top);
    if (p == null) return;
    kids.forEach((String child, int n) {
      if (n <= 0) return;
      final String rel = top + sep + child;
      final MapEntry<String, String>? c = stationSubOf(rel);
      if (c == null) return;
      // #11D: dentro de Actualidad* se separa toda subcarpeta reconocible:
      // de otra estacion (Merengue, Salsa, Vallenato, Pop Rock, Eurodance)
      // o del mismo sub-genero (Pop). Sin genero propio sigue en el padre.
      if (stationFold(top).contains('actualidad') &&
          _actualidadOwnSub(child, stationFold(top)) != null) {
        (out[top] ??= <String, int>{})[rel] = n;
        return;
      }
      // 3.2.58: un hijo de baladas dentro de una carpeta de los 80 se va a
      // Baladas; fuera de ese caso, solo se separa en la misma estacion.
      final bool balada80 = p.key == 'ochenteras' && c.key == 'baladas';
      if (!balada80 && (c.key != p.key || c.value == p.value)) return;
      (out[top] ??= <String, int>{})[rel] = n;
    });
  });
  return out;
}

/// 3.2.44: carpetas (nombre, canciones) para [groupStations] y
/// [stationFolders]: cada padre con sus canciones menos las de sus hijos
/// separados, y cada hijo separado como entrada propia.
List<MapEntry<String, int>> stationLibraryEntries(
  List<MapEntry<String, int>> tops,
  Map<String, Map<String, int>> split,
) {
  final List<MapEntry<String, int>> out = <MapEntry<String, int>>[];
  for (final MapEntry<String, int> t in tops) {
    final Map<String, int> kids = split[t.key] ?? const <String, int>{};
    final int inKids = kids.values.fold<int>(0, (int a, int b) => a + b);
    final int rest = t.value - inKids;
    out.add(MapEntry<String, int>(t.key, rest < 0 ? 0 : rest));
    kids.forEach((String rel, int n) => out.add(MapEntry<String, int>(rel, n)));
  }
  return out;
}

/// 3.2.44: quita de [tracks] (pistas de [folders], listadas en recursivo
/// bajo [root]) las de subcarpetas separadas que no estan en [folders]:
/// el padre `80s Ingles` (Pop) no arrastra a `New Wave y Punk` (Punk).
List<String> stationDropSplit(
  List<String> tracks,
  List<String> folders,
  Map<String, Map<String, int>> split,
  String root,
) {
  if (split.isEmpty) return tracks;
  // Padre e hijo elegidos a la vez: cada pista una sola vez.
  final Set<String> seen = <String>{};
  tracks = <String>[
    for (final String t in tracks)
      if (seen.add(stationPathKey(t))) t,
  ];
  final String sep = Platform.pathSeparator;
  final Set<String> picked = <String>{
    for (final String f in folders) stationPathKey(f),
  };
  final List<String> drop = <String>[];
  for (final String f in folders) {
    for (final String rel in split[f]?.keys ?? const <String>[]) {
      if (picked.contains(stationPathKey(rel))) continue;
      drop.add('${stationPathKey(root + sep + rel)}/');
    }
  }
  if (drop.isEmpty) return tracks;
  return <String>[
    for (final String t in tracks)
      if (!drop.any(stationPathKey(t).startsWith)) t,
  ];
}

/// Carpetas locales de los sub-generos [subs] de [key]. Lo que no es un
/// sub-genero canonico (sesiones de la 3.1.61/62) se usa tal cual.
List<String> stationFolders(
  String key,
  List<String> subs,
  Iterable<String> library,
) {
  final Set<String> want = <String>{
    for (final String s in subs)
      if (isStationSub(key, s)) s,
  };
  final List<String> out = <String>[
    for (final String s in subs)
      if (!isStationSub(key, s)) s,
  ];
  if (want.isEmpty) return out;
  for (final String f in library) {
    final MapEntry<String, String>? m = stationSubOf(f);
    if (m != null &&
        m.key == key &&
        want.contains(m.value) &&
        !out.contains(f)) {
      out.add(f);
    }
  }
  return out;
}

class StationFeed {
  const StationFeed(this.folder, this.query, [this.sub]);

  /// Carpeta destino si el usuario acepta el tema en la bandeja.
  final String folder;

  /// Terminos canonicos de busqueda (null = el nombre de la carpeta).
  final String? query;

  /// 3.1.68: sub-genero canonico pedido (viaja con el tema a la bandeja).
  final String? sub;
}

/// Que pide el Auto-Curador para una estacion corta: el sub-genero en visto
/// con menos canciones, con sus terminos canonicos.
StationFeed? stationFeedFor(
  String key,
  List<String> subs,
  Map<String, int> library, {
  Map<String, Map<String, int>> extra = const <String, Map<String, int>>{},
}) {
  if (subs.isEmpty) return null;
  final UniversalStation? u = universalStation(key);
  StationFeed? best;
  int bestN = 1 << 30;
  final List<String> visSubs = stationVisibleSubs(subs);
  final Iterable<String> targetSubs = visSubs.isNotEmpty ? visSubs : subs;
  for (final String s in targetSubs) {
    StationSub? def;
    for (final StationSub d in u?.subs ?? const <StationSub>[]) {
      if (d.label == s) def = d;
    }
    if (def == null) {
      final int n = library[s] ?? 0;
      if (n < bestN) {
        bestN = n;
        best = StationFeed(s, null);
      }
      continue;
    }
    int n = extra[key]?[s] ?? 0;
    String? folder;
    int top = -1;
    for (final MapEntry<String, int> e in library.entries) {
      final MapEntry<String, String>? m = stationSubOf(e.key);
      if (m == null || m.key != key || m.value != s) continue;
      n += e.value;
      if (e.value > top) {
        top = e.value;
        folder = e.key;
      }
    }
    if (n < bestN) {
      bestN = n;
      // 3.1.67: sin carpeta previa, destino canonico <Estacion>/<Sub>.
      best = StationFeed(
        folder ?? stationCanonicalRel(key, s),
        def.terms,
        def.label,
      );
    }
  }
  return best;
}

/// Titulo visible de una clave de estacion.
String stationTitleOf(String key) {
  final UniversalStation? u = universalStation(key);
  if (u != null) return u.title;
  final String? old = _legacyTitles[key];
  if (old != null) return old;
  return key.startsWith('g:') ? key.substring(2) : key;
}

String stationPathKey(String p) =>
    p.replaceAll('\\', '/').replaceAll(RegExp(r'/+'), '/').toLowerCase();

class GenreSession {
  const GenreSession({
    this.subGenresChecked = const <String>[],
    this.currentTrackPath,
    this.positionMs = 0,
    this.remainingQueuePaths = const <String>[],
    this.playedPaths = const <String>[],
    this.shuffleEnabled = true,
    this.updatedAt,
  });

  final List<String> subGenresChecked;
  final String? currentTrackPath;
  final int positionMs;
  final List<String> remainingQueuePaths;
  final List<String> playedPaths;
  final bool shuffleEnabled;
  final String? updatedAt;

  GenreSession copyWith({
    List<String>? subGenresChecked,
    String? currentTrackPath,
    bool clearCurrent = false,
    int? positionMs,
    List<String>? remainingQueuePaths,
    List<String>? playedPaths,
  }) => GenreSession(
    subGenresChecked: subGenresChecked ?? this.subGenresChecked,
    currentTrackPath: clearCurrent
        ? null
        : (currentTrackPath ?? this.currentTrackPath),
    positionMs: positionMs ?? this.positionMs,
    remainingQueuePaths: remainingQueuePaths ?? this.remainingQueuePaths,
    playedPaths: playedPaths ?? this.playedPaths,
    shuffleEnabled: shuffleEnabled,
    updatedAt: DateTime.now().toIso8601String(),
  );

  Map<String, dynamic> toJson() => <String, dynamic>{
    'subGenresChecked': subGenresChecked,
    'currentTrackPath': currentTrackPath,
    'positionMs': positionMs,
    'remainingQueuePaths': remainingQueuePaths,
    'playedPaths': playedPaths,
    'shuffleEnabled': shuffleEnabled,
    'updatedAt': updatedAt ?? DateTime.now().toIso8601String(),
  };

  static List<String> _list(Object? v) => <String>[
    if (v is List)
      for (final Object? e in v)
        if (e is String && e.isNotEmpty) e,
  ];

  static GenreSession fromJson(Object? raw) {
    if (raw is! Map) return const GenreSession();
    final Object? cur = raw['currentTrackPath'];
    final Object? pos = raw['positionMs'];
    final Object? up = raw['updatedAt'];
    return GenreSession(
      subGenresChecked: _list(raw['subGenresChecked']),
      currentTrackPath: cur is String && cur.isNotEmpty ? cur : null,
      positionMs: pos is int && pos > 0 ? pos : 0,
      remainingQueuePaths: _list(raw['remainingQueuePaths']),
      playedPaths: _list(raw['playedPaths']),
      shuffleEnabled: raw['shuffleEnabled'] != false,
      updatedAt: up is String ? up : null,
    );
  }
}

/// Archivo `gatomix_genre_sessions.json`: `{active, stations: {clave: sesion}}`.
class GenreSessionDoc {
  GenreSessionDoc({this.active, Map<String, GenreSession>? stations})
    : stations = stations ?? <String, GenreSession>{};

  String? active;
  final Map<String, GenreSession> stations;

  static GenreSessionDoc read(String path) {
    final Object? raw = SessionStore.readJson(path);
    final GenreSessionDoc d = GenreSessionDoc();
    if (raw is! Map) return d;
    final Object? a = raw['active'];
    d.active = a is String && a.isNotEmpty ? a : null;
    final Object? s = raw['stations'];
    if (s is Map) {
      for (final MapEntry<dynamic, dynamic> e in s.entries) {
        if (e.key is String) {
          d.stations[e.key as String] = GenreSession.fromJson(e.value);
        }
      }
    }
    // 3.1.68: sesiones de antes (schema 1) no conocian "Todas" en
    // Ochenteras, Tropical y Baladas: entra en visto por defecto.
    final Object? sc = raw['schema'];
    if (sc is! int || sc < 2) {
      for (final String k in kTodasAddedIn3168) {
        final GenreSession? g = d.stations[k];
        if (g == null ||
            g.subGenresChecked.isEmpty ||
            g.subGenresChecked.contains('Todas') ||
            !g.subGenresChecked.every((String x) => isStationSub(k, x))) {
          continue;
        }
        d.stations[k] = GenreSession(
          subGenresChecked: <String>[...g.subGenresChecked, 'Todas'],
          currentTrackPath: g.currentTrackPath,
          positionMs: g.positionMs,
          remainingQueuePaths: g.remainingQueuePaths,
          playedPaths: g.playedPaths,
          shuffleEnabled: g.shuffleEnabled,
          updatedAt: g.updatedAt,
        );
      }
    }
    // 2026-12-24: Vallenatos salio de Tropical hacia Cuchilleras. Limpiar
    // sesiones guardadas de Tropical para que stationFolders no lo trate
    // como nombre de carpeta literal.
    final GenreSession? trop = d.stations['tropical'];
    if (trop != null && trop.subGenresChecked.contains('Vallenatos')) {
      d.stations['tropical'] = trop.copyWith(
        subGenresChecked: <String>[
          for (final String x in trop.subGenresChecked)
            if (x != 'Vallenatos') x,
        ],
      );
    }
    return d;
  }

  /// Escritura atomica (.tmp y rename) en la carpeta de datos de la app.
  Future<void> write(String path) {
    try {
      File(path).parent.createSync(recursive: true);
    } catch (_) {}
    return SessionStore.writeJson(path, <String, dynamic>{
      'schema': 2,
      'active': active,
      'stations': <String, dynamic>{
        for (final MapEntry<String, GenreSession> e in stations.entries)
          e.key: e.value.toJson(),
      },
    });
  }
}

class StationPlan {
  const StationPlan({
    required this.currentTrackPath,
    required this.positionMs,
    required this.queue,
    required this.played,
    required this.resumed,
  });

  /// Pista con la que arranca (null = la primera de [queue]).
  final String? currentTrackPath;
  final int positionMs;
  final List<String> queue;
  final List<String> played;

  /// true si continua una sesion guardada (misma pista y segundo).
  final bool resumed;
}

/// Arma la cola de una estacion con [all] (pistas de las sub-carpetas en
/// visto). Si hay sesion guardada, sigue en su pista y segundo, respeta el
/// orden restante y agrega al final (barajadas) las pistas nuevas. Nunca
/// repite [GenreSession.playedPaths]; solo lo reinicia cuando ya sono el
/// 100 % de la estacion.
/// 3.2.28: con [bpmOf] (y [keyOf]/[dnaOf]) las pistas nuevas salen en orden
/// de energia pareja (ver [stationSmartShuffle]); la cola guardada no se
/// reordena.
StationPlan planStation(
  List<String> all,
  GenreSession? saved, {
  Random? rng,
  bool Function(String path)? exists,
  double Function(String path)? bpmOf,
  String? Function(String path)? keyOf,
  HarmonicDna? Function(String path)? dnaOf,
  bool energyContinuity = false,
  bool Function(String path)? keepExtra,
}) {
  final Random r = rng ?? Random();
  final bool Function(String) ok = exists ?? (String p) => true;
  final Map<String, String> byKey = <String, String>{
    for (final String p in all) stationPathKey(p): p,
  };
  // #11A: pistas guardadas fuera de [all] que [keepExtra] acepta (nuevas de
  // DESCUBRE de la estacion) siguen en su lugar.
  String? kept(String p) {
    final String? hit = byKey[stationPathKey(p)];
    if (hit != null) return hit;
    return keepExtra != null && keepExtra(p) && ok(p) ? p : null;
  }

  final Set<String> played = <String>{
    for (final String p in saved?.playedPaths ?? const <String>[])
      if (byKey.containsKey(stationPathKey(p))) stationPathKey(p),
  };
  String? current;
  int pos = 0;
  final String? sc = saved?.currentTrackPath;
  if (sc != null) {
    final String k = stationPathKey(sc);
    final String? c = kept(sc);
    if (c != null && !played.contains(k) && ok(c)) {
      current = c;
      pos = saved!.positionMs;
    }
  }
  final Set<String> used = <String>{
    ...played,
    if (current != null) stationPathKey(current),
  };
  final List<String> queue = <String>[];
  for (final String p in saved?.remainingQueuePaths ?? const <String>[]) {
    final String k = stationPathKey(p);
    final String? q = kept(p);
    if (q != null && used.add(k)) queue.add(q);
  }
  final List<String> fresh = <String>[
    for (final MapEntry<String, String> e in byKey.entries)
      if (!used.contains(e.key)) e.value,
  ]..sort();
  // 3.1.70: Smart Shuffle (Fisher-Yates + artistas dispersos), tambien en
  // la union con lo que ya estaba en la cola.
  queue.addAll(
    stationSmartShuffle(
      fresh,
      r,
      after: queue.isNotEmpty ? queue.last : current,
      bpmOf: bpmOf,
      keyOf: keyOf,
      dnaOf: dnaOf,
      energyContinuity: energyContinuity,
    ),
  );
  if (current == null && queue.isEmpty && all.isNotEmpty) {
    // Ya sono el 100 %: se reinicia lo sonado y se baraja todo de nuevo.
    final List<String> again = stationSmartShuffle(
      byKey.values.toList()..sort(),
      r,
      bpmOf: bpmOf,
      keyOf: keyOf,
      dnaOf: dnaOf,
      energyContinuity: energyContinuity,
    );
    return StationPlan(
      currentTrackPath: null,
      positionMs: 0,
      queue: again,
      played: const <String>[],
      resumed: false,
    );
  }
  return StationPlan(
    currentTrackPath: current,
    positionMs: pos,
    queue: queue,
    played: <String>[
      for (final String p in saved?.playedPaths ?? const <String>[])
        if (played.contains(stationPathKey(p))) p,
    ],
    resumed: current != null,
  );
}

/// #11A: mazo nuevo de un ciclo completo de la estacion agotada: el 100 % de
/// [all] (sub-generos activos) barajado con [stationSmartShuffle], sin la
/// que suena ni la cola restante (ya estan en curso). Las ultimas [recent]
/// sonadas van al final para no repetirlas enseguida. Nunca repite el orden
/// del ciclo anterior si hay otro posible.
List<String> stationNewDeck(
  List<String> all,
  Random rng, {
  String? current,
  List<String> queue = const <String>[],
  List<String> played = const <String>[],
  int recent = 20,
  double Function(String path)? bpmOf,
  String? Function(String path)? camelotOf,
  HarmonicDna? Function(String path)? dnaOf,
  bool energyContinuity = false,
}) {
  final Set<String> seen = <String>{
    if (current != null) stationPathKey(current),
    for (final String p in queue) stationPathKey(p),
  };
  final List<String> deck = <String>[
    for (final String p in all)
      if (seen.add(stationPathKey(p))) p,
  ]..sort();
  if (deck.isEmpty) return deck;
  final Set<String> inDeck = <String>{
    for (final String p in deck) stationPathKey(p),
  };
  final List<String> history = <String>[
    for (final String p in played)
      if (inDeck.contains(stationPathKey(p))) p,
  ];
  // Estacion corta: al menos la mitad del mazo queda al frente.
  final int tailN = min(recent, min(history.length, deck.length ~/ 2));
  final Set<String> last = <String>{
    for (final String p in history.sublist(history.length - tailN))
      stationPathKey(p),
  };
  List<String> mix(List<String> xs, String? after) => stationSmartShuffle(
    xs,
    rng,
    after: after,
    bpmOf: bpmOf,
    keyOf: camelotOf,
    dnaOf: dnaOf,
    energyContinuity: energyContinuity,
  );
  final String? after = queue.isNotEmpty ? queue.last : current;
  final List<String> head = mix(<String>[
    for (final String p in deck)
      if (!last.contains(stationPathKey(p))) p,
  ], after);
  final List<String> tail = mix(<String>[
    for (final String p in deck)
      if (last.contains(stationPathKey(p))) p,
  ], head.isNotEmpty ? head.last : after);
  final List<String> out = <String>[...head, ...tail];
  if (out.length > 1 && history.length == out.length) {
    bool same = true;
    for (int i = 0; i < out.length && same; i++) {
      same = stationPathKey(out[i]) == stationPathKey(history[i]);
    }
    if (same) {
      final String t = out[0];
      out[0] = out[1];
      out[1] = t;
    }
  }
  return out;
}

/// #11A: la cola viva es de la estacion: la pista que suena y, si hay cola,
/// al menos una de sus pistas.
bool stationLiveBelongs(
  String? current,
  List<String> queue,
  bool Function(String path) owns,
) {
  if (current == null || !owns(current)) return false;
  return queue.isEmpty || queue.any(owns);
}

/// 3.1.70: artista de `Artista - Titulo` (sin acentos, minusculas, sin
/// "feat."). Vacio si el nombre no lo trae: no cuenta como repetido.
String stationArtistKey(String path) {
  final String t = stationTrackTitle(path);
  final int i = t.indexOf(' - ');
  if (i <= 0) return '';
  String a = stationFold(t.substring(0, i));
  for (final String cut in const <String>[
    ' feat.',
    ' feat',
    ' ft.',
    ' ft ',
    ' featuring',
    ' & ',
    ' x ',
    ' y ',
    ',',
  ]) {
    final int j = a.indexOf(cut);
    if (j > 0) a = a.substring(0, j);
  }
  return a.replaceAll(RegExp(r'\s+'), ' ').trim();
}

const Set<String> _kStationGenericArtistPrefixes = <String>{
  'dj',
  'the',
  'los',
  'las',
  'el',
  'la',
};

/// #17: true si [a] y [b] (ya normalizados con [stationArtistKey]) son el
/// mismo artista principal: igualdad exacta o prefijo de palabra completa
/// (>= 4 caracteres, excluyendo prefijos genericos dj/the/los/las/el/la).
bool stationSameArtist(String a, String b) {
  if (a.isEmpty || b.isEmpty) return false;
  if (a == b) return true;
  final String shorter = a.length <= b.length ? a : b;
  final String longer = a.length <= b.length ? b : a;
  if (shorter.length < 4 || _kStationGenericArtistPrefixes.contains(shorter)) {
    return false;
  }
  return longer.startsWith('$shorter ');
}

/// #17: pasada pura de dispersion de artistas (Artist Spreading) sobre un
/// mazo ya ordenado por BPM/energia. Mantiene un cooldown de [cooldown]
/// pistas (por defecto 3; degrada a 2 -> 1 -> 0 solo si el pool no tiene
/// artistas suficientes) moviendo lo minimo para conservar la fluidez de BPM
/// sin tocar dna_mix.dart. Conserva el 100 % de [tracks] sin duplicados.
List<String> spreadRadioArtists(
  List<String> tracks, {
  String? after,
  int cooldown = 3,
  double Function(String path)? bpmOf,
}) {
  if (tracks.length <= 1 || cooldown <= 0) return List<String>.from(tracks);
  final List<String> artists = <String>[
    for (final String p in tracks) stationArtistKey(p),
  ];
  final List<double> bpms = <double>[
    for (final String p in tracks) bpmOf == null ? 0 : bpmOf(p),
  ];
  final List<int> rem = List<int>.generate(tracks.length, (int i) => i);
  final List<String> recent = <String>[
    if (after != null && stationArtistKey(after).isNotEmpty)
      stationArtistKey(after),
  ];
  double lastBpm = bpmOf != null && after != null ? bpmOf(after) : 0;
  final List<String> out = <String>[];

  bool clashesWindow(String artist, int window) {
    if (artist.isEmpty || window <= 0 || recent.isEmpty) return false;
    final int start = recent.length > window ? recent.length - window : 0;
    for (int i = start; i < recent.length; i++) {
      if (stationSameArtist(artist, recent[i])) return true;
    }
    return false;
  }

  // #17-OPT: artistas unicos no vacios, agrupados por primera palabra. Como
  // stationSameArtist solo une claves iguales o con prefijo de palabra
  // completa, dos claves que son el mismo artista comparten primera palabra:
  // peers y groupCount se calculan una sola vez (sin recorrer rem).
  final Map<String, int> artistId = <String, int>{};
  final List<String> uniq = <String>[];
  for (final String a in artists) {
    if (a.isEmpty || artistId.containsKey(a)) continue;
    artistId[a] = uniq.length;
    uniq.add(a);
  }
  final List<int> ids = <int>[
    for (final String a in artists) a.isEmpty ? -1 : artistId[a]!,
  ];
  final Map<String, List<int>> byFirstWord = <String, List<int>>{};
  for (int id = 0; id < uniq.length; id++) {
    final String a = uniq[id];
    final int sp = a.indexOf(' ');
    final String firstWord = sp < 0 ? a : a.substring(0, sp);
    (byFirstWord[firstWord] ??= <int>[]).add(id);
  }
  final List<List<int>> peers = List<List<int>>.generate(
    uniq.length,
    (int _) => <int>[],
  );
  for (final List<int> group in byFirstWord.values) {
    for (final int x in group) {
      for (final int y in group) {
        if (stationSameArtist(uniq[x], uniq[y])) peers[x].add(y);
      }
    }
  }
  // groupCount[id] = pistas pendientes cuyo artista es el mismo que uniq[id]
  // (equivale a countSameArtist(uniq[id]) sobre rem).
  final List<int> groupCount = List<int>.filled(uniq.length, 0);
  for (final int i in rem) {
    final int id = ids[i];
    if (id < 0) continue;
    for (final int peer in peers[id]) {
      groupCount[peer]++;
    }
  }

  while (rem.isNotEmpty) {
    int chosenPos = -1;
    final int maxW = recent.length < cooldown ? recent.length : cooldown;
    // Si un artista tiene suficientes copias pendientes como para atascarse
    // al final ((c - 1) * (cooldown + 1) + 1 >= rem.length), se prioriza ya
    // siempre que respete el cooldown activo.
    for (int w = maxW; w >= 1 && chosenPos < 0; w--) {
      int bestUrgent = -1;
      int bestCount = 1;
      for (int q = 0; q < rem.length; q++) {
        final String a = artists[rem[q]];
        if (a.isEmpty || clashesWindow(a, w)) continue;
        final int c = groupCount[ids[rem[q]]];
        if (c > bestCount && (c - 1) * (cooldown + 1) + 1 >= rem.length) {
          bestCount = c;
          bestUrgent = q;
        }
      }
      if (bestUrgent >= 0) {
        chosenPos = bestUrgent;
        break;
      }
      // Primero el mas cercano al frente que respete el cooldown y BPM <= 8 %.
      if (bpmOf != null && lastBpm > 0) {
        for (int q = 0; q < rem.length; q++) {
          final int at = rem[q];
          if (!clashesWindow(artists[at], w) &&
              stationBpmNear(lastBpm, bpms[at])) {
            chosenPos = q;
            break;
          }
        }
      }
      if (chosenPos < 0) {
        for (int q = 0; q < rem.length; q++) {
          if (!clashesWindow(artists[rem[q]], w)) {
            chosenPos = q;
            break;
          }
        }
      }
    }
    if (chosenPos < 0) chosenPos = 0;
    final int at = rem.removeAt(chosenPos);
    final int chosenId = ids[at];
    if (chosenId >= 0) {
      for (final int peer in peers[chosenId]) {
        groupCount[peer]--;
      }
    }
    out.add(tracks[at]);
    if (bpms[at] > 0) lastBpm = bpms[at];
    final String a = artists[at];
    if (a.isNotEmpty) {
      recent.add(a);
      if (recent.length > cooldown) recent.removeAt(0);
    }
  }
  return out;
}

/// 3.2.1: largo de los micro-bloques de sub-genero/idioma en las estaciones.
const int kStationBlockMin = 3;
const int kStationBlockMax = 4;

/// 3.2.28: salto maximo de BPM entre dos pistas vecinas de una estacion
/// (8 % del BPM de la anterior) mientras quede alternativa.
const double kStationBpmStep = 0.08;

/// 3.2.45: true si [b] solo queda cerca de [a] a medio o doble tiempo
/// (86 frente a 168). 3.2.49: ya NO cuenta como compatible; el orden evita
/// estos pares (~2:1 o ~1:2) mientras haya otra opcion.
bool stationBpmOctaveNear(double a, double b) {
  if (a <= 0 || b <= 0) return false;
  return stationBpmNear(a, b * 2) || stationBpmNear(a, b / 2);
}

/// 3.2.45: distancia relativa de BPM tal cual (sin medio/doble tiempo).
double stationBpmGap(double a, double b) {
  if (a <= 0 || b <= 0) return double.infinity;
  return (b - a).abs() / a;
}

/// 3.2.28: pistas de la estacion cuyo BPM y ADN se calientan antes de
/// armar la cola (la cola guardada primero y una muestra pareja del resto).
const int kStationWarmWindow = 96;

/// 3.2.28: true si [b] queda a <= [kStationBpmStep] de [a]. Sin BPM de
/// alguna de las dos no hay regla (true).
bool stationBpmNear(double a, double b) {
  if (a <= 0 || b <= 0) return true;
  return (b - a).abs() <= a * kStationBpmStep + 1e-9;
}

/// 3.2.28: ventana a calentar (BPM y ADN) antes de [planStation]: pista y
/// cola guardadas primero (hasta la mitad) y luego una muestra pareja de
/// [all], sin azar y sin repetir, hasta [limit] pistas.
List<String> stationWarmWindow(
  List<String> all,
  GenreSession? saved, {
  int limit = kStationWarmWindow,
}) {
  final List<String> out = <String>[];
  if (limit <= 0) return out;
  final Set<String> seen = <String>{};
  void add(String p) {
    if (p.isNotEmpty && out.length < limit && seen.add(stationPathKey(p))) {
      out.add(p);
    }
  }

  final String? cur = saved?.currentTrackPath;
  if (cur != null) add(cur);
  for (final String p in saved?.remainingQueuePaths ?? const <String>[]) {
    if (out.length >= limit ~/ 2) break;
    add(p);
  }
  if (all.isNotEmpty) {
    final int step = all.length <= limit ? 1 : all.length ~/ limit;
    for (int i = 0; i < all.length && out.length < limit; i += step) {
      add(all[i]);
    }
  }
  return out;
}

/// 3.2.28: semilla del Smart Shuffle. Con [bpmOf] y 2 o mas BPM conocidos
/// es el orden armonico existente ([buildHarmonicShuffle]: BPM, Camelot,
/// ADN de energia y micro-bloques); lo que ese orden no devuelve (karaoke,
/// duplicados, [after]) va al final para no perder ninguna pista. Sin eso,
/// Fisher-Yates como en 3.1.70 (mismo uso de [rng]). El bool dice si la
/// semilla es armonica.
(List<String>, bool) _stationSeed(
  List<String> tracks,
  Random rng, {
  String? after,
  String? Function(String path)? blockOf,
  double Function(String path)? bpmOf,
  String? Function(String path)? keyOf,
  HarmonicDna? Function(String path)? dnaOf,
  bool energyContinuity = false,
}) {
  if (bpmOf != null) {
    int known = 0;
    for (final String p in tracks) {
      if (bpmOf(p) > 0 && ++known >= 2) break;
    }
    if (known >= 2) {
      final List<String> seed = List<String>.from(
        buildHarmonicShuffle(
          tracks,
          bpmOf,
          keyOf: keyOf,
          continueFrom: after,
          rng: rng,
          subOf: blockOf ?? trackBlockKey,
          dnaOf: energyContinuity ? _withDerivedLevel(dnaOf) : dnaOf,
        ).tracks,
      );
      final Set<String> got = <String>{
        for (final String p in seed) stationPathKey(p),
      };
      for (final String p in tracks) {
        if (got.add(stationPathKey(p))) seed.add(p);
      }
      return (seed, true);
    }
  }
  final List<String> pool = List<String>.from(tracks);
  for (int i = pool.length - 1; i > 0; i--) {
    final int j = rng.nextInt(i + 1);
    final String t = pool[i];
    pool[i] = pool[j];
    pool[j] = t;
  }
  return (pool, false);
}

/// 3.2.84 (orden de Gabriel 2026-12-24): ADN para ordenar la cola de la
/// Radio con nivel de energia SIEMPRE que se pueda calcular. Si la pista
/// tiene [energyLevel] guardado, se usa tal cual. Si no (pistas medidas
/// despues del ultimo relevel o movidas de carpeta), se deriva de las
/// metricas ya guardadas (energy, beatDensity, brightness + BPM) con la
/// misma formula y la misma escala por deciles de la biblioteca
/// ([levelFromStored]), sin escribir nada. Sin metricas queda sin nivel.
/// No toca la mezcla: solo alimenta el orden de la cola.
HarmonicDna? radioEnergyDnaOf(String path) {
  final HarmonicDna? d = harmonicDnaOf(path);
  if (d?.energyLevel != null) return d;
  final TrackDnaEntry? e = peekTrackDna(path);
  if (e == null) return d;
  final int? lv = levelFromStored(
    e,
    knownBpm(path),
    scale: EnergyScale.peek() ?? EnergyScale.load(),
  );
  if (lv == null) return d;
  return HarmonicDna(
    energy: d?.energy ?? e.energy,
    brightness: d?.brightness ?? e.brightness,
    beatDensity: d?.beatDensity ?? e.beatDensity,
    lang: d?.lang ?? e.lang,
    energyLevel: lv,
    camelot: d?.camelot,
  );
}

/// Con [dnaOf] de la Radio: nivel guardado o derivado ([radioEnergyDnaOf]).
HarmonicDna? Function(String path)? _withDerivedLevel(
  HarmonicDna? Function(String path)? dnaOf,
) {
  if (dnaOf == null) return null;
  return (String p) {
    final HarmonicDna? d = dnaOf(p);
    if (d?.energyLevel != null) return d;
    return radioEnergyDnaOf(p) ?? d;
  };
}

/// 3.1.70 Smart Shuffle: Fisher-Yates y despues dispersion de artistas, para
/// que nunca suenen dos canciones del mismo artista seguidas (salvo que ya
/// no quede otra). [after] es la pista que suena justo antes de la primera.
/// 3.2.1: micro-bloques de 3-4 pistas del mismo sub-genero/idioma
/// ([blockOf], por defecto [trackBlockKey]) antes de rotar al siguiente,
/// sin romper la regla de artistas. Con menos de dos bloques distintos el
/// orden es el de la 3.1.70.
/// 3.2.28: con [bpmOf] (2 o mas BPM conocidos) la semilla es el orden
/// armonico y cada paso prefiere una pista a <= 8 % de BPM de la anterior:
/// primero la del bloque que toca, si no hay, otra cercana (no se fuerza la
/// rotacion de bloque con un salto > 8 %), y solo sin alternativa se salta.
/// La regla de artistas manda siempre. Sin [bpmOf] el orden es el de 3.2.1.
List<String> stationSmartShuffle(
  List<String> tracks,
  Random rng, {
  String? after,
  String? Function(String path)? blockOf,
  double Function(String path)? bpmOf,
  String? Function(String path)? keyOf,
  HarmonicDna? Function(String path)? dnaOf,
  bool energyContinuity = false,
}) {
  final HarmonicDna? Function(String path)? dna =
      energyContinuity ? _withDerivedLevel(dnaOf) : dnaOf;
  final (List<String> pool, bool harmonic) = _stationSeed(
    tracks,
    rng,
    after: after,
    blockOf: blockOf,
    bpmOf: bpmOf,
    keyOf: keyOf,
    dnaOf: dnaOf,
    energyContinuity: energyContinuity,
  );
  if (pool.isEmpty) return pool;
  final double Function(String path)? bo = harmonic ? bpmOf : null;
  final List<double> bpms = <double>[
    for (final String p in pool) bo == null ? 0 : bo(p),
  ];
  double lastBpm = bo != null && after != null ? bo(after) : 0;
  final List<String> keys = <String>[
    for (final String p in pool) stationArtistKey(p),
  ];
  final Map<String, int> left = <String, int>{};
  for (final String k in keys) {
    if (k.isNotEmpty) left[k] = (left[k] ?? 0) + 1;
  }
  int maxLeft = 0;
  for (final int v in left.values) {
    if (v > maxLeft) maxLeft = v;
  }
  final String? Function(String path) bf = blockOf ?? trackBlockKey;
  final List<String> blocks = <String>[
    for (final String p in pool) bf(p) ?? '',
  ];
  final Map<String, int> blockLeft = <String, int>{};
  for (final String bk in blocks) {
    blockLeft[bk] = (blockLeft[bk] ?? 0) + 1;
  }
  final bool grouped =
      blockLeft.length >= 2 && blockLeft.keys.any((String k) => k.isNotEmpty);
  // La pista anterior abre el bloque: siguen 2 mas de su sub-genero.
  String? curBlock = grouped && after != null ? (bf(after) ?? '') : null;
  int run = curBlock == null ? 0 : 1;
  int target = curBlock == null ? 0 : kStationBlockMin;
  final List<int> idx = List<int>.generate(pool.length, (int i) => i);
  final List<String> out = <String>[];
  String last = after == null ? '' : stationArtistKey(after);
  int scan(bool Function(int at) okAt) {
    for (int q = 0; q < idx.length; q++) {
      if (okAt(idx[q])) return q;
    }
    return -1;
  }

  // 3.2.84: continuidad de energia (solo Radio, [energyContinuity]).
  final List<int?> levels = <int?>[
    for (final String p in pool)
      energyContinuity && dna != null ? dna(p)?.energyLevel : null,
  ];
  int? lastLv = energyContinuity && dna != null && after != null
      ? dna(after)?.energyLevel
      : null;
  // Sin nivel (ni guardado ni derivable) no pasa como compatible si hay
  // otra candidata con nivel cercano; solo entra si no queda otra opcion.
  bool energyOk(int at) {
    final int? lv = levels[at];
    final int? prev = lastLv;
    if (prev == null || lv == null) return false;
    return (lv - prev).abs() <= 2;
  }

  // 3.2.84: misma busqueda; con [energyContinuity] y nivel conocido de la
  // anterior, primero busca una candidata con salto de nivel <= 2 y, si no
  // hay ninguna que cumpla esa regla, usa la de siempre. Artista, bloque y
  // BPM mandan igual: la energia solo desempata dentro de cada regla.
  int scanE(bool Function(int at) okAt) {
    if (energyContinuity && lastLv != null) {
      final int e = scan((int at) => okAt(at) && energyOk(at));
      if (e >= 0) return e;
    }
    return scan(okAt);
  }

  // 2026-12-24 (orden de Gabriel 10:35): en la Radio la ENERGIA manda.
  // Salto de nivel <= 2 respecto a la anterior va antes que el bloque de
  // sub-genero y que el 8 % de BPM; no repetir artista sigue obligatorio.
  // Orden: artista+energia+BPM<=8%+bloque -> artista+energia+BPM<=8% ->
  // artista+energia+BPM mas cercano (sin pares 2:1, como 3.2.49; antes una
  // sin BPM) -> artista+nivel mas cercano y luego BPM mas cercano (las de
  // nivel desconocido despues de las de nivel conocido) -> respaldo de
  // siempre. Solo con [energyContinuity]; el resto de llamadas no cambia.
  double gapOf(int at) {
    final double b = bpms[at];
    if (lastBpm <= 0 || b <= 0) return 1e9;
    final double g1 = stationBpmGap(lastBpm, b);
    if (!stationBpmOctaveNear(lastBpm, b)) return g1;
    final double g2 = stationBpmGap(lastBpm, b * 2);
    final double g3 = stationBpmGap(lastBpm, b / 2);
    return g2 < g3 ? g2 : g3;
  }

  int bestBy(bool Function(int at) okAt, double Function(int at) score) {
    int best = -1;
    double bestScore = double.infinity;
    for (int q = 0; q < idx.length; q++) {
      final int at = idx[q];
      if (!okAt(at)) continue;
      final double sc = score(at);
      if (sc < bestScore - 1e-9) {
        bestScore = sc;
        best = q;
      }
    }
    return best;
  }

  while (idx.isNotEmpty) {
    final int r = idx.length;
    // Un artista con mas de la mitad de lo que queda tiene que ir ya.
    String? force;
    if (maxLeft * 2 > r) {
      maxLeft = 0;
      for (final MapEntry<String, int> e in left.entries) {
        if (e.value > maxLeft) maxLeft = e.value;
        if (force == null && e.key != last && e.value * 2 > r) force = e.key;
      }
    }
    final String? forced = force;
    bool artistOk(String k) =>
        forced != null ? k == forced : (k.isEmpty || k != last);
    bool near(int at) => stationBpmNear(lastBpm, bpms[at]);
    int pick = -1;
    if (energyContinuity) {
      final int? prevLv = lastLv;
      bool eOk(int at) {
        final int? lv = levels[at];
        return prevLv != null && lv != null && (lv - prevLv).abs() <= 2;
      }

      if (prevLv == null) {
        // Anterior sin nivel: no se puede medir energia; BPM <= 8 % y, si
        // no hay, la mas cercana (3.2.49).
        if (grouped && forced == null) {
          final bool stay0 = curBlock != null && run < target;
          pick = scan(
            (int at) =>
                artistOk(keys[at]) &&
                (stay0 ? blocks[at] == curBlock : blocks[at] != curBlock) &&
                near(at),
          );
        }
        if (pick < 0) pick = scan((int at) => artistOk(keys[at]) && near(at));
        if (pick < 0 && lastBpm > 0) {
          bool knownB(int at) => artistOk(keys[at]) && bpms[at] > 0;
          pick = bestBy(
            (int at) => knownB(at) && !stationBpmOctaveNear(lastBpm, bpms[at]),
            (int at) => stationBpmGap(lastBpm, bpms[at]),
          );
          if (pick < 0) {
            pick = scan((int at) => artistOk(keys[at]) && bpms[at] <= 0);
          }
          if (pick < 0) {
            pick = bestBy(knownB, (int at) => stationBpmGap(lastBpm, bpms[at]));
          }
        }
      } else {
        if (grouped && forced == null) {
          final bool stay = curBlock != null && run < target;
          pick = scan(
            (int at) =>
                artistOk(keys[at]) &&
                eOk(at) &&
                near(at) &&
                (stay ? blocks[at] == curBlock : blocks[at] != curBlock),
          );
        }
        if (pick < 0) {
          pick = scan((int at) => artistOk(keys[at]) && eOk(at) && near(at));
        }
        if (pick < 0 && lastBpm > 0) {
          bool eKnown(int at) =>
              artistOk(keys[at]) && eOk(at) && bpms[at] > 0;
          pick = bestBy(
            (int at) => eKnown(at) && !stationBpmOctaveNear(lastBpm, bpms[at]),
            (int at) => stationBpmGap(lastBpm, bpms[at]),
          );
          if (pick < 0) {
            pick = scan(
              (int at) => artistOk(keys[at]) && eOk(at) && bpms[at] <= 0,
            );
          }
          if (pick < 0) {
            pick = bestBy(eKnown, (int at) => stationBpmGap(lastBpm, bpms[at]));
          }
        }
        if (pick < 0) {
          // Ninguna a <= 2 niveles: la de nivel conocido mas cercano en
          // energia y, a igual distancia, BPM mas cercano.
          pick = bestBy(
            (int at) => artistOk(keys[at]) && levels[at] != null,
            (int at) => (levels[at]! - prevLv).abs() * 1000.0 + gapOf(at),
          );
        }
      }
    }
    if (pick < 0 && grouped && forced == null) {

      // Bloque abierto (< meta): sigue el mismo sub-genero; bloque cumplido:
      // rota a otro. Siempre sin repetir artista.
      final bool stay = curBlock != null && run < target;
      bool blockOk(int at) {
        final bool same = blocks[at] == curBlock;
        return stay ? same : !same;
      }

      // 3.2.28: sin BPM [near] siempre es true (orden de 3.2.1).
      pick = scanE((int at) => artistOk(keys[at]) && blockOk(at) && near(at));
      if (pick < 0 && harmonic) {
        // 3.2.28: el bloque que toca saltaria > 8 %: otra cercana.
        pick = scanE((int at) => artistOk(keys[at]) && near(at));
      }
      if (pick < 0 && harmonic) {
        pick = scanE((int at) => artistOk(keys[at]) && blockOk(at));
      }
    }
    if (pick < 0 && harmonic) {
      pick = scanE((int at) => artistOk(keys[at]) && near(at));
    }
    if (pick < 0) pick = scanE((int at) => artistOk(keys[at]));
    if (pick < 0) pick = 0;
    final int at = idx.removeAt(pick);
    if (levels[at] != null) lastLv = levels[at];
    out.add(pool[at]);
    if (bpms[at] > 0) lastBpm = bpms[at];
    final String k = keys[at];
    if (k.isNotEmpty) {
      final int n = left[k]! - 1;
      if (n <= 0) {
        left.remove(k);
      } else {
        left[k] = n;
      }
    }
    last = k;
    if (grouped) {
      final String bk = blocks[at];
      if (bk == curBlock) {
        run++;
      } else {
        curBlock = bk;
        run = 1;
        target = _stationBlockTarget(blockLeft[bk]!, rng);
      }
      blockLeft[bk] = blockLeft[bk]! - 1;
    }
  }
  if (energyContinuity) {
    return spreadRadioArtists(out, after: after, bpmOf: bo);
  }
  return out;
}

/// 3.2.84 (orden de Gabriel 2026-12-24): orden de las nuevas de Internet
/// antes de intercalarlas en la cola de la Radio. La cantidad y las
/// posiciones NO cambian: [interleave] las mete igual que antes
/// (posiciones locked + every - 1, luego + every cada vez). Aqui solo se
/// decide QUE nueva va en cada hueco: cada hueco queda entre la pista de
/// antes y la de despues, y se le asigna la nueva pendiente que menos
/// salta con esas dos (BPM relativo <= 8 % y energia <= 2 niveles cuentan
/// como encaje; si ninguna encaja, la de menor salto). [locked] = prefijo
/// fijo estimado (0 sin cruce; durante un cruce o con la siguiente ya
/// armada puede ser 1 o mas: la asignacion es aproximada). Con 0 o 1 nueva
/// devuelve la lista igual. No toca la mezcla ni la cola directamente.
List<String> discoveryOrderForSlots(
  List<String> queue,
  List<String> fresh, {
  int every = 2,
  int locked = 0,
  double Function(String path)? bpmOf,
  int? Function(String path)? levelOf,
}) {
  if (fresh.length < 2) return List<String>.of(fresh);
  final int step = every < 1 ? 1 : every;
  // Simula la insercion para conocer los vecinos de cada hueco.
  final List<String?> sim = <String?>[...queue];
  final List<int> slots = <int>[];
  int pos = locked + step - 1;
  for (int k = 0; k < fresh.length; k++) {
    if (pos > sim.length) pos = sim.length;
    sim.insert(pos, null);
    slots.add(pos);
    pos += step;
  }
  double bpm(String p) => bpmOf == null ? 0 : bpmOf(p);
  int? lv(String p) => levelOf == null ? null : levelOf(p);
  // 2026-12-24 (Gabriel 10:35): energia primero, luego BPM. Costo =
  // salto de energia * 1000 + salto relativo de BPM. Nivel desconocido en
  // alguna de las dos cuenta como salto de 3 (peor que <= 2, mejor que un
  // salto grande conocido).
  double pairCost(String a, String b) {
    final int? la = lv(a);
    final int? lb = lv(b);
    final double e = (la == null || lb == null)
        ? 3.0
        : (lb - la).abs().toDouble();
    double g = 0.5;
    final double ba = bpm(a);
    final double bb = bpm(b);
    if (ba > 0 && bb > 0) g = (bb - ba).abs() / ba;
    return e * 1000.0 + g;
  }

  String? before(int slot) {
    for (int i = slot - 1; i >= 0; i--) {
      if (sim[i] != null) return sim[i];
    }
    return null;
  }

  String? afterOf(int slot) {
    for (int i = slot + 1; i < sim.length; i++) {
      if (sim[i] != null) return sim[i];
    }
    return null;
  }

  final List<String> left = List<String>.of(fresh);
  final List<String> out = <String>[];
  for (final int slot in slots) {
    final String? b = before(slot);
    final String? a = afterOf(slot);
    int best = 0;
    double bestCost = double.infinity;
    for (int i = 0; i < left.length; i++) {
      final String f = left[i];
      final double c =
          (b == null ? 0 : pairCost(b, f)) + (a == null ? 0 : pairCost(f, a));
      if (c < bestCost - 1e-9) {
        bestCost = c;
        best = i;
      }
    }
    final String chosen = left.removeAt(best);
    sim[slot] = chosen;
    out.add(chosen);
  }
  return out;
}

/// 3.2.45: pistas cuyo BPM guardado (nombre y `.gatomix.json`, sin abrir
/// el MP3) se lee antes de armar la cola de una estacion.
const int kStationStoreWarm = 1500;

/// 3.2.45: candidatas por tema en el relleno de la Radio (se eligen las
/// [count] de BPM mas parejo desde la ultima de la cola).
const int kStationRefillPool = 4;

/// 3.2.45: orden del relleno de la Radio: [stationSmartShuffle] desde
/// [after] (la ultima de la cola) sobre las candidatas, y se quedan las
/// primeras [count]: la cola sigue sin saltos bruscos de BPM.
List<String> stationRefillOrder(
  List<String> candidates,
  Random rng, {
  String? after,
  required int count,
  double Function(String path)? bpmOf,
  String? Function(String path)? keyOf,
  HarmonicDna? Function(String path)? dnaOf,
  bool energyContinuity = false,
}) {
  if (count <= 0 || candidates.isEmpty) return <String>[];
  final List<String> out = stationSmartShuffle(
    candidates,
    rng,
    after: after,
    bpmOf: bpmOf,
    keyOf: keyOf,
    dnaOf: dnaOf,
    energyContinuity: energyContinuity,
  );
  return out.length <= count ? out : out.sublist(0, count);
}

/// 3.2.1: largo del micro-bloque que abre un sub-genero con [rem] pistas:
/// 3 o 4 al azar, prefiriendo el que no deja un resto de 1, 2 o 5 (que no
/// se puede partir en bloques de 3-4). Con 4 o menos van todas juntas.
int _stationBlockTarget(int rem, Random rng) {
  if (rem <= kStationBlockMax) return rem;
  bool bad(int l) => l == 1 || l == 2 || l == 5;
  int t = kStationBlockMin + rng.nextInt(2);
  if (bad(rem - t)) {
    final int alt = t == kStationBlockMin ? kStationBlockMax : kStationBlockMin;
    if (!bad(rem - alt)) t = alt;
  }
  return t;
}

/// Cambio de pista en Live DJ: la anterior pasa a sonadas y la sesion
/// guarda la nueva, segundo 0 y la cola restante.
GenreSession stationTrackChanged(
  GenreSession s, {
  required String? previous,
  required String? next,
  required List<String> queue,
}) {
  final List<String> played = List<String>.from(s.playedPaths);
  if (previous != null &&
      !played.any(
        (String p) => stationPathKey(p) == stationPathKey(previous),
      )) {
    played.add(previous);
  }
  return s.copyWith(
    currentTrackPath: next,
    clearCurrent: next == null,
    positionMs: 0,
    remainingQueuePaths: queue,
    playedPaths: played,
  );
}

String stationClock(int ms) {
  final int t = ms < 0 ? 0 : ms ~/ 1000;
  final String s = (t % 60).toString().padLeft(2, '0');
  return '${t ~/ 60}:$s';
}

String stationTrackTitle(String path) {
  final String n = path.replaceAll('\\', '/').split('/').last;
  final int dot = n.lastIndexOf('.');
  return dot > 0 ? n.substring(0, dot) : n;
}

// ---- 3.1.67 Clasificador por cancion para carpetas mezcladas ("shampoo") ----

/// Nombre del indice rapido por cancion (`path + mtime`).
/// 3.2.35: `gatomix_track_genre_index.json` (constante en brand_paths.dart);
/// el heredado `difogo_track_genre_index.json` se copia si el nuevo no existe.

/// 3.1.70: version del clasificador guardada en cada entrada del indice.
/// 3.2.1: 3 (normalizacion de dieresis: niveles 2-4 se recalculan una vez).
const int kTrackGenreIndexVersion = 3;

String _normWords(String s) => stationFold(
  s,
).replaceAll(RegExp(r'[^a-z0-9]+'), ' ').trim().replaceAll(RegExp(r' +'), ' ');

const Set<String> _genericExact = <String>{
  '',
  'music',
  'musica',
  'mi musica',
  'my music',
  'mis canciones',
  'canciones',
  'songs',
  'mix',
  'mixes',
  'mezcla',
  'mezclas',
  'otros',
  'other',
  'others',
  'temas',
  'audio',
  'audios',
  'mp3',
  'todo',
  'general',
  'escritorio',
  'desktop',
};

const List<String> _genericParts = <String>[
  'shampoo',
  'descarga',
  'download',
  'nueva carpeta',
  'new folder',
  'varios',
  'various',
  'misc',
  'sin clasificar',
  'unsorted',
  'whatsapp',
  'telegram',
];

/// 3.1.67: carpeta generica (Descargas, Music, Mi Musica, Mix, Varios,
/// Nueva carpeta, raiz...): su nombre no dice el genero y cada cancion se
/// clasifica sola.
bool isGenericMusicFolder(String name) {
  final String f = _normWords(name);
  if (_genericExact.contains(f)) return true;
  final String padded = ' $f ';
  return _genericParts.any((String p) => padded.contains(p));
}

/// Estacion y sub-genero de una cancion, con el nivel de la cascada que
/// decidio (0 = registro propio/carpeta canonica, 1 = tags en cache,
/// 2 = lexico del nombre, 3 = carpeta contenedora, 4 = fallback).
class TrackGenre {
  const TrackGenre(this.stationId, this.subGenreId, this.level);

  /// null = sin estacion (va al bucket "Todas" de la estacion activa).
  final String? stationId;
  final String? subGenreId;
  final int level;

  bool get known => stationId != null && subGenreId != null;

  @override
  String toString() => '$stationId/$subGenreId@$level';
}

/// Tags que ya estan en cache (nunca se decodifica para clasificar).
/// 3.2.4: [lang] (`es`/`en` de Whisper) desempata Rock/Baladas "Todas".
class TrackTagHint {
  const TrackTagHint({this.genre, this.year, this.lang});
  final String? genre;
  final int? year;
  final String? lang;

  bool get isEmpty =>
      (genre == null || genre!.trim().isEmpty) &&
      (year == null || year! <= 0) &&
      lang != 'es' &&
      lang != 'en';
}

/// 3.2.4: [TrackTagHint] desde la cache en memoria `dna[path]` (genero y
/// anio ID3 del backfill, idioma de Whisper). Nunca lee el disco.
TrackTagHint? trackTagHintOf(String path) {
  final TrackDnaEntry? d = peekTrackDna(path);
  if (d == null) return null;
  final TrackTagHint h = TrackTagHint(
    genre: d.genre,
    year: d.year,
    lang: d.lang,
  );
  return h.isEmpty ? null : h;
}

class _ArtistRule {
  const _ArtistRule(this.station, this.sub, this.names);
  final String station;
  final String sub;
  final List<String> names;
}

/// Lexico embebido de artistas por sub-genero canonico (nombres en
/// minusculas, sin tildes; se normalizan al cargar).
const List<_ArtistRule> _artistRules = <_ArtistRule>[
  _ArtistRule('tropical', 'Salsa', <String>[
    'marc anthony',
    'hector lavoe',
    'willie colon',
    'celia cruz',
    'oscar de leon',
    'gilberto santa rosa',
    'victor manuelle',
    'grupo niche',
    'joe arroyo',
    'ruben blades',
    'eddie santiago',
    'frankie ruiz',
    'jerry rivera',
    'tito nieves',
    'el gran combo',
    'el gran combo de puerto rico',
    'la india',
    'tito rojas',
    'guayacan orquesta',
    'fruko y sus tesos',
    'rey ruiz',
    'luis enrique',
    'maelo ruiz',
    'tony vega',
    'ismael rivera',
    'ray barretto',
    'sonora poncena',
    'cheo feliciano',
    'johnny pacheco',
    'lalo rodriguez',
    'charlie aponte',
    'la sonora carruseles',
    'orquesta de la luz',
    'n samble',
    'sonora carruseles',
  ]),
  _ArtistRule('tropical', 'Cumbia', <String>[
    'los angeles azules',
    'la sonora dinamita',
    'sonora dinamita',
    'rodolfo aicardi',
    'los mirlos',
    'aniceto molina',
    'celso pina',
    'grupo canaveral',
    'los wawanco',
    'lisandro meza',
    'pastor lopez',
    'los hispanos',
    'los graduados',
    'la sonora santanera',
    'sonora santanera',
    'grupo 5',
    'agua marina',
    'armonia 10',
    'corazon serrano',
    'los palmeras',
    'damas gratis',
    'la nueva luna',
    'los askis',
    'alberto pedraza',
    'los karkiks',
    'margarita la diosa de la cumbia',
  ]),
  _ArtistRule('tropical', 'Merengue', <String>[
    'juan luis guerra',
    'wilfrido vargas',
    'los hermanos rosario',
    'elvis crespo',
    'olga tanon',
    'eddy herrera',
    'sergio vargas',
    'fernando villalona',
    'johnny ventura',
    'tono rosario',
    'milly quezada',
    'oro solido',
    'kinito mendez',
    'jossie esteban',
    'la patrulla 15',
    'rikarena',
    'proyecto uno',
    'grupo mania',
    'los vecinos',
    'bonny cepeda',
    'cuco valoy',
    'las chicas del can',
    'banda gorda',
  ]),
  _ArtistRule('tropical', 'Bachatas', <String>[
    'romeo santos',
    'aventura',
    'prince royce',
    'frank reyes',
    'anthony santos',
    'antony santos',
    'raulin rodriguez',
    'monchy alexandra',
    'monchy y alexandra',
    'zacarias ferreira',
    'hector acosta',
    'luis vargas',
    'joe veras',
    'xtreme',
    'grupo extra',
    'elvis martinez',
    'yoskar sarante',
    'toby love',
    'kiko rodriguez',
    'daniel santacruz',
    'luis miguel del amargue',
  ]),
  _ArtistRule('cuchilleras', 'Vallenatos', <String>[
    'carlos vives',
    'diomedes diaz',
    'binomio de oro',
    'binomio de oro de america',
    'jorge celedon',
    'silvestre dangond',
    'los diablitos',
    'peter manjarres',
    'ivan villazon',
    'los inquietos',
    'los inquietos del vallenato',
    'los gigantes del vallenato',
    'rafael orozco',
    'poncho zuleta',
    'los hermanos zuleta',
    'martin elias',
    'kaleth morales',
    'felipe pelaez',
    'los betos',
    'nelson velasquez',
    'otto serge',
    'miguel morales',
    'jean carlos centeno',
    'los chiches del vallenato',
  ]),
  _ArtistRule('rock', 'Rock Clásico Español', <String>[
    'soda stereo',
    'gustavo cerati',
    'heroes del silencio',
    'enanitos verdes',
    'hombres g',
    'caifanes',
    'mana',
    'los prisioneros',
    'aterciopelados',
    'los fabulosos cadillacs',
    'charly garcia',
    'fito paez',
    'la ley',
    'los bunkers',
    'babasonicos',
    'los rodriguez',
    'el tri',
    'molotov',
    'cafe tacvba',
    'cafe tacuba',
    'miguel mateos',
    'virus',
    'radio futura',
    'duncan dhu',
    'los suaves',
    'extremoduro',
    'fito y fitipaldis',
    'los secretos',
    'la union',
    'enrique bunbury',
    'bunbury',
    'jaguares',
    'los toreros muertos',
    'el ultimo de la fila',
    'los abuelos de la nada',
    'patricio rey y sus redonditos de ricota',
    'los redondos',
    'los enanitos verdes',
    'vilma palma e vampiros',
    'los auténticos decadentes',
    'los autenticos decadentes',
    'la oreja de van gogh',
    'mago de oz',
  ]),
  _ArtistRule('rock', 'Rock Clásico en Inglés', <String>[
    'the beatles',
    'the rolling stones',
    'rolling stones',
    'led zeppelin',
    'pink floyd',
    'queen',
    'ac dc',
    'acdc',
    'the who',
    'the doors',
    'eagles',
    'the eagles',
    'creedence clearwater revival',
    'creedence',
    'ccr',
    'lynyrd skynyrd',
    'aerosmith',
    'kiss',
    'deep purple',
    'bon jovi',
    'guns n roses',
    'scorpions',
    'def leppard',
    'dire straits',
    'journey',
    'boston',
    'foreigner',
    'toto',
    'van halen',
    'eric clapton',
    'jimi hendrix',
    'the police',
    'u2',
    'bruce springsteen',
    'the clash',
    'rush',
    'supertramp',
    'styx',
    'kansas',
    'fleetwood mac',
    'the kinks',
    'the animals',
    'santana',
    'red hot chili peppers',
    'oasis',
    'the cranberries',
    'r e m',
    'rem',
    'the cure',
  ]),
  _ArtistRule('rock', 'Heavy Metal', <String>[
    'metallica',
    'iron maiden',
    'black sabbath',
    'judas priest',
    'megadeth',
    'slayer',
    'ozzy osbourne',
    'dio',
    'motorhead',
    'pantera',
    'anthrax',
    'manowar',
    'helloween',
    'sepultura',
    'rata blanca',
    'warcry',
    'baron rojo',
    'slipknot',
    'system of a down',
    'korn',
    'avenged sevenfold',
    'testament',
    'accept',
    'saxon',
    'rammstein',
    'stratovarius',
    'blind guardian',
    'dream theater',
    'tierra santa',
    'angeles del infierno',
    'obus',
  ]),
  _ArtistRule('rock', 'Grunge', <String>[
    'nirvana',
    'pearl jam',
    'soundgarden',
    'alice in chains',
    'stone temple pilots',
    'foo fighters',
    'silverchair',
    'bush',
    'temple of the dog',
    'mudhoney',
    'screaming trees',
    'audioslave',
    'candlebox',
    'mad season',
    'hole',
    'creed',
  ]),
  _ArtistRule('ochenteras', 'Disco', <String>[
    'bee gees',
    'donna summer',
    'gloria gaynor',
    'kc and the sunshine band',
    'kc the sunshine band',
    'village people',
    'boney m',
    'abba',
    'chic',
    'earth wind fire',
    'kool the gang',
    'kool and the gang',
    'sister sledge',
    'barry white',
    'the trammps',
    'sylvester',
    'irene cara',
    'lipps inc',
    'baccara',
    'gibson brothers',
    'la bionda',
    'patrick hernandez',
    'indeep',
    'the jacksons',
    'evelyn champagne king',
    'odyssey',
    'cerrone',
  ]),
  _ArtistRule('ochenteras', 'Pop', <String>[
    'michael jackson',
    'madonna',
    'cyndi lauper',
    'a ha',
    'duran duran',
    'wham',
    'george michael',
    'culture club',
    'tears for fears',
    'depeche mode',
    'pet shop boys',
    'phil collins',
    'whitney houston',
    'prince',
    'rick astley',
    'men at work',
    'the bangles',
    'roxette',
    'eurythmics',
    'spandau ballet',
    'simple minds',
    'a flock of seagulls',
    'mecano',
    'timbiriche',
    'flans',
    'menudo',
    'miguel bose',
    'yuri',
    'pandora',
    'laura branigan',
    'kim wilde',
    'belinda carlisle',
    'olivia newton john',
    'hall oates',
    'daryl hall john oates',
    'the human league',
    'soft cell',
    'alphaville',
    'talk talk',
    'level 42',
    'paul young',
    'kajagoogoo',
    'thompson twins',
    'nena',
    'falco',
    'gloria estefan',
    'miami sound machine',
    'stevie wonder',
    'kenny loggins',
    'tina turner',
    'janet jackson',
    'samantha fox',
    'tiffany',
    'debbie gibson',
    'new kids on the block',
    'the b 52s',
    'b 52s',
    'blondie',
  ]),
  _ArtistRule('ochenteras', 'Eurodance', <String>[
    'dj bobo',
    'haddaway',
    '2 unlimited',
    'snap',
    'corona',
    'ace of base',
    'culture beat',
    'la bouche',
    'real mccoy',
    'technotronic',
    'dr alban',
    'captain hollywood project',
    'cappella',
    'whigfield',
    'eiffel 65',
    'vengaboys',
    'alexia',
    'gala',
    'n trance',
    '2 brothers on the 4th floor',
    'fun factory',
    'masterboy',
    'black box',
    'modern talking',
    'sandra',
    'c c catch',
    'bad boys blue',
    'london boys',
    'savage',
    'ken laszlo',
    'valerie dore',
    'den harrow',
    'sabrina',
    'londonbeat',
    'army of lovers',
    'e type',
    'scatman john',
    'mr president',
    'outhere brothers',
    'aqua',
  ]),
  _ArtistRule('ochenteras', 'Punk', <String>[
    'ramones',
    'the ramones',
    'sex pistols',
    'misfits',
    'dead kennedys',
    'bad religion',
    'the damned',
    'buzzcocks',
    'the stooges',
    'black flag',
    'the exploited',
  ]),
  _ArtistRule('ochenteras', 'HipHop', <String>[
    'run dmc',
    'beastie boys',
    'grandmaster flash',
    'public enemy',
    'll cool j',
    'salt n pepa',
    'sugarhill gang',
    'eric b rakim',
    'kurtis blow',
    'mc hammer',
    'vanilla ice',
    'afrika bambaataa',
    'tone loc',
    'young mc',
  ]),
  _ArtistRule('ochenteras', 'Rock', <String>[
    'billy idol',
    'survivor',
    'europe',
    'twisted sister',
    'motley crue',
    'poison',
    'whitesnake',
    'ratt',
    'cinderella',
    'warrant',
    'skid row',
    'night ranger',
    'loverboy',
    'rick springfield',
    'pat benatar',
    'joan jett',
    'joan jett the blackhearts',
    'bryan adams',
    'john cougar mellencamp',
    'john mellencamp',
    'the outfield',
    'inxs',
    'tom petty',
  ]),
  _ArtistRule('baladas', 'En Español', <String>[
    'camilo sesto',
    'jose jose',
    'julio iglesias',
    'raphael',
    'roberto carlos',
    'jose luis perales',
    'rocio durcal',
    'juan gabriel',
    'nino bravo',
    'sandro',
    'leonardo favio',
    'ricardo montaner',
    'franco de vita',
    'ricardo arjona',
    'cristian castro',
    'luis miguel',
    'marco antonio solis',
    'los bukis',
    'alejandro sanz',
    'laura pausini',
    'eros ramazzotti',
    'chayanne',
    'ana gabriel',
    'pimpinela',
    'emmanuel',
    'braulio',
    'dyango',
    'jeanette',
    'los iracundos',
    'los terricolas',
    'los pasteles verdes',
    'myriam hernandez',
    'ednita nazario',
    'alejandro fernandez',
    'jose feliciano',
    'mijares',
    'manuel mijares',
    'pedro fernandez',
    'enrique iglesias',
    'rocio jurado',
    'isabel pantoja',
    'jose luis rodriguez',
    'el puma',
    'yolandita monge',
    'lucia mendez',
    'daniela romo',
    'paloma san basilio',
    'amanda miguel',
    'diego verdaguer',
    'leo dan',
    'palito ortega',
    'jose alfredo jimenez',
    'alberto plaza',
    'ricardo ceratto',
    'gianmarco',
    'tommy torres',
    'reik',
    'sin bandera',
    'jesse joy',
    'jesse y joy',
    'yuridia',
    'rio roma',
    'pablo alboran',
    'joan sebastian',
  ]),
  _ArtistRule('baladas', 'En Inglés', <String>[
    'celine dion',
    'mariah carey',
    'air supply',
    'chicago',
    'richard marx',
    'elton john',
    'michael bolton',
    'rod stewart',
    'toni braxton',
    'boyz ii men',
    'backstreet boys',
    'westlife',
    'adele',
    'lewis capaldi',
    'sam smith',
    'james blunt',
    'bonnie tyler',
    'the carpenters',
    'carpenters',
    'barry manilow',
    'extreme',
    'mr big',
    'cutting crew',
    'berlin',
    'peter cetera',
    'savage garden',
    'lionel richie',
    'kenny rogers',
    'bette midler',
    'roberta flack',
    'christopher cross',
    'eric carmen',
    'nazareth',
    'bread',
    'chris de burgh',
    'shania twain',
    'leann rimes',
    'vanessa williams',
    'all 4 one',
    'brian mcknight',
    'kenny g',
    'john legend',
  ]),
  _ArtistRule('momento', 'Reggaetón', <String>[
    'karol g',
    'bad bunny',
    'daddy yankee',
    'j balvin',
    'ozuna',
    'anuel aa',
    'anuel',
    'maluma',
    'nicky jam',
    'farruko',
    'myke towers',
    'rauw alejandro',
    'feid',
    'sech',
    'wisin',
    'yandel',
    'wisin y yandel',
    'wisin yandel',
    'don omar',
    'arcangel',
    'jhay cortez',
    'jhayco',
    'manuel turizo',
    'young miko',
    'tainy',
    'de la ghetto',
    'zion lennox',
    'zion y lennox',
    'plan b',
    'tito el bambino',
    'ivy queen',
    'lunay',
    'mora',
    'blessd',
    'ryan castro',
    'eladio carrion',
    'natti natasha',
    'becky g',
    'justin quiles',
    'lenny tavarez',
    'jowell randy',
    'jowell y randy',
    'chencho corleone',
    'kevvo',
    'dalex',
    'reykon',
    'piso 21',
    'tego calderon',
    'hector el father',
    'bryant myers',
    'cosculluela',
    'yng lvcas',
    'kenia os',
  ]),
  _ArtistRule('momento', 'Pop', <String>[
    'shakira',
    'camilo',
    'sebastian yatra',
    'morat',
    'aitana',
    'taylor swift',
    'dua lipa',
    'the weeknd',
    'harry styles',
    'olivia rodrigo',
    'billie eilish',
    'ed sheeran',
    'bruno mars',
    'ariana grande',
    'justin bieber',
    'miley cyrus',
    'sabrina carpenter',
    'rosalia',
    'carlos rivera',
    'mau y ricky',
    'mau ricky',
    'lali',
    'danna paola',
    'danna',
    'tini',
    'coldplay',
    'imagine dragons',
    'maroon 5',
    'katy perry',
    'lady gaga',
    'selena gomez',
    'shawn mendes',
    'doja cat',
    'benson boone',
    'chappell roan',
    'emilia',
    'maria becerra',
    'nathy peluso',
    'anitta',
    'tate mcrae',
    'gracie abrams',
    'teddy swims',
    'lord huron',
    'one direction',
    'jonas brothers',
    'charlie puth',
    'sia',
  ]),
  _ArtistRule('momento', 'HipHop', <String>[
    'drake',
    'kendrick lamar',
    'eminem',
    'travis scott',
    'kanye west',
    'j cole',
    '50 cent',
    'snoop dogg',
    'post malone',
    'cardi b',
    'nicki minaj',
    'lil nas x',
    'duki',
    'trueno',
    'residente',
    'calle 13',
    'canserbero',
    'c tangana',
    'bizarrap',
    'bzrp',
    'lil wayne',
    'jay z',
    'future',
    'lil baby',
    'tyler the creator',
    'a ap rocky',
    'asap rocky',
    'peso pluma',
    'natanael cano',
    'junior h',
    'fuerza regida',
  ]),
  _ArtistRule('momento', 'Electrónica', <String>[
    'david guetta',
    'calvin harris',
    'avicii',
    'tiesto',
    'martin garrix',
    'marshmello',
    'kygo',
    'alok',
    'the chainsmokers',
    'zedd',
    'skrillex',
    'daft punk',
    'swedish house mafia',
    'armin van buuren',
    'alan walker',
    'fred again',
    'peggy gou',
    'diplo',
    'major lazer',
    'deadmau5',
    'meduza',
    'fisher',
    'john summit',
    'dom dolla',
    'robin schulz',
    'felix jaehn',
    'lost frequencies',
    'clean bandit',
    'disclosure',
    'kungs',
  ]),
  _ArtistRule('momento', 'R&B', <String>[
    'sza',
    'beyonce',
    'rihanna',
    'usher',
    'chris brown',
    'alicia keys',
    'frank ocean',
    'h e r',
    'daniel caesar',
    'giveon',
    'summer walker',
    'bryson tiller',
    'jhene aiko',
    'khalid',
    'brent faiyaz',
    'ne yo',
    'victoria monet',
    'tems',
    'ella mai',
  ]),
  _ArtistRule('fiesta', 'Electro Fiesta & Guaracha', <String>[
    'dj peligro',
    'alex sensation',
    'el alfa',
    'dj kass',
  ]),
  _ArtistRule('nacional', 'Tecnocumbia', <String>[
    'sharon la hechicera',
    'delfin quishpe',
    'hipatia balseca',
    'widinson',
    'jaime enrique aymara',
    'yolanda la gringa',
    'gerardo moran',
    'jessica jaramillo',
    'tierra canela',
    'pepito el ninito',
  ]),
  _ArtistRule('nacional', 'Cumbia & Chicha Nacional', <String>[
    'angel guaraca',
    'maria de los angeles',
    'patricia gonzalez',
    'los hermanos nunez',
    'hermanos nunez',
    'grupo coctel',
    'aladino',
    'segundo rosero',
    'jaime guevara',
    'la toquilla',
  ]),
  _ArtistRule('nacional', 'Paseíto & Sanjuanito', <String>[
    'banda la chola',
    'los conquistadores',
    'nanda manachi',
    'juanita burbano',
    'bayron caicedo',
    'byron caicedo',
    'los chasquis',
  ]),
  _ArtistRule('nacional', 'Todas', <String>[
    'julio jaramillo',
    'olimpo cardenas',
    'carlos rubira infante',
    'azucar ecuador',
    'grupo azucar',
    'juan fernando velasco',
    'la bandida',
    'mirella cesa',
  ]),
];

/// Palabras clave del nombre de la pista (despues del lexico de artistas).
const List<List<String>> _keywordRules = <List<String>>[
  <String>['nacional', 'Tecnocumbia', 'tecnocumbia'],
  <String>['nacional', 'Cumbia & Chicha Nacional', 'chicha'],
  <String>['nacional', 'Paseíto & Sanjuanito', 'sanjuanito'],
  <String>['nacional', 'Paseíto & Sanjuanito', 'paseito'],
  <String>['nacional', 'Paseíto & Sanjuanito', 'pasacalle'],
  <String>['nacional', 'Todas', 'ecuador'],
  <String>['nacional', 'Todas', 'pasillo'],
  <String>['tropical', 'Salsa', 'salsa'],
  <String>['tropical', 'Cumbia', 'cumbia'],
  <String>['tropical', 'Merengue', 'merengue'],
  <String>['tropical', 'Bachatas', 'bachata'],
  <String>['cuchilleras', 'Vallenatos', 'vallenato'],
  <String>['cuchilleras', 'Boleros', 'bolero'],
  <String>['cuchilleras', 'Valses', 'vals'],
  <String>['cuchilleras', 'Valses', 'valses'],
  <String>['cuchilleras', 'Rancheras', 'ranchera'],
  <String>['cuchilleras', 'Rancheras', 'rancheras'],
  <String>['momento', 'Reggaetón', 'reggaeton'],
  <String>['momento', 'Reggaetón', 'perreo'],
  <String>['fiesta', 'Crossover & Hora Loca', 'hora loca'],
  <String>['fiesta', 'Crossover & Hora Loca', 'crossover'],
  <String>['fiesta', 'Crossover & Hora Loca', 'enganchados'],
  <String>['fiesta', 'Electro Fiesta & Guaracha', 'guaracha'],
  <String>['fiesta', 'Electro Fiesta & Guaracha', 'aleteo'],
  <String>['fiesta', 'Electro Fiesta & Guaracha', 'zapateo'],
  <String>['ochenteras', 'Eurodance', 'eurodance'],
  <String>['ochenteras', 'Eurodance', 'italo disco'],
  <String>['rock', 'Heavy Metal', 'heavy metal'],
  <String>['rock', 'Grunge', 'grunge'],
  <String>['baladas', 'En Español', 'balada'],
  <String>['baladas', 'En Inglés', 'love song'],
];

class _LexEntry {
  const _LexEntry(this.station, this.sub, this.name);
  final String station;
  final String sub;
  final String name;
}

List<_LexEntry>? _lexMulti;
Map<String, _LexEntry>? _lexSingle;

void _buildLexicon() {
  if (_lexMulti != null) return;
  final List<_LexEntry> multi = <_LexEntry>[];
  final Map<String, _LexEntry> single = <String, _LexEntry>{};
  void add(_ArtistRule r, String n) {
    if (n.isEmpty) return;
    final _LexEntry e = _LexEntry(r.station, r.sub, n);
    if (n.contains(' ')) {
      multi.add(e);
    } else {
      single.putIfAbsent(n, () => e);
    }
  }

  for (final _ArtistRule r in _artistRules) {
    for (final String raw in r.names) {
      final String n = _normWords(raw);
      add(r, n);
      if (n.startsWith('the ')) add(r, n.substring(4));
    }
  }
  // El nombre mas largo gana (Camilo Sesto antes que Camilo).
  multi.sort((_LexEntry a, _LexEntry b) => b.name.length - a.name.length);
  _lexMulti = multi;
  _lexSingle = single;
}

final RegExp _yearTag = RegExp(r'[\(\[]\s*((?:19[5-9]|20[0-4])\d)\s*[\)\]]');
final RegExp _bracketed = RegExp(r'[\(\[\{][^\)\]\}]*[\)\]\}]');
final RegExp _segmentCut = RegExp(r'\s+[-\u2013\u2014]+\s+|\s*_-_\s*');
final RegExp _chunkCut = RegExp(
  r'\s*(?:,|&|/|\+|;|\bfeat\b\.?|\bft\b\.?|\bx\b|\by\b|\band\b|\bcon\b|\bvs\b\.?)\s*',
);
final RegExp _leadNumber = RegExp(r'^\d{1,3}\s*[\.\)_-]?\s+');

String _stem(String path) {
  final String n = path.replaceAll('\\', '/').split('/').last;
  final int dot = n.lastIndexOf('.');
  return dot > 0 ? n.substring(0, dot) : n;
}

/// Ano entre parentesis en el nombre del archivo, p. ej. `(1982)`.
int? trackYearFromName(String path) {
  final RegExpMatch? m = _yearTag.firstMatch(_stem(path));
  return m == null ? null : int.parse(m.group(1)!);
}

/// Segmentos `Artista - Titulo` del nombre (sin parentesis ni numero de pista).
List<String> _segments(String path) {
  String s = _stem(path).replaceAll(_bracketed, ' ');
  s = s.replaceAll('_', ' ').trim();
  List<String> parts = s.split(_segmentCut);
  if (parts.length == 1 && s.contains('-')) parts = s.split('-');
  final List<String> out = <String>[];
  for (String p in parts) {
    p = p.trim().replaceFirst(_leadNumber, '');
    if (p.isEmpty || RegExp(r'^\d+$').hasMatch(p)) continue;
    out.add(p);
  }
  return out;
}

_LexEntry? _artistOf(String path) {
  _buildLexicon();
  // `Artista - Titulo`: gana el primer segmento con artista conocido (el
  // titulo no pisa al artista); dentro del segmento, el nombre mas largo.
  final List<String> segs = _segments(path);
  for (int i = 0; i < segs.length; i++) {
    final String seg = segs[i];
    _LexEntry? best;
    final String words = ' ${_normWords(seg)} ';
    for (final _LexEntry e in _lexMulti!) {
      if (words.contains(' ${e.name} ')) {
        best = e;
        break;
      }
    }
    // Nombres de una palabra solo en el primer segmento (artista): en el
    // titulo, "Survivor" o "Corona" no son artistas.
    for (final String c
        in i == 0 ? stationFold(seg).split(_chunkCut) : const <String>[]) {
      final _LexEntry? e = _lexSingle![_normWords(c)];
      if (e != null && (best == null || e.name.length > best.name.length)) {
        best = e;
      }
    }
    if (best != null) return best;
  }
  return null;
}

TrackGenre? _keywordOf(String path, int level) {
  final String words = ' ${_normWords(_stem(path))} ';
  for (final List<String> k in _keywordRules) {
    if (words.contains(' ${k[2]} ')) return TrackGenre(k[0], k[1], level);
  }
  return null;
}

/// Cancion de los 80: la estacion pasa a Ochenteras con su sub-genero.
TrackGenre _to80s(TrackGenre g) {
  if (g.stationId == 'rock') return TrackGenre('ochenteras', 'Rock', g.level);
  if (g.stationId != 'momento') return g;
  switch (g.subGenreId) {
    case 'HipHop':
      return TrackGenre('ochenteras', 'HipHop', g.level);
    case 'Electrónica':
      return TrackGenre('ochenteras', 'Eurodance', g.level);
    default:
      return TrackGenre('ochenteras', 'Pop', g.level);
  }
}

bool _is80s(int? y) => y != null && y >= 1980 && y <= 1989;

/// Slug ASCII de carpeta: `Música del Momento` -> `Musica_del_Momento`.
String stationSlug(String s) {
  const String from = 'áéíóúüñÁÉÍÓÚÜÑ';
  const String to = 'aeiouunAEIOUUN';
  final RegExp ok = RegExp(r'[A-Za-z0-9]');
  final StringBuffer b = StringBuffer();
  bool gap = false;
  for (final int r in s.runes) {
    String c = String.fromCharCode(r);
    final int i = from.indexOf(c);
    if (i >= 0) c = to[i];
    if (ok.hasMatch(c)) {
      if (gap && b.isNotEmpty) b.write('_');
      b.write(c);
      gap = false;
    } else {
      gap = true;
    }
  }
  return b.toString();
}

/// 3.1.67: carpeta canonica relativa de un sub-genero nuevo:
/// `Tropical/Salsa`, `Musica_del_Momento/Reggaeton`.
String stationCanonicalRel(String key, String sub) {
  final UniversalStation? u = universalStation(key);
  return '${stationSlug(u?.title ?? key)}/${stationSlug(sub)}';
}

/// Estacion y sub-genero de una carpeta canonica (`<Estacion>/<Sub>`).
MapEntry<String, String>? stationSubOfCanonical(String station, String sub) {
  final String a = stationSlug(station).toLowerCase();
  final String b = stationSlug(sub).toLowerCase();
  for (final UniversalStation u in kUniversalStations) {
    if (stationSlug(u.title).toLowerCase() != a) continue;
    for (final StationSub s in u.subs) {
      if (stationSlug(s.label).toLowerCase() == b) {
        return MapEntry<String, String>(u.key, s.label);
      }
    }
  }
  return null;
}

/// Carpeta donde se guarda una cancion nueva de [key] > [sub]: la carpeta
/// local que ya alimenta ese sub-genero (la mas grande) o, si no hay, la
/// ruta canonica `<root>/<Estacion>/<Sub>`. Nunca mueve archivos existentes.
String stationSaveDir(
  String root,
  String key,
  String sub, {
  Map<String, int> library = const <String, int>{},
}) {
  String? best;
  int top = -1;
  for (final MapEntry<String, int> e in library.entries) {
    final MapEntry<String, String>? m = stationSubOf(e.key);
    if (m == null || m.key != key || m.value != sub) continue;
    if (e.value > top) {
      top = e.value;
      best = e.key;
    }
  }
  final String sep = Platform.pathSeparator;
  final String rel = (best ?? stationCanonicalRel(key, sub)).replaceAll(
    '/',
    sep,
  );
  return '$root$sep$rel';
}

/// Sub-genero "Todas" / "Todas las Demas Nuevas" de una estacion (null si
/// la estacion no tiene bucket general).
String? stationFallbackSub(String key) {
  for (final StationSub s
      in universalStation(key)?.subs ?? const <StationSub>[]) {
    if (s.label.startsWith('Todas')) return s.label;
  }
  return null;
}

/// 3.1.67 Clasificador en cascada por cancion. Solo nombre de archivo,
/// carpetas y caches: nunca decodifica audio ni lee tags del disco.
class TrackGenreClassifier {
  const TrackGenreClassifier._();

  static TrackGenre classify(
    String path, {
    String? root,
    TrackTagHint? tags,
    double bpm = 0,
  }) {
    final List<String> dirs = _dirsUnder(path, root);
    // 2026-12-24 (Gabriel 16:10): carpeta Mix exclusiva de Fiesta MIX.
    if (dirs.any((String d) => stationFold(d).trim() == 'mix')) {
      return const TrackGenre('fiesta', 'Mix', 0);
    }
    // Nivel 0: carpeta canonica de DiFogo (<Estacion>/<Sub>/archivo).
    if (dirs.length >= 2) {
      final MapEntry<String, String>? c = stationSubOfCanonical(
        dirs[dirs.length - 2],
        dirs.last,
      );
      if (c != null) return TrackGenre(c.key, c.value, 0);
    }
    final int? year = tags?.year ?? trackYearFromName(path);
    // Nivel 1: genero + ano de los tags en cache.
    final String? tg = tags?.genre;
    if (tg != null && tg.trim().isNotEmpty) {
      final MapEntry<String, String>? m = stationSubOf(tg);
      if (m != null) {
        final TrackGenre g = TrackGenre(
          m.key,
          _saysLanguage(<String>[tg])
              ? m.value
              : _subForLang(m.key, m.value, tags?.lang),
          1,
        );
        return _is80s(tags?.year) ? _to80s(g) : g;
      }
    }
    // Nivel 2: lexico de artistas, palabras clave y ano del nombre.
    final _LexEntry? a = _artistOf(path);
    if (a != null) {
      final TrackGenre g = TrackGenre(a.station, a.sub, 2);
      return _is80s(year) ? _to80s(g) : g;
    }
    final TrackGenre? k = _keywordOf(path, 2);
    if (k != null) return _is80s(year) ? _to80s(k) : k;
    if (_is80s(year)) return const TrackGenre('ochenteras', 'Pop', 2);
    if (year != null && year >= 2018) {
      return const TrackGenre('momento', 'Pop', 2);
    }
    // Nivel 3: carpeta contenedora especifica (la mas cercana).
    for (int i = dirs.length - 1; i >= 0; i--) {
      if (isGenericMusicFolder(dirs[i])) continue;
      final MapEntry<String, String>? m = _stationSubOfRaw(dirs[i]);
      if (m != null) {
        // 3.1.70: el idioma de las carpetas de arriba (Espanol/Ingles en
        // cualquier nivel) elige la variante de Baladas y Rock Clasico.
        // 3.2.4: si las carpetas no dicen el idioma, el de Whisper desempata.
        return TrackGenre(
          m.key,
          _saysLanguage(dirs)
              ? _subForLanguage(m.key, m.value, dirs)
              : _subForLang(m.key, m.value, tags?.lang),
          3,
        );
      }
    }
    // Nivel 4: BPM en cache o bucket "Todas" de la estacion activa.
    if (bpm >= 88 && bpm <= 100) {
      return const TrackGenre('momento', 'Reggaetón', 4);
    }
    if (bpm >= 118 && bpm <= 132) {
      return const TrackGenre('fiesta', 'Hits Bailables', 4);
    }
    return const TrackGenre(null, null, 4);
  }

  /// 3.2.4: sin idioma en carpetas ni en el genero, el de Whisper (`es`/
  /// `en`) elige la variante de Baladas (Todas o el Espanol por defecto) y
  /// de Rock (Todas o Rock Clasico). Heavy Metal y Grunge no cambian.
  static String _subForLang(String station, String sub, String? lang) {
    if (lang != 'es' && lang != 'en') return sub;
    final bool en = lang == 'en';
    if (station == 'baladas' &&
        (sub == 'Todas' || sub == 'En Inglés' || sub == 'En Español')) {
      return en ? 'En Inglés' : 'En Español';
    }
    if (station == 'rock' &&
        (sub == 'Todas' ||
            sub == 'Rock Clásico Español' ||
            sub == 'Rock Clásico en Inglés')) {
      return en ? 'Rock Clásico en Inglés' : 'Rock Clásico Español';
    }
    return sub;
  }

  /// 3.2.4: cierto si algun nombre ya dice el idioma (mismas palabras que
  /// [_subForLanguage]).
  static bool _saysLanguage(Iterable<String> names) {
    for (final String d in names) {
      final String f = stationFold(d);
      if (f.contains('ingl') ||
          f.contains('english') ||
          f.contains('espan') ||
          f.contains('spanish') ||
          f.contains('latin')) {
        return true;
      }
    }
    return false;
  }

  static String _subForLanguage(String station, String sub, List<String> dirs) {
    bool en = false;
    bool es = false;
    bool classic = false;
    for (final String d in dirs) {
      final String f = stationFold(d);
      if (f.contains('ingl') || f.contains('english')) en = true;
      if (f.contains('espan') || f.contains('spanish') || f.contains('latin')) {
        es = true;
      }
      if (f.contains('clasic') || f.contains('classic')) classic = true;
    }
    if (en == es) return sub;
    if (station == 'baladas' &&
        (sub == 'En Inglés' || sub == 'En Español' || sub == 'Todas')) {
      return en ? 'En Inglés' : 'En Español';
    }
    if (station == 'rock' &&
        (sub == 'Rock Clásico Español' ||
            sub == 'Rock Clásico en Inglés' ||
            (sub == 'Todas' && classic))) {
      return en ? 'Rock Clásico en Inglés' : 'Rock Clásico Español';
    }
    return sub;
  }

  /// Carpetas entre [root] y el archivo (sin la raiz ni el archivo).
  static List<String> _dirsUnder(String path, String? root) {
    final List<String> p = path
        .replaceAll('\\', '/')
        .split('/')
        .where((String s) => s.isNotEmpty)
        .toList();
    if (p.isNotEmpty) p.removeLast();
    if (root != null) {
      final List<String> r = root
          .replaceAll('\\', '/')
          .split('/')
          .where((String s) => s.isNotEmpty)
          .toList();
      int i = 0;
      while (i < r.length &&
          i < p.length &&
          r[i].toLowerCase() == p[i].toLowerCase()) {
        i++;
      }
      if (i == r.length) return p.sublist(i);
    }
    return p.length > 3 ? p.sublist(p.length - 3) : p;
  }
}

/// 3.2.1: estacion y sub-genero real de una pista para armar micro-bloques.
/// Carpeta especifica (Heavy Metal, Rock Ingles...) manda. Carpeta general
/// de una estacion ("Todas", p. ej. `Rock/` o `<Rock>/Todas`): el
/// diccionario de artistas y palabras clave da el sub-genero real si es de
/// la misma estacion; un artista desconocido se queda en "Todas". Sin
/// carpeta de estacion: la cascada de siempre. Solo nombres, sin disco.
TrackGenre stationTrackGenre(String path, {String? root}) {
  final List<String> dirs = TrackGenreClassifier._dirsUnder(path, root);
  if (dirs.length >= 2) {
    final MapEntry<String, String>? c = stationSubOfCanonical(
      dirs[dirs.length - 2],
      dirs.last,
    );
    if (c != null) {
      return c.value == stationFallbackSub(c.key)
          ? _refineFallbackTrack(path, c.key, c.value)
          : TrackGenre(c.key, c.value, 0);
    }
  }
  for (int i = dirs.length - 1; i >= 0; i--) {
    if (isGenericMusicFolder(dirs[i])) continue;
    final MapEntry<String, String>? m = _stationSubOfRaw(dirs[i]);
    if (m == null) continue;
    final String sub = TrackGenreClassifier._subForLanguage(
      m.key,
      m.value,
      dirs,
    );
    if (sub == stationFallbackSub(m.key)) {
      return _refineFallbackTrack(path, m.key, sub);
    }
    return TrackGenre(m.key, sub, 3);
  }
  return TrackGenreClassifier.classify(path, root: root);
}

TrackGenre _refineFallbackTrack(String path, String station, String fallback) {
  final _LexEntry? a = _artistOf(path);
  if (a != null) {
    if (a.station == station) return TrackGenre(station, a.sub, 2);
    // Rock ochentero del diccionario (Motley Crue, Bon Jovi de los 80...)
    // dentro de una carpeta Rock general: rock en ingles.
    if (station == 'rock' && a.station == 'ochenteras' && a.sub == 'Rock') {
      return const TrackGenre('rock', 'Rock Clásico en Inglés', 2);
    }
  }
  final TrackGenre? k = _keywordOf(path, 2);
  if (k != null && k.stationId == station) return k;
  return TrackGenre(station, fallback, 3);
}

final Map<String, String?> _blockKeyCache = <String, String?>{};

/// 3.2.1: clave del micro-bloque de una pista (`estacion|sub-genero`; el
/// sub-genero ya trae el idioma: Rock Clasico Espanol / en Ingles, Baladas
/// En Espanol / En Ingles). null si queda en el bucket general ("Todas")
/// o sin estacion: no arma bloque. Cache por ruta (solo nombres).
String? trackBlockKey(String path) {
  if (_blockKeyCache.containsKey(path)) return _blockKeyCache[path];
  final TrackGenre g = stationTrackGenre(path);
  final String? key =
      !g.known || g.subGenreId == stationFallbackSub(g.stationId!)
      ? null
      : '${g.stationId}|${g.subGenreId}';
  if (_blockKeyCache.length >= 20000) _blockKeyCache.clear();
  _blockKeyCache[path] = key;
  return key;
}

/// Indice rapido `gatomix_track_genre_index.json`: clave = ruta normalizada,
/// valido mientras el `mtime` no cambie.
class TrackGenreIndex {
  TrackGenreIndex(this.path, [Map<String, Map<String, Object?>>? tracks])
    : _tracks = tracks ?? <String, Map<String, Object?>>{};

  final String path;
  final Map<String, Map<String, Object?>> _tracks;
  bool _dirty = false;

  bool get dirty => _dirty;
  int get length => _tracks.length;

  static TrackGenreIndex read(String path) {
    final Map<String, Map<String, Object?>> m =
        <String, Map<String, Object?>>{};
    try {
      final Object? raw = SessionStore.readJson(path);
      final Object? t = raw is Map ? raw['tracks'] : null;
      if (t is Map) {
        for (final MapEntry<dynamic, dynamic> e in t.entries) {
          if (e.key is String && e.value is Map) {
            m[e.key as String] = Map<String, Object?>.from(e.value as Map);
          }
        }
      }
    } catch (_) {}
    return TrackGenreIndex(path, m);
  }

  TrackGenre? lookup(String trackPath, int mtimeMs) {
    final Map<String, Object?>? e = _tracks[stationPathKey(trackPath)];
    if (e == null) return null;
    // LOOSE-3a: eleccion manual del usuario: vale aunque cambie el mtime o
    // la version del clasificador.
    if (e['manual'] != true && e['mtime'] != mtimeMs) return null;
    // 3.1.70: el nivel 3 ahora mira el idioma de las carpetas: las entradas
    // de antes (sin 'v') se vuelven a clasificar una vez.
    // 3.2.1: con la normalizacion de dieresis tambien los niveles 2 y 4
    // (lexico / fallback). Nivel 0 (Curador) y 1 (tags) se conservan.
    final Object? lv = e['level'];
    if ((lv == 2 || lv == 3 || lv == 4) &&
        e['v'] != kTrackGenreIndexVersion &&
        e['manual'] != true) {
      return null;
    }
    final Object? s = e['stationId'];
    final Object? g = e['subGenreId'];
    final Object? l = e['level'];
    return TrackGenre(
      s is String ? s : null,
      g is String ? g : null,
      l is int ? l : 4,
    );
  }

  /// LOOSE-3a: true si la entrada de [trackPath] es una eleccion manual.
  bool isManual(String trackPath) =>
      _tracks[stationPathKey(trackPath)]?['manual'] == true;

  /// LOOSE-3a: con [manual] guarda la eleccion del usuario (manual: true).
  /// Sin [manual], una entrada manual existente no se sobrescribe.
  void put(
    String trackPath,
    int mtimeMs,
    TrackGenre g, {
    bool manual = false,
  }) {
    if (!manual && isManual(trackPath)) return;
    _tracks[stationPathKey(trackPath)] = <String, Object?>{
      'path': trackPath,
      'mtime': mtimeMs,
      'stationId': g.stationId,
      'subGenreId': g.subGenreId,
      'level': g.level,
      'v': kTrackGenreIndexVersion,
      if (manual) 'manual': true,
    };
    _dirty = true;
  }

  Future<void> write() async {
    try {
      File(path).parent.createSync(recursive: true);
    } catch (_) {}
    await SessionStore.writeJson(path, <String, dynamic>{
      'schema': kTrackGenreIndexVersion,
      'tracks': _tracks,
    });
    _dirty = false;
  }
}

/// Canciones clasificadas fuera de las carpetas de genero.
class TrackGenreBuckets {
  final Map<String, Map<String, List<String>>> byStation =
      <String, Map<String, List<String>>>{};
  final List<String> unknown = <String>[];

  bool get isEmpty => byStation.isEmpty && unknown.isEmpty;

  void add(String path, TrackGenre g) {
    if (!g.known) {
      unknown.add(path);
      return;
    }
    ((byStation[g.stationId!] ??= <String, List<String>>{})[g.subGenreId!] ??=
            <String>[])
        .add(path);
  }

  bool _same(String a, String b) => stationPathKey(a) == stationPathKey(b);

  /// LOOSE-3a: true si [path] esta en algun bucket o en unknown.
  bool containsPath(String path) =>
      unknown.any((String p) => _same(p, path)) ||
      byStation.values.any(
        (Map<String, List<String>> m) =>
            m.values.any((List<String> l) => l.any((String p) => _same(p, path))),
      );

  /// LOOSE-3a: quita [path] (ruta normalizada) de todos los buckets.
  /// Devuelve true si estaba.
  bool removePath(String path) {
    bool removed = false;
    final int before = unknown.length;
    unknown.removeWhere((String p) => _same(p, path));
    if (unknown.length != before) removed = true;
    for (final Map<String, List<String>> m in byStation.values) {
      for (final List<String> l in m.values) {
        final int n = l.length;
        l.removeWhere((String p) => _same(p, path));
        if (l.length != n) removed = true;
      }
      m.removeWhere((String _, List<String> l) => l.isEmpty);
    }
    byStation.removeWhere(
      (String _, Map<String, List<String>> m) => m.isEmpty,
    );
    return removed;
  }

  /// LOOSE-3a: mueve [path] al bucket de [g], conservando la ruta original.
  /// false si no estaba.
  bool movePath(String path, TrackGenre g) {
    String? original;
    for (final String p in unknown) {
      if (_same(p, path)) original = p;
    }
    for (final Map<String, List<String>> m in byStation.values) {
      for (final List<String> l in m.values) {
        for (final String p in l) {
          if (_same(p, path)) original = p;
        }
      }
    }
    if (original == null) return false;
    removePath(path);
    add(original, g);
    return true;
  }

  /// Canciones por sub-genero (para sumar a [groupStations]).
  Map<String, Map<String, int>> counts() => <String, Map<String, int>>{
    for (final MapEntry<String, Map<String, List<String>>> s
        in byStation.entries)
      s.key: <String, int>{
        for (final MapEntry<String, List<String>> e in s.value.entries)
          e.key: e.value.length,
      },
  };

  /// Pistas de [subs] en [key]; el bucket "Todas" de la estacion activa
  /// tambien recibe las canciones sin estacion (nivel 4).
  List<String> tracksFor(String key, Iterable<String> subs) {
    final Map<String, List<String>> m =
        byStation[key] ?? const <String, List<String>>{};
    final String? all = stationFallbackSub(key);
    return <String>[
      for (final String s in subs) ...?m[s],
      if (all != null && subs.contains(all)) ...unknown,
    ];
  }
}

/// LOOSE-2a: consulta opcional al indice Discogs CC0 (artista y titulo ->
/// etiqueta 'estacion/Sub' y anio minimo). La implementa
/// lib/features/estaciones/discogs_artist_index.dart; core no importa features.
typedef DiscogsLookupFn =
    ({String label, int? minYear})? Function(String artist, {String? title});

/// Clasifica [paths] (canciones de carpetas genericas o sueltas en la
/// raiz) usando el indice: solo las nuevas o cambiadas pasan por la
/// cascada. Cede el hilo cada 200 pistas para no trabar la UI.
/// 3.2.4: [tagsOf] (por defecto [trackTagHintOf], cache `dna` en memoria
/// cargada antes con una lectura async por carpeta) da genero/anio/idioma.
/// Una entrada del indice de nivel 2-4 se vuelve a clasificar (solo
/// nombres) si la pista ya trae tags o idioma; sin tags, igual que antes.
Future<TrackGenreBuckets> classifyTracks(
  List<String> paths, {
  required String root,
  required TrackGenreIndex index,
  Future<int> Function(String path)? mtimeOf,
  double Function(String path)? bpmOf,
  TrackTagHint? Function(String path)? tagsOf,
  DiscogsLookupFn? discogsLookup,
  String? Function(String path)? id3ArtistOf,
  String? Function(String path)? id3TitleOf,
}) async {
  final Future<int> Function(String) mt =
      mtimeOf ??
      (String p) async =>
          (await File(p).stat()).modified.millisecondsSinceEpoch;
  final TrackTagHint? Function(String) hintOf = tagsOf ?? trackTagHintOf;
  if (tagsOf == null) await warmTrackDnaFor(paths);
  final TrackGenreBuckets out = TrackGenreBuckets();
  int n = 0;
  for (final String p in paths) {
    int m = 0;
    try {
      m = await mt(p);
    } catch (_) {}
    // 2026-12-24 (Gabriel 16:10): carpeta Mix exclusiva de Fiesta MIX
    // incluso frente a entradas previas del indice o Discogs.
    if (TrackGenreClassifier._dirsUnder(p, root)
        .any((String d) => stationFold(d).trim() == 'mix')) {
      out.add(p, const TrackGenre('fiesta', 'Mix', 0));
      if (++n % 200 == 0) await Future<void>.delayed(Duration.zero);
      continue;
    }
    final TrackTagHint? hint = hintOf(p);
    final bool hinted = hint != null && !hint.isEmpty;
    TrackGenre? g = index.lookup(p, m);
    final bool manual = index.isManual(p);
    if (g != null && hinted && g.level >= 2 && !manual) {
      final TrackGenre fresh = TrackGenreClassifier.classify(
        p,
        root: root,
        tags: hint,
        bpm: bpmOf == null ? 0 : bpmOf(p),
      );
      if (fresh.stationId != g.stationId ||
          fresh.subGenreId != g.subGenreId ||
          fresh.level != g.level) {
        index.put(p, m, fresh);
      }
      g = fresh;
    }
    if (g == null) {
      g = TrackGenreClassifier.classify(
        p,
        root: root,
        tags: hinted ? hint : null,
        bpm: bpmOf == null ? 0 : bpmOf(p),
      );
      index.put(p, m, g);
    }
    // LOOSE-2a: Discogs solo si se pasa [discogsLookup] (null = igual que
    // antes). Orden real: niveles 0/1, luego _artistOf, luego _keywordOf,
    // luego Discogs, y al final las reglas de anio, carpeta y BPM. Lo
    // guardado en el indice no cambia.
    if (discogsLookup != null &&
        !manual &&
        g.level >= 2 &&
        _artistOf(p) == null &&
        _keywordOf(p, 2) == null) {
      final List<String> segs = _segments(p);
      final String? id3a = id3ArtistOf?.call(p);
      final String artist = (id3a != null && id3a.trim().isNotEmpty)
          ? id3a
          : (segs.length >= 2 ? segs.first : '');
      if (artist.trim().isNotEmpty) {
        final String? id3t = id3TitleOf?.call(p);
        final String? title = (id3t != null && id3t.trim().isNotEmpty)
            ? id3t
            : (segs.length >= 2 ? segs.last : null);
        final ({String label, int? minYear})? hit = discogsLookup(
          artist,
          title: title,
        );
        if (hit != null) {
          final int cut = hit.label.indexOf('/');
          if (cut > 0) {
            String st = hit.label.substring(0, cut);
            final String sub = hit.label.substring(cut + 1);
            if (st == 'tropical' && sub == 'Vallenatos') {
              st = 'cuchilleras';
            }
            if (isStationSub(st, sub)) g = TrackGenre(st, sub, 2);
          }
        }
      }
    }
    out.add(p, g);
    if (++n % 200 == 0) await Future<void>.delayed(Duration.zero);
  }
  return out;
}

/// Registra en el indice una cancion nueva guardada por el Curador:
/// estacion y sub-genero de su carpeta canonica (o de su carpeta de
/// genero). Devuelve lo registrado (null si no se pudo deducir).
Future<TrackGenre?> registerSavedTrack(
  String indexPath,
  String root,
  String savedPath, {
  String? stationId,
  String? subGenreId,
}) async {
  // Carpeta canonica o carpeta de genero elegida por el Curador antes que
  // el lexico: el destino ya dice el sub-genero. 3.1.68: si el tema trae
  // estacion y sub-genero de la bandeja, mandan esos.
  final TrackGenre c = TrackGenreClassifier.classify(savedPath, root: root);
  TrackGenre? g =
      stationId != null &&
          subGenreId != null &&
          isStationSub(stationId, subGenreId)
      ? TrackGenre(stationId, subGenreId, 0)
      : (c.level == 0 ? c : null);
  final List<String> dirs = TrackGenreClassifier._dirsUnder(savedPath, root);
  for (int i = dirs.length - 1; g == null && i >= 0; i--) {
    if (isGenericMusicFolder(dirs[i])) continue;
    final MapEntry<String, String>? m = _stationSubOfRaw(dirs[i]);
    if (m != null) g = TrackGenre(m.key, m.value, 0);
  }
  if (g == null && c.known) g = TrackGenre(c.stationId, c.subGenreId, 0);
  if (g == null) return null;
  int m = 0;
  try {
    m = File(savedPath).statSync().modified.millisecondsSinceEpoch;
  } catch (_) {}
  final TrackGenreIndex idx = TrackGenreIndex.read(indexPath);
  idx.put(savedPath, m, g);
  await idx.write();
  return g;
}

/// 3.1.68: estacion y sub-genero de un tema de la bandeja del curador para
/// agruparlo: los que trae el tema, su carpeta destino (`Tropical/Salsa` o
/// carpeta de genero) o el lexico sobre el titulo. null = "Otros".
MapEntry<String, String>? stationSubOfCurator({
  String? stationId,
  String? subGenreId,
  required String genre,
  required String title,
}) {
  if (stationId != null &&
      subGenreId != null &&
      isStationSub(stationId, subGenreId)) {
    return MapEntry<String, String>(stationId, subGenreId);
  }
  final List<String> parts = genre
      .replaceAll('\\', '/')
      .split('/')
      .where((String s) => s.isNotEmpty)
      .toList();
  if (parts.length >= 2) {
    final MapEntry<String, String>? c = stationSubOfCanonical(
      parts[parts.length - 2],
      parts.last,
    );
    if (c != null) return c;
  }
  if (parts.isNotEmpty && !isGenericMusicFolder(parts.last)) {
    final MapEntry<String, String>? f = _stationSubOfRaw(parts.last);
    if (f != null) return f;
  }
  final TrackGenre g = TrackGenreClassifier.classify('$title.mp3');
  return g.known ? MapEntry<String, String>(g.stationId!, g.subGenreId!) : null;
}

/// 3.1.69: vistos del selector de estaciones. Cada estacion tiene su visto
/// maestro: activo si tiene al menos un sub-genero en visto. Quitarlo apaga
/// todos sus sub-generos y ponerlo los enciende todos; si el usuario apaga
/// uno por uno, el maestro queda apagado solo. Suena una estacion a la vez
/// (sesiones y cola por estacion): la ultima tocada que tenga vistos o, si
/// no, la primera marcada del catalogo.
class StationChecks {
  StationChecks(List<GenreStation> stations) : _stations = stations;

  List<GenreStation> _stations;
  final Map<String, Set<String>> _on = <String, Set<String>>{};
  String? _focus;

  /// Primera apertura: [key] (ultima seleccion guardada) con sus sub-generos
  /// [saved] o todos; sin seleccion guardada, Musica del Momento con todos.
  void seed({String? key, List<String>? saved}) {
    _on.clear();
    _focus = null;
    GenreStation? st = _find(key);
    final List<String> vis0 =
        st == null ? const <String>[] : stationVisibleSubs(st.subGenres);
    Set<String> subs = <String>{
      if (st != null)
        for (final String g in saved ?? const <String>[])
          if (vis0.contains(g)) g,
    };
    if (subs.isEmpty) {
      st ??= _find('momento') ?? (_stations.isEmpty ? null : _stations.first);
      if (st == null) return;
      subs = stationVisibleSubs(st.subGenres).toSet();
    }
    if (subs.isEmpty) return;
    _on[st!.key] = subs;
    _focus = st.key;
  }

  /// El Hub recarga sus estaciones sin perder los vistos.
  void updateStations(List<GenreStation> stations) => _stations = stations;

  GenreStation? _find(String? key) {
    if (key == null) return null;
    for (final GenreStation s in _stations) {
      if (s.key == key) return s;
    }
    return null;
  }

  bool master(String key) => _on[key]?.isNotEmpty ?? false;

  bool isOn(String key, String sub) => _on[key]?.contains(sub) ?? false;

  bool get any => _on.values.any((Set<String> s) => s.isNotEmpty);

  void toggleMaster(String key) {
    final GenreStation? st = _find(key);
    if (st == null) return;
    if (master(key)) {
      _on.remove(key);
      if (_focus == key) _focus = null;
      return;
    }
    final List<String> vis = stationVisibleSubs(st.subGenres);
    if (vis.isEmpty) return;
    _on[key] = vis.toSet();
    _focus = key;
  }

  void toggleSub(String key, String sub) {
    final Set<String> s = _on.putIfAbsent(key, () => <String>{});
    if (!s.remove(sub)) s.add(sub);
    if (s.isNotEmpty) {
      _focus = key;
      return;
    }
    _on.remove(key);
    if (_focus == key) _focus = null;
  }

  /// Sub-generos en visto de [key], en el orden del catalogo.
  List<String> picked(String key) => <String>[
    for (final String g
        in stationVisibleSubs(_find(key)?.subGenres ?? const <String>[]))
      if (isOn(key, g)) g,
  ];

  /// Estacion que suena con Play (null si no hay nada en visto).
  MapEntry<String, List<String>>? pick() {
    final String? f = _focus;
    if (f != null && master(f) && picked(f).isNotEmpty) {
      return MapEntry<String, List<String>>(f, picked(f));
    }
    for (final GenreStation s in _stations) {
      final List<String> p = picked(s.key);
      if (p.isNotEmpty) return MapEntry<String, List<String>>(s.key, p);
    }
    return null;
  }

  /// 3.2.31: la estacion que suena cambio (Play, reanudar, Fiesta): los
  /// vistos siguen a [key] para que el Hub no deje marcada otra estacion
  /// (antes Tropical quedaba en visto mientras sonaba Rock). True si resembro.
  bool follow(String key, {List<String>? saved}) {
    if (_focus == key && master(key)) return false;
    if (_find(key) == null) return false;
    seed(key: key, saved: saved);
    return true;
  }
}

/// 2026-12-24 (Gabriel 11:21, "regla doble como las grandes marcas"):
/// estaciones de Radio donde una nueva de Internet solo entra si su
/// sub-genero es propio de la estacion Y no es balada. Solo Musica del
/// Momento; las demas estaciones no cambian.
const Set<String> kInternetDoubleRuleStations = <String>{'momento'};

/// Balada (regla doble) = nivel de energia <= 2 Y probabilidad bailable < 0,5,
/// las dos cosas a la vez.
const int kDoubleRuleBalladMaxLevel = 2;
const double kDoubleRuleBalladMaxDanceProb = 0.5;

/// Resultado de la regla doble para una nueva de Internet.
enum InternetDoubleRule {
  /// Puede entrar a la cola de la estacion.
  allow,

  /// Balada (nivel <= 2 y bailable < 0,5): no entra, queda pendiente.
  ballad,

  /// Su sub-genero no es propio de la estacion: no entra, queda pendiente.
  otherSub,

  /// Falta el nivel de energia o la probabilidad bailable: no entra todavia.
  noData,
}

/// true si la regla doble aplica a la estacion [station].
bool internetDoubleRuleFor(String station) =>
    kInternetDoubleRuleStations.contains(station);

/// Sub-generos propios de [station] segun el catalogo (Musica del Momento:
/// Pop, Reggaeton, HipHop, Electronica, R&B). "Todas las Demas Nuevas" no es
/// un sub-genero propio.
Set<String> stationOwnSubs(String station) => <String>{
  for (final StationSub s
      in universalStation(station)?.subs ?? const <StationSub>[])
    s.label,
};

/// Regla doble para la nueva de Internet [path] que quiere entrar a
/// [station]. [sub] = estacion y sub-genero de la nueva (curador); null si no
/// se sabe. No escribe nada.
InternetDoubleRule internetDoubleRuleCheck(
  String station,
  String path, {
  required MapEntry<String, String>? sub,
  required int? level,
  required double? danceProb,
}) {
  if (sub == null || sub.key != station || !stationOwnSubs(station).contains(sub.value)) {
    return InternetDoubleRule.otherSub;
  }
  if (level == null || danceProb == null) return InternetDoubleRule.noData;
  if (level <= kDoubleRuleBalladMaxLevel &&
      danceProb < kDoubleRuleBalladMaxDanceProb) {
    return InternetDoubleRule.ballad;
  }
  return InternetDoubleRule.allow;
}
