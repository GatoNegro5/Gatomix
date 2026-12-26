// Gabriel 2026-12-24 20:46: "se rearma en el mismo genero pero de otra manera
// shuffle, Radio nunca para". En Automix (sin Fiesta y sin borrado manual),
// al acabarse la cola de una estacion, de la estacion parecida o de una
// carpeta madre, la cola se rearma sola con el MISMO genero (mismas carpetas
// y filtros) o la misma madre, barajado de otra manera: nunca para, nunca
// mete otros generos y no arma automixEnd (sin aviso de fin de cola).
// Todo en %TEMP%, sin red, sin audio, sin tocar ReGenial.
import 'dart:io';
import 'dart:math';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:gatomix/core/folder_cards.dart';
import 'package:gatomix/core/genre_stations.dart';
import 'package:gatomix/core/persistent_lists.dart';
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

class _FakeLive {
  String? current;
  List<String> queue = <String>[];
  final List<String> heard = <String>[];
  final List<List<String>> batches = <List<String>>[];
  final List<StationPlan> stationPlays = <StationPlan>[];
  final List<StationPlan> folderPlays = <StationPlan>[];
}

void main() {
  late Directory tmp;
  late String root;
  late String momento;
  late _FakeLive live;

  void wire() {
    debugStationPlay = (StationPlan p) async {
      live.stationPlays.add(p);
      live.current = p.currentTrackPath;
      live.queue = List<String>.from(p.queue);
      if (live.current != null) live.heard.add(live.current!);
    };
    debugFolderPlay = (StationPlan p) async {
      live.folderPlays.add(p);
      live.current = p.currentTrackPath;
      live.queue = List<String>.from(p.queue);
    };
    debugStationLive = () => StationLive(live.current, 0, live.queue);
    debugStationAppend = (List<String> p) async {
      live.batches.add(List<String>.from(p));
      live.queue.addAll(p);
    };
    debugStationFeed = (String k, StationFeed f, int n) async =>
        const <String>[];
  }

  Future<void> advanceAll(VibeHubNotifier hub) async {
    while (live.queue.isNotEmpty) {
      final String prev = live.current!;
      final String next = live.queue.removeAt(0);
      live.current = next;
      live.heard.add(next);
      await hub.noteTrackChange(prev, next, List<String>.from(live.queue));
      await hub.refillStationIfLow();
      await hub.stationsSettled;
    }
  }

  /// Avanza hasta [n] pistas; a diferencia de [advanceAll] no se cuelga si
  /// la cola se rearma sola.
  Future<void> advance(VibeHubNotifier hub, int n) async {
    for (int i = 0; i < n && live.queue.isNotEmpty; i++) {
      final String prev = live.current!;
      final String next = live.queue.removeAt(0);
      live.current = next;
      live.heard.add(next);
      await hub.noteTrackChange(prev, next, List<String>.from(live.queue));
      await hub.refillStationIfLow();
      await hub.stationsSettled;
    }
  }

  String key(String x) => x.replaceAll('\\', '/').toLowerCase();

  setUp(() async {
    tmp = Directory.systemTemp.createTempSync('gmx_2a_');
    root = '${tmp.path}${_s}Music${_s}ReGenial';
    momento = '$root${_s}Musica del Momento';
    for (int i = 0; i < 6; i++) {
      _mp3('$root${_s}Rock Ingles${_s}Metal Alternativo${_s}RockIng $i.mp3');
    }
    for (int i = 0; i < 10; i++) {
      _mp3('$root${_s}Rock Espanol${_s}Rock Clasico${_s}RockEsp $i.mp3');
      _mp3('$root${_s}80s Ingles${_s}Pop 80s${_s}Ochentera $i.mp3');
    }
    for (int i = 0; i < 5; i++) {
      _mp3('$momento${_s}Top${_s}Top $i.mp3');
    }
    for (int i = 0; i < 3; i++) {
      _mp3('$momento${_s}Virales${_s}Viral $i.mp3');
    }
    PersistentListsStore.debugForgetAll();
    debugFolderCardsRoot = '${tmp.path}${_s}Music';
    debugVibeRootOverride = root;
    debugTrackGenreIndexPath = '${tmp.path}${_s}idx.json';
    debugVibeHubStatePath = '${tmp.path}${_s}automix_state.json';
    debugStationSessionsPath = '${tmp.path}${_s}sessions.json';
    debugFolderListenPath = '${tmp.path}${_s}folder_listen.json';
    debugDjUiPath = '${tmp.path}${_s}_dj_ui.json';
    writeDjUi(debugDjUiPath, const DjUiState(mode: DjMode.automix));
    final List<VibeGenre> genres = await scanVibeGenres(root);
    debugVibeHubScan = (String r) async => genres;
    debugStationSplit = await scanStationSplit(root, genres);
    debugStationRng = Random(2026);
    live = _FakeLive();
    wire();
  });

  tearDown(() {
    debugFolderCardsRoot = null;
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
    debugStationLive = null;
    debugStationAppend = null;
    debugStationFeed = null;
    debugSimilarTo = null;
    PersistentListsStore.debugForgetAll();
    try {
      tmp.deleteSync(recursive: true);
    } catch (_) {}
  });

  test('a) estacion agotada en Automix: se rearma sola con el mismo genero '
      'barajado de otra manera, sin otros generos, sin parar y sin '
      'automixEnd', () async {
    final ProviderContainer c = ProviderContainer();
    addTearDown(c.dispose);
    final VibeHubNotifier hub = c.read(vibeHubProvider.notifier);
    await hub.refresh();
    await hub.playStation('rock', const <String>['Heavy Metal']);
    await hub.stationsSettled;
    expect(live.stationPlays, hasLength(1));
    final List<String> order1 = <String>[
      live.stationPlays.first.currentTrackPath!,
      ...live.stationPlays.first.queue,
    ];
    expect(order1, hasLength(6));

    await advance(hub, 5);
    expect(live.heard, hasLength(6), reason: 'sono la estacion entera');
    expect(live.batches, hasLength(1), reason: 'se rearma sola, no para');
    final List<String> again = live.batches.single;
    expect(again, isNotEmpty);
    expect(
      again.every((String p) => p.contains('${_s}Rock Ingles$_s')),
      isTrue,
      reason: 'mismo genero y filtro: ni Rock Espanol ni biblioteca (80s)',
    );
    // La ultima que sono sigue sonando: no entra en el tramo nuevo.
    expect(again, hasLength(5));
    expect(order1.map(key).toSet(), containsAll(again.map(key)));
    expect(again.map(key).toList(), isNot(order1.map(key).toList()),
        reason: 'otro shuffle');
    expect(key(again.first), isNot(key(live.heard.last)),
        reason: 'no empieza con la ultima que sono');
    expect(live.stationPlays, hasLength(1), reason: 'sigue sin reiniciar Play');
    expect(c.read(vibeHubProvider).automixEnd, isNull,
        reason: 'sin aviso de fin de cola');

    // Sigue sin parar en vueltas siguientes y siempre en el mismo genero.
    await advance(hub, 20);
    expect(live.heard.length, greaterThan(12));
    expect(live.batches.length, greaterThan(1));
    expect(
      <String>[...live.heard, ...live.queue]
          .every((String p) => p.contains('${_s}Rock Ingles$_s')),
      isTrue,
    );
    expect(c.read(vibeHubProvider).automixEnd, isNull);
  });

  test('b) estacion similar en Automix: se rearma con las mismas parecidas '
      'y no arma automixEnd', () async {
    final String seed =
        '$root${_s}Rock Ingles${_s}Metal Alternativo${_s}RockIng 0.mp3';
    final List<String> sim = <String>[
      for (int i = 1; i <= 3; i++)
        '$root${_s}Rock Ingles${_s}Metal Alternativo${_s}RockIng $i.mp3',
    ];
    debugSimilarTo = (String s, int n, List<String> ex) async => <String>[
      for (final String p in sim)
        if (!ex.contains(p)) p,
    ];
    final ProviderContainer c = ProviderContainer();
    addTearDown(c.dispose);
    final VibeHubNotifier hub = c.read(vibeHubProvider.notifier);
    await hub.refresh();
    await hub.playSimilarStation(seed);
    await hub.stationsSettled;

    await advance(hub, 12);
    expect(live.heard.length, greaterThan(4), reason: 'no para');
    expect(live.batches, isNotEmpty);
    final Set<String> propias = <String>{seed, ...sim}.map(key).toSet();
    expect(
      <String>[...live.heard, ...live.queue].map(key).every(propias.contains),
      isTrue,
      reason: 'solo la semilla y sus parecidas',
    );
    expect(c.read(vibeHubProvider).automixEnd, isNull);
  });

  test('c) estacion con < 10 pistas aun sin sonar (3): agrega solo esas 3 y '
      'todavia no arma automixEnd', () async {
    final ProviderContainer c = ProviderContainer();
    addTearDown(c.dispose);
    final VibeHubNotifier hub = c.read(vibeHubProvider.notifier);
    await hub.refresh();
    await hub.playStation('rock', const <String>['Heavy Metal']);
    await hub.stationsSettled;
    final List<String> unplayed3 = live.queue.sublist(2);
    expect(unplayed3, hasLength(3));
    live.queue = live.queue.sublist(0, 2);

    final int added = await hub.refillStationIfLow();
    expect(added, 3);
    expect(live.batches, hasLength(1));
    expect(live.batches.single.toSet(), unplayed3.toSet());
    expect(c.read(vibeHubProvider).automixEnd, isNull);
  });

  test('d) carpeta madre agotada en Automix: se rearma sola con otro shuffle '
      'de la misma madre y no arma automixEnd(folder)', () async {
    final ProviderContainer c = ProviderContainer();
    addTearDown(c.dispose);
    final VibeHubNotifier hub = c.read(vibeHubProvider.notifier);
    expect(await hub.playMotherFolder(momento), 8);
    final StationPlan first = live.folderPlays.single;
    final String last = first.queue.last;

    hub.noteFolderPlayback(
      playing: true,
      current: last,
      positionMs: 1000,
      durationMs: 200000,
      queue: const <String>[],
      force: true,
    );
    for (int i = 0; i < 50 && live.batches.isEmpty; i++) {
      await Future<void>.delayed(const Duration(milliseconds: 20));
    }
    expect(live.batches, hasLength(1), reason: 'se rearma sola, no para');
    final List<String> again = live.batches.single;
    expect(again, isNotEmpty);
    expect(again.every((String p) => p.startsWith(momento)), isTrue,
        reason: 'misma carpeta madre');
    expect(again.map(key), isNot(contains(key(last))),
        reason: 'no repite la ultima que sono');
    expect(c.read(vibeHubProvider).automixEnd, isNull,
        reason: 'sin aviso de fin de cola');
  });

  test('e) holdRefillForUserClear (_refillHeld == true): NO arma automixEnd',
      () async {
    final ProviderContainer c = ProviderContainer();
    addTearDown(c.dispose);
    final VibeHubNotifier hub = c.read(vibeHubProvider.notifier);
    await hub.refresh();
    await hub.playStation('rock', const <String>['Heavy Metal']);
    await hub.stationsSettled;
    hub.holdRefillForUserClear();
    live.queue.clear();
    expect(await hub.refillStationIfLow(), 0);
    expect(c.read(vibeHubProvider).automixEnd, isNull);

    expect(await hub.playMotherFolder(momento), 8);
    hub.holdRefillForUserClear();
    hub.noteFolderPlayback(
      playing: true,
      current: live.folderPlays.single.queue.last,
      positionMs: 1000,
      durationMs: 200000,
      queue: const <String>[],
      force: true,
    );
    await Future<void>.delayed(const Duration(milliseconds: 40));
    expect(c.read(vibeHubProvider).automixEnd, isNull);
  });

  test('f) genero y carpeta madre agotados en Automix: la cola se rearma '
      'sola con otro barajado, sin automixEnd y sin parar', () async {
    final ProviderContainer c = ProviderContainer();
    addTearDown(c.dispose);
    final VibeHubNotifier hub = c.read(vibeHubProvider.notifier);
    await hub.refresh();

    // 1. Genero
    await hub.playStation('rock', const <String>['Heavy Metal']);
    await hub.stationsSettled;
    final List<String> order1 = <String>[
      live.stationPlays.first.currentTrackPath!,
      ...live.stationPlays.first.queue,
    ];
    await advance(hub, 5);
    expect(live.queue, isNotEmpty, reason: 'no para');
    expect(live.batches, hasLength(1));
    final List<String> order2 = live.batches.single;
    expect(order2, hasLength(5));
    expect(order1.map(key).toSet(), containsAll(order2.map(key)));
    expect(order2.map(key).toList(), isNot(order1.map(key).toList()),
        reason: 'nuevo barajado');
    expect(live.stationPlays, hasLength(1), reason: 'no reinicia Play');
    expect(live.current, isNotNull, reason: 'sigue sonando');
    expect(c.read(vibeHubProvider).automixEnd, isNull);

    // 2. Carpeta madre
    live.batches.clear();
    expect(await hub.playMotherFolder(momento), 8);
    final List<String> m1 = <String>[
      live.folderPlays.last.currentTrackPath!,
      ...live.folderPlays.last.queue,
    ];
    hub.noteFolderPlayback(
      playing: true,
      current: m1.last,
      positionMs: 1000,
      durationMs: 200000,
      queue: const <String>[],
      force: true,
    );
    for (int i = 0; i < 50 && live.batches.isEmpty; i++) {
      await Future<void>.delayed(const Duration(milliseconds: 20));
    }
    expect(live.batches, hasLength(1), reason: 'se rearma sola, no para');
    final List<String> m2 = live.batches.single;
    expect(m2.every((String p) => p.startsWith(momento)), isTrue);
    expect(m2.map(key), isNot(contains(key(m1.last))));
    expect(c.read(vibeHubProvider).automixEnd, isNull);
  });
}
