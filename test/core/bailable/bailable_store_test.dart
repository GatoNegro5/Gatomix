// DIF-82 (Gabriel t709u + t710u): la lista de bailable en la raiz de Musica,
// su copia maestra interna y la mezcla entre dispositivos. Todo en %TEMP%;
// nunca la musica real. Sin Rust: analisis falso (debugFiestaAnalyze).
import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:gatomix/core/audio_path.dart';
import 'package:gatomix/core/bailable/bailable_list.dart';
import 'package:gatomix/core/bailable/bailable_store.dart';
import 'package:gatomix/core/fiesta_dance.dart';
import 'package:gatomix/core/fiesta_dance_store.dart';
import 'package:gatomix/core/library_guard.dart';
import 'package:gatomix/features/fiesta/prefetch/fiesta_prefetch_worker.dart';

final String _s = Platform.pathSeparator;

void main() {
  late Directory tmp;
  late String music;
  late int cacheN;

  File song(String rel, {int bytes = 64}) =>
      File('$music$_s${rel.replaceAll('/', _s)}')
        ..createSync(recursive: true)
        ..writeAsBytesSync(List<int>.filled(bytes, 1));

  File listFile([String name = kBailableFileName]) => File('$music$_s$name');

  BailableEntry ent(
    String rel, {
    int size = 64,
    double prob = 0.9,
    int at = 1000,
    String? mark,
    int markMs = 0,
  }) => BailableEntry(
    rel: rel,
    size: size,
    prob: prob,
    model: kFiestaModelVersion,
    analyzedMs: at,
    mark: mark,
    markMs: markMs,
  );

  // Como al copiar/pegar la carpeta desde otro dispositivo: el archivo oculto se
  // reemplaza (en Windows no se puede abrir para escribir encima).
  void replaceFile(File f, String s) {
    if (f.existsSync()) f.deleteSync();
    f.writeAsStringSync(s);
  }

  void writeList(File f, List<BailableEntry> es) {
    replaceFile(
      f,
      encodeBailableDoc(<String, BailableEntry>{
        for (final BailableEntry e in es) e.key: e,
      }, model: 1),
    );
  }

  Map<String, BailableEntry> readList(File f) =>
      decodeBailableDoc(f.readAsStringSync())!;

  /// Cambia de "dispositivo": otra copia interna y la app reiniciada.
  void newDevice() {
    BailableStore.debugReset();
    FiestaFeatureCache.debugReset();
    FiestaMarks.debugReset();
    cacheN++;
    debugLibraryCacheRoot = '${tmp.path}${_s}cache$cacheN';
  }

  void restart() {
    BailableStore.debugReset();
    FiestaFeatureCache.debugReset();
    FiestaMarks.debugReset();
  }

  setUp(() {
    tmp = Directory.systemTemp.createTempSync('gmxdif82_');
    music = '${tmp.path}${_s}Music';
    Directory(music).createSync(recursive: true);
    cacheN = 0;
    debugLibraryCacheRoot = '${tmp.path}${_s}cache0';
    debugLibraryRoots = <String>[music];
    BailableStore.debugReset();
    FiestaFeatureCache.debugReset();
    FiestaMarks.debugReset();
  });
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

  test('se empareja por ruta relativa + tamano, no por fecha; otro tamano = '
      're-analizar', () async {
    final File f = song('Salsa/Tema.mp3', bytes: 64);
    FiestaFeatureCache.put(
      f.path,
      const <String, double>{'flux': 0.5},
      0.83,
      1,
    );
    await FiestaFeatureCache.flush();
    expect(listFile().existsSync(), isTrue);
    // Copiar la carpeta cambia la fecha: la lista sigue valiendo.
    f.setLastModifiedSync(DateTime(2001, 2, 3));
    restart();
    expect(FiestaFeatureCache.peekProb(f.path, size: 64), 0.83);
    expect(FiestaFeatureCache.peekProb(f.path), 0.83);
    // Mismo nombre con otro tamano: es otro archivo, no vale.
    expect(FiestaFeatureCache.peekProb(f.path, size: 65), isNull);
    final List<String> analyzed = <String>[];
    debugFiestaAnalyze = (String p) async {
      analyzed.add(p);
      return 0.2;
    };
    FiestaPrefetchWorker w() => FiestaPrefetchWorker(
      roots: () => <String>[music],
      gapCharging: Duration.zero,
      gapBattery: Duration.zero,
    );
    expect(w().pending(), isEmpty);
    song('Salsa/Tema.mp3', bytes: 99); // el archivo cambio
    expect(w().pending(), <String>[f.path]);
    await w().runBatch();
    expect(analyzed, <String>[f.path]);
    expect(readList(listFile()).values.single.size, 99);
    expect(readList(listFile()).values.single.prob, 0.2);
  });

  test('instalacion vacia: se llena con el analisis en segundo plano y otro '
      'dispositivo con la carpeta copiada no re-analiza nada', () async {
    for (int i = 0; i < 6; i++) {
      song('Salsa/T$i.mp3');
    }
    expect(listFile().existsSync(), isFalse);
    final List<String> analyzed = <String>[];
    debugFiestaAnalyze = (String p) async {
      analyzed.add(p);
      return p.endsWith('T0.mp3') ? 0.3 : 0.9;
    };
    FiestaPrefetchWorker w() => FiestaPrefetchWorker(
      roots: () => <String>[music],
      gapCharging: Duration.zero,
      gapBattery: Duration.zero,
    );
    final FiestaPrefetchReport r = await w().runBatch();
    expect(r.analyzed, 6);
    expect(readList(listFile()), hasLength(6));
    // Telefono nuevo (otra copia interna) con la carpeta Musica copiada.
    newDevice();
    analyzed.clear();
    final FiestaPrefetchReport r2 = await w().runBatch();
    expect(r2.pending, 0);
    expect(analyzed, isEmpty);
    expect(FiestaFeatureCache.peekProb(song('Salsa/T0.mp3').path), 0.3);
    expect(FiestaFeatureCache.peekProb(song('Salsa/T1.mp3').path), 0.9);
  });

  test(
    'su archivo pisa el mio: 40 de ella + 500 mios = 540 (al abrir)',
    () async {
      final List<BailableEntry> mine = <BailableEntry>[
        for (int i = 0; i < 500; i++) ent('ReGenial/Mia $i.mp3'),
      ];
      final List<BailableEntry> hers = <BailableEntry>[
        for (int i = 0; i < 40; i++) ent('Diana/Suya $i.mp3', prob: 0.4),
      ];
      // Mis 500: en mi carpeta y en mi copia interna.
      writeList(listFile(), mine);
      await BailableStore.syncAll();
      expect(readList(listFile()), hasLength(500));
      // Copio el archivo de ella ENCIMA del mio (queda solo con sus 40).
      BailableStore.debugReset();
      writeList(listFile(), hers);
      expect(readList(listFile()), hasLength(40));
      await BailableStore.syncAll(); // la app abre
      final Map<String, BailableEntry> now = readList(listFile());
      expect(now, hasLength(540));
      expect(now[bailableKeyOf('Diana/Suya 3.mp3')]!.prob, 0.4);
      expect(now[bailableKeyOf('ReGenial/Mia 499.mp3')], isNotNull);
    },
  );

  test(
    'su archivo pisa el mio con la app abierta: se mezcla al refrescar',
    () async {
      writeList(listFile(), <BailableEntry>[
        for (int i = 0; i < 50; i++) ent('A/M$i.mp3'),
      ]);
      await BailableStore.syncAll();
      writeList(listFile(), <BailableEntry>[
        for (int i = 0; i < 4; i++) ent('B/S$i.mp3'),
      ]);
      await BailableStore.refreshAll();
      expect(readList(listFile()), hasLength(54));
    },
  );

  test(
    'copias (1) y (2): se mezclan en el principal y se borran solo esas',
    () async {
      final File uno = song('Salsa/Uno.mp3');
      writeList(listFile(), <BailableEntry>[
        ent('Salsa/Uno.mp3'),
        ent('A/a.mp3'),
        ent('A/b.mp3'),
      ]);
      writeList(listFile('.gatomix_bailable (1).json'), <BailableEntry>[
        ent('B/c.mp3'),
        ent('B/d.mp3'),
      ]);
      writeList(listFile('.gatomix_bailable(2).json'), <BailableEntry>[
        ent('C/e.mp3'),
      ]);
      // Lo que NO es una copia de la lista no se toca.
      listFile('.gatomix_bailable (3).json').writeAsStringSync('basura {{');
      listFile(
        '.gatomix_bailable.json.bak',
      ).writeAsStringSync('respaldo del usuario');
      listFile('notas (1).json').writeAsStringSync('{"x":1}');
      final File otra = song('Salsa/Dos.mp3', bytes: 77);
      await BailableStore.syncAll();
      expect(readList(listFile()), hasLength(6));
      expect(listFile('.gatomix_bailable (1).json').existsSync(), isFalse);
      expect(listFile('.gatomix_bailable(2).json').existsSync(), isFalse);
      expect(
        listFile('.gatomix_bailable (3).json').existsSync(),
        isTrue,
        reason: 'ilegible: no se borra',
      );
      expect(
        listFile('.gatomix_bailable.json.bak').readAsStringSync(),
        'respaldo del usuario',
      );
      expect(listFile('notas (1).json').existsSync(), isTrue);
      expect(uno.existsSync(), isTrue);
      expect(otra.lengthSync(), 77);
      // Ya mezcladas: otra pasada no cambia nada.
      final String text = listFile().readAsStringSync();
      await BailableStore.syncAll();
      expect(
        readList(listFile()).keys.toSet(),
        decodeBailableDoc(text)!.keys.toSet(),
      );
    },
  );

  test(
    'marcas en conflicto entre el principal y una copia: gana la mas nueva',
    () async {
      writeList(listFile(), <BailableEntry>[
        ent('A/x.mp3', mark: kBailableNever, markMs: 100),
        ent('A/y.mp3', mark: kBailableAlways, markMs: 900),
      ]);
      writeList(listFile('.gatomix_bailable (1).json'), <BailableEntry>[
        ent('A/x.mp3', mark: kBailableAlways, markMs: 200),
        ent('A/y.mp3', mark: kBailableNever, markMs: 300),
      ]);
      await BailableStore.syncAll();
      final Map<String, BailableEntry> m = readList(listFile());
      expect(m[bailableKeyOf('A/x.mp3')]!.mark, kBailableAlways);
      expect(m[bailableKeyOf('A/y.mp3')]!.mark, kBailableAlways);
    },
  );

  test('las marcas viajan: Lenta en un dispositivo vale en el otro', () async {
    final File f = song('Reggaeton/Triste.mp3');
    await FiestaMarks.set(f.path, FiestaMark.never);
    expect(FiestaMarks.of(f.path), FiestaMark.never);
    expect(readList(listFile()).values.single.mark, kBailableNever);
    newDevice(); // otro telefono con la carpeta copiada
    expect(FiestaMarks.of(f.path), FiestaMark.never);
    // Quitarla (despues) tambien viaja.
    await Future<void>.delayed(const Duration(milliseconds: 5));
    await FiestaMarks.set(f.path, null);
    expect(FiestaMarks.of(f.path), isNull);
    newDevice();
    expect(FiestaMarks.of(f.path), isNull);
    await FiestaMarks.set(f.path, FiestaMark.always);
    newDevice();
    expect(FiestaMarks.of(f.path), FiestaMark.always);
  });

  test(
    'archivo roto no tumba nada y se reconstruye con la copia interna',
    () async {
      writeList(listFile(), <BailableEntry>[
        for (int i = 0; i < 5; i++) ent('S/T$i.mp3'),
      ]);
      await BailableStore.syncAll();
      replaceFile(listFile(), '{"format":"gatomix-bailable","tracks":{ corto');
      restart();
      // Abrir y consultar no revienta y las 5 salen de la copia interna.
      expect(FiestaFeatureCache.peekProb('$music${_s}S${_s}T2.mp3'), 0.9);
      await BailableStore.syncAll();
      expect(readList(listFile()), hasLength(5));
      // Roto y sin copia interna: no revienta; queda vacio y se llena luego.
      replaceFile(listFile(), 'basura');
      newDevice();
      expect(FiestaFeatureCache.peekProb('$music${_s}S${_s}T2.mp3'), isNull);
      await BailableStore.syncAll();
      expect(
        listFile().readAsStringSync(),
        'basura',
        reason: 'sin nada que escribir no se pisa',
      );
      FiestaFeatureCache.put(
        song('S/Nueva.mp3').path,
        const <String, double>{},
        0.77,
        1,
      );
      await FiestaFeatureCache.flush();
      expect(readList(listFile()), hasLength(1));
    },
  );

  test('escritura atomica: sin temporal al terminar y un temporal huerfano '
      'no estorba', () async {
    writeList(listFile(), <BailableEntry>[ent('S/T0.mp3')]);
    listFile(
      kBailableTmpName,
    ).writeAsStringSync('{"format":"gatomix-bailable","trac');
    restart();
    expect(FiestaFeatureCache.peekProb('$music${_s}S${_s}T0.mp3'), 0.9);
    FiestaFeatureCache.put(
      song('S/T1.mp3').path,
      const <String, double>{},
      0.6,
      1,
    );
    await FiestaFeatureCache.flush();
    expect(listFile(kBailableTmpName).existsSync(), isFalse);
    expect(readList(listFile()), hasLength(2));
    // Tras cada guardado el archivo se lee entero.
    for (int i = 0; i < 5; i++) {
      FiestaFeatureCache.put(
        song('S/N$i.mp3').path,
        const <String, double>{},
        0.5,
        1,
      );
      await FiestaFeatureCache.flush();
      expect(readList(listFile()), hasLength(3 + i));
    }
  });

  test(
    'se importa UNA vez la cache vieja (ruta absoluta + mtime) y las marcas',
    () async {
      final File ok = song('Salsa/Vieja.mp3');
      final File cambiada = song('Salsa/Cambiada.mp3');
      final File marcada = song('Salsa/Marcada.mp3');
      final String cache = debugLibraryCacheRoot!;
      Directory(cache).createSync(recursive: true);
      File('$cache$_s$kFiestaFeatsName').writeAsStringSync(
        jsonEncode(<String, Object>{
          'schema': 1,
          'tracks': <String, Object>{
            audioPathKey(ok.path): <String, Object>{
              'flux': 0.4,
              'prob': 0.88,
              'model': kFiestaModelVersion,
              'mtimeMs': ok.statSync().modified.millisecondsSinceEpoch,
            },
            audioPathKey(cambiada.path): <String, Object>{
              'prob': 0.99,
              'model': kFiestaModelVersion,
              'mtimeMs': 5,
            },
          },
        }),
      );
      File('$cache$_s$kFiestaMarksName').writeAsStringSync(
        jsonEncode(<String, Object>{
          'schema': 1,
          'marks': <String, Object>{
            audioPathKey(marcada.path): <String, Object>{
              'mark': 'never',
              'path': marcada.path,
              'mtimeMs': 1,
            },
          },
        }),
      );
      await BailableStore.syncAll();
      expect(FiestaFeatureCache.peekProb(ok.path, size: 64), 0.88);
      expect(
        FiestaFeatureCache.peekProb(cambiada.path),
        isNull,
        reason: 'el archivo cambio desde que se analizo',
      );
      expect(FiestaMarks.of(marcada.path), FiestaMark.never);
      final Map<String, BailableEntry> m = readList(listFile());
      expect(m, hasLength(2));
      // Los archivos viejos siguen ahi (vuelta atras posible).
      expect(File('$cache$_s$kFiestaFeatsName').existsSync(), isTrue);
      // Una sola vez: despues el espejo propio manda aunque cambie el viejo.
      File('$cache$_s$kFiestaMarksName').deleteSync();
      restart();
      expect(FiestaMarks.of(marcada.path), FiestaMark.never);
    },
  );

  test('Fiesta con la lista: sin analizar no hay, corte 0.70, la MIX entra y '
      'las marcas mandan', () async {
    final File bien = song('Salsa/Bien.mp3');
    final File lenta = song('Salsa/Lenta.mp3');
    final File mix = song('Salsa/Mix Exitos.mp3');
    final File marcadaLenta = song('Salsa/Marcada Lenta.mp3');
    final File marcadaBaila = song('Salsa/Marcada Baila.mp3');
    writeList(listFile(), <BailableEntry>[
      ent('Salsa/Bien.mp3', prob: 0.71),
      ent('Salsa/Lenta.mp3', prob: 0.69),
      ent('Salsa/Mix Exitos.mp3', prob: 0.1),
      ent(
        'Salsa/Marcada Lenta.mp3',
        prob: 0.99,
        mark: kBailableNever,
        markMs: 5,
      ),
      ent(
        'Salsa/Marcada Baila.mp3',
        prob: 0.2,
        mark: kBailableAlways,
        markMs: 5,
      ),
    ]);
    restart();
    final Map<String, List<String>> groups = <String, List<String>>{
      'salsa': <String>[
        for (final File f in <File>[
          bien,
          lenta,
          mix,
          marcadaLenta,
          marcadaBaila,
        ])
          f.path,
      ],
    };
    FiestaMark? markOf(String p) => FiestaMarks.of(p);
    final FiestaSelection sel = fiestaDanceSelect(
      groups,
      mode: FiestaDanceMode.auto,
      inputsOf: fiestaDanceInputsOf,
      markOf: markOf,
    );
    expect(sel.why.values, isNot(contains(FiestaWhy.unmeasured)));
    final List<String> plays = <String>[
      for (final String p in fiestaKeepMixes(
        groups,
        sel.groups,
        markOf: markOf,
      )['salsa']!)
        p.split(_s).last,
    ];
    expect(plays.toSet(), <String>{
      'Bien.mp3',
      'Mix Exitos.mp3',
      'Marcada Baila.mp3',
    });
  });

  test('nunca toca la musica ni otros archivos', () async {
    final List<File> files = <File>[
      song('Salsa/A.mp3'),
      song('Salsa/B.mp3', bytes: 70),
      song('Notas/lista.txt'),
    ];
    writeList(listFile('.gatomix_bailable (1).json'), <BailableEntry>[
      ent('Z/z.mp3'),
    ]);
    final Map<String, int> before = <String, int>{
      for (final File f in files) f.path: f.lengthSync(),
    };
    final Map<String, int> mt = <String, int>{
      for (final File f in files)
        f.path: f.statSync().modified.millisecondsSinceEpoch,
    };
    debugFiestaAnalyze = (String p) async => 0.9;
    await BailableStore.syncAll();
    await FiestaPrefetchWorker(
      roots: () => <String>[music],
      gapCharging: Duration.zero,
      gapBattery: Duration.zero,
    ).runBatch();
    for (final File f in files) {
      expect(f.existsSync(), isTrue);
      expect(f.lengthSync(), before[f.path]);
      expect(f.statSync().modified.millisecondsSinceEpoch, mt[f.path]);
    }
    final Set<String> names = <String>{
      for (final FileSystemEntity e in Directory(
        music,
      ).listSync(recursive: true))
        if (e is File) e.path.substring(music.length + 1).replaceAll('\\', '/'),
    };
    expect(names, <String>{
      'Salsa/A.mp3',
      'Salsa/B.mp3',
      'Notas/lista.txt',
      kBailableFileName,
    });
  });

  test('instalacion nueva: sin archivo se crea la lista vacia valida (t713u) '
      'y uno que ya esta NO se pisa', () async {
    expect(listFile().existsSync(), isFalse);
    expect(await BailableStore.syncAll(), isTrue);
    expect(listFile().existsSync(), isTrue);
    final Map<String, dynamic> doc =
        jsonDecode(listFile().readAsStringSync()) as Map<String, dynamic>;
    expect(doc['format'], kBailableFormat);
    expect(doc['schema'], kBailableSchema);
    expect(doc['model'], isNotNull);
    expect(decodeBailableDoc(listFile().readAsStringSync()), isEmpty);
    expect(song('A/x.mp3').existsSync(), isTrue);
    // Ya existe (llegada por Sync LAN o copiada): se respeta tal cual.
    writeList(listFile(), <BailableEntry>[
      for (int i = 0; i < 7; i++) ent('A/T$i.mp3'),
    ]);
    final String before = listFile().readAsStringSync();
    restart();
    expect(await BailableStore.syncAll(), isTrue);
    expect(listFile().readAsStringSync(), before);
    // Y si falta otra vez (la borraron) se vuelve a crear con lo conocido.
    listFile().deleteSync();
    restart();
    expect(await BailableStore.syncAll(), isTrue);
    expect(readList(listFile()), hasLength(7));
  });

  test('sin permiso/carpeta aun: syncAll avisa false y la crea apenas exista '
      'la carpeta (t713u)', () async {
    Directory(music).deleteSync(recursive: true);
    expect(await BailableStore.syncAll(), isFalse);
    Directory(music).createSync(recursive: true);
    expect(await BailableStore.syncAll(), isTrue);
    expect(listFile().existsSync(), isTrue);
  });
}
