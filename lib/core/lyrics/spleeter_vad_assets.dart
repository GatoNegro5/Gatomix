// 3.2.83: modelo offline de detector de voz Spleeter 2-stems vocals.onnx
// (Deezer, licencia MIT; export csukuangfj/sherpa-onnx-spleeter-2stems,
// Apache-2.0; 37.50 MiB FP32) sobre rten 0.24 en Rust (rust/src/spleeter_vad.rs).
//
// Se extrae del bundle a <soporte>/models/spleeter/vocals.onnx (idempotente
// por tamaño, .part + rename atómico) en las 4 plataformas.
import 'dart:io';

import 'package:flutter/foundation.dart' show debugPrint;
import 'package:flutter/services.dart' show ByteData, rootBundle;
import 'package:path_provider/path_provider.dart';

typedef VadAssetLoader = Future<ByteData> Function(String key);

class SpleeterVadAssets {
  SpleeterVadAssets._();

  static const String assetDir = 'assets/models/spleeter';
  static const String modelFile = 'vocals.onnx';
  static const String assetKey = '$assetDir/$modelFile';

  /// Tamaño exacto del asset (verificado contra vocals.onnx de sherpa-onnx).
  static const int modelBytes = 39318336;

  /// SHA-256 del asset validado en spec_vad_phrasegrid_v1.md.
  static const String modelSha256 =
      'bdc16ab6bf6117ddd4842c19e80e40e2be188fc555295064d424616b0224ac97';

  /// Ruta del modelo listo para Rust: soporte/models/spleeter/vocals.onnx.
  static Future<String> ensure({
    Future<String> Function()? supportDir,
    VadAssetLoader? load,
  }) async {
    final String sep = Platform.pathSeparator;
    final String base = await (supportDir ?? _supportDir)();
    final String dir = '$base${sep}models${sep}spleeter';
    if (!await extractTo(dir, load ?? rootBundle.load)) {
      throw Exception('Modelo VAD (Spleeter) no disponible en el paquete');
    }
    return '$dir$sep$modelFile';
  }

  /// Copia el modelo a [dirPath] si falta o cambió su tamaño. Atómico (.part).
  static Future<bool> extractTo(String dirPath, VadAssetLoader load) async {
    final File dst = File('$dirPath${Platform.pathSeparator}$modelFile');
    final File tmp = File('${dst.path}.part');
    try {
      await Directory(dirPath).create(recursive: true);
      if (await dst.exists() && await dst.length() == modelBytes) return true;
      final ByteData data = await load(assetKey);
      if (data.lengthInBytes != modelBytes) {
        debugPrint(
          '[VAD] $modelFile: ${data.lengthInBytes} bytes, esperados $modelBytes',
        );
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
      debugPrint('[VAD] extracción fallida: $e');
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
