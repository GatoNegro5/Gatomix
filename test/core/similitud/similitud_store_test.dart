// C3 similitud: almacen persistente e importador del paquete de la laptop.
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:gatomix/core/similitud/similitud_math.dart';
import 'package:gatomix/core/similitud/similitud_store.dart';

List<double> _vec(int hot) =>
    simL2(<double>[for (int i = 0; i < 320; i++) i == hot ? 1.0 : 0.01]);

Map<String, dynamic> _pkg(List<Map<String, dynamic>> canciones) =>
    <String, dynamic>{
      'formato': kSimPackageFormat,
      'version': 1,
      'modelo': kSimModel,
      'recortes': 13,
      'canciones': canciones,
    };

void main() {
  late Directory tmp;
  setUp(() async => tmp = await Directory.systemTemp.createTemp('gmx_sim_'));
  tearDown(() async => tmp.delete(recursive: true));

  test('importa con tamano igual, rechaza _K, faltantes, otro tamano y ..', () {
    final SimilitudStore s = SimilitudStore(File('${tmp.path}/s.json'));
    const String root = '/storage/emulated/0/Music';
    final Map<String, int> disk = <String, int>{
      '$root/ReGenial/A - Uno.mp3': 100,
      '$root/ReGenial/B - Dos.mp3': 200,
      '$root/ReGenial/A - Uno_K.mp3': 300,
    };
    final SimImportResult r = s.importPackage(
      _pkg(<Map<String, dynamic>>[
        <String, dynamic>{
          'ruta': 'ReGenial/A - Uno.mp3',
          'bytes': 100,
          'vec': simVecToBase64(_vec(1)),
          'bpm': 120.5,
          'camelot': '8A',
        },
        <String, dynamic>{
          'ruta': 'ReGenial/B - Dos.mp3',
          'bytes': 999,
          'vec': simVecToBase64(_vec(2)),
        },
        <String, dynamic>{
          'ruta': 'ReGenial/A - Uno_K.mp3',
          'bytes': 300,
          'vec': simVecToBase64(_vec(3)),
        },
        <String, dynamic>{
          'ruta': 'ReGenial/C - Tres.mp3',
          'bytes': 1,
          'vec': simVecToBase64(_vec(4)),
        },
        <String, dynamic>{
          'ruta': '../fuera.mp3',
          'bytes': 1,
          'vec': simVecToBase64(_vec(5)),
        },
      ]),
      musicRoot: '$root/',
      sizeOf: (String p) => disk[p],
    );
    expect(r.error, isNull);
    expect(
      <int>[r.imported, r.sizeMismatch, r.rejectedKaraoke, r.missing],
      <int>[1, 1, 1, 2],
    );
    final SimEntry e = s.entryOf('$root/ReGenial/A - Uno.mp3')!;
    expect(e.source, kSimFromPackage);
    expect(e.meta.bpm, 120.5);
    expect(e.meta.camelot, '8A');
    expect(s.hasVector('$root/ReGenial/A - Uno.mp3', bytes: 100), isTrue);
    expect(s.hasVector('$root/ReGenial/A - Uno.mp3', bytes: 101), isFalse);
  });

  test('no pisa un vector ya guardado con el mismo tamano', () {
    final SimilitudStore s = SimilitudStore(File('${tmp.path}/s.json'));
    s.put(
      SimEntry(
        path: '/m/R/A.mp3',
        bytes: 5,
        vec: _vec(7),
        source: kSimFromPhone,
      ),
    );
    final SimImportResult r = s.importPackage(
      _pkg(<Map<String, dynamic>>[
        <String, dynamic>{
          'ruta': 'R/A.mp3',
          'bytes': 5,
          'vec': simVecToBase64(_vec(9)),
        },
      ]),
      musicRoot: '/m',
      sizeOf: (_) => 5,
    );
    expect(r.kept, 1);
    expect(s.entryOf('/m/R/A.mp3')!.source, kSimFromPhone);
  });

  test('paquete de otro modelo o formato no importa nada', () {
    final SimilitudStore s = SimilitudStore(File('${tmp.path}/s.json'));
    final Map<String, dynamic> p = _pkg(const <Map<String, dynamic>>[])
      ..['modelo'] = 'otro';
    expect(
      s.importPackage(p, musicRoot: '/m', sizeOf: (_) => 1).error,
      isNotNull,
    );
    expect(s.length, 0);
  });

  test('guardar y cargar ida y vuelta; _K nunca entra con put', () async {
    final File f = File('${tmp.path}/sub/similitud_v1.json');
    final SimilitudStore s = SimilitudStore(f);
    expect(
      s.put(
        SimEntry(
          path: '/m/R/X_K.mp3',
          bytes: 1,
          vec: _vec(0),
          source: kSimFromPhone,
        ),
      ),
      isFalse,
    );
    s.put(
      SimEntry(
        path: '/m/R/X.mp3',
        bytes: 42,
        vec: _vec(3),
        source: kSimFromPhone,
        clips: 5,
        meta: const SimMeta(energy: 0.4),
      ),
    );
    await s.save();
    expect(File('${f.path}.part').existsSync(), isFalse);
    final SimilitudStore t = SimilitudStore(f);
    await t.load();
    expect(t.length, 1);
    final SimEntry e = t.entryOf('/m/R/X.mp3')!;
    expect(
      <Object?>[e.bytes, e.clips, e.source, e.meta.energy],
      <Object?>[42, 5, kSimFromPhone, 0.4],
    );
    expect(e.vec[3], closeTo(_vec(3)[3], 1e-7));
  });
}
