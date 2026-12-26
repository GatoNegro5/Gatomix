// 2026-12-09 (Gabriel pt691u): "Por carpeta solo en Automix y Fiesta: Las
// colas se arman una sola vez si es posible solo las carpetas Madre Ejm
// Actualidad Español y debe incluir todas las subcarpetas con visto o con x
// se excluyen las subcarpetas pero si aplasto Musica del Momento cambia a la
// carpeta diferente y nunca se rearman sino al acabarse las colas
// completamente de ambas". Hub (playMotherFolder / toggleMotherSub /
// noteFolderPlayback) y vistas de escritorio y Android. Todo en %TEMP%.
import 'dart:io';
import 'dart:math';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:gatomix/core/folder_cards.dart';
import 'package:gatomix/core/folder_sets.dart';
import 'package:gatomix/core/genre_stations.dart';
import 'package:gatomix/core/persistent_lists.dart';
import 'package:gatomix/core/radio_listen.dart';
import 'package:gatomix/providers/dj_ui_provider.dart';
import 'package:gatomix/providers/session_provider.dart';
import 'package:gatomix/providers/vibe_hub_provider.dart';
import 'package:gatomix/ui/folder_listen_view.dart';

final String _s = Platform.pathSeparator;

void _mp3(String path) {
  File(path)
    ..createSync(recursive: true)
    ..writeAsBytesSync(List<int>.filled(64, 7));
}

List<String> _all(StationPlan p) => <String>[
  if (p.currentTrackPath != null) p.currentTrackPath!,
  ...p.queue,
];

class _Ui extends DjUiNotifier {
  _Ui(this.mode);
  final DjMode mode;
  @override
  DjUiState build() => DjUiState(mode: mode);
}

