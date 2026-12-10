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

// Gabriel t735u/t736u (2026-12-10, Windows): en Dj > Automix > Por generos
// marcar el visto de Rock y quitar el de Musica del Momento NO cambiaba la
// cola. Esperado: la que suena se queda y TODO lo que viene es de Rock, asi
// la mezcla pasa de esa cancion a la primera de Rock.
// Prueba de la UI real: LiveDjWorkspace de escritorio, toques en los vistos
// maestros reales (vibe-hub-master-*) y la cola VISIBLE de la derecha. Live DJ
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
    tmp = Directory.systemTemp.createTempSync('gmx_visto_cola_');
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

  testWidgets('visto Rock + quitar Momento: la que suena sigue y la cola '
      'visible pasa entera a Rock', (WidgetTester t) async {
    t.view.physicalSize = const Size(1400, 900);
    t.view.devicePixelRatio = 1;
    addTearDown(t.view.reset);
    final String playing = song('Actualidad Ingles', 'Tu Perfume');
    final ProviderContainer c = ProviderContainer(
      overrides: [
        liveDjProvider.overrideWith(
          () => _PlayingLiveDj('${tmp.path}${sep}livedj.json', playing, <File>[
            File(song('Actualidad Ingles', 'Vieja 1')),
            File(song('Actualidad Ingles', 'Vieja 2')),
            File(song('Actualidad Ingles', 'Vieja 3')),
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
    Future<void> settle(bool Function() done) async {
      for (int i = 0; i < 80 && !done(); i++) {
        await t.runAsync(
          () => Future<void>.delayed(const Duration(milliseconds: 25)),
        );
        await t.pump();
      }
    }

    Finder k(String key) => find.byKey(Key(key));
    await settle(() => k('vibe-hub-master-rock').evaluate().isNotEmpty);
    // Suena Musica del Momento (como en la laptop de Gabriel).
    await t.tap(k('vibe-hub-play-momento'));
    await settle(() => c.read(vibeHubProvider).activeStation == 'momento');
    expect(c.read(vibeHubProvider).activeStation, 'momento');

    // Lo que hizo Gabriel: visto en Rock y quitar el de Momento.
    await t.tap(k('vibe-hub-master-rock'));
    await t.pump();
    await t.tap(k('vibe-hub-master-momento'));
    await t.pump();
    bool allRock() {
      final List<File> q = c.read(liveDjProvider).queue;
      return q.isNotEmpty && q.every((File f) => f.path.contains('Rock Ingles'));
    }

    await settle(allRock);
    final LiveDjState s = c.read(liveDjProvider);
    expect(s.currentTrackPath, playing, reason: 'la que suena se queda');
    expect(
      <String>[for (final File f in s.queue) f.path],
      everyElement(contains('Rock Ingles')),
      reason: 'todo lo que viene es de Rock',
    );
    expect(s.queue, isNotEmpty);
    // La cola VISIBLE (panel derecho) ya no muestra Momento, si Rock.
    await t.pump();
    expect(find.textContaining('Vieja'), findsNothing);
    expect(find.textContaining('Actualidad Ingles_'), findsNothing);
    expect(find.textContaining('Rock Ingles_'), findsWidgets);
    expect(c.read(vibeHubProvider).activeStation, 'rock');
    expect(t.takeException(), isNull);
    // Fuera el arbol y el relleno de BPM de fondo (temporizador de 250 ms).
    await t.pumpWidget(const SizedBox());
    for (int i = 0; i < 8; i++) {
      await t.pump(const Duration(milliseconds: 300));
    }
    // Topes de 45 s del analisis de BPM de las filas (sin motor en pruebas).
    await t.pump(const Duration(seconds: 50));
  });
}