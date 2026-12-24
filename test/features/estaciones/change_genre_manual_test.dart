// LOOSE-3a: entradas manuales (manual: true) en TrackGenreIndex,
// VibeHubNotifier.setManualGenre / isLooseTrack y ChangeGenreDialog.
// Todo en %TEMP%, sin red ni audio; nunca toca ReGenial.
import 'dart:convert';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:gatomix/core/gatomix_store.dart' show debugForgetTrackDnaMemory;
import 'package:gatomix/core/genre_stations.dart';
import 'package:gatomix/features/estaciones/change_genre_dialog.dart';
import 'package:gatomix/providers/session_provider.dart';
import 'package:gatomix/providers/vibe_hub_provider.dart';

final String _s = Platform.pathSeparator;

Map<String, dynamic> _entry(String idxPath, String track) {
  final Map<String, dynamic> doc =
      jsonDecode(File(idxPath).readAsStringSync()) as Map<String, dynamic>;
  final Map<String, dynamic> tracks =
      (doc['tracks'] as Map).cast<String, dynamic>();
  return (tracks[stationPathKey(track)] as Map).cast<String, dynamic>();
}

void _writeRaw(String idxPath, String track, Map<String, Object?> e) {
  File(idxPath).writeAsStringSync(
    jsonEncode(<String, Object?>{
      'schema': 3,
      'tracks': <String, Object?>{stationPathKey(track): e},
    }),
  );
}

