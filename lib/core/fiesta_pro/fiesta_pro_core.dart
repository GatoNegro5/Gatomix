// #13B FIESTA-DJ-PRO: nucleo puro del planificador en core/fiesta_pro/.
//
// Reglas arquitectonicas:
// - Modulo 'core/fiesta_pro': solo importa dart:math (cero imports a features,
//   cero I/O de audio, cero Flutter UI).
// - Claves de persistencia estrictamente aisladas bajo prefijo 'fiesta:'.
import 'dart:math' as math;

/// Umbral por defecto de probabilidad bailable (alineado a DIF-80 / freeze).
const double kFiestaProDefaultMinDanceProb = 0.70;

/// Piso por defecto de energia cruda (alineado a freeze).
const double kFiestaProDefaultMinEnergyRaw = 0.39;

/// Marca manual de Fiesta desacoplada del modulo feature.
enum FiestaProMark { always, never }

typedef FiestaOffPartyPathPredicate = bool Function(String path);
typedef FiestaOffPartyNamePredicate = bool Function(String name);
typedef FiestaMixPathPredicate = bool Function(String path);

bool _defaultFalsePredicate(String _) => false;

/// Cantidad por defecto de pistas por tanda rotativa en Fiesta DJ Pro.
const int kFiestaProSetSize = 6;

/// Prefijo aislado obligatorio para cursores/pistas sonadas de Fiesta DJ Pro.
/// Nunca debe usar 'genre:' (reservado a Radio/Automix).
const String kFiestaProKeyPrefix = 'fiesta:';

/// Escala real de energia del ADN (TrackDnaEntry.energyLevel): deciles 1..10.
const int kFiestaProEnergyLevelMin = 1;
const int kFiestaProEnergyLevelMax = 10;

/// Nivel de energia (escala 1..10) igual o inferior al cual una pista se
/// descarta en Fiesta. El nivel 1 es el decil inferior (percentil 10), el
/// mismo punto donde se calibro [kFiestaProDefaultMinEnergyRaw] (0.39). Cortar en el
/// percentil 20 dejaba fuera temas fuertes, por eso el nivel 2 no se rechaza.
const int kFiestaProLowEnergyLevelMax = 1;

/// Nivel minimo que cuenta como energia positiva sin danceProb: primer nivel
/// de la escala 1..10 cuyo valor normalizado es >= 0.5 (6 -> 5/9).
const int kFiestaProPartialMinEnergyLevel = 6;

/// BPM minimo de referencia cuando se evaluan metadatos parciales en modo
/// fallback (sin danceProb medido).
const double kFiestaProMinDanceBpm = 84.0;

/// Limites de bandas BPM para particionar bibliotecas planas (< 2 subcarpetas).
const double kFiestaProBpmBandLowMax = 105.0;
const double kFiestaProBpmBandMidMax = 122.0;

/// Umbrales para activar pista puente al cambiar de tanda.
const double kFiestaBridgeMinBpmJump = 10.0;
const double kFiestaBridgeMinEnergyJump = 0.22;

/// Umbrales nombrados del selector determinista de 4 FX de cabina.
const double kFiestaFxBlendMaxDeltaBpm = 6.0;
const double kFiestaFxMediumDeltaBpm = 10.0;
const double kFiestaFxExtremeDeltaBpm = 18.0;
const double kFiestaFxHighEnergyJump = 0.30;
const double kFiestaFxBrakeEnergyJump = 0.25;

/// Carpetas contenedoras tipo "Musica del Momento" / "Actualidad*" cuyas
/// subcarpetas internas deben conservar su identidad como grupos propios.
const List<String> _kMomentoContainerPrefixes = <String>[
  'musica del momento',
  'momento',
  'actualidad',
];

/// Modo de planificacion cuando el origen es una carpeta elegida por el usuario.
enum FiestaFolderPlayMode {
  /// Aplica filtro duro de energia + tandas rotativas (o bandas BPM si es plana).
  fiesta,

  /// Mezcla continua de la carpeta manteniendo filtro duro de energia baja y
  /// curva progresiva con cursor aislado propio de la carpeta.
  mix,
}

/// Los 4 FX de cabina dedicados a Fiesta DJ Pro.
enum FiestaCabinFx {
  blendBassSwap,
  echoOut,
  filterSweep,
  vinylBrake,
}

/// Motivo determinista por el cual una pista entra o queda fuera del filtro
/// duro de energia de Fiesta DJ Pro.
enum FiestaEnergyDecision {
  acceptedMarkedAlways,
  acceptedDanceProb,
  acceptedPartialMetadata,
  acceptedMixBypass,
  rejectedMarkedNever,
  rejectedOffPartyGenre,
  rejectedLowDanceProb,
  rejectedLowEnergyRaw,
  rejectedLowEnergyLevel,
  rejectedSlowBpmPartial,
  rejectedUnmeasured,
}

/// Politica explicita y determinista para el filtro duro de energia y el manejo
/// de metadatos parciales.
///
/// Reglas (en orden de prioridad):
/// 1. [FiestaProMark.never] siempre rechaza.
/// 2. [FiestaProMark.always] siempre acepta (invariante DIF-80 / freeze).
/// 3. Carpeta o subgenero no bailable (predicados inyectados `isOffPartyPath` / `isOffPartyName`)
///    siempre rechaza (baladas, boleros, chill, lentas, rock, vallenatos).
/// 4. Si [FiestaProCoreTrack.danceProb] esta presente y es < [minDanceProb] (0.70),
///    rechaza.
/// 5. Si [FiestaProCoreTrack.energyRaw] esta presente y es < [minEnergyRaw] (0.39),
///    rechaza.
/// 6. Si [FiestaProCoreTrack.energyLevel] esta presente y es <= [maxRejectedEnergyLevel]
///    (1 en escala 1..10), rechaza.
/// 7. Metadatos parciales (cuando [FiestaProCoreTrack.danceProb] es null):
///    - Con [allowPartialMetadataFallback] == false (default estricto, alineado
///      a DIF-80 "sin analizar no entra"): rechaza con [FiestaEnergyDecision.rejectedUnmeasured],
///      salvo que [allowMixPathBypass] sea true y `isMixPath` aplique.
///    - Con [allowPartialMetadataFallback] == true: acepta SOLO si existe al
///      menos un indicador de energia positivo ([energyRaw] >= [minEnergyRaw] o
///      [energyLevel] >= 6) y, si hay BPM, [bpm] >= [minPartialBpm]. Si faltan
///      todos los indicadores, rechaza igualmente como [rejectedUnmeasured].
class FiestaEnergyFilterPolicy {
  const FiestaEnergyFilterPolicy({
    this.minDanceProb = kFiestaProDefaultMinDanceProb,
    this.minEnergyRaw = kFiestaProDefaultMinEnergyRaw,
    this.maxRejectedEnergyLevel = kFiestaProLowEnergyLevelMax,
    this.minPartialBpm = kFiestaProMinDanceBpm,
    this.allowPartialMetadataFallback = false,
    this.allowMixPathBypass = true,
    this.bypassAll = false,
  });

