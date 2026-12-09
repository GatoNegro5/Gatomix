// 3.2.58: Por carpetas pedida en pausa a mitad de una mezcla. Live DJ
// rechaza `loadStation` y el Hub igual pasaba la carpeta a activa, guardaba
// su sesion y decia "N canciones en Shuffle" con la estacion sonando.
// Todo en %TEMP%: sin Live DJ real ni biblioteca real.
import 'dart:io';
import 'dart:math';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:gatomix/core/genre_stations.dart';
import 'package:gatomix/core/persistent_lists.dart' show persistentGenreKey;
import 'package:gatomix/core/radio_listen.dart';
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
  final List<StationPlan> folderPlays = <StationPlan>[];
  bool folderOk = true;

  setUp(() async {
    tmp = Directory.systemTemp.createTempSync('gmx_carpeta_');
    root = '${tmp.path}${_s}Music${_s}ReGenial';
    for (int i = 0; i < 4; i++) {
      _mp3('$root${_s}80s Ingles${_s}Pop 80s${_s}Ochentera $i.mp3');
      _mp3('$root${_s}Salsa${_s}Salsa $i.mp3');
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
    folderPlays.clear();
    folderOk = true;
    debugStationPlay = (StationPlan p) async => plays.add(p);
    debugFolderPlay = (StationPlan p) async => folderPlays.add(p);
    debugFolderLoadOk = (StationPlan p) => folderOk;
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
    debugFolderPlay = null;
    debugFolderLoadOk = null;
    debugStationLive = null;
    debugStationAppend = null;
    debugStationFeed = null;
    try {
      tmp.deleteSync(recursive: true);
    } catch (_) {}
  });

  test(
    'carpeta rechazada: sigue la estacion, sin sesion de carpeta y aviso',
    () async {
      final ProviderContainer c = ProviderContainer();
      addTearDown(c.dispose);
      final VibeHubNotifier hub = c.read(vibeHubProvider.notifier);
      await hub.refresh();
      expect(await hub.playStation('ochenteras', <String>['Pop']), 4);
      await hub.stationsSettled;

      folderOk = false;
      final int n = await hub.playFolderShuffle('$root${_s}Salsa');
      expect(n, 0);
      expect(folderPlays, hasLength(1));
      final VibeHubState s = c.read(vibeHubProvider);
      expect(s.message, contains('mezcla en curso'));
      expect(s.message, isNot(contains('canciones')));
      expect(s.listenTab, kListenTabGenres);
      expect(hub.activePersistentListKey, persistentGenreKey('ochenteras'));
      expect(hub.folderResumeInfo(), isNull);
    expect(s.activeStation, 'ochenteras');
    expect(hub.savedActiveStation(), 'ochenteras');

      // Con la carpeta aceptada todo sigue como siempre.
      folderOk = true;
      expect(await hub.playFolderShuffle('$root${_s}Salsa'), 4);
      expect(c.read(vibeHubProvider).listenTab, kListenTabFolders);
      expect(hub.folderResumeInfo(), isNotNull);
    },
  );
}
