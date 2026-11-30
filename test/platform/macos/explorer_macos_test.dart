// Paso 3 (DIF-48): paridad del Explorador con el registro forzado a macOS
// (y Linux, que distingue mayusculas y no pide permisos). Esperado =
// comportamiento previo al paso 3 (aa16580).
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:gatomix/core/platform/platform_registry.dart';

import '../explorer_fixture.dart';

void main() {
  late Directory root;
  setUp(() => root = buildExplorerFixture());
  tearDown(() => root.deleteSync(recursive: true));

  test('macOS/Linux: raiz del arbol = ~/Music o /; otra plataforma = /', () {
    for (final TargetOs os in <TargetOs>[TargetOs.macos, TargetOs.linux]) {
      expect(treeRoot(os, <String, String>{'HOME': '/Users/g'}), '/Users/g/Music');
      expect(treeRoot(os, <String, String>{}), '/');
    }
    expect(treeRoot(TargetOs.other, <String, String>{'HOME': '/Users/g'}), '/');
  });

  test('macOS: listado igual (portada/.lrc sin mayusculas)', () async {
    expect(await explorerSnapshot(TargetOs.macos, root),
        expectedSnapshot(fold: true));
  });

  test('Linux: listado igual (distingue mayusculas)', () async {
    expect(await explorerSnapshot(TargetOs.linux, root),
        expectedSnapshot(fold: false));
  });

  test('macOS: arranque pide solo storage; Linux nada', () async {
    expect(await permissionCalls(TargetOs.macos, FakeStoragePermissions.new),
        <String, Object?>{
      'checksAccessAtBoot': true,
      'early': <String>[],
      'boot': <String>['storage.request'],
    });
    expect(await permissionCalls(TargetOs.linux, FakeStoragePermissions.new),
        <String, Object?>{
      'checksAccessAtBoot': false,
      'early': <String>[],
      'boot': <String>[],
    });
  });
}
