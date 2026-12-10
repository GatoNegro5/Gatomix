// 3.2.47 Modo Fiesta bailable (Gabriel t348u + t349u): puntaje 0-100 en
// Dart puro (sin FFI nuevo ni bindings) y seleccion por sub-genero con piso
// absoluto de energia y marcas manuales. Solo dart:*, para poder calibrarlo
// fuera de Flutter.
import 'dart:math' as math;
import 'dart:typed_data';

/// Modo del filtro de Fiesta: Auto (puntaje + marcas), Manual (solo las
/// marcadas siempre) o Todas (como antes de 3.2.47).
enum FiestaDanceMode { auto, manual, todas }

const Map<FiestaDanceMode, String> kFiestaDanceLabels =
    <FiestaDanceMode, String>{
      FiestaDanceMode.auto: 'Auto',
      FiestaDanceMode.manual: 'Manual',
      FiestaDanceMode.todas: 'Todas',
    };

FiestaDanceMode fiestaDanceModeFrom(Object? v) {
  for (final FiestaDanceMode m in FiestaDanceMode.values) {
    if (m.name == v) return m;
  }
  return FiestaDanceMode.auto;
}

/// Marca manual por pista: siempre (gana al piso) o nunca.
enum FiestaMark { always, never }

/// Piso absoluto de energia (t349u): compuesto `energyRaw` de la biblioteca
/// por debajo del cual un tema es "flojo" y nunca entra a Fiesta salvo
/// marca manual. Calibrado (3.2.47, 891 pistas medidas): percentil 10 =
/// 0.390; con 0.41 (p20) caian temas fuertes como Rebel Yell o How Gee.
const double kFiestaEnergyFloor = 0.39;

/// 3.2.48: contraste de la claridad del pulso (exponente). La claridad se
/// satura en 1.0 en casi todo lo de pista; sin contraste un pulso ambiguo
/// (Billy Idol - White Wedding: 0.77, el menor de las 16 que sonaban en
/// New Wave y Punk) casi no restaba. Con 3, 0.77 vale 0.46 y 1.0 sigue en 1.
const double kDancePulseContrast = 3;

/// Piso absoluto del puntaje bailable (0-100).
const double kFiestaScoreFloor = 35;

/// Dentro de cada sub-genero se queda la parte de arriba (percentil).
const double kFiestaKeepShare = 0.65;

/// Minimo de pistas por sub-genero para que la rotacion no pare (un set).
const int kFiestaMinPerSub = 8;

/// Analisis de pulso: PCM mono a esta tasa, dos ventanas.
const int kDancePcmRate = 11025;
const int kDanceWindowSecs = 12;
const List<double> kDanceWindowFracs = <double>[0.25, 0.60];

/// Anclas p10/p90 de la biblioteca (calibracion 3.2.47, 891 pistas).
const List<double> kDanceBeatAnchor = <double>[0.129, 0.463];
const List<double> kDanceRmsAnchor = <double>[0.629, 0.722];
const List<double> kDanceBassAnchor = <double>[0.176, 0.574];
const List<double> kDanceBrightAnchor = <double>[0.368, 0.584];

double _norm(double v, List<double> a) =>
    ((v - a[0]) / (a[1] - a[0])).clamp(0.0, 1.0).toDouble();

/// Pulso medido del audio: claridad 0-1 (autocorrelacion de la envolvente
/// de onsets), onsets por segundo y tempo del pico (BPM).
class DancePulse {
  const DancePulse({
    required this.clarity,
    required this.onsetRate,
    required this.tempo,
  });

  final double clarity;
  final double onsetRate;
  final double tempo;

  Map<String, Object> toJson() => <String, Object>{
    'clarity': double.parse(clarity.toStringAsFixed(4)),
    'onsetRate': double.parse(onsetRate.toStringAsFixed(3)),
    'tempo': double.parse(tempo.toStringAsFixed(1)),
  };

  static DancePulse? fromJson(Object? raw) {
    if (raw is! Map) return null;
    final Object? c = raw['clarity'];
    final Object? o = raw['onsetRate'];
    final Object? t = raw['tempo'];
    if (c is! num || o is! num || t is! num) return null;
    return DancePulse(
      clarity: c.toDouble().clamp(0.0, 1.0).toDouble(),
      onsetRate: o.toDouble(),
      tempo: t.toDouble(),
    );
  }

