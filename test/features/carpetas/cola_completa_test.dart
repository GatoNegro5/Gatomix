// 3.2.29 / v3.2.83 (580ab3c restaura las colas de v3.2.44 por orden de
// Gabriel 2026-12-23): la cola de una carpeta (Automix / Live DJ) y la de
// Fiesta salen por SETS de [kFolderSetSize] = 8 desde las listas
// persistentes; cada carpeta o genero retoma en el siguiente set sin repetir
// y solo al agotarse entero empieza un ciclo nuevo. Fiesta rota de genero
// cada set (fiestaSetFor). Todo en %TEMP%; nunca la biblioteca real.
import 'dart:io';
import 'dart:math';

import 'package:flutter_test/flutter_test.dart';
import 'package:gatomix/core/folder_sets.dart';
import 'package:gatomix/core/persistent_lists.dart';

String get _sep => Platform.pathSeparator;

String _src(String rel) =>
    File(rel).readAsStringSync().replaceAll('\r\n', '\n');

List<String> _folder(String dir, String name, int n) => <String>[
  for (int i = 0; i < n; i++)
    '$dir$_sep$name$_sep$name ${i.toString().padLeft(3, '0')}.mp3',
];

/// Cada lista nueva sale con otra semilla (shuffle 1, shuffle 2...).
class _Shuffles {
  int built = 0;
  List<String> call(List<String> xs) =>
      List<String>.from(xs)..shuffle(Random(100 + built++));
}

