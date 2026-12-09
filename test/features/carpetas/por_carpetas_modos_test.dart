// 2026-12-09 (Gabriel t688u): "si pongo carpetas ReGenial sale 'Sin
// subcarpetas: reproduce esta carpeta' en Fiesta o Automix y Radio... y solo
// Radio debe hacer eso". El navegador de Por carpetas es uno solo y guarda la
// carpeta abierta para todos los modos: una hoja de Radio (sin subcarpetas)
// llegaba a Fiesta/Automix con el aviso propio de Radio. Todo en %TEMP%.
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:gatomix/core/folder_cards.dart';
import 'package:gatomix/core/library_guard.dart';
import 'package:gatomix/core/platform/platform_registry.dart';
import 'package:gatomix/providers/dj_ui_provider.dart';
import 'package:gatomix/core/radio_listen.dart';
import 'package:gatomix/providers/livedj_provider.dart';
import 'package:gatomix/providers/session_provider.dart';
import 'package:gatomix/providers/vibe_hub_provider.dart';
import 'package:gatomix/ui/folder_listen_view.dart';
import 'package:gatomix/ui/vibe_hub_view.dart';

final String _s = Platform.pathSeparator;

class _Live extends LiveDjNotifier {
  @override
  LiveDjState build() => LiveDjState(isPlaying: true);
}

class _Ui extends DjUiNotifier {
  _Ui(this.mode);
  final DjMode mode;
  @override
  DjUiState build() => DjUiState(mode: mode);
}

void _mp3(String path) {
  File(path)
    ..createSync(recursive: true)
    ..writeAsBytesSync(List<int>.filled(64, 7));
}

const String _kRadioMsg = 'Sin subcarpetas: reproduce esta carpeta';

