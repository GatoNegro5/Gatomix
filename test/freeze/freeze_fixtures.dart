// DIF-48: datos sinteticos fijos de las pruebas de congelamiento de la cola
// de Radio y del filtro Fiesta. Solo rutas de texto: nada se lee de disco,
// nada toca ReGenial, el audio ni la red. No es un test (sin _test.dart).
import 'dart:math';

import 'package:gatomix/core/fiesta_dance.dart';
import 'package:gatomix/core/genre_stations.dart';

String freezePath(String block, String artist, String title) =>
    'C:/GmxFreeze/$block/$artist - $title.mp3';

/// Sub-genero = carpeta (sin indice de generos ni archivos).
String? freezeBlockOf(String path) {
  final List<String> parts = path.split('/');
  return parts.length >= 2 ? parts[parts.length - 2] : null;
}

/// 24 pistas: 3 bloques, artistas repetidos, BPM con huecos, pistas sin
/// BPM (0) y pares de medio/doble tiempo (84 frente a 168).
final Map<String, double> kRadioBpm = <String, double>{
  freezePath('salsa', 'Oscar D Leon', 'Lloraras'): 96,
  freezePath('salsa', 'Oscar D Leon', 'Detalles'): 98,
  freezePath('salsa', 'Marc Anthony', 'Valio La Pena'): 94,
  freezePath('salsa', 'Marc Anthony', 'Vivir Mi Vida'): 100,
  freezePath('salsa', 'Victor Manuelle', 'Tengo Ganas'): 92,
  freezePath('salsa', 'Gilberto Santa Rosa', 'Conciencia'): 0,
  freezePath('salsa', 'Gilberto Santa Rosa', 'Que Alguien Me Diga'): 102,
  freezePath('salsa', 'Grupo Niche', 'Cali Pachanguero'): 188,
  freezePath('rock', 'Billy Squier', 'All Night Long'): 168,
  freezePath('rock', 'Foreigner', 'Lockin Forension'): 86,
  freezePath('rock', 'ZZ Top', 'Got Me Under Pressure'): 157,
  freezePath('rock', 'Foreigner', 'Women'): 156,
  freezePath('rock', 'Loverboy', 'Working For The Weekend'): 148,
  freezePath('rock', 'Kiss', 'Actrack04'): 145,
  freezePath('rock', 'Queen', 'Dont Stop Me Now'): 156,
  freezePath('rock', 'Queen', 'Another One Bites The Dust'): 110,
  freezePath('pop', 'Madonna', 'Holiday'): 116,
  freezePath('pop', 'Madonna', 'Into The Groove'): 0,
  freezePath('pop', 'Prince', 'Kiss'): 112,
  freezePath('pop', 'Cyndi Lauper', 'Girls Just Want'): 120,
  freezePath('pop', 'Hombres G', 'Voy A Pasarmelo Bien'): 148,
  freezePath('pop', 'Mecano', 'Hoy No Me Puedo Levantar'): 84,
  freezePath('pop', 'Michael Jackson', 'Billie Jean'): 117,
  freezePath('pop', 'Michael Jackson', 'Beat It'): 139,
};

/// Tonalidad Camelot de algunas (el resto sin dato).
final Map<String, String> kRadioKey = <String, String>{
  freezePath('pop', 'Madonna', 'Holiday'): '8B',
  freezePath('pop', 'Prince', 'Kiss'): '9B',
  freezePath('pop', 'Michael Jackson', 'Billie Jean'): '10A',
  freezePath('rock', 'Queen', 'Dont Stop Me Now'): '8B',
  freezePath('rock', 'ZZ Top', 'Got Me Under Pressure'): '9A',
  freezePath('salsa', 'Marc Anthony', 'Vivir Mi Vida'): '11B',
};

double radioBpmOf(String p) => kRadioBpm[p] ?? 0;
String? radioKeyOf(String p) => kRadioKey[p];

class RadioCase {
  const RadioCase(
    this.name,
    this.seed, {
    this.after,
    this.harmonic = true,
    this.withKeys = false,
    this.refillCount,
    this.only,
  });
  final String name;
  final int seed;
  final String? after;
  final bool harmonic;
  final bool withKeys;

  /// Con valor: [stationRefillOrder] (relleno de la Radio) con ese count.
  final int? refillCount;

  /// Subconjunto de pistas (null = las 24).
  final String? only;
}

final String kBilly = freezePath('rock', 'Billy Squier', 'All Night Long');

final List<RadioCase> kRadioCases = <RadioCase>[
  RadioCase('radio_armonica_s7_tras_billy', 7, after: kBilly),
  const RadioCase('radio_armonica_s42_sin_previa', 42),
  RadioCase('radio_armonica_tonalidad_s3', 3, after: kBilly, withKeys: true),
  const RadioCase('radio_sin_bpm_s3', 3, harmonic: false),
  RadioCase('radio_relleno_s11_count5', 11, after: kBilly, refillCount: 5),
  RadioCase('radio_rock_s5_tras_billy', 5, after: kBilly, only: 'rock'),
];

List<String> radioTracksFor(RadioCase c) => <String>[
  for (final String p in kRadioBpm.keys)
    if (p != c.after && (c.only == null || freezeBlockOf(p) == c.only)) p,
];

List<String> runRadioCase(RadioCase c) {
  final List<String> tracks = radioTracksFor(c);
  final Random rng = Random(c.seed);
  if (c.refillCount != null) {
    return stationRefillOrder(
      tracks,
      rng,
      after: c.after,
      count: c.refillCount!,
      bpmOf: radioBpmOf,
      keyOf: c.withKeys ? radioKeyOf : null,
      dnaOf: (String _) => null,
    );
  }
  return stationSmartShuffle(
    tracks,
    rng,
    after: c.after,
    blockOf: freezeBlockOf,
    bpmOf: c.harmonic ? radioBpmOf : null,
    keyOf: c.withKeys ? radioKeyOf : null,
    dnaOf: (String _) => null,
  );
}

