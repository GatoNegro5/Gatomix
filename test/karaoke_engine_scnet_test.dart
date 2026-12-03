// _K Paso 2 (Gabriel t502u): KaraokeEngine usa el SCNet empaquetado.
// Sin descargas (TRvlvr/model_repo) ni HQ_3/UVR. Sin red, sin abrir la app.
import 'dart:io';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:gatomix/core/scnet_model_assets.dart';
import 'package:gatomix/services/karaoke_engine.dart';

void main() {
  late Directory tmp;

  setUp(() => tmp = Directory.systemTemp.createTempSync('gmx_kar_scnet_'));
  tearDown(() {
    if (tmp.existsSync()) tmp.deleteSync(recursive: true);
  });

  test('el modelo de karaoke es el SCNet empaquetado', () {
    expect(KaraokeEngine.modelFile, ScnetModelAssets.modelFile);
    expect(KaraokeEngine.modelFile, 'scnet.int8.f32init.onnx');
  });

  test('ensureModel resuelve el asset local sin red', () async {
    final List<String> keys = <String>[];
    final String path = await KaraokeEngine.ensureModel(
      supportDir: () async => tmp.path,
      load: (String key) async {
        keys.add(key);
        return ByteData(ScnetModelAssets.modelBytes);
      },
    );
    final String sep = Platform.pathSeparator;
    expect(path, '${tmp.path}${sep}models${sep}scnet$sep${ScnetModelAssets.modelFile}');
    expect(File(path).existsSync(), isTrue);
    expect(keys, <String>['assets/models/scnet/scnet.int8.f32init.onnx']);
  });

  test('sin rastro de HQ_3 ni de la descarga de TRvlvr en lib/', () {
    final RegExp viejo = RegExp(r'HQ_3|TRvlvr|model_repo|UVR-MDX|MDX-Net', caseSensitive: false);
    final List<String> hits = <String>[];
    for (final FileSystemEntity e in Directory('lib').listSync(recursive: true)) {
      if (e is! File || !e.path.endsWith('.dart')) continue;
      final String p = e.path.replaceAll(r'\', '/');
      // Codigo generado por flutter_rust_bridge: no se toca a mano (sin FFI nuevo).
      if (p.startsWith('lib/src/rust/')) continue;
      final List<String> lines = e.readAsLinesSync();
      for (int i = 0; i < lines.length; i++) {
        if (viejo.hasMatch(lines[i])) hits.add('$p:${i + 1}: ${lines[i].trim()}');
      }
    }
    expect(hits, isEmpty);
  });
}
