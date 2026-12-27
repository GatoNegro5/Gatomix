// Comprobacion de voz antes de aceptar una letra automatica (Whisper o
// LRCLIB) en escritorio. Orden de Gabriel 2026-12-26; spec_letras_auto.md
// seccion "LRCLIB automatico", condicion 3 (Voz).
//
// Usa el detector de voz Spleeter 2-stems vocals.onnx que ya trae la app
// (rust/src/spleeter_vad.rs, via analyzeVocalActivity). No agrega FFI.
//
// PROVISIONAL: los umbrales de abajo son los del spec (medidos con Silero
// VAD). Lab los esta volviendo a medir con Spleeter vocals.onnx
// (ajuste 2026-12-26 18:40): NO CONCLUYENTE hasta ese numero. Para
// cambiarlos basta con editar estas constantes.
import 'package:gatomix/src/rust/api/core_dsp.dart' as rust_dsp;

import 'spleeter_vad_assets.dart';

/// line_hit minimo: fraccion de lineas cuyo inicio cae en voz (+-margen).
const double kVoiceLineHitMin = 0.75;

/// voice_cov minimo: fraccion del tiempo de voz cubierto por las lineas.
const double kVoiceCoverMin = 0.55;

/// Margen alrededor de cada segmento de voz para contar una linea.
const double kVoiceLineMarginS = 1.5;

/// Minimo de lineas con tiempo y texto.
const int kVoiceMinLines = 8;

/// Duracion supuesta de la ultima linea (spec: +8 s).
const double kVoiceLastLineS = 8.0;

/// Tramo de voz en segundos.
class VoiceSpan {
  final double startS;
  final double endS;
  const VoiceSpan(this.startS, this.endS);
}

/// Resultado de la comprobacion.
class VoiceGateResult {
  final bool pass;
  final int lines;
  final double lineHit;
  final double voiceCov;
  final String detail;
  const VoiceGateResult(
    this.pass,
    this.lines,
    this.lineHit,
    this.voiceCov,
    this.detail,
  );
}

final RegExp _stamp = RegExp(r'\[(\d{1,3}):(\d{2})(?:[.:](\d{1,3}))?\]');

/// Inicios (s) de las lineas con tiempo y texto, ordenados.
List<double> voiceGateLineStarts(String lrcText) {
  final List<double> out = <double>[];
  for (final String raw in lrcText.split('\n')) {
    final List<RegExpMatch> ms = _stamp.allMatches(raw).toList();
    if (ms.isEmpty) continue;
    final String text = raw.replaceAll(_stamp, '').trim();
    if (text.isEmpty) continue;
    for (final RegExpMatch m in ms) {
      final int min = int.parse(m.group(1)!);
      final int sec = int.parse(m.group(2)!);
      final String frac = m.group(3) ?? '0';
      final double f = int.parse(frac) / (frac.length == 3 ? 1000.0 : 100.0);
      out.add(min * 60 + sec + (m.group(3) == null ? 0 : f));
    }
  }
  out.sort();
  return out;
}

double _overlap(double a0, double a1, double b0, double b1) {
  final double lo = a0 > b0 ? a0 : b0;
  final double hi = a1 < b1 ? a1 : b1;
  return hi > lo ? hi - lo : 0.0;
}

/// Decision pura con los umbrales de arriba.
VoiceGateResult voiceGateEvaluate(String lrcText, List<VoiceSpan> voice) {
  final List<double> starts = voiceGateLineStarts(lrcText);
  final List<VoiceSpan> segs = voice
      .where((VoiceSpan s) => s.endS > s.startS)
      .toList();
  if (starts.length < kVoiceMinLines) {
    return VoiceGateResult(false, starts.length, 0, 0, 'pocas lineas');
  }
  if (segs.isEmpty) {
    return VoiceGateResult(false, starts.length, 0, 0, 'sin voz detectada');
  }
  int hits = 0;
  for (final double t in starts) {
    final bool hit = segs.any(
      (VoiceSpan s) =>
          t >= s.startS - kVoiceLineMarginS && t <= s.endS + kVoiceLineMarginS,
    );
    if (hit) hits++;
  }
  final double lineHit = hits / starts.length;

  // Ventanas de cada linea: [inicio, inicio de la siguiente) y +8 s la ultima.
  final List<VoiceSpan> windows = <VoiceSpan>[
    for (int i = 0; i < starts.length; i++)
      VoiceSpan(
        starts[i],
        i + 1 < starts.length ? starts[i + 1] : starts[i] + kVoiceLastLineS,
      ),
  ];
  double total = 0;
  double covered = 0;
  for (final VoiceSpan s in segs) {
    total += s.endS - s.startS;
    // Union de ventanas dentro del segmento (ventanas ordenadas y sin solape
    // salvo inicios repetidos; se recorta al final cubierto).
    double cursor = s.startS;
    for (final VoiceSpan w in windows) {
      final double a = w.startS > cursor ? w.startS : cursor;
      final double piece = _overlap(a, w.endS, s.startS, s.endS);
      if (piece > 0) {
        covered += piece;
        cursor = w.endS;
      }
    }
  }
  final double voiceCov = total > 0 ? covered / total : 0.0;
  final bool pass = lineHit >= kVoiceLineHitMin && voiceCov >= kVoiceCoverMin;
  return VoiceGateResult(
    pass,
    starts.length,
    lineHit,
    voiceCov,
    pass ? 'voz ok' : 'no calza con la voz',
  );
}

/// Detector inyectable (pruebas sin Rust).
typedef VoiceSegmentsLoader = Future<List<VoiceSpan>?> Function(String audio);

Future<List<VoiceSpan>?> _spleeterSegments(String audioPath) async {
  try {
    final String model = await SpleeterVadAssets.ensure();
    final rust_dsp.VocalActivityDto dto = await rust_dsp.analyzeVocalActivity(
      inputPath: audioPath,
      modelPath: model,
    );
    if (!dto.ok) return null;
    return <VoiceSpan>[
      for (final rust_dsp.VocalSegmentDto s in dto.segments)
        VoiceSpan(s.startS, s.endS),
    ];
  } catch (_) {
    return null;
  }
}

/// true si [lrcText] calza con la voz de [audioPath]. Si el detector falla,
/// false (no se acepta una letra sin verificar).
Future<bool> generatedLyricsPassVoice(
  String audioPath,
  String lrcText, {
  VoiceSegmentsLoader? loadSegments,
}) async {
  final List<VoiceSpan>? segs = await (loadSegments ?? _spleeterSegments)(
    audioPath,
  );
  if (segs == null) return false;
  return voiceGateEvaluate(lrcText, segs).pass;
}
