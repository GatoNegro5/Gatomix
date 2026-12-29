import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:isolate';

import 'id3_names.dart' show Id3Names, parseId3Names;

/// 3.1.87: anti-duplicados de la Radio Descubrimiento.
///
/// Huella normalizada de cada cancion (artista y titulo sin extension, sin
/// etiquetas de BPM, anos, `official video/audio`, acentos ni puntuacion, y
/// sin importar el orden `Artista - Titulo` / `Titulo - Artista`). Un
/// `Set` en memoria con la biblioteca local y los descartes responde en
/// O(1) si un candidato ya lo tiene el usuario o ya lo descarto.

const Map<String, String> _fpAccents = <String, String>{
  'á': 'a',
  'à': 'a',
  'ä': 'a',
  'â': 'a',
  'ã': 'a',
  'é': 'e',
  'è': 'e',
  'ë': 'e',
  'ê': 'e',
  'í': 'i',
  'ì': 'i',
  'ï': 'i',
  'î': 'i',
  'ó': 'o',
  'ò': 'o',
  'ö': 'o',
  'ô': 'o',
  'õ': 'o',
  'ú': 'u',
  'ù': 'u',
  'ü': 'u',
  'û': 'u',
  'ñ': 'n',
  'ç': 'c',
};

final RegExp _fpExt = RegExp(
  r'\.(mp3|m4a|wav|webm|flac|ogg|aac|opus|mp4|lrc)$',
  caseSensitive: false,
);
final RegExp _fpKaraoke = RegExp(r'[_ ][kKrR]$');
final RegExp _fpBracket = RegExp(r'[\(\[\{]([^\)\]\}]*)[\)\]\}]');
final RegExp _fpBareNumber = RegExp(r'^\d{1,4}$');
final RegExp _fpBpm = RegExp(r'^\d{2,3}(?:[.,]\d+)?\s*bpm$');
final RegExp _fpCamelot = RegExp(r'^\d{1,2}\s*[ab]$');

final RegExp _fpJunkOutside = RegExp(
  r'\b(?:(?:official|oficial)\s+(?:music\s+)?(?:video|audio)|(?:video|audio)\s+oficial|lyric\s+video|con\s+letras?|lyrics?|videoclip|\d{2,3}\s*bpm|hd|hq|4k)\b',
);
final RegExp _fpLeadBpm = RegExp(r'^\s*\d{2,3}\s*(?:bpm)?\s*-\s*');
final RegExp _fpLeadCamelot = RegExp(r'^\s*\d{1,2}\s*[ab]\s*-\s*');
final RegExp _fpNonWord = RegExp(r'[^a-z0-9]+');
final RegExp _fpYear = RegExp(r'^(?:19|20)\d\d$');

String _fpFold(String s) {
  String t = s.toLowerCase();
  if (t.contains(RegExp(r'[^\x00-\x7f]'))) {
    final StringBuffer b = StringBuffer();
    for (final int r in t.runes) {
      final String ch = String.fromCharCode(r);
      b.write(_fpAccents[ch] ?? ch);
    }
    t = b.toString();
  }
  return t;
}

/// 3.2.58: lo que queda de lo que va entre parentesis tras quitar el relleno
/// de YouTube (official video/audio/version, lyrics, HD...). Si queda algo
/// (live, acustico, remix, version, cover...) es una VERSION distinta de la
/// cancion y se conserva; vacio = nada que comparar. `(Official Live Video)`
/// deja `live`.
final RegExp _fpJunkWords = RegExp(
  r'(?:official|oficial)\s+(?:music\s+)?(?:video|audio|version|visuali[sz]er)|(?:video|audio)\s+oficial|lyrics?(?:\s+video)?|letras?|visuali[sz]er|videoclip|remaster(?:ed)?|topic|\bvideo\b|\baudio\b|\bofficial\b|\boficial\b|\bhd\b|\bhq\b|\b4k\b',
);

String _fpBracketInner(String inner) {
  if (inner.isEmpty ||
      _fpBareNumber.hasMatch(inner) ||
      _fpBpm.hasMatch(inner) ||
      _fpCamelot.hasMatch(inner)) {
    return '';
  }
  final String rest = inner.replaceAll(_fpJunkWords, ' ').trim();
  if (rest.isEmpty ||
      _fpBareNumber.hasMatch(rest) ||
      _fpYear.hasMatch(rest.replaceAll(' ', ''))) {
    return '';
  }
  return rest;
}

/// Huella de una cancion para comparar sin importar el formato del nombre.
/// Usa [artist] y [title] si alguno viene; si no, [filename] (con o sin
/// carpeta y extension). Vacia si no queda nada que comparar.
String normalizeTrackFingerprint({
  String artist = '',
  String title = '',
  String filename = '',
}) {
  String raw;
  if (artist.trim().isNotEmpty || title.trim().isNotEmpty) {
    raw = '${artist.trim()} - ${title.trim()}';
  } else {
    raw = filename.replaceAll('\\', '/');
    final int slash = raw.lastIndexOf('/');
    if (slash >= 0) raw = raw.substring(slash + 1);
  }
  String s = raw.trim();
  while (_fpExt.hasMatch(s)) {
    s = s.replaceFirst(_fpExt, '');
  }
  s = s.replaceFirst(_fpKaraoke, '');
  s = _fpFold(s);
  s = s.replaceFirst(_fpLeadBpm, '');
  s = s.replaceFirst(_fpLeadCamelot, '');
  s = s.replaceAllMapped(_fpBracket, (Match m) {
    final String inner = _fpBracketInner((m.group(1) ?? '').trim());
    return inner.isEmpty ? ' ' : ' $inner ';
  });
  s = s.replaceAll(_fpJunkOutside, ' ');
  final List<String> words = <String>[
    for (final String w in s.split(_fpNonWord))
      if (w.isNotEmpty && !_fpYear.hasMatch(w)) w,
  ]..sort();
  return words.join(' ');
}

