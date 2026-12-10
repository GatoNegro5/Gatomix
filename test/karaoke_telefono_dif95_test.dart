// DIF-95 (Gabriel 2026-12-10): en Android e iPhone no se crea karaoke _K de
// ninguna forma: ni al bajar una cancion (Descubre/curador) ni al masterizar.
// Todos los caminos terminan en KaraokeEngine.run, que ahora se bloquea por
// plataforma (PlatformRegistry, forzable en pruebas).
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:gatomix/core/platform/platform_registry.dart';
import 'package:gatomix/services/karaoke_engine.dart';

void main() {
  late Directory tmp;
  late String song;

  setUp(() {
    tmp = Directory.systemTemp.createTempSync('gmx_dif95_');
    song = '${tmp.path}${Platform.pathSeparator}Cancion.mp3';
    File(song).writeAsBytesSync(List<int>.filled(2048, 1));
  });
  tearDown(() {
    PlatformRegistry.debugReset();
    try {
      tmp.deleteSync(recursive: true);
    } catch (_) {}
  });

  List<String> karaokeFiles() => <String>[
    for (final FileSystemEntity e in tmp.listSync(recursive: true))
      if (e.path.toLowerCase().endsWith('_k.mp3')) e.path,
  ];

  for (final TargetOs os in <TargetOs>[TargetOs.android, TargetOs.ios]) {
    test(
      '${os.name}: KaraokeEngine.run no crea _K (bajar y masterizar)',
      () async {
        PlatformRegistry.debugForce(os);
        final List<String> status = <String>[];
        final int done = await KaraokeEngine.run(song, onStatus: status.add);
        expect(done, 0);
        expect(status, <String>['Karaoke _K solo en Windows y Mac.']);
        expect(karaokeFiles(), isEmpty);
        expect(KaraokeEngine.busy, isFalse);
      },
    );
  }

  test('escritorio: la regla deja crear _K igual que hoy', () {
    expect(karaokeAllowedOn(TargetOs.windows), isTrue);
    expect(karaokeAllowedOn(TargetOs.macos), isTrue);
    expect(karaokeAllowedOn(TargetOs.android), isFalse);
    expect(karaokeAllowedOn(TargetOs.ios), isFalse);
  });

  test('todos los caminos de creacion de _K pasan por KaraokeEngine.run', () {
    final List<String> callers = <String>[
      'lib/ui/workspaces/yt_workspace.dart', // bajar: Descubre / curador
      'lib/ui/workspaces/dsp_workspace.dart', // masterizar / extraccion
      'lib/ui/workspaces/lab_workspace.dart', // rescate LAB
      'lib/ui/headless_karaoke_page.dart', // --karaoke-folder
    ];
    final RegExp direct = RegExp(r'karaokeSeparate\(');
    for (final String f in callers) {
      final String src = File(f).readAsStringSync();
      expect(src.contains('KaraokeEngine.run('), isTrue, reason: f);
      expect(direct.hasMatch(src), isFalse, reason: '$f separa sin el motor');
    }
    final String engine = File(
      'lib/services/karaoke_engine.dart',
    ).readAsStringSync();
    final int gate = engine.indexOf(
      'if (!karaokeAllowedOn(PlatformRegistry.os))',
    );
    final int run = engine.indexOf('static Future<int> run(');
    final int busy = engine.indexOf('if (_busy) return 0;', run);
    expect(gate, greaterThan(run));
    expect(gate, lessThan(busy), reason: 'el bloqueo va antes de trabajar');
  });
}
