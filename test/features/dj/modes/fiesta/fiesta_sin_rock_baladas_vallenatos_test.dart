// Gabriel 2026-12-10: "Si escojo Fiesta, no pueden estar Rock, baladas ni
// vallenatos, y tampoco canciones lentas". Prueba de la cola REAL de Fiesta:
// VibeHubNotifier.playStation con Fiesta encendida y la salida que va a la
// cola (debugFiestaGroups = lo que recibe _playFiesta), con canciones de
// prueba de esos generos y lentas. Ademas los temas que ve el telefono.
// Todo en %TEMP% (nunca ReGenial), sin Rust ni red.
import 'dart:io';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:gatomix/core/fiesta_dance.dart';
import 'package:gatomix/core/fiesta_dance_store.dart';
import 'package:gatomix/core/genre_stations.dart';
import 'package:gatomix/core/library_guard.dart';
import 'package:gatomix/features/dj/modes/fiesta/logic/fiesta_themes.dart';
import 'package:gatomix/providers/dj_ui_provider.dart';
import 'package:gatomix/providers/livedj_provider.dart';
import 'package:gatomix/providers/session_provider.dart';
import 'package:gatomix/providers/vibe_hub_provider.dart';

final String _s = Platform.pathSeparator;

class _IdleLive extends LiveDjNotifier {
  @override
  LiveDjState build() => LiveDjState();
}

const Map<String, List<String>> _lib = <String, List<String>>{
  'Salsa': <String>['Salsa 1', 'Salsa 2', 'Salsa Lenta 3'],
  'Cumbias': <String>['Cumbia 1', 'Cumbia 2'],
  'Vallenatos': <String>['Vallenato 1', 'Vallenato 2'],
  'Rock Ingles': <String>['Rock 1', 'Rock 2'],
  'Baladas Español': <String>['Balada 1', 'Balada 2'],
  // Estacion Fiesta MIX (captura de Gabriel: AC/DC y Led Zeppelin ahi).
  'Hora Loca': <String>[
    'Hora Loca 1',
    'Hora Loca 2',
    'AC DC - Highway To Hell',
    'Led Zeppelin - Immigrant Song',
  ],
};