/// Huellas de [paths] (por nombre de archivo). Listas grandes van a un
/// isolate: el hilo de la UI no hace este trabajo.
Future<Set<String>> trackFingerprintsAsync(List<String> paths) {
  if (paths.length <= 256) return Future<Set<String>>.value(_fingerprints(paths));
  return Isolate.run(() => _fingerprints(paths));
}

Set<String> _fingerprints(List<String> paths) {
  final Set<String> out = <String>{};
  for (final String p in paths) {
    final String f = normalizeTrackFingerprint(filename: p);
    if (f.isNotEmpty) out.add(f);
  }
  return out;
}

const Set<String> _audioExt = <String>{
  '.mp3',
  '.m4a',
  '.wav',
  '.webm',
  '.flac',
  '.ogg',
  '.aac',
  '.opus',
};

/// Audio bajo [roots] con listado async (sin I/O sincrono en la UI).
/// Solo lectura: nunca escribe en la biblioteca.
Future<List<String>> listLibraryAudioAsync(Iterable<String> roots) async {
  final List<String> out = <String>[];
  for (final String root in roots) {
    if (root.isEmpty) continue;
    final Directory d = Directory(root);
    try {
      if (!await d.exists()) continue;
      await for (final FileSystemEntity f in d.list(
        recursive: true,
        followLinks: false,
      )) {
        if (f is! File) continue;
        final String lower = f.path.toLowerCase();
        final int dot = lower.lastIndexOf('.');
        if (dot < 0 || !_audioExt.contains(lower.substring(dot))) continue;
        out.add(f.path);
      }
    } catch (_) {}
  }
  return out;
}

final RegExp _ytIdInUrl = RegExp(
  r'(?:v=|youtu\.be/|shorts/)([A-Za-z0-9_-]{6,})',
);

/// 3.2.44: clave de lista negra de un id de video o una URL: el id si la
/// URL lo trae; si no, el texto sin espacios.
String discoveryIdKey(String raw) {
  final String t = raw.trim();
  if (t.isEmpty) return '';
  final RegExpMatch? m = _ytIdInUrl.firstMatch(t);
  return m != null ? m.group(1)! : t;
}

/// 3.2.58: lectura "artistas / titulo" de un nombre de cancion. La huella de
/// arriba exige que TODAS las palabras coincidan; esta, en cambio, compara
/// el titulo y los artistas por separado, asi un tema sin artista, con un
/// artista de mas, con feat., acentos, sufijos de video, numero de pista u
/// orden `Titulo - Artista` se reconoce como el que ya esta en la carpeta.
class TrackNameKey {
  const TrackNameKey(this.artists, this.title);

  /// Nombres de artista normalizados (vacio: el nombre no trae artista).
  final Set<String> artists;

  /// Titulo normalizado (palabras en orden, sin feat., sin anos).
  final String title;

  int get titleWords => title.isEmpty ? 0 : title.split(' ').length;
}

final RegExp _nkTrackNo = RegExp(
  r'^\s*(?:\d{1,3}\s*[-._)]\s+|\d{1,3}[._)]\s*|0\d\s+)',
);
final RegExp _nkHashtag = RegExp(r'#\S+');
final RegExp _nkPartSplit = RegExp(r'\s+[-\u2013\u2014\u2015|]\s+');
final RegExp _nkVersionMark = RegExp(
  r'\b(?:live|vivo|acustic[oa]?|acoustic|unplugged|remix|rmx|cover|version|versiones|session|sesion|edit|mix|demo|instrumental|karaoke)\b',
);
final RegExp _nkFeat = RegExp(r'\b(?:feat|ft|featuring)\b\.?');
final RegExp _nkFeatInside = RegExp(r'\b(?:feat|ft|featuring|with)\b');
final RegExp _nkArtistSplit = RegExp(
  r'\s*(?:,|&|\+|/|;)\s*|\s+(?:x|y|and|con|with|vs\.?)\s+',
);

String _nkWords(String s) => <String>[
  for (final String w in s.split(_fpNonWord))
    if (w.isNotEmpty && !_fpYear.hasMatch(w)) w,
].join(' ');

/// Titulo (sin lo que siga a feat.) y artistas de una parte del nombre.
({String title, Set<String> artists}) _nkPart(String part) {
  final List<String> bits = part.split(_nkFeat);
  final Set<String> artists = <String>{};
  for (final String b in bits) {
    for (final String a in b.split(_nkArtistSplit)) {
      final String w = _nkWords(a);
      if (w.isNotEmpty) artists.add(w);
    }
  }
  return (title: _nkWords(bits.first), artists: artists);
}

