// Ticket: LAN-SYNC-MERGE-AND-SIDECARS
// Cobertura en %TEMP% (cero escritura en ReGenial):
// (a) .gmx_words.json syncable y companion de .mp3; exclusion de .m4a/.mp4
// (b) bloqueo _K para .mp3, .lrc, .desfase.lrc y .gmx_words.json hacia movil
// (c) exclusion de .txt tecnicos de raiz (wishlist_pedidos.txt, etc.)
// (d) no sobrescritura con overwrite == false (distinto tamano) y si con true
// (e) fusion no destructiva de dna/energia/camelot con remapeo de rutas
// (f) disparo de recarga/revision al terminar transferencia
import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:gatomix/core/gatomix_store.dart';
import 'package:gatomix/core/lan_sync_plan.dart';
import 'package:gatomix/core/lyric_approx.dart';
import 'package:gatomix/core/bailable/bailable_lan.dart'
    show lanBailableUnpack;
import 'package:gatomix/core/queue_bpm.dart' show knownBpm;
import 'package:gatomix/ui/workspaces/lan_sync_workspace.dart'
    show
        lanApplyMetaBatch,
        lanApplyPulledLrc,
        lanApplyUploadMeta,
        lanDnaPack,
        lanDnaQuery,
        lanDnaUnpack,
        lanNotifySyncReload,
        lanPushQueue,
        lanFetchRemoteFileList,
        lanPushListDir,
        lanPushSkipBytes,
        lanReceiveUploadFile,
        LanCancelToken,
        LanCancelledException,
        lanSendWithRetry,
        lanUploadOnce,
        lanSaveIncomingDna,
        lanSendMetaBackfill,
        lanSyncLibraryRevision;
import 'package:http/http.dart' as http;
import 'package:mime/mime.dart';
import 'package:gatomix/ui/widgets/approx_lyric_icon.dart'
    show approxLyricRevision;

final String _s = Platform.pathSeparator;

