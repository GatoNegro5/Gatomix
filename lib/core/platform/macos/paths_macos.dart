import 'dart:io' show Directory;

import '../paths_adapter.dart';

/// Rutas de musica en macOS (y Linux u otro escritorio POSIX, misma regla):
/// `~/Music`.
class PathsMacos extends PathsAdapter {
  const PathsMacos(this._env);

  final Map<String, String> _env;

  String? get _home => _env['HOME'];

  @override
  String? systemMusicRoot() {
    final String? home = _home;
    return home == null ? null : '$home/Music';
  }

  @override
  String musicRoot() => systemMusicRoot() ?? '/';

  @override
  String musicDownloadsRoot() =>
      '${_home ?? Directory.systemTemp.path}/Music/Descargas';
}
