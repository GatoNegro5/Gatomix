// DIF-91 t792u/t793u (Gabriel 2026-12-16): lo de RADIO no aplica a Automix
// ni a Fiesta: fuera de Radio el relleno de estacion sigue como antes de
// 64b2b0d (al agotarse entran la estacion completa y la biblioteca).
// DIF-91 (Gabriel 2026-12-16 11:18, Android, Dj > Radio · Rock): "llega un
// momento ... se acaba la cola de Rock ... y empezo a ponerme de todo 80s,
// salsa, actualidad". Escucha larga de la estacion Rock con pocas canciones
// de Rock (menos que dos rellenos) y mucha musica de otros generos. La Radio
// solo puede sonar Rock: al agotarse lo recicla, nunca cambia de genero. El
// rotulo de la pantalla sigue diciendo Rock. Live DJ falso (cola en memoria)
// como radio_no_repite_test. Todo en %TEMP%.
import 'dart:io';
import 'dart:math';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:gatomix/core/genre_stations.dart';
import 'package:gatomix/providers/dj_ui_provider.dart' show DjMode, DjUiState, debugDjUiPath, writeDjUi;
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
}

void main() {
  late Directory tmp;
  late String root;
  late _FakeLive live;

  void wire() {
    debugStationPlay = (StationPlan p) async {
      final String? cur = live.current;
      if (cur != null) {
        live.queue = <String>[
          if (p.currentTrackPath != null && p.currentTrackPath != cur)
            p.currentTrackPath!,
          ...p.queue.where((String x) => x != cur),
        ];
        return;
      }
      live.current = p.currentTrackPath;
      live.queue = List<String>.from(p.queue);
      if (live.current != null) live.heard.add(live.current!);
    };
    debugStationLive = () => StationLive(live.current, 0, live.queue);
    debugStationAppend = (List<String> p) async {
      live.batches.add(List<String>.from(p));
      live.queue.addAll(p);
    };
    debugStationFeed = (String k, StationFeed f, int n) async =>
        const <String>[];
  }

  Future<void> advance(VibeHubNotifier hub, int n) async {
    for (int i = 0; i < n; i++) {
      if (live.queue.isEmpty) return;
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
    tmp = Directory.systemTemp.createTempSync('gmx_dif91_rock_');
    root = '${tmp.path}${_s}Music${_s}ReGenial';
    for (int i = 0; i < 7; i++) {
      _mp3('$root${_s}Rock Ingles${_s}Metal Alternativo${_s}RockIng $i.mp3');
      _mp3('$root${_s}Rock Espanol${_s}Rock Clasico${_s}RockEsp $i.mp3');
    }
    for (int i = 0; i < 30; i++) {
      _mp3('$root${_s}80s Ingles${_s}Pop 80s${_s}Ochentera $i.mp3');
      _mp3('$root${_s}Salsa${_s}Salsa Brava${_s}Salsa $i.mp3');
      _mp3('$root${_s}Actualidad Espanol${_s}Pop Latino${_s}Nueva $i.mp3');
    }
    debugVibeRootOverride = root;
    debugTrackGenreIndexPath = '${tmp.path}${_s}idx.json';
    debugVibeHubStatePath = '${tmp.path}${_s}automix_state.json';
    debugStationSessionsPath = '${tmp.path}${_s}sessions.json';
    debugFolderListenPath = '${tmp.path}${_s}folder_listen.json';
    debugDjUiPath = '${tmp.path}${_s}_dj_ui.json';
    final List<VibeGenre> genres = await scanVibeGenres(root);
    debugVibeHubScan = (String r) async => genres;
    debugStationSplit = await scanStationSplit(root, genres);
    debugStationRng = Random(91);
    // Modo Radio guardado (DIF-91 solo aplica en Radio).
    live = _FakeLive();
    wire();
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
    debugStationPlay = null;
    debugStationLive = null;
    debugStationAppend = null;
    debugStationFeed = null;
    try {
      tmp.deleteSync(recursive: true);
    } catch (_) {}
  });

  bool isRock(String p) => p.contains('${_s}Rock ');

  // Gabriel 2026-12-24 20:46: en Automix, al agotarse la estacion se rearma
  // el MISMO genero con otro shuffle; nunca otros generos, nunca para y sin
  // aviso de fin de cola.
  test('automix: al agotarse la estacion se rearma el mismo genero con otro '
      'shuffle, sin otros generos, sin parar y sin aviso',
      () async {
    writeDjUi(debugDjUiPath, const DjUiState(mode: DjMode.automix));
    final ProviderContainer c = ProviderContainer();
    addTearDown(c.dispose);
    final VibeHubNotifier hub = c.read(vibeHubProvider.notifier);
    await hub.refresh();
    await hub.playStation('rock', stationAllSubs('rock'));
    await hub.stationsSettled;
    await advance(hub, 45);
    final Iterable<String> otros = <String>[...live.heard, ...live.queue]
        .where((String p) => !isRock(p));
    expect(otros, isEmpty, reason: 'Automix nunca mete otros generos');
    expect(live.heard.length, greaterThan(14),
        reason: 'se rearma el mismo genero: nunca para');
    expect(live.batches, isNotEmpty);
    expect(c.read(vibeHubProvider).automixEnd, isNull,
        reason: 'sin aviso de fin de cola');
  });

  // Fiesta queda intacta (sin cambio).
  test('fiesta: el relleno de estacion sigue como antes (sin cambio)',
      () async {
    writeDjUi(debugDjUiPath, const DjUiState(mode: DjMode.fiesta));
    final ProviderContainer c = ProviderContainer();
    addTearDown(c.dispose);
    final VibeHubNotifier hub = c.read(vibeHubProvider.notifier);
    await hub.refresh();
    await hub.playStation('rock', stationAllSubs('rock'));
    await hub.stationsSettled;
    await advance(hub, 45);
    final Iterable<String> otros = <String>[...live.heard, ...live.queue]
        .where((String p) => !isRock(p));
    expect(otros, isNotEmpty,
        reason: 'fuera de Radio y Automix el comportamiento anterior no cambia');
  });
}