  /// Promedio de varias ventanas (la claridad y los onsets promedian; el
  /// tempo es el de la ventana mas clara).
  static DancePulse? combine(List<DancePulse> w) {
    if (w.isEmpty) return null;
    double c = 0;
    double o = 0;
    DancePulse best = w.first;
    for (final DancePulse p in w) {
      c += p.clarity;
      o += p.onsetRate;
      if (p.clarity > best.clarity) best = p;
    }
    return DancePulse(
      clarity: c / w.length,
      onsetRate: o / w.length,
      tempo: best.tempo,
    );
  }
}

/// Envolvente de onsets (flujo de energia positivo, log) de PCM s16le mono.
List<double> onsetEnvelope(Uint8List pcm, int rate, {int hop = 256}) {
  final int n = pcm.length ~/ 2;
  const int win = 512;
  if (n < win * 4 || rate <= 0) return const <double>[];
  final List<double> e = <double>[];
  for (int start = 0; start + win <= n; start += hop) {
    double s = 0;
    for (int i = 0; i < win; i++) {
      final int o = (start + i) * 2;
      int v = pcm[o] | (pcm[o + 1] << 8);
      if (v >= 0x8000) v -= 0x10000;
      final double x = v / 32768.0;
      s += x * x;
    }
    e.add(math.log(1e-6 + s / win));
  }
  final List<double> flux = List<double>.filled(e.length, 0);
  for (int i = 1; i < e.length; i++) {
    final double d = e[i] - e[i - 1];
    flux[i] = d > 0 ? d : 0;
  }
  return flux;
}

/// Pulso de PCM s16le mono. null si el audio es demasiado corto o mudo.
DancePulse? dancePulseFromPcm(Uint8List pcm, int rate) {
  const int hop = 256;
  final List<double> x = onsetEnvelope(pcm, rate, hop: hop);
  if (x.length < 64) return null;
  final double fps = rate / hop;
  double mean = 0;
  for (final double v in x) {
    mean += v;
  }
  mean /= x.length;
  final List<double> c = <double>[for (final double v in x) v - mean];
  double r0 = 0;
  for (final double v in c) {
    r0 += v * v;
  }
  if (r0 <= 1e-9) return null;
  double r(int lag) {
    double s = 0;
    for (int i = 0; i + lag < c.length; i++) {
      s += c[i] * c[i + lag];
    }
    return s / r0 * c.length / (c.length - lag);
  }

  // Tempo entre 60 y 200 BPM.
  final int minLag = (fps * 60 / 200).floor();
  final int maxLag = math.min((fps * 60 / 60).ceil(), c.length ~/ 2);
  double best = -1;
  int bestLag = minLag;
  for (int lag = minLag; lag <= maxLag; lag++) {
    final double v = r(lag);
    if (v > best) {
      best = v;
      bestLag = lag;
    }
  }
  double tempo = 60 * fps / bestLag;
  // Medio tiempo: si el doble tambien late fuerte, manda el doble. La
  // mitad del retardo cae entre dos cuadros: se mira la vecindad.
  if (tempo < 92) {
    final int h0 = bestLag ~/ 2;
    double hr = -1;
    for (int l = h0 - 1; l <= h0 + 2; l++) {
      if (l >= minLag && l < c.length) hr = math.max(hr, r(l));
    }
    if (hr >= 0.5 * best) tempo *= 2;
  }
  // Onsets: picos locales del flujo sobre media + 1 desvio.
  double sd = 0;
  for (final double v in c) {
    sd += v * v;
  }
  sd = math.sqrt(sd / c.length);
  int peaks = 0;
  for (int i = 1; i + 1 < x.length; i++) {
    if (x[i] > mean + sd && x[i] >= x[i - 1] && x[i] > x[i + 1]) peaks++;
  }
  final double secs = x.length / fps;
  return DancePulse(
    clarity: (best / 0.5).clamp(0.0, 1.0).toDouble(),
    onsetRate: secs > 0 ? peaks / secs : 0,
    tempo: tempo,
  );
}

