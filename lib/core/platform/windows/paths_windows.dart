import '../paths_adapter.dart';

/// Rutas de musica en Windows: `%USERPROFILE%\Music`.
class PathsWindows extends PathsAdapter {
  const PathsWindows(this._env);

  final Map<String, String> _env;

  String? get _userProfile => _env['USERPROFILE'];

  @override
  String? systemMusicRoot() {
    final String? up = _userProfile;
    return up == null ? null : '$up\\Music';
  }

  @override
  String musicRoot() => systemMusicRoot() ?? 'C:\\Music';

  @override
  String musicDownloadsRoot() => '${_userProfile ?? 'C:'}\\Music\\Descargas';
}