void main() {
  late Directory tmp;
  late String root;
  late String actualidad;
  late String momento;
  final List<StationPlan> folderPlays = <StationPlan>[];
  final List<List<String>> appended = <List<String>>[];
  StationLive live = const StationLive(null, 0, <String>[]);

  setUp(() {
    tmp = Directory.systemTemp.createTempSync('gmx_madre_');
    root = '${tmp.path}${_s}ReGenial';
    actualidad = '$root${_s}Actualidad Espanol';
    momento = '$root${_s}Musica del Momento';
    for (int i = 0; i < 6; i++) {
      _mp3('$actualidad${_s}Pop${_s}Pop $i.mp3');
    }
    for (int i = 0; i < 4; i++) {
      _mp3('$actualidad${_s}Reggaeton${_s}Reggaeton $i.mp3');
    }
    for (int i = 0; i < 2; i++) {
      _mp3('$actualidad${_s}Viejas${_s}Clasicos${_s}Clasico $i.mp3');
    }
    _mp3('$actualidad${_s}Suelta.mp3');
    for (int i = 0; i < 5; i++) {
      _mp3('$momento${_s}Top${_s}Top $i.mp3');
    }
    for (int i = 0; i < 3; i++) {
      _mp3('$momento${_s}Virales${_s}Viral $i.mp3');
    }
    PersistentListsStore.debugForgetAll();
    debugFolderCardsRoot = tmp.path;
    debugVibeRootOverride = root;
    debugVibeHubScan = (String r) async => const <VibeGenre>[];
    debugTrackGenreIndexPath = '${tmp.path}${_s}idx.json';
    debugVibeHubStatePath = '${tmp.path}${_s}automix_state.json';
    debugStationSessionsPath = '${tmp.path}${_s}sessions.json';
    debugFolderListenPath = '${tmp.path}${_s}folder_listen.json';
    debugDjUiPath = '${tmp.path}${_s}_dj_ui.json';
    debugStationRng = Random(7);
    folderPlays.clear();
    appended.clear();
    live = const StationLive(null, 0, <String>[]);
    debugFolderPlay = (StationPlan p) async => folderPlays.add(p);
    debugStationAppend = (List<String> p) async => appended.add(p);
    debugStationLive = () => live;
  });

  tearDown(() {
    debugFolderCardsRoot = null;
    debugVibeRootOverride = null;
    debugVibeHubScan = null;
    debugTrackGenreIndexPath = null;
    debugVibeHubStatePath = null;
    debugStationSessionsPath = null;
    debugFolderListenPath = null;
    debugDjUiPath = null;
    debugStationRng = null;
    debugFolderPlay = null;
    debugStationAppend = null;
    debugStationLive = null;
    PersistentListsStore.debugForgetAll();
    try {
      tmp.deleteSync(recursive: true);
    } catch (_) {}
  });

  PersistentLists lists() => PersistentLists(
    PersistentListsStore.at(persistentListsPathNear(debugStationSessionsPath!)),
    kPersistentSpaceLiveDj,
  );

  group('Hub', () {
    // v3.2.83 (580ab3c, colas de v3.2.44): la madre sale por sets de
    // kFolderSetSize = 8 (motherFolderPlan usa nextListSet).
    test('la madre arma un set de 8 con canciones de sus subcarpetas', () async {
      final ProviderContainer c = ProviderContainer();
      addTearDown(c.dispose);
      final VibeHubNotifier hub = c.read(vibeHubProvider.notifier);
      expect(await hub.playMotherFolder(actualidad), kFolderSetSize);
      final List<String> got = _all(folderPlays.single);
      expect(got, hasLength(kFolderSetSize));
      expect(got.toSet(), hasLength(kFolderSetSize));
      expect(got.every((String p) => p.startsWith(actualidad)), isTrue);
      expect(hub.folderListening, isTrue);
      await hub.folderSettled;
    });

    test('✗ en una subcarpeta la saca de la cola y queda guardado', () async {
      final ProviderContainer c = ProviderContainer();
      final VibeHubNotifier hub = c.read(vibeHubProvider.notifier);
      await hub.toggleMotherSub(actualidad, '$actualidad${_s}Reggaeton');
      expect(hub.motherExcluded(actualidad), hasLength(1));
      await hub.folderSettled;
      c.dispose();
      // "Reabrir la app": la ✗ sigue.
      final ProviderContainer c2 = ProviderContainer();
      addTearDown(c2.dispose);
      final VibeHubNotifier hub2 = c2.read(vibeHubProvider.notifier);
      expect(hub2.motherExcluded(actualidad), hasLength(1));
      // Quedan 9 (13 - 4 de Reggaeton): el set de 8 sale solo de esas.
      expect(await hub2.playMotherFolder(actualidad), kFolderSetSize);
      final List<String> got = _all(folderPlays.single);
      expect(got, hasLength(kFolderSetSize));
      expect(got.any((String p) => p.contains('Reggaeton')), isFalse);
      expect(got.every((String p) => p.startsWith(actualidad)), isTrue);
      // ✓ otra vez: vuelve a entrar.
      await hub2.toggleMotherSub(actualidad, '$actualidad${_s}Reggaeton');
      expect(hub2.motherExcluded(actualidad), isEmpty);
      await hub2.folderSettled;
    });

    test('otra madre cambia de cola y al volver sigue donde iba (sin rearmar)', () async {
      final ProviderContainer c = ProviderContainer();
      addTearDown(c.dispose);
      final VibeHubNotifier hub = c.read(vibeHubProvider.notifier);
      expect(await hub.playMotherFolder(actualidad), kFolderSetSize);
      final List<String> a1 = _all(folderPlays.last);
      // Suenan 4 de Actualidad (Live DJ las anota en su lista).
      final PersistentLists l = lists();
      final String ka = persistentFolderKey(actualidad);
      for (final String p in a1.take(4)) {
        expect(l.markPlayed(ka, p), isTrue);
      }
      // Aplasta Musica del Momento: su propio set de 8.
      expect(await hub.playMotherFolder(momento), kFolderSetSize);
      final List<String> m1 = _all(folderPlays.last);
      expect(m1.every((String p) => p.startsWith(momento)), isTrue);
      expect(l.markPlayed(persistentFolderKey(momento), m1.first), isTrue);
      // Vuelve a Actualidad: siguiente set de 8 desde la 5a del anterior,
      // mismo orden guardado, nada de las 4 sonadas.
      expect(await hub.playMotherFolder(actualidad), kFolderSetSize);
      final List<String> a2 = _all(folderPlays.last);
      expect(a2.take(4), a1.sublist(4));
      expect(a2.any(a1.take(4).contains), isFalse);
      expect(a2.toSet(), hasLength(kFolderSetSize));
      expect(a2.every((String p) => p.startsWith(actualidad)), isTrue);
      // Y Musica del Momento sigue desde su 2a (quedan 7 sin sonar).
      expect(await hub.playMotherFolder(momento), 7);
      expect(_all(folderPlays.last), m1.sublist(1));
      await hub.folderSettled;
    });

    // PENDIENTE-2A (Gabriel pt24u): en Fiesta sigue reciclando al acabarse;
    // en Automix NO recicla y arma automixEnd para parar y preguntar.
    test('Fiesta: al acabarse la cola entera se arma de nuevo con otro shuffle', () async {
      writeDjUi(debugDjUiPath, const DjUiState(mode: DjMode.fiesta));
      final ProviderContainer c = ProviderContainer();
      addTearDown(c.dispose);
      final VibeHubNotifier hub = c.read(vibeHubProvider.notifier);
      expect(await hub.playMotherFolder(momento), 8);
      final List<String> q = _all(folderPlays.single);
      final PersistentLists l = lists();
      final String km = persistentFolderKey(momento);
      for (final String p in q.take(7)) {
        expect(l.markPlayed(km, p), isTrue);
      }
      // Suena la ultima y la cola quedo vacia: entra el ciclo nuevo.
      hub.noteFolderPlayback(
        playing: true,
        current: q.last,
        positionMs: 1000,
        durationMs: 200000,
        queue: const <String>[],
        force: true,
      );
      for (int i = 0; i < 50 && appended.isEmpty; i++) {
        await Future<void>.delayed(const Duration(milliseconds: 20));
      }
      expect(appended, hasLength(1));
      expect(appended.single, hasLength(7));
      expect(appended.single.contains(q.last), isFalse);
      expect(appended.single.toSet(), q.take(7).toSet());
      expect(c.read(vibeHubProvider).folderMessage, isNull);
      // No se pide dos veces con la misma ultima.
      hub.noteFolderPlayback(
        playing: true,
        current: q.last,
        positionMs: 5000,
        durationMs: 200000,
        queue: const <String>[],
        force: true,
      );
      await Future<void>.delayed(const Duration(milliseconds: 100));
      expect(appended, hasLength(1));
      await hub.folderSettled;
    });

    test('Automix: al acabarse la cola entera se rearma sola con otro shuffle y sin automixEnd', () async {
      writeDjUi(debugDjUiPath, const DjUiState(mode: DjMode.automix));
      final ProviderContainer c = ProviderContainer();
      addTearDown(c.dispose);
      final VibeHubNotifier hub = c.read(vibeHubProvider.notifier);
      expect(await hub.playMotherFolder(momento), 8);
      final List<String> q = _all(folderPlays.single);
      final PersistentLists l = lists();
      final String km = persistentFolderKey(momento);
      for (final String p in q.take(7)) {
        expect(l.markPlayed(km, p), isTrue);
      }
      hub.noteFolderPlayback(
        playing: true,
        current: q.last,
        positionMs: 1000,
        durationMs: 200000,
        queue: const <String>[],
        force: true,
      );
      // Gabriel 2026-12-24 20:46: Automix tambien se rearma solo con otro
      // shuffle de la misma madre y no avisa fin de cola (como Fiesta).
      for (int i = 0; i < 50 && appended.isEmpty; i++) {
        await Future<void>.delayed(const Duration(milliseconds: 20));
      }
      expect(appended, hasLength(1));
      expect(appended.single, hasLength(7));
      expect(appended.single.contains(q.last), isFalse);
      expect(appended.single.toSet(), q.take(7).toSet());
      expect(appended.single.every((String p) => p.startsWith(momento)), isTrue);
      expect(c.read(vibeHubProvider).automixEnd, isNull);
      expect(c.read(vibeHubProvider).folderMessage, isNull);
      await hub.folderSettled;
    });

    test('Radio sigue igual: Shuffle de la carpeta abierta y aviso al final', () async {
      final ProviderContainer c = ProviderContainer();
      addTearDown(c.dispose);
      final VibeHubNotifier hub = c.read(vibeHubProvider.notifier);
      expect(await hub.playFolderShuffle('$actualidad${_s}Pop'), 6);
      final StationPlan f = folderPlays.single;
      hub.noteFolderPlayback(
        playing: false,
        current: f.queue.last,
        positionMs: 179500,
        durationMs: 180000,
        queue: const <String>[],
      );
      expect(c.read(vibeHubProvider).folderMessage, kFolderQueueEndMessage);
      expect(appended, isEmpty);
      await hub.folderSettled;
    });
  });

  group('Vista de escritorio', () {
    Future<ProviderContainer> pump(
      WidgetTester t,
      DjMode mode, {
      String? browse,
    }) async {
      final ProviderContainer c = ProviderContainer(
        overrides: [djUiProvider.overrideWith(() => _Ui(mode))],
      );
      addTearDown(c.dispose);
      if (browse != null) {
        await t.runAsync(
          () => c.read(vibeHubProvider.notifier).setFolderBrowse(browse),
        );
      }
      await t.pumpWidget(
        UncontrolledProviderScope(
          container: c,
          child: const MaterialApp(home: Scaffold(body: FolderListenPanel())),
        ),
      );
      for (int i = 0; i < 40; i++) {
        await t.runAsync(
          () => Future<void>.delayed(const Duration(milliseconds: 100)),
        );
        await t.pump();
        if (find.byType(CircularProgressIndicator).evaluate().isEmpty) break;
      }
      return c;
    }

    for (final DjMode m in <DjMode>[DjMode.automix, DjMode.fiesta]) {
      testWidgets('${m.name}: una subcarpeta se ve desde su madre con ✓/✗', (
        t,
      ) async {
        // Aunque quedo abierta una subcarpeta (p. ej. desde Radio).
        await pump(t, m, browse: '$actualidad${_s}Viejas${_s}Clasicos');
        expect(find.byKey(const Key('folder-sub-Pop')), findsOneWidget);
        expect(find.byKey(const Key('folder-sub-Reggaeton')), findsOneWidget);
        expect(find.byKey(const Key('folder-sub-on-Pop')), findsOneWidget);
        // DIF-86 (Gabriel 2026-12-10): sin el boton 'Escuchar X completa'.
        expect(find.byKey(const Key('folder-play-mother')), findsNothing);
        expect(find.byKey(const Key('folder-play-shuffle')), findsNothing);
        await t.tap(find.byKey(const Key('folder-sub-Pop')));
        for (int i = 0; i < 5; i++) {
          await t.runAsync(
            () => Future<void>.delayed(const Duration(milliseconds: 50)),
          );
          await t.pump();
        }
        expect(find.byKey(const Key('folder-sub-off-Pop')), findsOneWidget);
        // DIF-86: ya no hay boton con el conteo; queda la marca ✗ de Pop.
      });

      testWidgets('${m.name}: en ReGenial solo las madres', (t) async {
        await pump(t, m);
        expect(
          find.byKey(const Key('folder-row-Actualidad Espanol')),
          findsOneWidget,
        );
        expect(
          find.byKey(const Key('folder-play-Musica del Momento')),
          findsOneWidget,
        );
        expect(find.byKey(const Key('folder-row-Pop')), findsNothing);
      });
    }

    testWidgets('radio: navega libre y sin ✓/✗', (t) async {
      await pump(t, DjMode.radio, browse: actualidad);
      expect(find.byKey(const Key('folder-row-Pop')), findsOneWidget);
      expect(find.byKey(const Key('folder-sub-Pop')), findsNothing);
      expect(find.byKey(const Key('folder-play-shuffle')), findsOneWidget);
    });
  });

  test('Android: la pagina de carpetas usa madres y ✓/✗ (fuente)', () {
    final String src = File(
      'lib/ui/vibe_hub_android_picker.dart',
    ).readAsStringSync();
    expect(src, contains('folderViewDir('));
    expect(src, contains('n.playMotherFolder('));
    expect(src, contains('n.toggleMotherSub('));
    expect(src, contains("Key('android-sub-\$name')"));
    expect(motherFolderOf(root, '$actualidad${_s}Pop'), actualidad);
    expect(motherFolderOf(root, root), isNull);
  });
}
