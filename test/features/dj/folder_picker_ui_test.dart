import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:gatomix/core/folder_cards.dart';
import 'package:gatomix/providers/livedj_provider.dart';
import 'package:gatomix/providers/vibe_hub_provider.dart';
import 'package:gatomix/ui/workspaces/livedj_folder_picker.dart';

/// PENDIENTE-4: encabezado CARPETAS a ~200 px, contador que se limpia tras
/// Poner carpeta completa y buscador local de carpetas (no toca la cola).
final List<String> _played = <String>[];

class _FakeLiveDj extends LiveDjNotifier {
  @override
  LiveDjState build() => LiveDjState();

  @override
  Future<int> playFolderList(String folderPath, List<File> files) async {
    _played.add(folderPath);
    return files.length;
  }
}

late Directory _tmp;
late List<FolderCardInfo> _cards;

String _dir(String name) {
  final String p =
      '${_tmp.path}${Platform.pathSeparator}ReGenial${Platform.pathSeparator}$name';
  Directory(p).createSync(recursive: true);
  File('$p${Platform.pathSeparator}a.mp3').writeAsBytesSync(<int>[0]);
  return p;
}

void main() {
  setUp(() {
    _played.clear();
    _tmp = Directory.systemTemp.createTempSync('gmx_folder_picker_');
    _cards = <FolderCardInfo>[
      FolderCardInfo(path: _dir('Salsa'), name: 'Salsa', count: 1),
      FolderCardInfo(path: _dir('Merengue'), name: 'Merengue', count: 1),
    ];
  });

  tearDown(() {
    try {
      _tmp.deleteSync(recursive: true);
    } catch (_) {}
  });

  Future<void> pump(WidgetTester tester, double width) async {
    tester.view.physicalSize = Size(width + 200, 700);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          liveDjProvider.overrideWith(_FakeLiveDj.new),
          liveDjFolderCardsProvider.overrideWith((ref) async => _cards),
          liveDjClassicFolderViewProvider.overrideWith((ref) => true),
        ],
        child: MaterialApp(
          home: Scaffold(
            body: Align(
              alignment: Alignment.topLeft,
              child: SizedBox(
                width: width,
                height: 600,
                child: const LiveDjFolderPicker(),
              ),
            ),
          ),
        ),
      ),
    );
    await tester.pump();
    await tester.pump();
  }

  Set<String> picked(WidgetTester tester) => ProviderScope.containerOf(
    tester.element(find.byType(LiveDjFolderPicker)),
  ).read(liveDjPickedFoldersProvider);

  testWidgets('200 px: CARPETAS en 1 linea y selector debajo', (
    WidgetTester tester,
  ) async {
    await pump(tester, 200);
    final Finder title = find.text('CARPETAS');
    final Text t = tester.widget<Text>(title);
    expect(t.maxLines, 1);
    expect(t.softWrap, isFalse);
    expect(t.overflow, TextOverflow.ellipsis);
    expect(tester.getSize(title).height, lessThan(24));
    final Finder sel = find.byKey(const Key('livedj-folder-mix-selector'));
    expect(sel, findsOneWidget);
    expect(
      tester.getTopLeft(sel).dy,
      greaterThanOrEqualTo(tester.getBottomLeft(title).dy),
    );
    expect(tester.takeException(), isNull);
  });

  testWidgets('400 px: selector en la misma fila que CARPETAS', (
    WidgetTester tester,
  ) async {
    await pump(tester, 400);
    final Finder title = find.text('CARPETAS');
    final Finder sel = find.byKey(const Key('livedj-folder-mix-selector'));
    expect(tester.getTopLeft(sel).dy, lessThan(tester.getBottomLeft(title).dy));
    expect(tester.takeException(), isNull);
  });

  testWidgets('Buscar carpeta filtra las cards sin tocar la cola', (
    WidgetTester tester,
  ) async {
    await pump(tester, 200);
    expect(find.byKey(const Key('folder-chip-Salsa')), findsOneWidget);
    expect(find.byKey(const Key('folder-chip-Merengue')), findsOneWidget);
    await tester.enterText(
      find.byKey(const Key('livedj-folder-search')),
      'SAL',
    );
    await tester.pump();
    expect(find.byKey(const Key('folder-chip-Salsa')), findsOneWidget);
    expect(find.byKey(const Key('folder-chip-Merengue')), findsNothing);
    await tester.enterText(find.byKey(const Key('livedj-folder-search')), '');
    await tester.pump();
    expect(find.byKey(const Key('folder-chip-Merengue')), findsOneWidget);
    expect(_played, isEmpty);
  });

  testWidgets('Poner carpeta completa limpia el contador al terminar', (
    WidgetTester tester,
  ) async {
    await pump(tester, 200);
    await tester.tap(find.byKey(const Key('folder-chip-Salsa')));
    await tester.pump();
    await tester.tap(find.byKey(const Key('folder-chip-Merengue')));
    await tester.pump();
    expect(
      find.text('Poner carpeta completa · 2 seleccionadas'),
      findsOneWidget,
    );
    expect(picked(tester).length, 2);
    await tester.runAsync(() async {
      await tester.tap(find.byKey(const Key('livedj-poner-set')));
      for (int i = 0; i < 50 && _played.isEmpty; i++) {
        await Future<void>.delayed(const Duration(milliseconds: 20));
      }
      await Future<void>.delayed(const Duration(milliseconds: 20));
    });
    await tester.pump();
    expect(_played, hasLength(1));
    expect(picked(tester), isEmpty);
    expect(find.text('Poner carpeta completa'), findsOneWidget);
    await tester.tap(find.byKey(const Key('folder-chip-Salsa')));
    await tester.pump();
    expect(
      find.text('Poner carpeta completa · 1 seleccionada'),
      findsOneWidget,
    );
  });
}
