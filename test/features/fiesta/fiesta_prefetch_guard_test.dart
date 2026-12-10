// DIF-83 (Gabriel pt726u, cambio de alcance): el UNICO analizador bailable es
// el trabajador de segundo plano (DIF-81); ahora tambien corre en la laptop
// Windows al abrir GatoMix, nunca dos a la vez (candado entre procesos) y
// nunca vuelve a analizar lo que ya esta en la lista (ruta relativa + tamano
// + modelo). Sin Rust ni audio: analisis falso y carpetas en %TEMP%.
import 'dart:async';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:gatomix/core/bailable/bailable_list.dart';
import 'package:gatomix/core/fiesta_dance_store.dart';
import 'package:gatomix/core/library_guard.dart';
import 'package:gatomix/core/platform/platform_registry.dart';
import 'package:gatomix/features/fiesta/prefetch/fiesta_prefetch_android.dart';
import 'package:gatomix/features/fiesta/prefetch/fiesta_prefetch_worker.dart';

final String _s = Platform.pathSeparator;

void main() {
  late Directory tmp;
  late String music;
  late List<String> analyzed;

  File song(String rel, {int bytes = 64}) =>
      File('$music$_s${rel.replaceAll('/', _s)}')
        ..createSync(recursive: true)
        ..writeAsBytesSync(List<int>.filled(bytes, 1));

  FiestaPrefetchWorker worker() => FiestaPrefetchWorker(
    roots: () => <String>[music],
    gapCharging: Duration.zero,
    gapBattery: Duration.zero,
  );

  setUp(() {
    tmp = Directory.systemTemp.createTempSync('gmxdif83_');
    music = '${tmp.path}${_s}Music';
    Directory(music).createSync(recursive: true);
    debugLibraryCacheRoot = '${tmp.path}${_s}folder_cache';
    debugLibraryRoots = <String>[music];
    FiestaFeatureCache.debugReset();
    analyzed = <String>[];
    debugFiestaAnalyze = (String p) async {
      analyzed.add(p);
      return 0.9;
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

  test('el trabajador corre en Android y en la laptop Windows; no en '
      'macOS, iPhone ni otros', () {
    expect(fiestaPrefetchEnabledOn(TargetOs.android), isTrue);
    expect(fiestaPrefetchEnabledOn(TargetOs.windows), isTrue);
    expect(fiestaPrefetchEnabledOn(TargetOs.macos), isFalse);
    expect(fiestaPrefetchEnabledOn(TargetOs.ios), isFalse);
    expect(fiestaPrefetchEnabledOn(TargetOs.linux), isFalse);
  });

  test('dos trabajadores a la vez (dos ventanas): el segundo no analiza y '
      'sale con busy; al terminar el primero el candado queda libre', () async {
    song('A/uno.mp3');
    song('A/dos.mp3');
    final Completer<void> gate = Completer<void>();
    final List<String> seen = <String>[];
    debugFiestaAnalyze = (String p) async {
      seen.add(p);
      await gate.future;
      return 0.9;
    };
    final Future<FiestaPrefetchReport> first = worker().runBatch();
    await Future<void>.delayed(const Duration(milliseconds: 300));
    final FiestaPrefetchReport second = await worker().runBatch();
    expect(second.pausedBy, FiestaPrefetchPause.busy);
    expect(second.analyzed, 0);
    expect(seen, hasLength(1), reason: 'solo el primero analiza');
    gate.complete();
    final FiestaPrefetchReport r1 = await first;
    expect(r1.analyzed, 2);
    expect(File(fiestaPrefetchLockPath()).existsSync(), isFalse);
    expect((await worker().runBatch()).pausedBy, FiestaPrefetchPause.none);
  });

  test('candado viejo de un proceso muerto (sin latido) no bloquea; uno '
      'reciente si', () async {
    song('A/uno.mp3');
    final File lock = File(fiestaPrefetchLockPath())
      ..createSync(recursive: true)
      ..writeAsStringSync('999999|0');
    expect((await worker().runBatch()).pausedBy, FiestaPrefetchPause.busy);
    lock.setLastModifiedSync(
      DateTime.now().subtract(kFiestaPrefetchLockStale * 2),
    );
    final FiestaPrefetchReport r = await worker().runBatch();
    expect(r.pausedBy, FiestaPrefetchPause.none);
    expect(r.analyzed, 1);
  });

  test('si el analisis lanza, el candado se libera igual', () async {
    song('A/uno.mp3');
    debugFiestaAnalyze = (String p) async => throw StateError('boom');
    await worker().runBatch();
    expect(File(fiestaPrefetchLockPath()).existsSync(), isFalse);
  });

  test('nunca re-analiza: una segunda vuelta, otra fecha del archivo y lo '
      'recibido por Sync LAN con misma ruta+tamano+modelo se saltan', () async {
    final File a = song('A/uno.mp3', bytes: 70);
    song('A/dos.mp3', bytes: 71);
    expect((await worker().runBatch()).analyzed, 2);
    analyzed.clear();
    // Segunda vuelta y reinicio de memoria: todo esta en la lista.
    FiestaFeatureCache.debugReset();
    a.setLastModifiedSync(DateTime(2001, 1, 1));
    expect((await worker().runBatch()).analyzed, 0);
    expect(analyzed, isEmpty);
    final FiestaPrefetchAudit au = worker().audit();
    expect(au.total, 2);
    expect(au.done, 2);
    expect(au.missing, isEmpty);
    // Una nueva (o con otro tamano) si entra, y con su motivo.
    song('A/tres.mp3', bytes: 72);
    song('A/uno.mp3', bytes: 99);
    final FiestaPrefetchAudit au2 = worker().audit();
    expect(au2.missing, hasLength(2));
    expect(au2.reasons['sin dato'], 1);
    expect(au2.reasons['tamano cambio'], 1);
    expect((await worker().runBatch()).analyzed, 2);
    expect(File('$music$_s$kBailableFileName').existsSync(), isTrue);
  });
}
