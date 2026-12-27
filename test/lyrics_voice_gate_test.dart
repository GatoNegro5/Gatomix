// Comprobacion de voz (Spleeter) antes de aceptar una letra generada o de
// LRCLIB. Umbrales provisionales del spec (NO CONCLUYENTE hasta Lab).
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:gatomix/core/library_guard.dart';
import 'package:gatomix/core/lyrics/lrclib_fallback.dart';
import 'package:gatomix/core/lyrics/lyrics_voice_gate.dart';
import 'package:gatomix/providers/nlp_provider.dart';

String lrcAt(List<double> starts) => starts
    .map((double s) {
      final int cs = (s * 100).round();
      final String mm = (cs ~/ 6000).toString().padLeft(2, '0');
      final String ss = ((cs % 6000) ~/ 100).toString().padLeft(2, '0');
      final String cc = (cs % 100).toString().padLeft(2, '0');
      return '[$mm:$ss.$cc] linea';
    })
    .join('\n');

void main() {
  test('umbrales provisionales del spec en un solo lugar', () {
    expect(kVoiceLineHitMin, 0.75);
    expect(kVoiceCoverMin, 0.55);
    expect(kVoiceLineMarginS, 1.5);
    expect(kVoiceMinLines, 8);
  });

  test('lee inicios de linea con texto', () {
    final List<double> s = voiceGateLineStarts(
      '[00:01.00] hola\n[00:02.50]\n[ar:x]\n[01:00.25] mundo\n',
    );
    expect(s, <double>[1.0, 60.25]);
  });

  test('letra que calza con la voz pasa', () {
    final List<double> starts = <double>[for (int i = 0; i < 10; i++) 10.0 + i * 4];
    final VoiceGateResult r = voiceGateEvaluate(lrcAt(starts), <VoiceSpan>[
      const VoiceSpan(9.5, 50.0),
    ]);
    expect(r.lines, 10);
    expect(r.lineHit, 1.0);
    expect(r.pass, isTrue, reason: '${r.lineHit} ${r.voiceCov}');
  });

  test('letra fuera de la voz no pasa', () {
    final List<double> starts = <double>[for (int i = 0; i < 10; i++) 100.0 + i * 4];
    final VoiceGateResult r = voiceGateEvaluate(lrcAt(starts), <VoiceSpan>[
      const VoiceSpan(0, 40),
    ]);
    expect(r.lineHit, 0.0);
    expect(r.pass, isFalse);
  });

  test('menos de 8 lineas o sin voz no pasa', () {
    final VoiceGateResult few = voiceGateEvaluate(
      lrcAt(<double>[1, 5, 9]),
      <VoiceSpan>[const VoiceSpan(0, 20)],
    );
    expect(few.pass, isFalse);
    expect(few.detail, 'pocas lineas');
    final VoiceGateResult none = voiceGateEvaluate(
      lrcAt(<double>[for (int i = 0; i < 10; i++) i * 3.0]),
      <VoiceSpan>[],
    );
    expect(none.pass, isFalse);
  });

  test('detector caido: no se acepta', () async {
    expect(
      await generatedLyricsPassVoice(
        'x.mp3',
        lrcAt(<double>[for (int i = 0; i < 10; i++) i * 3.0]),
        loadSegments: (String _) async => null,
      ),
      isFalse,
    );
  });

  group('cascada', () {
    late Directory root;
    late List<Uri> calls;

    String mk(String rel, [String body = 'audio']) {
      final File f = File(root.path + Platform.pathSeparator + rel);
      f.parent.createSync(recursive: true);
      f.writeAsStringSync(body);
      return f.path;
    }

    setUp(() {
      root = Directory.systemTemp.createTempSync('gmx_gate_');
      calls = <Uri>[];
      debugLibraryRoots = <String>[];
      debugLibraryCacheRoot = root.path + Platform.pathSeparator + 'cache';
      debugLrclibEnabled = true;
      debugLrclibHttpGet = (Uri u, Map<String, String> h) async {
        calls.add(u);
        return LrclibResponse(
          200,
          jsonEncode(<String, dynamic>{
            'artistName': 'Artista',
            'trackName': 'Titulo',
            'albumName': '',
            'duration': 200,
            'syncedLyrics': '[00:01.00] hola mundo\n[00:03.50] otra linea\n',
            'plainLyrics': 'hola mundo',
            'instrumental': false,
          }),
        );
      };
    });

    tearDown(() {
      debugLrclibEnabled = null;
      debugLrclibHttpGet = null;
      debugLibraryRoots = null;
      debugLibraryCacheRoot = null;
      try {
        root.deleteSync(recursive: true);
      } catch (_) {}
    });

    LocalLyricsDeps deps({
      required bool desktop,
      required String lrcText,
      Future<bool> Function(String, String)? voice,
    }) => LocalLyricsDeps(
      desktop: desktop,
      tempDir: root.path,
      fetchModel: () async => 'fake.bin',
      transcribe: (String w, String m) async =>
          (wordsJson: '{"words": []}', lrcText: lrcText),
      decode: (String x, int s) async => Uint8List(0),
      durationMs: (String _) async => 200000,
      gate: (String label, Future<String?> Function() job) => job(),
      voiceAccepts: voice,
    );

    test('escritorio: letra generada que no calza no se escribe y cae a LRCLIB', () async {
      final String a = mk('dl' + Platform.pathSeparator + 'Artista - Titulo.mp3');
      final String wav = mk('dl' + Platform.pathSeparator + 'v.wav');
      final List<String> checked = <String>[];
      final String? out = await generateLocalLyricsOfflineWith(
        a,
        deps: deps(
          desktop: true,
          lrcText: '[00:02.00] generada mala\n',
          voice: (String p, String t) async {
            checked.add(t);
            return t.contains('hola mundo');
          },
        ),
        vocalsWavPath: wav,
      );
      expect(checked.first, contains('generada mala'));
      expect(calls, isNotEmpty, reason: 'cae a LRCLIB');
      // LRCLIB de prueba tiene 2 lineas; el verificador falso solo acepta si
      // contiene hola mundo, asi que aqui si se escribe la de LRCLIB.
      expect(out, isNotNull);
      expect(File(out!).readAsStringSync(), contains('hola mundo'));
    });

    test('escritorio: LRCLIB que no calza con la voz no se escribe', () async {
      final String a = mk('dl' + Platform.pathSeparator + 'Artista - Titulo.mp3');
      final String wav = mk('dl' + Platform.pathSeparator + 'v.wav');
      final String? out = await generateLocalLyricsOfflineWith(
        a,
        deps: deps(
          desktop: true,
          lrcText: '',
          voice: (String p, String t) async => false,
        ),
        vocalsWavPath: wav,
      );
      expect(out, isNull);
      expect(File(localLyricsLrcPath(a)).existsSync(), isFalse);
    });

    test('escritorio: letra generada que calza se escribe sin LRCLIB', () async {
      final String a = mk('dl' + Platform.pathSeparator + 'Artista - Titulo.mp3');
      final String wav = mk('dl' + Platform.pathSeparator + 'v.wav');
      final String? out = await generateLocalLyricsOfflineWith(
        a,
        deps: deps(
          desktop: true,
          lrcText: '[00:02.00] generada buena\n',
          voice: (String p, String t) async => true,
        ),
        vocalsWavPath: wav,
      );
      expect(File(out!).readAsStringSync(), contains('generada buena'));
      expect(calls, isEmpty);
    });

    test('movil: sin consulta en vivo a LRCLIB por defecto', () async {
      expect(kLrclibLiveQueryOnMobile, isFalse);
      final String a = mk('dl' + Platform.pathSeparator + 'Artista - Titulo.mp3');
      final String? out = await generateLocalLyricsOfflineWith(
        a,
        deps: deps(desktop: false, lrcText: ''),
      );
      expect(out, isNull);
      expect(calls, isEmpty);
      expect(File(localLyricsLrcPath(a)).existsSync(), isFalse);
    });

    test('movil: usa la .lrc verificada que llego de la laptop', () async {
      final String a = mk('dl' + Platform.pathSeparator + 'Artista - Titulo.mp3');
      File(localLyricsLrcPath(a)).writeAsStringSync('[00:01.00] verificada\n');
      final String? out = await generateLocalLyricsOfflineWith(
        a,
        deps: deps(desktop: false, lrcText: ''),
      );
      expect(out, isNull);
      expect(File(localLyricsLrcPath(a)).readAsStringSync(), contains('verificada'));
      expect(calls, isEmpty);
    });

    test('carpeta Mix y _K: no se genera letra', () async {
      final String m = mk('Mix' + Platform.pathSeparator + 'Artista - Titulo.mp3');
      final String k = mk('dl' + Platform.pathSeparator + 'Artista - Titulo_K.mp3');
      final String wav = mk('dl' + Platform.pathSeparator + 'v.wav');
      final LocalLyricsDeps d = deps(
        desktop: true,
        lrcText: '[00:02.00] x\n',
        voice: (String p, String t) async => true,
      );
      expect(await generateLocalLyricsOfflineWith(m, deps: d, vocalsWavPath: wav), isNull);
      expect(await generateLocalLyricsOfflineWith(k, deps: d, vocalsWavPath: wav), isNull);
      expect(calls, isEmpty);
    });
  });
}
