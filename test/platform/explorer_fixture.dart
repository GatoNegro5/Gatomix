// Paso 3 (DIF-48): carpeta sintetica y lectura del Explorador por los
// mismos puntos de entrada que usan las pantallas (funciones musicPicker* de
// music_picker_screen.dart), con la plataforma forzada. Solo lee disco en
// %TEMP%; no abre la app ni pide permisos reales.
import 'dart:io';

import 'package:gatomix/core/platform/platform_registry.dart'
    hide MusicPickerDeepScan, MusicPickerListing;
import 'package:gatomix/ui/mobile/music_picker_screen.dart';

final String sep = Platform.pathSeparator;

/// Arbol sintetico: mayusculas mezcladas, ocultas, `$RECYCLE`, Karaoke `_K`,
/// extensiones no admitidas, portada `.JPG` y `.LRC` en mayusculas.
Directory buildExplorerFixture() {
  final Directory root = Directory.systemTemp.createTempSync('gmx_explorer_');
  void f(String rel) =>
      File('${root.path}$sep${rel.replaceAll('/', sep)}')
        ..createSync(recursive: true);
  for (final String rel in <String>[
    'Song.mp3',
    'Song.JPG',
    'song2.M4A',
    'song2.lrc',
    'c.wav',
    'c.LRC',
    'd.webm',
    'e.flac',
    'f.ogg',
    'notes.txt',
    'Karaoke_K.mp3',
    'B Folder/x.mp3',
    'B Folder/Sub/y.mp3',
    'a folder/z.MP3',
    '.hidden/h.mp3',
    r'$RECYCLE/r.mp3',
  ]) {
    f(rel);
  }
  return root;
}

String at(Directory root, String rel) =>
    '${root.path}$sep${rel.replaceAll('/', sep)}';

/// Lo que hoy ve el Explorador en [root] con la plataforma [os] forzada.
Future<Map<String, Object?>> explorerSnapshot(TargetOs os, Directory root) async {
  PlatformRegistry.debugForce(os);
  try {
    String rel(String p) =>
        p.substring(root.path.length + 1).replaceAll(sep, '/');
    Map<String, Object?> listing(MusicPickerListing l) => <String, Object?>{
      'readable': l.readable,
      'folders': l.folders.map(rel).toList(),
      'songs': l.songs.map(rel).toList(),
      'covers': <String, String?>{
        for (final MapEntry<String, String?> e in l.covers.entries)
          rel(e.key): e.value == null ? null : rel(e.value!),
      },
      'lrc': (l.lrc.map(rel).toList()..sort()),
    };
    Map<String, Object?> deep(MusicPickerDeepScan d) => <String, Object?>{
      'all': d.all.map(rel).toList(),
      'byFolder': <String, List<String>>{
        for (final MapEntry<String, List<String>> e in d.byFolder.entries)
          rel(e.key): e.value.map(rel).toList(),
      },
      'covers': <String, String?>{
        for (final MapEntry<String, String?> e in d.covers.entries)
          rel(e.key): e.value == null ? null : rel(e.value!),
      },
      'lrc': (d.lrc.map(rel).toList()..sort()),
    };
    return <String, Object?>{
      'readFolder': listing(musicPickerReadFolder(root.path)),
      'readFolderAsync': listing(await musicPickerReadFolderAsync(root.path)),
      'deepScan': deep(musicPickerDeepScan(root.path)),
      'deepScanAsync': deep(await musicPickerDeepScanAsync(root.path)),
      'songsUnder':
          musicPickerSongsUnder(root).map((File x) => rel(x.path)).toList(),
      'songsUnderAsync': (await musicPickerSongsUnderAsync(
        root.path,
      )).map((File x) => rel(x.path)).toList(),
      'showsFile': <String, bool>{
        for (final String n in <String>[
          'a.mp3', 'a.MP3', 'a.m4a', 'a.wav', 'a.webm', 'a.flac', 'a.ogg',
          'a.txt', 'a_K.mp3', 'a_k.m4a',
        ])
          n: musicPickerShowsFile(n),
      },
      'hasLrc': <String, bool>{
        'song2.M4A': musicPickerHasLrc(at(root, 'song2.M4A')),
        'Song.mp3': musicPickerHasLrc(at(root, 'Song.mp3')),
      },
    };
  } finally {
    PlatformRegistry.debugReset();
  }
}

