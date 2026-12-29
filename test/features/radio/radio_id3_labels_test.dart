// #11C1: Radio (escritorio y telefono) muestra artista y titulo de los tags
// ID3; sin tags validos, el nombre de archivo. Fiesta y Automix no cambian.
import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:gatomix/core/genre_stations.dart';
import 'package:gatomix/core/id3_names.dart';
import 'package:gatomix/core/platform/platform_registry.dart';
import 'package:gatomix/features/dj/modes/radio/ui/radio_host_ports.dart';
import 'package:gatomix/features/dj/modes/radio/ui/radio_mode_view.dart';
import 'package:gatomix/features/dj/modes/radio/ui/radio_screen.dart';
import 'package:gatomix/features/dj/shared/ui/dj_desktop_host.dart';
import 'package:gatomix/features/dj/shared/ui/dj_desktop_screen.dart';
import 'package:gatomix/features/dj/shared/ui/dj_options_menu.dart';
import 'package:gatomix/features/dj/shared/ui/dj_phone_ports.dart';
import 'package:gatomix/features/dj/shared/ui/dj_phone_screen.dart';
import 'package:gatomix/providers/dj_ui_provider.dart';
import 'package:gatomix/providers/livedj_provider.dart';
import 'package:gatomix/providers/session_provider.dart';
import 'package:gatomix/providers/theme_provider.dart';
import 'package:gatomix/providers/vibe_hub_provider.dart';
import 'package:gatomix/services/id3_title_artist.dart';
import 'package:gatomix/ui/workspaces/livedj_bpm_badge.dart';
import 'package:gatomix/ui/workspaces/livedj_spotify_panel.dart'
    show spotifyTrackLabels;

final String _sep = Platform.pathSeparator;

class _Live extends LiveDjNotifier {
  _Live(this.seed);
  final LiveDjState seed;
  @override
  LiveDjState build() => seed;
  void emit(LiveDjState next) => state = next;
}

class _Ui extends DjUiNotifier {
  _Ui(this.mode);
  final DjMode mode;
  @override
  DjUiState build() => DjUiState(mode: mode);
}

/// MP3 falso con cabecera ID3v2.3 (TIT2/TPE1 en UTF-16).
List<int> _mp3WithTags({required String artist, required String title}) {
  List<int> frame(String id, String text) {
    final List<int> data = <int>[1, 0xff, 0xfe];
    for (final int u in text.codeUnits) {
      data
        ..add(u & 0xff)
        ..add(u >> 8);
    }
    final int n = data.length;
    return <int>[
      ...ascii.encode(id),
      n >> 24,
      (n >> 16) & 0xff,
      (n >> 8) & 0xff,
      n & 0xff,
      0,
      0,
      ...data,
    ];
  }

  final List<int> body = <int>[
    ...frame('TIT2', title),
    ...frame('TPE1', artist),
  ];
  final int n = body.length;
  return <int>[
    ...ascii.encode('ID3'),
    3,
    0,
    0,
    (n >> 21) & 0x7f,
    (n >> 14) & 0x7f,
    (n >> 7) & 0x7f,
    n & 0x7f,
    ...body,
    ...List<int>.filled(256, 0),
  ];
}

final DjPhoneHostPorts _deskPorts = DjPhoneHostPorts(
  stationKey: null,
  listenTab: kDjTabGenres,
  onOpenTab: (String tab) async {},
  onOpenStations: () {},
  pendingNew: 0,
  onOpenInbox: () {},
  isNew: (_) => false,
  newActions: (_) => const SizedBox.shrink(),
  runReset: (_) async => false,
  onAddSongs: () {},
  onDiscView: () {},
);

final RadioHostPorts _phonePorts = RadioHostPorts(
  stationKey: null,
  listenTab: kRadioTabGenres,
  onOpenTab: (String tab) async {},
  onOpenStations: () {},
  pendingNew: 0,
  onOpenInbox: () {},
  internetOn: false,
  onInternet: (_) {},
  isInternet: (_) => false,
  runReset: (_) async => false,
  onAddSongs: () {},
  onDiscView: () {},
);

LiveDjState _state(String now, List<String> upcoming) => LiveDjState(
  currentTrackPath: now,
  isPlaying: true,
  position: const Duration(seconds: 30),
  duration: const Duration(seconds: 200),
  radioOn: true,
  radioUpcoming: upcoming,
);

