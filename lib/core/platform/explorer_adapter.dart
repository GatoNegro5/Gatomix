import 'dart:io';

import 'storage_permissions.dart';

/// DIF-48 paso 3: Explorador de carpetas y canciones (ARQUITECTURA.md §4 y
/// §6.2). Interfaz comun; cada plataforma tiene su `explorer_<p>.dart` en
/// `core/platform/<p>/`. Arreglar el Explorador de Android no abre el de
/// Windows.
///
/// El listado en disco es el de siempre (`dart:io`, igual en las 4
/// plataformas, en `explorer_io.dart`). Lo que cambia por plataforma: raiz,
/// si portada y `.lrc` se buscan sin distinguir mayusculas, y que permisos
/// se piden al arrancar.
abstract class ExplorerAdapter {
  const ExplorerAdapter();

  /// Raiz del arbol de carpetas (panel de escritorio).
  String rootPath();

  /// Cierto si portada y `.lrc` se buscan sin distinguir mayusculas
  /// (hoy Windows y macOS).
  bool get foldsCase;

  /// Cierto si la pantalla de arranque verifica permisos (hoy Android, iOS y
  /// macOS; muestra "Verificando llaves de I/O nativo...").
  bool get checksAccessAtBoot;

  /// Pedido de permisos antes de `runApp` (hoy solo Android).
  Future<void> requestAccessEarly(StoragePermissions permissions);

  /// Pedido de permisos de la pantalla de arranque.
  Future<void> requestAccessAtBoot(StoragePermissions permissions);

  /// Selector de carpeta del sistema; null si se cancela.
  Future<String?> pickFolder();

  /// Canciones bajo [dir] (recursivo, 8 niveles), orden sin mayusculas.
  List<File> songsUnder(Directory dir, {int depth = 0});

  /// [songsUnder] fuera del hilo de UI.
  Future<List<File>> songsUnderAsync(String dirPath);

  /// Subcarpetas, canciones directas, portadas y `.lrc` de [dirPath].
  MusicPickerListing readFolder(String dirPath);

  /// [readFolder] fuera del hilo de UI.
  Future<MusicPickerListing> readFolderAsync(String dirPath);

  /// Canciones recursivas de [dirPath] y de cada subcarpeta.
  MusicPickerDeepScan deepScan(String dirPath);

  /// [deepScan] fuera del hilo de UI.
  Future<MusicPickerDeepScan> deepScanAsync(String dirPath);

  /// Portada junto a [audio] (`.jpg`, `.jpeg`, `.png`, `.webp`).
  File? coverOf(File audio);

  /// Cierto si existe el `.lrc` junto a [path].
  bool hasLrc(String path);
}

/// 3.1.24: carpeta leida fuera del hilo de UI (subcarpetas, canciones
/// directas, portada y .lrc de cada cancion).
class MusicPickerListing {
  final bool readable;
  final List<String> folders;
  final List<String> songs;
  final Map<String, String?> covers;
  final Set<String> lrc;

  const MusicPickerListing({
    required this.readable,
    required this.folders,
    required this.songs,
    required this.covers,
    required this.lrc,
  });
}

/// 3.1.24: canciones recursivas de una carpeta y de cada subcarpeta.
class MusicPickerDeepScan {
  final List<String> all;
  final Map<String, List<String>> byFolder;
  final Map<String, String?> covers;
  final Set<String> lrc;

  const MusicPickerDeepScan({
    required this.all,
    required this.byFolder,
    required this.covers,
    required this.lrc,
  });
}
