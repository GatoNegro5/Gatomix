// #11C2 RADIO-LIVEDJ-QUEUE-LOCK: Radio conserva el orden exacto en Live DJ
// (lockOrder / preserveOrder) y DESCUBRE intercala sin artista repetido
// consecutivo y en el hueco de mejor afinidad BPM/Energia. Live DJ real sin
// motor de audio, todo en %TEMP%, sin red ni ReGenial.
import 'dart:io';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:gatomix/core/gatomix_store.dart';
import 'package:gatomix/core/persistent_lists.dart';
import 'package:gatomix/core/queue_bpm.dart' show knownBpm;
import 'dart:math';

import 'package:gatomix/core/genre_stations.dart';
import 'package:gatomix/providers/dj_ui_provider.dart' show debugDjUiPath;
import 'package:gatomix/providers/livedj_provider.dart';
import 'package:gatomix/providers/session_provider.dart';
import 'package:gatomix/providers/vibe_hub_provider.dart';

final String _s = Platform.pathSeparator;

class _Live extends LiveDjNotifier {
  _Live(this.session, {this.playing = false, this.current});
  final String session;
  final bool playing;
  final String? current;

  @override
  LiveDjState build() {
    useSessionFile(session);
    return LiveDjState(isPlaying: playing, currentTrackPath: current);
  }
}

class _LiveSeeded extends LiveDjNotifier {
  _LiveSeeded(this.session, this.seed);
  final String session;
  final LiveDjState seed;

