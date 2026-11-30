// Paso 2 (DIF-48): lectura de las rutas de musica que hoy calcula cada sitio
// fuera del veto, para compararlas con el registro de plataforma forzado.
// Solo calcula rutas: no crea carpetas ni abre la app.
import 'package:gatomix/core/brand_paths.dart' show descubreMusicRoot;
import 'package:gatomix/core/library_guard.dart' show libraryRoots;
import 'package:gatomix/core/platform/platform_registry.dart';
import 'package:gatomix/core/radio_one_click.dart' show radioFallbackRoot;
import 'package:gatomix/ui/mobile/music_picker_screen.dart'
    show gatomixMusicRoot;

/// Rutas de cada sitio con [os] y [env] forzados.
Map<String, Object?> musicPathsFor(TargetOs os, Map<String, String> env) {
  PlatformRegistry.debugForce(os, environment: env);
  try {
    return <String, Object?>{
      'gatomixMusicRoot': gatomixMusicRoot(),
      'libraryRoots': libraryRoots(),
      'descubreMusicRoot': descubreMusicRoot(),
      'radioFallbackRoot': radioFallbackRoot(),
      'adapter.systemMusicRoot': PlatformRegistry.paths.systemMusicRoot(),
      'adapter.musicRoot': PlatformRegistry.paths.musicRoot(),
      'adapter.musicDownloadsRoot': PlatformRegistry.paths.musicDownloadsRoot(),
    };
  } finally {
    PlatformRegistry.debugReset();
  }
}
