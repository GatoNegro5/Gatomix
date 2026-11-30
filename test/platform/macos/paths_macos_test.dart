// Paso 2 (DIF-48): con el registro forzado a macOS (y Linux, misma regla
// HOME), cada sitio da la misma ruta que antes del cambio (codigo previo,
// 67a7aab).
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:gatomix/core/platform/platform_registry.dart';

import '../paths_sites.dart';

void main() {
  for (final TargetOs os in <TargetOs>[TargetOs.macos, TargetOs.linux]) {
    test('$os con HOME: ~/Music', () {
      expect(
        musicPathsFor(os, <String, String>{
          'HOME': '/Users/gabriel',
          'USERPROFILE': r'C:\Users\ASUS',
        }),
        <String, Object?>{
          'gatomixMusicRoot': '/Users/gabriel/Music',
          'libraryRoots': <String>['/Users/gabriel/Music'],
          'descubreMusicRoot': '/Users/gabriel/Music',
          'radioFallbackRoot': '/Users/gabriel/Music/Descargas',
          'adapter.systemMusicRoot': '/Users/gabriel/Music',
          'adapter.musicRoot': '/Users/gabriel/Music',
          'adapter.musicDownloadsRoot': '/Users/gabriel/Music/Descargas',
        },
      );
    });

    test('$os sin HOME: respaldos de hoy (/ y temp/Music/Descargas)', () {
      final String temp = Directory.systemTemp.path;
      expect(musicPathsFor(os, <String, String>{}), <String, Object?>{
        'gatomixMusicRoot': '/',
        'libraryRoots': <String>[],
        'descubreMusicRoot': null,
        'radioFallbackRoot': '$temp/Music/Descargas',
        'adapter.systemMusicRoot': null,
        'adapter.musicRoot': '/',
        'adapter.musicDownloadsRoot': '$temp/Music/Descargas',
      });
    });
  }
}
