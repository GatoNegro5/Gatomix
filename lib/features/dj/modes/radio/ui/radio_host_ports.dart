import 'package:flutter/widgets.dart';

/// Pestanas del Hub (mismos textos que `kListenTabGenres` /
/// `kListenTabFolders` de core/radio_listen.dart). Esta feature no puede
/// importar ese archivo (modulo radio) hasta el paso 9 de ARQUITECTURA; la
/// prueba `radio_screen_host_test.dart` exige que sigan iguales.
const String kRadioTabGenres = 'generos';
const String kRadioTabFolders = 'carpetas';

/// DIF-49: lo que la vista del modo Radio necesita de FUERA del modulo Dj
/// (estaciones, DESCUBRE, explorador movil, vista disco). Lo arma la pantalla
/// Dj (`LiveDjRadioHost` en livedj_workspace.dart) con las acciones que ya
/// existen; la vista no las cambia ni las copia.
class RadioHostPorts {
  const RadioHostPorts({
    required this.stationKey,
    required this.listenTab,
    required this.onOpenTab,
    required this.onOpenStations,
    required this.pendingNew,
    required this.onOpenInbox,
    required this.internetOn,
    required this.onInternet,
    required this.isInternet,
    required this.runReset,
    required this.onAddSongs,
    required this.onDiscView,
    this.onSimilarStation,
    this.trackActions,
  });

  /// Estacion que suena (`vibeHub.activeStation`); null = tu biblioteca.
  final String? stationKey;

  /// Pestana activa del Hub ([kRadioTabGenres] o [kRadioTabFolders]).
  final String listenTab;

  /// Elige la pestana y abre el Hub en la hoja (igual que MobileListenTabs).
  final Future<void> Function(String tab) onOpenTab;

  /// Abre la hoja de generos (showVibeHubSheet).
  final VoidCallback onOpenStations;

  /// Canciones de DESCUBRE por revisar (`curator.pending.length`).
  final int pendingNew;

  /// Abre la bandeja de nuevas (showCuratorInbox).
  final VoidCallback onOpenInbox;

  /// Casilla "Nuevas de internet" (`vibeHub.radioInternet`).
  final bool internetOn;
  final ValueChanged<bool> onInternet;

  /// true si la ruta es una nueva de internet pendiente (isDescubrePending).
  final bool Function(String path) isInternet;

  /// Confirma y reinicia la lista (runPersistentListReset).
  final Future<bool> Function(Future<bool> Function() restart) runReset;

  /// "+ Agregar canciones" (explorador movil de siempre).
  final VoidCallback onAddSongs;

  /// Vista disco (liveDjPlaylistViewProvider).
  final VoidCallback onDiscView;

  /// Similitud C7: "Estacion desde esta cancion" (vibeHub.playSimilarStation);
  /// devuelve el aviso. null = la opcion no se muestra.
  final Future<String> Function(String seedPath)? onSimilarStation;

  /// PENDIENTE-1B: Aceptar / Eliminar de la que suena si es DESCUBRE pendiente
  /// (RadioTrackActions). null = no aplica (0 dp).
  final Widget? trackActions;
}