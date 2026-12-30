// DIF-82 (Gabriel t712u): Sync LAN lleva la lista bailable por el protocolo y
// el receptor la MEZCLA en la suya. Todo en %TEMP%; nunca la musica real.
import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:gatomix/core/bailable/bailable_lan.dart';
import 'package:gatomix/core/bailable/bailable_list.dart';
import 'package:gatomix/core/bailable/bailable_store.dart';
import 'package:gatomix/core/fiesta_dance.dart';
import 'package:gatomix/core/fiesta_dance_store.dart';
import 'package:gatomix/core/library_guard.dart';
import 'package:gatomix/features/fiesta/prefetch/bailable_list_boot.dart';
import 'package:gatomix/features/fiesta/prefetch/fiesta_prefetch_worker.dart';

final String _s = Platform.pathSeparator;

void main() {
  late Directory tmp;

  String p(String root, String rel) => '$root$_s${rel.replaceAll('/', _s)}';

  File song(String root, String rel, {int bytes = 64}) => File(p(root, rel))
    ..createSync(recursive: true)
    ..writeAsBytesSync(List<int>.filled(bytes, 1));

  void device(String name, String root) {
    BailableStore.debugReset();
    FiestaFeatureCache.debugReset();
    FiestaMarks.debugReset();
    Directory(root).createSync(recursive: true);
    debugLibraryCacheRoot = '${tmp.path}$_s$name${_s}cache';
    debugLibraryRoots = <String>[root];
  }

  setUp(() => tmp = Directory.systemTemp.createTempSync('gmxdif82lan_'));
  tearDown(() {
    debugFiestaAnalyze = null;
    debugLibraryCacheRoot = null;
    debugLibraryRoots = null;
    BailableStore.debugReset();
    FiestaFeatureCache.debugReset();
    FiestaMarks.debugReset();
    try {
      tmp.deleteSync(recursive: true);
    } catch (_) {}
  });

  test('Sync LAN de 500 canciones a un equipo con 40: una sola lista de 540, '
      'sin re-analizar lo recibido y sin pisar lo del receptor', () async {
    final String a = '${tmp.path}${_s}A${_s}Music';
    final String b = '${tmp.path}${_s}B${_s}Music';
    // Emisor: 500 analizadas, una con marca Lenta.
    device('A', a);
    final Map<String, String> wire = <String, String>{};
    for (int i = 0; i < 500; i++) {
      final File f = song(a, 'Salsa/T$i.mp3', bytes: 100 + i);
      FiestaFeatureCache.put(
        f.path,
        const <String, double>{'flux': 0.5},
        0.8,
        1,
      );
    }
    await FiestaMarks.set(p(a, 'Salsa/T7.mp3'), FiestaMark.never);
    await FiestaFeatureCache.flush();
    for (int i = 0; i < 500; i++) {
      final String pk = lanBailablePack(p(a, 'Salsa/T$i.mp3'));
      expect(pk, isNotEmpty);
      expect(pk.contains('Salsa'), isFalse, reason: 'nunca viaja una ruta');
      wire['T$i'] = pk;
    }
    // Receptor: 40 propias ya analizadas.
    device('B', b);
    for (int i = 0; i < 40; i++) {
      final File f = song(b, 'Cumbia/C$i.mp3');
      FiestaFeatureCache.put(f.path, const <String, double>{}, 0.6, 1);
    }
    await FiestaFeatureCache.flush();
    // Llegan a una subcarpeta del destino (Sync LAN la crea).
    final Map<String, Object?> incoming = <String, Object?>{};
    for (int i = 0; i < 500; i++) {
      final File f = song(b, 'Importadas/Salsa/T$i.mp3', bytes: 100 + i);
      incoming[f.path] = wire['T$i'];
    }
    expect(await lanSaveIncomingBailable(incoming), 500);
    final File list = File(p(b, kBailableFileName));
    final Map<String, BailableEntry> doc = decodeBailableDoc(
      list.readAsStringSync(),
    )!;
    expect(doc, hasLength(540));
    expect(
      doc.values.where((BailableEntry e) => e.rel.startsWith('Cumbia/')),
      hasLength(40),
    );
    expect(doc['importadas/salsa/t7.mp3']?.mark, kBailableNever);
    // Sin re-analizar: lo recibido cuenta como analizado.
    BailableStore.debugReset();
    FiestaFeatureCache.debugReset();
    final List<String> analyzed = <String>[];
    debugFiestaAnalyze = (String path) async {
      analyzed.add(path);
      return 0.1;
    };
    final FiestaPrefetchWorker w = FiestaPrefetchWorker(
      roots: () => <String>[b],
      gapCharging: Duration.zero,
      gapBattery: Duration.zero,
    );
    expect(w.pending(), isEmpty);
    expect(analyzed, isEmpty);
    expect(FiestaFeatureCache.peekProb(p(b, 'Importadas/Salsa/T3.mp3')), 0.8);
    expect(FiestaMarks.of(p(b, 'Importadas/Salsa/T7.mp3')), FiestaMark.never);
    // Lo del receptor intacto.
    expect(FiestaFeatureCache.peekProb(p(b, 'Cumbia/C5.mp3')), 0.6);
  });

  test('lo recibido no pisa al receptor: marca mas nueva gana y analisis '
      'propio mas nuevo se queda', () async {
    final String a = '${tmp.path}${_s}A${_s}Music';
    final String b = '${tmp.path}${_s}B${_s}Music';
    device('A', a);
    final File fa = song(a, 'X/uno.mp3', bytes: 70);
    FiestaFeatureCache.put(fa.path, const <String, double>{}, 0.3, 1);
    await FiestaMarks.set(fa.path, FiestaMark.always);
    await FiestaFeatureCache.flush();
    final String pk = lanBailablePack(fa.path);
    device('B', b);
    final File fb = song(b, 'X/uno.mp3', bytes: 70);
    // El receptor marco Lenta DESPUES y analizo despues: gana lo suyo.
    await Future<void>.delayed(const Duration(milliseconds: 20));
    FiestaFeatureCache.put(fb.path, const <String, double>{}, 0.9, 1);
    await FiestaMarks.set(fb.path, FiestaMark.never);
    await FiestaFeatureCache.flush();
    await lanSaveIncomingBailable(<String, Object?>{fb.path: pk});
    BailableStore.debugReset();
    FiestaFeatureCache.debugReset();
    FiestaMarks.debugReset();
    expect(FiestaMarks.of(fb.path), FiestaMark.never);
    expect(FiestaFeatureCache.peekProb(fb.path), 0.9);
  });

  test('otro tamano: el analisis no vale pero la marca viaja', () async {
    final String a = '${tmp.path}${_s}A${_s}Music';
    final String b = '${tmp.path}${_s}B${_s}Music';
    device('A', a);
    final File fa = song(a, 'X/dos.mp3', bytes: 70);
    FiestaFeatureCache.put(fa.path, const <String, double>{}, 0.8, 1);
    await FiestaMarks.set(fa.path, FiestaMark.never);
    await FiestaFeatureCache.flush();
    final String pk = lanBailablePack(fa.path);
    device('B', b);
    final File fb = song(b, 'X/dos.mp3', bytes: 71);
    await lanSaveIncomingBailable(<String, Object?>{fb.path: pk});
    BailableStore.debugReset();
    FiestaFeatureCache.debugReset();
    FiestaMarks.debugReset();
    expect(FiestaMarks.of(fb.path), FiestaMark.never);
    expect(FiestaFeatureCache.peekProb(fb.path, size: 71), isNull);
  });

  test(
    'texto roto, ruta fuera de Musica o .lrc: se ignora sin lanzar',
    () async {
      final String b = '${tmp.path}${_s}B${_s}Music';
      device('B', b);
      final File f = song(b, 'X/tres.mp3');
      expect(lanBailableUnpack('%%%no-base64%%%'), isNull);
      expect(lanBailableUnpack(null), isNull);
      expect(lanBailableUnpack(base64Url.encode(utf8.encode('[1]'))), isNull);
      final int n = await lanSaveIncomingBailable(<String, Object?>{
        f.path: 'basura',
        '${tmp.path}${_s}otro.mp3': 'basura',
        p(b, 'X/a.lrc'): 'xx',
      });
      expect(n, 0);
      expect(lanBailablePack('${tmp.path}${_s}fuera.mp3'), '');
      expect(lanBailableQuery(f.path), '');
    },
  );

  test(
    'el cableado de Sync LAN existe: envio, subida, /api/files y descarga',
    () {
      final String src = File(
        'lib/ui/workspaces/lan_sync_workspace.dart',
      ).readAsStringSync();
      expect(src, contains('bailable_lan.dart'));
      expect(src, contains('lanBailableQuery(file.path)'));
      expect(src, contains("query['bl']"));
      expect(src, contains('lanSaveIncomingBailable'));
      expect(src, contains('lanBailablePack(f.path)'));
      expect(src, contains("'bl'"));
      // #14: URL compartida uploadUri con $bpmQuery$blQuery alimenta movil y escritorio.
      expect(RegExp(r'\$bpmQuery\$blQuery').allMatches(src).length, 1);
      expect(src, contains('final Uri uploadUri = Uri.parse('));
      expect(
        RegExp(r'lanUploadOnce\(lanClient, uploadUri, file\.path\)')
            .allMatches(src)
            .length,
        2,
      );
      expect(
        RegExp(r'lanUploadRawOnce\([\s\S]*?uploadUri,')
            .allMatches(src)
            .length,
        2,
      );
    },
  );

  test(
    'arranque: reintenta hasta que exista la carpeta y crea el archivo',
    () async {
      final String b = '${tmp.path}${_s}B${_s}Music';
      device('B', b);
      Directory(b).deleteSync(recursive: true);
      startBailableListSync(
        delay: Duration.zero,
        retry: const Duration(milliseconds: 30),
      );
      await Future<void>.delayed(const Duration(milliseconds: 120));
      expect(File(p(b, kBailableFileName)).existsSync(), isFalse);
      Directory(b).createSync(recursive: true);
      for (
        int i = 0;
        i < 40 && !File(p(b, kBailableFileName)).existsSync();
        i++
      ) {
        await Future<void>.delayed(const Duration(milliseconds: 50));
      }
      expect(File(p(b, kBailableFileName)).existsSync(), isTrue);
    },
  );
}
