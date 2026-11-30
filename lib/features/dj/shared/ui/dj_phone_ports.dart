import 'package:flutter/widgets.dart';

/// Pestanas del Hub (mismos textos que `kListenTabGenres` /
/// `kListenTabFolders` de core/radio_listen.dart). dj/shared no puede
/// importar ese archivo (modulo radio) hasta el paso 9 de ARQUITECTURA; las
/// pruebas de Automix y Fiesta exigen que sigan iguales.
const String kDjTabGenres = 'generos';
const String kDjTabFolders = 'carpetas';

/// DIF-52: lo que la pantalla de telefono de Automix y Fiesta necesita de
/// FUERA del modulo Dj (Hub de estaciones, DESCUBRE, explorador movil, vista
/// disco). Lo arma la pantalla Dj (`LiveDjAutomixHost` / `LiveDjFiestaHost`
/// en livedj_workspace.dart) con las acciones que ya existen.
class DjPhoneHostPorts {
  const DjPhoneHostPorts({
    required this.stationKey,
    required this.listenTab,
    required this.onOpenTab,
    required this.onOpenStations,
    required this.pendingNew,
    required this.onOpenInbox,
    required this.isNew,
    required this.newActions,
    required this.runReset,
    required this.onAddSongs,
    required this.onDiscView,
  });

  /// Estacion que suena (`vibeHub.activeStation`); null = tu biblioteca.
  final String? stationKey;

  /// Pestana activa del Hub ([kDjTabGenres] o [kDjTabFolders]).
  final String listenTab;

  /// Elige la pestana y abre el Hub en la hoja (igual que MobileListenTabs).
  final Future<void> Function(String tab) onOpenTab;

  /// Abre la hoja "Estaciones & Generos" (lo que hacia el boton ✨).
  final VoidCallback onOpenStations;

  /// Canciones de DESCUBRE por revisar (`curator.pending.length`).
  final int pendingNew;

  /// Abre la bandeja de nuevas (boton "Nuevas (N)").
  final VoidCallback onOpenInbox;

  /// true si la ruta es una nueva de DESCUBRE pendiente.
  final bool Function(String path) isNew;

  /// "Nueva" + Aceptar / Eliminar de esa fila (DescubreQueueActions).
  final Widget Function(String path) newActions;

  /// Confirma y reinicia la lista activa (runPersistentListReset).
  final Future<bool> Function(Future<bool> Function() restart) runReset;

  /// "+ Agregar canciones" (explorador movil de siempre).
  final VoidCallback onAddSongs;

  /// Vista disco (liveDjPlaylistViewProvider).
  final VoidCallback onDiscView;
}
