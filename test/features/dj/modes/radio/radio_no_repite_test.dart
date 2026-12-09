// 3.2.58 (Gabriel pt686u 2026-12-09 14:50): "la cola la repite cada vez que
// cambia y suena la misma y la misma". Simulacion de escucha de una Radio
// con un Live DJ falso (cola y pista en memoria) que avanza con
// `noteTrackChange` como el tracker real. Todo en %TEMP%.
import 'dart:io';
import 'dart:math';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:gatomix/core/genre_stations.dart';
import 'package:gatomix/providers/dj_ui_provider.dart' show debugDjUiPath;
import 'package:gatomix/providers/session_provider.dart';
import 'package:gatomix/providers/vibe_hub_provider.dart';

final String _s = Platform.pathSeparator;

void _mp3(String path) {
  File(path)
    ..createSync(recursive: true)
    ..writeAsBytesSync(List<int>.filled(64, 7));
}

class _FakeLive {
  String? current;
  List<String> queue = <String>[];
  final List<String> heard = <String>[];
}

void main() {
  late Directory tmp;
  late String root;
  late _FakeLive live;

  void wire() {
    // Como Live DJ real (_loadStationLive): con musica sonando la actual NO
    // se corta; la pista de la estacion nueva entra primera en la cola.
    debugStationPlay = (StationPlan p) async {
      final String? cur = live.current;
      if (cur != null) {
        live.queue = <String>[
          if (p.currentTrackPath != null && p.currentTrackPath != cur)
            p.currentTrackPath!,
          ...p.queue.where((String x) => x != cur),
        ];
        return;
      }
      live.current = p.currentTrackPath;
      live.queue = List<String>.from(p.queue);
      if (live.current != null) live.heard.add(live.current!);
    };
    debugStationLive = () => StationLive(live.current, 0, live.queue);
    debugStationAppend = (List<String> p) async => live.queue.addAll(p);
    debugStationFeed = (String k, StationFeed f, int n) async =>
        const <String>[];
  }

  Future<void> advance(VibeHubNotifier hub, int n) async {
    for (int i = 0; i < n; i++) {
      if (live.queue.isEmpty) return;
      final String prev = live.current!;
      final String next = live.queue.removeAt(0);
      live.current = next;
      live.heard.add(next);
      await hub.noteTrackChange(prev, next, List<String>.from(live.queue));
      await hub.refillStationIfLow();
      await hub.stationsSettled;
    }
  }

  setUp(() async {
    tmp = Directory.systemTemp.createTempSync('gmx_repite_');
    root = '${tmp.path}${_s}Music${_s}ReGenial';
    for (int i = 0; i < 40; i++) {
      _mp3('$root${_s}80s Ingles${_s}Pop 80s${_s}Ochentera $i.mp3');
      _mp3('$root${_s}Actualidad Espanol${_s}Pop Latino${_s}Nueva $i.mp3');
    }
    debugVibeRootOverride = root;
    debugTrackGenreIndexPath = '${tmp.path}${_s}idx.json';
    debugVibeHubStatePath = '${tmp.path}${_s}automix_state.json';
    debugStationSessionsPath = '${tmp.path}${_s}sessions.json';
    debugFolderListenPath = '${tmp.path}${_s}folder_listen.json';
    debugDjUiPath = '${tmp.path}${_s}_dj_ui.json';
    final List<VibeGenre> genres = await scanVibeGenres(root);
    debugVibeHubScan = (String r) async => genres;
    debugStationSplit = await scanStationSplit(root, genres);
    debugStationRng = Random(11);
    live = _FakeLive();
    wire();
  });

  tearDown(() {
    debugVibeRootOverride = null;
    debugTrackGenreIndexPath = null;
    debugVibeHubStatePath = null;
    debugStationSessionsPath = null;
    debugFolderListenPath = null;
    debugDjUiPath = null;
    debugVibeHubScan = null;
    debugStationSplit = null;
    debugStationRng = null;
    debugStationPlay = null;
    debugStationLive = null;
    debugStationAppend = null;
    debugStationFeed = null;
    try {
      tmp.deleteSync(recursive: true);
    } catch (_) {}
  });

  List<String> repeats(List<String> heard) {
    final Set<String> seen = <String>{};
    return <String>[
      for (final String p in heard)
        if (!seen.add(p)) p.split(_s).last,
    ];
  }

  test(
    'escucha larga con relleno: ninguna se repite antes de agotar',
    () async {
      final ProviderContainer c = ProviderContainer();
      addTearDown(c.dispose);
      final VibeHubNotifier hub = c.read(vibeHubProvider.notifier);
      await hub.refresh();
      await hub.playStation('ochenteras', <String>['Pop']);
      await hub.stationsSettled;
      await advance(hub, 30);
      expect(repeats(live.heard), isEmpty);
    },
  );

  test('ir a otra estacion y volver no repite lo ya sonado', () async {
    final ProviderContainer c = ProviderContainer();
    addTearDown(c.dispose);
    final VibeHubNotifier hub = c.read(vibeHubProvider.notifier);
    await hub.refresh();
    await hub.playStation('ochenteras', <String>['Pop']);
    await hub.stationsSettled;
    await advance(hub, 12);
    final List<String> heardOch = List<String>.from(live.heard);
    await hub.playStation('momento', stationAllSubs('momento'));
    await hub.stationsSettled;
    await advance(hub, 5);
    live.heard.clear();
    await hub.playStation('ochenteras', <String>['Pop']);
    await hub.stationsSettled;
    await advance(hub, 12);
    final Set<String> before = heardOch.toSet();
    final List<String> again = <String>[
      for (final String p in live.heard)
        if (before.contains(p)) p.split(_s).last,
    ];
    // Solo puede volver la que quedo sonando al irse (sigue donde quedo).
    expect(again.length, lessThanOrEqualTo(1), reason: '$again');
  });

  test('cerrar y abrir la app: sigue sin repetir', () async {
    ProviderContainer c = ProviderContainer();
    VibeHubNotifier hub = c.read(vibeHubProvider.notifier);
    await hub.refresh();
    await hub.playStation('ochenteras', <String>['Pop']);
    await hub.stationsSettled;
    await advance(hub, 10);
    final Set<String> before = live.heard.toSet();
    c.dispose();
    live = _FakeLive();
    wire();
    c = ProviderContainer();
    addTearDown(c.dispose);
    hub = c.read(vibeHubProvider.notifier);
    await hub.refresh();
    await hub.resumeActive();
    await hub.stationsSettled;
    await advance(hub, 10);
    final List<String> again = <String>[
      for (final String p in live.heard)
        if (before.contains(p)) p.split(_s).last,
    ];
    expect(again.length, lessThanOrEqualTo(1), reason: '$again');
  });

  test(
    'cambiar de estacion varias veces sin avanzar: no sale lo ya sonado',
    () async {
      final ProviderContainer c = ProviderContainer();
      addTearDown(c.dispose);
      final VibeHubNotifier hub = c.read(vibeHubProvider.notifier);
      await hub.refresh();
      await hub.playStation('ochenteras', <String>['Pop']);
      await hub.stationsSettled;
      await advance(hub, 8);
      await hub.playStation('momento', stationAllSubs('momento'));
      await hub.stationsSettled;
      await advance(hub, 8);
      for (int i = 0; i < 3; i++) {
        await hub.playStation('ochenteras', <String>['Pop']);
        await hub.stationsSettled;
        await hub.playStation('momento', stationAllSubs('momento'));
        await hub.stationsSettled;
      }
      await advance(hub, 10);
      expect(repeats(live.heard), isEmpty);
    },
  );
}
