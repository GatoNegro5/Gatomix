import 'dart:io';
import 'dart:math';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:gatomix/core/genre_stations.dart';
import 'package:gatomix/core/persistent_lists.dart';
import 'package:gatomix/providers/curator_provider.dart';
import 'package:gatomix/providers/livedj_provider.dart';
import 'package:gatomix/providers/session_provider.dart';
import 'package:gatomix/providers/vibe_hub_provider.dart';
import 'package:gatomix/services/smart_discovery_service.dart';
import 'package:gatomix/ui/workspaces/livedj_workspace.dart';

// Gabriel 2026-12-10 (Windows, Automix): el icono rojo 'Borrar Cola' de la
// cabecera COLA DE REPRODUCCION no borraba nada: las 10 siguientes seguian.
// Causa: el Hub rellena la cola de la estacion con 2 o menos (10 nuevas) y
// tomaba el vaciado como cola agotada. Prueba de la UI real: LiveDjWorkspace
// de escritorio, toque en el boton real (tooltip) y la cola VISIBLE. Live DJ
// es el real (solo su estado inicial esta sonando); sin motor de audio.

class _PlayingLiveDj extends LiveDjNotifier {
  _PlayingLiveDj(this.session, this.current, this.queue0);
  final String session;
  final String current;
  final List<File> queue0;

  @override
  LiveDjState build() {
    useSessionFile(session);
    return LiveDjState(
      isPlaying: true,
      currentTrackPath: current,
      queue: queue0,
    );
  }
}

const List<VibeGenre> _lib = <VibeGenre>[
  VibeGenre('Actualidad Ingles', 4),
  VibeGenre('Rock Ingles', 4),
];

void main() {
  final String sep = Platform.pathSeparator;
  late Directory tmp;
  late String music;

  String song(String folder, String name) {
    final File f = File('$music$sep$folder$sep$name.mp3')
      ..createSync(recursive: true)
      ..writeAsBytesSync(<int>[0]);
    return f.path;
  }

  setUp(() {
    tmp = Directory.systemTemp.createTempSync('gmx_borrar_cola_');
    music = '${tmp.path}${sep}m';
    final String state = '${tmp.path}${sep}state.json';
    debugVibeRootOverride = '${tmp.path}${sep}R';
    Directory(debugVibeRootOverride!).createSync(recursive: true);
    debugVibeStatePath = state;
    debugVibeHubStatePath = state;
    debugVibeHubScan = (String r) async => _lib;
    debugStationSessionsPath = '${tmp.path}${sep}sessions.json';
    debugPersistentListsPath = '${tmp.path}${sep}lists.json';
    debugTrackGenreIndexPath = '${tmp.path}$sep$kTrackGenreIndexName';
    debugStationRng = Random(7);
    debugDisableCuratorWorker = true;
    debugCuratorService = SmartDiscoveryService(
      search: (String q) async => const <DiscoveryCandidate>[],
      download: (DiscoveryCandidate c, String mp3) async {},
      inboxDir: '${tmp.path}${sep}Inbox',
      now: () => DateTime(2026, 12, 10, 11),
    );
    debugStationCollect = (List<String> folders) async => <String>[
      for (final String f in folders)
        for (int i = 1; i <= 4; i++) song(f, '${f}_$i'),
    ];
    debugLiveDjForceMobile = false;
  });

  tearDown(() {
    debugVibeRootOverride = null;
    debugVibeStatePath = null;
    debugVibeHubStatePath = null;
    debugVibeHubScan = null;
    debugStationSessionsPath = null;
    debugPersistentListsPath = null;
    debugTrackGenreIndexPath = null;
    debugStationRng = null;
    debugDisableCuratorWorker = false;
    debugCuratorService = null;
    debugStationCollect = null;
    debugLiveDjForceMobile = null;
    try {
      tmp.deleteSync(recursive: true);
    } catch (_) {}
  });

  testWidgets('Borrar Cola vacia la cola visible y el Hub no la rellena', (
    WidgetTester t,
  ) async {
    t.view.physicalSize = const Size(1400, 900);
    t.view.devicePixelRatio = 1;
    addTearDown(t.view.reset);
    final String playing = song('Actualidad Ingles', 'Tu Perfume');
    final ProviderContainer c = ProviderContainer(
      overrides: [
        liveDjProvider.overrideWith(
          () => _PlayingLiveDj('${tmp.path}${sep}livedj.json', playing, <File>[
            File(song('Actualidad Ingles', 'Vieja 1')),
          ]),
        ),
      ],
    );
    addTearDown(c.dispose);
    await t.pumpWidget(
      UncontrolledProviderScope(
        container: c,
        child: const MaterialApp(home: LiveDjWorkspace()),
      ),
    );
    Future<void> settle(bool Function() done, {int n = 80}) async {
      for (int i = 0; i < n && !done(); i++) {
        await t.runAsync(
          () => Future<void>.delayed(const Duration(milliseconds: 25)),
        );
        await t.pump();
      }
    }

    Finder k(String key) => find.byKey(Key(key));
    await settle(() => k('vibe-hub-play-momento').evaluate().isNotEmpty);
    await t.tap(k('vibe-hub-play-momento'));
    await settle(() => c.read(vibeHubProvider).activeStation == 'momento');
    await settle(() => c.read(liveDjProvider).queue.length == 4);
    expect(c.read(liveDjProvider).queue, hasLength(4));
    expect(find.textContaining('Actualidad Ingles_'), findsWidgets);

    // DIF-86: Borrar cola vive en el menu de tres puntos.
    await t.tap(find.byKey(const Key('dj-options-menu')));
    await t.pump();
    await t.pump(const Duration(milliseconds: 400));
    await t.tap(find.byKey(const Key('dj-menu-borrar')));
    await t.pump();
    await t.pump(const Duration(milliseconds: 400));
    await t.pump();
    // Tiempo de sobra para que un relleno del Hub (asincrono) entrara.
    await settle(() => false, n: 40);
    final LiveDjState s = c.read(liveDjProvider);
    expect(s.currentTrackPath, playing, reason: 'la que suena no se corta');
    expect(
      <String>[for (final File f in s.queue) f.path],
      isEmpty,
      reason: 'Borrar Cola deja la cola vacia',
    );
    expect(find.textContaining('Actualidad Ingles_'), findsNothing);
    expect(t.takeException(), isNull);
    await t.pumpWidget(const SizedBox());
    for (int i = 0; i < 8; i++) {
      await t.pump(const Duration(milliseconds: 300));
    }
    // Topes de 45 s del analisis de BPM de las filas (sin motor en pruebas).
    await t.pump(const Duration(seconds: 50));
  });
}