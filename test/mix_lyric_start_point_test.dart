import 'dart:io';
import 'dart:math' as math;

import 'package:flutter_test/flutter_test.dart';
import 'package:gatomix/core/dna_mix.dart';
import 'package:gatomix/core/lyrics/lyric_vocal_map.dart';
import 'package:gatomix/core/phrase_grid.dart';

int _simultaneousClashMs(
  LyricVocalMap outLyr,
  LyricVocalMap inLyr,
  int outStart,
  int inStart,
  int fadeMs,
) {
  var clash = 0;
  const int step = 100;
  for (var t = 0; t < fadeMs; t += step) {
    final int va = outLyr.vocalMsInWindow(outStart + t, outStart + t + step);
    final int vb = inLyr.vocalMsInWindow(inStart + t, inStart + t + step);
    if (va > 0 && vb > 0) clash += math.min(va, vb);
  }
  return clash;
}

// Datos reales medidos de los 2 pares reportados por Gabriel (ReGenial):
// Par 1: Alejandro Sanz - Las Guapas -> Elton John, Dua Lipa - Cold Heart
final PhraseTrack _lasGuapasPhrase = PhraseTrack.fromJson(<String, dynamic>{
  'v': 1,
  'bpm': 120.0,
  'beat': 174,
  'dur': 207517,
  'outro': -1,
  'intro': 32174,
  'body': 0.1642,
  'p': <List<num>>[
    [174, 0.0406, 0.6445],
    [16174, 0.0709, 0.7716],
    [32174, 0.1307, 0.5020],
    [48174, 0.1672, 0.4323],
    [64174, 0.1679, 0.4241],
    [80174, 0.1413, 0.4665],
    [96174, 0.1686, 0.4210],
    [112174, 0.1612, 0.4195],
    [128174, 0.1672, 0.4297],
    [144174, 0.1666, 0.4489],
    [160174, 0.1354, 0.5018],
    [176174, 0.1721, 0.4360],
    [192174, 0.1236, 0.4221],
  ],
})!;

const String _lasGuapasLrc = '''
[00:08.98] El problema es que me encantas
[00:10.77] Pero ¿cuántos te lo han dicho?
[02:02.46] Se me olvida cuando me besas
[02:05.91] De lo que te quiero ojalá nunca te enteres
[02:08.87] Porque yo sé cómo eres y se te sube a la cabeza
[02:14.52] Pero lo mala que eres
[02:18.39] Se me olvida cuando me besas
[02:21.74] De lo que te quiero ojalá nunca te enteres
[02:24.72] Porque yo sé cómo eres y se te sube a la cabeza
[02:30.67] ¿Qué es lo que tienen las guapas?
[02:34.80] ¿Qué es lo que tienen las guapas?
[02:38.60] ¿Qué es lo que tienen las guapas?
[02:42.32] ¿Qué es lo que tienen las guapas?
[02:46.43] ¿Qué es lo que tienen las guapas?
''';

final PhraseTrack _coldHeartPhrase = PhraseTrack.fromJson(<String, dynamic>{
  'v': 1,
  'bpm': 117.0,
  'beat': 82,
  'dur': 218952,
  'outro': -1,
  'intro': -1,
  'body': 0.1593,
  'p': <List<num>>[
    [82, 0.1085, 0.8886],
    [16490, 0.1357, 0.4109],
    [32898, 0.1500, 0.4186],
    [49306, 0.1668, 0.4459],
    [65714, 0.1611, 0.4434],
    [82122, 0.1593, 0.4901],
    [98530, 0.1568, 0.4467],
    [114938, 0.1507, 0.4474],
    [131346, 0.1597, 0.4726],
    [147754, 0.1097, 0.6540],
    [164162, 0.1522, 0.4805],
    [180570, 0.1656, 0.4564],
    [196978, 0.1575, 0.4061],
  ],
})!;

const String _coldHeartLrc = '''
[00:35.19] It's a human sign
[00:39.32] When things go wrong
[00:43.10] When the scent of her lingers
[00:47.60] And temptation's strong
[00:52.18] Cold, cold heart
''';