void main() {
  late Directory tmp;
  late String listsPath;

  setUp(() {
    tmp = Directory.systemTemp.createTempSync('gmx_cola_completa_');
    listsPath = '${tmp.path}${_sep}DjPlaylists${_sep}$kPersistentListsName';
    PersistentListsStore.debugForgetAll();
    int clock = 1000;
    debugPersistentNow = () => clock += 10;
  });

  tearDown(() {
    debugPersistentNow = null;
    PersistentListsStore.debugForgetAll();
    try {
      tmp.deleteSync(recursive: true);
    } catch (_) {}
  });

  PersistentLists open() =>
      PersistentLists(PersistentListsStore.at(listsPath), 'livedj');

  void playAll(PersistentLists lists, String key, Iterable<String> ps) {
    for (final String p in ps) {
      expect(lists.markPlayed(key, p), isTrue, reason: p);
    }
  }

  group('carpeta (Automix / Live DJ): sets de 8 de v3.2.44', () {
    test('la cola trae un set de 8, no la carpeta entera', () async {
      final PersistentLists lists = open();
      await lists.store.load();
      final List<String> f = _folder(tmp.path, 'Actualidad', 120);
      final String k = 'folder:${tmp.path}${_sep}Actualidad';
      final TrackSet s = await folderSetFor(
        lists,
        k,
        f,
        warm: false,
        buildOrder: _Shuffles().call,
      );
      expect(s.owner, k);
      expect(s.paths, hasLength(kFolderSetSize));
      expect(s.paths.toSet(), hasLength(kFolderSetSize));
      expect(s.paths.every(f.contains), isTrue);
    });

    test('con musica sonando: set de 8 sin la que suena', () async {
      final PersistentLists lists = open();
      await lists.store.load();
      final List<String> f = _folder(tmp.path, 'Momento', 45);
      final String suena = f.first;
      final TrackSet s = await folderSetFor(
        lists,
        'folder:momento',
        f,
        exclude: <String>[suena],
        warm: false,
        buildOrder: _Shuffles().call,
      );
      expect(s.paths, hasLength(kFolderSetSize));
      expect(s.paths.contains(suena), isFalse);
      expect(s.paths.every(f.contains), isTrue);
    });

    test('cambiar a otra carpeta y volver retoma el siguiente set, '
        'sin repetir', () async {
      final PersistentLists lists = open();
      await lists.store.load();
      final _Shuffles sh = _Shuffles();
      final List<String> a = _folder(tmp.path, 'Actualidad Espanol', 60);
      final List<String> b = _folder(tmp.path, 'Musica del Momento', 40);
      const String ka = 'folder:actualidad';
      const String kb = 'folder:momento';
      final TrackSet a1 = await folderSetFor(
        lists,
        ka,
        a,
        warm: false,
        buildOrder: sh.call,
      );
      expect(a1.paths, hasLength(kFolderSetSize));
      playAll(lists, ka, a1.paths);
      final TrackSet b1 = await folderSetFor(
        lists,
        kb,
        b,
        warm: false,
        buildOrder: sh.call,
      );
      expect(b1.paths, hasLength(kFolderSetSize));
      expect(b1.paths.any(a.contains), isFalse);
      playAll(lists, kb, b1.paths);
      final TrackSet a2 = await folderSetFor(
        lists,
        ka,
        a,
        warm: false,
        buildOrder: sh.call,
      );
      // Siguiente set de Actualidad: 8 nuevas, nada de las 8 sonadas.
      expect(a2.paths, hasLength(kFolderSetSize));
      expect(a2.paths.toSet().intersection(a1.paths.toSet()), isEmpty);
      final TrackSet b2 = await folderSetFor(
        lists,
        kb,
        b,
        warm: false,
        buildOrder: sh.call,
      );
      expect(b2.paths, hasLength(kFolderSetSize));
      expect(b2.paths.toSet().intersection(b1.paths.toSet()), isEmpty);
      expect(sh.built, 2, reason: 'solo una lista por carpeta');
    });

    test('sin repetir hasta agotar la carpeta; agotada, ciclo nuevo', () async {
      final PersistentLists lists = open();
      await lists.store.load();
      final _Shuffles sh = _Shuffles();
      final List<String> f = _folder(tmp.path, 'Bachata', 20);
      const String k = 'folder:bachata';
      final Set<String> heard = <String>{};
      final List<int> sizes = <int>[];
      for (int i = 0; i < 3; i++) {
        final TrackSet s = await folderSetFor(
          lists,
          k,
          f,
          warm: false,
          buildOrder: sh.call,
        );
        sizes.add(s.paths.length);
        for (final String p in s.paths) {
          expect(heard.add(p), isTrue, reason: 'repetida $p');
        }
        playAll(lists, k, s.paths);
      }
      expect(sizes, <int>[8, 8, 4]);
      expect(heard, f.toSet());
      expect(sh.built, 1);
      // Agotada: ciclo nuevo con otro shuffle, otra vez de 8.
      final TrackSet again = await folderSetFor(
        lists,
        k,
        f,
        warm: false,
        buildOrder: sh.call,
      );
      expect(sh.built, 2, reason: 'shuffle 2');
      expect(again.paths, hasLength(kFolderSetSize));
      expect(again.paths.every(f.contains), isTrue);
    });

    test('sets de 8: kFolderSetSize = 8 en folder_sets', () {
      expect(kFolderSetSize, 8);
      expect(
        _src('lib/core/folder_sets.dart'),
        contains('const int kFolderSetSize = 8'),
      );
    });
  });

  group('Fiesta (2 o mas generos): sets de 8 por genero de v3.2.44', () {
    Map<String, List<String>> groups() => <String, List<String>>{
      'salsa': <String>[for (int i = 0; i < 100; i++) 'C:/b/salsa/s$i.mp3'],
      'merengue': <String>[
        for (int i = 0; i < 50; i++) 'C:/b/merengue/m$i.mp3',
      ],
      'cumbia': <String>[for (int i = 0; i < 40; i++) 'C:/b/cumbia/c$i.mp3'],
    };

    String sub(String p) => p.split('/')[2];

    Future<TrackSet> nextSet(
      PersistentLists lists,
      String? current,
      String? last, {
      PersistentBuildOrder? order,
    }) => fiestaSetFor(
      lists,
      'bailables',
      groups(),
      current: current,
      exclude: <String>[?last],
      warm: false,
      buildOrder: order ?? _Shuffles().call,
    );

    test('cada set es de 8 de un solo genero y rota por todos', () async {
      final PersistentLists lists = open();
      await lists.store.load();
      final List<TrackSet> sets = <TrackSet>[];
      String? cur;
      String? last;
      for (int i = 0; i < 3; i++) {
        final TrackSet s = await nextSet(lists, cur, last);
        expect(s.paths, hasLength(kFolderSetSize));
        expect(s.paths.map(sub).toSet(), hasLength(1));
        expect(fiestaSubOfKey(s.owner), sub(s.paths.first));
        sets.add(s);
        cur = fiestaSubOfKey(s.owner);
        playAll(lists, s.owner, s.paths);
        last = s.paths.last;
      }
      expect(
        sets.map((TrackSet s) => fiestaSubOfKey(s.owner)).toSet(),
        <String>{'salsa', 'merengue', 'cumbia'},
      );
    });

    test('cada genero retoma su siguiente set sin repetir; agotado, '
        'ciclo nuevo solo de ese genero', () async {
      final PersistentLists lists = open();
      await lists.store.load();
      final Map<String, List<String>> g = <String, List<String>>{
        'a': <String>[for (int i = 0; i < 8; i++) 'C:/f/a/a$i.mp3'],
        'b': <String>[for (int i = 0; i < 24; i++) 'C:/f/b/b$i.mp3'],
      };
      final List<TrackSet> got = <TrackSet>[];
      String? cur;
      String? last;
      for (int i = 0; i < 4; i++) {
        final TrackSet s = await fiestaSetFor(
          lists,
          'tropical',
          g,
          current: cur,
          exclude: <String>[?last],
          warm: false,
        );
        expect(s.paths, isNotEmpty);
        expect(s.paths.length, lessThanOrEqualTo(kFolderSetSize));
        got.add(s);
        cur = fiestaSubOfKey(s.owner);
        playAll(lists, s.owner, s.paths);
        last = s.paths.last;
      }
      expect(got.map((TrackSet s) => fiestaSubOfKey(s.owner)).toList(), <String>[
        'a',
        'b',
        'a',
        'b',
      ]);
      // 'a' tiene solo 8: su segunda vuelta es un ciclo nuevo del mismo set.
      expect(got[2].paths.toSet(), got[0].paths.toSet());
      // 'b' sigue su cursor: la segunda vuelta no repite la primera.
      expect(got[3].paths, hasLength(kFolderSetSize));
      expect(got[3].paths.toSet().intersection(got[1].paths.toSet()), isEmpty);
    });

    test('el Hub arma Fiesta con sets de 8 por genero (fiestaSetFor)', () {
      final String hub = _src('lib/providers/vibe_hub_provider.dart');
      expect(hub, contains('fiestaSetFor('));
      expect(hub, isNot(contains('fiestaQueueFor(')));
    });
  });
}
