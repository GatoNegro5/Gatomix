// 3.2.58 (Gabriel pt680u / pt681u): "cambio a Musica del Momento y no cambia
// la cola". Live DJ rechaza `loadStation` en pausa a mitad de un cruce y el
// Hub igual pasaba la estacion activa, guardaba la sesion nueva y decia
// "N canciones". Ahora, si Live DJ la rechaza, nada cambia y avisa.
// Todo en %TEMP%: sin Live DJ real ni biblioteca real.
import 'dart:io';
import 'dart:math';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:gatomix/core/genre_stations.dart';
import 'package:gatomix/core/persistent_lists.dart';
import 'package:gatomix/providers/dj_ui_provider.dart' show debugDjUiPath;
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
  late String root;
  late String sessions;
  final List<StationPlan> plays = <StationPlan>[];
  bool loadOk = true;

  setUp(() async {
    tmp = Directory.systemTemp.createTempSync('gmx_cruce_');
    root = '${tmp.path}${_s}Music${_s}ReGenial';
    sessions = '${tmp.path}${_s}sessions.json';
    for (int i = 0; i < 4; i++) {
      _mp3('$root${_s}80s Ingles${_s}Pop 80s${_s}Ochentera $i.mp3');
      _mp3('$root${_s}Actualidad Espanol${_s}Pop Latino${_s}Nueva $i.mp3');
    }
    debugVibeRootOverride = root;
    debugTrackGenreIndexPath = '${tmp.path}${_s}idx.json';
    debugVibeHubStatePath = '${tmp.path}${_s}automix_state.json';
    debugStationSessionsPath = sessions;
    debugFolderListenPath = '${tmp.path}${_s}folder_listen.json';
    debugDjUiPath = '${tmp.path}${_s}_dj_ui.json';
    final List<VibeGenre> genres = await scanVibeGenres(root);
    debugVibeHubScan = (String r) async => genres;
    debugStationSplit = await scanStationSplit(root, genres);
    debugStationRng = Random(7);
    plays.clear();
    loadOk = true;
    debugStationPlay = (StationPlan p) async => plays.add(p);
    debugStationLoadOk = (StationPlan p) => loadOk;
    debugStationLive = () => const StationLive(null, 0, <String>[]);
    debugStationAppend = (List<String> p) async {};
    debugStationFeed = (String k, StationFeed f, int n) async =>
        const <String>[];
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
    debugStationLoadOk = null;
    debugStationLive = null;
    debugStationAppend = null;
    debugStationFeed = null;
    try {
      tmp.deleteSync(recursive: true);
    } catch (_) {}
  });

  test('rechazada: sigue Ochenteras, sin sesion nueva y con aviso', () async {
    final ProviderContainer c = ProviderContainer();
    addTearDown(c.dispose);
    final VibeHubNotifier hub = c.read(vibeHubProvider.notifier);
    await hub.refresh();
    expect(await hub.playStation('ochenteras', <String>['Pop']), 4);
    expect(c.read(vibeHubProvider).activeStation, 'ochenteras');
    await hub.stationsSettled;

    loadOk = false;
    final int n = await hub.playStation('momento', stationAllSubs('momento'));
    await hub.stationsSettled;
    expect(n, 0);
    final VibeHubState s = c.read(vibeHubProvider);
    expect(s.activeStation, 'ochenteras');
    expect(s.message, contains('mezcla en curso'));
    expect(s.message, isNot(contains('canciones')));
    expect(hub.savedActiveStation(), 'ochenteras');
    expect(hub.stationSession('momento'), isNull);
    expect(hub.activePersistentListKey, persistentGenreKey('ochenteras'));
    final GenreSessionDoc disk = GenreSessionDoc.read(sessions);
    expect(disk.active, 'ochenteras');
    expect(disk.stations['momento'], isNull);
    final PersistentListsStore st = PersistentListsStore.at(
      persistentListsPathNear(sessions),
    );
    expect(
      st.get(kPersistentSpaceLiveDj, persistentGenreKey('momento')),
      isNull,
    );
  });

  test('rechazada: la sesion guardada de Momento no se pisa', () async {
    final ProviderContainer c = ProviderContainer();
    addTearDown(c.dispose);
    final VibeHubNotifier hub = c.read(vibeHubProvider.notifier);
    await hub.refresh();
    await hub.playStation('momento', stationAllSubs('momento'));
    await hub.stationsSettled;
    final GenreSession before = hub.stationSession('momento')!;
    await hub.playStation('ochenteras', <String>['Pop']);
    await hub.stationsSettled;

    loadOk = false;
    await hub.playStation('momento', stationAllSubs('momento'));
    await hub.stationsSettled;
    final GenreSession after = hub.stationSession('momento')!;
    expect(after.currentTrackPath, before.currentTrackPath);
    expect(after.remainingQueuePaths, before.remainingQueuePaths);
    expect(hub.savedActiveStation(), 'ochenteras');
    expect(GenreSessionDoc.read(sessions).active, 'ochenteras');
  });

  // Cambio 3: la estacion rechazada queda pendiente y entra sola cuando
  // vuelve a sonar o termina la mezcla; se cancela si eliges otra o paras.
  Future<VibeHubNotifier> rechazada(ProviderContainer c) async {
    final VibeHubNotifier hub = c.read(vibeHubProvider.notifier);
    await hub.refresh();
    await hub.playStation('ochenteras', <String>['Pop']);
    await hub.stationsSettled;
    loadOk = false;
    expect(await hub.playStation('momento', stationAllSubs('momento')), 0);
    await hub.stationsSettled;
    return hub;
  }

  test(
    'pendiente: en pausa a mitad del cruce espera; al sonar entra una vez',
    () async {
      final ProviderContainer c = ProviderContainer();
      addTearDown(c.dispose);
      final VibeHubNotifier hub = await rechazada(c);
      final int before = plays.length;
      expect(await hub.notePendingLive(current: 'x.mp3', playing: false), 0);
      expect(plays.length, before);
      expect(c.read(vibeHubProvider).activeStation, 'ochenteras');

      loadOk = true;
      final int n = await hub.notePendingLive(current: 'x.mp3', playing: true);
      await hub.stationsSettled;
      expect(n, 4);
      expect(plays.length, before + 1);
      final VibeHubState s = c.read(vibeHubProvider);
      expect(s.activeStation, 'momento');
      expect(s.message, contains('4 canciones'));
      expect(hub.savedActiveStation(), 'momento');
      expect(await hub.notePendingLive(current: 'y.mp3', playing: true), 0);
      expect(plays.length, before + 1);
    },
  );

  test('pendiente: se cancela si eliges otra estacion', () async {
    final ProviderContainer c = ProviderContainer();
    addTearDown(c.dispose);
    final VibeHubNotifier hub = await rechazada(c);
    loadOk = true;
    await hub.playStation('ochenteras', <String>['Pop']);
    await hub.stationsSettled;
    final int before = plays.length;
    expect(await hub.notePendingLive(current: 'x.mp3', playing: true), 0);
    expect(plays.length, before);
    expect(c.read(vibeHubProvider).activeStation, 'ochenteras');
  });

  test('pendiente: se cancela si paras la musica', () async {
    final ProviderContainer c = ProviderContainer();
    addTearDown(c.dispose);
    final VibeHubNotifier hub = await rechazada(c);
    final int before = plays.length;
    expect(await hub.notePendingLive(current: null, playing: false), 0);
    loadOk = true;
    expect(await hub.notePendingLive(current: 'x.mp3', playing: true), 0);
    expect(plays.length, before);
    expect(c.read(vibeHubProvider).activeStation, 'ochenteras');
  });

  // Caso del trace (09:25): la mezcla dura mas que los 30 s que Live DJ
  // espera en `loadStation`; el rechazo llega con la musica SONANDO y la
  // pista actual ya cambio al empezar el cruce, asi que despues no hay
  // ningun evento (pista ni play/pausa) que dispare el reintento.
  test(
    'pendiente: sonando, sin eventos, reintenta solo hasta que entra',
    () async {
      final ProviderContainer c = ProviderContainer();
      addTearDown(c.dispose);
      debugPendingRetryEvery = const Duration(milliseconds: 20);
      addTearDown(() => debugPendingRetryEvery = null);
      debugStationLive = () => const StationLive('x.mp3', 0, <String>[]);
      final VibeHubNotifier hub = await rechazada(c);
      final int before = plays.length;
      // La mezcla sigue: cada reintento tambien es rechazado.
      await Future<void>.delayed(const Duration(milliseconds: 120));
      expect(plays.length, greaterThan(before));
      expect(c.read(vibeHubProvider).activeStation, 'ochenteras');
      // La mezcla termina: sin ningun evento, entra sola.
      loadOk = true;
      // CI Linux 2026-12-15 (v3.2.66): 120 ms fijos no alcanzaban en un runner
      // cargado. Se espera (tope 5 s) a que el reintento solo haga entrar Momento.
      final Stopwatch sw = Stopwatch()..start();
      while (c.read(vibeHubProvider).activeStation != 'momento' &&
          sw.elapsed < const Duration(seconds: 5)) {
        await Future<void>.delayed(const Duration(milliseconds: 20));
      }
      await hub.stationsSettled;
      final VibeHubState s = c.read(vibeHubProvider);
      expect(s.activeStation, 'momento');
      expect(hub.savedActiveStation(), 'momento');
      final int after = plays.length;
      await Future<void>.delayed(const Duration(milliseconds: 100));
      expect(plays.length, after, reason: 'una vez entra, no reintenta mas');
    },
  );

  test(
    'pendiente: el reintento solo tiene tope y se cancela al elegir otra',
    () async {
      final ProviderContainer c = ProviderContainer();
      addTearDown(c.dispose);
      debugPendingRetryEvery = const Duration(milliseconds: 20);
      addTearDown(() => debugPendingRetryEvery = null);
      debugStationLive = () => const StationLive('x.mp3', 0, <String>[]);
      final VibeHubNotifier hub = await rechazada(c);
      loadOk = true;
      await hub.playStation('ochenteras', <String>['Pop']);
      await hub.stationsSettled;
      final int before = plays.length;
      await Future<void>.delayed(const Duration(milliseconds: 150));
      expect(plays.length, before);
      expect(c.read(vibeHubProvider).activeStation, 'ochenteras');
    },
  );
}
