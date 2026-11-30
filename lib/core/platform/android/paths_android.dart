import '../paths_adapter.dart';

/// Raiz Music de Android (almacenamiento compartido).
const String kAndroidMusicRoot = '/storage/emulated/0/Music';

/// Rutas de musica en Android: siempre `/storage/emulated/0/Music`.
class PathsAndroid extends PathsAdapter {
  const PathsAndroid();

  @override
  String? systemMusicRoot() => kAndroidMusicRoot;

  @override
  String musicRoot() => kAndroidMusicRoot;

  @override
  String musicDownloadsRoot() => '$kAndroidMusicRoot/Descargas';
}
