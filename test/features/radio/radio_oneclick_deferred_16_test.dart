import 'dart:convert';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:gatomix/core/discovery_dedup_controller.dart';
import 'package:gatomix/core/genre_stations.dart' show kTrackGenreIndexName;
import 'package:gatomix/core/library_guard.dart'
    show debugLibraryCacheRoot, debugLibraryRoots, libraryWriteBlocked;
import 'package:gatomix/core/radio_one_click.dart';
import 'package:gatomix/providers/curator_provider.dart';
import 'package:gatomix/providers/session_provider.dart' show debugTrackGenreIndexPath, debugVibeRootOverride;
import 'package:gatomix/services/smart_discovery_service.dart';
import 'package:gatomix/ui/widgets/radio_track_actions.dart';

String _sep(String a, String b) => '$a${Platform.pathSeparator}$b';

File _mkAudio(String dir, String name, [String bytes = 'AUDIO']) {
  Directory(dir).createSync(recursive: true);
  final File f = File(_sep(dir, name));
  f.writeAsStringSync(bytes);
  return f;
}

CuratorEntry _mkEntry(String id, String file, {String title = 'Artista - Tema'}) =>
    CuratorEntry(
      id: id,
      title: title,
      genre: 'Salsa',
      file: file,
      addedAt: '2026-12-30',
      stationId: 'tropical',
      subGenreId: 'Salsa',
      status: CuratorStatus.pending,
    );