void main() {
  late Directory tmp;
  late String idxPath;

  setUp(() {
    tmp = Directory.systemTemp.createTempSync('gmx_change_genre_');
    idxPath = '${tmp.path}${_s}idx.json';
  });
  tearDown(() {
    try {
      tmp.deleteSync(recursive: true);
    } catch (_) {}
  });

  String mk(String name, [int bytes = 300]) {
    final String p = '${tmp.path}${_s}Music${_s}Varios$_s$name';
    File(p)
      ..createSync(recursive: true)
      ..writeAsBytesSync(List<int>.filled(bytes, 5));
    return p;
  }

  group('TrackGenreIndex manual', () {
    test('manual sobrevive a cambio de mtime y a version distinta', () {
      final String p = mk('a.mp3');
      _writeRaw(idxPath, p, <String, Object?>{
        'path': p,
        'mtime': 1,
        'stationId': 'rock',
        'subGenreId': 'Grunge',
        'level': 0,
        'v': 2,
        'manual': true,
      });
      final TrackGenreIndex idx = TrackGenreIndex.read(idxPath);
      final TrackGenre? g = idx.lookup(p, 999999);
      expect(g, isNotNull);
      expect(g!.stationId, 'rock');
      expect(g.subGenreId, 'Grunge');
      expect(idx.isManual(p), isTrue);
    });

    test('entrada vieja sin manual: igual que antes', () {
      final String p = mk('b.mp3');
      _writeRaw(idxPath, p, <String, Object?>{
        'path': p,
        'mtime': 1,
        'stationId': 'rock',
        'subGenreId': 'Grunge',
        'level': 2,
        'v': 3,
      });
      final TrackGenreIndex idx = TrackGenreIndex.read(idxPath);
      expect(idx.lookup(p, 2), isNull);
      expect(idx.lookup(p, 1)!.subGenreId, 'Grunge');
      expect(idx.isManual(p), isFalse);
    });

    test('put manual serializa manual:true; put normal no lo pisa', () async {
      final String p = mk('c.mp3');
      final TrackGenreIndex idx = TrackGenreIndex(idxPath);
      idx.put(p, 5, const TrackGenre('tropical', 'Salsa', 0), manual: true);
      await idx.write();
      expect(_entry(idxPath, p)['manual'], isTrue);
      idx.put(p, 6, const TrackGenre('rock', 'Grunge', 2));
      await idx.write();
      final Map<String, dynamic> e = _entry(idxPath, p);
      expect(e['stationId'], 'tropical');
      expect(e['subGenreId'], 'Salsa');
      expect(e['manual'], isTrue);
      // Reasignar manual otra vez si actualiza.
      idx.put(p, 7, const TrackGenre('baladas', 'Todas', 0), manual: true);
      expect(idx.lookup(p, 0)!.stationId, 'baladas');
    });

    test('put normal no escribe la clave manual', () async {
      final String p = mk('d.mp3');
      final TrackGenreIndex idx = TrackGenreIndex(idxPath);
      idx.put(p, 5, const TrackGenre('tropical', 'Salsa', 2));
      await idx.write();
      expect(_entry(idxPath, p).containsKey('manual'), isFalse);
    });

    test('registerSavedTrack no pisa una entrada manual', () async {
      final String p = mk('e.mp3');
      final TrackGenreIndex idx = TrackGenreIndex(idxPath);
      idx.put(p, 5, const TrackGenre('rock', 'Grunge', 0), manual: true);
      await idx.write();
      await registerSavedTrack(
        idxPath,
        '${tmp.path}${_s}Music',
        p,
        stationId: 'tropical',
        subGenreId: 'Salsa',
      );
      final Map<String, dynamic> e = _entry(idxPath, p);
      expect(e['stationId'], 'rock');
      expect(e['manual'], isTrue);
    });

    test('classifyTracks respeta manual con tags y con Discogs', () async {
      final String p = mk('Qqz Manual - Song.mp3');
      final String q = mk('Qqz Other - Song.mp3');
      final TrackGenreIndex idx = TrackGenreIndex(idxPath);
      idx.put(p, 1, const TrackGenre('rock', 'Grunge', 0), manual: true);
      int discogsCalls = 0;
      final TrackGenreBuckets b = await classifyTracks(
        <String>[p, q],
        root: '${tmp.path}${_s}Music',
        index: idx,
        mtimeOf: (String x) async => 42,
        tagsOf: (String x) =>
          stationPathKey(x) == stationPathKey(p)
          ? const TrackTagHint(genre: 'Salsa')
          : null,
        id3ArtistOf: (String x) => 'Qqz Other',
        discogsLookup: (String a, {String? title}) {
          discogsCalls++;
          return (label: 'tropical/Cumbia', minYear: null);
        },
      );
      expect(b.tracksFor('rock', <String>['Grunge']), contains(p));
      expect(b.tracksFor('tropical', <String>['Salsa']), isNot(contains(p)));
      expect(b.tracksFor('tropical', <String>['Cumbia']), contains(q));
      expect(discogsCalls, 1);
      expect(idx.lookup(p, 0)!.subGenreId, 'Grunge');
      expect(idx.isManual(p), isTrue);
    });

    test('buckets: movePath mueve por ruta normalizada', () {
      final TrackGenreBuckets b = TrackGenreBuckets();
      b.add('C:\\M\\Mix\\Uno.mp3', const TrackGenre('tropical', 'Salsa', 2));
      b.add('C:\\M\\Mix\\Dos.mp3', const TrackGenre(null, null, 4));
      expect(
        b.movePath('c:/m/mix/uno.mp3', const TrackGenre('rock', 'Grunge', 0)),
        isTrue,
      );
      expect(b.tracksFor('tropical', <String>['Salsa']), isEmpty);
      expect(b.tracksFor('rock', <String>['Grunge']), <String>[
        'C:\\M\\Mix\\Uno.mp3',
      ]);
      expect(
        b.movePath('C:\\M\\Mix\\Dos.mp3', const TrackGenre('rock', 'Grunge', 0)),
        isTrue,
      );
      expect(b.unknown, isEmpty);
      expect(b.counts()['rock']!['Grunge'], 2);
      expect(b.containsPath('C:/M/MIX/dos.mp3'), isTrue);
      expect(
        b.movePath('C:\\M\\Mix\\nada.mp3', const TrackGenre('rock', 'Grunge', 0)),
        isFalse,
      );
    });
  });

  group('VibeHubNotifier.setManualGenre', () {
    late String root;
    late String mix;

    setUp(() {
      root = '${tmp.path}${_s}Music${_s}ReGenial';
      mix = '$root${_s}Varios';
      Directory('$root${_s}Salsa').createSync(recursive: true);
      Directory(mix).createSync(recursive: true);
      debugVibeRootOverride = root;
      debugTrackGenreIndexPath = idxPath;
      debugVibeHubStatePath = '${tmp.path}${_s}automix_state.json';
      debugStationSessionsPath = '${tmp.path}${_s}sessions.json';
      debugDownloadsDirOverride = () => '${tmp.path}${_s}Downloads';
      debugForgetTrackDnaMemory();
    });
    tearDown(() {
      debugVibeRootOverride = null;
      debugTrackGenreIndexPath = null;
      debugVibeHubStatePath = null;
      debugStationSessionsPath = null;
      debugDownloadsDirOverride = null;
    });

    bool has(List<String> l, String name) =>
        l.any((String p) => p.endsWith('$_s$name'));

    test('valida destino, persiste manual, mueve _virtual y no toca el mp3',
        () async {
      final String p = '$mix${_s}zzqq manual uno.mp3';
      File(p).writeAsBytesSync(List<int>.filled(300, 9));
      final List<int> before = File(p).readAsBytesSync();
      final DateTime mtBefore = File(p).statSync().modified;
      final ProviderContainer c = ProviderContainer();
      addTearDown(c.dispose);
      final VibeHubNotifier hub = c.read(vibeHubProvider.notifier);
      await hub.refresh();
      expect(hub.isLooseTrack(p), isTrue);
      expect(hub.isLooseTrack('$root${_s}Salsa${_s}no.mp3'), isFalse);
      expect(hub.isLooseTrack(p.replaceAll('\\', '/').toUpperCase()), isTrue);

      expect(await hub.setManualGenre(p, 'rock', 'NoExiste'), isFalse);
      expect(await hub.setManualGenre(p, 'nada', 'Salsa'), isFalse);
      expect(File(idxPath).existsSync() ? _entry(idxPath, p).containsKey('manual') : false, isFalse);

      expect(await hub.setManualGenre(p, 'rock', 'Grunge'), isTrue);
      final Map<String, dynamic> e = _entry(idxPath, p);
      expect(e['manual'], isTrue);
      expect(e['stationId'], 'rock');
      expect(e['subGenreId'], 'Grunge');
      expect(File(p).readAsBytesSync(), before);
      expect(File(p).statSync().modified, mtBefore);

      expect(
        has(await hub.stationTracksFor('rock', <String>['Grunge']),
            'zzqq manual uno.mp3'),
        isTrue,
      );
      final List<GenreStation> st = c.read(vibeHubProvider).stations;
      final GenreStation rock = st.firstWhere((GenreStation s) => s.key == 'rock');
      expect(rock.count, greaterThanOrEqualTo(1));

      // Reescaneo: sigue en Grunge.
      await hub.refresh();
      expect(
        has(await hub.stationTracksFor('rock', <String>['Grunge']),
            'zzqq manual uno.mp3'),
        isTrue,
      );
    });
  });

  group('ChangeGenreDialog', () {
    testWidgets('7 estaciones, 36 subgeneros, actual resaltado y 1 toque',
        (WidgetTester tester) async {
      tester.view.physicalSize = const Size(900, 4000);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      (String, String)? result;
      await tester.pumpWidget(
        MaterialApp(
          home: Builder(
            builder: (BuildContext context) => TextButton(
              onPressed: () async {
                result = await ChangeGenreDialog.show(
                  context,
                  currentStationId: 'tropical',
                  currentSubGenreId: 'Salsa',
                );
              },
              child: const Text('abrir'),
            ),
          ),
        ),
      );
      await tester.tap(find.text('abrir'));
      await tester.pumpAndSettle();
      int subs = 0;
      for (final UniversalStation st in kUniversalStations) {
        expect(find.byKey(Key('change-genre-station-${st.key}')), findsOneWidget);
        for (final StationSub sub in st.subs) {
          if (isHiddenFallbackSub(sub.label)) {
            expect(
              find.byKey(Key('change-genre-${st.key}-${sub.label}')),
              findsNothing,
              reason: '${st.key}/${sub.label}',
            );
            continue;
          }
          expect(
            find.byKey(Key('change-genre-${st.key}-${sub.label}')),
            findsOneWidget,
            reason: '${st.key}/${sub.label}',
          );
          subs++;
        }
      }
      expect(kUniversalStations.length, 8);
      // 2026-12-24: 8 estaciones, 32 subgeneros visibles (sin 'Todas').
      expect(subs, 32);
      expect(
        kUniversalStations.fold<int>(
          0,
          (int n, UniversalStation s) =>
              n + stationVisibleSubs(s.subs.map((StationSub x) => x.label)).length,
        ),
        subs,
      );
      final ChangeGenreDialog dlg = tester.widget<ChangeGenreDialog>(
        find.byType(ChangeGenreDialog),
      );
      expect(dlg.currentStationId, 'tropical');
      expect(dlg.currentSubGenreId, 'Salsa');
      expect(
        find.descendant(
          of: find.byKey(const Key('change-genre-tropical-Salsa')),
          matching: find.byKey(const Key('change-genre-current')),
        ),
        findsOneWidget,
      );
      await tester.tap(find.byKey(const Key('change-genre-rock-Grunge')));
      await tester.pumpAndSettle();
      expect(result, ('rock', 'Grunge'));
      expect(find.byType(ChangeGenreDialog), findsNothing);
    });
  });
}