  @override
  LiveDjState build() {
    useSessionFile(session);
    return seed;
  }
}
void main() {
  late Directory tmp;

  setUp(() {
    tmp = Directory.systemTemp.createTempSync('gmx_11c2_');
    debugPersistentListsPath = '${tmp.path}${_s}lists.json';
    debugForgetTrackDnaMemory();
  });

  tearDown(() {
    debugPersistentListsPath = null;
    debugForgetTrackDnaMemory();
    try {
      tmp.deleteSync(recursive: true);
    } catch (_) {}
  });

  String song(String name) {
    final String p = '${tmp.path}$_s$name';
    File(p).writeAsBytesSync(<int>[0]);
    return p;
  }

  String base(String p) => p.split(_s).last;

  (ProviderContainer, LiveDjNotifier) live({
    bool playing = false,
    String? current,
  }) {
    final ProviderContainer c = ProviderContainer(
      overrides: <Override>[
        liveDjProvider.overrideWith(
          () => _Live(
            '${tmp.path}${_s}sesion.json',
            playing: playing,
            current: current,
          ),
        ),
      ],
    );
    addTearDown(c.dispose);
    return (c, c.read(liveDjProvider.notifier));
  }

  List<String> queueOf(ProviderContainer c) => <String>[
    for (final File f in c.read(liveDjProvider).queue) base(f.path),
  ];

  // BPM en el nombre, desordenados: el reorden armonico los mueve.
  const List<int> bpms = <int>[
    128, 92, 140, 100, 120, 96, 136, 88, 124, 104, 132, 112, //
  ];
  List<String> station() => <String>[
    for (int i = 0; i < bpms.length; i++)
      song('Tema$i (${bpms[i]} BPM).mp3'),
  ];

  group('loadStation lockOrder', () {
    test('sin lockOrder (Automix/Fiesta) el backfill reordena como antes',
        () async {
      final (ProviderContainer c, LiveDjNotifier n) = live();
      final List<String> q = station();
      final bool ok = await n.loadStation(
        currentPath: q.first,
        queue: <File>[for (final String s in q.sublist(1)) File(s)],
        autoPlay: false,
      );
      expect(ok, isTrue);
      final List<String> before = queueOf(c);
      expect(n.backfillEpochIsNullForTest, isFalse);
      n.backfillBatchForTest();
      expect(queueOf(c), isNot(equals(before)), reason: 'control no vacio');
    });

    test('lockOrder: true conserva el orden exacto aunque lleguen BPMs',
        () async {
      final (ProviderContainer c, LiveDjNotifier n) = live();
      final List<String> q = station();
      final bool ok = await n.loadStation(
        currentPath: q.first,
        queue: <File>[for (final String s in q.sublist(1)) File(s)],
        autoPlay: false,
        lockOrder: true,
      );
      expect(ok, isTrue);
      final List<String> want = <String>[for (final String p in q.sublist(1)) base(p)];
      expect(queueOf(c), want);
      expect(n.backfillEpochIsNullForTest, isTrue);
      n.backfillBatchForTest();
      n.backfillBatchForTest();
      expect(queueOf(c), want);
    });

    test('lockOrder: true sonando (_loadStationLive) tampoco reordena',
        () async {
      final List<String> q = station();
      final (ProviderContainer c, LiveDjNotifier n) = live(
        playing: true,
        current: q.first,
      );
      final bool ok = await n.loadStation(
        queue: <File>[for (final String s in q.sublist(1)) File(s)],
        lockOrder: true,
      );
      expect(ok, isTrue);
      final List<String> want = queueOf(c);
      expect(want.toSet(), <String>{for (final String p in q.sublist(1)) base(p)});
      expect(n.backfillEpochIsNullForTest, isTrue);
      n.backfillBatchForTest();
      expect(queueOf(c), want);
    });

    test('sin lockOrder sonando (_loadStationLive) deja la epoca activa',
        () async {
      final List<String> q = station();
      final (ProviderContainer _, LiveDjNotifier n) = live(
        playing: true,
        current: q.first,
      );
      final bool ok = await n.loadStation(queue: <File>[for (final String s in q.sublist(1)) File(s)]);
      expect(ok, isTrue);
      expect(n.backfillEpochIsNullForTest, isFalse);
    });
  });

  group('addAllTracks preserveOrder', () {
    test('preserveOrder: true anexa el mazo nuevo al final en su orden',
        () async {
      final (ProviderContainer c, LiveDjNotifier n) = live();
      final List<String> q = station();
      await n.loadStation(
        currentPath: q.first,
        queue: <File>[for (final String s in q.sublist(1)) File(s)],
        autoPlay: false,
        lockOrder: true,
      );
      final List<String> before = queueOf(c);
      final List<String> deck = <String>[
        song('Nuevo A (90 BPM).mp3'),
        song('Nuevo B (138 BPM).mp3'),
        song('Nuevo C (100 BPM).mp3'),
        song('Nuevo D (126 BPM).mp3'),
      ];
      n.addAllTracks(<File>[for (final String p in deck) File(p)],
          preserveOrder: true);
      await n.addSettled;
      expect(queueOf(c), <String>[...before, for (final String p in deck) base(p)]);
    });

    test('por defecto (Automix/Fiesta) sigue insertando como antes', () async {
      final (ProviderContainer c, LiveDjNotifier n) = live();
      final List<String> q = station();
      await n.loadStation(
        currentPath: q.first,
        queue: <File>[for (final String s in q.sublist(1)) File(s)],
        autoPlay: false,
      );
      final List<String> before = queueOf(c);
      final List<String> deck = <String>[
        song('Nuevo A (90 BPM).mp3'),
        song('Nuevo B (138 BPM).mp3'),
        song('Nuevo C (100 BPM).mp3'),
        song('Nuevo D (126 BPM).mp3'),
      ];
      n.addAllTracks(<File>[for (final String p in deck) File(p)]);
      await n.addSettled;
      final List<String> after = queueOf(c);
      expect(after.length, before.length + deck.length);
      expect(after.toSet(), <String>{...before, for (final String p in deck) base(p)});
      final List<String> appended = <String>[
        ...before,
        for (final String p in deck) base(p),
      ];
      expect(after, isNot(equals(appended)),
          reason: 'sin preserveOrder la insercion armonica reparte el mazo');
    });
  });

  group('interleaveDiscovery', () {
    Future<void> dna(String p, int level) =>
        saveTrackDna(p, TrackDnaEntry(energyLevel: level));

    test('evita Elefante consecutivo (#8/#9) desplazando al hueco libre',
        () async {
      final (ProviderContainer c, LiveDjNotifier n) = live();
      final List<String> q = <String>[
        song('Suena - inicio.mp3'),
        song('Mana - uno.mp3'),
        song('Soda - dos.mp3'),
        song('Elefante - ocho.mp3'),
        song('Hombres G - cuatro.mp3'),
        song('Enanitos - cinco.mp3'),
        song('Jarabe - seis.mp3'),
      ];
      await n.loadStation(
        currentPath: q.first,
        queue: <File>[for (final String s in q.sublist(1)) File(s)],
        autoPlay: false,
        lockOrder: true,
      );
      final String nueva = song('Elefante - nueve.mp3');
      // every 3: hueco programado 2, entre Soda y Elefante #8 -> choque.
      final int added = n.interleaveDiscovery(<File>[File(nueva)]);
      expect(added, 1);
      expect(queueOf(c), <String>[
        'Mana - uno.mp3',
        'Elefante - nueve.mp3',
        'Soda - dos.mp3',
        'Elefante - ocho.mp3',
        'Hombres G - cuatro.mp3',
        'Enanitos - cinco.mp3',
        'Jarabe - seis.mp3',
      ]);
    });

    test('1 pista nueva va al hueco de mejor afinidad BPM/Energia', () async {
      final (ProviderContainer c, LiveDjNotifier n) = live();
      final List<String> q = <String>[
        song('Suena - inicio (80 BPM).mp3'),
        song('Aa - uno (80 BPM).mp3'),
        song('Bb - dos (80 BPM).mp3'),
        song('Cc - tres (80 BPM).mp3'),
        song('Dd - cuatro (128 BPM).mp3'),
        song('Ee - cinco (128 BPM).mp3'),
        song('Ff - seis (80 BPM).mp3'),
      ];
      for (int i = 0; i < 4; i++) {
        await dna(q[i], 2);
      }
      await dna(q[4], 8);
      await dna(q[5], 8);
      await dna(q[6], 2);
      await n.loadStation(
        currentPath: q.first,
        queue: <File>[for (final String s in q.sublist(1)) File(s)],
        autoPlay: false,
        lockOrder: true,
      );
      final String nueva = song('Gg - nueva (128 BPM).mp3');
      await dna(nueva, 8);
      // every 3: hueco programado 2 (entre 80/nivel 2). Ventana [0..5]:
      // el mejor es 4, entre Dd y Ee (128/nivel 8).
      expect(n.interleaveDiscovery(<File>[File(nueva)]), 1);
      expect(queueOf(c), <String>[
        'Aa - uno (80 BPM).mp3',
        'Bb - dos (80 BPM).mp3',
        'Cc - tres (80 BPM).mp3',
        'Dd - cuatro (128 BPM).mp3',
        'Gg - nueva (128 BPM).mp3',
        'Ee - cinco (128 BPM).mp3',
        'Ff - seis (80 BPM).mp3',
      ]);
    });

    test('varias nuevas: ninguna queda junto a su mismo artista', () async {
      final (ProviderContainer c, LiveDjNotifier n) = live();
      final List<String> q = <String>[
        song('Suena - inicio.mp3'),
        song('Elefante - uno.mp3'),
        song('Mana - dos.mp3'),
        song('Soda - tres.mp3'),
        song('Elefante - cuatro.mp3'),
        song('Hombres G - cinco.mp3'),
        song('Enanitos - seis.mp3'),
        song('Jarabe - siete.mp3'),
        song('Mana - ocho.mp3'),
      ];
      await n.loadStation(
        currentPath: q.first,
        queue: <File>[for (final String s in q.sublist(1)) File(s)],
        autoPlay: false,
        lockOrder: true,
      );
      final List<String> nuevas = <String>[
        song('Elefante - nueva a.mp3'),
        song('Mana - nueva b.mp3'),
      ];
      expect(
        n.interleaveDiscovery(<File>[for (final String p in nuevas) File(p)]),
        2,
      );
      final List<String> after = queueOf(c);
      expect(after.length, q.length - 1 + 2);
      // Orden relativo de las existentes intacto.
      expect(
        <String>[for (final String s in after) if (!s.contains('nueva')) s],
        <String>[for (final String p in q.sublist(1)) base(p)],
      );
      String artist(String s) => s.split(' - ').first.toLowerCase();
      for (int i = 1; i < after.length; i++) {
        expect(artist(after[i]), isNot(artist(after[i - 1])),
            reason: '$after');
      }
    });

    test('un solo artista: inserta sin loop infinito', () async {
      final (ProviderContainer c, LiveDjNotifier n) = live();
      final List<String> q = <String>[
        song('Elefante - inicio.mp3'),
        for (int i = 1; i <= 6; i++) song('Elefante - tema $i.mp3'),
      ];
      await n.loadStation(
        currentPath: q.first,
        queue: <File>[for (final String s in q.sublist(1)) File(s)],
        autoPlay: false,
        lockOrder: true,
      );
      final List<String> nuevas = <String>[
        song('Elefante - nueva a.mp3'),
        song('ELEFANTE - nueva b.mp3'),
      ];
      expect(
        n.interleaveDiscovery(<File>[for (final String p in nuevas) File(p)]),
        2,
      );
      final List<String> after = queueOf(c);
      expect(after.length, 8);
      expect(after.toSet().length, 8);
      expect(
        <String>[for (final String s in after) if (!s.contains('nueva')) s],
        <String>[for (final String p in q.sublist(1)) base(p)],
      );
    });

    test('#CI-FIX-3172: sin BPM/ADN respeta la ranura programada aunque la '
        'ventana incluya un extremo', () {
      int run = 0;
      void check({
        required List<String> names,
        required String? current,
        required List<String> news,
        required int every,
        required List<String> want,
      }) {
        run++;
        String fileName(String name) => 'r${run}_$name.mp3';
        final List<File> q = <File>[
          for (final String name in names) File(song(fileName(name))),
        ];
        final List<File> fresh = <File>[
          for (final String name in news) File(song(fileName(name))),
        ];
        final String? playing =
            current == null ? null : song(fileName(current));
        for (final String path in <String>[
          for (final File f in <File>[...q, ...fresh]) f.path,
          ?playing,
        ]) {
          expect(knownBpm(path), 0, reason: path);
          expect(peekTrackDna(path), isNull, reason: path);
        }
        final ProviderContainer c = ProviderContainer(
          overrides: <Override>[
            liveDjProvider.overrideWith(
              () => _LiveSeeded(
                '${tmp.path}${_s}sesion_$run.json',
                LiveDjState(queue: q, currentTrackPath: playing),
              ),
            ),
          ],
        );
        addTearDown(c.dispose);
        final LiveDjNotifier n = c.read(liveDjProvider.notifier);
        expect(c.read(liveDjProvider).currentTrackPath, playing);
        expect(n.interleaveDiscovery(fresh, every: every), news.length);
        expect(
          queueOf(c),
          <String>[for (final String name in want) fileName(name)],
          reason: 'caso $run',
        );
      }

      // playing == null: la ventana incluye slot 0 y slot == q.length.
      // every 2: huecos programados 1 y 3.
      check(
        names: <String>['a', 'b', 'c', 'd'],
        current: null,
        news: <String>['n1', 'n2'],
        every: 2,
        want: <String>['a', 'n1', 'b', 'n2', 'c', 'd'],
      );
      // Con pista sonando: la ventana incluye el final de la cola.
      check(
        names: <String>['a', 'b', 'c'],
        current: 'suena',
        news: <String>['n1'],
        every: 2,
        want: <String>['a', 'n1', 'b', 'c'],
      );
      // every 3: hueco programado 2.
      check(
        names: <String>['a', 'b', 'c', 'd'],
        current: null,
        news: <String>['n1'],
        every: 3,
        want: <String>['a', 'b', 'n1', 'c', 'd'],
      );
      // Cola vacia y sin pista sonando: cero vecinos.
      check(
        names: <String>[],
        current: null,
        news: <String>['n1'],
        every: 3,
        want: <String>['n1'],
      );
    });

    test('#15: lote de 3 nuevas con BPM 171/171 y llamadas sucesivas: '
        '0 pistas Nueva de internet adyacentes', () async {
      String local(String name) {
        final String p = '${tmp.path}${_s}Musica$_s$name';
        File(p)
          ..createSync(recursive: true)
          ..writeAsBytesSync(List<int>.filled(32, 7));
        return p;
      }

      String nueva(String name) {
        final String p = '${tmp.path}${_s}DESCUBRE$_s$name';
        File(p)
          ..createSync(recursive: true)
          ..writeAsBytesSync(List<int>.filled(32, 9));
        return p;
      }

      bool isNew(String p) =>
          p.replaceAll('\\', '/').toLowerCase().contains('/descubre/');

      final (ProviderContainer c, LiveDjNotifier n) = live();
      final List<String> q = <String>[
        local('Local0 - inicio (120 BPM).mp3'),
        for (int i = 1; i <= 10; i++)
          local('Local$i - pista $i (120 BPM).mp3'),
      ];
      await n.loadStation(
        currentPath: q.first,
        queue: <File>[for (final String s in q.sublist(1)) File(s)],
        autoPlay: false,
        lockOrder: true,
      );

      // Lote de 3 nuevas con el mismo BPM (171/171): antes se pegaban por
      // afinidad BPM=0 entre si.
      final List<String> batch1 = <String>[
        nueva('ArtistaA - Nueva 1 (171 BPM).mp3'),
        nueva('ArtistaB - Nueva 2 (171 BPM).mp3'),
        nueva('ArtistaC - Nueva 3 (171 BPM).mp3'),
      ];
      expect(
        n.interleaveDiscovery(
          <File>[for (final String p in batch1) File(p)],
          every: 2,
        ),
        3,
      );
      // Rondas sucesivas de pumpDiscovery con nuevas ya presentes en la cola.
      final String round2 = nueva('ArtistaD - Nueva 4 (171 BPM).mp3');
      final String round3 = nueva('ArtistaE - Nueva 5 (171 BPM).mp3');
      expect(n.interleaveDiscovery(<File>[File(round2)], every: 2), 1);
      expect(n.interleaveDiscovery(<File>[File(round3)], every: 2), 1);

      final List<String> paths = <String>[
        for (final File f in c.read(liveDjProvider).queue) f.path,
      ];
      expect(paths.length, 10 + 5);
      // Orden relativo de las locales intacto.
      expect(
        <String>[for (final String p in paths) if (!isNew(p)) base(p)],
        <String>[for (final String p in q.sublist(1)) base(p)],
      );
      // Cero pistas de DESCUBRE adyacentes (siempre >= 1 local entre ellas).
      for (int i = 1; i < paths.length; i++) {
        expect(
          isNew(paths[i]) && isNew(paths[i - 1]),
          isFalse,
          reason:
              'dos nuevas pegadas en ${i - 1}/$i: ${paths.map(base).toList()}',
        );
      }

      // Tambien si la pista sonando (playing) es de DESCUBRE, slot 0 se veta.
      final ProviderContainer c2 = ProviderContainer(
        overrides: <Override>[
          liveDjProvider.overrideWith(
            () => _LiveSeeded(
              '${tmp.path}${_s}sesion_playing_disc.json',
              LiveDjState(
                currentTrackPath: nueva('Sonando - Nueva 0 (171 BPM).mp3'),
                queue: <File>[
                  File(local('L1 - a (120 BPM).mp3')),
                  File(local('L2 - b (120 BPM).mp3')),
                  File(local('L3 - c (120 BPM).mp3')),
                ],
              ),
            ),
          ),
        ],
      );
      addTearDown(c2.dispose);
      final LiveDjNotifier n2 = c2.read(liveDjProvider.notifier);
      expect(
        n2.interleaveDiscovery(
          <File>[File(nueva('Siguiente - Nueva 6 (171 BPM).mp3'))],
          every: 1,
        ),
        1,
      );
      expect(
        isNew(c2.read(liveDjProvider).queue.first.path),
        isFalse,
        reason: 'con DESCUBRE sonando, la cabeza de cola no puede ser DESCUBRE',
      );
    });

    test('#15: anti-artista prefijo JACONGA nunca deja par adyacente',
        () async {
      const String a =
          'JACONGA Reggaetón Romántico 2026 - Cuando Es Contigo.mp3';
      const String b =
          'JACONGA - Reggaetón Romántico 2026 - Mi Realidad.mp3';

      for (final (String inQueue, String incoming) in <(String, String)>[
        (a, b),
        (b, a),
      ]) {
        final (ProviderContainer c, LiveDjNotifier n) = live();
        final List<String> q = <String>[
          song('Suena - inicio.mp3'),
          song('Mana - uno.mp3'),
          song('Soda - dos.mp3'),
          song(inQueue),
          song('Hombres G - cuatro.mp3'),
          song('Enanitos - cinco.mp3'),
        ];
        await n.loadStation(
          currentPath: q.first,
          queue: <File>[for (final String s in q.sublist(1)) File(s)],
          autoPlay: false,
          lockOrder: true,
        );
        expect(n.interleaveDiscovery(<File>[File(song(incoming))]), 1);
        final List<String> after = queueOf(c);
        final int ia = after.indexOf(inQueue);
        final int ib = after.indexOf(incoming);
        expect(ia, isNonNegative);
        expect(ib, isNonNegative);
        expect(
          (ia - ib).abs(),
          greaterThan(1),
          reason: 'JACONGA adyacente en $after',
        );
      }
    });
  });

  group('#15 pumpDiscovery sin repetir en el ciclo activo', () {
    test('discoveryCycleExcludedKeys excluye jugadas, sonando y en cola', () {
      const String played = r'C:\Music\DESCUBRE\Tema Ya Sonado.mp3';
      const String playing = r'C:\Music\DESCUBRE\Tema Sonando.mp3';
      const String queued = r'C:\Music\DESCUBRE\Tema En Cola.mp3';
      const String pListPlayed = r'C:\Music\DESCUBRE\Tema Lista.mp3';

      final Set<String> active = discoveryCycleExcludedKeys(
        session: const GenreSession(
          subGenresChecked: <String>['Punk'],
          currentTrackPath: playing,
          remainingQueuePaths: <String>[queued],
          playedPaths: <String>[played],
        ),
        persistentList: const PersistentList(
          order: <String>[],
          played: <String>[pListPlayed],
        ),
      );
      expect(active, contains(stationPathKey(played)));
      expect(active, contains(stationPathKey(playing)));
      expect(active, contains(stationPathKey(queued)));
      expect(active, contains(stationPathKey(pListPlayed)));

      // Ciclo nuevo (sesion y lista reiniciadas): vuelve a estar disponible.
      final Set<String> freshCycle = discoveryCycleExcludedKeys(
        session: const GenreSession(subGenresChecked: <String>['Punk']),
        persistentList: const PersistentList(order: <String>[]),
      );
      expect(freshCycle, isNot(contains(stationPathKey(played))));
      expect(freshCycle, isNot(contains(stationPathKey(pListPlayed))));
    });

    test('pumpDiscovery no reinyecta DESCUBRE ya reproducida hasta ciclo nuevo',
        () async {
      final Directory dir = Directory.systemTemp.createTempSync('gmx_15_cyc_');
      final String root = '${dir.path}${_s}Music${_s}Lib';
      final String nueva =
          '${dir.path}${_s}Music${_s}DESCUBRE${_s}Hit Internet.mp3';
      for (int i = 0; i < 4; i++) {
        File('$root${_s}80s Ingles${_s}New Wave y Punk${_s}Punk $i.mp3')
          ..createSync(recursive: true)
          ..writeAsBytesSync(List<int>.filled(32, 7));
      }
      File(nueva)
        ..createSync(recursive: true)
        ..writeAsBytesSync(List<int>.filled(32, 9));

      debugVibeRootOverride = root;
      debugTrackGenreIndexPath = '${dir.path}${_s}idx.json';
      debugVibeHubStatePath = '${dir.path}${_s}hub.json';
      debugStationSessionsPath = '${dir.path}${_s}sessions.json';
      debugFolderListenPath = '${dir.path}${_s}folders.json';
      debugDjUiPath = '${dir.path}${_s}dj_ui.json';
      final List<VibeGenre> genres = await scanVibeGenres(root);
      debugVibeHubScan = (String _) async => genres;
      debugStationSplit = await scanStationSplit(root, genres);
      debugStationRng = Random(15);
      debugStationPlay = (StationPlan _) async {};
      debugStationFeed = (String k, StationFeed f, int n) async =>
          k == 'ochenteras' ? <String>[nueva] : const <String>[];

      addTearDown(() {
        debugVibeRootOverride = null;
        debugTrackGenreIndexPath = null;
        debugVibeHubStatePath = null;
        debugStationSessionsPath = null;
        debugFolderListenPath = null;
        debugDjUiPath = null;
        debugVibeHubScan = null;
        debugStationSplit = null;
        debugStationRng = null;
        debugStationPlay = null;
        debugStationFeed = null;
        try {
          dir.deleteSync(recursive: true);
        } catch (_) {}
      });

      final List<String> injected = <String>[];
      ProviderContainer makeHub() {
        final ProviderContainer c = ProviderContainer(
          overrides: <Override>[
            liveDjProvider.overrideWith(
              () => _LiveSeeded(
                '${dir.path}${_s}live_${injected.length}.json',
                LiveDjState(),
              ),
            ),
          ],
        );
        addTearDown(c.dispose);
        return c;
      }

      // 1) Arranca estacion y bombea: la pista entra 1 vez.
      final ProviderContainer c1 = makeHub();
      final VibeHubNotifier hub1 = c1.read(vibeHubProvider.notifier);
      await hub1.refresh();
      hub1.restoreDiscoveryFlag(true);
      await hub1.playStation('ochenteras', <String>['Punk']);
      await Future<void>.delayed(const Duration(milliseconds: 250));
      await hub1.stationsSettled;
      final List<File> q1 = c1.read(liveDjProvider).queue;
      expect(
        q1.any((File f) => stationPathKey(f.path) == stationPathKey(nueva)),
        isTrue,
        reason: 'la pista nueva debe entrar en el primer bombeo',
      );
      injected.add(nueva);

      // 2) La pista nueva suena y termina (noteTrackChange la pasa a played).
      await hub1.noteTrackChange(
        nueva,
        '$root${_s}80s Ingles${_s}New Wave y Punk${_s}Punk 0.mp3',
        <String>['$root${_s}80s Ingles${_s}New Wave y Punk${_s}Punk 1.mp3'],
      );
      await hub1.stationsSettled;

      // 3) Nuevo contenedor (simula RAM limpia sin _discoveryUsed) en el mismo
      // ciclo activo: pumpDiscovery NO debe reinyectar la pista ya reproducida.
      final ProviderContainer c2 = makeHub();
      final VibeHubNotifier hub2 = c2.read(vibeHubProvider.notifier);
      await hub2.refresh();
      hub2.restoreDiscoveryFlag(true);
      await hub2.playStation('ochenteras', <String>['Punk']);
      await Future<void>.delayed(const Duration(milliseconds: 250));
      await hub2.stationsSettled;
      final int again = await hub2.pumpDiscovery();
      expect(
        again,
        0,
        reason: 'ya reproducida en este ciclo: no puede reinyectarse',
      );

      // 4) Reinicio de ciclo (resetActivePersistentList): vuelve a poder entrar.
      await hub2.resetActivePersistentList();
      await hub2.playStation('ochenteras', <String>['Punk']);
      await Future<void>.delayed(const Duration(milliseconds: 250));
      await hub2.stationsSettled;
      final List<File> qReset = c2.read(liveDjProvider).queue;
      expect(
        qReset.any((File f) => stationPathKey(f.path) == stationPathKey(nueva)),
        isTrue,
        reason: 'al iniciar ciclo nuevo la pista vuelve a poder entrar',
      );
    });
  });
}
