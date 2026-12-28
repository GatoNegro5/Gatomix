// LRCLIB como ultimo recurso de letras (orden de Gabriel 2026-12-26 18:25;
// spec_letras_auto.md, seccion "LRCLIB automatico").
//
// Cascada: 1) letra local (.lrc junto al audio, espejo, .desfase.lrc o tag
// SYLT/USLT) -> 2) letra generada en local (Whisper, solo escritorio) ->
// 3) LRCLIB, en las 4 plataformas, solo si sigue sin letra.
//
// Reglas: artista Y titulo normalizados iguales (exactos) y duracion +-2 s;
// solo syncedLyrics; marcadores de version iguales entre el archivo y el
// resultado; si mas de un texto sincronizado distinto pasa, ambiguo -> sin
// letra. Nunca para un _K ni dentro de carpetas Mix. Timeout 5 s por
// peticion; sin red, HTTP distinto de 200 o sin resultado: sin letra, sin
// error visible. Lo encontrado se guarda en <libraryCacheRoot>/lrclib (fuera
// de ReGenial) y la letra se coloca donde ya la lee el reproductor
// (lrcReadFile): junto al audio fuera de la biblioteca, espejo dentro.
import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter/foundation.dart' show visibleForTesting;

import '../audio_path.dart' show isKaraokeAudioPath;
import '../edition/app_edition.dart';
import '../library_guard.dart';
import '../lyric_files.dart' show lrcPathForAudio;
import '../lyric_match.dart';
import '../../services/id3_title_artist.dart' show loadId3TitleArtist;

/// Fuente de la letra de una pista.
enum LyricSource { local, lrclib, ninguna }

/// User-Agent pedido para LRCLIB.
const String kLrclibUserAgent =
    'GatoMix/3.2.84 (https://github.com/GatoNegro5/Gatomix)';

/// Android y iPhone no tienen motor de voz para verificar una letra de
/// LRCLIB (ajuste de Lab 2026-12-26 18:40). Por eso la consulta en vivo a
/// LRCLIB en movil queda DESACTIVADA (false): el movil solo usa las .lrc ya
/// verificadas en el escritorio que le llegan desde la laptop. En true, el
/// movil volveria a consultar LRCLIB sin verificar.
const bool kLrclibLiveQueryOnMobile = false;

/// Apagado hasta APLICABLE de Lab (comprobación de texto contra Whisper turbo).
/// Con false, [lrclibFallbackIfMissing] no consulta la red ni usa su caché en
/// ninguna plataforma: la canción queda sin letra de LRCLIB. La constante
/// móvil [kLrclibLiveQueryOnMobile] se mantiene.
const bool kLrclibEnabled = false;

/// Solo pruebas: fuerza el valor de [kLrclibEnabled] para seguir probando el
/// matching y la búsqueda. Null = usar [kLrclibEnabled] (producción).
@visibleForTesting
bool? debugLrclibEnabled;

/// Solo pruebas: fuerza la edicion para validar la compuerta web de LRCLIB.
/// Null = usar [AppEdition.current] (produccion).
@visibleForTesting
AppEdition? debugLrclibEdition;

/// Timeout por peticion.
const Duration kLrclibTimeout = Duration(seconds: 5);

/// Respuesta HTTP minima (inyectable en pruebas).
class LrclibResponse {
  final int status;
  final String body;
  const LrclibResponse(this.status, this.body);
}

typedef LrclibHttpGet =
    Future<LrclibResponse> Function(Uri uri, Map<String, String> headers);

/// Resultado de la busqueda.
class LrclibOutcome {
  final LyricSource source;

  /// Ruta del .lrc legible (existente o escrito). Null si no hay letra.
  final String? lrcPath;

  /// true si esta llamada escribio la letra (el reproductor debe releer).
  final bool wrote;

  /// Motivo corto para registro (nunca se muestra al usuario).
  final String detail;

  const LrclibOutcome(this.source, this.lrcPath, this.wrote, this.detail);
}

// ------------------------------------------------------------ elegibilidad

