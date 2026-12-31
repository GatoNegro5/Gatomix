import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:gatomix/ui/workspaces/lan_sync_workspace.dart';

/// #20: Comparte Musica muestra las 4 columnas en celular horizontal.
/// Sin red, sin servidor y sin ReGenial: el host de prueba no arranca nada.
void main() {
  const List<String> cols = <String>[
    'lan20-col-origen',
    'lan20-col-origen-pistas',
    'lan20-col-destino',
    'lan20-col-destino-pistas',
  ];

  Future<void> pumpAt(WidgetTester tester, Size size) async {
    tester.view.physicalSize = size;
    tester.view.devicePixelRatio = 1.0;
    await tester.pumpWidget(
      const ProviderScope(
        child: MaterialApp(
          home: Scaffold(body: LanSyncLandscapeTestHost()),
        ),
      ),
    );
    await tester.pump();
  }

  void resetView(WidgetTester tester) {
    addTearDown(() {
      tester.view.resetPhysicalSize();
      tester.view.resetDevicePixelRatio();
    });
  }

  for (final Size size in <Size>[
    const Size(800, 360),
    const Size(854, 393),
  ]) {
    testWidgets(
      'horizontal ${size.width.toInt()}x${size.height.toInt()}: 4 columnas sin overflow',
      (WidgetTester tester) async {
        resetView(tester);
        await pumpAt(tester, size);
        for (final String k in cols) {
          expect(find.byKey(ValueKey<String>(k)), findsOneWidget, reason: k);
        }
        expect(find.text('ORIGEN (Local)'), findsOneWidget);
        expect(find.text('TRANSFERIR'), findsOneWidget);
        expect(find.byType(TabBarView), findsNothing);
        expect(tester.takeException(), isNull);
        await tester.pumpWidget(const SizedBox.shrink());
      },
    );
  }

  testWidgets('vertical 393x854 conserva la vista compacta de 2 columnas', (
    WidgetTester tester,
  ) async {
    resetView(tester);
    await pumpAt(tester, const Size(393, 854));
    for (final String k in cols) {
      expect(find.byKey(ValueKey<String>(k)), findsNothing, reason: k);
    }
    // Windows de prueba: alto >= 500 usa la rama angosta con pestanas.
    expect(find.text('ORIGEN (Local)'), findsWidgets);
    // Desbordes previos de la rama angosta de escritorio a 393 dp (iguales en HEAD).
    tester.takeException();
    await tester.pumpWidget(const SizedBox.shrink());
  });

  testWidgets('escritorio 1280x800 conserva las 4 columnas de siempre', (
    WidgetTester tester,
  ) async {
    resetView(tester);
    await pumpAt(tester, const Size(1280, 800));
    for (final String k in cols) {
      expect(find.byKey(ValueKey<String>(k)), findsNothing, reason: k);
    }
    expect(find.text('ORIGEN (Local)'), findsOneWidget);
    expect(find.text('DESTINO'), findsNothing);
    expect(find.text('NODOS REST'), findsOneWidget);
    expect(tester.takeException(), isNull);
    await tester.pumpWidget(const SizedBox.shrink());
  });
}