/// Lecturas posibles de [name] (nombre o ruta). Si trae `A - B` se prueban
/// las dos (artista - titulo y titulo - artista).
List<TrackNameKey> trackNameKeys(String name) {
  String s = name.replaceAll('\\', '/');
  final int slash = s.lastIndexOf('/');
  if (slash >= 0) s = s.substring(slash + 1);
  s = s.trim();
  while (_fpExt.hasMatch(s)) {
    s = s.replaceFirst(_fpExt, '');
  }
  s = s.replaceFirst(_fpKaraoke, '');
  s = _fpFold(s);
  s = s.replaceFirst(_nkTrackNo, '');
  s = s.replaceFirst(_fpLeadBpm, '').replaceFirst(_fpLeadCamelot, '');
  s = s.replaceAll(_nkHashtag, ' ');
  s = s.replaceAllMapped(_fpBracket, (Match m) {
    final String raw = (m.group(1) ?? '').trim();
    if (_nkFeatInside.hasMatch(raw)) return ' ';
    final String inner = _fpBracketInner(raw);
    return inner.isEmpty ? ' ' : ' $inner ';
  });
  s = s.replaceAll(_fpJunkOutside, ' ');
  final List<({String title, Set<String> artists})> parts =
      <({String title, Set<String> artists})>[
        for (final String p in s.split(_nkPartSplit))
          if (_nkWords(p).isNotEmpty) _nkPart(p),
      ];
  if (parts.isEmpty) return const <TrackNameKey>[];
  if (parts.length == 1) {
    return <TrackNameKey>[TrackNameKey(const <String>{}, parts[0].title)];
  }
  final bool plainRest =
      parts.length == 2 ||
      !_nkVersionMark.hasMatch(
        <String>[
          for (final ({String title, Set<String> artists}) p in parts.skip(2))
            p.title,
        ].join(' '),
      );
  return <TrackNameKey>[
    if (plainRest) TrackNameKey(parts[0].artists, parts[1].title),
    if (parts.length > 2)
      TrackNameKey(parts[0].artists, <String>[
        for (final ({String title, Set<String> artists}) p in parts.skip(1))
          p.title,
      ].join(' ')),

    if (parts.length == 2) TrackNameKey(parts[1].artists, parts[0].title),
  ];
}

bool _nkSameArtist(String a, String b) => a == b;


/// 3.2.58: mismo titulo y artista compatible (alguno en comun, o uno de los
/// dos sin artista y el titulo de 2 palabras o mas).
bool trackKeysMatch(TrackNameKey a, TrackNameKey b) {
  if (a.title.isEmpty || a.title != b.title) return false;
  if (a.artists.isEmpty || b.artists.isEmpty) {
    return a.titleWords >= 2 || (a.artists.isEmpty && b.artists.isEmpty);
  }
  for (final String x in a.artists) {
    for (final String y in b.artists) {
      if (_nkSameArtist(x, y)) return true;
    }
  }
  return false;
}
class DiscoveryDedupController {
  DiscoveryDedupController({this.discardPath});

  /// JSON con las huellas descartadas (null: solo en memoria).
  final String? discardPath;

  final Set<String> _library = <String>{};

  /// 3.2.58: ruta de la biblioteca por huella y por titulo (con sus artistas).
  final Map<String, String> _fpPath = <String, String>{};
  final Map<String, List<({Set<String> artists, String path})>> _byTitle =
      <String, List<({Set<String> artists, String path})>>{};

  /// 3.2.59: todas las rutas indexadas por huella (para saber si una
  /// coincidencia es la propia nueva de DESCUBRE o una copia en la biblioteca).
  final Map<String, List<String>> _fpPaths = <String, List<String>>{};
  final Set<String> _discarded = <String>{};

  /// DESCUBRE-3: lecturas canonicas de cada ruta indexada.
  final List<({List<_FzKey> keys, String path})> _fzIndex =
      <({List<_FzKey> keys, String path})>[];

  /// 3.2.44: ids de video (o URL) de las canciones eliminadas de DESCUBRE:
  /// el curador nunca las vuelve a bajar.
  final Set<String> _discardedIds = <String>{};
  Future<void>? _libraryLoad;
  Future<void>? _discardLoad;
  Future<void> _write = Future<void>.value();
  bool _libraryReady = false;

  bool get libraryReady => _libraryReady;
  int get librarySize => _library.length;
  int get discardedSize => _discarded.length;

  /// O(1): la huella ya esta en la biblioteca o se descarto.
  bool isBlocked(String fingerprint) =>
      fingerprint.isNotEmpty &&
      (_library.contains(fingerprint) || _discarded.contains(fingerprint));

  bool isDiscarded(String fingerprint) => _discarded.contains(fingerprint);

  /// 3.2.44: ids o URL eliminados (lista negra persistente).
  Set<String> get discardedIds => Set<String>.unmodifiable(_discardedIds);

  bool isDiscardedId(String id) {
    final String k = discoveryIdKey(id);
    return k.isNotEmpty && _discardedIds.contains(k);
  }

  bool blocksCandidate({
    String artist = '',
    String title = '',
    String filename = '',
  }) =>
      isBlocked(
        normalizeTrackFingerprint(
          artist: artist,
          title: title,
          filename: filename,
        ),
      ) ||
      libraryMatch(artist: artist, title: title, filename: filename) != null;