void main() {
  late Directory tmp;
  late String root;

  setUp(() {
    tmp = Directory.systemTemp.createTempSync('gmx_carp_');
    root = '${tmp.path}${_s}ReGenial';
    // ReGenial con subcarpetas; "Salsa" y "Fiesta" son hojas (sin subcarpetas).
    _mp3('$root${_s}80s Espanol${_s}Baladas y Pop${_s}a.mp3');
    _mp3('$root${_s}80s Espanol${_s}Dance${_s}b.mp3');
    _mp3('$root${_s}Salsa${_s}c.mp3');
    _mp3('$root${_s}Fiesta${_s}d.mp3');
    debugFolderCardsRoot = tmp.path;
    debugVibeHubStatePath = '${tmp.path}${_s}automix_state.json';
    debugStationSessionsPath = '${tmp.path}${_s}sessions.json';
    debugFolderListenPath = '${tmp.path}${_s}folder_listen.json';
    debugDjUiPath = '${tmp.path}${_s}_dj_ui.json';
  });

  tearDown(() {
    debugFolderCardsRoot = null;
    try {
      tmp.deleteSync(recursive: true);
    } catch (_) {}
  });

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
        () => Future<void>.delayed(const Duration(milliseconds: 250)),
      );
      await t.pump();
      if (find.byType(CircularProgressIndicator).evaluate().isEmpty) break;
    }
    return c;
  }

  for (final DjMode m in <DjMode>[DjMode.fiesta, DjMode.automix]) {
    testWidgets('${m.name}: ReGenial muestra sus subcarpetas', (t) async {
      await pump(t, m);
      expect(find.text(_kRadioMsg), findsNothing);
      expect(find.byKey(const Key('folder-row-80s Espanol')), findsOneWidget);
      expect(find.byKey(const Key('folder-row-Salsa')), findsOneWidget);
    });

    testWidgets('${m.name}: una hoja de Radio no deja el aviso de Radio', (
      t,
    ) async {
      await pump(t, m, browse: '$root${_s}Salsa');
      expect(find.text(_kRadioMsg), findsNothing);
      // En vez del aviso: las carpetas hermanas de ReGenial para escoger.
      expect(find.byKey(const Key('folder-row-80s Espanol')), findsOneWidget);
      expect(find.byKey(const Key('folder-row-Fiesta')), findsOneWidget);
    });
  }

  testWidgets('radio: una carpeta sin subcarpetas sigue con su aviso', (
    t,
  ) async {
    await pump(t, DjMode.radio, browse: '$root${_s}Salsa');
    expect(find.text(_kRadioMsg), findsOneWidget);
    expect(find.byKey(const Key('folder-row-80s Espanol')), findsNothing);
  });

  testWidgets('radio: ReGenial sigue mostrando sus subcarpetas', (t) async {
    await pump(t, DjMode.radio);
    expect(find.text(_kRadioMsg), findsNothing);
    expect(find.byKey(const Key('folder-row-80s Espanol')), findsOneWidget);
  });

  // ---- Android: pantalla completa de escoger estacion / carpeta (DIF-72) ----
  group('Android', () {
    setUp(() {
      debugVibeRootOverride = root;
      debugVibeHubScan = (String r) async => const <VibeGenre>[
        VibeGenre('Salsa', 1),
        VibeGenre('Fiesta', 1),
      ];
      debugTrackGenreIndexPath = '${tmp.path}${_s}idx.json';
      debugLibraryRoots = <String>[root];
      debugLibraryCacheRoot = '${tmp.path}${_s}LocalAppData${_s}cache';
      PlatformRegistry.debugForce(TargetOs.android);
    });

    tearDown(() {
      PlatformRegistry.debugReset();
      debugVibeRootOverride = null;
      debugVibeHubScan = null;
      debugTrackGenreIndexPath = null;
      debugLibraryRoots = null;
      debugLibraryCacheRoot = null;
    });

    Future<void> openFolders(
      WidgetTester t,
      DjMode mode, {
      String? browse,
    }) async {
      t.view.physicalSize = const Size(412, 892);
      t.view.devicePixelRatio = 1;
      addTearDown(t.view.reset);
      final ProviderContainer c = ProviderContainer(
        overrides: [
          djUiProvider.overrideWith(() => _Ui(mode)),
          liveDjProvider.overrideWith(_Live.new),
          folderChildrenProvider.overrideWith(
            (Ref ref, String dir) async => dir == root
                ? <FolderCardInfo>[
                    for (final String n in <String>['80s Espanol', 'Salsa'])
                      FolderCardInfo(path: '$root$_s$n', name: n, count: 3),
                  ]
                : const <FolderCardInfo>[],
          ),
        ],
      );
      addTearDown(c.dispose);
      await t.pumpWidget(
        UncontrolledProviderScope(
          container: c,
          child: MaterialApp(
            home: Builder(
              builder: (BuildContext ctx) => Scaffold(
                body: ElevatedButton(
                  key: const Key('open-picker'),
                  onPressed: () => showVibeHubSheet(ctx),
                  child: const Text('Estaciones'),
                ),
              ),
            ),
          ),
        ),
      );
      await t.runAsync(() async {
        await c.read(vibeHubProvider.notifier).refresh();
        await c.read(vibeHubProvider.notifier).setListenTab(kListenTabFolders);
        if (browse != null) {
          await c.read(vibeHubProvider.notifier).setFolderBrowse(browse);
        }
      });
      await t.tap(find.byKey(const Key('open-picker')));
      for (int i = 0; i < 20; i++) {
        await t.runAsync(
          () => Future<void>.delayed(const Duration(milliseconds: 10)),
        );
        await t.pump(const Duration(milliseconds: 60));
      }
    }

    for (final DjMode m in <DjMode>[DjMode.fiesta, DjMode.automix]) {
      testWidgets('${m.name}: una hoja muestra las carpetas de ReGenial', (
        t,
      ) async {
        await openFolders(t, m, browse: '$root${_s}Salsa');
        expect(find.text(_kRadioMsg), findsNothing);
        expect(
          find.byKey(const Key('android-folder-80s Espanol')),
          findsOneWidget,
        );
      });
    }

    testWidgets('radio: una hoja sigue con su aviso', (t) async {
      await openFolders(t, DjMode.radio, browse: '$root${_s}Salsa');
      expect(find.text(_kRadioMsg), findsOneWidget);
    });
  });
}
