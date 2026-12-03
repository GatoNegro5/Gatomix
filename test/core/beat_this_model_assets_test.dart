// 3.2.55 (BPM Paso 2, Gabriel t484u): modelo Beat This! en las 4 plataformas.
// Escritorio lo lee de los assets junto al ejecutable (Rust lo busca solo);
// Android/iPhone lo extraen a soporte/models/beat_this y Rust lo encuentra por
// GMX_BEAT_THIS_DIR. Sin red, sin abrir la app; carpetas temporales.
import 'dart:io';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:gatomix/core/beat_this_model_assets.dart';
import 'package:gatomix/core/platform/platform_registry.dart';

void main() {
  late Directory tmp;
  late Map<String, int> loads;

  Future<ByteData> fakeLoad(String key) async {
    loads[key] = (loads[key] ?? 0) + 1;
    final String name = key.split('/').last;
    return ByteData(BeatThisModelAssets.files[name]!);
  }

  setUp(() {
    tmp = Directory.systemTemp.createTempSync('gmx_bt_');
    loads = <String, int>{};
  });

  tearDown(() {
    PlatformRegistry.debugReset();
    if (tmp.existsSync()) tmp.deleteSync(recursive: true);
  });

  String inDir(String name) => '${tmp.path}${Platform.pathSeparator}$name';

  test('manifiesto: tamanos = assets reales y pubspec los declara', () {
    for (final MapEntry<String, int> e in BeatThisModelAssets.files.entries) {
      final File f = File('${BeatThisModelAssets.assetDir}/${e.key}');
      expect(f.existsSync(), isTrue, reason: 'falta ${f.path}');
      expect(f.lengthSync(), e.value, reason: e.key);
    }
    final String pubspec = File('pubspec.yaml').readAsStringSync();
    expect(pubspec, contains('- ${BeatThisModelAssets.assetDir}/'));
  });

  test('extrae los 2 archivos y la segunda vez no recarga nada', () async {
    expect(await BeatThisModelAssets.extractTo(tmp.path, fakeLoad), isTrue);
    for (final MapEntry<String, int> e in BeatThisModelAssets.files.entries) {
      expect(File(inDir(e.key)).lengthSync(), e.value);
    }
    expect(loads.length, 2);
    loads.clear();
    expect(await BeatThisModelAssets.extractTo(tmp.path, fakeLoad), isTrue);
    expect(loads, isEmpty, reason: 'idempotente: no vuelve a leer el bundle');
  });

  test('tamano distinto se reescribe solo ese archivo y sin .part', () async {
    await BeatThisModelAssets.extractTo(tmp.path, fakeLoad);
    File(inDir(BeatThisModelAssets.melFile)).writeAsBytesSync(<int>[1, 2, 3]);
    loads.clear();
    expect(await BeatThisModelAssets.extractTo(tmp.path, fakeLoad), isTrue);
    expect(loads.keys, <String>['${BeatThisModelAssets.assetDir}/${BeatThisModelAssets.melFile}']);
    expect(
      File(inDir(BeatThisModelAssets.melFile)).lengthSync(),
      BeatThisModelAssets.files[BeatThisModelAssets.melFile],
    );
    expect(tmp.listSync().where((FileSystemEntity f) => f.path.endsWith('.part')), isEmpty);
  });

  test('falta un asset o viene de otro tamano: false, sin lanzar ni dejar basura', () async {
    Future<ByteData> broken(String key) async =>
        key.endsWith(BeatThisModelAssets.melFile) ? throw Exception('sin asset') : fakeLoad(key);
    expect(await BeatThisModelAssets.extractTo(tmp.path, broken), isFalse);
    Future<ByteData> wrongSize(String key) async => ByteData(10);
    final Directory other = Directory(inDir('otro'));
    expect(await BeatThisModelAssets.extractTo(other.path, wrongSize), isFalse);
    expect(
      tmp.listSync(recursive: true).where((FileSystemEntity f) => f.path.endsWith('.part')),
      isEmpty,
    );
    expect(File('${other.path}${Platform.pathSeparator}${BeatThisModelAssets.beatFile}').existsSync(), isFalse);
  });

  test('Android e iPhone: GMX_BEAT_THIS_DIR = soporte/models/beat_this', () async {
    for (final TargetOs os in <TargetOs>[TargetOs.android, TargetOs.ios]) {
      PlatformRegistry.debugForce(os);
      final Map<String, String> env = <String, String>{};
      final String? dir = await BeatThisModelAssets.exposeDir(
        supportDir: () async => tmp.path,
        setEnv: (String k, String v) {
          env[k] = v;
          return true;
        },
      );
      final String sep = Platform.pathSeparator;
      expect(dir, '${tmp.path}${sep}models${sep}beat_this', reason: '$os');
      expect(env, <String, String>{BeatThisModelAssets.envVar: dir!});
    }
  });

  test('escritorio: no extrae ni toca el entorno (Rust lee los assets junto al exe)', () async {
    for (final TargetOs os in <TargetOs>[TargetOs.windows, TargetOs.macos]) {
      PlatformRegistry.debugForce(os);
      bool called = false;
      final String? dir = await BeatThisModelAssets.exposeDir(
        supportDir: () async => tmp.path,
        setEnv: (String k, String v) => called = true,
      );
      expect(dir, isNull);
      expect(called, isFalse);
    }
  });

  test('si setenv o la carpeta de soporte fallan, el arranque sigue', () async {
    PlatformRegistry.debugForce(TargetOs.android);
    expect(
      await BeatThisModelAssets.exposeDir(
        supportDir: () async => tmp.path,
        setEnv: (String k, String v) => throw StateError('sin setenv'),
      ),
      isNull,
    );
    expect(
      await BeatThisModelAssets.exposeDir(
        supportDir: () async => throw StateError('sin soporte'),
        setEnv: (String k, String v) => true,
      ),
      isNull,
    );
  });

  test('start en Android: entorno primero y extraccion en segundo plano', () async {
    PlatformRegistry.debugForce(TargetOs.android);
    String? seen;
    await BeatThisModelAssets.start(
      supportDir: () async => tmp.path,
      setEnv: (String k, String v) {
        seen = v;
        return true;
      },
      load: fakeLoad,
    );
    expect(seen, isNotNull);
    expect(await BeatThisModelAssets.extraction, isTrue);
    expect(File('$seen${Platform.pathSeparator}${BeatThisModelAssets.beatFile}').existsSync(), isTrue);
  });
}
