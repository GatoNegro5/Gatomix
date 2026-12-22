// FIESTA-HEAVY-GATE: cada decodificacion de ventana de analyzeFiestaFeatures
// entra a HeavyWorkGate ('fiesta-dance'), una ventana a la vez, para que el
// trabajador DIF-81/83 y measureFiestaDance (DIF-80) hagan cola detras de
// BPM/DNA sin retener el candado durante las 3 ventanas. Sin Rust: PCM
// sintetico por debugFiestaDanceDecode y espejo en %TEMP%.
import 'dart:async';
import 'dart:io';
import 'dart:math' as math;
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:gatomix/core/fiesta_dance.dart';
import 'package:gatomix/core/fiesta_dance_store.dart';
import 'package:gatomix/core/library_guard.dart';
import 'package:gatomix/providers/pipeline_provider.dart' show HeavyWorkGate;

final String _s = Platform.pathSeparator;

/// Bombo cada 0.5 s (120 BPM) con ruido: bailable claro.
Uint8List _beat(int secs) {
  const int r = kDancePcmRate;
  final math.Random rnd = math.Random(3);
  final ByteData b = ByteData(secs * r * 2);
  for (int i = 0; i < secs * r; i++) {
    final double t = i / r;
    final double ph = t % 0.5;
    double v =
        0.05 * (rnd.nextDouble() - 0.5) + 0.1 * math.sin(2 * math.pi * 220 * t);
    if (ph < 0.08) {
      v += 0.8 * math.exp(-ph * 40) * math.sin(2 * math.pi * 60 * t);
    }
    b.setInt16(2 * i, (v.clamp(-1.0, 1.0) * 32000).round(), Endian.little);
  }
  return b.buffer.asUint8List();
}

Future<void> _settle() =>
    Future<void>.delayed(const Duration(milliseconds: 50));

void main() {
  late Directory tmp;

  File song(String name) => File('${tmp.path}${_s}m$_s$name')
    ..createSync(recursive: true)
    ..writeAsBytesSync(List<int>.filled(64, 1));

  setUp(() {
    tmp = Directory.systemTemp.createTempSync('gmxfiestagate_');
    debugLibraryCacheRoot = '${tmp.path}${_s}folder_cache';
    FiestaFeatureCache.debugReset();
  });
  tearDown(() {
    debugFiestaDanceDecode = null;
    debugLibraryCacheRoot = null;
    FiestaFeatureCache.debugReset();
    try {
      tmp.deleteSync(recursive: true);
    } catch (_) {}
  });

  test('a) con otro trabajo dentro de HeavyWorkGate no decodifica ninguna '
      'ventana hasta que se suelta el candado', () async {
    final File f = song('A.mp3');
    final List<int> starts = <int>[];
    debugFiestaDanceDecode = (String p, int start, int len) async {
      starts.add(start);
      return _beat(len);
    };
    final Completer<void> release = Completer<void>();
    addTearDown(() {
      if (!release.isCompleted) release.complete();
    });
    final Future<void> other = HeavyWorkGate.run<void>(
      'otro',
      () => release.future,
    );
    await _settle();
    expect(HeavyWorkGate.holder, 'otro');
    final Future<double?> fut = analyzeFiestaFeatures(f.path, offMain: true);
    await _settle();
    expect(starts, isEmpty, reason: 'espera su turno detras del otro trabajo');
    release.complete();
    await other;
    final double? p = await fut;
    expect(p, isNotNull);
    expect(starts, kFiestaFeatureStarts);
    expect(HeavyWorkGate.holder, isNull);
  });

  test('b) entre la ventana 1 y la 2 el candado queda libre: un trabajo en '
      'cola corre antes de la ventana 2', () async {
    final File f = song('B.mp3');
    final List<String> order = <String>[];
    Future<void>? queued;
    debugFiestaDanceDecode = (String p, int start, int len) async {
      order.add('w$start');
      if (start == kFiestaFeatureStarts.first) {
        queued = HeavyWorkGate.run<void>('bpm', () async {
          order.add('bpm');
        });
      }
      await _settle();
      return _beat(len);
    };
    final double? p = await analyzeFiestaFeatures(f.path, offMain: true);
    await queued;
    expect(p, isNotNull);
    expect(order, <String>[
      'w${kFiestaFeatureStarts[0]}',
      'bpm',
      'w${kFiestaFeatureStarts[1]}',
      'w${kFiestaFeatureStarts[2]}',
    ]);
    expect(HeavyWorkGate.holder, isNull);
  });

  test('c) segunda llamada en cache o fallo de decode: el candado nunca '
      'queda colgado', () async {
    final File ok = song('C.mp3');
    final File bad = song('Roto.mp3');
    int calls = 0;
    debugFiestaDanceDecode = (String p, int start, int len) async {
      calls++;
      if (p.contains('Roto')) throw StateError('no decodifica');
      return _beat(len);
    };
    expect(await analyzeFiestaFeatures(ok.path), isNotNull);
    final int after = calls;
    expect(await analyzeFiestaFeatures(ok.path, offMain: true), isNotNull);
    expect(calls, after, reason: 'la segunda sale de la cache');
    expect(HeavyWorkGate.holder, isNull);
    expect(await analyzeFiestaFeatures(bad.path, offMain: true), isNull);
    expect(HeavyWorkGate.holder, isNull);
    expect(HeavyWorkGate.waiting, 0);
    // Un trabajo posterior entra sin esperar.
    bool ran = false;
    await HeavyWorkGate.run<void>('despues', () async {
      ran = true;
    }).timeout(const Duration(seconds: 2));
    expect(ran, isTrue);
  });
}
