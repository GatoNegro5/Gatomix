// DESCUBRE-2: dialogo "Guardar ... en..." con carpeta sugerida arriba,
// buscador sin tildes y Scrollbar visible. Todo en %TEMP%, sin red ni
// audio; nunca toca el ReGenial real.
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:gatomix/core/folder_router.dart' show debugRegenialRoot;
import 'package:gatomix/core/genre_stations.dart';
import 'package:gatomix/core/library_guard.dart';
import 'package:gatomix/core/platform/platform_registry.dart';
import 'package:gatomix/core/radio_one_click.dart' show debugRadioDeferredPath;
import 'package:gatomix/providers/curator_provider.dart';
import 'package:gatomix/providers/livedj_provider.dart';
import 'package:gatomix/providers/session_provider.dart';
import 'package:gatomix/services/smart_discovery_service.dart';
import 'package:gatomix/ui/widgets/radio_track_actions.dart';

final String _s = Platform.pathSeparator;

String _j(List<String> parts) => parts.join(_s);

const List<String> _folderNames = <String>[
  '80s',
  '80s/80s Baladas',
  '80s/80s Disco',
  '80s/80s Eurodance',
  '80s/80s Hip Hop',
  '80s/80s Pop',
  '80s/80s Punk',
  '80s/80s Rock',
  '80s Espanol',
  '80s Ingles',
  'Actualidad',
  'Actualidad/Reggaetón',
  'Baladas',
  'Baladas/En Español',
  'Rock',
  'Salsa',
  'Salsa/Salsa Dura',
  'Tropical',
  'Zouk',
];

// Live DJ falso: leer liveDjProvider real exige MediaKit.ensureInitialized.
class _FakeLiveDj extends LiveDjNotifier {
  @override
  LiveDjState build() => LiveDjState();
}

