// DIF-72 (Gabriel 2026-12-09): en Android la ventana para escoger genero o
// carpeta era una hoja del 70 % donde no se veia nada. Ahora es una pagina a
// pantalla completa estilo Explorar de Spotify: pestanas Generos | Carpetas,
// tarjetas grandes, sub-generos en fichas de 48 dp y carpetas en filas
// grandes. Todo en %TEMP%, sin red ni audio. Solo cambia la UI de Android.
import 'dart:async';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:gatomix/core/folder_cards.dart';
import 'package:gatomix/core/genre_stations.dart';
import 'package:gatomix/core/library_guard.dart';
import 'package:gatomix/core/platform/platform_registry.dart';
import 'package:gatomix/core/radio_listen.dart';
import 'package:gatomix/providers/livedj_provider.dart';
import 'package:gatomix/providers/session_provider.dart';
import 'package:gatomix/providers/vibe_hub_provider.dart';
import 'package:gatomix/ui/folder_listen_view.dart';
import 'package:gatomix/ui/vibe_hub_view.dart';

class _Live extends LiveDjNotifier {
  _Live(this.seed);
  final LiveDjState seed;
  @override
  LiveDjState build() => seed;
}

final String _s = Platform.pathSeparator;

/// Todas las pistas de un plan: la que arranca y la cola.
List<String> _all(StationPlan p) => <String>[
  if (p.currentTrackPath != null) p.currentTrackPath!,
  ...p.queue,
];

void _mp3(String path) {
  File(path)
    ..createSync(recursive: true)
    ..writeAsBytesSync(List<int>.filled(64, 7));
}