/// Tempo que se siente para bailar: corrige medio tiempo con los onsets
/// (no con el BPM bruto) y el tempo del pulso si existe.
double danceEffectiveBpm(double bpm, DancePulse? pulse) {
  double e = bpm;
  if (pulse != null && pulse.tempo > 0) {
    if (e <= 0) {
      e = pulse.tempo;
    } else if ((pulse.tempo / e - 2).abs() < 0.12) {
      e = pulse.tempo;
    }
  }
  if (e > 0 && e < 92 && pulse != null && pulse.onsetRate >= 2.6) e *= 2;
  return e;
}

/// 0-1: que tan bailable es el tempo sentido.
double danceTempoFit(double e) {
  if (e <= 0) return 0.5;
  if (e < 70) return 0;
  if (e < 95) return (e - 70) / 25 * 0.8;
  if (e <= 140) return 1;
  if (e <= 170) return 0.85;
  return 0.75;
}

/// Prior por sub-genero (puntos): baladas, boleros y lentas restan; los
/// generos de pista suman un poco. El percentil por genero hace el resto.
double danceSubPrior(String sub) {
  final String s = sub.toLowerCase();
  const List<String> slow = <String>[
    'balada',
    'bolero',
    'romant',
    'lent',
    'slow',
    'acustic',
    'acoustic',
    'chill',
    'ambient',
    'instrumental',
  ];
  const List<String> dance = <String>[
    'dance',
    'disco',
    'house',
    'techno',
    'electr',
    'reggaet',
    'merengue',
    'salsa',
    'cumbia',
    'guaracha',
    'dembow',
    'fiesta',
    'eurodance',
    'punk',
  ];
  for (final String k in slow) {
    if (s.contains(k)) return -15;
  }
  for (final String k in dance) {
    if (s.contains(k)) return 5;
  }
  return 0;
}

/// Lo medido de una pista (todo opcional salvo el BPM).
class DanceInputs {
  const DanceInputs({
    this.pulse,
    this.beatDensity,
    this.rms,
    this.bass,
    this.brightness,
    this.energyRaw,
    this.bpm = 0,
    this.prob,
  });

  final DancePulse? pulse;
  final double? beatDensity;
  final double? rms;
  final double? bass;
  final double? brightness;
  final double? energyRaw;
  final double bpm;

  /// DIF-80: probabilidad bailable del modelo ([fiestaDanceProb]); null =
  /// aun sin analizar con el modelo (en Auto no entra).
  final double? prob;

  bool get hasData =>
      pulse != null ||
      beatDensity != null ||
      rms != null ||
      energyRaw != null ||
      prob != null;
}

/// Puntaje bailable 0-100 (null sin datos). Pesos: pulso 30, densidad de
/// beat 25, RMS 15, tempo sentido 15, graves 10, brillo 5 (lo que falte se
/// reparte) mas el prior del sub-genero.
double? danceScore(DanceInputs i, {String sub = ''}) {
  if (!i.hasData) return null;
  double w = 0;
  double s = 0;
  void add(double weight, double? v) {
    if (v == null) return;
    w += weight;
    s += weight * v;
  }

  add(
    0.30,
    i.pulse == null
        ? null
        : math.pow(i.pulse!.clarity, kDancePulseContrast).toDouble(),
  );
  add(
    0.25,
    i.beatDensity == null ? null : _norm(i.beatDensity!, kDanceBeatAnchor),
  );
  add(0.15, i.rms == null ? null : _norm(i.rms!, kDanceRmsAnchor));
  add(0.10, i.bass == null ? null : _norm(i.bass!, kDanceBassAnchor));
  add(
    0.05,
    i.brightness == null ? null : _norm(i.brightness!, kDanceBrightAnchor),
  );
  if (i.bpm > 0 || i.pulse != null) {
    add(0.15, danceTempoFit(danceEffectiveBpm(i.bpm, i.pulse)));
  }
  if (w <= 0) return null;
  return (100 * s / w + danceSubPrior(sub)).clamp(0.0, 100.0).toDouble();
}

/// Cierto si el tema es flojo de energia (bajo el piso absoluto).
bool fiestaBelowFloor(DanceInputs i, double? score) {
  if (i.energyRaw != null && i.energyRaw! < kFiestaEnergyFloor) return true;
  if (score != null && score < kFiestaScoreFloor) return true;
  return false;
}

/// Por que una pista entra o no (para el dialogo Revisar Fiesta).
enum FiestaWhy { marked, top, filled, unmeasured, low, floor, banned }

