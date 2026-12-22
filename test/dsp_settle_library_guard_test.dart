import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:gatomix/core/library_guard.dart';
import 'package:gatomix/ui/workspaces/dsp_workspace.dart';

void main() {
  late Directory tmp;
  late String music;
  String join(String a, String b) => a + Platform.pathSeparator + b;

  setUp(() {
    tmp = Directory.systemTemp.createTempSync('gmx_dsp759_');
    music = join(tmp.path, 'Music');
    Directory(music).createSync();
    debugLibraryRoots = <String>[music];
  });

  tearDown(() {
    debugLibraryRoots = null;
    try {
      tmp.deleteSync(recursive: true);
    } catch (_) {}
  });

  test('dentro de la biblioteca protegida con TBPM 0 no se re-mide', () async {
    final String song = join(music, 'a.mp3');
    File(song).writeAsBytesSync(<int>[0]);
    var calls = 0;
    final Map<String, dynamic> checkpoint = <String, dynamic>{};
    final settle = await settleMasterBpmRespectingLibrary(
      songPath: song,
      checkpoint: checkpoint,
      fileName: 'a.mp3',
      measured: 0,
      remeasure: () async {
        calls++;
        return 120;
      },
    );
    expect(calls, 0, reason: 'remeasure escribiria TBPM en la biblioteca');
    expect(settle.failed, isFalse, reason: 'no falla solo por ser solo lectura');
    expect(checkpoint.containsKey('failed'), isFalse);
  });

  test('fuera de la biblioteca con TBPM 0 si se re-mide', () async {
    final String lab = join(tmp.path, 'LAB');
    Directory(lab).createSync();
    final String song = join(lab, 'b.mp3');
    File(song).writeAsBytesSync(<int>[0]);
    var calls = 0;
    final settle = await settleMasterBpmRespectingLibrary(
      songPath: song,
      checkpoint: <String, dynamic>{},
      fileName: 'b.mp3',
      measured: 0,
      remeasure: () async {
        calls++;
        return 124;
      },
    );
    expect(calls, 1);
    expect(settle.failed, isFalse);
    expect(settle.bpm, 124);
  });

  test('fuera de la biblioteca con TBPM 0 y remeasure 0 queda failed', () async {
    final String lab = join(tmp.path, 'LAB');
    Directory(lab).createSync();
    final String song = join(lab, 'c.mp3');
    File(song).writeAsBytesSync(<int>[0]);
    var calls = 0;
    final Map<String, dynamic> checkpoint = <String, dynamic>{};
    final settle = await settleMasterBpmRespectingLibrary(
      songPath: song,
      checkpoint: checkpoint,
      fileName: 'c.mp3',
      measured: 0,
      remeasure: () async {
        calls++;
        return 0;
      },
    );
    expect(calls, 1);
    expect(settle.failed, isTrue);
    expect(checkpoint['failed'], contains('c.mp3'));
  });

  test('dentro de la biblioteca con TBPM > 0 conserva el BPM medido', () async {
    final String song = join(music, 'd.mp3');
    File(song).writeAsBytesSync(<int>[0]);
    var calls = 0;
    final settle = await settleMasterBpmRespectingLibrary(
      songPath: song,
      checkpoint: <String, dynamic>{},
      fileName: 'd.mp3',
      measured: 98,
      remeasure: () async {
        calls++;
        return 120;
      },
    );
    expect(calls, 0);
    expect(settle.failed, isFalse);
    expect(settle.bpm, 98);
  });
}
