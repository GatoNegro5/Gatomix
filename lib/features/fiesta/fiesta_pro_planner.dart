// #13A / #13B FIESTA-DJ-PRO: adaptador delgado en el modulo 'fiesta'.
// Delega toda la logica pura a lib/core/fiesta_pro/fiesta_pro_core.dart y
// conserva el 100 % de las firmas publicas de #13A (incluido FiestaMark?).
import 'dart:math' as math;

import 'package:gatomix/core/fiesta_dance.dart';
import 'package:gatomix/core/fiesta_pro/fiesta_pro_core.dart';

export 'package:gatomix/core/fiesta_pro/fiesta_pro_core.dart'
    show
        kFiestaProSetSize,
        kFiestaProKeyPrefix,
        kFiestaProEnergyLevelMin,
        kFiestaProEnergyLevelMax,
        kFiestaProLowEnergyLevelMax,
        kFiestaProPartialMinEnergyLevel,
        kFiestaProMinDanceBpm,
        kFiestaProBpmBandLowMax,
        kFiestaProBpmBandMidMax,
        kFiestaBridgeMinBpmJump,
        kFiestaBridgeMinEnergyJump,
        kFiestaFxBlendMaxDeltaBpm,
        kFiestaFxMediumDeltaBpm,
        kFiestaFxExtremeDeltaBpm,
        kFiestaFxHighEnergyJump,
        kFiestaFxBrakeEnergyJump,
        FiestaFolderPlayMode,
        FiestaCabinFx,
        FiestaEnergyDecision,
        FiestaEnergyFilterPolicy,
        FiestaEnergyEvaluation,
        FiestaProGroupCursor,
        FiestaProState,
        FiestaCabinFxPlan,
        FiestaDif87GuardResult,
        fiestaProGroupKey,
        fiestaProFolderSourceId,
        fiestaProExtractArtist,
        fiestaProBpmBand,
        applyFiestaDif87Guard;

FiestaProMark? _toCoreMark(FiestaMark? m) => switch (m) {
  FiestaMark.always => FiestaProMark.always,
  FiestaMark.never => FiestaProMark.never,
  null => null,
};

FiestaMark? _fromCoreMark(FiestaProMark? m) => switch (m) {
  FiestaProMark.always => FiestaMark.always,
  FiestaProMark.never => FiestaMark.never,
  null => null,
};

class FiestaProTrack {
  const FiestaProTrack({
    required this.path,
    this.bpm,
    this.energyRaw,
    this.energyLevel,
    this.danceProb,
    this.artist,
    this.subgenre,
    this.mark,
  });

  final String path;
  final double? bpm;
  final double? energyRaw;
  final int? energyLevel;
  final double? danceProb;
  final String? artist;
  final String? subgenre;
  final FiestaMark? mark;

  FiestaProCoreTrack _toCore() => FiestaProCoreTrack(
    path: path,
    bpm: bpm,
    energyRaw: energyRaw,
    energyLevel: energyLevel,
    danceProb: danceProb,
    artist: artist,
    subgenre: subgenre,
    mark: _toCoreMark(mark),
  );

  static FiestaProTrack _fromCore(FiestaProCoreTrack c) => FiestaProTrack(
    path: c.path,
    bpm: c.bpm,
    energyRaw: c.energyRaw,
    energyLevel: c.energyLevel,
    danceProb: c.danceProb,
    artist: c.artist,
    subgenre: c.subgenre,
    mark: _fromCoreMark(c.mark),
  );

  double get effectiveEnergy => _toCore().effectiveEnergy;

  String get normalizedArtist => fiestaProExtractArtist(path, explicit: artist);
}

class FiestaProGrouping {
  const FiestaProGrouping({
    required this.groups,
    required this.usedFlatFallback,
    this.fallbackReason,
  });

  final Map<String, List<FiestaProTrack>> groups;
  final bool usedFlatFallback;
  final String? fallbackReason;
}

class FiestaProSetPlan {
  const FiestaProSetPlan({
    required this.groupName,
    required this.groupKey,
    required this.tracks,
    required this.nextState,
    required this.entryTransition,
    required this.internalTransitions,
    required this.groupResetOccurred,
    required this.usedFlatFallback,
    required this.bridgeApplied,
    this.bridgeTrackPath,
    this.rawOpeningJumpBpm,
    this.bridgedOpeningJumpBpm,
    this.rejectedByPath = const <String, FiestaEnergyDecision>{},
  });

