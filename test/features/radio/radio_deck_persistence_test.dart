// #11A RADIO-PERSISTENCE-DECK: mazo persistente por estacion, ciclo limpio al
// agotarse y compuerta de genero en colas restauradas. Todo en %TEMP%, con
// Live DJ falso, sin red ni ReGenial.
import 'dart:async';
import 'dart:io';
import 'dart:math';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:gatomix/core/fiesta_dance.dart';
import 'package:gatomix/core/fiesta_dance_store.dart';
import 'package:gatomix/core/folder_sets.dart';
import 'package:gatomix/core/genre_stations.dart';
import 'package:gatomix/core/library_guard.dart';
import 'package:gatomix/core/persistent_lists.dart';
import 'package:gatomix/core/radio_listen.dart';
import 'package:gatomix/providers/curator_provider.dart';
import 'package:gatomix/providers/dj_ui_provider.dart'
    show DjMode, DjUiState, debugDjUiPath, writeDjUi;
import 'package:gatomix/providers/livedj_provider.dart';
import 'package:gatomix/providers/session_provider.dart';
import 'package:gatomix/providers/vibe_hub_provider.dart';
import 'package:gatomix/services/smart_discovery_service.dart';

final String _s = Platform.pathSeparator;

void _mp3(String path) {
  File(path)
    ..createSync(recursive: true)
    ..writeAsBytesSync(List<int>.filled(64, 7));
}

class _Fake {
  String? current;
  int pos = 0;
  List<String> queue = <String>[];
  final List<StationPlan> plays = <StationPlan>[];
  final List<List<String>> batches = <List<String>>[];
}

class _Cur extends CuratorNotifier {
  _Cur(this.seed);
  final List<CuratorEntry> seed;
  @override
  CuratorState build() => CuratorState(entries: seed);
}

class _FiestaLive extends LiveDjNotifier {
  final List<String?> keys = <String?>[];

  @override
  LiveDjState build() => LiveDjState();

  @override
  Future<bool> playSet(
    TrackSet set, {
    required Future<TrackSet> Function(List<String> exclude) next,
    String? activeKey,
    int positionMs = 0,
  }) async {
    keys.add(activeKey);
    if (activeKey != null) setLists.activeKey = activeKey;
    state = state.copyWith(
      currentTrackPath: set.paths.first,
      queue: <File>[for (final String p in set.paths.skip(1)) File(p)],
      isPlaying: true,
    );
    return true;
  }
}

