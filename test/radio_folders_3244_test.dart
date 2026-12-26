// 3.2.44 (Gabriel t339u/t342u/t345u): Radio por generos que suena siempre
// (Punk con subcarpetas, reanudar la pista guardada, relleno sin parar) y
// Por carpetas (se detiene con aviso y persiste). Todo en %TEMP%: nunca la
// biblioteca real.
import 'dart:io';
import 'dart:math';

import 'package:gatomix/core/genre_stations.dart';
import 'package:gatomix/core/mode_session.dart' show readModeDoc;
import 'package:gatomix/core/radio_listen.dart';
import 'package:gatomix/providers/dj_ui_provider.dart' show debugDjUiPath;
import 'package:gatomix/providers/session_provider.dart';
import 'package:gatomix/providers/vibe_hub_provider.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';

final String _s = Platform.pathSeparator;

void _mp3(String path) {
  File(path)
    ..createSync(recursive: true)
    ..writeAsBytesSync(List<int>.filled(64, 7));
}

void main() {
  late Directory tmp;
  late String root;
  late String descubre;
  final List<StationPlan> plays = <StationPlan>[];
  final List<StationPlan> folderPlays = <StationPlan>[];
  final List<List<String>> appended = <List<String>>[];
  StationLive live = const StationLive(null, 0, <String>[]);

  setUp(() async {
    tmp = Directory.systemTemp.createTempSync('gmx3244_');
    root = '${tmp.path}${_s}Music${_s}ReGenial';
    descubre = '${tmp.path}${_s}Music${_s}DESCUBRE';
    // 80s Ingles: 24 punk en "New Wave y Punk" + 6 pop; 80s Espanol: 3.
    // 3.2.58: las 3 de "80s Espanol/Baladas y Pop" van a Baladas, no a
    // Ochenteras (Ochenteras = 24 + 6 = 30; Pop = 6).
    for (int i = 0; i < 24; i++) {
      _mp3('$root${_s}80s Ingles${_s}New Wave y Punk${_s}Punk $i.mp3');
    }
    for (int i = 0; i < 6; i++) {
      _mp3('$root${_s}80s Ingles${_s}Pop 80s${_s}Pop $i.mp3');
    }
    for (int i = 0; i < 3; i++) {
      _mp3('$root${_s}80s Espanol${_s}Baladas y Pop${_s}Esp $i.mp3');
    }
    for (int i = 0; i < 5; i++) {
      _mp3('$root${_s}Salsa${_s}Salsa $i.mp3');
    }
    _mp3('$descubre${_s}Daft Punk - Something About Us.mp3');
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
    appended.clear();
    live = const StationLive(null, 0, <String>[]);
    debugStationPlay = (StationPlan p) async => plays.add(p);
    debugFolderPlay = (StationPlan p) async => folderPlays.add(p);
    debugStationAppend = (List<String> p) async => appended.add(p);
    debugStationLive = () => live;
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
    debugStationAppend = null;
    debugStationLive = null;
    debugStationFeed = null;
    try {
      tmp.deleteSync(recursive: true);
    } catch (_) {}
  });

  test(
    'Punk = 24: la subcarpeta "New Wave y Punk" se clasifica sola',
    () async {
      final List<VibeGenre> genres = await scanVibeGenres(root);
      final Map<String, Map<String, int>> split = await scanStationSplit(
        root,
        genres,
      );
      expect(split['80s Ingles']?['80s Ingles${_s}New Wave y Punk'], 24);
      final List<MapEntry<String, int>> lib = stationLibraryEntries(
        <MapEntry<String, int>>[
          for (final VibeGenre g in genres)
            MapEntry<String, int>(g.name, g.count),
        ],
        split,
      );
      final GenreStation och = groupStations(
        lib,
      ).firstWhere((GenreStation s) => s.key == 'ochenteras');
      expect(och.subCounts['Punk'], 24);
      expect(och.count, 30);
      final ProviderContainer c = ProviderContainer();
      addTearDown(c.dispose);
      final VibeHubNotifier hub = c.read(vibeHubProvider.notifier);
      await hub.refresh();
      final List<String> punk = await hub.stationTracksFor(
        'ochenteras',
        <String>['Punk'],
      );
      expect(punk.length, 24);
      expect(punk.every((String p) => p.contains('New Wave y Punk')), isTrue);
      // Pop ya no arrastra las de Punk (el padre se separa).
      final List<String> pop = await hub.stationTracksFor(
        'ochenteras',
        <String>['Pop'],
      );
      expect(pop.length, 6);
      expect(pop.any((String p) => p.contains('Baladas y Pop')), isFalse);
      expect(pop.any((String p) => p.contains('New Wave y Punk')), isFalse);
    },
  );

  test(
    'reanudar: la pista guardada (de DESCUBRE), su segundo y la cola',
    () async {
      final String cur = '$descubre${_s}Daft Punk - Something About Us.mp3';
      // 3.2.58: la cola guardada solo sigue con pistas de la estacion (antes
      // aqui iba una de Salsa); la que ya no existe sale igual.
      final String q1 = '$root${_s}80s Ingles${_s}New Wave y Punk${_s}Punk 0.mp3';
      final String gone = '$root${_s}80s Ingles${_s}Pop 80s${_s}no-existe.mp3';
      final String q2 = '$root${_s}80s Ingles${_s}Pop 80s${_s}Pop 1.mp3';
      await GenreSessionDoc(
        active: 'ochenteras',
        stations: <String, GenreSession>{
          'ochenteras': GenreSession(
            subGenresChecked: const <String>['Punk'],
            currentTrackPath: cur,
            positionMs: 63155,
            remainingQueuePaths: <String>[q1, gone, q2],
          ),
        },
      ).write(debugStationSessionsPath!);
      final ProviderContainer c = ProviderContainer();
      addTearDown(c.dispose);
      final VibeHubNotifier hub = c.read(vibeHubProvider.notifier);
      await hub.refresh();
      final int n = await hub.resumeActive();
      expect(n, 3);
      expect(plays.single.currentTrackPath, cur);
      expect(plays.single.positionMs, 63155);
      expect(plays.single.queue, <String>[q1, q2]);
      expect(c.read(vibeHubProvider).activeStation, 'ochenteras');
      expect(c.read(vibeHubProvider).discoveryOn, isFalse);
      // Con 2 en cola el relleno arranca solo: se espera para no contaminar
      // la prueba siguiente.
      await Future<void>.delayed(const Duration(milliseconds: 300));
      expect(appended, isNotEmpty);
      await hub.stationsSettled;
    },
  );

  test('Radio nunca para: con 2 o menos en cola entran 10 (Punk) y luego '
      'la estacion completa', () async {
    final ProviderContainer c = ProviderContainer();
    addTearDown(c.dispose);
    final VibeHubNotifier hub = c.read(vibeHubProvider.notifier);
    await hub.refresh();
    // Cola larga al arrancar: el relleno automatico no entra todavia.
    live = const StationLive('x', 0, <String>['a', 'b', 'c', 'd']);
    expect(await hub.playStation('ochenteras', <String>['Punk']), 24);
    await Future<void>.delayed(const Duration(milliseconds: 50));
    expect(appended, isEmpty);
    final StationPlan p = plays.single;
    // Cola larga: no rellena.
    live = StationLive(p.currentTrackPath, 0, p.queue);
    expect(await hub.refillStationIfLow(), 0);
    // Quedan 2: entran 10 sin repetir la que suena ni la cola.
    live = StationLive(p.queue[20], 0, p.queue.sublist(21));
    expect(await hub.refillStationIfLow(), kStationRefillBatch);
    final Set<String> skip = <String>{p.queue[20], ...p.queue.sublist(21)};
    expect(appended.single.any(skip.contains), isFalse);
    expect(appended.single.every((String x) => File(x).existsSync()), isTrue);
    // Todo Punk sonado: cae a la estacion completa (no se queda en cero).
    final List<String> pool = await hub.stationTracksFor('ochenteras', <String>[
      'Punk',
    ]);
    expect(
      stationRefillPick(
        <List<String>>[pool],
        played: pool,
        count: 5,
        allowReplay: false,
      ),
      isEmpty,
    );
    final List<String> whole = await hub.stationTracksFor(
      'ochenteras',
      stationAllSubs('ochenteras'),
    );
    final List<String> next = stationRefillPick(
      <List<String>>[pool, whole],
      played: pool,
      count: 5,
    );
    expect(next.length, 5);
    expect(next.any((String x) => x.contains('New Wave y Punk')), isFalse);
    await hub.stationsSettled;
  });

  test(
    'filtro parcial sin canciones: no vuelve a la estacion completa '
    '(d3c6fe4, visto dinamico)',
    () async {
      final ProviderContainer c = ProviderContainer();
      addTearDown(c.dispose);
      final VibeHubNotifier hub = c.read(vibeHubProvider.notifier);
      await hub.refresh();
      final int n = await hub.playStation('ochenteras', <String>['Disco']);
      // d3c6fe4: un filtro parcial sin canciones locales NUNCA vuelve a
      // meter sub-generos desmarcados: 0 y sin aviso de estacion completa.
      expect(n, 0);
      expect(
        c.read(vibeHubProvider).message ?? '',
        isNot(contains('estación completa')),
      );
      // Sin canciones locales de lo marcado, la Radio usa Internet
      // filtrado (descubrimiento) para ese genero.
      expect(c.read(vibeHubProvider).discoveryOn, isTrue);
      await hub.stationsSettled;
    },
  );

  test(
    'Por carpetas: shuffle con subcarpetas, sin relleno y aviso al acabar',
    () async {
      final ProviderContainer c = ProviderContainer();
      addTearDown(c.dispose);
      final VibeHubNotifier hub = c.read(vibeHubProvider.notifier);
      await hub.refresh();
      final String dir = '$root${_s}80s Ingles';
      expect(await hub.playFolderShuffle(dir), 30);
      final StationPlan f = folderPlays.single;
      expect(1 + f.queue.length, 30);
      expect(c.read(vibeHubProvider).listenTab, kListenTabFolders);
      expect(hub.folderListening, isTrue);
      // Por carpetas no activa el relleno de la Radio.
      live = StationLive(f.queue.last, 0, const <String>[]);
      expect(await hub.refillStationIfLow(), 0);
      expect(appended, isEmpty);
      // Pausa a mitad: sin aviso.
      hub.noteFolderPlayback(
        playing: false,
        current: f.queue.last,
        positionMs: 30000,
        durationMs: 180000,
        queue: const <String>[],
        force: true,
      );
      expect(c.read(vibeHubProvider).folderMessage, isNull);
      // Termino la ultima: se detiene y avisa.
      hub.noteFolderPlayback(
        playing: false,
        current: f.queue.last,
        positionMs: 179500,
        durationMs: 180000,
        queue: const <String>[],
      );
      expect(c.read(vibeHubProvider).folderMessage, kFolderQueueEndMessage);
      expect(appended, isEmpty);
      await hub.folderSettled;
    },
  );

  test(
    'Por carpetas persiste: misma carpeta, pista, segundo, cola y pestana',
    () async {
      final String dir = '$root${_s}Salsa';
      final ProviderContainer c = ProviderContainer();
      final VibeHubNotifier hub = c.read(vibeHubProvider.notifier);
      await hub.refresh();
      await hub.setFolderBrowse(dir);
      expect(await hub.playFolderShuffle(dir), 5);
      final StationPlan f = folderPlays.single;
      hub.noteFolderPlayback(
        playing: true,
        current: f.queue.first,
        positionMs: 42000,
        durationMs: 200000,
        queue: f.queue.sublist(1),
        force: true,
      );
      await hub.folderSettled;
      await hub.stationsSettled;
      c.dispose();
      final Object? v = readModeDoc(debugVibeHubStatePath!)['vibeHub'];
      expect((v as Map)['tab'], kListenTabFolders);
      // "Reabrir la app": otro contenedor lee lo guardado.
      final ProviderContainer c2 = ProviderContainer();
      addTearDown(c2.dispose);
      final VibeHubNotifier hub2 = c2.read(vibeHubProvider.notifier);
      expect(c2.read(vibeHubProvider).listenTab, kListenTabFolders);
      expect(c2.read(vibeHubProvider).folderBrowse, dir);
      final StationResumeInfo? info = hub2.folderResumeInfo();
      expect(info, isNotNull);
      expect(info!.trackPath, f.queue.first);
      expect(info.positionMs, 42000);
      folderPlays.clear();
      expect(await hub2.resumeFolderListen(), 4);
      expect(folderPlays.single.currentTrackPath, f.queue.first);
      expect(folderPlays.single.positionMs, 42000);
      expect(folderPlays.single.queue, f.queue.sublist(1));
      await hub2.folderSettled;
    },
  );

  test(
    'Radio ignora el Modo Fiesta guardado si el modo de Dj no es Fiesta',
    () async {
      File(
        debugVibeHubStatePath!,
      ).writeAsStringSync('{"vibeHub":{"fiesta":true,"checked":[]}}');
      File(debugDjUiPath!).writeAsStringSync('{"schema":1,"mode":"radio"}');
      final ProviderContainer c = ProviderContainer();
      addTearDown(c.dispose);
      expect(c.read(vibeHubProvider).fiestaMode, isFalse);
      File(debugDjUiPath!).writeAsStringSync('{"schema":1,"mode":"fiesta"}');
      final ProviderContainer c2 = ProviderContainer();
      addTearDown(c2.dispose);
      expect(c2.read(vibeHubProvider).fiestaMode, isTrue);
    },
  );

  test(
    'fuente: sin pastilla Modo Fiesta y relleno sin tocar livedj_provider',
    () {
      final String view = File('lib/ui/vibe_hub_view.dart').readAsStringSync();
      expect(view, isNot(contains('FiestaModeButton(compact: false)')));
      expect(view, contains('ListenTabs('));
      expect(view, contains('FolderListenPanel('));
      final String hub = File(
        'lib/providers/vibe_hub_provider.dart',
      ).readAsStringSync();
      expect(hub, contains('dj.addAllTracks('));
      expect(hub, contains('Future<int> refillStationIfLow()'));
    },
  );
}
