/// 3.2.38: medidas fijas del reproductor y de la barra de progreso.
const double kLiveDjPlayerHeight = 280;
const double kLiveDjPlayerHeightSpotify = 236;
const double kLiveDjProgressHeight = 24;

/// 3.2.45: parte maxima del alto que usa el reproductor en telefono (el
/// resto es para la cola, que siempre se ve).
const double kLiveDjMobilePlayerMaxShare = 0.55;

/// 3.2.45: alto maximo del reproductor en telefono para [available].
double liveDjMobilePlayerCap(double available) {
  if (!available.isFinite || available <= 0) return kLiveDjPlayerHeight;
  return available * kLiveDjMobilePlayerMaxShare;
}

/// 3.2.45: la que suena (o la primera de la cola) y la siguiente distinta.
({String? now, String? next}) liveDjNowNextPaths({
  required String? current,
  required List<String> queue,
}) {
  String key(String p) => p.replaceAll('\\', '/').toLowerCase();
  final String? now = current ?? (queue.isNotEmpty ? queue.first : null);
  String? next;
  for (final String p in queue) {
    if (now == null || key(p) != key(now)) {
      next = p;
      break;
    }
  }
  return (now: now, next: next);
}