void main() {
  late Directory tmp;
  late String root;
  late String inbox;
  late String src;

  void seed({String? stationId, String? subGenreId, String genre = 'Salsa'}) {
    CuratorInboxStore(inbox).save(
      CuratorInboxData(
        entries: <CuratorEntry>[
          CuratorEntry(
            id: 'a',
            title: 'Cancion',
            genre: genre,
            file: src,
            status: CuratorStatus.pending,
            addedAt: '2026-12-20',
            stationId: stationId,
            subGenreId: subGenreId,
          ),
        ],
        lastRun: const <String, String>{},
      ),
    );
  }

  setUp(() {
    tmp = Directory.systemTemp.createTempSync('gmx_d2_');
    addTearDown(() {
      try {
        tmp.deleteSync(recursive: true);
      } catch (_) {}
    });
    final String music = _j(<String>[tmp.path, 'Music']);
    root = _j(<String>[music, 'ReGenial']);
    inbox = _j(<String>[tmp.path, 'Inbox']);
    for (final String f in _folderNames) {
      Directory(
        _j(<String>[root, ...f.split('/')]),
      ).createSync(recursive: true);
    }
    src = _j(<String>[inbox, 'Cancion.mp3']);
    File(src)
      ..createSync(recursive: true)
      ..writeAsBytesSync(<int>[1, 2, 3]);
    final String state = _j(<String>[tmp.path, 'state.json']);
    debugVibeRootOverride = root;
    debugRegenialRoot = root;
    debugVibeStatePath = state;
    debugTrackGenreIndexPath = _j(<String>[tmp.path, kTrackGenreIndexName]);
    debugLibraryRoots = <String>[_j(<String>[tmp.path, 'Protected'])];
    debugLibraryCacheRoot = _j(<String>[tmp.path, 'cache']);
    debugDiscoveryDiscardPath = _j(<String>[tmp.path, 'discards.json']);
    debugCuratorService = SmartDiscoveryService(
      inboxDir: inbox,
      search: (String q) async => const <DiscoveryCandidate>[],
      download: (DiscoveryCandidate c, String p) async {},
    );
    debugRadioDeferredPath = _j(<String>[tmp.path, 'deferred.json']);
    debugCuratorRegister = (String path, String genre) async {};
    CuratorNotifier.debugLyricFetcher = (String audio) async {};
    CuratorNotifier.debugReleaseDelay = Duration.zero;
    CuratorNotifier.debugDesktopMasterDelay = Duration.zero;
    CuratorNotifier.debugMasterRunner = (String _) async {};
    PlatformRegistry.debugForce(TargetOs.windows);
    seed();
  });

  tearDown(() {
    PlatformRegistry.debugReset();
    debugVibeRootOverride = null;
    debugRegenialRoot = null;
    debugVibeStatePath = null;
    debugTrackGenreIndexPath = null;
    debugLibraryRoots = null;
    debugLibraryCacheRoot = null;
    debugDiscoveryDiscardPath = null;
    debugCuratorService = null;
    debugRadioDeferredPath = null;
    debugCuratorRegister = null;
    CuratorNotifier.debugLyricFetcher = null;
    CuratorNotifier.debugReleaseDelay = const Duration(milliseconds: 600);
    CuratorNotifier.debugDesktopMasterDelay = const Duration(seconds: 18);
    CuratorNotifier.debugMasterRunner = null;
  });

  Future<void> openDialog(WidgetTester t) async {
    await t.pumpWidget(
      ProviderScope(
        overrides: <Override>[liveDjProvider.overrideWith(_FakeLiveDj.new)],
        child: MaterialApp(
          home: Scaffold(
            body: RadioTrackActions(path: src, onSkip: () async {}),
          ),
        ),
      ),
    );
    await t.pump();
    await t.tap(find.byKey(const Key('radio-save')));
    await t.pump();
    // #16: 1er toque marca pendiente y muestra "Cambiar"; tocar "Cambiar" abre el selector.
    expect(find.byKey(const Key('radio-save-change')), findsOneWidget);
    await t.tap(find.byKey(const Key('radio-save-change')));
    // Listar las carpetas tarda un tiempo variable: esperar a que abra.
    final Finder dialog = find.byKey(const Key('radio-accept-folders'));
    for (int i = 0; i < 150 && dialog.evaluate().isEmpty; i++) {
      await t.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 100)),
      );
      await t.pump();
    }
    expect(dialog, findsOneWidget);
  }

  Future<void> settleSave(WidgetTester t) async {
    await t.pumpAndSettle();
    // #16: el guardado diferido se ejecuta al cambiar de pista.
    final CuratorNotifier cur = ProviderScope.containerOf(
      t.element(find.byType(RadioTrackActions)),
      listen: false,
    ).read(curatorProvider.notifier);
    await t.runAsync(
      () => cur.handleTrackChanged(_j(<String>[tmp.path, 'otra.mp3'])),
    );
    await t.pump();
    await t.pumpWidget(const SizedBox());
    await t.pump(const Duration(seconds: 60));
  }

  List<String> optionLabels(WidgetTester t) => <String>[
    for (final SimpleDialogOption o in t.widgetList<SimpleDialogOption>(
      find.byType(SimpleDialogOption),
    ))
      _textIn(t, find.byWidget(o)),
  ];

  test('helper: coincidencia -> carpeta; sin coincidencia -> null', () async {
    final List<RegenialAcceptFolder> folders = await regenialAcceptFolders();
    expect(folders.length, greaterThan(15));
    expect(
      suggestAcceptFolder(
        folders: folders,
        stationId: 'momento',
        subGenreId: 'Reggaetón',
      ),
      _j(<String>[root, 'Actualidad', 'Reggaetón']),
    );
    expect(
      suggestAcceptFolder(folders: folders, genre: 'Reggaeton'),
      _j(<String>[root, 'Actualidad', 'Reggaetón']),
    );
    expect(
      suggestAcceptFolder(
        folders: folders,
        stationId: 'rock',
        subGenreId: 'Grunge',
      ),
      isNull,
    );
    expect(
      suggestAcceptFolder(
        folders: const <RegenialAcceptFolder>[],
        stationId: 'momento',
        subGenreId: 'Reggaetón',
      ),
      isNull,
    );
  });

  testWidgets('>15 carpetas: Scrollbar visible y carpeta tras la 10 se elige', (
    WidgetTester t,
  ) async {
    await openDialog(t);
    final Finder bar = find.descendant(
      of: find.byKey(const Key('radio-accept-folders')),
      matching: find.byType(Scrollbar),
    );
    expect(bar, findsOneWidget);
    expect(t.widget<Scrollbar>(bar).thumbVisibility, isTrue);
    expect(find.text('Zouk'), findsNothing, reason: 'Zouk queda bajo el pliegue');
    final Finder listScroll = find
        .descendant(
          of: find.byKey(const Key('radio-accept-folders')),
          matching: find.byType(Scrollable),
        )
        .last;
    for (int i = 0;
        i < 20 && find.text('Zouk').evaluate().isEmpty;
        i++) {
      await t.drag(listScroll, const Offset(0, -120));
      await t.pump();
    }
    expect(find.text('Zouk'), findsOneWidget);
    await t.tap(find.text('Zouk'));
    await settleSave(t);
    expect(File(_j(<String>[root, 'Zouk', 'Cancion.mp3'])).existsSync(), isTrue);
  });

  testWidgets('sugerida primera, encima de 80s y sin duplicado', (
    WidgetTester t,
  ) async {
    seed(stationId: 'momento', subGenreId: 'Reggaetón', genre: 'Reggaeton');
    await openDialog(t);
    final Finder sug = find.byKey(const Key('descubre-folder-suggested'));
    expect(sug, findsOneWidget);
    expect(
      find.descendant(of: sug, matching: find.text('Actualidad / Reggaetón')),
      findsOneWidget,
    );
    expect(find.text('Actualidad / Reggaetón'), findsOneWidget);
    expect(
      t.getTopLeft(sug).dy,
      lessThan(t.getTopLeft(find.text('80s')).dy),
    );
    final List<String> labels = optionLabels(t);
    expect(labels.first, contains('Actualidad / Reggaetón'));
    await t.tap(sug);
    await settleSave(t);
    expect(
      File(
        _j(<String>[root, 'Actualidad', 'Reggaetón', 'Cancion.mp3']),
      ).existsSync(),
      isTrue,
    );
  });

  testWidgets('buscar "reggaeton" sin tilde filtra y devuelve la ruta', (
    WidgetTester t,
  ) async {
    await openDialog(t);
    final Finder search = find.byKey(const Key('descubre-folder-search'));
    expect(search, findsOneWidget);
    await t.enterText(search, 'reggaeton');
    await t.pump();
    await t.pump();
    expect(find.text('Actualidad / Reggaetón'), findsOneWidget);
    expect(find.text('80s'), findsNothing);
    expect(find.text('Salsa'), findsNothing);
    await t.tap(find.text('Actualidad / Reggaetón'));
    await settleSave(t);
    expect(
      File(
        _j(<String>[root, 'Actualidad', 'Reggaetón', 'Cancion.mp3']),
      ).existsSync(),
      isTrue,
    );
  });
}

String _textIn(WidgetTester t, Finder f) {
  final Iterable<Text> ts = t.widgetList<Text>(
    find.descendant(of: f, matching: find.byType(Text)),
  );
  return ts.map((Text x) => x.data ?? '').join(' ');
}
