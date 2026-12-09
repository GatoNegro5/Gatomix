// 3.2.58: la sesion guardada de una estacion solo anota pistas suyas.
// Caso real (09:25, Gabriel): Musica del Momento quedo con 77 pistas de
// Ochenteras porque `noteTrackChange` guardaba lo que sonara en Live DJ.
// Todo en %TEMP%: sin Live DJ real ni biblioteca real.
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

void main() {
  late Directory tmp;
  late String root;
  final List<StationPlan> plays = <StationPlan>[];

  setUp(() async {
    tmp = Directory.systemTemp.createTempSync('gmx_propia_');
    root = '${tmp.path}${_s}Music${_s}ReGenial';
    for (int i = 0; i < 4; i++) {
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
    debugStationRng = Random(7);
    plays.clear();
    debugStationPlay = (StationPlan p) async => plays.add(p);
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
    debugStationLive = null;
    debugStationAppend = null;
    debugStationFeed = null;
    try {
      tmp.deleteSync(recursive: true);
    } catch (_) {}
  });

  String och(int i) => '$root${_s}80s Ingles${_s}Pop 80s${_s}Ochentera $i.mp3';

  test(
    'noteTrackChange: pistas de otra estacion no entran a la sesion',
    () async {
      final ProviderContainer c = ProviderContainer();
      addTearDown(c.dispose);
      final VibeHubNotifier hub = c.read(vibeHubProvider.notifier);
      await hub.refresh();
      expect(await hub.playStation('momento', stationAllSubs('momento')), 4);
      await hub.stationsSettled;
      final GenreSession before = hub.stationSession('momento')!;

      await hub.noteTrackChange(och(0), och(1), <String>[och(2), och(3)]);
      await hub.stationsSettled;
      final GenreSession after = hub.stationSession('momento')!;
      expect(after.currentTrackPath, before.currentTrackPath);
      expect(after.remainingQueuePaths, before.remainingQueuePaths);
      expect(after.playedPaths, isNot(contains(och(0))));

      // Pistas suyas: si se anotan.
      final String cur = before.currentTrackPath!;
      final List<String> q = before.remainingQueuePaths;
      await hub.noteTrackChange(cur, q.first, q.sublist(1));
      await hub.stationsSettled;
      final GenreSession mine = hub.stationSession('momento')!;
      expect(mine.currentTrackPath, q.first);
      expect(mine.playedPaths, contains(cur));
    },
  );

  String nueva(int i) =>
      '$root${_s}Actualidad Espanol${_s}Pop Latino${_s}Nueva $i.mp3';

  Future<void> saved(GenreSession s) => GenreSessionDoc(
    active: 'momento',
    stations: <String, GenreSession>{'momento': s},
  ).write('${tmp.path}${_s}sessions.json');

  test('resumeActive: no sigue una pista de otra estacion guardada', () async {
    final String descubre = '${tmp.path}${_s}Music${_s}DESCUBRE${_s}Nueva.mp3';
    _mp3(descubre);
    await saved(
      GenreSession(
        subGenresChecked: stationAllSubs('momento'),
        currentTrackPath: och(1),
        positionMs: 5000,
        remainingQueuePaths: <String>[och(2), nueva(0), descubre, nueva(1)],
      ),
    );
    final ProviderContainer c = ProviderContainer();
    addTearDown(c.dispose);
    final VibeHubNotifier hub = c.read(vibeHubProvider.notifier);
    await hub.refresh();
    expect(await hub.resumeActive(), greaterThan(0));
    await hub.stationsSettled;
    final StationPlan p = plays.last;
    final List<String> all = <String>[
      if (p.currentTrackPath != null) p.currentTrackPath!,
      ...p.queue,
    ];
    expect(all.where((String x) => x.contains('80s Ingles')), isEmpty);
    expect(p.currentTrackPath, isNot(och(1)));
    expect(c.read(vibeHubProvider).activeStation, 'momento');
  });

  test('resumeActive: la pista propia sigue igual; fuera lo ajeno', () async {
    final String descubre = '${tmp.path}${_s}Music${_s}DESCUBRE${_s}Nueva.mp3';
    _mp3(descubre);
    await saved(
      GenreSession(
        subGenresChecked: stationAllSubs('momento'),
        currentTrackPath: nueva(2),
        positionMs: 5000,
        remainingQueuePaths: <String>[nueva(3), och(0), descubre],
      ),
    );
    final ProviderContainer c = ProviderContainer();
    addTearDown(c.dispose);
    final VibeHubNotifier hub = c.read(vibeHubProvider.notifier);
    await hub.refresh();
    expect(await hub.resumeActive(), 3);
    await hub.stationsSettled;
    final StationPlan p = plays.last;
    expect(p.currentTrackPath, nueva(2));
    expect(p.positionMs, 5000);
    expect(p.resumed, isTrue);
    expect(p.queue, <String>[nueva(3), descubre]);
  });
}
