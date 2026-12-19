// Similitud C7 (Gabriel pt569u): "Estacion desde esta cancion" en la Radio.
// Las parecidas vienen del servicio (aqui falso) y la cola pasa por
// planStation/_startPlan de siempre; el relleno pide mas parecidas a la
// semilla. Todo en %TEMP%, sin Live DJ real ni biblioteca.
import 'dart:io';
import 'dart:math';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:gatomix/core/genre_stations.dart';
import 'package:gatomix/providers/dj_ui_provider.dart'
    show DjMode, DjUiState, debugDjUiPath, writeDjUi;
import 'package:gatomix/providers/session_provider.dart';
import 'package:gatomix/providers/vibe_hub_provider.dart';

final String _s = Platform.pathSeparator;

void _mp3(String path) {
  File(path)
    ..createSync(recursive: true)
    ..writeAsBytesSync(List<int>.filled(64, 7));
}

void main() {
  late Directory tmp;
  late String seed;
  late List<String> hits;
  final List<StationPlan> plays = <StationPlan>[];
  final List<List<String>> appended = <List<String>>[];
  final List<(String, int, List<String>)> asked =
      <(String, int, List<String>)>[];
  StationLive live = const StationLive(null, 0, <String>[]);

  setUp(() {
    tmp = Directory.systemTemp.createTempSync('gmx_simradio_');
    final String root = '${tmp.path}${_s}Music${_s}ReGenial';
    seed = '$root${_s}Gloria Gaynor - I Will Survive.mp3';
    _mp3(seed);
    hits = <String>[
      for (int i = 0; i < 12; i++) '$root${_s}Artista $i - Tema $i.mp3',
    ];
    hits.forEach(_mp3);
    debugVibeRootOverride = root;
    debugTrackGenreIndexPath = '${tmp.path}${_s}idx.json';
    debugVibeHubStatePath = '${tmp.path}${_s}automix_state.json';
    debugStationSessionsPath = '${tmp.path}${_s}sessions.json';
    debugFolderListenPath = '${tmp.path}${_s}folder_listen.json';
    debugDjUiPath = '${tmp.path}${_s}_dj_ui.json';
    // La estacion parecida es de la Radio: modo guardado Radio (por defecto
    // es Automix, y desde PENDIENTE-2A Automix no rellena la similar).
    writeDjUi(debugDjUiPath, const DjUiState(mode: DjMode.radio));
    debugVibeHubScan = (String r) async => const <VibeGenre>[];
    debugStationRng = Random(7);
    plays.clear();
    appended.clear();
    asked.clear();
    live = const StationLive(null, 0, <String>[]);
    debugStationPlay = (StationPlan p) async => plays.add(p);
    debugStationAppend = (List<String> p) async => appended.add(p);
    debugStationLive = () => live;
    debugStationFeed = (String k, StationFeed f, int n) async =>
        const <String>[];
    debugSimilarTo = (String s, int n, List<String> ex) async {
      asked.add((s, n, ex));
      return <String>[
        for (final String h in hits)
          if (!ex.contains(h)) h,
      ].take(n).toList();
    };
  });

  tearDown(() {
    debugVibeRootOverride = null;
    debugTrackGenreIndexPath = null;
    debugVibeHubStatePath = null;
    debugStationSessionsPath = null;
    debugFolderListenPath = null;
    debugDjUiPath = null;
    debugVibeHubScan = null;
    debugStationRng = null;
    debugStationPlay = null;
    debugStationAppend = null;
    debugStationLive = null;
    debugStationFeed = null;
    debugSimilarTo = null;
    try {
      tmp.deleteSync(recursive: true);
    } catch (_) {}
  });

  test(
    'la semilla suena primero y las parecidas pasan por planStation',
    () async {
      final ProviderContainer c = ProviderContainer();
      addTearDown(c.dispose);
      final VibeHubNotifier hub = c.read(vibeHubProvider.notifier);
      final String msg = await hub.playSimilarStation(seed);
      expect(plays, hasLength(1));
      expect(plays.single.currentTrackPath, seed);
      expect(plays.single.queue.toSet(), hits.toSet());
      expect(plays.single.queue, isNot(contains(seed)));
      expect(asked.single.$1, seed);
      expect(asked.single.$2, kSimilarStationSize);
      expect(c.read(vibeHubProvider).activeStation, kSimilarStationKey);
      expect(c.read(vibeHubProvider).busy, isFalse);
      expect(msg, contains('12 canciones parecidas'));
    },
  );

  test('sin huella de sonido: no suena nada y avisa', () async {
    debugSimilarTo = (String s, int n, List<String> ex) async =>
        const <String>[];
    final ProviderContainer c = ProviderContainer();
    addTearDown(c.dispose);
    final String msg = await c
        .read(vibeHubProvider.notifier)
        .playSimilarStation(seed);
    expect(plays, isEmpty);
    expect(msg, contains('huella'));
    expect(c.read(vibeHubProvider).activeStation, isNot(kSimilarStationKey));
  });

  test('una pista _K no arma estacion', () async {
    final ProviderContainer c = ProviderContainer();
    addTearDown(c.dispose);
    await c
        .read(vibeHubProvider.notifier)
        .playSimilarStation(seed.replaceFirst('.mp3', '_K.mp3'));
    expect(plays, isEmpty);
    expect(asked, isEmpty);
  });

  test(
    'relleno: mas parecidas a la semilla, sin lo que suena ni la cola',
    () async {
      final ProviderContainer c = ProviderContainer();
      addTearDown(c.dispose);
      final VibeHubNotifier hub = c.read(vibeHubProvider.notifier);
      await hub.playSimilarStation(seed);
      live = StationLive(seed, 0, <String>[hits[0]]);
      final int n = await hub.refillStationIfLow();
      expect(n, greaterThan(0));
      final List<String> got = appended.single;
      expect(got, isNot(contains(seed)));
      expect(got, isNot(contains(hits[0])));
      expect(asked.last.$1, seed);
      expect(asked.last.$3, containsAll(<String>[seed, hits[0]]));
    },
  );
}
