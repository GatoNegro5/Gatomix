// DIF-89 (Gabriel 2026-12-10, Fiesta Android arriba a la izquierda): cancion
// sin letra -> NO debe salir la caja gris con "Sin letra"; ese lugar lo usa
// la pantalla. Pantalla real (LiveDjWorkspace) en Android (Automix, Radio,
// Fiesta; horizontal y vertical) y en Windows (misma vista que macOS).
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
            (ref, String path) async => const <DjLyricLine>[],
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

  Future<void> lyricsOn(WidgetTester t, DjMode m) async {
    final ProviderContainer c = ProviderScope.containerOf(
      t.element(find.byType(LiveDjWorkspace)),
    );
    await c.read(djUiProvider.notifier).setMode(m);
    c.read(djUiProvider.notifier).setLyrics(true);
    for (int i = 0; i < 8; i++) {
      await t.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 20)),
      );
      await t.pump();
    }
  }

  void expectNoBox(String p) {
    expect(find.text('Sin letra'), findsNothing);
    expect(find.byKey(const Key('dj-lyrics-panel')), findsNothing);
    expect(find.byKey(Key('$p-lyrics')), findsNothing);
    expect(find.byKey(Key('$p-lyrics-full')), findsNothing);
  }

  for (final Size size in const <Size>[Size(915, 412), Size(412, 915)])
    for (final DjMode m in DjMode.values) {
      testWidgets('Android ${m.name} ${size.width.toInt()}: sin letra no hay '
          'caja ni "Sin letra"; la portada queda', (WidgetTester t) async {
        await pumpAt(t, size, os: TargetOs.android);
        await lyricsOn(t, m);
        final String p = m.name;
        expectNoBox(p);
        expect(find.byKey(Key('$p-cover')), findsOneWidget);
        expect(t.takeException(), isNull);
        await drain(t);
      });
    }

  testWidgets('Windows (y macOS, misma vista): sin letra no hay caja ni '
      '"Sin letra"', (WidgetTester t) async {
    await pumpAt(t, const Size(1400, 900), os: TargetOs.windows);
    await lyricsOn(t, DjMode.automix);
    expectNoBox('automix');
    expect(t.takeException(), isNull);
    await drain(t);
  });

  testWidgets('iPhone 844x390 (misma pantalla del telefono): sin letra no hay '
      'caja ni "Sin letra"', (WidgetTester t) async {
    await pumpAt(t, const Size(844, 390), os: TargetOs.ios);
    await lyricsOn(t, DjMode.fiesta);
    expectNoBox('fiesta');
    expect(find.byKey(const Key('fiesta-cover')), findsOneWidget);
    expect(t.takeException(), isNull);
    await drain(t);
  });

  testWidgets('macOS 1400x900: sin letra no hay caja ni "Sin letra"', (
    WidgetTester t,
  ) async {
    await pumpAt(t, const Size(1400, 900), os: TargetOs.macos);
    await lyricsOn(t, DjMode.automix);
    expectNoBox('automix');
    expect(t.takeException(), isNull);
    await drain(t);
  });
}
