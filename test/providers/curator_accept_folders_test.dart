// RADIO-ACCEPT-MUSIC-ROOT: selector de carpetas de Aceptar (Radio/DESCUBRE).
// Con ReGenial: mismo resultado de siempre. Sin ReGenial: subcarpetas de
// usuario de la raiz Musica hasta 4 niveles, sin ocultas ni tecnicas; sin
// subcarpetas de usuario, la propia Musica. Todo en %TEMP%: nunca se toca la
// Musica real.
import 'dart:io';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:gatomix/core/folder_router.dart'
    show debugRegenialRoot, regenialRoot;
import 'package:gatomix/core/library_guard.dart' show debugLibraryCacheRoot;
import 'package:gatomix/core/platform/platform_registry.dart';
import 'package:gatomix/providers/curator_provider.dart';
import 'package:gatomix/providers/session_provider.dart'
    show debugTrackGenreIndexPath, debugVibeRootOverride;
import 'package:gatomix/services/smart_discovery_service.dart';

final String _s = Platform.pathSeparator;

String _j(List<String> parts) => parts.join(_s);

void _dirs(String base, List<String> rels) {
  for (final String rel in rels) {
    Directory(_j(<String>[base, ...rel.split('/')])).createSync(recursive: true);
  }
}

List<String> _labels(List<RegenialAcceptFolder> got) => <String>[
  for (final RegenialAcceptFolder f in got) f.label,
];