void main() {
  late Directory tmp;
  late String music;
  late String root;
  final List<StationPlan> plans = <StationPlan>[];
  final List<StationPlan> folderPlans = <StationPlan>[];

  setUp(() {
    tmp = Directory.systemTemp.createTempSync('gmx_dif72_');
    music = '${tmp.path}${_s}Music';
    root = '$music${_s}ReGenial';
    for (final String g in <String>['Salsa', 'Rock', 'Balada']) {
      for (final String n in <String>['a', 'b', 'c']) {
        _mp3('$root$_s$g$_s$g $n.mp3');
      }
    }
    final String state = '${tmp.path}${_s}state.json';
    debugVibeRootOverride = root;
    debugVibeStatePath = state;
    debugVibeHubStatePath = state;
    debugVibeHubScan = (String r) async => const <VibeGenre>[
      VibeGenre('Salsa', 3),
      VibeGenre('Rock', 3),
      VibeGenre('Balada', 3),
    ];
    debugStationSessionsPath = '${tmp.path}${_s}sessions.json';
    debugFolderListenPath = '${tmp.path}${_s}folder_listen.json';
    debugTrackGenreIndexPath = '${tmp.path}$_s$kTrackGenreIndexName';
    debugLibraryRoots = <String>[root];
    debugLibraryCacheRoot = '${tmp.path}${_s}LocalAppData${_s}cache';
    debugFolderCardsRoot = music;
    plans.clear();
    folderPlans.clear();
    debugStationPlay = (StationPlan p) async => plans.add(p);
    debugFolderPlay = (StationPlan p) async => folderPlans.add(p);
    PlatformRegistry.debugForce(TargetOs.android);
  });

  tearDown(() {
    PlatformRegistry.debugReset();
    debugVibeRootOverride = null;
    debugVibeStatePath = null;
    debugVibeHubStatePath = null;
    debugVibeHubScan = null;
    debugStationSessionsPath = null;
    debugFolderListenPath = null;
    debugTrackGenreIndexPath = null;
    debugLibraryRoots = null;
    debugLibraryCacheRoot = null;
    debugFolderCardsRoot = null;
    debugStationPlay = null;
    debugFolderPlay = null;
    debugStationFeed = null;
    debugStationLive = null;
    debugStationToggle = null;
    try {
      tmp.deleteSync(recursive: true);
    } catch (_) {}
  });

  Finder k(String key) => find.byKey(Key(key));

  Future<void> settle(WidgetTester t, {int n = 12}) async {
    for (int i = 0; i < n; i++) {
      await t.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 10)),
      );
      await t.pump(const Duration(milliseconds: 60));
    }
  }

  /// Abre la pantalla de generos como lo hace el boton del telefono.
  Future<ProviderContainer> open(
    WidgetTester t,
    Size size, {
    bool tapOpen = true,
  }) async {
    t.view.physicalSize = size;
    t.view.devicePixelRatio = 1;
    addTearDown(t.view.reset);
    final ProviderContainer c = ProviderContainer(
      overrides: [
        liveDjProvider.overrideWith(() => _Live(LiveDjState(isPlaying: true))),
        // Las carpetas de ReGenial (sin el analisis de energia del disco).
        folderChildrenProvider.overrideWith(
          (Ref ref, String dir) async => dir == root
              ? <FolderCardInfo>[
                  for (final String n in <String>['Balada', 'Rock', 'Salsa'])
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
              body: Center(
                child: ElevatedButton(
                  key: const Key('open-picker'),
                  onPressed: () => showVibeHubSheet(ctx),
                  child: const Text('Estaciones'),
                ),
              ),
            ),
          ),
        ),
      ),
    );
    await t.runAsync(() => c.read(vibeHubProvider.notifier).refresh());
    if (tapOpen) {
      await t.tap(k('open-picker'));
      await settle(t);
    }
    return c;
  }

  /// La tarjeta es tocable y esta dentro de la pantalla.
  void expectInside(WidgetTester t, Finder f, Size size) {
    final Rect r = t.getRect(f);
    expect(r.left, greaterThanOrEqualTo(0));
    expect(r.top, greaterThanOrEqualTo(0));
    expect(r.right, lessThanOrEqualTo(size.width));
    expect(r.bottom, lessThanOrEqualTo(size.height));
  }

  /// Una estacion con canciones y varios generos (Tropical).
  GenreStation withSongs(ProviderContainer c) =>
      c.read(vibeHubProvider).stations.firstWhere(
        (GenreStation s) => s.count > 0 && s.subGenres.length >= 2,
      );

  const Size small = Size(360, 640);
  const Size big = Size(411, 891);

  testWidgets('Android: abre una pagina a pantalla completa, no una hoja', (
    WidgetTester t,
  ) async {
    await open(t, small);
    expect(k('android-station-picker'), findsOneWidget);
    expect(t.getSize(k('android-station-picker')), small);
    expect(find.byType(BottomSheet), findsNothing);
    expect(find.byType(VibeHubView), findsNothing);
    expect(t.takeException(), isNull);
  });

  testWidgets('otras plataformas conservan la hoja de siempre', (
    WidgetTester t,
  ) async {
    PlatformRegistry.debugForce(TargetOs.ios);
    await open(t, small);
    expect(find.byType(BottomSheet), findsOneWidget);
    expect(find.byType(VibeHubView), findsOneWidget);
    expect(k('android-station-picker'), findsNothing);
    expect(t.takeException(), isNull);
  });

  for (final Size size in <Size>[small, big]) {
    testWidgets(
      'Generos ${size.width.toInt()}x${size.height.toInt()}: tarjetas '
      'grandes con nombre y cantidad, DESCUBRE aparte, sin overflow',
      (WidgetTester t) async {
        final ProviderContainer c = await open(t, size);
        final List<GenreStation> st = c.read(vibeHubProvider).stations;
        expect(st.length, greaterThanOrEqualTo(2));
        expect(k('android-tab-generos'), findsOneWidget);
        expect(k('android-tab-carpetas'), findsOneWidget);
        expect(t.getSize(k('android-tab-generos')).height, greaterThan(47));
        expect(k('android-descubre-card'), findsOneWidget);
        expect(find.text('/DESCUBRE'), findsOneWidget);
        for (final GenreStation s in st) {
          final Finder card = k('android-st-${s.key}');
          await t.ensureVisible(card);
          await t.pump(const Duration(milliseconds: 300));
          expect(card, findsOneWidget);
          expectInside(t, card, size);
          // Tarjeta grande: se lee y se toca sin mirar.
          expect(t.getSize(card).height, greaterThanOrEqualTo(120));
          expect(t.getSize(card).width, greaterThanOrEqualTo(140));
          expect(
            find.descendant(of: card, matching: find.text(s.title)),
            findsOneWidget,
          );
          expect(
            find.descendant(
              of: card,
              matching: find.text(s.count == 1 ? '1 canción' : '${s.count} canciones'),
            ),
            findsOneWidget,
          );
          expect(
            find.descendant(of: card, matching: find.text('Ajustar')),
            findsOneWidget,
          );
        }
        expect(t.takeException(), isNull);
      },
    );
  }

  testWidgets('un toque en la tarjeta reproduce la estacion y cierra', (
    WidgetTester t,
  ) async {
    final ProviderContainer c = await open(t, small);
    final GenreStation a = withSongs(c);
    await t.tap(k('android-st-${a.key}'));
    await settle(t, n: 20);
    expect(plans, hasLength(1));
    expect(c.read(vibeHubProvider).activeStation, a.key);
    expect(k('android-station-picker'), findsNothing);
    expect(t.takeException(), isNull);
  });

  testWidgets('la estacion activa se ve marcada en la tarjeta', (
    WidgetTester t,
  ) async {
    final ProviderContainer c = await open(t, small);
    final GenreStation a = withSongs(c);
    expect(k('android-mark-${a.key}'), findsNothing);
    unawaited(
      c.read(vibeHubProvider.notifier).tapStation(a.key, a.subGenres),
    );
    await settle(t, n: 20);
    expect(k('android-mark-${a.key}'), findsOneWidget);
    for (final GenreStation o in c.read(vibeHubProvider).stations) {
      if (o.key != a.key) expect(k('android-mark-${o.key}'), findsNothing);
    }
  });

  for (final Size size in <Size>[small, big]) {
    testWidgets(
      'Ajustar ${size.width.toInt()}x${size.height.toInt()}: fichas de '
      'minimo 48 dp, se marcan y desmarcan, sin overflow',
      (WidgetTester t) async {
        final ProviderContainer c = await open(t, size);
        final GenreStation a = withSongs(c);
        await t.tap(k('android-adjust-${a.key}'));
        await settle(t);
        expect(k('android-adjust-sheet'), findsOneWidget);
        // d3c6fe4: "Todas" es el respaldo interno y esta oculta en el panel.
        final List<String> vis = stationVisibleSubs(a.subGenres);
        expect(vis, isNotEmpty);
        expect(vis.any(isHiddenFallbackSub), isFalse);
        for (final String g in vis) {
          final Finder chip = k('android-chip-$g');
          expect(chip, findsOneWidget);
          final Size cs = t.getSize(chip);
          expect(cs.height, greaterThanOrEqualTo(48));
          expect(cs.width, greaterThanOrEqualTo(48));
          expectInside(t, chip, size);
        }
        final String g0 = vis.first;
        final Finder chip = k('android-chip-$g0');
        final bool before = find
            .descendant(of: chip, matching: find.byIcon(Icons.check))
            .evaluate()
            .isNotEmpty;
        await t.tap(chip);
        await settle(t, n: 4);
        final bool after = find
            .descendant(of: k('android-chip-$g0'), matching: find.byIcon(Icons.check))
            .evaluate()
            .isNotEmpty;
        expect(after, !before);
        expect(t.getSize(k('android-adjust-play')).height, greaterThanOrEqualTo(48));
        expect(t.takeException(), isNull);
      },
    );
  }

  testWidgets('mantener pulsada la tarjeta tambien abre los sub-generos', (
    WidgetTester t,
  ) async {
    final ProviderContainer c = await open(t, small);
    final GenreStation a = withSongs(c);
    await t.longPress(k('android-st-${a.key}'));
    await settle(t);
    expect(k('android-adjust-sheet'), findsOneWidget);
    expect(plans, isEmpty);
  });

  testWidgets('Reproducir con los generos marcados usa solo esos', (
    WidgetTester t,
  ) async {
    final ProviderContainer c = await open(t, small);
    final GenreStation a = withSongs(c);
    await t.tap(k('android-adjust-${a.key}'));
    await settle(t);
    // Primero todos en visto; se deja solo el primero.
    final List<String> vis = stationVisibleSubs(a.subGenres);
    for (final String g in vis.skip(1)) {
      await t.tap(k('android-chip-$g'));
      await settle(t, n: 3);
    }
    await t.tap(k('android-adjust-play'));
    await settle(t, n: 20);
    expect(plans, hasLength(1));
    final StationPlan p = plans.first;
    expect(_all(p).length, a.subCounts[vis.first] ?? 0);
    expect(k('android-station-picker'), findsNothing);
  });

  testWidgets('sin ningun genero marcado avisa y no reproduce', (
    WidgetTester t,
  ) async {
    final ProviderContainer c = await open(t, small);
    final GenreStation a = withSongs(c);
    await t.tap(k('android-adjust-${a.key}'));
    await settle(t);
    for (final String g in stationVisibleSubs(a.subGenres)) {
      if (find
          .descendant(of: k('android-chip-$g'), matching: find.byIcon(Icons.check))
          .evaluate()
          .isNotEmpty) {
        await t.tap(k('android-chip-$g'));
        await settle(t, n: 3);
      }
    }
    await t.tap(k('android-adjust-play'));
    await settle(t, n: 6);
    expect(k('android-adjust-empty'), findsOneWidget);
    expect(plans, isEmpty);
  });

  testWidgets('Reiniciar lista aparece en Ajustar cuando hay progreso', (
    WidgetTester t,
  ) async {
    final ProviderContainer c = await open(t, small);
    final GenreStation a = withSongs(c);
    final VibeHubNotifier n = c.read(vibeHubProvider.notifier);
    await t.tap(k('android-adjust-${a.key}'));
    await settle(t);
    expect(
      k('android-adjust-reset'),
      n.hasStationProgress(a.key) ? findsOneWidget : findsNothing,
    );
    await t.tap(k('android-adjust-play'));
    await settle(t, n: 20);
    await t.tap(k('open-picker'));
    await settle(t);
    await t.tap(k('android-adjust-${a.key}'));
    await settle(t);
    expect(n.hasStationProgress(a.key), isTrue);
    expect(k('android-adjust-reset'), findsOneWidget);
    expect(t.getSize(k('android-adjust-reset')).height, greaterThanOrEqualTo(48));
    expect(t.takeException(), isNull);
  });

  testWidgets('DESCUBRE: tarjeta propia con contador y boton Revisar de 48 dp', (
    WidgetTester t,
  ) async {
    await open(t, small);
    expect(k('android-descubre-count'), findsOneWidget);
    expect(find.text(descubreCountLabel(0)), findsOneWidget);
    expect(t.getSize(k('android-descubre-inbox')).height, greaterThanOrEqualTo(48));
    expectInside(t, k('android-descubre-card'), small);
  });

  for (final Size size in <Size>[small, big]) {
    testWidgets(
      'Carpetas ${size.width.toInt()}x${size.height.toInt()}: filas grandes, '
      'tocar reproduce, la flecha abre, sin overflow',
      (WidgetTester t) async {
        final ProviderContainer c = await open(t, size);
        await t.tap(k('android-tab-carpetas'));
        await settle(t, n: 20);
        expect(c.read(vibeHubProvider).listenTab, kListenTabFolders);
        for (final String name in <String>['Balada', 'Rock', 'Salsa']) {
          final Finder row = k('android-folder-$name');
          expect(row, findsOneWidget);
          expect(t.getSize(row).height, greaterThanOrEqualTo(64));
          expectInside(t, row, size);
          expect(find.descendant(of: row, matching: find.text(name)), findsOneWidget);
          expect(
            find.descendant(of: row, matching: find.textContaining('3 canciones')),
            findsOneWidget,
          );
          expect(t.getSize(k('android-folder-open-$name')).height, greaterThanOrEqualTo(48));
        }
        // La flecha abre la carpeta (misma logica de Por carpetas).
        await t.tap(k('android-folder-open-Salsa'));
        await settle(t, n: 6);
        expect(c.read(vibeHubProvider).folderBrowse, '$root${_s}Salsa');
        expect(t.takeException(), isNull);
      },
    );
  }

  testWidgets('Carpetas: tocar la fila reproduce la carpeta en Shuffle', (
    WidgetTester t,
  ) async {
    await open(t, small);
    await t.tap(k('android-tab-carpetas'));
    await settle(t, n: 20);
    await t.tap(k('android-folder-Rock'));
    await settle(t, n: 30);
    expect(folderPlans, hasLength(1));
    expect(
      _all(folderPlans.first).every((String p) => p.contains('Rock')),
      isTrue,
    );
    expect(_all(folderPlans.first).length, 3);
    expect(k('android-station-picker'), findsNothing);
  });

  testWidgets('Carpetas: dentro de una carpeta hay boton grande para reproducirla', (
    WidgetTester t,
  ) async {
    final ProviderContainer c = await open(t, small);
    await t.tap(k('android-tab-carpetas'));
    await settle(t, n: 20);
    unawaited(
      c.read(vibeHubProvider.notifier).setFolderBrowse('$root${_s}Salsa'),
    );
    await settle(t, n: 10);
    expect(k('android-crumb-0'), findsOneWidget);
    expect(k('android-crumb-1'), findsOneWidget);
    expect(t.getSize(k('android-folder-play-here')).height, greaterThanOrEqualTo(48));
    await t.tap(k('android-folder-play-here'));
    await settle(t, n: 30);
    expect(folderPlans, hasLength(1));
    expect(_all(folderPlans.first).length, 3);
  });

  testWidgets('cambiar de pestana usa la pestana guardada del Hub', (
    WidgetTester t,
  ) async {
    final ProviderContainer c = await open(t, small, tapOpen: false);
    await t.runAsync(
      () => c.read(vibeHubProvider.notifier).setListenTab(kListenTabFolders),
    );
    await t.tap(k('open-picker'));
    await settle(t, n: 20);
    expect(k('android-folder-Rock'), findsOneWidget);
    await t.tap(k('android-tab-generos'));
    await settle(t, n: 10);
    expect(c.read(vibeHubProvider).listenTab, kListenTabGenres);
    expect(k('android-descubre-card'), findsOneWidget);
  });

  testWidgets('letra grande del sistema (130 %): sin overflow en las 3 vistas', (
    WidgetTester t,
  ) async {
    t.platformDispatcher.textScaleFactorTestValue = 1.3;
    addTearDown(t.platformDispatcher.clearTextScaleFactorTestValue);
    final ProviderContainer c = await open(t, small);
    for (final GenreStation s in c.read(vibeHubProvider).stations) {
      await t.ensureVisible(k('android-st-${s.key}'));
      await t.pump(const Duration(milliseconds: 100));
    }
    await t.tap(k('android-adjust-${withSongs(c).key}'));
    await settle(t);
    expect(k('android-adjust-sheet'), findsOneWidget);
    await t.tapAt(const Offset(10, 10));
    await settle(t, n: 6);
    await t.tap(k('android-tab-carpetas'));
    await settle(t, n: 20);
    expect(k('android-folder-Rock'), findsOneWidget);
    expect(t.takeException(), isNull);
  });

  testWidgets('el boton cerrar vuelve a la pantalla anterior', (
    WidgetTester t,
  ) async {
    await open(t, small);
    await t.tap(k('android-picker-close'));
    await settle(t, n: 10);
    expect(k('android-station-picker'), findsNothing);
    expect(k('open-picker'), findsOneWidget);
  });
}