/// Resultado de [fiestaDanceSelect]: grupos que suenan y motivo por pista.
class FiestaSelection {
  const FiestaSelection(this.groups, this.why);
  final Map<String, List<String>> groups;
  final Map<String, FiestaWhy> why;

  int get total {
    int n = 0;
    for (final List<String> g in groups.values) {
      n += g.length;
    }
    return n;
  }
}

/// Filtra los grupos de Fiesta (sub-genero -> pistas). La marca manual
/// gana siempre (siempre entra / nunca entra). DIF-80 (Gabriel reemplazo
/// la regla el 2026-12-09, pt699u): Auto deja entrar solo lo que el modelo
/// da como bailable ([DanceInputs.prob] >= [kFiestaDanceProbMin], igual en
/// todos los generos); lo aun no analizado NO entra (se analiza en segundo
/// plano y entra despues); sin relleno ni porcentaje por sub-genero.
/// Manual: solo las marcadas siempre. Todas: sin cambios. El orden dentro
/// de cada grupo se conserva.
FiestaSelection fiestaDanceSelect(
  Map<String, List<String>> groups, {
  required FiestaDanceMode mode,
  required DanceInputs? Function(String path) inputsOf,
  FiestaMark? Function(String path)? markOf,
  double probMin = kFiestaDanceProbMin,
}) {
  final Map<String, FiestaWhy> why = <String, FiestaWhy>{};
  if (mode == FiestaDanceMode.todas) {
    return FiestaSelection(<String, List<String>>{
      for (final MapEntry<String, List<String>> e in groups.entries)
        e.key: List<String>.from(e.value),
    }, why);
  }
  final Map<String, List<String>> out = <String, List<String>>{};
  for (final MapEntry<String, List<String>> g in groups.entries) {
    final String sub = g.key;
    final Set<String> keep = <String>{};
    for (final String p in g.value) {
      final FiestaMark? m = markOf?.call(p);
      if (m == FiestaMark.always) {
        keep.add(p);
        why[p] = FiestaWhy.marked;
        continue;
      }
      if (m == FiestaMark.never) {
        why[p] = FiestaWhy.banned;
        continue;
      }
      if (mode == FiestaDanceMode.manual) {
        why[p] = FiestaWhy.low;
        continue;
      }
      final double? pr = inputsOf(p)?.prob;
      if (pr == null) {
        why[p] = FiestaWhy.unmeasured;
        continue;
      }
      if (pr >= probMin) {
        keep.add(p);
        why[p] = FiestaWhy.top;
      } else {
        why[p] = FiestaWhy.low;
      }
    }
    final List<String> list = <String>[
      for (final String p in g.value)
        if (keep.contains(p)) p,
    ];
    if (list.isNotEmpty) out[sub] = list;
  }
  return FiestaSelection(out, why);
}

// DIF-79 (Gabriel pt696u, 2026-12-09): en la fiesta de su hermana lo unico
// que funciono fueron las MIX. En Fiesta Auto una MIX del tema elegido
// (enganchado largo de DJ: Mix, Megamix, Mosaico, Enganchado en el nombre o
// en la carpeta; nunca un Remix, que es una cancion suelta) cuenta como
// bailable aunque el puntaje la deje fuera. La marca nunca (boton Lenta)
// gana siempre. No cambia [fiestaDanceSelect] (congelado): se aplica
// despues, en el Hub.
final RegExp _mixWord = RegExp(
  r'(^|[^a-z0-9])(mix|mixes|megamix|videomix|mezcla|mosaico|enganchados?)([^a-z0-9]|$)',
);

String _mixFold(String s) {
  const String from = 'áéíóúüñÁÉÍÓÚÜÑ';
  const String to = 'aeiouunaeiouun';
  final StringBuffer b = StringBuffer();
  for (final int r in s.runes) {
    final String c = String.fromCharCode(r);
    final int i = from.indexOf(c);
    b.write(i < 0 ? c : to[i]);
  }
  return b.toString().toLowerCase();
}

/// Cierto si [path] es una MIX (por el nombre del archivo o de su carpeta).
bool isFiestaMixPath(String path) {
  final List<String> segs = path.replaceAll('\\', '/').split('/');
  if (segs.isEmpty) return false;
  String name = segs.last;
  final int dot = name.lastIndexOf('.');
  if (dot > 0) name = name.substring(0, dot);
  if (_mixWord.hasMatch(_mixFold(name))) return true;
  return segs.length >= 2 && _mixWord.hasMatch(_mixFold(segs[segs.length - 2]));
}