void main() {
  group('(a) .gmx_words.json y exclusion estricta de .m4a/.mp4', () {
    test('lanSyncable acepta .mp3/.lrc/.gmx_words.json y rechaza .m4a/.mp4', () {
      expect(lanSyncable('Salsa.mp3'), isTrue);
      expect(lanSyncable('Salsa.lrc'), isTrue);
      expect(lanSyncable('Salsa.desfase.lrc'), isTrue);
      expect(lanSyncable('Salsa.gmx_words.json'), isTrue);
      expect(lanSyncable('SALSA.GMX_WORDS.JSON'), isTrue);

      expect(lanSyncable('Cumbia.m4a'), isFalse);
      expect(lanSyncable('CUMBIA.M4A'), isFalse);
      expect(lanSyncable('Video.mp4'), isFalse);
      expect(lanSyncable('Salsa.gmx_words.json.part'), isFalse);
      expect(lanIsBlockedAudio('Cumbia.m4a'), isTrue);
      expect(lanIsBlockedAudio('Video.MP4'), isTrue);
      expect(lanIsBlockedAudio('Salsa.mp3'), isFalse);
    });

    test('lanCompanions incluye <base>.gmx_words.json para .mp3 y nunca .m4a', () {
      const List<String> siblings = <String>[
        'Tema.mp3',
        'Tema.lrc',
        'Tema.desfase.lrc',
        'Tema.gmx_words.json',
        'Tema.m4a',
        'Tema.mp4',
        'Tema.gmx_words.json.part',
        'Otro.gmx_words.json',
      ];
      expect(
        lanCompanions('Tema.mp3', siblings, withKaraoke: false).toSet(),
        <String>{'Tema.lrc', 'Tema.desfase.lrc', 'Tema.gmx_words.json'},
      );
    });

    test('lanPushQueue incluye .gmx_words.json y omite .m4a/.mp4', () async {
      final Directory tmp = Directory.systemTemp.createTempSync('gmx_lan_a_');
      addTearDown(() {
        try {
          tmp.deleteSync(recursive: true);
        } catch (_) {}
      });
      final String dir = '${tmp.path}${_s}Cumbias';
      Directory(dir).createSync(recursive: true);
      for (final String n in <String>[
        'Pista.mp3',
        'Pista.lrc',
        'Pista.desfase.lrc',
        'Pista.gmx_words.json',
        'SoloM4a.m4a',
        'Clip.mp4',
      ]) {
        File('$dir$_s$n').writeAsStringSync(n);
      }

      final List<File> qClone = await lanPushQueue(
        selected: const <String>[],
        directoryClone: true,
        selectedLocalPath: dir,
        musicBase: tmp.path,
        sendKaraoke: false,
      );
      final Set<String> namesClone = <String>{
        for (final File f in qClone) lanBaseName(f.path),
      };
      expect(namesClone, <String>{
        'Pista.mp3',
        'Pista.lrc',
        'Pista.desfase.lrc',
        'Pista.gmx_words.json',
      });
    });
  });

  group('(b) bloqueo _K hacia movil (incluye doble extension y .gmx_words.json)', () {
    test('lanIsKaraokeFile y lanMobileRejects atrapan todos los sidecars _K', () {
      for (final String k in <String>[
        'Tema_K.mp3',
        'Tema_K.lrc',
        'Tema_K.desfase.lrc',
        'Tema_K.gmx_words.json',
        'TEMA_k.GMX_WORDS.JSON',
        'Tema_K.txt',
      ]) {
        expect(lanIsKaraokeFile(k), isTrue, reason: k);
        expect(lanMobileRejects(k), isTrue, reason: k);
      }
      expect(lanMobileRejects('Cumbia.m4a'), isTrue);
      expect(lanMobileRejects('Clip.mp4'), isTrue);
      expect(lanMobileRejects('Tema.mp3'), isFalse);
      expect(lanMobileRejects('Tema.gmx_words.json'), isFalse);
      expect(lanIsKaraokeFile('Tema.desfase.lrc'), isFalse);
      expect(lanIsKaraokeFile('Tema.gmx_words.json'), isFalse);
    });

    test('lanPushQueue hacia movil excluye _K.mp3 y _K.gmx_words.json', () async {
      final Directory tmp = Directory.systemTemp.createTempSync('gmx_lan_b_');
      addTearDown(() {
        try {
          tmp.deleteSync(recursive: true);
        } catch (_) {}
      });
      final String dir = '${tmp.path}${_s}Salsa';
      Directory(dir).createSync(recursive: true);
      for (final String n in <String>[
        'Tema.mp3',
        'Tema.lrc',
        'Tema.gmx_words.json',
        'Tema_K.mp3',
        'Tema_K.lrc',
        'Tema_K.desfase.lrc',
        'Tema_K.gmx_words.json',
      ]) {
        File('$dir$_s$n').writeAsStringSync(n);
      }

      final bool toPhone = lanKaraokeAllowed(
        push: true,
        localOs: 'windows',
        peerOs: 'android',
      );
      expect(toPhone, isFalse);

      final List<File> qPhone = await lanPushQueue(
        selected: <String>['$dir${_s}Tema.mp3'],
        directoryClone: false,
        selectedLocalPath: dir,
        musicBase: tmp.path,
        sendKaraoke: toPhone,
      );
      expect(
        <String>{for (final File f in qPhone) lanBaseName(f.path)},
        <String>{'Tema.mp3', 'Tema.lrc', 'Tema.gmx_words.json'},
      );

      final List<File> qPhoneClone = await lanPushQueue(
        selected: const <String>[],
        directoryClone: true,
        selectedLocalPath: dir,
        musicBase: tmp.path,
        sendKaraoke: toPhone,
      );
      expect(
        <String>{for (final File f in qPhoneClone) lanBaseName(f.path)},
        <String>{'Tema.mp3', 'Tema.lrc', 'Tema.gmx_words.json'},
      );
    });
  });

  group('(c) exclusion de .txt tecnicos de raiz', () {
    test('lanSyncable y lanPushQueue excluyen wishlist_pedidos.txt y vista_previa_clasificacion.txt', () async {
      expect(lanIsRootTechnicalTxt('wishlist_pedidos.txt'), isTrue);
      expect(lanIsRootTechnicalTxt('vista_previa_clasificacion.txt'), isTrue);
      expect(lanSyncable('wishlist_pedidos.txt'), isFalse);
      expect(lanSyncable('vista_previa_clasificacion.txt'), isFalse);
      expect(lanSyncable('Tema.txt'), isTrue);

      final Directory tmp = Directory.systemTemp.createTempSync('gmx_lan_c_');
      addTearDown(() {
        try {
          tmp.deleteSync(recursive: true);
        } catch (_) {}
      });
      final String root = '${tmp.path}${_s}Biblioteca';
      final String sub = '$root${_s}Salsa';
      Directory(sub).createSync(recursive: true);
      File('$root${_s}wishlist_pedidos.txt').writeAsStringSync('pedido 1');
      File('$root${_s}vista_previa_clasificacion.txt').writeAsStringSync('preview');
      File('$root${_s}notas_sueltas.txt').writeAsStringSync('basura');
      File('$sub${_s}Tema.mp3').writeAsStringSync('mp3');
      File('$sub${_s}Tema.txt').writeAsStringSync('letra txt');

      final List<File> q = await lanPushQueue(
        selected: const <String>[],
        directoryClone: true,
        selectedLocalPath: root,
        musicBase: tmp.path,
        sendKaraoke: false,
      );
      final Set<String> names = <String>{
        for (final File f in q) lanBaseName(f.path),
      };
      expect(names.contains('wishlist_pedidos.txt'), isFalse);
      expect(names.contains('vista_previa_clasificacion.txt'), isFalse);
      expect(names.contains('notas_sueltas.txt'), isFalse);
      expect(names, <String>{'Tema.mp3', 'Tema.txt'});
    });
  });

  group('(d) no sobrescritura con overwrite == false y sobrescritura con true', () {
    test('lanShouldWriteExisting y lanRemoteHasNonEmpty protegen .mp3/.gmx_words.json con distinto tamano', () {
      // Destino existente con tamano > 0 (aunque distinto al emisor): no pisa con overwrite=false.
      expect(
        lanShouldWriteExisting(exists: true, existingSize: 1234, overwrite: false),
        isFalse,
      );
      // Con overwrite=true si permite sobrescribir.
      expect(
        lanShouldWriteExisting(exists: true, existingSize: 1234, overwrite: true),
        isTrue,
      );
      // Si no existe o esta vacio (0 bytes), si escribe.
      expect(
        lanShouldWriteExisting(exists: false, existingSize: 0, overwrite: false),
        isTrue,
      );
      expect(
        lanShouldWriteExisting(exists: true, existingSize: 0, overwrite: false),
        isTrue,
      );

      final List<dynamic> remote = <dynamic>[
        <String, dynamic>{'name': 'Tema.mp3', 'size_bytes': 5000},
        <String, dynamic>{'name': 'Tema.gmx_words.json', 'size_bytes': 320},
        <String, dynamic>{'name': 'Vacio.mp3', 'size_bytes': 0},
      ];
      expect(lanRemoteHasNonEmpty(remote, 'Tema.mp3'), isTrue);
      expect(lanRemoteHasNonEmpty(remote, 'Tema.gmx_words.json'), isTrue);
      expect(lanRemoteHasNonEmpty(remote, 'Vacio.mp3'), isFalse);
      expect(lanRemoteHasNonEmpty(remote, 'Nueva.mp3'), isFalse);
    });

    test('.lrc confirmado de distinto tamano no se pisa con overwrite == false y si con true', () {
      const String existingConfirmed = '[00:01.00]Letra propia del receptor\n';
      const String incomingConfirmed =
          '[00:01.00]Letra diferente y mas larga del emisor\n[00:05.00]Linea 2\n';
      expect(
        lrcSyncShouldReplace(
          existing: existingConfirmed,
          incoming: incomingConfirmed,
          overwrite: false,
        ),
        isFalse,
      );
      expect(
        lrcSyncShouldReplace(
          existing: existingConfirmed,
          incoming: incomingConfirmed,
          overwrite: true,
        ),
        isTrue,
      );
    });
  });

  group('(e) fusion no destructiva de dna/energia/camelot con remapeo de rutas', () {
    test('lanDnaPack -> lanSaveIncomingDna preserva pistas previas, claves del store y overwrite:false', () async {
      final Directory tmp = Directory.systemTemp.createTempSync('gmx_lan_e_');
      addTearDown(() {
        debugForgetTrackDnaMemory();
        try {
          tmp.deleteSync(recursive: true);
        } catch (_) {}
      });
      debugForgetTrackDnaMemory();

      final Directory senderDir = Directory('${tmp.path}${_s}sender${_s}Salsa')
        ..createSync(recursive: true);
      final Directory rxDir = Directory('${tmp.path}${_s}receiver${_s}Salsa')
        ..createSync(recursive: true);

      final String senderNew = '${senderDir.path}${_s}Nueva.mp3';
      final String senderExisting = '${senderDir.path}${_s}Propia.mp3';
      File(senderNew).writeAsBytesSync(<int>[1, 2, 3, 4]);
      File(senderExisting).writeAsBytesSync(<int>[5, 6, 7, 8]);

      // Guardar DNA en el emisor.
      await saveTrackDnaBatch(<TrackDnaItem>[
        (
          path: senderNew,
          dna: const TrackDnaEntry(
            energy: 0.82,
            bassRatio: 0.44,
            brightness: 0.61,
            beatDensity: 0.73,
            energyLevel: 8,
            camelot: '9A',
            energyRaw: 0.79,
          ),
        ),
        (
          path: senderExisting,
          dna: const TrackDnaEntry(
            energy: 0.99,
            energyLevel: 10,
            camelot: '12B',
            energyRaw: 0.95,
          ),
        ),
      ]);

      final String packedNew = lanDnaPack(senderNew);
      final String packedExisting = lanDnaPack(senderExisting);
      expect(packedNew, isNotEmpty);
      expect(lanDnaQuery(senderNew), '&dna=$packedNew');
      expect(lanDnaUnpack(packedNew)?.camelot, '9A');

      // Sembrar receptor con pistas propias y todas las claves del store.
      final String rxOwnOther = '${rxDir.path}${_s}OtraDelReceptor.mp3';
      final String rxExisting = '${rxDir.path}${_s}Propia.mp3';
      final String rxNew = '${rxDir.path}${_s}Nueva.mp3';
      File(rxOwnOther).writeAsBytesSync(<int>[10, 11]);
      File(rxExisting).writeAsBytesSync(<int>[20, 21]);
      File(rxNew).writeAsBytesSync(<int>[1, 2, 3, 4]);

      await GatomixStore.editAsync(rxDir.path, (Map<String, dynamic> doc) {
        doc['masterIndex'] = <String, dynamic>{'keep': true};
        doc['lyricFail'] = <String, dynamic>{rxOwnOther: 1};
        doc['phraseGrid'] = <String, dynamic>{rxOwnOther: <int>[0, 16, 32]};
        doc['shuffle'] = <String, dynamic>{'seed': 42};
        doc['djMetadata'] = <String, dynamic>{rxOwnOther: 124.0};
        doc['djTimestamps'] = <String, dynamic>{rxOwnOther: 1700000000000};
        doc['imported'] = <String, dynamic>{'v': 1};
        doc[kTrackDnaSection] = <String, dynamic>{
          rxOwnOther: <String, dynamic>{'energy': 0.55, 'camelot': '4A'},
          rxExisting: <String, dynamic>{
            'energy': 0.35,
            'energyLevel': 3,
            'camelot': '5A',
            'energyRaw': 0.31,
          },
        };
        return true;
      });

      final int genBefore = GatomixStore.generation;
      final int merged = await lanSaveIncomingDna(<String, Object?>{
        rxNew: packedNew,
        rxExisting: packedExisting,
      }, overwrite: false);

      expect(merged, 1); // Solo rxNew; rxExisting no se pisa con overwrite:false.
      expect(GatomixStore.generation, greaterThan(genBefore));

      final Map<String, dynamic> doc =
          jsonDecode(GatomixStore.fileOf(rxDir.path).readAsStringSync())
              as Map<String, dynamic>;

      // Todas las claves previas del store siguen intactas.
      expect(doc['masterIndex'], <String, dynamic>{'keep': true});
      expect(doc['lyricFail'], <String, dynamic>{rxOwnOther: 1});
      expect(doc['phraseGrid'], <String, dynamic>{rxOwnOther: <int>[0, 16, 32]});
      expect(doc['shuffle'], <String, dynamic>{'seed': 42});
      expect(doc['djMetadata'], <String, dynamic>{rxOwnOther: 124.0});
      expect(doc['djTimestamps'], <String, dynamic>{rxOwnOther: 1700000000000});
      expect(doc['imported'], <String, dynamic>{'v': 1});

      final Map<String, dynamic> dnaMap =
          doc[kTrackDnaSection] as Map<String, dynamic>;
      // Clave remapeada a ruta local del receptor, nunca la ruta del emisor.
      expect(dnaMap.containsKey(senderNew), isFalse);
      expect(dnaMap.containsKey(rxNew), isTrue);
      expect(dnaMap.containsKey(rxOwnOther), isTrue);

      final TrackDnaEntry? gotNew = TrackDnaEntry.fromJson(dnaMap[rxNew]);
      expect(gotNew?.energy, closeTo(0.82, 1e-6));
      expect(gotNew?.energyRaw, closeTo(0.79, 1e-6));
      expect(gotNew?.energyLevel, 8);
      expect(gotNew?.camelot, '9A');
      expect(gotNew?.mtimeMs, isNotNull);

      // Pista existente del receptor NO fue pisada con overwrite:false.
      final TrackDnaEntry? gotExisting = TrackDnaEntry.fromJson(
        dnaMap[rxExisting],
      );
      expect(gotExisting?.energy, closeTo(0.35, 1e-6));
      expect(gotExisting?.energyLevel, 3);
      expect(gotExisting?.camelot, '5A');

      // Con overwrite:true si actualiza la pista existente.
      final int updated = await lanSaveIncomingDna(<String, Object?>{
        rxExisting: packedExisting,
      }, overwrite: true);
      expect(updated, 1);
      final TrackDnaEntry? afterOverwrite = readTrackDna(rxExisting);
      expect(afterOverwrite?.energy, closeTo(0.99, 1e-6));
      expect(afterOverwrite?.camelot, '12B');
    });
  });

  group('(f) disparo de recarga/revision al terminar transferencia', () {
    test('lanNotifySyncReload sube letras, store generation, cache DNA y biblioteca', () async {
      final Directory tmp = Directory.systemTemp.createTempSync('gmx_lan_f_');
      addTearDown(() {
        debugForgetTrackDnaMemory();
        try {
          tmp.deleteSync(recursive: true);
        } catch (_) {}
      });
      debugForgetTrackDnaMemory();

      final String track = '${tmp.path}${_s}Reload.mp3';
      File(track).writeAsBytesSync(<int>[1, 2, 3]);
      await saveTrackDnaBatch(<TrackDnaItem>[
        (
          path: track,
          dna: const TrackDnaEntry(energy: 0.77, energyLevel: 7, camelot: '7A'),
        ),
      ]);
      debugForgetTrackDnaMemory();
      expect(peekTrackDna(track), isNull);

      final int lrcBefore = approxLyricRevision.value;
      final int genBefore = GatomixStore.generation;
      final int libBefore = lanSyncLibraryRevision.value;

      await lanNotifySyncReload(touchedDirs: <String>[tmp.path]);

      expect(approxLyricRevision.value, lrcBefore + 1);
      expect(GatomixStore.generation, genBefore + 1);
      expect(lanSyncLibraryRevision.value, libBefore + 1);
      expect(peekTrackDna(track)?.camelot, '7A');
    });
  });

  group('(g) PULL .lrc: aproximada -> confirmada y proteccion confirmada', () {
    test('con overwrite: false reemplaza aproximada y protege confirmada', () async {
      final Directory tmp = Directory.systemTemp.createTempSync('gmx_lan_g_');
      addTearDown(() {
        try {
          tmp.deleteSync(recursive: true);
        } catch (_) {}
      });

      final File lrcFile = File('${tmp.path}${_s}Tema.lrc');
      const String approx = '[gmx_approx]\n[00:01.00]Letra aproximada\n';
      const String confirmed1 = '[00:01.00]Letra confirmada v1\n';
      const String confirmed2 = '[00:01.00]Letra confirmada v2\n';

      // 1) Aproximada -> confirmada con overwrite: false SI actualiza.
      lrcFile.writeAsStringSync(approx);
      final int revBefore = approxLyricRevision.value;
      final bool updated = await lanApplyPulledLrc(
        saveFile: lrcFile,
        bytes: utf8.encode(confirmed1),
        overwrite: false,
      );
      expect(updated, isTrue);
      expect(lrcFile.readAsStringSync(), confirmed1);
      expect(approxLyricRevision.value, revBefore + 1);

      // 2) Confirmada -> confirmada con overwrite: false NO pisa.
      final bool skipped = await lanApplyPulledLrc(
        saveFile: lrcFile,
        bytes: utf8.encode(confirmed2),
        overwrite: false,
      );
      expect(skipped, isFalse);
      expect(lrcFile.readAsStringSync(), confirmed1);

      // 3) Confirmada -> aproximada NUNCA pisa, ni con overwrite: true.
      final bool downgraded = await lanApplyPulledLrc(
        saveFile: lrcFile,
        bytes: utf8.encode(approx),
        overwrite: true,
      );
      expect(downgraded, isFalse);
      expect(lrcFile.readAsStringSync(), confirmed1);
    });
  });

  group('(h) backfill no destructivo de metadatos en .mp3 existentes', () {
    test('fusiona BPM/bailable/DNA sin modificar bytes ni mtime del .mp3', () async {
      final Directory tmp = Directory.systemTemp.createTempSync('gmx_lan_h_');
      addTearDown(() {
        debugForgetTrackDnaMemory();
        try {
          tmp.deleteSync(recursive: true);
        } catch (_) {}
      });
      debugForgetTrackDnaMemory();

      final Directory senderDir = Directory('${tmp.path}${_s}sender')..createSync();
      final Directory rxRoot = Directory('${tmp.path}${_s}rx')..createSync();
      final Directory rxSub = Directory('${rxRoot.path}${_s}Salsa')..createSync();

      final String txMp3 = '${senderDir.path}${_s}Cali.mp3';
      File(txMp3).writeAsBytesSync(<int>[9, 8, 7, 6]);
      await saveTrackDnaBatch(<TrackDnaItem>[
        (
          path: txMp3,
          dna: const TrackDnaEntry(
            energy: 0.84,
            energyRaw: 0.79,
            energyLevel: 8,
            camelot: '9A',
          ),
        ),
      ]);
      final String packedDna = lanDnaPack(txMp3);
      expect(packedDna, isNotEmpty);
      final String packedBl = base64Url.encode(
        utf8.encode(jsonEncode(<String, Object>{'prob': 0.85, 'm': 1, 'a': 1700000000})),
      );
      expect(lanBailableUnpack(packedBl), isNotNull);

      final File rxMp3 = File('${rxSub.path}${_s}Cali.mp3');
      final List<int> originalBytes = <int>[1, 2, 3, 4, 5, 6, 7];
      rxMp3.writeAsBytesSync(originalBytes);
      final DateTime fixedMtime = DateTime(2025, 5, 10, 12, 30, 0);
      rxMp3.setLastModifiedSync(fixedMtime);
      final int mtimeBefore = rxMp3.lastModifiedSync().millisecondsSinceEpoch;

      // Primer backfill (overwrite: false): rellena BPM, bailable y DNA.
      final res = await lanApplyMetaBatch(
        baseDir: rxRoot.path,
        dirRel: 'ROOT',
        items: <Map<String, Object?>>[
          <String, Object?>{
            'rel': 'Salsa',
            'name': 'Cali.mp3',
            'bpm': 102.5,
            'bl': packedBl,
            'dna': packedDna,
          },
        ],
        mobile: true,
        overwrite: false,
        writeBlocked: (_) => false,
      );
      expect(res.status, 200);
      expect(res.updated, 1);
      expect(res.touchedDirs, contains(rxSub.path));
      expect(rxMp3.readAsBytesSync(), originalBytes);
      expect(rxMp3.lastModifiedSync().millisecondsSinceEpoch, mtimeBefore);
      expect(knownBpm(rxMp3.path), closeTo(102.5, 0.1));
      expect(readTrackDna(rxMp3.path)?.camelot, '9A');
      expect(readTrackDna(rxMp3.path)?.energyLevel, 8);

      // Segundo backfill con overwrite: false: NO pisa BPM ni DNA existentes.
      final String txOther = '${senderDir.path}${_s}Otro.mp3';
      File(txOther).writeAsBytesSync(<int>[1, 1, 1]);
      await saveTrackDnaBatch(<TrackDnaItem>[
        (
          path: txOther,
          dna: const TrackDnaEntry(energy: 0.11, energyLevel: 1, camelot: '1B'),
        ),
      ]);
      final res2 = await lanApplyMetaBatch(
        baseDir: rxRoot.path,
        dirRel: 'ROOT',
        items: <Map<String, Object?>>[
          <String, Object?>{
            'rel': 'Salsa',
            'name': 'Cali.mp3',
            'bpm': 140.0,
            'dna': lanDnaPack(txOther),
          },
        ],
        mobile: true,
        overwrite: false,
        writeBlocked: (_) => false,
      );
      expect(res2.status, 200);
      expect(knownBpm(rxMp3.path), closeTo(102.5, 0.1));
      expect(readTrackDna(rxMp3.path)?.camelot, '9A');
      expect(rxMp3.readAsBytesSync(), originalBytes);
      expect(rxMp3.lastModifiedSync().millisecondsSinceEpoch, mtimeBefore);
    });

    test('bloquea 403 en ReGenial escritorio y _K en movil; 404/405 se ignora', () async {
      final Directory tmp = Directory.systemTemp.createTempSync('gmx_lan_h2_');
      addTearDown(() {
        try {
          tmp.deleteSync(recursive: true);
        } catch (_) {}
      });

      final rgRes = await lanApplyMetaBatch(
        baseDir: tmp.path,
        dirRel: 'ReGenial',
        items: const <Map<String, Object?>>[
          <String, Object?>{'rel': '', 'name': 'Tema.mp3', 'bpm': 120.0},
        ],
        mobile: false,
        overwrite: false,
        writeBlocked: (_) => false,
      );
      expect(rgRes.status, 403);

      final kRes = await lanApplyMetaBatch(
        baseDir: tmp.path,
        dirRel: 'ROOT',
        items: const <Map<String, Object?>>[
          <String, Object?>{'rel': '', 'name': 'Tema_K.mp3', 'bpm': 120.0},
        ],
        mobile: true,
        overwrite: false,
        writeBlocked: (_) => false,
      );
      expect(kRes.status, 403);

      // Receptor viejo responde 404 -> lanSendMetaBackfill retorna false sin error.
      final HttpServer srv = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
      addTearDown(() => srv.close(force: true));
      srv.listen((HttpRequest req) {
        req.response
          ..statusCode = 404
          ..write('Not Found')
          ..close();
      });
      final http.Client client = http.Client();
      addTearDown(client.close);
      final bool ok = await lanSendMetaBackfill(
        client,
        Uri.parse('http://127.0.0.1:${srv.port}/api/meta'),
        const <String, Object?>{'dir': 'ROOT', 'ow': '0', 'items': <Object?>[]},
      );
      expect(ok, isFalse);
    });
  });

  group('(i) /api/meta chunking > 100 items y upload sobre .mp3 existente ow=0', () {
    test('lanSendMetaBackfill divide 250 items en 3 POSTs (100, 100, 50) y corta ante 404/405', () async {
      final List<int> chunkSizes = <int>[];
      final List<Object?> dirs = <Object?>[];
      final List<Object?> ows = <Object?>[];
      final HttpServer srvOk = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
      addTearDown(() => srvOk.close(force: true));
      srvOk.listen((HttpRequest req) async {
        final String raw = await utf8.decoder.bind(req).join();
        final Map<String, dynamic> body = jsonDecode(raw) as Map<String, dynamic>;
        chunkSizes.add((body['items'] as List<dynamic>).length);
        dirs.add(body['dir']);
        ows.add(body['ow']);
        req.response
          ..statusCode = 200
          ..write('OK')
          ..close();
      });

      final List<Map<String, Object?>> items250 = List<Map<String, Object?>>.generate(
        250,
        (int i) => <String, Object?>{'rel': 'Sub', 'name': 'Track_$i.mp3', 'bpm': 120.0},
      );
      final http.Client client = http.Client();
      addTearDown(client.close);

      final bool okAll = await lanSendMetaBackfill(
        client,
        Uri.parse('http://127.0.0.1:${srvOk.port}/api/meta'),
        <String, Object?>{'dir': 'Salsa', 'ow': '0', 'items': items250},
      );
      expect(okAll, isTrue);
      expect(chunkSizes, <int>[100, 100, 50]);
      expect(dirs, <Object?>['Salsa', 'Salsa', 'Salsa']);
      expect(ows, <Object?>['0', '0', '0']);

      // Corte temprano ante 404 en el primer lote: solo 1 POST y retorna false.
      int calls404 = 0;
      final HttpServer srv404 = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
      addTearDown(() => srv404.close(force: true));
      srv404.listen((HttpRequest req) async {
        await utf8.decoder.bind(req).join();
        calls404++;
        req.response
          ..statusCode = 404
          ..write('Not Found')
          ..close();
      });
      final bool ok404 = await lanSendMetaBackfill(
        client,
        Uri.parse('http://127.0.0.1:${srv404.port}/api/meta'),
        <String, Object?>{'dir': 'Salsa', 'ow': '0', 'items': items250},
      );
      expect(ok404, isFalse);
      expect(calls404, 1);

      // Corte temprano ante 405 en el segundo lote: solo 2 POSTs y retorna false.
      int calls405 = 0;
      final HttpServer srv405 = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
      addTearDown(() => srv405.close(force: true));
      srv405.listen((HttpRequest req) async {
        await utf8.decoder.bind(req).join();
        calls405++;
        req.response
          ..statusCode = calls405 == 1 ? 200 : 405
          ..write(calls405 == 1 ? 'OK' : 'Method Not Allowed')
          ..close();
      });
      final bool ok405 = await lanSendMetaBackfill(
        client,
        Uri.parse('http://127.0.0.1:${srv405.port}/api/meta'),
        <String, Object?>{'dir': 'Salsa', 'ow': '0', 'items': items250},
      );
      expect(ok405, isFalse);
      expect(calls405, 2);
    });

    test('upload sobre .mp3 existente con ow=0 conserva bytes/mtime y fusiona bpm/bl/dna sin pisar', () async {
      final Directory tmp = Directory.systemTemp.createTempSync('gmx_lan_i_upload_');
      addTearDown(() {
        debugForgetTrackDnaMemory();
        try {
          tmp.deleteSync(recursive: true);
        } catch (_) {}
      });
      debugForgetTrackDnaMemory();

      final Directory txDir = Directory('${tmp.path}${_s}tx')..createSync();
      final Directory rxSub = Directory('${tmp.path}${_s}rx${_s}Cumbia')
        ..createSync(recursive: true);

      final String tx1 = '${txDir.path}${_s}A.mp3';
      File(tx1).writeAsBytesSync(<int>[9, 8, 7]);
      await saveTrackDnaBatch(<TrackDnaItem>[
        (
          path: tx1,
          dna: const TrackDnaEntry(
            energy: 0.72,
            energyRaw: 0.70,
            energyLevel: 7,
            camelot: '8A',
          ),
        ),
      ]);
      final String packedDna1 = lanDnaPack(tx1);
      final String packedBl1 = base64Url.encode(
        utf8.encode(jsonEncode(<String, Object>{'prob': 0.91, 'm': 1, 'a': 1700000001})),
      );

      final File rxMp3 = File('${rxSub.path}${_s}Noche.mp3');
      final List<int> originalBytes = <int>[10, 20, 30, 40, 50];
      rxMp3.writeAsBytesSync(originalBytes);
      rxMp3.setLastModifiedSync(DateTime(2025, 6, 15, 10, 0, 0));
      final int mtimeBefore = rxMp3.lastModifiedSync().millisecondsSinceEpoch;

      // Primer upload con ow=0 sobre .mp3 existente: no reescribe audio, si fusiona metadatos.
      final List<String> receivedMp3 = <String>[];
      final Set<String> receivedDirs = <String>{};
      final bool wrote1 = await lanReceiveUploadFile(
        savePath: rxMp3.path,
        part: Stream<List<int>>.fromIterable(<List<int>>[<int>[99, 99, 99, 99, 99, 99]]),
        overwrite: false,
        receivedMp3: receivedMp3,
        receivedDirs: receivedDirs,
      );
      expect(wrote1, isFalse);
      expect(receivedMp3, <String>[rxMp3.path]);
      expect(receivedDirs, contains(rxSub.path));
      expect(rxMp3.readAsBytesSync(), originalBytes);
      expect(rxMp3.lastModifiedSync().millisecondsSinceEpoch, mtimeBefore);

      await lanApplyUploadMeta(
        receivedMp3: receivedMp3,
        query: <String, String>{
          'ow': '0',
          'bpm': '98.5',
          'bl': packedBl1,
          'dna': packedDna1,
        },
      );
      expect(knownBpm(rxMp3.path), closeTo(98.5, 0.1));
      expect(readTrackDna(rxMp3.path)?.camelot, '8A');
      expect(readTrackDna(rxMp3.path)?.energyLevel, 7);
      expect(rxMp3.readAsBytesSync(), originalBytes);
      expect(rxMp3.lastModifiedSync().millisecondsSinceEpoch, mtimeBefore);

      // Segundo upload con ow=0 y otros valores: NO pisa BPM ni DNA existentes.
      final String tx2 = '${txDir.path}${_s}B.mp3';
      File(tx2).writeAsBytesSync(<int>[1, 2]);
      await saveTrackDnaBatch(<TrackDnaItem>[
        (
          path: tx2,
          dna: const TrackDnaEntry(energy: 0.22, energyLevel: 2, camelot: '2B'),
        ),
      ]);
      final List<String> receivedMp3Second = <String>[];
      final Set<String> receivedDirsSecond = <String>{};
      final bool wrote2 = await lanReceiveUploadFile(
        savePath: rxMp3.path,
        part: Stream<List<int>>.fromIterable(<List<int>>[<int>[77, 77]]),
        overwrite: false,
        receivedMp3: receivedMp3Second,
        receivedDirs: receivedDirsSecond,
      );
      expect(wrote2, isFalse);
      await lanApplyUploadMeta(
        receivedMp3: receivedMp3Second,
        query: <String, String>{
          'ow': '0',
          'bpm': '135.0',
          'dna': lanDnaPack(tx2),
        },
      );
      expect(knownBpm(rxMp3.path), closeTo(98.5, 0.1));
      expect(readTrackDna(rxMp3.path)?.camelot, '8A');
      expect(readTrackDna(rxMp3.path)?.energyLevel, 7);
      expect(rxMp3.readAsBytesSync(), originalBytes);
      expect(rxMp3.lastModifiedSync().millisecondsSinceEpoch, mtimeBefore);
    });
  });

  group('(j) upload grande con tilde sobre .mp3 existente ow=0 y salto sin reenviar bytes', () {
    test('POST ~2 MB ow=0 responde 200 en < 2 s sin bloquear otra peticion y conserva bytes/mtime', () async {
      final Directory tmp = Directory.systemTemp.createTempSync('gmx_lan_j_');
      addTearDown(() {
        try {
          tmp.deleteSync(recursive: true);
        } catch (_) {}
      });
      const String name = 'Americo - Me Enamoré De Ti Y Que.mp3';
      final File rx = File('${tmp.path}$_s$name');
      final List<int> original = List<int>.generate(4096, (int i) => i % 251);
      rx.writeAsBytesSync(original);
      rx.setLastModifiedSync(DateTime(2025, 3, 2, 8, 30, 0));
      final int mtimeBefore = rx.lastModifiedSync().millisecondsSinceEpoch;

      final HttpServer srv = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
      addTearDown(() => srv.close(force: true));
      srv.listen((HttpRequest req) async {
        if (req.uri.path == '/api/ping') {
          req.response
            ..statusCode = 200
            ..write('pong')
            ..close();
          return;
        }
        final String? boundary = req.headers.contentType?.parameters['boundary'];
        final Stream<MimeMultipart> parts = req
            .cast<List<int>>()
            .transform(MimeMultipartTransformer(boundary!));
        final List<String> receivedMp3 = <String>[];
        final Set<String> receivedDirs = <String>{};
        await for (final MimeMultipart part in parts) {
          await lanReceiveUploadFile(
            savePath: rx.path,
            part: part,
            overwrite: req.uri.queryParameters['ow'] == '1',
            receivedMp3: receivedMp3,
            receivedDirs: receivedDirs,
          );
        }
        req.response
          ..statusCode = 200
          ..write('OK')
          ..close();
      });

      final File tx = File('${tmp.path}${_s}tx$_s$name');
      tx.parent.createSync();
      tx.writeAsBytesSync(List<int>.filled(2 * 1024 * 1024, 7));

      final http.Client client = http.Client();
      addTearDown(client.close);
      final http.MultipartRequest up = http.MultipartRequest(
        'POST',
        Uri.parse(
          'http://127.0.0.1:${srv.port}/api/upload?dir=ROOT&rel=${Uri.encodeComponent('ReGenial/Cumbias')}&ow=0',
        ),
      );
      up.files.add(await http.MultipartFile.fromPath('file', tx.path, filename: name));

      final Stopwatch sw = Stopwatch()..start();
      final Future<http.StreamedResponse> pending = client.send(up);
      final Stopwatch pingWatch = Stopwatch()..start();
      final http.Response ping = await client
          .get(Uri.parse('http://127.0.0.1:${srv.port}/api/ping'))
          .timeout(const Duration(seconds: 2));
      final int pingMs = pingWatch.elapsedMilliseconds;
      final http.StreamedResponse resp = await pending;
      await resp.stream.drain<void>();
      final int uploadMs = sw.elapsedMilliseconds;

      expect(resp.statusCode, 200);
      expect(ping.statusCode, 200);
      expect(uploadMs, lessThan(2000));
      expect(pingMs, lessThan(2000));
      expect(rx.readAsBytesSync(), original);
      expect(rx.lastModifiedSync().millisecondsSinceEpoch, mtimeBefore);
      expect(
        tmp.listSync().where((FileSystemEntity e) => e.path.endsWith(lanPartSuffix)),
        isEmpty,
      );
    });

    test('con el archivo ya presente en la lista de su carpeta destino no se envian bytes', () async {
      expect(lanPushListDir('ROOT', 'ReGenial/Cumbias'), 'ReGenial/Cumbias');
      expect(lanPushListDir('ROOT', ''), 'ROOT');
      expect(lanPushListDir('Salsa', ''), 'Salsa');
      expect(lanPushListDir(null, 'ReGenial/Cumbias'), 'ReGenial/Cumbias');

      const String name = 'Americo - Me Enamoré De Ti Y Que.mp3';
      final List<dynamic> rootListing = <dynamic>[];
      final List<dynamic> folderListing = <dynamic>[
        <String, dynamic>{'name': name, 'size_bytes': 9000000},
      ];
      // La lista de ROOT no ve la subcarpeta: por eso se reenviaba.
      expect(
        lanPushSkipBytes(
          remote: rootListing,
          fileName: name,
          overwrite: false,
          isLrc: false,
        ),
        isFalse,
      );
      expect(
        lanPushSkipBytes(
          remote: folderListing,
          fileName: name,
          overwrite: false,
          isLrc: false,
        ),
        isTrue,
      );
      expect(
        lanPushSkipBytes(
          remote: folderListing,
          fileName: name,
          overwrite: true,
          isLrc: false,
        ),
        isFalse,
      );
      expect(
        lanPushSkipBytes(
          remote: folderListing,
          fileName: 'Americo - Me Enamoré De Ti Y Que.lrc',
          overwrite: false,
          isLrc: true,
        ),
        isFalse,
      );

      final List<String> asked = <String>[];
      int uploads = 0;
      final HttpServer srv = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
      addTearDown(() => srv.close(force: true));
      srv.listen((HttpRequest req) async {
        if (req.uri.path == '/api/files') {
          final String dir = req.uri.queryParameters['dir'] ?? '';
          asked.add(dir);
          req.response
            ..headers.contentType = ContentType.json
            ..write(jsonEncode(dir == 'ROOT' ? rootListing : folderListing))
            ..close();
          return;
        }
        uploads++;
        await req.drain<void>();
        req.response
          ..statusCode = 200
          ..close();
      });
      final http.Client client = http.Client();
      addTearDown(client.close);
      final String dest = lanPushListDir('ROOT', 'ReGenial/Cumbias');
      final List<dynamic> remote = await lanFetchRemoteFileList(
        client,
        '127.0.0.1',
        srv.port,
        dest,
      );
      final bool skip = lanPushSkipBytes(
        remote: remote,
        fileName: name,
        overwrite: false,
        isLrc: false,
      );
      if (!skip) {
        final http.MultipartRequest up = http.MultipartRequest(
          'POST',
          Uri.parse('http://127.0.0.1:${srv.port}/api/upload?ow=0'),
        );
        await client.send(up);
      }
      expect(asked, <String>['ReGenial/Cumbias']);
      expect(skip, isTrue);
      expect(uploads, 0);
    });
  });

  group('(k) KILL SWITCH corta envio o reintento en curso en < 500 ms', () {
    test('cancelar cierra la subida en vuelo contra un servidor que no responde', () async {
      final Directory tmp = Directory.systemTemp.createTempSync('gmx_lan_k_');
      addTearDown(() {
        try {
          tmp.deleteSync(recursive: true);
        } catch (_) {}
      });
      final File src = File('${tmp.path}${_s}Americo - Me Enamoré De Ti Y Que.mp3');
      src.writeAsBytesSync(List<int>.filled(2 * 1024 * 1024, 3));

      final HttpServer srv = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
      addTearDown(() => srv.close(force: true));
      srv.listen((HttpRequest req) async {
        // Lee el cuerpo y nunca responde.
        try {
          await req.drain<void>();
        } catch (_) {}
      });

      final http.Client client = http.Client();
      addTearDown(client.close);
      final LanCancelToken token = LanCancelToken();
      token.onCancel(client.close);
      final Uri uri = Uri.parse('http://127.0.0.1:${srv.port}/api/upload?ow=0');
      final Future<int> sending = lanSendWithRetry(
        () => lanUploadOnce(client, uri, src.path),
        cancel: token,
      );
      await Future<void>.delayed(const Duration(milliseconds: 150));
      final Stopwatch sw = Stopwatch()..start();
      token.cancel();
      Object? error;
      try {
        await sending;
      } catch (e) {
        error = e;
      }
      expect(error, isA<LanCancelledException>());
      expect(sw.elapsedMilliseconds, lessThan(500));
    });

    test('cancelar corta el backoff de reintento en < 500 ms', () async {
      final LanCancelToken token = LanCancelToken();
      int attempts = 0;
      final Future<int> sending = lanSendWithRetry(
        () async {
          attempts++;
          return 500;
        },
        cancel: token,
      );
      await Future<void>.delayed(const Duration(milliseconds: 50));
      final Stopwatch sw = Stopwatch()..start();
      token.cancel();
      Object? error;
      try {
        await sending;
      } catch (e) {
        error = e;
      }
      expect(error, isA<LanCancelledException>());
      expect(sw.elapsedMilliseconds, lessThan(500));
      expect(attempts, 1);
    });

    test('un cuerpo cortado no deja .part huerfano ni archivo final parcial', () async {
      final Directory tmp = Directory.systemTemp.createTempSync('gmx_lan_k_part_');
      addTearDown(() {
        try {
          tmp.deleteSync(recursive: true);
        } catch (_) {}
      });
      const String name = 'Americo - Me Enamoré De Ti Y Que.mp3';
      final File dest = File('${tmp.path}$_s$name');
      final HttpServer srv = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
      addTearDown(() => srv.close(force: true));
      srv.listen((HttpRequest req) async {
        final String? boundary = req.headers.contentType?.parameters['boundary'];
        final Stream<MimeMultipart> parts = req
            .cast<List<int>>()
            .transform(MimeMultipartTransformer(boundary!));
        try {
          await for (final MimeMultipart part in parts) {
            await lanReceiveUploadFile(
              savePath: dest.path,
              part: part,
              overwrite: false,
              receivedMp3: <String>[],
              receivedDirs: <String>{},
              idleTimeout: const Duration(milliseconds: 400),
            );
          }
          req.response
            ..statusCode = 200
            ..close();
        } catch (_) {
          try {
            req.response
              ..statusCode = 500
              ..close();
          } catch (_) {}
        }
      });

      final File src = File('${tmp.path}${_s}src.mp3');
      src.writeAsBytesSync(List<int>.filled(8 * 1024 * 1024, 5));
      final http.Client client = http.Client();
      final http.MultipartRequest up = http.MultipartRequest(
        'POST',
        Uri.parse('http://127.0.0.1:${srv.port}/api/upload?ow=0'),
      );
      up.files.add(await http.MultipartFile.fromPath('file', src.path, filename: name));
      final Future<http.StreamedResponse> pending = client.send(up);
      final File partFile = File('${dest.path}$lanPartSuffix');
      final Stopwatch wait = Stopwatch()..start();
      while (!(partFile.existsSync() && partFile.lengthSync() > 0) &&
          wait.elapsedMilliseconds < 5000) {
        await Future<void>.delayed(const Duration(milliseconds: 5));
      }
      expect(partFile.existsSync(), isTrue);
      client.close();
      try {
        await pending;
      } catch (_) {}
      await Future<void>.delayed(const Duration(milliseconds: 1200));
      expect(partFile.existsSync(), isFalse);
      expect(dest.existsSync(), isFalse);
    });
  });
}