// Par 2: Chino Y Nacho - Andas En Mi Cabeza -> Becky G - Fulanito
final PhraseTrack _andasPhrase = PhraseTrack.fromJson(<String, dynamic>{
  'v': 1,
  'bpm': 104.0,
  'beat': 1534,
  'dur': 244632,
  'outro': -1,
  'intro': -1,
  'body': 0.1431,
  'p': <List<num>>[
    [1534, 0.1281, 0.7856],
    [19998, 0.1379, 0.5938],
    [38462, 0.1354, 0.5551],
    [56926, 0.1366, 0.5851],
    [75390, 0.1426, 0.6113],
    [93854, 0.1507, 0.5927],
    [112318, 0.1486, 0.5502],
    [130782, 0.1436, 0.5864],
    [149246, 0.1318, 0.6383],
    [167710, 0.1711, 0.5872],
    [186174, 0.1634, 0.4881],
    [204638, 0.1595, 0.5285],
    [223102, 0.1502, 0.5948],
  ],
})!;

const String _andasLrc = '''
[02:22.05] Contigo me casé (oh yeah) y por siempre te amé
[02:27.66] Si tú te vas, se muere el amor
[02:32.06] El que tú me das y llega el dolor
[02:36.64] Seré un vagabundo, solo en este mundo
[02:41.15] Sin rumbo, sin rumbo
[02:46.02] Si tú te vas (te vas) se muere el amor (amor)
[02:50.69] El que tú me das (me das) y llega el dolor (y llega el dolor)
[02:55.13] Seré un vagabundo (oh yeah), solo en este mundo
[02:59.54] Sin rumbo (sin rumbo), sin rumbo (Chino & Nacho)
[03:04.24] Tú eres mi musa, eres mi letra, tú eres mi armonía
[03:06.38] Eres el agua que me ahoga en la melancolía
[03:08.62] Chino & Nacho y Daddy Yankee te trajeron esta melodía
[03:11.71] Convertida en poesía, bebé, pa que goces y vaciles, tú ve
[03:16.64] Romántico, pero le metemos brutal, Master Sellers
[03:22.39] Andas en mi cabeza, nena, a todas horas (D-D-DY, Gaby Music)
''';

final PhraseTrack _fulanitoPhrase = PhraseTrack.fromJson(<String, dynamic>{
  'v': 1,
  'bpm': 112.0,
  'beat': 1506,
  'dur': 180432,
  'outro': -1,
  'intro': -1,
  'body': 0.1391,
  'p': <List<num>>[
    [1506, 0.1483, 0.3802],
    [18650, 0.1503, 0.5692],
    [35794, 0.1310, 0.4899],
    [52938, 0.1322, 0.5714],
    [70082, 0.1391, 0.5381],
    [87226, 0.1418, 0.5095],
    [104370, 0.1420, 0.5443],
    [121514, 0.1347, 0.5606],
    [138658, 0.1493, 0.5161],
    [155802, 0.1360, 0.4272],
  ],
})!;

const String _fulanitoLrc = '''
[00:12.79] Yo, El Animal
[00:15.41] Fulanito
[00:15.46] ¡Yi-chi-chi-chi!
[00:20.41] Qué manera
[00:20.44] Cómo el consigue de mí lo que quiera
[00:21.75] Quedé partía' desde la primera (así e', así e')
[00:26.70] Haciendo lo que no va a hace' cualquiera
[00:30.27] Y no sale tan bien (yeah)
[00:34.76] Él e' el fulanito (el fulanito)
''';

