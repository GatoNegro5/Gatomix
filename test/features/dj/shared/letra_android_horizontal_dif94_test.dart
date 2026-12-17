import 'dart:io';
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
    // fuente fija Roboto del SDK
    Directory d = File(Platform.resolvedExecutable).parent;
    String? fontsDir;
    for (int i = 0; i < 8 && fontsDir == null; i++) {
      final Directory c = Directory(
        '${d.path}${_sep}bin${_sep}cache${_sep}artifacts${_sep}material_fonts',
      );
      if (File('${c.path}${_sep}roboto-regular.ttf').existsSync()) {
        fontsDir = c.path;
      }
      d = d.parent;
    }
    if (fontsDir == null ||
        !File('$fontsDir${_sep}roboto-regular.ttf').existsSync()) {
      throw StateError('No se encontro Roboto del SDK de Flutter');
    }
    Future<void> load(String family, List<String> files) async {
      final FontLoader fl = FontLoader(family);
      for (final String n in files) {
        final File f = File('$fontsDir$_sep$n');
        if (!f.existsSync()) continue;
        fl.addFont(
          Future<ByteData>.value(ByteData.sublistView(f.readAsBytesSync())),
        );
      }
      await fl.load();
    }

    await load('Consolas', <String>[
      'roboto-regular.ttf',
      'roboto-bold.ttf',
      'roboto-medium.ttf',
    ]);
    await load('MaterialIcons', <String>['MaterialIcons-Regular.otf']);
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

  Future<void> turnLyricsOn(WidgetTester t, ProviderContainer c) async {
    if (!c.read(djUiProvider).lyrics) {
      c.read(djUiProvider.notifier).toggleLyrics();
    }
    await settle(t, 10);
    expect(c.read(djUiProvider).lyrics, isTrue);
  }

  double scaleOf(WidgetTester t, String pre) {
    final Finder act = find.byKey(Key('$pre-lyrics-active'));
    return t.getRect(act).height / t.getSize(act).height;
  }

  Rect rectOf(WidgetTester t, String key) {
    final Finder f = find.byKey(Key(key));
    expect(f, findsOneWidget, reason: key);
    return t.getRect(f);
  }

  const List<Size> kSizes = <Size>[Size(915, 412), Size(800, 360)];

  for (final Size sz in kSizes) {
    final String ss = '${sz.width.toInt()}x${sz.height.toInt()}';
    testWidgets(
      'DIF-94 Android radio horizontal $ss con Letras: escala 1, Sigue y controles visibles',
      (WidgetTester t) async {
        await scene(
          t,
          os: TargetOs.android,
          size: sz,
          mode: DjMode.radio,
          body: (WidgetTester t, ProviderContainer c) async {
            await turnLyricsOn(t, c);
            final double s = scaleOf(t, 'radio');
            final Rect panel = rectOf(t, 'radio-lyrics');
            debugPrint(
              'DIF94 Android radio $ss escala=${s.toStringAsFixed(3)} panel=${panel.height.toStringAsFixed(1)}',
            );
            expect(
              s,
              greaterThanOrEqualTo(0.99),
              reason: 'la letra se encoge: escala ${s.toStringAsFixed(3)}',
            );
            expect(panel.width, greaterThanOrEqualTo(sz.width * 0.5));
            final Rect chip = rectOf(t, 'radio-genre-chip');
            final Rect title = rectOf(t, 'radio-title');
            expect(chip.top, lessThan(title.bottom));
            expect(chip.bottom, greaterThan(title.top));
            expect(title.width, greaterThan(40), reason: 'titulo $title');
            final Rect next = rectOf(t, 'radio-next');
            final Rect play = rectOf(t, 'radio-play');
            final Rect prog = rectOf(t, 'radio-progress');
            for (final Rect r in <Rect>[next, play, prog, title]) {
              expect(r.top, greaterThanOrEqualTo(0));
              expect(r.bottom, lessThanOrEqualTo(sz.height));
              expect(r.left, greaterThanOrEqualTo(0));
              expect(r.right, lessThanOrEqualTo(sz.width));
            }
            expect(play.height, greaterThanOrEqualTo(40));
            expect(
              prog.width,
              greaterThanOrEqualTo(80),
              reason: 'progreso $prog',
            );
            expect(
              next.width,
              greaterThanOrEqualTo(150),
              reason: 'Sigue $next',
            );
            expect(
              play.right,
              lessThanOrEqualTo(next.left),
              reason: 'controles tapan Sigue',
            );
            debugPrint(
              'DIF94 Android radio $ss libre bajo Pause=${(sz.height - play.bottom).toStringAsFixed(1)}',
            );
            expect(t.takeException(), isNull);
          },
        );
      },
    );
  }

  // Automix y Fiesta: su horizontal vive en dj_phone_screen.dart (compartido);
  // no se toca. Se comprueba que Android sigue igual que iPhone.
  for (final DjMode mode in <DjMode>[DjMode.automix, DjMode.fiesta]) {
    final String pre = mode.name;
    for (final Size sz in kSizes) {
      final String ss = '${sz.width.toInt()}x${sz.height.toInt()}';
      testWidgets(
        'DIF-94 $pre horizontal $ss con Letras: Android igual que iPhone',
        (WidgetTester t) async {
          double? android;
          double? ios;
          await scene(
            t,
            os: TargetOs.android,
            size: sz,
            mode: mode,
            body: (WidgetTester t, ProviderContainer c) async {
              await turnLyricsOn(t, c);
              android = scaleOf(t, pre);
              expect(t.takeException(), isNull);
            },
          );
          await scene(
            t,
            os: TargetOs.ios,
            size: sz,
            mode: mode,
            body: (WidgetTester t, ProviderContainer c) async {
              await turnLyricsOn(t, c);
              ios = scaleOf(t, pre);
              expect(t.takeException(), isNull);
            },
          );
          debugPrint(
            'DIF94 $pre $ss escala Android=${android!.toStringAsFixed(3)} iPhone=${ios!.toStringAsFixed(3)}',
          );
          expect(android!, closeTo(ios!, 0.005));
        },
      );
    }
  }

  for (final Size sz in kSizes) {
    final String ss = '${sz.width.toInt()}x${sz.height.toInt()}';
    testWidgets(
      'DIF-94 iPhone radio horizontal $ss con Letras: sin cambio (chip encima del titulo, Sigue abajo)',
      (WidgetTester t) async {
        await scene(
          t,
          os: TargetOs.ios,
          size: sz,
          mode: DjMode.radio,
          body: (WidgetTester t, ProviderContainer c) async {
            await turnLyricsOn(t, c);
            final double s = scaleOf(t, 'radio');
            final Rect chip = rectOf(t, 'radio-genre-chip');
            final Rect title = rectOf(t, 'radio-title');
            final Rect panel = rectOf(t, 'radio-lyrics');
            final Rect next = rectOf(t, 'radio-next');
            final Rect play = rectOf(t, 'radio-play');
            debugPrint(
              'DIF94 iPhone radio $ss escala=${s.toStringAsFixed(3)} panel=${panel.height.toStringAsFixed(1)}',
            );
            expect(
              chip.bottom,
              lessThanOrEqualTo(title.top + 0.5),
              reason: 'iPhone: el chip debe seguir encima del titulo',
            );
            expect(
              next.top,
              greaterThanOrEqualTo(play.bottom - 0.5),
              reason: 'iPhone: Sigue debe seguir debajo de los controles',
            );
            expect(
              next.width,
              closeTo(panel.width, 1),
              reason: 'iPhone: Sigue debe seguir a todo el ancho',
            );
            expect(t.takeException(), isNull);
          },
        );
      },
    );
  }
}
