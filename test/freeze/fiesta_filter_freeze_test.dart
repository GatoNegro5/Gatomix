// DIF-48 congelamiento 3/4: filtro Fiesta bailable (v3.2.49).
//
// Fija lo que hoy decide `fiestaDanceSelect` (modos Auto, Manual, Todas y
// Auto sin nada medido), el motivo por pista que ve el dialogo Revisar
// Fiesta, el puntaje `danceScore` de 16 pistas sinteticas y las constantes
// aprobadas (piso de energia 0.39, contraste del pulso 3 que saco a White
// Wedding, piso de puntaje 35, 65 % por sub-genero, minimo 8).
// Capturado el 2026-11-30 sobre v3029 (3ad9a20).
// DIF-80: Gabriel reemplazo la regla el 2026-12-09 (pt699u, "excluir para
// Fiesta solo lo que se baile chevere"): Auto = marcas mandan, sin analizar
// NO entra, entra solo con probabilidad bailable >= 0.70 (modelo de 6
// rasgos del audio, validado en un grupo aparte). Sin relleno a 8 ni 65 %.
//
// Si falla: cambio que canciones entran a Fiesta. No se actualiza sin
// pedido explicito de Gabriel que nombre el filtro Fiesta; si no, revertir.
//
// Pura: sin disco, sin audio, sin Rust, sin red, sin ReGenial.
import 'package:flutter_test/flutter_test.dart';
import 'package:gatomix/core/fiesta_dance.dart';

import 'freeze_fixtures.dart';

String _short(String p) =>
    p.replaceFirst('C:/GmxFreeze/fiesta/', '').replaceFirst(RegExp(r'\.mp3$'), '');

const Map<String, Map<String, List<String>>> kFiestaGroupsGolden =
    <String, Map<String, List<String>>>{
  'fiesta_auto': <String, List<String>>{
    'salsa': <String>[
      'salsa/T0 - Tema 0',
      'salsa/T8 - Tema 8',
      'salsa/T9 - Tema 9',
      'salsa/T10 - Tema 10',
    ],
    'rock': <String>[
      'rock/T0 - Tema 0',
      'rock/T1 - Tema 1',
    ],
  },
  'fiesta_manual': <String, List<String>>{
    'salsa': <String>[
      'salsa/T0 - Tema 0',
    ],
  },
  'fiesta_todas': <String, List<String>>{
    'salsa': <String>[
      'salsa/T0 - Tema 0',
      'salsa/T1 - Tema 1',
      'salsa/T2 - Tema 2',
      'salsa/T3 - Tema 3',
      'salsa/T4 - Tema 4',
      'salsa/T5 - Tema 5',
      'salsa/T6 - Tema 6',
      'salsa/T7 - Tema 7',
      'salsa/T8 - Tema 8',
      'salsa/T9 - Tema 9',
      'salsa/T10 - Tema 10',
      'salsa/T11 - Tema 11',
    ],
    'rock': <String>[
      'rock/T0 - Tema 0',
      'rock/T1 - Tema 1',
      'rock/T2 - Tema 2',
      'rock/T3 - Tema 3',
      'rock/T4 - Tema 4',
    ],
    'baladas': <String>[
      'baladas/T0 - Tema 0',
      'baladas/T1 - Tema 1',
      'baladas/T2 - Tema 2',
    ],
  },
  'fiesta_auto_sin_medir': <String, List<String>>{},
};

