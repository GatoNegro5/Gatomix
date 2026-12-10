// DIF-81 (Gabriel pt702u): el telefono analiza en segundo plano el puntaje
// bailable de toda la carpeta Musica, solo cargando y sin musica sonando,
// reanudable y con las nuevas que van llegando. Fiesta lo encuentra hecho:
// nada queda "sin analizar" y lo que no pasa queda fuera desde el inicio
// (solo de la cola de Fiesta; el archivo no se toca). Sin Rust ni audio:
// analisis falso por ruta (debugFiestaAnalyze) y carpetas en %TEMP%.
import 'dart:io';
import 'dart:math' as math;
import 'dart:typed_data';

import 'package:flutter/widgets.dart' show AppLifecycleState;
import 'package:flutter_test/flutter_test.dart';
import 'package:gatomix/core/bailable/bailable_list.dart';
import 'package:gatomix/core/fiesta_dance.dart';
import 'package:gatomix/core/fiesta_dance_store.dart';
import 'package:gatomix/core/library_guard.dart';
import 'package:gatomix/features/fiesta/prefetch/fiesta_prefetch_worker.dart';

final String _s = Platform.pathSeparator;

const FiestaPrefetchHealth _plugged = FiestaPrefetchHealth(
  battery: 60,
  charging: true,
);
const FiestaPrefetchHealth _unplugged = FiestaPrefetchHealth(
  battery: 90,
  charging: false,
);

/// Bombo cada 0.5 s (120 BPM) con ruido: PCM sintetico s16le mono.
Uint8List _beat(int secs, {bool kick = true}) {
  const int r = kDancePcmRate;
  final math.Random rnd = math.Random(3);
  final ByteData b = ByteData(secs * r * 2);
  for (int i = 0; i < secs * r; i++) {
    final double t = i / r;
    final double ph = t % 0.5;
    double v =
        0.05 * (rnd.nextDouble() - 0.5) + 0.1 * math.sin(2 * math.pi * 220 * t);
    if (kick && ph < 0.08) {
      v += 0.8 * math.exp(-ph * 40) * math.sin(2 * math.pi * 60 * t);
    }
    b.setInt16(2 * i, (v.clamp(-1.0, 1.0) * 32000).round(), Endian.little);
  }
  return b.buffer.asUint8List();
}

