import 'dart:convert';
import 'dart:io';
import 'dart:math' as math;

import '../audio_path.dart';
import '../lrc_timeline.dart';
import 'vocal_activity_cache.dart';

/// Tramo de actividad vocal [startMs, endMs] (en ms, ya con margen de seguridad).
class VocalSpan {
  final int startMs;
  final int endMs;

  const VocalSpan(this.startMs, this.endMs);
}

enum LyricVocalSource { wordsJson, lrc, vad }

/// Márgenes de seguridad documentados:
/// - `.gmx_words.json` (palabras con inicio y fin reales): ±250 / +350 ms para
///   cubrir ataques vocales y colas de consonantes/reverberación.
/// - `.lrc` (solo inicio de línea): -400 / +600 ms porque el sello puede tener
///   un pequeño desfase (±0,3–0,5 s) y el cantante sostiene la nota final.
const int kWordsMarginBeforeMs = 250;
const int kWordsMarginAfterMs = 350;
const int kLrcMarginBeforeMs = 400;
const int kLrcMarginAfterMs = 600;

/// Estimación de duración de una línea `.lrc` cuando no hay fin explícito:
/// 75 ms por carácter, acotada a [1,8 s, 4,2 s] y siempre cortada por el inicio
/// de la siguiente marca temporal (verso o línea vacía de cierre).
const int kLrcMsPerChar = 75;
const int kLrcMinLineDurMs = 1800;
const int kLrcMaxLineDurMs = 4200;

/// Tolerancia para descartar letras cuyos sellos exceden la duración real del
/// audio (`past_audio`).
const int kLyricPastAudioToleranceMs = 5000;

/// Piso por defecto del cue de entrada (15 s). Solo se baja de aquí cuando la
/// primera voz real de la entrante empieza antes de este umbral.
const int kLyricIncomingFloorMs = 15000;

/// Mapa offline de tramos vocales derivado de `.gmx_words.json` o `.lrc`.
class LyricVocalMap {
  final LyricVocalSource source;
  final int firstVocalMs;
  final int lastVocalMs;
  final int marginBeforeMs;
  final int marginAfterMs;
  final List<VocalSpan> spans;

  const LyricVocalMap({
    required this.source,
    required this.firstVocalMs,
    required this.lastVocalMs,
    required this.marginBeforeMs,
    required this.marginAfterMs,
    required this.spans,
  });

  /// Inicio seguro de la primera voz (descontando el margen previo).
  int get safeFirstVocalMs => math.max(0, firstVocalMs - marginBeforeMs);

  /// Valida que la letra corresponda a un audio de duración [durationMs].
  /// Si [durationMs] <= 0 (aún no medida), basta con tener tramos válidos.
  bool isValidFor(int durationMs) {
    if (source == LyricVocalSource.vad) {
      if (spans.isEmpty) return true;
      if (durationMs > 0 && lastVocalMs > durationMs + kLyricPastAudioToleranceMs) {
        return false;
      }
      return true;
    }
    if (spans.isEmpty) return false;
    if (durationMs > 0) {
      if (firstVocalMs >= durationMs) return false;
      if (lastVocalMs > durationMs + kLyricPastAudioToleranceMs) return false;
    }
    return true;
  }

  /// Milisegundos totales con actividad vocal dentro de [startMs, endMs].
  int vocalMsInWindow(int startMs, int endMs) {
    if (endMs <= startMs || spans.isEmpty) return 0;
    var total = 0;
    for (final VocalSpan s in spans) {
      if (s.endMs <= startMs) continue;
      if (s.startMs >= endMs) break;
      final int a = s.startMs > startMs ? s.startMs : startMs;
      final int b = s.endMs < endMs ? s.endMs : endMs;
      if (b > a) total += b - a;
    }
    return total;
  }