final RegExp _mixFolder = RegExp(r'^mix(\s*\d+)?$', caseSensitive: false);

/// Cierto si alguna carpeta de [audioPath] es "Mix" o "Mix N" (p. ej.
/// ReGenial\Mix o Music\Mix 2). Ahi nunca se busca letra.
bool lyricPathInMixFolder(String audioPath) {
  final List<String> parts = audioPath.replaceAll('\\', '/').split('/');
  if (parts.isNotEmpty) parts.removeLast();
  return parts.any((String s) => _mixFolder.hasMatch(s.trim()));
}

/// _K (karaoke) o carpeta Mix: nunca letra de LRCLIB.
bool lrclibExcludedPath(String audioPath) =>
    isKaraokeAudioPath(audioPath) || lyricPathInMixFolder(audioPath);

// ------------------------------------------------------------ normalizacion

const Map<String, String> _fold = <String, String>{
  'á': 'a',
  'é': 'e',
  'í': 'i',
  'ó': 'o',
  'ú': 'u',
  'ü': 'u',
  'ñ': 'n',
  'à': 'a',
  'è': 'e',
  'ì': 'i',
  'ò': 'o',
  'ù': 'u',
  'â': 'a',
  'ê': 'e',
  'î': 'i',
  'ô': 'o',
  'û': 'u',
  'ä': 'a',
  'ë': 'e',
  'ï': 'i',
  'ö': 'o',
  'ç': 'c',
};

final RegExp _junk = RegExp(
  r'\b(official\s+(music\s+)?video|video\s+oficial|official\s+audio|'
  r'lyrics?|letra|hd|hq|spotify|deezer|audio|video|visualizer|'
  r'\d+\s*kbps)\b',
  caseSensitive: false,
);

/// Normalizacion del spec: minusculas, sin acentos (ñ→n), sin parentesis ni
/// corchetes, corte desde feat/ft/featuring, sin basura, solo [a-z0-9] y
/// espacios colapsados.
String lrclibNorm(String s) {
  var t = s.toLowerCase();
  _fold.forEach((String k, String v) => t = t.replaceAll(k, v));
  t = t.replaceAll(RegExp(r'\([^)]*\)|\[[^\]]*\]'), ' ');
  t = t.replaceAll(RegExp(r'\b(feat|ft|featuring)\b.*$'), ' ');
  t = t.replaceAll(_junk, ' ');
  t = t.replaceAll(RegExp(r'[^a-z0-9]+'), ' ').trim();
  return t;
}

/// Marcadores de version presentes en [raw].
Set<String> lrclibVersionMarks(String raw) {
  var t = raw.toLowerCase();
  _fold.forEach((String k, String v) => t = t.replaceAll(k, v));
  t = t.replaceAll(RegExp(r'[^a-z0-9]+'), ' ');
  final Set<String> tok = t
      .split(' ')
      .where((String s) => s.isNotEmpty)
      .toSet();
  final String padded = ' ' + t + ' ';
  final Set<String> m = <String>{};
  if (tok.contains('karaoke')) m.add('karaoke');
  if (tok.contains('live') ||
      tok.contains('concierto') ||
      padded.contains(' en vivo ') ||
      padded.contains(' in concert ')) {
    m.add('live');
  }
  if (tok.contains('cover')) m.add('cover');
  if (tok.contains('remix') || tok.contains('rmx')) m.add('remix');
  if (tok.contains('acustico') ||
      tok.contains('acoustic') ||
      tok.contains('unplugged')) {
    m.add('acoustic');
  }
  if (tok.contains('instrumental') || tok.contains('playback')) {
    m.add('instrumental');
  }
  return m;
}

bool _sameSet(Set<String> a, Set<String> b) =>
    a.length == b.length && a.containsAll(b);

