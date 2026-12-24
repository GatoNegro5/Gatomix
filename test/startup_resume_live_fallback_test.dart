// 3.2.83 arranque: Radio con estacion activa, sin pista en la sesion de la
// estacion, pero con pista guardada en Live DJ: debe salir "Estabas
// escuchando" (StationResumeDialog), no el selector de generos.
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:gatomix/core/radio_listen.dart';
import 'package:gatomix/providers/dj_ui_provider.dart';
import 'package:gatomix/providers/session_provider.dart';
import 'package:gatomix/providers/vibe_hub_provider.dart';
import 'package:gatomix/ui/startup_vibe_dialog.dart';

final String _s = Platform.pathSeparator;

void main() {
  late Directory tmp;
  late String root;
  late String song;
  StationLive live = const StationLive(null, 0, <String>[]);
  int toggles = 0;

  setUp(() {
    tmp = Directory.systemTemp.createTempSync('gmx_arranque_resume_');
    root = '${tmp.path}${_s}ReGenial';
    void touch(String rel) {
      final File f = File('$root$_s$rel');
      f.parent.createSync(recursive: true);
      f.writeAsBytesSync(List<int>.filled(600 * 1024, 1));
    }

    touch('80s Ingles${_s}Pop 80s${_s}A - Uno.mp3');
    touch('Salsa${_s}C - Tres.mp3');
    song = '$root${_s}80s Ingles${_s}Pop 80s${_s}A - Uno.mp3';
    // Sesion de estacion activa sin pista (como quedo ochenteras).
    File('${tmp.path}${_s}sessions.json').writeAsStringSync(
      '{"schema":2,"active":"ochenteras","stations":{"ochenteras":'
      '{"subGenresChecked":["Pop"],"currentTrackPath":null,"positionMs":0,'
      '"remainingQueuePaths":[],"playedPaths":[],"shuffleEnabled":true}}}',
    );
    File('${tmp.path}${_s}dj_ui.json').writeAsStringSync(
      '{"schema":1,"mode":"radio","lyrics":true,"source":"genero",'
      '"lastGenre":"ochenteras"}',
    );
    debugVibeRootOverride = root;
    debugTrackGenreIndexPath = '${tmp.path}${_s}idx.json';
    debugVibeHubStatePath = '${tmp.path}${_s}automix_state.json';
    debugStationSessionsPath = '${tmp.path}${_s}sessions.json';
    debugDjUiPath = '${tmp.path}${_s}dj_ui.json';
    debugDownloadsDirOverride = () => '${tmp.path}${_s}Downloads';
    debugStationLive = () => live;
    toggles = 0;
    debugStationToggle = () async => toggles++;
  });

  tearDown(() {
    debugVibeRootOverride = null;
    debugTrackGenreIndexPath = null;
    debugVibeHubStatePath = null;
    debugStationSessionsPath = null;
    debugDjUiPath = null;
    debugDownloadsDirOverride = null;
    debugStationLive = null;
    debugStationToggle = null;
    live = const StationLive(null, 0, <String>[]);
    try {
      tmp.deleteSync(recursive: true);
    } catch (_) {}
  });

  Future<void> open(WidgetTester tester, ProviderContainer c) async {
    await tester.pumpWidget(
      UncontrolledProviderScope(
        container: c,
        child: MaterialApp(
          home: Consumer(
            builder: (BuildContext ctx, WidgetRef ref, _) => TextButton(
              onPressed: () => showStartupVibeFlow(ctx, ref, root: root),
              child: const Text('abrir'),
            ),
          ),
        ),
      ),
    );
    await tester.tap(find.text('abrir'));
    for (int i = 0; i < 150; i++) {
      await tester.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 20)),
      );
      await tester.pump();
      if (find.byType(AlertDialog).evaluate().isNotEmpty) break;
    }
  }

  testWidgets('sesion de estacion sin pista + Live DJ guardado: pregunta', (
    WidgetTester tester,
  ) async {
    live = StationLive(song, 65000, <String>[]);
    final ProviderContainer c = ProviderContainer();
    addTearDown(c.dispose);
    final VibeHubNotifier hub = c.read(vibeHubProvider.notifier);
    expect(hub.resumeInfo(), isNull);
    final StartupResumePlan plan = startupResumePlan(
      hub,
      readDjUi(debugDjUiPath),
      tab: c.read(vibeHubProvider).listenTab,
    );
    expect(plan.route, StartupResumeRoute.radioFallback);
    expect(plan.info, isNotNull);
    expect(plan.info!.title, 'Ochenteras');
    expect(plan.info!.trackPath, song);

    await open(tester, c);
    expect(find.textContaining('Estabas escuchando Ochenteras'), findsOneWidget);
    expect(find.text('Seguir escuchando donde quedó'), findsOneWidget);
    expect(find.text('Escoge Tus Géneros Preferidos'), findsNothing);
    await tester.tap(find.text('Seguir escuchando donde quedó'));
    for (int i = 0; i < 20; i++) {
      await tester.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 20)),
      );
      await tester.pump();
    }
    // No se rearma la estacion: no hay nuevo plan de estacion.
    expect(find.byType(AlertDialog), findsNothing);
  });

  testWidgets('sin pista guardada en Live DJ: sigue el selector de generos', (
    WidgetTester tester,
  ) async {
    live = const StationLive(null, 0, <String>[]);
    final ProviderContainer c = ProviderContainer();
    addTearDown(c.dispose);
    final StartupResumePlan plan = startupResumePlan(
      c.read(vibeHubProvider.notifier),
      readDjUi(debugDjUiPath),
      tab: c.read(vibeHubProvider).listenTab,
    );
    expect(plan.info, isNull);
  });
}


