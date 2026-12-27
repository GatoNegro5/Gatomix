// LRCLIB como ultimo recurso (2026-12-26): matching estricto, _K, carpetas
// Mix, timeout, sin red, cache y cascada local -> LRCLIB. Cliente HTTP falso:
// ninguna prueba usa red real.
import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:gatomix/core/library_guard.dart';
import 'package:gatomix/core/lyrics/lrclib_fallback.dart';
import 'package:gatomix/providers/nlp_provider.dart';

const String _synced = '[00:01.00] hola mundo\n[00:03.50] otra linea\n';
const String _synced2 = '[00:01.00] texto distinto\n[00:03.50] otra\n';

Map<String, dynamic> row({
  String artist = 'Artista',
  String title = 'Titulo',
  String album = '',
  num duration = 200,
  String? synced = _synced,
  String plain = 'hola mundo',
  bool instrumental = false,
}) => <String, dynamic>{
  'artistName': artist,
  'trackName': title,
  'albumName': album,
  'duration': duration,
  'syncedLyrics': synced,
  'plainLyrics': plain,
  'instrumental': instrumental,
};

void main() {
  group('matching', () {
    String? pick(
      List<Map<String, dynamic>> rows, {
      String artist = 'Artista',
      String title = 'Titulo',
      String marks = 'Artista - Titulo.mp3',
      int dur = 200,
    }) => lrclibPickSynced(
      artist: artist,
      title: title,
      fileMarksText: marks,
      durationSec: dur,
      rows: rows,
    );

    test('normaliza acentos, ñ, parentesis, feat y basura', () {
      expect(lrclibNorm('Canción Ñandú (Official Video)'), 'cancion nandu');
      expect(lrclibNorm('Tema feat. Otro'), 'tema');
      expect(lrclibNorm('Tema [HD] 320kbps'), 'tema');
    });

    test('acepta artista y titulo exactos con duracion +-2 s', () {
      expect(pick(<Map<String, dynamic>>[row(duration: 202)]), _synced.trim());
      expect(pick(<Map<String, dynamic>>[row(duration: 198)]), _synced.trim());
    });

    test('rechaza duracion fuera de +-2 s', () {
      expect(pick(<Map<String, dynamic>>[row(duration: 203)]), isNull);
    });

    test('rechaza artista o titulo distinto (coincidencia exacta)', () {
      expect(pick(<Map<String, dynamic>>[row(artist: 'Otro')]), isNull);
      expect(pick(<Map<String, dynamic>>[row(title: 'Titulo Dos')]), isNull);
    });

    test('solo vale syncedLyrics; la plana no cuenta', () {
      expect(pick(<Map<String, dynamic>>[row(synced: null)]), isNull);
      expect(pick(<Map<String, dynamic>>[row(synced: '')]), isNull);
    });

    test('rechaza marcadores de version que no coinciden', () {
      expect(
        pick(<Map<String, dynamic>>[row(title: 'Titulo', album: 'Live')]),
        isNull,
      );
      expect(
        pick(<Map<String, dynamic>>[
          row(artist: 'Artista', album: 'Karaoke Hits'),
        ]),
        isNull,
      );
      // El archivo es en vivo y el resultado tambien: coincide.
      expect(
        pick(<Map<String, dynamic>>[
          row(album: 'En Vivo'),
        ], marks: 'Artista - Titulo (En vivo).mp3'),
        _synced.trim(),
      );
      expect(pick(<Map<String, dynamic>>[row(instrumental: true)]), isNull);
    });

    test('dos textos sincronizados distintos: ambiguo, sin letra', () {
      expect(
        pick(<Map<String, dynamic>>[row(), row(synced: _synced2)]),
        isNull,
      );
      // El mismo texto repetido no es ambiguo.
      expect(pick(<Map<String, dynamic>>[row(), row()]), _synced.trim());
    });

    test('_K y carpetas Mix quedan fuera', () {
      expect(lrclibExcludedPath(r'C:\M\Artista - Titulo_K.mp3'), isTrue);
      expect(lrclibExcludedPath(r'C:\M\artista - titulo_k.mp3'), isTrue);
      expect(
        lyricPathInMixFolder(r'C:\Users\ASUS\Music\ReGenial\Mix\a.mp3'),
        isTrue,
      );
      expect(lyricPathInMixFolder(r'C:\Users\ASUS\Music\Mix 2\a.mp3'), isTrue);
      expect(
        lyricPathInMixFolder(r'C:\Users\ASUS\Music\ReGenial\Salsa\Mix.mp3'),
        isFalse,
      );
      expect(lrclibExcludedPath(r'C:\M\Salsa\Artista - Titulo.mp3'), isFalse);
    });

    test('detecta letra embebida USLT/SYLT en ID3v2', () {
      List<int> tag(String frame) {
        final List<int> body = <int>[
          3,
          ...'spa'.codeUnits,
          0,
          ...'hola'.codeUnits,
        ];
        final List<int> fr = <int>[
          ...frame.codeUnits,
          0,
          0,
          0,
          body.length,
          0,
          0,
          ...body,
        ];
        return <int>[0x49, 0x44, 0x33, 3, 0, 0, 0, 0, 0, fr.length, ...fr];
      }

      expect(id3BytesHaveLyrics(tag('USLT')), isTrue);
      expect(id3BytesHaveLyrics(tag('SYLT')), isTrue);
      expect(id3BytesHaveLyrics(tag('TIT2')), isFalse);
    });
  });

  group('busqueda', () {
    late Directory root;
    late List<Uri> calls;
    late List<Map<String, String>> heads;

    String mk(String rel) {
      final File f = File(root.path + Platform.pathSeparator + rel);
      f.parent.createSync(recursive: true);
      f.writeAsStringSync('audio');
      return f.path;
    }

    Future<int> dur(String _) async => 200000;

    setUp(() {
      root = Directory.systemTemp.createTempSync('gmx_lrclib_');
      calls = <Uri>[];
      heads = <Map<String, String>>[];
      debugLibraryRoots = <String>[];
      debugLibraryCacheRoot = root.path + Platform.pathSeparator + 'cache';
      // Estas pruebas ejercitan el matching y la búsqueda con LRCLIB forzado.
      debugLrclibEnabled = true;
    });

    tearDown(() {
      debugLrclibHttpGet = null;
      debugLrclibEnabled = null;
      debugLibraryRoots = null;
      debugLibraryCacheRoot = null;
      try {
        root.deleteSync(recursive: true);
      } catch (_) {}
    });

    void fake(Future<LrclibResponse> Function(Uri u) h) {
      debugLrclibHttpGet = (Uri u, Map<String, String> hd) {
        calls.add(u);
        heads.add(hd);
        return h(u);
      };
    }

    test(
      'get con letra sincronizada: la guarda y la cache evita repetir',
      () async {
        final String a = mk(
          'dl' + Platform.pathSeparator + 'Artista - Titulo.mp3',
        );
        fake((Uri u) async => LrclibResponse(200, jsonEncode(row())));
        final LrclibOutcome o = await lrclibFallbackIfMissing(
          a,
          durationMs: dur,
        );
        expect(o.source, LyricSource.lrclib);
        expect(o.wrote, isTrue);
        expect(File(o.lrcPath!).readAsStringSync(), contains('hola mundo'));
        expect(calls.single.path, '/api/get');
        expect(heads.single['User-Agent'], 'GatoMix/3.2.84 (https://github.com/GatoNegro5/Gatomix)');
        expect(o.lrcPath!.startsWith(debugLibraryCacheRoot!), isFalse);
        expect(
          Directory(lrclibCacheDir()).existsSync(),
          isTrue,
          reason: 'cache fuera de la carpeta de musica',
        );

        // Se borra la letra colocada: la cache la repone sin consultar.
        File(o.lrcPath!).deleteSync();
        calls.clear();
        final LrclibOutcome c = await lrclibFallbackIfMissing(
          a,
          durationMs: dur,
        );
        expect(c.wrote, isTrue);
        expect(calls, isEmpty);
      },
    );

    test('get 404 y search con resultado', () async {
      final String a = mk(
        'dl' + Platform.pathSeparator + 'Artista - Titulo.mp3',
      );
      fake((Uri u) async {
        if (u.path == '/api/get') return const LrclibResponse(404, '');
        return LrclibResponse(200, jsonEncode(<dynamic>[row()]));
      });
      final LrclibOutcome o = await lrclibFallbackIfMissing(a, durationMs: dur);
      expect(o.wrote, isTrue);
      expect(calls.map((Uri u) => u.path), <String>['/api/get', '/api/search']);
    });

    test(
      'biblioteca protegida: escribe en el espejo, nunca junto al audio',
      () async {
        final String lib = root.path + Platform.pathSeparator + 'lib';
        debugLibraryRoots = <String>[lib];
        final String a = mk(
          'lib' + Platform.pathSeparator + 'Artista - Titulo.mp3',
        );
        fake((Uri u) async => LrclibResponse(200, jsonEncode(row())));
        final LrclibOutcome o = await lrclibFallbackIfMissing(
          a,
          durationMs: dur,
        );
        expect(o.wrote, isTrue);
        expect(o.lrcPath!.startsWith(debugLibraryCacheRoot!), isTrue);
        expect(File(a.replaceAll('.mp3', '.lrc')).existsSync(), isFalse);
      },
    );

    test('letra local existente: no consulta', () async {
      final String a = mk(
        'dl' + Platform.pathSeparator + 'Artista - Titulo.mp3',
      );
      File(a.replaceAll('.mp3', '.lrc')).writeAsStringSync(_synced);
      fake((Uri u) async => LrclibResponse(200, jsonEncode(row())));
      final LrclibOutcome o = await lrclibFallbackIfMissing(a, durationMs: dur);
      expect(o.source, LyricSource.local);
      expect(o.wrote, isFalse);
      expect(calls, isEmpty);
    });

    test('_K y carpeta Mix: no consulta', () async {
      final String k = mk(
        'dl' + Platform.pathSeparator + 'Artista - Titulo_K.mp3',
      );
      final String m = mk(
        'Mix' + Platform.pathSeparator + 'Artista - Titulo.mp3',
      );
      fake((Uri u) async => LrclibResponse(200, jsonEncode(row())));
      expect(
        (await lrclibFallbackIfMissing(k, durationMs: dur)).wrote,
        isFalse,
      );
      expect(
        (await lrclibFallbackIfMissing(m, durationMs: dur)).wrote,
        isFalse,
      );
      expect(calls, isEmpty);
    });

    test('timeout: sin letra, sin error y no se cachea el fallo', () async {
      final String a = mk(
        'dl' + Platform.pathSeparator + 'Artista - Titulo.mp3',
      );
      fake((Uri u) => Completer<LrclibResponse>().future);
      final LrclibOutcome o = await lrclibFallbackIfMissing(a, durationMs: dur);
      expect(o.wrote, isFalse);
      expect(o.source, LyricSource.ninguna);
      expect(Directory(lrclibCacheDir()).existsSync(), isFalse);
    }, timeout: const Timeout(Duration(seconds: 20)));

    test('sin red: sin letra y sin error', () async {
      final String a = mk(
        'dl' + Platform.pathSeparator + 'Artista - Titulo.mp3',
      );
      fake((Uri u) async => throw const SocketException('sin red'));
      final LrclibOutcome o = await lrclibFallbackIfMissing(a, durationMs: dur);
      expect(o.wrote, isFalse);
      expect(File(a.replaceAll('.mp3', '.lrc')).existsSync(), isFalse);
    });

    test('sin resultado confirmado: se cachea y no se repite', () async {
      final String a = mk(
        'dl' + Platform.pathSeparator + 'Artista - Titulo.mp3',
      );
      fake((Uri u) async => const LrclibResponse(404, ''));
      expect(
        (await lrclibFallbackIfMissing(a, durationMs: dur)).wrote,
        isFalse,
      );
      final int n = calls.length;
      expect(n, 2);
      await lrclibFallbackIfMissing(a, durationMs: dur);
      expect(calls.length, n);
    });

    test(
      'cascada: en movil, sin letra local, NO consulta LRCLIB en vivo (sin motor de voz)',
      () async {
        final String a = mk(
          'dl' + Platform.pathSeparator + 'Artista - Titulo.mp3',
        );
        fake((Uri u) async => LrclibResponse(200, jsonEncode(row())));
        final List<String> gates = <String>[];
        final LocalLyricsDeps d = LocalLyricsDeps(
          desktop: false,
          tempDir: root.path,
          fetchModel: () async => throw StateError('movil no usa modelo'),
          transcribe: (String w, String m) async => throw StateError('movil'),
          decode: (String x, int s) async => throw StateError('movil'),
          durationMs: dur,
          gate: (String label, Future<String?> Function() job) {
            gates.add(label);
            return job();
          },
        );
        final String? out = await generateLocalLyricsOfflineWith(a, deps: d);
        expect(out, isNull);
        expect(gates, isEmpty, reason: 'Whisper no corre en movil');
        expect(calls, isEmpty, reason: 'movil no consulta LRCLIB en vivo');
        expect(File(a.replaceAll('.mp3', '.lrc')).existsSync(), isFalse);
      },
    );

    test(
      'cascada: en escritorio, si Whisper deja letra, no consulta LRCLIB',
      () async {
        final String a = mk(
          'dl' + Platform.pathSeparator + 'Artista - Titulo.mp3',
        );
        fake((Uri u) async => LrclibResponse(200, jsonEncode(row())));
        final LocalLyricsDeps d = LocalLyricsDeps(
          desktop: true,
          tempDir: root.path,
          fetchModel: () async => 'fake.bin',
          transcribe: (String w, String m) async =>
              (wordsJson: '{"words": []}', lrcText: '[00:02.00] local\n'),
          decode: (String x, int s) async => throw StateError('no'),
          durationMs: dur,
          gate: (String label, Future<String?> Function() job) => job(),
        );
        // Sin vocalsWavPath decodifica; se pasa un wav para no depender del decode.
        final String wav = mk('dl' + Platform.pathSeparator + 'v.wav');
        final String? out = await generateLocalLyricsOfflineWith(
          a,
          deps: d,
          vocalsWavPath: wav,
        );
        expect(out, isNotNull);
        expect(File(out!).readAsStringSync(), contains('local'));
        expect(calls, isEmpty);
      },
    );
    test(
      'produccion: kLrclibEnabled=false, no consulta la red ni usa la cache',
      () async {
        expect(kLrclibEnabled, isFalse);
        expect(kLrclibLiveQueryOnMobile, isFalse);
        final String a = mk(
          'dl' + Platform.pathSeparator + 'Artista - Titulo.mp3',
        );
        fake((Uri u) async => LrclibResponse(200, jsonEncode(row())));
        // Con LRCLIB forzado se guarda la letra y queda en la cache.
        final LrclibOutcome on = await lrclibFallbackIfMissing(
          a,
          durationMs: dur,
        );
        expect(on.wrote, isTrue);
        File(on.lrcPath!).deleteSync();
        calls.clear();

        // Produccion: la constante real, sin override.
        debugLrclibEnabled = null;
        final LrclibOutcome off = await lrclibFallbackIfMissing(
          a,
          durationMs: dur,
          allowLiveQuery: true,
        );
        expect(off.wrote, isFalse);
        expect(off.source, LyricSource.ninguna);
        expect(off.lrcPath, isNull);
        expect(off.detail, 'lrclib apagado');
        expect(calls, isEmpty, reason: 'apagado no consulta la red');
        expect(
          File(a.replaceAll('.mp3', '.lrc')).existsSync(),
          isFalse,
          reason: 'apagado no repone la letra desde la cache',
        );
      },
    );
  });
}