void main() {
  late Directory tmp;
  late String root;

  setUpAll(() async {
    final String win = Platform.environment['WINDIR'] ?? r'C:\Windows';
    final Map<String, String> fonts = <String, String>{
      'Consolas': '$win\\Fonts\\consola.ttf',
      'Roboto': '$win\\Fonts\\segoeui.ttf',
      'Segoe UI': '$win\\Fonts\\segoeui.ttf',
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
    tmp = Directory.systemTemp.createTempSync('gmx_11c1_');
    forgetLiveDjBpm('');
    debugClearId3Cache();
    // LiveDjWorkspace registra estos puertos; aqui la vista va sola.
    djMenuPortsBuilder = (WidgetRef ref) => DjMenuPorts(
      danceIndex: 0,
      danceLabels: const <String>['Auto', 'Manual', 'Todas'],
      setDance: (_) {},
      openReview: (_) {},
      openInbox: (_) {},
    );
    root = '${tmp.path}${_sep}Cumbias';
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
    debugRadioId3Reader = null;
    djMenuPortsBuilder = null;
    debugClearId3Cache();
    debugDjUiPath = null;
    debugVibeRootOverride = null;
    debugVibeStatePath = null;
    debugVibeHubStatePath = null;
    debugStationSessionsPath = null;
    debugTrackGenreIndexPath = null;
    debugFolderListenPath = null;
    debugStationFeed = null;
    PlatformRegistry.debugReset();
    try {
      tmp.deleteSync(recursive: true);
    } catch (_) {}
  });

  String mp3(String name, List<int> bytes) {
    final File f = File('$root$_sep$name');
    f.writeAsBytesSync(bytes);
    return f.path;
  }

  Future<void> settle(WidgetTester t, [int n = 8]) async {
    for (int i = 0; i < n; i++) {
      await t.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 20)),
      );
      await t.pump();
    }
  }

  Future<_Live> mount(
    WidgetTester t,
    TargetOs os,
    LiveDjState seed, {
    DjMode mode = DjMode.radio,
  }) async {
    final bool desk = os == TargetOs.windows || os == TargetOs.macos;
    PlatformRegistry.debugForce(os);
    t.view.physicalSize = desk ? const Size(1600, 900) : const Size(1024, 461);
    t.view.devicePixelRatio = 1;
    addTearDown(t.view.reset);
    final _Live live = _Live(seed);
    await t.pumpWidget(
      ProviderScope(
        overrides: <Override>[
          liveDjProvider.overrideWith(() => live),
          djUiProvider.overrideWith(() => _Ui(mode)),
        ],
        child: MaterialApp(
          theme: GatoMixTheme.darkTheme,
          home: Scaffold(
            body: desk
                ? DjDesktopHost(ports: _deskPorts, library: const SizedBox())
                : RadioModeView(ports: _phonePorts),
          ),
        ),
      ),
    );
    return live;
  }

  Future<void> drain(WidgetTester t) async {
    await t.pumpWidget(const SizedBox());
    await t.pump(const Duration(seconds: 60));
  }

  /// (titulo, artista) de la que suena y de cada tarjeta, segun el modelo.
  ({(String, String) now, Map<String, (String, String)> cards}) shown(
    WidgetTester t,
    TargetOs os,
  ) {
    if (os == TargetOs.windows || os == TargetOs.macos) {
      final DjPhoneModel m = t
          .widget<DjDesktopScreen>(find.byType(DjDesktopScreen))
          .model;
      return (
        now: (m.title, m.artist),
        cards: <String, (String, String)>{
          for (final DjPhoneRow r in m.rows) r.path: (r.title, r.artist),
        },
      );
    }
    final RadioScreenModel m = t
        .widget<RadioScreen>(find.byType(RadioScreen))
        .model;
    return (
      now: (m.title, m.artist),
      cards: <String, (String, String)>{
        if (m.next != null) m.next!.path: (m.next!.title, m.next!.artist),
        for (final RadioRow r in m.rows) r.path: (r.title, r.artist),
      },
    );
  }

  for (final TargetOs os in <TargetOs>[
    TargetOs.windows,
    TargetOs.macos,
    TargetOs.android,
    TargetOs.ios,
  ]) {
    testWidgets('${os.name}: Radio muestra los tags ID3 reales', (
      WidgetTester t,
    ) async {
      final String now = mp3(
        'The Logical Song.mp3',
        _mp3WithTags(artist: 'Américo', title: 'Te Vas'),
      );
      final String next = mp3(
        'Otro Archivo.mp3',
        _mp3WithTags(artist: 'Grupo 5', title: 'Motor y Motivo'),
      );
      final String card = mp3(
        'Tercero.mp3',
        _mp3WithTags(artist: 'Agua Marina', title: 'Tu Amor Fue Una Mentira'),
      );
      await mount(t, os, _state(now, <String>[next, card]));
      // Mientras carga se ve el nombre de archivo.
      expect(shown(t, os).now, ('The Logical Song', ''));
      await settle(t);
      final s = shown(t, os);
      expect(s.now, ('Te Vas', 'Américo'));
      expect(s.cards[next], ('Motor y Motivo', 'Grupo 5'));
      expect(s.cards[card], ('Tu Amor Fue Una Mentira', 'Agua Marina'));
      expect(find.text('Te Vas'), findsOneWidget);
      expect(find.text('Américo'), findsOneWidget);
      expect(find.text('Tu Amor Fue Una Mentira'), findsOneWidget);
      expect(find.text('Agua Marina'), findsOneWidget);
      expect(find.text('The Logical Song'), findsNothing);
      if (os == TargetOs.windows || os == TargetOs.macos) {
        expect(
          t
              .widget<DjDesktopScreen>(find.byType(DjDesktopScreen))
              .slots
              .nextLabel,
          'Motor y Motivo · Grupo 5',
        );
      }
      expect(t.takeException(), isNull);
      await drain(t);
    });

    testWidgets('${os.name}: sin tags ID3 validos manda el nombre', (
      WidgetTester t,
    ) async {
      final String plain = mp3(
        'Karol G - Provenza.mp3',
        List<int>.filled(256, 0),
      );
      final String junk = mp3(
        'Solo Titulo.mp3',
        _mp3WithTags(artist: 'Unknown Artist', title: 'Unknown'),
      );
      await mount(t, os, _state(plain, <String>[junk]));
      await settle(t);
      final s = shown(t, os);
      expect(s.now, ('Provenza', 'Karol G'));
      expect(s.cards[junk], ('Solo Titulo', ''));
      expect(find.text('Provenza'), findsOneWidget);
      expect(find.text('Karol G'), findsOneWidget);
      expect(t.takeException(), isNull);
      await drain(t);
    });

    testWidgets('${os.name}: cambio rapido no deja etiquetas viejas', (
      WidgetTester t,
    ) async {
      final Map<String, Completer<Id3Names>> reads =
          <String, Completer<Id3Names>>{};
      int calls = 0;
      debugRadioId3Reader = (String p) {
        calls++;
        return (reads[p] = Completer<Id3Names>()).future;
      };
      final String a = '$root${_sep}A.mp3';
      final String b = '$root${_sep}B.mp3';
      final _Live live = await mount(t, os, _state(a, const <String>[]));
      await t.pump();
      expect(reads.keys, <String>[a]);

      live.emit(_state(b, const <String>[]));
      await t.pump();
      expect(shown(t, os).now, ('B', ''));
      reads[b]!.complete(const Id3Names(title: 'Nueva', artist: 'Dos'));
      await t.pump();
      await t.pump();
      expect(shown(t, os).now, ('Nueva', 'Dos'));

      // La lectura vieja de A llega tarde.
      reads[a]!.complete(const Id3Names(title: 'Vieja', artist: 'Uno'));
      await t.pump();
      await t.pump();
      expect(shown(t, os).now, ('Nueva', 'Dos'));
      expect(find.text('Vieja'), findsNothing);

      // Un rebuild no vuelve a leer.
      live.emit(_state(b, const <String>[]));
      await t.pump();
      expect(calls, 2);

      // Lectura en vuelo al desmontar: sin errores.
      final String c = '$root${_sep}C.mp3';
      live.emit(_state(c, const <String>[]));
      await t.pump();
      await t.pumpWidget(const SizedBox());
      reads[c]!.complete(const Id3Names(title: 'Tarde', artist: 'Tres'));
      await t.pump();
      expect(t.takeException(), isNull);
      await drain(t);
    });
  }

  for (final DjMode mode in <DjMode>[DjMode.fiesta, DjMode.automix]) {
    testWidgets('${mode.name} en escritorio conserva spotifyTrackLabels', (
      WidgetTester t,
    ) async {
      int calls = 0;
      debugRadioId3Reader = (String p) {
        calls++;
        return loadId3TitleArtist(p);
      };
      final String now = mp3(
        'The Logical Song.mp3',
        _mp3WithTags(artist: 'Américo', title: 'Te Vas'),
      );
      final String next = mp3(
        'Karol G - Provenza.mp3',
        _mp3WithTags(artist: 'Otro', title: 'Distinto'),
      );
      await mount(t, TargetOs.windows, _state(now, <String>[next]), mode: mode);
      await settle(t);
      final DjDesktopScreen screen = t.widget<DjDesktopScreen>(
        find.byType(DjDesktopScreen),
      );
      expect(screen.prefix, mode.name);
      final s = shown(t, TargetOs.windows);
      final ({String title, String artist}) n0 = spotifyTrackLabels(now);
      final ({String title, String artist}) n1 = spotifyTrackLabels(next);
      expect(s.now, (n0.title, n0.artist));
      expect(s.now, ('The Logical Song', ''));
      expect(s.cards[next], (n1.title, n1.artist));
      expect(screen.slots.nextLabel, 'Provenza · Karol G');
      expect(find.text('The Logical Song'), findsOneWidget);
      expect(find.text('Te Vas'), findsNothing);
      expect(calls, 0);
      expect(t.takeException(), isNull);
      await drain(t);
    });
  }

  test('un solo tag valido completa el otro con el nombre', () {
    expect(
      radioId3Labels(
        'x/Karol G - Provenza.mp3',
        const Id3Names(title: 'Tusa'),
      ),
      (title: 'Tusa', artist: 'Karol G'),
    );
    expect(
      radioId3Labels(
        'x/Archivo.mp3',
        const Id3Names(title: 'Te Vas - lyrics', artist: 'Américo - Topic'),
      ),
      (title: 'Te Vas', artist: 'Américo'),
    );
    expect(radioId3Labels('x/Archivo.mp3', const Id3Names()), isNull);
  });
}
