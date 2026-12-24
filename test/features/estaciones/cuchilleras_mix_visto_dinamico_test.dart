// 2026-12-24 (Gabriel 16:06/16:10): Cuchilleras, Fiesta MIX + carpeta Mix
// exclusiva, ocultar "Todas" conservando respaldo interno, visto dinamico
// (cola local + Internet + orden energia->BPM) y estacion vacia.
import 'dart:io';
import 'dart:math';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:gatomix/core/genre_stations.dart';
import 'package:gatomix/providers/curator_provider.dart';
import 'package:gatomix/providers/dj_ui_provider.dart' show debugDjUiPath;
import 'package:gatomix/providers/session_provider.dart';
import 'package:gatomix/providers/vibe_hub_provider.dart';
import 'package:gatomix/services/smart_discovery_service.dart';
import 'package:gatomix/ui/vibe_hub_view.dart';

final String _s = Platform.pathSeparator;

void _mp3(String path) {
  File(path)
    ..createSync(recursive: true)
    ..writeAsBytesSync(List<int>.filled(64, 7));
}

CuratorEntry _ce(String id, String file, String station, String sub) =>
    CuratorEntry(
      id: id,
      title: id,
      genre: '$station/$sub',
      file: file,
      status: CuratorStatus.pending,
      addedAt: '2026-12-24',
      stationId: station,
      subGenreId: sub,
    );

