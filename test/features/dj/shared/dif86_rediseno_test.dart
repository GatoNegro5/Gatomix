import 'package:gatomix/ui/workspaces/dj_mode_bar.dart';
import 'package:gatomix/ui/vibe_hub_view.dart';
// DIF-86 (Gabriel 2026-12-10): regresion del rediseno de la pantalla Dj.
import 'dart:io';

import 'package:gatomix/core/fiesta_dance.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:gatomix/core/dj_lyrics.dart';
import 'package:gatomix/core/genre_stations.dart';
import 'package:gatomix/core/platform/platform_registry.dart';
import 'package:gatomix/providers/dj_ui_provider.dart';
import 'package:gatomix/providers/livedj_provider.dart';
import 'package:gatomix/providers/session_provider.dart';
import 'package:gatomix/providers/theme_provider.dart';
import 'package:gatomix/providers/vibe_hub_provider.dart';
import 'package:gatomix/ui/workspaces/livedj_bpm_badge.dart';
import 'package:gatomix/ui/workspaces/livedj_spotify_panel.dart';
import 'package:gatomix/ui/workspaces/livedj_workspace.dart';

final String _sep = Platform.pathSeparator;

class _Live extends LiveDjNotifier {
  _Live(this.seed);
  final LiveDjState seed;
  @override
  LiveDjState build() => seed;
  @override
  Future<void> togglePlayPause() async {}
  @override
  Future<void> forceNext({int? queueIndex}) async {}
  @override
  Future<void> playTrackFromQueue(int index) async {}
}