/// [picked] (lo que eligio el filtro bailable) mas las MIX de [all] que
/// quedaron fuera, salvo las marcadas nunca. El orden de [all] se conserva
/// dentro de cada grupo; un grupo sin nada no aparece.
Map<String, List<String>> fiestaKeepMixes(
  Map<String, List<String>> all,
  Map<String, List<String>> picked, {
  FiestaMark? Function(String path)? markOf,
}) {
  final Map<String, List<String>> out = <String, List<String>>{};
  final Set<String> groups = <String>{...picked.keys, ...all.keys};
  for (final String g in groups) {
    final Set<String> keep = <String>{...?picked[g]};
    for (final String p in all[g] ?? const <String>[]) {
      if (keep.contains(p)) continue;
      if (isFiestaMixPath(p) && markOf?.call(p) != FiestaMark.never) {
        keep.add(p);
      }
    }
    if (keep.isEmpty) continue;
    final List<String> order = <String>[
      for (final String p in all[g] ?? const <String>[])
        if (keep.contains(p)) p,
    ];
    for (final String p in picked[g] ?? const <String>[]) {
      if (!order.contains(p)) order.add(p);
    }
    out[g] = order;
  }
  return out;
}

// DIF-80 (Gabriel pt699u, 2026-12-09): puntaje bailable estricto para Fiesta
// en TODOS los generos. Rasgos del audio (PCM s16le mono a [kDancePcmRate],
// varias ventanas) calculados en Dart puro: tempo con medio/doble tiempo,
// claridad y regularidad del pulso, densidad de onsets, flujo espectral,
// energia de graves y pulso del bombo, parte percusiva vs armonica, balance
// de la banda de voz, dinamica, parte de la cancion en energia alta y modo
// mayor/menor (tono). Estudiado de como lo definen otros (danceability de
// Essentia: regularidad del pulso; Spotify: tempo, estabilidad del ritmo,
// fuerza del beat); sin codigo ajeno.

/// DIF-80: umbral de Fiesta Auto (probabilidad bailable). Elegido en el
/// laboratorio por PRECISION (2026-12-09): entrenamiento 395 canciones,
/// validado en 169 aparte.
const double kFiestaDanceProbMin = 0.70;

/// Rasgos que usa el modelo bailable (de [fiestaFeaturesFromPcm]).
const List<String> kFiestaModelFeatures = <String>[
  'flux',
  'lowFlux',
  'onsetRate',
  'clarity',
  'percShare',
  'dynDb',
];
const List<double> _kModelMean = <double>[
  0.44590353868606564,
  0.3987404855551649,
  2.858532494316089,
  0.7362291340159509,
  0.044786822917901654,
  10.250496580066654,
];
const List<double> _kModelStd = <double>[
  0.04543258829556026,
  0.07054929705477664,
  0.4566748699870492,
  0.1949207156656612,
  0.004500994703293764,
  2.8586478546651657,
];
const List<double> _kModelWeight = <double>[
  1.727116688138656,
  0.9216081608138021,
  0.24204846742684602,
  0.03910867340403059,
  -0.062128545766306296,
  -0.48420479988209714,
];
const double _kModelBias = 1.541710063589115;

/// Version del modelo (la cache se rehace si cambia).
const int kFiestaModelVersion = 1;

/// DIF-80: probabilidad 0-1 de que la pista se baile (regresion logistica
/// de [kFiestaModelFeatures] ajustada con etiquetas a mano de la
/// biblioteca). Falta un rasgo = 0 en su z (valor medio).
double fiestaDanceProb(Map<String, double> f) {
  double z = _kModelBias;
  for (int i = 0; i < kFiestaModelFeatures.length; i++) {
    final double? v = f[kFiestaModelFeatures[i]];
    if (v == null || v.isNaN) continue;
    z += _kModelWeight[i] * (v - _kModelMean[i]) / _kModelStd[i];
  }
  return 1 / (1 + math.exp(-z));
}

/// Inicio (s) de las ventanas de [kDanceWindowSecs] que se miden por cancion.
const List<int> kFiestaFeatureStarts = <int>[35, 80, 125];