  /// 3.2.58: ruta de la biblioteca que ya tiene esta cancion (misma huella o
  /// mismo titulo con artista compatible), o null si no esta.
  String? libraryMatch({
    String artist = '',
    String title = '',
    String filename = '',
  }) {
    final String fp = normalizeTrackFingerprint(
      artist: artist,
      title: title,
      filename: filename,
    );
    if (fp.isNotEmpty && _library.contains(fp)) return _fpPath[fp] ?? '';
    final String name = artist.trim().isNotEmpty || title.trim().isNotEmpty
        ? '${artist.trim()} - ${title.trim()}'
        : filename;
    for (final TrackNameKey k in trackNameKeys(name)) {
      final List<({Set<String> artists, String path})>? hits = _byTitle[k.title];
      if (hits == null) continue;
      for (final ({Set<String> artists, String path}) h in hits) {
        if (trackKeysMatch(k, TrackNameKey(h.artists, k.title))) return h.path;
      }
    }
    return _fzLookup(artist: artist, title: title, filename: filename, outside: null);
  }

  /// 3.2.59: la cancion [filename] ya esta en la biblioteca FUERA de
  /// [inbox] (Musica/DESCUBRE) o fue descartada. Una nueva de DESCUBRE que
  /// solo coincide consigo misma (o con otra pendiente de la bandeja) no se
  /// bloquea: el indice incluye DESCUBRE para no volver a bajarla, pero eso
  /// no debe impedir que suene en la Radio.
  bool blocksOutsideInbox(
    String filename, {
    String artist = '',
    String title = '',
    String? inbox,
  }) {
    // DESCUBRE-DEDUP-EXACT-GENRE: compuerta de genero antes de inyectar.
    final bool Function(String path)? gate = inboxGenreBlocks;
    if (gate != null && gate(filename)) return true;
    final String fp = normalizeTrackFingerprint(
      artist: artist,
      title: title,
      filename: filename,
    );
    if (fp.isNotEmpty && _discarded.contains(fp)) return true;
    final String self = filename.replaceAll('\\', '/').toLowerCase();
    final String? pre = inbox == null || inbox.isEmpty
        ? null
        : '${inbox.replaceAll('\\', '/').toLowerCase().replaceAll(RegExp(r'/+$'), '')}/';
    bool outside(String p) {
      final String n = p.replaceAll('\\', '/').toLowerCase();
      if (n == self) return false;
      return pre == null || !n.startsWith(pre);
    }

    if (fp.isNotEmpty && _library.contains(fp)) {
      final List<String> paths = _fpPaths[fp] ?? const <String>[];
      // Huella en la biblioteca sin ruta conocida: se respeta el bloqueo.
      if (paths.isEmpty || paths.any(outside)) return true;
    }
    final String name = artist.trim().isNotEmpty || title.trim().isNotEmpty
        ? '${artist.trim()} - ${title.trim()}'
        : filename;
    for (final TrackNameKey k in trackNameKeys(name)) {
      final List<({Set<String> artists, String path})>? hits = _byTitle[k.title];
      if (hits == null) continue;
      for (final ({Set<String> artists, String path}) h in hits) {
        if (trackKeysMatch(k, TrackNameKey(h.artists, k.title)) &&
            outside(h.path)) {
          return true;
        }
      }
    }
    return _fzLookup(
          artist: artist,
          title: title,
          filename: filename,
          outside: outside,
        ) !=
        null;
  }
  void _indexPath(String path) {
    final String f = normalizeTrackFingerprint(filename: path);
    if (f.isNotEmpty) {
      _library.add(f);
      _fpPath.putIfAbsent(f, () => path);
      (_fpPaths[f] ??= <String>[]).add(path);
    }
    _fzIndex.add((keys: _fzKeys(filename: path), path: path));
    for (final TrackNameKey k in trackNameKeys(path)) {
      if (k.title.isEmpty) continue;
      (_byTitle[k.title] ??= <({Set<String> artists, String path})>[]).add((
        artists: k.artists,
        path: path,
      ));
    }
  }

  /// DESCUBRE-3: ruta indexada que coincide de forma difusa, o null.
  String? _fzLookup({
    required String artist,
    required String title,
    required String filename,
    required bool Function(String path)? outside,
  }) {
    if (_fzIndex.isEmpty) return null;
    final List<_FzKey> ks = _fzKeys(
      artist: artist,
      title: title,
      filename: filename,
    );
    for (final ({List<_FzKey> keys, String path}) e in _fzIndex) {
      if (outside != null && !outside(e.path)) continue;
      for (final _FzKey a in ks) {
        for (final _FzKey b in e.keys) {
          if (_fzMatch(a, b)) return e.path;
        }
      }
    }
    return null;
  }

  void addLibraryPath(String path) => _indexPath(path);

  Future<void> addLibraryPaths(List<String> paths) async {
    for (final String p in paths) {
      _indexPath(p);
    }
  }

  /// DESCUBRE-DEDUP-EXACT-GENRE: true si [path] (nueva de DESCUBRE) no tiene
  /// el genero exacto verificado y no debe entrar a la cola. La fija el
  /// curador; null = sin compuerta.
  bool Function(String path)? inboxGenreBlocks;

  /// DESCUBRE-DEDUP-EXACT-GENRE: rutas de la biblioteca indexadas (sin
  /// repetir), solo para lectura.
  List<String> get libraryPaths => List<String>.unmodifiable(_loadedPaths);
  List<String> _loadedPaths = const <String>[];

