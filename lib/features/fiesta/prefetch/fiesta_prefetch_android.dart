// DIF-81: arranque del analisis bailable en segundo plano (solo Android, la
// plataforma de control). Bateria, cargador y temperatura por el canal nativo
// que ya existe (gatomix/thermal: "battery", "status", "headroom"). Sigue con
// musica sonando y con la app en segundo plano (t704u/t705u): no mira el
// reproductor ni el ciclo de vida. Nunca lanza ni bloquea el arranque.
import 'dart:async';

import 'package:flutter/foundation.dart' show debugPrint;
import 'package:flutter/services.dart' show MethodChannel;

import '../../../core/library_guard.dart' show libraryRoots;
import '../../../core/platform/platform_registry.dart';
import '../../../core/thermal_status.dart';
import 'fiesta_prefetch_worker.dart';

FiestaPrefetchWorker? _worker;

const MethodChannel _power = MethodChannel('gatomix/thermal');

Future<FiestaPrefetchHealth> _health() async {
  int? battery;
  bool charging = false;
  try {
    final Object? v = await _power.invokeMethod<Object?>('battery');
    if (v is Map) {
      final Object? l = v['level'];
      battery = l is num ? l.toInt() : null;
      charging = v['charging'] == true;
    }
  } catch (_) {}
  bool hot = false;
  try {
    hot = await ThermalProbe.isHigh();
  } catch (_) {}
  return FiestaPrefetchHealth(battery: battery, charging: charging, hot: hot);
}

/// DIF-83: el trabajador corre en Android y en la laptop Windows.
bool fiestaPrefetchEnabledOn(TargetOs os) =>
    os == TargetOs.android || os == TargetOs.windows;

/// Arranca el trabajador (Android y Windows; una sola vez por proceso).
void startFiestaPrefetch() {
  if (!fiestaPrefetchEnabledOn(PlatformRegistry.os) || _worker != null) return;
  final bool android = PlatformRegistry.os == TargetOs.android;
  try {
    // Windows: sin bateria que mirar; pausa corta (2 s) entre canciones.
    _worker = FiestaPrefetchWorker(
      roots: libraryRoots,
      health: android ? _health : null,
      gapBattery: Duration(seconds: android ? 5 : 2),
    )..start();
  } catch (e) {
    debugPrint('[FIESTA-PREFETCH] no arranco: $e');
  }
}
