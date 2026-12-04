// C2 similitud: matematica pura (paridad con la herramienta C1 en Python).
import 'package:flutter_test/flutter_test.dart';
import 'package:gatomix/core/similitud/similitud_math.dart';

void main() {
  final Map<String, List<double>> raw = <String, List<double>>{
    'a': <double>[0.9, 0.1, 0.3, 0.2],
    'b': <double>[0.8, 0.2, 0.35, 0.1],
    'c': <double>[0.1, 0.9, 0.2, 0.4],
    'd': <double>[0.85, 0.15, 0.3, 0.25],
  };
  final Map<String, List<double>> unit = raw.map(
    (String k, List<double> v) => MapEntry<String, List<double>>(k, simL2(v)),
  );
  final List<double> mean = simMean(unit.values);
  final SimLda lda = SimLda.fromJson(<String, dynamic>{
    'version': 'lda-prueba',
    'mezcla': 0.7,
    'mu': <double>[0.01, -0.02, 0.0, 0.03],
    'W': <List<double>>[
      <double>[0.5, 0.1],
      <double>[-0.3, 0.6],
      <double>[0.2, -0.4],
      <double>[0.1, 0.2],
    ],
  });
  final Map<String, SimPoint> pts = unit.map(
    (String k, List<double> v) =>
        MapEntry<String, SimPoint>(k, simPoint(v, mean, lda)),
  );

  test('centrado, LDA y puntaje iguales a numpy (6 decimales)', () {
    expect(mean[0], closeTo(0.7017853172206034, 1e-9));
    expect(pts['a']!.centered[1], closeTo(-0.7307534162677812, 1e-9));
    expect(pts['a']!.lda![0], closeTo(0.8025376941817044, 1e-9));
    expect(
      simSoundScore(pts['a']!, pts['b']!),
      closeTo(0.951498579008889, 1e-6),
    );
    expect(
      simSoundScore(pts['a']!, pts['c']!),
      closeTo(-0.9962256206504347, 1e-6),
    );
    expect(
      simSoundScore(pts['a']!, pts['d']!),
      closeTo(0.9899459085144314, 1e-6),
    );
  });

  test('vector float32 base64 ida y vuelta', () {
    final List<double> v = simL2(<double>[1, 2, 3]);
    final List<double> back = simVecFromBase64(simVecToBase64(v));
    for (int i = 0; i < 3; i++) {
      expect(back[i], closeTo(v[i], 1e-7));
    }
  });

  test('media de recortes ignora los de RMS <= -45 dB', () {
    final List<double> v = simTrackVector(
      <List<double>>[
        <double>[1, 0],
        <double>[0, 1],
        <double>[1, 0],
      ],
      <double>[-10, -60, -20],
    );
    expect(v[0], closeTo(1, 1e-12));
    expect(v[1], closeTo(0, 1e-12));
  });

  test('reglas suaves: BPM medio tiempo, energia, tonalidad', () {
    expect(simBpmCompatible(122, 61), isTrue);
    expect(simBpmCompatible(120, 100), isFalse);
    expect(
      simRulesBonus(
        bpmSeed: 122,
        bpmCand: 61,
        energySeed: 0.5,
        energyCand: 0.4,
        keyCompatible: true,
      ),
      closeTo(0.05 + 0.04 * (1 - 0.1 / 0.35) + 0.02, 1e-12),
    );
    expect(simRulesBonus(keyCompatible: false), closeTo(-0.01, 1e-12));
    expect(simRulesBonus(), 0);
  });

  test(
    'ranking: sin la semilla, sin excluidas y artista repetido penalizado',
    () {
      final List<SimHit> r = simRank(seed: 'a', points: pts, n: 3);
      expect(r.map((SimHit h) => h.path).toList(), <String>['d', 'b', 'c']);
      final List<SimHit> sinD = simRank(
        seed: 'a',
        points: pts,
        n: 3,
        exclude: (String p) => p == 'd',
      );
      expect(sinD.map((SimHit h) => h.path).toList(), <String>['b', 'c']);
      // d y b del mismo artista: b pierde 0,02 pero sigue antes que c.
      final List<SimHit> art = simRank(
        seed: 'a',
        points: pts,
        n: 3,
        artistOf: (String p) => p == 'c' ? 'otro' : 'mismo',
      );
      expect(art.map((SimHit h) => h.path).toList(), <String>['d', 'b', 'c']);
      expect(art[1].score, closeTo(0.951498579008889 - 0.02, 1e-6));
    },
  );

  test('sin LDA el puntaje es solo el coseno centrado', () {
    final SimPoint a = simPoint(unit['a']!, mean, null);
    final SimPoint b = simPoint(unit['b']!, mean, null);
    expect(simSoundScore(a, b), closeTo(simDot(a.centered, b.centered), 1e-12));
  });
}