void main() {
  late Directory tmp;
  late String music;

  setUp(() {
    tmp = Directory.systemTemp.createTempSync('gmx_accept_music_');
    music = _j(<String>[tmp.path, 'Music']);
    Directory(music).createSync(recursive: true);
  });

  tearDown(() {
    debugRegenialRoot = null;
    debugVibeRootOverride = null;
    try {
      tmp.deleteSync(recursive: true);
    } catch (_) {}
  });

  test('caso 1: existe ReGenial -> lista exactamente las carpetas de '
      'ReGenial (0 regresion)', () async {
    final String root = _j(<String>[music, 'ReGenial']);
    _dirs(root, <String>[
      'Salsa/Salsa Dura',
      'Salsa/.oculta',
      'Rock',
      '_tecnica',
    ]);
    _dirs(music, <String>['mis temas']);
    debugVibeRootOverride = root;
    debugRegenialRoot = root;

    final List<RegenialAcceptFolder> got = await regenialAcceptFolders();
    expect(_labels(got), <String>['Rock', 'Salsa', 'Salsa / Salsa Dura']);
    for (final RegenialAcceptFolder f in got) {
      expect(f.path.startsWith(root), isTrue, reason: f.path);
    }
  });

  test('caso 2: sin ReGenial, Musica\\mis temas y Musica\\mis temas\\80s'
      '\\Pop -> aparecen todas', () async {
    _dirs(music, <String>['mis temas/80s/Pop']);
    debugVibeRootOverride = music;
    debugRegenialRoot = null;
    expect(debugRegenialRoot, isNull);

    final List<RegenialAcceptFolder> got = await regenialAcceptFolders();
    expect(_labels(got), <String>[
      'mis temas',
      'mis temas / 80s',
      'mis temas / 80s / Pop',
    ]);
    expect(
      got.last.path,
      _j(<String>[music, 'mis temas', '80s', 'Pop']),
    );
  });

  test('caso 3: sin ReGenial, carpetas tecnicas y ocultas -> todas '
      'excluidas', () async {
    _dirs(music, <String>[
      'DESCUBRE/algo',
      'DjPlaylists',
      'folder_cache',
      'Laboratorio',
      'Descargas',
      'GatoMix_Respaldo',
      '.oculta/dentro',
      'mis temas',
    ]);
    debugVibeRootOverride = music;
    debugRegenialRoot = null;

    final List<RegenialAcceptFolder> got = await regenialAcceptFolders();
    expect(_labels(got), <String>['mis temas']);
  });

  test('caso 4: sin ReGenial y sin subcarpetas de usuario -> devuelve la '
      'raiz Musica', () async {
    _dirs(music, <String>['DESCUBRE', '.oculta']);
    debugVibeRootOverride = music;
    debugRegenialRoot = null;

    final List<RegenialAcceptFolder> got = await regenialAcceptFolders();
    expect(got, hasLength(1));
    expect(got.single.path, music);
    expect(got.single.label, 'Music');
  });

  // RADIO-ACCEPT-SAVE-MUSIC-ROOT: validacion del destino de guardado.
  test('regenialAcceptDirError sin ReGenial: acepta Musica, Musica\\mis '
      'temas y Musica\\mis temas\\80s\\Pop', () {
    _dirs(music, <String>['mis temas/80s/Pop']);
    debugVibeRootOverride = music;
    debugRegenialRoot = null;
    final Directory mr = Directory(music);
    for (final String d in <String>[
      music,
      _j(<String>[music, 'mis temas']),
      _j(<String>[music, 'mis temas', '80s', 'Pop']),
    ]) {
      expect(regenialAcceptDirError(null, d, musicRootOverride: mr), isNull,
          reason: d);
      // Sin override: la raiz sale de vibeMusicRoot() (aqui, el override).
      expect(regenialAcceptDirError(null, d), isNull, reason: d);
    }
  });

  test('regenialAcceptDirError sin ReGenial: rechaza DESCUBRE, '
      'folder_cache, .oculta y carpetas fuera de Musica', () {
    _dirs(music, <String>[
      'DESCUBRE',
      'folder_cache',
      '.oculta',
      'mis temas/DESCUBRE',
      'mis temas',
    ]);
    final String fuera = _j(<String>[tmp.path, 'otra']);
    Directory(fuera).createSync(recursive: true);
    debugVibeRootOverride = music;
    debugRegenialRoot = null;
    final Directory mr = Directory(music);
    for (final String d in <String>[
      _j(<String>[music, 'DESCUBRE']),
      _j(<String>[music, 'folder_cache']),
      _j(<String>[music, '.oculta']),
      _j(<String>[music, 'mis temas', 'DESCUBRE']),
    ]) {
      expect(
        regenialAcceptDirError(null, d, musicRootOverride: mr),
        startsWith('Carpeta tecnica reservada para Aceptar: '),
        reason: d,
      );
    }
    for (final String d in <String>[fuera, tmp.path]) {
      expect(
        regenialAcceptDirError(null, d, musicRootOverride: mr),
        'La carpeta no esta dentro de Musica: $d',
      );
    }
  });

  test('regenialAcceptDirError con ReGenial: sigue rechazando destinos '
      'fuera de ReGenial', () {
    final String root = _j(<String>[music, 'ReGenial']);
    _dirs(root, <String>['Salsa']);
    _dirs(music, <String>['mis temas']);
    debugVibeRootOverride = root;
    debugRegenialRoot = root;
    final String? r = regenialRoot();
    expect(r, root);
    expect(regenialAcceptDirError(r, _j(<String>[root, 'Salsa'])), isNull);
    final String fuera = _j(<String>[music, 'mis temas']);
    expect(
      regenialAcceptDirError(r, fuera),
      'La carpeta no esta dentro de ReGenial: $fuera',
    );
    expect(
      regenialAcceptDirError(r, music),
      'La carpeta no esta dentro de ReGenial: $music',
    );
  });

  test('acceptToFolder sin ReGenial guarda de punta a punta en '
      'Musica\\mis temas\\80s\\Pop', () async {
    final String dest = _j(<String>[music, 'mis temas', '80s', 'Pop']);
    Directory(dest).createSync(recursive: true);
    final String inbox = _j(<String>[tmp.path, 'Inbox']);
    final String src = _j(<String>[inbox, 'Cancion.mp3']);
    File(src)
      ..createSync(recursive: true)
      ..writeAsBytesSync(<int>[1, 2, 3]);
    debugVibeRootOverride = music;
    debugRegenialRoot = null;
    debugTrackGenreIndexPath = _j(<String>[tmp.path, 'genre_index.json']);
    debugLibraryCacheRoot = _j(<String>[tmp.path, 'cache']);
    debugCuratorService = SmartDiscoveryService(
      inboxDir: inbox,
      search: (String q) async => const <DiscoveryCandidate>[],
      download: (DiscoveryCandidate c, String p) async {},
    );
    debugCuratorRegister = (String path, String genre) async {};
    final List<String> lyricJobs = <String>[];
    CuratorNotifier.debugLyricFetcher = (String audio) async {
      lyricJobs.add(audio);
    };
    PlatformRegistry.debugForce(TargetOs.windows);
    addTearDown(() {
      PlatformRegistry.debugReset();
      debugTrackGenreIndexPath = null;
      debugLibraryCacheRoot = null;
      debugCuratorService = null;
      debugCuratorRegister = null;
      CuratorNotifier.debugLyricFetcher = null;
    });
    CuratorInboxStore(inbox).save(
      CuratorInboxData(
        entries: <CuratorEntry>[
          CuratorEntry(
            id: 'a',
            title: 'Cancion',
            genre: 'Pop',
            file: src,
            status: CuratorStatus.pending,
            addedAt: '2026-12-27',
          ),
        ],
        lastRun: const <String, String>{},
      ),
    );
    final ProviderContainer c = ProviderContainer();
    addTearDown(c.dispose);
    final CuratorNotifier cur = c.read(curatorProvider.notifier);
    final RegenialAcceptResult? r = await cur.acceptToFolder(
      'a',
      destDir: dest,
      isCrossfading: () => false,
      currentTrackPath: () => null,
      poll: const Duration(milliseconds: 5),
    );
    expect(r, isNotNull);
    expect(r!.path, _j(<String>[dest, 'Cancion.mp3']));
    expect(File(r.path).readAsBytesSync(), <int>[1, 2, 3]);
    expect(r.folder, 'mis temas / 80s / Pop');
    expect(r.tempDeleted, isTrue);
    expect(File(src).existsSync(), isFalse);
    expect(cur.state.entries.single.status, CuratorStatus.accepted);
    await cur.lastAcceptLyrics;
    expect(lyricJobs, <String>[r.path]);

  });
}
