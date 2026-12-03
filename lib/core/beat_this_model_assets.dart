// 3.2.55 (BPM Paso 2, Gabriel t484u): modelo Beat This! final0 int8 (MIT) en
// las 4 plataformas.
//
// Escritorio (Windows, macOS): Flutter deja los assets como archivos junto al
// ejecutable y Rust (`rust/src/beat_this_octave.rs`) los busca solo; aqui no
// se hace nada.
// Android e iPhone: se extraen los 2 archivos del bundle a
// <soporte>/models/beat_this (idempotente por tamano, en segundo plano, sin
// bloquear el arranque) y la carpeta se publica a Rust con la variable de
// entorno GMX_BEAT_THIS_DIR (setenv de libc en el mismo proceso: Rust la lee
// con std::env). Se fija ANTES de cualquier analisis; Rust no recuerda "sin
// modelo" y lo encuentra en cuanto la extraccion termina (rename atomico).
// Sin FFI nuevo ni cambios en frb_generated.
import 'dart:async';
import 'dart:ffi';
import 'dart:io';

import 'package:ffi/ffi.dart';
import 'package:flutter/foundation.dart' show debugPrint, visibleForTesting;
import 'package:flutter/services.dart' show ByteData, rootBundle;
import 'package:path_provider/path_provider.dart';

import 'platform/platform_registry.dart';

typedef BeatThisAssetLoader = Future<ByteData> Function(String key);
typedef BeatThisEnvSetter = bool Function(String name, String value);

class BeatThisModelAssets {
  BeatThisModelAssets._();

  static const String envVar = 'GMX_BEAT_THIS_DIR';
  static const String assetDir = 'assets/models/beat_this';
  static const String beatFile = 'beat_this_final0_int8.onnx';
  static const String melFile = 'beat_this_mel.onnx';

  /// Tamano exacto de cada asset (la prueba lo compara con los archivos reales).
  static const Map<String, int> files = <String, int>{
    beatFile: 22975915,
    melFile: 270742,
  };

  /// Extraccion en curso o terminada (la ultima lanzada por [start]).
  @visibleForTesting
  static Future<bool>? extraction;

  static bool _needsExtraction(TargetOs os) =>
      os == TargetOs.android || os == TargetOs.ios;

  /// Arranque: en Android/iPhone fija la carpeta para Rust y lanza la
  /// extraccion en segundo plano. Nunca lanza.
  static Future<void> start({
    Future<String> Function()? supportDir,
    BeatThisEnvSetter? setEnv,
    BeatThisAssetLoader? load,
  }) async {
    final String? dir = await exposeDir(supportDir: supportDir, setEnv: setEnv);
    if (dir == null) return;
    extraction = extractTo(dir, load ?? rootBundle.load);
    unawaited(extraction);
  }

  /// Android/iPhone: `<soporte>/models/beat_this` publicado en [envVar].
  /// Escritorio o error: null (Rust usa los assets junto al ejecutable).
  static Future<String?> exposeDir({
    Future<String> Function()? supportDir,
    BeatThisEnvSetter? setEnv,
  }) async {
    if (!_needsExtraction(PlatformRegistry.os)) return null;
    try {
      final String base = await (supportDir ?? _supportDir)();
      final String sep = Platform.pathSeparator;
      final String dir = '$base${sep}models${sep}beat_this';
      if (!(setEnv ?? posixSetenv)(envVar, dir)) return null;
      return dir;
    } catch (e) {
      debugPrint('[BEAT_THIS] sin carpeta para el modelo: $e');
      return null;
    }
  }

  /// Copia los 2 modelos a [dirPath] si faltan o cambio su tamano. Escribe a
  /// `.part` y renombra (Rust nunca ve un archivo a medias). Cierto si los 2
  /// quedan completos. Nunca lanza.
  static Future<bool> extractTo(String dirPath, BeatThisAssetLoader load) async {
    final String sep = Platform.pathSeparator;
    try {
      await Directory(dirPath).create(recursive: true);
      for (final MapEntry<String, int> e in files.entries) {
        final File dst = File('$dirPath$sep${e.key}');
        if (await dst.exists() && await dst.length() == e.value) continue;
        final ByteData data = await load('$assetDir/${e.key}');
        if (data.lengthInBytes != e.value) {
          debugPrint('[BEAT_THIS] ${e.key}: ${data.lengthInBytes} bytes, se esperaban ${e.value}');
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
      debugPrint('[BEAT_THIS] extraccion fallida: $e');
      return false;
    }
  }

  static Future<String> _supportDir() async =>
      (await getApplicationSupportDirectory()).path;

  /// setenv(3) de libc en el proceso actual (Android e iPhone).
  static bool posixSetenv(String name, String value) {
    final int Function(Pointer<Utf8>, Pointer<Utf8>, int) setenv = DynamicLibrary.process()
        .lookupFunction<Int32 Function(Pointer<Utf8>, Pointer<Utf8>, Int32),
            int Function(Pointer<Utf8>, Pointer<Utf8>, int)>('setenv');
    final Pointer<Utf8> n = name.toNativeUtf8();
    final Pointer<Utf8> v = value.toNativeUtf8();
    try {
      return setenv(n, v, 1) == 0;
    } finally {
      malloc.free(n);
      malloc.free(v);
    }
  }
}
