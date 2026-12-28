// TITULOS-V3-CORE: nucleo puro de titulos_v3 (proteccion de colaboraciones y
// mashups). Portado 1 a 1 de Laboratorio\titulos_v3\titulos_v3.py y de las
// reglas de basura de titulos_v1.remove_junk que ese script reutiliza.
//
// Dart puro: sin Flutter, UI, providers ni dart:io.

/// Marcadores de colaboracion o mashup M1-M9 (spec_titulos_v3.md, seccion 2).
enum TitleV3Marker {
  m1Vs,
  m2Feat,
  m3Ampersand,
  m4X,
  m5Con,
  m6YKnownArtists,
  m7MashupMedley,
  m8Mix,
  m9IrregularHyphen,
}

const String _letters =
    'A-Za-z\u00C1\u00C9\u00CD\u00D3\u00DA\u00DC\u00D1'
    'a-z\u00E1\u00E9\u00ED\u00F3\u00FA\u00FC\u00F1';

RegExp _re(String p) => RegExp(p, caseSensitive: false, unicode: true);

// titulos_v3.py
final RegExp _reVs = _re(r'\b(?:vs\.?|versus)\b');
final RegExp _reFeat = _re(r'\b(?:feat(?:\.(?!\w)|\b)|ft\.(?!\w)|featuring\b)');
final RegExp _reX = RegExp(r'\s[xX]\s', unicode: true);
final RegExp _reCon = _re(r'\scon\s');
final RegExp _reY = _re(r'\sy\s');
final RegExp _reMash = _re(r'\b(?:mashups?|medleys?|megamix)\b');
final RegExp _reMix = _re(r'\bmix\b');
final RegExp _reBitrate = _re(r'\s*\(?\b\d{2,3}\s*kbps\b\)?');
final RegExp _rePlatformAmp = _re(r'spotify\s*&\s*deezer|deezer\s*&\s*spotify');
final RegExp _reHyphenTight = RegExp(r'(?<=\S)-(?=\S)', unicode: true);
final RegExp _reHyphenOneSide = RegExp(
  r'(?<=\S)-(?=\s)|(?<=\s)-(?=\S)',
  unicode: true,
);
final RegExp _reHasLetter = RegExp('[$_letters]', unicode: true);
final RegExp _reBlockSep = RegExp(r'[\s,&]', unicode: true);

// titulos_v1.py (remove_junk)
const String _junkWords =
    r'(?:official|oficial|video|v[i\u00ED]deo|videoclip|audio|lyrics?|letra|hd|hq|4k|visuali[sz]er|lyric\s*video)';
final RegExp _reJunkGroup = _re(
  r'\s*[\(\[]\s*(?:' +
      _junkWords +
      r'(?:[\s\-_]+' +
      _junkWords +
      r')*' +
      r'|(?:ya\s+no\s+|j[\u00E1a]\s+no\s+)?spotify(?:\s*&\s*deezer)?|deezer)\s*[\)\]]',
);
final RegExp _reJunkTail = _re(
  r'(?:\s+|(?<=[a-z\u00E1\u00E9\u00ED\u00F3\u00FA\u00F1]))(?:lyricsletra|letralyrics|lyrics|letra|official\s+video|video\s+oficial|v[i\u00ED]deo\s+oficial|'
  r'official\s+audio|audio\s+oficial|hd|hq)\s*$',
);
final RegExp _reJunkMid = _re(
  r'\s+(?:letralyrics|lyricsletra|lyrics|letra)\b.*$',
);
final RegExp _reSpotifyTail = _re(
  r'\s+(?:(?:ya\s+no|j[\u00E1a]\s+no)\s+)?spotify\s*$',
);
final RegExp _reLabelTail = _re(r'\s*[|\uFF5C]\s*discos\s+[\w\s]+$');
final RegExp _reSpaces = RegExp(r'\s+', unicode: true);
final RegExp _reExt = RegExp(r'\.[^.\\/]*$');

