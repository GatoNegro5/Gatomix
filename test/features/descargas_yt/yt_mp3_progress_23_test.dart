// #23A: progreso, panel y bloqueo de entrada de Descargas YT.
// 100 % TEMP, sin red y sin ReGenial.
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:gatomix/core/yt/yt_encoding_progress.dart';
import 'package:gatomix/features/descargas_yt/yt_encoding_progress_panel.dart';
import 'package:gatomix/ui/workspaces/yt_workspace.dart';

void main() {
  late Directory tmp;

  setUp(() {
    tmp = Directory.systemTemp.createTempSync('gatomix_yt23a_');
  });

  tearDown(() {
    try {
      if (tmp.existsSync()) tmp.deleteSync(recursive: true);
    } catch (_) {}
  });

  test('cronometro mm:ss y ETA aproximada', () {
    expect(ytFormatMmSs(Duration.zero), '00:00');
    expect(ytFormatMmSs(const Duration(seconds: 65)), '01:05');
    expect(ytFormatMmSs(const Duration(minutes: 75, seconds: 3)), '75:03');
    expect(ytFormatMmSs(const Duration(seconds: -4)), '00:00');

    DateTime now = DateTime(2026, 12, 31, 17, 0, 0);
    final YtStageClock clock = YtStageClock(now: () => now);
    expect(clock.running, isFalse);
    expect(clock.label, '00:00');
    clock.start();
    now = now.add(const Duration(seconds: 42));
    expect(clock.elapsed, const Duration(seconds: 42));
    expect(clock.label, '00:42');

    // Sin avance observado: factor 0.5 sobre 200 s = 100 s; tras 40 s quedan 60.
    expect(
      ytApproxEtaMs(
        inputDurationMs: 200000,
        elapsed: const Duration(seconds: 40),
      ),
      60000,
    );
    // Con avance del .part al 50 % tras 30 s: total 60 s, quedan 30 s.
    expect(
      ytApproxEtaMs(
        inputDurationMs: 200000,
        elapsed: const Duration(seconds: 30),
        fraction: 0.5,
      ),
      30000,
    );
    // Pasado el estimado nunca es negativo.
    expect(
      ytApproxEtaMs(
        inputDurationMs: 10000,
        elapsed: const Duration(seconds: 90),
      ),
      0,
    );
    expect(
      ytApproxEtaMs(inputDurationMs: 0, elapsed: const Duration(seconds: 3)),
      isNull,
    );

    // 200 s a 192 kbps = 4 800 000 bytes esperados.
    expect(
      ytPartFraction(
        partBytes: 2400000,
        inputDurationMs: 200000,
        bitrateKbps: 192,
      ),
      closeTo(0.5, 0.001),
    );
    expect(
      ytPartFraction(partBytes: null, inputDurationMs: 200000, bitrateKbps: 192),
      isNull,
    );
  });

  test('lectura del .part de Rust tolera que desaparezca', () {
    final String out =
        '${tmp.path}${Platform.pathSeparator}Cancion.abc123.mp3';
    expect(ytReadRustPartBytes(out, tempDir: tmp.path), isNull);

    final File part = File('$out.1234_7_1a2b.part')
      ..writeAsBytesSync(List<int>.filled(321, 1));
    // Otro temporal con otra etiqueta no cuenta.
    File('$out.1234_8_ffff.gmxpart').writeAsBytesSync(List<int>.filled(999, 1));
    File('${tmp.path}${Platform.pathSeparator}Otra.mp3.1_1_aa.part')
        .writeAsBytesSync(List<int>.filled(555, 1));
    expect(ytReadRustPartBytes(out, tempDir: tmp.path), 321);

    // Renombrado final: el .part desaparece.
    part.deleteSync();
    expect(ytReadRustPartBytes(out, tempDir: tmp.path), isNull);

    // Reintento por empalme: aparece otro .part con otro nombre.
    File('$out.1234_9_00ff.part').writeAsBytesSync(List<int>.filled(64, 1));
    expect(ytReadRustPartBytes(out, tempDir: tmp.path), 64);

    // Carpeta inexistente: nunca lanza.
    expect(
      ytReadRustPartBytes(
        out,
        tempDir: '${tmp.path}${Platform.pathSeparator}no_existe',
      ),
      isNull,
    );
    tmp.deleteSync(recursive: true);
    expect(ytReadRustPartBytes(out, tempDir: tmp.path), isNull);
  });

  testWidgets('panel sin overflow en ancho estrecho y Cancelar dispara', (
    WidgetTester tester,
  ) async {
    tester.view.physicalSize = const Size(280, 640);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    int cancels = 0;
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: SizedBox(
            width: 260,
            child: YtEncodingProgressPanel(
              stage: kYtStageEncoding,
              elapsedLabel: '00:12',
              etaLabel: '01:30',
              progress: 0.42,
              onCancel: () => cancels++,
            ),
          ),
        ),
      ),
    );
    expect(tester.takeException(), isNull);
    expect(find.byKey(const Key('yt-progress-panel')), findsOneWidget);
    expect(find.text(kYtStageEncoding), findsOneWidget);
    expect(find.textContaining('Tiempo 00:12'), findsOneWidget);
    expect(find.textContaining('ETA aprox. 01:30'), findsOneWidget);
    expect(find.textContaining('42%'), findsOneWidget);
    final LinearProgressIndicator bar = tester.widget<LinearProgressIndicator>(
      find.byKey(const Key('yt-progress-bar')),
    );
    expect(bar.value, closeTo(0.42, 0.0001));
    await tester.tap(find.byKey(const Key('yt-progress-cancel')));
    await tester.pump();
    expect(cancels, 1);
    expect(tester.takeException(), isNull);

    // Barra indeterminada y etapa de post-proceso.
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: SizedBox(
            width: 220,
            child: YtEncodingProgressPanel(
              stage: kYtStagePost,
              elapsedLabel: '00:03',
              onCancel: () => cancels++,
            ),
          ),
        ),
      ),
    );
    expect(tester.takeException(), isNull);
    final LinearProgressIndicator indet = tester.widget<LinearProgressIndicator>(
      find.byKey(const Key('yt-progress-bar')),
    );
    expect(indet.value, isNull);
    expect(find.text(kYtStagePost), findsOneWidget);
  });

  testWidgets('la URL queda bloqueada durante Quitando silencios', (
    WidgetTester tester,
  ) async {
    tester.view.physicalSize = const Size(1280, 800);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);

    await tester.pumpWidget(
      const ProviderScope(
        child: MaterialApp(
          home: Scaffold(body: YtDownloadUxTestHost()),
        ),
      ),
    );
    await tester.pump();
    expect(tester.takeException(), isNull);
    TextField field = tester.widget<TextField>(find.byType(TextField).first);
    expect(field.enabled, isTrue);
    expect(find.byKey(const Key('yt-progress-panel')), findsNothing);

    await tester.pumpWidget(
      const ProviderScope(
        child: MaterialApp(
          home: Scaffold(body: YtDownloadUxTestHost(key: ValueKey<String>('post'), postProcess: true)),
        ),
      ),
    );
    await tester.pump();
    expect(tester.takeException(), isNull);
    field = tester.widget<TextField>(find.byType(TextField).first);
    expect(field.enabled, isFalse);
    expect(find.byKey(const Key('yt-progress-panel')), findsOneWidget);
    expect(find.text(kYtStagePost), findsWidgets);
    final IconButton search = tester.widget<IconButton>(
      find.widgetWithIcon(IconButton, Icons.search),
    );
    expect(search.onPressed, isNull);
    expect(find.byKey(const Key('yt-progress-cancel')), findsOneWidget);
  });
}
