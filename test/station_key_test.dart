import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:gatomix/core/gatomix_store.dart';
import 'package:gatomix/core/livedj_order.dart';
import 'package:gatomix/core/station_key.dart';

// stationKeyOf: la tonalidad que usan las colas de Radio y Fiesta. Misma
// prioridad y mismo resultado que harmonicKeyOf (nombre de archivo -> espejo
// DNA -> .gatomix.json), pero con un indice por carpeta: harmonicKeyOf lee
// el .gatomix.json recorriendo todas sus entradas por pista (N^2; 2000
// pistas sin clave = ~7,7 s en el hilo de UI, medido). Todo en %TEMP%.

final String _sep = Platform.pathSeparator;

void main() {
  late Directory tmp;
  late String dir;

  setUp(() {
    tmp = Directory.systemTemp.createTempSync('gmx_stationkey_');
    dir = '${tmp.path}${_sep}Salsa';
    Directory(dir).createSync(recursive: true);
  });

  tearDown(() {
    GatomixStore.forget(<String>[dir, tmp.path]);
    debugForgetTrackDnaMemory();
    try {
      tmp.deleteSync(recursive: true);
    } catch (_) {}
  });

  String track(String name) => '$dir$_sep$name';

  void writeMeta(String where, Map<String, dynamic> meta) {
    File('$where$_sep.gatomix.json').writeAsStringSync(
      jsonEncode(<String, dynamic>{'djMetadata': meta}),
    );
  }

  test('prioridad: nombre, luego DNA, luego .gatomix.json', () async {
    final String named = track('Uno - Tema 8A.mp3');
    final String dna = track('Dos - Tema.mp3');
    final String both = track('Tres - Tema 5B.mp3');
    final String stored = track('Cuatro - Tema.mp3');
    final String dnaAndStored = track('Cinco - Tema.mp3');
    final String none = track('Seis - Tema.mp3');
    writeMeta(dir, <String, dynamic>{
      stored: <String, dynamic>{'bpm': 120.0, 'key': '11A'},
      dnaAndStored: <String, dynamic>{'bpm': 120.0, 'key': '3A'},
    });
    await saveTrackDna(dna, const TrackDnaEntry(camelot: '9A'));
    await saveTrackDna(both, const TrackDnaEntry(camelot: '2A'));
    await saveTrackDna(dnaAndStored, const TrackDnaEntry(camelot: '7B'));
    await saveTrackDna(none, const TrackDnaEntry(camelot: '-'));
    expect(stationKeyOf(named), '8A');
    expect(stationKeyOf(dna), '9A');
    expect(stationKeyOf(both), '5B');
    expect(stationKeyOf(stored), '11A');
    expect(stationKeyOf(dnaAndStored), '7B');
    expect(stationKeyOf(none), isNull);
    expect(stationKeyOf(''), isNull);
  });

  test('mismo resultado que harmonicKeyOf en los casos del .gatomix.json', () {
    final String a = track('A - Uno.mp3');
    final String b = track('B - Dos.mp3');
    final String c = track('C - Tres.mp3');
    final String d = track('D - Cuatro.mp3');
    final String e = track('E - Cinco.mp3');
    final String f = track('F - Seis.mp3');
    writeMeta(dir, <String, dynamic>{
      a: <String, dynamic>{'bpm': 120.0, 'key': '9A'},
      // Guardada con otra ruta (biblioteca movida): gana el mismo nombre.
      '${tmp.path}${_sep}Vieja${_sep}B - Dos.mp3': <String, dynamic>{
        'key': ' 4B ',
      },
      c: 118.0,
      // Primera entrada sin clave, segunda (otra ruta, mismo nombre) con.
      '${tmp.path}${_sep}X${_sep}D - Cuatro.mp3': <String, dynamic>{
        'bpm': 100.0,
      },
      '${tmp.path}${_sep}Y${_sep}D - Cuatro.mp3': <String, dynamic>{
        'key': '1A',
      },
      e: <String, dynamic>{'bpm': 90.0, 'key': '   '},
      // Clave con espacio y minuscula, y clave fuera de rango.
      f: <String, dynamic>{'key': '12 b'},
      track('G - Siete.mp3'): <String, dynamic>{'key': '13A'},
    });
    for (final String p in <String>[
      a,
      b,
      c,
      d,
      e,
      f,
      track('G - Siete.mp3'),
      track('No existe.mp3'),
    ]) {
      expect(stationKeyOf(p), harmonicKeyOf(p), reason: p);
    }
    expect(stationKeyOf(a), '9A');
    expect(stationKeyOf(b), '4B');
    expect(stationKeyOf(c), isNull);
    expect(stationKeyOf(d), '1A');
    expect(stationKeyOf(f), '12B');
    expect(stationKeyOf(track('G - Siete.mp3')), isNull);
  });

  test('un .gatomix.json que se escribe despues se ve (cambia el indice)', () {
    final String a = track('A - Uno.mp3');
    expect(stationKeyOf(a), isNull);
    saveTrackMusic(a, bpm: 120, camelot: '6A');
    expect(stationKeyOf(a), '6A');
    expect(harmonicKeyOf(a), '6A');
  });

  test('2000 pistas sin clave en una carpeta de 2000 entradas: menos de '
      '1,5 s en total', () {
    final Map<String, dynamic> meta = <String, dynamic>{};
    final List<String> paths = <String>[];
    for (int i = 0; i < 2000; i++) {
      final String p = track('Artista $i - Tema $i.mp3');
      paths.add(p);
      meta[p] = i % 4 == 0
          ? <String, dynamic>{'bpm': 120.0, 'key': '${1 + i % 12}A'}
          : <String, dynamic>{'bpm': 120.0};
    }
    writeMeta(dir, meta);
    final Stopwatch sw = Stopwatch()..start();
    int withKey = 0;
    for (final String p in paths) {
      if (stationKeyOf(p) != null) withKey++;
    }
    sw.stop();
    expect(withKey, 500);
    expect(
      sw.elapsedMilliseconds,
      lessThan(1500),
      reason: '${sw.elapsedMilliseconds} ms',
    );
  });
}