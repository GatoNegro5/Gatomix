// DIF-90 (Gabriel 2026-12-10): la captura de Gabriel era la VISTA DISCO
// (LiveDjFolderPlaylist, boton disco naranja) en Android horizontal.
import 'dart:io';

import 'package:flutter/material.dart';
import 'dart:ui' as ui;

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
import 'package:gatomix/ui/workspaces/livedj_sort_button.dart';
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
      'MaterialIcons':
          r'C:\src\flutter\bin\cache\artifacts\material_fonts\materialicons-regular.otf',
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

  String tag = 'disco';

  Future<void> shot(WidgetTester t, String name) async {
    final RenderRepaintBoundary b = t.allRenderObjects
        .whereType<RenderRepaintBoundary>()
        .first;
    await t.runAsync(() async {
      final ui.Image img = await b.toImage();
      final ByteData? d = await img.toByteData(format: ui.ImageByteFormat.png);
      // Solo en la laptop de Gabriel; en CI (Linux) no se escribe nada.
      if (!Directory(r'C:\Users\ASUS\Music\Laboratorio').existsSync()) return;
      final Directory out = Directory(
        r'C:\Users\ASUS\Music\Laboratorio\dif85\capturas',
      )..createSync(recursive: true);
      File('${out.path}\\$name.png').writeAsBytesSync(d!.buffer.asUint8List());
    });
  }

  Future<void> openDisc(WidgetTester t) async {
    final ProviderContainer c = ProviderScope.containerOf(
      t.element(find.byType(LiveDjWorkspace)),
    );
    c.read(liveDjPlaylistViewProvider.notifier).state = true;
    for (int i = 0; i < 6; i++) {
      await t.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 20)),
      );
      await t.pump();
    }
  }

  // Textos: nada cortado ("CO...") y tamano legible.
  void expectReadable(WidgetTester t, Finder f, String what, double minSize) {
    expect(f, findsOneWidget, reason: '$what no se ve');
    final RenderParagraph r = t.renderObject<RenderParagraph>(
      find.descendant(of: f, matching: find.byType(RichText)).first,
    );
    expect(r.didExceedMaxLines, isFalse, reason: '$what cortado');
    final double size = r.text.style?.fontSize ?? 14;
    final double scale = r.textScaler.scale(size) / size;
    final double drawn = r.size.height;
    expect(
      drawn,
      greaterThanOrEqualTo(minSize * (scale > 1 ? 1.2 : 1) - 0.5),
      reason: '$what diminuto: alto $drawn',
    );
  }

  for (final double scale in const <double>[1.0, 1.3]) {
    for (final Size size in const <Size>[Size(732, 360), Size(915, 412)]) {
      for (final TargetOs os in const <TargetOs>[
        TargetOs.android,
        TargetOs.ios,
      ]) {
        testWidgets(
          'vista disco ${os.name} ${size.width.toInt()} x$scale: COLA completa, '
          'pastillas legibles de 44 dp, orden con contraste',
          (WidgetTester t) async {
            t.platformDispatcher.textScaleFactorTestValue = scale;
            addTearDown(t.platformDispatcher.clearTextScaleFactorTestValue);
            await pumpAt(t, size, os: os);
            await openDisc(t);
            // 1) "COLA (8)" completo.
            final Finder cola = find.textContaining('COLA (');
            expect(cola, findsOneWidget);
            expectReadable(t, cola, 'COLA', 12);
            // 2) Pastillas Radio y Nuevas con texto legible y 44 dp.
            for (final (Key k, String label) in <(Key, String)>[
              (const Key('radio-discovery-toggle'), 'Radio'),
              (const ValueKey<String>('curator-inbox-button'), 'Nuevas'),
            ]) {
              final Finder chip = find.byKey(k);
              expect(chip, findsOneWidget, reason: label);
              expect(
                t.getRect(chip).height,
                greaterThanOrEqualTo(44),
                reason: 'pastilla $label baja: ${t.getRect(chip)}',
              );
              expectReadable(
                t,
                find.descendant(of: chip, matching: find.text(label)),
                'pastilla $label',
                12,
              );
            }
            // 3) Modo DJ y Disco con su nombre, sin tapar la cabecera.
            for (final (Key k, String label) in <(Key, String)>[
              // DIF-86: menu de tres puntos (solo icono) en vez de Modo DJ.
              (const Key('disco-volver'), 'Disco'),
            ]) {
              final Finder b = find.byKey(k);
              expect(
                find.descendant(of: b, matching: find.text(label)),
                findsOneWidget,
                reason: '$label sin rotulo',
              );
              expect(t.getRect(b).height, greaterThanOrEqualTo(44));
              final Rect colaR = t.getRect(cola);
              expect(
                t.getRect(b).overlaps(colaR),
                isFalse,
                reason: '$label tapa COLA',
              );
              for (final Key ck in <Key>[
                const Key('radio-discovery-toggle'),
                const ValueKey<String>('curator-inbox-button'),
              ]) {
                expect(
                  t.getRect(b).overlaps(t.getRect(find.byKey(ck))),
                  isFalse,
                  reason: '$label tapa una pastilla',
                );
              }
            }
            // 4) Boton de orden (gris) con contraste white70.
            final Icon sort = t.widget<Icon>(
              find.descendant(
                of: find.byType(LiveDjSortButton),
                matching: find.byIcon(Icons.sort),
              ),
            );
            expect(
              sort.color!.a,
              greaterThanOrEqualTo(0.6),
              reason: 'orden casi invisible: ${sort.color}',
            );
            expect(t.takeException(), isNull, reason: 'overflow o error');
            await shot(
              t,
              '${tag}_${os.name}_${size.width.toInt()}_x${scale.toString().replaceAll('.', '')}',
            );
            await drain(t);
          },
          skip: !_hasUiFont, // sin Segoe UI (CI Linux) se omite
        );
      }
    }
  }
}
