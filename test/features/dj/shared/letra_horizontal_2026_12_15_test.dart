import 'package:gatomix/ui/workspaces/dj_mode_bar.dart';
import 'package:gatomix/ui/vibe_hub_view.dart';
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
// 2026-12-15 (Gabriel, captura celular horizontal Radio): con Letras la
// letra quedaba en el recuadro de la portada y la linea activa salia cortada.
import 'package:gatomix/ui/workspaces/dj_mode_bar.dart';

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

const String kLongLine =
    'I was a creature before I could stand on my own and remember everything';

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
    tmp = Directory.systemTemp.createTempSync('gmx_letra_h_');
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
              DjLyricLine(60000, kLongLine),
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

  const String pre0 = '';

  Future<void> turnLyricsOn(WidgetTester t, ProviderContainer c) async {
    if (!c.read(djUiProvider).lyrics) {
      c.read(djUiProvider.notifier).toggleLyrics();
    }
    await settle(t, 10);
    expect(c.read(djUiProvider).lyrics, isTrue);
  }

  for (final (String label, TargetOs os) p in <(String, TargetOs)>[
    ('Android', TargetOs.android),
    ('iPhone', TargetOs.ios),
  ]) {
    for (final DjMode mode in <DjMode>[
      DjMode.radio,
      DjMode.automix,
      DjMode.fiesta,
    ]) {
      final String pre = mode.name;
      testWidgets(
        'Letra horizontal ${p.$1} ${mode.name} 1024x461: panel amplio, linea larga sin cortar',
        (WidgetTester t) async {
          await scene(
            t,
            os: p.$2,
            size: const Size(1024, 461),
            mode: mode,
            body: (WidgetTester t, ProviderContainer c) async {
              final Rect q0 = t.getRect(find.byKey(Key('$pre-queue-list')));
              await turnLyricsOn(t, c);
              final Finder panel = find.byKey(Key('$pre-lyrics'));
              expect(panel, findsOneWidget);
              final Rect pr = t.getRect(panel);
              // Panel amplio: toda la columna izquierda, no el recuadro de la portada.
              expect(
                pr.width,
                greaterThanOrEqualTo(480),
                reason: 'panel angosto: $pr',
              );
              expect(
                pr.height,
                greaterThanOrEqualTo(110),
                reason: 'panel bajo: $pr',
              );
              final Finder act = find.byKey(Key('$pre-lyrics-active'));
              expect(act, findsOneWidget);
              final Text tx = t.widget<Text>(act);
              expect(tx.data, kLongLine);
              expect(tx.overflow, isNot(TextOverflow.ellipsis));
              expect(tx.maxLines, isNull);
              final Rect ar = t.getRect(act);
              expect(
                pr.contains(ar.topLeft) &&
                    pr.contains(ar.bottomRight - const Offset(0.5, 0.5)),
                isTrue,
                reason: 'linea activa fuera del panel: $ar en $pr',
              );
              // La linea larga ocupa mas de un renglon (ajuste completo).
              expect(
                ar.height,
                greaterThan(tx.style!.fontSize! * 1.2 * 1.5 * 0.6),
                reason: 'linea activa: $ar',
              );
              // Progreso, cancion actual y cola quieta.
              expect(find.byKey(Key('$pre-progress')), findsOneWidget);
              expect(find.byKey(Key('$pre-title')), findsOneWidget);
              expect(t.getRect(find.byKey(Key('$pre-queue-list'))), q0);
              if (mode == DjMode.radio) {
                expect(find.byKey(const Key('radio-next')), findsOneWidget);
              }
              expect(t.takeException(), isNull);
            },
          );
        },
      );
    }

    testWidgets(
      'Letra vertical ${p.$1} 461x1024: Dj sin letras en los 3 modos',
      (WidgetTester t) async {
        for (final DjMode mode in <DjMode>[
          DjMode.radio,
          DjMode.automix,
          DjMode.fiesta,
        ]) {
          await scene(
            t,
            os: p.$2,
            size: const Size(461, 1024),
            mode: mode,
            body: (WidgetTester t, ProviderContainer c) async {
              await turnLyricsOn(t, c);
              expect(find.byKey(const Key('dj-lyrics-toggle')), findsNothing);
              expect(find.byKey(Key('${mode.name}-lyrics')), findsNothing);
              expect(find.byType(DjLyricsPanel), findsNothing);
              expect(find.byKey(Key('${mode.name}-cover')), findsOneWidget);
              expect(t.takeException(), isNull);
            },
          );
        }
      },
    );
  }
}