const Map<String, String> _diacritics = <String, String>{
  '\u00C0': 'A',
  '\u00C1': 'A',
  '\u00C2': 'A',
  '\u00C3': 'A',
  '\u00C4': 'A',
  '\u00C5': 'A',
  '\u00C7': 'C',
  '\u00C8': 'E',
  '\u00C9': 'E',
  '\u00CA': 'E',
  '\u00CB': 'E',
  '\u00CC': 'I',
  '\u00CD': 'I',
  '\u00CE': 'I',
  '\u00CF': 'I',
  '\u00D1': 'N',
  '\u00D2': 'O',
  '\u00D3': 'O',
  '\u00D4': 'O',
  '\u00D5': 'O',
  '\u00D6': 'O',
  '\u00D9': 'U',
  '\u00DA': 'U',
  '\u00DB': 'U',
  '\u00DC': 'U',
  '\u00DD': 'Y',
  '\u00E0': 'a',
  '\u00E1': 'a',
  '\u00E2': 'a',
  '\u00E3': 'a',
  '\u00E4': 'a',
  '\u00E5': 'a',
  '\u00E7': 'c',
  '\u00E8': 'e',
  '\u00E9': 'e',
  '\u00EA': 'e',
  '\u00EB': 'e',
  '\u00EC': 'i',
  '\u00ED': 'i',
  '\u00EE': 'i',
  '\u00EF': 'i',
  '\u00F1': 'n',
  '\u00F2': 'o',
  '\u00F3': 'o',
  '\u00F4': 'o',
  '\u00F5': 'o',
  '\u00F6': 'o',
  '\u00F9': 'u',
  '\u00FA': 'u',
  '\u00FB': 'u',
  '\u00FC': 'u',
  '\u00FD': 'y',
  '\u00FF': 'y',
  '\u0160': 'S',
  '\u0161': 's',
  '\u017D': 'Z',
  '\u017E': 'z',
};

/// Equivalente de titulos_v1.fold: NFKD, quitar no ASCII, minusculas y dejar
/// solo [a-z0-9]. Dart no trae normalizacion Unicode; se pliegan las letras
/// latinas acentuadas de uso comun (ver [_diacritics]).
String foldTitleV3(String s) {
  final StringBuffer b = StringBuffer();
  for (final int r in s.runes) {
    if (r >= 0x0300 && r <= 0x036F) continue; // marcas combinantes
    final String c = String.fromCharCode(r);
    if (r < 128) {
      b.write(c);
    } else if (_diacritics.containsKey(c)) {
      b.write(_diacritics[c]);
    }
  }
  return b.toString().toLowerCase().replaceAll(RegExp(r'[^a-z0-9]'), '');
}

String _stripDiacriticsLower(String s) {
  final StringBuffer b = StringBuffer();
  for (final int r in s.runes) {
    if (r >= 0x0300 && r <= 0x036F) continue;
    final String c = String.fromCharCode(r);
    b.write(_diacritics[c] ?? c);
  }
  return b.toString().toLowerCase();
}

/// Equivalente de v2.solo_caso: distinto y solo cambia mayusculas.
bool _soloCaso(String a, String b) {
  if (a == b) return false;
  return _stripDiacriticsLower(a) == _stripDiacriticsLower(b);
}

/// Equivalente de titulos_v1.remove_junk (sin registrar reglas).
String _removeJunk(String s) {
  String out = s;
  String s2 = out.replaceAll(_reJunkGroup, '');
  if (s2 != out) out = s2;
  s2 = out.replaceAll(_reSpotifyTail, '');
  if (s2 != out) out = s2;
  s2 = out.replaceAll(_reJunkMid, '');
  if (s2 != out && foldTitleV3(s2).isNotEmpty) out = s2;
  s2 = out.replaceAll(_reJunkTail, '');
  if (s2 != out && foldTitleV3(s2).isNotEmpty) out = s2;
  s2 = out.replaceAll(_reLabelTail, '');
  if (s2 != out && foldTitleV3(s2).isNotEmpty) out = s2;
  return out;
}

/// titulos_v3.strip_junk_for_marker.
String _stripJunkForMarker(String s) {
  String out = _removeJunk(s);
  out = out.replaceAll(_reBitrate, '');
  out = out.replaceAll(_rePlatformAmp, '');
  return out;
}

/// titulos_v3.clean_allowed_junk.
String _cleanAllowedJunk(String title) {
  final String s = _removeJunk(title);
  String s2 = s.replaceAll(_reBitrate, '').trim();
  s2 = s2.replaceAll(_reSpaces, ' ').trim();
  return s2;
}

/// Limpia solo la basura permitida (YouTube/plataforma/bitrate) igual que
/// titulos_v3.clean_allowed_junk. Nunca borra palabras de colaboracion o
/// mashup. Si la limpieza dejaria el texto vacio, devuelve [text] intacto.
String stripTitleV3Junk(String text) {
  final String cleaned = _cleanAllowedJunk(text);
  if (cleaned.isEmpty && text.trim().isNotEmpty) return text;
  return cleaned;
}