void main() {
  late Directory root;
  late Directory inbox;
  late Directory fallback;
  late Directory regenial;
  late String deferredJson;
  late String discardsJson;
  late String genreIndexJson;
  late List<String> registeredPaths;

  setUp(() {
    root = Directory.systemTemp.createTempSync('gmx_radio_16_');
    inbox = Directory(_sep(root.path, 'DESCUBRE'))..createSync(recursive: true);
    fallback = Directory(_sep(root.path, 'Descargas'))..createSync(recursive: true);
    regenial = Directory(_sep(root.path, 'ReGenial'))..createSync(recursive: true);
    deferredJson = _sep(root.path, 'gatomix_radio_deferred.json');
    discardsJson = _sep(root.path, 'gatomix_discovery_discards.json');
    genreIndexJson = _sep(root.path, kTrackGenreIndexName);
    registeredPaths = <String>[];

    debugVibeRootOverride = regenial.path;
    debugTrackGenreIndexPath = genreIndexJson;
    debugLibraryRoots = <String>[regenial.path];
    debugLibraryCacheRoot = _sep(root.path, 'cache');
    debugRadioFallbackRoot = fallback.path;
    debugRadioDeferredPath = deferredJson;
    debugDiscoveryDiscardPath = discardsJson;
    debugCuratorService = SmartDiscoveryService(inboxDir: inbox.path);
    debugCuratorRegister = (String path, String genre) async {
      registeredPaths.add(path);
    };
    CuratorNotifier.debugLyricFetcher = (_) async {};
    CuratorNotifier.debugReleaseDelay = Duration.zero;
    CuratorNotifier.debugDesktopMasterDelay = Duration.zero;
    CuratorNotifier.debugDeleteRetryEvery = const Duration(milliseconds: 5);
    CuratorNotifier.debugDeleteAttempts = 2;
    CuratorNotifier.debugIsMobile = false;
    CuratorNotifier.debugMasterRunner = null;
    CuratorNotifier.debugMasterGate = null;
  });

  tearDown(() {
    debugVibeRootOverride = null;
    debugTrackGenreIndexPath = null;
    debugLibraryRoots = null;
    debugLibraryCacheRoot = null;
    debugRadioFallbackRoot = null;
    debugRadioDeferredPath = null;
    debugDiscoveryDiscardPath = null;
    debugCuratorService = null;
    debugCuratorRegister = null;
    CuratorNotifier.debugLyricFetcher = null;
    CuratorNotifier.debugReleaseDelay = const Duration(milliseconds: 600);
    CuratorNotifier.debugDesktopMasterDelay = const Duration(seconds: 18);
    CuratorNotifier.debugDeleteRetryEvery = const Duration(seconds: 4);
    CuratorNotifier.debugDeleteAttempts = 8;
    CuratorNotifier.debugIsMobile = null;
    CuratorNotifier.debugMasterRunner = null;
    CuratorNotifier.debugMasterGate = null;
    if (root.existsSync()) {
      try {
        root.deleteSync(recursive: true);
      } catch (_) {}
    }
  });

  ProviderContainer makeBox(List<CuratorEntry> entries) {
    CuratorInboxStore(inbox.path).save(
      CuratorInboxData(entries: entries, lastRun: const <String, String>{}),
    );
    final DiscoveryDedupController dedup = DiscoveryDedupController(discardPath: discardsJson);
    return ProviderContainer(
      overrides: <Override>[
        discoveryDedupProvider.overrideWithValue(dedup),
      ],
    );
  }

  group('TICKET #16 - Aceptar en 1 toque diferido', () {
    test(
      'no corta ni mueve mientras suena; permite toggle y cambiar destino antes del cruce',
      () async {
        final File tempTrack = _mkAudio(inbox.path, 'Artista - Tema 1.mp3');
        final Directory altDir = Directory(_sep(root.path, 'Alternativa'))
          ..createSync(recursive: true);
        final ProviderContainer box = makeBox(<CuratorEntry>[
          _mkEntry('e1', tempTrack.path, title: 'Artista - Tema 1'),
        ]);
        addTearDown(box.dispose);
        final CuratorNotifier cur = box.read(curatorProvider.notifier);

        // 1 toque: queda pendiente sin mover el temporal mientras suena.
        final String? autoDir = cur.toggleDeferredAccept('e1');
        expect(autoDir, isNotNull);
        expect(cur.isDeferredAccept('e1'), isTrue);
        expect(tempTrack.existsSync(), isTrue);
        expect(registeredPaths, isEmpty);

        // Toggle antes del cruce: cancela la accion pendiente.
        final String? cancelled = cur.toggleDeferredAccept('e1');
        expect(cancelled, isNull);
        expect(cur.isDeferredAccept('e1'), isFalse);

        // Vuelve a marcar y cambia destino antes del cruce.
        expect(cur.toggleDeferredAccept('e1'), isNotNull);
        final String? changed = cur.setDeferredAcceptDir('e1', altDir.path);
        expect(changed, equals(altDir.path));
        expect(cur.deferredAcceptDirFor('e1'), equals(altDir.path));

        // Mientras sigue sonando la misma pista, handleTrackChanged NO mueve.
        await cur.handleTrackChanged(tempTrack.path);
        expect(tempTrack.existsSync(), isTrue);
        expect(cur.isDeferredAccept('e1'), isTrue);
        expect(registeredPaths, isEmpty);
      },
    );

    test(
      'redirige destino protegido (ReGenial) a carpeta segura, registra dedup/indice y en modo movil solo encola pendingMaster',
      () async {
        final File tempTrack = _mkAudio(inbox.path, 'Grupo - Cumbia Movil.mp3');
        final Directory protectedDir = Directory(_sep(regenial.path, 'Salsa'))
          ..createSync(recursive: true);
        final List<String> masterCalls = <String>[];
        CuratorNotifier.debugIsMobile = true;
        CuratorNotifier.debugMasterRunner = (String p) async {
          masterCalls.add(p);
        };

        final ProviderContainer box = makeBox(<CuratorEntry>[
          _mkEntry('e2', tempTrack.path, title: 'Grupo - Cumbia Movil'),
        ]);
        addTearDown(box.dispose);
        final CuratorNotifier cur = box.read(curatorProvider.notifier);

        // Intentar apuntar a ReGenial debe redirigir fuera de ReGenial.
        final String? safeDest = cur.setDeferredAcceptDir(
          'e2',
          protectedDir.path,
        );
        expect(safeDest, isNotNull);
        expect(libraryWriteBlocked(safeDest!), isFalse);
        expect(safeDest.startsWith(fallback.path), isTrue);

        // Al cambiar currentTrackPath a otra pista, guarda y registra.
        await cur.handleTrackChanged(_sep(root.path, 'otra_pista.mp3'));

        expect(registeredPaths, hasLength(1));
        final String savedPath = registeredPaths.single;
        expect(File(savedPath).existsSync(), isTrue);
        expect(libraryWriteBlocked(savedPath), isFalse);
        expect(protectedDir.listSync(), isEmpty);
        expect(tempTrack.existsSync(), isFalse);
        // Registrado en dedup.
        final DiscoveryDedupController dedup = box.read(discoveryDedupProvider);
        expect(dedup.libraryMatch(filename: savedPath), isNotNull);
        // Registrado en indice de generos.
        expect(File(genreIndexJson).existsSync(), isTrue);
        expect(File(genreIndexJson).readAsStringSync(), contains('Cumbia Movil'));
        // Modo movil: NO corre masterizador en vivo; solo persiste pendingMaster.
        expect(masterCalls, isEmpty);
        expect(cur.deferredStore.pendingMaster, contains(savedPath));
        expect(cur.deferredStore.pendingDeletes, isEmpty);
      },
    );

    test(
      'en modo escritorio ejecuta masterizado bajo gate solo tras guardar y fuera de ReGenial',
      () async {
        final File tempTrack = _mkAudio(inbox.path, 'Orquesta - Salsa PC.mp3');
        final List<String> events = <String>[];
        final List<String> mastered = <String>[];
        CuratorNotifier.debugIsMobile = false;
        CuratorNotifier.debugMasterGate =
            (String tag, Future<void> Function() job) async {
              events.add('gate_enter:$tag');
              await job();
              events.add('gate_exit:$tag');
            };
        CuratorNotifier.debugMasterRunner = (String p) async {
          expect(File(p).existsSync(), isTrue);
          expect(libraryWriteBlocked(p), isFalse);
          events.add('master');
          mastered.add(p);
        };

        final ProviderContainer box = makeBox(<CuratorEntry>[
          _mkEntry('e3', tempTrack.path, title: 'Orquesta - Salsa PC'),
        ]);
        addTearDown(box.dispose);
        final CuratorNotifier cur = box.read(curatorProvider.notifier);

        expect(cur.toggleDeferredAccept('e3'), isNotNull);
        await cur.handleTrackChanged(_sep(root.path, 'siguiente.mp3'));

        expect(registeredPaths, hasLength(1));
        expect(mastered, equals(registeredPaths));
        expect(
          events,
          equals(<String>[
            'gate_enter:radio_master',
            'master',
            'gate_exit:radio_master',
          ]),
        );
        expect(cur.deferredStore.pendingMaster, isEmpty);
        expect(tempTrack.existsSync(), isFalse);
      },
    );
  });

  group('TICKET #16 - Eliminar en 1 toque diferido', () {
    test(
      'guarda huella inmediata, cancela Aceptar pendiente, dispara onSkip y borra solo tras cambiar currentTrackPath',
      () async {
        final File tempTrack = _mkAudio(inbox.path, 'Banda - Descarte.mp3');
        bool skipped = false;
        final ProviderContainer box = makeBox(<CuratorEntry>[
          _mkEntry('e4', tempTrack.path, title: 'Banda - Descarte'),
        ]);
        addTearDown(box.dispose);
        final CuratorNotifier cur = box.read(curatorProvider.notifier);

        // Primero marca Aceptar pendiente; Eliminar debe cancelarlo.
        expect(cur.toggleDeferredAccept('e4'), isNotNull);
        expect(cur.isDeferredAccept('e4'), isTrue);

        await cur.discardOneClickFromRadio(
          'e4',
          onSkip: () async {
            skipped = true;
          },
          currentTrackPath: tempTrack.path,
        );

        expect(skipped, isTrue);
        expect(cur.isDeferredAccept('e4'), isFalse);
        // Huella inmediata en gatomix_discovery_discards.json.
        expect(File(discardsJson).existsSync(), isTrue);
        expect(File(discardsJson).readAsStringSync(), contains('descarte'));
        // Todavia suena: NO borra antes del cambio de pista.
        expect(tempTrack.existsSync(), isTrue);
        expect(cur.deferredStore.pendingDeletes, contains(tempTrack.path));

        // Al cambiar currentTrackPath: borra fisicamente y limpia pendingDeletes.
        await cur.handleTrackChanged(_sep(root.path, 'otra.mp3'));
        expect(tempTrack.existsSync(), isFalse);
        expect(cur.deferredStore.pendingDeletes, isEmpty);
      },
    );
  });

  group('TICKET #16 - Persistencia JSON y blindaje ReGenial', () {
    test(
      'reiniciar store desde JSON drena pendingDeletes, conserva pendingMaster y bloquea rutas de ReGenial',
      () async {
        final File orphanTemp = _mkAudio(inbox.path, 'huerfano.mp3');
        final File savedSafe = _mkAudio(fallback.path, 'guardada.mp3');
        final File protectedFake = _mkAudio(regenial.path, 'intocable.mp3');

        final RadioDeferredStore first = RadioDeferredStore(deferredJson)..load();
        expect(first.enqueueDelete(orphanTemp.path), isTrue);
        expect(first.enqueueMaster(savedSafe.path), isTrue);
        // ReGenial nunca puede entrar a las colas.
        expect(first.enqueueDelete(protectedFake.path), isFalse);
        expect(first.enqueueMaster(protectedFake.path), isFalse);

        // Simula cierre de app y reinicio desde el JSON persistido.
        expect(File(deferredJson).existsSync(), isTrue);
        final Map<String, dynamic> raw =
            jsonDecode(File(deferredJson).readAsStringSync())
                as Map<String, dynamic>;
        expect(raw['pendingDeletes'], contains(orphanTemp.path));
        expect(raw['pendingMaster'], contains(savedSafe.path));

        final RadioDeferredStore restarted = RadioDeferredStore(deferredJson)
          ..load();
        final int deleted = await restarted.drainDeletes(
          attempts: 2,
          retryEvery: const Duration(milliseconds: 5),
        );
        expect(deleted, equals(1));
        expect(orphanTemp.existsSync(), isFalse);
        expect(restarted.pendingDeletes, isEmpty);
        // pendingMaster se conserva intacto tras drenar deletes.
        expect(restarted.pendingMaster, equals(<String>[savedSafe.path]));
        expect(protectedFake.existsSync(), isTrue);
      },
    );
  });

  group('TICKET #16 - Widget RadioTrackActions 1 toque sin dialogos', () {
    testWidgets(
      'Aceptar muestra estado inmediato + Cambiar y toggle; Eliminar salta sin dialogo',
      (WidgetTester tester) async {
        final File tempTrack = _mkAudio(inbox.path, 'DJ - Radio Test.mp3');
        bool skipped = false;
        CuratorInboxStore(inbox.path).save(
          CuratorInboxData(
            entries: <CuratorEntry>[
              _mkEntry('w1', tempTrack.path, title: 'DJ - Radio Test'),
            ],
            lastRun: const <String, String>{},
          ),
        );
        final DiscoveryDedupController dedup = DiscoveryDedupController(discardPath: discardsJson);

        await tester.pumpWidget(
          ProviderScope(
            overrides: <Override>[
              discoveryDedupProvider.overrideWithValue(dedup),
            ],
            child: MaterialApp(
              home: Scaffold(
                body: RadioTrackActions(
                  path: tempTrack.path,
                  onSkip: () async {
                    skipped = true;
                  },
                ),
              ),
            ),
          ),
        );
        await tester.pump();

        // 1 toque en Aceptar: sin dialogo, corazon lleno, texto y chip Cambiar.
        await tester.tap(find.byKey(const Key('radio-save')));
        await tester.pump();
        expect(find.byType(AlertDialog), findsNothing);
        expect(find.byType(SimpleDialog), findsNothing);
        expect(find.text('Se guardará al mezclar'), findsOneWidget);
        expect(find.byIcon(Icons.favorite_rounded), findsOneWidget);
        expect(find.byKey(const Key('radio-save-change')), findsOneWidget);

        // Toggle: volver a tocar Aceptar cancela.
        await tester.tap(find.byKey(const Key('radio-save')));
        await tester.pump();
        expect(find.text('Aceptar'), findsOneWidget);
        expect(find.byKey(const Key('radio-save-change')), findsNothing);

        // 1 toque en Eliminar: sin dialogo de confirmacion, dispara onSkip.
        await tester.tap(find.byKey(const Key('radio-discard')));
        for (int i = 0; i < 15 && !skipped; i++) {
          await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 15)));
          await tester.pump();
        }
        expect(find.byType(AlertDialog), findsNothing);
        expect(skipped, isTrue);
        expect(tempTrack.existsSync(), isTrue);
      },
    );
  });

  group('TICKET #16B - Retrocompatibilidad, pausa movil y cooldown escritorio', () {
    test('radioFreePath funciona con 2 argumentos (ext por defecto .mp3) y numera colisiones', () async {
      final String first = await radioFreePath(fallback.path, 'Mi Tema');
      expect(first, equals(_sep(fallback.path, 'Mi Tema.mp3')));
      File(first).writeAsStringSync('A');
      final String second = await radioFreePath(fallback.path, 'Mi Tema');
      expect(second, equals(_sep(fallback.path, 'Mi Tema (2).mp3')));
    });

    test('radioStartLyrics captura excepcion sincrona sin propagar', () async {
      final Future<void> job = radioStartLyrics(
        _sep(fallback.path, 'sync_err.mp3'),
        (String _) => throw StateError('sync boom'),
      );
      await expectLater(job, completes);
    });

    test('drainPendingMaster en movil se bloquea con isPlaying: true y corre con isPlaying: false', () async {
      final File tempTrack = _mkAudio(inbox.path, 'Movil - Pausa.mp3');
      final List<String> mastered = <String>[];
      CuratorNotifier.debugIsMobile = true;
      CuratorNotifier.debugMasterGate = (String tag, Future<void> Function() job) => job();
      CuratorNotifier.debugMasterRunner = (String p) async {
        mastered.add(p);
      };

      final ProviderContainer box = makeBox(<CuratorEntry>[
        _mkEntry('m1', tempTrack.path, title: 'Movil - Pausa'),
      ]);
      addTearDown(box.dispose);
      final CuratorNotifier cur = box.read(curatorProvider.notifier);

      expect(cur.toggleDeferredAccept('m1'), isNotNull);
      await cur.handleTrackChanged(_sep(root.path, 'siguiente.mp3'));
      expect(mastered, isEmpty);
      expect(cur.deferredStore.pendingMaster, hasLength(1));

      // Reproduciendo: bloqueado en movil.
      final int whilePlaying = await cur.drainPendingMaster(isPlaying: true);
      expect(whilePlaying, equals(0));
      expect(mastered, isEmpty);
      expect(cur.deferredStore.pendingMaster, hasLength(1));

      // En pausa: drena pendingMaster.
      final int whilePaused = await cur.drainPendingMaster(isPlaying: false);
      expect(whilePaused, equals(1));
      expect(mastered, hasLength(1));
      expect(cur.deferredStore.pendingMaster, isEmpty);
    });

    test('cooldown de escritorio se cancela si entra otro cambio de pista o se dispone el provider', () async {
      // Caso A: entra otro cambio de pista durante el cooldown.
      final File trackA = _mkAudio(inbox.path, 'PC - Cooldown A.mp3');
      final List<String> masteredA = <String>[];
      CuratorNotifier.debugIsMobile = false;
      CuratorNotifier.debugDesktopMasterDelay = const Duration(milliseconds: 80);
      CuratorNotifier.debugMasterGate = (String tag, Future<void> Function() job) => job();
      CuratorNotifier.debugMasterRunner = (String p) async {
        masteredA.add(p);
      };

      final ProviderContainer boxA = makeBox(<CuratorEntry>[
        _mkEntry('cd1', trackA.path, title: 'PC - Cooldown A'),
      ]);
      addTearDown(boxA.dispose);
      final CuratorNotifier curA = boxA.read(curatorProvider.notifier);
      expect(curA.toggleDeferredAccept('cd1'), isNotNull);

      final Future<void> firstChange = curA.handleTrackChanged(_sep(root.path, 'pista_2.mp3'));
      await Future<void>.delayed(const Duration(milliseconds: 15));
      // Entra otro cambio de pista antes de cumplir el cooldown.
      await curA.handleTrackChanged(_sep(root.path, 'pista_3.mp3'));
      await firstChange;
      expect(masteredA, isEmpty);
      expect(curA.deferredStore.pendingMaster, hasLength(1));

      // Caso B: se dispone el provider durante el cooldown.
      final File trackB = _mkAudio(inbox.path, 'PC - Cooldown B.mp3');
      final List<String> masteredB = <String>[];
      CuratorNotifier.debugMasterRunner = (String p) async {
        masteredB.add(p);
      };
      final ProviderContainer boxB = makeBox(<CuratorEntry>[
        _mkEntry('cd2', trackB.path, title: 'PC - Cooldown B'),
      ]);
      final CuratorNotifier curB = boxB.read(curatorProvider.notifier);
      expect(curB.toggleDeferredAccept('cd2'), isNotNull);

      final Future<void> changeB = curB.handleTrackChanged(_sep(root.path, 'pista_4.mp3'));
      await Future<void>.delayed(const Duration(milliseconds: 15));
      boxB.dispose();
      await changeB;
      expect(masteredB, isEmpty);
    });

    test('#18A runStagedMaster: excepcion o truncamiento a 0 B conserva original y limpia restos', () async {
      final File track = _mkAudio(fallback.path, 'Stage - Intacto.mp3', 'ORIGINAL_BYTES_123');
      final String stagePath = '${track.path}.gmxstage.mp3';
      final String sidePath = '$stagePath.gmxside';

      // Subcaso 1: runOnStage lanza excepcion tras crear .gmxside.
      await expectLater(
        runStagedMaster(track.path, (String staged) async {
          expect(staged, stagePath);
          File(sidePath).writeAsStringSync('SIDE');
          File(staged).writeAsStringSync('CORRUPTO');
          throw StateError('cierre simulado');
        }),
        throwsStateError,
      );
      expect(track.readAsStringSync(), 'ORIGINAL_BYTES_123');
      expect(File(stagePath).existsSync(), isFalse);
      expect(File(sidePath).existsSync(), isFalse);

      // Subcaso 2: runOnStage trunca stagePath a 0 bytes.
      await runStagedMaster(track.path, (String staged) async {
        File(sidePath).writeAsStringSync('SIDE2');
        File(staged).writeAsBytesSync(const <int>[]);
      });
      expect(track.readAsStringSync(), 'ORIGINAL_BYTES_123');
      expect(File(stagePath).existsSync(), isFalse);
      expect(File(sidePath).existsSync(), isFalse);
    });

    test('#18B runStagedMaster: audio valido reemplaza original limpiamente sin restos', () async {
      final File track = _mkAudio(fallback.path, 'Stage - Valido.mp3', 'ORIGINAL_V1');
      final String stagePath = '${track.path}.gmxstage.mp3';
      final String sidePath = '$stagePath.gmxside';

      await runStagedMaster(track.path, (String staged) async {
        expect(staged, stagePath);
        File(sidePath).writeAsStringSync('OLD_STAGE');
        File(staged).writeAsStringSync('MASTERED_V2_OK');
      });

      expect(track.readAsStringSync(), 'MASTERED_V2_OK');
      expect(File(stagePath).existsSync(), isFalse);
      expect(File(sidePath).existsSync(), isFalse);
    });
  });
}