  /// Fracción [0.0, 1.0] de [startMs, endMs] ocupada por voz.
  double vocalDensityInWindow(int startMs, int endMs) {
    final int len = endMs - startMs;
    if (len <= 0) return 0;
    return vocalMsInWindow(startMs, endMs) / len;
  }

  /// Parsea `{dur, words: [[startSec, endSec, word], ...]}` de `.gmx_words.json`.
  static LyricVocalMap? parseWordsJson(String raw) {
    try {
      final dynamic decoded = jsonDecode(raw);
      final dynamic list = decoded is Map ? decoded['words'] : decoded;
      if (list is! List || list.isEmpty) return null;

      final List<VocalSpan> expanded = <VocalSpan>[];
      var validWords = 0;
      var firstMs = 1 << 62;
      var lastMs = -1;
      final Set<int> annotations = _nonVocalAnnotationIndexes(list);

      for (var idx = 0; idx < list.length; idx++) {
        if (annotations.contains(idx)) continue;
        final dynamic entry = list[idx];
        if (entry is! List || entry.length < 3) continue;
        final dynamic s0 = entry[0];
        final dynamic s1 = entry[1];
        if (s0 is! num || s1 is! num) continue;
        final String word = '${entry[2]}'.trim();
        if (word.isEmpty || !_hasAlnum.hasMatch(word)) continue;

        final int startMs = (s0 * 1000).round();
        if (startMs < 0) continue;
        final int rawEnd = (s1 * 1000).round();
        final int endMs = rawEnd > startMs ? rawEnd : startMs + 250;

        validWords++;
        if (startMs < firstMs) firstMs = startMs;
        if (startMs > lastMs) lastMs = startMs;

        expanded.add(
          VocalSpan(
            math.max(0, startMs - kWordsMarginBeforeMs),
            endMs + kWordsMarginAfterMs,
          ),
        );
      }
      if (validWords < 3 || expanded.isEmpty) return null;
      return LyricVocalMap(
        source: LyricVocalSource.wordsJson,
        firstVocalMs: firstMs,
        lastVocalMs: lastMs,
        marginBeforeMs: kWordsMarginBeforeMs,
        marginAfterMs: kWordsMarginAfterMs,
        spans: _mergeSpans(expanded),
      );
    } catch (_) {
      return null;
    }
  }

  /// Parsea un archivo `.lrc` sincronizado. Devuelve null si es texto plano,
  /// instrumental o no tiene al menos 2 versos con tiempo.
  static LyricVocalMap? parseLrc(String raw) {
    if (raw.trim().isEmpty || lrcIsPlain(raw)) return null;

    final List<_LrcEvent> events = <_LrcEvent>[];
    for (final String line in raw.split('\n')) {
      if (line.contains('[gmx_')) continue;
      final List<RegExpMatch> matches = _lrcStampRe.allMatches(line).toList();
      if (matches.isEmpty) continue;
      final String text = line.replaceAll(_anyTagRe, '').trim();
      final bool sung = _isSungText(text);
      for (final RegExpMatch m in matches) {
        final int ms = _stampMs(m);
        if (ms < 0) continue;
        events.add(_LrcEvent(ms, sung ? text : '', sung));
      }
    }
    if (events.isEmpty) return null;
    events.sort((a, b) {
      final int c = a.ms.compareTo(b.ms);
      if (c != 0) return c;
      // Si coinciden en el mismo ms, el verso cantado va antes del cierre vacío.
      return (b.sung ? 1 : 0) - (a.sung ? 1 : 0);
    });

    final List<VocalSpan> expanded = <VocalSpan>[];
    var sungCount = 0;
    var firstMs = 1 << 62;
    var lastMs = -1;

    for (var i = 0; i < events.length; i++) {
      final _LrcEvent e = events[i];
      if (!e.sung) continue;
      sungCount++;
      if (e.ms < firstMs) firstMs = e.ms;
      if (e.ms > lastMs) lastMs = e.ms;

      final int estDur = (e.text.length * kLrcMsPerChar).clamp(
        kLrcMinLineDurMs,
        kLrcMaxLineDurMs,
      );
      int? nextMs;
      for (var j = i + 1; j < events.length; j++) {
        if (events[j].ms > e.ms) {
          nextMs = events[j].ms;
          break;
        }
      }
      final int rawEnd = nextMs != null
          ? math.min(e.ms + estDur, nextMs)
          : e.ms + estDur;
      final int endMs = rawEnd > e.ms ? rawEnd : e.ms + 500;
      expanded.add(
        VocalSpan(
          math.max(0, e.ms - kLrcMarginBeforeMs),
          endMs + kLrcMarginAfterMs,
        ),
      );
    }

    if (sungCount < 2 || expanded.isEmpty) return null;
    return LyricVocalMap(
      source: LyricVocalSource.lrc,
      firstVocalMs: firstMs,
      lastVocalMs: lastMs,
      marginBeforeMs: kLrcMarginBeforeMs,
      marginAfterMs: kLrcMarginAfterMs,
      spans: _mergeSpans(expanded),
    );
  }
}

