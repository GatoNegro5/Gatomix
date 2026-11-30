// DIF-48 congelamiento 4/4: menu ☰ de 7 modulos y sidebar (veto Zero-Touch).
//
// Prueba de fuente (sin abrir la app, sin pump de widgets, sin capturas):
// lee lib/main.dart (Android, Windows, macOS) y lib/djiphone/main.dart
// (iPhone) y fija el orden de las entradas del menu, su ruta interna, el
// titulo de cada modulo, el orden de las pantallas y los anchos.
//
// HALLAZGO (2026-11-30): la regla dice "sidebar 160 px", pero el codigo
// tiene `SizedBox(width: 196, child: nav)` desde 3.1.62 (ffe79a9). Se
// congela lo que hay hoy (196); cambiarlo a 160 requiere OK de Gabriel.
// iPhone tiene 5 entradas (sin Descargas YT ni Karaoke), tambien congelado.
//
// Si falla: alguien cambio el menu o el sidebar. Revertir salvo pedido
// explicito de Gabriel que nombre el menu o el sidebar.
//
// Cuando la migracion saque el menu a su propio widget, esta prueba se
// reemplaza por una de widget equivalente (con OK de Gabriel).
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';

String _src(String path) =>
    File(path).readAsStringSync().replaceAll('\r\n', '\n');

/// Entradas `tile(... label: X, route: N ...)` en orden de aparicion.
List<String> menuEntries(String src) {
  final RegExp re = RegExp(
    r'''tile\(\s*icon:\s*Icons\.(\w+),\s*label:\s*["']([^"']+)["'],\s*route:\s*(\d+)''',
  );
  return <String>[
    for (final RegExpMatch m in re.allMatches(src))
      '${m.group(2)}|${m.group(3)}|${m.group(1)}',
  ];
}

/// Hijos del `TickerStack` de `_stage` en orden.
List<String> stageChildren(String src) {
  final int at = src.indexOf('child: TickerStack(');
  expect(at, greaterThan(0), reason: 'no se encontro TickerStack');
  final int open = src.indexOf('children: const [', at);
  final int close = src.indexOf(']', open);
  return RegExp(r'(\w+)(?:\.\w+)?\(')
      .allMatches(src.substring(open, close))
      .map((RegExpMatch m) => m.group(1)!)
      .where((String s) => s != 'const')
      .toList();
}

void main() {
  final String main = _src('lib/main.dart');
  final String iphone = _src('lib/djiphone/main.dart');

  test('menu ☰ de 7 modulos (Android, Windows, macOS): orden y rutas', () {
    expect(menuEntries(main), <String>[
      'Dj|5|radio',
      'Mix con Letra|0|album',
      'Descargas YT|2|cloud_download',
      'Laboratorio|3|science',
      'Masterizar|1|settings',
      'Comparte Música|4|wifi_tethering',
      'Karaoke|6|mic_external_on',
    ]);
  });

  test('menu iPhone (djiphone): 5 entradas, mismas rutas', () {
    expect(menuEntries(iphone), <String>[
      'Dj|5|radio',
      'Mix con Letra|0|album',
      'Masterizar|1|settings',
      'Laboratorio|3|science',
      'Comparte Música|4|wifi_tethering',
    ]);
  });

  test('pantallas por ruta (indice = ruta)', () {
    expect(stageChildren(main), <String>[
      'AutomixWorkspace',
      'DspNlpWorkspace',
      'YoutubeSearchAndDownloadWorkspace',
      'LabWorkspace',
      'LanSyncWorkspace',
      'LiveDjWorkspace',
      'KaraokeWorkspace',
    ]);
    expect(stageChildren(iphone), <String>[
      'AutomixWorkspace',
      'DspNlpWorkspace',
      'SizedBox',
      'LabWorkspace',
      'LanSyncWorkspace',
      'LiveDjWorkspace',
      'SizedBox',
    ]);
  });

  test('titulos de modulo en la barra movil', () {
    final RegExp re = RegExp(r'case (\d+):\s*return "([^"]+)";');
    final int from = main.indexOf('String _moduleTitle(');
    final int to = main.indexOf('Color _moduleAccent(');
    expect(
      <String>[
        for (final RegExpMatch m in re.allMatches(main.substring(from, to)))
          '${m.group(1)}=${m.group(2)}',
      ],
      <String>[
        '0=Mix con Letra',
        '1=Masterizar',
        '2=Descargas YT',
        '3=Laboratorio',
        '4=Comparte Música',
        '5=Dj',
        '6=Karaoke',
      ],
    );
  });

  test('sidebar de escritorio 196 px y menu movil 228 px', () {
    expect(main, contains('child: SizedBox(width: 196, child: nav)'));
    expect(main, contains('width: 228,'));
    expect(main, contains('MediaQuery.sizeOf(context).height * 0.72'));
    expect(iphone, contains('width: 228,'));
    // Letra del menu: 15 px en negrita, colores fijos.
    expect(main, contains('fontSize: 15,'));
    expect(main, contains('const Color menuSelected = Color(0xFF43B3AE);'));
    expect(main, contains('const Color menuIdle = GatoMixTheme.syncActive;'));
  });

  test('arranque: Dj (5) y Mix con Letra (0) con barra propia en movil', () {
    expect(
      main,
      contains('isMobileOS && (currentRoute == 0 || currentRoute == 5)'),
    );
  });
}
