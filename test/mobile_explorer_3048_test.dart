import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:gatomix/providers/dj_ui_provider.dart';
import 'package:gatomix/providers/livedj_provider.dart';
import 'package:gatomix/providers/vibe_hub_provider.dart';
import 'package:gatomix/providers/session_provider.dart';
import 'package:gatomix/ui/mobile/music_picker_screen.dart';
import 'package:gatomix/ui/workspaces/livedj_workspace.dart';

class _FakeLiveDj extends LiveDjNotifier {
  @override
  LiveDjState build() => LiveDjState();
}

void main() {
  for (final Size size in <Size>[const Size(360, 800), const Size(800, 400)]) {
    testWidgets(
      'Live DJ móvil ${size.width.toInt()}x${size.height.toInt()}: sin columna vieja ni disco',
      (WidgetTester tester) async {
        tester.view.physicalSize = size;
        tester.view.devicePixelRatio = 1.0;
        addTearDown(tester.view.resetPhysicalSize);
        addTearDown(tester.view.resetDevicePixelRatio);
        debugLiveDjForceMobile = true;
        addTearDown(() => debugLiveDjForceMobile = null);
        // DIF-52: modo Dj desde un archivo temporal (Automix), no el del equipo.
        final Directory djUi = Directory.systemTemp.createTempSync(
          'gmx_dif52_ui_',
        );
        debugDjUiPath = '${djUi.path}${Platform.pathSeparator}$kDjUiFileName';
        DjUiNotifier.debugResetColdStart();
        // y el Hub (Fiesta/Radio) sin leer el estado guardado del equipo.
        debugVibeHubStatePath = '${djUi.path}${Platform.pathSeparator}hub.json';
        debugVibeStatePath = '${djUi.path}${Platform.pathSeparator}vibe.json';
        addTearDown(() {
          debugDjUiPath = null;
          debugVibeHubStatePath = null;
          debugVibeStatePath = null;
          try {
            djUi.deleteSync(recursive: true);
          } catch (_) {}
        });
        await tester.pumpWidget(
          ProviderScope(
            overrides: [liveDjProvider.overrideWith(_FakeLiveDj.new)],
            child: const MaterialApp(home: LiveDjWorkspace()),
          ),
        );
        await tester.pump();
        expect(find.byType(LiveDjFolderPanel), findsNothing);
        expect(find.text('Poner carpeta completa'), findsNothing);
        expect(find.byIcon(Icons.album), findsOneWidget);
        // DIF-52: Agregar canciones vive en la fila de la cola.
        expect(find.byKey(const Key('automix-add')), findsOneWidget);
        expect(find.text('Agregar canciones'), findsOneWidget);
      },
    );

    testWidgets(
      'hoja ${size.width.toInt()}x${size.height.toInt()}: tocar canción la encola',
      (WidgetTester tester) async {
        tester.view.physicalSize = size;
        tester.view.devicePixelRatio = 1.0;
        addTearDown(tester.view.resetPhysicalSize);
        addTearDown(tester.view.resetDevicePixelRatio);
        final Directory dir = Directory.systemTemp.createTempSync('pick3048');
        addTearDown(() => dir.deleteSync(recursive: true));
        File('${dir.path}/Cancion.mp3').writeAsBytesSync(<int>[1]);
        final List<String> queued = <String>[];
        await tester.pumpWidget(
          MaterialApp(
            home: MusicPickerScreen(
              rootPath: dir.path,
              queuePaths: const <String>[],
              onEnqueue: (File f) => queued.add(f.path),
              onUndo: (File f) => queued.remove(f.path),
              onPlayNext: (_) {},
              onMixFolder: (_) async {},
            ),
          ),
        );
        await tester.pump();
        // La lista recursiva corre en Isolate.run (v3.0.48): esperar en tiempo real.
        await tester.runAsync(
          () => Future<void>.delayed(const Duration(milliseconds: 500)),
        );
        await tester.pump();
        await tester.tap(find.text('Cancion'));
        await tester.pump();
        expect(queued.length, 1);
        expect(tester.takeException(), isNull);
      },
    );
  }
}
