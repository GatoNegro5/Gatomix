import 'dart:io';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:gatomix/core/brand_paths.dart';
import 'package:gatomix/core/discovery_dedup_controller.dart';
import 'package:gatomix/core/library_guard.dart';
import 'package:gatomix/core/radio_one_click.dart';
import 'package:gatomix/providers/curator_provider.dart';
import 'package:gatomix/providers/session_provider.dart';
import 'package:gatomix/providers/vibe_hub_provider.dart';
import 'package:gatomix/services/smart_discovery_service.dart';

// 3.2.58 (Gabriel 2026-12-09 pt687u): "hay varias canciones en por revisar que
// ya tengo en la carpeta". El curador NUNCA debe traer (ni mostrar en Revisar,
// ni poner en la cola de Radio) una cancion que ya esta en Musica, aunque el
// nombre cambie (sin artista, artistas extra, feat., acentos, sufijos de
// video, orden Titulo - Artista, numero de pista). Todo en %TEMP%.

final String _sep = Platform.pathSeparator;

DiscoveryDedupController _lib(List<String> names) {
  final DiscoveryDedupController d = DiscoveryDedupController();
  for (final String n in names) {
    d.addLibraryPath('C:${_sep}Musica${_sep}ReGenial${_sep}Carpeta$_sep$n');
  }
  return d;
}