void main() {
  late Directory tmp;
  late String root;

  setUpAll(() async {
    final String win = Platform.environment['WINDIR'] ?? r'C:\Windows';
    final Map<String, String> fonts = <String, String>{
      'Consolas': '$win\\Fonts\\consola.ttf',
      'Roboto': '$win\\Fonts\\segoeui.ttf',
      'Segoe UI': '$win\\Fonts\\segoeui.ttf',
    };
    final String fr = Platform.environment['FLUTTER_ROOT'] ?? '';
    fonts['MaterialIcons'] =
        '$fr\\bin\\cache\\artifacts\\material_fonts\\MaterialIcons-Regular.otf';
    for (final MapEntry<String, String> e in fonts.entries) {
      final File f = File(e.value);
      if (!f.existsSync()) continue;
      await (FontLoader(e.key)..addFont(
            Future<ByteData>.value(ByteData.sublistView(f.readAsBytesSync())),
          ))
          .load();
    }
  });

  setUp(() {
    tmp = Directory.systemTemp.createTempSync('gmx_dif86_');
    forgetLiveDjBpm('');
    root = '${tmp.path}${_sep}A';
    Directory(root).createSync(recursive: true);
    final String state = '${tmp.path}${_sep}state.json';
    debugDjUiPath = '${tmp.path}${_sep}DjPlaylists$_sep$kDjUiFileName';
    DjUiNotifier.debugResetColdStart();
    debugVibeRootOverride = root;
    debugVibeStatePath = state;
    debugVibeHubStatePath = state;
    debugStationSessionsPath = '${tmp.path}${_sep}sessions.json';
    debugTrackGenreIndexPath = '${tmp.path}$_sep$kTrackGenreIndexName';
    debugFolderListenPath = '${tmp.path}${_sep}folder.json';
    debugStationFeed = (String k, StationFeed f, int n) async =>
        const <String>[];
  });

  tearDown(() {
    debugDjUiPath = null;
    debugVibeRootOverride = null;
    debugVibeStatePath = null;
    debugVibeHubStatePath = null;
    debugStationSessionsPath = null;
    debugTrackGenreIndexPath = null;
    debugFolderListenPath = null;
    debugStationFeed = null;
    debugLiveDjForceMobile = null;
    PlatformRegistry.debugReset();
    try {
      tmp.deleteSync(recursive: true);
    } catch (_) {}
  });

  Future<void> settle(WidgetTester t, [int n = 8]) async {
    for (int i = 0; i < n; i++) {
      await t.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 25)),
      );
      await t.pump(const Duration(milliseconds: 60));
    }
  }

  Future<void> scene(
    WidgetTester t, {
    required TargetOs os,
    required Size size,
    required DjMode mode,
    required Future<void> Function(WidgetTester t, ProviderContainer c) body,
  }) async {
    PlatformRegistry.debugForce(os);
    debugLiveDjForceMobile = os == TargetOs.android || os == TargetOs.ios;
    t.view.physicalSize = size;
    t.view.devicePixelRatio = 1;
    addTearDown(t.view.reset);
    final List<File> queue = <File>[
      for (final String n in <String>[
        'Karol G - Tusa',
        'Daddy Yankee - Gasolina',
        'Bad Bunny - Titi Me Pregunto',
        'J Balvin - Mi Gente',
        'Feid - Normal',
        'Maluma - Felices los 4',
        'Rauw Alejandro - Todo de Ti',
        'Shakira - Chantaje',
        'Ozuna - Taki Taki',
        'Becky G - Mayores',
      ])
        File('$root$_sep$n (96 BPM).mp3'),
    ];
    final _Live live = _Live(
      LiveDjState(
        currentTrackPath: '$root${_sep}Rosalía - Despechá (Remix) (98 BPM).mp3',
        isPlaying: true,
        mixStrategy: LiveDjMixStrategy.sequential,
        position: const Duration(seconds: 74),
        duration: const Duration(seconds: 231),
        queue: queue,
      ),
    );
    await t.pumpWidget(
      ProviderScope(
        overrides: [
          liveDjSpotifyModeProvider.overrideWith((ref) => true),
          liveDjProvider.overrideWith(() => live),
          djLyricsProvider.overrideWith(
            (ref, String path) async => const <DjLyricLine>[
              DjLyricLine(0, 'Despecha, despecha, despecha'),
              DjLyricLine(60000, 'Baila como si nadie te mirara'),
              DjLyricLine(90000, 'Que la noche es larga'),
            ],
          ),
        ],
        child: MaterialApp(
          theme: GatoMixTheme.darkTheme,
          home: const LiveDjWorkspace(),
        ),
      ),
    );
    await settle(t);
    final ProviderContainer c = ProviderScope.containerOf(
      t.element(find.byType(LiveDjWorkspace)),
    );
    await c.read(djUiProvider.notifier).setMode(mode);
    await settle(t, 10);
    await body(t, c);
    await t.pumpWidget(const SizedBox());
    await t.pump(const Duration(seconds: 60));
  }

  Future<void> openMenu(WidgetTester t) async {
    await t.tap(find.byKey(const Key('dj-options-menu')));
    await settle(t, 4);
  }

  Future<void> closeMenu(WidgetTester t) async {
    await t.tapAt(const Offset(5, 5));
    await settle(t, 4);
  }

  const Size win = Size(1366, 768);
  const Size land = Size(915, 412);

  for (final (String label, TargetOs os, Size size) p
      in <(String, TargetOs, Size)>[
        ('Windows', TargetOs.windows, win),
        ('macOS', TargetOs.macos, win),
        ('Android', TargetOs.android, land),
        ('iPhone', TargetOs.ios, land),
      ]) {
    final bool desk = p.$2 == TargetOs.windows || p.$2 == TargetOs.macos;
    const String pre = 'fiesta';

    testWidgets('DIF-86 ${p.$1} Fiesta: sin ruido, portada grande, menu', (
      WidgetTester t,
    ) async {
      await scene(
        t,
        os: p.$2,
        size: p.$3,
        mode: DjMode.fiesta,
        body: (WidgetTester t, ProviderContainer c) async {
          // Puntos 2, 3, 4, 5, 6 y 10: nada de esto queda a la vista.
          expect(find.byKey(const Key('fiesta-dance-bar')), findsNothing);
          expect(find.byKey(const Key('fiesta-review-open')), findsNothing);
          expect(find.byKey(const Key('hub-fiesta-review')), findsNothing);
          expect(find.byKey(const Key('vibe-hub-descubre-card')), findsNothing);
          expect(find.byKey(const Key('folder-play-mother')), findsNothing);
          expect(find.textContaining('Modo Fiesta:'), findsNothing);
          expect(find.textContaining('Escuchar'), findsNothing);
          expect(find.byKey(const Key('livedj-mode-dj-button')), findsNothing);
          // Punto 5: un solo menu de tres puntos.
          expect(find.byKey(const Key('dj-options-menu')), findsOneWidget);
          expect(find.byKey(const Key('dj-lyrics-toggle')), findsOneWidget);
          // Punto 8: portada protagonista.
          final Size cover = t.getSize(find.byKey(const Key('$pre-cover')));
          expect(
            cover.width,
            greaterThanOrEqualTo(desk ? 200 : 150),
            reason: 'portada chica: $cover',
          );
          expect(find.byKey(const Key('$pre-progress')), findsOneWidget);
          if (desk) {
            // Punto 9: escritorio estilo Spotify con "Sigue".
            expect(find.byKey(const Key('$pre-next')), findsOneWidget);
            expect(
              find.textContaining('Sigue', findRichText: true),
              findsOneWidget,
            );
            expect(
              find.textContaining('continuación', findRichText: true),
              findsOneWidget,
            );
          }
          expect(t.takeException(), isNull);
        },
      );
    });

    testWidgets(
      'DIF-86 ${p.$1} Fiesta: menu tiene filtro (Auto por defecto), Revisar opcional y Modo DJ',
      (WidgetTester t) async {
        await scene(
          t,
          os: p.$2,
          size: p.$3,
          mode: DjMode.fiesta,
          body: (WidgetTester t, ProviderContainer c) async {
            expect(c.read(vibeHubProvider).fiestaDance, FiestaDanceMode.auto);
            await openMenu(t);
            expect(find.byKey(const Key('dj-menu-modo-dj')), findsOneWidget);
            expect(find.byKey(const Key('dj-menu-dance-0')), findsOneWidget);
            expect(find.byKey(const Key('dj-menu-dance-1')), findsOneWidget);
            expect(find.byKey(const Key('dj-menu-dance-2')), findsOneWidget);
            expect(find.byKey(const Key('dj-menu-revisar')), findsOneWidget);
            expect(find.text('Revisar Fiesta (opcional)'), findsOneWidget);
            expect(
              find.text('No hace falta: en Auto la fiesta suena sola'),
              findsOneWidget,
            );
            // Control real: elegir "Todas" desde el menu.
            await t.ensureVisible(find.byKey(const Key('dj-menu-dance-2')));
            await settle(t, 2);
            await t.tap(find.byKey(const Key('dj-menu-dance-2')));
            await settle(t, 6);
            expect(c.read(vibeHubProvider).fiestaDance, FiestaDanceMode.todas);
            // Revisar Fiesta (opcional) abre el dialogo desde el menu.
            await openMenu(t);
            await t.ensureVisible(find.byKey(const Key('dj-menu-revisar')));
            await settle(t, 2);
            await t.tap(find.byKey(const Key('dj-menu-revisar')));
            await settle(t, 6);
            expect(
              find.byKey(const Key('fiesta-review-dialog')),
              findsOneWidget,
            );
            await t.tap(find.byKey(const Key('fiesta-review-close')));
            await settle(t, 6);
            // Modo DJ desde el menu.
            await openMenu(t);
            await t.ensureVisible(find.byKey(const Key('dj-menu-modo-dj')));
            await settle(t, 2);
            await t.tap(find.byKey(const Key('dj-menu-modo-dj')));
            await settle(t, 6);
            expect(
              find.byKey(const Key('livedj-mode-dj-panel')),
              findsOneWidget,
            );
            expect(t.takeException(), isNull);
          },
        );
      },
    );

    testWidgets(
      'DIF-86 ${p.$1}: Letras mantiene progreso, cola quieta y (escritorio) Sigue',
      (WidgetTester t) async {
        await scene(
          t,
          os: p.$2,
          size: p.$3,
          mode: DjMode.fiesta,
          body: (WidgetTester t, ProviderContainer c) async {
            final Rect q0 = t.getRect(find.byKey(const Key('$pre-queue-list')));
            final Rect p0 = t.getRect(find.byKey(const Key('$pre-progress')));
            await t.tap(find.byKey(const Key('dj-lyrics-toggle')));
            await settle(t, 10);
            expect(c.read(djUiProvider).lyrics, isTrue);
            // Punto 7: progreso visible, cola en el mismo lugar.
            expect(find.byKey(const Key('$pre-progress')), findsOneWidget);
            if (desk) {
              expect(t.getRect(find.byKey(const Key('$pre-progress'))), p0);
            }
            expect(t.getRect(find.byKey(const Key('$pre-queue-list'))), q0);
            if (desk) {
              expect(find.byKey(const Key('$pre-lyrics')), findsOneWidget);
              expect(find.byKey(const Key('$pre-next')), findsOneWidget);
            }
            await t.tap(find.byKey(const Key('dj-lyrics-toggle')));
            await settle(t, 10);
            expect(t.getRect(find.byKey(const Key('$pre-queue-list'))), q0);
            if (desk) {
              expect(t.getRect(find.byKey(const Key('$pre-progress'))), p0);
            }
            expect(t.takeException(), isNull);
          },
        );
      },
    );
  }

  testWidgets('DIF-86 Automix: el menu no muestra opciones de Fiesta', (
    WidgetTester t,
  ) async {
    await scene(
      t,
      os: TargetOs.windows,
      size: win,
      mode: DjMode.automix,
      body: (WidgetTester t, ProviderContainer c) async {
        expect(find.byKey(const Key('automix-screen')), findsOneWidget);
        await openMenu(t);
        expect(find.byKey(const Key('dj-menu-modo-dj')), findsOneWidget);
        expect(find.byKey(const Key('dj-menu-dance-0')), findsNothing);
        expect(find.byKey(const Key('dj-menu-revisar')), findsNothing);
        await closeMenu(t);
        expect(t.takeException(), isNull);
      },
    );
  });

  // Gabriel 2026-12-14 (t771u): proporciones nuevas; lo que suena manda.
  for (final (String label, TargetOs os) p in <(String, TargetOs)>[
    ('Windows', TargetOs.windows),
    ('macOS', TargetOs.macos),
  ]) {
    testWidgets(
      'DIF-86 ${p.$1} Fiesta: proporciones t771u (portada, titulo, progreso, panel, cola)',
      (WidgetTester t) async {
        await scene(
          t,
          os: p.$2,
          size: win,
          mode: DjMode.fiesta,
          body: (WidgetTester t, ProviderContainer c) async {
            final Size cover = t.getSize(find.byKey(const Key('fiesta-cover')));
            expect(
              cover.height,
              greaterThanOrEqualTo(440),
              reason: 'portada chica: $cover',
            );
            expect(cover.width, closeTo(cover.height, 1));
            final Text title = t.widget<Text>(
              find.byKey(const Key('fiesta-title')),
            );
            // Gabriel 2026-12-23: el titulo se ajusta (44 a 26 px, hasta 2 lineas) para
            // leerse completo; ver dj_fit_title_test.dart.
            expect(title.style?.fontSize ?? 0, greaterThanOrEqualTo(26));
            final Text artist = t.widget<Text>(
              find.byKey(const Key('fiesta-artist')),
            );
            expect(artist.style?.fontSize ?? 0, greaterThanOrEqualTo(20));
            final SliderThemeData st = t
                .widget<SliderTheme>(
                  find.descendant(
                    of: find.byKey(const Key('fiesta-progress')),
                    matching: find.byType(SliderTheme),
                  ),
                )
                .data;
            expect(st.trackHeight ?? 0, greaterThanOrEqualTo(8));
            final RoundSliderThumbShape thumb =
                st.thumbShape! as RoundSliderThumbShape;
            expect(thumb.enabledThumbRadius, greaterThanOrEqualTo(9));
            final double progW = t
                .getSize(find.byKey(const Key('fiesta-progress')))
                .width;
            expect(progW, greaterThanOrEqualTo(500));
            final double libW = t.getSize(find.byType(VibeHubView)).width;
            expect(
              libW,
              lessThanOrEqualTo(280),
              reason: 'panel izquierdo ancho: $libW',
            );
            final Rect stage = t.getRect(find.byKey(const Key('fiesta-cover')));
            final Rect q = t.getRect(
              find.byKey(const Key('fiesta-queue-list')),
            );
            expect(
              stage.height,
              greaterThan(q.height * 2),
              reason: 'la cola ocupa demasiado',
            );
            final double rowH = t
                .getSize(find.byKey(const Key('fiesta-queue-row-0')))
                .height;
            expect(rowH, lessThanOrEqualTo(52));
            expect(t.takeException(), isNull);
          },
        );
      },
    );
  }

  for (final (String label, TargetOs os) p in <(String, TargetOs)>[
    ('Android', TargetOs.android),
    ('iPhone', TargetOs.ios),
  ]) {
    testWidgets('DIF-86 ${p.$1} horizontal Fiesta: proporciones t771u', (
      WidgetTester t,
    ) async {
      await scene(
        t,
        os: p.$2,
        size: land,
        mode: DjMode.fiesta,
        body: (WidgetTester t, ProviderContainer c) async {
          final Size cover = t.getSize(find.byKey(const Key('fiesta-cover')));
          expect(
            cover.height,
            greaterThanOrEqualTo(300),
            reason: 'portada chica: $cover',
          );
          final Text title = t.widget<Text>(
            find.byKey(const Key('fiesta-title')),
          );
          expect(title.style?.fontSize ?? 0, greaterThanOrEqualTo(26));
          final SliderThemeData st = t
              .widget<SliderTheme>(
                find.descendant(
                  of: find.byKey(const Key('fiesta-progress')),
                  matching: find.byType(SliderTheme),
                ),
              )
              .data;
          expect(st.trackHeight ?? 0, greaterThanOrEqualTo(5));
          final double qW = t
              .getSize(find.byKey(const Key('fiesta-queue-list')))
              .width;
          expect(
            qW,
            lessThanOrEqualTo(land.width * 0.37),
            reason: 'cola ancha: $qW',
          );
          expect(t.takeException(), isNull);
        },
      );
    });

    // Gabriel 2026-12-14 (t772u): en el telefono vertical no salen las letras.
    testWidgets(
      'DIF-86 ${p.$1} vertical Fiesta: sin panel ni boton de Letras, cola quieta',
      (WidgetTester t) async {
        await scene(
          t,
          os: p.$2,
          size: const Size(412, 915),
          mode: DjMode.fiesta,
          body: (WidgetTester t, ProviderContainer c) async {
            expect(find.byKey(const Key('dj-lyrics-toggle')), findsNothing);
            final Rect q0 = t.getRect(
              find.byKey(const Key('fiesta-queue-list')),
            );
            // Aunque Letras quedo activado (p. ej. desde el horizontal), en vertical no se muestra.
            c.read(djUiProvider.notifier).toggleLyrics();
            await settle(t, 10);
            expect(c.read(djUiProvider).lyrics, isTrue);
            expect(find.byKey(const Key('fiesta-lyrics')), findsNothing);
            expect(find.byType(DjLyricsPanel), findsNothing);
            expect(find.byKey(const Key('fiesta-cover')), findsOneWidget);
            expect(t.getRect(find.byKey(const Key('fiesta-queue-list'))), q0);
            // Al girar a horizontal, las letras vuelven con su boton.
            t.view.physicalSize = land;
            await settle(t, 10);
            expect(find.byKey(const Key('dj-lyrics-toggle')), findsOneWidget);
            expect(find.byKey(const Key('fiesta-lyrics')), findsOneWidget);
            expect(t.takeException(), isNull);
          },
        );
      },
    );
  }
}