/// Texto sincronizado unico que pasa todas las condiciones, o null (sin
/// letra o ambiguo).
String? lrclibPickSynced({
  required String artist,
  required String title,
  required String fileMarksText,
  required int durationSec,
  required List<Map<String, dynamic>> rows,
}) {
  final String na = lrclibNorm(artist);
  final String nt = lrclibNorm(title);
  if (na.isEmpty || nt.isEmpty || durationSec <= 0) return null;
  final Set<String> fileMarks = lrclibVersionMarks(fileMarksText);
  final Set<String> texts = <String>{};
  for (final Map<String, dynamic> row in rows) {
    if (row['instrumental'] == true) continue;
    final String ra = row['artistName']?.toString() ?? '';
    final String rt = row['trackName']?.toString() ?? '';
    if (lrclibNorm(ra) != na || lrclibNorm(rt) != nt) continue;
    final num? d = row['duration'] is num ? row['duration'] as num : null;
    if (d == null || d <= 0) continue;
    if ((d - durationSec).abs() > kLyricDurationTolSec) continue;
    final String marksText =
        rt +
        ' ' +
        (row['albumName']?.toString() ?? '') +
        ' ' +
        (row['name']?.toString() ?? '');
    if (!_sameSet(fileMarks, lrclibVersionMarks(marksText))) continue;
    final String synced = row['syncedLyrics']?.toString() ?? '';
    if (synced.trim().isEmpty) continue;
    if (!RegExp(r'\[\d{1,3}:\d{2}').hasMatch(synced)) continue;
    texts.add(synced.trim());
  }
  if (texts.length != 1) return null;
  return texts.first;
}

// ------------------------------------------------------------ tags SYLT/USLT

int _synchsafe(List<int> b, int o) =>
    (b[o] << 21) | (b[o + 1] << 14) | (b[o + 2] << 7) | b[o + 3];

/// Cierto si el bloque ID3v2 [b] trae letra embebida (SYLT o USLT; en v2.2
/// SLT o ULT) con contenido.
bool id3BytesHaveLyrics(List<int> b) {
  if (b.length < 10 || b[0] != 0x49 || b[1] != 0x44 || b[2] != 0x33) {
    return false;
  }
  final int ver = b[3];
  final int end = (10 + _synchsafe(b, 6)).clamp(0, b.length);
  int p = 10;
  final bool v2 = ver == 2;
  final int idLen = v2 ? 3 : 4;
  final int headLen = v2 ? 6 : 10;
  while (p + headLen <= end) {
    if (b[p] == 0) break;
    final String id = latin1.decode(b.sublist(p, p + idLen));
    int size;
    if (v2) {
      size = (b[p + 3] << 16) | (b[p + 4] << 8) | b[p + 5];
    } else if (ver == 4) {
      size = _synchsafe(b, p + 4);
    } else {
      size = (b[p + 4] << 24) | (b[p + 5] << 16) | (b[p + 6] << 8) | b[p + 7];
    }
    if (size <= 0) break;
    if ((id == 'USLT' || id == 'SYLT' || id == 'ULT' || id == 'SLT') &&
        size > 5) {
      return true;
    }
    p += headLen + size;
  }
  return false;
}

/// Letra embebida en el archivo del usuario (ID3 SYLT/USLT). Solo lectura.
Future<bool> audioHasEmbeddedLyrics(String audioPath) async {
  RandomAccessFile? raf;
  try {
    final File f = File(audioPath);
    if (!await f.exists()) return false;
    raf = await f.open();
    final List<int> head = await raf.read(10);
    if (head.length < 10 ||
        head[0] != 0x49 ||
        head[1] != 0x44 ||
        head[2] != 0x33) {
      return false;
    }
    final int size = _synchsafe(head, 6);
    if (size <= 0 || size > 8 * 1024 * 1024) return false;
    final List<int> body = await raf.read(size);
    return id3BytesHaveLyrics(<int>[...head, ...body]);
  } catch (_) {
    return false;
  } finally {
    try {
      await raf?.close();
    } catch (_) {}
  }
}

// ------------------------------------------------------------ cache

String lrclibCacheDir() =>
    libraryCacheRoot() + Platform.pathSeparator + 'lrclib';

