import 'package:gatomix/features/dj/modes/radio/ui/radio_desktop_view.dart';
// DIF-49 fase 2: en el telefono (Android forzado), la pantalla Dj en modo
// Radio muestra la vista nueva de lib/features/dj/modes/radio/. Escritorio
// (Windows forzado) sigue con el layout de siempre. Solo usa claves: no
// importa la feature (asi se ve en rojo antes del cambio).
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:gatomix/core/genre_stations.dart';
import 'package:gatomix/core/folder_router.dart' show debugRegenialRoot;
import 'package:gatomix/core/platform/platform_registry.dart';
import 'package:gatomix/core/radio_listen.dart';
import 'package:gatomix/providers/curator_provider.dart';
import 'package:gatomix/providers/dj_ui_provider.dart';
import 'package:gatomix/providers/livedj_provider.dart';
import 'package:gatomix/providers/session_provider.dart';
import 'package:gatomix/providers/theme_provider.dart';
import 'package:gatomix/providers/vibe_hub_provider.dart';
import 'package:gatomix/services/smart_discovery_service.dart';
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
    tmp = Directory.systemTemp.createTempSync('gmx_dif49_host_');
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
    // PENDIENTE-1B: iPhone tambien es telefono (en Windows Platform.isIOS
    // es falso); Android igual que antes.
    debugLiveDjForceMobile = os == TargetOs.android || os == TargetOs.ios;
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

  // Desmonta y deja correr los timers de la vista (marquesinas, BPM: 45 s).
  Future<void> drain(WidgetTester t) async {
    await t.pumpWidget(const SizedBox());
    await t.pump(const Duration(seconds: 60));
  }

  int fullyVisibleRows(WidgetTester t) {
    final Rect list = t.getRect(find.byKey(const Key('radio-queue-list')));
    int n = 0;
    for (int i = 0; i < 40; i++) {
      final Finder f = find.byKey(Key('radio-queue-row-$i'));
      if (f.evaluate().isEmpty) continue;
      final Rect r = t.getRect(f);
      if (r.top >= list.top - 0.5 && r.bottom <= list.bottom + 0.5) n++;
    }
    return n;
  }

  void expectCommon(WidgetTester t) {
    expect(t.takeException(), isNull, reason: 'overflow o error');
    expect(find.byKey(const Key('radio-screen')), findsOneWidget);
    expect(find.byKey(const Key('radio-logo')), findsOneWidget);
    expect(find.byKey(const Key('radio-cover')), findsOneWidget);
    final Finder chip = find.byKey(const Key('radio-genre-chip'));
    expect(chip, findsOneWidget);
    expect(
      find.descendant(of: chip, matching: find.textContaining('Radio · ')),
      findsOneWidget,
    );
    final Finder next = find.byKey(const Key('radio-next'));
    expect(next, findsOneWidget);
    expect(
      find.descendant(of: next, matching: find.text("Don't You Want Me")),
      findsOneWidget,
      reason: 'Sigue = la primera del plan de la Radio',
    );
    expect(find.byKey(const Key('radio-nav-genres')), findsOneWidget);
    expect(find.byKey(const Key('radio-nav-folders')), findsOneWidget);
    expect(find.text('Géneros'), findsOneWidget);
    expect(find.text('Carpetas'), findsOneWidget);
    for (final (String k, String label) b in <(String, String)>[
      ('radio-bar-clear', 'Borrar cola'),
      ('radio-bar-reset', 'Reiniciar cola'),
      ('radio-bar-save', 'Guardar lista'),
      ('radio-bar-open', 'Abrir lista'),
    ]) {
      final Finder f = find.byKey(Key(b.$1));
      expect(f, findsOneWidget, reason: b.$1);
      expect(
        find.descendant(of: f, matching: find.text(b.$2)),
        findsOneWidget,
        reason: b.$2,
      );
    }
    expect(find.byKey(const Key('radio-more')), findsOneWidget);
    // Lo viejo no se dibuja en Radio movil.
    expect(find.textContaining('COLA ('), findsNothing);
  }

  testWidgets('Android 1024x461: cola en la columna derecha, >= 4 filas', (
    WidgetTester t,
  ) async {
    await pumpAt(t, const Size(1024, 461), os: TargetOs.android);
    expectCommon(t);
    final Rect q = t.getRect(find.byKey(const Key('radio-queue-panel')));
    expect(q.left, greaterThanOrEqualTo(1024 * 0.5));
    expect(q.top, lessThanOrEqualTo(60));
    expect(q.bottom, closeTo(461, 0.5));
    expect(fullyVisibleRows(t), greaterThanOrEqualTo(4));
    // Portada grande (antes ~53 px).
    expect(
      t.getSize(find.byKey(const Key('radio-cover'))).height,
      greaterThanOrEqualTo(180),
    );
    await drain(t);
  });

  testWidgets('DIF-91: cabecera de la cola sin "todas de tu biblioteca"', (
    WidgetTester t,
  ) async {
    await pumpAt(t, const Size(1024, 461), os: TargetOs.android);
    expect(t.takeException(), isNull);
    // Sin estacion (biblioteca suelta): solo el numero.
    expect(find.text('8 canciones'), findsOneWidget);
    expect(find.textContaining('todas de tu biblioteca'), findsNothing);
    expect(find.textContaining('de tu biblioteca'), findsNothing);
    await drain(t);
  });

  testWidgets('Android 461x1024: cola debajo del reproductor', (
    WidgetTester t,
  ) async {
    await pumpAt(t, const Size(461, 1024), os: TargetOs.android);
    expectCommon(t);
    final Rect q = t.getRect(find.byKey(const Key('radio-queue-panel')));
    final Rect cover = t.getRect(find.byKey(const Key('radio-cover')));
    final Rect next = t.getRect(find.byKey(const Key('radio-next')));
    expect(q.top, greaterThanOrEqualTo(cover.bottom));
    expect(q.top, greaterThanOrEqualTo(next.bottom));
    expect(q.bottom, closeTo(1024, 0.5));
    expect(fullyVisibleRows(t), greaterThanOrEqualTo(3));
    await drain(t);
  });

  testWidgets('Borrar cola: gris y sin efecto con la Radio encendida', (
    WidgetTester t,
  ) async {
    final _Live live =
        await pumpAt(t, const Size(1024, 461), os: TargetOs.android);
    await t.tap(find.byKey(const Key('radio-bar-clear')));
    await t.pump();
    expect(live.clears, 0);
    final Text label = t.widget<Text>(
      find.descendant(
        of: find.byKey(const Key('radio-bar-clear')),
        matching: find.text('Borrar cola'),
      ),
    );
    expect(label.style?.color, Colors.white24);
    await drain(t);
  });

  testWidgets('menu ⋮: solo las 4 opciones acordadas', (WidgetTester t) async {
    await pumpAt(t, const Size(1024, 461), os: TargetOs.android);
    await t.tap(find.byKey(const Key('radio-more')));
    await t.pumpAndSettle();
    expect(find.textContaining('Canciones nuevas por revisar'), findsOneWidget);
    expect(find.text('Sumar canciones nuevas de internet'), findsOneWidget);
    expect(find.text('Agregar canciones'), findsOneWidget);
    expect(find.text('Vista disco'), findsOneWidget);
    expect(find.text('Reiniciar cola'), findsOneWidget); // solo la barra
    expect(t.takeException(), isNull);
    await drain(t);
  });

  testWidgets('menu ⋮: Estación desde esta canción usa la que suena', (
    WidgetTester t,
  ) async {
    final List<String> seeds = <String>[];
    debugSimilarTo = (String s, int n, List<String> ex) async {
      seeds.add(s);
      return const <String>[];
    };
    addTearDown(() => debugSimilarTo = null);
    await pumpAt(t, const Size(1024, 461), os: TargetOs.android);
    await t.tap(find.byKey(const Key('radio-more')));
    await t.pumpAndSettle();
    await t.tap(find.text('Estación desde esta canción'));
    for (int i = 0; i < 6; i++) {
      await t.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 20)),
      );
      await t.pump();
    }
    expect(seeds, <String>['$root${_sep}Eurythmics - Sweet Dreams.mp3']);
    expect(find.textContaining('huella'), findsOneWidget);
    expect(t.takeException(), isNull);
    await drain(t);
  });

  testWidgets('Windows (escritorio) en Radio: layout de siempre', (
    WidgetTester t,
  ) async {
    await pumpAt(t, const Size(1600, 900), os: TargetOs.windows);
    // DIF-86 (Gabriel 2026-12-10): escritorio con la pantalla nueva estilo
    // Spotify (RadioDesktopView), menu de tres puntos y sin el layout viejo.
    expect(find.byKey(const Key('radio-screen')), findsOneWidget);
    expect(find.byType(RadioDesktopView), findsOneWidget);
    expect(find.byKey(const Key('dj-options-menu')), findsOneWidget);
    expect(find.byKey(const Key('radio-cover')), findsOneWidget);
    expect(find.byType(LiveDjPlayerPanel), findsNothing);
    expect(find.byType(LiveDjCartridgePanel), findsNothing);
    expect(find.byKey(const Key('livedj-clean-title')), findsNothing);
    expect(t.takeException(), isNull);
    await drain(t);
  });


  // ---- PENDIENTE-1B: Aceptar / Eliminar de DESCUBRE en RadioScreen ----

  Future<String> seedDescubre() async {
    final String inbox = '${tmp.path}${_sep}DESCUBRE';
    final String now = '$root${_sep}Eurythmics - Sweet Dreams.mp3';
    File(now).writeAsBytesSync(List<int>.filled(64, 7));
    debugCuratorInboxDir = inbox;
    CuratorInboxStore(inbox).save(
      CuratorInboxData(
        entries: <CuratorEntry>[
          CuratorEntry(
            id: 'n1',
            title: 'Eurythmics - Sweet Dreams',
            genre: '80s',
            file: now,
            status: CuratorStatus.pending,
            addedAt: '2026-12-17',
          ),
        ],
        lastRun: const <String, String>{},
      ),
    );
    debugCuratorRegister = (String p, String g) async {};
    final String regenial = '${tmp.path}${_sep}Music${_sep}ReGenial';
    Directory('$regenial${_sep}80s').createSync(recursive: true);
    debugRegenialRoot = regenial;
    return now;
  }

  void clearDescubre() {
    debugCuratorInboxDir = null;
    debugCuratorRegister = null;
    debugRegenialRoot = null;
  }

  for (final (Size size, String name) c in <(Size, String)>[
    (const Size(915, 412), '915x412'),
    (const Size(800, 360), '800x360'),
  ]) {
    testWidgets(
      'PENDIENTE-1B Android ${c.$2} horizontal: DESCUBRE pendiente muestra '
      'Aceptar/Eliminar, Play >= 40 dp, sin overflow',
      (WidgetTester t) async {
        await seedDescubre();
        addTearDown(clearDescubre);
        await pumpAt(t, c.$1, os: TargetOs.android);
        expect(t.takeException(), isNull, reason: 'overflow o error');
        expect(find.byKey(const Key('radio-save')), findsOneWidget);
        expect(find.byKey(const Key('radio-discard')), findsOneWidget);
        expect(find.text('Aceptar'), findsOneWidget);
        expect(find.text('Eliminar'), findsOneWidget);
        expect(
          t.getSize(find.byKey(const Key('radio-play'))).height,
          greaterThanOrEqualTo(40),
        );
        final Rect save = t.getRect(find.byKey(const Key('radio-save')));
        expect(save.bottom, lessThanOrEqualTo(c.$1.height + 0.5));
        expect(
          save.right,
          lessThanOrEqualTo(
            t.getRect(find.byKey(const Key('radio-queue-panel'))).left + 0.5,
          ),
        );
        await drain(t);
      },
    );
  }

  for (final TargetOs os in <TargetOs>[TargetOs.android, TargetOs.ios]) {
    testWidgets(
      'PENDIENTE-1B $os 412x915 vertical: DESCUBRE pendiente bajo Sigue, '
      'la portada cede alto, cola >= 3 filas, sin overflow',
      (WidgetTester t) async {
        await pumpAt(t, const Size(412, 915), os: os);
        final double coverBefore = t
            .getSize(find.byKey(const Key('radio-cover')))
            .height;
        expect(find.byKey(const Key('radio-save')), findsNothing);
        await drain(t);

        await seedDescubre();
        addTearDown(clearDescubre);
        await pumpAt(t, const Size(412, 915), os: os);
        expect(t.takeException(), isNull, reason: 'overflow o error');
        final Finder save = find.byKey(const Key('radio-save'));
        expect(save, findsOneWidget);
        expect(find.byKey(const Key('radio-discard')), findsOneWidget);
        final Rect next = t.getRect(find.byKey(const Key('radio-next')));
        final Rect queue = t.getRect(find.byKey(const Key('radio-queue-panel')));
        expect(t.getRect(save).top, greaterThanOrEqualTo(next.bottom - 0.5));
        expect(t.getRect(save).bottom, lessThanOrEqualTo(queue.top + 0.5));
        expect(
          t.getSize(find.byKey(const Key('radio-cover'))).height,
          lessThan(coverBefore),
        );
        expect(fullyVisibleRows(t), greaterThanOrEqualTo(3));
        await drain(t);
      },
    );
  }

  testWidgets('PENDIENTE-1B pista normal: sin botones y layout igual (0 dp)', (
    WidgetTester t,
  ) async {
    for (final Size size in <Size>[
      const Size(915, 412),
      const Size(800, 360),
      const Size(412, 915),
    ]) {
      await pumpAt(t, size, os: TargetOs.android);
      expect(t.takeException(), isNull);
      expect(find.byKey(const Key('radio-save')), findsNothing);
      expect(find.byKey(const Key('radio-discard')), findsNothing);
      expect(find.byKey(const Key('radio-track-actions')), findsNothing);
      await drain(t);
    }
  });

  testWidgets('PENDIENTE-1B Aceptar abre el selector de carpetas y se cierra '
      'sin escribir', (WidgetTester t) async {
    final String now = await seedDescubre();
    addTearDown(clearDescubre);
    await pumpAt(t, const Size(915, 412), os: TargetOs.android);
    await t.tap(find.byKey(const Key('radio-save')));
    await t.pump();
    // #16: 1er toque marca pendiente y muestra "Cambiar"; tocar "Cambiar" abre el selector.
    expect(find.byKey(const Key('radio-save-change')), findsOneWidget);
    await t.tap(find.byKey(const Key('radio-save-change')));
    for (int i = 0; i < 20; i++) {
      await t.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 100)),
      );
      await t.pump();
    }
    expect(find.byKey(const Key('radio-accept-folders')), findsOneWidget);
    expect(find.text('80s'), findsOneWidget);
    // Cerrar sin elegir (fuera del dialogo): no escribe ni mueve nada.
    await t.tapAt(const Offset(5, 5));
    await t.pumpAndSettle();
    expect(find.byKey(const Key('radio-accept-folders')), findsNothing);
    expect(File(now).existsSync(), isTrue);
    expect(
      Directory('${tmp.path}${_sep}Music${_sep}ReGenial${_sep}80s')
          .listSync()
          .isEmpty,
      isTrue,
    );
    await drain(t);
  });

  test('las pestanas de la feature coinciden con core/radio_listen', () {
    // Ver PROBLEMAS.md: la feature no puede importar core/radio_listen.dart
    // (modulo radio) hasta el paso 9; esta prueba mantiene los textos iguales.
    final String src = File(
      'lib${_sep}features${_sep}dj${_sep}modes${_sep}radio${_sep}ui$_sep'
      'radio_host_ports.dart',
    ).readAsStringSync();
    expect(src.contains("kRadioTabGenres = '$kListenTabGenres'"), isTrue);
    expect(src.contains("kRadioTabFolders = '$kListenTabFolders'"), isTrue);
  });
}