// #11B DESCUBRE-PRE-DNA: BPM y Energia (ADN) de una nueva de DESCUBRE se
// miden y guardan ANTES de entrar a la cola de la Radio. Todo en %TEMP%,
// con Live DJ falso y medidor determinista, sin red ni ReGenial.
import 'dart:async';
import 'dart:io';
import 'dart:math';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:gatomix/core/bpm_backfill_worker.dart' show stampBackfill;
import 'package:gatomix/core/fiesta_dance_store.dart';
import 'package:gatomix/core/gatomix_store.dart';
import 'package:gatomix/core/genre_stations.dart';
import 'package:gatomix/core/library_guard.dart';
import 'package:gatomix/core/persistent_lists.dart';
import 'package:gatomix/core/queue_bpm.dart' show memoryBpm;
import 'package:gatomix/core/track_energy.dart' show EnergyScale;
import 'package:gatomix/providers/curator_provider.dart';
import 'package:gatomix/providers/dj_ui_provider.dart' show debugDjUiPath;
import 'package:gatomix/providers/livedj_provider.dart';
import 'package:gatomix/providers/session_provider.dart';
import 'package:gatomix/providers/vibe_hub_provider.dart';
import 'package:gatomix/services/smart_discovery_service.dart';
import 'package:gatomix/services/track_tags.dart' show TrackTags;

final String _s = Platform.pathSeparator;

void _mp3(String path) {
  File(path)
    ..createSync(recursive: true)
    ..writeAsBytesSync(List<int>.filled(64, 7));
}

String _name(String p) => p.split(_s).last;

TrackDnaEntry _dna(int level) => TrackDnaEntry(
  energy: 0.3,
  bassRatio: 0.3,
  brightness: 0.3,
  beatDensity: 0.3,
  energyLevel: level,
);

DiscoveryPreDnaSample _sample(double bpm, int level, [double? dance]) =>
    (bpm: bpm, dna: _dna(level), danceProb: dance);

/// BPM guardado en el store (no en la cache de memoria).
double _storedBpm(String p) {
  final Object? v = readDjMetadata(File(p).parent.path)[p];
  if (v is num) return v.toDouble();
  if (v is Map) {
    final Object? b = v['bpm'];
    if (b is num) return b.toDouble();
  }
  return 0;
}

class _Cur extends CuratorNotifier {
  _Cur(this.seed);
  final List<CuratorEntry> seed;
  @override
  CuratorState build() => CuratorState(entries: seed);
}

class _Live extends LiveDjNotifier {
  final List<List<String>> inserts = <List<String>>[];
  void Function(List<String> files)? beforeInsert;

  @override
  LiveDjState build() => LiveDjState();

  void seed(String? current, List<String> queue) {
    state = state.copyWith(
      currentTrackPath: current,
      queue: <File>[for (final String p in queue) File(p)],
    );
  }

  List<String> get paths => <String>[for (final File f in state.queue) f.path];

  @override
  int interleaveDiscovery(List<File> files, {int every = 3}) {
    final List<String> got = <String>[for (final File f in files) f.path];
    beforeInsert?.call(got);
    inserts.add(got);
    return super.interleaveDiscovery(files, every: every);
  }

  @override
  void addAllTracks(List<File> files, {bool preserveOrder = false}) {
    state = state.copyWith(queue: <File>[...state.queue, ...files]);
  }
}

