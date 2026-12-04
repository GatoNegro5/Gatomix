// Similitud C4 (Gabriel pt569u, 2026-12-04): modelo CLAP2-XS int8
// (laion/clap2-xs-audioxl-s1B, pesos Apache-2.0; ver docs/LICENCIAS_MODELOS.md)
// empaquetado para "Estacion desde esta cancion" de Radio.
//
// Escritorio (Windows, macOS): Rust (`rust/src/clap2_genre.rs`,
// find_model_dir) busca `assets/models/clap2` subiendo desde el ejecutable;
// aqui no se hace nada.
// Android e iPhone: se extraen los 2 archivos que lee Rust a
// <soporte>/models/clap2 (idempotente por tamano, en segundo plano, `.part` y
// rename) y la carpeta se publica con GMX_CLAP2_DIR (setenv de libc).
// La proyeccion LDA (`similitud_lda.json`) la lee Dart directo del bundle.
// Sin FFI nuevo ni cambios en frb_generated.
import 'dart:async';
import 'dart:io';

import 'package:flutter/foundation.dart' show debugPrint, visibleForTesting;
import 'package:flutter/services.dart' show ByteData, rootBundle;
import 'package:path_provider/path_provider.dart';

import '../beat_this_model_assets.dart' show BeatThisModelAssets;
import '../platform/platform_registry.dart';

typedef Clap2AssetLoader = Future<ByteData> Function(String key);
typedef Clap2EnvSetter = bool Function(String name, String value);

class Clap2ModelAssets {
  Clap2ModelAssets._();

  static const String envVar = 'GMX_CLAP2_DIR';
  static const String assetDir = 'assets/models/clap2';
  static const String modelFile = 'clap2_xs_int8.onnx';
  static const String headFile = 'clap2_genre_head.json';
  static const String ldaFile = 'similitud_lda.json';

  /// Tamano exacto de los archivos que lee Rust (la prueba los compara).
  static const Map<String, int> files = <String, int>{
    modelFile: 20374172,
    headFile: 60573,
  };

  /// Tamano exacto de la LDA versionada (la lee Dart del bundle).
  static const int ldaBytes = 48451;

  static String get ldaAsset => '$assetDir/$ldaFile';

  @visibleForTesting
  static Future<bool>? extraction;

  /// Similitud C8: cierto cuando el modelo quedo extraido (false en
  /// escritorio o si fallo).
  static Future<bool> get ready => extraction ?? Future<bool>.value(false);

  static bool _needsExtraction(TargetOs os) =>
      os == TargetOs.android || os == TargetOs.ios;

  /// Arranque: en Android/iPhone fija la carpeta para Rust y lanza la
  /// extraccion en segundo plano. Nunca lanza.
  static Future<void> start({
    Future<String> Function()? supportDir,
    Clap2EnvSetter? setEnv,
    Clap2AssetLoader? load,
  }) async {
    final String? dir = await exposeDir(supportDir: supportDir, setEnv: setEnv);
    if (dir == null) return;
    extraction = extractTo(dir, load ?? rootBundle.load);
    unawaited(extraction);
  }

  /// Android/iPhone: `<soporte>/models/clap2` publicado en [envVar].
  static Future<String?> exposeDir({
    Future<String> Function()? supportDir,
    Clap2EnvSetter? setEnv,
  }) async {
    if (!_needsExtraction(PlatformRegistry.os)) return null;
    try {
      final String base = await (supportDir ?? _supportDir)();
      final String sep = Platform.pathSeparator;
      final String dir = '$base${sep}models${sep}clap2';
      final Clap2EnvSetter set = setEnv ?? BeatThisModelAssets.posixSetenv;
      if (!set(envVar, dir)) {
        return null;
      }
      return dir;
    } catch (e) {
      debugPrint('[CLAP2] sin carpeta para el modelo: $e');
      return null;
    }
  }

  /// Copia los 2 archivos a [dirPath] si faltan o cambio su tamano. Cierto si
  /// quedan completos. Nunca lanza.
  static Future<bool> extractTo(String dirPath, Clap2AssetLoader load) async {
    final String sep = Platform.pathSeparator;
    try {
      await Directory(dirPath).create(recursive: true);
      for (final MapEntry<String, int> e in files.entries) {
        final File dst = File('$dirPath$sep${e.key}');
        if (await dst.exists() && await dst.length() == e.value) continue;
        final ByteData data = await load('$assetDir/${e.key}');
        if (data.lengthInBytes != e.value) {
          debugPrint(
            '[CLAP2] ${e.key}: ${data.lengthInBytes} bytes, se esperaban ${e.value}',
          );
          return false;
        }
        final File tmp = File('${dst.path}.part');
        try {
          await tmp.writeAsBytes(
            data.buffer.asUint8List(data.offsetInBytes, data.lengthInBytes),
            flush: true,
          );
          if (await dst.exists()) await dst.delete();
          await tmp.rename(dst.path);
        } finally {
          if (await tmp.exists()) await tmp.delete();
        }
      }
      return true;
    } catch (e) {
      debugPrint('[CLAP2] extraccion fallida: $e');
      return false;
    }
  }

  static Future<String> _supportDir() async =>
      (await getApplicationSupportDirectory()).path;
}
