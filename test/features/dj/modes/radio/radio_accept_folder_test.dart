// PENDIENTE-1A (Gabriel t17u-t19u): Aceptar de la Radio con selector de
// carpetas reales de ReGenial. Copia verificada (placeTrackGroup, nunca
// pisa), borra el temporal solo tras copiar, espera el cruce natural
// (currentTrackPath != src && !isCrossfading) y nunca cae a Descargas ni a
// Por clasificar. Todo en %TEMP%, sin red, sin audio y sin abrir la app.
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:gatomix/core/folder_router.dart';
import 'package:gatomix/core/genre_stations.dart';
import 'package:gatomix/core/library_guard.dart';
import 'package:gatomix/core/platform/platform_registry.dart';
import 'package:gatomix/core/radio_one_click.dart' show debugRadioFallbackRoot;
import 'package:gatomix/providers/curator_provider.dart';
import 'package:gatomix/providers/session_provider.dart';
import 'package:gatomix/providers/vibe_hub_provider.dart';
import 'package:gatomix/services/smart_discovery_service.dart';
import 'package:gatomix/ui/widgets/radio_track_actions.dart';

final String _s = Platform.pathSeparator;

String _j(List<String> parts) => parts.join(_s);

void _mp3(String path, List<int> bytes) {
  File(path)
    ..createSync(recursive: true)
    ..writeAsBytesSync(bytes);
}

List<String> _files(String dir) => !Directory(dir).existsSync()
    ? const <String>[]
    : <String>[
        for (final FileSystemEntity e in Directory(
          dir,
        ).listSync(recursive: true, followLinks: false))
          if (e is File) e.path,
      ];

