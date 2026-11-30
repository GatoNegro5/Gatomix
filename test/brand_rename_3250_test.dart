// 3.2.50 (DIF-33 fase 2, Gabriel: "ya no existe difogo sino gatomix,
// cambialo todo"): paquete, imports y exe de Windows pasan a gatomix. El
// instalador conserva AppId=GatoMix (actualiza en sitio) y borra el
// difogo.exe viejo. Siguen intactos: bundle id, applicationId/namespace,
// gatomix-tv.apk, crate rust_lib_gatomix_player y bindings FFI. Los datos
// del usuario no dependen del nombre del paquete. Solo lectura de fuentes.
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';

String _read(String p) => File(p).readAsStringSync().replaceAll('\r\n', '\n');

void main() {
  test('paquete gatomix y ningun import package:difogo', () {
    expect(
      RegExp(r'^name: gatomix$', multiLine: true).hasMatch(_read('pubspec.yaml')),
      isTrue,
    );
    final List<String> left = <String>[];
    for (final String d in <String>['lib', 'test', 'tool', 'integration_test']) {
      final Directory dir = Directory(d);
      if (!dir.existsSync()) continue;
      for (final FileSystemEntity f in dir.listSync(recursive: true)) {
        if (f is File && f.path.endsWith('.dart')) {
          if (f.readAsStringSync().contains('package:' 'difogo/')) {
            left.add(f.path);
          }
        }
      }
    }
    expect(left, isEmpty);
  });

  test('exe de Windows gatomix.exe en CMake, runner, CI e instaladores', () {
    final String cm = _read('windows/CMakeLists.txt');
    expect(cm.contains('set(BINARY_NAME "gatomix")'), isTrue);
    expect(cm.contains('project(gatomix LANGUAGES CXX)'), isTrue);
    final String rc = _read('windows/runner/Runner.rc');
    expect(rc.contains('"OriginalFilename", "gatomix.exe"'), isTrue);
    // Carpeta de soporte (%APPDATA%\<CompanyName>\<ProductName>) igual.
    expect(rc.contains('VALUE "ProductName", "GatoMix"'), isTrue);
    expect(rc.contains('VALUE "CompanyName", "com.example"'), isTrue);
    expect(
      _read('windows/runner/main.cpp').contains('window.Create(L"GatoMix"'),
      isTrue,
    );
    final String yml = _read('.github/workflows/release.yml');
    expect(yml.contains(r'Release\gatomix.exe'), isTrue);
    expect(yml.contains('difogo.exe'), isFalse);
    expect(_read('build_installer.iss').contains('"gatomix.exe"'), isTrue);
    expect(_read('install_mac.sh').contains('GatoNegro5/DiFogo'), isFalse);
  });

  test('instalador: mismo AppId, borra difogo.exe y no toca los datos', () {
    final String iss = _read('windows_setup.iss');
    expect(RegExp(r'^AppId=GatoMix$', multiLine: true).hasMatch(iss), isTrue);
    expect(iss.contains('UsePreviousAppDir=yes'), isTrue);
    expect(iss.contains(r'Filename: "{app}\gatomix.exe"'), isTrue);
    expect(iss.contains(r'Filename: "{app}\difogo.exe"'), isFalse);
    final int del = iss.indexOf('[InstallDelete]');
    final int icons = iss.indexOf('[Icons]');
    expect(
      iss.substring(del, icons).contains(r'Name: "{app}\difogo.exe"'),
      isTrue,
    );
    expect(iss.contains('[UninstallDelete]'), isTrue);
    // Nunca borra datos del usuario.
    for (final String bad in <String>[
      '{localappdata}\\GatoMix',
      'folder_cache',
      '{userappdata}',
    ]) {
      expect(iss.contains("Name: \"$bad"), isFalse, reason: bad);
    }
  });

  test('prohibidos intactos: bundle id, applicationId, TV, crate, FFI', () {
    expect(
      _read('ios/Runner.xcodeproj/project.pbxproj').contains(
        'PRODUCT_BUNDLE_IDENTIFIER = com.gatonegro5.gatomix',
      ),
      isTrue,
    );
    final String gr = _read('android/app/build.gradle.kts');
    expect(gr.contains('namespace = "com.gatonegro5.gatomix"'), isTrue);
    expect(gr.contains('applicationId = "com.gatonegro5.gatomix"'), isTrue);
    expect(_read('.github/workflows/release.yml').contains('gatomix-tv.apk'),
        isTrue);
    expect(
      _read('rust/Cargo.toml').contains('name = "rust_lib_gatomix_player"'),
      isTrue,
    );
    // Los bindings generados no importan el paquete por nombre.
    final String frb = _read('lib/src/rust/frb_generated.dart');
    expect(frb.contains('package:gatomix/'), isFalse);
    expect(frb.contains('package:' 'difogo/'), isFalse);
  });
}
