// _K Paso 2 (Gabriel t502u): modelo SCNet estandar int8 (MIT, rten 0.24)
// empaquetado en las 4 plataformas. Se extrae del bundle a
// <soporte>/models/scnet (idempotente por tamano, .part + rename) y Rust lo
// abre por ruta. Sin red, sin abrir la app; carpetas temporales.
import 'dart:io';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:gatomix/core/scnet_model_assets.dart';

void main() {
  late Directory tmp;
  late List<String> loads;

  Future<ByteData> fakeLoad(String key) async {
    loads.add(key);
    return ByteData(ScnetModelAssets.modelBytes);
  }

  setUp(() {
    tmp = Directory.systemTemp.createTempSync('gmx_scnet_');
    loads = <String>[];
  });

  tearDown(() {
    if (tmp.existsSync()) tmp.deleteSync(recursive: true);
  });

  final String sep = Platform.pathSeparator;

  test('manifiesto: asset real con el tamano exacto y pubspec lo declara', () {
    expect(ScnetModelAssets.assetDir, 'assets/models/scnet');
    expect(ScnetModelAssets.modelFile, 'scnet.int8.f32init.onnx');
    expect(ScnetModelAssets.modelBytes, 13071287);
    expect(
      ScnetModelAssets.modelSha256,
      'b19a08d1e5d5973b92f532057fec742ee27100808e6180a0e700ee32c270c7d8',
    );
    final File f = File(ScnetModelAssets.assetKey);
    expect(f.existsSync(), isTrue, reason: 'falta ${f.path}');
    expect(f.lengthSync(), ScnetModelAssets.modelBytes);
    // ONNX = protobuf: el primer campo es ir_version (tag 0x08).
    expect(f.openSync().readSync(1), <int>[0x08]);
    final String pubspec = File('pubspec.yaml').readAsStringSync();
    expect(pubspec, contains('- ${ScnetModelAssets.assetDir}/'));
    // Unico modelo de karaoke en assets: nada de HQ_3/UVR.
    final List<String> modelos = Directory(ScnetModelAssets.assetDir)
        .listSync()
        .map((FileSystemEntity e) => e.path.split(RegExp(r'[\\/]')).last)
        .toList();
    expect(modelos, <String>[ScnetModelAssets.modelFile]);
  });

  test('ensure en las 4 plataformas: extrae a soporte/models/scnet y devuelve la ruta', () async {
    final String path = await ScnetModelAssets.ensure(
      supportDir: () async => tmp.path,
      load: fakeLoad,
    );
    expect(path, '${tmp.path}${sep}models${sep}scnet$sep${ScnetModelAssets.modelFile}');
    expect(File(path).lengthSync(), ScnetModelAssets.modelBytes);
    expect(loads, <String>[ScnetModelAssets.assetKey]);
    loads.clear();
    expect(
      await ScnetModelAssets.ensure(supportDir: () async => tmp.path, load: fakeLoad),
      path,
    );
    expect(loads, isEmpty, reason: 'idempotente: no vuelve a leer el bundle');
  });

  test('tamano distinto se reescribe y no deja .part', () async {
    final String dir = '${tmp.path}${sep}m';
    expect(await ScnetModelAssets.extractTo(dir, fakeLoad), isTrue);
    File('$dir$sep${ScnetModelAssets.modelFile}').writeAsBytesSync(<int>[1, 2, 3]);
    loads.clear();
    expect(await ScnetModelAssets.extractTo(dir, fakeLoad), isTrue);
    expect(loads.length, 1);
    expect(File('$dir$sep${ScnetModelAssets.modelFile}').lengthSync(), ScnetModelAssets.modelBytes);
    expect(Directory(dir).listSync().where((FileSystemEntity f) => f.path.endsWith('.part')), isEmpty);
  });

  test('asset ausente o de otro tamano: falla limpio, sin basura', () async {
    Future<ByteData> wrong(String key) async => ByteData(10);
    Future<ByteData> missing(String key) async => throw Exception('sin asset');
    final String dir = '${tmp.path}${sep}x';
    expect(await ScnetModelAssets.extractTo(dir, wrong), isFalse);
    expect(await ScnetModelAssets.extractTo(dir, missing), isFalse);
    expect(File('$dir$sep${ScnetModelAssets.modelFile}').existsSync(), isFalse);
    expect(
      tmp.listSync(recursive: true).where((FileSystemEntity f) => f.path.endsWith('.part')),
      isEmpty,
    );
    await expectLater(
      ScnetModelAssets.ensure(supportDir: () async => tmp.path, load: wrong),
      throwsA(isA<Exception>()),
    );
  });
}
