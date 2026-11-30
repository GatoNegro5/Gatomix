import '../explorer_io.dart';
import '../storage_permissions.dart';

/// Explorador de macOS: `dart:io` sobre `~/Music`, selector de carpeta de
/// `file_selector`. Portada y `.lrc` sin distinguir mayusculas. La pantalla
/// de arranque pide almacenamiento, igual que antes del paso 3.
class ExplorerMacos extends IoExplorer {
  const ExplorerMacos(super.paths) : super(foldsCase: true);

  @override
  bool get checksAccessAtBoot => true;

  @override
  Future<void> requestAccessAtBoot(StoragePermissions permissions) =>
      permissions.requestStorage();
}
