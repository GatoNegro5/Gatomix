// 3.2.58 (Gabriel pt679u / pt681u): "Mix Juan Gabriel" sonaba en Ochenteras
// porque vive en `80s Espanol/Baladas y Pop`: la carpeta padre dice "80" y
// la subcarpeta de baladas no se separaba (misma estacion exigida). Una
// subcarpeta que dice balada/romant va a Baladas aunque el padre diga 80.
// Todo en %TEMP%: nunca la biblioteca real.
import 'dart:io';
import 'dart:math';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:gatomix/core/genre_stations.dart';
import 'package:gatomix/providers/dj_ui_provider.dart' show debugDjUiPath;
import 'package:gatomix/providers/session_provider.dart';
import 'package:gatomix/providers/vibe_hub_provider.dart';

final String _s = Platform.pathSeparator;

void _mp3(String path) {
  File(path)
    ..createSync(recursive: true)
    ..writeAsBytesSync(List<int>.filled(64, 7));
}

void main() {
  late Directory tmp;
  late String root;

  setUp(() async {
    tmp = Directory.systemTemp.createTempSync('gmx_bal80_');
    root = '${tmp.path}${_s}Music${_s}ReGenial';
    _mp3('$root${_s}80s Espanol${_s}Baladas y Pop${_s}Mix Juan Gabriel.mp3');
    _mp3('$root${_s}80s Espanol${_s}Baladas y Pop${_s}Miguel Bose - Nena.mp3');
    _mp3('$root${_s}80s Espanol${_s}Pop Rock${_s}Hombres G - Voy.mp3');
    _mp3('$root${_s}80s Ingles${_s}Pop 80s${_s}Madonna - Like A Virgin.mp3');
    _mp3('$root${_s}Baladas Espanol${_s}Jose Jose - El Triste.mp3');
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
    debugStationFeed = null;
    try {
      tmp.deleteSync(recursive: true);
    } catch (_) {}
  });

  test('la ruta 80s/Baladas va a Baladas; los padres de los 80 no cambian', () {
    expect(
      stationSubOf('80s Espanol${_s}Baladas y Pop')?.key,
      'baladas',
    );
    expect(
      stationSubOf('80s Espanol/Baladas y Pop')?.value,
      'En Español',
    );
    expect(stationSubOf('80s Ingles/Baladas')?.value, 'En Inglés');
    expect(stationSubOf('80s Espanol')?.key, 'ochenteras');
    expect(stationSubOf('80s Espanol${_s}Pop Rock')?.value, 'Rock');
    expect(stationSubOf('80s Ingles${_s}Pop 80s')?.value, 'Pop');
    // Etiqueta de genero (sin carpeta): como siempre.
    expect(stationSubOf('Balada Español')?.key, 'baladas');
  });

  test('la subcarpeta de baladas se separa de Ochenteras', () async {
    final List<VibeGenre> genres = await scanVibeGenres(root);
    final Map<String, Map<String, int>> split = await scanStationSplit(
      root,
      genres,
    );
    expect(split['80s Espanol']?['80s Espanol${_s}Baladas y Pop'], 2);
    final List<GenreStation> st = groupStations(
      stationLibraryEntries(<MapEntry<String, int>>[
        for (final VibeGenre g in genres)
          MapEntry<String, int>(g.name, g.count),
      ], split),
    );
    final GenreStation och = st.firstWhere(
      (GenreStation s) => s.key == 'ochenteras',
    );
    final GenreStation bal = st.firstWhere(
      (GenreStation s) => s.key == 'baladas',
    );
    expect(och.count, 2);
    expect(bal.count, 3);
  });

  test('Ochenteras > Pop ya no trae Mix Juan Gabriel; Baladas si', () async {
    final ProviderContainer c = ProviderContainer();
    addTearDown(c.dispose);
    final VibeHubNotifier hub = c.read(vibeHubProvider.notifier);
    await hub.refresh();
    final List<String> pop = await hub.stationTracksFor('ochenteras', <String>[
      'Pop',
    ]);
    expect(pop.any((String p) => p.contains('Juan Gabriel')), isFalse);
    expect(pop.any((String p) => p.contains('Madonna')), isTrue);
    final List<String> todo = await hub.stationTracksFor(
      'ochenteras',
      stationAllSubs('ochenteras'),
    );
    expect(todo.any((String p) => p.contains('Baladas y Pop')), isFalse);
    expect(todo.length, 2);
    final List<String> bal = await hub.stationTracksFor('baladas', <String>[
      'En Español',
    ]);
    expect(bal.any((String p) => p.contains('Mix Juan Gabriel')), isTrue);
    expect(bal.length, 3);
  });
}