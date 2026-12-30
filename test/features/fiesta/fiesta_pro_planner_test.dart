// #13A FIESTA-DJ-PRO (Fase 1): pruebas puras en memoria del planificador
// lib/features/fiesta/fiesta_pro_planner.dart.
// Sin red, sin audio, sin disco externo ni ReGenial/.
import 'dart:math' as math;

import 'package:flutter_test/flutter_test.dart';
import 'package:gatomix/core/fiesta_dance.dart';
import 'package:gatomix/features/fiesta/fiesta_pro_planner.dart';

FiestaProTrack _track(
  String path, {
  double? bpm = 118,
  double? energyRaw = 0.72,
  int? energyLevel = 4,
  double? danceProb = 0.88,
  String? artist,
  String? subgenre,
  FiestaMark? mark,
}) {
  return FiestaProTrack(
    path: path,
    bpm: bpm,
    energyRaw: energyRaw,
    energyLevel: energyLevel,
    danceProb: danceProb,
    artist: artist,
    subgenre: subgenre,
    mark: mark,
  );
}

void main() {
  group('Filtro duro de energia (0 pistas bajas/lentas)', () {
    test('descarta baladas, chill, danceProb < 0.70, energyRaw < 0.39, energyLevel <= 1 y mark.never', () {
      final List<FiestaProTrack> pool = <FiestaProTrack>[
        // Aceptadas
        _track('C:/Music/Salsa/Marc Anthony - Vivir Mi Vida.mp3',
            bpm: 105, energyRaw: 0.78, danceProb: 0.91),
        _track('C:/Music/Salsa/Celia Cruz - La Vida Es Un Carnaval.mp3',
            bpm: 104, energyRaw: 0.80, danceProb: 0.93),
        // Rechazadas por multiples causas
        _track('C:/Music/Baladas/Luis Miguel - La Incondicional.mp3',
            bpm: 78, energyRaw: 0.55, danceProb: 0.85),
        _track('C:/Music/Salsa/Artista Chill - Lenta.mp3',
            bpm: 98, energyRaw: 0.70, danceProb: 0.85, subgenre: 'Chill'),
        _track('C:/Music/Salsa/LowProb - Tema.mp3',
            bpm: 110, energyRaw: 0.70, danceProb: 0.69),
        _track('C:/Music/Salsa/LowEnergy - Tema.mp3',
            bpm: 110, energyRaw: 0.38, danceProb: 0.90),
        _track('C:/Music/Salsa/LowLevel - Tema.mp3',
            bpm: 110, energyRaw: 0.65, energyLevel: 1, danceProb: 0.90),
        _track('C:/Music/Salsa/Banned - Tema.mp3',
            bpm: 115, energyRaw: 0.85, danceProb: 0.95, mark: FiestaMark.never),
        // Marca manual always gana sobre piso (invariante freeze DIF-80)
        _track('C:/Music/Salsa/ManualAlways - Tema.mp3',
            bpm: 95, energyRaw: 0.30, danceProb: 0.40, mark: FiestaMark.always),
      ];

      final FiestaProSetPlan plan = planNextFiestaProSet(
        pool: pool,
        state: const FiestaProState(sourceId: 'fiesta_test'),
        rootPath: 'C:/Music',
      );

      final Set<String> acceptedPaths =
          plan.tracks.map((FiestaProTrack t) => t.path).toSet();
      expect(acceptedPaths, hasLength(3));
      expect(
        acceptedPaths,
        containsAll(<String>[
          'C:/Music/Salsa/Marc Anthony - Vivir Mi Vida.mp3',
          'C:/Music/Salsa/Celia Cruz - La Vida Es Un Carnaval.mp3',
          'C:/Music/Salsa/ManualAlways - Tema.mp3',
        ]),
      );
      expect(
        plan.rejectedByPath['C:/Music/Baladas/Luis Miguel - La Incondicional.mp3'],
        FiestaEnergyDecision.rejectedOffPartyGenre,
      );
      expect(
        plan.rejectedByPath['C:/Music/Salsa/Artista Chill - Lenta.mp3'],
        FiestaEnergyDecision.rejectedOffPartyGenre,
      );
      expect(
        plan.rejectedByPath['C:/Music/Salsa/LowProb - Tema.mp3'],
        FiestaEnergyDecision.rejectedLowDanceProb,
      );
      expect(
        plan.rejectedByPath['C:/Music/Salsa/LowEnergy - Tema.mp3'],
        FiestaEnergyDecision.rejectedLowEnergyRaw,
      );
      expect(
        plan.rejectedByPath['C:/Music/Salsa/LowLevel - Tema.mp3'],
        FiestaEnergyDecision.rejectedLowEnergyLevel,
      );
      expect(
        plan.rejectedByPath['C:/Music/Salsa/Banned - Tema.mp3'],
        FiestaEnergyDecision.rejectedMarkedNever,
      );
    });

    test('politica determinista para metadatos parciales (estricto vs fallback)', () {
      final FiestaProTrack partialGood = _track(
        'C:/Music/Cumbia/Sonora - Fiesta.mp3',
        bpm: 102,
        energyRaw: 0.72,
        danceProb: null,
      );
      final FiestaProTrack partialSlow = _track(
        'C:/Music/Cumbia/Sonora - Muy Lento.mp3',
        bpm: 74,
        energyRaw: 0.72,
        danceProb: null,
      );
      final FiestaProTrack totallyUnmeasured = _track(
        'C:/Music/Cumbia/Sonora - Sin Datos.mp3',
        bpm: null,
        energyRaw: null,
        energyLevel: null,
        danceProb: null,
      );

      // Default estricto (DIF-80): sin danceProb no entra.
      expect(
        evaluateFiestaEnergy(partialGood).decision,
        FiestaEnergyDecision.rejectedUnmeasured,
      );
      expect(
        evaluateFiestaEnergy(totallyUnmeasured).decision,
        FiestaEnergyDecision.rejectedUnmeasured,
      );

      // Con fallback de metadatos parciales: entra solo si tiene energia >= piso y BPM >= 84.
      const FiestaEnergyFilterPolicy fallbackPolicy = FiestaEnergyFilterPolicy(
        allowPartialMetadataFallback: true,
      );
      expect(
        evaluateFiestaEnergy(partialGood, policy: fallbackPolicy).decision,
        FiestaEnergyDecision.acceptedPartialMetadata,
      );
      expect(
        evaluateFiestaEnergy(partialSlow, policy: fallbackPolicy).decision,
        FiestaEnergyDecision.rejectedSlowBpmPartial,
      );
      expect(
        evaluateFiestaEnergy(totallyUnmeasured, policy: fallbackPolicy).decision,
        FiestaEnergyDecision.rejectedUnmeasured,
      );
    });
  });

  group('Tandas rotativas de 6 pistas, Musica del Momento y cursores aislados', () {
    test('rota subcarpetas (incl. subcarpetas de Musica del Momento), retoma 7-12 y reinicia solo al 100 %', () {
      final List<FiestaProTrack> pool = <FiestaProTrack>[
        for (int i = 1; i <= 12; i++)
          _track(
            'C:/Lib/Salsa/ArtistaS$i - Salsa ${i.toString().padLeft(2, '0')}.mp3',
            bpm: 100 + i.toDouble(),
            energyRaw: 0.55 + (i % 5) * 0.08,
            danceProb: 0.90,
          ),
        for (int i = 1; i <= 12; i++)
          _track(
            'C:/Lib/Musica del Momento/Reggaeton/ArtistaR$i - Reg ${i.toString().padLeft(2, '0')}.mp3',
            bpm: 94 + (i % 6).toDouble(),
            energyRaw: 0.58 + (i % 5) * 0.07,
            danceProb: 0.92,
          ),
        for (int i = 1; i <= 6; i++)
          _track(
            'C:/Lib/Musica del Momento/Pop Latino/ArtistaP$i - Pop ${i.toString().padLeft(2, '0')}.mp3',
            bpm: 116 + i.toDouble(),
            energyRaw: 0.60 + (i % 4) * 0.08,
            danceProb: 0.89,
          ),
      ];

      FiestaProState state = const FiestaProState(sourceId: 'fiesta_generos');
      final List<FiestaProSetPlan> plans = <FiestaProSetPlan>[];
      FiestaProTrack? lastTrack;

      // 6 tandas: 3 grupos -> cada grupo suena 2 veces sin repetir consecutivos.
      for (int turn = 0; turn < 6; turn++) {
        final FiestaProSetPlan p = planNextFiestaProSet(
          pool: pool,
          state: state,
          rootPath: 'C:/Lib',
          previousTrack: lastTrack,
        );
        plans.add(p);
        state = p.nextState;
        lastTrack = p.tracks.last;
      }

      // 1. Todas las tandas son de 6 pistas y usan clave 'fiesta:' (nunca 'genre:').
      for (final FiestaProSetPlan p in plans) {
        expect(p.tracks, hasLength(kFiestaProSetSize));
        expect(p.groupKey, startsWith('fiesta:'));
        expect(p.groupKey, isNot(startsWith('genre:')));
        expect(p.usedFlatFallback, isFalse);
      }

      // 2. Nunca repite grupo consecutivo.
      for (int i = 1; i < plans.length; i++) {
        expect(plans[i].groupKey, isNot(plans[i - 1].groupKey));
      }

      // 3. Subcarpetas dentro de Musica del Momento rotan como grupos independientes.
      final Set<String> seenGroups =
          plans.map((FiestaProSetPlan p) => p.groupName).toSet();
      expect(
        seenGroups,
        containsAll(<String>[
          'Musica del Momento/Pop Latino',
          'Musica del Momento/Reggaeton',
          'Salsa',
        ]),
      );

      // 4. Al volver a Salsa (12 pistas), tanda 1 entrega 1..6 y tanda 2 entrega 7..12 sin repetir.
      final List<FiestaProSetPlan> salsaPlans =
          plans.where((FiestaProSetPlan p) => p.groupName == 'Salsa').toList();
      expect(salsaPlans, hasLength(2));
      final Set<String> salsa1 =
          salsaPlans[0].tracks.map((FiestaProTrack t) => t.path).toSet();
      final Set<String> salsa2 =
          salsaPlans[1].tracks.map((FiestaProTrack t) => t.path).toSet();
      expect(salsa1.intersection(salsa2), isEmpty);
      expect(salsa1.union(salsa2), hasLength(12));
      expect(salsaPlans[0].groupResetOccurred, isFalse);
      expect(salsaPlans[1].groupResetOccurred, isFalse);

      // 5. Pop Latino tenia 6 pistas: al volver en su 2da tanda se reinicia SOLO Pop Latino.
      final List<FiestaProSetPlan> popPlans = plans
          .where((FiestaProSetPlan p) =>
              p.groupName == 'Musica del Momento/Pop Latino')
          .toList();
      expect(popPlans, hasLength(2));
      expect(popPlans[0].groupResetOccurred, isFalse);
      expect(popPlans[1].groupResetOccurred, isTrue);
      // Los otros grupos mantienen su ciclo en 0.
      final String salsaKey = fiestaProGroupKey('fiesta_generos', 'Salsa');
      final String popKey = fiestaProGroupKey(
          'fiesta_generos', 'Musica del Momento/Pop Latino');
      expect(state.cursors[salsaKey]?.cycle, 0);
      expect(state.cursors[popKey]?.cycle, 1);

      // 6. Estado serializable (toJson -> fromJson) conserva cursores y turno exactos.
      final FiestaProState restored = FiestaProState.fromJson(
        state.toJson(),
        fallbackSourceId: 'fiesta_generos',
      );
      expect(restored.sourceId, state.sourceId);
      expect(restored.turnCounter, state.turnCounter);
      expect(restored.lastGroupKey, state.lastGroupKey);
      expect(restored.cursors.keys, state.cursors.keys);
      expect(restored.cursors[salsaKey]?.playedPaths, hasLength(12));
    });

    test('ordena cada tanda con curva de energia progresiva y sin artista consecutivo', () {
      final List<FiestaProTrack> pool = <FiestaProTrack>[
        _track('C:/Lib/Merengue/Juan Luis - A.mp3', energyRaw: 0.90, bpm: 132),
        _track('C:/Lib/Merengue/Juan Luis - B.mp3', energyRaw: 0.62, bpm: 126),
        _track('C:/Lib/Merengue/Olga Tanon - C.mp3', energyRaw: 0.60, bpm: 125),
        _track('C:/Lib/Merengue/Elvis Crespo - D.mp3', energyRaw: 0.75, bpm: 129),
        _track('C:/Lib/Merengue/Juan Luis - E.mp3', energyRaw: 0.76, bpm: 130),
        _track('C:/Lib/Merengue/Milly Quezada - F.mp3', energyRaw: 0.88, bpm: 131),
      ];

      final FiestaProSetPlan plan = planNextFiestaProSet(
        pool: pool,
        state: const FiestaProState(sourceId: 'fiesta_curva'),
        rootPath: 'C:/Lib',
      );

      expect(plan.tracks, hasLength(6));
      // Sin artista consecutivo repetido.
      for (int i = 1; i < plan.tracks.length; i++) {
        expect(
          plan.tracks[i].normalizedArtist,
          isNot(plan.tracks[i - 1].normalizedArtist),
        );
      }
      // Curva progresiva: apertura mas baja que cierre.
      expect(
        plan.tracks.first.effectiveEnergy,
        lessThan(plan.tracks.last.effectiveEnergy),
      );
    });
  });

  group('Fallback plano en bandas BPM coherentes', () {
    test('particiona biblioteca sin subcarpetas en < 105, 105-122 y > 122 BPM', () {
      final List<FiestaProTrack> flatPool = <FiestaProTrack>[
        for (int i = 1; i <= 4; i++)
          _track('C:/Musica/Low$i - Reggaeton.mp3', bpm: 92 + i.toDouble()),
        for (int i = 1; i <= 4; i++)
          _track('C:/Musica/Mid$i - Salsa.mp3', bpm: 108 + i.toDouble()),
        for (int i = 1; i <= 4; i++)
          _track('C:/Musica/High$i - Merengue.mp3', bpm: 128 + i.toDouble()),
      ];

      final FiestaProGrouping grouping =
          groupTracksForFiestaPro(flatPool, rootPath: 'C:/Musica');

      expect(grouping.usedFlatFallback, isTrue);
      expect(grouping.fallbackReason, 'bpm_bands');
      expect(
        grouping.groups.keys,
        containsAll(<String>['bpm:<105', 'bpm:105-122', 'bpm:>122']),
      );
      expect(grouping.groups['bpm:<105'], hasLength(4));
      expect(grouping.groups['bpm:105-122'], hasLength(4));
      expect(grouping.groups['bpm:>122'], hasLength(4));

      // Al rotar 3 tandas, cada tanda sale de una banda distinta.
      FiestaProState state = const FiestaProState(sourceId: 'flat_lib');
      final List<String> bands = <String>[];
      for (int i = 0; i < 3; i++) {
        final FiestaProSetPlan plan = planNextFiestaProSet(
          pool: flatPool,
          state: state,
          setSize: 4,
          rootPath: 'C:/Musica',
        );
        expect(plan.usedFlatFallback, isTrue);
        bands.add(plan.groupName);
        state = plan.nextState;
      }
      expect(bands.toSet(), hasLength(3));
    });
  });

  group('Pista puente entre tandas', () {
    test('promueve como apertura la pista de menor salto de BPM/energia', () {
      final FiestaProTrack prevClosing = _track(
        'C:/Lib/Reggaeton/Daddy Yankee - Gasolina.mp3',
        bpm: 96,
        energyRaw: 0.78,
      );

      // Grupo nuevo (Merengue): la pista mas baja en energia tiene BPM 134 (salto +38),
      // mientras que el puente tiene BPM 112 y energia 0.80 (salto +16).
      final List<FiestaProTrack> pool = <FiestaProTrack>[
        _track('C:/Lib/Merengue/A1 - Rapido Inicio.mp3',
            bpm: 134, energyRaw: 0.55),
        _track('C:/Lib/Merengue/A2 - Rapido Medio.mp3',
            bpm: 132, energyRaw: 0.70),
        _track('C:/Lib/Merengue/A3 - Puente Suave.mp3',
            bpm: 112, energyRaw: 0.80),
        _track('C:/Lib/Merengue/A4 - Pico.mp3',
            bpm: 136, energyRaw: 0.92),
      ];

      final FiestaProSetPlan plan = planNextFiestaProSet(
        pool: pool,
        state: const FiestaProState(sourceId: 'fiesta_bridge'),
        setSize: 4,
        rootPath: 'C:/Lib',
        previousTrack: prevClosing,
      );

      expect(plan.bridgeApplied, isTrue);
      expect(plan.bridgeTrackPath, 'C:/Lib/Merengue/A3 - Puente Suave.mp3');
      expect(plan.tracks.first.path, 'C:/Lib/Merengue/A3 - Puente Suave.mp3');
      expect(plan.bridgedOpeningJumpBpm, lessThan(plan.rawOpeningJumpBpm!));
    });
  });

  group('Modo Por Carpetas (Mix + Fiesta) sin residuos', () {
    test('aisla pistas y cursor al cambiar de Carpeta A a Carpeta B', () {
      final List<FiestaProTrack> mixedPool = <FiestaProTrack>[
        for (int i = 1; i <= 8; i++)
          _track('C:/Carpetas/CarpetaA/ArtA$i - Tema$i.mp3', bpm: 106 + i * 2),
        for (int i = 1; i <= 8; i++)
          _track('C:/Carpetas/CarpetaB/ArtB$i - Tema$i.mp3', bpm: 118 + i * 2),
      ];

      // 1. Tanda en Carpeta A.
      final FiestaProSetPlan planA = planFolderFiestaProSet(
        folderPath: 'C:/Carpetas/CarpetaA',
        pool: mixedPool,
        mode: FiestaFolderPlayMode.fiesta,
        setSize: 6,
      );
      expect(planA.tracks, hasLength(6));
      expect(
        planA.tracks.every(
            (FiestaProTrack t) => t.path.startsWith('C:/Carpetas/CarpetaA/')),
        isTrue,
      );
      expect(planA.groupKey, startsWith('fiesta:folder_'));

      // 2. Cambiar a Carpeta B pasando previousState de Carpeta A:
      // debe ignorar residuos y cursor de Carpeta A.
      final FiestaProSetPlan planB = planFolderFiestaProSet(
        folderPath: 'C:/Carpetas/CarpetaB',
        pool: mixedPool,
        mode: FiestaFolderPlayMode.mix,
        previousState: planA.nextState,
        previousTrack: planA.tracks.last,
        setSize: 6,
      );
      expect(planB.tracks, hasLength(6));
      expect(
        planB.tracks.every(
            (FiestaProTrack t) => t.path.startsWith('C:/Carpetas/CarpetaB/')),
        isTrue,
      );
      expect(planB.nextState.sourceId, isNot(planA.nextState.sourceId));
      expect(planB.nextState.turnCounter, 1);
      expect(planB.entryTransition, isNull);
    });
  });

  group('Selector determinista de 4 FX de cabina (FiestaCabinFx)', () {
    test('dispara los 4 FX en sus escenarios exactos con parametros puros', () {
      // 1. blendBassSwap: misma tanda, BPM cercanos y salto de energia acotado.
      final FiestaCabinFxPlan blend = selectFiestaCabinFx(
        from: _track('C:/M/A.mp3', bpm: 120, energyRaw: 0.70),
        to: _track('C:/M/B.mp3', bpm: 124, energyRaw: 0.76),
        setChanged: false,
      );
      expect(blend.fx, FiestaCabinFx.blendBassSwap);
      expect(blend.bassSwapAtFraction, 0.5);

      // 2. filterSweep: cambio de tanda con BPM compatibles (<= 10) y energia cercana.
      final FiestaCabinFxPlan sweep = selectFiestaCabinFx(
        from: _track('C:/M/A.mp3', bpm: 112, energyRaw: 0.72),
        to: _track('C:/M/B.mp3', bpm: 120, energyRaw: 0.78),
        setChanged: true,
      );
      expect(sweep.fx, FiestaCabinFx.filterSweep);
      expect(sweep.filterCutoffStartHz, greaterThan(sweep.filterCutoffEndHz!));

      // 3. echoOut: cambio de tanda con salto medio de BPM (> 10 y < 18).
      final FiestaCabinFxPlan echo = selectFiestaCabinFx(
        from: _track('C:/M/A.mp3', bpm: 100, energyRaw: 0.70),
        to: _track('C:/M/B.mp3', bpm: 114, energyRaw: 0.76),
        setChanged: true,
      );
      expect(echo.fx, FiestaCabinFx.echoOut);
      expect(echo.echoFeedback, greaterThan(0));

      // 4. vinylBrake: cambio de tanda con salto extremo de BPM (>= 18).
      final FiestaCabinFxPlan brake = selectFiestaCabinFx(
        from: _track('C:/M/A.mp3', bpm: 94, energyRaw: 0.74),
        to: _track('C:/M/B.mp3', bpm: 130, energyRaw: 0.88),
        setChanged: true,
      );
      expect(brake.fx, FiestaCabinFx.vinylBrake);
      expect(brake.brakeMs, greaterThan(0));
    });
  });

  group('Guarda DIF-87 ante backfill tardio de BPM/ADN', () {
    test('mantiene intacta la tanda activa comprometida aunque backfill proponga reordenar o expulsar', () {
      const List<String> activeQueue = <String>[
        'C:/Lib/Salsa/01.mp3',
        'C:/Lib/Salsa/02.mp3',
        'C:/Lib/Salsa/03.mp3',
        'C:/Lib/Salsa/04.mp3',
        'C:/Lib/Salsa/05.mp3',
        'C:/Lib/Salsa/06.mp3',
        'C:/Lib/Merengue/07.mp3',
        'C:/Lib/Merengue/08.mp3',
      ];

      // Backfill propone invertir la tanda activa y expulsar 03.mp3.
      const List<String> backfillProposal = <String>[
        'C:/Lib/Salsa/06.mp3',
        'C:/Lib/Salsa/01.mp3',
        'C:/Lib/Merengue/08.mp3',
        'C:/Lib/Salsa/02.mp3',
        'C:/Lib/Salsa/04.mp3',
        'C:/Lib/Salsa/05.mp3',
        'C:/Lib/Merengue/07.mp3',
      ];

      // Protegiendo prefijo comprometido (tanda activa de 6 pistas).
      final FiestaDif87GuardResult prefixProtected = applyFiestaDif87Guard(
        activeQueuePaths: activeQueue,
        committedPrefixLength: 6,
        proposedQueuePaths: backfillProposal,
        activeListKey: 'fiesta:generos/salsa',
      );
      expect(prefixProtected.blockedReorder, isTrue);
      expect(prefixProtected.protectedCount, 6);
      expect(
        prefixProtected.queuePaths.sublist(0, 6),
        activeQueue.sublist(0, 6),
      );
      // Las pistas posteriores (fuera de la tanda comprometida) si pueden reordenarse.
      expect(
        prefixProtected.queuePaths.sublist(6),
        <String>['C:/Lib/Merengue/08.mp3', 'C:/Lib/Merengue/07.mp3'],
      );

      // Con bloqueo total en clave fiesta: (paridad con LiveDjNotifier._backfillReorder).
      final FiestaDif87GuardResult fullLocked = applyFiestaDif87Guard(
        activeQueuePaths: activeQueue,
        committedPrefixLength: 6,
        proposedQueuePaths: backfillProposal,
        activeListKey: 'fiesta:generos/salsa',
        lockEntireQueueOnFiestaKey: true,
      );
      expect(fullLocked.blockedReorder, isTrue);
      expect(fullLocked.queuePaths, activeQueue);
    });
  });

  group('Regresiones #13A-FIX', () {
    test('escala real 1-10: rechaza niveles y ritmos bajos sin saturar a mitad de escala', () {
      FiestaProTrack level(int n, {double? danceProb = 0.9, double bpm = 118}) =>
          _track(
            'C:/Lib/Salsa/Artista$n - Nivel.mp3',
            energyRaw: null,
            energyLevel: n,
            danceProb: danceProb,
            bpm: bpm,
          );

      expect(kFiestaProEnergyLevelMin, 1);
      expect(kFiestaProEnergyLevelMax, 10);
      expect(
        evaluateFiestaEnergy(level(1)).decision,
        FiestaEnergyDecision.rejectedLowEnergyLevel,
      );
      expect(evaluateFiestaEnergy(level(0)).accepted, isFalse);
      expect(evaluateFiestaEnergy(level(2)).accepted, isTrue);

      expect(level(1).effectiveEnergy, closeTo(0.0, 1e-9));
      expect(level(5).effectiveEnergy, closeTo(4 / 9, 1e-9));
      expect(level(6).effectiveEnergy, closeTo(5 / 9, 1e-9));
      expect(level(5).effectiveEnergy, lessThan(1.0));
      expect(level(6).effectiveEnergy, lessThan(1.0));
      expect(level(10).effectiveEnergy, closeTo(1.0, 1e-9));
      expect(level(-3).effectiveEnergy, 0.0);
      expect(level(15).effectiveEnergy, 1.0);

      const FiestaEnergyFilterPolicy partial =
          FiestaEnergyFilterPolicy(allowPartialMetadataFallback: true);
      for (int n = 1; n <= 5; n++) {
        expect(
          evaluateFiestaEnergy(level(n, danceProb: null), policy: partial)
              .accepted,
          isFalse,
          reason: 'nivel $n sin danceProb',
        );
      }
      for (int n = 6; n <= 10; n++) {
        expect(
          evaluateFiestaEnergy(level(n, danceProb: null), policy: partial)
              .decision,
          FiestaEnergyDecision.acceptedPartialMetadata,
          reason: 'nivel $n sin danceProb',
        );
      }
      expect(
        evaluateFiestaEnergy(
          level(8, danceProb: null, bpm: 70),
          policy: partial,
        ).decision,
        FiestaEnergyDecision.rejectedSlowBpmPartial,
      );

      final FiestaProSetPlan plan = planNextFiestaProSet(
        pool: <FiestaProTrack>[
          level(1),
          level(8, danceProb: 0.3),
          level(7),
        ],
        state: const FiestaProState(sourceId: 'escala'),
        rootPath: 'C:/Lib',
      );
      expect(
        plan.tracks.map((FiestaProTrack t) => t.energyLevel).toList(),
        <int?>[7],
      );
    });

    test('10 temas de ArtistaA y 10 de otros: la tanda diversifica artistas principales', () {
      final List<FiestaProTrack> pool = <FiestaProTrack>[
        for (int i = 0; i < 10; i++)
          _track(
            i.isEven
                ? 'C:/Lib/Salsa/ArtistaA - Tema $i.mp3'
                : 'C:/Lib/Salsa/ArtistaA ft. Otro - Tema $i.mp3',
            energyRaw: 0.5 + i * 0.04,
          ),
        for (int i = 0; i < 10; i++)
          _track(
            'C:/Lib/Salsa/Zeta$i - Otro $i.mp3',
            energyRaw: 0.5 + i * 0.04,
          ),
      ];
      // Orden de entrada alfabetico adverso: los 10 de ArtistaA van primero.
      final List<String> sorted = pool
          .map((FiestaProTrack t) => t.path)
          .toList()
        ..sort();
      expect(sorted.take(10).every((String p) => p.contains('/ArtistaA')),
          isTrue);

      expect(
        fiestaProExtractArtist('C:/Lib/Salsa/ArtistaA ft. Otro - Tema.mp3'),
        'artistaa',
      );
      expect(
        fiestaProExtractArtist('C:/Lib/Salsa/ArtistaA - Tema.mp3'),
        'artistaa',
      );
      for (final String collab in <String>[
        'ArtistaA feat. Otro',
        'ArtistaA & Otro',
        'ArtistaA, Otro',
        'ArtistaA x Otro',
        'ArtistaA y Otro',
      ]) {
        expect(
          fiestaProExtractArtist('C:/Lib/Salsa/$collab - Tema.mp3'),
          'artistaa',
          reason: collab,
        );
        expect(
          fiestaProExtractArtist('C:/Lib/Salsa/x.mp3', explicit: collab),
          'artistaa',
          reason: collab,
        );
      }
      expect(
        fiestaProExtractArtist('C:/Lib/Salsa/  Ártista   A ft. B - Tema.mp3'),
        'artista a',
      );

      List<String> paths(FiestaProSetPlan p) =>
          p.tracks.map((FiestaProTrack t) => t.path).toList();

      final FiestaProSetPlan stable = planNextFiestaProSet(
        pool: pool,
        state: const FiestaProState(sourceId: 'diversidad'),
        rootPath: 'C:/Lib',
      );
      final FiestaProSetPlan stableAgain = planNextFiestaProSet(
        pool: pool.reversed.toList(),
        state: const FiestaProState(sourceId: 'diversidad'),
        rootPath: 'C:/Lib',
      );
      expect(paths(stableAgain), paths(stable));

      final List<FiestaProSetPlan> plans = <FiestaProSetPlan>[
        stable,
        planNextFiestaProSet(
          pool: pool,
          state: const FiestaProState(sourceId: 'diversidad'),
          rootPath: 'C:/Lib',
          rng: math.Random(7),
        ),
        for (final FiestaFolderPlayMode mode in FiestaFolderPlayMode.values)
          planFolderFiestaProSet(
            folderPath: 'C:/Lib/Salsa',
            pool: pool,
            mode: mode,
            rng: math.Random(11),
          ),
      ];
      for (final FiestaProSetPlan p in plans) {
        expect(p.tracks, hasLength(6));
        final Set<String> artists = p.tracks
            .map((FiestaProTrack t) => t.normalizedArtist)
            .toSet();
        expect(artists, hasLength(6));
        expect(
          p.tracks
              .where((FiestaProTrack t) => t.normalizedArtist == 'artistaa')
              .length,
          lessThanOrEqualTo(1),
        );
      }

      final List<String> seedA = paths(planNextFiestaProSet(
        pool: pool,
        state: const FiestaProState(sourceId: 'diversidad'),
        rootPath: 'C:/Lib',
        rng: math.Random(7),
      ));
      expect(seedA, paths(plans[1]));
      final Set<String> variations = <String>{};
      for (int seed = 0; seed < 8; seed++) {
        variations.add(paths(planNextFiestaProSet(
          pool: pool,
          state: const FiestaProState(sourceId: 'diversidad'),
          rootPath: 'C:/Lib',
          rng: math.Random(seed),
        )).join('|'));
      }
      expect(variations.length, greaterThan(1));

      // El ciclo completo consume las 20 pistas sin repetir.
      FiestaProState state = const FiestaProState(sourceId: 'ciclo');
      final List<String> all = <String>[];
      final math.Random rng = math.Random(3);
      for (int n = 0; n < 4; n++) {
        final FiestaProSetPlan p = planNextFiestaProSet(
          pool: pool,
          state: state,
          rootPath: 'C:/Lib',
          rng: rng,
        );
        expect(p.groupResetOccurred, isFalse);
        all.addAll(paths(p));
        state = p.nextState;
      }
      expect(all, hasLength(20));
      expect(all.toSet(), hasLength(20));
    });

    test('repetir artista principal solo cuando no quedan otros artistas', () {
      final List<FiestaProTrack> pool = <FiestaProTrack>[
        for (int i = 0; i < 5; i++)
          _track('C:/Lib/Salsa/ArtistaA ft. Otro$i - Tema $i.mp3'),
        _track('C:/Lib/Salsa/Beta - Uno.mp3'),
        _track('C:/Lib/Salsa/Gamma & Delta - Dos.mp3'),
      ];
      final FiestaProSetPlan four = planFolderFiestaProSet(
        folderPath: 'C:/Lib/Salsa',
        pool: pool,
        setSize: 4,
      );
      expect(four.tracks, hasLength(4));
      final List<String> artists =
          four.tracks.map((FiestaProTrack t) => t.normalizedArtist).toList();
      expect(artists.toSet(), <String>{'artistaa', 'beta', 'gamma'});
      expect(artists.where((String a) => a == 'artistaa'), hasLength(2));
    });
  });
}