/// Nombres de los rasgos, en orden (el modelo usa este orden).
const List<String> kFiestaFeatureNames = <String>[
  'tempoFit',
  'clarity',
  'onsetRate',
  'flux',
  'lowShare',
  'kickClarity',
  'lowFlux',
  'percShare',
  'midShare',
  'dynDb',
  'hiShare',
  'rmsDb',
  'mode',
];

void _fft(Float64List re, Float64List im) {
  final int n = re.length;
  for (int i = 1, j = 0; i < n; i++) {
    int bit = n >> 1;
    for (; (j & bit) != 0; bit >>= 1) {
      j ^= bit;
    }
    j ^= bit;
    if (i < j) {
      final double tr = re[i];
      re[i] = re[j];
      re[j] = tr;
      final double ti = im[i];
      im[i] = im[j];
      im[j] = ti;
    }
  }
  for (int len = 2; len <= n; len <<= 1) {
    final double ang = -2 * math.pi / len;
    final double wr = math.cos(ang);
    final double wi = math.sin(ang);
    for (int i = 0; i < n; i += len) {
      double cr = 1;
      double ci = 0;
      for (int k = 0; k < len ~/ 2; k++) {
        final int a = i + k;
        final int b = a + len ~/ 2;
        final double xr = re[b] * cr - im[b] * ci;
        final double xi = re[b] * ci + im[b] * cr;
        re[b] = re[a] - xr;
        im[b] = im[a] - xi;
        re[a] += xr;
        im[a] += xi;
        final double nr = cr * wr - ci * wi;
        ci = cr * wi + ci * wr;
        cr = nr;
      }
    }
  }
}

double _acPeak(List<double> x, double fps) {
  if (x.length < 64) return 0;
  double m = 0;
  for (final double v in x) {
    m += v;
  }
  m /= x.length;
  final List<double> c = <double>[for (final double v in x) v - m];
  double r0 = 0;
  for (final double v in c) {
    r0 += v * v;
  }
  if (r0 <= 1e-12) return 0;
  final int lo = (fps * 60 / 200).floor();
  final int hi = math.min((fps * 60 / 60).ceil(), c.length ~/ 2);
  double best = 0;
  for (int lag = math.max(1, lo); lag <= hi; lag++) {
    double s = 0;
    for (int i = 0; i + lag < c.length; i++) {
      s += c[i] * c[i + lag];
    }
    final double v = s / r0 * c.length / (c.length - lag);
    if (v > best) best = v;
  }
  return best.clamp(0.0, 1.0).toDouble();
}

const List<double> _kMajor = <double>[
  6.35, 2.23, 3.48, 2.33, 4.38, 4.09, 2.52, 5.19, 2.39, 3.66, 2.29, 2.88,
];
const List<double> _kMinor = <double>[
  6.33, 2.68, 3.52, 5.38, 2.60, 3.53, 2.54, 4.75, 3.98, 2.69, 3.34, 3.17,
];

double _corr(List<double> a, List<double> b) {
  double ma = 0;
  double mb = 0;
  for (int i = 0; i < 12; i++) {
    ma += a[i];
    mb += b[i];
  }
  ma /= 12;
  mb /= 12;
  double s = 0;
  double sa = 0;
  double sb = 0;
  for (int i = 0; i < 12; i++) {
    s += (a[i] - ma) * (b[i] - mb);
    sa += (a[i] - ma) * (a[i] - ma);
    sb += (b[i] - mb) * (b[i] - mb);
  }
  return sa <= 0 || sb <= 0 ? 0 : s / math.sqrt(sa * sb);
}

