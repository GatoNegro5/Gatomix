import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:gatomix/core/edition/app_edition.dart';
import 'package:gatomix/core/yt/yt_personal_hardening.dart';

class _StubProcessHandle implements YtProcessHandle {
  final StreamController<List<int>> _out = StreamController<List<int>>();
  final StreamController<List<int>> _err = StreamController<List<int>>();
  final Completer<int> _exit = Completer<int>();
  bool killed = false;
  ProcessSignal? lastSignal;

  void emitStdout(String text) => _out.add(utf8.encode(text));
  void emitStderr(String text) => _err.add(utf8.encode(text));

  void finish(int code) {
    completeExit(code);
    closeStreams();
  }

  /// Completa exitCode sin cerrar stdout/stderr (carrera de pipe en Windows).
  void completeExit(int code) {
    if (!_exit.isCompleted) _exit.complete(code);
  }

  void closeStreams() {
    if (!_out.isClosed) _out.close();
    if (!_err.isClosed) _err.close();
  }

  @override
  Stream<List<int>> get stdout => _out.stream;

  @override
  Stream<List<int>> get stderr => _err.stream;

  @override
  Future<int> get exitCode => _exit.future;

  @override
  bool kill([ProcessSignal signal = ProcessSignal.sigterm]) {
    killed = true;
    lastSignal = signal;
    finish(-15);
    return true;
  }
}

