// Dj (Gabriel t673u, 2026-12-08): Automix y Fiesta NUNCA muestran ni dejan en
// la cola canciones nuevas de DESCUBRE; solo Radio puede traerlas.
// Tres caminos por donde se colaban (todos en vibe_hub_provider.dart):
//   A. Radio -> Automix: apagar Radio Descubrimiento (setDiscovery(false))
//      dejaba las nuevas ya puestas en la cola.
//   B. Reingreso "Seguir escuchando" (resumeActive): la cola guardada de la
//      estacion traia nuevas de DESCUBRE.
//   C. Cola restaurada o cambiada de Live DJ con el modo guardado distinto de
//      Radio (dialogo rechazado, sin aviso de reingreso, Fiesta...): un
//      vigilante de la cola las saca.
// Live DJ y curador son falsos; todo en %TEMP% (nunca la biblioteca real).
import 'dart:io';
import 'dart:math';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:gatomix/core/genre_stations.dart';
import 'package:gatomix/providers/curator_provider.dart';
import 'package:gatomix/providers/dj_ui_provider.dart';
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

String _name(String p) => p.split(_s).last;

CuratorEntry _entry(String id, String file) => CuratorEntry(
  id: id,
  title: id,
  genre: 'ochenteras',
  file: file,
  status: CuratorStatus.pending,
  addedAt: '2026-12-08T12:00:00',
  stationId: 'ochenteras',
);

/// Live DJ falso: cola sembrada; dropTracksLive anota y saca de la cola.
class _Live extends LiveDjNotifier {
  _Live(this.seed, this.calls);
  final LiveDjState seed;
  final List<String> calls;

  @override
  LiveDjState build() => seed;

  void setQueue(List<File> q) => state = state.copyWith(queue: q);

  @override
  int dropTracksLive(Iterable<String> paths) {
    final Set<String> drop = paths.toSet();
    calls.add('drop:${drop.map(_name).join(',')}');
    state = state.copyWith(
      queue: <File>[
        for (final File f in state.queue)
          if (!drop.contains(f.path)) f,
      ],
    );
    return drop.length;
  }
}

class _Cur extends CuratorNotifier {
  _Cur(this.seed);
  final List<CuratorEntry> seed;
  @override
  CuratorState build() => CuratorState(entries: seed);
}

