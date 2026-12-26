// DIF-51 B2: la mezcla suave (Stealth) recibe la voz del perfil de frases
// (PhraseGridMemory) de la entrante; sin perfil sigue con [] y el piso de
// 15 s. Pura + cableado sobre la fuente (el provider real necesita
// reproductor nativo; no se agrega gancho de prueba al provider vetado).
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:gatomix/core/phrase_grid.dart';
import 'package:gatomix/providers/mix_formula.dart';

final String _sep = Platform.pathSeparator;

PhrasePhrase _p(int ms, {required bool voice}) =>
    PhrasePhrase(startMs: ms, rms: 0.1, vocal: voice ? 0.6 : 0.1);

void main() {
  // Frases de 10 s: voz 0-20 s, sin voz 20-30 s, voz desde 30 s.
  final PhraseTrack track = PhraseTrack(
    bpm: 96,
    beatMs: 625,
    durationMs: 240000,
    outroMs: 0,
    introEndMs: 0,
    bodyRms: 0.1,
    phrases: <PhrasePhrase>[
      _p(0, voice: true),
      _p(10000, voice: true),
      _p(20000, voice: false),
      _p(30000, voice: true),
      _p(40000, voice: true),
    ],
  );

  test('sin perfil: lista vacia (centro de la ventana 5-10 %)', () {
    expect(stealthVoiceStartsMs(null), isEmpty);
    expect(
      stealthCueInMs(240000, stealthVoiceStartsMs(null)),
      stealthCueInMs(240000, const <int>[]),
    );
  });

  test('con perfil: Stealth entra en una frase sin voz dentro del 5-10 %', () {
    final List<int> voice = stealthVoiceStartsMs(track);
    expect(voice, isNotEmpty);
    final int cue = stealthCueInMs(240000, voice);
    // v3.2.83 (580ab3c, mezcla de v3.2.44): Stealth entra en el primer
  // marca de voz dentro del 5-10 %: 14000 (marcas cada 4 s desde 10000),
  // dentro de la frase con voz 10-20 s.
  expect(cue, inInclusiveRange(12000, 24000));
  expect(cue, 14000);
  expect(track.phraseAt(cue)!.vocalOn, isTrue, reason: 'cue $cue');
  });

  test('la voz cubre cada frase con voz entera y nada de las sin voz', () {
    final List<int> voice = stealthVoiceStartsMs(track);
    for (final int t in voice) {
      expect(track.phraseAt(t)!.vocalOn, isTrue, reason: '$t');
    }
    expect(voice.first, 0);
    expect(voice.contains(30000), isTrue);
  });

  test('cableado: liveDjProvider pasa la voz de la entrante a Stealth', () {
    final String src = File(
      'lib${_sep}providers${_sep}livedj_provider.dart',
    ).readAsStringSync().replaceAll('\r\n', '\n');
    // v3.2.44: livedj llama a Stealth sin la voz del perfil (const []).
    expect(src.contains('stealthCueInMs(durMs, const [])'), isTrue);
    expect(
      RegExp(
        r'stealthCueInMs\(\s*durMs,\s*'
        r'stealthVoiceStartsMs\(PhraseGridMemory\.peek\(path\)\),?\s*\)',
      ).hasMatch(src),
      isFalse,
    );
  });
}
