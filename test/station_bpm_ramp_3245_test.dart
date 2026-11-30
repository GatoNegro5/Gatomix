import 'dart:io';
import 'dart:math';

import 'package:gatomix/core/genre_stations.dart';
import 'package:flutter_test/flutter_test.dart';

/// 3.2.45: cola de Radio / Por generos sin saltos bruscos de BPM (caso de
/// Gabriel: Billy Squier 168 -> Foreigner 86 -> ZZ Top 157). Rutas
/// sinteticas, sin disco ni motor de audio.
String _p(String artist, String title) => 'C:/R/80s/$artist - $title.mp3';

void main() {
  final String billy = _p('Billy Squier', 'All Night Long');
  final String foreigner86 = _p('Foreiner', 'Lockin Forension');
  final Map<String, double> bpm = <String, double>{
    billy: 168,
    foreigner86: 86,
    _p('ZZ Top', 'Got Me Under Pressure'): 157,
    _p('Foreigner', 'Women'): 156,
    _p('Hombres G', 'Voy A Pasarmelo Bien'): 148,
    _p('Loverboy', 'Working For The Weekend'): 148,
    _p('Kiss', 'Actrack04'): 145,
  };
  double bpmOf(String p) => bpm[p] ?? 0;

  test('medio/doble tiempo: 86 no es cercana de 168 tal cual, si a doble', () {
    expect(stationBpmNear(168, 86), isFalse);
    expect(stationBpmOctaveNear(168, 86), isTrue);
    expect(stationBpmOctaveNear(168, 157), isFalse);
    expect(stationBpmGap(168, 157), closeTo(11 / 168, 1e-9));
  });

  test('caso Billy Squier: el 86 ya no va despues del 168', () {
    final List<String> rest = <String>[
      for (final String p in bpm.keys)
        if (p != billy) p,
    ];
    for (int seed = 0; seed < 40; seed++) {
      final List<String> out = stationSmartShuffle(
        rest,
        Random(seed),
        after: billy,
        bpmOf: bpmOf,
      );
      expect(out.toSet().length, rest.length);
      expect(out.first, isNot(foreigner86), reason: 'seed $seed');
      // Rampa: las de 145-157 van primero, el 86 al final.
      expect(out.last, foreigner86, reason: 'seed $seed');
      double prev = 168;
      for (final String p in out.take(out.length - 1)) {
        expect(stationBpmNear(prev, bpm[p]!), isTrue, reason: 'seed $seed $p');
        prev = bpm[p]!;
      }
    }
  });

  test('una pista sin BPM ya no se cuela como comodin cercana', () {
    final String unknown = _p('Sin Dato', 'Tema');
    final String near = _p('Cerca', 'Tema');
    final List<String> out = stationSmartShuffle(
      <String>[unknown, near],
      Random(1),
      after: billy,
      bpmOf: (String p) => p == near ? 160 : (p == billy ? 168 : 0),
    );
    expect(out, <String>[near, unknown]);
  });

  test(
    '3.2.49: sin cercana, la directa mas cercana antes que medio tiempo',
    () {
      final String half = _p('Half', 'Tema');
      final String far = _p('Lejos', 'Tema');
      final Map<String, double> b = <String, double>{
        billy: 168,
        half: 86,
        far: 120,
      };
      for (int seed = 0; seed < 10; seed++) {
        final List<String> out = stationSmartShuffle(
          <String>[half, far],
          Random(seed),
          after: billy,
          bpmOf: (String p) => b[p] ?? 0,
        );
        expect(out, <String>[far, half], reason: 'seed $seed');
      }
    },
  );

  test('3.2.49: caso 172 -> 81.6 -> 156 ya no sale mientras haya otra', () {
    final String antarctica = _p('Men Without Hats', 'Antarctica');
    final String detroit = _p('Devo', 'Doctor Detroit');
    final String sparks = _p('Sparks', 'I Wish I Looked A Little Better');
    final String bonnie = _p('Bonnie Tyler', 'Holding Out For A Hero');
    final String cars = _p('The Cars', 'Moving In Stereo');
    final Map<String, double> b = <String, double>{
      antarctica: 172,
      detroit: 81.6,
      sparks: 156,
      bonnie: 150,
      cars: 165, // fuera de la lista: solo como referencia
    };
    // Sin cars (165) nada queda a <= 8 % de 172: antes ganaba el 81.6.
    final List<String> rest = <String>[detroit, sparks, bonnie];
    for (int seed = 0; seed < 40; seed++) {
      final List<String> out = stationSmartShuffle(
        rest,
        Random(seed),
        after: antarctica,
        bpmOf: (String p) => b[p] ?? 0,
      );
      expect(out.toSet().length, rest.length);
      // El 81.6 queda al final: ningun par ~2:1 antes de agotar las demas.
      expect(out.last, detroit, reason: 'seed $seed');
      double prev = 172;
      for (final String p in out.take(out.length - 1)) {
        expect(
          stationBpmOctaveNear(prev, b[p]!),
          isFalse,
          reason: 'seed $seed $p',
        );
        prev = b[p]!;
      }
    }
  });

  test(
    '3.2.49: sin directa conocida, una sin BPM antes que el medio tiempo',
    () {
      final String half = _p('Half', 'Tema');
      final String half2 = _p('Half Dos', 'Tema');
      final String unknown = _p('Sin Dato', 'Tema');
      double bo(String p) =>
          p == billy ? 168 : (p == half ? 86 : (p == half2 ? 84 : 0));
      for (int seed = 0; seed < 10; seed++) {
        final List<String> out = stationSmartShuffle(
          <String>[half, half2, unknown],
          Random(seed),
          after: billy,
          bpmOf: bo,
        );
        expect(out.first, unknown, reason: 'seed $seed');
      }
      // Si solo queda medio tiempo, igual entra (la cola no para).
      expect(
        stationSmartShuffle(
          <String>[half, half2],
          Random(3),
          after: billy,
          bpmOf: bo,
        ).toSet(),
        <String>{half, half2},
      );
    },
  );
  test('sin cercana ni medio tiempo: la mas cercana (rampa gradual)', () {
    final String a = _p('Uno', 'Tema');
    final String c = _p('Dos', 'Tema');
    final String d = _p('Tres', 'Tema');
    final Map<String, double> b = <String, double>{
      billy: 168,
      a: 110,
      c: 140,
      d: 125,
    };
    for (int seed = 0; seed < 20; seed++) {
      final List<String> out = stationSmartShuffle(
        <String>[a, c, d],
        Random(seed),
        after: billy,
        bpmOf: (String p) => b[p] ?? 0,
      );
      expect(out, <String>[c, d, a], reason: 'seed $seed');
    }
  });

  test('relleno de la Radio: 10 de 40 candidatas, en cadena desde la ultima '
      'de la cola', () {
    final List<String> cands = <String>[];
    final Map<String, double> b = <String, double>{billy: 168};
    for (int i = 0; i < 40; i++) {
      final String p = _p('Artista $i', 'Tema $i');
      cands.add(p);
      // Mitad lentas (80-99), mitad rapidas (150-169).
      b[p] = i.isEven ? 80.0 + i ~/ 2 : 150.0 + i ~/ 2;
    }
    for (int seed = 0; seed < 20; seed++) {
      final List<String> out = stationRefillOrder(
        cands,
        Random(seed),
        after: billy,
        count: kStationRefillBatchForTest,
        bpmOf: (String p) => b[p] ?? 0,
      );
      expect(out.length, kStationRefillBatchForTest);
      expect(out.toSet().length, out.length);
      double prev = 168;
      for (final String p in out) {
        expect(stationBpmNear(prev, b[p]!), isTrue, reason: 'seed $seed $p');
        prev = b[p]!;
      }
    }
    expect(stationRefillOrder(cands, Random(1), count: 0), isEmpty);
  });

  test('cableado: el relleno ordena por BPM con mas candidatas', () {
    final String src = File(
      'lib${Platform.pathSeparator}providers${Platform.pathSeparator}'
      'vibe_hub_provider.dart',
    ).readAsStringSync();
    expect(src.contains('want * kStationRefillPool'), isTrue);
    expect(src.contains('pick = stationRefillOrder('), isTrue);
    expect(src.contains('preloadQueueBpmFromStore('), isTrue);
    expect(kStationRefillPool, greaterThanOrEqualTo(3));
  });
}

const int kStationRefillBatchForTest = 10;
