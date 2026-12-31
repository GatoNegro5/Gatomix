import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:gatomix/core/discovery_dedup_controller.dart';
import 'package:gatomix/core/library_guard.dart';
import 'package:gatomix/core/platform/platform_registry.dart';
import 'package:gatomix/core/radio/radio_one_tap_port.dart';
import 'package:gatomix/core/radio_one_click.dart';
import 'package:gatomix/features/dj/shared/ui/dj_desktop_host.dart';
import 'package:gatomix/features/dj/shared/ui/dj_desktop_screen.dart';
import 'package:gatomix/features/dj/shared/ui/dj_options_menu.dart';
import 'package:gatomix/features/dj/shared/ui/dj_phone_ports.dart';
import 'package:gatomix/providers/curator_provider.dart';
import 'package:gatomix/providers/dj_ui_provider.dart';
import 'package:gatomix/providers/livedj_provider.dart';
import 'package:gatomix/providers/session_provider.dart';
import 'package:gatomix/providers/theme_provider.dart';
import 'package:gatomix/services/smart_discovery_service.dart';

String _sep(String a, String b) => '$a${Platform.pathSeparator}$b';

File _mkAudio(String dir, String name, [String content = 'mp3-data']) {
  final File f = File(_sep(dir, name));
  f.parent.createSync(recursive: true);
  f.writeAsStringSync(content);
  return f;
}

CuratorEntry _mkEntry(
  String id,
  String filePath, {
  String title = 'Artista - Cancion 22',
  String genre = 'Tropical/Salsa',
  String stationId = 'tropical',
  String subGenreId = 'Salsa',
}) => CuratorEntry(
  id: id,
  title: title,
  file: filePath,
  genre: genre,
  addedAt: '2026-12-30',
  status: CuratorStatus.pending,
  stationId: stationId,
  subGenreId: subGenreId,
);

class _FakeLive extends LiveDjNotifier {
  _FakeLive(this._seed);
  final LiveDjState _seed;
  int forceNextCalls = 0;

  @override
  LiveDjState build() => _seed;

  @override
  Future<void> forceNext({int? queueIndex}) async {
    forceNextCalls++;
  }
}

class _FakeUi extends DjUiNotifier {
  _FakeUi(this._mode);
  final DjMode _mode;

  @override
  DjUiState build() => DjUiState(mode: _mode);
}

DjPhoneHostPorts _deskPorts() => DjPhoneHostPorts(
  stationKey: 'tropical',
  listenTab: 'generos',
  onOpenTab: (_) async {},
  onOpenStations: () async {},
  pendingNew: 1,
  onOpenInbox: () async {},
  isNew: (_) => false,
  newActions: (_) => const SizedBox.shrink(),
  runReset: (_) async => false,
  onAddSongs: () async {},
  onDiscView: () {},
);

