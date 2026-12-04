// C2 similitud (Gabriel 2026-12-04, t569u): matematica pura de "canciones
// parecidas". Sin disco, sin Rust, sin modulos: lo que depende de otros
// (BPM, tonalidad, energia, artista) llega como funcion.
//
// Medido en la box (Tanda 2, 26 semillas, juicio manual, precision@10
// estricta): base 6,92 -> 8,04 con 0,3*coseno centrado + 0,7*coseno LDA.
// Las reglas suaves (BPM, tonalidad, energia) son las de la variante B de la
// Tanda 1; la penalizacion suave por artista repetido cuesta 0,27 de
// precision@10 y sube de 7,7 a 8,6 artistas distintos por cada 10.
import 'dart:convert';
import 'dart:math' as math;
import 'dart:typed_data';

/// Peso del coseno LDA en el puntaje (el resto es el coseno centrado).
const double kSimLdaMix = 0.7;

/// Reglas suaves (variante B, Tanda 1).
const double kSimBpmBonus = 0.05;
const double kSimBpmTolerance = 0.06;
const double kSimEnergyBonus = 0.04;
const double kSimEnergySpan = 0.35;
const double kSimKeyBonus = 0.02;
const double kSimKeyClash = 0.01;

/// Penalizacion por cada cancion del mismo artista ya elegida.
const double kSimSameArtistPenalty = 0.02;

/// Candidatas que se miran antes de aplicar la penalizacion de artista.
const int kSimRankWindow = 400;

/// Vector unitario de 320 float32 little-endian en base64 (paquete v1).
List<double> simVecFromBase64(String b64) {
  final Uint8List bytes = base64Decode(b64);
  final ByteData bd = ByteData.sublistView(bytes);
  return List<double>.generate(
    bytes.length ~/ 4,
    (int i) => bd.getFloat32(i * 4, Endian.little),
  );
}

String simVecToBase64(List<double> v) {
  final ByteData bd = ByteData(v.length * 4);
  for (int i = 0; i < v.length; i++) {
    bd.setFloat32(i * 4, v[i], Endian.little);
  }
  return base64Encode(bd.buffer.asUint8List());
}

List<double> simL2(List<double> v) {
  double s = 0;
  for (final double x in v) {
    s += x * x;
  }
  final double n = math.max(math.sqrt(s), 1e-12);
  return <double>[for (final double x in v) x / n];
}

/// Media de recortes con RMS > [rmsMinDb] (todos si ninguno pasa), unitaria.
List<double> simTrackVector(
  List<List<double>> clips,
  List<double> rmsDb, {
  double rmsMinDb = -45,
}) {
  final List<int> keep = <int>[
    for (int i = 0; i < clips.length; i++)
      if (rmsDb[i] > rmsMinDb) i,
  ];
  final List<int> use = keep.isEmpty
      ? List<int>.generate(clips.length, (int i) => i)
      : keep;
  final int d = clips.first.length;
  final List<double> m = List<double>.filled(d, 0);
  for (final int i in use) {
    for (int j = 0; j < d; j++) {
      m[j] += clips[i][j];
    }
  }
  return simL2(<double>[for (final double x in m) x / use.length]);
}

/// Media de la biblioteca (lo que se resta antes del coseno).
List<double> simMean(Iterable<List<double>> vecs) {
  List<double>? acc;
  int n = 0;
  for (final List<double> v in vecs) {
    acc ??= List<double>.filled(v.length, 0);
    for (int j = 0; j < v.length; j++) {
      acc[j] += v[j];
    }
    n++;
  }
  if (acc == null) return const <double>[];
  return <double>[for (final double x in acc) x / n];
}

List<double> simCenter(List<double> v, List<double> mean) => simL2(<double>[
  for (int j = 0; j < v.length; j++) v[j] - (mean.isEmpty ? 0 : mean[j]),
]);

double simDot(List<double> a, List<double> b) {
  double s = 0;
  for (int j = 0; j < a.length; j++) {
    s += a[j] * b[j];
  }
  return s;
}

/// Proyeccion LDA versionada (`similitud_lda.json`, herramienta C1).
class SimLda {
  const SimLda({
    required this.version,
    required this.mix,
    required this.mu,
    required this.w,
  });

  final String version;
  final double mix;
  final List<double> mu;

  /// Filas = dimension del embedding (320); columnas = dim LDA (12).
  final List<List<double>> w;

  int get dim => w.isEmpty ? 0 : w.first.length;

  factory SimLda.fromJson(Map<String, dynamic> j) {
    List<double> nums(Object? o) => <double>[
      for (final Object? x in (o as List<Object?>)) (x as num).toDouble(),
    ];
    return SimLda(
      version: j['version'] as String,
      mix: (j['mezcla'] as num?)?.toDouble() ?? kSimLdaMix,
      mu: nums(j['mu']),
      w: <List<double>>[
        for (final Object? r in j['W'] as List<Object?>) nums(r),
      ],
    );
  }

