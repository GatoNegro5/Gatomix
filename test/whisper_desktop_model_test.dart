// Eleccion del modelo de letras en escritorio: large-v3-turbo empaquetado,
// y si no esta, el small/base actual.
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:gatomix/core/lyrics/whisper_desktop_model.dart';

void main() {
  late Directory root;

  setUp(() {
    root = Directory.systemTemp.createTempSync('gmx_turbo_');
  });

  tearDown(() {
    try {
      root.deleteSync(recursive: true);
    } catch (_) {}
  });

  test('nombre, tamano oficial y decision pura', () {
    expect(kWhisperTurboFile, 'ggml-large-v3-turbo-q8_0.bin');
    expect(kWhisperTurboBytes, 874188075);
    expect(desktopLyricsModelPick(turboReady: true), 'turbo');
    expect(desktopLyricsModelPick(turboReady: false), 'fallback');
  });

  test('rutas: junto al exe (Windows) y Resources (macOS)', () {
    final List<String> w = whisperTurboCandidates(
      r'C:\Program Files\GatoMix\gatomix.exe',
      sep: '\\',
    );
    expect(w.first, r'C:\Program Files\GatoMix\models\ggml-large-v3-turbo-q8_0.bin');
    final List<String> m = whisperTurboCandidates(
      '/Applications/GatoMix.app/Contents/MacOS/GatoMix',
      sep: '/',
    );
    expect(
      m.last,
      '/Applications/GatoMix.app/Contents/Resources/models/ggml-large-v3-turbo-q8_0.bin',
    );
  });

  test('solo vale con el tamano exacto', () {
    final String p =
        root.path + Platform.pathSeparator + 'models' + Platform.pathSeparator + kWhisperTurboFile;
    expect(bundledWhisperTurboPath(candidates: <String>[p]), isNull);
    File(p).parent.createSync(recursive: true);
    File(p).writeAsBytesSync(<int>[1, 2, 3]);
    expect(bundledWhisperTurboPath(candidates: <String>[p]), isNull);
  });

  test('sin turbo usa el respaldo; no descarga el turbo', () async {
    int calls = 0;
    final String got = await desktopLyricsModel(() async {
      calls++;
      return 'small-o-base.bin';
    }, turbo: () => null);
    expect(got, 'small-o-base.bin');
    expect(calls, 1);
    final String t = await desktopLyricsModel(() async {
      calls++;
      return 'small-o-base.bin';
    }, turbo: () => 'turbo.bin');
    expect(t, 'turbo.bin');
    expect(calls, 1);
  });

  test('empaquetado: instalador Windows y macOS, nada en pubspec', () {
    final String iss = File('windows_setup.iss').readAsStringSync();
    expect(iss, contains('desktop_models\\ggml-large-v3-turbo-q8_0.bin'));
    expect(iss, contains('skipifsourcedoesntexist'));
    final String pbx = File(
      'macos/Runner.xcodeproj/project.pbxproj',
    ).readAsStringSync();
    expect(pbx, contains('desktop_models/ggml-large-v3-turbo-q8_0.bin'));
    expect(pbx, contains('UNLOCALIZED_RESOURCES_FOLDER_PATH/models'));
    final String pub = File('pubspec.yaml').readAsStringSync();
    expect(pub.contains('large-v3-turbo'), isFalse);
    expect(pub.contains('desktop_models'), isFalse);
  });
}
