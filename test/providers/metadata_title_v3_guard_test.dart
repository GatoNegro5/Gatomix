import 'dart:io';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:gatomix/core/id3_names.dart';
import 'package:gatomix/providers/metadata_provider.dart';
import 'package:gatomix/services/id3_title_artist.dart';

// TITULOS-V3-METADATA-GUARD: prueba aislada en directorios temporales.
// No lee ReGenial ni Laboratorio.

const String kNormal =
    '120 - marc anthony - vivir mi vida (Official Video).mp3';
const String kNormalClean = 'Marc Anthony - Vivir Mi Vida.mp3';
const String kCollab = 'Bee Gees Vs. Bruno Mars_K.mp3';
const String kAmp = 'Earth, Wind & Fire- The Emotions_K.mp3';
const String kMashup = 'Mashup - Bee Gees Vs Bruno Mars.mp3';
const String kFt = 'Ricky Martin ft. Wisin - Adrenalina.mp3';
const String kKaraoke = 'Marc Anthony - Vivir Mi Vida_K.mp3';
const String kId3Feat = 'Pista Normal.mp3';
const String kFeatTitle = 'Adrenalina (feat. Wisin)';

/// Relleno >= 2048 bytes para pasar el chequeo estructural (< 2048).
List<int> _filler() => List<int>.filled(4096, 0x55);

/// Cabecera ID3v2.3 (version 3.0, flags 0, tamano syncsafe) con un frame
/// TIT2 en codificacion 0 (ISO-8859-1), relleno de ceros y payload.
Uint8List _id3v23Title(String title) {
  final List<int> text = title.codeUnits;
  final List<int> frameData = <int>[0x00, ...text];
  final int fs = frameData.length;
  final List<int> frame = <int>[
    ...'TIT2'.codeUnits,
    (fs >> 24) & 0xFF,
    (fs >> 16) & 0xFF,
    (fs >> 8) & 0xFF,
    fs & 0xFF,
    0x00,
    0x00,
    ...frameData,
  ];
  final List<int> body = <int>[...frame, ...List<int>.filled(32, 0)];
  final int size = body.length;
  final List<int> header = <int>[
    0x49,
    0x44,
    0x33,
    0x03,
    0x00,
    0x00,
    (size >> 21) & 0x7F,
    (size >> 14) & 0x7F,
    (size >> 7) & 0x7F,
    size & 0x7F,
  ];
  return Uint8List.fromList(<int>[...header, ...body, ..._filler()]);
}

Uint8List _plain() => Uint8List.fromList(_filler());

File _write(Directory dir, String name, List<int> bytes) {
  final File f = File('${dir.path}${Platform.pathSeparator}$name');
  f.writeAsBytesSync(bytes);
  return f;
}

List<String> _names(Directory dir) =>
    dir
        .listSync()
        .whereType<File>()
        .map((File f) => f.uri.pathSegments.last)
        .toList()
      ..sort();

void main() {
  final MetadataWorker worker = MetadataWorker();
  final List<Directory> temps = <Directory>[];

  Directory temp() {
    final Directory d = Directory.systemTemp.createTempSync('gatomix_tv3_');
    temps.add(d);
    return d;
  }

  tearDown(() {
    for (final Directory d in temps) {
      try {
        if (d.existsSync()) d.deleteSync(recursive: true);
      } catch (_) {}
    }
    temps.clear();
  });

  group('isProtectedFromRename', () {
    test('Bee Gees Vs. Bruno Mars_K.mp3 -> true', () {
      expect(worker.isProtectedFromRename(kCollab), isTrue);
    });
    test('Earth, Wind & Fire- The Emotions_K.mp3 -> true', () {
      expect(worker.isProtectedFromRename(kAmp), isTrue);
    });
    test('Mashup - Bee Gees Vs Bruno Mars.mp3 -> true', () {
      expect(worker.isProtectedFromRename(kMashup), isTrue);
    });
    test('Ricky Martin ft. Wisin - Adrenalina.mp3 -> true', () {
      expect(worker.isProtectedFromRename(kFt), isTrue);
    });
    test(
      'Marc Anthony - Vivir Mi Vida_K.mp3 (sin marcador, con _K) -> true',
      () {
        expect(worker.isProtectedFromRename(kKaraoke), isTrue);
      },
    );
    test('Pista Normal.mp3 con id3Title feat. -> true', () {
      expect(
        worker.isProtectedFromRename(kId3Feat, id3Title: kFeatTitle),
        isTrue,
      );
    });
    test(
      '120 - marc anthony - vivir mi vida (Official Video).mp3 -> false',
      () {
        expect(worker.isProtectedFromRename(kNormal), isFalse);
      },
    );
  });

  group('processSingleFile', () {
    Future<void> staysPut(String name, List<int> bytes) async {
      final Directory d = temp();
      final File f = _write(d, name, bytes);
      final String before = f.path;
      final String out = await worker.processSingleFile(before);
      expect(out, before);
      expect(File(before).existsSync(), isTrue);
      expect(_names(d), <String>[name]);
    }

    test('colaboracion no se renombra', () async {
      await staysPut(kCollab, _plain());
    });
    test('mashup no se renombra', () async {
      await staysPut(kMashup, _plain());
    });
    test('pista _K sin marcador no se renombra', () async {
      await staysPut(kKaraoke, _plain());
    });
    test('pista normal con ID3v2.3 TIT2 feat. no se renombra', () async {
      final Directory d = temp();
      final File f = _write(d, kId3Feat, _id3v23Title(kFeatTitle));
      debugClearId3Cache();
      final Id3Names id3 = await loadId3TitleArtist(f.path);
      expect(id3.title, kFeatTitle);
      final String out = await worker.processSingleFile(f.path);
      expect(out, f.path);
      expect(File(f.path).existsSync(), isTrue);
      expect(_names(d), <String>[kId3Feat]);
    });
    test(
      'pista normal sin marcador ni _K si se renombra (0 regresion)',
      () async {
        final Directory d = temp();
        final File f = _write(d, kNormal, _plain());
        final String out = await worker.processSingleFile(f.path);
        expect(File(out).uri.pathSegments.last, kNormalClean, reason: out);
        expect(File(out).existsSync(), isTrue);
        expect(File(f.path).existsSync(), isFalse);
        expect(_names(d), <String>[kNormalClean]);
      },
    );
  });

  group('processDirectory', () {
    test('protegidas quedan; la pista normal se renombra', () async {
      final Directory d = temp();
      _write(d, kCollab, _plain());
      _write(d, kAmp, _plain());
      _write(d, kMashup, _plain());
      _write(d, kKaraoke, _plain());
      _write(d, kId3Feat, _id3v23Title(kFeatTitle));
      _write(d, kNormal, _plain());
      for (final FileSystemEntity e in d.listSync()) {
        expect(File(e.path).lengthSync(), greaterThanOrEqualTo(2048));
      }
      debugClearId3Cache();
      final List<String> corrupt = <String>[];
      await worker.processDirectory(
        d.path,
        (int a, int b, String c) {},
        onCorrupt: corrupt.add,
      );
      expect(corrupt, isEmpty);
      final List<String> expected = <String>[
        kCollab,
        kAmp,
        kMashup,
        kKaraoke,
        kId3Feat,
        kNormalClean,
      ]..sort();
      expect(_names(d), expected);
    });
  });
}
