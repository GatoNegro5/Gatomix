import 'dart:io';
import 'dart:isolate';

import 'package:file_selector/file_selector.dart' show getDirectoryPath;

import '../audio_path.dart' show isKaraokeAudioPath;
import 'explorer_adapter.dart';
import 'paths_adapter.dart';
import 'storage_permissions.dart';

/// DIF-48 paso 3: Explorador sobre `dart:io`, el mismo codigo que tenia
/// `ui/mobile/music_picker_screen.dart` (movido tal cual). Las plataformas lo
/// extienden y solo cambian raiz, mayusculas y permisos. Linux y otros
/// escritorios usan esta clase directa (sin permisos, distingue mayusculas).
class IoExplorer extends ExplorerAdapter {
  const IoExplorer(this.paths, {this.foldsCase = false, this.fixedRoot});

  /// Rutas de la plataforma (raiz Music unica, paso 2).
  final PathsAdapter paths;

  @override
  final bool foldsCase;

  /// Raiz fija del arbol (plataformas sin regla propia: `/`).
  final String? fixedRoot;

  @override
  String rootPath() => fixedRoot ?? paths.musicRoot();

  @override
  bool get checksAccessAtBoot => false;

  @override
  Future<void> requestAccessEarly(StoragePermissions permissions) async {}

  @override
  Future<void> requestAccessAtBoot(StoragePermissions permissions) async {}

  @override
  Future<String?> pickFolder() => getDirectoryPath();

  @override
  List<File> songsUnder(Directory dir, {int depth = 0}) =>
      explorerSongsUnder(dir, depth: depth);

  @override
  Future<List<File>> songsUnderAsync(String dirPath) =>
      _songsUnderAsync(dirPath);

  @override
  MusicPickerListing readFolder(String dirPath) =>
      explorerReadFolder(dirPath, foldsCase);

  @override
  Future<MusicPickerListing> readFolderAsync(String dirPath) =>
      _readFolderAsync(dirPath, foldsCase);

  @override
  MusicPickerDeepScan deepScan(String dirPath) =>
      explorerDeepScan(dirPath, foldsCase);

  @override
  Future<MusicPickerDeepScan> deepScanAsync(String dirPath) =>
      _deepScanAsync(dirPath, foldsCase);

  @override
  File? coverOf(File audio) {
    final String stem = audio.path.replaceFirst(RegExp(r'\.[^.]+$'), '');
    for (final String ext in <String>['.jpg', '.jpeg', '.png', '.webp']) {
      final File image = File('$stem$ext');
      if (image.existsSync()) return image;
    }
    return null;
  }

  @override
  bool hasLrc(String path) {
    final String lrc = path.replaceFirst(RegExp(r'\.[^.]+$'), '.lrc');
    return File(lrc).existsSync();
  }
}

// Los Isolate.run van en funciones de nivel superior: el cierre solo lleva
// la ruta y el booleano, nunca el adaptador.
Future<List<File>> _songsUnderAsync(String dirPath) async {
  final List<String> paths = await Isolate.run(
    () => explorerSongsUnder(
      Directory(dirPath),
    ).map((File f) => f.path).toList(),
  );
  return paths.map((String p) => File(p)).toList();
}

Future<MusicPickerListing> _readFolderAsync(String dirPath, bool fold) =>
    Isolate.run(() => explorerReadFolder(dirPath, fold));

Future<MusicPickerDeepScan> _deepScanAsync(String dirPath, bool fold) =>
    Isolate.run(() => explorerDeepScan(dirPath, fold));

/// Extensiones que muestra el Explorador (`.mp3`, `.m4a`, `.wav`, `.webm`),
/// sin pistas `_K` de Karaoke. Igual en las 4 plataformas.
bool explorerShowsFile(String path) {
  final String lower = path.toLowerCase();
  final bool audio =
      lower.endsWith('.mp3') ||
      lower.endsWith('.m4a') ||
      lower.endsWith('.wav') ||
      lower.endsWith('.webm');
  if (!audio) return false;
  return !isKaraokeAudioPath(path);
}

List<File> explorerSongsUnder(Directory dir, {int depth = 0}) {
  if (depth > 8) return <File>[];
  final List<File> out = <File>[];
  List<FileSystemEntity> entities;
  try {
    entities = dir.listSync(followLinks: false);
  } catch (_) {
    return out;
  }
  for (final FileSystemEntity entity in entities) {
    if (entity is Directory) {
      final String name = entity.path.split(Platform.pathSeparator).last;
      if (name.startsWith('.') || name.startsWith(r'$')) continue;
      out.addAll(explorerSongsUnder(entity, depth: depth + 1));
    } else if (entity is File && explorerShowsFile(entity.path)) {
      out.add(entity);
    }
  }
  out.sort(
    (File a, File b) => a.path.toLowerCase().compareTo(b.path.toLowerCase()),
  );
  return out;
}

