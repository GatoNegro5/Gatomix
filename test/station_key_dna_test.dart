import 'dart:io';
import 'dart:math';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:gatomix/core/gatomix_store.dart';
import 'package:gatomix/core/genre_stations.dart';
import 'package:gatomix/core/livedj_order.dart' show camelotFromPath;
import 'package:gatomix/core/station_key.dart';
import 'package:gatomix/providers/livedj_provider.dart';
import 'package:gatomix/providers/session_provider.dart';
import 'package:gatomix/providers/vibe_hub_provider.dart';

// Radio y Fiesta (estaciones del Hub) ordenan con la misma tonalidad que
// Automix (stationKeyOf = harmonicKeyOf con indice por carpeta): nombre de
// archivo -> espejo DNA -> .gatomix.json.
// Todo en %TEMP%, sin red, sin audio real, sin tocar ReGenial.

final String _sep = Platform.pathSeparator;

class _Live extends LiveDjNotifier {
  final LiveDjState seed;
  _Live(this.seed);

  @override
  LiveDjState build() => seed;
}

String _src(String rel) =>
    File(rel).readAsStringSync().replaceAll('\r\n', '\n');

void main() {
  late Directory tmp;
  late String root;

  setUp(() {
    tmp = Directory.systemTemp.createTempSync('gmx_keydna_');
    root = '${tmp.path}${_sep}R';
    Directory(root).createSync(recursive: true);
    final String state = '${tmp.path}${_sep}state.json';
    debugVibeRootOverride = root;
    debugVibeStatePath = state;
    debugVibeHubStatePath = state;
    debugStationSessionsPath = '${tmp.path}${_sep}sessions.json';
    debugTrackGenreIndexPath = '${tmp.path}$_sep$kTrackGenreIndexName';
    debugStationFeed = (String k, StationFeed f, int n) async =>
        const <String>[];
  });

  tearDown(() {
    debugVibeRootOverride = null;
    debugVibeStatePath = null;
    debugVibeHubStatePath = null;
    debugStationSessionsPath = null;
    debugTrackGenreIndexPath = null;
    debugStationRng = null;
    debugStationPlay = null;
    debugStationFeed = null;
    debugStationCollect = null;
    debugForgetTrackDnaMemory();
    try {
      tmp.deleteSync(recursive: true);
    } catch (_) {}
  });

  String mk(String name) {
    final File f = File('$root${_sep}Salsa$_sep$name');
    f.parent.createSync(recursive: true);
    f.writeAsBytesSync(List<int>.filled(32, 1));
    return f.path;
  }

  test('stationKeyOf: nombre manda, luego el DNA; sin clave en el nombre '
      'lee el Camelot del espejo', () async {
    final String named = mk('Artista Uno - Tema 8A.mp3');
    final String dnaOnly = mk('Artista Dos - Tema.mp3');
    final String both = mk('Artista Tres - Tema 5B.mp3');
    await saveTrackDna(dnaOnly, const TrackDnaEntry(camelot: '9A'));
    await saveTrackDna(both, const TrackDnaEntry(camelot: '2A'));
    expect(camelotFromPath(dnaOnly), isNull);
    expect(stationKeyOf(named), '8A');
    expect(stationKeyOf(dnaOnly), '9A');
    expect(stationKeyOf(both), '5B');
  });

  test('Hub playStation (v3.2.44): pistas sin clave en el nombre no se '
      'agrupan por el Camelot del DNA (camelotFromPath)',
      () async {
    // 12 pistas a 120 BPM, nombres que alternan en orden alfabetico entre
    // dos tonalidades lejanas (8A y 3B) y SIN clave en el nombre.
    final List<String> tracks = <String>[];
    final Map<String, String> dna = <String, String>{};
    for (int i = 0; i < 12; i++) {
      final String p = mk(
        'Artista ${i.toString().padLeft(2, '0')} - Tema $i (120 BPM).mp3',
      );
      tracks.add(p);
      dna[p] = i.isEven ? '8A' : '3B';
    }
    for (final MapEntry<String, String> e in dna.entries) {
      await saveTrackDna(e.key, TrackDnaEntry(camelot: e.value));
    }
    for (final String p in tracks) {
      expect(camelotFromPath(p), isNull, reason: p);
      expect(stationKeyOf(p), dna[p], reason: p);
    }
    debugStationCollect = (List<String> subs) async => tracks;
    final List<StationPlan> plans = <StationPlan>[];
    debugStationPlay = (StationPlan p) async => plans.add(p);
    int worst = 0;
    int total = 0;
    for (int seed = 0; seed < 6; seed++) {
      debugStationRng = Random(seed);
      final ProviderContainer c = ProviderContainer(
        overrides: [liveDjProvider.overrideWith(() => _Live(LiveDjState()))],
      );
      final VibeHubNotifier hub = c.read(vibeHubProvider.notifier);
      expect(await hub.playStation('tropical', <String>['Salsa']), 12);
      await hub.stationsSettled;
      final StationPlan plan = plans.last;
      final List<String> order = <String>[plan.currentTrackPath!, ...plan.queue];
      expect(order.length, 12);
      int changes = 0;
      for (int i = 1; i < order.length; i++) {
        if (dna[order[i - 1]] != dna[order[i]]) changes++;
      }
      worst = max(worst, changes);
      total += changes;
      c.dispose();
      // Cada corrida parte sin sesion guardada.
      final File sess = File('${tmp.path}${_sep}sessions.json');
      if (sess.existsSync()) sess.deleteSync();
    }
    // v3.2.83 (580ab3c, colas de v3.2.44): planStation ordena con
    // camelotFromPath (solo la clave del nombre), no con stationKeyOf, asi
    // que el Camelot guardado en el DNA no agrupa la cola: la peor corrida
    // da 6 cambios (medido), mas que el <= 4 de cuando se usaba el DNA.
    // Sin clave sigue alternando casi en cada paso (~11).
    expect(worst, greaterThan(4), reason: 'peor corrida $worst');
    expect(worst, lessThan(11), reason: 'peor corrida $worst');
    expect(total, greaterThan(6 * 3), reason: 'cambios totales $total');
  });

  test('Hub (v3.2.83/v3.2.44): planStation usa camelotFromPath', () {
    final String s = _src('lib/providers/vibe_hub_provider.dart');
    // 5 usos: los de v3.2.44 mas los de ba560be (energia primero) y d3c6fe4.
    expect('keyOf: camelotFromPath,'.allMatches(s).length, 5);
  });
}