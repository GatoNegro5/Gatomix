// EDITION-WIRE-LRCLIB: compuerta de edicion de la cascada web de LRCLIB.
// Cliente HTTP falso (debugLrclibHttpGet): ninguna prueba usa red real.
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:gatomix/core/edition/app_edition.dart';
import 'package:gatomix/core/library_guard.dart';
import 'package:gatomix/core/lyrics/lrclib_fallback.dart';

void main() {
  late Directory root;
  late List<Uri> calls;
  late int durationCalls;

  String mk(String rel) {
    final File f = File(root.path + Platform.pathSeparator + rel);
    f.parent.createSync(recursive: true);
    f.writeAsStringSync('audio');
    return f.path;
  }

  Future<int> dur(String _) async {
    durationCalls++;
    return 200000;
  }

  setUp(() {
    root = Directory.systemTemp.createTempSync('gmx_lrclib_edition_');
    calls = <Uri>[];
    durationCalls = 0;
    debugLibraryRoots = <String>[];
    debugLibraryCacheRoot = root.path + Platform.pathSeparator + 'cache';
    // HTTP falso: responde 404 siempre y cuenta cada consulta.
    debugLrclibHttpGet = (Uri u, Map<String, String> hd) async {
      calls.add(u);
      return const LrclibResponse(404, '');
    };
  });

  tearDown(() {
    debugLrclibEnabled = null;
    debugLrclibEdition = null;
    debugLrclibHttpGet = null;
    debugLibraryRoots = null;
    debugLibraryCacheRoot = null;
    try {
      root.deleteSync(recursive: true);
    } catch (_) {}
  });

  test('caso 1: sin dart-define la edicion actual es personal', () {
    expect(AppEdition.current.isPersonal, isTrue);
    expect(AppEdition.current.allowWebLyricsCascade, isTrue);
  });

  test(
    'caso 2: store con LRCLIB encendido no consulta red, duracion ni cache',
    () async {
      debugLrclibEdition = AppEdition.store;
      debugLrclibEnabled = true;
      final String a = mk(
        'dl' + Platform.pathSeparator + 'Artista - Titulo.mp3',
      );
      final LrclibOutcome o = await lrclibFallbackIfMissing(a, durationMs: dur);
      expect(o.source, LyricSource.ninguna);
      expect(o.lrcPath, isNull);
      expect(o.wrote, isFalse);
      expect(o.detail, 'edicion sin cascada web');
      expect(calls, isEmpty, reason: 'store no consulta la red');
      expect(durationCalls, 0, reason: 'store no pide la duracion');
      expect(File(a.replaceAll('.mp3', '.lrc')).existsSync(), isFalse);
      expect(
        Directory(lrclibCacheDir()).existsSync(),
        isFalse,
        reason: 'store no usa la cache',
      );
    },
  );

  test('caso 3: personal con LRCLIB apagado conserva lrclib apagado', () async {
    debugLrclibEdition = AppEdition.personal;
    debugLrclibEnabled = false;
    final String a = mk('dl' + Platform.pathSeparator + 'Artista - Titulo.mp3');
    final LrclibOutcome o = await lrclibFallbackIfMissing(a, durationMs: dur);
    expect(o.source, LyricSource.ninguna);
    expect(o.lrcPath, isNull);
    expect(o.wrote, isFalse);
    expect(o.detail, 'lrclib apagado');
    expect(calls, isEmpty);
  });

  test(
    'caso 4: personal con LRCLIB encendido supera la compuerta de edicion',
    () async {
      debugLrclibEdition = AppEdition.personal;
      debugLrclibEnabled = true;
      final String a = mk(
        'dl' + Platform.pathSeparator + 'Artista - Titulo.mp3',
      );
      final LrclibOutcome o = await lrclibFallbackIfMissing(a, durationMs: dur);
      expect(o.detail, isNot('edicion sin cascada web'));
      expect(o.detail, 'sin letra');
      expect(calls, isNotEmpty, reason: 'personal si llega al HTTP falso');
    },
  );
}
