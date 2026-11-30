import 'dart:io' show Platform;

import 'package:flutter/foundation.dart' show visibleForTesting;

import 'android/explorer_android.dart';
import 'android/paths_android.dart';
import 'explorer_adapter.dart';
import 'explorer_io.dart';
import 'ios/explorer_ios.dart';
import 'ios/paths_ios.dart';
import 'macos/explorer_macos.dart';
import 'macos/paths_macos.dart';
import 'paths_adapter.dart';
import 'storage_permissions.dart';
import 'windows/explorer_windows.dart';
import 'windows/paths_windows.dart';

export 'explorer_adapter.dart';
export 'paths_adapter.dart';
export 'storage_permissions.dart';

/// Sistema operativo para el que la app elige adaptadores.
enum TargetOs { android, ios, windows, macos, linux, other }

/// DIF-48 paso 2: registro de plataforma. Es el UNICO archivo de `lib/core/platform/`
/// que mira `Platform.isX` (ARQUITECTURA.md §1.3 y §6). El resto de la app pide
/// a este registro el adaptador de su plataforma.
///
/// Las pruebas fuerzan la plataforma y el entorno con [debugForce], asi las
/// rutas de Android, macOS e iOS se prueban en la laptop Windows.
class PlatformRegistry {
  PlatformRegistry._();

  static TargetOs? _forcedOs;
  static Map<String, String>? _forcedEnv;
  static StoragePermissions? _forcedPermissions;

  /// Plataforma actual (la forzada en pruebas, si hay).
  static TargetOs get os => _forcedOs ?? _detect();

  /// Variables de entorno (las forzadas en pruebas, si hay).
  static Map<String, String> get environment =>
      _forcedEnv ?? Platform.environment;

  /// Cierto si una prueba forzo la plataforma.
  static bool get isForced => _forcedOs != null;

  static TargetOs _detect() {
    if (Platform.isAndroid) return TargetOs.android;
    if (Platform.isIOS) return TargetOs.ios;
    if (Platform.isWindows) return TargetOs.windows;
    if (Platform.isMacOS) return TargetOs.macos;
    if (Platform.isLinux) return TargetOs.linux;
    return TargetOs.other;
  }

  /// Rutas de musica de la plataforma actual (raiz Music unica).
  static PathsAdapter get paths {
    final Map<String, String> env = environment;
    switch (os) {
      case TargetOs.android:
        return const PathsAndroid();
      case TargetOs.ios:
        return PathsIos(env);
      case TargetOs.windows:
        return PathsWindows(env);
      case TargetOs.macos:
      case TargetOs.linux:
      case TargetOs.other:
        return PathsMacos(env);
    }
  }

  /// DIF-48 paso 3: Explorador de la plataforma actual.
  static ExplorerAdapter get explorer {
    final PathsAdapter p = paths;
    switch (os) {
      case TargetOs.android:
        return ExplorerAndroid(p);
      case TargetOs.ios:
        return ExplorerIos(p);
      case TargetOs.windows:
        return ExplorerWindows(p);
      case TargetOs.macos:
        return ExplorerMacos(p);
      case TargetOs.linux:
        return IoExplorer(p);
      case TargetOs.other:
        return IoExplorer(p, fixedRoot: '/');
    }
  }

  /// Permisos de almacenamiento (`permission_handler`; un falso en pruebas).
  static StoragePermissions get storagePermissions =>
      _forcedPermissions ?? const HandlerStoragePermissions();

  /// Solo pruebas: fuerza la plataforma y, si se dan, el entorno y los
  /// permisos.
  @visibleForTesting
  static void debugForce(
    TargetOs os, {
    Map<String, String>? environment,
    StoragePermissions? storagePermissions,
  }) {
    _forcedOs = os;
    _forcedEnv = environment;
    _forcedPermissions = storagePermissions;
  }

  /// Solo pruebas: vuelve a la plataforma y el entorno reales.
  @visibleForTesting
  static void debugReset() {
    _forcedOs = null;
    _forcedEnv = null;
    _forcedPermissions = null;
  }
}
