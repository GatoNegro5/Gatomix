// Similitud C8: arranque del trabajador en segundo plano (solo Android, la
// plataforma de prueba). Usa el modelo ya extraido (C4) y el FFI de C5.
import 'dart:async';

import 'package:flutter/foundation.dart' show debugPrint;
import 'package:flutter/services.dart' show MethodChannel;

import '../../src/rust/api/similitud.dart' as ffi;
import '../audio/dj_audio_handler.dart' show globalAudioHandler;
import '../library_guard.dart' show libraryRoots;
import '../platform/platform_registry.dart';
import '../thermal_status.dart';
import 'clap2_model_assets.dart';
import 'similitud_service.dart';
import 'similitud_worker.dart';

SimilitudWorker? _worker;

const MethodChannel _power = MethodChannel('gatomix/thermal');

Future<SimHealth> _health() async {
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
  return SimHealth(battery: battery, charging: charging, hot: hot);
}

bool _playing() {
  try {
    return globalAudioHandler.playbackState.value.playing;
  } catch (_) {
    return false;
  }
}

Future<SimClipsData> _embed(String path, int recortes) async {
  final ffi.SimClips c = await ffi.clap2EmbedTrack(
    path: path,
    recortes: recortes,
    modelDir: '',
  );
  final int d = c.dim;
  return SimClipsData(
    <List<double>>[
      for (int i = 0; i + d <= c.emb.length; i += d)
        <double>[for (int j = i; j < i + d; j++) c.emb[j]],
    ],
    <double>[for (final double r in c.rmsDb) r],
  );
}

/// Arranca el trabajador (Android). Nunca lanza ni bloquea el arranque.
void startSimilitudWorker() {
  if (PlatformRegistry.os != TargetOs.android || _worker != null) return;
  unawaited(() async {
    try {
      final bool ok = await Clap2ModelAssets.ready;
      if (!ok) {
        debugPrint(
          '[SIMILITUD] sin modelo CLAP2: no se calcula en el telefono',
        );
      }
      final SimilitudService s = await SimilitudService.shared();
      _worker = SimilitudWorker(
        service: s,
        roots: libraryRoots,
        embed: ok ? _embed : null,
        health: _health,
        isPlaying: _playing,
      )..start();
    } catch (e) {
      debugPrint('[SIMILITUD] trabajador no arranco: $e');
    }
  }());
}
