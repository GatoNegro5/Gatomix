// 3.2.58 (Gabriel pt687u): "si cambio de genero me pone la carpeta por
// revisar en todas". Una nueva de DESCUBRE solo entra a la cola de la estacion
// de SU genero: la que el curador buscaba (stationId) y que el clasificador
// por nombre no contradiga. Nunca en las demas. Todo en %TEMP%.
import 'dart:io';
import 'dart:math';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:gatomix/core/genre_stations.dart';
import 'package:gatomix/providers/curator_provider.dart';
import 'package:gatomix/providers/dj_ui_provider.dart' show debugDjUiPath;
import 'package:gatomix/providers/session_provider.dart';
import 'package:gatomix/providers/vibe_hub_provider.dart';
import 'package:gatomix/services/smart_discovery_service.dart';

final String _s = Platform.pathSeparator;

void _mp3(String path) {
  File(path)
    ..createSync(recursive: true)
    ..writeAsBytesSync(List<int>.filled(64, 7));
}

CuratorEntry _e(String id, String file, String station, String sub) =>
    CuratorEntry(
      id: id,
      title: id,
      genre: '$station/$sub',
      file: file,
      status: CuratorStatus.pending,
      addedAt: '2026-12-09',
      stationId: station,
      subGenreId: sub,
    );

void main() {
  group('stationNewArrivals: solo las del genero que suena', () {
    test('otra estacion o un nombre que es de otro genero no entran', () {
      final List<CuratorEntry> pending = <CuratorEntry>[
        // Buscada para Ochenteras pero el nombre es salsa (Tropical).
        _e('a', 'D${_s}Marc Anthony - Vivir Mi Vida.mp3', 'ochenteras', 'Punk'),
        // Buscada para Ochenteras y el nombre no dice otra cosa.
        _e('b', 'D${_s}Tema Raro Sin Pista.mp3', 'ochenteras', 'Punk'),
        // Otra estacion.
        _e('c', 'D${_s}Ozuna - Malas Ideas.mp3', 'momento', 'Reggaetón'),
      ];
      expect(
        stationNewArrivals(
          pending,
          'ochenteras',
          exists: (String p) => true,
        ).map((String p) => p.split(_s).last),
        <String>['Tema Raro Sin Pista.mp3'],
      );
      expect(
        stationNewArrivals(
          pending,
          'momento',
          exists: (String p) => true,
        ).map((String p) => p.split(_s).last),
        <String>['Ozuna - Malas Ideas.mp3'],
      );
      // Una estacion sin pendientes propios no recibe ninguna.
      expect(
        stationNewArrivals(pending, 'rock', exists: (String p) => true),
        isEmpty,
      );
    });
  });

  group('resumeActive: DESCUBRE ajeno a la estacion no vuelve a la cola', () {
    late Directory tmp;
    late String root;
    late String inbox;
    final List<StationPlan> plays = <StationPlan>[];

    String nueva(int i) =>
        '$root${_s}Actualidad Espanol${_s}Pop Latino${_s}Nueva $i.mp3';

    setUp(() async {
      tmp = Directory.systemTemp.createTempSync('gmx_descubre_genero_');
      root = '${tmp.path}${_s}Music${_s}ReGenial';
      inbox = '${tmp.path}${_s}Music${_s}DESCUBRE';
      for (int i = 0; i < 4; i++) {
        _mp3(nueva(i));
        _mp3('$root${_s}80s Ingles${_s}Pop 80s${_s}Ochentera $i.mp3');
      }
      debugVibeRootOverride = root;
      debugTrackGenreIndexPath = '${tmp.path}${_s}idx.json';
      debugVibeHubStatePath = '${tmp.path}${_s}automix_state.json';
      debugStationSessionsPath = '${tmp.path}${_s}sessions.json';
      debugFolderListenPath = '${tmp.path}${_s}folder_listen.json';
      debugDjUiPath = '${tmp.path}${_s}_dj_ui.json';
      // Modo Radio guardado: solo ahi las nuevas de DESCUBRE entran a la cola.
      File(debugDjUiPath!).writeAsStringSync('{"schema":1,"mode":"radio"}');
      debugCuratorInboxDir = inbox;
      debugDisableCuratorWorker = true;
      debugCuratorService = SmartDiscoveryService(
        search: (String q) async => const <DiscoveryCandidate>[],
        download: (DiscoveryCandidate c, String mp3) async {},
        inboxDir: inbox,
      );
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
      debugCuratorInboxDir = null;
      debugCuratorService = null;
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

    test('la de otra estacion sale; la de la suya y la sin dueno quedan', () async {
      final String dRock = '$inbox${_s}Rock Tema.mp3';
      final String dMomento = '$inbox${_s}Momento Tema.mp3';
      final String dLibre = '$inbox${_s}Sin Dueno.mp3';
      for (final String p in <String>[dRock, dMomento, dLibre]) {
        _mp3(p);
      }
      CuratorInboxStore(inbox).save(
        CuratorInboxData(
          entries: <CuratorEntry>[
            _e('r', dRock, 'rock', 'Heavy Metal'),
            _e('m', dMomento, 'momento', 'Reggaetón'),
          ],
          lastRun: const <String, String>{},
        ),
      );
      await GenreSessionDoc(
        active: 'momento',
        stations: <String, GenreSession>{
          'momento': GenreSession(
            subGenresChecked: stationAllSubs('momento'),
            currentTrackPath: nueva(2),
            positionMs: 5000,
            remainingQueuePaths: <String>[nueva(3), dRock, dMomento, dLibre],
          ),
        },
      ).write('${tmp.path}${_s}sessions.json');
      final ProviderContainer c = ProviderContainer();
      addTearDown(c.dispose);
      final VibeHubNotifier hub = c.read(vibeHubProvider.notifier);
      await hub.refresh();
      expect(c.read(curatorProvider).pending.length, 2);
      expect(await hub.resumeActive(), greaterThan(0));
      await hub.stationsSettled;
      expect(plays.last.queue, <String>[nueva(3), dMomento, dLibre]);
    });
  });
}
