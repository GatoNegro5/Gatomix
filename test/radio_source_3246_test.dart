// 3.2.46 (Gabriel t353u-t357u): Radio con origen elegible (biblioteca o
// nuevas de internet), nuevas del genero que suena PRIMERO y marcadas
// "Nueva", con Aceptar / Eliminar en la fila de la cola. Sin red: feeds y
// Live DJ falsos; todo en %TEMP% (nunca la biblioteca real).
import 'dart:io';

import 'package:gatomix/core/genre_stations.dart';
import 'package:gatomix/core/mode_session.dart' show readModeDoc;
import 'package:gatomix/providers/curator_provider.dart';
import 'package:gatomix/providers/dj_ui_provider.dart';
import 'package:gatomix/providers/livedj_provider.dart';
import 'package:gatomix/providers/session_provider.dart';
import 'package:gatomix/providers/theme_provider.dart';
import 'package:gatomix/providers/vibe_hub_provider.dart';
import 'package:gatomix/services/smart_discovery_service.dart';
import 'package:gatomix/ui/vibe_hub_view.dart';
import 'package:gatomix/ui/widgets/radio_track_actions.dart';
import 'package:gatomix/ui/workspaces/livedj_workspace.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';

final String _s = Platform.pathSeparator;

void _mp3(String path) {
  File(path)
    ..createSync(recursive: true)
    ..writeAsBytesSync(List<int>.filled(64, 7));
}

String _name(String p) => p.split(_s).last;

CuratorEntry _entry(String id, String file, String station) => CuratorEntry(
  id: id,
  title: id,
  genre: station,
  file: file,
  status: CuratorStatus.pending,
  addedAt: '2026-11-29T12:00:00',
  stationId: station,
);

class _Live extends LiveDjNotifier {
  _Live(this.seed, this.calls);
  final LiveDjState seed;
  final List<String> calls;
  @override
  LiveDjState build() => seed;
  @override
  int interleaveDiscovery(List<File> files, {int every = 3}) {
    final String names = files.map((File f) => _name(f.path)).join(',');
    calls.add('front:$every:$names');
    return files.length;
  }

  @override
  int dropTracksLive(Iterable<String> paths) {
    calls.add('drop:${paths.map(_name).join(',')}');
    return paths.length;
  }
}

class _Cur extends CuratorNotifier {
  _Cur(this.seed, this.calls);
  final List<CuratorEntry> seed;
  final List<String> calls;
  @override
  CuratorState build() => CuratorState(entries: seed);
  @override
  Future<String?> saveFromRadio(String id) async {
    calls.add('accept:$id');
    return '${Directory.systemTemp.path}${_s}accepted_$id.mp3';
  }

  @override
  Future<bool> discardFromRadio(
    String id, {
    required Future<void> Function() skip,
  }) async {
    await skip();
    calls.add('delete:$id');
    return true;
  }
}

class _Ui extends DjUiNotifier {
  @override
  DjUiState build() => const DjUiState(mode: DjMode.radio);
}

