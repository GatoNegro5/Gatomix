// _K Paso 2 (Gabriel t502u): modelo de karaoke SCNet estandar int8 (Tong et
// al., ICASSP 2024; pesos MIT, export ONNX MIT) sobre rten 0.24 en Rust
// (`rust/src/scnet_karaoke.rs`). Reemplaza al modelo de karaoke anterior y a su
// descarga externa: el modelo viaja empaquetado en las 4 plataformas.
//
// En Android, iPhone, Windows y macOS se extrae del bundle a
// <soporte>/models/scnet (idempotente por tamano, `.part` + rename atomico:
// Rust nunca ve un archivo a medias) y Rust lo abre por la ruta que le pasa
// KaraokeEngine. Sin FFI nuevo ni cambios en frb_generated.
import 'dart:io';

import 'package:flutter/foundation.dart' show debugPrint;
import 'package:flutter/services.dart' show ByteData, rootBundle;
import 'package:path_provider/path_provider.dart';

typedef ScnetAssetLoader = Future<ByteData> Function(String key);

class ScnetModelAssets {
  ScnetModelAssets._();

  static const String assetDir = 'assets/models/scnet';
  static const String modelFile = 'scnet.int8.f32init.onnx';
  static const String assetKey = '$assetDir/$modelFile';

  /// Tamano exacto del asset (la prueba lo compara con el archivo real).
  static const int modelBytes = 13071287;

  /// SHA-256 del asset (referencia; se verifico al empaquetarlo).
  static const String modelSha256 =
      'b19a08d1e5d5973b92f532057fec742ee27100808e6180a0e700ee32c270c7d8';

  /// Ruta del modelo listo para Rust: `<soporte>/models/scnet/<modelFile>`.
  /// Lo extrae si falta o cambio su tamano. Lanza si no queda completo.
  static Future<String> ensure({
    Future<String> Function()? supportDir,
    ScnetAssetLoader? load,
  }) async {
    final String sep = Platform.pathSeparator;
    final String base = await (supportDir ?? _supportDir)();
    final String dir = '$base${sep}models${sep}scnet';
    if (!await extractTo(dir, load ?? rootBundle.load)) {
      throw Exception('Modelo de karaoke (SCNet) no disponible en el paquete');
    }
    return '$dir$sep$modelFile';
  }

  /// Copia el modelo a [dirPath] si falta o cambio su tamano. Escribe a
  /// `.part` y renombra. Cierto si queda completo. Nunca lanza.
  static Future<bool> extractTo(String dirPath, ScnetAssetLoader load) async {
    final File dst = File('$dirPath${Platform.pathSeparator}$modelFile');
    final File tmp = File('${dst.path}.part');
    try {
      await Directory(dirPath).create(recursive: true);
      if (await dst.exists() && await dst.length() == modelBytes) return true;
      final ByteData data = await load(assetKey);
      if (data.lengthInBytes != modelBytes) {
        debugPrint('[SCNET] $modelFile: ${data.lengthInBytes} bytes, se esperaban $modelBytes');
        return false;
      }
      await tmp.writeAsBytes(
        data.buffer.asUint8List(data.offsetInBytes, data.lengthInBytes),
        flush: true,
      );
      if (await dst.exists()) await dst.delete();
      await tmp.rename(dst.path);
      return true;
    } catch (e) {
      debugPrint('[SCNET] extraccion fallida: $e');
      return false;
    } finally {
      try {
        if (await tmp.exists()) await tmp.delete();
      } catch (_) {}
    }
  }

  static Future<String> _supportDir() async =>
      (await getApplicationSupportDirectory()).path;
}
