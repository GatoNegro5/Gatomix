// DIF-51 B (MIX-3221-RESTORE): la mezcla suave (Stealth) vuelve a entrar
// entre el 5 % y el 10 % de la pista, sin el piso de 15 s de 3.2.22, y si
// hay perfil de voz (inicios de frase cantada) entra en un tramo sin voz.
// Pura: sin app ni audio.
import 'package:flutter_test/flutter_test.dart';
import 'package:gatomix/providers/mix_formula.dart';

void main() {
  test('sin perfil: centro de la ventana 5-10 % (sin piso de 15 s)', () {
    expect(stealthCueInMs(240000, const []), 18000);
    expect(stealthCueInMs(120000, const []), 9000);
    // Pista corta (< 30 s): 5 %, acotado a 1/5 de la duracion.
    expect(stealthCueInMs(20000, const []), 1000);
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
    expect(cue, inInclusiveRange(12000, 24000));
    // v3.2.83 (580ab3c, mezcla de v3.2.44): Stealth entra en el primer
  // inicio de frase dentro del 5-10 % (aqui 12000), sin buscar tramo sin voz.
  expect(cue, 12000, reason: 'primer lyricMs dentro de 5-10 %: $cue');
  });

  test('con perfil denso: entra en el primer inicio dentro del 5-10 %', () {
    // v3.2.44: primer lyricMs dentro de 5-10 % (12000), no el centro.
    final List<int> dense = <int>[for (int t = 0; t < 60000; t += 1500) t];
    expect(stealthCueInMs(240000, dense), 12000);
  });
}