  /// Vector centrado -> espacio LDA unitario.
  List<double> project(List<double> centered) {
    final int k = dim;
    final List<double> z = List<double>.filled(k, 0);
    for (int i = 0; i < centered.length; i++) {
      final double x = centered[i] - mu[i];
      final List<double> row = w[i];
      for (int c = 0; c < k; c++) {
        z[c] += x * row[c];
      }
    }
    return simL2(z);
  }
}

/// Un vector listo para comparar: centrado y su proyeccion LDA.
class SimPoint {
  const SimPoint(this.centered, this.lda);
  final List<double> centered;
  final List<double>? lda;
}

SimPoint simPoint(List<double> vec, List<double> mean, SimLda? lda) {
  final List<double> c = simCenter(vec, mean);
  return SimPoint(c, lda?.project(c));
}

/// Puntaje de sonido: (1-mix)*coseno centrado + mix*coseno LDA.
double simSoundScore(SimPoint a, SimPoint b, {double mix = kSimLdaMix}) {
  final double c = simDot(a.centered, b.centered);
  if (a.lda == null || b.lda == null) return c;
  return (1 - mix) * c + mix * simDot(a.lda!, b.lda!);
}

/// BPM compatible: +-6 % directo, a medio o a doble tiempo.
bool simBpmCompatible(double a, double b) {
  if (a <= 0 || b <= 0) return false;
  for (final double f in const <double>[1, 0.5, 2]) {
    if ((b * f - a).abs() / a <= kSimBpmTolerance) return true;
  }
  return false;
}

/// Reglas suaves de la variante B. Lo desconocido (null) no suma ni resta.
double simRulesBonus({
  double? bpmSeed,
  double? bpmCand,
  double? energySeed,
  double? energyCand,
  bool? keyCompatible,
}) {
  double s = 0;
  if (bpmSeed != null &&
      bpmCand != null &&
      simBpmCompatible(bpmSeed, bpmCand)) {
    s += kSimBpmBonus;
  }
  if (energySeed != null && energyCand != null) {
    final double d = (energySeed - energyCand).abs() / kSimEnergySpan;
    s += kSimEnergyBonus * (1 - math.min(d, 1));
  }
  if (keyCompatible == true) s += kSimKeyBonus;
  if (keyCompatible == false) s -= kSimKeyClash;
  return s;
}

class SimHit {
  const SimHit(this.path, this.score);
  final String path;
  final double score;
}

/// Las [n] mas parecidas a [seed] entre [points] (sin [seed], sin [exclude]).
/// Puntaje = sonido + reglas; la penalizacion de artista se aplica al elegir
/// (cada elegida del mismo artista resta [kSimSameArtistPenalty]).
List<SimHit> simRank({
  required String seed,
  required Map<String, SimPoint> points,
  int n = 40,
  bool Function(String path)? exclude,
  double mix = kSimLdaMix,
  double? Function(String path)? bpmOf,
  double? Function(String path)? energyOf,
  String? Function(String path)? camelotOf,
  bool Function(String a, String b)? keyCompatible,
  String Function(String path)? artistOf,
}) {
  final SimPoint? s = points[seed];
  if (s == null || n <= 0) return const <SimHit>[];
  final double? bs = bpmOf?.call(seed);
  final double? es = energyOf?.call(seed);
  final String? ks = camelotOf?.call(seed);
  final List<SimHit> all = <SimHit>[];
  points.forEach((String p, SimPoint v) {
    if (p == seed || (exclude?.call(p) ?? false)) return;
    bool? kc;
    final String? kp = camelotOf?.call(p);
    if (keyCompatible != null &&
        ks != null &&
        kp != null &&
        ks.isNotEmpty &&
        kp.isNotEmpty) {
      kc = keyCompatible(ks, kp);
    }
    all.add(
      SimHit(
        p,
        simSoundScore(s, v, mix: mix) +
            simRulesBonus(
              bpmSeed: bs,
              bpmCand: bpmOf?.call(p),
              energySeed: es,
              energyCand: energyOf?.call(p),
              keyCompatible: kc,
            ),
      ),
    );
  });
  all.sort((SimHit a, SimHit b) {
    final int c = b.score.compareTo(a.score);
    return c != 0 ? c : a.path.compareTo(b.path);
  });
  if (artistOf == null) return all.take(n).toList();
  final List<SimHit> window = all.take(math.max(kSimRankWindow, n)).toList();
  final Map<String, int> count = <String, int>{};
  final List<SimHit> out = <SimHit>[];
  while (out.length < n && window.isNotEmpty) {
    int best = 0;
    double bestScore = double.negativeInfinity;
    for (int i = 0; i < window.length; i++) {
      final String a = artistOf(window[i].path);
      final double sc =
          window[i].score -
          kSimSameArtistPenalty * (a.isEmpty ? 0 : (count[a] ?? 0));
      if (sc > bestScore) {
        bestScore = sc;
        best = i;
      }
    }
    final SimHit h = window.removeAt(best);
    final String a = artistOf(h.path);
    if (a.isNotEmpty) count[a] = (count[a] ?? 0) + 1;
    out.add(SimHit(h.path, bestScore));
  }
  return out;
}
