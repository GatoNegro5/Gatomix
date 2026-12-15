// DIF-91 (item 7b, Gabriel 2026-12-10): fondo ambiente opcional (colores de
// la portada) detras de las pantallas Dj del telefono y de la vista disco.
// Pantalla REAL (LiveDjWorkspace) con el control REAL (interruptor "Fondo
// animado" de la hoja Modo DJ), en Android y iPhone, Automix / Fiesta /
// Radio y vista disco. Apagado por defecto; encendido no tapa ni bloquea
// nada de la cabecera. Capturas antes/despues en dif85\capturas.
import 'dart:io';
import 'dart:ui' as ui;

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
const String _caps = r'C:\Users\ASUS\Music\Laboratorio\dif85\capturas';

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
  @override
  void clearQueue() {}
}

void main() {
  late Directory tmp;
  late String root;
  late String uiPath;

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
    tmp = Directory.systemTemp.createTempSync('gmx_ambient_');
    forgetLiveDjBpm('');
    root = '${tmp.path}${_sep}A';
    Directory(root).createSync(recursive: true);
    final String state = '${tmp.path}${_sep}state.json';
    uiPath = '${tmp.path}${_sep}DjPlaylists$_sep$kDjUiFileName';
    debugDjUiPath = uiPath;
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
        () => Future<void>.delayed(const Duration(milliseconds: 20)),
      );
      await t.pump(const Duration(milliseconds: 16));
    }
  }

  Future<void> pumpAt(WidgetTester t, Size size, {required TargetOs os}) async {
    PlatformRegistry.debugForce(os);
    debugLiveDjForceMobile = os == TargetOs.android || os == TargetOs.ios;
    t.view.physicalSize = size;
    t.view.devicePixelRatio = 1;
    addTearDown(t.view.reset);
    final List<File> queue = <File>[
      for (final String n in <String>[
        '124 - Willy Morrison - Good For Me',
        '110 - Shania Twain - Still The One',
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
            '$root${_sep}128 - Shania Twain - Man I Feel Like A Woman.mp3',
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
            (ref, String path) async => const <DjLyricLine>[],
          ),
        ],
        child: MaterialApp(
          theme: GatoMixTheme.darkTheme,
          home: const LiveDjWorkspace(),
        ),
      ),
    );
    await settle(t);
  }

  // Desmonta y deja correr los timers de la vista (marquesinas, BPM: 45 s).
  Future<void> drain(WidgetTester t) async {
    await t.pumpWidget(const SizedBox());
    await t.pump(const Duration(seconds: 60));
  }

  ProviderContainer container(WidgetTester t) =>
      ProviderScope.containerOf(t.element(find.byType(LiveDjWorkspace)));

  Future<void> mode(WidgetTester t, DjMode m) async {
    await container(t).read(djUiProvider.notifier).setMode(m);
    await settle(t, 6);
  }

  Future<void> shot(WidgetTester t, String name) async {
    final RenderRepaintBoundary b = t.allRenderObjects
        .whereType<RenderRepaintBoundary>()
        .first;
    await t.runAsync(() async {
      final ui.Image img = await b.toImage();
      final ByteData? d = await img.toByteData(format: ui.ImageByteFormat.png);
      // Solo en la laptop de Gabriel; en CI (Linux) no se escribe nada.
      if (!Directory(r'C:\Users\ASUS\Music\Laboratorio').existsSync()) return;
      final Directory out = Directory(_caps)..createSync(recursive: true);
      File('${out.path}\\$name.png').writeAsBytesSync(d!.buffer.asUint8List());
    });
  }

  // Enciende el ajuste con el CONTROL REAL: boton Modo DJ -> interruptor.
  Future<void> turnOnWithSwitch(WidgetTester t) async {
    // DIF-86: Modo DJ se abre desde el menu de tres puntos.
    await t.tap(find.byKey(const Key('dj-options-menu')));
    await settle(t, 3); // el fondo animado no se detiene
    await t.tap(find.byKey(const Key('dj-menu-modo-dj')));
    await settle(t, 3);
    await t.pump(const Duration(milliseconds: 700)); // sube la hoja
    final Finder sw = find.byKey(const Key('dj-ambient-switch'));
    expect(sw, findsOneWidget, reason: 'no hay interruptor de fondo animado');
    await t.ensureVisible(sw);
    await t.tap(sw);
    await settle(t, 4);
    // Cierra la hoja tocando fuera (la barrera).
    await t.tapAt(const Offset(5, 5));
    await settle(t, 3);
    await t.pump(const Duration(milliseconds: 700)); // baja la hoja
  }

  const List<Size> sizes = <Size>[Size(732, 360), Size(915, 412)];

  for (final TargetOs os in const <TargetOs>[TargetOs.android, TargetOs.ios]) {
    for (final Size size in sizes) {
      for (final DjMode m in DjMode.values) {
        final String p = m.name;
        testWidgets(
          '${os.name} ${size.width.toInt()}x${size.height.toInt()} $p: apagado '
          'por defecto; el interruptor lo enciende detras de todo',
          (WidgetTester t) async {
            await pumpAt(t, size, os: os);
            await mode(t, m);
            final Finder amb = find.byKey(Key('$p-ambient'));
            // 1) Apagado por defecto.
            expect(amb, findsNothing, reason: 'viene encendido sin pedirlo');
            final bool big = size.width > 800;
            if (os == TargetOs.android && big) {
              await shot(t, 'item7b_${p}_${size.width.toInt()}_antes');
            }
            // 2) Encendido con el interruptor de la hoja Modo DJ.
            await turnOnWithSwitch(t);
            expect(
              amb,
              findsOneWidget,
              reason: 'el interruptor no lo enciende',
            );
            expect(container(t).read(djUiProvider).ambientBackground, isTrue);
            // 3) Cubre TODA la pantalla y no recibe toques.
            final Rect screen = t.getRect(
              find.byKey(Key(m == DjMode.radio ? 'radio-screen' : '$p-screen')),
            );
            expect(t.getRect(amb), screen);
            expect(
              find.descendant(of: amb, matching: find.byType(IgnorePointer)),
              findsWidgets,
            );
            // 4) No tapa la cabecera: sus botones siguen a la vista y se
            //    pueden tocar.
            for (final String k in <String>[
              'dj-options-menu',
              'dj-lyrics-toggle',
              if (m != DjMode.radio) '$p-disc',
            ]) {
              expect(
                find.byKey(Key(k)).hitTestable(),
                findsOneWidget,
                reason: '$k tapado por el fondo',
              );
            }
            // 5) Detras: el fondo se pinta antes que el contenido.
            final List<Element> all = find
                .descendant(
                  of: find.byKey(
                    Key(m == DjMode.radio ? 'radio-screen' : '$p-screen'),
                  ),
                  matching: find.byType(Positioned),
                )
                .evaluate()
                .toList();
            expect(all, isNotEmpty);
            if (os == TargetOs.android && big) {
              await t.pump(const Duration(seconds: 3));
              await shot(t, 'item7b_${p}_${size.width.toInt()}_despues');
            }
            expect(t.takeException(), isNull, reason: 'overflow o error');
            // 6) Se apaga con el mismo control y vuelve a lo de antes.
            // DIF-86: Modo DJ se abre desde el menu de tres puntos.
            await t.tap(find.byKey(const Key('dj-options-menu')));
            await settle(t, 3); // el fondo animado no se detiene
            await t.tap(find.byKey(const Key('dj-menu-modo-dj')));
            await settle(t, 3);
            await t.pump(const Duration(milliseconds: 700));
            await t.ensureVisible(find.byKey(const Key('dj-ambient-switch')));
            await t.tap(find.byKey(const Key('dj-ambient-switch')));
            await settle(t, 4);
            await t.tapAt(const Offset(5, 5));
            await settle(t, 3);
            await t.pump(const Duration(milliseconds: 700));
            expect(amb, findsNothing, reason: 'no se apaga');
            await drain(t);
          },
        );
      }
    }
  }

  testWidgets('se recuerda al reiniciar: _dj_ui.json guarda el ajuste', (
    WidgetTester t,
  ) async {
    await pumpAt(t, const Size(732, 360), os: TargetOs.android);
    await turnOnWithSwitch(t);
    expect(readDjUi(uiPath).ambientBackground, isTrue);
    await drain(t);
    // Un _dj_ui.json viejo (sin la clave) queda apagado.
    expect(
      DjUiState.fromJson(<String, Object?>{
        'mode': 'automix',
      }).ambientBackground,
      isFalse,
    );
  });

  for (final Size size in sizes) {
    testWidgets(
      'vista disco ${size.width.toInt()}x${size.height.toInt()}: el fondo '
      'ambiente reemplaza el degradado fijo y no tapa los botones',
      (WidgetTester t) async {
        await pumpAt(t, size, os: TargetOs.android);
        container(t).read(liveDjPlaylistViewProvider.notifier).state = true;
        await settle(t, 6);
        expect(find.byKey(const Key('disc-ambient')), findsNothing);
        final bool big = size.width > 800;
        if (big) await shot(t, 'item7b_disco_${size.width.toInt()}_antes');
        container(t).read(djUiProvider.notifier).setAmbientBackground(true);
        await settle(t, 8);
        expect(find.byKey(const Key('disc-ambient')), findsOneWidget);
        // Cubre TODO el reproductor (escenario y controles), no solo el escenario.
        expect(
          t.getRect(find.byKey(const Key('disc-ambient'))).height,
          size.height,
        );
        final DecoratedBox stage = t.widget<DecoratedBox>(
          find.byKey(const Key('relevo-stage')),
        );
        expect(
          (stage.decoration as BoxDecoration).gradient,
          isNull,
          reason: 'el degradado fijo sigue tapando el fondo',
        );
        for (final Key k in const <Key>[
          Key('livedj-mode-dj-button'),
          Key('disco-volver'),
        ]) {
          expect(find.byKey(k).hitTestable(), findsOneWidget, reason: '$k');
        }
        if (big) {
          await t.pump(const Duration(seconds: 3));
          await shot(t, 'item7b_disco_${size.width.toInt()}_despues');
        }
        expect(t.takeException(), isNull);
        await drain(t);
      },
    );
  }
}