String _cacheKey(String audioPath) {
  final String p = audioPath.replaceAll('\\', '/').toLowerCase();
  // FNV-1a de 32 bits x2 (sin dependencias).
  int h1 = 0x811c9dc5;
  int h2 = 0x01000193;
  for (final int c in utf8.encode(p)) {
    h1 = ((h1 ^ c) * 0x01000193) & 0xFFFFFFFF;
    h2 = ((h2 ^ c) * 0x5bd1e995) & 0xFFFFFFFF;
  }
  return h1.toRadixString(16).padLeft(8, '0') +
      h2.toRadixString(16).padLeft(8, '0');
}

File _cacheFile(String audioPath) => File(
  lrclibCacheDir() + Platform.pathSeparator + _cacheKey(audioPath) + '.json',
);

Future<Map<String, dynamic>?> _cacheRead(String audioPath) async {
  try {
    final File f = _cacheFile(audioPath);
    if (!f.existsSync()) return null;
    final dynamic j = jsonDecode(await f.readAsString());
    if (j is! Map) return null;
    final Map<String, dynamic> m = Map<String, dynamic>.from(j);
    // Colision de hash: solo vale si es la misma ruta.
    final String a = (m['path']?.toString() ?? '')
        .replaceAll('\\', '/')
        .toLowerCase();
    if (a != audioPath.replaceAll('\\', '/').toLowerCase()) return null;
    return m;
  } catch (_) {
    return null;
  }
}

Future<void> _cacheWrite(String audioPath, Map<String, dynamic> data) async {
  try {
    final Directory d = Directory(lrclibCacheDir());
    if (!d.existsSync()) d.createSync(recursive: true);
    final File f = _cacheFile(audioPath);
    final File tmp = File(f.path + '.part');
    await tmp.writeAsString(jsonEncode(data), flush: true);
    if (f.existsSync()) f.deleteSync();
    await tmp.rename(f.path);
  } catch (_) {}
}

// ------------------------------------------------------------ HTTP real

Future<LrclibResponse> lrclibHttpGetReal(
  Uri uri,
  Map<String, String> headers,
) async {
  final HttpClient c = HttpClient()..connectionTimeout = kLrclibTimeout;
  try {
    final HttpClientRequest req = await c.getUrl(uri).timeout(kLrclibTimeout);
    headers.forEach(req.headers.set);
    final HttpClientResponse res = await req.close().timeout(kLrclibTimeout);
    final String body = await res
        .transform(utf8.decoder)
        .join()
        .timeout(kLrclibTimeout);
    return LrclibResponse(res.statusCode, body);
  } finally {
    c.close(force: true);
  }
}

/// Solo pruebas: cliente falso. Sin el, bajo flutter test no hay red.
@visibleForTesting
LrclibHttpGet? debugLrclibHttpGet;

// ------------------------------------------------------------ principal

final Map<String, Future<LrclibOutcome>> _inFlight =
    <String, Future<LrclibOutcome>>{};

const LrclibOutcome _none = LrclibOutcome(LyricSource.ninguna, null, false, '');

/// Ultimo recurso: si [audioPath] sigue sin letra local (ni embebida) y no
/// es _K ni esta en carpeta Mix, busca en LRCLIB y, si hay una sola letra
/// sincronizada segura, la guarda donde la lee el reproductor.
/// Nunca lanza.
Future<LrclibOutcome> lrclibFallbackIfMissing(
  String audioPath, {
  String? lrcPath,
  required Future<int> Function(String audioPath) durationMs,
  bool Function()? shouldRun,
  bool allowLiveQuery = true,
  Future<bool> Function(String audioPath, String lrcText)? acceptBeforeWrite,
}) {
  final String k = audioPath.replaceAll('\\', '/').toLowerCase();
  final Future<LrclibOutcome>? running = _inFlight[k];
  if (running != null) return running;
  final Future<LrclibOutcome> f =
      _fallback(
        audioPath,
        lrcPath: lrcPath,
        durationMs: durationMs,
        shouldRun: shouldRun,
        allowLiveQuery: allowLiveQuery,
        acceptBeforeWrite: acceptBeforeWrite,
      ).catchError(
        (Object e) => LrclibOutcome(LyricSource.ninguna, null, false, '$e'),
      );
  _inFlight[k] = f;
  f.whenComplete(() => _inFlight.remove(k));
  return f;
}

