// LOOSE-2c: fase base inmediata en _classifyLoose, fase 2 Discogs/ID3 con
// guard de generacion/dispose y preservacion de manual:true, y TTL sin timers
// en id3_title_artist. Todo en %TEMP%, sin red ni audio.
import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:gatomix/core/gatomix_store.dart' show debugForgetTrackDnaMemory;
import 'package:gatomix/core/genre_stations.dart';
import 'package:gatomix/features/estaciones/discogs_artist_index.dart';
import 'package:gatomix/providers/session_provider.dart';
import 'package:gatomix/providers/vibe_hub_provider.dart';
import 'package:gatomix/services/id3_title_artist.dart';

final String _s = Platform.pathSeparator;

const String _legend =
    '#L\tmomento/Electrónica\tmomento/Pop\trock/Rock Clásico en Inglés'
    '\tochenteras/Disco\t\trock/Punk\trock/Heavy Metal\tmomento/HipHop'
    '\tmomento/R&B\tbaladas/Todas\tochenteras/Eurodance\ttropical/Salsa'
    '\trock/Rock Clásico Español\trock/Grunge\ttropical/Cumbia\ttropical/Todas'
    '\tmomento/Reggaetón\ttropical/Merengue\tbaladas/En Español'
    '\ttropical/Bachatas\ttropical/Vallenatos\tfiesta/Electro Fiesta & Guaracha';

DiscogsArtistIndex _miniIndex() {
  final String txt = <String>[
    '#GATOMIX-DISCOGS-CC0 v4',
    _legend,
    'A\tqqz discogs band\t5\t2005\t14\t0',
    'A\tqqz plain artist\t5\t2005\t11\t0',
    '',
  ].join('\n');
  return DiscogsArtistIndex.fromGzipBytes(
    Uint8List.fromList(gzip.encode(utf8.encode(txt))),
  );
}

List<int> _frame(String id, String text) {
  final List<int> data = <int>[0, ...latin1.encode(text)];
  final int n = data.length;
  return <int>[
    ...id.codeUnits,
    (n >> 24) & 0xFF,
    (n >> 16) & 0xFF,
    (n >> 8) & 0xFF,
    n & 0xFF,
    0,
    0,
    ...data,
  ];
}

List<int> _tagged(String title, String artist) {
  final List<int> frames = <int>[
    ..._frame('TIT2', title),
    ..._frame('TPE1', artist),
    ...List<int>.filled(64, 0),
  ];
  final int n = frames.length;
  return <int>[
    0x49, 0x44, 0x33, 3, 0, 0,
    (n >> 21) & 0x7F, (n >> 14) & 0x7F, (n >> 7) & 0x7F, n & 0x7F,
    ...frames,
    ...List<int>.filled(256, 0x55),
  ];
}