class _LrcEvent {
  final int ms;
  final String text;
  final bool sung;
  const _LrcEvent(this.ms, this.text, this.sung);
}

final RegExp _lrcStampRe = RegExp(r'\[(\d{1,3}):(\d{2})\.(\d{2,3})\]');
final RegExp _anyTagRe = RegExp(r'\[[^\]]*\]');
final RegExp _hasAlnum = RegExp(r'[A-Za-z0-9áéíóúÁÉÍÓÚñÑüÜ]');

/// 3.2.83 (decision de Gabriel 2026-12-24): anotaciones NO cantadas que whisper
/// escribe en los archivos de palabras (p. ej. " (upbeat", "[Música]", "PLAYING]").
/// Lista blanca explicita: solo estos descriptores se descartan; la letra
/// cantada entre parentesis ("( Gloria )", "(Sin el amor)", "(hello)") se
/// conserva. Las palabras sueltas sin parentesis ni corchetes ("solo",
/// "silencio", "crowd") nunca se tocan porque pueden ser letra cantada.
const Set<String> _kNonVocalDescriptors = <String>{
  'upbeat',
  'futuristic',
  'música',
  'music',
  'aplausos',
  'applause',
  'gasps',
  'blank_audio',
  'playing',
  'car engine rumbling',
  'risas',
  'risa',
  'laughing',
  'crowd',
  'audience',
  'breathing',
  'whooshing',
  'screaming',
  'chanting',
  'speaking',
  'silencio',
  'instrumental',
  'solo',
  'cantan',
};

/// Maximo de tokens siguientes en los que se busca el cierre de una anotacion.
const int _kAnnotationLookahead = 4;

final RegExp _kAnnotationOpenRe = RegExp(r'[\(\[]');
final RegExp _kAnnotationCloseRe = RegExp(r'[\)\]]');
final RegExp _kAnnotationBracketsRe = RegExp(r'[\(\)\[\]]');

String _annotationCore(String token) => token
    .toLowerCase()
    .replaceAll(_kAnnotationBracketsRe, ' ')
    .split(RegExp(r'\s+'))
    .where((String s) => s.isNotEmpty)
    .join(' ');

String? _annotationTokenAt(List<dynamic> list, int i) {
  if (i < 0 || i >= list.length) return null;
  final dynamic e = list[i];
  if (e is! List || e.length < 3) return null;
  return '${e[2]}'.trim();
}