  /// DESCUBRE-DEDUP-EXACT-GENRE: suma a [path] la lectura de sus tags ID3
  /// (artista + titulo, o titulo solo si falta artista). Un archivo con un
  /// nombre que no dice su cancion tambien bloquea su descarga.
  void addLibraryTags(String path, {String artist = '', required String title}) {
    final String t = title.trim().replaceAll(RegExp(r'[\\/]'), ' ');
    if (t.isEmpty) return;
    String a = artist.trim().replaceAll(RegExp(r'[\\/]'), ' ');
    if (_tagNoArtist.contains(_fpFold(a).trim())) a = '';
    if (_tagNoTitle.hasMatch(_fpFold(t).trim())) return;
    final String f = normalizeTrackFingerprint(artist: a, title: t);
    if (f.isEmpty || f == normalizeTrackFingerprint(filename: path)) return;
    _library.add(f);
    _fpPath.putIfAbsent(f, () => path);
    (_fpPaths[f] ??= <String>[]).add(path);
    final String name = a.isEmpty ? t : '$a - $t';
    final List<TrackNameKey> keys = trackNameKeys(name);
    // Con los tags se conoce el orden artista - titulo: solo esa lectura.
    for (final TrackNameKey k in a.isEmpty ? keys : keys.take(1)) {
      if (k.title.isEmpty) continue;
      (_byTitle[k.title] ??= <({Set<String> artists, String path})>[]).add((
        artists: k.artists,
        path: path,
      ));
    }
    if (a.isNotEmpty) {
      _fzIndex.add((keys: _fzKeys(artist: a, title: t), path: path));
    }
  }

  /// Lee los tags de [paths] (en isolate si son muchos) y los indexa.
  Future<void> addLibraryTagsOf(List<String> paths) async {
    final List<String> unique = paths.toSet().toList();
    final Future<void>? busy = _tagLoad;
    if (busy != null) await busy;
    final List<String> missing = <String>[
      for (final String p in unique)
        if (!_tagCache.containsKey(p)) p,
    ];
    if (missing.isNotEmpty) {
      final Future<void> job = () async {
        final List<List<String>> read = missing.length <= 64
            ? _readTags(missing)
            : await _readTagsParallel(missing);
        for (int i = 0; i < missing.length; i++) {
          _tagCache[missing[i]] = (artist: read[i][0], title: read[i][1]);
        }
      }();
      _tagLoad = job.catchError((Object _) {});
      try {
        await job;
      } finally {
        _tagLoad = null;
      }
    }
    for (final String p in unique) {
      final ({String artist, String title})? g = _tagCache[p];
      if (g == null || g.title.isEmpty) continue;
      addLibraryTags(p, artist: g.artist, title: g.title);
    }
  }

  /// Arma una sola vez el indice de la biblioteca con [loader] (listado
  /// async) y carga los descartes guardados.
  Future<void> ensureLibrary(
    Future<List<String>> Function() loader, {
    bool readTags = false,
  }) {
    return _libraryLoad ??= () async {
      try {
        final List<String> all = await loader();
        _loadedPaths = all.toSet().toList();
        await addLibraryPaths(all);
        if (readTags) await addLibraryTagsOf(_loadedPaths);
      } catch (_) {}
      await loadDiscards();
      _libraryReady = true;
    }();
  }

  Future<void> loadDiscards() {
    return _discardLoad ??= () async {
      final String? p = discardPath;
      if (p == null) return;
      try {
        final File f = File(p);
        if (!await f.exists()) return;
        final Object? raw = jsonDecode(await f.readAsString());
        final Object? list = raw is Map ? raw['discarded'] : raw;
        if (list is List) {
          for (final Object? e in list) {
            if (e is String && e.isNotEmpty) _discarded.add(e);
          }
        }
        final Object? ids = raw is Map ? raw['ids'] : null;
        if (ids is List) {
          for (final Object? e in ids) {
            if (e is String && e.isNotEmpty) _discardedIds.add(e);
          }
        }
      } catch (_) {}
    }();
  }

  /// Descarta la cancion: su huella queda bloqueada y se guarda en disco.
  /// 3.2.44: tambien [id] (id de video) y [url] quedan en la lista negra.
  Future<bool> discard({
    String artist = '',
    String title = '',
    String filename = '',
    String id = '',
    String url = '',
  }) async {
    final Set<String> fps = <String>{
      normalizeTrackFingerprint(artist: artist, title: title),
      normalizeTrackFingerprint(filename: filename),
    }..remove('');
    final Set<String> ids = <String>{discoveryIdKey(id), discoveryIdKey(url)}
      ..remove('');
    if (fps.isEmpty && ids.isEmpty) return false;
    await loadDiscards();
    _discarded.addAll(fps);
    _discardedIds.addAll(ids);
    await _saveDiscards();
    return true;
  }

  Future<void> _saveDiscards() {
    final String? p = discardPath;
    if (p == null) return Future<void>.value();
    final List<String> data = _discarded.toList()..sort();
    final List<String> ids = _discardedIds.toList()..sort();
    _write = _write.catchError((Object _) {}).then((_) async {
      final File f = File(p);
      await f.parent.create(recursive: true);
      final File tmp = File('$p.tmp');
      await tmp.writeAsString(
        jsonEncode(<String, Object?>{
          'version': 2,
          'discarded': data,
          'ids': ids,
        }),
        flush: true,
      );
      if (await f.exists()) await f.delete();
      await tmp.rename(p);
    });
    return _write;
  }
}