  final double minDanceProb;
  final double minEnergyRaw;
  final int maxRejectedEnergyLevel;
  final double minPartialBpm;
  final bool allowPartialMetadataFallback;
  final bool allowMixPathBypass;
  final bool bypassAll;
}

/// Representacion pura e inmutable de una pista candidata para Fiesta DJ Pro.
class FiestaProCoreTrack {
  const FiestaProCoreTrack({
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
  final FiestaProMark? mark;

  /// Energia efectiva normalizada 0.0..1.0 usada para curva progresiva,
  /// pista puente y seleccion de FX.
  double get effectiveEnergy {
    if (energyRaw != null) {
      return energyRaw!.clamp(0.0, 1.0).toDouble();
    }
    if (energyLevel != null) {
      return ((energyLevel! - kFiestaProEnergyLevelMin) /
              (kFiestaProEnergyLevelMax - kFiestaProEnergyLevelMin))
          .clamp(0.0, 1.0)
          .toDouble();
    }
    if (danceProb != null) {
      return danceProb!.clamp(0.0, 1.0).toDouble();
    }
    return 0.5;
  }

  /// Artista normalizado (desde [artist] explicito o 'Artista - Titulo' en el
  /// nombre del archivo).
  String get normalizedArtist => fiestaProExtractArtist(path, explicit: artist);
}

/// Resultado de evaluar una pista con el filtro duro de energia.
class FiestaEnergyEvaluation {
  const FiestaEnergyEvaluation({
    required this.accepted,
    required this.decision,
  });

  final bool accepted;
  final FiestaEnergyDecision decision;
}

/// Resultado de agrupar pistas por subcarpeta real o fallback plano.
class FiestaProCoreGrouping {
  const FiestaProCoreGrouping({
    required this.groups,
    required this.usedFlatFallback,
    this.fallbackReason,
  });

  final Map<String, List<FiestaProCoreTrack>> groups;
  final bool usedFlatFallback;
  final String? fallbackReason;
}

/// Cursor persistible de un grupo especifico bajo clave aislada `fiesta:<fuente>/<grupo>`.
class FiestaProGroupCursor {
  const FiestaProGroupCursor({
    required this.key,
    this.playedPaths = const <String>[],
    this.cycle = 0,
    this.lastPlayedTurn = -1,
  });

  final String key;
  final List<String> playedPaths;
  final int cycle;
  final int lastPlayedTurn;

  FiestaProGroupCursor copyWith({
    List<String>? playedPaths,
    int? cycle,
    int? lastPlayedTurn,
  }) {
    return FiestaProGroupCursor(
      key: key,
      playedPaths: playedPaths ?? this.playedPaths,
      cycle: cycle ?? this.cycle,
      lastPlayedTurn: lastPlayedTurn ?? this.lastPlayedTurn,
    );
  }

  Map<String, Object?> toJson() => <String, Object?>{
        'key': key,
        'playedPaths': playedPaths,
        'cycle': cycle,
        'lastPlayedTurn': lastPlayedTurn,
      };

  static FiestaProGroupCursor? fromJson(Object? raw) {
    if (raw is! Map) return null;
    final Object? key = raw['key'];
    if (key is! String || !key.startsWith(kFiestaProKeyPrefix)) return null;
    final Object? playedRaw = raw['playedPaths'];
    final List<String> played = <String>[
      if (playedRaw is List)
        for (final Object? item in playedRaw)
          if (item is String && item.isNotEmpty) item,
    ];
    final int cycle = raw['cycle'] is int ? raw['cycle'] as int : 0;
    final int lastTurn =
        raw['lastPlayedTurn'] is int ? raw['lastPlayedTurn'] as int : -1;
    return FiestaProGroupCursor(
      key: key,
      playedPaths: played,
      cycle: cycle < 0 ? 0 : cycle,
      lastPlayedTurn: lastTurn,
    );
  }
}

/// Estado serializable del planificador de Fiesta DJ Pro para una fuente.
class FiestaProState {
  const FiestaProState({
    required this.sourceId,
    this.turnCounter = 0,
    this.lastGroupKey,
    this.cursors = const <String, FiestaProGroupCursor>{},
  });

  final String sourceId;
  final int turnCounter;
  final String? lastGroupKey;
  final Map<String, FiestaProGroupCursor> cursors;

  FiestaProState copyWith({
    String? sourceId,
    int? turnCounter,
    String? lastGroupKey,
    bool clearLastGroupKey = false,
    Map<String, FiestaProGroupCursor>? cursors,
  }) {
    return FiestaProState(
      sourceId: sourceId ?? this.sourceId,
      turnCounter: turnCounter ?? this.turnCounter,
      lastGroupKey:
          clearLastGroupKey ? null : (lastGroupKey ?? this.lastGroupKey),
      cursors: cursors ?? this.cursors,
    );
  }

  Map<String, Object?> toJson() => <String, Object?>{
        'sourceId': sourceId,
        'turnCounter': turnCounter,
        'lastGroupKey': lastGroupKey,
        'cursors': <String, Object?>{
          for (final MapEntry<String, FiestaProGroupCursor> e
              in cursors.entries)
            e.key: e.value.toJson(),
        },
      };

  static FiestaProState fromJson(Object? raw, {required String fallbackSourceId}) {
    if (raw is! Map) return FiestaProState(sourceId: fallbackSourceId);
    final String src =
        raw['sourceId'] is String && (raw['sourceId'] as String).isNotEmpty
            ? raw['sourceId'] as String
            : fallbackSourceId;
    final int turn =
        raw['turnCounter'] is int ? raw['turnCounter'] as int : 0;
    final String? lastKey = raw['lastGroupKey'] is String &&
            (raw['lastGroupKey'] as String).startsWith(kFiestaProKeyPrefix)
        ? raw['lastGroupKey'] as String
        : null;
    final Map<String, FiestaProGroupCursor> cursors =
        <String, FiestaProGroupCursor>{};
    final Object? rawCursors = raw['cursors'];
    if (rawCursors is Map) {
      for (final MapEntry<Object?, Object?> e in rawCursors.entries) {
        final FiestaProGroupCursor? c = FiestaProGroupCursor.fromJson(e.value);
        if (c != null) {
          cursors[c.key] = c;
        }
      }
    }
    return FiestaProState(
      sourceId: src,
      turnCounter: turn < 0 ? 0 : turn,
      lastGroupKey: lastKey,
      cursors: cursors,
    );
  }
}

/// Parametros puros del FX de cabina elegido para una transicion (listos para #13B).
class FiestaCabinFxPlan {
  const FiestaCabinFxPlan({
    required this.fx,
    required this.transitionMs,
    required this.deltaBpm,
    required this.energyJump,
    required this.setChanged,
    required this.reason,
    this.bassSwapAtFraction,
    this.echoFeedback,
    this.echoBeatDiv,
    this.filterCutoffStartHz,
    this.filterCutoffEndHz,
    this.brakeMs,
  });

  final FiestaCabinFx fx;
  final int transitionMs;
  final double deltaBpm;
  final double energyJump;
  final bool setChanged;
  final String reason;
  final double? bassSwapAtFraction;
  final double? echoFeedback;
  final double? echoBeatDiv;
  final double? filterCutoffStartHz;
  final double? filterCutoffEndHz;
  final int? brakeMs;
}

/// Plan resultante de una tanda rotativa de Fiesta DJ Pro.
class FiestaProCoreSetPlan {
  const FiestaProCoreSetPlan({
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
  final List<FiestaProCoreTrack> tracks;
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

/// Resultado de la guarda pura DIF-87 ante un backfill tardio de BPM/ADN.
class FiestaDif87GuardResult {
  const FiestaDif87GuardResult({
    required this.queuePaths,
    required this.blockedReorder,
    required this.protectedCount,
  });

  final List<String> queuePaths;
  final bool blockedReorder;
  final int protectedCount;
}

/// Construye la clave persistente aislada de Fiesta DJ Pro:
/// siempre `fiesta:<fuente>/<grupo>` (nunca `genre:`).
String fiestaProGroupKey(String sourceId, String groupName) {
  final String src = _normKeySegment(sourceId, fallback: 'default');
  final String grp = _normKeySegment(groupName, fallback: 'grupo');
  return '$kFiestaProKeyPrefix$src/$grp';
}

/// Construye el identificador de fuente aislado para Modo Por Carpetas.
String fiestaProFolderSourceId(String folderPath) {
  final String norm = _normalizePath(folderPath).toLowerCase();
  return 'folder:${_normKeySegment(norm, fallback: 'carpeta')}';
}

/// Extrae y normaliza el artista desde [explicit] o desde 'Artista - Titulo'
/// en el nombre de archivo de [path].
String fiestaProExtractArtist(String path, {String? explicit}) {
  if (explicit != null && explicit.trim().isNotEmpty) {
    return _mainArtistKey(explicit);
  }
  final String norm = _normalizePath(path);
  final int slash = norm.lastIndexOf('/');
  String base = slash >= 0 ? norm.substring(slash + 1) : norm;
  final int dot = base.lastIndexOf('.');
  if (dot > 0) base = base.substring(0, dot);
  final int dash = base.indexOf(' - ');
  if (dash > 0) {
    return _mainArtistKey(base.substring(0, dash));
  }
  return '';
}

/// Artista principal: minusculas, sin tildes y sin colaboraciones
/// (coma, &, ft., feat., x, y). Misma regla que _discoveryArtistKey, copiada
/// para no depender de otro modulo.
final RegExp _artistCollabRe = RegExp(
  r'\s*(?:,|&|\bft\.?\b|\bfeat\.?\b|\bx\b| y )\s*',
  caseSensitive: false,
);

String _mainArtistKey(String artist) {
  const String from = 'áàäâãéèëêíìïîóòöôõúùüûñç';
  const String to = 'aaaaaeeeeiiiiooooouuuunc';
  final StringBuffer b = StringBuffer();
  for (final int c in artist.trim().toLowerCase().runes) {
    final String ch = String.fromCharCode(c);
    final int k = from.indexOf(ch);
    b.write(k >= 0 ? to[k] : ch);
  }
  final String main = b.toString().split(_artistCollabRe).first;
  return main.replaceAll(RegExp(r'\s+'), ' ').trim();
}

/// Evalua si [track] supera el filtro duro de energia de Fiesta DJ Pro.
FiestaEnergyEvaluation evaluateFiestaEnergyCore(
  FiestaProCoreTrack track, {
  FiestaEnergyFilterPolicy policy = const FiestaEnergyFilterPolicy(),
  FiestaOffPartyPathPredicate isOffPartyPath = _defaultFalsePredicate,
  FiestaOffPartyNamePredicate isOffPartyName = _defaultFalsePredicate,
  FiestaMixPathPredicate isMixPath = _defaultFalsePredicate,
}) {
  if (policy.bypassAll) {
    if (isOffPartyPath(track.path) ||
        (track.subgenre != null && isOffPartyName(track.subgenre!))) {
      return const FiestaEnergyEvaluation(
        accepted: false,
        decision: FiestaEnergyDecision.rejectedOffPartyGenre,
      );
    }
    return const FiestaEnergyEvaluation(
      accepted: true,
      decision: FiestaEnergyDecision.acceptedDanceProb,
    );
  }

  if (track.mark == FiestaProMark.never) {
    return const FiestaEnergyEvaluation(
      accepted: false,
      decision: FiestaEnergyDecision.rejectedMarkedNever,
    );
  }
  if (track.mark == FiestaProMark.always) {
    return const FiestaEnergyEvaluation(
      accepted: true,
      decision: FiestaEnergyDecision.acceptedMarkedAlways,
    );
  }
  if (isOffPartyPath(track.path) ||
      (track.subgenre != null && isOffPartyName(track.subgenre!))) {
    return const FiestaEnergyEvaluation(
      accepted: false,
      decision: FiestaEnergyDecision.rejectedOffPartyGenre,
    );
  }
  if (track.danceProb != null && track.danceProb! < policy.minDanceProb) {
    return const FiestaEnergyEvaluation(
      accepted: false,
      decision: FiestaEnergyDecision.rejectedLowDanceProb,
    );
  }
  if (track.energyRaw != null && track.energyRaw! < policy.minEnergyRaw) {
    return const FiestaEnergyEvaluation(
      accepted: false,
      decision: FiestaEnergyDecision.rejectedLowEnergyRaw,
    );
  }
  if (track.energyLevel != null &&
      track.energyLevel! <= policy.maxRejectedEnergyLevel) {
    return const FiestaEnergyEvaluation(
      accepted: false,
      decision: FiestaEnergyDecision.rejectedLowEnergyLevel,
    );
  }
  if (track.danceProb != null) {
    return const FiestaEnergyEvaluation(
      accepted: true,
      decision: FiestaEnergyDecision.acceptedDanceProb,
    );
  }
  if (policy.allowMixPathBypass && isMixPath(track.path)) {
    return const FiestaEnergyEvaluation(
      accepted: true,
      decision: FiestaEnergyDecision.acceptedMixBypass,
    );
  }
  if (policy.allowPartialMetadataFallback) {
    final bool hasPositiveEnergy =
        (track.energyRaw != null && track.energyRaw! >= policy.minEnergyRaw) ||
            (track.energyLevel != null &&
              track.energyLevel! >= kFiestaProPartialMinEnergyLevel);
    if (!hasPositiveEnergy) {
      return const FiestaEnergyEvaluation(
        accepted: false,
        decision: FiestaEnergyDecision.rejectedUnmeasured,
      );
    }
    if (track.bpm != null &&
        track.bpm! > 0 &&
        track.bpm! < policy.minPartialBpm) {
      return const FiestaEnergyEvaluation(
        accepted: false,
        decision: FiestaEnergyDecision.rejectedSlowBpmPartial,
      );
    }
    return const FiestaEnergyEvaluation(
      accepted: true,
      decision: FiestaEnergyDecision.acceptedPartialMetadata,
    );
  }
  return const FiestaEnergyEvaluation(
    accepted: false,
    decision: FiestaEnergyDecision.rejectedUnmeasured,
  );
}

/// Agrupa pistas por subcarpeta real (conservando subcarpetas dentro de
/// Musica del Momento / Actualidad*). Si hay < 2 grupos reales utiles, aplica
/// fallback plano por subgenero virtual o bandas BPM coherentes
/// (< 105, 105-122, > 122 BPM).
FiestaProCoreGrouping groupTracksForFiestaProCore(
  List<FiestaProCoreTrack> tracks, {
  String? rootPath,
  bool allowFlatFallback = true,
}) {
  if (tracks.isEmpty) {
    return const FiestaProCoreGrouping(
      groups: <String, List<FiestaProCoreTrack>>{},
      usedFlatFallback: false,
    );
  }

  final String? normRoot =
      rootPath == null || rootPath.trim().isEmpty ? null : _normalizePath(rootPath);
  final Map<String, List<FiestaProCoreTrack>> byFolder =
      <String, List<FiestaProCoreTrack>>{};

  for (final FiestaProCoreTrack t in tracks) {
    final String folderGroup = _extractFolderGroup(t.path, normRoot);
    (byFolder[folderGroup] ??= <FiestaProCoreTrack>[]).add(t);
  }

  final int usefulGroups = byFolder.entries
      .where((MapEntry<String, List<FiestaProCoreTrack>> e) =>
          e.key != '_root' && e.value.isNotEmpty)
      .length;

  if (usefulGroups >= 2 || !allowFlatFallback) {
    final Map<String, List<FiestaProCoreTrack>> sorted =
        <String, List<FiestaProCoreTrack>>{};
    final List<String> keys = byFolder.keys.toList()..sort();
    for (final String k in keys) {
      sorted[k] = List<FiestaProCoreTrack>.unmodifiable(byFolder[k]!);
    }
    return FiestaProCoreGrouping(
      groups: sorted,
      usedFlatFallback: false,
    );
  }

  // Fallback plano 1: subgeneros virtuales explicitos si hay >= 2 distintos.
  final Map<String, List<FiestaProCoreTrack>> bySubgenre =
      <String, List<FiestaProCoreTrack>>{};
  for (final FiestaProCoreTrack t in tracks) {
    final String s = (t.subgenre ?? '').trim();
    if (s.isNotEmpty) {
      (bySubgenre['sub:$s'] ??= <FiestaProCoreTrack>[]).add(t);
    }
  }
  if (bySubgenre.length >= 2 &&
      bySubgenre.values.fold<int>(0, (int a, List<FiestaProCoreTrack> b) => a + b.length) ==
          tracks.length) {
    final Map<String, List<FiestaProCoreTrack>> sorted =
        <String, List<FiestaProCoreTrack>>{};
    final List<String> keys = bySubgenre.keys.toList()..sort();
    for (final String k in keys) {
      sorted[k] = List<FiestaProCoreTrack>.unmodifiable(bySubgenre[k]!);
    }
    return FiestaProCoreGrouping(
      groups: sorted,
      usedFlatFallback: true,
      fallbackReason: 'virtual_subgenres',
    );
  }

  // Fallback plano 2: bandas BPM coherentes (< 105, 105-122, > 122).
  // Solo particiona si existen al menos 2 bandas con >= 2 pistas para evitar
  // micro-fragmentar una carpeta unica en tandas de 1 pista.
  final Map<String, List<FiestaProCoreTrack>> byBpm =
      <String, List<FiestaProCoreTrack>>{};
  for (final FiestaProCoreTrack t in tracks) {
    final String band = fiestaProBpmBand(t.bpm);
    (byBpm[band] ??= <FiestaProCoreTrack>[]).add(t);
  }
  final int solidBands = byBpm.values
      .where((List<FiestaProCoreTrack> list) => list.length >= 2)
      .length;
  if (solidBands >= 2) {
    final Map<String, List<FiestaProCoreTrack>> sorted =
        <String, List<FiestaProCoreTrack>>{};
    for (final String band in const <String>[
      'bpm:<105',
      'bpm:105-122',
      'bpm:>122',
      'bpm:sin_bpm',
    ]) {
      final List<FiestaProCoreTrack>? list = byBpm[band];
      if (list != null && list.isNotEmpty) {
        sorted[band] = List<FiestaProCoreTrack>.unmodifiable(list);
      }
    }
    return FiestaProCoreGrouping(
      groups: sorted,
      usedFlatFallback: true,
      fallbackReason: 'bpm_bands',
    );
  }

  final Map<String, List<FiestaProCoreTrack>> single =
      <String, List<FiestaProCoreTrack>>{};
  final List<String> keys = byFolder.keys.toList()..sort();
  for (final String k in keys) {
    single[k] = List<FiestaProCoreTrack>.unmodifiable(byFolder[k]!);
  }
  return FiestaProCoreGrouping(
    groups: single,
    usedFlatFallback: false,
  );
}

/// Banda BPM coherente para bibliotecas planas.
String fiestaProBpmBand(double? bpm) {
  if (bpm == null || bpm <= 0) return 'bpm:sin_bpm';
  if (bpm < kFiestaProBpmBandLowMax) return 'bpm:<105';
  if (bpm <= kFiestaProBpmBandMidMax) return 'bpm:105-122';
  return 'bpm:>122';
}

/// Selector determinista de los 4 FX de cabina de Fiesta DJ Pro segun
/// |deltaBPM|, salto de energia y cambio de tanda.
FiestaCabinFxPlan selectFiestaCabinFxCore({
  required FiestaProCoreTrack from,
  required FiestaProCoreTrack to,
  required bool setChanged,
}) {
  final double deltaBpm =
      (from.bpm != null && from.bpm! > 0 && to.bpm != null && to.bpm! > 0)
          ? (to.bpm! - from.bpm!).abs()
          : 0.0;
  final double energyJump = to.effectiveEnergy - from.effectiveEnergy;
  final double energyJumpAbs = energyJump.abs();

  if (setChanged) {
    if (deltaBpm >= kFiestaFxExtremeDeltaBpm) {
      return FiestaCabinFxPlan(
        fx: FiestaCabinFx.vinylBrake,
        transitionMs: 1400,
        deltaBpm: deltaBpm,
        energyJump: energyJump,
        setChanged: true,
        reason: 'set_change_extreme_bpm',
        brakeMs: 650,
      );
    }
    if (deltaBpm > kFiestaFxMediumDeltaBpm ||
        energyJumpAbs >= kFiestaFxHighEnergyJump) {
      return FiestaCabinFxPlan(
        fx: FiestaCabinFx.echoOut,
        transitionMs: 3200,
        deltaBpm: deltaBpm,
        energyJump: energyJump,
        setChanged: true,
        reason: 'set_change_medium_or_energy_jump',
        echoFeedback: 0.55,
        echoBeatDiv: 0.5,
      );
    }
    return FiestaCabinFxPlan(
      fx: FiestaCabinFx.filterSweep,
      transitionMs: 4000,
      deltaBpm: deltaBpm,
      energyJump: energyJump,
      setChanged: true,
      reason: 'set_change_smooth_bpm',
      filterCutoffStartHz: 18000.0,
      filterCutoffEndHz: 420.0,
    );
  }

  // Misma tanda.
  if (deltaBpm <= kFiestaFxBlendMaxDeltaBpm &&
      energyJumpAbs <= kFiestaFxHighEnergyJump) {
    return FiestaCabinFxPlan(
      fx: FiestaCabinFx.blendBassSwap,
      transitionMs: 6400,
      deltaBpm: deltaBpm,
      energyJump: energyJump,
      setChanged: false,
      reason: 'same_set_close_bpm',
      bassSwapAtFraction: 0.5,
    );
  }
  if (deltaBpm >= kFiestaFxExtremeDeltaBpm) {
    if (energyJumpAbs >= kFiestaFxBrakeEnergyJump) {
      return FiestaCabinFxPlan(
        fx: FiestaCabinFx.vinylBrake,
        transitionMs: 1200,
        deltaBpm: deltaBpm,
        energyJump: energyJump,
        setChanged: false,
        reason: 'same_set_extreme_bpm_and_energy',
        brakeMs: 550,
      );
    }
    return FiestaCabinFxPlan(
      fx: FiestaCabinFx.echoOut,
      transitionMs: 2800,
      deltaBpm: deltaBpm,
      energyJump: energyJump,
      setChanged: false,
      reason: 'same_set_extreme_bpm',
      echoFeedback: 0.50,
      echoBeatDiv: 0.5,
    );
  }
  if (deltaBpm > kFiestaFxMediumDeltaBpm || energyJump < -kFiestaFxHighEnergyJump) {
    return FiestaCabinFxPlan(
      fx: FiestaCabinFx.echoOut,
      transitionMs: 3000,
      deltaBpm: deltaBpm,
      energyJump: energyJump,
      setChanged: false,
      reason: 'same_set_wide_bpm_or_drop',
      echoFeedback: 0.48,
      echoBeatDiv: 0.75,
    );
  }
  return FiestaCabinFxPlan(
    fx: FiestaCabinFx.filterSweep,
    transitionMs: 4200,
    deltaBpm: deltaBpm,
    energyJump: energyJump,
    setChanged: false,
    reason: 'same_set_medium_bpm_or_energy_lift',
    filterCutoffStartHz: 16000.0,
    filterCutoffEndHz: 500.0,
  );
}

/// Planifica la siguiente tanda rotativa de Fiesta DJ Pro.
FiestaProCoreSetPlan planNextFiestaProSetCore({
  required List<FiestaProCoreTrack> pool,
  required FiestaProState state,
  int setSize = kFiestaProSetSize,
  String? rootPath,
  FiestaProCoreTrack? previousTrack,
  FiestaEnergyFilterPolicy policy = const FiestaEnergyFilterPolicy(),
  bool allowFlatFallback = true,
  FiestaOffPartyPathPredicate isOffPartyPath = _defaultFalsePredicate,
  FiestaOffPartyNamePredicate isOffPartyName = _defaultFalsePredicate,
  FiestaMixPathPredicate isMixPath = _defaultFalsePredicate,
  math.Random? rng,
}) {
  final int effectiveSetSize = setSize < 1 ? 1 : setSize;
  final Map<String, FiestaEnergyDecision> rejected =
      <String, FiestaEnergyDecision>{};
  final List<FiestaProCoreTrack> eligible = <FiestaProCoreTrack>[];

  for (final FiestaProCoreTrack t in pool) {
    final FiestaEnergyEvaluation ev = evaluateFiestaEnergyCore(
      t,
      policy: policy,
      isOffPartyPath: isOffPartyPath,
      isOffPartyName: isOffPartyName,
      isMixPath: isMixPath,
    );
    if (ev.accepted) {
      eligible.add(t);
    } else {
      rejected[t.path] = ev.decision;
    }
  }

  if (eligible.isEmpty) {
    return FiestaProCoreSetPlan(
      groupName: '',
      groupKey: fiestaProGroupKey(state.sourceId, 'vacio'),
      tracks: const <FiestaProCoreTrack>[],
      nextState: state,
      entryTransition: null,
      internalTransitions: const <FiestaCabinFxPlan>[],
      groupResetOccurred: false,
      usedFlatFallback: false,
      bridgeApplied: false,
      rejectedByPath: rejected,
    );
  }

  final FiestaProCoreGrouping grouping = groupTracksForFiestaProCore(
    eligible,
    rootPath: rootPath,
    allowFlatFallback: allowFlatFallback,
  );

  final List<String> groupNames = grouping.groups.keys.toList()..sort();
  final List<String> candidates = groupNames.length >= 2
      ? groupNames
          .where((String g) =>
              fiestaProGroupKey(state.sourceId, g) != state.lastGroupKey)
          .toList()
      : groupNames;
  final List<String> pickPool = candidates.isNotEmpty ? candidates : groupNames;

  // Elegir el grupo que lleva mas tiempo sin sonar (menor lastPlayedTurn).
  pickPool.sort((String a, String b) {
    final String ka = fiestaProGroupKey(state.sourceId, a);
    final String kb = fiestaProGroupKey(state.sourceId, b);
    final int ta = state.cursors[ka]?.lastPlayedTurn ?? -1;
    final int tb = state.cursors[kb]?.lastPlayedTurn ?? -1;
    if (ta != tb) return ta.compareTo(tb);
    return a.compareTo(b);
  });

  final String chosenGroup = pickPool.first;
  final String chosenKey = fiestaProGroupKey(state.sourceId, chosenGroup);
  final List<FiestaProCoreTrack> groupTracks =
      List<FiestaProCoreTrack>.from(grouping.groups[chosenGroup]!)
        ..sort((FiestaProCoreTrack a, FiestaProCoreTrack b) => a.path.compareTo(b.path));

  final FiestaProGroupCursor prevCursor = state.cursors[chosenKey] ??
      FiestaProGroupCursor(key: chosenKey);
  final Set<String> playedSet = prevCursor.playedPaths.toSet();

  List<FiestaProCoreTrack> unplayed = groupTracks
      .where((FiestaProCoreTrack t) => !playedSet.contains(t.path))
      .toList();

  bool groupReset = false;
  int nextCycle = prevCursor.cycle;
  List<String> basePlayed = List<String>.from(prevCursor.playedPaths);

  if (unplayed.isEmpty) {
    // Reinicia unicamente este grupo al agotarse al 100 %.
    groupReset = true;
    nextCycle += 1;
    basePlayed = <String>[];
    unplayed = List<FiestaProCoreTrack>.from(groupTracks);
  }

  final int takeCount = math.min(effectiveSetSize, unplayed.length);
  final List<FiestaProCoreTrack> picked =
      _selectDiverseTracks(unplayed, takeCount, rng: rng);

  // Ordenar con curva de energia progresiva y anti-repeticion de artista.
  List<FiestaProCoreTrack> ordered = _orderEnergyCurveAntiArtist(
    picked,
    previousArtist: previousTrack?.normalizedArtist,
  );

  // Pista puente si cambia de tanda con salto fuerte de BPM o energia.
  bool bridgeApplied = false;
  String? bridgePath;
  double? rawJumpBpm;
  double? bridgedJumpBpm;

  if (previousTrack != null && ordered.length >= 2) {
    final FiestaProCoreTrack naturalFirst = ordered.first;
    final double naturalBpmJump = _bpmDistance(previousTrack, naturalFirst);
    final double naturalEnergyJump =
        (naturalFirst.effectiveEnergy - previousTrack.effectiveEnergy).abs();
    rawJumpBpm = naturalBpmJump;

    if (naturalBpmJump >= kFiestaBridgeMinBpmJump ||
        naturalEnergyJump >= kFiestaBridgeMinEnergyJump) {
      final int bestIdx = _selectBridgeIndex(previousTrack, ordered);
      if (bestIdx > 0) {
        final FiestaProCoreTrack bridge = ordered[bestIdx];
        final List<FiestaProCoreTrack> rest = <FiestaProCoreTrack>[
          for (int i = 0; i < ordered.length; i++)
            if (i != bestIdx) ordered[i],
        ];
        ordered = <FiestaProCoreTrack>[
          bridge,
          ..._orderEnergyCurveAntiArtist(
            rest,
            previousArtist: bridge.normalizedArtist,
          ),
        ];
        bridgeApplied = true;
        bridgePath = bridge.path;
        bridgedJumpBpm = _bpmDistance(previousTrack, bridge);
      } else {
        bridgedJumpBpm = naturalBpmJump;
      }
    }
  }

  final FiestaCabinFxPlan? entryFx = previousTrack != null && ordered.isNotEmpty
      ? selectFiestaCabinFxCore(
          from: previousTrack,
          to: ordered.first,
          setChanged: true,
        )
      : null;

  final List<FiestaCabinFxPlan> internalFx = <FiestaCabinFxPlan>[
    for (int i = 0; i + 1 < ordered.length; i++)
      selectFiestaCabinFxCore(
        from: ordered[i],
        to: ordered[i + 1],
        setChanged: false,
      ),
  ];

  final int nextTurn = state.turnCounter + 1;
  final List<String> updatedPlayed = <String>[
    ...basePlayed,
    for (final FiestaProCoreTrack t in ordered) t.path,
  ];
  final Map<String, FiestaProGroupCursor> updatedCursors =
      Map<String, FiestaProGroupCursor>.from(state.cursors);
  updatedCursors[chosenKey] = FiestaProGroupCursor(
    key: chosenKey,
    playedPaths: updatedPlayed,
    cycle: nextCycle,
    lastPlayedTurn: nextTurn,
  );

  final FiestaProState nextState = FiestaProState(
    sourceId: state.sourceId,
    turnCounter: nextTurn,
    lastGroupKey: chosenKey,
    cursors: updatedCursors,
  );

  return FiestaProCoreSetPlan(
    groupName: chosenGroup,
    groupKey: chosenKey,
    tracks: List<FiestaProCoreTrack>.unmodifiable(ordered),
    nextState: nextState,
    entryTransition: entryFx,
    internalTransitions: List<FiestaCabinFxPlan>.unmodifiable(internalFx),
    groupResetOccurred: groupReset,
    usedFlatFallback: grouping.usedFlatFallback,
    bridgeApplied: bridgeApplied,
    bridgeTrackPath: bridgePath,
    rawOpeningJumpBpm: rawJumpBpm,
    bridgedOpeningJumpBpm: bridgedJumpBpm,
    rejectedByPath: rejected,
  );
}

/// Planifica una tanda para Modo Por Carpetas (Mix + Fiesta) garantizando:
/// - Solo pistas dentro de [folderPath] (0 residuos de carpetas anteriores).
/// - Cursor aislado por carpeta (`fiesta:folder_<carpeta>/<grupo>`).
/// - Si [previousState] pertenecia a otra carpeta, se inicia estado limpio.
FiestaProCoreSetPlan planFolderFiestaProSetCore({
  required String folderPath,
  required List<FiestaProCoreTrack> pool,
  FiestaFolderPlayMode mode = FiestaFolderPlayMode.fiesta,
  FiestaProState? previousState,
  int setSize = kFiestaProSetSize,
  FiestaProCoreTrack? previousTrack,
  FiestaEnergyFilterPolicy? policy,
  FiestaOffPartyPathPredicate isOffPartyPath = _defaultFalsePredicate,
  FiestaOffPartyNamePredicate isOffPartyName = _defaultFalsePredicate,
  FiestaMixPathPredicate isMixPath = _defaultFalsePredicate,
  math.Random? rng,
}) {
  final String normFolder = _normalizePath(folderPath);
  final String folderLower = normFolder.toLowerCase();
  final String prefix = folderLower.endsWith('/') ? folderLower : '$folderLower/';

  // Filtrar estrictamente pistas contenidas en la carpeta elegida.
  final List<FiestaProCoreTrack> scoped = pool.where((FiestaProCoreTrack t) {
    final String p = _normalizePath(t.path).toLowerCase();
    return p.startsWith(prefix);
  }).toList();

  final String expectedSourceId = fiestaProFolderSourceId(normFolder);
  final FiestaProState folderState =
      (previousState != null && previousState.sourceId == expectedSourceId)
          ? previousState
          : FiestaProState(sourceId: expectedSourceId);

  final FiestaEnergyFilterPolicy effectivePolicy = policy ??
      (mode == FiestaFolderPlayMode.mix
          ? const FiestaEnergyFilterPolicy(allowPartialMetadataFallback: true)
          : const FiestaEnergyFilterPolicy());

  // En modo carpeta, si cambia de carpeta no arrastramos previousTrack de otra
  // carpeta para evitar falsas transiciones puente desde residuos previos.
  final FiestaProCoreTrack? scopedPreviousTrack =
      (previousState != null && previousState.sourceId == expectedSourceId)
          ? previousTrack
          : null;

  return planNextFiestaProSetCore(
    pool: scoped,
    state: folderState,
    setSize: setSize,
    rootPath: normFolder,
    previousTrack: scopedPreviousTrack,
    policy: effectivePolicy,
    allowFlatFallback: mode == FiestaFolderPlayMode.fiesta,
    isOffPartyPath: isOffPartyPath,
    isOffPartyName: isOffPartyName,
    isMixPath: isMixPath,
    rng: rng,
  );
}

/// Guarda pura DIF-87: protege el prefijo comprometido / orden de la tanda
/// activa de Fiesta para que un backfill tardio de BPM/ADN nunca reordene ni
/// expulse pistas ya comprometidas de la tanda vigente.
FiestaDif87GuardResult applyFiestaDif87Guard({
  required List<String> activeQueuePaths,
  required int committedPrefixLength,
  required List<String> proposedQueuePaths,
  String? activeListKey,
  bool lockEntireQueueOnFiestaKey = false,
}) {
  if (activeQueuePaths.isEmpty) {
    return FiestaDif87GuardResult(
      queuePaths: List<String>.unmodifiable(proposedQueuePaths),
      blockedReorder: false,
      protectedCount: 0,
    );
  }

  final bool isFiestaKey =
      activeListKey != null && activeListKey.startsWith(kFiestaProKeyPrefix);

  if (isFiestaKey && lockEntireQueueOnFiestaKey) {
    final bool changed = !_samePathOrder(activeQueuePaths, proposedQueuePaths);
    return FiestaDif87GuardResult(
      queuePaths: List<String>.unmodifiable(activeQueuePaths),
      blockedReorder: changed,
      protectedCount: activeQueuePaths.length,
    );
  }

  final int clampedPrefix =
      committedPrefixLength.clamp(0, activeQueuePaths.length);
  final List<String> lockedPrefix = activeQueuePaths.sublist(0, clampedPrefix);
  final Set<String> lockedSet = lockedPrefix.toSet();

  final List<String> tail = <String>[
    for (final String p in proposedQueuePaths)
      if (!lockedSet.contains(p)) p,
  ];
  final List<String> merged = <String>[...lockedPrefix, ...tail];
  final bool blocked = !_samePathOrder(merged, proposedQueuePaths);

  return FiestaDif87GuardResult(
    queuePaths: List<String>.unmodifiable(merged),
    blockedReorder: blocked,
    protectedCount: clampedPrefix,
  );
}

// ---------------------------------------------------------------------------
// Helpers internos puros
// ---------------------------------------------------------------------------

/// Selecciona [count] pistas por rondas de artista principal: no repite un
/// artista mientras quede alguno sin usar en la ronda. Con [rng] baraja los
/// artistas y las pistas de cada uno; sin [rng] conserva el orden estable de
/// [unplayed]. Las pistas sin artista conocido no cuentan como repeticion.
List<FiestaProCoreTrack> _selectDiverseTracks(
  List<FiestaProCoreTrack> unplayed,
  int count, {
  math.Random? rng,
}) {
  final List<List<FiestaProCoreTrack>> buckets = <List<FiestaProCoreTrack>>[];
  final Map<String, List<FiestaProCoreTrack>> byArtist =
      <String, List<FiestaProCoreTrack>>{};
  for (final FiestaProCoreTrack t in unplayed) {
    final String artist = t.normalizedArtist;
    if (artist.isEmpty) {
      buckets.add(<FiestaProCoreTrack>[t]);
      continue;
    }
    List<FiestaProCoreTrack>? bucket = byArtist[artist];
    if (bucket == null) {
      bucket = <FiestaProCoreTrack>[];
      byArtist[artist] = bucket;
      buckets.add(bucket);
    }
    bucket.add(t);
  }
  if (rng != null) {
    for (final List<FiestaProCoreTrack> bucket in buckets) {
      bucket.shuffle(rng);
    }
    buckets.shuffle(rng);
  }

  final List<FiestaProCoreTrack> picked = <FiestaProCoreTrack>[];
  for (int round = 0; picked.length < count; round++) {
    bool any = false;
    for (final List<FiestaProCoreTrack> bucket in buckets) {
      if (round >= bucket.length) continue;
      any = true;
      picked.add(bucket[round]);
      if (picked.length == count) break;
    }
    if (!any) break;
  }
  return picked;
}

List<FiestaProCoreTrack> _orderEnergyCurveAntiArtist(
  List<FiestaProCoreTrack> tracks, {
  String? previousArtist,
}) {
  if (tracks.length <= 1) return List<FiestaProCoreTrack>.from(tracks);

  final List<FiestaProCoreTrack> remaining = List<FiestaProCoreTrack>.from(tracks)
    ..sort((FiestaProCoreTrack a, FiestaProCoreTrack b) {
      final int e = a.effectiveEnergy.compareTo(b.effectiveEnergy);
      if (e != 0) return e;
      final double ba = a.bpm ?? 0;
      final double bb = b.bpm ?? 0;
      final int bpmCmp = ba.compareTo(bb);
      if (bpmCmp != 0) return bpmCmp;
      return a.path.compareTo(b.path);
    });

  final List<FiestaProCoreTrack> ordered = <FiestaProCoreTrack>[];
  String lastArtist = (previousArtist ?? '').trim();

  while (remaining.isNotEmpty) {
    int pickIdx = 0;
    if (lastArtist.isNotEmpty) {
      final int altIdx = remaining.indexWhere((FiestaProCoreTrack t) {
        final String a = t.normalizedArtist;
        return a.isEmpty || a != lastArtist;
      });
      if (altIdx >= 0) pickIdx = altIdx;
    }
    final FiestaProCoreTrack chosen = remaining.removeAt(pickIdx);
    ordered.add(chosen);
    lastArtist = chosen.normalizedArtist;
  }
  return ordered;
}

int _selectBridgeIndex(
  FiestaProCoreTrack previousTrack,
  List<FiestaProCoreTrack> ordered,
) {
  int bestIdx = 0;
  double bestScore = double.infinity;
  final String prevArtist = previousTrack.normalizedArtist;

  for (int i = 0; i < ordered.length; i++) {
    final FiestaProCoreTrack candidate = ordered[i];
    final double bpmTerm = _bpmDistance(previousTrack, candidate) / 20.0;
    final double energyTerm =
        (candidate.effectiveEnergy - previousTrack.effectiveEnergy).abs() /
            0.25;
    final double artistPenalty = (prevArtist.isNotEmpty &&
            candidate.normalizedArtist == prevArtist)
        ? 0.75
        : 0.0;
    final double score = bpmTerm + energyTerm + artistPenalty;
    if (score < bestScore - 1e-9) {
      bestScore = score;
      bestIdx = i;
    }
  }
  return bestIdx;
}

double _bpmDistance(FiestaProCoreTrack a, FiestaProCoreTrack b) {
  if (a.bpm == null || a.bpm! <= 0 || b.bpm == null || b.bpm! <= 0) return 0.0;
  return (a.bpm! - b.bpm!).abs();
}

String _extractFolderGroup(String path, String? normRoot) {
  final String norm = _normalizePath(path);
  List<String> relSegs;

  if (normRoot != null) {
    final String rootLower = normRoot.toLowerCase();
    final String normLower = norm.toLowerCase();
    final String prefix = rootLower.endsWith('/') ? rootLower : '$rootLower/';
    if (normLower.startsWith(prefix)) {
      relSegs = norm
          .substring(prefix.length)
          .split('/')
          .where((String s) => s.isNotEmpty)
          .toList();
    } else {
      relSegs = norm.split('/').where((String s) => s.isNotEmpty).toList();
    }
  } else {
    relSegs = norm.split('/').where((String s) => s.isNotEmpty).toList();
  }

  // Quitar el nombre de archivo.
  if (relSegs.length <= 1) return '_root';
  final List<String> dirs = relSegs.sublist(0, relSegs.length - 1);

  if (normRoot != null) {
    if (dirs.length >= 2 && _isMomentoContainer(dirs.first)) {
      return '${dirs[0]}/${dirs[1]}';
    }
    return dirs.first;
  }

  // Sin rootPath: usar directorio padre inmediato, preservando contenedor Momento.
  if (dirs.length >= 2 && _isMomentoContainer(dirs[dirs.length - 2])) {
    return '${dirs[dirs.length - 2]}/${dirs.last}';
  }
  return dirs.last;
}

bool _isMomentoContainer(String folderName) {
  final String folded = _foldText(folderName).trim();
  for (final String p in _kMomentoContainerPrefixes) {
    if (folded == p || folded.startsWith(p)) return true;
  }
  return false;
}

String _normalizePath(String path) {
  String p = path.trim().replaceAll('\\', '/');
  while (p.endsWith('/') && p.length > 1) {
    p = p.substring(0, p.length - 1);
  }
  return p;
}

String _foldText(String input) {
  const String from = 'áéíóúüñÁÉÍÓÚÜÑ';
  const String to = 'aeiouunaeiouun';
  final StringBuffer sb = StringBuffer();
  for (final int r in input.runes) {
    final String c = String.fromCharCode(r);
    final int idx = from.indexOf(c);
    sb.write(idx >= 0 ? to[idx] : c.toLowerCase());
  }
  return sb.toString();
}

String _normKeySegment(String raw, {required String fallback}) {
  final String folded = _foldText(raw).trim();
  final String cleaned = folded
      .replaceAll(RegExp(r'[^a-z0-9/_-]+'), '_')
      .replaceAll(RegExp(r'_+'), '_')
      .replaceAll(RegExp(r'^[_/]+|[_/]+$'), '');
  return cleaned.isEmpty ? fallback : cleaned;
}

bool _samePathOrder(List<String> a, List<String> b) {
  if (a.length != b.length) return false;
  for (int i = 0; i < a.length; i++) {
    if (a[i] != b[i]) return false;
  }
  return true;
}

