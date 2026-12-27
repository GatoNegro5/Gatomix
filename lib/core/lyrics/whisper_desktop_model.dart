// Modelo de letras de escritorio: ggml-large-v3-turbo-q8_0 (MIT, pesos de
// Whisper; 874.188.075 B, SHA-256
// 317eb69c11673c9de1e1f0d459b253999804ec71ac4c23c17ecf5fbe24e259a1).
// Gabriel lo aprobo el 2026-12-24: va DENTRO del instalador de escritorio,
// sin descarga en tiempo de ejecucion. Nunca va en el APK ni en iOS porque
// no es un asset de Flutter: windows_setup.iss lo copia a {app}\models y
// macOS lo copia a Contents/Resources/models desde desktop_models/ (carpeta
// local, fuera de git).
//
// Eleccion en escritorio: large-v3-turbo si esta empaquetado; si no, el
// small/base actual (KaraokeEngine.ensureWhisperModel) como respaldo.
import 'dart:io';

const String kWhisperTurboFile = 'ggml-large-v3-turbo-q8_0.bin';
const int kWhisperTurboBytes = 874188075;

String _parentDir(String path, String sep) {
  String p = path;
  while (p.length > 1 && p.endsWith(sep)) {
    p = p.substring(0, p.length - sep.length);
  }
  final int i = p.lastIndexOf(sep);
  if (i <= 0) return i == 0 ? sep : '.';
  return p.substring(0, i);
}

/// Rutas donde puede estar el modelo empaquetado, junto al ejecutable.
/// Windows: `<carpeta del exe>\models`. macOS: `<App>.app/Contents/Resources/models`
/// (el exe vive en Contents/MacOS).
List<String> whisperTurboCandidates(String executablePath, {String? sep}) {
  final String s = sep ?? Platform.pathSeparator;
  final String exeDir = _parentDir(executablePath, s);
  final String parent = _parentDir(exeDir, s);
  return <String>[
    '${exeDir}${s}models${s}${kWhisperTurboFile}',
    '${parent}${s}Resources${s}models${s}${kWhisperTurboFile}',
  ];
}

/// Ruta del large-v3-turbo empaquetado si existe con el tamano exacto.
String? bundledWhisperTurboPath({
  String? executablePath,
  List<String>? candidates,
}) {
  try {
    final List<String> list =
        candidates ??
        whisperTurboCandidates(executablePath ?? Platform.resolvedExecutable);
    for (final String p in list) {
      final File f = File(p);
      if (f.existsSync() && f.lengthSync() == kWhisperTurboBytes) return p;
    }
  } catch (_) {}
  return null;
}

/// Decision pura: 'turbo' si esta empaquetado, si no 'fallback'.
String desktopLyricsModelPick({required bool turboReady}) =>
    turboReady ? 'turbo' : 'fallback';

/// Modelo para letras en escritorio. [fallback] es el small/base actual.
Future<String> desktopLyricsModel(
  Future<String> Function() fallback, {
  String? Function()? turbo,
}) async {
  final String? t = (turbo ?? bundledWhisperTurboPath)();
  if (desktopLyricsModelPick(turboReady: t != null) == 'turbo') return t!;
  return fallback();
}
