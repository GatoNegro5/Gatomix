import 'package:gatomix/features/dj/modes/fiesta/ui/fiesta_desktop_view.dart';
// DIF-52: en el telefono (Android forzado), la pantalla Dj en modo Fiesta
// muestra la vista de lib/features/dj/modes/fiesta/: reproductor a la
// izquierda y la cola completa con sus botones a la derecha (o debajo en
// vertical). Escritorio (Windows forzado) sigue igual. Solo usa claves: no
// importa la feature (asi se ve en rojo antes del cambio).
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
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

class _Hub extends VibeHubNotifier {
  @override
  VibeHubState build() => VibeHubState(fiestaMode: true);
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

  void expectCommon(WidgetTester t) {
    expect(t.takeException(), isNull, reason: 'overflow o error');
    expect(find.byKey(const Key('fiesta-screen')), findsOneWidget);
    expect(find.byKey(const Key('fiesta-logo')), findsOneWidget);
    expect(find.byKey(const Key('fiesta-cover')), findsOneWidget);
    expect(find.byKey(const Key('fiesta-chip')), findsOneWidget);
    // DIF-86 (Gabriel 2026-12-10): la fila Auto | Manual | Todas sale de la
    // vista (vive en el menu de tres puntos; Auto por defecto).
    expect(find.byKey(const Key('fiesta-dance-bar')), findsNothing);
    expect(find.byKey(const Key('dj-options-menu')), findsOneWidget);
    expect(find.text('Man I Feel Like A Woman'), findsOneWidget);
    // Lo que estaba arriba de la cola, ahora en la columna de la cola.
    for (final (String k, String label) b in <(String, String)>[
      ('fiesta-add', 'Agregar canciones'),
      ('fiesta-inbox', 'Nuevas'),
      ('fiesta-nav-genres', 'Géneros'),
      ('fiesta-nav-folders', 'Carpetas'),
      // Barra de la cola: los mismos botones de antes, con su nombre.
      ('fiesta-bar-stations', 'Estaciones'),
      ('fiesta-bar-clear', 'Borrar cola'),
      ('fiesta-bar-reset', 'Reiniciar cola'),
      ('fiesta-bar-save', 'Guardar lista'),
      ('fiesta-bar-open', 'Abrir lista'),
    ]) {
      final Finder f = find.byKey(Key(b.$1));
      expect(f, findsOneWidget, reason: b.$1);
      expect(
        find.descendant(of: f, matching: find.textContaining(b.$2)),
        findsOneWidget,
        reason: b.$2,
      );
      final Rect r = t.getRect(f);
      final Size v = t.view.physicalSize;
      expect(
        r.left >= 0 && r.top >= 0 && r.right <= v.width && r.bottom <= v.height,
        isTrue,
        reason: '${b.$1} dentro de la pantalla',
      );
    }
    expect(find.byKey(const Key('fiesta-search')), findsOneWidget);
    expect(find.textContaining('Cola (8)'), findsOneWidget);
    // El bloque viejo (COLA (N) en mayusculas) ya no se dibuja.
    expect(find.textContaining('COLA ('), findsNothing);
    expect(find.byKey(const Key('radio-screen')), findsNothing);
  }

  testWidgets('Android 1024x461: cola a la derecha, >= 4 filas', (
    WidgetTester t,
  ) async {
    await pumpAt(t, const Size(1024, 461), os: TargetOs.android);
    expectCommon(t);
    final Rect q = t.getRect(find.byKey(const Key('fiesta-queue-panel')));
    expect(q.left, greaterThanOrEqualTo(1024 * 0.5));
    expect(q.top, lessThanOrEqualTo(60));
    expect(q.bottom, closeTo(461, 0.5));
    expect(fullyVisibleRows(t), greaterThanOrEqualTo(4));
    expect(
      t.getSize(find.byKey(const Key('fiesta-cover'))).height,
      greaterThanOrEqualTo(180),
    );
    await drain(t);
  });

  testWidgets('Android 461x1024: cola debajo del reproductor, >= 4 filas', (
    WidgetTester t,
  ) async {
    await pumpAt(t, const Size(461, 1024), os: TargetOs.android);
    expectCommon(t);
    final Rect q = t.getRect(find.byKey(const Key('fiesta-queue-panel')));
    final Rect cover = t.getRect(find.byKey(const Key('fiesta-cover')));
    expect(q.top, greaterThanOrEqualTo(cover.bottom));
    expect(q.bottom, closeTo(1024, 0.5));
    expect(fullyVisibleRows(t), greaterThanOrEqualTo(4));
    await drain(t);
  });

  testWidgets('Borrar cola y tocar una fila llaman a lo de siempre', (
    WidgetTester t,
  ) async {
    final _Live live = await pumpAt(
      t,
      const Size(1024, 461),
      os: TargetOs.android,
    );
    await t.tap(find.byKey(const Key('fiesta-bar-clear')));
    await t.pump();
    expect(live.clears, 1);
    await t.tap(find.byKey(const Key('fiesta-queue-row-1')));
    await t.pump();
    expect(live.played, <int>[1]);
    await drain(t);
  });

  testWidgets('Windows (escritorio) en Fiesta: layout de siempre', (
    WidgetTester t,
  ) async {
    await pumpAt(t, const Size(1600, 900), os: TargetOs.windows);
    // DIF-86 (Gabriel 2026-12-10): escritorio con la pantalla nueva estilo
    // Spotify (FiestaDesktopView), menu de tres puntos y sin el layout viejo.
    expect(find.byKey(const Key('fiesta-screen')), findsOneWidget);
    expect(find.byType(FiestaDesktopView), findsOneWidget);
    expect(find.byKey(const Key('dj-options-menu')), findsOneWidget);
    expect(find.byKey(const Key('fiesta-cover')), findsOneWidget);
    expect(find.byType(LiveDjPlayerPanel), findsNothing);
    expect(find.byType(LiveDjCartridgePanel), findsNothing);
    expect(find.byKey(const Key('livedj-clean-title')), findsNothing);
    expect(t.takeException(), isNull);
    await drain(t);
  });

  test('Fiesta no importa otro modo; pestanas iguales a core/radio_listen', () {
    final Directory dir = Directory(
      'lib${_sep}features${_sep}dj${_sep}modes${_sep}fiesta',
    );
    expect(dir.existsSync(), isTrue);
    for (final FileSystemEntity f in dir.listSync(recursive: true)) {
      if (f is! File || !f.path.endsWith('.dart')) continue;
      final String src = f.readAsStringSync();
      expect(src.contains('modes/radio/'), isFalse, reason: f.path);
      expect(src.contains('modes/automix/'), isFalse, reason: f.path);
    }
    final String ports = File(
      'lib${_sep}features${_sep}dj${_sep}shared${_sep}ui$_sep'
      'dj_phone_ports.dart',
    ).readAsStringSync();
    expect(ports.contains("kDjTabGenres = '$kListenTabGenres'"), isTrue);
    expect(ports.contains("kDjTabFolders = '$kListenTabFolders'"), isTrue);
  });
}