void main() {
  late Directory tempRoot;

  setUp(() {
    tempRoot = Directory.systemTemp.createTempSync('gatomix_yt_hardening_');
  });

  tearDown(() {
    if (tempRoot.existsSync()) {
      tempRoot.deleteSync(recursive: true);
    }
  });

  group('(a) Construccion de argumentos yt-dlp (personal Win/Mac)', () {
    test('incluye flags base estables, paths temp y anti-ban sleep', () {
      final String safeTmp = ytSafeTempDir(baseTempDir: tempRoot.path);
      expect(Directory(safeTmp).existsSync(), isTrue);
      expect(ytPathTouchesRegenial(safeTmp), isFalse);

      final List<String> args = ytDlpPersonalDownloadArgs(
        output: '${tempRoot.path}/raw_abc.m4a',
        url: 'https://youtube.com/watch?v=dQw4w9WgXcQ',
        tempDir: safeTmp,
        edition: AppEdition.personal,
      );

      expect(args, contains('--ignore-config'));
      expect(args, contains('--no-mtime'));

      final int printIdx = args.indexOf('after_move:filepath');
      expect(printIdx, greaterThan(0));
      expect(args[printIdx - 1], '--print');

      final int pathsIdx = args.indexOf('--paths');
      expect(pathsIdx, greaterThanOrEqualTo(0));
      expect(args[pathsIdx + 1], 'temp:$safeTmp');

      final int srIdx = args.indexOf('--sleep-requests');
      expect(srIdx, greaterThanOrEqualTo(0));
      expect(args[srIdx + 1], '0.75');

      final int siIdx = args.indexOf('--sleep-interval');
      expect(siIdx, greaterThanOrEqualTo(0));
      expect(args[siIdx + 1], '10');

      final int msiIdx = args.indexOf('--max-sleep-interval');
      expect(msiIdx, greaterThanOrEqualTo(0));
      expect(args[msiIdx + 1], '20');

      expect(args, isNot(contains('--js-runtimes')));
      expect(args, isNot(contains('--cookies')));
      expect(args, isNot(contains('--cookies-from-browser')));
    });

    test('tempDir dentro de ReGenial se redirige a directorio seguro', () {
      final List<String> args = ytDlpPersonalDownloadArgs(
        output: '${tempRoot.path}/raw_abc.m4a',
        url: 'https://youtube.com/watch?v=dQw4w9WgXcQ',
        tempDir: r'C:\Users\ASUS\Music\ReGenial\tmp',
        edition: AppEdition.personal,
      );
      final int pathsIdx = args.indexOf('--paths');
      expect(pathsIdx, greaterThanOrEqualTo(0));
      expect(ytPathTouchesRegenial(args[pathsIdx + 1]), isFalse);
    });

    test('pasa --js-runtimes deno:<ruta> solo cuando deno existe', () {
      // Nombre y separador segun el SO real: en Linux CI la ruta temporal usa '/'.
      final bool hostWindows = Platform.isWindows;
      final String denoName = hostWindows ? 'deno.exe' : 'deno';
      final File fakeDeno = File('${tempRoot.path}${Platform.pathSeparator}$denoName')
        ..writeAsStringSync('stub');
      final String? resolved = ytResolveDenoExecutable(
        appDataDir: tempRoot.path,
        isWindows: hostWindows,
      );
      expect(resolved, fakeDeno.absolute.path);

      final List<String> withDeno = ytDlpPersonalDownloadArgs(
        output: '${tempRoot.path}/out.m4a',
        url: 'https://youtube.com/watch?v=abc',
        tempDir: tempRoot.path,
        denoPath: resolved,
        edition: AppEdition.personal,
      );
      final int jsIdx = withDeno.indexOf('--js-runtimes');
      expect(jsIdx, greaterThanOrEqualTo(0));
      expect(withDeno[jsIdx + 1], 'deno:${fakeDeno.absolute.path}');

      final String missingDeno = '${tempRoot.path}/no_existe_deno.exe';
      final List<String> withoutDeno = ytDlpPersonalDownloadArgs(
        output: '${tempRoot.path}/out.m4a',
        url: 'https://youtube.com/watch?v=abc',
        tempDir: tempRoot.path,
        denoPath: missingDeno,
        edition: AppEdition.personal,
      );
      expect(withoutDeno, isNot(contains('--js-runtimes')));
    });

    test('cookies: prioriza --cookies si existe; fallback a --cookies-from-browser', () {
      final File cookiesFile = File('${tempRoot.path}/cookies.txt')
        ..writeAsStringSync('# Netscape HTTP Cookie File\n');

      final List<String> withFile = ytDlpPersonalDownloadArgs(
        output: '${tempRoot.path}/out.m4a',
        url: 'https://youtube.com/watch?v=abc',
        tempDir: tempRoot.path,
        cookies: YtCookieConfig(
          cookiesFilePath: cookiesFile.path,
          cookiesFromBrowser: 'chrome',
        ),
        edition: AppEdition.personal,
      );
      final int cIdx = withFile.indexOf('--cookies');
      expect(cIdx, greaterThanOrEqualTo(0));
      expect(withFile[cIdx + 1], cookiesFile.path);
      expect(withFile, isNot(contains('--cookies-from-browser')));

      final List<String> missingFileFallback = ytDlpPersonalDownloadArgs(
        output: '${tempRoot.path}/out.m4a',
        url: 'https://youtube.com/watch?v=abc',
        tempDir: tempRoot.path,
        cookies: YtCookieConfig(
          cookiesFilePath: '${tempRoot.path}/inexistente.txt',
          cookiesFromBrowser: 'edge',
        ),
        edition: AppEdition.personal,
      );
      expect(missingFileFallback, isNot(contains('--cookies')));
      final int bIdx = missingFileFallback.indexOf('--cookies-from-browser');
      expect(bIdx, greaterThanOrEqualTo(0));
      expect(missingFileFallback[bIdx + 1], 'edge');
    });

    test('chmod 0755 se invoca en Unix y se omite en Windows', () async {
      final List<List<String>> calls = <List<String>>[];
      final bool okUnix = await ytEnsureExecutablePermissions(
        '/tmp/deno',
        isUnix: true,
        runProcess: (String exe, List<String> args) async {
          calls.add(<String>[exe, ...args]);
          return ProcessResult(0, 0, '', '');
        },
      );
      expect(okUnix, isTrue);
      expect(calls, <List<String>>[
        <String>['chmod', '0755', '/tmp/deno'],
      ]);

      final bool okWin = await ytEnsureExecutablePermissions(
        r'C:\tmp\deno.exe',
        isUnix: false,
        runProcess: (String exe, List<String> args) async {
          calls.add(<String>[exe, ...args]);
          return ProcessResult(0, 0, '', '');
        },
      );
      expect(okWin, isTrue);
      expect(calls.length, 1);
    });
  });

  group('(b) Parseo de after_move:filepath desde stdout con ruido', () {
    test('extrae ruta final ignorando ruido previo y posterior y lee ABR', () {
      final File target = File('${tempRoot.path}/raw_xyz.m4a')
        ..writeAsStringSync('audio');

      final String noisyStdout = [
        '[youtube] Extracting URL: https://youtube.com/watch?v=xyz',
        'WARNING: [youtube] Some minor extractor warning',
        '[download] Destination: ${tempRoot.path}/raw_xyz.m4a',
        '[download] 100% of 3.45MiB in 00:01',
        '128.45',
        target.path,
        '[info] Post-processing finished',
        'Deleting original file (pass -k to keep)',
      ].join('\n');

      final String? parsed = ytParseAfterMoveFilepath(
        noisyStdout,
        fileExists: (String p) => File(p).existsSync(),
      );
      expect(parsed, target.path);
      expect(ytParseAbrFromStdout(noisyStdout), 128);
    });

    test('devuelve null cuando stdout solo contiene ruido sin ruta', () {
      const String onlyNoise = '''
[youtube] Extracting URL
WARNING: format fallback
192
''';
      expect(ytParseAfterMoveFilepath(onlyNoise), isNull);
      expect(ytParseAbrFromStdout(onlyNoise), 192);
    });
  });

  group('(c) Deteccion de 429 / bot-check en stderr y backoff exponencial', () {
    test('detecta HTTP 429 / Too Many Requests con mensaje claro en espanol', () {
      final YtStderrDiagnosis d1 = ytDiagnoseStderr(
        'ERROR: unable to download video data: HTTP Error 429: Too Many Requests',
      );
      expect(d1.kind, YtStderrFailureKind.rateLimit429);
      expect(d1.retryable, isTrue);
      expect(d1.userMessage.toLowerCase(), contains('cookies.txt'));
      expect(d1.userMessage.toLowerCase(), contains('pausa'));

      final YtStderrDiagnosis d2 = ytDiagnoseStderr(
        'yt-dlp: Too Many Requests from this IP',
      );
      expect(d2.kind, YtStderrFailureKind.rateLimit429);
    });

    test('detecta verificacion anti-bot con mensaje claro en espanol', () {
      final YtStderrDiagnosis d1 = ytDiagnoseStderr(
        "ERROR: [youtube] abc: Sign in to confirm you're not a bot. Use --cookies",
      );
      expect(d1.kind, YtStderrFailureKind.botCheck);
      expect(d1.retryable, isFalse);
      expect(d1.userMessage.toLowerCase(), contains('cookies.txt'));

      final YtStderrDiagnosis d2 = ytDiagnoseStderr(
        'ERROR: Please confirm you’re not a bot before continuing',
      );
      expect(d2.kind, YtStderrFailureKind.botCheck);
    });

    test('calcula backoff exponencial acotado sin overflow', () {
      const Duration base = Duration(seconds: 5);
      const Duration cap = Duration(seconds: 60);
      expect(ytComputeBackoffDelay(0, baseDelay: base, maxDelay: cap), const Duration(seconds: 5));
      expect(ytComputeBackoffDelay(1, baseDelay: base, maxDelay: cap), const Duration(seconds: 10));
      expect(ytComputeBackoffDelay(2, baseDelay: base, maxDelay: cap), const Duration(seconds: 20));
      expect(ytComputeBackoffDelay(3, baseDelay: base, maxDelay: cap), const Duration(seconds: 40));
      expect(ytComputeBackoffDelay(4, baseDelay: base, maxDelay: cap), const Duration(seconds: 60));
      expect(ytComputeBackoffDelay(30, baseDelay: base, maxDelay: cap), const Duration(seconds: 60));
    });
  });

  group('(d) Cancelacion limpia y timeout sobre proceso simulado', () {
    test('cancelToken invoca process.kill() y libera sin colgarse', () async {
      final _StubProcessHandle stub = _StubProcessHandle();
      final YtCancelToken token = YtCancelToken();

      final Future<YtManagedProcessResult> fut = ytRunManagedProcess(
        startProcess: () async => stub,
        timeout: const Duration(seconds: 10),
        cancelToken: token,
      );

      await Future<void>.delayed(const Duration(milliseconds: 20));
      token.cancel();

      await expectLater(fut, throwsA(isA<YtProcessCancelledException>()));
      expect(stub.killed, isTrue);
    });

    test('timeout explicito invoca process.kill() y lanza YtProcessTimeoutException', () async {
      final _StubProcessHandle stub = _StubProcessHandle();

      final Future<YtManagedProcessResult> fut = ytRunManagedProcess(
        startProcess: () async => stub,
        timeout: const Duration(milliseconds: 40),
      );

      await expectLater(fut, throwsA(isA<YtProcessTimeoutException>()));
      expect(stub.killed, isTrue);
    });

    test('proceso normal devuelve stdout, stderr y exitCode', () async {
      final _StubProcessHandle stub = _StubProcessHandle();
      final Future<YtManagedProcessResult> fut = ytRunManagedProcess(
        startProcess: () async => stub,
        timeout: const Duration(seconds: 5),
      );

      stub.emitStdout('128\n/tmp/song.m4a\n');
      stub.emitStderr('WARNING: minor\n');
      stub.finish(0);

      final YtManagedProcessResult res = await fut;
      expect(res.exitCode, 0);
      expect(res.stdout, contains('/tmp/song.m4a'));
      expect(res.stderr, contains('WARNING: minor'));
      expect(stub.killed, isFalse);
    });

    test('no trunca stdout si exitCode completa antes del ultimo chunk', () async {
      final _StubProcessHandle stub = _StubProcessHandle();
      final Future<YtManagedProcessResult> fut = ytRunManagedProcess(
        startProcess: () async => stub,
        timeout: const Duration(seconds: 5),
      );

      stub.emitStdout('[download] 100%\n');
      stub.completeExit(0);
      await Future<void>.delayed(const Duration(milliseconds: 15));
      stub.emitStdout('C:\\Temp\\gatomix_yt\\after_move_song.m4a\n');
      stub.emitStderr('late stderr\n');
      stub.closeStreams();

      final YtManagedProcessResult res = await fut;
      expect(res.exitCode, 0);
      expect(res.stdout, contains('after_move_song.m4a'));
      expect(res.stderr, contains('late stderr'));
      expect(stub.killed, isFalse);
    });
  });

  group('(e) Compuerta AppEdition.store intacta', () {
    test('store bloquea construccion de args de descarga y vista previa', () {
      expect(ytPersonalHardeningAllowed(AppEdition.store), isFalse);
      expect(ytPersonalHardeningAllowed(AppEdition.personal), isTrue);

      expect(
        () => ytDlpPersonalDownloadArgs(
          output: '${tempRoot.path}/x.m4a',
          url: 'https://youtube.com/watch?v=abc',
          tempDir: tempRoot.path,
          edition: AppEdition.store,
        ),
        throwsA(isA<UnsupportedError>()),
      );

      expect(
        () => ytDlpPersonalPreviewArgs(
          url: 'https://youtube.com/watch?v=abc',
          edition: AppEdition.store,
        ),
        throwsA(isA<UnsupportedError>()),
      );
    });
  });

  group('(f) ID3 personal: artista/titulo y etiquetado antes de instalar', () {
    test('separador "Artista - Titulo"', () {
      final YtId3Names n = ytExtractId3ArtistTitle('artista demo - titulo demo');
      expect(n.artist, 'Artista Demo');
      expect(n.title, 'Titulo Demo');
      expect(n.fileStem, 'Artista Demo - Titulo Demo');
    });

    test('colaboraciones quedan dentro del artista', () {
      final YtId3Names a = ytExtractId3ArtistTitle(
        'Shakira ft. Maluma - Chantaje (Official Video)',
      );
      expect(a.artist, 'Shakira Ft. Maluma');
      expect(a.title, 'Chantaje (official Video)');

      final YtId3Names b = ytExtractId3ArtistTitle('Wisin & Yandel x Romeo - Algo');
      expect(b.artist, 'Wisin & Yandel X Romeo');
      expect(b.title, 'Algo');

      final YtId3Names c = ytExtractId3ArtistTitle('A - B - C');
      expect(c.artist, 'A');
      expect(c.title, 'B - C');
    });

    test('titulo sin guion: artista Unknown y sin extension', () {
      final YtId3Names n = ytExtractId3ArtistTitle('  solo   un titulo.mp3 ');
      expect(n.artist, 'Unknown');
      expect(n.title, 'Solo Un Titulo');
      expect(n.fileStem, 'Solo Un Titulo');
    });

    test('personal: renombra el temporal al nombre limpio, etiqueta y sigue renombre de Rust', () async {
      final Directory d = Directory(
        '${tempRoot.path}${Platform.pathSeparator}id3_ok',
      )..createSync(recursive: true);
      final String sep = Platform.pathSeparator;
      final String temp = '${d.path}${sep}Video Stem.abc123.mp3';
      File(temp).writeAsBytesSync(<int>[0xFF, 0xFB, 0x90, 0x00]);
      String? seen;
      final String out = await ytTagPersonalMp3BeforeInstall(
        tempMp3Path: temp,
        cleanName: 'Artista - Titulo',
        edition: AppEdition.personal,
        processMetadata: (String p) async {
          seen = p;
          // Simula el renombre interno de process_metadata (title case igual aqui).
          final String renamed = '${d.path}${sep}Artista - Titulo.mp3';
          return <String>[renamed.split(sep).last, 'Artista', 'Titulo'];
        },
      );
      expect(seen, '${d.path}${sep}Artista - Titulo.mp3');
      expect(out, '${d.path}${sep}Artista - Titulo.mp3');
      expect(File(out).existsSync(), isTrue);
      expect(File(temp).existsSync(), isFalse);
    });

    test('error de etiquetado no lanza y conserva el MP3', () async {
      final Directory d = Directory(
        '${tempRoot.path}${Platform.pathSeparator}id3_err',
      )..createSync(recursive: true);
      final String sep = Platform.pathSeparator;
      final String temp = '${d.path}${sep}Stem.xyz.mp3';
      File(temp).writeAsBytesSync(<int>[0xFF, 0xFB]);
      final String out = await ytTagPersonalMp3BeforeInstall(
        tempMp3Path: temp,
        cleanName: 'Artista - Titulo',
        edition: AppEdition.personal,
        processMetadata: (String p) async => throw Exception('id3 roto'),
      );
      expect(File(out).existsSync(), isTrue);
    });

    test('store: no llama a processMetadata ni toca el archivo', () async {
      final Directory d = Directory(
        '${tempRoot.path}${Platform.pathSeparator}id3_store',
      )..createSync(recursive: true);
      final String sep = Platform.pathSeparator;
      final String temp = '${d.path}${sep}Stem.store.mp3';
      File(temp).writeAsBytesSync(<int>[1, 2, 3]);
      bool called = false;
      final String out = await ytTagPersonalMp3BeforeInstall(
        tempMp3Path: temp,
        cleanName: 'Artista - Titulo',
        edition: AppEdition.store,
        processMetadata: (String p) async {
          called = true;
          return <String>[];
        },
      );
      expect(called, isFalse);
      expect(out, temp);
      expect(File(temp).existsSync(), isTrue);
      expect(
        File('${d.path}${sep}Artista - Titulo.mp3').existsSync(),
        isFalse,
      );
    });

    test('ruta dentro de ReGenial: no etiqueta', () async {
      bool called = false;
      const String regenial = 'C:\\Users\\ASUS\\Music\\ReGenial\\x.mp3';
      final String out = await ytTagPersonalMp3BeforeInstall(
        tempMp3Path: regenial,
        cleanName: 'Artista - Titulo',
        edition: AppEdition.personal,
        processMetadata: (String p) async {
          called = true;
          return <String>[];
        },
      );
      expect(called, isFalse);
      expect(out, regenial);
    });
  });

}