// ---------------------------------------------------------------------------
// DESCUBRE-3: antiduplicados difuso conservador. Se suma DESPUES de la huella
// exacta y de la lectura artista/titulo de 3.2.58 (que no cambian): solo
// agrega coincidencias por erratas leves, con artista principal en los dos
// lados y compatible, y solo si las etiquetas de version y los numeros son
// iguales.

class _FzPart {
  _FzPart(this.text, this.tags, this.numbers, this.principal);

  /// Texto canonico (palabras en orden).
  final String text;

  /// Etiquetas de version protegidas (canonicas).
  final Set<String> tags;

  /// Tokens numericos que quedan (sin anos quitados junto a remaster).
  final List<String> numbers;

  /// Artista principal (antes de feat./ft./featuring/con).
  final String principal;
}

class _FzKey {
  _FzKey(this.artist, this.title);
  final _FzPart? artist;
  final _FzPart title;
}

final RegExp _fzBracket = RegExp(r'[\(\[]([^\)\]]*)[\)\]]');
final RegExp _fzSep = RegExp('[_\\-.\'"\u2019/]');
final RegExp _fzFeatTitle = RegExp(r'\s*\b(?:feat|ft|featuring)\b\.?\s+.*$');
final RegExp _fzFeatArtist = RegExp(
  r'\s+\b(?:feat|ft|featuring|con)\b\.?\s+.*$',
);
final RegExp _fzDashSuffix = RegExp(r'\s+[-\u2013\u2014]\s+');
final RegExp _fzDigits = RegExp(r'^\d+$');
final RegExp _fzYearTok = RegExp(r'^(?:19|20)\d\d$');
final RegExp _fzSpaces = RegExp(r'\s+');

/// Ruido de plataforma o publicacion (sin remaster, que lleva su ano).
const List<String> _fzNoise = <String>[
  'official music video',
  'official video',
  'video oficial',
  'official audio',
  'audio oficial',
  'lyric video',
  'con letra',
  'lyrics',
  'lyric',
  'letra',
  'hd',
  '4k',
  'hq',
];

/// Quita el ruido de [s] (ya en minusculas y con espacios simples).
String _fzDropNoise(String s) {
  final List<String> w = s.split(' ').where((String x) => x.isNotEmpty).toList();
  for (int i = 0; i < w.length; i++) {
    if (!w[i].startsWith('remaster')) continue;
    w[i] = '';
    if (i > 0 && w[i - 1] == 'version') w[i - 1] = '';
    if (i > 0 && _fzYearTok.hasMatch(w[i - 1])) w[i - 1] = '';
    if (i + 1 < w.length && _fzYearTok.hasMatch(w[i + 1])) w[i + 1] = '';
  }
  String t = ' ${w.where((String x) => x.isNotEmpty).join(' ')} ';
  for (final String n in _fzNoise) {
    t = t.replaceAll(' $n ', ' ');
  }
  return t.trim().replaceAll(_fzSpaces, ' ');
}

/// Etiquetas de version -> canonica (solo sinonimos exactos).
const Map<String, String> _fzTagPhrase = <String, String>{
  'en vivo': 'live',
  'en directo': 'live',
  'live': 'live',
  'vivo': 'live',
  'directo': 'live',
  'acoustic': 'acoustic',
  'acustico': 'acoustic',
  'acustica': 'acoustic',
  'unplugged': 'acoustic',
  'remix': 'remix',
  'rmx': 'remix',
  'extended': 'extended',
  'dub': 'dub',
  'vip': 'vip',
  'bootleg': 'bootleg',
  'mashup': 'mashup',
  'cover': 'cover',
  'tribute': 'cover',
  'tributo': 'cover',
  'instrumental': 'instrumental',
  'karaoke': 'karaoke',
  'acapella': 'acapella',
  'a capella': 'acapella',
  'demo': 'demo',
  'session': 'session',
  'sesion': 'session',
  'radio edit': 'radio edit',
  'club': 'club',
};

final List<String> _fzPhrases = _fzTagPhrase.keys.toList()
  ..sort((String a, String b) => b.length.compareTo(a.length));

_FzPart _fzPart(String raw, {required bool artist}) {
  String s = _fpFold(raw);
  s = s.replaceAll(_fzSep, ' ').replaceAll(_fzSpaces, ' ').trim();
  // Ruido solo entre (...) o [...] o como sufijo tras '-'.
  s = s.replaceAllMapped(_fzBracket, (Match m) {
    final String inner = (m.group(1) ?? '')
        .replaceAll(_fzSep, ' ')
        .replaceAll(_fzSpaces, ' ')
        .trim();
    if (RegExp(r'^(?:feat|ft|featuring)\b').hasMatch(inner)) return ' ';
    final String r = _fzDropNoise(inner);
    return r.isEmpty ? ' ' : ' $r ';
  });
  final List<String> segs = s.split(_fzDashSuffix);
  if (segs.length > 1) {
    final List<String> keep = <String>[segs.first];
    for (final String seg in segs.skip(1)) {
      final String r = _fzDropNoise(
        seg.replaceAll(_fzSep, ' ').replaceAll(_fzSpaces, ' ').trim(),
      );
      if (r.isNotEmpty) keep.add(r);
    }
    s = keep.join(' ');
  }
  s = s.replaceAll(_fzSep, ' ');
  s = s.replaceAll(RegExp(r'[^a-z0-9 ]+'), ' ');
  s = s.replaceAll(_fzSpaces, ' ').trim();
  String principal = s;
  if (artist) {
    principal = s.replaceFirst(_fzFeatArtist, '').trim();
  } else {
    s = s.replaceFirst(_fzFeatTitle, '').trim();
  }
  final Set<String> tags = <String>{};
  final String padded = ' $s ';
  for (final String p in _fzPhrases) {
    if (padded.contains(' $p ')) tags.add(_fzTagPhrase[p]!);
  }
  final List<String> nums = <String>[
    for (final String w in s.split(' '))
      if (_fzDigits.hasMatch(w)) w,
  ];
  return _FzPart(s, tags, nums, principal);
}

