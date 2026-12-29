import 'dart:convert';
import 'dart:io';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:gatomix/core/brand_paths.dart';
import 'package:gatomix/core/discovery_dedup_controller.dart';
import 'package:gatomix/core/folder_router.dart';
import 'package:gatomix/core/genre_stations.dart';
import 'package:gatomix/core/radio_one_click.dart';
import 'package:gatomix/providers/curator_provider.dart';
import 'package:gatomix/providers/session_provider.dart';
import 'package:gatomix/providers/vibe_hub_provider.dart';
import 'package:gatomix/services/smart_discovery_service.dart';

// DESCUBRE-DEDUP-EXACT-GENRE: DESCUBRE no baja lo que ya esta en la
// biblioteca (nombre o tags ID3) y solo baja e inyecta el genero exacto.
// Todo en %TEMP%, sin red.

final String _sep = Platform.pathSeparator;
const Duration _four = Duration(minutes: 4);

/// MP3 falso con cabecera ID3v2.3 (TIT2/TPE1 en UTF-16).
List<int> _mp3WithTags({String artist = '', required String title}) {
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
    if (artist.isNotEmpty) ...frame('TPE1', artist),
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

void main() {
  late Directory tmp;
  late String music;
  late String root;
  late String inbox;
  List<DiscoveryCandidate> found = const <DiscoveryCandidate>[];
  final List<String> downloaded = <String>[];

  String put(String rel, [List<int>? bytes]) {
    final String p = '$music$_sep${rel.replaceAll('/', _sep)}';
    File(p).parent.createSync(recursive: true);
    File(p).writeAsBytesSync(bytes ?? utf8.encode('audio'));
    return p;
  }

  ProviderContainer hub() {
    final ProviderContainer c = ProviderContainer();
    addTearDown(c.dispose);
    return c;
  }

  Future<int> discover(ProviderContainer c, String station, String sub) {
    final StationFeed f = stationFeedFor(station, <String>[
      sub,
    ], const <String, int>{})!;
    return c
        .read(curatorProvider.notifier)
        .discover(
          count: 2,
          genre: f.folder,
          query: f.query,
          stationId: station,
          subGenreId: f.sub,
        );
  }

  DiscoveryCandidate cand(String id, String title, {String? genre}) =>
      DiscoveryCandidate(id: id, title: title, duration: _four, genre: genre);

  setUp(() {
    tmp = Directory.systemTemp.createTempSync('gmx_exactgenre_');
    music = '${tmp.path}${_sep}Music';
    root = '$music${_sep}ReGenial';
    inbox = '$music$_sep$kDescubreName';
    Directory(root).createSync(recursive: true);
    final String state = '${tmp.path}${_sep}state.json';
    debugVibeRootOverride = root;
    debugVibeStatePath = state;
    debugVibeHubStatePath = state;
    debugStationSessionsPath = '${tmp.path}${_sep}sessions.json';
    debugDiscoveryDiscardPath = '${tmp.path}${_sep}discards.json';
    debugDiscoveryMusicRoot = music;
    debugRadioFallbackRoot = '$music${_sep}Descargas';
    debugDescubreMusicRoot = music;
    debugCuratorInboxDir = inbox;
    debugDisableCuratorWorker = true;
    debugDiscoveryGenreGate = true;
    debugArtistGenreLookup = (String a, String t) async => null;
    final String ui = '${tmp.path}${_sep}_dj_ui.json';
    File(ui).writeAsStringSync('{"schema":1,"mode":"radio"}');
    debugCuratorDjUiPath = ui;
    final String hubState = '${tmp.path}${_sep}automix.json';
    File(hubState).writeAsStringSync('{"vibeHub":{"internet":true}}');
    debugCuratorHubStatePath = hubState;
    found = const <DiscoveryCandidate>[];
    downloaded.clear();
    debugCuratorService = SmartDiscoveryService(
      search: (String q) async => found,
      download: (DiscoveryCandidate c, String mp3) async {
        downloaded.add(c.id);
        File(mp3).writeAsStringSync('mp3:${c.id}');
      },
      inboxDir: inbox,
    );
  });

  tearDown(() {
    debugDiscoveryGenreGate = false;
    debugArtistGenreLookup = null;
    debugCuratorHubStatePath = null;
    debugVibeRootOverride = null;
    debugVibeStatePath = null;
    debugVibeHubStatePath = null;
    debugStationSessionsPath = null;
    debugDiscoveryDiscardPath = null;
    debugDiscoveryMusicRoot = null;
    debugRadioFallbackRoot = null;
    debugDescubreMusicRoot = null;
    debugCuratorInboxDir = null;
    debugCuratorDjUiPath = null;
    debugCuratorService = null;
    try {
      tmp.deleteSync(recursive: true);
    } catch (_) {}
  });

  group('(a) duplicados de la biblioteca: 0 descargas', () {
    for (final String v in <String>[
      'Los Ángeles Azules - Cómo Te Voy A Olvidar (Official Video)',
      'LOS ANGELES AZULES - COMO TE VOY A OLVIDAR',
      'Cómo te voy a olvidar',
      'Los Angeles Azules - Como Te Voy A Olvidar [Lyrics]',
      'Los Angeles Azules - Como Te Voy A Olvidar (Remastered 2011)',
    ]) {
      test('ReGenial: $v', () async {
        put('ReGenial/Cumbias/Los Angeles Azules - Como Te Voy A Olvidar.mp3');
        found = <DiscoveryCandidate>[cand('d1', v, genre: 'Cumbia')];
        expect(await discover(hub(), 'tropical', 'Cumbia'), 0);
        expect(downloaded, isEmpty);
      });
    }

    test('raiz y otra carpeta de Musica (sin ser ReGenial)', () async {
      put('Grupo Niche - Cali Pachanguero.mp3');
      put('Fiestas/Marc Anthony - Vivir Mi Vida.mp3');
      found = <DiscoveryCandidate>[
        cand('d1', 'GRUPO NICHE - Cali Pachanguero (Audio)'),
        cand('d2', 'Marc Anthony - Vivir Mi Vida HD'),
      ];
      expect(await discover(hub(), 'tropical', 'Salsa'), 0);
      expect(downloaded, isEmpty);
    });

    test('tags ID3 cuando el nombre del archivo dice otra cosa', () async {
      put(
        'ReGenial/Cumbias/The Logical Song.mp3',
        _mp3WithTags(artist: 'Américo', title: 'Te Vas'),
      );
      put('pista nueva.mp3', _mp3WithTags(title: 'Noche de Travesuras'));
      found = <DiscoveryCandidate>[
        cand('d1', 'Americo - TE VAS (Official Video)', genre: 'Cumbia'),
        cand('d2', 'Otro Grupo - Noche De Travesuras', genre: 'Cumbia'),
      ];
      expect(await discover(hub(), 'tropical', 'Cumbia'), 0);
      expect(downloaded, isEmpty);
    });

    test('lo que ya espera en DESCUBRE no se vuelve a bajar', () async {
      put('$kDescubreName/Hector Lavoe - El Cantante.mp3');
      found = <DiscoveryCandidate>[
        cand('d1', 'HÉCTOR LAVOE - El Cantante (Official Audio)'),
      ];
      expect(await discover(hub(), 'tropical', 'Salsa'), 0);
      expect(downloaded, isEmpty);
    });

    test('canal "- Topic" aporta el artista que falta', () async {
      put('ReGenial/Cumbias/La Sonora Dinamita - Escandalo.mp3');
      found = <DiscoveryCandidate>[
        const DiscoveryCandidate(
          id: 'd1',
          title: 'Escándalo',
          duration: _four,
          author: 'La Sonora Dinamita - Topic',
        ),
      ];
      expect(await discover(hub(), 'tropical', 'Cumbia'), 0);
      expect(downloaded, isEmpty);
    });
  });

  group(
    '(b) otro genero o sin genero verificado: 0 descargas ni inyeccion',
    () {
      final List<String> targets = <String>['Todas', 'Salsa', 'Cumbia'];
      for (final String sub in targets) {
        for (final String? g in <String?>[
          '80s',
          'Rock',
          'Pop',
          'unknown',
          null,
        ]) {
          test(
            'The Logical Song (99 BPM, ${g ?? 'sin genero'}) en $sub',
            () async {
              found = <DiscoveryCandidate>[
                cand('x1', 'The Logical Song (99 BPM)', genre: g),
                cand('x2', 'Supertramp - The Logical Song (99 BPM)', genre: g),
              ];
              final ProviderContainer c = hub();
              expect(await discover(c, 'tropical', sub), 0);
              expect(downloaded, isEmpty);
              expect(c.read(curatorProvider).pending, isEmpty);
            },
          );
        }
      }

      test('cumbia mientras se pidio salsa no entra', () async {
        found = <DiscoveryCandidate>[
          cand('x1', 'Los Angeles Azules - El Liston De Tu Pelo'),
        ];
        expect(await discover(hub(), 'tropical', 'Salsa'), 0);
        expect(downloaded, isEmpty);
      });

      test('un ano solo no verifica genero', () async {
        found = <DiscoveryCandidate>[cand('x1', 'Tema Cualquiera (2024)')];
        expect(await discover(hub(), 'momento', 'Pop'), 0);
        expect(downloaded, isEmpty);
      });

      test('genero externo de otra estacion se rechaza', () async {
        debugArtistGenreLookup = (String a, String t) async =>
            const ExternalGenre('Alternative Rock', 2021);
        found = <DiscoveryCandidate>[cand('x1', 'Banda Rara - Cancion Nueva')];
        expect(await discover(hub(), 'tropical', 'Cumbia'), 0);
        expect(downloaded, isEmpty);
      });

      test('pendientes viejos sin genero exacto no se inyectan', () async {
        CuratorEntry old(String id, String title) => CuratorEntry(
          id: id,
          title: title,
          genre: 'Tropical/Cumbia',
          file: put('$kDescubreName/$title.mp3'),
          status: CuratorStatus.pending,
          addedAt: '2026-12-24',
          stationId: 'tropical',
          subGenreId: 'Cumbia',
        );
        final CuratorEntry bad = old('o1', 'The Logical Song');
        final CuratorEntry good = old(
          'o2',
          'Los Mirlos - La Danza De Los Mirlos',
        );
        CuratorInboxStore(inbox).save(
          CuratorInboxData(
            entries: <CuratorEntry>[bad, good],
            lastRun: const {},
          ),
        );
        final ProviderContainer c = hub();
        expect(c.read(curatorProvider).pending.length, 2);
        final DiscoveryDedupController d = c.read(discoveryDedupProvider);
        await ensureDiscoveryLibrary(d);
        expect(d.blocksOutsideInbox(bad.file, inbox: inbox), isTrue);
        expect(d.blocksOutsideInbox(good.file, inbox: inbox), isFalse);
      });
    },
  );

  group('(c) candidato nuevo del mismo genero exacto: permitido', () {
    test('se baja una vez y puede inyectarse', () async {
      put('ReGenial/Cumbias/Los Angeles Azules - Como Te Voy A Olvidar.mp3');
      found = <DiscoveryCandidate>[
        cand('x1', 'Supertramp - The Logical Song'),
        cand('n1', 'Los Mirlos - Muchachita Del Oriente'),
      ];
      final ProviderContainer c = hub();
      expect(await discover(c, 'tropical', 'Cumbia'), 1);
      expect(downloaded, <String>['n1']);
      final CuratorEntry e = c.read(curatorProvider).pending.single;
      expect(e.verifiedGenre, 'tropical|Cumbia');
      expect(CuratorEntry.fromJson(e.toJson())!.verifiedGenre, e.verifiedGenre);
      final DiscoveryDedupController d = c.read(discoveryDedupProvider);
      expect(d.blocksOutsideInbox(e.file, inbox: inbox), isFalse);
      expect(
        stationNewArrivals(c.read(curatorProvider).pending, 'tropical'),
        <String>[e.file],
      );
    });

    test('artista verificado por la biblioteca o por genero externo', () async {
      put('ReGenial/Cumbias/Grupo Propio - Uno Dos.mp3');
      put('ReGenial/Cumbias/Grupo Propio - Tres Cuatro.mp3');
      debugArtistGenreLookup = (String a, String t) async =>
          a == 'Grupo Nuevo' ? const ExternalGenre('Cumbia', 2023) : null;
      found = <DiscoveryCandidate>[
        cand('n1', 'Grupo Propio - Cinco Seis'),
        cand('n2', 'Grupo Nuevo - Siete Ocho'),
      ];
      expect(await discover(hub(), 'tropical', 'Cumbia'), 2);
      expect(downloaded, <String>['n1', 'n2']);
    });

    test('estacion completa: queda con su sub-genero verificado', () async {
      found = <DiscoveryCandidate>[
        cand('n1', 'Marc Anthony - Que Precio Tiene'),
      ];
      final ProviderContainer c = hub();
      expect(await discover(c, 'tropical', 'Todas'), 1);
      expect(c.read(curatorProvider).pending.single.subGenreId, 'Salsa');
    });
  });
}
