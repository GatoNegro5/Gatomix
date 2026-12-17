// PENDIENTE-2A (Gabriel pt24u): en Automix (sin Fiesta y sin borrado manual),
// al acabarse la cola de una estacion o carpeta madre NO se recicla ni entra
// otra carpeta/biblioteca: arma automixEnd y deja que Live DJ pare solo.
// rearmAutomixQueue() rearma con nuevo barajado, limpia automixEnd y
// arranca reproduccion. Todo en %TEMP%, sin red, sin audio, sin tocar ReGenial.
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

  test('a) estacion agotada en Automix: no recicla ni mete otros generos ni '
      'biblioteca; arma automixEnd(genre) y no llama Play', () async {
    final ProviderContainer c = ProviderContainer();
    addTearDown(c.dispose);
    final VibeHubNotifier hub = c.read(vibeHubProvider.notifier);
    await hub.refresh();
    await hub.playStation('rock', const <String>['Heavy Metal']);
    await hub.stationsSettled;
    expect(live.stationPlays, hasLength(1));

    await advanceAll(hub);
    expect(live.heard, hasLength(6));
    expect(live.batches, isEmpty);
    expect(live.stationPlays, hasLength(1), reason: 'no reinicia Play');
    expect(
      live.heard.every((String p) => p.contains('${_s}Rock Ingles$_s')),
      isTrue,
      reason: 'ni stationAllSubs (Rock Espanol) ni biblioteca (80s)',
    );
    final AutomixQueueEnd? end = c.read(vibeHubProvider).automixEnd;
    expect(end, isNotNull);
    expect(end!.kind, AutomixQueueEndKind.genre);
    expect(end.target, 'rock');
    expect(end.subGenres, const <String>['Heavy Metal']);
    expect(end.seq, greaterThan(0));
  });

  test('b) estacion similar en Automix: no recicla y arma automixEnd', () async {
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

    await advanceAll(hub);
    final int added = await hub.refillStationIfLow();
    expect(added, 0);
    expect(live.batches, isEmpty);
    final AutomixQueueEnd? end = c.read(vibeHubProvider).automixEnd;
    expect(end, isNotNull);
    expect(end!.kind, AutomixQueueEndKind.genre);
    expect(end.target, kSimilarStationKey);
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

  test('d) carpeta madre agotada en Automix: no llama _nextMotherCycle y '
      'arma automixEnd(folder)', () async {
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
    await Future<void>.delayed(const Duration(milliseconds: 80));
    expect(live.batches, isEmpty, reason: 'no auto-recicla en Automix');
    final AutomixQueueEnd? end = c.read(vibeHubProvider).automixEnd;
    expect(end, isNotNull);
    expect(end!.kind, AutomixQueueEndKind.folder);
    expect(end.target, momento);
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

  test('f) rearmAutomixQueue() para genero y para carpeta madre: nueva cola '
      'barajada, limpia automixEnd y arranca reproduccion', () async {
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
    await advanceAll(hub);
    expect(c.read(vibeHubProvider).automixEnd?.kind, AutomixQueueEndKind.genre);
    live.current = null;
    live.queue.clear();
    hub.consumeAutomixEnd();
    expect(c.read(vibeHubProvider).automixEnd, isNull);

    debugStationRng = Random(999);
    final int gotGenre = await hub.rearmAutomixQueue();
    await hub.stationsSettled;
    expect(gotGenre, 6);
    expect(c.read(vibeHubProvider).automixEnd, isNull);
    expect(live.stationPlays, hasLength(2));
    final List<String> order2 = <String>[
      live.stationPlays.last.currentTrackPath!,
      ...live.stationPlays.last.queue,
    ];
    expect(order2.toSet(), order1.toSet());
    expect(order2, isNot(order1), reason: 'nuevo barajado');
    expect(live.current, isNotNull, reason: 'arranca reproduccion');

    // 2. Carpeta madre
    debugStationRng = Random(11);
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
    expect(c.read(vibeHubProvider).automixEnd?.kind, AutomixQueueEndKind.folder);
    live.current = null;
    live.queue.clear();

    debugStationRng = Random(77);
    final int gotFolder = await hub.rearmAutomixQueue();
    expect(gotFolder, 8);
    expect(c.read(vibeHubProvider).automixEnd, isNull);
    expect(live.folderPlays, hasLength(2));
    final List<String> m2 = <String>[
      live.folderPlays.last.currentTrackPath!,
      ...live.folderPlays.last.queue,
    ];
    expect(m2.toSet(), m1.toSet());
    expect(m2, isNot(m1), reason: 'nuevo barajado');
    expect(live.current, isNotNull, reason: 'arranca reproduccion');
  });
}
