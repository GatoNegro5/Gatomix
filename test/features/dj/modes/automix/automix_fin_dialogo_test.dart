// PENDIENTE-2B (Gabriel pt27u): dialogo de fin de cola en Automix (Win/Mac y
// Android/iPhone) sin reciclar ni apilar dialogos.
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:gatomix/core/platform/platform_registry.dart';
import 'package:gatomix/features/dj/modes/automix/ui/automix_end_dialog.dart';
import 'package:gatomix/features/dj/shared/ui/dj_desktop_host.dart';
import 'package:gatomix/features/dj/shared/ui/dj_phone_ports.dart';
import 'package:gatomix/providers/dj_ui_provider.dart';
import 'package:gatomix/providers/livedj_provider.dart';
import 'package:gatomix/providers/vibe_hub_provider.dart';
import 'package:gatomix/ui/workspaces/livedj_workspace.dart';

class _FakeLive extends LiveDjNotifier {
  _FakeLive(this._initial);

  final LiveDjState _initial;

  @override
  LiveDjState build() => _initial;

  void emit(LiveDjState next) => state = next;
}

class _FakeDjUi extends DjUiNotifier {
  _FakeDjUi(this._initial);

  final DjUiState _initial;

  @override
  DjUiState build() => _initial;

  void emit(DjUiState next) => state = next;
}

class _FakeVibeHub extends VibeHubNotifier {
  _FakeVibeHub(this._initial);

  final VibeHubState _initial;
  int consumeCalls = 0;
  int rearmCalls = 0;

  @override
  VibeHubState build() => _initial;

  void emit(VibeHubState next) => state = next;

  @override
  void consumeAutomixEnd() {
    consumeCalls++;
    if (state.automixEnd != null) {
      state = state.copyWith(clearAutomixEnd: true);
    }
  }

  @override
  void holdRefillForUserClear() {
    if (state.automixEnd != null) {
      state = state.copyWith(clearAutomixEnd: true);
    }
  }

  @override
  Future<int> rearmAutomixQueue() async {
    rearmCalls++;
    return 5;
  }
}

DjPhoneHostPorts _fakePorts({required List<String> openedTabs}) {
  return DjPhoneHostPorts(
    stationKey: 'rock',
    listenTab: kDjTabGenres,
    onOpenTab: (String tab) async => openedTabs.add(tab),
    onOpenStations: () {},
    pendingNew: 0,
    onOpenInbox: () {},
    isNew: (_) => false,
    newActions: (_) => const SizedBox.shrink(),
    runReset: (_) async => false,
    onAddSongs: () {},
    onDiscView: () {},
  );
}

final LiveDjState _stoppedLive = LiveDjState(
  isPlaying: false,
  currentTrackPath: null,
  queue: <File>[],
  radioOn: false,
);

const AutomixEndSnapshot _genreSnap = AutomixEndSnapshot(
  isFolder: false,
  isSimilar: false,
  seq: 1,
);

const AutomixEndSnapshot _folderSnap = AutomixEndSnapshot(
  isFolder: true,
  isSimilar: false,
  seq: 2,
);

const AutomixEndSnapshot _similarSnap = AutomixEndSnapshot(
  isFolder: false,
  isSimilar: true,
  seq: 3,
);