void main() {
  late Directory tmp;
  late String music;
  late List<String> analyzed;

  File song(String rel, {int bytes = 64}) {
    final File f = File('$music$_s${rel.replaceAll('/', _s)}')
      ..createSync(recursive: true)
      ..writeAsBytesSync(List<int>.filled(bytes, 1));
    return f;
  }

  FiestaPrefetchWorker worker({FiestaPrefetchHealth Function()? health}) =>
      FiestaPrefetchWorker(
        roots: () => <String>[music],
        health: () async => (health ?? () => _plugged)(),
        gapCharging: Duration.zero,
        gapBattery: Duration.zero,
      );

  /// Olvida lo analizado (memoria y archivo del espejo).
  void forgetAnalysis() {
    FiestaFeatureCache.debugReset();
    for (final File f in <File>[
      File(fiestaFeatsPath()),
      File('$music$_s$kBailableFileName'),
    ]) {
      if (f.existsSync()) f.deleteSync();
    }
    final Directory cache = Directory(libraryCacheRoot());
    if (cache.existsSync()) {
      for (final FileSystemEntity e in cache.listSync()) {
        if (e is File && e.path.contains('fiesta_bailable_master')) {
          e.deleteSync();
        }
      }
    }
  }

  setUp(() {
    tmp = Directory.systemTemp.createTempSync('gmxdif81_');
    music = '${tmp.path}${_s}Music';
    Directory(music).createSync(recursive: true);
    debugLibraryCacheRoot = '${tmp.path}${_s}folder_cache';
    debugLibraryRoots = <String>[music];
    FiestaFeatureCache.debugReset();
    analyzed = <String>[];
    // Probabilidad falsa por nombre: "Lenta" no pasa, "Roto" no decodifica.
    debugFiestaAnalyze = (String p) async {
      analyzed.add(p);
      if (p.contains('Roto')) return null;
      return p.contains('Lenta') ? 0.20 : 0.92;
    };
  });
  tearDown(() {
    debugFiestaAnalyze = null;
    debugLibraryCacheRoot = null;
    debugLibraryRoots = null;
    FiestaFeatureCache.debugReset();
    try {
      tmp.deleteSync(recursive: true);
    } catch (_) {}
  });

  test(
    'pendientes: solo audio sin analizar, sin _K, ocultas ni Laboratorio',
    () {
      song('Salsa/A.mp3');
      song('Salsa/B.m4a');
      song('Salsa/B_K.mp3');
      song('Salsa/portada.jpg');
      song('Salsa/A.lrc');
      song('.ocultas/C.mp3');
      song('Laboratorio/prueba/D.mp3');
      final List<String> p = worker().pending();
      expect(p.map((String x) => x.split(_s).last).toList(), <String>[
        'A.mp3',
        'B.m4a',
      ]);
    },
  );

  test('t704u: analiza con la musica sonando, sin cargador y con bateria >= '
      '20 % (ya no exige cargador ni silencio)', () async {
    song('Salsa/A.mp3');
    song('Salsa/B.mp3');
    // El worker ya no consulta el reproductor: suene lo que suene analiza.
    final FiestaPrefetchReport r1 = await worker(
      health: () => _unplugged,
    ).runBatch();
    expect(r1.pausedBy, FiestaPrefetchPause.none);
    expect(r1.analyzed, 2);
    expect(analyzed, hasLength(2));
    // Justo en 20 % sin cargador todavia sigue.
    forgetAnalysis();
    final FiestaPrefetchReport r2 = await worker(
      health: () => const FiestaPrefetchHealth(battery: 20, charging: false),
    ).runBatch();
    expect(r2.pausedBy, FiestaPrefetchPause.none);
    expect(r2.analyzed, 2);
    // Sin dato de bateria (error del canal) tampoco se detiene.
    forgetAnalysis();
    final FiestaPrefetchReport r3 = await FiestaPrefetchWorker(
      roots: () => <String>[music],
      health: () async => throw StateError('canal'),
      gapCharging: Duration.zero,
      gapBattery: Duration.zero,
    ).runBatch();
    expect(r3.pausedBy, FiestaPrefetchPause.none);
    expect(r3.analyzed, 2);
  });

  test('se detiene solo con bateria < 20 % sin cargador o con calor', () async {
    song('Salsa/A.mp3');
    final FiestaPrefetchReport r1 = await worker(
      health: () => const FiestaPrefetchHealth(battery: 19, charging: false),
    ).runBatch();
    expect(r1.pausedBy, FiestaPrefetchPause.lowBattery);
    // Cargando, con la bateria baja SI analiza.
    final FiestaPrefetchReport r2 = await worker(
      health: () => const FiestaPrefetchHealth(battery: 5, charging: true),
    ).runBatch(max: 1);
    expect(r2.pausedBy, FiestaPrefetchPause.none);
    expect(r2.analyzed, 1);
    FiestaFeatureCache.debugReset();
    final FiestaPrefetchReport r3 = await worker(
      health: () =>
          const FiestaPrefetchHealth(battery: 80, charging: true, hot: true),
    ).runBatch();
    expect(r3.pausedBy, FiestaPrefetchPause.hot);
    final FiestaPrefetchReport r4 = await worker(
      health: () =>
          const FiestaPrefetchHealth(battery: 80, charging: false, hot: true),
    ).runBatch();
    expect(r4.pausedBy, FiestaPrefetchPause.hot);
    expect(analyzed, hasLength(1));
  });

  test('pausa mas larga sin cargador (5 s) que cargando (2 s)', () async {
    song('Salsa/A.mp3');
    final FiestaPrefetchWorker w = FiestaPrefetchWorker(
      roots: () => <String>[music],
      health: () async => _unplugged,
    );
    await w.checkPause();
    expect(w.currentGap, const Duration(seconds: 5));
    final FiestaPrefetchWorker c = FiestaPrefetchWorker(
      roots: () => <String>[music],
      health: () async => _plugged,
    );
    await c.checkPause();
    expect(c.currentGap, const Duration(seconds: 2));
  });

  test('sigue trabajando con la app en segundo plano o pantalla apagada '
      '(ciclo de vida paused/hidden/inactive)', () async {
    final TestWidgetsFlutterBinding b =
        TestWidgetsFlutterBinding.ensureInitialized();
    for (int i = 0; i < 4; i++) {
      song('Salsa/T$i.mp3');
    }
    final FiestaPrefetchWorker w = FiestaPrefetchWorker(
      roots: () => <String>[music],
      health: () async => _unplugged,
      gapCharging: const Duration(milliseconds: 5),
      gapBattery: const Duration(milliseconds: 5),
      idleWait: const Duration(milliseconds: 20),
    );
    b.handleAppLifecycleStateChanged(AppLifecycleState.inactive);
    b.handleAppLifecycleStateChanged(AppLifecycleState.hidden);
    b.handleAppLifecycleStateChanged(AppLifecycleState.paused);
    addTearDown(() {
      w.stop();
      b.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
    });
    w.start(delay: Duration.zero);
    for (int i = 0; i < 200 && analyzed.length < 4; i++) {
      await Future<void>.delayed(const Duration(milliseconds: 20));
    }
    expect(analyzed, hasLength(4), reason: 'el bucle no depende de la app');
    // Llega una nueva con la app aun en segundo plano: tambien la toma.
    final File nueva = song('Cumbias/Nueva.mp3');
    for (int i = 0; i < 200 && analyzed.length < 5; i++) {
      await Future<void>.delayed(const Duration(milliseconds: 20));
    }
    expect(analyzed.last, nueva.path);
    w.stop();
  });

  test(
    'al bajar la bateria a mitad para antes de la siguiente cancion',
    () async {
      for (int i = 0; i < 6; i++) {
        song('Salsa/T$i.mp3');
      }
      int level = 60;
      debugFiestaAnalyze = (String p) async {
        analyzed.add(p);
        if (analyzed.length == 2) level = 19;
        return 0.9;
      };
      final FiestaPrefetchReport r = await worker(
        health: () => FiestaPrefetchHealth(battery: level, charging: false),
      ).runBatch();
      expect(r.analyzed, 2);
      expect(r.pausedBy, FiestaPrefetchPause.lowBattery);
      expect(analyzed, hasLength(2));
    },
  );

  test(
    'reanuda donde quedo (incluso tras reiniciar) y toma las nuevas',
    () async {
      for (int i = 0; i < 5; i++) {
        song('Salsa/T$i.mp3');
      }
      final FiestaPrefetchReport r1 = await worker().runBatch(max: 2);
      expect(r1.analyzed, 2);
      expect(r1.pending, 5);
      // "Reinicio": la memoria se borra y se lee del espejo.
      FiestaFeatureCache.debugReset();
      final FiestaPrefetchWorker w2 = worker();
      expect(w2.pending(), hasLength(3));
      final FiestaPrefetchReport r2 = await w2.runBatch();
      expect(r2.analyzed, 3);
      expect(analyzed.toSet(), hasLength(5), reason: 'ninguna dos veces');
      // Nada pendiente; llega una nueva y solo esa se analiza.
      expect(w2.pending(), isEmpty);
      final File nueva = song('Cumbias/Nueva.mp3');
      expect(w2.pending(), <String>[nueva.path]);
      await w2.runBatch();
      expect(analyzed.last, nueva.path);
      expect(analyzed, hasLength(6));
      // Si el archivo cambia (otro mtime) se vuelve a analizar.
      song(
        'Salsa/T0.mp3',
        bytes: 80,
      ).setLastModifiedSync(DateTime.now().add(const Duration(minutes: 3)));
      expect(w2.pending().map((String x) => x.split(_s).last), <String>[
        'T0.mp3',
      ]);
    },
  );

  test(
    'la que no decodifica no se reintenta hasta que cambie el archivo',
    () async {
      song('Salsa/Roto.mp3');
      song('Salsa/Bien.mp3');
      final FiestaPrefetchReport r = await worker().runBatch();
      expect(r.analyzed, 1);
      expect(r.failed, 1);
      // Otro proceso (reinicio): las fallidas se leen del espejo.
      final FiestaPrefetchWorker w2 = worker();
      expect(w2.pending(), isEmpty);
      expect(File(fiestaPrefetchStatePath()).existsSync(), isTrue);
      song('Salsa/Roto.mp3', bytes: 99);
      expect(w2.pending().single, endsWith('Roto.mp3'));
    },
  );

  test('Fiesta lo encuentra analizado: nada sin analizar, la lenta fuera, '
      'la MIX entra y ningun archivo se toca', () async {
    final List<File> files = <File>[
      song('Salsa/Bailable 1.mp3'),
      song('Salsa/Bailable 2.mp3'),
      song('Salsa/Lenta 1.mp3'),
      song('Salsa/Lenta Mix Exitos.mp3'),
    ];
    final Map<String, int> before = <String, int>{
      for (final File f in files)
        f.path: f.statSync().modified.millisecondsSinceEpoch,
    };
    await worker().runBatch();
    FiestaFeatureCache.debugReset(); // lo que vera Fiesta al abrir el tema
    final Map<String, List<String>> groups = <String, List<String>>{
      'salsa': <String>[for (final File f in files) f.path],
    };
    final FiestaSelection sel = fiestaDanceSelect(
      groups,
      mode: FiestaDanceMode.auto,
      inputsOf: fiestaDanceInputsOf,
      markOf: (_) => null,
    );
    expect(sel.why.values, isNot(contains(FiestaWhy.unmeasured)));
    final Map<String, List<String>> plays = fiestaKeepMixes(
      groups,
      sel.groups,
      markOf: (_) => null,
    );
    expect(
      plays['salsa']!.map((String x) => x.split(_s).last).toList(),
      <String>['Bailable 1.mp3', 'Bailable 2.mp3', 'Lenta Mix Exitos.mp3'],
    );
    // Marca Lenta (nunca) sigue mandando aunque el puntaje pase.
    final FiestaSelection marked = fiestaDanceSelect(
      groups,
      mode: FiestaDanceMode.auto,
      inputsOf: fiestaDanceInputsOf,
      markOf: (String p) =>
          p.endsWith('Bailable 2.mp3') ? FiestaMark.never : null,
    );
    expect(
      marked.groups['salsa']!.any((String p) => p.endsWith('Bailable 2.mp3')),
      isFalse,
    );
    for (final File f in files) {
      expect(f.existsSync(), isTrue);
      expect(f.lengthSync(), 64);
      expect(f.statSync().modified.millisecondsSinceEpoch, before[f.path]);
    }
    expect(kFiestaDanceProbMin, 0.70);
  });

  test('en segundo plano los rasgos se calculan fuera del hilo de la '
      'pantalla con el mismo resultado', () async {
    debugFiestaAnalyze = null;
    debugFiestaDanceDecode = (String p, int start, int len) async =>
        _beat(len, kick: !p.contains('Lenta'));
    addTearDown(() => debugFiestaDanceDecode = null);
    final File a = song('Salsa/Bailable.mp3');
    final File b = song('Salsa/Lenta.mp3');
    final double? pa = await analyzeFiestaFeatures(a.path);
    final double? pb = await analyzeFiestaFeatures(b.path);
    forgetAnalysis();
    final double? qa = await analyzeFiestaFeatures(a.path, offMain: true);
    final double? qb = await analyzeFiestaFeatures(b.path, offMain: true);
    expect(qa, isNotNull);
    expect(qa, closeTo(pa!, 1e-12));
    expect(qb, closeTo(pb!, 1e-12));
    expect(FiestaFeatureCache.peekProb(a.path), closeTo(pa, 1e-12));
  });
}
