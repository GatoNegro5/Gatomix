// LOOSE-3b: boton "Cambiar genero" para pistas sueltas en el slot
// trackActions de Radio. Todo en %TEMP%, sin red ni audio; nunca toca ReGenial.
import 'dart:convert';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:gatomix/core/gatomix_store.dart' show debugForgetTrackDnaMemory;
import 'package:gatomix/core/genre_stations.dart';
import 'package:gatomix/core/radio/loose_genre_action_port.dart';
import 'package:gatomix/features/estaciones/change_genre_dialog.dart';
import 'package:gatomix/features/estaciones/loose_change_genre_action.dart';
import 'package:gatomix/providers/session_provider.dart';
import 'package:gatomix/providers/vibe_hub_provider.dart';

final String _s = Platform.pathSeparator;

Map<String, dynamic>? _entryOrNull(String idxPath, String track) {
  final File f = File(idxPath);
  if (!f.existsSync()) return null;
  final Map<String, dynamic> doc =
      jsonDecode(f.readAsStringSync()) as Map<String, dynamic>;
  final Map<String, dynamic> tracks =
      (doc['tracks'] as Map).cast<String, dynamic>();
  final Object? e = tracks[stationPathKey(track)];
  return e == null ? null : (e as Map).cast<String, dynamic>();
}