const Map<String, Map<String, String>> kFiestaWhyGolden =
    <String, Map<String, String>>{
  'fiesta_auto': <String, String>{
    'baladas/T0 - Tema 0': 'unmeasured',
    'baladas/T1 - Tema 1': 'unmeasured',
    'baladas/T2 - Tema 2': 'unmeasured',
    'rock/T0 - Tema 0': 'top',
    'rock/T1 - Tema 1': 'top',
    'rock/T2 - Tema 2': 'low',
    'rock/T3 - Tema 3': 'low',
    'rock/T4 - Tema 4': 'unmeasured',
    'salsa/T0 - Tema 0': 'marked',
    'salsa/T1 - Tema 1': 'low',
    'salsa/T10 - Tema 10': 'top',
    'salsa/T11 - Tema 11': 'banned',
    'salsa/T2 - Tema 2': 'low',
    'salsa/T3 - Tema 3': 'low',
    'salsa/T4 - Tema 4': 'low',
    'salsa/T5 - Tema 5': 'low',
    'salsa/T6 - Tema 6': 'low',
    'salsa/T7 - Tema 7': 'low',
    'salsa/T8 - Tema 8': 'top',
    'salsa/T9 - Tema 9': 'top',
  },
  'fiesta_manual': <String, String>{
    'baladas/T0 - Tema 0': 'low',
    'baladas/T1 - Tema 1': 'low',
    'baladas/T2 - Tema 2': 'low',
    'rock/T0 - Tema 0': 'low',
    'rock/T1 - Tema 1': 'low',
    'rock/T2 - Tema 2': 'low',
    'rock/T3 - Tema 3': 'low',
    'rock/T4 - Tema 4': 'low',
    'salsa/T0 - Tema 0': 'marked',
    'salsa/T1 - Tema 1': 'low',
    'salsa/T10 - Tema 10': 'low',
    'salsa/T11 - Tema 11': 'banned',
    'salsa/T2 - Tema 2': 'low',
    'salsa/T3 - Tema 3': 'low',
    'salsa/T4 - Tema 4': 'low',
    'salsa/T5 - Tema 5': 'low',
    'salsa/T6 - Tema 6': 'low',
    'salsa/T7 - Tema 7': 'low',
    'salsa/T8 - Tema 8': 'low',
    'salsa/T9 - Tema 9': 'low',
  },
  'fiesta_todas': <String, String>{

  },
  'fiesta_auto_sin_medir': <String, String>{
    'baladas/T0 - Tema 0': 'unmeasured',
    'baladas/T1 - Tema 1': 'unmeasured',
    'baladas/T2 - Tema 2': 'unmeasured',
    'rock/T0 - Tema 0': 'unmeasured',
    'rock/T1 - Tema 1': 'unmeasured',
    'rock/T2 - Tema 2': 'unmeasured',
    'rock/T3 - Tema 3': 'unmeasured',
    'rock/T4 - Tema 4': 'unmeasured',
    'salsa/T0 - Tema 0': 'unmeasured',
    'salsa/T1 - Tema 1': 'unmeasured',
    'salsa/T10 - Tema 10': 'unmeasured',
    'salsa/T11 - Tema 11': 'unmeasured',
    'salsa/T2 - Tema 2': 'unmeasured',
    'salsa/T3 - Tema 3': 'unmeasured',
    'salsa/T4 - Tema 4': 'unmeasured',
    'salsa/T5 - Tema 5': 'unmeasured',
    'salsa/T6 - Tema 6': 'unmeasured',
    'salsa/T7 - Tema 7': 'unmeasured',
    'salsa/T8 - Tema 8': 'unmeasured',
    'salsa/T9 - Tema 9': 'unmeasured',
  },
};

const Map<String, String> kFiestaScoreGolden = <String, String>{
  'rock/T0 - Tema 0': '90.1664',
  'rock/T1 - Tema 1': '58.4049',
  'rock/T2 - Tema 2': '17.7469',
  'rock/T3 - Tema 3': '40.5506',
  'salsa/T0 - Tema 0': '17.1811',
  'salsa/T1 - Tema 1': '20.9404',
  'salsa/T10 - Tema 10': '85.7244',
  'salsa/T11 - Tema 11': '94.2765',
  'salsa/T2 - Tema 2': '30.3428',
  'salsa/T3 - Tema 3': '36.1697',
  'salsa/T4 - Tema 4': '42.2498',
  'salsa/T5 - Tema 5': '48.6130',
  'salsa/T6 - Tema 6': '55.2893',
  'salsa/T7 - Tema 7': '62.3087',
  'salsa/T8 - Tema 8': '69.7010',
  'salsa/T9 - Tema 9': '77.4963',
};

void main() {
  test('constantes del filtro Fiesta sin cambios', () {
    expect(kFiestaConstants, <String, num>{
      'kFiestaDanceProbMin': 0.70,
      'kDancePulseContrast': 3,
      'kFiestaFeatureWindows': 3,
    });
    expect(FiestaDanceMode.values.map((FiestaDanceMode m) => m.name).toList(),
        <String>['auto', 'manual', 'todas']);
  });

  test('DIF-80 modelo bailable congelado (rasgos y probabilidad)', () {
    expect(kFiestaModelFeatures, <String>[
      'flux',
      'lowFlux',
      'onsetRate',
      'clarity',
      'percShare',
      'dynDb',
    ]);
    expect(fiestaDanceProb(kFiestaModelProbe).toStringAsFixed(4), '0.9890');
  });

  test('puntaje bailable congelado (4 decimales)', () {
    expect(
      fiestaScores().map((String k, String v) => MapEntry<String, String>(_short(k), v)),
      kFiestaScoreGolden,
    );
  });

  for (final FiestaCase c in kFiestaCases) {
    test('seleccion congelada: ${c.name}', () {
      final Map<String, Object?> r = runFiestaCase(c);
      final Map<String, List<String>> groups =
          r['groups']! as Map<String, List<String>>;
      final Map<String, String> why = r['why']! as Map<String, String>;
      expect(
        groups.map((String k, List<String> v) =>
            MapEntry<String, List<String>>(k, v.map(_short).toList())),
        kFiestaGroupsGolden[c.name],
        reason: 'el filtro Fiesta cambio (${c.name}): revertir',
      );
      expect(
        why.map((String k, String v) => MapEntry<String, String>(_short(k), v)),
        kFiestaWhyGolden[c.name],
      );
    });
  }

  test('la marca manual siempre gana (siempre entra / nunca entra)', () {
    for (final FiestaCase c in kFiestaCases.where((FiestaCase c) =>
        c.measured && c.mode != FiestaDanceMode.todas)) {
      final Map<String, List<String>> g =
          runFiestaCase(c)['groups']! as Map<String, List<String>>;
      final List<String> all = g.values.expand((List<String> v) => v).toList();
      expect(all, contains(fiestaPath('salsa', 0)), reason: c.name);
      expect(all, isNot(contains(fiestaPath('salsa', 11))), reason: c.name);
    }
  });
}
