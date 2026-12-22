import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:gatomix/core/dna_mix.dart';
import 'package:gatomix/core/phrase_grid.dart';
import 'package:gatomix/providers/mix_formula.dart';

// MIX-3221-RESTORE: especificacion de mezcla v3.2.21 (7fe371a) restaurada
// sobre HEAD. Cue de respaldo 10 s (o el silencio inicial si es mayor), sin
// piso de 15 s; salida por ruta 65/80/75 %; DNA con la salida en 60-80 % y
// el fundido libre hasta el final; Mix largo a -30 s; sin arranque en frio
// con seek al cue. El nombre del archivo se conserva.

/// Perfil tipo salsa: intro=-1, outro=-1, primer golpe a 1,34 s y frases de
/// 8 compases a 93 BPM (~20,6 s).
PhraseTrack _salsa({int durationMs = 240000, int outro = -1}) {
  const double bpm = 93;
  final int phraseMs = ((60000.0 / bpm) * 4).round() * 8;
  return PhraseTrack(
    bpm: bpm,
    beatMs: 1340,
    durationMs: durationMs,
    outroMs: outro,
    introEndMs: -1,
    bodyRms: 0.15,
    phrases: <PhrasePhrase>[
      for (int t = 1340; t < durationMs; t += phraseMs)
        PhrasePhrase(startMs: t, rms: 0.15, vocal: 0.5),
    ],
  );
}

/// Cue de respaldo de v3.2.21 (livedj_provider._phraseFallbackCue).
int _fallback3221(int durMs, int leadMs) {
  if (durMs > 30000) return leadMs > 10000 ? leadMs : 10000;
  return leadMs < durMs ~/ 3 ? leadMs : 0;
}

DnaDecision _decide({
  required int outDur,
  required int inDur,
  PhraseTrack? outgoing,
  PhraseTrack? incoming,
  int lead = 0,
  bool locked = false,
  int? genre,
  double bpm = 93,
}) {
  return decideDna(
    outDurationMs: outDur,
    inDurationMs: inDur,
    genreMixOutMs: genre ?? (outDur * 0.75).toInt(),
    fallbackCueMs: _fallback3221(inDur, lead),
    outBpm: bpm,
    inBpm: bpm,
    outKey: '8A',
    inKey: '8A',
    outgoing: outgoing,
    incoming: incoming,
    echoSupported: true,
    eqSupported: true,
    exitLocked: locked,
  );
}

String _src(String p) => File(p).readAsStringSync().replaceAll('\r\n', '\n');

String _body(String src, String from, String to) {
  final int a = src.indexOf(from);
  expect(a, greaterThanOrEqualTo(0), reason: from);
  final int b = src.indexOf(to, a + from.length);
  expect(b, greaterThan(a), reason: to);
  return src.substring(a, b);
}

void main() {
  test('3221 a) cue de respaldo: 10 s, o el silencio inicial si es mayor', () {
    expect(_fallback3221(240000, 0), 10000);
    expect(_fallback3221(240000, 9000), 10000);
    expect(_fallback3221(240000, 21000), 21000);
    expect(_fallback3221(24000, 3000), 3000);
    expect(_fallback3221(24000, 9000), 0);
  });

  test('3221 b) sin perfil: cue de respaldo, salida del genero y 18 s', () {
    final DnaDecision d = _decide(outDur: 240000, inDur: 240000);
    expect(d.kind, DnaKind.legacy);
    expect(d.cueInMs, 10000);
    expect(d.mixOutMs, 180000);
    expect(d.fadeMs, 18000);
  });

  test('3221 c) perfil salsa: salida en 60-80 % y fundido libre hasta el final',
      () {
    final PhraseTrack t = _salsa();
    final DnaDecision d = _decide(
      outDur: 240000,
      inDur: 240000,
      outgoing: t,
      incoming: t,
    );
    expect(d.mixOutMs, inInclusiveRange(144000, 192000));
    expect(d.mixOutMs + d.fadeMs, lessThanOrEqualTo(240000));
    expect(d.cueInMs, lessThan(15000), reason: 'cue ${d.cueInMs}');
  });

  test('3221 d) outro tardio: la salida no pasa del 80 % y el fundido cabe', () {
    final PhraseTrack rock = _salsa(durationMs: 420000, outro: 399000);
    final DnaDecision d = _decide(
      outDur: 420000,
      inDur: 420000,
      outgoing: rock,
      incoming: rock,
    );
    expect(d.mixOutMs, inInclusiveRange(252000, 336000));
    expect(d.mixOutMs + d.fadeMs, lessThanOrEqualTo(420000));
  });

  test('3221 e) Phrase 8 acepta el outro hasta el 100 % (sin recorte al 80 %)',
      () {
    final PhraseTrack rock = _salsa(durationMs: 420000, outro: 399000);
    final PhrasePlan plan = planPhrase8(
      outDurationMs: 420000,
      inDurationMs: 420000,
      fallbackMixOutMs: 252000,
      fallbackCueMs: 10000,
      incomingBpm: 93,
      incomingRate: 1,
      outgoing: rock,
      incoming: rock,
    );
    expect(plan.mixOutMs, 399000);
    expect(
      extendedMixOutCap(
        durationMs: 420000,
        mixOutMs: plan.mixOutMs,
        windowMs: kPhrase8MaxMs,
      ),
      399000,
    );
  });

  test('3221 f) cableado livedj: 65/80/75 %, Mix -30 s, sin clamp 3.2.22 ni arranque en frio',
      () {
    final String ld = _src('lib/providers/livedj_provider.dart');
    final String raw = _body(
      ld,
      'int _calculateRadioMixOutRaw(int durationMs, String? path) {',
      'DnaDecision _dnaPair({',
    );
    expect(raw.contains('0.65'), isTrue);
    expect(raw.contains('0.80'), isTrue);
    expect(raw.contains('0.75'), isTrue);
    expect(raw.contains('return mixEff - 30000;'), isTrue);
    expect(raw.contains('dnaCapMixOut('), isFalse);
    expect(raw.contains('kDnaMixBase'), isFalse);
    expect(raw.contains('return dna.mixOutMs;'), isTrue);
    expect(raw.contains('_fiestaWindow('), isTrue);
    expect(ld.contains('_coldStartCue'), isFalse);
    expect(ld.contains('dnaFallbackCueMs('), isFalse);
    expect(ld.contains('dnaColdStartSeekMs('), isFalse);
    expect(
      ld.contains('stealthVoiceStartsMs(PhraseGridMemory.peek(path))'),
      isTrue,
    );
    expect(MixFormula.values.length, 3);
  });
}
