// Similitud C6: servicio de canciones parecidas (almacen + matematica + LDA).
// Sin Rust ni red; carpetas temporales.
import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:gatomix/core/similitud/similitud_math.dart';
import 'package:gatomix/core/similitud/similitud_service.dart';
import 'package:gatomix/core/similitud/similitud_store.dart';

List<double> _v(Map<int, double> c) {
  final List<double> v = List<double>.filled(320, 0);
  c.forEach((int i, double x) => v[i] = x);
  return simL2(v);
}

void main() {
  late Directory tmp;
  late String sep;

  setUp(() {
    tmp = Directory.systemTemp.createTempSync('gmx_simsvc_');
    sep = Platform.pathSeparator;
  });

  tearDown(() {
    SimilitudService.debugSetShared(null);
    if (tmp.existsSync()) tmp.deleteSync(recursive: true);
  });

  Future<SimilitudService> svc() => SimilitudService.open(
    supportDir: () async => tmp.path,
    loadString: (String k) async => throw StateError('sin bundle'),
  );

  SimEntry e(String name, List<double> v, {SimMeta meta = const SimMeta()}) =>
      SimEntry(
        path: '/m/$name.mp3',
        bytes: 10,
        vec: v,
        source: kSimFromPackage,
        meta: meta,
      );

  test(
    'parecidas: la cercana primero, sin la semilla ni lo excluido',
    () async {
      final SimilitudService s = await svc();
      expect(s.lda, isNull, reason: 'sin LDA compara solo con el coseno');
      s.store
        ..put(e('A', _v(<int, double>{0: 1})))
        ..put(e('B', _v(<int, double>{0: 0.9, 1: 0.1})))
        ..put(e('C', _v(<int, double>{2: 1})))
        ..put(e('D', _v(<int, double>{3: 1})));
      expect(s.similarTo('/m/A.mp3', n: 3).first, '/m/B.mp3');
      expect(s.similarTo('/m/A.mp3', n: 3), isNot(contains('/m/A.mp3')));
      // Misma mayuscula que la ruta guardada: en Linux audioPathKey no iguala /M y /m.
      expect(
        s.similarTo('/m/A.mp3', exclude: <String>['/m/B.mp3']),
        isNot(contains('/m/B.mp3')),
      );
      expect(s.similarTo('/m/nada.mp3'), isEmpty);
    },
  );

  test('el BPM del paquete rellena cuando el llamador no lo sabe', () async {
    final SimilitudService s = await svc();
    s.store
      ..put(
        e('A', _v(<int, double>{0: 1, 1: 1}), meta: const SimMeta(bpm: 120)),
      )
      ..put(e('B', _v(<int, double>{0: 1, 2: 1}), meta: const SimMeta(bpm: 80)))
      ..put(
        e('C', _v(<int, double>{1: 1, 3: 1}), meta: const SimMeta(bpm: 121)),
      )
      ..put(e('Z', _v(<int, double>{4: 1})));
    // B y C empatan en sonido; C comparte BPM (+0,05) con A.
    expect(
      s.similarTo('/m/A.mp3', n: 2, bpmOf: (String p) => 0).first,
      '/m/C.mp3',
    );
    // Lo del llamador manda sobre el paquete.
    expect(
      s
          .similarTo(
            '/m/A.mp3',
            n: 2,
            bpmOf: (String p) =>
                p.endsWith('B.mp3') ? 120 : (p.endsWith('C.mp3') ? 80 : 0),
          )
          .first,
      '/m/B.mp3',
    );
  });

  test('importa el paquete, guarda y otro servicio lo ve', () async {
    final String music = '${tmp.path}${sep}Music';
    final File a = File('$music${sep}ReGenial${sep}a.mp3')
      ..createSync(recursive: true)
      ..writeAsBytesSync(<int>[1, 2, 3]);
    final File pkg = File('${tmp.path}$sep$kSimPackageFile')
      ..writeAsStringSync(
        jsonEncode(<String, dynamic>{
          'formato': kSimPackageFormat,
          'version': 1,
          'modelo': kSimModel,
          'recortes': 13,
          'canciones': <Map<String, dynamic>>[
            <String, dynamic>{
              'ruta': 'ReGenial/a.mp3',
              'bytes': 3,
              'vec': simVecToBase64(_v(<int, double>{0: 1})),
              'bpm': 98.0,
            },
            <String, dynamic>{
              'ruta': 'ReGenial/a_K.mp3',
              'bytes': 3,
              'vec': simVecToBase64(_v(<int, double>{0: 1})),
            },
          ],
        }),
      );
    final SimilitudService s = await svc();
    final SimImportResult r = await s.importPackageFile(pkg, musicRoot: music);
    expect(<int>[r.imported, r.rejectedKaraoke], <int>[1, 1]);
    final SimilitudService again = await svc();
    expect(again.hasVector(a.path.replaceAll('\\', '/'), bytes: 3), isTrue);
    expect(again.store.entryOf(a.path)?.meta.bpm, 98.0);
    final SimImportResult bad = await s.importPackageFile(
      File('${tmp.path}${sep}no.json'),
      musicRoot: music,
    );
    expect(bad.error, isNotNull);
  });

  test(
    'vector del telefono: recortes sobre -45 dB, se guarda; _K no entra',
    () async {
      final SimilitudService s = await svc();
      final List<List<double>> clips = <List<double>>[
        _v(<int, double>{0: 1}),
        _v(<int, double>{1: 1}),
      ];
      expect(
        await s.addComputed(
          '/m/x.mp3',
          bytes: 5,
          clips: clips,
          rmsDb: <double>[-20, -60],
        ),
        isTrue,
      );
      expect(
        s.store.entryOf('/m/x.mp3')!.vec[0],
        closeTo(1, 1e-9),
        reason: 'el recorte silencioso no cuenta',
      );
      expect(s.store.entryOf('/m/x.mp3')!.source, kSimFromPhone);
      expect(
        await s.addComputed(
          '/m/x_K.mp3',
          bytes: 5,
          clips: clips,
          rmsDb: <double>[-20, -20],
        ),
        isFalse,
      );
      final SimilitudService again = await svc();
      expect(again.hasVector('/m/x.mp3', bytes: 5), isTrue);
    },
  );

  test('LDA del bundle: version lda-v1-20261204', () async {
    final String txt = File(
      'assets/models/clap2/similitud_lda.json',
    ).readAsStringSync();
    final SimilitudService s = await SimilitudService.open(
      supportDir: () async => tmp.path,
      loadString: (String k) async => txt,
    );
    expect(s.lda?.version, 'lda-v1-20261204');
  });
}