void main() {
  late Directory tmp;
  late String root;
  late String inbox;
  late List<VibeGenre> genres;
  late _Fake live;
  final List<ProviderContainer> made = <ProviderContainer>[];

  String rock(int i) =>
      '$root${_s}Rock Ingles${_s}Metal Alternativo${_s}Banda$i - Tema $i.mp3';
  String salsa(int i) => '$root${_s}Salsa${_s}Salsa Brava${_s}Salsa $i.mp3';

  void wire() {
    debugStationPlay = (StationPlan p) async {
      live.plays.add(p);
      live.current = p.currentTrackPath;
      live.pos = p.positionMs;
      live.queue = List<String>.from(p.queue);
    };
    debugStationLive = () =>
        StationLive(live.current, live.pos, List<String>.from(live.queue));
    debugStationAppend = (List<String> p) async {
      live.batches.add(List<String>.from(p));
      live.queue.addAll(p);
    };
    debugStationFeed = (String k, StationFeed f, int n) async =>
        const <String>[];
  }

  setUp(() async {
    tmp = Directory.systemTemp.createTempSync('gmx_11a_deck_');
    root = '${tmp.path}${_s}Music${_s}ReGenial';
    inbox = '${tmp.path}${_s}Music${_s}DESCUBRE';
    for (int i = 0; i < 30; i++) {
      _mp3(rock(i));
    }
    for (int i = 0; i < 8; i++) {
      _mp3(salsa(i));
    }
    PersistentListsStore.debugForgetAll();
    debugPersistentListsPath = '${tmp.path}${_s}persistent_lists.json';
    debugLibraryCacheRoot = '${tmp.path}${_s}folder_cache';
    FiestaMarks.debugReset();
    FiestaPulseCache.debugReset();
    debugVibeRootOverride = root;
    debugTrackGenreIndexPath = '${tmp.path}${_s}idx.json';
    debugVibeHubStatePath = '${tmp.path}${_s}automix_state.json';
    debugStationSessionsPath = '${tmp.path}${_s}sessions.json';
    debugFolderListenPath = '${tmp.path}${_s}folder_listen.json';
    debugDjUiPath = '${tmp.path}${_s}_dj_ui.json';
    writeDjUi(debugDjUiPath, const DjUiState(mode: DjMode.radio));
    genres = await scanVibeGenres(root);
    debugVibeHubScan = (String r) async => genres;
    debugStationSplit = await scanStationSplit(root, genres);
    debugStationRng = Random(11);
    live = _Fake();
    wire();
  });

  tearDown(() {
    for (final ProviderContainer c in made) {
      c.dispose();
    }
    made.clear();
    PersistentListsStore.debugForgetAll();
    debugPersistentListsPath = null;
    debugLibraryCacheRoot = null;
    FiestaMarks.debugReset();
    FiestaPulseCache.debugReset();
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
    debugDiscoveryGenreGate = false;
    debugResumeTracker = false;
    try {
      tmp.deleteSync(recursive: true);
    } catch (_) {}
  });

  ProviderContainer open({List<CuratorEntry> cur = const <CuratorEntry>[]}) {
    final ProviderContainer c = ProviderContainer(
      overrides: [curatorProvider.overrideWith(() => _Cur(cur))],
    );
    made.add(c);
    return c;
  }

  Future<void> close(ProviderContainer c) async {
    await c.read(vibeHubProvider.notifier).stationsSettled;
    await PersistentListsStore.at(debugPersistentListsPath!).flush();
    made.remove(c);
    c.dispose();
    PersistentListsStore.debugForgetAll();
    live = _Fake();
  }

  Future<VibeHubNotifier> hubOf(ProviderContainer c) async {
    final VibeHubNotifier hub = c.read(vibeHubProvider.notifier);
    await hub.refresh();
    return hub;
  }

  Future<void> advance(VibeHubNotifier hub, int n) async {
    for (int i = 0; i < n && live.queue.isNotEmpty; i++) {
      final String prev = live.current!;
      final String next = live.queue.removeAt(0);
      live.current = next;
      live.pos = 0;
      await hub.noteTrackChange(prev, next, List<String>.from(live.queue));
      await hub.refillStationIfLow();
      await hub.stationsSettled;
    }
  }

  CuratorEntry entry(String id, String file, {String? verified}) =>
      CuratorEntry(
        id: id,
        title: id,
        genre: 'rock/Heavy Metal',
        file: file,
        status: CuratorStatus.pending,
        addedAt: '2026-12-29',
        stationId: 'rock',
        subGenreId: 'Heavy Metal',
        verifiedGenre: verified,
      );

  test('salir y reabrir 10 veces Rock mantiene cola y pista exactas', () async {
    final String nueva = '$inbox${_s}Nueva Rock.mp3';
    final String otra = '$inbox${_s}Otra Rock.mp3';
    _mp3(nueva);
    _mp3(otra);
    final List<CuratorEntry> cur = <CuratorEntry>[
      entry('n1', nueva, verified: 'rock|Heavy Metal'),
      entry('n2', otra, verified: 'rock|Heavy Metal'),
    ];
    debugDiscoveryGenreGate = true;
    ProviderContainer c = open(cur: cur);
    VibeHubNotifier hub = await hubOf(c);
    expect(await hub.playStation('rock', stationAllSubs('rock')), 30);
    await hub.stationsSettled;
    await advance(hub, 3);
    // Una nueva de DESCUBRE suena y otra espera en la cola.
    final String prev = live.current!;
    live.current = nueva;
    live.queue.insert(4, otra);
    await hub.noteTrackChange(prev, nueva, List<String>.from(live.queue));
    live.pos = 42000;
    await hub.notePlaybackTick(nueva, 42000, live.queue, force: true);
    final List<String> want = List<String>.from(live.queue);
    final List<String> played = List<String>.from(
      hub.stationSession('rock')!.playedPaths,
    );
    for (int i = 0; i < 10; i++) {
      await close(c);
      c = open(cur: cur);
      hub = await hubOf(c);
      expect(await hub.playStation('rock', stationAllSubs('rock')), 30);
      await hub.stationsSettled;
      final StationPlan p = live.plays.single;
      expect(p.resumed, isTrue, reason: 'vuelta $i');
      expect(p.currentTrackPath, nueva, reason: 'vuelta $i');
      expect(p.positionMs, 42000, reason: 'vuelta $i');
      expect(p.queue, want, reason: 'vuelta $i');
      expect(p.played, played, reason: 'vuelta $i');
      expect(live.batches, isEmpty);
    }
  });

  test(
    'carrera con refresh(): espera la carga y no cae a la biblioteca',
    () async {
      final Completer<void> gate = Completer<void>();
      debugVibeHubScan = (String r) async {
        await gate.future;
        return genres;
      };
      final ProviderContainer c = open();
      final VibeHubNotifier hub = c.read(vibeHubProvider.notifier);
      final Future<void> loading = hub.refresh();
      final Future<List<String>> pool = hub.stationTracksFor(
        'rock',
        stationAllSubs('rock'),
      );
      final Future<int> play = hub.playStation('rock', stationAllSubs('rock'));
      await Future<void>.delayed(const Duration(milliseconds: 50));
      expect(live.plays, isEmpty);
      gate.complete();
      await loading;
      expect(await pool, hasLength(30));
      expect(await play, 30);
      await hub.stationsSettled;
      final StationPlan p = live.plays.single;
      final List<String> all = <String>[p.currentTrackPath!, ...p.queue];
      expect(all, hasLength(30));
      expect(all.every((String x) => x.contains('Rock Ingles')), isTrue);
      expect(c.read(vibeHubProvider).message, isNot(contains('biblioteca')));
    },
  );

  test('biblioteca incompleta: no pisa la sesion guardada', () async {
    ProviderContainer c = open();
    VibeHubNotifier hub = await hubOf(c);
    await hub.playStation('rock', stationAllSubs('rock'));
    await hub.stationsSettled;
    final GenreSession before = hub.stationSession('rock')!;
    await close(c);
    debugVibeHubScan = (String r) async => throw const FileSystemException();
    c = open();
    hub = c.read(vibeHubProvider.notifier);
    expect(await hub.playStation('rock', stationAllSubs('rock')), 0);
    expect(live.plays, isEmpty);
    final GenreSession after = hub.stationSession('rock')!;
    expect(after.currentTrackPath, before.currentTrackPath);
    expect(after.remainingQueuePaths, before.remainingQueuePaths);
  });

  test('freezeActive no sobrescribe con una cola ajena', () async {
    final ProviderContainer c = open();
    final VibeHubNotifier hub = await hubOf(c);
    await hub.playStation('rock', stationAllSubs('rock'));
    await hub.stationsSettled;
    final GenreSession before = hub.stationSession('rock')!;
    live.current = salsa(0);
    live.queue = <String>[salsa(1), salsa(2), salsa(3)];
    await hub.freezeActive();
    final GenreSession after = hub.stationSession('rock')!;
    expect(after.currentTrackPath, before.currentTrackPath);
    expect(after.remainingQueuePaths, before.remainingQueuePaths);
    // La propia si se congela.
    live.current = before.currentTrackPath;
    live.pos = 9000;
    live.queue = List<String>.from(before.remainingQueuePaths);
    await hub.freezeActive();
    expect(hub.stationSession('rock')!.positionMs, 9000);
  });

  test('noteTrackChange no anota la pista saliente de otra estacion', () async {
    final ProviderContainer c = open();
    final VibeHubNotifier hub = await hubOf(c);
    await hub.playStation('rock', stationAllSubs('rock'));
    await hub.stationsSettled;
    final GenreSession s = hub.stationSession('rock')!;
    await hub.noteTrackChange(
      salsa(0),
      s.currentTrackPath,
      s.remainingQueuePaths,
    );
    final GenreSession after = hub.stationSession('rock')!;
    expect(after.playedPaths, isNot(contains(salsa(0))));
    expect(after.currentTrackPath, s.currentTrackPath);
  });

  test('Fiesta usa su propia clave y no pisa genre:<estacion>', () async {
    ProviderContainer c = open();
    VibeHubNotifier hub = await hubOf(c);
    final String st = c
        .read(vibeHubProvider)
        .stations
        .firstWhere((GenreStation g) => g.key == 'tropical')
        .key;
    final List<String> subs = stationAllSubs(st);
    expect(await hub.playStation(st, subs), 8);
    await hub.stationsSettled;
    final GenreSession before = hub.stationSession(st)!;
    await close(c);

    debugStationPlay = null;
    debugStationLive = null;
    debugStationAppend = null;
    debugStationFeed = null;
    writeDjUi(debugDjUiPath, const DjUiState(mode: DjMode.fiesta));
    late _FiestaLive dj;
    c = ProviderContainer(
      overrides: [
        liveDjProvider.overrideWith(() => dj = _FiestaLive()),
        curatorProvider.overrideWith(() => _Cur(const <CuratorEntry>[])),
      ],
    );
    made.add(c);
    c.read(liveDjProvider);
    hub = await hubOf(c);
    await hub.setFiestaMode(true);
    await hub.setFiestaDance(FiestaDanceMode.todas);
    expect(await hub.playStation(st, subs), greaterThan(0));
    expect(dj.keys.single, persistentFiestaKey(st));
    expect(hub.activePersistentListKey, 'fiesta:$st');
    final LiveDjState now = c.read(liveDjProvider);
    final List<String> q = <String>[for (final File f in now.queue) f.path];
    await hub.noteTrackChange(before.currentTrackPath, q.first, q.sublist(1));
    await hub.notePlaybackTick(before.currentTrackPath, 5000, q, force: true);
    await hub.freezeActive();
    await hub.stationsSettled;
    final GenreSession after = hub.stationSession(st)!;
    expect(after.currentTrackPath, before.currentTrackPath);
    expect(after.positionMs, before.positionMs);
    expect(after.remainingQueuePaths, before.remainingQueuePaths);
    expect(after.playedPaths, before.playedPaths);
  });

  test(
    'seguimiento de la sesion restaurada sin pasar por playStation',
    () async {
      ProviderContainer c = open();
      VibeHubNotifier hub = await hubOf(c);
      await hub.playStation('rock', stationAllSubs('rock'));
      await hub.stationsSettled;
      final GenreSession s = hub.stationSession('rock')!;
      await close(c);
      debugStationPlay = null;
      debugStationLive = null;
      debugResumeTracker = true;
      late _FiestaLive dj;
      c = ProviderContainer(
        overrides: [
          liveDjProvider.overrideWith(() => dj = _FiestaLive()),
          curatorProvider.overrideWith(() => _Cur(const <CuratorEntry>[])),
        ],
      );
      made.add(c);
      c.read(liveDjProvider);
      dj.state = dj.state.copyWith(
        currentTrackPath: s.currentTrackPath,
        queue: <File>[for (final String p in s.remainingQueuePaths) File(p)],
      );
      hub = await hubOf(c);
      expect(hub.resumeInfo(), isNotNull);
      await Future<void>.delayed(const Duration(milliseconds: 50));
      final List<String> q = s.remainingQueuePaths;
      dj.state = dj.state.copyWith(
        currentTrackPath: q.first,
        queue: <File>[for (final String p in q.sublist(1)) File(p)],
      );
      await Future<void>.delayed(const Duration(milliseconds: 50));
      await hub.stationsSettled;
      final GenreSession after = hub.stationSession('rock')!;
      expect(after.currentTrackPath, q.first);
      expect(after.playedPaths, <String>[s.currentTrackPath!]);
    },
  );

  test(
    'agotada con <= 2 en cola: mazo completo nuevo que se retoma igual',
    () async {
      ProviderContainer c = open();
      VibeHubNotifier hub = await hubOf(c);
      await hub.playStation('rock', stationAllSubs('rock'));
      await hub.stationsSettled;
      final List<String> first = <String>[live.current!, ...live.queue];
      await advance(hub, first.length - 1 - kStationRefillAt - 1);
      expect(live.batches, isEmpty);
      await advance(hub, 1);
      expect(live.batches, hasLength(1));
      final List<String> deck = live.batches.single;
      final List<String> inCourse = <String>[
        live.current!,
        ...live.queue.take(kStationRefillAt),
      ];
      expect(<String>{...inCourse, ...deck}, first.toSet());
      expect(deck, hasLength(first.length - inCourse.length));
      final List<String> oldOrder = <String>[
        for (final String p in first)
          if (deck.contains(p)) p,
      ];
      expect(deck, isNot(oldOrder));
      // Las ultimas sonadas no abren el mazo nuevo.
      final Set<String> recent = oldOrder.sublist(oldOrder.length - 10).toSet();
      expect(recent.contains(deck.first), isFalse);
      final GenreSession s = hub.stationSession('rock')!;
      expect(s.playedPaths, isEmpty);
      expect(s.currentTrackPath, live.current);
      expect(s.remainingQueuePaths, live.queue);
      final String cur = live.current!;
      final List<String> want = List<String>.from(live.queue);
      await close(c);
      c = open();
      hub = await hubOf(c);
      await hub.playStation('rock', stationAllSubs('rock'));
      await hub.stationsSettled;
      expect(live.plays.single.currentTrackPath, cur);
      expect(live.plays.single.queue, want);
      expect(live.plays.single.played, isEmpty);
      expect(live.batches, isEmpty);
    },
  );

  test(
    'DESCUBRE restaurada que falla discoveryEntryGenreOk no vuelve',
    () async {
      final String buena = '$inbox${_s}Buena.mp3';
      final String vieja = '$inbox${_s}Vieja.mp3';
      final String ajena = '$inbox${_s}Ajena.mp3';
      final String huerfana = '$inbox${_s}Huerfana.mp3';
      for (final String p in <String>[buena, vieja, ajena, huerfana]) {
        _mp3(p);
      }
      final CuratorEntry ok = entry('b', buena, verified: 'rock|Heavy Metal');
      final CuratorEntry old = entry('v', vieja);
      final CuratorEntry bad = entry('a', ajena, verified: 'tropical|Salsa');
      expect(discoveryEntryGenreOk(ok), isTrue);
      expect(discoveryEntryGenreOk(old), isFalse);
      expect(discoveryEntryGenreOk(bad), isFalse);
      debugDiscoveryGenreGate = true;
      await GenreSessionDoc(
        active: 'rock',
        stations: <String, GenreSession>{
          'rock': GenreSession(
            subGenresChecked: stationAllSubs('rock'),
            currentTrackPath: rock(0),
            positionMs: 1000,
            remainingQueuePaths: <String>[
              rock(1),
              vieja,
              buena,
              ajena,
              huerfana,
            ],
          ),
        },
      ).write(debugStationSessionsPath!);
      final ProviderContainer c = open(cur: <CuratorEntry>[ok, old, bad]);
      final VibeHubNotifier hub = await hubOf(c);
      expect(await hub.resumeActive(), 3);
      await hub.stationsSettled;
      expect(live.plays.single.queue, <String>[rock(1), buena]);
      await Future<void>.delayed(const Duration(milliseconds: 200));
      await hub.stationsSettled;
    },
  );
}