/// Rasgos de Fiesta de varias ventanas de PCM ([windows], s16le mono a
/// [rate]). null si no hay audio util. Mapa con [kFiestaFeatureNames].
Map<String, double>? fiestaFeaturesFromPcm(List<Uint8List> windows, int rate) {
  const int n = 1024;
  const int hop = 512;
  final double fps = rate / hop;
  final Float64List win = Float64List(n);
  for (int i = 0; i < n; i++) {
    win[i] = 0.5 - 0.5 * math.cos(2 * math.pi * i / (n - 1));
  }
  final double binHz = rate / n;
  final int lowBin = (150 / binHz).ceil();
  final int kickBin = (200 / binHz).ceil();
  final int midLo = (300 / binHz).floor();
  final int midHi = math.min(n ~/ 2, (3000 / binHz).ceil());
  final List<double> frameE = <double>[];
  final List<double> chroma = List<double>.filled(12, 0);
  final List<DancePulse> pulses = <DancePulse>[];
  double lowSum = 0;
  double midSum = 0;
  double allSum = 0;
  double fluxSum = 0;
  double percSum = 0;
  int frames = 0;
  final List<double> kickAc = <double>[];
  final List<double> lowFluxes = <double>[];
  for (final Uint8List pcm in windows) {
    final int len = pcm.length ~/ 2;
    if (len < n * 8) continue;
    final DancePulse? p = dancePulseFromPcm(pcm, rate);
    if (p != null) pulses.add(p);
    final Float64List x = Float64List(len);
    for (int i = 0; i < len; i++) {
      int v = pcm[2 * i] | (pcm[2 * i + 1] << 8);
      if (v >= 0x8000) v -= 0x10000;
      x[i] = v / 32768.0;
    }
    List<double>? prev;
    List<double>? prev2;
    final List<double> lowEnv = <double>[];
    for (int s = 0; s + n <= len; s += hop) {
      final Float64List re = Float64List(n);
      final Float64List im = Float64List(n);
      for (int i = 0; i < n; i++) {
        re[i] = x[s + i] * win[i];
      }
      _fft(re, im);
      final List<double> mag = List<double>.filled(n ~/ 2, 0);
      double e = 0;
      double lo = 0;
      double mid = 0;
      for (int k = 1; k < n ~/ 2; k++) {
        final double pw = re[k] * re[k] + im[k] * im[k];
        mag[k] = math.log(1 + 100 * math.sqrt(pw));
        e += pw;
        if (k < lowBin) lo += pw;
        if (k >= midLo && k < midHi) mid += pw;
        final double hz = k * binHz;
        if (hz >= 100 && hz <= 4000) {
          final double midi = 69 + 12 * math.log(hz / 440) / math.ln2;
          chroma[((midi.round() % 12) + 12) % 12] += pw;
        }
      }
      frameE.add(e);
      lowSum += lo;
      midSum += mid;
      allSum += e;
      double fl = 0;
      double lf = 0;
      double magSum = 0;
      for (int k = 1; k < n ~/ 2; k++) {
        magSum += mag[k];
        if (prev != null) {
          final double d = mag[k] - prev[k];
          if (d > 0) {
            fl += d;
            if (k < kickBin) lf += d;
          }
        }
      }
      if (prev != null && prev2 != null && magSum > 0) {
        // Percusivo: pico en el tiempo del cuadro anterior sobre sus vecinos.
        double pk = 0;
        double ps = 0;
        for (int k = 1; k < n ~/ 2; k++) {
          final double d = prev[k] - math.max(prev2[k], mag[k]);
          if (d > 0) pk += d;
          ps += prev[k];
        }
        if (ps > 0) percSum += pk / ps;
      }
      lowEnv.add(lf);
      lowFluxes.add(lf / kickBin);
      fluxSum += fl / (n / 2);
      frames++;
      prev2 = prev;
      prev = mag;
    }
    kickAc.add(_acPeak(lowEnv, fps));
  }
  if (frames < 32 || allSum <= 0) return null;
  final List<double> sorted = <double>[...frameE]..sort();
  double q(double f) => sorted[(f * (sorted.length - 1)).round()];
  final double p95 = q(0.95);
  int hi = 0;
  for (final double e in frameE) {
    if (e >= 0.5 * p95) hi++;
  }
  double meanE = 0;
  for (final double e in frameE) {
    meanE += e;
  }
  meanE /= frameE.length;
  double lowFluxMean = 0;
  for (final double v in lowFluxes) {
    lowFluxMean += v;
  }
  lowFluxMean /= lowFluxes.length;
  double kick = 0;
  for (final double v in kickAc) {
    kick += v;
  }
  kick /= kickAc.isEmpty ? 1 : kickAc.length;
  final DancePulse? pulse = DancePulse.combine(pulses);
  double bestMaj = -1;
  double bestMin = -1;
  for (int r = 0; r < 12; r++) {
    final List<double> rot = <double>[for (int i = 0; i < 12; i++) chroma[(i + r) % 12]];
    bestMaj = math.max(bestMaj, _corr(rot, _kMajor));
    bestMin = math.max(bestMin, _corr(rot, _kMinor));
  }
  return <String, double>{
    'tempoFit': pulse == null ? 0.5 : danceTempoFit(danceEffectiveBpm(0, pulse)),
    'clarity': pulse?.clarity ?? 0,
    'onsetRate': pulse?.onsetRate ?? 0,
    'flux': fluxSum / frames,
    'lowShare': lowSum / allSum,
    'kickClarity': kick,
    'lowFlux': lowFluxMean,
    'percShare': percSum / frames,
    'midShare': midSum / allSum,
    'dynDb': 10 * math.log((q(0.9) + 1e-12) / (q(0.1) + 1e-12)) / math.ln10,
    'hiShare': hi / frameE.length,
    'rmsDb': 10 * math.log(meanE / (1024 * 1024 / 4) + 1e-12) / math.ln10,
    'mode': bestMaj - bestMin,
  };
}