void main() {
  late Directory tmp;
  late String root;
  late String mix;

  setUp(() {
    tmp = Directory.systemTemp.createTempSync('gmx_loose_2c_');
    root = '${tmp.path}${_s}Music${_s}ReGenial';
    mix = '$root${_s}Varios';
    Directory(mix).createSync(recursive: true);
    debugVibeRootOverride = root;
    debugTrackGenreIndexPath = '${tmp.path}${_s}idx.json';
    debugVibeHubStatePath = '${tmp.path}${_s}automix_state.json';
    debugStationSessionsPath = '${tmp.path}${_s}sessions.json';
    debugDownloadsDirOverride = () => '${tmp.path}${_s}Downloads';
    debugDiscogsIndexOverride = null;
    debugDiscogsLoader = null;
    debugDiscogsLoadAttempts = 0;
    debugForgetTrackDnaMemory();
    debugClearId3Cache();
    id3CacheClock = DateTime.now;
  });

  tearDown(() {
    debugVibeRootOverride = null;
    debugTrackGenreIndexPath = null;
    debugVibeHubStatePath = null;
    debugStationSessionsPath = null;
    debugDownloadsDirOverride = null;
    debugDiscogsIndexOverride = null;
    debugDiscogsLoader = null;
    debugDiscogsLoadAttempts = 0;
    debugClearId3Cache();
    id3CacheClock = DateTime.now;
    try {
      tmp.deleteSync(recursive: true);
    } catch (_) {}
  });

  void write(String path, List<int> bytes) {
    File(path)
      ..createSync(recursive: true)
      ..writeAsBytesSync(bytes);
  }

  testWidgets(
    'ID3 TTL: entrada vacia expira a los 45 s, se poda al escribir y no deja Timer',
    (WidgetTester tester) async {
      DateTime now = DateTime(2026, 12, 21, 9, 0, 0);
      id3CacheClock = () => now;

      final String p1 = '$mix${_s}sin_id3_a.mp3';
      final String p2 = '$mix${_s}sin_id3_b.mp3';
      write(p1, List<int>.filled(32, 1));
      write(p2, List<int>.filled(32, 2));

      await tester.pumpWidget(const MaterialApp(home: SizedBox.shrink()));

      final first = await tester.runAsync(() => loadId3TitleArtist(p1));
      expect(first!.title, isEmpty);
      expect(first.artist, isEmpty);
      expect(debugId3CacheLength, 1);

      // Reescribimos con ID3 real: antes de 45 s sigue saliendo del cache.
      write(p1, _tagged('Tema Nuevo', 'Artista Nuevo'));
      now = now.add(const Duration(seconds: 44));
      final cached = await tester.runAsync(() => loadId3TitleArtist(p1));
      expect(cached!.artist, isEmpty);

      // Al llegar a 45 s: leer otra pista poda la entrada vencida al escribir.
      now = now.add(const Duration(seconds: 1));
      await tester.runAsync(() => loadId3TitleArtist(p2));
      expect(debugId3CacheLength, 1);

      // Y leer p1 tras >= 45 s vuelve a disco y recoge el ID3 nuevo.
      final fresh = await tester.runAsync(() => loadId3TitleArtist(p1));
      expect(fresh!.artist, 'Artista Nuevo');
      expect(fresh.title, 'Tema Nuevo');
      // Al salir de testWidgets no debe quedar ningun Timer pendiente.
    },
  );

  test(
    'fase 2 no pisa genero manual:true fijado durante la reclasificacion y si actualiza el resto',
    () async {
      final String manualPath = '$mix${_s}zzqq manual track.mp3';
      final String autoPath = '$mix${_s}zzqq auto track.mp3';
      write(manualPath, _tagged('Song A', 'Qqz Discogs Band'));
      write(autoPath, _tagged('Song B', 'Qqz Discogs Band'));

      final Completer<DiscogsArtistIndex?> gate =
          Completer<DiscogsArtistIndex?>();
      debugDiscogsLoader = () => gate.future;

      final ProviderContainer c = ProviderContainer();
      addTearDown(c.dispose);
      final VibeHubNotifier hub = c.read(vibeHubProvider.notifier);

      final List<VibeGenre> genres = await scanVibeGenres(root);
      // Fase 1 termina sin esperar a Discogs (gate sigue sin completar).
      await hub.adoptGenres(genres, root: root);
      expect(gate.isCompleted, isFalse);
      expect(hub.isLooseTrack(manualPath), isTrue);
      expect(hub.isLooseTrack(autoPath), isTrue);

      // Mientras fase 2 esta en vuelo, el usuario cambia manualmente manualPath.
      final bool ok = await hub.setManualGenre(manualPath, 'rock', 'Grunge');
      expect(ok, isTrue);

      // Ahora fase 2 termina con Discogs (que clasifica ambos como Cumbia).
      gate.complete(_miniIndex());
      await hub.looseClassifySettled;

      final List<String> grunge = await hub.stationTracksFor('rock', <String>[
        'Grunge',
      ]);
      final List<String> cumbia = await hub.stationTracksFor(
        'tropical',
        <String>['Cumbia'],
      );
      expect(grunge.any((String p) => p.endsWith('zzqq manual track.mp3')), isTrue);
      expect(cumbia.any((String p) => p.endsWith('zzqq manual track.mp3')), isFalse);
      expect(cumbia.any((String p) => p.endsWith('zzqq auto track.mp3')), isTrue);

      final TrackGenreIndex idx = TrackGenreIndex.read(debugTrackGenreIndexPath!);
      expect(idx.isManual(manualPath), isTrue);
    },
  );

  test(
    'guard de generacion: nueva clasificacion invalida fase 2 anterior',
    () async {
      final String p1 = '$mix${_s}zzqq vieja.mp3';
      write(p1, _tagged('Vieja', 'Qqz Discogs Band'));

      final Completer<DiscogsArtistIndex?> gate1 =
          Completer<DiscogsArtistIndex?>();
      final Completer<DiscogsArtistIndex?> gate2 =
          Completer<DiscogsArtistIndex?>();
      int calls = 0;
      debugDiscogsLoader = () => (++calls == 1 ? gate1.future : gate2.future);

      final ProviderContainer c = ProviderContainer();
      addTearDown(c.dispose);
      final VibeHubNotifier hub = c.read(vibeHubProvider.notifier);

      final List<VibeGenre> g1 = await scanVibeGenres(root);
      await hub.adoptGenres(g1, root: root);

      // Segunda clasificacion sin p1 (borramos p1 y agregamos otra pista).
      File(p1).deleteSync();
      final String p2 = '$mix${_s}Marc Anthony - Vivir Mi Vida.mp3';
      write(p2, List<int>.filled(64, 1));
      final List<VibeGenre> g2 = await scanVibeGenres(root);
      await hub.adoptGenres(g2, root: root);

      // Termina la corrida 2 primero.
      gate2.complete(_miniIndex());
      await hub.looseClassifySettled;

      // Ahora completa la corrida 1 vieja: no debe pisar _virtual ni stations.
      gate1.complete(_miniIndex());
      await Future<void>.delayed(const Duration(milliseconds: 20));

      expect(hub.isLooseTrack(p1), isFalse);
      expect(hub.isLooseTrack(p2), isTrue);
      final GenreStation tropical = c
          .read(vibeHubProvider)
          .stations
          .firstWhere((GenreStation s) => s.key == 'tropical');
      expect(tropical.count, 1);
    },
  );

  test(
    'guard de dispose: descartar el provider con fase 2 en vuelo no lanza ni escribe',
    () async {
      final String p = '$mix${_s}zzqq dispose.mp3';
      write(p, _tagged('Song', 'Qqz Discogs Band'));

      final Completer<DiscogsArtistIndex?> gate =
          Completer<DiscogsArtistIndex?>();
      debugDiscogsLoader = () => gate.future;

      final ProviderContainer c = ProviderContainer();
      final VibeHubNotifier hub = c.read(vibeHubProvider.notifier);
      final List<VibeGenre> genres = await scanVibeGenres(root);
      await hub.adoptGenres(genres, root: root);

      final Future<void> settled = hub.looseClassifySettled;
      c.dispose();
      gate.complete(_miniIndex());
      await expectLater(settled, completes);
    },
  );

  // LOOSE-2c-FIX-B: helpers de lectura del indice en disco.
  Map<String, dynamic> idxTracks() {
    final String p = debugTrackGenreIndexPath!;
    if (!File(p).existsSync()) return <String, dynamic>{};
    final Object? raw = jsonDecode(File(p).readAsStringSync());
    final Object? t = raw is Map ? raw['tracks'] : null;
    return t is Map ? Map<String, dynamic>.from(t) : <String, dynamic>{};
  }

  Map<String, dynamic>? idxEntry(Map<String, dynamic> tr, String suffix) {
    for (final dynamic e in tr.values) {
      if (e is Map && (e['path'] as String).endsWith(suffix)) {
        return Map<String, dynamic>.from(e);
      }
    }
    return null;
  }

  /// Carpeta temporal nueva por intento (la fase 2 escribe el indice).
  ({String root, String mix}) freshCase() {
    final Directory d = Directory.systemTemp.createTempSync('gmx_loose_2c_b_');
    final String rt = '${d.path}${_s}Music${_s}ReGenial';
    final String mx = '$rt${_s}Varios';
    Directory(mx).createSync(recursive: true);
    debugVibeRootOverride = rt;
    debugTrackGenreIndexPath = '${d.path}${_s}idx.json';
    debugVibeHubStatePath = '${d.path}${_s}automix_state.json';
    debugStationSessionsPath = '${d.path}${_s}sessions.json';
    addTearDown(() {
      try {
        d.deleteSync(recursive: true);
      } catch (_) {}
    });
    return (root: rt, mix: mx);
  }

  // LOOSE-2c-FIX-B: entre la lectura inicial del indice en la fase 2 y su
  // idx.write() final, otra escritura (no manual) y un manual:true llegan al
  // disco. Se barre el retardo porque el instante exacto depende del equipo;
  // con ~40 pistas la ventana cae entre ~25 y ~55 ms tras soltar Discogs.
  test(
    'FIX-B: fase 2 no pisa escrituras concurrentes del indice (otra escritura y manual:true)',
    () async {
      final List<String> perdidas = <String>[];
      for (int ms = 0; ms <= 90; ms += 2) {
        final ({String root, String mix}) cs = freshCase();
        for (int k = 0; k < 40; k++) {
          write(
            '${cs.mix}${_s}zzqq sonda $k.mp3',
            _tagged('S', 'Qqz Discogs Band'),
          );
        }
        final String otherPath = '${cs.mix}${_s}zzqq otra pista.mp3';
        final String manualPath = '${cs.mix}${_s}zzqq manual track.mp3';
        write(otherPath, _tagged('Song A', 'Qqz Discogs Band'));
        write(manualPath, _tagged('Song B', 'Qqz Discogs Band'));
        final Completer<DiscogsArtistIndex?> gate =
            Completer<DiscogsArtistIndex?>();
        debugDiscogsLoader = () => gate.future;
        final ProviderContainer c = ProviderContainer();
        final VibeHubNotifier hub = c.read(vibeHubProvider.notifier);
        final List<VibeGenre> genres = await scanVibeGenres(cs.root);
        await hub.adoptGenres(genres, root: cs.root);
        gate.complete(_miniIndex());
        if (ms > 0) {
          await Future<void>.delayed(Duration(milliseconds: ms));
        }
        // Otra escritura concurrente (nivel 1, no manual) con mtime real.
        final TrackGenreIndex other = TrackGenreIndex.read(
          debugTrackGenreIndexPath!,
        );
        other.put(
          otherPath,
          File(otherPath).statSync().modified.millisecondsSinceEpoch,
          const TrackGenre('rock', 'Punk', 1),
        );
        await other.write();
        // Y una eleccion manual:true del usuario.
        expect(await hub.setManualGenre(manualPath, 'rock', 'Grunge'), isTrue);
        await hub.looseClassifySettled;
        await Future<void>.delayed(const Duration(milliseconds: 30));
        final Map<String, dynamic> tr = idxTracks();
        final Map<String, dynamic>? o = idxEntry(tr, 'zzqq otra pista.mp3');
        final Map<String, dynamic>? m = idxEntry(tr, 'zzqq manual track.mp3');
        if (o?['subGenreId'] != 'Punk') {
          perdidas.add('otra@${ms}ms=$o');
        }
        if (m?['manual'] != true || m?['subGenreId'] != 'Grunge') {
          perdidas.add('manual@${ms}ms=$m');
        }
        c.dispose();
      }
      expect(
        perdidas,
        isEmpty,
        reason: 'la fase 2 piso escrituras concurrentes del indice',
      );
    },
  );

  test('FIX-B: dispose con fase 2 en vuelo no escribe el indice', () async {
    final String p = '$mix${_s}zzqq dispose idx.mp3';
    write(p, _tagged('Song', 'Qqz Discogs Band'));
    final Completer<DiscogsArtistIndex?> gate =
        Completer<DiscogsArtistIndex?>();
    debugDiscogsLoader = () => gate.future;
    final ProviderContainer c = ProviderContainer();
    final VibeHubNotifier hub = c.read(vibeHubProvider.notifier);
    final List<VibeGenre> genres = await scanVibeGenres(root);
    await hub.adoptGenres(genres, root: root);
    final Future<void> settled = hub.looseClassifySettled;
    c.dispose();
    gate.complete(_miniIndex());
    await settled;
    await Future<void>.delayed(const Duration(milliseconds: 30));
    expect(
      idxTracks(),
      isEmpty,
      reason: 'tras dispose la fase 2 no debe escribir el indice',
    );
  });
}