  final String groupName;
  final String groupKey;
  final List<FiestaProTrack> tracks;
  final FiestaProState nextState;
  final FiestaCabinFxPlan? entryTransition;
  final List<FiestaCabinFxPlan> internalTransitions;
  final bool groupResetOccurred;
  final bool usedFlatFallback;
  final bool bridgeApplied;
  final String? bridgeTrackPath;
  final double? rawOpeningJumpBpm;
  final double? bridgedOpeningJumpBpm;
  final Map<String, FiestaEnergyDecision> rejectedByPath;

  bool get isEmpty => tracks.isEmpty;
}

FiestaProSetPlan _fromCorePlan(FiestaProCoreSetPlan p) => FiestaProSetPlan(
  groupName: p.groupName,
  groupKey: p.groupKey,
  tracks: List<FiestaProTrack>.unmodifiable(
    p.tracks.map(FiestaProTrack._fromCore),
  ),
  nextState: p.nextState,
  entryTransition: p.entryTransition,
  internalTransitions: p.internalTransitions,
  groupResetOccurred: p.groupResetOccurred,
  usedFlatFallback: p.usedFlatFallback,
  bridgeApplied: p.bridgeApplied,
  bridgeTrackPath: p.bridgeTrackPath,
  rawOpeningJumpBpm: p.rawOpeningJumpBpm,
  bridgedOpeningJumpBpm: p.bridgedOpeningJumpBpm,
  rejectedByPath: p.rejectedByPath,
);

FiestaEnergyEvaluation evaluateFiestaEnergy(
  FiestaProTrack track, {
  FiestaEnergyFilterPolicy policy = const FiestaEnergyFilterPolicy(),
}) => evaluateFiestaEnergyCore(
  track._toCore(),
  policy: policy,
  isOffPartyPath: fiestaOffParty,
  isOffPartyName: fiestaOffPartyName,
  isMixPath: isFiestaMixPath,
);

FiestaProGrouping groupTracksForFiestaPro(
  List<FiestaProTrack> tracks, {
  String? rootPath,
  bool allowFlatFallback = true,
}) {
  final FiestaProCoreGrouping g = groupTracksForFiestaProCore(
    <FiestaProCoreTrack>[for (final FiestaProTrack t in tracks) t._toCore()],
    rootPath: rootPath,
    allowFlatFallback: allowFlatFallback,
  );
  return FiestaProGrouping(
    groups: <String, List<FiestaProTrack>>{
      for (final MapEntry<String, List<FiestaProCoreTrack>> e in g.groups.entries)
        e.key: List<FiestaProTrack>.unmodifiable(
          e.value.map(FiestaProTrack._fromCore),
        ),
    },
    usedFlatFallback: g.usedFlatFallback,
    fallbackReason: g.fallbackReason,
  );
}

FiestaCabinFxPlan selectFiestaCabinFx({
  required FiestaProTrack from,
  required FiestaProTrack to,
  required bool setChanged,
}) => selectFiestaCabinFxCore(
  from: from._toCore(),
  to: to._toCore(),
  setChanged: setChanged,
);

FiestaProSetPlan planNextFiestaProSet({
  required List<FiestaProTrack> pool,
  required FiestaProState state,
  int setSize = kFiestaProSetSize,
  String? rootPath,
  FiestaProTrack? previousTrack,
  FiestaEnergyFilterPolicy policy = const FiestaEnergyFilterPolicy(),
  bool allowFlatFallback = true,
  math.Random? rng,
}) => _fromCorePlan(
  planNextFiestaProSetCore(
    pool: <FiestaProCoreTrack>[for (final FiestaProTrack t in pool) t._toCore()],
    state: state,
    setSize: setSize,
    rootPath: rootPath,
    previousTrack: previousTrack?._toCore(),
    policy: policy,
    allowFlatFallback: allowFlatFallback,
    isOffPartyPath: fiestaOffParty,
    isOffPartyName: fiestaOffPartyName,
    isMixPath: isFiestaMixPath,
    rng: rng,
  ),
);

FiestaProSetPlan planFolderFiestaProSet({
  required String folderPath,
  required List<FiestaProTrack> pool,
  FiestaFolderPlayMode mode = FiestaFolderPlayMode.fiesta,
  FiestaProState? previousState,
  int setSize = kFiestaProSetSize,
  FiestaProTrack? previousTrack,
  FiestaEnergyFilterPolicy? policy,
  math.Random? rng,
}) => _fromCorePlan(
  planFolderFiestaProSetCore(
    folderPath: folderPath,
    pool: <FiestaProCoreTrack>[for (final FiestaProTrack t in pool) t._toCore()],
    mode: mode,
    previousState: previousState,
    setSize: setSize,
    previousTrack: previousTrack?._toCore(),
    policy: policy,
    isOffPartyPath: fiestaOffParty,
    isOffPartyName: fiestaOffPartyName,
    isMixPath: isFiestaMixPath,
    rng: rng,
  ),
);
