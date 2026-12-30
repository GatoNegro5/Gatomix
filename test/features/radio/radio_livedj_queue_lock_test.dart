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
import 'package:gatomix/providers/livedj_provider.dart';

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
  });
}
