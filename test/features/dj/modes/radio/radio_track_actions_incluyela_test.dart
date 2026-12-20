// DESCUBRE-1: titulo "INCLUYELA" encima de Aceptar / Eliminar en
// RadioTrackActions. Todo en %TEMP%, sin red ni audio; nunca toca ReGenial.
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:gatomix/providers/curator_provider.dart';
import 'package:gatomix/providers/session_provider.dart';
import 'package:gatomix/services/smart_discovery_service.dart';
import 'package:gatomix/ui/widgets/radio_track_actions.dart';

final String _s = Platform.pathSeparator;

void main() {
  late Directory tmp;
  late String inbox;
  late String pending;
  late String other;

  setUp(() {
    tmp = Directory.systemTemp.createTempSync('gmx_incluyela_');
    addTearDown(() {
      try {
        tmp.deleteSync(recursive: true);
      } catch (_) {}
    });
    inbox = '${tmp.path}${_s}Inbox';
    pending = '$inbox${_s}Pendiente.mp3';
    other = '${tmp.path}${_s}Biblioteca${_s}Otra.mp3';
    for (final String p in <String>[pending, other]) {
      File(p)
        ..createSync(recursive: true)
        ..writeAsBytesSync(<int>[1, 2, 3]);
    }
    debugVibeRootOverride = '${tmp.path}${_s}Music${_s}ReGenial';
    debugDiscoveryDiscardPath = '${tmp.path}${_s}discards.json';
    CuratorInboxStore(inbox).save(
      CuratorInboxData(
        entries: <CuratorEntry>[
          CuratorEntry(
            id: 'p1',
            title: 'Pendiente',
            genre: 'Salsa',
            file: pending,
            status: CuratorStatus.pending,
            addedAt: '2026-12-20',
          ),
        ],
        lastRun: const <String, String>{},
      ),
    );
    debugCuratorService = SmartDiscoveryService(
      inboxDir: inbox,
      search: (String q) async => const <DiscoveryCandidate>[],
      download: (DiscoveryCandidate c, String p) async {},
    );
  });

  tearDown(() {
    debugVibeRootOverride = null;
    debugDiscoveryDiscardPath = null;
    debugCuratorService = null;
  });

  Future<void> pump(
    WidgetTester tester,
    String? path, {
    double size = 22,
    double width = 320,
  }) async {
    tester.view.physicalSize = Size(width, 640);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    await tester.pumpWidget(
      ProviderScope(
        child: MaterialApp(
          home: Scaffold(
            body: Center(
              child: SizedBox(
                width: width,
                child: Row(
                  children: <Widget>[
                    RadioTrackActions(
                      path: path,
                      onSkip: () async {},
                      size: size,
                    ),
                  ],
                ),
              ),
            ),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
  }

  testWidgets('pendiente: INCLUYELA encima de Aceptar y Eliminar',
      (WidgetTester tester) async {
    await pump(tester, pending);
    expect(find.byKey(const Key('radio-save')), findsOneWidget);
    final Finder title = find.byKey(const Key('descubre-incluyela-title'));
    expect(title, findsOneWidget);
    expect(tester.widget<Text>(title).data, 'INCLUYELA');
    final double titleBottom = tester.getBottomLeft(title).dy;
    expect(
      titleBottom,
      lessThan(tester.getTopLeft(find.byKey(const Key('radio-save'))).dy + 0.01),
    );
    expect(
      titleBottom,
      lessThanOrEqualTo(
        tester.getTopLeft(find.byKey(const Key('radio-discard'))).dy + 0.01,
      ),
    );
    expect(
      tester.getBottomLeft(title).dy,
      lessThanOrEqualTo(
        tester.getTopLeft(find.byKey(const Key('radio-save'))).dy,
      ),
    );
  });

  testWidgets('320 px sin overflow (size 22 y size 18)',
      (WidgetTester tester) async {
    await pump(tester, pending, width: 320);
    expect(find.byKey(const Key('descubre-incluyela-title')), findsOneWidget);
    expect(tester.takeException(), isNull);
    await pump(tester, pending, width: 320, size: 18);
    expect(find.byKey(const Key('descubre-incluyela-title')), findsOneWidget);
    expect(find.text('Aceptar'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('no pendiente: sin INCLUYELA', (WidgetTester tester) async {
    await pump(tester, other);
    expect(find.byKey(const Key('descubre-incluyela-title')), findsNothing);
    expect(find.byKey(const Key('radio-save')), findsNothing);
    await pump(tester, null);
    expect(find.byKey(const Key('descubre-incluyela-title')), findsNothing);
  });
}
