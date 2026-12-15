// DIF-88 (Gabriel 2026-12-10, Android horizontal): cabecera ilegible ("CO..."
// cortado, pastillas diminutas, iconos sin nombre) y boton gris sin
// contraste. Pantalla real del telefono (LiveDjWorkspace, Android forzado)
// en Automix, Radio y Fiesta, letra normal y grande (x1.3).
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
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
  int clears = 0;
  final List<int> played = <int>[];
  @override
  LiveDjState build() => seed;
  @override
  Future<void> togglePlayPause() async {}
  @override
  Future<void> forceNext({int? queueIndex}) async {}
  @override
  Future<void> playTrackFromQueue(int index) async => played.add(index);
  @override
  void clearQueue() => clears++;
}

/// Las medidas de texto (cortes, alturas) solo valen con Segoe UI (laptop de
/// Gabriel); en CI Linux cae a la fuente de prueba y mide distinto.
final bool _hasUiFont = File(
  '${Platform.environment['WINDIR'] ?? r'C:\Windows'}\\Fonts\\segoeui.ttf',
).existsSync();
// _noFont: sin Segoe UI (CI Linux) se omite; se mide en la laptop.

void main() {
  late Directory tmp;
  late String root;

  setUpAll(() async {
    final String win = Platform.environment['WINDIR'] ?? r'C:\Windows';
    final Map<String, String> fonts = <String, String>{
      'Consolas': '$win\\Fonts\\consola.ttf',
      'Roboto': '$win\\Fonts\\segoeui.ttf',
    };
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
    tmp = Directory.systemTemp.createTempSync('gmx_letra_phone_');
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

  Future<_Live> pumpAt(
    WidgetTester t,
    Size size, {
    required TargetOs os,
  }) async {
    PlatformRegistry.debugForce(os);
    debugLiveDjForceMobile = os == TargetOs.android || os == TargetOs.ios;
    t.view.physicalSize = size;
    t.view.devicePixelRatio = 1;
    addTearDown(t.view.reset);
    final List<File> queue = <File>[
      for (final String n in <String>[
        'Willy Morrison - Good For Me',
        'Shania Twain - Still The One',
        'Faith Hill - Breathe',
        'Dido - Thank You',
        'Alanis Morissette - Ironic',
        'Natalie Imbruglia - Torn',
        'The Cranberries - Linger',
        'Sixpence None The Richer - Kiss Me',
      ])
        File('$root$_sep$n.mp3'),
    ];
    final _Live live = _Live(
      LiveDjState(
        currentTrackPath:
            '$root${_sep}Shania Twain - Man I Feel Like A Woman.mp3',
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
              DjLyricLine(0, 'Out where the river broke'),
              DjLyricLine(60000, 'From Kintore East to Yuendumu'),
              DjLyricLine(90000, 'The western desert lives and breathes'),
            ],
          ),
        ],
        child: MaterialApp(
          theme: GatoMixTheme.darkTheme,
          home: const LiveDjWorkspace(),
        ),
      ),
    );
    for (int i = 0; i < 8; i++) {
      await t.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 20)),
      );
      await t.pump();
    }
    return live;
  }

  // Desmonta y deja correr los timers de la vista (marquesinas, BPM: 45 s).
  Future<void> drain(WidgetTester t) async {
    await t.pumpWidget(const SizedBox());
    await t.pump(const Duration(seconds: 60));
  }

  Future<void> mode(WidgetTester t, DjMode m) async {
    final ProviderContainer c = ProviderScope.containerOf(
      t.element(find.byType(LiveDjWorkspace)),
    );
    await c.read(djUiProvider.notifier).setMode(m);
    for (int i = 0; i < 6; i++) {
      await t.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 20)),
      );
      await t.pump();
    }
  }

  // Gabriel 2026-12-10 (Android horizontal): la cabecera se veia con "CO..."
  // cortado, dos pastillas diminutas sin rotulo, un icono de ajustes y el
  // disco naranja sin nombre; el boton gris casi no se veia.
  for (final double scale in const <double>[1.0, 1.3])
    for (final Size size in const <Size>[Size(732, 360), Size(915, 412)])
      for (final DjMode m in DjMode.values) {
        testWidgets(
          '${m.name} ${size.width.toInt()}x${size.height.toInt()} '
          'letra x$scale: cabecera legible con rotulos y boton gris visible',
          (WidgetTester t) async {
            t.platformDispatcher.textScaleFactorTestValue = scale;
            addTearDown(t.platformDispatcher.clearTextScaleFactorTestValue);
            await pumpAt(t, size, os: TargetOs.android);
            await mode(t, m);
            final String p = m == DjMode.radio ? 'radio' : m.name;
            final Rect screen = t.getRect(find.byKey(Key('$p-screen')));
            final double headerBottom = screen.top + 64;
            // 1) Ningun texto de la cabecera cortado ("CO...").
            for (final Element e in find.byType(RichText).evaluate()) {
              final RenderParagraph r = e.renderObject! as RenderParagraph;
              final Rect box = r.localToGlobal(Offset.zero) & r.size;
              if (box.top >= headerBottom || box.height == 0) continue;
              expect(
                r.didExceedMaxLines,
                isFalse,
                reason: 'texto cortado: "${r.text.toPlainText()}"',
              );
            }
            // 2) Pestanas de modo a tamano legible (no diminutas).
            for (final String label in <String>['Automix', 'Radio', 'Fiesta']) {
              final Rect r = t.getRect(find.text(label).first);
              expect(
                r.height,
                greaterThanOrEqualTo(14 * scale - 0.5),
                reason: 'pestana $label diminuta: $r',
              );
            }
            // 3) Iconos de la cabecera con nombre visible y >= 40 dp de alto.
            final Map<String, String> named = <String, String>{
              // DIF-86: el menu de tres puntos reemplaza a Modo DJ (icono).
              'dj-lyrics-toggle': 'Letras',
              if (m != DjMode.radio) '$p-disc': 'Disco',
            };
            named.forEach((String k, String label) {
              final Finder f = find.byKey(Key(k));
              expect(f, findsOneWidget, reason: k);
              expect(
                find.descendant(of: f, matching: find.text(label)),
                findsOneWidget,
                reason: '$k sin rotulo "$label"',
              );
              expect(
                t.getRect(f).height,
                greaterThanOrEqualTo(40),
                reason: '$k chico: ${t.getRect(f)}',
              );
            });
            // 4) Boton de orden (gris) con contraste.
            final Icon sh = t.widget<Icon>(
              find.descendant(
                of: find.byKey(Key('$p-shuffle')),
                matching: find.byType(Icon),
              ),
            );
            expect(
              sh.color!.a,
              greaterThanOrEqualTo(0.6),
              reason: 'boton de orden casi invisible: ${sh.color}',
            );
            expect(t.takeException(), isNull, reason: 'overflow o error');
            await drain(t);
          },
          skip: !_hasUiFont, // sin Segoe UI (CI Linux) se omite
        );
      }

  testWidgets('iPhone 844x390 x1.3: cabecera con rotulos y sin cortes', (
    WidgetTester t,
  ) async {
    t.platformDispatcher.textScaleFactorTestValue = 1.3;
    addTearDown(t.platformDispatcher.clearTextScaleFactorTestValue);
    await pumpAt(t, const Size(844, 390), os: TargetOs.ios);
    for (final String k in <String>['automix-disc', 'dj-options-menu']) {
      expect(t.getRect(find.byKey(Key(k))).height, greaterThanOrEqualTo(40));
    }
    expect(find.text('Disco'), findsOneWidget);
    // DIF-86: Modo DJ vive dentro del menu de tres puntos.
    expect(find.text('Modo DJ'), findsNothing);
    expect(t.takeException(), isNull);
    await drain(t);
  });
}