void main() {
  late Directory tmp;
  late String music;
  late String root;
  late String inbox;
  late String src;
  late String descargas;
  late List<String> lyricJobs;

  setUp(() {
    tmp = Directory.systemTemp.createTempSync('gmx_1a_');
    music = _j(<String>[tmp.path, 'Music']);
    root = _j(<String>[music, 'ReGenial']);
    inbox = _j(<String>[tmp.path, 'Inbox']);
    descargas = _j(<String>[music, 'Descargas']);
    for (final String d in <String>[
      _j(<String>[root, 'Salsa', 'Salsa Dura']),
      _j(<String>[root, 'Salsa', '.oculta']),
      _j(<String>[root, 'Rock']),
      _j(<String>[root, kPorClasificar]),
      _j(<String>[root, '_tecnica']),
      _j(<String>[root, '.cache']),
      _j(<String>[music, 'ReGenial_TempAI', 'Salsa']),
    ]) {
      Directory(d).createSync(recursive: true);
    }
    // Ya existe una con el mismo nombre: no se pisa.
    _mp3(_j(<String>[root, 'Salsa', 'Salsa Dura', 'Cancion.mp3']), <int>[9, 9]);
    src = _j(<String>[inbox, 'Cancion.mp3']);
    _mp3(src, <int>[1, 2, 3]);
    final String state = _j(<String>[tmp.path, 'state.json']);
    debugVibeRootOverride = root;
    debugRegenialRoot = root;
    debugVibeStatePath = state;
    debugVibeHubStatePath = state;
    debugStationSessionsPath = _j(<String>[tmp.path, 'sessions.json']);
    debugTrackGenreIndexPath = _j(<String>[tmp.path, kTrackGenreIndexName]);
    debugLibraryRoots = <String>[music];
    debugLibraryCacheRoot = _j(<String>[tmp.path, 'cache']);
    debugRadioFallbackRoot = descargas;
    debugDiscoveryDiscardPath = _j(<String>[tmp.path, 'discards.json']);
    CuratorInboxStore(inbox).save(
      CuratorInboxData(
        entries: <CuratorEntry>[
          CuratorEntry(
            id: 'a',
            title: 'Cancion',
            genre: 'Salsa',
            file: src,
            status: CuratorStatus.pending,
            addedAt: '2026-12-17',
            stationId: 'tropical',
            subGenreId: 'Salsa',
          ),
        ],
        lastRun: const <String, String>{},
      ),
    );
    debugCuratorService = SmartDiscoveryService(
      inboxDir: inbox,
      search: (String q) async => const <DiscoveryCandidate>[],
      download: (DiscoveryCandidate c, String p) async {},
    );
    debugCuratorRegister = (String path, String genre) async {};
    lyricJobs = <String>[];
    CuratorNotifier.debugLyricFetcher = (String audio) async {
      lyricJobs.add(audio);
    };
    PlatformRegistry.debugForce(TargetOs.windows);
  });

  tearDown(() {
    PlatformRegistry.debugReset();
    debugVibeRootOverride = null;
    debugRegenialRoot = null;
    debugPlaceDurationProbe = null;
    debugVibeStatePath = null;
    debugVibeHubStatePath = null;
    debugStationSessionsPath = null;
    debugTrackGenreIndexPath = null;
    debugLibraryRoots = null;
    debugLibraryCacheRoot = null;
    debugRadioFallbackRoot = null;
    debugDiscoveryDiscardPath = null;
    debugCuratorService = null;
    debugCuratorRegister = null;
    CuratorNotifier.debugLyricFetcher = null;
    try {
      tmp.deleteSync(recursive: true);
    } catch (_) {}
  });

  CuratorNotifier notifier() {
    final ProviderContainer c = ProviderContainer();
    addTearDown(c.dispose);
    return c.read(curatorProvider.notifier);
  }

  test('el selector lista solo carpetas reales de ReGenial', () async {
    final List<RegenialAcceptFolder> got = await regenialAcceptFolders();
    final List<String> labels = <String>[
      for (final RegenialAcceptFolder f in got) f.label,
    ];
    expect(labels, <String>['Rock', 'Salsa', 'Salsa / Salsa Dura']);
    for (final RegenialAcceptFolder f in got) {
      expect(regenialAcceptDirError(root, f.path), isNull);
    }
    debugRegenialRoot = _j(<String>[tmp.path, 'no-existe']);
    // RADIO-ACCEPT-SAVE-MUSIC-ROOT: sin ReGenial ya no lanza; el selector
    // usa la raiz Musica y el destino se valida contra ella.
    debugVibeRootOverride = music;
    final List<RegenialAcceptFolder> sinRegenial = await regenialAcceptFolders();
    expect(sinRegenial, isNotEmpty);
    for (final RegenialAcceptFolder f in sinRegenial) {
      expect(
        regenialAcceptDirError(
          null,
          f.path,
          musicRootOverride: Directory(music),
        ),
        isNull,
        reason: f.path,
      );
    }
    expect(
      regenialAcceptDirError(null, music, musicRootOverride: Directory(music)),
      isNull,
    );
    expect(
      regenialAcceptDirError(
        null,
        tmp.path,
        musicRootOverride: Directory(music),
      ),
      'La carpeta no esta dentro de Musica: ${tmp.path}',
    );
    final String tecnica = _j(<String>[music, 'Descargas']);
    Directory(tecnica).createSync(recursive: true);
    expect(
      regenialAcceptDirError(
        null,
        tecnica,
        musicRootOverride: Directory(music),
      ),
      startsWith('Carpeta tecnica reservada para Aceptar: '),
    );
  });

  test('acepta en la subcarpeta elegida: copia verificada, stem (2), '
      'borra el temporal, sin Descargas y con Whisper local en escritorio', () async {
    final CuratorNotifier cur = notifier();
    final String dest = _j(<String>[root, 'Salsa', 'Salsa Dura']);
    final RegenialAcceptResult? r = await cur.acceptToFolder(
      'a',
      destDir: dest,
      isCrossfading: () => false,
      currentTrackPath: () => _j(<String>[root, 'Rock', 'otra.mp3']),
      poll: const Duration(milliseconds: 5),
    );
    expect(r, isNotNull);
    expect(r!.path, _j(<String>[dest, 'Cancion (2).mp3']));
    expect(File(r.path).readAsBytesSync(), <int>[1, 2, 3]);
    expect(
      File(_j(<String>[dest, 'Cancion.mp3'])).readAsBytesSync(),
      <int>[9, 9],
    );
    expect(r.folder, 'Salsa / Salsa Dura');
    expect(r.tempDeleted, isTrue);
    expect(File(src).existsSync(), isFalse);
    expect(Directory(descargas).existsSync(), isFalse);
    expect(_files(_j(<String>[root, kPorClasificar])), isEmpty);
    expect(cur.radioEntryFor(src), isNull);
    expect(
      cur.state.entries.single.status,
      CuratorStatus.accepted,
    );
    expect(r.lyricsPending, isFalse);
    await cur.lastAcceptLyrics;
    expect(lyricJobs, <String>[r.path]);
  });

  test('en Android no lanza Whisper: letra pendiente (se genera en la PC)', () async {
    PlatformRegistry.debugForce(TargetOs.android);
    final CuratorNotifier cur = notifier();
    final RegenialAcceptResult? r = await cur.acceptToFolder(
      'a',
      destDir: _j(<String>[root, 'Rock']),
      isCrossfading: () => false,
      currentTrackPath: () => null,
      poll: const Duration(milliseconds: 5),
    );
    expect(r!.lyricsPending, isTrue);
    expect(r.path, _j(<String>[root, 'Rock', 'Cancion.mp3']));
    expect(lyricJobs, isEmpty);
    expect(
      regenialAcceptNotice(r),
      'Guardada en Rock · letra pendiente (se genera en la PC)',
    );
  });

  test('rechaza ReGenial_TempAI, Por clasificar, ocultas, la raiz y '
      'carpetas que no existen; el temporal queda intacto', () async {
    final CuratorNotifier cur = notifier();
    for (final String bad in <String>[
      _j(<String>[music, 'ReGenial_TempAI', 'Salsa']),
      _j(<String>[root, kPorClasificar]),
      _j(<String>[root, '_tecnica']),
      _j(<String>[root, 'Salsa', '.oculta']),
      _j(<String>[root, 'Salsa', '..', '..', 'ReGenial_TempAI', 'Salsa']),
      root,
      _j(<String>[root, 'No existe']),
      descargas,
    ]) {
      expect(regenialAcceptDirError(root, bad), isNotNull, reason: bad);
      await expectLater(
        cur.acceptToFolder(
          'a',
          destDir: bad,
          isCrossfading: () => false,
          currentTrackPath: () => null,
          poll: const Duration(milliseconds: 5),
        ),
        throwsA(isA<StateError>()),
        reason: bad,
      );
    }
    expect(File(src).readAsBytesSync(), <int>[1, 2, 3]);
    expect(Directory(descargas).existsSync(), isFalse);
    expect(_files(_j(<String>[music, 'ReGenial_TempAI'])), isEmpty);
    expect(cur.radioEntryFor(src)?.id, 'a');
  });

  test('si falla la copia verificada conserva el temporal y avisa el error '
      'real (sin Descargas)', () async {
    // Duracion distinta entre origen y copia: placeTrackGroup aborta.
    debugPlaceDurationProbe = (String p) async =>
        p.endsWith('.gmxplace') ? 1000 : 5000;
    final CuratorNotifier cur = notifier();
    final String dest = _j(<String>[root, 'Rock']);
    await expectLater(
      cur.acceptToFolder(
        'a',
        destDir: dest,
        isCrossfading: () => false,
        currentTrackPath: () => null,
        poll: const Duration(milliseconds: 5),
      ),
      throwsA(
        isA<StateError>().having(
          (StateError e) => e.message,
          'message',
          contains('Empalme evitado'),
        ),
      ),
    );
    expect(File(src).readAsBytesSync(), <int>[1, 2, 3]);
    expect(_files(dest), isEmpty);
    expect(Directory(descargas).existsSync(), isFalse);
    expect(cur.radioEntryFor(src)?.id, 'a');
    expect(cur.isAcceptPending('a'), isFalse);
  });

  test('isCrossfading == true retiene copia y borrado; corre al quedar '
      'currentTrackPath != src && !isCrossfading (sin doble clic)', () async {
    final CuratorNotifier cur = notifier();
    final String dest = _j(<String>[root, 'Rock']);
    final String saved = _j(<String>[dest, 'Cancion.mp3']);
    String? now = src;
    bool fading = false;
    bool done = false;
    final Future<RegenialAcceptResult?> job = cur
        .acceptToFolder(
          'a',
          destDir: dest,
          isCrossfading: () => fading,
          currentTrackPath: () => now,
          poll: const Duration(milliseconds: 5),
        )
        .whenComplete(() => done = true);
    expect(cur.isAcceptPending('a'), isTrue);
    // Doble clic mientras espera: rechazado.
    await expectLater(
      cur.acceptToFolder(
        'a',
        destDir: dest,
        isCrossfading: () => fading,
        currentTrackPath: () => now,
      ),
      throwsA(isA<StateError>()),
    );
    // Suena todavia.
    await Future<void>.delayed(const Duration(milliseconds: 40));
    expect(File(saved).existsSync(), isFalse);
    // Cruce en curso: la entrante ya es la actual pero el cruce sigue.
    fading = true;
    now = _j(<String>[root, 'Rock', 'siguiente.mp3']);
    await Future<void>.delayed(const Duration(milliseconds: 40));
    expect(done, isFalse);
    expect(File(saved).existsSync(), isFalse);
    expect(File(src).existsSync(), isTrue);
    // Termino el cruce natural: copia y borra.
    fading = false;
    final RegenialAcceptResult? r = await job;
    expect(r!.path, saved);
    expect(File(saved).readAsBytesSync(), <int>[1, 2, 3]);
    expect(File(src).existsSync(), isFalse);
    expect(cur.isAcceptPending('a'), isFalse);
  });

  test('Eliminar antes del cruce cancela el guardado pendiente', () async {
    final CuratorNotifier cur = notifier();
    final String dest = _j(<String>[root, 'Rock']);
    final Future<RegenialAcceptResult?> job = cur.acceptToFolder(
      'a',
      destDir: dest,
      isCrossfading: () => true,
      currentTrackPath: () => src,
      poll: const Duration(milliseconds: 5),
    );
    await Future<void>.delayed(const Duration(milliseconds: 20));
    int skips = 0;
    await cur.discardFromRadio('a', skip: () async => skips++);
    expect(await job, isNull);
    expect(skips, 1);
    expect(_files(dest), isEmpty);
    expect(cur.isAcceptPending('a'), isFalse);
    expect(Directory(descargas).existsSync(), isFalse);
  });

  test('PENDIENTE-1C dispose del contenedor mientras espera el cruce: sale '
      'limpio, sin copiar ni borrar el temporal y sin error', () async {
    final ProviderContainer c = ProviderContainer();
    final CuratorNotifier cur = c.read(curatorProvider.notifier);
    final String dest = _j(<String>[root, 'Rock']);
    Object? error;
    bool done = false;
    RegenialAcceptResult? result;
    final Future<void> job = cur
        .acceptToFolder(
          'a',
          destDir: dest,
          isCrossfading: () => true,
          currentTrackPath: () => src,
          poll: const Duration(milliseconds: 5),
        )
        .then<void>(
          (RegenialAcceptResult? r) => result = r,
          onError: (Object e) => error = e,
        )
        .whenComplete(() => done = true);
    await Future<void>.delayed(const Duration(milliseconds: 20));
    expect(cur.isAcceptPending('a'), isTrue);
    c.dispose();
    for (int i = 0; i < 40 && !done; i++) {
      await Future<void>.delayed(const Duration(milliseconds: 5));
    }
    await job;
    expect(done, isTrue, reason: 'el bucle de espera debe salir');
    expect(error, isNull, reason: 'sin error diferido');
    expect(result, isNull);
    expect(File(src).readAsBytesSync(), <int>[1, 2, 3]);
    expect(_files(dest), isEmpty);
    expect(Directory(descargas).existsSync(), isFalse);
  });

  testWidgets('PENDIENTE-1C el selector tiene Cancelar y cierra sin escribir', (
    WidgetTester t,
  ) async {
    await t.pumpWidget(
      ProviderScope(
        child: MaterialApp(
          home: Scaffold(
            body: RadioTrackActions(path: src, onSkip: () async {}),
          ),
        ),
      ),
    );
    await t.pump();
    expect(find.byKey(const Key('radio-save')), findsOneWidget);
    await t.tap(find.byKey(const Key('radio-save')));
    await t.pump();
    // #16: 1er toque marca pendiente y muestra "Cambiar"; tocar "Cambiar" abre el selector.
    expect(find.byKey(const Key('radio-save-change')), findsOneWidget);
    await t.tap(find.byKey(const Key('radio-save-change')));
    for (int i = 0; i < 20; i++) {
      await t.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 100)),
      );
      await t.pump();
    }
    expect(find.byKey(const Key('radio-accept-folders')), findsOneWidget);
    final Finder cancel = find.widgetWithText(TextButton, 'Cancelar');
    expect(cancel, findsOneWidget);
    await t.tap(cancel);
    await t.pumpAndSettle();
    expect(find.byKey(const Key('radio-accept-folders')), findsNothing);
    expect(File(src).readAsBytesSync(), <int>[1, 2, 3]);
    expect(_files(_j(<String>[root, 'Rock'])), isEmpty);
    expect(Directory(descargas).existsSync(), isFalse);
    await t.pumpWidget(const SizedBox());
    await t.pump(const Duration(seconds: 60));
  });
}
