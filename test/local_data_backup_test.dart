import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:gatomix/core/backup/local_data_backup.dart';

void main() {
  late Directory tmp;
  late Directory source;
  late Directory dest;
  late Directory target;
  final DateTime fixed = DateTime(2026, 12, 28, 17, 45);

  String p(Directory d, String rel) =>
      d.path + Platform.pathSeparator + rel.replaceAll('/', Platform.pathSeparator);

  void writeJson(Directory d, String rel, Object? value) {
    final File f = File(p(d, rel));
    f.parent.createSync(recursive: true);
    f.writeAsStringSync(jsonEncode(value));
  }

  Object? readJson(Directory d, String rel) =>
      jsonDecode(File(p(d, rel)).readAsStringSync());

  setUp(() {
    tmp = Directory.systemTemp.createTempSync('gatomix_local_backup_test_');
    source = Directory(p(tmp, 'origen'))..createSync();
    dest = Directory(p(tmp, 'destino'))..createSync();
    target = Directory(p(tmp, 'receptor'))..createSync();
  });

  tearDown(() {
    if (tmp.existsSync()) tmp.deleteSync(recursive: true);
  });

  void seedSource() {
    writeJson(source, 'voice_settings.json', <String, Object?>{'voz': 'es'});
    writeJson(source, 'persistent_lists.json', <String, Object?>{
      'automix': <String>['a', 'b'],
    });
    writeJson(source, 'listas/favoritos.json', <String>['cumbia 1']);
    writeJson(source, '_ui_route.json', <String, Object?>{'ruta': 'radio'});
  }

  test('(a) nombre con fecha gatomix_backup_YYYY-MM-DD.json y escritura atomica', () {
    seedSource();
    final LocalBackupExportResult r1 = exportLocalBackup(
      sourceDir: source,
      destinationDir: dest,
      appEdition: 'personal',
      now: fixed,
    );
    expect(r1.file.uri.pathSegments.last, 'gatomix_backup_2026-12-28.json');
    final LocalBackupExportResult r2 = exportLocalBackup(
      sourceDir: source,
      destinationDir: dest,
      appEdition: 'store',
      now: fixed,
    );
    expect(r2.file.uri.pathSegments.last, 'gatomix_backup_2026-12-28_2.json');
    final List<String> names = dest
        .listSync()
        .map((FileSystemEntity e) => e.uri.pathSegments.where((String s) => s.isNotEmpty).last)
        .toList()
      ..sort();
    expect(names, <String>[
      'gatomix_backup_2026-12-28.json',
      'gatomix_backup_2026-12-28_2.json',
    ]);
    expect(names.any((String n) => n.endsWith('.tmp')), isFalse);
    final Map<String, dynamic> doc =
        jsonDecode(r1.file.readAsStringSync()) as Map<String, dynamic>;
    expect(doc['schema'], 1);
    expect(doc['appEdition'], 'personal');
    expect(
      doc['exportedAt'],
      matches(RegExp(r'^\d{4}-\d{2}-\d{2}T\d{2}:\d{2}:\d{2}(\.\d+)?[+-]\d{2}:\d{2}$')),
    );
  });

  test('(a2) solo .json de estado: excluye .bak, _K, audio, .lrc y respaldos previos', () {
    seedSource();
    File(p(source, 'persistent_lists.json.bak')).writeAsStringSync('{}');
    File(p(source, 'cancion.mp3')).writeAsBytesSync(<int>[1, 2, 3]);
    File(p(source, 'cancion.lrc')).writeAsStringSync('[00:00] x');
    writeJson(source, 'tema_K.json', <String, Object?>{'k': true});
    writeJson(source, 'gatomix_backup_2026-01-01.json', <String, Object?>{'x': 1});
    Directory(p(source, 'ReGenial')).createSync();
    writeJson(source, 'ReGenial/dentro.json', <String, Object?>{'no': true});
    final LocalBackupExportResult r = exportLocalBackup(
      sourceDir: source,
      destinationDir: dest,
      appEdition: 'personal',
      now: fixed,
    );
    expect(r.included, <String>[
      '_ui_route.json',
      'listas/favoritos.json',
      'persistent_lists.json',
      'voice_settings.json',
    ]);
    // .bak no termina en .json: ni se lee ni se incluye.
    expect(r.included, isNot(contains('persistent_lists.json.bak')));
    expect(r.included.any((String n) => n.endsWith('.mp3') || n.endsWith('.lrc')), isFalse);
    expect(r.included.any((String n) => n.startsWith('ReGenial/')), isFalse);
    expect(r.skipped, contains('tema_K.json'));
  });

  test('(b) round-trip export -> import preserva ajustes, listas y favoritos', () {
    seedSource();
    final LocalBackupExportResult r = exportLocalBackup(
      sourceDir: source,
      destinationDir: dest,
      appEdition: 'personal',
      now: fixed,
    );
    final LocalBackupInspection info = inspectLocalBackup(r.file);
    expect(info.schema, 1);
    expect(info.appEdition, 'personal');
    expect(info.files.keys.toList()..sort(), r.included);
    final LocalBackupImportResult imp =
        importLocalBackup(backupFile: r.file, targetDir: target);
    expect(imp.added.length, 4);
    expect(imp.kept, isEmpty);
    for (final String rel in r.included) {
      expect(readJson(target, rel), readJson(source, rel), reason: rel);
    }
  });

  test('(c) overwrite false conserva lo del receptor; overwrite true crea .bak y actualiza', () {
    seedSource();
    final LocalBackupExportResult r = exportLocalBackup(
      sourceDir: source,
      destinationDir: dest,
      appEdition: 'personal',
      now: fixed,
    );
    writeJson(target, 'voice_settings.json', <String, Object?>{'voz': 'receptor'});
    writeJson(target, 'propio.json', <String, Object?>{'mio': true});

    final LocalBackupImportResult soft =
        importLocalBackup(backupFile: r.file, targetDir: target);
    expect(soft.kept, <String>['voice_settings.json']);
    expect(soft.added, <String>[
      '_ui_route.json',
      'listas/favoritos.json',
      'persistent_lists.json',
    ]);
    expect(readJson(target, 'voice_settings.json'), <String, Object?>{'voz': 'receptor'});
    expect(File(p(target, 'voice_settings.json.bak')).existsSync(), isFalse);

    final LocalBackupImportResult hard =
        importLocalBackup(backupFile: r.file, targetDir: target, overwrite: true);
    expect(hard.replaced, contains('voice_settings.json'));
    expect(hard.backups, contains('voice_settings.json.bak'));
    expect(readJson(target, 'voice_settings.json'), <String, Object?>{'voz': 'es'});
    expect(
      readJson(target, 'voice_settings.json.bak'),
      <String, Object?>{'voz': 'receptor'},
    );
    expect(readJson(target, 'propio.json'), <String, Object?>{'mio': true});
  });

  File backupWith(String name, String text) {
    final File f = File(p(tmp, name));
    f.writeAsStringSync(text);
    return f;
  }

  String doc(Object? files, {Object? schema = 1}) => jsonEncode(<String, Object?>{
        'schema': schema,
        'exportedAt': '2026-12-28T17:45:00.000-05:00',
        'appEdition': 'personal',
        'files': files,
      });

  test('(d) rechaza JSON corrupto, version invalida, path traversal y ReGenial', () {
    writeJson(target, 'propio.json', <String, Object?>{'mio': true});
    final List<File> bad = <File>[
      backupWith('corrupto.json', '{no es json'),
      backupWith('version.json', doc(<String, Object?>{'a.json': 1}, schema: 2)),
      backupWith('version_texto.json', doc(<String, Object?>{'a.json': 1}, schema: '1')),
      backupWith('traversal.json', doc(<String, Object?>{'../fuera.json': 1})),
      backupWith('traversal2.json', doc(<String, Object?>{'sub/../../fuera.json': 1})),
      backupWith('absoluta.json', doc(<String, Object?>{'/tmp/fuera.json': 1})),
      backupWith('absoluta_win.json', doc(<String, Object?>{'C:/fuera.json': 1})),
      backupWith('regenial.json', doc(<String, Object?>{'ReGenial/x.json': 1})),
      backupWith('audio.json', doc(<String, Object?>{'cancion.mp3': 1})),
      backupWith('bak.json', doc(<String, Object?>{'a.json.bak': 1})),
    ];
    for (final File f in bad) {
      expect(() => inspectLocalBackup(f), throwsA(isA<LocalBackupException>()),
          reason: f.path);
      expect(
        () => importLocalBackup(backupFile: f, targetDir: target, overwrite: true),
        throwsA(isA<LocalBackupException>()),
        reason: f.path,
      );
    }
    expect(File(p(tmp, 'fuera.json')).existsSync(), isFalse);
    expect(target.listSync().length, 1);
    expect(readJson(target, 'propio.json'), <String, Object?>{'mio': true});

    final Directory rg = Directory(p(tmp, 'ReGenial/DjPlaylists'))
      ..createSync(recursive: true);
    expect(
      () => exportLocalBackup(
        sourceDir: rg,
        destinationDir: dest,
        appEdition: 'personal',
      ),
      throwsA(isA<LocalBackupException>()),
    );
    expect(
      () => importLocalBackup(
        backupFile: backupWith('ok.json', doc(<String, Object?>{'a.json': 1})),
        targetDir: rg,
      ),
      throwsA(isA<LocalBackupException>()),
    );
    expect(rg.listSync(), isEmpty);
    expect(dest.listSync(), isEmpty);
  });
}
