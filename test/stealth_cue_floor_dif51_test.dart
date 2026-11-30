// DIF-51 B: la mezcla suave (Stealth) entra respetando el piso del cue
// (dnaCueFloorMs: 15 s en pistas >= 90 s) y, si hay perfil de voz (inicios
// de frase cantada), entra en un tramo sin voz. Pura: sin app ni audio.
import 'package:flutter_test/flutter_test.dart';
import 'package:gatomix/core/dna_mix.dart';
import 'package:gatomix/providers/mix_formula.dart';

void main() {
  test('sin perfil: nunca bajo el piso de 15 s', () {
    expect(
      stealthCueInMs(240000, const []),
      greaterThanOrEqualTo(dnaCueFloorMs(240000)),
    );
    expect(
      stealthCueInMs(120000, const []),
      greaterThanOrEqualTo(dnaCueFloorMs(120000)),
    );
    // Pista corta: piso min(10 s, 10 %).
    expect(
      stealthCueInMs(20000, const []),
      greaterThanOrEqualTo(dnaCueFloorMs(20000)),
    );
    expect(stealthCueInMs(0, const []), 0);
  });

  test('con frases con voz: entra en el tramo sin voz', () {
    // Voz seguida de 12 s a ~19,5 s (una frase cada 1,5 s), silencio de voz
    // hasta la frase de 26 s.
    const List<int> voice = <int>[
      12000,
      13500,
      15000,
      16500,
      18000,
      26000,
      27500,
    ];
    final int cue = stealthCueInMs(240000, voice);
    expect(cue, greaterThanOrEqualTo(dnaCueFloorMs(240000)));
    expect(cue, greaterThanOrEqualTo(19500), reason: 'cae sobre voz: $cue');
    expect(cue, lessThan(26000), reason: 'cae sobre voz: $cue');
  });

  test('con perfil sin tramo libre en la ventana: igual respeta el piso', () {
    final List<int> dense = <int>[for (int t = 0; t < 60000; t += 1500) t];
    expect(
      stealthCueInMs(240000, dense),
      greaterThanOrEqualTo(dnaCueFloorMs(240000)),
    );
  });
}
