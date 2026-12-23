// 3.2.58 (Gabriel 2026-12-09): en Radio (Android) el encabezado muestra un
// icono grande 'Nuevas de Internet' (clave radio-internet-toggle) que enciende y
// apaga las novedades y se guarda. No existe en Fiesta/Automix ni en escritorio.
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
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
  @override
  LiveDjState build() => seed;
  @override
  Future<void> togglePlayPause() async {}
  @override
  Future<void> forceNext({int? queueIndex}) async {}
  @override
  Future<void> playTrackFromQueue(int index) async {}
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
    tmp = Directory.systemTemp.createTempSync('gmx_radio_inet_');
    forgetLiveDjBpm('');
    root = '${tmp.path}${_sep}R';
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
    bool radioOn = true,
  }) async {
    PlatformRegistry.debugForce(os);
    debugLiveDjForceMobile = os == TargetOs.android;
    t.view.physicalSize = size;
    t.view.devicePixelRatio = 1;
    addTearDown(t.view.reset);
    final List<String> upcoming = <String>[
      for (final String n in <String>[
        "The Human League - Don't You Want Me",
        'a-ha - Take On Me',
        'Cyndi Lauper - Girls Just Want To Have Fun',
        'New Order - Blue Monday',
        'Soft Cell - Tainted Love',
        'Michael Jackson - Billie Jean',
        'Tears For Fears - Everybody Wants To Rule The World',
        'Kenny Loggins - Footloose',
      ])
        '$root$_sep$n.mp3',
    ];
    final _Live live = _Live(
      LiveDjState(
        currentTrackPath: '$root${_sep}Eurythmics - Sweet Dreams.mp3',
        isPlaying: true,
        position: const Duration(seconds: 179),
        duration: const Duration(seconds: 298),
        radioOn: radioOn,
        radioUpcoming: upcoming,
      ),
    );
    await t.pumpWidget(
      ProviderScope(
        overrides: [
          liveDjSpotifyModeProvider.overrideWith((ref) => true),
          liveDjProvider.overrideWith(() => live),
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


  Future<void> drain(WidgetTester t) async {
    await t.pumpWidget(const SizedBox());
    await t.pump(const Duration(seconds: 60));
  }

  Future<void> settle(WidgetTester t) async {
    for (int i = 0; i < 6; i++) {
      await t.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 20)),
      );
      await t.pump();
    }
  }

  bool savedInternet() {
    final String raw = File('${tmp.path}${_sep}state.json').readAsStringSync();
    return RegExp(r'"internet"\s*:\s*true').hasMatch(raw);
  }

  for (final Size size in <Size>[Size(1024, 461), Size(461, 1024)]) {
    testWidgets('Radio Android $size: icono grande que enciende y apaga', (
      WidgetTester t,
    ) async {
      await pumpAt(t, size, os: TargetOs.android);
      final Finder toggle = find.byKey(const Key('radio-internet-toggle'));
      expect(toggle, findsOneWidget);
      expect(t.getSize(toggle).width, greaterThanOrEqualTo(40));
      expect(t.getSize(toggle).height, greaterThanOrEqualTo(40));
      expect(find.text('Nuevas'), findsOneWidget);
      final ProviderContainer c = ProviderScope.containerOf(
        t.element(find.byKey(const Key('radio-screen'))),
      );
      final bool before = c.read(vibeHubProvider).radioInternet;
      await t.tap(toggle);
      await settle(t);
      expect(c.read(vibeHubProvider).radioInternet, !before);
      expect(
        find.byKey(Key(before ? 'radio-internet-off' : 'radio-internet-on')),
        findsOneWidget,
      );
      expect(savedInternet(), !before, reason: 'se guarda en disco');
      await t.tap(toggle);
      await settle(t);
      expect(c.read(vibeHubProvider).radioInternet, before);
      expect(t.takeException(), isNull, reason: 'overflow o error');
      await drain(t);
    });
  }

  testWidgets('Android sin Radio (Fiesta/Automix): no hay icono', (
    WidgetTester t,
  ) async {
    await pumpAt(t, const Size(1024, 461), os: TargetOs.android, radioOn: false);
    expect(find.byKey(const Key('radio-internet-toggle')), findsNothing);
    expect(t.takeException(), isNull);
    await drain(t);
  });

  testWidgets('Windows Radio: muestra Internet junto a Letras y lo guarda', (
    WidgetTester t,
  ) async {
    await pumpAt(t, const Size(1600, 900), os: TargetOs.windows);
    final Finder toggle = find.byKey(const Key('radio-internet-toggle'));
    final Finder lyrics = find.byKey(const Key('dj-lyrics-toggle'));
    expect(toggle, findsOneWidget);
    expect(lyrics, findsOneWidget);
    expect(t.getRect(toggle).right, lessThanOrEqualTo(t.getRect(lyrics).left));
    final ProviderContainer c = ProviderScope.containerOf(
      t.element(find.byKey(const Key('radio-screen'))),
    );
    final bool before = c.read(vibeHubProvider).radioInternet;
    await t.tap(toggle);
    await settle(t);
    expect(c.read(vibeHubProvider).radioInternet, !before);
    expect(savedInternet(), !before, reason: 'se guarda en disco');
    await t.tap(toggle);
    await settle(t);
    expect(c.read(vibeHubProvider).radioInternet, before);
    expect(t.takeException(), isNull);
    await drain(t);
  });

  testWidgets('Windows sin Radio (Automix/Fiesta): no aparece Internet', (
    WidgetTester t,
  ) async {
    await pumpAt(
      t,
      const Size(1600, 900),
      os: TargetOs.windows,
      radioOn: false,
    );
    expect(find.byKey(const Key('radio-internet-toggle')), findsNothing);
    await drain(t);
  });
}
