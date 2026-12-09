// 3.2.58: cierre explicito de GatoMix en Android (deslizarla en Recientes).
//
// Antes, al cerrar se guardaba todo primero y la musica se callaba al final;
// si un paso se colgaba, la cancion seguia sonando y el servicio de medios
// nunca se bajaba (Android: "GatoMix no responde"). Ahora:
// 1. se calla la musica (los motores en paralelo),
// 2. se guarda la sesion,
// 3. se baja el servicio de medios.
// Cada paso tiene tope y un error o un cuelgue no frena a los siguientes.
// El guardian nativo (CloseWatchService) termina el proceso a los 3 s.
import 'dart:async';

/// Tope de cada paso. Los tres pasos caben antes de los 3 s del guardian.
const Duration kAppCloseStepBudget = Duration(milliseconds: 900);

Future<void> _bounded(
  Iterable<Future<void> Function()> steps,
  Duration budget,
) async {
  final List<Future<void>> running = <Future<void>>[
    for (final Future<void> Function() step in steps)
      Future<void>.sync(step).catchError((Object _) {}),
  ];
  if (running.isEmpty) return;
  try {
    await Future.wait(running).timeout(budget);
  } catch (_) {
    // Paso colgado: se sigue con el siguiente.
  }
}

Future<void> runAppCloseSequence({
  required List<Future<void> Function()> silence,
  required List<Future<void> Function()> persist,
  required Future<void> Function() stopService,
  Duration stepBudget = kAppCloseStepBudget,
}) async {
  await _bounded(silence, stepBudget);
  await _bounded(persist, stepBudget);
  await _bounded(<Future<void> Function()>[stopService], stepBudget);
}
