// 2026-12-09 (Gabriel pt691u): "si se arma de 8 o de 20 en 20 quitemosle
// porque arma las mismas y las mismas al salir y cambiarme de Radio a
// Automix, debe armarse toda la cola completa y se acaba la cola se arma de
// nuevo con shuffle 2 y asi... nunca traigas canciones de 20 en 20".
// La cola de una carpeta (Automix / Live DJ) y la de Fiesta es la lista
// COMPLETA de pendientes; cada lista retoma donde quedo sin rearmarse y solo
// al agotarse se baraja de nuevo. Todo en %TEMP%; nunca la biblioteca real.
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
    listsPath = '${tmp.path}${_sep}DjPlaylists$_sep$kPersistentListsName';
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

  group('carpeta (Automix / Live DJ)', () {
    test('la cola trae TODAS las canciones, no 8 ni 20', () async {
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
      expect(s.paths, hasLength(120));
      expect(s.paths.toSet(), f.toSet());
    });

    test('con musica sonando: todas menos la que suena', () async {
      final PersistentLists lists = open();
      await lists.store.load();
      final List<String> f = _folder(tmp.path, 'Momento', 45);
      final TrackSet s = await folderSetFor(
        lists,
        'folder:momento',
        f,
        exclude: <String>['C:/otra/suena.mp3'],
        warm: false,
        buildOrder: _Shuffles().call,
      );
      expect(s.paths, hasLength(45));
    });

    test('cambiar a otra carpeta y volver retoma donde iba, sin rearmar', () async {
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
      playAll(lists, ka, a1.paths.take(10));
      final TrackSet b1 = await folderSetFor(
        lists,
        kb,
        b,
        warm: false,
        buildOrder: sh.call,
      );
      expect(b1.paths, hasLength(40));
      expect(b1.paths.any(a.contains), isFalse);
      playAll(lists, kb, b1.paths.take(5));
      final TrackSet a2 = await folderSetFor(
        lists,
        ka,
        a,
        warm: false,
        buildOrder: sh.call,
      );
      // Mismo orden desde la 11: no se rearmo ni repite las 10 sonadas.
      expect(a2.paths, a1.paths.sublist(10));
      final TrackSet b2 = await folderSetFor(
        lists,
        kb,
        b,
        warm: false,
        buildOrder: sh.call,
      );
      expect(b2.paths, b1.paths.sublist(5));
      expect(sh.built, 2, reason: 'solo una lista por carpeta');
    });

    test('solo al acabarse entera se arma de nuevo con otro shuffle', () async {
      final PersistentLists lists = open();
      await lists.store.load();
      final _Shuffles sh = _Shuffles();
      final List<String> f = _folder(tmp.path, 'Bachata', 30);
      const String k = 'folder:bachata';
      final TrackSet c1 = await folderSetFor(
        lists,
        k,
        f,
        warm: false,
        buildOrder: sh.call,
      );
      // Suenan 29; con la ultima sonando se pide la siguiente cola.
      playAll(lists, k, c1.paths.take(29));
      final String last = c1.paths.last;
      final TrackSet c2 = await folderSetFor(
        lists,
        k,
        f,
        exclude: <String>[last],
        warm: false,
        buildOrder: sh.call,
      );
      expect(sh.built, 2, reason: 'shuffle 2');
      expect(c2.paths, hasLength(29));
      expect(c2.paths.contains(last), isFalse);
      expect(c2.paths, isNot(c1.paths.take(29).toList()));
    });

    test('sin tope de 8: no queda kFolderSetSize en el codigo', () {
      expect(_src('lib/core/folder_sets.dart'), isNot(contains('kFolderSetSize')));
      final String hub = _src('lib/providers/vibe_hub_provider.dart');
      expect(hub, isNot(contains('kFolderSetSize')));
      expect(hub, isNot(contains("'Modo Fiesta: sets de")));
    });
  });

  group('Fiesta (2 o mas generos)', () {
    Map<String, List<String>> groups() => <String, List<String>>{
      'salsa': <String>[for (int i = 0; i < 100; i++) 'C:/b/salsa/s$i.mp3'],
      'merengue': <String>[
        for (int i = 0; i < 50; i++) 'C:/b/merengue/m$i.mp3',
      ],
      'cumbia': <String>[for (int i = 0; i < 40; i++) 'C:/b/cumbia/c$i.mp3'],
    };

    String sub(String p) => p.split('/')[2];

    // DIF-87 (Gabriel 2026-12-10, revierte pt691u): sets por genero de 8.
    test('una sola cola completa en bloques de genero de maximo 8', () async {
      final PersistentLists lists = open();
      await lists.store.load();
      final TrackSet s = fiestaQueueFor(
        lists,
        'bailables',
        groups(),
        buildOrder: _Shuffles().call,
      );
      expect(s.paths, hasLength(190));
      expect(s.paths.toSet(), hasLength(190));
      // Bloques de 8 del mismo genero; nunca mas de 8 seguidas mientras
      // quede otro genero (la cola final, de un solo genero, sigue sola).
      final String tail = sub(s.paths.last);
      int end = s.paths.length;
      while (end > 0 && sub(s.paths[end - 1]) == tail) {
        end--;
      }
      int run = 1;
      int maxRun = 1;
      for (int i = 1; i < end; i++) {
        run = sub(s.paths[i]) == sub(s.paths[i - 1]) ? run + 1 : 1;
        maxRun = max(maxRun, run);
      }
      expect(maxRun, 8);
      expect(s.paths.take(8).map(sub).toSet(), hasLength(1));
      expect(
        s.paths.take(24).map(sub).toSet(),
        <String>{'salsa', 'merengue', 'cumbia'},
      );
    });

    test('retoma donde iba y solo al agotarse baraja de nuevo', () async {
      final PersistentLists lists = open();
      await lists.store.load();
      final _Shuffles sh = _Shuffles();
      final TrackSet s1 = fiestaQueueFor(
        lists,
        'bailables',
        groups(),
        buildOrder: sh.call,
      );
      playAll(lists, s1.owner, s1.paths.take(30));
      final TrackSet s2 = fiestaQueueFor(
        lists,
        'bailables',
        groups(),
        buildOrder: sh.call,
      );
      expect(s2.owner, s1.owner);
      expect(s2.paths, s1.paths.sublist(30));
      final int builtOnce = sh.built;
      playAll(lists, s2.owner, s2.paths.take(s2.paths.length - 1));
      final TrackSet s3 = fiestaQueueFor(
        lists,
        'bailables',
        groups(),
        buildOrder: sh.call,
        exclude: <String>[s2.paths.last],
      );
      expect(sh.built, greaterThan(builtOnce), reason: 'shuffle 2');
      expect(s3.paths, hasLength(189));
    });

    test('el Hub arma Fiesta con la cola completa (sin sets ni rotacion)', () {
      final String hub = _src('lib/providers/vibe_hub_provider.dart');
      expect(hub, contains('fiestaQueueFor('));
      expect(hub, isNot(contains('fiestaSetFor(')));
    });
  });
}
