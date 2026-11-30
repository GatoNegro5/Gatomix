import 'dart:io' show Directory;

import '../../../djiphone/iphone_library.dart';
import '../paths_adapter.dart';

/// Rutas de musica en iPhone: Documentos/Music de la app
/// ([IphoneLibrary.musicRoot], vacia hasta `IphoneLibrary.ensure()`).
/// No hay biblioteca protegida ni DESCUBRE en iOS.
class PathsIos extends PathsAdapter {
  const PathsIos(this._env);

  final Map<String, String> _env;

  @override
  String? systemMusicRoot() => null;

  @override
  String musicRoot() => IphoneLibrary.musicRoot;

  @override
  String musicDownloadsRoot() =>
      '${_env['HOME'] ?? Directory.systemTemp.path}/Music/Descargas';
}