void main() {
  late Directory tmp;
  late String root;

  setUp(() async {
    tmp = Directory.systemTemp.createTempSync('gmx_fiesta_party_');
    root = '${tmp.path}${_s}Music${_s}ReGenial';
    _lib.forEach((String dir, List<String> songs) {
      for (final String n in songs) {
        File('$root$_s$dir$_s$n.mp3')
          ..createSync(recursive: true)
          ..writeAsBytesSync(List<int>.filled(64, 7));
      }
    });
    debugLibraryCacheRoot = '${tmp.path}${_s}folder_cache';
    FiestaMarks.debugReset();
    FiestaPulseCache.debugReset();
    debugVibeRootOverride = root;
    debugTrackGenreIndexPath = '${tmp.path}${_s}idx.json';
    debugVibeHubStatePath = '${tmp.path}${_s}automix_state.json';
    debugStationSessionsPath = '${tmp.path}${_s}sessions.json';
    debugFolderListenPath = '${tmp.path}${_s}folder_listen.json';
    debugDjUiPath = '${tmp.path}${_s}_dj_ui.json';
    final List<VibeGenre> genres = await scanVibeGenres(root);
    debugVibeHubScan = (String r) async => genres;
    debugStationSplit = await scanStationSplit(root, genres);
    debugStationPlay = (StationPlan p) async {};
    // Todo "bailable" por puntaje salvo la lenta (prob baja): asi se ve que
    // el genero solo ya basta para dejar fuera Rock, Baladas y Vallenatos.
    debugFiestaInputs = (String p) => DanceInputs(
      pulse: const DancePulse(clarity: 0.9, onsetRate: 3.5, tempo: 160),
      beatDensity: 0.4,
      rms: 0.7,
      energyRaw: p.contains('Lenta') ? 0.20 : 0.50,
      bpm: p.contains('Lenta') ? 70 : 160,
      prob: p.contains('Lenta') ? 0.20 : 0.90,
    );
  });

  tearDown(() {
    debugLibraryCacheRoot = null;
    debugFiestaInputs = null;
    debugFiestaMarks = null;
    debugFiestaGroups = null;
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
    debugStationPlay = null;
    try {
      tmp.deleteSync(recursive: true);
    } catch (_) {}
  });

  Future<List<String>> fiestaQueue(
    VibeHubNotifier hub,
    List<Map<String, List<String>>> seen,
    String key,
  ) async {
    seen.clear();
    await hub.playStation(key, stationAllSubs(key));
    return <String>[
      for (final Map<String, List<String>> m in seen)
        for (final List<String> g in m.values)
          for (final String p in g) p.split(_s).last,
    ]..sort();
  }

  bool offParty(String n) =>
      n.startsWith('Rock') ||
      n.startsWith('Balada') ||
      n.startsWith('Vallenato') ||
      n.contains('Lenta');

  for (final FiestaDanceMode mode in FiestaDanceMode.values) {
    test('Fiesta ${mode.name}: ni Rock, ni Baladas, ni Vallenatos, ni '
        'lentas en la cola', () async {
      final List<Map<String, List<String>>> seen =
          <Map<String, List<String>>>[];
      debugFiestaGroups = seen.add;
      // La lenta marcada con el boton Lenta (nunca); TODO lo demas marcado
      // Bailable (siempre), tambien Rock, Baladas y Vallenatos: aun asi no
      // entran (la puerta de genero gana a la marca). Manual = solo marcadas.
      debugFiestaMarks = (String p) =>
          p.contains('Lenta') ? FiestaMark.never : FiestaMark.always;
      final ProviderContainer c = ProviderContainer(
        overrides: [liveDjProvider.overrideWith(_IdleLive.new)],
      );
      addTearDown(c.dispose);
      final VibeHubNotifier hub = c.read(vibeHubProvider.notifier);
      await hub.refresh();
      await hub.setFiestaMode(true);
      await hub.setFiestaDance(mode);
      final List<String> tropical = await fiestaQueue(hub, seen, 'tropical');
      expect(tropical, containsAll(<String>['Salsa 1.mp3', 'Cumbia 1.mp3']));
      expect(tropical.where(offParty), isEmpty, reason: 'tropical: $tropical');
      for (final String key in <String>['rock', 'baladas']) {
        final List<String> q = await fiestaQueue(hub, seen, key);
        expect(q, isEmpty, reason: '$key en Fiesta: $q');
      }
    });
  }

  test('Automix con la estacion Fiesta MIX: sin el Rock que se colo', () async {
    final List<StationPlan> plans = <StationPlan>[];
    debugStationPlay = (StationPlan p) async => plans.add(p);
    final ProviderContainer c = ProviderContainer(
      overrides: [liveDjProvider.overrideWith(_IdleLive.new)],
    );
    addTearDown(c.dispose);
    final VibeHubNotifier hub = c.read(vibeHubProvider.notifier);
    await hub.refresh();
    expect(hub.state.fiestaMode, isFalse);
    await hub.playStation('fiesta', stationAllSubs('fiesta'));
    final List<String> names = <String>[
      for (final StationPlan p in plans)
        for (final String x in <String>[?p.currentTrackPath, ...p.queue])
          x.split(_s).last,
    ]..sort();
    expect(names, <String>['Hora Loca 1.mp3', 'Hora Loca 2.mp3']);
  });

  test('temas de Fiesta: sin Rock, Baladas, Vallenatos ni lentos', () {
    final List<FiestaTheme> th = fiestaThemes(<FiestaStationInfo>[
      for (final String k in <String>['tropical', 'rock', 'baladas'])
        FiestaStationInfo(
          key: k,
          title: stationTitleOf(k),
          subGenres: stationAllSubs(k),
          subCounts: <String, int>{for (final String g in stationAllSubs(k)) g: 20},
        ),
    ]);
    final List<String> ids = <String>[for (final FiestaTheme t in th) t.id];
    expect(ids, contains('tropical|Salsa'));
    expect(ids.where((String i) => i.startsWith('rock|')), isEmpty);
    expect(ids.where((String i) => i.startsWith('baladas|')), isEmpty);
    expect(ids, isNot(contains('tropical|Vallenatos')));
  });
}