/// Indices de [list] que son anotaciones no vocales de whisper.
Set<int> _nonVocalAnnotationIndexes(List<dynamic> list) {
  final Set<int> drop = <int>{};
  final int n = list.length;
  for (var i = 0; i < n; i++) {
    final String? w = _annotationTokenAt(list, i);
    if (w == null || w.isEmpty) continue;
    final RegExpMatch? open = _kAnnotationOpenRe.firstMatch(w);
    if (open != null) {
      final bool closedHere =
          _kAnnotationCloseRe.firstMatch(w.substring(open.end)) != null;
      if (closedHere) {
        // Anotacion completa en un token: "[Música]", "(screaming)".
        if (_kNonVocalDescriptors.contains(_annotationCore(w))) drop.add(i);
        continue;
      }
      // Abre sin cerrar: buscar el cierre en los 4 tokens siguientes.
      var closeAt = -1;
      for (var k = i + 1; k < n && k <= i + _kAnnotationLookahead; k++) {
        final String? wk = _annotationTokenAt(list, k);
        if (wk == null) continue;
        if (_kAnnotationCloseRe.hasMatch(wk)) {
          closeAt = k;
          break;
        }
        if (_kAnnotationOpenRe.hasMatch(wk)) break;
      }
      if (closeAt > i) {
        final String joined = <String>[
          for (var k = i; k <= closeAt; k++) _annotationTokenAt(list, k) ?? '',
        ].join(' ');
        if (_kNonVocalDescriptors.contains(_annotationCore(joined))) {
          for (var k = i; k <= closeAt; k++) {
            drop.add(k);
          }
          i = closeAt;
        }
        continue;
      }
      // Sin cierre ("(upbeat"): descartar solo este token si es descriptor.
      if (_kNonVocalDescriptors.contains(_annotationCore(w))) drop.add(i);
      continue;
    }
    // Cierre sin apertura en el mismo token ("PLAYING]"): solo si es descriptor.
    if (_kAnnotationCloseRe.hasMatch(w) &&
        _kNonVocalDescriptors.contains(_annotationCore(w))) {
      drop.add(i);
    }
  }
  return drop;
}

int _stampMs(RegExpMatch m) {
  final int min = int.parse(m.group(1)!);
  final int sec = int.parse(m.group(2)!);
  final String fracStr = m.group(3)!;
  final int frac = fracStr.length == 2
      ? int.parse(fracStr) * 10
      : int.parse(fracStr);
  return (min * 60 + sec) * 1000 + frac;
}

bool _isSungText(String raw) {
  final String t = raw.trim();
  if (t.length < 2) return false;
  if (t.startsWith('[') || t.startsWith('(')) return false;
  final String lower = t.toLowerCase();
  if (lower.contains('♪') || lower.contains('🎵')) return false;
  if (lower.contains('instrumental') ||
      lower.contains('letra no encontrada') ||
      lower.contains('www.')) {
    return false;
  }
  return _hasAlnum.hasMatch(t);
}

List<VocalSpan> _mergeSpans(List<VocalSpan> raw) {
  if (raw.isEmpty) return const <VocalSpan>[];
  final List<VocalSpan> sorted = List<VocalSpan>.of(raw)
    ..sort((a, b) => a.startMs.compareTo(b.startMs));
  final List<VocalSpan> merged = <VocalSpan>[sorted.first];
  for (var i = 1; i < sorted.length; i++) {
    final VocalSpan cur = sorted[i];
    final VocalSpan last = merged.last;
    if (cur.startMs <= last.endMs) {
      merged[merged.length - 1] = VocalSpan(
        last.startMs,
        cur.endMs > last.endMs ? cur.endMs : last.endMs,
      );
    } else {
      merged.add(cur);
    }
  }
  return merged;
}

