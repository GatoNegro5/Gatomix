// Paso 2 (DIF-48): con el registro forzado a Windows, cada sitio da la misma
// ruta que antes del cambio (valores copiados del codigo previo, 67a7aab).
import 'package:flutter_test/flutter_test.dart';
import 'package:gatomix/core/platform/platform_registry.dart';

import '../paths_sites.dart';

void main() {
  test(r'Windows con USERPROFILE: %USERPROFILE%\Music', () {
    expect(
      musicPathsFor(TargetOs.windows, <String, String>{
        'USERPROFILE': r'C:\Users\ASUS',
        'HOME': r'C:\Users\otro',
      }),
      <String, Object?>{
        'gatomixMusicRoot': r'C:\Users\ASUS\Music',
        'libraryRoots': <String>[r'C:\Users\ASUS\Music'],
        'descubreMusicRoot': r'C:\Users\ASUS\Music',
        'radioFallbackRoot': r'C:\Users\ASUS\Music\Descargas',
        'adapter.systemMusicRoot': r'C:\Users\ASUS\Music',
        'adapter.musicRoot': r'C:\Users\ASUS\Music',
        'adapter.musicDownloadsRoot': r'C:\Users\ASUS\Music\Descargas',
      },
    );
  });

  test(r'Windows sin USERPROFILE: respaldos de hoy (C:\Music, sin raiz protegida)', () {
    expect(
      musicPathsFor(TargetOs.windows, <String, String>{'HOME': r'C:\x'}),
      <String, Object?>{
        'gatomixMusicRoot': r'C:\Music',
        'libraryRoots': <String>[],
        'descubreMusicRoot': null,
        'radioFallbackRoot': r'C:\Music\Descargas',
        'adapter.systemMusicRoot': null,
        'adapter.musicRoot': r'C:\Music',
        'adapter.musicDownloadsRoot': r'C:\Music\Descargas',
      },
    );
  });
}
