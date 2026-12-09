// t692u (Gabriel 2026-12-09): una nueva de Por Revisar (DESCUBRE) ya puesta en
// la cola de una estacion NO se vuelve a poner en esa cola hasta que la cola
// se acabe del todo y se rearme. Se guarda por estacion con su sesion:
// cambiar de estacion o de modo y volver no la vuelve a poner.
import 'dart:io';
import 'dart:math';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:gatomix/core/genre_stations.dart';
import 'package:gatomix/providers/dj_ui_provider.dart' show debugDjUiPath;
import 'package:gatomix/providers/livedj_provider.dart';
import 'package:gatomix/providers/session_provider.dart';
import 'package:gatomix/providers/vibe_hub_provider.dart';

final String _s = Platform.pathSeparator;

void _mp3(String path) {
  File(path)
    ..createSync(recursive: true)
    ..writeAsBytesSync(List<int>.filled(64, 7));
}

String _name(String p) => p.split(_s).last;

class _Live extends LiveDjNotifier {
  _Live(this.calls);
  final List<String> calls;
  @override
  LiveDjState build() => LiveDjState();
  @override
  int interleaveDiscovery(List<File> files, {int every = 3}) {
    calls.add('in:${files.map((File f) => _name(f.path)).join(',')}');
    return files.length;
  }
}

void main() {
  late Directory tmp;
  late String root;
  late String nueva;
  final List<String> calls = <String>[];
  final List<StationPlan> plays = <StationPlan>[];

  setUp(() async {
    tmp = Directory.systemTemp.createTempSync('gmx_unavez_');
    root = '${tmp.path}${_s}Music${_s}ReGenial';
    for (int i = 0; i < 4; i++) {
      _mp3('$root${_s}80s Ingles${_s}New Wave y Punk${_s}Punk $i.mp3');
      _mp3('$root${_s}Salsa${_s}Salsa Clasica${_s}Salsa $i.mp3');
    }
    nueva = '${tmp.path}${_s}Music${_s}DESCUBRE${_s}Nueva Ochentera.mp3';
    _mp3(nueva);
    debugVibeRootOverride = root;
    debugTrackGenreIndexPath = '${tmp.path}${_s}idx.json';
    debugVibeHubStatePath = '${tmp.path}${_s}automix_state.json';
    debugStationSessionsPath = '${tmp.path}${_s}sessions.json';
    debugFolderListenPath = '${tmp.path}${_s}folder_listen.json';
    debugDjUiPath = '${tmp.path}${_s}_dj_ui.json';
    final List<VibeGenre> genres = await scanVibeGenres(root);
    debugVibeHubScan = (String r) async => genres;
    debugStationSplit = await scanStationSplit(root, genres);
    debugStationRng = Random(7);
    debugStationPlay = (StationPlan p) async => plays.add(p);
    debugStationFeed = (String k, StationFeed f, int n) async =>
        k == 'ochenteras' ? <String>[nueva] : const <String>[];
    calls.clear();
    plays.clear();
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
    debugStationFeed = null;
    try {
      tmp.deleteSync(recursive: true);
    } catch (_) {}
  });

  final List<ProviderContainer> made = <ProviderContainer>[];

  ProviderContainer make() {
    final ProviderContainer c = ProviderContainer(
      overrides: [liveDjProvider.overrideWith(() => _Live(calls))],
    );
    made.add(c);
    addTearDown(c.dispose);
    return c;
  }

  Future<VibeHubNotifier> radio(ProviderContainer c) async {
    final VibeHubNotifier hub = c.read(vibeHubProvider.notifier);
    await hub.refresh();
    hub.restoreDiscoveryFlag(true);
    return hub;
  }

  Future<void> settle(VibeHubNotifier hub) async {
    await Future<void>.delayed(const Duration(milliseconds: 300));
    await hub.stationsSettled;
  }

  int inserted() =>
      calls.where((String c) => c == 'in:Nueva Ochentera.mp3').length;

  test('bombeos repetidos: la misma nueva entra una sola vez', () async {
    final VibeHubNotifier hub = await radio(make());
    await hub.playStation('ochenteras', <String>['Punk']);
    await settle(hub);
    await hub.pumpDiscovery();
    await hub.pumpDiscovery();
    await settle(hub);
    expect(inserted(), 1);
  });

  test('cambiar de estacion y volver, o reabrir la app: no se vuelve a poner',
      () async {
    final VibeHubNotifier hub = await radio(make());
    await hub.playStation('ochenteras', <String>['Punk']);
    await settle(hub);
    expect(inserted(), 1);
    await hub.playStation('salsa', stationAllSubs('salsa'));
    await settle(hub);
    await hub.playStation('ochenteras', <String>['Punk']);
    await settle(hub);
    await hub.pumpDiscovery();
    await settle(hub);
    expect(inserted(), 1, reason: 'volver a la estacion');

    // Reabrir la app: otro contenedor, mismo disco.
    final VibeHubNotifier hub2 = await radio(make());
    await hub2.playStation('ochenteras', <String>['Punk']);
    await settle(hub2);
    await hub2.pumpDiscovery();
    await settle(hub2);
    expect(inserted(), 1, reason: 'reabrir la app');
  });

  test('la cola de la estacion se acaba y se rearma: vuelve a poder entrar',
      () async {
    final VibeHubNotifier hub = await radio(make());
    await hub.playStation('ochenteras', <String>['Punk']);
    await settle(hub);
    expect(inserted(), 1);
    // Reiniciar lista: borra la lista de la estacion (y con ella lo anotado).
    await hub.resetStationList('ochenteras', replay: true);
    await settle(hub);
    await hub.pumpDiscovery();
    await settle(hub);
    expect(inserted(), 2);
  });

  test('se acaban todas las de la estacion y se vuelve a tocar: rearma y la nueva puede entrar',
      () async {
    final VibeHubNotifier hub = await radio(make());
    await hub.playStation('ochenteras', <String>['Punk']);
    await settle(hub);
    expect(inserted(), 1);
    final GenreSession s0 = hub.stationSession('ochenteras')!;
    final List<String> order = <String>[
      s0.currentTrackPath!,
      ...s0.remainingQueuePaths,
    ];
    // Suenan todas, una tras otra, hasta que no queda ninguna.
    for (int i = 0; i + 1 < order.length; i++) {
      await hub.noteTrackChange(order[i], order[i + 1], order.sublist(i + 2));
    }
    await hub.noteTrackChange(order.last, null, const <String>[]);
    await hub.stationsSettled;
    await hub.playStation('ochenteras', <String>['Punk']);
    await settle(hub);
    await hub.pumpDiscovery();
    await settle(hub);
    expect(inserted(), 2);
  });
}
