// Paso 2 (DIF-48): con el registro forzado a iOS, cada sitio da la misma
// ruta que antes del cambio (codigo previo, 67a7aab): la raiz es
// Documentos/Music de la app y no hay raiz protegida ni DESCUBRE.
import 'package:flutter_test/flutter_test.dart';
import 'package:gatomix/core/platform/platform_registry.dart';
import 'package:gatomix/djiphone/iphone_library.dart';

import '../paths_sites.dart';

void main() {
  tearDown(() => IphoneLibrary.musicRoot = '');

  test('iOS: raiz = IphoneLibrary.musicRoot; Descargas bajo HOME', () {
    IphoneLibrary.musicRoot = '/var/mobile/Containers/Data/Application/X/Documents/Music';
    expect(
      musicPathsFor(TargetOs.ios, <String, String>{
        'HOME': '/var/mobile/Containers/Data/Application/X',
      }),
      <String, Object?>{
        'gatomixMusicRoot': '/var/mobile/Containers/Data/Application/X/Documents/Music',
        'libraryRoots': <String>[],
        'descubreMusicRoot': null,
        'radioFallbackRoot': '/var/mobile/Containers/Data/Application/X/Music/Descargas',
        'adapter.systemMusicRoot': null,
        'adapter.musicRoot': '/var/mobile/Containers/Data/Application/X/Documents/Music',
        'adapter.musicDownloadsRoot': '/var/mobile/Containers/Data/Application/X/Music/Descargas',
      },
    );
  });

  test('iOS antes de IphoneLibrary.ensure(): raiz vacia, igual que hoy', () {
    expect(musicPathsFor(TargetOs.ios, <String, String>{'HOME': '/h'})['gatomixMusicRoot'], '');
  });
}
