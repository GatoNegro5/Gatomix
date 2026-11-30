// Paso 2 (DIF-48): con el registro forzado a Android, cada sitio da la misma
// ruta que antes del cambio (valores copiados del codigo previo, 67a7aab).
import 'package:flutter_test/flutter_test.dart';
import 'package:gatomix/core/platform/platform_registry.dart';

import '../paths_sites.dart';

void main() {
  test('Android: raiz Music unica = /storage/emulated/0/Music (con o sin HOME)', () {
    for (final Map<String, String> env in <Map<String, String>>[
      <String, String>{},
      <String, String>{'HOME': '/data/user/0/com.gatonegro5.gatomix'},
    ]) {
      expect(musicPathsFor(TargetOs.android, env), <String, Object?>{
        'gatomixMusicRoot': '/storage/emulated/0/Music',
        'libraryRoots': <String>['/storage/emulated/0/Music'],
        'descubreMusicRoot': '/storage/emulated/0/Music',
        'radioFallbackRoot': '/storage/emulated/0/Music/Descargas',
        'adapter.systemMusicRoot': '/storage/emulated/0/Music',
        'adapter.musicRoot': '/storage/emulated/0/Music',
        'adapter.musicDownloadsRoot': '/storage/emulated/0/Music/Descargas',
      });
    }
  });

  test('Android: debugForce se limpia (vuelve a la plataforma real)', () {
    PlatformRegistry.debugForce(TargetOs.android);
    expect(PlatformRegistry.os, TargetOs.android);
    PlatformRegistry.debugReset();
    expect(PlatformRegistry.isForced, isFalse);
  });
}
