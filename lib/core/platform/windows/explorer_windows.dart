import '../explorer_io.dart';

/// Explorador de Windows: `dart:io` sobre `%USERPROFILE%\Music`, selector
/// de carpeta de `file_selector`. Portada y `.lrc` sin distinguir
/// mayusculas. No pide permisos.
class ExplorerWindows extends IoExplorer {
  const ExplorerWindows(super.paths) : super(foldsCase: true);
}
