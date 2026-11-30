import 'dart:convert';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:gatomix/core/genre_stations.dart';
import 'package:gatomix/providers/dj_ui_provider.dart';
import 'package:gatomix/providers/livedj_provider.dart';
import 'package:gatomix/providers/session_provider.dart';
import 'package:gatomix/providers/theme_provider.dart';
import 'package:gatomix/providers/vibe_hub_provider.dart';
import 'package:gatomix/ui/vibe_hub_view.dart';
import 'package:gatomix/ui/workspaces/livedj_bpm_badge.dart';
import 'package:gatomix/ui/workspaces/livedj_layout.dart';
import 'package:gatomix/ui/workspaces/livedj_spotify_panel.dart';
import 'package:gatomix/ui/workspaces/livedj_workspace.dart';

// 3.2.45 telefono: Por generos / Por carpetas a la vista en los 3 modos,
// badge de BPM (la que suena y la siguiente con flecha) y la cola visible
// bajo el reproductor. Fuentes reales de Windows si estan; todo en %TEMP%.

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
  group('puro', () {
    test('tendencia de BPM: 168 -> 86 baja, 148 -> 156 sube', () {
      expect(liveDjBpmTrend(168, 86), (arrow: '↓', pct: -49));
      expect(liveDjBpmTrend(148, 156), (arrow: '↑', pct: 5));
      expect(liveDjBpmTrend(128, 128), (arrow: '=', pct: 0));
      expect(liveDjBpmTrend(0, 128).arrow, '');
      expect(liveDjNextBpmLabel(168, 157), 'SIG 157 ↓7%');
      expect(liveDjNextBpmLabel(148, 156), 'SIG 156 ↑5%');
      expect(liveDjNextBpmLabel(120, 0), 'SIG –');
    });

    test('la que suena y la siguiente distinta', () {
      expect(
        liveDjNowNextPaths(
          current: 'C:/a.mp3',
          queue: <String>['C:/A.mp3', 'C:/b.mp3'],
        ),
        (now: 'C:/a.mp3', next: 'C:/b.mp3'),
      );
      expect(
        liveDjNowNextPaths(
          current: null,
          queue: <String>['C:/x.mp3', 'C:/y.mp3'],
        ),
        (now: 'C:/x.mp3', next: 'C:/y.mp3'),
      );
      expect(liveDjNowNextPaths(current: null, queue: const <String>[]), (
        now: null,
        next: null,
      ));
    });

    test('el reproductor movil deja al menos 45 % para la cola', () {
      expect(liveDjMobilePlayerCap(600), closeTo(330, 1e-9));
      expect(kLiveDjMobilePlayerMaxShare, lessThanOrEqualTo(0.55));
      expect(liveDjMobilePlayerCap(double.infinity), kLiveDjPlayerHeight);
    });
  });

  group('pantalla', () {
    late Directory tmp;
    late String root;
    bool realFont = false;

    setUpAll(() async {
      final String win = Platform.environment['WINDIR'] ?? r'C:\Windows';
      final Map<String, String> fonts = <String, String>{
        'Consolas': '$win\\Fonts\\consola.ttf',
        'Roboto': '$win\\Fonts\\segoeui.ttf',
      };
      bool all = true;
      for (final MapEntry<String, String> e in fonts.entries) {
        final File f = File(e.value);
        if (!f.existsSync()) {
          all = false;
          continue;
        }
        await (FontLoader(e.key)..addFont(
              Future<ByteData>.value(ByteData.sublistView(f.readAsBytesSync())),
            ))
            .load();
      }
      realFont = all;
    });

    setUp(() {
      tmp = Directory.systemTemp.createTempSync('gmx_mobile_3245_');
      // Cache de BPM por carpeta (padres compartidos entre pruebas).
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
      try {
        tmp.deleteSync(recursive: true);
      } catch (_) {}
    });

    Future<void> pumpAt(
      WidgetTester t,
      Size size, {
      required bool spotify,
      bool lyrics = false,
    }) async {
      debugLiveDjForceMobile = true;
      if (lyrics) {
        File(debugDjUiPath!)
          ..parent.createSync(recursive: true)
          ..writeAsStringSync(jsonEncode(<String, Object?>{'lyrics': true}));
      }
      t.view.physicalSize = size;
      t.view.devicePixelRatio = 1;
      addTearDown(t.view.reset);
      final List<File> queue = <File>[
        for (final String n in <String>[
          'Billy Squier - All Night Long 168 BPM',
          'ZZ Top - Got Me Under Pressure 157 BPM',
          'Foreigner - Women 156 BPM',
          'Hombres G - Voy A Pasarmelo Bien 148 BPM',
          'Loverboy - Working For The Weekend 148 BPM',
          'Kiss - Rock And Roll All Nite 145 BPM',
        ])
          File('$root$_sep$n.mp3'),
      ];
      await t.pumpWidget(
        ProviderScope(
          overrides: [
            liveDjSpotifyModeProvider.overrideWith((ref) => spotify),
            liveDjProvider.overrideWith(
              () => _Live(
                LiveDjState(
                  queue: queue,
                  currentTrackPath:
                      '$root${_sep}Nowhere Fast - Fire 168 BPM.mp3',
                  isPlaying: true,
                  position: const Duration(seconds: 2),
                  mixStrategy: LiveDjMixStrategy.random,
                ),
              ),
            ),
          ],
          child: MaterialApp(
            theme: GatoMixTheme.darkTheme,
            home: const LiveDjWorkspace(),
          ),
        ),
      );
      // El BPM se lee del disco (async real): varias vueltas.
      for (int i = 0; i < 12; i++) {
        await t.runAsync(
          () => Future<void>.delayed(const Duration(milliseconds: 20)),
        );
        await t.pump();
      }
    }

    for (final (String name, Size size, bool spotify, bool lyrics) v
        in <(String, Size, bool, bool)>[
          ('Android 360x640 Spotify', const Size(360, 640), true, false),
          (
            'Android 360x640 clasico + Letras',
            const Size(360, 640),
            false,
            true,
          ),
          ('iPhone 14 390x844 clasico', const Size(390, 844), false, false),
          (
            'iPhone SE 375x667 Spotify + Letras',
            const Size(375, 667),
            true,
            true,
          ),
        ]) {
      testWidgets('3245 ${v.$1}: generos/carpetas, BPM y cola visible', (
        WidgetTester t,
      ) async {
        await pumpAt(t, v.$2, spotify: v.$3, lyrics: v.$4);
        expect(t.takeException(), isNull, reason: 'overflow ${v.$1}');
        // Generos y Carpetas a la vista (DIF-52: en la fila de la cola).
        expect(find.byKey(const Key('automix-nav-genres')), findsOneWidget);
        expect(find.byKey(const Key('automix-nav-folders')), findsOneWidget);
        expect(find.text('Géneros'), findsOneWidget);
        expect(find.text('Carpetas'), findsOneWidget);
        // Badge de BPM: la que suena y la siguiente con su flecha.
        expect(find.byKey(const Key('livedj-bpm-badge')), findsOneWidget);
        expect(find.text('168'), findsWidgets);
        final Text next = t.widget<Text>(
          find.byKey(const Key('livedj-bpm-next')),
        );
        expect(next.data, 'SIG 168 =');
        // La cola se ve: su panel tiene al menos 40 % del alto.
        final Rect q = t.getRect(find.byKey(const Key('automix-queue-panel')));
        expect(q.height, greaterThanOrEqualTo(v.$2.height * 0.40 - 1));
        expect(q.bottom, lessThanOrEqualTo(v.$2.height + 0.5));
        expect(find.textContaining('Cola ('), findsOneWidget);
        if (realFont) {
          final Rect b = t.getRect(find.byKey(const Key('livedj-bpm-badge')));
          expect(b.right, lessThanOrEqualTo(v.$2.width));
        }
      });
    }

    testWidgets('3245 Por generos en el telefono abre las estaciones', (
      WidgetTester t,
    ) async {
      await pumpAt(t, const Size(393, 852), spotify: true);
      await t.tap(
        find.descendant(
          of: find.byKey(const Key('automix-queue-panel')),
          matching: find.byKey(const Key('automix-nav-genres')),
        ),
      );
      await t.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 100)),
      );
      await t.pump();
      await t.pump(const Duration(milliseconds: 400));
      expect(find.byType(VibeHubView), findsOneWidget);
      expect(t.takeException(), isNull);
    });
  });

  test(
    'cableado: pestanas, badge y tope del reproductor en el layout movil',
    () {
      final String ws = File(
        'lib${_sep}ui${_sep}workspaces${_sep}livedj_workspace.dart',
      ).readAsStringSync();
      expect(ws.contains('const MobileListenTabs()'), isTrue);
      expect(ws.contains('LiveDjNowNextBpm('), isTrue);
      expect(ws.contains('liveDjMobilePlayerCap('), isTrue);
      // La cola sigue usando solo la API publica (sin metodos nuevos).
      final String live = File(
        'lib${_sep}providers${_sep}livedj_provider.dart',
      ).readAsStringSync();
      expect(live.contains('3.2.45'), isFalse);
    },
  );
}