// ---- Gabriel 2026-12-10: Fiesta nunca lleva Rock, Baladas, Vallenatos ni
// lentas. Puerta de genero ANTES y DESPUES del filtro bailable (que no se
// toca): vale en Auto, Manual y Todas y gana a la marca siempre.

/// Estaciones que nunca entran a Fiesta.
const Set<String> kFiestaOffStations = <String>{'rock', 'baladas'};

const List<String> _fiestaOffWords = <String>[
  'rock',
  'metal',
  'grunge',
  'vallenat',
  'balada',
  'bolero',
  'romant',
  'slow',
  'acustic',
  'acoustic',
  'chill',
];

final RegExp _fiestaLentWord = RegExp(r'(^|[^a-z])lent(a|as|o|os)?([^a-z]|$)');

String _fiestaFold(String s) => s
    .toLowerCase()
    .replaceAll('á', 'a')
    .replaceAll('é', 'e')
    .replaceAll('í', 'i')
    .replaceAll('ó', 'o')
    .replaceAll('ú', 'u');

/// Cierto si un nombre de genero o carpeta es de lo que no va en Fiesta.
bool fiestaOffPartyName(String name) {
  final String l = _fiestaFold(name);
  return _fiestaOffWords.any(l.contains) || _fiestaLentWord.hasMatch(l);
}

/// Cierto si [path] no puede sonar en Fiesta: marcada Lenta (nunca), en una
/// carpeta de Rock/Baladas/Vallenatos/lentas (las 3 ultimas carpetas) o
/// reconocida por [genreOf] (estacion, sub-genero) como Rock, Baladas o
/// Vallenatos.
bool fiestaOffParty(
  String path, {
  MapEntry<String, String>? Function(String path)? genreOf,
  FiestaMark? Function(String path)? markOf,
}) {
  if (markOf?.call(path) == FiestaMark.never) return true;
  final List<String> parts = path
      .replaceAll('\\', '/')
      .split('/')
      .where((String s) => s.isNotEmpty)
      .toList();
  if (parts.length > 1) {
    final List<String> dirs = parts.sublist(0, parts.length - 1);
    final int from = dirs.length > 3 ? dirs.length - 3 : 0;
    for (final String d in dirs.sublist(from)) {
      if (fiestaOffPartyName(d)) return true;
    }
  }
  final MapEntry<String, String>? g = genreOf?.call(path);
  if (g != null &&
      (kFiestaOffStations.contains(g.key) || fiestaOffPartyName(g.value))) {
    return true;
  }
  return false;
}

/// [groups] sin lo que no va en Fiesta (ni grupos de esos generos).
Map<String, List<String>> fiestaPartyOnly(
  Map<String, List<String>> groups, {
  MapEntry<String, String>? Function(String path)? genreOf,
  FiestaMark? Function(String path)? markOf,
}) {
  final Map<String, List<String>> out = <String, List<String>>{};
  groups.forEach((String g, List<String> ps) {
    if (fiestaOffPartyName(g)) return;
    final List<String> keep = <String>[
      for (final String p in ps)
        if (!fiestaOffParty(p, genreOf: genreOf, markOf: markOf)) p,
    ];
    if (keep.isNotEmpty) out[g] = keep;
  });
  return out;
}