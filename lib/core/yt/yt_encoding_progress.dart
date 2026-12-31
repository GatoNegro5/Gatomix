// #23A (YT-DOWNLOAD-UX): progreso aproximado de Descargas YT, solo Flutter.
// Cronometro mm:ss, ETA aproximada con la duracion de entrada (exactDurationMs)
// y lectura segura del temporal de Rust `<salida>.<pid>_<n>_<t>.part`
// (rust/src/anti_splice.rs: unique_part). Nunca lanza: si el .part desaparece
// al renombrarse o al reintentar por empalme, devuelve null.
import 'dart:io';

/// mm:ss (los minutos siguen creciendo pasada la hora: 75:03).
String ytFormatMmSs(Duration d) {
  final int total = d.isNegative ? 0 : d.inSeconds;
  final String mm = (total ~/ 60).toString().padLeft(2, '0');
  final String ss = (total % 60).toString().padLeft(2, '0');
  return '$mm:$ss';
}

/// Tiempo total estimado de la codificacion respecto de la duracion de la
/// entrada. LAME es mas rapido que tiempo real; es solo una aproximacion.
const double kYtEncodeDurationFactor = 0.5;

/// Tiempo total estimado del post-proceso (nombre, letra, corte, BPM, LUFS).
const double kYtPostDurationFactor = 0.35;

/// ETA aproximada restante en ms, o null si no hay duracion de entrada.
/// [fraction] (0..1) es el avance observado del .part; si falta, se usa
/// [factor] sobre la duracion de entrada.
int? ytApproxEtaMs({
  required int inputDurationMs,
  required Duration elapsed,
  double? fraction,
  double factor = kYtEncodeDurationFactor,
}) {
  if (inputDurationMs <= 0) return null;
  final int spent = elapsed.isNegative ? 0 : elapsed.inMilliseconds;
  double totalMs;
  if (fraction != null && fraction > 0.02 && fraction <= 1.0 && spent > 0) {
    totalMs = spent / fraction;
  } else {
    totalMs = inputDurationMs * factor;
  }
  final double remaining = totalMs - spent;
  if (remaining <= 0) return 0;
  return remaining.round();
}

/// Avance 0..0.99 segun el tamano del .part frente al MP3 CBR esperado
/// (duracion * kbps / 8). null si no hay datos.
double? ytPartFraction({
  required int? partBytes,
  required int inputDurationMs,
  required int bitrateKbps,
}) {
  if (partBytes == null || partBytes <= 0) return null;
  if (inputDurationMs <= 0 || bitrateKbps <= 0) return null;
  final double expected = inputDurationMs * bitrateKbps / 8.0;
  if (expected <= 0) return null;
  final double f = partBytes / expected;
  if (f < 0) return 0;
  if (f > 0.99) return 0.99;
  return f;
}

String _ytBaseName(String path) {
  final int i = path.lastIndexOf(RegExp(r'[\\/]'));
  return i < 0 ? path : path.substring(i + 1);
}

/// Busca el .part de Rust junto a [outputPath] (`<salida>.<pid>_<n>_<t>.part`)
/// y devuelve su tamano en bytes. null si no existe, desaparecio o no se
/// puede leer. Nunca lanza.
int? ytReadRustPartBytes(String outputPath, {String? tempDir}) {
  try {
    final String dirPath =
        tempDir ?? File(outputPath).parent.path;
    final Directory dir = Directory(dirPath);
    if (!dir.existsSync()) return null;
    final String base = _ytBaseName(outputPath);
    final RegExp re = RegExp(
      r'^' + RegExp.escape(base) + r'\.\d+_\d+_[0-9a-fA-F]+\.part$'
    );
    int? best;
    for (final FileSystemEntity e in dir.listSync(followLinks: false)) {
      if (e is! File) continue;
      final String name = _ytBaseName(e.path);
      if (!re.hasMatch(name)) continue;
      try {
        final int len = e.lengthSync();
        if (best == null || len > best) best = len;
      } catch (_) {
        // Desaparecio entre listar y medir (rename final): se ignora.
      }
    }
    return best;
  } catch (_) {
    return null;
  }
}

/// Cronometro de una etapa con reloj inyectable para pruebas.
class YtStageClock {
  YtStageClock({DateTime Function()? now}) : _now = now ?? DateTime.now;

  final DateTime Function() _now;
  DateTime? _started;

  void start() => _started = _now();

  void reset() => _started = null;

  bool get running => _started != null;

  Duration get elapsed {
    final DateTime? s = _started;
    if (s == null) return Duration.zero;
    final Duration d = _now().difference(s);
    return d.isNegative ? Duration.zero : d;
  }

  String get label => ytFormatMmSs(elapsed);
}
