// #13B FIESTA-DJ-PRO: resumen liviano del set activo y provider compartido
// en core/fiesta_pro/ para que estaciones (Hub) publique y dj (cabina) lea
// sin violar la guardia de dependencias.
import 'package:flutter_riverpod/flutter_riverpod.dart';

import 'fiesta_pro_core.dart';

/// Resumen liviano del set activo de Fiesta DJ Pro (solo lectura para la UI).
class FiestaProActiveSummary {
  const FiestaProActiveSummary({
    required this.stationKey,
    required this.blockName,
    required this.trackIndex,
    required this.setSize,
    this.suggestedFx,
    this.fxReason,
    this.setPaths = const <String>[],
    this.internalFx = const <FiestaCabinFx>[],
  });

  final String stationKey;
  final String blockName;

  /// Indice 1-based de la pista dentro del set activo.
  final int trackIndex;

  /// Tamano de set planificado (tomado dinamicamente del planificador, p. ej. 8).
  final int setSize;

  final FiestaCabinFx? suggestedFx;
  final String? fxReason;
  final List<String> setPaths;
  final List<FiestaCabinFx> internalFx;

  String get progressLabel => '$trackIndex/$setSize';

  static String fxLabel(FiestaCabinFx fx) => switch (fx) {
    FiestaCabinFx.blendBassSwap => 'Bass Swap',
    FiestaCabinFx.echoOut => 'Echo Out',
    FiestaCabinFx.filterSweep => 'Filter Sweep',
    FiestaCabinFx.vinylBrake => 'Vinyl Brake',
  };

  FiestaProActiveSummary copyWith({
    String? stationKey,
    String? blockName,
    int? trackIndex,
    int? setSize,
    FiestaCabinFx? suggestedFx,
    bool clearSuggestedFx = false,
    String? fxReason,
    List<String>? setPaths,
    List<FiestaCabinFx>? internalFx,
  }) {
    return FiestaProActiveSummary(
      stationKey: stationKey ?? this.stationKey,
      blockName: blockName ?? this.blockName,
      trackIndex: trackIndex ?? this.trackIndex,
      setSize: setSize ?? this.setSize,
      suggestedFx: clearSuggestedFx ? null : (suggestedFx ?? this.suggestedFx),
      fxReason: fxReason ?? this.fxReason,
      setPaths: setPaths ?? this.setPaths,
      internalFx: internalFx ?? this.internalFx,
    );
  }
}

/// Provider compartido entre Hub (estaciones) y cabina Fiesta (dj).
final StateProvider<FiestaProActiveSummary?> fiestaProSummaryProvider =
    StateProvider<FiestaProActiveSummary?>((Ref ref) => null);