void main() {
  late Directory tmp;
  late String root;
  late String inbox;
  late List<String> feed;
  late List<String> measured;
  late Map<String, Future<DiscoveryPreDnaSample?> Function()> samples;

  String nueva(String name) {
    final String p = '$inbox$_s$name.mp3';
    _mp3(p);
    return p;
  }

  setUp(() async {
    tmp = Directory.systemTemp.createTempSync('gmx_11b_predna_');
    root = '${tmp.path}${_s}Music${_s}Biblioteca';
    inbox = '${tmp.path}${_s}Music${_s}DESCUBRE';
    for (int i = 0; i < 12; i++) {
      _mp3('$root${_s}80s Ingles${_s}Pop 80s${_s}Banda$i - Tema $i.mp3');
      _mp3(
        '$root${_s}Actualidad Espanol${_s}Pop Latino${_s}Grupo$i - Pista $i.mp3',
      );
    }
    PersistentListsStore.debugForgetAll();
    debugPersistentListsPath = '${tmp.path}${_s}persistent_lists.json';
    debugLibraryRoots = <String>[root];
    debugLibraryCacheRoot = '${tmp.path}${_s}folder_cache';
    FiestaFeatureCache.debugReset();
    EnergyScale.debugReset();
    debugForgetTrackDnaMemory();
    debugVibeRootOverride = root;
    debugTrackGenreIndexPath = '${tmp.path}${_s}idx.json';
    debugVibeHubStatePath = '${tmp.path}${_s}automix_state.json';
    debugStationSessionsPath = '${tmp.path}${_s}sessions.json';
    debugFolderListenPath = '${tmp.path}${_s}folder_listen.json';
    debugDjUiPath = '${tmp.path}${_s}_dj_ui.json';
    final List<VibeGenre> genres = await scanVibeGenres(root);
    debugVibeHubScan = (String r) async => genres;
    debugStationSplit = await scanStationSplit(root, genres);
    debugStationRng = Random(5);
    feed = <String>[];
    measured = <String>[];
    samples = <String, Future<DiscoveryPreDnaSample?> Function()>{};
    debugStationFeed = (String k, StationFeed f, int n) async =>
        List<String>.of(feed);
    debugDiscoveryPreDna = (String p) async {
      measured.add(p);
      final Future<DiscoveryPreDnaSample?> Function()? f = samples[p];
      return f == null ? null : f();
    };
  });

  tearDown(() {
    PersistentListsStore.debugForgetAll();
    debugPersistentListsPath = null;
    debugLibraryRoots = null;
    FiestaFeatureCache.debugReset();
    EnergyScale.debugReset();
    debugForgetTrackDnaMemory();
    debugLibraryCacheRoot = null;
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
    debugStationAppend = null;
    debugDiscoveryPreDna = null;
    debugDiscoveryPreDnaTimeout = null;
    try {
      tmp.deleteSync(recursive: true);
    } catch (_) {}
  });

  Future<(VibeHubNotifier, _Live)> radio(
    String station, {
    List<CuratorEntry> cur = const <CuratorEntry>[],
  }) async {
    final _Live live = _Live();
    final ProviderContainer c = ProviderContainer(
      overrides: [
        liveDjProvider.overrideWith(() => live),
        curatorProvider.overrideWith(() => _Cur(cur)),
      ],
    );
    addTearDown(c.dispose);
    c.read(liveDjProvider);
    debugStationPlay = (StationPlan p) async =>
        live.seed(p.currentTrackPath, p.queue);
    debugStationAppend = (List<String> p) async {};
    final VibeHubNotifier hub = c.read(vibeHubProvider.notifier);
    await hub.refresh();
    hub.restoreDiscoveryFlag(false);
    expect(
      await hub.playStation(station, stationAllSubs(station)),
      greaterThan(0),
    );
    await hub.stationsSettled;
    hub.restoreDiscoveryFlag(true);
    return (hub, live);
  }

  void give(String p, DiscoveryPreDnaSample? s) => samples[p] = () async => s;

  test('una sola nueva sin ADN se mide y se guarda antes de entrar', () async {
    final String n = nueva('Artista Uno - Cancion Uno');
    give(n, _sample(120, 6));
    final (VibeHubNotifier hub, _Live live) = await radio('ochenteras');
    expect(readTrackDna(n), isNull);
    bool storedAtInsert = false;
    live.beforeInsert = (List<String> f) {
      storedAtInsert =
          _storedBpm(n) == 120 && readTrackDna(n)?.energyLevel == 6;
    };
    feed = <String>[n];
    expect(await hub.pumpDiscovery(), 1);
    expect(measured, <String>[n]);
    expect(storedAtInsert, isTrue);
    expect(memoryBpm(n), 120);
    expect(live.paths, contains(n));
  });

  test('varias nuevas sin ADN se miden y se guardan antes de entrar', () async {
    final String a = nueva('Artista Dos - Cancion Dos');
    final String b = nueva('Artista Tres - Cancion Tres');
    give(a, _sample(100, 3));
    give(b, _sample(128, 8));
    final (VibeHubNotifier hub, _Live live) = await radio('ochenteras');
    bool storedAtInsert = false;
    live.beforeInsert = (List<String> f) {
      storedAtInsert =
          _storedBpm(a) == 100 &&
          _storedBpm(b) == 128 &&
          readTrackDna(a)?.energyLevel == 3 &&
          readTrackDna(b)?.energyLevel == 8;
    };
    feed = <String>[a, b];
    expect(await hub.pumpDiscovery(), 2);
    expect(measured, <String>[a, b]);
    expect(storedAtInsert, isTrue);
  });

  test(
    'una nueva que ya tiene BPM y ADN en el store no se vuelve a medir',
    () async {
      final String n = nueva('Artista Cuatro - Cancion Cuatro');
      stampBackfill(n, 110);
      await saveTrackDna(n, _dna(5));
      debugForgetTrackDnaMemory();
      final (VibeHubNotifier hub, _Live live) = await radio('ochenteras');
      feed = <String>[n];
      expect(await hub.pumpDiscovery(), 1);
      expect(measured, isEmpty);
      expect(live.paths, contains(n));
    },
  );

  test(
    'cada nueva entra en el hueco de su BPM y Energia sin rearmar la cola',
    () async {
      final (VibeHubNotifier hub, _Live live) = await radio('ochenteras');
      final List<String> before = live.paths;
      expect(before.length, greaterThanOrEqualTo(4));
      // Hueco 1 entre before[0] y before[1] (suaves); hueco 2 entre
      // before[1] y before[2].
      final List<(double, int)> lib = <(double, int)>[
        (124, 9),
        (122, 9),
        (90, 2),
        (90, 2),
      ];
      for (int i = 0; i < lib.length; i++) {
        stampBackfill(before[i], lib[i].$1);
        TrackTags.rememberBpm(before[i], lib[i].$1);
        await saveTrackDna(before[i], _dna(lib[i].$2));
      }
      final String suave = nueva('Artista Cinco - Suave');
      final String fuerte = nueva('Artista Seis - Fuerte');
      give(suave, _sample(90, 2));
      give(fuerte, _sample(123, 9));
      feed = <String>[suave, fuerte];
      expect(await hub.pumpDiscovery(), 2);
      expect(live.inserts.single, <String>[fuerte, suave]);
      final List<String> after = live.paths;
      expect(after.sublist(0, 6), <String>[
        before[0],
        fuerte,
        before[1],
        before[2],
        suave,
        before[3],
      ]);
      expect(
        after.where((String p) => p != suave && p != fuerte).toList(),
        before,
      );
    },
  );

  CuratorEntry entry(String p, String sub) => CuratorEntry(
    id: _name(p),
    title: _name(p),
    genre: 'Actualidad Espanol/Pop Latino',
    file: p,
    status: CuratorStatus.pending,
    addedAt: '2026-12-29T00:00:00',
    stationId: 'momento',
    subGenreId: sub,
  );

  test(
    'Musica del Momento: se mide primero y entra solo si pasa la regla doble',
    () async {
      final String ok = nueva('Artista Siete - Fiesta');
      final String balada = nueva('Artista Ocho - Lenta');
      give(ok, _sample(118, 7, 0.9));
      give(balada, _sample(72, 1, 0.1));
      const MapEntry<String, String> pop = MapEntry<String, String>(
        'momento',
        'Pop',
      );
      expect(
        internetDoubleRuleCheck(
          'momento',
          ok,
          sub: pop,
          level: radioEnergyDnaOf(ok)?.energyLevel,
          danceProb: FiestaFeatureCache.peekProb(ok),
        ),
        InternetDoubleRule.noData,
      );
      final (VibeHubNotifier hub, _Live live) = await radio(
        'momento',
        cur: <CuratorEntry>[entry(ok, 'Pop'), entry(balada, 'Pop')],
      );
      feed = <String>[balada, ok];
      expect(await hub.pumpDiscovery(), 1);
      expect(measured, <String>[balada, ok]);
      expect(live.paths, contains(ok));
      expect(live.paths, isNot(contains(balada)));
      expect(FiestaFeatureCache.peekProb(balada), 0.1);
      // Ya medida: el siguiente bombeo no la vuelve a medir ni la mete.
      expect(await hub.pumpDiscovery(), 0);
      expect(measured, <String>[balada, ok]);
    },
  );

  test(
    'medicion fallida, corrupta o lenta: se omite y la cola queda igual',
    () async {
      final String nula = nueva('Artista Nueve - Nula');
      final String rota = nueva('Artista Diez - Rota');
      final String lenta = nueva('Artista Once - Lenta');
      final Completer<DiscoveryPreDnaSample?> hang =
          Completer<DiscoveryPreDnaSample?>();
      give(nula, null);
      samples[rota] = () async => throw const FileSystemException('corrupto');
      samples[lenta] = () => hang.future;
      debugDiscoveryPreDnaTimeout = const Duration(milliseconds: 50);
      final (VibeHubNotifier hub, _Live live) = await radio('ochenteras');
      final List<String> before = live.paths;
      feed = <String>[nula, rota, lenta];
      expect(await hub.pumpDiscovery(), 0);
      expect(measured, <String>[nula, rota, lenta]);
      expect(live.inserts, isEmpty);
      expect(live.paths, before);
      hang.complete(_sample(100, 5));
      await Future<void>.delayed(const Duration(milliseconds: 20));
      expect(readTrackDna(lenta), isNull);
      // No se reintenta en la misma sesion.
      expect(await hub.pumpDiscovery(), 0);
      expect(measured, hasLength(3));
    },
  );

  test('si una falla, la otra que si se midio entra igual', () async {
    final String mala = nueva('Artista Doce - Mala');
    final String buena = nueva('Artista Trece - Buena');
    give(mala, _sample(0, 5));
    give(buena, _sample(115, 5));
    final (VibeHubNotifier hub, _Live live) = await radio('ochenteras');
    final List<String> before = live.paths;
    feed = <String>[mala, buena];
    expect(await hub.pumpDiscovery(), 1);
    expect(live.paths, isNot(contains(mala)));
    expect(live.paths.where((String p) => p != buena).toList(), before);
  });

  test('sin el atajo de length > 1 en el reparto de DESCUBRE', () {
    final String src = File(
      'lib/providers/vibe_hub_provider.dart',
    ).readAsStringSync();
    final int at = src.indexOf('Future<int> _pumpDiscoveryOnce()');
    final String body = src.substring(at);
    expect(body.contains('ready.length > 1'), isFalse);
    expect(
      body.indexOf('_preDnaReady('),
      lessThan(body.indexOf('discoveryOrderForSlots(')),
    );
  });
}