void main() {
  late Directory tmp;
  late String idxPath;
  late String root;
  // d3c6fe4: la carpeta Mix es exclusiva de Fiesta MIX y ya no es suelta;
  // las sueltas de prueba van en la raiz de ReGenial del temporal.

  setUp(() {
    tmp = Directory.systemTemp.createTempSync('gmx_loose_action_');
    addTearDown(() {
      try {
        tmp.deleteSync(recursive: true);
      } catch (_) {}
    });
    idxPath = '${tmp.path}${_s}idx.json';
    root = '${tmp.path}${_s}Music${_s}ReGenial';
    Directory('$root${_s}Salsa').createSync(recursive: true);
    Directory(root).createSync(recursive: true);
    debugVibeRootOverride = root;
    debugTrackGenreIndexPath = idxPath;
    debugVibeHubStatePath = '${tmp.path}${_s}automix_state.json';
    debugStationSessionsPath = '${tmp.path}${_s}sessions.json';
    debugDownloadsDirOverride = () => '${tmp.path}${_s}Downloads';
    debugForgetTrackDnaMemory();
  });
  tearDown(() {
    debugVibeRootOverride = null;
    debugTrackGenreIndexPath = null;
    debugVibeHubStatePath = null;
    debugStationSessionsPath = null;
    debugDownloadsDirOverride = null;
  });

  String mk(String dir, String name) {
    final String p = '$dir$_s$name';
    File(p).writeAsBytesSync(List<int>.filled(300, 7));
    return p;
  }

  /// Monta [child] y escanea la biblioteca en el MISMO contenedor del widget.
  Future<ProviderContainer> pumpLoaded(WidgetTester tester, Widget child) async {
    tester.view.physicalSize = const Size(900, 2400);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    await tester.pumpWidget(
      ProviderScope(
        child: MaterialApp(home: Scaffold(body: Center(child: child))),
      ),
    );
    await tester.pumpAndSettle();
    final ProviderContainer c = ProviderScope.containerOf(
      tester.element(find.byType(LooseChangeGenreAction)),
    );
    await tester.runAsync(() => c.read(vibeHubProvider.notifier).refresh());
    await tester.pumpAndSettle();
    return c;
  }

  const Widget descubre = Text('child-descubre', key: Key('child-descubre'));

  testWidgets('no suelta: sin boton y child intacto', (WidgetTester tester) async {
    final String folderTrack = mk('$root${_s}Salsa', 'zzqq carpeta.mp3');
    final ProviderContainer c = await pumpLoaded(
      tester,
      LooseChangeGenreAction(path: folderTrack, child: descubre),
    );
    expect(c.read(vibeHubProvider.notifier).isLooseTrack(folderTrack), isFalse);
    expect(find.byKey(const Key('loose-change-genre-btn')), findsNothing);
    expect(find.byKey(const Key('child-descubre')), findsOneWidget);

    await pumpLoaded(tester, const LooseChangeGenreAction(path: null));
    expect(find.byKey(const Key('loose-change-genre-btn')), findsNothing);
  });

  testWidgets('suelta sin child: boton, dialogo y manual:true',
      (WidgetTester tester) async {
    final String p = mk(root, 'zzqq suelta uno.mp3');
    final List<int> before = File(p).readAsBytesSync();
    final ProviderContainer c =
        await pumpLoaded(tester, LooseChangeGenreAction(path: p));
    expect(c.read(vibeHubProvider.notifier).isLooseTrack(p), isTrue);

    expect(find.byKey(const Key('loose-change-genre-btn')), findsOneWidget);
    expect(find.text('Cambiar género'), findsOneWidget);

    await tester.tap(find.byKey(const Key('loose-change-genre-btn')));
    await tester.pumpAndSettle();
    expect(find.byType(ChangeGenreDialog), findsOneWidget);

    await tester.tap(find.byKey(const Key('change-genre-rock-Grunge')));
    await tester.pumpAndSettle();
    await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 500)));
    await tester.pumpAndSettle();
    expect(find.byType(ChangeGenreDialog), findsNothing);
    final Map<String, dynamic>? e = _entryOrNull(idxPath, p);
    expect(e, isNotNull);
    expect(e!['manual'], isTrue);
    expect(e['stationId'], 'rock');
    expect(e['subGenreId'], 'Grunge');
    expect(File(p).readAsBytesSync(), before);
  });

  testWidgets('suelta con child: se ven los dos', (WidgetTester tester) async {
    final String p = mk(root, 'zzqq suelta dos.mp3');
    final ProviderContainer c = await pumpLoaded(
      tester,
      LooseChangeGenreAction(path: p, child: descubre),
    );
    expect(c.read(vibeHubProvider.notifier).isLooseTrack(p), isTrue);
    expect(find.byKey(const Key('loose-change-genre-btn')), findsOneWidget);
    expect(find.byKey(const Key('child-descubre')), findsOneWidget);
  });

  test('LooseGenreActionPort: sin registro devuelve child; registrado delega', () {
    addTearDown(LooseGenreActionPort.resetForTest);
    LooseGenreActionPort.resetForTest();
    const Widget c = SizedBox(key: Key('child-port'));
    expect(LooseGenreActionPort.build('x.mp3', c), same(c));
    expect(LooseGenreActionPort.build('x.mp3', null), isNull);
    expect(LooseGenreActionPort.build(null, null), isNull);
    String? seenPath;
    Widget? seenChild;
    const Widget built = SizedBox(key: Key('built-port'));
    LooseGenreActionPort.register((String? p, Widget? ch) {
      seenPath = p;
      seenChild = ch;
      return built;
    });
    expect(LooseGenreActionPort.build('y.mp3', c), same(built));
    expect(seenPath, 'y.mp3');
    expect(seenChild, same(c));
    LooseGenreActionPort.resetForTest();
    expect(LooseGenreActionPort.build('y.mp3', c), same(c));
  });

  testWidgets('suelta ya indexada: el dialogo resalta su genero actual',
      (WidgetTester tester) async {
    final String p = mk(root, 'zzqq suelta tres.mp3');
    final ProviderContainer c =
        await pumpLoaded(tester, LooseChangeGenreAction(path: p));
    final VibeHubNotifier hub = c.read(vibeHubProvider.notifier);
    expect(hub.isLooseTrack(p), isTrue);
    await tester.runAsync(() => hub.setManualGenre(p, 'tropical', 'Salsa'));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('loose-change-genre-btn')));
    await tester.pumpAndSettle();
    expect(find.byType(ChangeGenreDialog), findsOneWidget);
    final ChangeGenreDialog dlg =
        tester.widget<ChangeGenreDialog>(find.byType(ChangeGenreDialog));
    expect(dlg.currentStationId, 'tropical');
    expect(dlg.currentSubGenreId, 'Salsa');
    expect(
      find.descendant(
        of: find.byKey(const Key('change-genre-tropical-Salsa')),
        matching: find.byKey(const Key('change-genre-current')),
      ),
      findsOneWidget,
    );
  });

}
