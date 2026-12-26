// DIF-92 (item 8b): letras proactivas. Trabajador con un programa FALSO (el
// real tarda ~7 min por cancion y se midio aparte, con 1 cancion): orden de
// la cola, candado y latido, "lo hecho no se repite", reintentos, tope por
// vuelta, nunca _K, nunca red, solo Windows/macOS. Mas el control real
// (interruptor LETRAS de la hoja Modo DJ) con la cola real de Live DJ: la
// letra generada llega al lector de letras de la app.
import 'dart:async';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:gatomix/core/dj_lyrics.dart';
import 'package:gatomix/core/library_guard.dart';
import 'package:gatomix/core/lyrics/lyrics_prefetch_worker.dart';
import 'package:gatomix/core/lyrics/lyrics_program_runner.dart';
import 'package:gatomix/core/platform/platform_registry.dart';
import 'package:gatomix/features/dj/lyrics/proactive_lyrics_provider.dart';
import 'package:gatomix/providers/dj_ui_provider.dart';
import 'package:gatomix/providers/livedj_provider.dart';
import 'package:gatomix/providers/theme_provider.dart';
import 'package:gatomix/ui/workspaces/livedj_dj_sheet.dart';

final String _s = Platform.pathSeparator;

/// Programa falso: anota el orden, puede esperar y deja un .lrc de verdad.
class _Fake implements LyricsProgram {
  _Fake(this.outDir);
  final String outDir;
  final List<String> calls = <String>[];
  final Map<String, LyricsOutcome> outcomes = <String, LyricsOutcome>{};
  Future<void> Function(String mp3)? hook;
  int cancels = 0;

  @override
  Future<LyricsProgramResult> run(
    String mp3, {
    required Duration timeout,
  }) async {
    calls.add(mp3);
    await hook?.call(mp3);
    final LyricsOutcome o = outcomes[mp3] ?? LyricsOutcome.ok;
    if (o != LyricsOutcome.ok) return LyricsProgramResult(o, seconds: 1);
    final String name = mp3.split(RegExp(r'[\\/]')).last;
    final String lrc =
        '$outDir$_s${name.substring(0, name.lastIndexOf('.'))}.lrc';
    File(lrc)
      ..parent.createSync(recursive: true)
      ..writeAsStringSync('[00:01.00]hola desde la prueba\n');
    return LyricsProgramResult(o, lrcPath: lrc, seconds: 1);
  }

  @override
  void cancel() => cancels++;
}

class _NoNet extends HttpOverrides {
  int opened = 0;
  @override
  HttpClient createHttpClient(SecurityContext? context) {
    opened++;
    throw StateError('sin red: el trabajador de letras no abre conexiones');
  }
}

