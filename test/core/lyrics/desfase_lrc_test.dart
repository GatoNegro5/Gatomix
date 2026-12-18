import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:gatomix/core/lan_sync_plan.dart';
import 'package:gatomix/core/library_guard.dart';

// PENDIENTE-3C: `<base>.desfase.lrc` (letra corregida por el LAB, archivo
// nuevo junto al mp3) se LEE antes que el espejo y que el `.lrc` original,
// que queda intacto, y viaja por Sync LAN con su mp3 (nunca con un `_K`).
// Todo en %TEMP%: nunca la biblioteca ni el %LOCALAPPDATA% reales.

final String _s = Platform.pathSeparator;

void main() {
  late Directory tmp;
  late String lib;
  late String cache;
  late String legacy;

  setUp(() async {
    tmp = await Directory.systemTemp.createTemp('gmx_desfase_');
    lib = '${tmp.path}${_s}Music';
    cache = '${tmp.path}${_s}cache';
    legacy = '${tmp.path}${_s}legacy';
    Directory('$lib${_s}ReGenial${_s}Baladas').createSync(recursive: true);
    Directory('${tmp.path}${_s}Libre').createSync(recursive: true);
    Directory(cache).createSync(recursive: true);
    debugLibraryRoots = <String>[lib];
    debugLibraryCacheRoot = cache;
    debugLegacyLibraryCacheRoot = null;
  });

  tearDown(() async {
    debugLibraryRoots = null;
    debugLibraryCacheRoot = null;
    debugLegacyLibraryCacheRoot = null;
    try {
      await tmp.delete(recursive: true);
    } catch (_) {}
  });

  String libAudio(String name) => '$lib${_s}ReGenial${_s}Baladas$_s$name';
  String freeAudio(String name) => '${tmp.path}${_s}Libre$_s$name';
  String lrcOf(String audio) =>
      audio.replaceAll(RegExp(r'\.mp3$', caseSensitive: false), '.lrc');
  String desfaseOf(String audio) =>
      audio.replaceAll(RegExp(r'\.mp3$', caseSensitive: false), '.desfase.lrc');

  File mirrorWith(String audio, String text) {
    final File m = libraryLrcMirror(audio);
    m.parent.createSync(recursive: true);
    m.writeAsStringSync(text);
    return m;
  }

  group('lrcReadFile con .desfase.lrc', () {
    test('biblioteca: gana sobre el espejo y sobre el .lrc', () {
      final String audio = libAudio('Tema.mp3');
      File(audio).writeAsBytesSync(<int>[1]);
      File(lrcOf(audio)).writeAsStringSync('[00:01.00]original');
      mirrorWith(audio, '[00:01.00]espejo');
      File(desfaseOf(audio)).writeAsStringSync('[00:02.00]corregida');
      final File got = lrcReadFile(audio, lrcOf(audio));
      expect(got.path, desfaseOf(audio));
      expect(got.readAsStringSync(), '[00:02.00]corregida');
      expect(File(lrcOf(audio)).readAsStringSync(), '[00:01.00]original');
    });

    test('fuera de la biblioteca: gana sobre el .lrc (mayusculas .MP3)', () {
      final String audio = freeAudio('Libre.MP3');
      File(audio).writeAsBytesSync(<int>[1]);
      File(lrcOf(audio)).writeAsStringSync('[00:01.00]original');
      File(desfaseOf(audio)).writeAsStringSync('[00:02.00]corregida');
      expect(lrcReadFile(audio, lrcOf(audio)).path, desfaseOf(audio));
    });

    test('lrcPath ya .desfase.lrc: no duplica el sufijo', () {
      final String audio = freeAudio('Doble.mp3');
      File(desfaseOf(audio)).writeAsStringSync('[00:02.00]corregida');
      final File got = lrcReadFile(audio, desfaseOf(audio));
      expect(got.path, desfaseOf(audio));
      expect(got.path.contains('.desfase.desfase'), isFalse);
    });

    test('vacio (0 bytes) o ausente: el orden de siempre', () {
      final String a = libAudio('Espejo.mp3');
      final File m = mirrorWith(a, '[00:01.00]espejo');
      File(desfaseOf(a)).writeAsBytesSync(<int>[]);
      expect(lrcReadFile(a, lrcOf(a)).path, m.path);

      final String b = libAudio('Junto.mp3');
      expect(lrcReadFile(b, lrcOf(b)).path, lrcOf(b));

      final String c = freeAudio('Vacio.mp3');
      File(desfaseOf(c)).writeAsBytesSync(<int>[]);
      expect(lrcReadFile(c, lrcOf(c)).path, lrcOf(c));
    });

    test('vacio: el espejo heredado sigue antes del .lrc', () {
      debugLegacyLibraryCacheRoot = legacy;
      final String audio = libAudio('Viejo.mp3');
      final File m = libraryLrcMirror(audio);
      final File old = File(legacy + m.path.substring(cache.length));
      old.parent.createSync(recursive: true);
      old.writeAsStringSync('[00:01.00]heredado');
      File(desfaseOf(audio)).writeAsBytesSync(<int>[]);
      expect(lrcReadFile(audio, lrcOf(audio)).path, old.path);
    });
  });

  group('lanCompanions con .desfase.lrc', () {
    const List<String> dir = <String>[
      'Tema.mp3',
      'Tema.lrc',
      'Tema.DESFASE.lrc',
      'Tema_K.mp3',
      'Tema_K.lrc',
      'Tema_K.desfase.lrc',
      'Tema.desfase.lrc.part',
      'Otro.desfase.lrc',
    ];

    test('viaja con su mp3 (nombre real en disco)', () {
      final List<String> got = lanCompanions('Tema.mp3', dir);
      expect(got, contains('Tema.DESFASE.lrc'));
      expect(got, contains('Tema.lrc'));
      expect(got, isNot(contains('Otro.desfase.lrc')));
      expect(got, isNot(contains('Tema.desfase.lrc.part')));
    });

    test('nunca para _K', () {
      final List<String> normal = lanCompanions(
        'Tema.mp3',
        dir,
        withKaraoke: true,
      );
      expect(normal, isNot(contains('Tema_K.desfase.lrc')));
      final List<String> k = lanCompanions('Tema_K.mp3', dir);
      expect(k, isNot(contains('Tema_K.desfase.lrc')));
    });
  });
}