/// titulos_v3.hyphen_marker (M9).
bool _hyphenMarker(String s) {
  for (final RegExp re in <RegExp>[_reHyphenTight, _reHyphenOneSide]) {
    for (final RegExpMatch m in re.allMatches(s)) {
      final String left = s.substring(0, m.start);
      final String right = s.substring(m.end);
      if (_reHasLetter.hasMatch(left) &&
          _reHasLetter.hasMatch(right) &&
          _reBlockSep.hasMatch(left.trim())) {
        return true;
      }
    }
  }
  return false;
}

/// titulos_v3.y_between_known (M6).
bool _yBetweenKnown(String s, Set<String> known) {
  for (final RegExpMatch m in _reY.allMatches(s)) {
    final String left = s.substring(0, m.start).trim();
    final String right = s.substring(m.end).trim();
    if (left.isEmpty || right.isEmpty) continue;
    final String fl = foldTitleV3(left);
    final String fr = foldTitleV3(right);
    final bool leftOk = known.any(
      (String k) =>
          k.length >= 3 && (fl == k || fl.endsWith(k) || fl.contains(k)),
    );
    final bool rightOk = known.any(
      (String k) =>
          k.length >= 3 && (fr == k || fr.startsWith(k) || fr.contains(k)),
    );
    if (leftOk && rightOk) return true;
  }
  return false;
}

TitleV3Marker? _markerIn(String raw, Set<String> known) {
  final String s = _stripJunkForMarker(raw);
  if (s.isEmpty) return null;
  // Mismo orden de evaluacion que titulos_v3.has_marker.
  if (_reVs.hasMatch(s)) return TitleV3Marker.m1Vs;
  if (_reFeat.hasMatch(s)) return TitleV3Marker.m2Feat;
  if (s.contains('&')) return TitleV3Marker.m3Ampersand;
  if (_reX.hasMatch(s)) return TitleV3Marker.m4X;
  if (_reCon.hasMatch(s)) return TitleV3Marker.m5Con;
  if (_reMash.hasMatch(s)) return TitleV3Marker.m7MashupMedley;
  if (_reMix.hasMatch(s)) return TitleV3Marker.m8Mix;
  if (_hyphenMarker(s)) return TitleV3Marker.m9IrregularHyphen;
  if (_yBetweenKnown(s, known)) return TitleV3Marker.m6YKnownArtists;
  return null;
}

/// Primer marcador M1-M9 encontrado en el nombre (sin extension ni _K), el
/// titulo ID3 o el artista ID3, en ese orden. null si no hay marcador.
/// Equivale a titulos_v3.has_marker, pero indica cual marcador fue.
TitleV3Marker? detectCollabMashupMarker({
  required String stemWithoutExtAndK,
  String id3Title = '',
  String id3Artist = '',
  Set<String> knownArtistsFolded = const <String>{},
}) {
  for (final String raw in <String>[stemWithoutExtAndK, id3Title, id3Artist]) {
    final TitleV3Marker? m = _markerIn(raw, knownArtistsFolded);
    if (m != null) return m;
  }
  return null;
}

/// Nombre sin extension y sin sufijo _K (como protect() en titulos_v3.py).
String titleV3StemWithoutExtAndK(String fileName) {
  String stem = fileName;
  final RegExpMatch? e = _reExt.firstMatch(fileName);
  if (e != null && e.start > 0) stem = fileName.substring(0, e.start);
  if (stem.toLowerCase().endsWith('_k')) {
    stem = stem.substring(0, stem.length - 2);
  }
  return stem;
}

/// Decision de proteccion v3 para una pista.
class TitleV3Decision {
  const TitleV3Decision({
    required this.isProtected,
    required this.marker,
    required this.allowRename,
    required this.fileName,
    required this.proposedFileName,
    required this.proposedTitle,
    required this.proposedArtist,
    required this.decision,
    required this.changeType,
    required this.reason,
    required this.hasKaraokeSuffix,
  });

  /// true si hay marcador de colaboracion o mashup.
  final bool isProtected;

  /// Marcador detectado, o null.
  final TitleV3Marker? marker;

  /// false cuando la pista esta protegida (nunca se renombra).
  final bool allowRename;

  final String fileName;

  /// Nombre propuesto. Si esta protegida es exactamente [fileName].
  final String proposedFileName;

  /// Titulo de presentacion propuesto.
  final String proposedTitle;

  /// Artista de presentacion propuesto (original; nunca rellenado partiendo).
  final String proposedArtist;

  /// 'SE_QUEDA', 'CAMBIA' o '' si no esta protegida (decide el flujo v2).
  final String decision;

  /// 'solo_mostrar' o ''.
  final String changeType;

  /// 'proteccion_colaboracion', 'proteccion_colaboracion_basura',
  /// 'solo_mayusculas' o ''.
  final String reason;

