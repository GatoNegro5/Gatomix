// Paso 3 (DIF-48): paridad del Explorador con el registro forzado a Android.
// Esperado = comportamiento previo al paso 3 (aa16580): raiz fija, mismos
// filtros y orden, portada/.lrc distinguiendo mayusculas, y los mismos
// pedidos de permiso que hacia main.dart (98-106 y 318-330).
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:gatomix/core/platform/platform_registry.dart';

import '../explorer_fixture.dart';

void main() {
  late Directory root;
  setUp(() => root = buildExplorerFixture());
  tearDown(() => root.deleteSync(recursive: true));

  test('Android: raiz del arbol = /storage/emulated/0/Music', () {
    expect(treeRoot(TargetOs.android, <String, String>{}),
        '/storage/emulated/0/Music');
    expect(treeRoot(TargetOs.android, <String, String>{'HOME': '/h'}),
        '/storage/emulated/0/Music');
  });

  test('Android: listado, filtros y orden iguales (distingue mayusculas)', () async {
    expect(await explorerSnapshot(TargetOs.android, root),
        expectedSnapshot(fold: false));
  });

  test('Android: permisos denegados -> mismos pedidos y orden que hoy', () async {
    expect(await permissionCalls(TargetOs.android, FakeStoragePermissions.new),
        <String, Object?>{
      'checksAccessAtBoot': true,
      'early': <String>[
        'manage.isDenied', 'manage.request', 'storage.isDenied', 'storage.request',
      ],
      'boot': <String>['manage.status.isGranted', 'manage.request', 'storage.request'],
    });
  });

  test('Android: permisos concedidos -> solo consultas y storage.request del arranque', () async {
    expect(
      await permissionCalls(
        TargetOs.android,
        () => FakeStoragePermissions(
          manageDenied: false, manageGranted: true, storageDenied: false),
      ),
      <String, Object?>{
        'checksAccessAtBoot': true,
        'early': <String>['manage.isDenied', 'storage.isDenied'],
        'boot': <String>['manage.status.isGranted', 'storage.request'],
      },
    );
  });
}
