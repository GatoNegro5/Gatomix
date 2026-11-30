// Paso 3 (DIF-48): paridad del Explorador con el registro forzado a Windows.
// Esperado = comportamiento previo al paso 3 (aa16580).
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:gatomix/core/platform/platform_registry.dart';

import '../explorer_fixture.dart';

void main() {
  late Directory root;
  setUp(() => root = buildExplorerFixture());
  tearDown(() => root.deleteSync(recursive: true));

  test(r'Windows: raiz del arbol = %USERPROFILE%\Music o C:\Music', () {
    expect(treeRoot(TargetOs.windows, <String, String>{'USERPROFILE': r'C:\Users\ASUS'}),
        r'C:\Users\ASUS\Music');
    expect(treeRoot(TargetOs.windows, <String, String>{}), r'C:\Music');
  });

  test('Windows: listado, filtros y orden iguales (portada/.lrc sin mayusculas)', () async {
    expect(await explorerSnapshot(TargetOs.windows, root),
        expectedSnapshot(fold: true));
  });

  test('Windows: no pide permisos', () async {
    expect(await permissionCalls(TargetOs.windows, FakeStoragePermissions.new),
        <String, Object?>{
      'checksAccessAtBoot': false,
      'early': <String>[],
      'boot': <String>[],
    });
  });
}