/// Lecturas canonicas posibles (las dos orientaciones si trae "A - B").
List<_FzKey> _fzKeys({
  String artist = '',
  String title = '',
  String filename = '',
}) {
  final List<_FzKey> out = <_FzKey>[];
  if (artist.trim().isNotEmpty || title.trim().isNotEmpty) {
    out.add(
      _FzKey(
        artist.trim().isEmpty ? null : _fzPart(artist, artist: true),
        _fzPart(title, artist: false),
      ),
    );
    return out;
  }
  String s = filename.replaceAll('\\', '/');
  final int slash = s.lastIndexOf('/');
  if (slash >= 0) s = s.substring(slash + 1);
  s = s.trim();
  while (_fpExt.hasMatch(s)) {
    s = s.replaceFirst(_fpExt, '');
  }
  final bool karaoke = _fpKaraoke.hasMatch(s);
  s = s.replaceFirst(_fpKaraoke, '');
  s = s.replaceFirst(_nkTrackNo, '');
  if (karaoke) s = '$s karaoke';
  final List<String> parts = <String>[
    for (final String p in s.split(_nkPartSplit))
      if (p.trim().isNotEmpty) p,
  ];
  if (parts.isEmpty) return out;
  if (parts.length == 1) {
    out.add(_FzKey(null, _fzPart(parts[0], artist: false)));
    return out;
  }
  final String rest = parts.skip(1).join(' ');
  out.add(_FzKey(_fzPart(parts[0], artist: true), _fzPart(rest, artist: false)));
  if (parts.length == 2) {
    out.add(
      _FzKey(_fzPart(parts[1], artist: true), _fzPart(parts[0], artist: false)),
    );
  }
  return out;
}

/// Damerau-Levenshtein (una transposicion de letras vecinas cuenta 1).
int _fzDistance(String a, String b) {
  final int n = a.length;
  final int m = b.length;
  final List<List<int>> d = List<List<int>>.generate(
    n + 1,
    (_) => List<int>.filled(m + 1, 0),
  );
  for (int i = 0; i <= n; i++) {
    d[i][0] = i;
  }
  for (int j = 0; j <= m; j++) {
    d[0][j] = j;
  }
  for (int i = 1; i <= n; i++) {
    for (int j = 1; j <= m; j++) {
      final int cost = a[i - 1] == b[j - 1] ? 0 : 1;
      int v = d[i - 1][j] + 1;
      if (d[i][j - 1] + 1 < v) v = d[i][j - 1] + 1;
      if (d[i - 1][j - 1] + cost < v) v = d[i - 1][j - 1] + cost;
      if (i > 1 &&
          j > 1 &&
          a[i - 1] == b[j - 2] &&
          a[i - 2] == b[j - 1] &&
          d[i - 2][j - 2] + 1 < v) {
        v = d[i - 2][j - 2] + 1;
      }
      d[i][j] = v;
    }
  }
  return d[n][m];
}

bool _fzNear(String a, String b, {required bool artist}) {
  if (a.isEmpty || b.isEmpty) return false;
  if (a == b) return true;
  final int la = a.length;
  final int lb = b.length;
  if ((la - lb).abs() > 2) return false;
  final int len = la > lb ? la : lb;
  if (len < (artist ? 5 : 6)) return false;
  final int dist = _fzDistance(a, b);
  if (len <= 11) return dist <= 1;
  if (dist > 2) return false;
  return 1 - dist / len >= 0.88;
}

bool _fzSameSet(Set<String> a, Set<String> b) =>
    a.length == b.length && a.containsAll(b);

bool _fzSameNums(List<String> a, List<String> b) {
  if (a.length != b.length) return false;
  for (int i = 0; i < a.length; i++) {
    if (a[i] != b[i]) return false;
  }
  return true;
}

/// DESCUBRE-3: misma cancion aunque haya erratas leves.
bool _fzMatch(_FzKey a, _FzKey b) {
  final _FzPart? aa = a.artist;
  final _FzPart? ba = b.artist;
  if (aa == null || ba == null) return false;
  if (a.title.text.isEmpty || b.title.text.isEmpty) return false;
  if (!_fzSameSet(a.title.tags, b.title.tags) ||
      !_fzSameSet(aa.tags, ba.tags)) {
    return false;
  }
  if (!_fzSameNums(a.title.numbers, b.title.numbers) ||
      !_fzSameNums(aa.numbers, ba.numbers)) {
    return false;
  }
  if (!_fzNear(aa.principal, ba.principal, artist: true)) return false;
  return _fzNear(a.title.text, b.title.text, artist: false);
}

