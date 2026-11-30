// DIF-52 (CI Linux): la pantalla de Fiesta en el telefono vertical sin las
// fuentes de Windows (fuente de prueba de Flutter, como en el CI) y con un
// titulo largo de dos lineas: la cola conserva al menos 4 filas completas.
// Este archivo NO carga fuentes a proposito.
import 'dart:io';

import 'package:flutter/material.dart';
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

class _Hub extends VibeHubNotifier {
  @override
  VibeHubState build() => VibeHubState(fiestaMode: true);
}

void main() {
  late Directory tmp;
  late String root;

  setUp(() {
    tmp = Directory.systemTemp.createTempSync('gmx_dif52_fiesta_');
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
    String now = 'Shania Twain - Man I Feel Like A Woman',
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
        currentTrackPath: '$root$_sep$now.mp3',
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
          vibeHubProvider.overrideWith(_Hub.new),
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

  int fullyVisibleRows(WidgetTester t) {
    final Rect list = t.getRect(find.byKey(const Key('fiesta-queue-list')));
    int n = 0;
    for (int i = 0; i < 40; i++) {
      final Finder f = find.byKey(Key('fiesta-queue-row-$i'));
      if (f.evaluate().isEmpty) continue;
      final Rect r = t.getRect(f);
      if (r.top >= list.top - 0.5 && r.bottom <= list.bottom + 0.5) n++;
    }
    return n;
  }

  void expectQueue(WidgetTester t, Size size) {
    expect(t.takeException(), isNull, reason: 'overflow o error');
    expect(find.byKey(const Key('fiesta-screen')), findsOneWidget);
    final Rect q = t.getRect(find.byKey(const Key('fiesta-queue-panel')));
    final Rect cover = t.getRect(find.byKey(const Key('fiesta-cover')));
    expect(q.top, greaterThanOrEqualTo(cover.bottom));
    expect(q.bottom, closeTo(size.height, 0.5));
    expect(fullyVisibleRows(t), greaterThanOrEqualTo(4));
    for (final String k in <String>[
      'fiesta-add',
      'fiesta-nav-genres',
      'fiesta-nav-folders',
      'fiesta-bar-stations',
      'fiesta-bar-clear',
      'fiesta-bar-reset',
      'fiesta-bar-save',
      'fiesta-bar-open',
    ]) {
      final Rect r = t.getRect(find.byKey(Key(k)));
      expect(r.bottom, lessThanOrEqualTo(size.height + 0.5), reason: k);
    }
  }

  testWidgets('sin fuentes de Windows 461x1024: >= 4 filas', (
    WidgetTester t,
  ) async {
    await pumpAt(t, const Size(461, 1024), os: TargetOs.android);
    expectQueue(t, const Size(461, 1024));
    await drain(t);
  });

  for (final Size size in <Size>[
    const Size(461, 1024),
    const Size(412, 915),
    const Size(390, 844),
  ]) {
    testWidgets(
      'sin fuentes, titulo largo ${size.width.toInt()}x${size.height.toInt()}: '
      '>= 4 filas',
      (WidgetTester t) async {
        await pumpAt(
          t,
          size,
          os: TargetOs.android,
          now:
              'Shania Twain - Man I Feel Like A Woman (Extended Dance Remix Version 1999)',
        );
        // El titulo largo ocupa dos lineas.
        final Size title = t.getSize(find.byKey(const Key('fiesta-title')));
        expect(title.height, greaterThan(30));
        expectQueue(t, size);
        await drain(t);
      },
    );
  }
}
