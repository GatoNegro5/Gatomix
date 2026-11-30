import '../explorer_io.dart';
import '../storage_permissions.dart';

/// Explorador de Android: `dart:io` sobre `/storage/emulated/0/Music` con
/// `MANAGE_EXTERNAL_STORAGE` (sin SAF ni MediaStore). Distingue mayusculas.
/// Los pedidos son los que hacia `main.dart` (lineas 98-106 y 318-330 antes
/// del paso 3), en el mismo orden.
class ExplorerAndroid extends IoExplorer {
  const ExplorerAndroid(super.paths) : super(foldsCase: false);

  @override
  bool get checksAccessAtBoot => true;

  /// Antes de `runApp`: "acceso a todos los archivos" y almacenamiento, cada
  /// uno solo si esta denegado.
  @override
  Future<void> requestAccessEarly(StoragePermissions permissions) async {
    if (await permissions.manageIsDenied()) {
      await permissions.requestManage();
    }
    if (await permissions.storageIsDenied()) {
      await permissions.requestStorage();
    }
  }

  /// Pantalla de arranque: "acceso a todos los archivos" si no esta
  /// concedido y despues almacenamiento siempre.
  @override
  Future<void> requestAccessAtBoot(StoragePermissions permissions) async {
    if (!await permissions.manageIsGranted()) {
      await permissions.requestManage();
    }
    await permissions.requestStorage();
  }
}