void main() {
  late Directory tmp;
  late String outDir;
  late String music;
  late _Fake program;
  late List<String> queue;

  String mp3(String n) => '$music$_s$n.mp3';

  LyricsPrefetchWorker worker({
    TargetOs os = TargetOs.windows,
    int maxPerRun = 3,
    int maxAttempts = 2,
    Duration beat = const Duration(seconds: 60),
    LyricsPlaceFn? place,
    LyricsProgram? prog,
  }) => LyricsPrefetchWorker(
    os: os,
    upcoming: () => queue,
    program: prog ?? program,
    hasLrc: (String p) => File(lyricsLrcPathOf(p)).existsSync(),
    place:
        place ??
        (String lrc, String p) async {
          File(
            lyricsLrcPathOf(p),
          ).writeAsStringSync(File(lrc).readAsStringSync());
          return true;
        },
    statePath: '${tmp.path}${_s}estado.json',
    lockPath: '${tmp.path}${_s}letras.lock',
    maxPerRun: maxPerRun,
    maxAttempts: maxAttempts,
    heartbeatEvery: beat,
  );

  setUp(() {
    tmp = Directory.systemTemp.createTempSync('gmx_letras_pro_');
    outDir = '${tmp.path}${_s}salida';
    music = '${tmp.path}${_s}musica';
    Directory(music).createSync(recursive: true);
    program = _Fake(outDir);
    queue = <String>[];
  });

  tearDown(() {
    debugLibraryCacheRoot = null;
    PlatformRegistry.debugReset();
    try {
      tmp.deleteSync(recursive: true);
    } catch (_) {}
  });

  group('trabajador', () {
    test(
      'cola [A sin letra, B con letra, C sin letra]: A y luego C, salta B',
      () async {
        queue = <String>[mp3('A'), mp3('B'), mp3('C')];
        File(lyricsLrcPathOf(mp3('B'))).writeAsStringSync('[00:01.00]ya hay\n');
        final LyricsRunSummary r = await worker().runOnce();
        expect(program.calls, <String>[mp3('A'), mp3('C')]);
        expect(r.status, LyricsRunStatus.done);
        expect(File(lyricsLrcPathOf(mp3('A'))).existsSync(), isTrue);
        expect(File(lyricsLrcPathOf(mp3('C'))).existsSync(), isTrue);
      },
    );

    test('un segundo trabajador con el candado tomado sale busy', () async {
      queue = <String>[mp3('A')];
      File('${tmp.path}${_s}letras.lock').writeAsStringSync('1|0');
      final LyricsRunSummary r = await worker().runOnce();
      expect(r.status, LyricsRunStatus.busy);
      expect(program.calls, isEmpty);
    });

    test('si el dueno murio, el candado vence a los 5 min', () async {
      queue = <String>[mp3('A')];
      final File lock = File('${tmp.path}${_s}letras.lock')
        ..writeAsStringSync('1|0');
      lock.setLastModifiedSync(
        DateTime.now().subtract(const Duration(minutes: 6)),
      );
      final LyricsRunSummary r = await worker().runOnce();
      expect(r.status, LyricsRunStatus.done);
      expect(program.calls, <String>[mp3('A')]);
      expect(lock.existsSync(), isFalse, reason: 'debe soltar el candado');
    });

    test('el latido se renueva MIENTRAS corre el programa (una cancion tarda '
        'mas que el vencimiento)', () async {
      queue = <String>[mp3('A')];
      final File lock = File('${tmp.path}${_s}letras.lock');
      DateTime? first;
      DateTime? later;
      program.hook = (String _) async {
        lock.setLastModifiedSync(
          DateTime.now().subtract(const Duration(minutes: 4)),
        );
        first = lock.statSync().modified;
        await Future<void>.delayed(const Duration(milliseconds: 450));
        later = lock.statSync().modified;
      };
      await worker(beat: const Duration(milliseconds: 100)).runOnce();
      expect(first, isNotNull);
      expect(
        later!.isAfter(first!.add(const Duration(minutes: 3))),
        isTrue,
        reason: 'el candado no se renovo a mitad de la cancion',
      );
    });

    test(
      'lo hecho nunca se repite (estado persistente, otro trabajador)',
      () async {
        queue = <String>[mp3('A'), mp3('B')];
        await worker().runOnce();
        expect(program.calls.length, 2);
        // Se borra la letra de A: el estado igual dice "hecha".
        File(lyricsLrcPathOf(mp3('A'))).deleteSync();
        program.calls.clear();
        final LyricsRunSummary r = await worker().runOnce(); // "reinicio"
        expect(program.calls, isEmpty);
        expect(r.status, LyricsRunStatus.idle);
      },
    );

    test('un error se reintenta hasta maxAttempts y luego se deja', () async {
      queue = <String>[mp3('A')];
      program.outcomes[mp3('A')] = LyricsOutcome.error;
      final LyricsPrefetchWorker w = worker();
      await w.runOnce();
      await w.runOnce();
      await w.runOnce();
      expect(program.calls.length, 2, reason: 'maxAttempts = 2');
      expect(w.audit().failed, 1);
    });

    test('REVISAR no se coloca ni se repite', () async {
      queue = <String>[mp3('A')];
      program.outcomes[mp3('A')] = LyricsOutcome.revisar;
      final LyricsPrefetchWorker w = worker();
      await w.runOnce();
      await w.runOnce();
      expect(program.calls.length, 1);
      expect(File(lyricsLrcPathOf(mp3('A'))).existsSync(), isFalse);
      expect(w.audit().done, 1);
    });

    test('si no puede colocar la letra cuenta como error', () async {
      queue = <String>[mp3('A')];
      final LyricsPrefetchWorker w = worker(
        place: (String a, String b) async => false,
      );
      await w.runOnce();
      expect(w.audit().pending, 1, reason: 'queda para reintentar');
    });

    test('tope por vuelta (freno 1): nunca mas de maxPerRun', () async {
      queue = <String>[for (final String n in 'ABCDEF'.split('')) mp3(n)];
      final LyricsRunSummary r = await worker(maxPerRun: 2).runOnce();
      expect(r.status, LyricsRunStatus.limitReached);
      expect(program.calls.length, 2);
    });

    test('audit() es de solo lectura (ni estado ni candado)', () async {
      queue = <String>[mp3('A'), mp3('B')];
      final LyricsPrefetchAudit a = worker().audit();
      expect(a.inQueue, 2);
      expect(a.pending, 2);
      expect(File('${tmp.path}${_s}estado.json').existsSync(), isFalse);
      expect(File('${tmp.path}${_s}letras.lock').existsSync(), isFalse);
    });

    test(
      'una cancion nueva al frente se toma antes que las de atras',
      () async {
        queue = <String>[mp3('A'), mp3('B'), mp3('C')];
        program.hook = (String p) async {
          if (p == mp3('A')) queue = <String>[mp3('N'), ...queue];
        };
        await worker(maxPerRun: 3).runOnce();
        expect(program.calls.take(2).toList(), <String>[mp3('A'), mp3('N')]);
      },
    );

    test('mira solo las que siguen (lookahead), no toda la cola', () async {
      queue = <String>[for (int i = 0; i < 30; i++) mp3('T$i')];
      final LyricsPrefetchWorker w = worker();
      expect(w.audit().inQueue, w.lookahead + 1);
    });
  });

  group('sin red y sin karaoke', () {
    test('nunca abre una conexion HTTP', () async {
      final _NoNet net = _NoNet();
      await HttpOverrides.runZoned(() async {
        queue = <String>[mp3('A'), mp3('B')];
        await worker().runOnce();
      }, createHttpClient: net.createHttpClient);
      expect(net.opened, 0);
      expect(program.calls.length, 2);
    });

    test('nunca procesa un karaoke _K', () async {
      queue = <String>[mp3('Cancion_K'), mp3('Otra_k'), mp3('A')];
      await worker().runOnce();
      expect(program.calls, <String>[mp3('A')]);
    });

    test('solo audio .mp3', () async {
      queue = <String>['$music${_s}x.webm', '$music${_s}y.flac', mp3('A')];
      await worker().runOnce();
      expect(program.calls, <String>[mp3('A')]);
    });
  });

  group('plataformas', () {
    test('Android, iPhone y Linux NO generan', () async {
      queue = <String>[mp3('A')];
      for (final TargetOs os in <TargetOs>[
        TargetOs.android,
        TargetOs.ios,
        TargetOs.linux,
      ]) {
        expect(lyricsPrefetchEnabledOn(os), isFalse, reason: os.name);
        final LyricsRunSummary r = await worker(os: os).runOnce();
        expect(r.status, LyricsRunStatus.disabled, reason: os.name);
      }
      expect(program.calls, isEmpty);
    });

    test('Windows y macOS si generan', () async {
      queue = <String>[mp3('A')];
      expect(lyricsPrefetchEnabledOn(TargetOs.windows), isTrue);
      expect(lyricsPrefetchEnabledOn(TargetOs.macos), isTrue);
      final LyricsRunSummary r = await worker(os: TargetOs.macos).runOnce();
      expect(r.status, LyricsRunStatus.done);
    });

    test('stop() corta el programa que esta corriendo', () async {
      queue = <String>[mp3('A')];
      final LyricsPrefetchWorker w = worker();
      final Completer<void> inside = Completer<void>();
      program.hook = (String _) async {
        inside.complete();
        await Future<void>.delayed(const Duration(milliseconds: 100));
      };
      final Future<LyricsRunSummary> run = w.runOnce();
      await inside.future;
      w.stop();
      final LyricsRunSummary r = await run;
      expect(program.cancels, 1);
      expect(r.status, LyricsRunStatus.stopped);
      expect(File('${tmp.path}${_s}letras.lock').existsSync(), isFalse);
    });
  });

  group('programa oficial (proceso externo, python de prueba)', () {
    // Un "gatomix_letras.py" falso con el mismo contrato: sale con 0 y deja
    // el resultado en estado.json y el .lrc en --salida.
    final String? py = () {
      for (final String c in <String>['python', 'python3']) {
        try {
          if (Process.runSync(c, <String>['--version']).exitCode == 0) return c;
        } catch (_) {}
      }
      return null;
    }();

    String fakeScript(String mode) =>
        '''
import argparse, json, os, sys, time
ap = argparse.ArgumentParser()
ap.add_argument("--archivo"); ap.add_argument("--salida"); ap.add_argument("--estado")
ap.add_argument("--hilos"); ap.add_argument("--baja", action="store_true")
a = ap.parse_args()
os.makedirs(a.salida, exist_ok=True)
open(os.path.join(os.path.dirname(a.estado), "ARGS.txt"), "w").write(" ".join(sys.argv[1:]))
mode = "$mode"
if mode == "dormir":
    time.sleep(30)
est = {"canciones": {os.path.abspath(a.archivo): {"estado": mode}}}
stem = os.path.splitext(os.path.basename(a.archivo))[0]
if mode in ("ok", "revisar"):
    open(os.path.join(a.salida, stem + ".lrc"), "w", encoding="utf-8").write("[00:01.00]hola\\n")
json.dump(est, open(a.estado, "w"))
''';

    for (final (String, LyricsOutcome) c in <(String, LyricsOutcome)>[
      ('ok', LyricsOutcome.ok),
      ('revisar', LyricsOutcome.revisar),
      ('error', LyricsOutcome.error),
    ]) {
      test(
        'estado "${c.$1}" -> ${c.$2.name}, con --baja y sin karaoke',
        () async {
          final String script = '${tmp.path}${_s}gatomix_letras.py';
          File(script).writeAsStringSync(fakeScript(c.$1));
          final OfficialLyricsProgram p = OfficialLyricsProgram(
            python: py!,
            script: script,
            outDir: outDir,
          );
          final LyricsProgramResult r = await p.run(
            mp3('Una cancion'),
            timeout: const Duration(seconds: 20),
          );
          expect(r.outcome, c.$2);
          if (c.$2 == LyricsOutcome.ok) {
            expect(File(r.lrcPath!).existsSync(), isTrue);
          }
          final String args = File('$outDir${_s}ARGS.txt').readAsStringSync();
          expect(args, contains('--baja'), reason: 'prioridad baja');
          expect(args, contains('--archivo'));
          // El '_K' se busca solo en el nombre de la cancion (--archivo):
          // la carpeta temporal aleatoria puede traer '_K' en la ruta.
          final List<String> argv = args.trim().split(' ');
          final int ai = argv.indexOf('--archivo');
          expect(ai, greaterThanOrEqualTo(0));
          final String song = argv[ai + 1].split(RegExp(r'[\\/]')).last;
          expect(song, isNot(contains('_K')));
          // Un karaoke ni se lanza.
          final LyricsProgramResult k = await p.run(
            mp3('Una cancion_K'),
            timeout: const Duration(seconds: 5),
          );
          expect(k.outcome, LyricsOutcome.error);
        },
        skip: py == null ? 'no hay python en esta maquina' : false,
      );
    }

    test('si pasa del tiempo, mata el proceso y es error', () async {
      final String script = '${tmp.path}${_s}gatomix_letras.py';
      File(script).writeAsStringSync(fakeScript('dormir'));
      final OfficialLyricsProgram p = OfficialLyricsProgram(
        python: py!,
        script: script,
        outDir: outDir,
      );
      final Stopwatch sw = Stopwatch()..start();
      final LyricsProgramResult r = await p.run(
        mp3('X'),
        timeout: const Duration(seconds: 2),
      );
      expect(r.outcome, LyricsOutcome.error);
      expect(sw.elapsed, lessThan(const Duration(seconds: 15)));
    }, skip: py == null ? 'no hay python en esta maquina' : false);

    test('sin el programa instalado no hace nada (macOS sin programa)', () {
      expect(
        OfficialLyricsProgram.discover(
          TargetOs.macos,
          dir: '${tmp.path}${_s}no_existe',
        ),
        isNull,
      );
      expect(OfficialLyricsProgram.discover(TargetOs.android), isNull);
      expect(OfficialLyricsProgram.discover(TargetOs.ios), isNull);
    });
  });

  group('control real: interruptor LETRAS de la hoja Modo DJ', () {
    late String uiPath;
    late _Fake fake;

    setUp(() {
      uiPath = '${tmp.path}${_s}DjPlaylists$_s$kDjUiFileName';
      debugDjUiPath = uiPath;
      DjUiNotifier.debugResetColdStart();
      debugLibraryCacheRoot = '${tmp.path}${_s}cache';
      fake = _Fake(outDir);
    });
    tearDown(() => debugDjUiPath = null);

    Future<void> pumpPanel(WidgetTester t, TargetOs os) async {
      PlatformRegistry.debugForce(os);
      final String now = mp3('Suena');
      await t.pumpWidget(
        ProviderScope(
          overrides: [
            lyricsProgramProvider.overrideWithValue(fake),
            liveDjProvider.overrideWith(
              () => _Live(
                LiveDjState(
                  currentTrackPath: now,
                  isPlaying: true,
                  queue: <File>[File(mp3('Sigue1')), File(mp3('Sigue2'))],
                ),
              ),
            ),
          ],
          child: MaterialApp(
            theme: GatoMixTheme.darkTheme,
            home: const Scaffold(body: Consumer(builder: _watchWorker)),
          ),
        ),
      );
      await t.pump();
    }

    testWidgets('Windows: apagado por defecto; el interruptor lo enciende, '
        'genera de las que siguen y la letra llega al lector de la app', (
      WidgetTester t,
    ) async {
      await pumpPanel(t, TargetOs.windows);
      final Finder sw = find.byKey(const Key('dj-proactive-lyrics-switch'));
      expect(sw, findsOneWidget);
      expect(t.widget<Switch>(sw).value, isFalse);
      await t.pump(const Duration(milliseconds: 200));
      expect(fake.calls, isEmpty, reason: 'apagado: no debe generar nada');

      await t.ensureVisible(sw);
      await t.tap(sw);
      await t.pump();
      for (int i = 0; i < 40 && fake.calls.length < 3; i++) {
        await t.runAsync(
          () => Future<void>.delayed(const Duration(milliseconds: 50)),
        );
        await t.pump();
      }
      expect(fake.calls, <String>[
        mp3('Suena'),
        mp3('Sigue1'),
        mp3('Sigue2'),
      ], reason: 'la que suena y las que siguen, en orden');
      final ProviderContainer c = ProviderScope.containerOf(
        t.element(find.byType(Consumer)),
      );
      expect(c.read(djUiProvider).proactiveLyrics, isTrue);
      expect(readDjUi(uiPath).proactiveLyrics, isTrue);
      // La letra generada la lee el lector real de letras de la app.
      final List<DjLyricLine> got =
          await t.runAsync(() => loadDjLyrics(mp3('Sigue1')))
              as List<DjLyricLine>;
      expect(got.single.text, 'hola desde la prueba');

      // Se apaga con el mismo control y corta el trabajador.
      await t.tap(sw);
      await t.pump();
      expect(fake.cancels, greaterThanOrEqualTo(1));
      await t.pumpWidget(const SizedBox());
      await t.pump(const Duration(seconds: 61));
    });

    for (final TargetOs os in <TargetOs>[TargetOs.android, TargetOs.ios]) {
      testWidgets('${os.name}: no hay interruptor y no se genera nada', (
        WidgetTester t,
      ) async {
        await pumpPanel(t, os);
        expect(
          find.byKey(const Key('dj-proactive-lyrics-switch')),
          findsNothing,
        );
        // Aunque el ajuste viniera encendido de un archivo, no arranca.
        final ProviderContainer c = ProviderScope.containerOf(
          t.element(find.byType(Consumer)),
        );
        c.read(djUiProvider.notifier).setProactiveLyrics(true);
        await t.pump(const Duration(milliseconds: 300));
        expect(fake.calls, isEmpty);
        await t.pumpWidget(const SizedBox());
        await t.pump(const Duration(seconds: 61));
      });
    }

    testWidgets('macOS: tiene el interruptor (genera si hay programa)', (
      WidgetTester t,
    ) async {
      await pumpPanel(t, TargetOs.macos);
      expect(
        find.byKey(const Key('dj-proactive-lyrics-switch')),
        findsOneWidget,
      );
      await t.pumpWidget(const SizedBox());
      await t.pump(const Duration(seconds: 61));
    });
  });
}

Widget _watchWorker(BuildContext context, WidgetRef ref, Widget? _) {
  ref.watch(proactiveLyricsProvider);
  return const SingleChildScrollView(child: LiveDjModeDjPanel());
}

class _Live extends LiveDjNotifier {
  _Live(this.seed);
  final LiveDjState seed;
  @override
  LiveDjState build() => seed;
}