Future<LyricSource> _existingSource(String audioPath) async {
  final Map<String, dynamic>? c = await _cacheRead(audioPath);
  return c != null && c['source'] == 'lrclib'
      ? LyricSource.lrclib
      : LyricSource.local;
}

Future<LrclibOutcome> _fallback(
  String audioPath, {
  String? lrcPath,
  required Future<int> Function(String audioPath) durationMs,
  bool Function()? shouldRun,
  bool allowLiveQuery = true,
  Future<bool> Function(String audioPath, String lrcText)? acceptBeforeWrite,
}) async {
  if (!(debugLrclibEdition ?? AppEdition.current).allowWebLyricsCascade) {
    return const LrclibOutcome(
      LyricSource.ninguna,
      null,
      false,
      'edicion sin cascada web',
    );
  }
  // LRCLIB apagado (kLrclibEnabled=false): ni red ni caché, en ninguna
  // plataforma. Solo las pruebas lo encienden con debugLrclibEnabled.
  if (!(debugLrclibEnabled ?? kLrclibEnabled)) {
    return const LrclibOutcome(
      LyricSource.ninguna,
      null,
      false,
      'lrclib apagado',
    );
  }
  if (lrclibExcludedPath(audioPath)) {
    return const LrclibOutcome(LyricSource.ninguna, null, false, 'excluida');
  }
  if (!File(audioPath).existsSync()) return _none;
  final String lrc = lrcPath ?? lrcPathForAudio(audioPath);
  final File have = lrcReadFile(audioPath, lrc);
  if (have.existsSync()) {
    return LrclibOutcome(
      await _existingSource(audioPath),
      have.path,
      false,
      'ya tenia letra',
    );
  }
  if (await audioHasEmbeddedLyrics(audioPath)) {
    return const LrclibOutcome(LyricSource.local, null, false, 'tag');
  }
  // Movil sin consulta en vivo: solo vale la .lrc que ya llego verificada.
  if (!allowLiveQuery) {
    return const LrclibOutcome(
      LyricSource.ninguna,
      null,
      false,
      'movil sin consulta en vivo',
    );
  }
  Future<bool> accepted(String text) async {
    if (acceptBeforeWrite == null) return true;
    try {
      return await acceptBeforeWrite(audioPath, text);
    } catch (_) {
      return false;
    }
  }

  // Cache: lo encontrado se reutiliza sin repetir la consulta; un "sin
  // resultado" confirmado tampoco se vuelve a pedir.
  final Map<String, dynamic>? cached = await _cacheRead(audioPath);
  if (cached != null) {
    final String text = cached['lrc']?.toString() ?? '';
    if (cached['source'] == 'lrclib' && text.trim().isNotEmpty) {
      if (!(shouldRun?.call() ?? true)) return _none;
      if (!await accepted(text)) {
        return const LrclibOutcome(
          LyricSource.ninguna,
          null,
          false,
          'no calza con la voz',
        );
      }
      final String? w = _place(audioPath, lrc, text);
      return LrclibOutcome(
        w == null ? LyricSource.ninguna : LyricSource.lrclib,
        w,
        w != null,
        'cache',
      );
    }
    if (cached['source'] == 'ninguna') {
      return const LrclibOutcome(LyricSource.ninguna, null, false, 'cache');
    }
  }

  final LrclibHttpGet? get =
      debugLrclibHttpGet ??
      (Platform.environment.containsKey('FLUTTER_TEST')
          ? null
          : lrclibHttpGetReal);
  if (get == null) return _none;

  final id3 = await loadId3TitleArtist(audioPath);
  final LyricIdentity id = lyricIdentity(
    path: audioPath,
    id3Artist: id3.artist,
    id3Title: id3.title,
    id3Album: id3.album,
    durationSec: 0,
  );
  int ms = 0;
  try {
    ms = await durationMs(audioPath);
  } catch (_) {
    ms = 0;
  }
  final int dur = (ms / 1000).round();
  if (dur <= 0 || id.artist.trim().isEmpty || id.title.trim().isEmpty) {
    return const LrclibOutcome(LyricSource.ninguna, null, false, 'sin datos');
  }
  final String stem = audioPath.replaceAll('\\', '/').split('/').last;
  final String marksText =
      stem + ' ' + id3.artist + ' ' + id3.title + ' ' + id3.album;
  final Map<String, String> headers = <String, String>{
    'User-Agent': kLrclibUserAgent,
    'Accept': 'application/json',
  };
  final LyricIdentity q = LyricIdentity(
    artist: id.artist,
    title: id.title,
    album: id.album,
    durationSec: dur,
  );

  String? pickOf(List<Map<String, dynamic>> rows) => lrclibPickSynced(
    artist: id.artist,
    title: id.title,
    fileMarksText: marksText,
    durationSec: dur,
    rows: rows,
  );

  final List<Map<String, dynamic>> rows = <Map<String, dynamic>>[];
  bool definitive = true;
  bool answered = false;

  Future<LrclibResponse?> fetch(Uri u) async {
    try {
      return await get(u, headers).timeout(kLrclibTimeout);
    } catch (_) {
      return null;
    }
  }

  final LrclibResponse? g = await fetch(lrclibGetUri(q, withAlbum: false));
  if (g == null || g.status == 429 || g.status >= 500) {
    definitive = false;
  } else if (g.status == 200) {
    answered = true;
    try {
      final dynamic j = jsonDecode(g.body);
      if (j is Map) rows.add(Map<String, dynamic>.from(j));
    } catch (_) {}
  } else if (g.status == 404) {
    answered = true;
  }
  String? pick = pickOf(rows);
  if (pick == null && definitive) {
    final LrclibResponse? s = await fetch(lrclibSearchUri(q));
    if (s == null || s.status == 429 || s.status >= 500) {
      definitive = false;
    } else if (s.status == 200) {
      answered = true;
      try {
        final dynamic j = jsonDecode(s.body);
        if (j is List) {
          for (final dynamic e in j) {
            if (e is Map) rows.add(Map<String, dynamic>.from(e));
          }
        }
      } catch (_) {}
    } else if (s.status == 404) {
      answered = true;
    }
    pick = pickOf(rows);
  }

  if (pick == null) {
    if (definitive && answered) {
      await _cacheWrite(audioPath, <String, dynamic>{
        'path': audioPath,
        'source': 'ninguna',
      });
    }
    return const LrclibOutcome(LyricSource.ninguna, null, false, 'sin letra');
  }
  await _cacheWrite(audioPath, <String, dynamic>{
    'path': audioPath,
    'source': 'lrclib',
    'lrc': pick,
  });
  if (!(shouldRun?.call() ?? true)) {
    return const LrclibOutcome(LyricSource.lrclib, null, false, 'pista cambio');
  }
  if (!await accepted(pick)) {
    return const LrclibOutcome(
      LyricSource.ninguna,
      null,
      false,
      'no calza con la voz',
    );
  }
  final String? w = _place(audioPath, lrc, pick);
  return LrclibOutcome(
    w == null ? LyricSource.ninguna : LyricSource.lrclib,
    w,
    w != null,
    w == null ? 'no se pudo guardar' : 'lrclib',
  );
}

/// Escribe la letra solo si no existe ninguna (nunca pisa). En la
/// biblioteca protegida va al espejo (lrcWriteFile).
String? _place(String audioPath, String lrc, String text) {
  try {
    if (lrcReadFile(audioPath, lrc).existsSync()) return null;
    final File out = lrcWriteFile(audioPath, lrc);
    if (out.existsSync()) return null;
    out.parent.createSync(recursive: true);
    final File tmp = File(out.path + '.lrclib.part');
    tmp.writeAsStringSync(
      text.endsWith('\n') ? text : text + '\n',
      flush: true,
    );
    if (out.existsSync()) {
      tmp.deleteSync();
      return null;
    }
    tmp.renameSync(out.path);
    return out.path;
  } catch (_) {
    return null;
  }
}
