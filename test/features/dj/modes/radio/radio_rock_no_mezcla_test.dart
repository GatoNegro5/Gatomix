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
import 'package:gatomix/features/dj/modes/radio/logic/radio_up_next.dart';
import 'package:gatomix/providers/dj_ui_provider.dart' show DjMode, DjUiState, debugDjUiPath, writeDjUi;
import 'package:gatomix/providers/livedj_provider.dart';
import 'package:gatomix/providers/session_provider.dart';
import 'package:gatomix/providers/vibe_hub_provider.dart';
import 'package:gatomix/ui/workspaces/livedj_spotify_panel.dart'
    show spotifyStationBadge;

final String _s = Platform.pathSeparator;

void _mp3(String path) {
  File(path)
    ..createSync(recursive: true)
    ..writeAsBytesSync(List<int>.filled(64, 7));
}

/// Live DJ falso solo para las nuevas de internet (interleaveDiscovery).
class _Live extends LiveDjNotifier {
  _Live(this.inserted);
  final List<String> inserted;
  @override
  LiveDjState build() => LiveDjState();
  @override
  int interleaveDiscovery(List<File> files, {int every = 3}) {
    inserted.addAll(files.map((File f) => f.path));
    return files.length;
  }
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
    writeDjUi(debugDjUiPath, const DjUiState(mode: DjMode.radio));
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

  test('Radio · Rock agotada: recicla Rock y nunca mete otros generos', () async {
    final ProviderContainer c = ProviderContainer();
    addTearDown(c.dispose);
    final VibeHubNotifier hub = c.read(vibeHubProvider.notifier);
    await hub.refresh();
    await hub.playStation('rock', stationAllSubs('rock'));
    await hub.stationsSettled;
    // 14 de Rock: 45 cambios = mas de tres vueltas completas.
    await advance(hub, 45);
    expect(live.heard.length, greaterThan(40));
    final List<String> otros = <String>[
      for (final String p in <String>[...live.heard, ...live.queue])
        if (!isRock(p)) p.split(_s).last,
    ];
    expect(otros, isEmpty, reason: 'sonaron fuera de Rock: $otros');
    // Cada cola rearmada al agotarse: 100 % Rock, nunca 1 de cada genero.
    expect(live.batches.length, greaterThanOrEqualTo(3));
    for (final List<String> b in live.batches) {
      expect(b.where((String p) => !isRock(p)), isEmpty, reason: '$b');
    }
    // Al reciclar no repite la misma seguida.
    for (int i = 1; i < live.heard.length; i++) {
      expect(live.heard[i], isNot(live.heard[i - 1]));
    }
    // La pantalla sigue diciendo Rock.
    final String? station = c.read(vibeHubProvider).activeStation;
    expect(station, 'rock');
    expect(radioGenreTitle(spotifyStationBadge(station)), 'Rock');
  });

  test('cabecera A continuacion: genero real, nunca "todas de tu biblioteca"',
      () {
    final String rock = radioQueueSummary(
      total: 7,
      internet: 0,
      genre: radioGenreTitle(spotifyStationBadge('rock')),
    );
    expect(rock, '7 canciones · Rock');
    expect(radioQueueSummary(total: 7, internet: 0), '7 canciones');
    expect(radioQueueSummary(total: 7, internet: 0, genre: ''), '7 canciones');
    expect(
      radioQueueSummary(total: 20, internet: 3, genre: 'Rock'),
      '20 canciones · Rock · 3 nuevas de internet',
    );
    for (final String t in <String>[
      rock,
      radioQueueSummary(total: 1, internet: 0),
      radioQueueSummary(total: 5, internet: 2),
    ]) {
      expect(t.contains('biblioteca'), isFalse, reason: t);
      expect(t.contains('todas'), isFalse, reason: t);
      expect(t.contains('todos'), isFalse, reason: t);
    }
  });

  // t790u (Gabriel 11:30): con 2 generos activos la cola sale SOLO de esos
  // dos (mezclados entre si), tambien al rearmarse; nada del resto.
  test('2 generos activos (Heavy Metal + Grunge): agotados, sigue solo en esos',
      () async {
    for (int i = 0; i < 30; i++) {
      _mp3('$root${_s}Rock Espanol${_s}Rock Clasico${_s}Otro Rock $i.mp3');
    }
    for (int i = 0; i < 6; i++) {
      _mp3('$root${_s}Rock Ingles${_s}Grunge${_s}Grunge $i.mp3');
    }
    final List<VibeGenre> genres = await scanVibeGenres(root);
    debugVibeHubScan = (String r) async => genres;
    debugStationSplit = await scanStationSplit(root, genres);
    final ProviderContainer c = ProviderContainer();
    addTearDown(c.dispose);
    final VibeHubNotifier hub = c.read(vibeHubProvider.notifier);
    await hub.refresh();
    await hub.playStation('rock', <String>['Heavy Metal', 'Grunge']);
    await hub.stationsSettled;
    await advance(hub, 45);
    bool inTwo(String p) =>
        p.contains('${_s}Metal Alternativo$_s') || p.contains('${_s}Grunge$_s');
    expect(live.heard.length, greaterThan(40));
    final List<String> fuera = <String>[
      for (final String p in <String>[...live.heard, ...live.queue])
        if (!inTwo(p)) p.split(_s).last,
    ];
    expect(fuera, isEmpty, reason: 'fuera de los 2 generos: $fuera');
    expect(live.heard.any((String p) => p.contains('Grunge')), isTrue);
    expect(live.heard.any((String p) => p.contains('Metal Alternativo')),
        isTrue);
  });

  test('internet encendido: las nuevas entran a la cola y son del genero',
      () async {
    final List<String> inserted = <String>[];
    final List<String> asked = <String>[];
    final String inbox = '${tmp.path}${_s}Music${_s}DESCUBRE';
    int n = 0;
    debugStationFeed = (String k, StationFeed f, int count) async {
      asked.add(k);
      return <String>[
        for (int i = 0; i < 2; i++)
          () {
            final String p = '$inbox${_s}Rock Nueva ${n++}.mp3';
            _mp3(p);
            return p;
          }(),
      ];
    };
    final ProviderContainer c = ProviderContainer(
      overrides: [liveDjProvider.overrideWith(() => _Live(inserted))],
    );
    addTearDown(c.dispose);
    final VibeHubNotifier hub = c.read(vibeHubProvider.notifier);
    await hub.refresh();
    hub.restoreDiscoveryFlag(true);
    await hub.playStation('rock', stationAllSubs('rock'));
    await hub.stationsSettled;
    for (int r = 0; r < 4; r++) {
      await advance(hub, 10);
      await hub.pumpDiscovery();
      await hub.stationsSettled;
    }
    expect(inserted, isNotEmpty, reason: 'con internet deben entrar nuevas');
    expect(asked.toSet(), <String>{'rock'});
    expect(inserted.where((String p) => !isRock(p)), isEmpty);
    final List<String> otros = <String>[
      for (final String p in <String>[...live.heard, ...live.queue])
        if (!isRock(p)) p.split(_s).last,
    ];
    expect(otros, isEmpty, reason: 'fuera de Rock: $otros');
  });
}