void main() {
  late Directory tmp;

  setUp(() {
    tmp = Directory.systemTemp.createTempSync('gmx_2b_');
    final String sep = Platform.pathSeparator;
    debugDjUiPath = '${tmp.path}${sep}_dj_ui.json';
    debugVibeHubStatePath = '${tmp.path}${sep}vibe_state.json';
    debugStationSessionsPath = '${tmp.path}${sep}sessions.json';
    debugFolderListenPath = '${tmp.path}${sep}folder.json';
    DjUiNotifier.debugResetColdStart();
  });

  tearDown(() {
    debugDjUiPath = null;
    debugVibeHubStatePath = null;
    debugStationSessionsPath = null;
    debugFolderListenPath = null;
    debugLiveDjForceMobile = null;
    PlatformRegistry.debugReset();
    try {
      tmp.deleteSync(recursive: true);
    } catch (_) {}
  });

  testWidgets(
    'no abre mientras suena la ultima pista y abre al parar completamente',
    (WidgetTester tester) async {
      final _FakeLive live = _FakeLive(
        LiveDjState(
          isPlaying: true,
          currentTrackPath: 'C:/Music/ultima.mp3',
          queue: <File>[],
          radioOn: false,
        ),
      );
      final _FakeDjUi ui = _FakeDjUi(const DjUiState(mode: DjMode.automix));
      final List<String> tabs = <String>[];
      int consumed = 0;

      await tester.pumpWidget(
        ProviderScope(
          overrides: <Override>[
            liveDjProvider.overrideWith(() => live),
            djUiProvider.overrideWith(() => ui),
          ],
          child: MaterialApp(
            home: Scaffold(
              body: AutomixEndWatcher(
                end: _genreSnap,
                fiestaMode: false,
                ports: _fakePorts(openedTabs: tabs),
                onConsume: () => consumed++,
                onRearm: () async => 5,
                child: const Text('Automix'),
              ),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();
      expect(find.byType(AlertDialog), findsNothing);
      expect(consumed, 0);

      // En pausa pero aun con currentTrackPath != null: tampoco debe abrir.
      live.emit(
        LiveDjState(
          isPlaying: false,
          currentTrackPath: 'C:/Music/ultima.mp3',
          queue: <File>[],
          radioOn: false,
        ),
      );
      await tester.pumpAndSettle();
      expect(find.byType(AlertDialog), findsNothing);
      expect(consumed, 0);

      // Al parar la ultima cancion: abre una sola vez y consume el marcador.
      live.emit(_stoppedLive);
      await tester.pumpAndSettle();
      expect(find.byType(AlertDialog), findsOneWidget);
      expect(find.text('Se terminó la cola'), findsOneWidget);
      expect(consumed, 1);
    },
  );

  testWidgets(
    'automixEnd de genero muestra botones exactos sin carpeta ni Repetir',
    (WidgetTester tester) async {
      final _FakeLive live = _FakeLive(_stoppedLive);
      final _FakeDjUi ui = _FakeDjUi(const DjUiState(mode: DjMode.automix));
      final List<String> tabs = <String>[];
      int rearmCalls = 0;

      await tester.pumpWidget(
        ProviderScope(
          overrides: <Override>[
            liveDjProvider.overrideWith(() => live),
            djUiProvider.overrideWith(() => ui),
          ],
          child: MaterialApp(
            home: Scaffold(
              body: AutomixEndWatcher(
                end: _genreSnap,
                fiestaMode: false,
                ports: _fakePorts(openedTabs: tabs),
                onConsume: () {},
                onRearm: () async {
                  rearmCalls++;
                  return 8;
                },
                child: const SizedBox.shrink(),
              ),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();

      expect(find.text('Se terminó la cola'), findsOneWidget);
      expect(find.text('Armar de nuevo'), findsOneWidget);
      expect(find.text('Escuchar otro género'), findsOneWidget);
      expect(find.text('Cerrar'), findsOneWidget);
      expect(find.text('Escuchar otra carpeta'), findsNothing);
      expect(find.textContaining('Repetir'), findsNothing);

      await tester.tap(find.text('Escuchar otro género'));
      await tester.pumpAndSettle();
      expect(find.byType(AlertDialog), findsNothing);
      expect(tabs, <String>[kDjTabGenres]);
      expect(rearmCalls, 0);
    },
  );

  testWidgets(
    'automixEnd de carpeta muestra botones exactos y abre carpetas',
    (WidgetTester tester) async {
      final _FakeLive live = _FakeLive(_stoppedLive);
      final _FakeDjUi ui = _FakeDjUi(const DjUiState(mode: DjMode.automix));
      final List<String> tabs = <String>[];

      await tester.pumpWidget(
        ProviderScope(
          overrides: <Override>[
            liveDjProvider.overrideWith(() => live),
            djUiProvider.overrideWith(() => ui),
          ],
          child: MaterialApp(
            home: Scaffold(
              body: AutomixEndWatcher(
                end: _folderSnap,
                fiestaMode: false,
                ports: _fakePorts(openedTabs: tabs),
                onConsume: () {},
                onRearm: () async => 5,
                child: const SizedBox.shrink(),
              ),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();

      expect(find.text('Se terminó la cola'), findsOneWidget);
      expect(find.text('Armar de nuevo'), findsOneWidget);
      expect(find.text('Escuchar otra carpeta'), findsOneWidget);
      expect(find.text('Cerrar'), findsOneWidget);
      expect(find.text('Escuchar otro género'), findsNothing);
      expect(find.textContaining('Repetir'), findsNothing);

      await tester.tap(find.text('Escuchar otra carpeta'));
      await tester.pumpAndSettle();
      expect(find.byType(AlertDialog), findsNothing);
      expect(tabs, <String>[kDjTabFolders]);
    },
  );

  testWidgets(
    'Armar de nuevo llama onRearm, Cerrar deja parado y nunca apila 2 dialogos',
    (WidgetTester tester) async {
      final _FakeLive live = _FakeLive(_stoppedLive);
      final _FakeDjUi ui = _FakeDjUi(const DjUiState(mode: DjMode.automix));
      final List<String> tabs = <String>[];
      int rearmCalls = 0;
      AutomixEndSnapshot? currentEnd = _genreSnap;
      late StateSetter setHostState;

      await tester.pumpWidget(
        ProviderScope(
          overrides: <Override>[
            liveDjProvider.overrideWith(() => live),
            djUiProvider.overrideWith(() => ui),
          ],
          child: MaterialApp(
            home: StatefulBuilder(
              builder: (BuildContext context, StateSetter setState) {
                setHostState = setState;
                return Scaffold(
                  body: AutomixEndWatcher(
                    end: currentEnd,
                    fiestaMode: false,
                    ports: _fakePorts(openedTabs: tabs),
                    onConsume: () => setState(() => currentEnd = null),
                    onRearm: () async {
                      rearmCalls++;
                      return 10;
                    },
                    child: const SizedBox.shrink(),
                  ),
                );
              },
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();
      expect(find.byType(AlertDialog), findsOneWidget);

      // Aunque lleguen mas eventos mientras el dialogo esta abierto, no apila otro.
      setHostState(() => currentEnd = const AutomixEndSnapshot(
            isFolder: false,
            isSimilar: false,
            seq: 99,
          ));
      live.emit(_stoppedLive);
      await tester.pump();
      expect(find.byType(AlertDialog), findsOneWidget);

      await tester.tap(find.text('Armar de nuevo'));
      await tester.pumpAndSettle();
      expect(rearmCalls, 1);
      expect(tabs, isEmpty);

      // Segundo fin de cola -> Cerrar deja parado sin abrir pestanas ni rearmar.
      setHostState(() => currentEnd = const AutomixEndSnapshot(
            isFolder: false,
            isSimilar: false,
            seq: 100,
          ));
      await tester.pumpAndSettle();
      expect(find.byType(AlertDialog), findsOneWidget);

      await tester.tap(find.text('Cerrar'));
      await tester.pumpAndSettle();
      expect(find.byType(AlertDialog), findsNothing);
      expect(rearmCalls, 1);
      expect(tabs, isEmpty);
    },
  );

  testWidgets(
    'onRearm() == 0 con similar abre generos solo si sigue parado y vacio',
    (WidgetTester tester) async {
      final _FakeLive live = _FakeLive(_stoppedLive);
      final _FakeDjUi ui = _FakeDjUi(const DjUiState(mode: DjMode.automix));
      final List<String> tabs = <String>[];
      AutomixEndSnapshot? currentEnd = _similarSnap;
      bool startTrackDuringRearm = false;
      late StateSetter setHostState;

      await tester.pumpWidget(
        ProviderScope(
          overrides: <Override>[
            liveDjProvider.overrideWith(() => live),
            djUiProvider.overrideWith(() => ui),
          ],
          child: MaterialApp(
            home: StatefulBuilder(
              builder: (BuildContext context, StateSetter setState) {
                setHostState = setState;
                return Scaffold(
                  body: AutomixEndWatcher(
                    end: currentEnd,
                    fiestaMode: false,
                    ports: _fakePorts(openedTabs: tabs),
                    onConsume: () => setState(() => currentEnd = null),
                    onRearm: () async {
                      if (startTrackDuringRearm) {
                        live.emit(
                          LiveDjState(
                            isPlaying: true,
                            currentTrackPath: 'C:/Music/otra.mp3',
                            queue: <File>[],
                            radioOn: false,
                          ),
                        );
                      }
                      return 0;
                    },
                    child: const SizedBox.shrink(),
                  ),
                );
              },
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();
      expect(find.byType(AlertDialog), findsOneWidget);

      // Caso 1: similar + onRearm() == 0 + sigue parado -> abre generos.
      await tester.tap(find.text('Armar de nuevo'));
      await tester.pumpAndSettle();
      expect(tabs, <String>[kDjTabGenres]);

      // Caso 2: similar + onRearm() == 0 pero ya empezo otra pista -> NO abre generos.
      tabs.clear();
      startTrackDuringRearm = true;
      setHostState(() => currentEnd = const AutomixEndSnapshot(
            isFolder: false,
            isSimilar: true,
            seq: 4,
          ));
      await tester.pumpAndSettle();
      expect(find.byType(AlertDialog), findsOneWidget);

      await tester.tap(find.text('Armar de nuevo'));
      await tester.pumpAndSettle();
      expect(tabs, isEmpty);
    },
  );

  testWidgets(
    'nunca abre en Radio, Fiesta ni tras Borrar Cola',
    (WidgetTester tester) async {
      // Radio por modo
      final _FakeLive liveRadio = _FakeLive(_stoppedLive);
      final _FakeDjUi uiRadio = _FakeDjUi(const DjUiState(mode: DjMode.radio));
      await tester.pumpWidget(
        ProviderScope(
          overrides: <Override>[
            liveDjProvider.overrideWith(() => liveRadio),
            djUiProvider.overrideWith(() => uiRadio),
          ],
          child: MaterialApp(
            home: Scaffold(
              body: AutomixEndWatcher(
                end: _genreSnap,
                fiestaMode: false,
                ports: _fakePorts(openedTabs: <String>[]),
                onConsume: () {},
                onRearm: () async => 0,
                child: const SizedBox.shrink(),
              ),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();
      expect(find.byType(AlertDialog), findsNothing);

      // Radio por live.radioOn == true aunque ui diga Automix
      uiRadio.emit(const DjUiState(mode: DjMode.automix));
      liveRadio.emit(
        LiveDjState(
          isPlaying: false,
          currentTrackPath: null,
          queue: <File>[],
          radioOn: true,
        ),
      );
      await tester.pumpAndSettle();
      expect(find.byType(AlertDialog), findsNothing);

      // Fiesta (fiestaMode == true)
      await tester.pumpWidget(
        ProviderScope(
          key: UniqueKey(),
          overrides: <Override>[
            liveDjProvider.overrideWith(() => _FakeLive(_stoppedLive)),
            djUiProvider.overrideWith(
              () => _FakeDjUi(const DjUiState(mode: DjMode.automix)),
            ),
          ],
          child: MaterialApp(
            home: Scaffold(
              body: AutomixEndWatcher(
                end: _genreSnap,
                fiestaMode: true,
                ports: _fakePorts(openedTabs: <String>[]),
                onConsume: () {},
                onRearm: () async => 0,
                child: const SizedBox.shrink(),
              ),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();
      expect(find.byType(AlertDialog), findsNothing);

      // Tras Borrar Cola: holdRefillForUserClear() limpia automixEnd
      PlatformRegistry.debugForce(TargetOs.android);
      debugLiveDjForceMobile = true;
      tester.view.physicalSize = const Size(412, 915);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      final _FakeVibeHub hub = _FakeVibeHub(
        const VibeHubState(
          automixEnd: AutomixQueueEnd(
            kind: AutomixQueueEndKind.genre,
            target: 'rock',
            seq: 7,
          ),
        ),
      );
      final _FakeLive liveClear = _FakeLive(
        LiveDjState(
          isPlaying: true,
          currentTrackPath: 'C:/Music/a.mp3',
          queue: <File>[],
          radioOn: false,
        ),
      );
      await tester.pumpWidget(
        ProviderScope(
          key: UniqueKey(),
          overrides: <Override>[
            liveDjProvider.overrideWith(() => liveClear),
            djUiProvider.overrideWith(
              () => _FakeDjUi(const DjUiState(mode: DjMode.automix)),
            ),
            vibeHubProvider.overrideWith(() => hub),
          ],
          child: const MaterialApp(home: LiveDjWorkspace()),
        ),
      );
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 200));
      hub.holdRefillForUserClear();
      liveClear.emit(_stoppedLive);
      await tester.pumpAndSettle();
      expect(find.byType(AlertDialog), findsNothing);
    },
  );

  testWidgets(
    'escritorio (DjDesktopHost en LiveDjWorkspace): abre y Armar de nuevo llama rearmAutomixQueue',
    (WidgetTester tester) async {
      PlatformRegistry.debugForce(TargetOs.windows);
      debugLiveDjForceMobile = false;
      tester.view.physicalSize = const Size(1280, 800);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);

      final _FakeLive live = _FakeLive(_stoppedLive);
      final _FakeDjUi ui = _FakeDjUi(const DjUiState(mode: DjMode.automix));
      final _FakeVibeHub hub = _FakeVibeHub(
        const VibeHubState(
          automixEnd: AutomixQueueEnd(
            kind: AutomixQueueEndKind.genre,
            target: 'rock',
            seq: 11,
          ),
        ),
      );

      await tester.pumpWidget(
        ProviderScope(
          overrides: <Override>[
            liveDjProvider.overrideWith(() => live),
            djUiProvider.overrideWith(() => ui),
            vibeHubProvider.overrideWith(() => hub),
          ],
          child: const MaterialApp(home: LiveDjWorkspace()),
        ),
      );
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 300));

      expect(find.byType(DjDesktopHost), findsOneWidget);
      expect(find.byType(AlertDialog), findsOneWidget);
      expect(find.text('Se terminó la cola'), findsOneWidget);
      expect(find.text('Escuchar otro género'), findsOneWidget);
      expect(hub.consumeCalls, 1);

      await tester.tap(find.text('Armar de nuevo'));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 300));
      expect(hub.rearmCalls, 1);
      expect(find.byType(AlertDialog), findsNothing);
    },
  );

  testWidgets(
    'movil (LiveDjAutomixHost): abre con carpeta y Armar de nuevo llama rearmAutomixQueue',
    (WidgetTester tester) async {
      PlatformRegistry.debugForce(TargetOs.android);
      debugLiveDjForceMobile = true;
      tester.view.physicalSize = const Size(412, 915);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);

      final _FakeLive live = _FakeLive(_stoppedLive);
      final _FakeDjUi ui = _FakeDjUi(const DjUiState(mode: DjMode.automix));
      final _FakeVibeHub hub = _FakeVibeHub(
        const VibeHubState(
          automixEnd: AutomixQueueEnd(
            kind: AutomixQueueEndKind.folder,
            target: 'C:/Music/ReGenial/Salsa',
            seq: 12,
          ),
        ),
      );

      await tester.pumpWidget(
        ProviderScope(
          overrides: <Override>[
            liveDjProvider.overrideWith(() => live),
            djUiProvider.overrideWith(() => ui),
            vibeHubProvider.overrideWith(() => hub),
          ],
          child: const MaterialApp(home: LiveDjAutomixHost()),
        ),
      );
      await tester.pumpAndSettle();

      expect(find.byType(AlertDialog), findsOneWidget);
      expect(find.text('Se terminó la cola'), findsOneWidget);
      expect(find.text('Escuchar otra carpeta'), findsOneWidget);
      expect(find.text('Escuchar otro género'), findsNothing);
      expect(hub.consumeCalls, 1);

      await tester.tap(find.text('Armar de nuevo'));
      await tester.pumpAndSettle();
      expect(hub.rearmCalls, 1);
      expect(find.byType(AlertDialog), findsNothing);
    },
  );
}
