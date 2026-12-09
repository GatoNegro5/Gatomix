// 3.2.58: cierre explicito de GatoMix en Android (deslizarla en Recientes).
// Primero se calla la musica, despues se guarda y al final se baja el
// servicio; un paso colgado o con error no frena a los demas.
import 'dart:async';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:gatomix/core/audio/app_close.dart';

void main() {
  const Duration budget = Duration(milliseconds: 80);

  test('orden: callar antes de guardar, y el servicio al final', () async {
    final List<String> log = <String>[];
    await runAppCloseSequence(
      silence: <Future<void> Function()>[
        () async => log.add('callar-automix'),
        () async => log.add('callar-livedj'),
      ],
      persist: <Future<void> Function()>[() async => log.add('guardar')],
      stopService: () async => log.add('servicio'),
      stepBudget: budget,
    );
    expect(log.indexOf('guardar'), greaterThan(log.indexOf('callar-automix')));
    expect(log.indexOf('guardar'), greaterThan(log.indexOf('callar-livedj')));
    expect(log.last, 'servicio');
  });

  test('un motor colgado no frena callar al otro, guardar ni el servicio',
      () async {
    final List<String> log = <String>[];
    final Stopwatch sw = Stopwatch()..start();
    await runAppCloseSequence(
      silence: <Future<void> Function()>[
        () => Completer<void>().future,
        () async => log.add('callar-livedj'),
      ],
      persist: <Future<void> Function()>[
        () => Completer<void>().future,
        () async => log.add('guardar-ruta'),
      ],
      stopService: () async => log.add('servicio'),
      stepBudget: budget,
    ).timeout(const Duration(seconds: 2));
    expect(log, <String>['callar-livedj', 'guardar-ruta', 'servicio']);
    expect(sw.elapsed, lessThan(const Duration(seconds: 1)));
  });

  test('errores en callar o guardar no impiden bajar el servicio', () async {
    bool stopped = false;
    await runAppCloseSequence(
      silence: <Future<void> Function()>[() async => throw StateError('mpv')],
      persist: <Future<void> Function()>[() => throw StateError('disco')],
      stopService: () async => stopped = true,
      stepBudget: budget,
    );
    expect(stopped, isTrue);
  });

  test('presupuesto total por defecto cabe antes del guardian nativo (3 s)',
      () {
    expect(kAppCloseStepBudget * 3, lessThan(const Duration(seconds: 3)));
  });

  test('main.dart: al cerrar usa la secuencia y calla antes de guardar', () {
    final String src = File('lib/main.dart').readAsStringSync();
    final int a = src.indexOf('Future<void> _silenceEngines()');
    expect(a, greaterThan(0));
    final int b = src.indexOf('Future<void> _persistAll()', a);
    final String body = src.substring(a, b);
    expect(body, contains('runAppCloseSequence('));
    expect(
      body.indexOf('parkIdleDecks'),
      lessThan(body.indexOf('persistSession')),
    );
    expect(body, contains('globalAudioHandler.stop()'));
  });
}