void main() {
  late Directory tmp;
  late String root;
  late String descubre;
  late String nuevaA;
  late String nuevaB;
  late String local1;
  late String local2;
  final List<String> calls = <String>[];
  final List<StationPlan> plays = <StationPlan>[];
  final List<List<String>> appended = <List<String>>[];

  setUp(() async {
    tmp = Directory.systemTemp.createTempSync('gmx_nodescubre_');
    root = '${tmp.path}${_s}Music${_s}ReGenial';
    descubre = '${tmp.path}${_s}Music${_s}DESCUBRE';
    for (int i = 0; i < 6; i++) {
      _mp3('$root${_s}80s Ingles${_s}New Wave y Punk${_s}Punk $i.mp3');
    }
    nuevaA = '$descubre${_s}Nueva A.mp3';
    nuevaB = '$descubre${_s}Nueva B.mp3';
    _mp3(nuevaA);
    _mp3(nuevaB);
    local1 = '$root${_s}80s Ingles${_s}New Wave y Punk${_s}Punk 1.mp3';
    local2 = '$root${_s}80s Ingles${_s}New Wave y Punk${_s}Punk 2.mp3';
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
    DjUiNotifier.debugResetColdStart();
    calls.clear();
    plays.clear();
    appended.clear();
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
    debugStationAppend = null;
    debugStationLive = null;
    debugStationFeed = null;
    debugDescubreQueueWatch = false;
    try {
      tmp.deleteSync(recursive: true);
    } catch (_) {}
  });

  void saveMode(DjMode m) {
    expect(writeDjUi(debugDjUiPath, DjUiState(mode: m)), isTrue);
  }

  ProviderContainer make({
    required List<File> queue,
    List<CuratorEntry>? pending,
  }) {
    final ProviderContainer c = ProviderContainer(
      overrides: [
        liveDjProvider.overrideWith(
          () => _Live(LiveDjState(queue: queue), calls),
        ),
        curatorProvider.overrideWith(
          () => _Cur(pending ?? <CuratorEntry>[_entry('a', nuevaA)]),
        ),
      ],
    );
    addTearDown(c.dispose);
    return c;
  }

  List<String> queueNames(ProviderContainer c) => <String>[
    for (final File f in c.read(liveDjProvider).queue) _name(f.path),
  ];

  Future<void> settle() async {
    for (int i = 0; i < 4; i++) {
      await Future<void>.delayed(Duration.zero);
    }
  }

  group('A. Radio -> Automix', () {
    test('al pasar de Radio a Automix salen las nuevas de la cola', () async {
      saveMode(DjMode.radio);
      final ProviderContainer c = make(
        queue: <File>[File(local1), File(nuevaA), File(local2)],
      );
      final VibeHubNotifier hub = c.read(vibeHubProvider.notifier);
      hub.restoreDiscoveryFlag(true);
      expect(c.read(djUiProvider).mode, DjMode.radio);
      await c.read(djUiProvider.notifier).setMode(DjMode.automix);
      expect(c.read(vibeHubProvider).discoveryOn, isFalse);
      expect(calls, <String>['drop:Nueva A.mp3']);
      expect(queueNames(c), <String>['Punk 1.mp3', 'Punk 2.mp3']);
    });

    test('apagar Descubrimiento en Radio no saca nada', () async {
      saveMode(DjMode.radio);
      final ProviderContainer c = make(
        queue: <File>[File(local1), File(nuevaA), File(local2)],
      );
      final VibeHubNotifier hub = c.read(vibeHubProvider.notifier);
      hub.restoreDiscoveryFlag(true);
      await hub.setDiscovery(false);
      expect(calls, isEmpty);
      expect(queueNames(c), contains('Nueva A.mp3'));
    });
  });

  group('B. Seguir escuchando (resumeActive)', () {
    Future<VibeHubNotifier> resume(ProviderContainer c) async {
      debugStationPlay = (StationPlan p) async => plays.add(p);
      debugStationAppend = (List<String> p) async => appended.add(p);
      debugStationLive = () => const StationLive(null, 0, <String>[]);
      debugStationFeed = (String k, StationFeed f, int n) async =>
          const <String>[];
      await GenreSessionDoc(
        active: 'ochenteras',
        stations: <String, GenreSession>{
          'ochenteras': GenreSession(
            subGenresChecked: const <String>['Punk'],
            currentTrackPath: '$root${_s}80s Ingles${_s}New Wave y Punk'
                '${_s}Punk 0.mp3',
            positionMs: 5000,
            remainingQueuePaths: <String>[local1, nuevaA, local2, nuevaB],
          ),
        },
      ).write(debugStationSessionsPath!);
      final VibeHubNotifier hub = c.read(vibeHubProvider.notifier);
      await hub.refresh();
      await hub.resumeActive();
      await Future<void>.delayed(const Duration(milliseconds: 300));
      await hub.stationsSettled;
      return hub;
    }

    test('en Automix la cola guardada no trae la nueva pendiente', () async {
      saveMode(DjMode.automix);
      final ProviderContainer c = make(queue: const <File>[]);
      await resume(c);
      // nuevaB no esta pendiente (ya aceptada): se queda.
      expect(plays.single.queue, <String>[local1, local2, nuevaB]);
    });

    test('en Fiesta tampoco', () async {
      saveMode(DjMode.fiesta);
      final ProviderContainer c = make(queue: const <File>[]);
      await resume(c);
      expect(plays.single.queue, <String>[local1, local2, nuevaB]);
    });

    test('en Radio la cola guardada queda intacta', () async {
      saveMode(DjMode.radio);
      final ProviderContainer c = make(queue: const <File>[]);
      await resume(c);
      expect(plays.single.queue, <String>[local1, nuevaA, local2, nuevaB]);
    });
  });

  group('C. cola restaurada o cambiada fuera de Radio', () {
    setUp(() => debugDescubreQueueWatch = true);

    for (final DjMode m in <DjMode>[DjMode.automix, DjMode.fiesta]) {
      test('${m.name}: la cola restaurada con una nueva la pierde', () async {
        saveMode(m);
        final ProviderContainer c = make(
          queue: <File>[File(local1), File(nuevaA), File(local2)],
        );
        c.read(vibeHubProvider);
        await settle();
        expect(calls, <String>['drop:Nueva A.mp3']);
        expect(queueNames(c), <String>['Punk 1.mp3', 'Punk 2.mp3']);
      });

      test('${m.name}: una nueva que entra despues sale sola, una vez', () async {
        saveMode(m);
        final ProviderContainer c = make(queue: <File>[File(local1)]);
        c.read(vibeHubProvider);
        await settle();
        expect(calls, isEmpty);
        (c.read(liveDjProvider.notifier) as _Live).setQueue(<File>[
          File(local1),
          File(nuevaA),
          File(local2),
        ]);
        await settle();
        expect(calls, <String>['drop:Nueva A.mp3']);
        expect(queueNames(c), <String>['Punk 1.mp3', 'Punk 2.mp3']);
        // Sin lazo: la baja cambia la cola y no vuelve a llamar.
        await settle();
        expect(calls.length, 1);
      });
    }

    test('Radio: las nuevas se quedan en la cola', () async {
      saveMode(DjMode.radio);
      final ProviderContainer c = make(
        queue: <File>[File(local1), File(nuevaA), File(local2)],
      );
      c.read(vibeHubProvider);
      await settle();
      (c.read(liveDjProvider.notifier) as _Live).setQueue(<File>[
        File(nuevaA),
        File(local1),
      ]);
      await settle();
      expect(calls, isEmpty);
      expect(queueNames(c), <String>['Nueva A.mp3', 'Punk 1.mp3']);
    });

    test('solo actua si hay una nueva pendiente en la cola', () async {
      saveMode(DjMode.automix);
      final ProviderContainer c = make(
        queue: <File>[File(local1), File(nuevaB), File(local2)],
      );
      c.read(vibeHubProvider);
      await settle();
      (c.read(liveDjProvider.notifier) as _Live).setQueue(<File>[
        File(local2),
        File(nuevaB),
      ]);
      await settle();
      // nuevaB no esta pendiente (ya aceptada): nunca se llama.
      expect(calls, isEmpty);
    });
  });
}