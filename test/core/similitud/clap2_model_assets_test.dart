// Similitud C4: modelo CLAP2-XS int8 + LDA empaquetados. Android/iPhone
// extraen a soporte/models/clap2 y Rust lo encuentra por GMX_CLAP2_DIR;
// escritorio no hace nada. Sin red; carpetas temporales.
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:gatomix/core/platform/platform_registry.dart';
import 'package:gatomix/core/similitud/clap2_model_assets.dart';
import 'package:gatomix/core/similitud/similitud_math.dart';

void main() {
  late Directory tmp;
  late Map<String, int> loads;

  Future<ByteData> fakeLoad(String key) async {
    loads[key] = (loads[key] ?? 0) + 1;
    return ByteData(Clap2ModelAssets.files[key.split('/').last]!);
  }

  setUp(() {
    tmp = Directory.systemTemp.createTempSync('gmx_clap2_');
    loads = <String, int>{};
  });

  tearDown(() {
    PlatformRegistry.debugReset();
    if (tmp.existsSync()) tmp.deleteSync(recursive: true);
  });

  String inDir(String name) => '${tmp.path}${Platform.pathSeparator}$name';

  test(
    'manifiesto: tamanos = assets reales, pubspec los declara y la LDA carga',
    () {
      for (final MapEntry<String, int> e in Clap2ModelAssets.files.entries) {
        final File f = File('${Clap2ModelAssets.assetDir}/${e.key}');
        expect(f.existsSync(), isTrue, reason: 'falta ${f.path}');
        expect(f.lengthSync(), e.value, reason: e.key);
      }
      final File lda = File(Clap2ModelAssets.ldaAsset);
      expect(lda.lengthSync(), Clap2ModelAssets.ldaBytes);
      final SimLda l = SimLda.fromJson(
        jsonDecode(lda.readAsStringSync()) as Map<String, dynamic>,
      );
      expect(l.version, 'lda-v1-20261204');
      expect(l.mu.length, 320);
      expect(
        File('pubspec.yaml').readAsStringSync(),
        contains('- ${Clap2ModelAssets.assetDir}/'),
      );
      expect(
        File('docs/LICENCIAS_MODELOS.md').readAsStringSync(),
        contains('Apache-2.0'),
      );
    },
  );

  test(
    'extrae los 2 archivos de Rust y la segunda vez no recarga nada',
    () async {
      expect(await Clap2ModelAssets.extractTo(tmp.path, fakeLoad), isTrue);
      for (final MapEntry<String, int> e in Clap2ModelAssets.files.entries) {
        expect(File(inDir(e.key)).lengthSync(), e.value);
      }
      expect(loads.length, 2);
      loads.clear();
      expect(await Clap2ModelAssets.extractTo(tmp.path, fakeLoad), isTrue);
      expect(loads, isEmpty);
      expect(
        tmp.listSync().where((FileSystemEntity f) => f.path.endsWith('.part')),
        isEmpty,
      );
    },
  );

  test('asset roto o de otro tamano: false, sin lanzar', () async {
    Future<ByteData> wrongSize(String key) async => ByteData(10);
    expect(await Clap2ModelAssets.extractTo(tmp.path, wrongSize), isFalse);
    expect(File(inDir(Clap2ModelAssets.modelFile)).existsSync(), isFalse);
  });

  test(
    'Android e iPhone: GMX_CLAP2_DIR = soporte/models/clap2; escritorio nada',
    () async {
      for (final TargetOs os in <TargetOs>[TargetOs.android, TargetOs.ios]) {
        PlatformRegistry.debugForce(os);
        final Map<String, String> env = <String, String>{};
        final String? dir = await Clap2ModelAssets.exposeDir(
          supportDir: () async => tmp.path,
          setEnv: (String k, String v) {
            env[k] = v;
            return true;
          },
        );
        final String sep = Platform.pathSeparator;
        expect(dir, '${tmp.path}${sep}models${sep}clap2');
        expect(env, <String, String>{Clap2ModelAssets.envVar: dir!});
      }
      for (final TargetOs os in <TargetOs>[TargetOs.windows, TargetOs.macos]) {
        PlatformRegistry.debugForce(os);
        bool called = false;
        expect(
          await Clap2ModelAssets.exposeDir(
            supportDir: () async => tmp.path,
            setEnv: (String k, String v) => called = true,
          ),
          isNull,
        );
        expect(called, isFalse);
      }
    },
  );

  test(
    'start en Android: entorno primero y extraccion en segundo plano',
    () async {
      PlatformRegistry.debugForce(TargetOs.android);
      String? seen;
      await Clap2ModelAssets.start(
        supportDir: () async => tmp.path,
        setEnv: (String k, String v) {
          seen = v;
          return true;
        },
        load: fakeLoad,
      );
      expect(await Clap2ModelAssets.extraction, isTrue);
      expect(
        File(
          '$seen${Platform.pathSeparator}${Clap2ModelAssets.modelFile}',
        ).existsSync(),
        isTrue,
      );
    },
  );
}
