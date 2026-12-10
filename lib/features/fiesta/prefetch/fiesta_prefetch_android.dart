// DIF-81: arranque del analisis bailable en segundo plano (solo Android, la
// plataforma de control). Cargador y temperatura por el canal nativo que ya
// existe (gatomix/thermal: "battery", "status", "headroom"); no suena musica
// por el estado del reproductor. Nunca lanza ni bloquea el arranque.
import 'dart:async';

import 'package:flutter/foundation.dart' show debugPrint;
import 'package:flutter/services.dart' show MethodChannel;

import '../../../core/audio/dj_audio_handler.dart' show globalAudioHandler;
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

bool _playing() {
  try {
    return globalAudioHandler.playbackState.value.playing;
  } catch (_) {
    return false;
  }
}

/// Arranca el trabajador (solo Android).
void startFiestaPrefetch() {
  if (PlatformRegistry.os != TargetOs.android || _worker != null) return;
  try {
    _worker = FiestaPrefetchWorker(
      roots: libraryRoots,
      health: _health,
      isPlaying: _playing,
    )..start();
  } catch (e) {
    debugPrint('[FIESTA-PREFETCH] no arranco: $e');
  }
}