/// Elige dentro del 60–80 % de la saliente el downbeat de frase (de la misma
/// rejilla actual) cuya ventana `[startMs, startMs + windowMs]` tenga menos
/// letra (idealmente 0 ms). Si todas tienen voz, elige la de menor densidad
/// vocal. Desempata por cercanía a [anchorMs] y luego por el más temprano.
int? bestLyricOutgoingDownbeat({
  required List<int> phraseStartsMs,
  required LyricVocalMap lyrics,
  required int outDurationMs,
  required int windowMs,
  required int anchorMs,
  double baseFraction = 0.60,
  double topFraction = 0.80,
  double extendedTopFraction = 0.90,
  bool allowExtendTo90 = true,
}) {
  if (outDurationMs <= 0 || phraseStartsMs.isEmpty) return null;
  if (!lyrics.isValidFor(outDurationMs)) return null;

  final int lo = (outDurationMs * baseFraction).round();
  final int top = (outDurationMs * topFraction).round();
  final int win = windowMs > 0 ? windowMs : 8000;
  final int hiFit = top - win;

  List<int> candidates = <int>[
    for (final int s in phraseStartsMs)
      if (s >= lo && s <= hiFit) s,
  ];
  if (candidates.isEmpty) {
    candidates = <int>[
      for (final int s in phraseStartsMs)
        if (s >= lo && s <= top) s,
    ];
  }
  if (candidates.isEmpty) return null;

  int? best;
  var bestVocal = 1 << 62;
  var bestDist = 1 << 62;

  for (final int s in candidates) {
    final int vMs = lyrics.vocalMsInWindow(s, s + win);
    final int dist = (s - anchorMs).abs();
    if (best == null ||
        vMs < bestVocal ||
        (vMs == bestVocal &&
            (dist < bestDist || (dist == bestDist && s < best)))) {
      best = s;
      bestVocal = vMs;
      bestDist = dist;
    }
  }

  // 3.2.83 (autorizado por Gabriel): SOLO si en 60â€“80 % cantan sin pausa
  // (ningun downbeat tiene 0 ms de voz), ampliar busqueda hasta 90 %.
  if (allowExtendTo90 && bestVocal > 0 && extendedTopFraction > topFraction) {
    final int extTop = (outDurationMs * extendedTopFraction).round();
    final int extHiFit = math.min(extTop - win, outDurationMs - win - 1500);
    if (extHiFit > hiFit) {
      int? extBest;
      var extVocal = bestVocal;
      var extDist = 1 << 62;
      for (final int s in phraseStartsMs) {
        if (s <= hiFit || s > extHiFit) continue;
        final int vMs = lyrics.vocalMsInWindow(s, s + win);
        if (vMs >= extVocal) continue;
        final int dist = (s - anchorMs).abs();
        if (extBest == null ||
            vMs < extVocal ||
            (vMs == extVocal && (dist < extDist || (dist == extDist && s < extBest)))) {
          extBest = s;
          extVocal = vMs;
          extDist = dist;
        }
      }
      if (extBest != null) return extBest;
    }
  }
  return best;
}

/// Si la primera voz de la entrante empieza antes de [floorMs] (15 s), calcula
/// un cue lo bastante temprano para que la transición de [fadeMs] termine antes
/// de la voz, alineado a downbeat de frase / compás / golpe (hasta `beatMs` o
/// 0). Si la primera voz empieza en >= [floorMs] o la letra no es válida,
/// devuelve null para conservar exactamente la lógica actual.
int? earlyLyricIncomingCue({
  required LyricVocalMap lyrics,
  required int fadeMs,
  required int durationMs,
  required double bpm,
  int beatMs = 0,
  List<int> phraseStartsMs = const <int>[],
  int? currentCueMs,
  int floorMs = kLyricIncomingFloorMs,
}) {
  if (!lyrics.isValidFor(durationMs)) return null;
  if (lyrics.firstVocalMs >= floorMs) return null;

  final int safeVocal = lyrics.safeFirstVocalMs;
  final int fade = fadeMs > 0 ? fadeMs : 8000;
  final int target = safeVocal - fade;
  final int b0 = beatMs >= 0 ? beatMs : 0;

  int candidate;
  if (target <= b0) {
    candidate = b0 < safeVocal ? b0 : 0;
  } else {
    // 1) Último downbeat de frase <= target.
    int? phraseBest;
    for (final int s in phraseStartsMs) {
      if (s >= 0 && s <= target) {
        if (phraseBest == null || s > phraseBest) phraseBest = s;
      }
    }
    if (phraseBest != null) {
      candidate = phraseBest;
    } else if (bpm >= 60 && bpm <= 200) {
      // 2) Último compás (4 golpes) o golpe <= target.
      final int beatLen = (60000.0 / bpm).round();
      if (beatLen > 0) {
        final int barLen = beatLen * 4;
        final int bar = b0 + ((target - b0) ~/ barLen) * barLen;
        if (bar >= 0 && bar <= target) {
          candidate = bar;
        } else {
          final int beat = b0 + ((target - b0) ~/ beatLen) * beatLen;
          candidate = (beat >= 0 && beat <= target) ? beat : target;
        }
      } else {
        candidate = target;
      }
    } else {
      candidate = target;
    }
  }
  if (currentCueMs != null) {
    final int candVocal = lyrics.vocalMsInWindow(candidate, candidate + fade);
    final int curVocal = lyrics.vocalMsInWindow(
      currentCueMs,
      currentCueMs + fade,
    );
    if (candVocal >= curVocal) return null;
  }
  return candidate;
}

