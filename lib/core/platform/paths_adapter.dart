/// DIF-48 paso 2: rutas de musica por plataforma (una sola raiz Music).
///
/// Cada plataforma tiene su implementacion en `core/platform/<p>/paths_<p>.dart`.
/// Arreglar la ruta de Android no abre el archivo de Windows.
/// Pendiente (pedido aparte): `livedj_provider._musicBase` y
/// `automix_workspace` (Mix con Letra) siguen con su copia por el veto.
abstract class PathsAdapter {
  const PathsAdapter();

  /// Carpeta Music del sistema, sin respaldo: null si no se puede saber
  /// (iOS, o sin USERPROFILE/HOME). La usan el blindaje de la biblioteca
  /// (`library_guard`) y DESCUBRE (`brand_paths`).
  String? systemMusicRoot();

  /// Raiz de musica de la app (selector, estaciones, sesiones). Nunca null:
  /// usa los respaldos de siempre (`C:\Music`, `/`; en iOS Documentos/Music).
  String musicRoot();

  /// `Musica/Descargas`, carpeta propia de la app fuera del blindaje
  /// (respaldo de guardado de la Radio).
  String musicDownloadsRoot();
}
