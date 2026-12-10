// DIF-93: la letra proactiva (DIF-92) tiene que llegar al telefono por LAN
// Sync igual que las letras normales. En disco las letras de ReGenial estan
// JUNTO al mp3 (879 .lrc, 0 en el espejo) y LAN Sync solo toma los hermanos
// de la carpeta del mp3 (lanCompanions). Aqui: el trabajador REAL de letras
// proactivas (programa falso) coloca la letra, y la cola PUSH REAL de LAN
// Sync (lanPushQueue, la misma que usa _executeTransferJob) la incluye.
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:gatomix/core/lan_sync_plan.dart';
import 'package:gatomix/core/library_guard.dart';
import 'package:gatomix/core/lyrics/lyrics_prefetch_worker.dart';
import 'package:gatomix/core/lyrics/lyrics_program_runner.dart';
import 'package:gatomix/core/platform/platform_registry.dart';
import 'package:gatomix/ui/workspaces/lan_sync_workspace.dart'
    show lanPushQueue;

final String _s = Platform.pathSeparator;

class _FakeProgram implements LyricsProgram {
  _FakeProgram(this.outDir);
  final String outDir;
  final List<String> calls = <String>[];

  @override
  Future<LyricsProgramResult> run(
    String mp3, {
    required Duration timeout,
  }) async {
    calls.add(mp3);
    final String name = mp3.split(RegExp(r'[\\/]')).last;
    final String lrc =
        '$outDir$_s${name.substring(0, name.lastIndexOf('.'))}.lrc';
    File(lrc)
      ..parent.createSync(recursive: true)
      ..writeAsStringSync('[00:01.00]letra proactiva de prueba\n');
    return LyricsProgramResult(LyricsOutcome.ok, lrcPath: lrc, seconds: 1);
  }

  @override
  void cancel() {}
}

void main() {
  late Directory tmp;
  late String regenial;
  late String outDir;

  String song(String n) => '$regenial$_s$n.mp3';
  String lrcOf(String n) => '$regenial$_s$n.lrc';

  setUp(() {
    tmp = Directory.systemTemp.createTempSync('gmx_dif93_');
    regenial = '${tmp.path}${_s}Music${_s}ReGenial${_s}Salsa';
    outDir = '${tmp.path}${_s}salida';
    Directory(regenial).createSync(recursive: true);
    // Biblioteca protegida = la carpeta Music falsa (como ReGenial real).
    debugLibraryRoots = <String>['${tmp.path}${_s}Music'];
    debugLibraryCacheRoot = '${tmp.path}${_s}cache';
  });

  tearDown(() {
    debugLibraryRoots = null;
    debugLibraryCacheRoot = null;
    try {
      tmp.deleteSync(recursive: true);
    } catch (_) {}
  });

  Future<void> proactive(List<String> queue) async {
    final LyricsPrefetchWorker w = LyricsPrefetchWorker(
      os: TargetOs.windows,
      upcoming: () => queue,
      program: _FakeProgram(outDir),
      hasLrc: lyricsHasLrc,
      place: lyricsPlaceBesideAudio,
      statePath: '${tmp.path}${_s}estado_letras.json',
      lockPath: '${tmp.path}${_s}letras.lock',
    );
    await w.runOnce();
  }

  Future<List<String>> pushNames(List<String> selected) async {
    final List<File> q = await lanPushQueue(
      selected: selected,
      directoryClone: false,
      selectedLocalPath: regenial,
      musicBase: '${tmp.path}${_s}Music',
      sendKaraoke: true,
    );
    return <String>[for (final File f in q) lanBaseName(f.path)];
  }

  test('DIF-93 letra proactiva de una cancion de la biblioteca queda junto '
      'al mp3 y viaja en la cola PUSH de LAN Sync', () async {
    File(song('Proactiva')).writeAsBytesSync(<int>[1, 2, 3]);
    await proactive(<String>[song('Proactiva')]);

    expect(
      File(lrcOf('Proactiva')).existsSync(),
      isTrue,
      reason: 'la letra proactiva debe quedar junto al mp3, donde Sync busca',
    );
    expect(
      await pushNames(<String>[song('Proactiva')]),
      containsAll(<String>['Proactiva.mp3', 'Proactiva.lrc']),
    );
  });

  test('DIF-93 las letras normales siguen viajando igual que antes', () async {
    File(song('Normal')).writeAsBytesSync(<int>[1, 2, 3]);
    File(lrcOf('Normal')).writeAsStringSync('[00:02.00]letra normal\n');
    final DateTime before = File(lrcOf('Normal')).lastModifiedSync();

    await proactive(<String>[song('Normal')]);

    expect(
      File(lrcOf('Normal')).readAsStringSync(),
      '[00:02.00]letra normal\n',
    );
    expect(File(lrcOf('Normal')).lastModifiedSync(), before);
    expect(
      await pushNames(<String>[song('Normal')]),
      containsAll(<String>['Normal.mp3', 'Normal.lrc']),
    );
  });

  test('DIF-93 nunca pisa un .lrc existente ni toca el mp3', () async {
    File(song('Existe')).writeAsBytesSync(<int>[9, 9, 9]);
    File(lrcOf('Existe')).writeAsStringSync('[00:03.00]confirmada\n');
    final String gen = '${tmp.path}${_s}gen.lrc';
    File(gen).writeAsStringSync('[00:03.00]otra\n');

    expect(await lyricsPlaceBesideAudio(gen, song('Existe')), isTrue);
    expect(File(lrcOf('Existe')).readAsStringSync(), '[00:03.00]confirmada\n');
    expect(File(song('Existe')).readAsBytesSync(), <int>[9, 9, 9]);
  });

  test(
    'DIF-93 si la letra ya esta en el espejo no se duplica junto al mp3',
    () async {
      File(song('Espejo')).writeAsBytesSync(<int>[1]);
      final File mirror = libraryLrcMirror(song('Espejo'));
      mirror.parent.createSync(recursive: true);
      mirror.writeAsStringSync('[00:04.00]espejo\n');
      final String gen = '${tmp.path}${_s}gen2.lrc';
      File(gen).writeAsStringSync('[00:04.00]nueva\n');

      expect(await lyricsPlaceBesideAudio(gen, song('Espejo')), isTrue);
      expect(File(lrcOf('Espejo')).existsSync(), isFalse);
      expect(mirror.readAsStringSync(), '[00:04.00]espejo\n');
    },
  );
}