  /// true si el nombre (sin extension) termina en _K.
  final bool hasKaraokeSuffix;
}

/// Evalua la proteccion v3. Replica titulos_v3.protect.
///
/// [v2ProposedTitle] y [v2ProposedArtist] son la propuesta del flujo v2, que
/// protect() usa solo para permitir cambios de solo mayusculas. Si no se
/// pasan, se usan el titulo y el artista ID3 originales (sin cambio de caso).
TitleV3Decision evaluateTitleV3Protection({
  required String fileName,
  String id3Title = '',
  String id3Artist = '',
  Set<String> knownArtistsFolded = const <String>{},
  String? v2ProposedTitle,
  String? v2ProposedArtist,
}) {
  final String name = fileName;
  String stem = name;
  final RegExpMatch? e = _reExt.firstMatch(name);
  if (e != null && e.start > 0) stem = name.substring(0, e.start);
  final bool hasK = stem.toLowerCase().endsWith('_k');
  final String stemBody = hasK ? stem.substring(0, stem.length - 2) : stem;
  final String a0 = id3Artist;
  final String t0 = id3Title;
  final String tit = v2ProposedTitle ?? t0;
  final String art = v2ProposedArtist ?? a0;

  final TitleV3Marker? marker = detectCollabMashupMarker(
    stemWithoutExtAndK: stemBody,
    id3Title: t0,
    id3Artist: a0,
    knownArtistsFolded: knownArtistsFolded,
  );
  if (marker == null) {
    return TitleV3Decision(
      isProtected: false,
      marker: null,
      allowRename: true,
      fileName: name,
      proposedFileName: name,
      proposedTitle: t0,
      proposedArtist: a0,
      decision: '',
      changeType: '',
      reason: '',
      hasKaraokeSuffix: hasK,
    );
  }

  final String baseTitle = t0;
  final String cleaned = baseTitle.isNotEmpty
      ? _cleanAllowedJunk(baseTitle)
      : '';
  String tit2;
  if (baseTitle.isNotEmpty &&
      cleaned != baseTitle &&
      foldTitleV3(cleaned).isNotEmpty) {
    tit2 = cleaned;
  } else {
    tit2 = baseTitle;
  }
  if (tit2.isNotEmpty &&
      _soloCaso(tit, tit2) &&
      foldTitleV3(tit) == foldTitleV3(tit2)) {
    tit2 = tit;
  } else if (baseTitle.isNotEmpty && _soloCaso(tit, baseTitle)) {
    tit2 = tit;
  }
  final String art2 = _soloCaso(art, a0) ? art : a0;

  final bool changedPres = art2 != a0 || tit2 != t0;
  TitleV3Decision make(
    String decision,
    String tipo,
    String motivo,
    String a,
    String t,
  ) => TitleV3Decision(
    isProtected: true,
    marker: marker,
    allowRename: false,
    fileName: name,
    proposedFileName: name,
    proposedTitle: t,
    proposedArtist: a,
    decision: decision,
    changeType: tipo,
    reason: motivo,
    hasKaraokeSuffix: hasK,
  );

  if (!changedPres) {
    return make('SE_QUEDA', '', 'proteccion_colaboracion', a0, t0);
  }
  if (changedPres) {
    if (t0.isNotEmpty &&
        foldTitleV3(t0).isNotEmpty &&
        foldTitleV3(tit2) != foldTitleV3(t0) &&
        foldTitleV3(tit2) != foldTitleV3(_cleanAllowedJunk(t0))) {
      return make('SE_QUEDA', '', 'proteccion_colaboracion', a0, t0);
    }
    final bool junkOnly =
        t0.isNotEmpty &&
        tit2 != t0 &&
        foldTitleV3(tit2) == foldTitleV3(_cleanAllowedJunk(t0)) &&
        foldTitleV3(tit2) != foldTitleV3(t0);
    String mot;
    if (junkOnly && !_soloCaso(tit2, t0)) {
      mot = 'proteccion_colaboracion_basura';
    } else if ((_soloCaso(art2, a0) || art2 == a0) &&
        (_soloCaso(tit2, t0) ||
            tit2 == t0 ||
            (t0.isNotEmpty && foldTitleV3(tit2) == foldTitleV3(t0)))) {
      mot = 'solo_mayusculas';
    } else {
      mot = junkOnly
          ? 'proteccion_colaboracion_basura'
          : 'proteccion_colaboracion';
    }
    return make('CAMBIA', 'solo_mostrar', mot, art2, tit2);
  }
  return make('SE_QUEDA', '', 'proteccion_colaboracion', a0, t0);
}