void main() {
  late Directory root;
  late Directory music;
  late Directory regenial;
  late Directory inbox;
  late Directory fallback;
  late String deferredJson;
  late String acceptsJson;
  late String discardsJson;

  setUp(() {
    root = Directory.systemTemp.createTempSync('gmx_radio_1tap_22_');
    music = Directory(_sep(root.path, 'Music'))..createSync(recursive: true);
    regenial = Directory(_sep(music.path, 'ReGenial'))
      ..createSync(recursive: true);
    Directory(_sep(regenial.path, 'Salsa')).createSync(recursive: true);
    inbox = Directory(_sep(music.path, 'DESCUBRE'))
      ..createSync(recursive: true);
    fallback = Directory(_sep(music.path, 'Descargas'))
      ..createSync(recursive: true);
    deferredJson = _sep(root.path, 'deferred.json');
    acceptsJson = _sep(root.path, 'deferred_accepts.json');
    discardsJson = _sep(root.path, 'discards.json');

    debugLibraryRoots = <String>[music.path];
    debugVibeRootOverride = regenial.path;
    debugCuratorInboxDir = inbox.path;
    debugRadioFallbackRoot = fallback.path;
    debugRadioDeferredPath = deferredJson;
    CuratorNotifier.debugDeferredAcceptsPath = acceptsJson;
    debugCuratorRegister = (String path, String genre) async {};
    CuratorNotifier.debugReleaseDelay = Duration.zero;
    CuratorNotifier.debugDesktopMasterDelay = Duration.zero;
    CuratorNotifier.debugDeleteRetryEvery = const Duration(milliseconds: 5);
    CuratorNotifier.debugDeleteAttempts = 3;
    CuratorNotifier.debugIsMobile = false;
    CuratorNotifier.debugMasterRunner = (String _) async {};
    CuratorNotifier.debugMasterGate =
        (String _, Future<void> Function() job) => job();
    RadioOneTapPort.resetForTest();
    djMenuPortsBuilder = (_) => DjMenuPorts(
      danceIndex: 0,
      danceLabels: const <String>['Auto'],
      setDance: (_) {},
      openReview: (_) {},
      openInbox: (_) {},
    );
  });

  tearDown(() {
    djMenuPortsBuilder = null;
    RadioOneTapPort.resetForTest();
    PlatformRegistry.debugReset();
    debugLibraryRoots = null;
    debugVibeRootOverride = null;
    debugCuratorInboxDir = null;
    debugRadioFallbackRoot = null;
    debugRadioDeferredPath = null;
    CuratorNotifier.debugDeferredAcceptsPath = null;
    debugCuratorRegister = null;
    CuratorNotifier.debugIsMobile = null;
    CuratorNotifier.debugMasterRunner = null;
    CuratorNotifier.debugMasterGate = null;
    CuratorNotifier.debugReleaseDelay = const Duration(milliseconds: 600);
    CuratorNotifier.debugDesktopMasterDelay = const Duration(seconds: 18);
    CuratorNotifier.debugDeleteRetryEvery = const Duration(seconds: 4);
    CuratorNotifier.debugDeleteAttempts = 8;
    try {
      if (root.existsSync()) root.deleteSync(recursive: true);
    } catch (_) {}
  });

  ProviderContainer makeBox(List<CuratorEntry> seed) {
    CuratorInboxStore(inbox.path).save(CuratorInboxData(entries: seed, lastRun: const <String, String>{}));
    final DiscoveryDedupController dedup = DiscoveryDedupController(
      discardPath: discardsJson,
    );
    return ProviderContainer(
      overrides: <Override>[discoveryDedupProvider.overrideWithValue(dedup)],
    );
  }

  test('deferredAccepts persiste en JSON atomico y se recarga al reiniciar', () {
    final File track = _mkAudio(inbox.path, 'salsa_22.mp3');
    final ProviderContainer box1 = makeBox(<CuratorEntry>[
      _mkEntry('p1', track.path, title: 'Niche - Persistencia'),
    ]);
    final CuratorNotifier cur1 = box1.read(curatorProvider.notifier);
    final String? chosen = cur1.toggleDeferredAccept('p1');
    expect(chosen, isNotNull);
    expect(isLibraryPath(chosen!), isFalse);
    expect(File(acceptsJson).existsSync(), isTrue);
    expect(File('$acceptsJson.tmp').existsSync(), isFalse);
    box1.dispose();

    // Segundo contenedor (reinicio de app): debe recargar p1 -> chosen.
    final DiscoveryDedupController dedup2 = DiscoveryDedupController(
      discardPath: discardsJson,
    );
    final ProviderContainer box2 = ProviderContainer(
      overrides: <Override>[discoveryDedupProvider.overrideWithValue(dedup2)],
    );
    addTearDown(box2.dispose);
    final CuratorNotifier cur2 = box2.read(curatorProvider.notifier);
    expect(cur2.isDeferredAccept('p1'), isTrue);
    expect(cur2.deferredAcceptDirFor('p1'), chosen);
    expect(cur2.isAcceptPending('p1'), isTrue);

    // Cancelar actualiza el JSON y al recargar queda vacio.
    expect(cur2.cancelDeferredAccept('p1'), isTrue);
    expect(cur2.isDeferredAccept('p1'), isFalse);
  });

  test(
    'Aceptar diferido guarda fuera de ReGenial e invoca injectAccepted via puerto',
    () async {
      final File track = _mkAudio(inbox.path, 'salsa_inject.mp3', 'AUDIO-22');
      final List<(String, String, String)> injected = <(String, String, String)>[];
      RadioOneTapPort.registerInjectAccepted((String st, String sub, String p) {
        injected.add((st, sub, p));
      });

      final ProviderContainer box = makeBox(<CuratorEntry>[
        _mkEntry(
          'p2',
          track.path,
          title: 'Grupo Niche - Una Aventura',
          stationId: 'tropical',
          subGenreId: 'Salsa',
        ),
      ]);
      addTearDown(box.dispose);
      final CuratorNotifier cur = box.read(curatorProvider.notifier);
      expect(cur.toggleDeferredAccept('p2'), isNotNull);

      await cur.handleTrackChanged(_sep(root.path, 'siguiente.mp3'));

      expect(injected.length, 1);
      expect(injected.first.$1, 'tropical');
      expect(injected.first.$2, 'Salsa');
      final String savedPath = injected.first.$3;
      expect(File(savedPath).existsSync(), isTrue);
      expect(isLibraryPath(savedPath), isFalse);
      expect(savedPath.startsWith(regenial.path), isFalse);
      // Fake ReGenial intacto (0 archivos creados dentro).
      expect(
        regenial.listSync(recursive: true).whereType<File>().isEmpty,
        isTrue,
      );
      expect(cur.isDeferredAccept('p2'), isFalse);
    },
  );

  test(
    'Aceptar diferido sin Hub registrado no lanza (guard contra null)',
    () async {
      final File track = _mkAudio(inbox.path, 'salsa_nohub.mp3', 'AUDIO-NH');
      final ProviderContainer box = makeBox(<CuratorEntry>[
        _mkEntry('p3', track.path, title: 'Sin Hub - Tema'),
      ]);
      addTearDown(box.dispose);
      final CuratorNotifier cur = box.read(curatorProvider.notifier);
      expect(cur.toggleDeferredAccept('p3'), isNotNull);

      await cur.handleTrackChanged(_sep(root.path, 'otra.mp3'));
      expect(
        box.read(curatorProvider).entries.first.status,
        CuratorStatus.accepted,
      );
    },
  );

  testWidgets(
    'DjDesktopScreen en modo Radio renderiza botones 1-toque sin overflow y respeta toggle/Eliminar',
    (WidgetTester tester) async {
      PlatformRegistry.debugForce(TargetOs.windows);
      tester.view.physicalSize = const Size(1280, 720);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.reset);

      final File track = _mkAudio(inbox.path, 'desktop_radio.mp3');
      CuratorInboxStore(inbox.path).save(
        CuratorInboxData(
          entries: <CuratorEntry>[
            _mkEntry('d1', track.path, title: 'Banda Desktop - Tema 1Tap'),
          ],
          lastRun: const <String, String>{},
        ),
      );
      final DiscoveryDedupController dedup = DiscoveryDedupController(
        discardPath: discardsJson,
      );
      final _FakeLive live = _FakeLive(
        LiveDjState(
          currentTrackPath: track.path,
          isPlaying: true,
          radioOn: true,
          duration: const Duration(minutes: 3),
        ),
      );

      await tester.pumpWidget(
        ProviderScope(
          overrides: <Override>[
            discoveryDedupProvider.overrideWithValue(dedup),
            liveDjProvider.overrideWith(() => live),
            djUiProvider.overrideWith(() => _FakeUi(DjMode.radio)),
          ],
          child: MaterialApp(
            theme: GatoMixTheme.darkTheme,
            home: Scaffold(
              body: Consumer(
                builder: (BuildContext context, WidgetRef ref, _) {
                  // Igual que LiveDjWorkspace: instancia curatorProvider.
                  ref.watch(curatorProvider);
                  return DjDesktopHost(
                    ports: _deskPorts(),
                    library: const SizedBox(),
                  );
                },
              ),
            ),
          ),
        ),
      );
      await tester.pump();
      expect(tester.takeException(), isNull);
      expect(find.byType(DjDesktopScreen), findsOneWidget);
      expect(find.byKey(const Key('radio-save')), findsOneWidget);
      expect(find.byKey(const Key('radio-discard')), findsOneWidget);
      expect(find.text('Aceptar'), findsOneWidget);
      expect(find.text('Eliminar'), findsOneWidget);

      // Toggle Aceptar diferido
      await tester.tap(find.byKey(const Key('radio-save')));
      await tester.pump();
      expect(tester.takeException(), isNull);
      expect(find.text('Se guardará al mezclar'), findsOneWidget);
      expect(find.byKey(const Key('radio-save-change')), findsOneWidget);

      // Segundo toque cancela
      await tester.tap(find.byKey(const Key('radio-save')));
      await tester.pump();
      expect(find.text('Aceptar'), findsOneWidget);
      expect(find.byKey(const Key('radio-save-change')), findsNothing);

      // Eliminar dispara forceNext sin dialogo
      await tester.tap(find.byKey(const Key('radio-discard')));
      for (int i = 0; i < 15 && live.forceNextCalls == 0; i++) {
        await tester.runAsync(
          () => Future<void>.delayed(const Duration(milliseconds: 15)),
        );
        await tester.pump();
      }
      expect(tester.takeException(), isNull);
      expect(live.forceNextCalls, 1);

      await tester.pumpWidget(const SizedBox());
      await tester.pump(const Duration(seconds: 60));
    },
  );

  testWidgets(
    'DjDesktopScreen NO renderiza botones 1-toque si pista no es pendiente o modo != Radio',
    (WidgetTester tester) async {
      PlatformRegistry.debugForce(TargetOs.windows);
      tester.view.physicalSize = const Size(1280, 720);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.reset);

      final File pendingTrack = _mkAudio(inbox.path, 'pending_only.mp3');
      final File localTrack = _mkAudio(regenial.path, 'local_song.mp3');
      CuratorInboxStore(inbox.path).save(
        CuratorInboxData(
          entries: <CuratorEntry>[
            _mkEntry('d2', pendingTrack.path, title: 'Pendiente - Tema'),
          ],
          lastRun: const <String, String>{},
        ),
      );
      final DiscoveryDedupController dedup = DiscoveryDedupController(
        discardPath: discardsJson,
      );

      // Caso A: modo Radio pero pista local (no pendiente).
      await tester.pumpWidget(
        ProviderScope(
          overrides: <Override>[
            discoveryDedupProvider.overrideWithValue(dedup),
            liveDjProvider.overrideWith(
              () => _FakeLive(
                LiveDjState(
                  currentTrackPath: localTrack.path,
                  isPlaying: true,
                  radioOn: true,
                ),
              ),
            ),
            djUiProvider.overrideWith(() => _FakeUi(DjMode.radio)),
          ],
          child: MaterialApp(
            theme: GatoMixTheme.darkTheme,
            home: Scaffold(
              body: Consumer(
                builder: (BuildContext _, WidgetRef ref, _) {
                  ref.watch(curatorProvider);
                  return DjDesktopHost(
                    ports: _deskPorts(),
                    library: const SizedBox(),
                  );
                },
              ),
            ),
          ),
        ),
      );
      await tester.pump();
      expect(tester.takeException(), isNull);
      expect(find.byKey(const Key('radio-save')), findsNothing);
      expect(find.byKey(const Key('radio-discard')), findsNothing);

      // Caso B: pista pendiente pero modo Automix (no Radio).
      await tester.pumpWidget(
        ProviderScope(
          overrides: <Override>[
            discoveryDedupProvider.overrideWithValue(dedup),
            liveDjProvider.overrideWith(
              () => _FakeLive(
                LiveDjState(
                  currentTrackPath: pendingTrack.path,
                  isPlaying: true,
                  radioOn: false,
                ),
              ),
            ),
            djUiProvider.overrideWith(() => _FakeUi(DjMode.automix)),
          ],
          child: MaterialApp(
            theme: GatoMixTheme.darkTheme,
            home: Scaffold(
              body: Consumer(
                builder: (BuildContext _, WidgetRef ref, _) {
                  ref.watch(curatorProvider);
                  return DjDesktopHost(
                    ports: _deskPorts(),
                    library: const SizedBox(),
                  );
                },
              ),
            ),
          ),
        ),
      );
      await tester.pump();
      expect(tester.takeException(), isNull);
      expect(find.byKey(const Key('radio-save')), findsNothing);
      expect(find.byKey(const Key('radio-discard')), findsNothing);

      await tester.pumpWidget(const SizedBox());
      await tester.pump(const Duration(seconds: 60));
    },
  );
}
