// DIF-87 (Gabriel 2026-12-10): "Fiesta: genero x genero, bloques de maximo
// 8". Prueba de la cola REAL del Modo Fiesta: VibeHubNotifier.playStation
// con Fiesta encendida -> _playFiesta -> LiveDj.playSet (capturado). Genero
// de cada pista: 1) subcarpeta, 2) ID3 (TrackTags.debugGenre aqui, Rust en
// la app), 3) artista conocido; sin genero -> 'Otros'. Mix largos aparte.
// Todo en %TEMP% (nunca ReGenial), sin Rust ni red.
import 'dart:io';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:gatomix/core/fiesta_dance.dart';
import 'package:gatomix/core/fiesta_dance_store.dart';
import 'package:gatomix/core/folder_sets.dart';
import 'package:gatomix/core/genre_stations.dart';
import 'package:gatomix/core/library_guard.dart';
import 'package:gatomix/core/persistent_lists.dart';
import 'package:gatomix/providers/dj_ui_provider.dart';
import 'package:gatomix/providers/livedj_provider.dart';
import 'package:gatomix/providers/session_provider.dart';
import 'package:gatomix/providers/vibe_hub_provider.dart';
import 'package:gatomix/services/track_tags.dart';

final String _s = Platform.pathSeparator;

class _SetLive extends LiveDjNotifier {
  final List<TrackSet> sets = <TrackSet>[];
  @override
  LiveDjState build() => LiveDjState();
  @override
  Future<bool> playSet(
    TrackSet set, {
    required Future<TrackSet> Function(List<String> exclude) next,
    String? activeKey,
    int positionMs = 0,
  }) async {
    sets.add(set);
    return true;
  }
}

String _name(String p) => p.split(_s).last;

// Genero que espera Gabriel de cada cancion de prueba.
String _genre(String p) {
  final String n = _name(p);
  if (n.startsWith('Mega Mix')) return kFiestaLongMixSub;
  if (n.startsWith('Sin Tag')) return kFiestaUnknownSub;
  return n.split(' ').first;
}

void _expectBlocks(List<String> q) {
  final List<String> gs = q.map(_genre).toList();
  int i = 0;
  while (i < gs.length) {
    int j = i;
    while (j < gs.length && gs[j] == gs[i]) {
      j++;
    }
    final int run = j - i;
    final List<String> rest = gs.sublist(j);
    expect(
      run <= kFiestaBlockSize || rest.every((String g) => g == gs[i]),
      isTrue,
      reason: 'mas de 8 de ${gs[i]} seguidas: $gs',
    );
    if (gs[i] != kFiestaLongMixSub && run < kFiestaBlockSize) {
      expect(
        rest.contains(gs[i]),
        isFalse,
        reason: 'cambio de genero antes de cerrar el bloque de ${gs[i]}: $gs',
      );
    }
    i = j;
  }
}

void main() {
  late Directory tmp;
  late String root;

  void song(String dir, String n, {int bytes = 64}) {
    final File f = File('$root$_s$dir$_s$n.mp3')..createSync(recursive: true);
    final RandomAccessFile r = f.openSync(mode: FileMode.write);
    r.truncateSync(bytes);
    r.closeSync();
  }

  setUp(() async {
    tmp = Directory.systemTemp.createTempSync('gmx_fiesta_blocks_');
    root = '${tmp.path}${_s}Music${_s}ReGenial';
    // Estacion Fiesta MIX (carpeta Hora Loca): generos mezclados sin
    // subcarpeta; el genero sale de la etiqueta ID3.
    for (int i = 1; i <= 10; i++) {
      song('Hora Loca', 'Salsa $i');
    }
    for (int i = 1; i <= 9; i++) {
      song('Hora Loca', 'Merengue $i');
    }
    for (int i = 1; i <= 3; i++) {
      song('Hora Loca', 'Reggaeton $i');
    }
    song('Hora Loca', 'Tag Rock 1');
    song('Hora Loca', 'Sin Tag 1');
    song('Hora Loca', 'Sin Tag 2');
    song('Hora Loca', 'Mega Mix 1', bytes: 31 * 1024 * 1024);
    song('Hora Loca', 'Mega Mix 2', bytes: 31 * 1024 * 1024);
    // Tropical: el genero sale de la subcarpeta (gana a la etiqueta).
    for (int i = 1; i <= 12; i++) {
      song('Salsa', 'Salsa T$i');
    }
    for (int i = 1; i <= 3; i++) {
      song('Cumbias', 'Cumbia T$i');
    }
    TrackTags.debugGenre = (String p) {
      final String n = _name(p);
      if (n.startsWith('Salsa T')) return 'Merengue'; // carpeta manda
      if (n.startsWith('Salsa')) return 'salsa ';
      if (n.startsWith('Merengue')) return 'MERENGUE';
      if (n.startsWith('Reggaeton')) return '(16)Reggaeton';
      if (n.startsWith('Tag Rock')) return 'Rock Español';
      return n.startsWith('Sin Tag') ? 'Other' : null;
    };
    debugLibraryCacheRoot = '${tmp.path}${_s}folder_cache';
    debugPersistentListsPath = '${tmp.path}${_s}lists.json';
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
    debugFiestaInputs = (String p) => DanceInputs(
      pulse: const DancePulse(clarity: 0.9, onsetRate: 3.5, tempo: 160),
      beatDensity: 0.4,
      rms: 0.7,
      energyRaw: 0.5,
      bpm: 160,
      prob: 0.9,
    );
  });

  tearDown(() {
    TrackTags.debugGenre = null;
    debugLibraryCacheRoot = null;
    debugPersistentListsPath = null;
    debugFiestaInputs = null;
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
    try {
      tmp.deleteSync(recursive: true);
    } catch (_) {}
  });

  Future<List<String>> fiestaQueue(String key, FiestaDanceMode mode) async {
    final ProviderContainer c = ProviderContainer(
      overrides: [liveDjProvider.overrideWith(_SetLive.new)],
    );
    addTearDown(c.dispose);
    final _SetLive dj = c.read(liveDjProvider.notifier) as _SetLive;
    final VibeHubNotifier hub = c.read(vibeHubProvider.notifier);
    await hub.refresh();
    await hub.setFiestaMode(true);
    await hub.setFiestaDance(mode);
    await hub.playStation(key, stationAllSubs(key));
    expect(dj.sets, isNotEmpty, reason: hub.state.message);
    return dj.sets.last.paths;
  }

  for (final FiestaDanceMode mode in <FiestaDanceMode>[
    FiestaDanceMode.auto,
    FiestaDanceMode.todas,
  ]) {
    test('Fiesta MIX (${mode.name}): bloques por genero ID3 de maximo 8, '
        'sin genero -> Otros, mix largos de a uno', () async {
      final List<String> q = await fiestaQueue('fiesta', mode);
      // 'Tag Rock 1' (ID3 Rock Español) no entra a Fiesta.
      expect(q.length, 26, reason: '${q.map(_name).toList()}');
      expect(q.where((String p) => _name(p).startsWith('Tag Rock')), isEmpty);
      _expectBlocks(q);
      expect(q.take(8).map(_genre).toSet(), <String>{'Salsa'});
    });
  }

  test('Fiesta Tropical: el genero de la subcarpeta manda sobre el ID3',
      () async {
    final List<String> q = await fiestaQueue('tropical', FiestaDanceMode.todas);
    expect(q.length, 15);
    _expectBlocks(q);
    expect(q.take(8).every((String p) => _name(p).startsWith('Salsa T')),
        isTrue, reason: '${q.map(_name).toList()}');
  });
}