// ---- DESCUBRE-DEDUP-EXACT-GENRE: lectura de tags ID3 de la biblioteca ----

final Map<String, ({String artist, String title})> _tagCache =
    <String, ({String artist, String title})>{};

const Set<String> _tagNoArtist = <String>{
  'unknown',
  'unknown artist',
  'desconocido',
  'artista desconocido',
  'various',
  'various artists',
  'varios',
  'va',
};

final RegExp _tagNoTitle = RegExp(r'^(?:track|pista|audiotrack)?\s*\d{1,3}$');

Future<void>? _tagLoad;

/// Cuatro isolates leen a la vez: el disco frio tarda menos.
Future<List<List<String>>> _readTagsParallel(List<String> paths) async {
  final int size = (paths.length / 4).ceil();
  final List<Future<List<List<String>>>> jobs = <Future<List<List<String>>>>[];
  for (int i = 0; i < paths.length; i += size) {
    final int end = i + size < paths.length ? i + size : paths.length;
    jobs.add(_readTagsIsolate(paths.sublist(i, end)));
  }
  final List<List<List<String>>> parts = await Future.wait(jobs);
  return <List<String>>[for (final List<List<String>> p in parts) ...p];
}

Future<List<List<String>>> _readTagsIsolate(List<String> paths) =>
    Isolate.run(() => _readTags(paths));

List<List<String>> _readTags(List<String> paths) => <List<String>>[
  for (final String p in paths) _readTag(p),
];

int _tagSafe(List<int> b, int o) =>
    ((b[o] & 0x7f) << 21) |
    ((b[o + 1] & 0x7f) << 14) |
    ((b[o + 2] & 0x7f) << 7) |
    (b[o + 3] & 0x7f);

/// [artista, titulo] de [path]. Recorre solo las cabeceras de los frames y
/// salta la caratula; decodifica con [parseId3Names]. Solo lectura.
List<String> _readTag(String path) {
  final String lower = path.toLowerCase();
  if (!lower.endsWith('.mp3') && !lower.endsWith('.aac')) {
    return const <String>['', ''];
  }
  RandomAccessFile? f;
  try {
    final RandomAccessFile raf = File(path).openSync();
    f = raf;
    final List<int> pre = raf.readSync(8192);
    List<int> at(int off, int n) {
      if (off + n <= pre.length) return pre.sublist(off, off + n);
      raf.setPositionSync(off);
      return raf.readSync(n);
    }

    final List<int> head = pre.length < 10 ? pre : pre.sublist(0, 10);
    if (head.length == 10 &&
        head[0] == 0x49 &&
        head[1] == 0x44 &&
        head[2] == 0x33 &&
        head[3] >= 2 &&
        head[3] <= 4) {
      final int ver = head[3];
      final int flags = head[5];
      final int size = _tagSafe(head, 6);
      final int end = 10 + size;
      Id3Names n = const Id3Names();
      if (size > 0 && size <= 8 * 1024 * 1024) {
        if ((flags & 0xc0) != 0) {
          n = parseId3Names(<int>[...head, ...at(10, size)]);
        } else {
          final int hl = ver == 2 ? 6 : 10;
          final List<int> kept = <int>[];
          int found = 0;
          int pos = 10;
          while (pos + hl <= end && found < 2) {
            final List<int> h = at(pos, hl);
            if (h.length < hl || h[0] == 0) break;
            final int idLen = ver == 2 ? 3 : 4;
            final String id = latin1.decode(h.sublist(0, idLen));
            final int len = ver == 2
                ? (h[3] << 16) | (h[4] << 8) | h[5]
                : ver == 4
                ? _tagSafe(h, 4)
                : (h[4] << 24) | (h[5] << 16) | (h[6] << 8) | h[7];
            if (len < 0 || pos + hl + len > end) break;
            if (len < 4096 &&
                (id == 'TIT2' || id == 'TPE1' || id == 'TT2' || id == 'TP1')) {
              kept
                ..addAll(h)
                ..addAll(at(pos + hl, len));
              found++;
            }
            pos += hl + len;
          }
          final int k = kept.length;
          n = parseId3Names(<int>[
            head[0],
            head[1],
            head[2],
            ver,
            head[4],
            0,
            (k >> 21) & 0x7f,
            (k >> 14) & 0x7f,
            (k >> 7) & 0x7f,
            k & 0x7f,
            ...kept,
          ]);
        }
      }
      if (n.title.isNotEmpty) return <String>[n.artist, n.title];
    }
    final int total = f.lengthSync();
    if (total >= 128) {
      f.setPositionSync(total - 128);
      final List<int> tail = f.readSync(128);
      if (tail.length == 128 &&
          tail[0] == 0x54 &&
          tail[1] == 0x41 &&
          tail[2] == 0x47) {
        String cut(int a) {
          final List<int> b = tail.sublist(a, a + 30);
          final int z = b.indexOf(0);
          return latin1.decode(z < 0 ? b : b.sublist(0, z)).trim();
        }
        return <String>[cut(33), cut(3)];
      }
    }
  } catch (_) {
    return const <String>['', ''];
  } finally {
    try {
      f?.closeSync();
    } catch (_) {}
  }
  return const <String>['', ''];
}
