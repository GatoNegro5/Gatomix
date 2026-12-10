// DIF-82: el puntaje bailable es determinista: mismas muestras PCM -> mismo
// puntaje, sin depender de la plataforma (solo aritmetica Dart sobre el PCM;
// el decodificador Rust entrega el PCM y NO se prueba aqui).
import 'dart:math' as math;
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:gatomix/core/fiesta_dance.dart';

/// Bombo a 124 BPM (seno de 60 Hz que decae) + hi-hat de ruido LCG fijo.
Uint8List _pcm({int phase = 0}) {
  const int rate = kDancePcmRate;
  final int len = rate * 12;
  final Uint8List out = Uint8List(len * 2);
  final ByteData bd = ByteData.view(out.buffer);
  final int beat = (rate * 60 / 124).round();
  int seed = 12345;
  for (int i = 0; i < len; i++) {
    final int t = (i + phase) % beat;
    final double kick =
        0.7 *
        math.exp(-t / (rate * 0.06)) *
        math.sin(2 * math.pi * 60 * t / rate);
    seed = (seed * 1103515245 + 12345) & 0x7fffffff;
    final double noise = ((seed >> 8) % 2000 - 1000) / 1000.0;
    final int th = (i + phase + beat ~/ 2) % beat;
    final double hat = 0.18 * noise * math.exp(-th / (rate * 0.015));
    bd.setInt16(
      2 * i,
      ((kick + hat) * 30000).round().clamp(-32768, 32767),
      Endian.little,
    );
  }
  return out;
}

void main() {
  test('mismo PCM dos veces: rasgos y puntaje identicos (bit a bit)', () {
    final List<Uint8List> w = <Uint8List>[
      _pcm(),
      _pcm(phase: 700),
      _pcm(phase: 1900),
    ];
    final Map<String, double>? a = fiestaFeaturesFromPcm(w, kDancePcmRate);
    final Map<String, double>? b = fiestaFeaturesFromPcm(w, kDancePcmRate);
    expect(a, isNotNull);
    expect(a, equals(b));
    expect(fiestaDanceProb(a!), fiestaDanceProb(b!));
  });

  test('puntaje de referencia fijo: mismo valor en cualquier plataforma '
      '(tolerancia 0.02) y del mismo lado del corte 0.70', () {
    final Map<String, double> f = fiestaFeaturesFromPcm(<Uint8List>[
      _pcm(),
      _pcm(phase: 700),
      _pcm(phase: 1900),
    ], kDancePcmRate)!;
    final double p = fiestaDanceProb(f);
    expect(p, closeTo(0.5801, 0.02));
    expect(p >= kFiestaDanceProbMin, isFalse);
  });
}