// ------------------------------------------------------------- Fiesta

DanceInputs _in(
  double clarity,
  double density,
  double rms,
  double bass,
  double bright,
  double energy,
  double bpm, [
  double? prob,
]) => DanceInputs(
  prob: prob,
  pulse: DancePulse(clarity: clarity, onsetRate: 3, tempo: bpm),
  beatDensity: density,
  rms: rms,
  bass: bass,
  brightness: bright,
  energyRaw: energy,
  bpm: bpm,
);

String fiestaPath(String sub, int i) => 'C:/GmxFreeze/fiesta/$sub/T$i - Tema $i.mp3';

/// 12 de salsa (variadas), 5 de rock (menos que minPerSub = 8), 3 de baladas
/// sin medir. Marcas manuales: una siempre y una nunca.
final Map<String, List<String>> kFiestaGroups = <String, List<String>>{
  'salsa': <String>[for (int i = 0; i < 12; i++) fiestaPath('salsa', i)],
  'rock': <String>[for (int i = 0; i < 5; i++) fiestaPath('rock', i)],
  'baladas': <String>[for (int i = 0; i < 3; i++) fiestaPath('baladas', i)],
};

final Map<String, DanceInputs> kFiestaInputs = <String, DanceInputs>{
  for (int i = 0; i < 12; i++)
    fiestaPath('salsa', i): _in(
      0.30 + 0.055 * i,
      0.13 + 0.03 * i,
      0.62 + 0.008 * i,
      0.17 + 0.035 * i,
      0.37 + 0.02 * i,
      0.30 + 0.05 * i,
      90 + 3.0 * i,
      i / 11,
    ),
  fiestaPath('rock', 0): _in(0.95, 0.45, 0.71, 0.5, 0.55, 0.9, 128, 0.95),
  fiestaPath('rock', 1): _in(0.77, 0.30, 0.68, 0.4, 0.50, 0.7, 120, 0.72),
  fiestaPath('rock', 2): _in(0.40, 0.15, 0.63, 0.2, 0.40, 0.35, 84, 0.20),
  fiestaPath('rock', 3): _in(0.60, 0.25, 0.66, 0.3, 0.45, 0.6, 140, 0.50),
  // rock 4 sin medir.
};

final Map<String, FiestaMark> kFiestaMarks = <String, FiestaMark>{
  fiestaPath('salsa', 0): FiestaMark.always,
  fiestaPath('salsa', 11): FiestaMark.never,
};

class FiestaCase {
  const FiestaCase(this.name, this.mode, {this.measured = true});
  final String name;
  final FiestaDanceMode mode;

  /// false: nada medido ni marcado (biblioteca sin analizar).
  final bool measured;
}

const List<FiestaCase> kFiestaCases = <FiestaCase>[
  FiestaCase('fiesta_auto', FiestaDanceMode.auto),
  FiestaCase('fiesta_manual', FiestaDanceMode.manual),
  FiestaCase('fiesta_todas', FiestaDanceMode.todas),
  FiestaCase('fiesta_auto_sin_medir', FiestaDanceMode.auto, measured: false),
];

Map<String, Object?> runFiestaCase(FiestaCase c) {
  final FiestaSelection s = fiestaDanceSelect(
    kFiestaGroups,
    mode: c.mode,
    inputsOf: (String p) => c.measured ? kFiestaInputs[p] : null,
    markOf: (String p) => c.measured ? kFiestaMarks[p] : null,
  );
  final List<String> whyKeys = s.why.keys.toList()..sort();
  return <String, Object?>{
    'groups': s.groups,
    'why': <String, String>{for (final String k in whyKeys) k: s.why[k]!.name},
  };
}

/// Puntaje bailable 0-100 de cada pista medida, redondeado a 4 decimales.
Map<String, String> fiestaScores() {
  final List<String> keys = kFiestaInputs.keys.toList()..sort();
  return <String, String>{
    for (final String k in keys)
      k: danceScore(
            kFiestaInputs[k]!,
            sub: k.contains('/salsa/') ? 'salsa' : 'rock',
          )?.toStringAsFixed(4) ??
          'null',
  };
}

/// Constantes del filtro Fiesta aprobadas. DIF-80: Gabriel reemplazo la
/// regla el 2026-12-09 (pt699u): Auto = probabilidad bailable >= 0.70.
final Map<String, num> kFiestaConstants = <String, num>{
  'kFiestaDanceProbMin': kFiestaDanceProbMin,
  'kDancePulseContrast': kDancePulseContrast,
  'kFiestaFeatureWindows': kFiestaFeatureStarts.length,
};

/// Rasgos fijos de una pista para congelar el modelo bailable.
const Map<String, double> kFiestaModelProbe = <String, double>{
  'flux': 0.5,
  'lowFlux': 0.45,
  'onsetRate': 3.0,
  'clarity': 0.8,
  'percShare': 0.05,
  'dynDb': 9.0,
};

/// Constantes de la cola de Radio aprobadas (v3.2.49).
const Map<String, num> kRadioConstants = <String, num>{
  'kStationBpmStep': kStationBpmStep,
  'kStationBlockMin': kStationBlockMin,
  'kStationBlockMax': kStationBlockMax,
  'kStationWarmWindow': kStationWarmWindow,
  'kStationStoreWarm': kStationStoreWarm,
  'kStationRefillPool': kStationRefillPool,
};