/// Resultado esperado (el de hoy). [fold]: portada y `.lrc` sin distinguir
/// mayusculas (Windows y macOS); Android, iOS y Linux distinguen.
Map<String, Object?> expectedSnapshot({required bool fold}) {
  final Map<String, String?> rootCovers = <String, String?>{
    'c.wav': null,
    'd.webm': null,
    'Song.mp3': fold ? 'Song.JPG' : null,
    'song2.M4A': null,
  };
  final List<String> rootLrc = <String>[if (fold) 'c.wav', 'song2.M4A'];
  final Map<String, Object?> listing = <String, Object?>{
    'readable': true,
    'folders': <String>['a folder', 'B Folder'],
    'songs': <String>['c.wav', 'd.webm', 'Song.mp3', 'song2.M4A'],
    'covers': rootCovers,
    'lrc': rootLrc,
  };
  final List<String> all = <String>[
    'a folder/z.MP3',
    'B Folder/Sub/y.mp3',
    'B Folder/x.mp3',
    'c.wav',
    'd.webm',
    'Song.mp3',
    'song2.M4A',
  ];
  final Map<String, Object?> deep = <String, Object?>{
    'all': all,
    'byFolder': <String, List<String>>{
      'a folder': <String>['a folder/z.MP3'],
      'B Folder': <String>['B Folder/Sub/y.mp3', 'B Folder/x.mp3'],
    },
    'covers': <String, String?>{
      ...rootCovers,
      'a folder/z.MP3': null,
      'B Folder/x.mp3': null,
      'B Folder/Sub/y.mp3': null,
    },
    'lrc': rootLrc,
  };
  return <String, Object?>{
    'readFolder': listing,
    'readFolderAsync': listing,
    'deepScan': deep,
    'deepScanAsync': deep,
    'songsUnder': all,
    'songsUnderAsync': all,
    'showsFile': <String, bool>{
      'a.mp3': true, 'a.MP3': true, 'a.m4a': true, 'a.wav': true,
      'a.webm': true, 'a.flac': false, 'a.ogg': false, 'a.txt': false,
      'a_K.mp3': false, 'a_k.m4a': false,
    },
    'hasLrc': <String, bool>{'song2.M4A': true, 'Song.mp3': false},
  };
}

/// Permisos falsos: anota cada consulta y pedido, en orden.
class FakeStoragePermissions extends StoragePermissions {
  FakeStoragePermissions({
    this.manageDenied = true,
    this.manageGranted = false,
    this.storageDenied = true,
  });

  final bool manageDenied;
  final bool manageGranted;
  final bool storageDenied;
  final List<String> calls = <String>[];

  @override
  Future<bool> manageIsDenied() async {
    calls.add('manage.isDenied');
    return manageDenied;
  }

  @override
  Future<bool> manageIsGranted() async {
    calls.add('manage.status.isGranted');
    return manageGranted;
  }

  @override
  Future<void> requestManage() async => calls.add('manage.request');

  @override
  Future<bool> storageIsDenied() async {
    calls.add('storage.isDenied');
    return storageDenied;
  }

  @override
  Future<void> requestStorage() async => calls.add('storage.request');
}

/// Pedidos (antes de runApp y en la pantalla de arranque) con [os] forzado.
Future<Map<String, Object?>> permissionCalls(
  TargetOs os,
  FakeStoragePermissions Function() make,
) async {
  final FakeStoragePermissions early = make();
  final FakeStoragePermissions boot = make();
  PlatformRegistry.debugForce(os);
  try {
    final ExplorerAdapter e = PlatformRegistry.explorer;
    await e.requestAccessEarly(early);
    if (e.checksAccessAtBoot) await e.requestAccessAtBoot(boot);
    return <String, Object?>{
      'checksAccessAtBoot': e.checksAccessAtBoot,
      'early': early.calls,
      'boot': boot.calls,
    };
  } finally {
    PlatformRegistry.debugReset();
  }
}

/// Raiz del arbol con [os] y [env] forzados.
String treeRoot(TargetOs os, Map<String, String> env) {
  PlatformRegistry.debugForce(os, environment: env);
  try {
    return PlatformRegistry.explorer.rootPath();
  } finally {
    PlatformRegistry.debugReset();
  }
}