void main() {
  group('dedupe robusto por artista y titulo', () {
    test('sin artista: "Fear of the Dark" ya esta como Iron Maiden - ...', () {
      final DiscoveryDedupController d = _lib(<String>[
        'Iron Maiden - Fear Of The Dark.mp3',
      ]);
      expect(d.blocksCandidate(filename: 'Fear of the Dark.mp3'), isTrue);
    });

    test('artistas extra: Marshmello, Manuel Turizo ya esta como Manuel Turizo',
        () {
      final DiscoveryDedupController d = _lib(<String>[
        'Manuel Turizo - El Merengue.mp3',
      ]);
      expect(
        d.blocksCandidate(
          filename: 'Marshmello, Manuel Turizo - El Merengue.mp3',
        ),
        isTrue,
      );
    });

    test('feat., acentos, (Official Video) y orden Titulo - Artista', () {
      final DiscoveryDedupController d = _lib(<String>[
        'Bad Bunny - Titi Me Preguntó.mp3',
        'Karol G - Bichota.mp3',
      ]);
      expect(
        d.blocksCandidate(
          filename:
              'Bad Bunny feat. Grupo Frontera - Titi Me Pregunto (Official Video).mp3',
        ),
        isTrue,
      );
      expect(
        d.blocksCandidate(filename: 'Bichota - Karol G (Video Oficial).mp3'),
        isTrue,
      );
    });

    test('numero de pista al inicio y # etiquetas de YouTube', () {
      final DiscoveryDedupController d = _lib(<String>[
        '07 - Daft Punk - Around The World.mp3',
        'Blessed Man - Tu conciencia.mp3',
      ]);
      expect(
        d.blocksCandidate(filename: 'Daft Punk - Around The World.mp3'),
        isTrue,
      );
      expect(
        d.blocksCandidate(
          filename:
              'Blessed Man - Tu conciencia - Salsa 2025–2026 #music #newsong.mp3',
        ),
        isTrue,
      );
    });

    test('no bloquea lo distinto (sin falsos positivos)', () {
      final DiscoveryDedupController d = _lib(<String>[
        'Aventura - Dile Al Amor.mp3',
        'Juan Gabriel - Amor Eterno.mp3',
        'Peter Gabriel - Solsbury Hill.mp3',
        'Jay Wheeler - De Lejitos.mp3',
      ]);
      // titulo de una sola palabra sin artista: no basta.
      expect(d.blocksCandidate(filename: 'Dile.mp3'), isFalse);
      // mismo titulo, otro artista.
      expect(
        d.blocksCandidate(filename: 'Rocio Durcal - Amor Eterno.mp3'),
        isFalse,
      );
      // un solo nombre suelto ("Gabriel") no es el mismo artista.
      expect(
        d.blocksCandidate(filename: 'Gabriel - Solsbury Hill.mp3'),
        isFalse,
      );
      // una version (Remix) es otra grabacion.
      expect(
        d.blocksCandidate(
          filename: 'Jay Wheeler, Omar Courtz - De Lejitos (Remix).mp3',
        ),
        isFalse,
      );
    });

    test('lo que ya bloqueaba la huella sigue bloqueando', () {
      final DiscoveryDedupController d = _lib(<String>[
        'Soda Stereo - De Musica Ligera.mp3',
      ]);
      expect(
        d.blocksCandidate(
          artist: 'Soda Stereo',
          title: 'De Música Ligera (Official Video)',
        ),
        isTrue,
      );
    });
  });

  group('curador: Revisar y cola sin duplicados de la biblioteca', () {
    late Directory tmp;
    late String music;
    late String root;
    late String inbox;

    CuratorEntry entry(String id, String file) => CuratorEntry(
      id: id,
      title: id,
      genre: 'Rock/Heavy_Metal',
      file: file,
      status: CuratorStatus.pending,
      addedAt: '2026-11-18',
      stationId: 'rock',
      subGenreId: 'Heavy Metal',
    );

    setUp(() {
      tmp = Directory.systemTemp.createTempSync('gmx_dup_3258_');
      music = '${tmp.path}${_sep}Music';
      root = '$music${_sep}ReGenial';
      inbox = '$music$_sep$kDescubreName';
      File('$root${_sep}Rock Ingles${_sep}Iron Maiden - Fear Of The Dark.mp3')
        ..createSync(recursive: true)
        ..writeAsBytesSync(<int>[1]);
      File('$root${_sep}Reggaeton${_sep}Manuel Turizo - El Merengue.mp3')
        ..createSync(recursive: true)
        ..writeAsBytesSync(<int>[1]);
      for (final String n in <String>[
        'Fear of the Dark.mp3',
        'Marshmello, Manuel Turizo - El Merengue.mp3',
        'Banda Nueva - Cancion Original.mp3',
      ]) {
        File('$inbox$_sep$n')
          ..createSync(recursive: true)
          ..writeAsBytesSync(<int>[2]);
      }
      CuratorInboxStore(inbox).save(
        CuratorInboxData(
          entries: <CuratorEntry>[
            entry('a', '$inbox${_sep}Fear of the Dark.mp3'),
            entry(
              'b',
              '$inbox${_sep}Marshmello, Manuel Turizo - El Merengue.mp3',
            ),
            entry('c', '$inbox${_sep}Banda Nueva - Cancion Original.mp3'),
          ],
          lastRun: const <String, String>{},
        ),
      );
      final String state = '${tmp.path}${_sep}state.json';
      debugVibeRootOverride = root;
      debugVibeStatePath = state;
      debugVibeHubStatePath = state;
      debugStationSessionsPath = '${tmp.path}${_sep}sessions.json';
      debugLibraryRoots = <String>[music];
      debugLibraryCacheRoot = '${tmp.path}${_sep}cache';
      debugRadioFallbackRoot = '$music${_sep}Descargas';
      debugDiscoveryDiscardPath = '${tmp.path}${_sep}discards.json';
      debugDescubreMusicRoot = music;
      debugDiscoveryMusicRoot = music;
      debugCuratorInboxDir = inbox;
      debugDisableCuratorWorker = true;
      debugCuratorService = SmartDiscoveryService(
        search: (String q) async => const <DiscoveryCandidate>[],
        download: (DiscoveryCandidate c, String mp3) async {},
        inboxDir: inbox,
      );
    });

    tearDown(() {
      debugVibeRootOverride = null;
      debugVibeStatePath = null;
      debugVibeHubStatePath = null;
      debugStationSessionsPath = null;
      debugLibraryRoots = null;
      debugLibraryCacheRoot = null;
      debugRadioFallbackRoot = null;
      debugDiscoveryDiscardPath = null;
      debugDescubreMusicRoot = null;
      debugDiscoveryMusicRoot = null;
      debugCuratorInboxDir = null;
      debugCuratorService = null;
      try {
        tmp.deleteSync(recursive: true);
      } catch (_) {}
    });

    test('los repetidos salen de Revisar y de la cola, sin borrar nada', () async {
      final ProviderContainer c = ProviderContainer();
      addTearDown(c.dispose);
      expect(c.read(curatorProvider).pending.length, 3);

      final Map<String, String> dups = await c
          .read(curatorProvider.notifier)
          .findLibraryDuplicates();

      expect(dups.keys.map((String p) => p.split(_sep).last).toSet(), <String>{
        'Fear of the Dark.mp3',
        'Marshmello, Manuel Turizo - El Merengue.mp3',
      });
      expect(
        dups['$inbox${_sep}Fear of the Dark.mp3']!.split(_sep).last,
        'Iron Maiden - Fear Of The Dark.mp3',
      );
      final List<CuratorEntry> pend = c.read(curatorProvider).pending;
      expect(pend.map((CuratorEntry e) => e.id), <String>['c']);
      // La Radio solo ve lo que sigue pendiente.
      expect(
        stationNewArrivals(pend, 'rock').map((String p) => p.split(_sep).last),
        <String>['Banda Nueva - Cancion Original.mp3'],
      );
      // Nada se borro ni se movio.
      expect(File('$inbox${_sep}Fear of the Dark.mp3').existsSync(), isTrue);
      expect(
        File(
          '$inbox${_sep}Marshmello, Manuel Turizo - El Merengue.mp3',
        ).existsSync(),
        isTrue,
      );
      expect(c.read(curatorProvider).entries.length, 3);
    });
  });
}
