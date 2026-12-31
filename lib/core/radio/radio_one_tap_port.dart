// #22 RADIO-1TAP-PARITY: puerto liviano en core/radio para desacoplar:
// 1) Botones 1-toque de escritorio (dj -> core/radio <- descubre), y
// 2) Inyeccion en memoria tras Aceptar diferido (descubre -> core/radio <- estaciones).
import 'package:flutter/foundation.dart';

typedef RadioInjectAcceptedCallback =
    void Function(String stationId, String subGenreId, String path);

class RadioPendingTrackInfo {
  const RadioPendingTrackInfo({
    required this.id,
    required this.title,
    required this.file,
    this.stationId,
    this.subGenreId,
    required this.genre,
  });

  final String id;
  final String title;
  final String file;
  final String? stationId;
  final String? subGenreId;
  final String genre;
}

class RadioAcceptFolderOption {
  const RadioAcceptFolderOption(this.path, this.label);

  final String path;
  final String label;
}

class RadioOneTapDelegate {
  const RadioOneTapDelegate({
    required this.pendingForPath,
    required this.deferredAccepts,
    required this.toggleDeferredAccept,
    required this.setDeferredAcceptDir,
    required this.discardOneClick,
    required this.ensureTrackWatcher,
    required this.handleTrackChanged,
    required this.drainPendingMaster,
    required this.loadFolders,
    required this.suggestFolder,
    required this.hasRegenial,
  });

  final RadioPendingTrackInfo? Function(String path) pendingForPath;
  final ValueListenable<Map<String, String>> deferredAccepts;
  final String? Function(String id) toggleDeferredAccept;
  final String? Function(String id, String destDir) setDeferredAcceptDir;
  final Future<void> Function(
    String id, {
    required Future<void> Function() onSkip,
    String? currentTrackPath,
  })
  discardOneClick;
  final void Function(void Function() Function() attach) ensureTrackWatcher;
  final Future<void> Function(String? currentTrackPath) handleTrackChanged;
  final Future<int> Function({bool isPlaying}) drainPendingMaster;
  final Future<List<RadioAcceptFolderOption>> Function() loadFolders;
  final String? Function(
    List<RadioAcceptFolderOption> folders,
    RadioPendingTrackInfo entry,
  )
  suggestFolder;
  final bool Function() hasRegenial;
}

class RadioOneTapPort {
  RadioOneTapPort._();

  static RadioInjectAcceptedCallback? _injectAccepted;
  static RadioOneTapDelegate? _delegate;

  /// Notifica cambios de registro o de entradas pendientes a la UI de escritorio.
  static final ValueNotifier<int> version = ValueNotifier<int>(0);

  static RadioOneTapDelegate? get delegate => _delegate;

  static void registerInjectAccepted(RadioInjectAcceptedCallback cb) {
    _injectAccepted = cb;
  }

  static void notifyAccepted(String stationId, String subGenreId, String path) {
    final RadioInjectAcceptedCallback? cb = _injectAccepted;
    if (cb == null) return;
    cb(stationId, subGenreId, path);
  }

  static void registerDelegate(RadioOneTapDelegate delegate) {
    _delegate = delegate;
    version.value++;
  }

  static void clearDelegate(RadioOneTapDelegate delegate) {
    if (identical(_delegate, delegate)) {
      _delegate = null;
      version.value++;
    }
  }

  static void notifyEntriesChanged() {
    version.value++;
  }

  @visibleForTesting
  static void resetForTest() {
    _injectAccepted = null;
    _delegate = null;
    version.value++;
  }
}