/// Caché en memoria (solo lectura en disco) del mapa vocal por pista.
/// Lee primero `<pista>.gmx_words.json` y si no existe o no sirve, `<pista>.lrc`.
class LyricVocalMemory {
  static final Map<String, LyricVocalMap?> _cache = <String, LyricVocalMap?>{};

  static LyricVocalMap? peek(String? audioPath) {
    if (audioPath == null || audioPath.isEmpty) return null;
    final String key = audioPathKey(audioPath);
    if (_cache.containsKey(key)) {
      final LyricVocalMap? cached = _cache[key];
      if (cached != null) return cached;
      // Sin letra en disco: consultar respaldo VAD (si ya estÃ¡ listo en cachÃ©).
      return VocalActivityCache.peek(audioPath);
    }
    final LyricVocalMap? loaded = _loadFromDisk(audioPath);
    _cache[key] = loaded;
    return loaded ?? VocalActivityCache.peek(audioPath);
  }

  /// Verdadero si la pista ya cuenta con letras vÃ¡lidas (.gmx_words.json o .lrc).
  static bool hasLyricsOnDisk(String? audioPath) {
    if (audioPath == null || audioPath.isEmpty) return false;
    final String key = audioPathKey(audioPath);
    if (_cache.containsKey(key)) return _cache[key] != null;
    final LyricVocalMap? loaded = _loadFromDisk(audioPath);
    _cache[key] = loaded;
    return loaded != null;
  }

  static void clear() => _cache.clear();

  static void evict(String? audioPath) {
    if (audioPath == null || audioPath.isEmpty) return;
    _cache.remove(audioPathKey(audioPath));
  }

  static LyricVocalMap? _loadFromDisk(String audioPath) {
    final String base = audioPath.replaceAll(RegExp(r'\.[^./\\]+$'), '');
    final File wordsFile = File('$base.gmx_words.json');
    if (wordsFile.existsSync()) {
      try {
        final LyricVocalMap? map = LyricVocalMap.parseWordsJson(
          wordsFile.readAsStringSync(),
        );
        if (map != null) return map;
      } catch (_) {}
    }
    final File lrcFile = File('$base.lrc');
    if (lrcFile.existsSync()) {
      try {
        return LyricVocalMap.parseLrc(lrcFile.readAsStringSync());
      } catch (_) {}
    }
    return null;
  }

  /// Permite inyectar mapas en pruebas unitarias sin tocar disco.
  static void seed(String audioPath, LyricVocalMap? map) {
    if (audioPath.isEmpty) return;
    _cache[audioPathKey(audioPath)] = map;
  }

  static void debugReset() => _cache.clear();
}
