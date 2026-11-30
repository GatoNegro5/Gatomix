// Paso 3 (DIF-48): las pantallas y el arranque llaman al Explorador de
// core/platform (sin Platform.isX ni permission_handler propios). Lectura de
// texto; no abre la app.
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';

String _src(String p) => File(p).readAsStringSync();

void main() {
  test('main.dart: permisos de almacenamiento via el adaptador', () {
    final String main = _src('lib/main.dart');
    expect(main, isNot(contains('Permission.')));
    expect(main, contains('explorer.requestAccessEarly('));
    expect(main, contains('explorer.requestAccessAtBoot('));
    expect(main, contains('explorer.checksAccessAtBoot'));
  });

  test('music_picker_screen.dart: disco via el adaptador, sin Platform.isX', () {
    final String s = _src('lib/ui/mobile/music_picker_screen.dart');
    expect(s, isNot(contains('Platform.is')));
    expect(s, isNot(contains('listSync(')));
    expect(s, contains('PlatformRegistry.explorer'));
  });

  test('arbol de escritorio: raiz y selector de carpeta via el adaptador', () {
    final String tree = _src('lib/ui/workspaces/automix_workspace.dart');
    expect(tree, contains('_rootPath = PlatformRegistry.explorer.rootPath();'));
    final String dir = _src('lib/providers/directory_provider.dart');
    expect(dir, isNot(contains('getDirectoryPath(')));
    expect(dir, contains('PlatformRegistry.explorer.pickFolder()'));
  });
}
