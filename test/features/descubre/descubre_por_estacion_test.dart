import 'dart:io';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:gatomix/core/brand_paths.dart';
import 'package:gatomix/core/genre_stations.dart';
import 'package:gatomix/core/radio_one_click.dart';
import 'package:gatomix/providers/curator_provider.dart';
import 'package:gatomix/providers/session_provider.dart';
import 'package:gatomix/providers/vibe_hub_provider.dart';
import 'package:gatomix/services/smart_discovery_service.dart';

// 3.2.58 (Gabriel 2026-12-09): la descarga es por la estacion activa. En
// Baladas solo se busca y baja Baladas, las bajadas llegan a Por Revisar
// (/DESCUBRE) etiquetadas con su estacion y sub-genero (el contador crece) y
// a la cola de Baladas solo entran las de Baladas. Todo en %TEMP%, sin red.

final String _sep = Platform.pathSeparator;

void main() {
  late Directory tmp;
  late String music;
  late String root;
  late String inbox;
  final List<String> queries = <String>[];
  List<DiscoveryCandidate> found = const <DiscoveryCandidate>[];

  setUp(() {
    tmp = Directory.systemTemp.createTempSync('gmx_porestacion_');
    music = '${tmp.path}${_sep}Music';
    root = '$music${_sep}ReGenial';
    inbox = '$music$_sep$kDescubreName';
    Directory(root).createSync(recursive: true);
    final String state = '${tmp.path}${_sep}state.json';
    debugVibeRootOverride = root;
    debugVibeStatePath = state;
    debugVibeHubStatePath = state;
    debugStationSessionsPath = '${tmp.path}${_sep}sessions.json';
    debugDiscoveryDiscardPath = '${tmp.path}${_sep}discards.json';
    debugRadioFallbackRoot = '$music${_sep}Descargas';
    debugDescubreMusicRoot = music;
    debugCuratorInboxDir = inbox;
    debugDisableCuratorWorker = true;
    final String ui = '${tmp.path}${_sep}_dj_ui.json';
    File(ui).writeAsStringSync('{"schema":1,"mode":"radio"}');
    debugCuratorDjUiPath = ui;
    // CURATOR-AUTOMIX-ISOLATION: aislar "Nuevas de internet" del automix.json real.
    final String hubState = '${tmp.path}${_sep}automix.json';
    File(hubState).writeAsStringSync('{"vibeHub":{"internet":true}}');
    debugCuratorHubStatePath = hubState;
    queries.clear();
    debugCuratorService = SmartDiscoveryService(
      search: (String q) async {
        queries.add(q);
        return found;
      },
      download: (DiscoveryCandidate c, String mp3) async =>
          File(mp3).writeAsStringSync('mp3:${c.id}'),
      inboxDir: inbox,
    );
  });

  tearDown(() {
    debugCuratorHubStatePath = null;
    debugVibeRootOverride = null;
    debugVibeStatePath = null;
    debugVibeHubStatePath = null;
    debugStationSessionsPath = null;
    debugDiscoveryDiscardPath = null;
    debugRadioFallbackRoot = null;
    debugDescubreMusicRoot = null;
    debugCuratorInboxDir = null;
    debugCuratorDjUiPath = null;
    debugCuratorService = null;
    try {
      tmp.deleteSync(recursive: true);
    } catch (_) {}
  });

  test('Baladas: pide solo baladas y la bajada llega a Por Revisar etiquetada',
      () async {
    final StationFeed feed = stationFeedFor(
      'baladas',
      <String>['En Español'],
      const <String, int>{},
    )!;
    expect(feed.query!.toLowerCase(), contains('balada'));
    expect(feed.sub, 'En Español');
    expect(feed.folder.toLowerCase(), startsWith('baladas'));

    found = const <DiscoveryCandidate>[
      DiscoveryCandidate(
        id: 'b1',
        title: 'Ana Gabriel - Evidencias',
        duration: Duration(minutes: 4),
      ),
      DiscoveryCandidate(
        id: 'b2',
        title: 'Camila - Mientes',
        duration: Duration(minutes: 4),
      ),
    ];
    final ProviderContainer c = ProviderContainer();
    addTearDown(c.dispose);
    expect(c.read(curatorProvider).pending.length, 0);
    final int n = await c
        .read(curatorProvider.notifier)
        .discover(
          count: 2,
          genre: feed.folder,
          query: feed.query,
          stationId: 'baladas',
          subGenreId: feed.sub,
        );
    expect(n, 2);
    expect(queries.single.toLowerCase(), contains('balada'));
    final List<CuratorEntry> pend = c.read(curatorProvider).pending;
    expect(pend.length, 2, reason: 'el contador de Por Revisar crece');
    for (final CuratorEntry e in pend) {
      expect(e.stationId, 'baladas');
      expect(e.subGenreId, 'En Español');
      expect(e.genre, feed.folder);
      expect(File(e.file).parent.path, inbox);
    }
  });

  test('a la cola de Baladas solo entran las de Baladas', () {
    CuratorEntry e(String id, String st, String sub, String name) =>
        CuratorEntry(
          id: id,
          title: id,
          genre: '$st/$sub',
          file: 'D$_sep$name.mp3',
          status: CuratorStatus.pending,
          addedAt: '2026-12-09',
          stationId: st,
          subGenreId: sub,
        );
    final List<CuratorEntry> pending = <CuratorEntry>[
      e('1', 'baladas', 'En Español', 'Cancion Lenta Uno'),
      e('2', 'ochenteras', 'Disco', 'Cancion Disco Dos'),
      e('3', 'tropical', 'Salsa', 'Cancion Salsa Tres'),
      e('4', 'baladas', 'En Inglés', 'Cancion Lenta Cuatro'),
    ];
    expect(
      stationNewArrivals(
        pending,
        'baladas',
        exists: (String p) => true,
      ).map((String p) => p.split(_sep).last),
      <String>['Cancion Lenta Uno.mp3', 'Cancion Lenta Cuatro.mp3'],
    );
  });
}
