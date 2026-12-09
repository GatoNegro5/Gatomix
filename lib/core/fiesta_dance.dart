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
  });

  final DancePulse? pulse;
  final double? beatDensity;
  final double? rms;
  final double? bass;
  final double? brightness;
  final double? energyRaw;
  final double bpm;

  bool get hasData =>
      pulse != null || beatDensity != null || rms != null || energyRaw != null;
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
/// gana siempre (siempre entra / nunca entra). Auto: fuera los flojos
/// (piso absoluto), luego se queda la parte de arriba de cada sub-genero
/// ([keepShare] por percentil). Si un sub-genero queda corto se completa
/// con los de mayor puntaje sobre el piso y despues con los aun no medidos
/// (no se sabe si son flojos), para que la fiesta no pare. Manual: solo
/// las marcadas siempre. Todas: sin cambios. El orden dentro de cada grupo
/// se conserva.
FiestaSelection fiestaDanceSelect(
  Map<String, List<String>> groups, {
  required FiestaDanceMode mode,
  required DanceInputs? Function(String path) inputsOf,
  FiestaMark? Function(String path)? markOf,
  double keepShare = kFiestaKeepShare,
  int minPerSub = kFiestaMinPerSub,
}) {
  final Map<String, FiestaWhy> why = <String, FiestaWhy>{};
  if (mode == FiestaDanceMode.todas) {
    return FiestaSelection(<String, List<String>>{
      for (final MapEntry<String, List<String>> e in groups.entries)
        e.key: List<String>.from(e.value),
    }, why);
  }
  // Auto sin nada medido en toda la estacion (biblioteca aun sin analizar):
  // suena como Todas; la medicion en segundo plano la ira llenando.
  if (mode == FiestaDanceMode.auto &&
      !groups.values.any(
        (List<String> g) =>
            g.any((String p) => markOf?.call(p) != null || inputsOf(p) != null),
      )) {
    return fiestaDanceSelect(
      groups,
      mode: FiestaDanceMode.todas,
      inputsOf: inputsOf,
    );
  }
  final Map<String, List<String>> out = <String, List<String>>{};
  for (final MapEntry<String, List<String>> g in groups.entries) {
    final String sub = g.key;
    final Set<String> keep = <String>{};
    final List<MapEntry<String, double>> scored = <MapEntry<String, double>>[];
    final List<String> unmeasured = <String>[];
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
      final DanceInputs? inp = inputsOf(p);
      final double? sc = inp == null ? null : danceScore(inp, sub: sub);
      if (inp == null || sc == null) {
        unmeasured.add(p);
        why[p] = FiestaWhy.unmeasured;
        continue;
      }
      if (fiestaBelowFloor(inp, sc)) {
        why[p] = FiestaWhy.floor;
        continue;
      }
      scored.add(MapEntry<String, double>(p, sc));
    }
    if (mode == FiestaDanceMode.auto && scored.isNotEmpty) {
      scored.sort(
        (MapEntry<String, double> a, MapEntry<String, double> b) =>
            b.value.compareTo(a.value),
      );
      final int all = scored.length + unmeasured.length;
      final int top = math.max(1, (all * keepShare).ceil());
      for (int k = 0; k < scored.length; k++) {
        final String p = scored[k].key;
        if (k < top) {
          keep.add(p);
          why[p] = FiestaWhy.top;
        } else {
          why[p] = FiestaWhy.low;
        }
      }
      // Salvaguarda: completa con los de mayor puntaje sobre el piso.
      for (int k = 0; k < scored.length && keep.length < minPerSub; k++) {
        if (keep.add(scored[k].key)) why[scored[k].key] = FiestaWhy.filled;
      }
    }
    if (mode == FiestaDanceMode.auto) {
      for (final String p in unmeasured) {
        if (keep.length >= minPerSub) break;
        if (keep.add(p)) why[p] = FiestaWhy.filled;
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