String _pickerName(String path) => path.split(Platform.pathSeparator).last;

bool _pickerHidden(String path) {
  final String name = _pickerName(path);
  return name.startsWith('.') || name.startsWith(r'$');
}

int _pickerCompare(String a, String b) =>
    a.toLowerCase().compareTo(b.toLowerCase());

/// Portada y .lrc a partir del listado ya leido: 0 llamadas extra a disco.
/// Con [fold] (Windows y macOS) no distingue mayusculas, igual que el
/// `existsSync` de antes.
void _pickerSidecars(
  List<FileSystemEntity> entities,
  Map<String, String?> covers,
  Set<String> lrc,
  bool fold,
) {
  final Map<String, String> files = <String, String>{};
  for (final FileSystemEntity entity in entities) {
    if (entity is File) {
      files[fold ? entity.path.toLowerCase() : entity.path] = entity.path;
    }
  }
  String? find(String path) => files[fold ? path.toLowerCase() : path];
  for (final FileSystemEntity entity in entities) {
    if (entity is! File || !explorerShowsFile(entity.path)) continue;
    final String stem = entity.path.replaceFirst(RegExp(r'\.[^.]+$'), '');
    String? cover;
    for (final String ext in <String>['.jpg', '.jpeg', '.png', '.webp']) {
      cover = find('$stem$ext');
      if (cover != null) break;
    }
    covers[entity.path] = cover;
    if (find('$stem.lrc') != null) lrc.add(entity.path);
  }
}

MusicPickerListing explorerReadFolder(String dirPath, bool fold) {
  final Directory dir = Directory(dirPath);
  if (!dir.existsSync()) {
    return const MusicPickerListing(
      readable: false,
      folders: <String>[],
      songs: <String>[],
      covers: <String, String?>{},
      lrc: <String>{},
    );
  }
  List<FileSystemEntity> entities;
  try {
    entities = dir.listSync(followLinks: false);
  } catch (_) {
    entities = <FileSystemEntity>[];
  }
  entities.sort(
    (FileSystemEntity a, FileSystemEntity b) => _pickerCompare(a.path, b.path),
  );
  final List<String> folders = <String>[];
  final List<String> songs = <String>[];
  for (final FileSystemEntity entity in entities) {
    if (_pickerHidden(entity.path)) continue;
    if (entity is Directory) {
      folders.add(entity.path);
    } else if (entity is File && explorerShowsFile(entity.path)) {
      songs.add(entity.path);
    }
  }
  final Map<String, String?> covers = <String, String?>{};
  final Set<String> lrc = <String>{};
  _pickerSidecars(entities, covers, lrc, fold);
  return MusicPickerListing(
    readable: true,
    folders: folders,
    songs: songs,
    covers: covers,
    lrc: lrc,
  );
}

void _pickerWalk(
  Directory dir,
  int depth,
  List<String> out,
  Map<String, String?> covers,
  Set<String> lrc,
  bool fold,
) {
  if (depth > 8) return;
  List<FileSystemEntity> entities;
  try {
    entities = dir.listSync(followLinks: false);
  } catch (_) {
    return;
  }
  _pickerSidecars(entities, covers, lrc, fold);
  for (final FileSystemEntity entity in entities) {
    if (entity is Directory) {
      if (_pickerHidden(entity.path)) continue;
      _pickerWalk(entity, depth + 1, out, covers, lrc, fold);
    } else if (entity is File && explorerShowsFile(entity.path)) {
      out.add(entity.path);
    }
  }
}

/// Mismo recorrido que [explorerSongsUnder] (8 niveles por subcarpeta).
MusicPickerDeepScan explorerDeepScan(String dirPath, bool fold) {
  final Map<String, String?> covers = <String, String?>{};
  final Set<String> lrc = <String>{};
  final Map<String, List<String>> byFolder = <String, List<String>>{};
  final List<String> all = <String>[];
  List<FileSystemEntity> entities;
  try {
    entities = Directory(dirPath).listSync(followLinks: false);
  } catch (_) {
    entities = <FileSystemEntity>[];
  }
  _pickerSidecars(entities, covers, lrc, fold);
  for (final FileSystemEntity entity in entities) {
    if (entity is Directory) {
      if (_pickerHidden(entity.path)) continue;
      final List<String> songs = <String>[];
      _pickerWalk(entity, 0, songs, covers, lrc, fold);
      songs.sort(_pickerCompare);
      byFolder[entity.path] = songs;
      all.addAll(songs);
    } else if (entity is File && explorerShowsFile(entity.path)) {
      all.add(entity.path);
    }
  }
  all.sort(_pickerCompare);
  return MusicPickerDeepScan(
    all: all,
    byFolder: byFolder,
    covers: covers,
    lrc: lrc,
  );
}
