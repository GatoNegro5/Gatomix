import '../explorer_io.dart';
import '../storage_permissions.dart';

/// Explorador de iPhone: `dart:io` sobre Documentos/Music de la app
/// (Archivos > En mi iPhone > GatoMix). Distingue mayusculas, igual que el
/// selector de antes del paso 3. La pantalla de arranque pide almacenamiento.
class ExplorerIos extends IoExplorer {
  const ExplorerIos(super.paths) : super(foldsCase: false);

  @override
  bool get checksAccessAtBoot => true;

  @override
  Future<void> requestAccessAtBoot(StoragePermissions permissions) =>
      permissions.requestStorage();
}
