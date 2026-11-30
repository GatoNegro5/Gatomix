// Paso 3 (DIF-48): paridad del Explorador con el registro forzado a iOS.
// Esperado = comportamiento previo al paso 3 (aa16580): raiz Documentos/Music,
// distingue mayusculas, el arranque pide storage.
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:gatomix/core/platform/platform_registry.dart';
import 'package:gatomix/djiphone/iphone_library.dart';

import '../explorer_fixture.dart';

void main() {
  late Directory root;
  setUp(() => root = buildExplorerFixture());
  tearDown(() {
    root.deleteSync(recursive: true);
    IphoneLibrary.musicRoot = '';
  });

  test('iOS: raiz del arbol = IphoneLibrary.musicRoot', () {
    IphoneLibrary.musicRoot = '/var/mobile/X/Documents/Music';
    expect(treeRoot(TargetOs.ios, <String, String>{'HOME': '/var/mobile/X'}),
        '/var/mobile/X/Documents/Music');
  });

  test('iOS: listado igual (distingue mayusculas)', () async {
    expect(await explorerSnapshot(TargetOs.ios, root),
        expectedSnapshot(fold: false));
  });

  test('iOS: arranque pide solo storage', () async {
    expect(await permissionCalls(TargetOs.ios, FakeStoragePermissions.new),
        <String, Object?>{
      'checksAccessAtBoot': true,
      'early': <String>[],
      'boot': <String>['storage.request'],
    });
  });
}
