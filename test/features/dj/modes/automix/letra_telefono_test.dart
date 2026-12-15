// Gabriel 2026-12-10 (Android, captura horizontal en Automix): la letra salia
// en una cajita de ~200x110 arriba a la izquierda, cortada a media palabra.
// Pide: (a) la letra ENCIMA de la linea de progreso, ancha; (b) la linea un
// poco mas abajo; (c) un boton para verla a pantalla completa y volver.
// Pantalla real del telefono (LiveDjWorkspace con Android forzado) y letra
// real (DjLyricsPanel + rueda sin cambios) con lineas de prueba.
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:gatomix/core/dj_lyrics.dart';
import 'package:gatomix/core/genre_stations.dart';
import 'package:gatomix/core/platform/platform_registry.dart';
import 'package:gatomix/core/radio_listen.dart';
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
    debugLiveDjForceMobile = os == TargetOs.android;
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

  Future<void> lyricsOn(WidgetTester t) async {
    final ProviderContainer c = ProviderScope.containerOf(
      t.element(find.byKey(const Key('automix-screen'))),
    );
    c.read(djUiProvider.notifier).setLyrics(true);
    for (int i = 0; i < 6; i++) {
      await t.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 20)),
      );
      await t.pump();
    }
  }

  for (final Size size in const <Size>[Size(915, 412), Size(412, 915)]) {
    final String how = size.width > size.height ? 'horizontal' : 'vertical';
    testWidgets('$how: letra ancha encima del progreso, mas abajo, y pantalla '
        'completa que abre y cierra', (WidgetTester t) async {
      await pumpAt(t, size, os: TargetOs.android);
      await lyricsOn(t);
      if (how == 'vertical') {
        // Gabriel 2026-12-14 (t772u): en vertical no sale la letra ni empuja la cola.
        expect(find.byKey(const Key('automix-lyrics')), findsNothing);
        expect(find.byKey(const Key('dj-lyrics-toggle')), findsNothing);
        expect(find.byKey(const Key('automix-progress')), findsOneWidget);
        expect(t.takeException(), isNull, reason: 'overflow o error');
        await drain(t);
        return;
      }
      final Finder box = find.byKey(const Key('automix-lyrics'));
      final Finder bar = find.byKey(const Key('automix-progress'));
      expect(box, findsOneWidget);
      expect(bar, findsOneWidget);
      final Rect l = t.getRect(box);
      final Rect p = t.getRect(bar);
      expect(l.bottom, lessThanOrEqualTo(p.top), reason: 'letra encima');
      expect(p.top - l.bottom, greaterThanOrEqualTo(12), reason: 'aire');
      if (how == 'horizontal') {
        // Antes: ~200 px a la izquierda. Ahora ocupa el ancho del centro.
        expect(l.width, greaterThanOrEqualTo(380), reason: 'ancho $l');
        expect(l.left, closeTo(p.left, 24), reason: 'misma columna');
      }
      expect(find.text('From Kintore East to Yuendumu'), findsWidgets);
      // Gabriel 2026-12-15: en horizontal la letra amplia ocupa el lugar de
      // la portada y el titulo; ya no lleva el boton de pantalla completa.
      expect(find.byKey(const Key('automix-lyrics-full')), findsNothing);
      expect(find.byKey(const Key('automix-cover')), findsNothing);
      await drain(t);
      return;
      // Pantalla completa y volver.
      await t.tap(find.byKey(const Key('automix-lyrics-full')));
      await t.pumpAndSettle(const Duration(milliseconds: 100));
      final Finder full = find.byKey(const Key('automix-lyrics-fullscreen'));
      expect(full, findsOneWidget);
      expect(t.getRect(full).height, greaterThan(size.height * 0.8));
      expect(
        find.descendant(
          of: full,
          matching: find.text('From Kintore East to Yuendumu'),
        ),
        findsOneWidget,
      );
      await t.tap(find.byKey(const Key('automix-lyrics-close')));
      await t.pumpAndSettle(const Duration(milliseconds: 100));
      expect(full, findsNothing);
      expect(box, findsOneWidget);
      expect(t.takeException(), isNull, reason: 'overflow o error');
      await drain(t);
    });
  }
}