void main() {
  tearDown(LyricVocalMemory.debugReset);

  test('Par 1 real (Las Guapas -> Cold Heart): 60-80 %, 0 choque y parametros identicos', () {
    final LyricVocalMap outLyr = LyricVocalMap.parseLrc(_lasGuapasLrc)!;
    final LyricVocalMap inLyr = LyricVocalMap.parseLrc(_coldHeartLrc)!;
    expect(inLyr.firstVocalMs, 35190);

    final int durA = _lasGuapasPhrase.durationMs;
    final int durB = _coldHeartPhrase.durationMs;
    final int lo = (durA * 0.60).round();
    final int hi = (durA * 0.80).round();
    final int safeOut = (durA * kDnaMixBase).toInt();
    final int fbCue = dnaFallbackCueMs(durB, 0);

    // Phrase 8
    final PhrasePlan pBefore = planPhrase8(
      outDurationMs: durA,
      inDurationMs: durB,
      fallbackMixOutMs: safeOut,
      fallbackCueMs: fbCue,
      incomingBpm: _coldHeartPhrase.bpm,
      incomingRate: 1,
      outgoing: _lasGuapasPhrase,
      incoming: _coldHeartPhrase,
    );
    final PhrasePlan pAfter = planPhrase8(
      outDurationMs: durA,
      inDurationMs: durB,
      fallbackMixOutMs: safeOut,
      fallbackCueMs: fbCue,
      incomingBpm: _coldHeartPhrase.bpm,
      incomingRate: 1,
      outgoing: _lasGuapasPhrase,
      incoming: _coldHeartPhrase,
      outgoingLyrics: outLyr,
      incomingLyrics: inLyr,
    );
    expect(pAfter.mixOutMs, inInclusiveRange(lo, hi));
    expect(_lasGuapasPhrase.hitsDownbeat(pAfter.mixOutMs), isTrue);
    // Cold Heart canta desde 35,19 s (>= 15 s): conserva logica actual de cue.
    expect(pAfter.cueInMs, pBefore.cueInMs);
    expect(pAfter.fadeMs, pBefore.fadeMs);
    expect(pAfter.instrumental, pBefore.instrumental);
    expect(
      _simultaneousClashMs(outLyr, inLyr, pAfter.mixOutMs, pAfter.cueInMs, pAfter.fadeMs),
      0,
    );

    // DNA
    final DnaDecision dBefore = decideDna(
      outDurationMs: durA,
      inDurationMs: durB,
      genreMixOutMs: safeOut,
      fallbackCueMs: fbCue,
      outBpm: _lasGuapasPhrase.bpm,
      inBpm: _coldHeartPhrase.bpm,
      outgoing: _lasGuapasPhrase,
      incoming: _coldHeartPhrase,
      echoSupported: true,
      eqSupported: true,
    );
    final DnaDecision dAfter = decideDna(
      outDurationMs: durA,
      inDurationMs: durB,
      genreMixOutMs: safeOut,
      fallbackCueMs: fbCue,
      outBpm: _lasGuapasPhrase.bpm,
      inBpm: _coldHeartPhrase.bpm,
      outgoing: _lasGuapasPhrase,
      incoming: _coldHeartPhrase,
      outgoingLyrics: outLyr,
      incomingLyrics: inLyr,
      echoSupported: true,
      eqSupported: true,
    );
    expect(dAfter.mixOutMs, inInclusiveRange(lo, hi));
    expect(dAfter.cueInMs, dBefore.cueInMs);
    expect(dAfter.kind, dBefore.kind);
    expect(dAfter.fadeMs, dBefore.fadeMs);
    expect(dAfter.lockTempo, dBefore.lockTempo);
    expect(dAfter.bassSwap, dBefore.bassSwap);
    expect(dAfter.echoDelayMs, dBefore.echoDelayMs);
    expect(dAfter.echoFeedback, dBefore.echoFeedback);
    expect(
      _simultaneousClashMs(outLyr, inLyr, dAfter.mixOutMs, dAfter.cueInMs, dAfter.fadeMs),
      0,
    );
  });

  test('Par 2 real (Andas En Mi Cabeza -> Fulanito): quita piso 15 s, reduce choque y parametros identicos', () {
    final LyricVocalMap outLyr = LyricVocalMap.parseLrc(_andasLrc)!;
    final LyricVocalMap inLyr = LyricVocalMap.parseLrc(_fulanitoLrc)!;
    expect(inLyr.firstVocalMs, 12790);

    final int durA = _andasPhrase.durationMs;
    final int durB = _fulanitoPhrase.durationMs;
    final int lo = (durA * 0.60).round();
    final int hi = (durA * 0.80).round();
    final int safeOut = (durA * kDnaMixBase).toInt();
    final int fbCue = dnaFallbackCueMs(durB, 0);

    // Phrase 8
    final PhrasePlan pBefore = planPhrase8(
      outDurationMs: durA,
      inDurationMs: durB,
      fallbackMixOutMs: safeOut,
      fallbackCueMs: fbCue,
      incomingBpm: _fulanitoPhrase.bpm,
      incomingRate: 1,
      outgoing: _andasPhrase,
      incoming: _fulanitoPhrase,
    );
    final PhrasePlan pAfter = planPhrase8(
      outDurationMs: durA,
      inDurationMs: durB,
      fallbackMixOutMs: safeOut,
      fallbackCueMs: fbCue,
      incomingBpm: _fulanitoPhrase.bpm,
      incomingRate: 1,
      outgoing: _andasPhrase,
      incoming: _fulanitoPhrase,
      outgoingLyrics: outLyr,
      incomingLyrics: inLyr,
    );
    expect(pAfter.mixOutMs, inInclusiveRange(lo, hi));
    expect(_andasPhrase.hitsDownbeat(pAfter.mixOutMs), isTrue);
    expect(pBefore.cueInMs, greaterThanOrEqualTo(15000));
    expect(pAfter.cueInMs, lessThan(15000));
    expect(pAfter.cueInMs, _fulanitoPhrase.beatMs);
    expect(pAfter.fadeMs, pBefore.fadeMs);
    expect(pAfter.instrumental, pBefore.instrumental);
    final int pClashBefore = _simultaneousClashMs(
      outLyr,
      inLyr,
      pBefore.mixOutMs,
      pBefore.cueInMs,
      pBefore.fadeMs,
    );
    final int pClashAfter = _simultaneousClashMs(
      outLyr,
      inLyr,
      pAfter.mixOutMs,
      pAfter.cueInMs,
      pAfter.fadeMs,
    );
    expect(pClashAfter, lessThan(pClashBefore ~/ 2));

    // DNA
    final DnaDecision dBefore = decideDna(
      outDurationMs: durA,
      inDurationMs: durB,
      genreMixOutMs: safeOut,
      fallbackCueMs: fbCue,
      outBpm: _andasPhrase.bpm,
      inBpm: _fulanitoPhrase.bpm,
      outgoing: _andasPhrase,
      incoming: _fulanitoPhrase,
      echoSupported: true,
      eqSupported: true,
    );
    final DnaDecision dAfter = decideDna(
      outDurationMs: durA,
      inDurationMs: durB,
      genreMixOutMs: safeOut,
      fallbackCueMs: fbCue,
      outBpm: _andasPhrase.bpm,
      inBpm: _fulanitoPhrase.bpm,
      outgoing: _andasPhrase,
      incoming: _fulanitoPhrase,
      outgoingLyrics: outLyr,
      incomingLyrics: inLyr,
      echoSupported: true,
      eqSupported: true,
    );
    expect(dAfter.mixOutMs, inInclusiveRange(lo, hi));
    expect(dAfter.cueInMs, lessThan(15000));
    expect(dAfter.cueInMs, _fulanitoPhrase.beatMs);
    expect(dAfter.kind, dBefore.kind);
    expect(dAfter.fadeMs, dBefore.fadeMs);
    expect(dAfter.lockTempo, dBefore.lockTempo);
    expect(dAfter.bassSwap, dBefore.bassSwap);
    expect(dAfter.echoDelayMs, dBefore.echoDelayMs);
    expect(dAfter.echoFeedback, dBefore.echoFeedback);
    final int dClashBefore = _simultaneousClashMs(
      outLyr,
      inLyr,
      dBefore.mixOutMs,
      dBefore.cueInMs,
      dBefore.fadeMs,
    );
    final int dClashAfter = _simultaneousClashMs(
      outLyr,
      inLyr,
      dAfter.mixOutMs,
      dAfter.cueInMs,
      dAfter.fadeMs,
    );
    expect(dClashAfter, lessThan(dClashBefore ~/ 2));
  });

  test('Saliente elige hueco instrumental 0-voz dentro de 60-80 % en ambas formulas', () {
    // 200 s, 120 BPM -> frases cada 16 s: 128 s (con voz) vs 144 s (0 voz).
    final PhraseTrack outTrack = PhraseTrack(
      bpm: 120,
      beatMs: 0,
      durationMs: 200000,
      outroMs: -1,
      introEndMs: -1,
      bodyRms: 0.15,
      phrases: <PhrasePhrase>[
        for (var s = 0; s < 200000; s += 16000)
          PhrasePhrase(startMs: s, rms: 0.15, vocal: 0.55),
      ],
    );
    const String lrc = '''
[00:10.00] Verso inicial uno
[02:08.50] Cantando fuerte en el 64 por ciento
[02:12.00] Sigue cantando sin parar aqui
[02:16.00] Mas letra en la frase de 128 s
[02:20.00] Termina antes de los 144 s
[02:50.00] Outro final cantado
''';
    final LyricVocalMap outLyr = LyricVocalMap.parseLrc(lrc)!;

    final PhrasePlan p = planPhrase8(
      outDurationMs: 200000,
      inDurationMs: 200000,
      fallbackMixOutMs: 120000,
      fallbackCueMs: 15000,
      incomingBpm: 120,
      incomingRate: 1,
      outgoing: outTrack,
      incoming: outTrack,
      outgoingLyrics: outLyr,
    );
    expect(p.mixOutMs, 144000);
    expect(outLyr.vocalMsInWindow(144000, 144000 + p.fadeMs), 0);

    final DnaDecision d = decideDna(
      outDurationMs: 200000,
      inDurationMs: 200000,
      genreMixOutMs: 120000,
      fallbackCueMs: 15000,
      outBpm: 120,
      inBpm: 120,
      outgoing: outTrack,
      incoming: outTrack,
      outgoingLyrics: outLyr,
      echoSupported: true,
      eqSupported: true,
    );
    expect(d.mixOutMs, 144000);
    expect(d.mixSource, 'letra');
  });

  test('Sin letras, instrumental o LRC pasado del audio: comportamiento identico al actual', () {
    expect(LyricVocalMap.parseLrc('[00:00.00] Instrumental'), isNull);
    expect(LyricVocalMap.parseLrc('[gmx_plain:1]\n[00:10.00] Hola\n[00:20.00] Mundo'), isNull);

    // LRC con sellos mas alla de la duracion del audio (past_audio)
    final LyricVocalMap pastAudio = LyricVocalMap.parseLrc(
      '[00:05.00] Linea uno\n[04:30.00] Linea fuera de pista',
    )!;
    expect(pastAudio.isValidFor(180000), isFalse);

    final DnaDecision dBase = decideDna(
      outDurationMs: 180000,
      inDurationMs: 180000,
      genreMixOutMs: 108000,
      fallbackCueMs: 15000,
      outBpm: 112,
      inBpm: 112,
      outgoing: _fulanitoPhrase,
      incoming: _fulanitoPhrase,
      echoSupported: true,
      eqSupported: true,
    );
    final DnaDecision dInvalid = decideDna(
      outDurationMs: 180000,
      inDurationMs: 180000,
      genreMixOutMs: 108000,
      fallbackCueMs: 15000,
      outBpm: 112,
      inBpm: 112,
      outgoing: _fulanitoPhrase,
      incoming: _fulanitoPhrase,
      outgoingLyrics: pastAudio,
      incomingLyrics: pastAudio,
      echoSupported: true,
      eqSupported: true,
    );
    expect(dInvalid.mixOutMs, dBase.mixOutMs);
    expect(dInvalid.cueInMs, dBase.cueInMs);
    expect(dInvalid.fadeMs, dBase.fadeMs);
    expect(dInvalid.kind, dBase.kind);
  });

  test('LyricVocalMemory prefiere .gmx_words.json sobre .lrc y cachea en memoria', () {
    final Directory tmp = Directory.systemTemp.createTempSync('gmx_lyr_test_');
    try {
      final String mp3 = '${tmp.path}${Platform.pathSeparator}demo.mp3';
      File(mp3).writeAsBytesSync(<int>[0]);
      File('${tmp.path}${Platform.pathSeparator}demo.lrc').writeAsStringSync(
        '[00:20.00] Linea lrc\n[00:25.00] Segunda linea lrc',
      );
      File('${tmp.path}${Platform.pathSeparator}demo.gmx_words.json').writeAsStringSync(
        '{"dur":180.0,"words":[[8.1,8.5,"Hola"],[8.6,9.0,"mundo"],[9.1,9.5,"real"]]}',
      );

      final LyricVocalMap? loaded = LyricVocalMemory.peek(mp3);
      expect(loaded, isNotNull);
      expect(loaded!.source, LyricVocalSource.wordsJson);
      expect(loaded.firstVocalMs, 8100);
      expect(identical(LyricVocalMemory.peek(mp3), loaded), isTrue);
    } finally {
      tmp.deleteSync(recursive: true);
    }
  });
}