void main() {
  group('Catalogo: Cuchilleras, Tropical sin Vallenatos y Fiesta MIX + Mix', () {
    test('Tropical no tiene Vallenatos; Cuchilleras tiene los 4 subgeneros y reglas', () {
      expect(
        stationVisibleSubsOf('tropical'),
        <String>['Salsa', 'Cumbia', 'Merengue', 'Bachatas'],
      );
      expect(
        stationVisibleSubsOf('cuchilleras'),
        <String>['Vallenatos', 'Boleros', 'Valses', 'Rancheras'],
      );
      expect(
        stationVisibleSubsOf('fiesta'),
        <String>[
          'Crossover & Hora Loca',
          'Electro Fiesta & Guaracha',
          'Hits Bailables',
          'Mix',
        ],
      );
      expect(stationSubOf('Vallenatos')?.key, 'cuchilleras');
      expect(stationSubOf('Vallenatos')?.value, 'Vallenatos');
      expect(stationSubOf('Boleros de Oro')?.key, 'cuchilleras');
      expect(stationSubOf('Boleros de Oro')?.value, 'Boleros');
      expect(stationSubOf('Valses Peruanos')?.key, 'cuchilleras');
      expect(stationSubOf('Valses Peruanos')?.value, 'Valses');
      expect(stationSubOf('Rancheras Clasicas')?.key, 'cuchilleras');
      expect(stationSubOf('Rancheras Clasicas')?.value, 'Rancheras');
    });

    test('carpeta Mix y sus subcarpetas son exclusivas de Fiesta MIX', () async {
      final Directory tmp = Directory.systemTemp.createTempSync('gmx_mix_excl_');
      addTearDown(() {
        try {
          tmp.deleteSync(recursive: true);
        } catch (_) {}
      });
      final String root = '${tmp.path}${_s}ReGenial';
      final String m1 = '$root${_s}Mix${_s}Marc Anthony - Mix Salsa.mp3';
      final String m2 = '$root${_s}Mix${_s}Salsa${_s}Grupo Niche - Mega Mix.mp3';
      final String m3 = '$root${_s}Mix${_s}Rock${_s}Metallica - Mix 90s.mp3';
      final String s1 = '$root${_s}Salsa${_s}Marc Anthony - Vivir Mi Vida.mp3';
      for (final String p in <String>[m1, m2, m3, s1]) {
        _mp3(p);
      }
      expect(stationSubOf('Mix')?.key, 'fiesta'); expect(stationSubOf('Mix')?.value, 'Mix');
      expect(stationSubOf('Mix${_s}Salsa')?.key, 'fiesta'); expect(stationSubOf('Mix${_s}Salsa')?.value, 'Mix');
      expect(stationSubOf('Mix${_s}Rock')?.key, 'fiesta'); expect(stationSubOf('Mix${_s}Rock')?.value, 'Mix');
      // Clasificador directo y por indice: siempre nivel 0 fiesta/Mix.
      final TrackGenreIndex idx = TrackGenreIndex.read('${tmp.path}${_s}idx.json');
      idx.put(m1, 1, const TrackGenre('tropical', 'Salsa', 0), manual: true);
      final TrackGenreBuckets b = await classifyTracks(
        <String>[m1, m2, m3],
        root: root,
        index: idx,
        discogsLookup: (String a, {String? title}) =>
            (label: 'tropical/Salsa', minYear: 2010),
      );
      expect(b.byStation['fiesta']?['Mix'], unorderedEquals(<String>[m1, m2, m3]));
      expect(b.byStation['tropical'], isNull);
      expect(b.byStation['rock'], isNull);
    });

    test('sesion guardada de Tropical limpia Vallenatos al leer', () async {
      final Directory tmp = Directory.systemTemp.createTempSync('gmx_trop_mig_');
      addTearDown(() {
        try {
          tmp.deleteSync(recursive: true);
        } catch (_) {}
      });
      final String p = '${tmp.path}${_s}sessions.json';
      File(p).writeAsStringSync(
        '{"schema":2,"active":"tropical","stations":{"tropical":'
        '{"subGenresChecked":["Salsa","Cumbia","Vallenatos","Todas"],'
        '"remainingQueuePaths":[],"playedPaths":[],"shuffleEnabled":true}}}',
      );
      final GenreSessionDoc doc = GenreSessionDoc.read(p);
      expect(
        doc.stations['tropical']!.subGenresChecked,
        isNot(contains('Vallenatos')),
      );
      expect(doc.stations['tropical']!.subGenresChecked, contains('Salsa'));
    });
  });

  group('VibeHub: Todas oculta con respaldo, visto dinamico y estacion vacia', () {
    late Directory tmp;
    late String root;
    late String inbox;
    final List<StationPlan> plays = <StationPlan>[];
    final List<String> feeds = <String>[];
    StationLive liveNow = const StationLive(null, 0, <String>[]);

    Future<void> buildLib(Map<String, int> folders) async {
      for (final MapEntry<String, int> e in folders.entries) {
        for (int i = 0; i < e.value; i++) {
          _mp3('$root$_s${e.key}$_s${e.key.replaceAll(_s, ' ')} $i.mp3');
        }
      }
      final List<VibeGenre> genres = await scanVibeGenres(root);
      debugVibeHubScan = (String r) async => genres;
      debugStationSplit = await scanStationSplit(root, genres);
    }

    setUp(() {
      tmp = Directory.systemTemp.createTempSync('gmx_gd15_hub_');
      root = '${tmp.path}${_s}Music${_s}ReGenial';
      inbox = '${tmp.path}${_s}Music${_s}DESCUBRE';
      Directory(root).createSync(recursive: true);
      Directory(inbox).createSync(recursive: true);
      debugVibeRootOverride = root;
      debugTrackGenreIndexPath = '${tmp.path}${_s}idx.json';
      debugVibeHubStatePath = '${tmp.path}${_s}automix_state.json';
      debugStationSessionsPath = '${tmp.path}${_s}sessions.json';
      debugFolderListenPath = '${tmp.path}${_s}folder_listen.json';
      debugDjUiPath = '${tmp.path}${_s}_dj_ui.json';
      File(debugDjUiPath!).writeAsStringSync('{"schema":1,"mode":"radio"}');
      debugCuratorInboxDir = inbox;
      debugDisableCuratorWorker = true;
      debugCuratorService = SmartDiscoveryService(
        search: (String q) async => const <DiscoveryCandidate>[],
        download: (DiscoveryCandidate c, String mp3) async {},
        inboxDir: inbox,
      );
      debugStationRng = Random(7);
      plays.clear();
      feeds.clear();
      liveNow = const StationLive(null, 0, <String>[]);
      debugStationPlay = (StationPlan p) async {
        plays.add(p);
        liveNow = StationLive(p.currentTrackPath, 0, p.queue);
      };
      debugStationLive = () => liveNow;
      debugStationAppend = (List<String> p) async {};
      debugStationFeed = (String k, StationFeed f, int n) async {
        feeds.add('$k|${f.sub}|$n');
        return const <String>[];
      };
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

    test('Todas oculta pero incluida por dentro: Fiesta (Fiesta+Guaracha+Mix) y Nacional', () async {
      await buildLib(<String, int>{
        'Fiesta': 4,
        'Guaracha': 2,
        'Mix': 3,
        'Nacional': 5,
        'Salsa': 3,
      });
      final ProviderContainer c = ProviderContainer();
      addTearDown(c.dispose);
      final VibeHubNotifier hub = c.read(vibeHubProvider.notifier);
      await hub.refresh();
      await hub.looseClassifySettled;
      final List<String> fiestaPool = await hub.stationTracksFor(
        'fiesta',
        stationVisibleSubsOf('fiesta'),
      );
      expect(fiestaPool.length, 9);
      final List<String> nacPool = await hub.stationTracksFor(
        'nacional',
        stationVisibleSubsOf('nacional'),
      );
      expect(nacPool.length, 5);
      // Mix no aparece en Tropical.
      final List<String> tropPool = await hub.stationTracksFor(
        'tropical',
        stationVisibleSubsOf('tropical'),
      );
      expect(tropPool.length, 3);
      expect(tropPool.any((String p) => p.contains('${_s}Mix$_s')), isFalse);
    });

    test('visto dinamico: quitar Bachatas saca pendientes y bloquea Internet; volver a marcar reinyecta', () async {
      await buildLib(<String, int>{
        'Salsa': 3,
        'Bachatas': 3,
      });
      final ProviderContainer c = ProviderContainer();
      addTearDown(c.dispose);
      final VibeHubNotifier hub = c.read(vibeHubProvider.notifier);
      await hub.refresh();
      await hub.looseClassifySettled;
      final int n = await hub.playStation(
        'tropical',
        <String>['Salsa', 'Bachatas'],
      );
      expect(n, 6);
      await hub.stationsSettled;
      // Quitar Bachatas: salen de la cola pendiente sin tocar la que suena.
      await hub.applyLiveSubFilter('tropical', <String>['Salsa']);
      final List<String> remOff =
          hub.stationSession('tropical')!.remainingQueuePaths;
      expect(remOff.any((String p) => p.contains('Bachatas')), isFalse);
      // Internet: stationNewArrivals y stationFeedFor bloquean Bachatas.
      final List<CuratorEntry> pending = <CuratorEntry>[
        _ce('b', '$inbox${_s}Nueva Bachata.mp3', 'tropical', 'Bachatas'),
        _ce('b2', '$inbox${_s}Romeo Santos - Tema Nuevo.mp3', 'tropical', 'Salsa'),
        _ce('s', '$inbox${_s}Nueva Salsa.mp3', 'tropical', 'Salsa'),
      ];
      final List<String> arr = stationNewArrivals(
        pending,
        'tropical',
        allowedSubs: <String>['Salsa'],
        exists: (String p) => true,
      );
      expect(arr.length, 1);
      expect(arr.single, endsWith('Nueva Salsa.mp3'));
      final StationFeed? f = stationFeedFor(
        'tropical',
        <String>['Salsa'],
        const <String, int>{'Salsa': 3, 'Bachatas': 0},
      );
      expect(f?.sub, 'Salsa');
      // Volver a marcar Bachatas: reinyecta las no reproducidas.
      liveNow = StationLive(liveNow.current, 0, remOff);
      await hub.applyLiveSubFilter('tropical', <String>['Salsa', 'Bachatas']);
      final List<String> remOn =
          hub.stationSession('tropical')!.remainingQueuePaths;
      expect(remOn.any((String p) => p.contains('Bachatas')), isTrue);
    });

    test('Cuchilleras sin Vallenatos y 0 locales en marcados: NO reintroduce Vallenatos', () async {
      await buildLib(<String, int>{
        'Vallenatos': 4,
        'Salsa': 3,
      });
      final ProviderContainer c = ProviderContainer();
      addTearDown(c.dispose);
      final VibeHubNotifier hub = c.read(vibeHubProvider.notifier);
      await hub.refresh();
      await hub.looseClassifySettled;
      await hub.setRadioInternet(false);
      final int n = await hub.playStation(
        'cuchilleras',
        <String>['Boleros', 'Valses', 'Rancheras'],
      );
      await hub.stationsSettled;
      expect(n, 0);
      expect(plays, isEmpty);
      expect(c.read(vibeHubProvider).message, contains('no hay canciones'));
    });

    test('estacion vacia (biblioteca sin vallenatos, boleros, valses ni rancheras)', () async {
      await buildLib(<String, int>{
        'Salsa': 4,
        'Cumbias': 3,
      });
      final ProviderContainer c = ProviderContainer();
      addTearDown(c.dispose);
      final VibeHubNotifier hub = c.read(vibeHubProvider.notifier);
      await hub.refresh();
      await hub.looseClassifySettled;
      final GenreStation cuch = c
          .read(vibeHubProvider)
          .stations
          .firstWhere((GenreStation s) => s.key == 'cuchilleras');
      expect(cuch.count, 0);
      expect(stationVisibleSubs(cuch.subGenres).length, 4);
      // Al darle play con toda la estacion marcada, no hay crash y sigue el
      // comportamiento actual (respaldo a biblioteca local).
      final int n = await hub.playStation(
        'cuchilleras',
        stationVisibleSubsOf('cuchilleras'),
      );
      await hub.stationsSettled;
      expect(n, 7);
      expect(c.read(vibeHubProvider).message, contains('sin canciones locales'));
    });

    testWidgets('panel oculta Todas en las estaciones', (WidgetTester tester) async {
      // Directory.list asincrono no avanza en el reloj falso de testWidgets:
      // la biblioteca se arma con E/S real (runAsync), como en 3164.
      await tester.runAsync(
        () => buildLib(<String, int>{'Salsa': 3, 'Fiesta': 2}),
      );
      tester.view.physicalSize = const Size(420, 900);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      await tester.pumpWidget(
        const ProviderScope(
          child: MaterialApp(home: Scaffold(body: VibeHubView())),
        ),
      );
      // Sin pumpAndSettle: el Hub tiene indicadores que no se asientan.
      // Mismo patron que 3164: E/S real fuera del reloj falso + pump.
      for (int i = 0; i < 20; i++) {
        await tester.runAsync(
          () => Future<void>.delayed(const Duration(milliseconds: 10)),
        );
        await tester.pump();
        if (find.text('Tropical').evaluate().isNotEmpty) break;
      }
      await tester.tap(find.byKey(const Key('vibe-hub-st-tropical')));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 300));
      expect(find.byKey(const Key('vibe-hub-cat-Salsa')), findsOneWidget);
      expect(find.byKey(const Key('vibe-hub-cat-Vallenatos')), findsNothing);
      expect(find.byKey(const Key('vibe-hub-cat-Todas')), findsNothing);
    });
  });
}
