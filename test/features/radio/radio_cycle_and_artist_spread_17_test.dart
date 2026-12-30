// #17 RADIO-CYCLE-PERSIST-AND-ARTIST-SPREAD: persistencia real del ciclo al
// cambiar de estacion (Tropical -> Momento -> Tropical) sin carreras ni
// repeticion de pistas ya escuchadas, y dispersion de artistas en el mazo de
// Radio (Artist Spreading). 100 % en %TEMP%, sin red ni ReGenial.
import 'dart:io';
import 'dart:math';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:gatomix/core/genre_stations.dart';
import 'package:gatomix/core/persistent_lists.dart';
import 'package:gatomix/providers/vibe_hub_provider.dart';

void main() {
  group('#17A persistencia real de ciclo Tropical -> Momento -> Tropical', () {
    late Directory tmp;
    final Map<String, List<String>> lib = <String, List<String>>{
      'Cumbias': <String>[
        '/m/Cumbias/Papaya Dada - Amapola.mp3',
        '/m/Cumbias/Sonora Dinamita - Mil Horas.mp3',
        '/m/Cumbias/Los Angeles Azules - Como Te Voy A Olvidar.mp3',
        '/m/Cumbias/Selena - Como La Flor.mp3',
      ],
      'Actualidad Español': <String>[
        '/m/Actualidad/Karol G - Provenza.mp3',
        '/m/Actualidad/Feid - Feliz Cumpleanos Ferxxo.mp3',
        '/m/Actualidad/Bad Bunny - Monaco.mp3',
      ],
    };
    final List<StationPlan> plays = <StationPlan>[];
    StationLive live = const StationLive(null, 0, <String>[]);

    setUp(() {
      tmp = Directory.systemTemp.createTempSync('gmx_17_cycle_');
      PersistentListsStore.debugForgetAll();
      debugPersistentListsPath =
          '${tmp.path}${Platform.pathSeparator}persistent_lists.json';
      debugStationSessionsPath =
          '${tmp.path}${Platform.pathSeparator}gatomix_genre_sessions.json';
      debugStationRng = Random(17);
      debugStationCollect = (List<String> subs) async => <String>[
        for (final String s in subs) ...?lib[s],
      ];
      debugStationPlay = (StationPlan p) async => plays.add(p);
      debugStationLive = () => live;
      plays.clear();
      live = const StationLive(null, 0, <String>[]);
    });

    tearDown(() {
      debugPersistentListsPath = null;
      debugStationSessionsPath = null;
      debugStationRng = null;
      debugStationCollect = null;
      debugStationPlay = null;
      debugStationLive = null;
      PersistentListsStore.debugForgetAll();
      try {
        tmp.deleteSync(recursive: true);
      } catch (_) {}
    });

    test('pista escuchada en Tropical nunca reaparece tras cambiar rapido a '
        'Momento y volver (ni tras recrear contenedor desde disco)', () async {
      final ProviderContainer c1 = ProviderContainer();
      addTearDown(c1.dispose);
      final VibeHubNotifier hub1 = c1.read(vibeHubProvider.notifier);

      // 1) Arranca Tropical (4 pistas).
      expect(await hub1.playStation('tropical', <String>['Cumbias']), 4);
      final StationPlan t1 = plays.last;
      final String heard = t1.currentTrackPath!;
      final String tNext = t1.queue.first;
      final List<String> tRest = t1.queue.sublist(1);
      expect(t1.queue, isNot(contains(heard)));

      // 2) Live DJ ya avanzo de la pista 1 (heard) a la pista 2 (tNext) en el
      // segundo 30, y el usuario cambia RAPIDO a Musica del Momento sin esperar
      // que noteTrackChange termine primero.
      live = StationLive(tNext, 30000, tRest);
      expect(
        await hub1.playStation('momento', <String>['Actualidad Español']),
        3,
      );
      final StationPlan m1 = plays.last;
      live = StationLive(m1.currentTrackPath, 5000, m1.queue);

      // 3) Vuelve inmediatamente a Tropical en el mismo contenedor:
      // heard NO puede estar ni en currentTrackPath ni en queue.
      expect(await hub1.playStation('tropical', <String>['Cumbias']), 4);
      final StationPlan tBack1 = plays.last;
      expect(tBack1.resumed, isTrue);
      expect(tBack1.currentTrackPath, tNext);
      expect(tBack1.positionMs, 30000);
      expect(tBack1.played, contains(heard));
      expect(tBack1.queue, isNot(contains(heard)));
      await hub1.stationsSettled;

      // 4) Recrear contenedor desde disco (simula reinicio de app) y volver
      // a Tropical: heard sigue en played y fuera del mazo pendiente.
      PersistentListsStore.debugForgetAll();
      final ProviderContainer c2 = ProviderContainer();
      addTearDown(c2.dispose);
      final VibeHubNotifier hub2 = c2.read(vibeHubProvider.notifier);
      expect(await hub2.playStation('tropical', <String>['Cumbias']), 4);
      final StationPlan tBack2 = plays.last;
      expect(tBack2.currentTrackPath, tNext);
      expect(tBack2.played, contains(heard));
      expect(tBack2.queue, isNot(contains(heard)));

      // 5) Agotar el 100 % de Tropical (pistas restantes): solo entonces el
      // ciclo se reinicia y heard vuelve a poder sonar.
      String? cur = tBack2.currentTrackPath;
      List<String> rem = List<String>.from(tBack2.queue);
      while (cur != null) {
        final String? nxt = rem.isEmpty ? null : rem.removeAt(0);
        await hub2.noteTrackChange(cur, nxt, List<String>.from(rem));
        cur = nxt;
      }
      live = const StationLive(null, 0, <String>[]);
      expect(await hub2.playStation('tropical', <String>['Cumbias']), 4);
      final StationPlan tCycle2 = plays.last;
      expect(tCycle2.played, isEmpty);
      final Set<String> allCycle2 = <String>{
        if (tCycle2.currentTrackPath != null) tCycle2.currentTrackPath!,
        ...tCycle2.queue,
      };
      expect(allCycle2, contains(heard));
      expect(allCycle2.length, 4);
    });
  });

  group('#17B dispersion de artistas en mazo Radio (Artist Spreading)', () {
    test('Aventura 125 BPM x3 + otros artistas 125-127 BPM: 0 consecutivas, '
        'cooldown verificado y mazo 100 % integro', () {
      final Map<String, double> bpms = <String, double>{
        '/m/Bachatas/Aventura - Obsesion.mp3': 125,
        '/m/Bachatas/Aventura ft. Don Omar - Ella y Yo.mp3': 125,
        '/m/Bachatas/Aventura Bachata 2026 - Dile al Amor.mp3': 125,
        '/m/Bachatas/Romeo Santos - Propuesta Indecente.mp3': 125,
        '/m/Bachatas/Prince Royce - Darte un Beso.mp3': 126,
        '/m/Bachatas/Juan Luis Guerra - Bachata Rosa.mp3': 126,
        '/m/Bachatas/Marc Anthony - Vivir Mi Vida.mp3': 127,
        '/m/Bachatas/Elvis Crespo - Suavemente.mp3': 126,
        '/m/Bachatas/Eddy Herrera - Ajena.mp3': 125,
        '/m/Bachatas/Frank Reyes - Quien Eres Tu.mp3': 127,
        '/m/Bachatas/Zacarias Ferreira - Es Tan Dificil.mp3': 126,
        '/m/Bachatas/Hector Acosta - Perdoname.mp3': 125,
      };
      final List<String> tracks = bpms.keys.toList();

      // 1) Pasada directa spreadRadioArtists sobre entrada agrupada (3 Aventura pegadas).
      final List<String> spread = spreadRadioArtists(
        tracks,
        cooldown: 3,
        bpmOf: (String p) => bpms[p] ?? 0,
      );
      expect(spread.length, tracks.length);
      expect(spread.toSet(), tracks.toSet());
      final List<int> avIdx = <int>[
        for (int i = 0; i < spread.length; i++)
          if (stationSameArtist(stationArtistKey(spread[i]), 'aventura')) i,
      ];
      expect(avIdx.length, 3);
      for (int i = 1; i < avIdx.length; i++) {
        expect(
          avIdx[i] - avIdx[i - 1],
          greaterThanOrEqualTo(4),
          reason: 'cooldown >= 3 pistas entre Aventura: $avIdx ($spread)',
        );
      }

      // 2) Flujo real de Radio (planStation con energyContinuity: true).
      for (int seed = 1; seed <= 5; seed++) {
        final StationPlan plan = planStation(
          tracks,
          null,
          rng: Random(seed),
          bpmOf: (String p) => bpms[p] ?? 0,
          energyContinuity: true,
        );
        final List<String> deck = <String>[
          if (plan.currentTrackPath != null) plan.currentTrackPath!,
          ...plan.queue,
        ];
        expect(deck.length, tracks.length);
        expect(deck.toSet(), tracks.toSet());
        final List<int> idx = <int>[
          for (int i = 0; i < deck.length; i++)
            if (stationSameArtist(stationArtistKey(deck[i]), 'aventura')) i,
        ];
        expect(idx.length, 3);
        for (int i = 1; i < idx.length; i++) {
          expect(
            idx[i] - idx[i - 1],
            greaterThanOrEqualTo(4),
            reason: 'seed=$seed Aventura demasiado juntas: $idx',
          );
        }
      }

      // 3) Prefijos genericos (dj, the, los, las, el, la) no generan falsos choques.
      expect(stationSameArtist('los', 'los angeles azules'), isFalse);
      expect(stationSameArtist('dj', 'dj tiesto'), isFalse);
      expect(stationSameArtist('aventura', 'aventura bachata 2026'), isTrue);
    });

    test('#17-OPT rendimiento: spreadRadioArtists con 500 pistas < 250 ms, '
        'mazo integro y cooldown respetado', () {
      const List<String> bases = <String>[
        'Aventura',
        'Romeo Santos',
        'Prince Royce',
        'Juan Luis Guerra',
        'Marc Anthony',
        'Elvis Crespo',
        'Eddy Herrera',
        'Frank Reyes',
        'Zacarias Ferreira',
        'Hector Acosta',
        'Los Hermanos Rosario',
        'Grupo Niche',
        'Gilberto Santa Rosa',
        'Victor Manuelle',
        'Oscar D Leon',
        'Mana',
        'Soda Stereo',
        'Elefante',
        'Hombres G',
        'Enanitos Verdes',
      ];
      final Map<String, double> bpms = <String, double>{};
      final List<String> tracks = <String>[];
      for (int i = 0; i < 500; i++) {
        final String base = bases[i % bases.length];
        // Prefijos: 1 de cada 4 repite el artista con sufijo de palabra.
        final String artist = i % 4 == 3 ? '$base Bachata 2026' : base;
        final String name = i % 7 == 0
            ? '$artist Tema $i (125 BPM).mp3'
            : '$artist - Tema $i.mp3';
        final String path = '/m/Radio/$name';
        tracks.add(path);
        bpms[path] = 124.0 + (i % 5);
      }
      expect(tracks.toSet().length, 500);
      final Stopwatch sw = Stopwatch()..start();
      final List<String> spread = spreadRadioArtists(
        tracks,
        cooldown: 3,
        bpmOf: (String p) => bpms[p] ?? 0,
      );
      sw.stop();
      // ignore: avoid_print
      print('#17-OPT spreadRadioArtists 500 pistas: ${sw.elapsedMicroseconds} us');
      expect(spread.length, 500);
      expect(spread.toSet(), tracks.toSet());
      // Cooldown 3: entre dos pistas del mismo artista (o prefijo) hay >= 3
      // pistas de otros artistas.
      final List<String> keys = <String>[
        for (final String p in spread) stationArtistKey(p),
      ];
      for (int i = 0; i < keys.length; i++) {
        for (int j = i + 1; j < keys.length && j <= i + 3; j++) {
          expect(
            stationSameArtist(keys[i], keys[j]),
            isFalse,
            reason: 'cooldown roto entre $i y $j: ${keys[i]} / ${keys[j]}',
          );
        }
      }
      expect(sw.elapsedMilliseconds, lessThan(250));
    });
  });
}