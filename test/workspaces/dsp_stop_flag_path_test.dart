
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:gatomix/core/platform/platform_registry.dart';
import 'package:gatomix/ui/workspaces/dsp_workspace.dart';

// DSP-REMOVE-ASUS-PATH: la bandera de parada del karaoke IA se deriva de la
// raiz Musica de la plataforma, sin la ruta fija C:\Users\ASUS.
void main() {
  tearDown(PlatformRegistry.debugReset);

  test(r'override estilo Windows: <base>\ReGenial_TempAI\.karaoke_ai_stop', () {
    const String base = r'D:\Musica generica';
    expect(
      karaokeAiStopFlagPath(musicRootOverride: base),
      r'D:\Musica generica\ReGenial_TempAI\.karaoke_ai_stop',
    );
  });

  test('override estilo POSIX (Linux/macOS/Android/iOS)', () {
    const Map<String, String> bases = <String, String>{
      'linux': '/home/usuario/Music',
      'macOS': '/Users/usuario/Music',
      'Android': '/storage/emulated/0/Music',
      'iOS': '/var/mobile/Containers/Data/Application/ABC/Documents/Music',
    };
    bases.forEach((String os, String base) {
      expect(
        karaokeAiStopFlagPath(musicRootOverride: base),
        '$base/ReGenial_TempAI/.karaoke_ai_stop',
        reason: os,
      );
    });
  });

  test(r'root generico no contiene ASUS ni C:\Users\ASUS', () {
    for (final String base in <String>[
      r'D:\Musica generica',
      '/home/usuario/Music',
    ]) {
      final String p = karaokeAiStopFlagPath(musicRootOverride: base);
      expect(p.contains('ASUS'), isFalse, reason: p);
      expect(p.contains(r'C:\Users\ASUS'), isFalse, reason: p);
    }
  });

  test('sin override usa la raiz Musica de cada plataforma', () {
    // Sin override el separador es Platform.pathSeparator del equipo que
    // ejecuta (en un Mac/Android/iPhone real seria '/').
    final String sep = Platform.pathSeparator;
    PlatformRegistry.debugForce(
      TargetOs.windows,
      environment: <String, String>{'USERPROFILE': r'C:\Users\otro'},
    );
    expect(
      karaokeAiStopFlagPath(),
      <String>[
        r'C:\Users\otro\Music',
        'ReGenial_TempAI',
        '.karaoke_ai_stop',
      ].join(sep),
    );
    PlatformRegistry.debugForce(
      TargetOs.macos,
      environment: <String, String>{'HOME': '/Users/usuario'},
    );
    expect(
      karaokeAiStopFlagPath(),
      <String>[
        '/Users/usuario/Music',
        'ReGenial_TempAI',
        '.karaoke_ai_stop',
      ].join(sep),
    );
    PlatformRegistry.debugForce(TargetOs.android);
    expect(
      karaokeAiStopFlagPath(),
      <String>[
        '/storage/emulated/0/Music',
        'ReGenial_TempAI',
        '.karaoke_ai_stop',
      ].join(sep),
    );
  });

  test(
    'Windows real de esta laptop: igual a la ruta fija anterior',
    () {
      expect(
        karaokeAiStopFlagPath(),
        r'C:\Users\ASUS\Music\ReGenial_TempAI\.karaoke_ai_stop',
      );
      expect(
        AiEngineNotifier.stopFlag.path,
        r'C:\Users\ASUS\Music\ReGenial_TempAI\.karaoke_ai_stop',
      );
    },
    skip: Platform.isWindows &&
            Platform.environment['USERPROFILE'] == r'C:\Users\ASUS'
        ? false
        : r'Solo en Windows con USERPROFILE=C:\Users\ASUS',
  );

  test(r'dsp_workspace.dart ya no contiene Users\ASUS ni Users/ASUS', () {
    final String src = File(
      'lib/ui/workspaces/dsp_workspace.dart',
    ).readAsStringSync();
    expect(src.contains(r'Users\ASUS'), isFalse);
    expect(src.contains('Users/ASUS'), isFalse);
  });
}
