import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:gatomix/core/dna_mix.dart';
import 'package:gatomix/core/lyrics/lyric_vocal_map.dart';
import 'package:gatomix/core/lyrics/spleeter_vad_assets.dart';
import 'package:gatomix/core/lyrics/vocal_activity_cache.dart';
import 'package:gatomix/core/phrase_grid.dart';

void main() {
  setUp(() {
    VocalActivityCache.clearForTest();
    LyricVocalMemory.clear();
  });

  test('VocalActivityEntry serializa/deserializa formato .gatomix.json y convierte a LyricVocalMap', () {
    const VocalActivityEntry entry = VocalActivityEntry(
      durMs: 218900,
      size: 123456,
      mtimeMs: 1700000000000,
      segments: <VocalActivitySegment>[
        VocalActivitySegment(0.0, 35.0, 0.01),
        VocalActivitySegment(35.0, 147.5, 0.58),
        VocalActivitySegment(147.5, 151.5, 0.04),
        VocalActivitySegment(151.5, 208.5, 0.52),
        VocalActivitySegment(208.5, 218.9, 0.02),
      ],
      introGap: <double>[0.0, 25.0],
      out6080Gap: <double>[147.5, 151.5],
      out6080MinProb: <double>[147.5, 0.04],
      out6090Gap: <double>[147.5, 151.5],
    );

    final Map<String, dynamic> json = entry.toJson();
    final VocalActivityEntry? parsed = VocalActivityEntry.fromJson(json);
    expect(parsed, isNotNull);
    expect(parsed!.model, 'spleeter-2stems-vocals');
    expect(parsed.durMs, 218900);
    expect(parsed.segments.length, 5);
    expect(parsed.introGap, <double>[0.0, 25.0]);
    expect(parsed.out6080Gap, <double>[147.5, 151.5]);

    final LyricVocalMap map = parsed.toVocalMap();
    expect(map.source, LyricVocalSource.vad);
    expect(map.isValidFor(218900), isTrue);
    expect(map.firstVocalMs, 35000);
    expect(map.safeFirstVocalMs, 34500);
    expect(map.vocalMsInWindow(0, 25000), 0);
    expect(map.vocalMsInWindow(147500, 151500), 0);
    expect(map.vocalMsInWindow(100000, 110000), 10000);
  });

  test('Pista instrumental _K sin tramos vocales sigue siendo mapa VAD válido', () {
    const VocalActivityEntry inst = VocalActivityEntry(
      durMs: 200000,
      segments: <VocalActivitySegment>[
        VocalActivitySegment(0.0, 200.0, 0.02),
      ],
      introGap: <double>[0.0, 25.0],
      out6080Gap: <double>[120.0, 160.0],
    );
    final LyricVocalMap map = inst.toVocalMap();
    expect(map.source, LyricVocalSource.vad);
    expect(map.isValidFor(200000), isTrue);
    expect(map.spans, isEmpty);
    expect(map.vocalMsInWindow(120000, 136000), 0);
  });

  test('Prioridad estricta: .lrc tiene prioridad sobre VAD; sin letra usa VAD', () {
    final Directory tmp = Directory.systemTemp.createTempSync('gmx_vad_prio_');
    addTearDown(() => tmp.deleteSync(recursive: true));

    final String withLrc = '${tmp.path}${Platform.pathSeparator}con_letra.mp3';
    final String noLrc = '${tmp.path}${Platform.pathSeparator}sin_letra.mp3';
    File(withLrc).writeAsBytesSync(const <int>[1, 2, 3]);
    File(noLrc).writeAsBytesSync(const <int>[1, 2, 3]);
    File('${tmp.path}${Platform.pathSeparator}con_letra.lrc').writeAsStringSync(
      '[00:10.00]Primera linea cantada\n[00:15.00]Segunda linea cantada\n',
    );

    const VocalActivityEntry vadEntry = VocalActivityEntry(
      durMs: 180000,
      segments: <VocalActivitySegment>[
        VocalActivitySegment(0.0, 5.0, 0.02),
        VocalActivitySegment(5.0, 180.0, 0.55),
      ],
    );
    VocalActivityCache.remember(withLrc, vadEntry, persist: false);
    VocalActivityCache.remember(noLrc, vadEntry, persist: false);

    final LyricVocalMap? mWith = LyricVocalMemory.peek(withLrc);
    expect(mWith, isNotNull);
    expect(mWith!.source, LyricVocalSource.lrc);

    final LyricVocalMap? mNo = LyricVocalMemory.peek(noLrc);
    expect(mNo, isNotNull);
    expect(mNo!.source, LyricVocalSource.vad);
  });

  test('Regla 60–80 % -> amplía a 90 % SOLO si 60–80 % canta sin pausa y 80–90 % mejora', () {
    // Pista de 200 s: frases cada 16 s.
    final List<int> starts = <int>[
      0, 16000, 32000, 48000, 64000, 80000, 96000, 112000,
      120000, 136000, 152000, 164000, 176000,
    ];

    // Caso A: hay hueco limpio en 60–80 % (136..148 s) -> NO amplía a 90 %.
    const LyricVocalMap hasGapIn80 = LyricVocalMap(
      source: LyricVocalSource.vad,
      firstVocalMs: 10000,
      lastVocalMs: 190000,
      marginBeforeMs: 500,
      marginAfterMs: 0,
      spans: <VocalSpan>[
        VocalSpan(10000, 135000),
        VocalSpan(150000, 162000),
      ],
    );
    final int? pickA = bestLyricOutgoingDownbeat(
      phraseStartsMs: starts,
      lyrics: hasGapIn80,
      outDurationMs: 200000,
      windowMs: 12000,
      anchorMs: 120000,
    );
    expect(pickA, 136000);

    // Caso B: 60–80 % (120..160 s) cantado entero, hueco limpio en 164..178 s (82–89 %) -> amplía a 90 %.
    const LyricVocalMap sungAll80 = LyricVocalMap(
      source: LyricVocalSource.vad,
      firstVocalMs: 10000,
      lastVocalMs: 162000,
      marginBeforeMs: 500,
      marginAfterMs: 0,
      spans: <VocalSpan>[
        VocalSpan(10000, 162000),
      ],
    );
    final int? pickB = bestLyricOutgoingDownbeat(
      phraseStartsMs: starts,
      lyrics: sungAll80,
      outDurationMs: 200000,
      windowMs: 12000,
      anchorMs: 120000,
    );
    expect(pickB, 164000);

    // planPhrase8 marca extendedExit = true cuando usa el hueco en 80–90 %.
    final PhraseTrack outTrack = PhraseTrack(
      bpm: 120,
      beatMs: 0,
      durationMs: 200000,
      introEndMs: 10000,
      outroMs: 120000,
      bodyRms: 0.7,
      phrases: <PhrasePhrase>[
        for (final int s in starts)
          PhrasePhrase(startMs: s, rms: 0.7, vocal: 0.6),
      ],
    );
    final PhrasePlan plan = planPhrase8(
      outDurationMs: 200000,
      inDurationMs: 200000,
      fallbackMixOutMs: 120000,
      fallbackCueMs: 15000,
      incomingBpm: 120,
      incomingRate: 1.0,
      outgoing: outTrack,
      outgoingLyrics: sungAll80,
    );
    expect(plan.mixOutMs, 164000);
    expect(plan.extendedExit, isTrue);

    // dnaFitWindow respeta topFraction = 0.90 cuando se solicita y 0.80 por defecto.
    final ({int fadeMs, int mixOutMs}) fit80 = dnaFitWindow(
      durationMs: 200000,
      mixOutMs: 164000,
      fadeMs: 12000,
    );
    expect(fit80.mixOutMs, 148000);
    final ({int fadeMs, int mixOutMs}) fit90 = dnaFitWindow(
      durationMs: 200000,
      mixOutMs: 164000,
      fadeMs: 12000,
      topFraction: 0.90,
    );
    expect(fit90.mixOutMs, 164000);
  });

  test('Asset vocals.onnx empaquetado existe y coincide con el tamaño exacto del spec', () {
    final File f = File('assets/models/spleeter/vocals.onnx');
    expect(f.existsSync(), isTrue);
    expect(f.lengthSync(), SpleeterVadAssets.modelBytes);
  });
}
