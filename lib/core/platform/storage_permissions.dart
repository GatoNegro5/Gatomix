import 'package:permission_handler/permission_handler.dart';

/// DIF-48 paso 3: pedidos de permiso de almacenamiento del Explorador.
///
/// Envuelve `permission_handler` para que los adaptadores de plataforma pidan
/// lo mismo que pedia `main.dart` y las pruebas puedan registrar el orden de
/// los pedidos con un falso (sin plugin ni telefono).
abstract class StoragePermissions {
  const StoragePermissions();

  /// `Permission.manageExternalStorage.isDenied`.
  Future<bool> manageIsDenied();

  /// `(await Permission.manageExternalStorage.status).isGranted`.
  Future<bool> manageIsGranted();

  /// `Permission.manageExternalStorage.request()`.
  Future<void> requestManage();

  /// `Permission.storage.isDenied`.
  Future<bool> storageIsDenied();

  /// `Permission.storage.request()`.
  Future<void> requestStorage();
}

/// Implementacion real sobre `permission_handler` (la de la app).
class HandlerStoragePermissions extends StoragePermissions {
  const HandlerStoragePermissions();

  @override
  Future<bool> manageIsDenied() => Permission.manageExternalStorage.isDenied;

  @override
  Future<bool> manageIsGranted() async =>
      (await Permission.manageExternalStorage.status).isGranted;

  @override
  Future<void> requestManage() async {
    await Permission.manageExternalStorage.request();
  }

  @override
  Future<bool> storageIsDenied() => Permission.storage.isDenied;

  @override
  Future<void> requestStorage() async {
    await Permission.storage.request();
  }
}