void main() {
  late Directory tmp;
  late String root;
  late String descubre;

  setUp(() async {
    tmp = Directory.systemTemp.createTempSync('gmx3246_');
    root = '${tmp.path}${_s}Music${_s}ReGenial';
    descubre = '${tmp.path}${_s}Music${_s}DESCUBRE';
    for (int i = 0; i < 6; i++) {
      _mp3('$root${_s}80s Ingles${_s}New Wave y Punk${_s}Punk $i.mp3');
    }
    _mp3('$descubre${_s}Nueva 80s A.mp3');
    _mp3('$descubre${_s}Nueva 80s B.mp3');
    _mp3('$descubre${_s}Nueva Salsa.mp3');
    debugVibeRootOverride = root;
    debugTrackGenreIndexPath = '${tmp.path}${_s}idx.json';
    debugVibeHubStatePath = '${tmp.path}${_s}automix_state.json';
    debugStationSessionsPath = '${tmp.path}${_s}sessions.json';
    debugFolderListenPath = '${tmp.path}${_s}folder_listen.json';
    debugDjUiPath = '${tmp.path}${_s}_dj_ui.json';
    final List<VibeGenre> genres = await scanVibeGenres(root);
    debugVibeHubScan = (String r) async => genres;
    debugStationSplit = await scanStationSplit(root, genres);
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
    debugStationPlay = null;
    debugStationFeed = null;
    debugDiscoveryDrop = null;
    try {
      tmp.deleteSync(recursive: true);
    } catch (_) {}
  });

  test('solo las nuevas del genero que suena, en orden de llegada', () {
    final String a = '$descubre${_s}Nueva 80s A.mp3';
    final String b = '$descubre${_s}Nueva 80s B.mp3';
    final String salsa = '$descubre${_s}Nueva Salsa.mp3';
    final List<CuratorEntry> pending = <CuratorEntry>[
      _entry('a', a, 'ochenteras'),
      _entry('s', salsa, 'salsa'),
      _entry('b', b, 'ochenteras'),
      _entry('x', '$descubre${_s}No existe.mp3', 'ochenteras'),
    ];
    expect(stationNewArrivals(pending, 'ochenteras'), <String>[a, b]);
    expect(
      stationNewArrivals(pending, 'ochenteras', used: <String>{a}),
      <String>[b],
    );
    expect(stationNewArrivals(pending, 'salsa'), <String>[salsa]);
    // 2026-12-09 (Gabriel pt690u): las nuevas ALTERNAN con las carpetas
    // (1 de la biblioteca, 1 nueva): every 2. Reemplaza 'al frente' (3.2.46).
    expect(kDiscoveryAlternate, 2);
  });

  test('marca Nueva: rutas pendientes comparables', () {
    final CuratorState s = CuratorState(
      entries: <CuratorEntry>[
        _entry('a', 'C:\\M\\DESCUBRE\\A.mp3', 'ochenteras'),
        const CuratorEntry(
          id: 'z',
          title: 'z',
          genre: 'x',
          file: 'C:\\M\\DESCUBRE\\Z.mp3',
          status: CuratorStatus.accepted,
          addedAt: '',
        ),
      ],
    );
    final String keys = descubrePendingKeys(s);
    expect(isDescubrePending(keys, 'c:/m/descubre/a.mp3'), isTrue);
    expect(isDescubrePending(keys, 'C:\\M\\DESCUBRE\\Z.mp3'), isFalse);
    expect(isDescubrePending('', 'C:\\x.mp3'), isFalse);
  });

  test('casilla de origen: se guarda y vuelve al reabrir; sin internet no '
      'se baja nada ni quedan nuevas en la cola', () async {
    final List<String> calls = <String>[];
    final List<String> feeds = <String>[];
    final List<List<String>> dropped = <List<String>>[];
    debugStationPlay = (StationPlan p) async {};
    debugStationFeed = (String k, StationFeed f, int n) async {
      feeds.add(k);
      return <String>[
        '$descubre${_s}Nueva 80s A.mp3',
        '$descubre${_s}Nueva 80s B.mp3',
      ];
    };
    debugDiscoveryDrop = dropped.add;
    final ProviderContainer c = ProviderContainer(
      overrides: [
        liveDjProvider.overrideWith(() => _Live(LiveDjState(), calls)),
      ],
    );
    addTearDown(c.dispose);
    final VibeHubNotifier hub = c.read(vibeHubProvider.notifier);
    expect(c.read(vibeHubProvider).radioInternet, isTrue);
    await hub.refresh();
    hub.restoreDiscoveryFlag(true);
    expect(await hub.playStation('ochenteras', <String>['Punk']), 6);
    await Future<void>.delayed(const Duration(milliseconds: 300));
    // Las nuevas del genero que suena ALTERNAN con la biblioteca (every 2).
    expect(feeds, isNotEmpty);
    expect(feeds.toSet(), <String>{'ochenteras'});
    expect(calls, contains('front:2:Nueva 80s A.mp3,Nueva 80s B.mp3'));
    // Solo mi biblioteca: se guarda, salen de la cola y no se baja nada.
    await hub.setRadioInternet(false);
    expect(dropped.single.length, 2);
    final Object? doc = readModeDoc(debugVibeHubStatePath!)['vibeHub'];
    expect((doc! as Map<Object?, Object?>)['internet'], isFalse);
    feeds.clear();
    calls.clear();
    expect(await hub.pumpDiscovery(), 0);
    expect(feeds, isEmpty);
    expect(calls, isEmpty);
    // Al reabrir la app sigue en "solo mi biblioteca".
    final ProviderContainer c2 = ProviderContainer(
      overrides: [
        liveDjProvider.overrideWith(() => _Live(LiveDjState(), calls)),
      ],
    );
    addTearDown(c2.dispose);
    expect(c2.read(vibeHubProvider).radioInternet, isFalse);
    await hub.stationsSettled;
  });

  test('cableado: descarga solo audio y letra solo al aceptar', () {
    final String dl = File(
      'lib${_s}services${_s}smart_discovery_service.dart',
    ).readAsStringSync().replaceAll('\r\n', '\n');
    final int a = dl.indexOf('Future<void> ytDiscoveryDownload(');
    expect(a, greaterThanOrEqualTo(0));
    final String body = dl.substring(a, dl.indexOf('\n}\n', a));
    for (final String bad in <String>['lrc', 'Lyric', 'lyric', 'hisper']) {
      expect(body.contains(bad), isFalse, reason: bad);
    }
    final String cur = File(
      'lib${_s}providers${_s}curator_provider.dart',
    ).readAsStringSync().replaceAll('\r\n', '\n');
    final int d = cur.indexOf('  Future<int> discover({');
    final String discover = cur.substring(d, cur.indexOf('\n  }\n', d));
    expect(discover.contains('radioStartLyrics'), isFalse);
    expect(discover.contains('dedup.discardedIds'), isTrue);
    expect(discover.contains('dedup.blocksCandidate'), isTrue);
    expect(cur.contains('generateLocalLyricsOffline'), isTrue);
  });

  testWidgets('fila Nueva en la cola: Aceptar y Eliminar ahi mismo', (
    WidgetTester t,
  ) async {
    debugLiveDjForceMobile = true;
    addTearDown(() => debugLiveDjForceMobile = null);
    t.view.physicalSize = const Size(393, 852);
    t.view.devicePixelRatio = 1;
    addTearDown(t.view.reset);
    final String nueva = '$descubre${_s}Nueva 80s A.mp3';
    final String local =
        '$root${_s}80s Ingles${_s}New Wave y Punk${_s}Punk 1.mp3';
    final List<String> calls = <String>[];
    await t.pumpWidget(
      ProviderScope(
        overrides: [
          djUiProvider.overrideWith(_Ui.new),
          liveDjProvider.overrideWith(
            () => _Live(
              LiveDjState(queue: <File>[File(nueva), File(local)]),
              calls,
            ),
          ),
          curatorProvider.overrideWith(
            () => _Cur(<CuratorEntry>[_entry('a', nueva, 'ochenteras')], calls),
          ),
        ],
        child: MaterialApp(
          theme: GatoMixTheme.darkTheme,
          home: const Scaffold(body: LiveDjCartridgePanel()),
        ),
      ),
    );
    await t.pump();
    expect(t.takeException(), isNull);
    // Casilla de origen visible en Radio.
    expect(find.byKey(const Key('radio-source-internet')), findsOneWidget);
    expect(find.text(kRadioSourceInternetLabel), findsOneWidget);
    // Solo la nueva lleva la marca.
    expect(find.byKey(const Key('descubre-new-chip')), findsOneWidget);
    // 3.2.48: chip "NUEVA · Internet"; la de biblioteca, chip discreto y
    // sin Aceptar/Eliminar; contador corto bajo la casilla.
    expect(find.text(kRadioOriginInternet), findsOneWidget);
    expect(find.byKey(const Key('radio-origin-library')), findsOneWidget);
    expect(find.byKey(const Key('queue-descubre-accept')), findsOneWidget);
    expect(
      find.text('1 nueva de internet · 1 de tu biblioteca'),
      findsOneWidget,
    );
    await t.tap(find.byKey(const Key('queue-descubre-accept')));
    await t.pump();
    await t.pump();
    expect(calls, contains('accept:a'));
    expect(calls, contains('drop:Nueva 80s A.mp3'));
    expect(calls, contains('front:1:accepted_a.mp3'));
    calls.clear();
    await t.tap(find.byKey(const Key('queue-descubre-delete')));
    await t.pump();
    expect(find.byKey(const Key('descubre-delete-dialog')), findsOneWidget);
    await t.tap(find.byKey(const Key('descubre-delete-confirm')));
    await t.pump();
    await t.pump();
    expect(calls, <String>['drop:Nueva 80s A.mp3', 'delete:a']);
    // La casilla cambia a "solo mi biblioteca".
    await t.tap(find.byKey(const Key('radio-source-internet')));
    await t.pump();
    expect(find.byKey(const Key('radio-source-off')), findsOneWidget);
  });
}
