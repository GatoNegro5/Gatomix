// LOOSE-3d: closure real del Hub para el slot trackActions de Radio.
// Pista normal -> null; pista suelta -> "Cambiar genero"; reactividad
// cuando la clasificacion de sueltas termina con la pista ya en pantalla.
// Todo en %TEMP%, sin red ni audio; nunca toca ReGenial.
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:gatomix/core/gatomix_store.dart' show debugForgetTrackDnaMemory;
import 'package:gatomix/core/radio/loose_genre_action_port.dart';
import 'package:gatomix/features/estaciones/loose_change_genre_action.dart';
import 'package:gatomix/providers/session_provider.dart';
import 'package:gatomix/providers/vibe_hub_provider.dart';

final String _s = Platform.pathSeparator;

/// Imita a LiveDjRadioHost: mismo select sobre stations + puerto.
class _HostSlot extends ConsumerWidget {
  const _HostSlot({required this.path});

  final String? path;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    ref.watch(
      vibeHubProvider.select((VibeHubState s) => s.stations),
    );
    final Widget? slot = LooseGenreActionPort.build(path, null);
    return Scaffold(body: Center(child: slot ?? const SizedBox.shrink()));
  }
}

void main() {
  late Directory tmp;
  late String root;
  // d3c6fe4: la carpeta Mix es exclusiva de Fiesta MIX y ya no es suelta;
  // las sueltas de prueba van en la raiz de ReGenial del temporal.

  setUp(() {
    tmp = Directory.systemTemp.createTempSync('gmx_loose3d_');
    addTearDown(() {
      try {
        tmp.deleteSync(recursive: true);
      } catch (_) {}
    });
    root = '${tmp.path}${_s}Music${_s}ReGenial';
    Directory('$root${_s}Salsa').createSync(recursive: true);
    Directory(root).createSync(recursive: true);
    debugVibeRootOverride = root;
    debugTrackGenreIndexPath = '${tmp.path}${_s}idx.json';
    debugVibeHubStatePath = '${tmp.path}${_s}automix_state.json';
    debugStationSessionsPath = '${tmp.path}${_s}sessions.json';
    debugDownloadsDirOverride = () => '${tmp.path}${_s}Downloads';
    debugForgetTrackDnaMemory();
    addTearDown(LooseGenreActionPort.resetForTest);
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

  Future<ProviderContainer> pumpSlot(WidgetTester tester, String? path) async {
    tester.view.physicalSize = const Size(900, 1200);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    await tester.pumpWidget(
      ProviderScope(
        child: MaterialApp(home: _HostSlot(path: path)),
      ),
    );
    await tester.pumpAndSettle();
    return ProviderScope.containerOf(tester.element(find.byType(_HostSlot)));
  }

  Future<void> refresh(WidgetTester tester, ProviderContainer c) async {
    await tester.runAsync(() => c.read(vibeHubProvider.notifier).refresh());
    await tester.pumpAndSettle();
  }

  testWidgets('closure del Hub: pista normal sin DESCUBRE -> null', (
    WidgetTester tester,
  ) async {
    final String folderTrack = mk('$root${_s}Salsa', 'zzqq carpeta.mp3');
    final ProviderContainer c = await pumpSlot(tester, folderTrack);
    await refresh(tester, c);
    final VibeHubNotifier hub = c.read(vibeHubProvider.notifier);
    expect(hub.isLooseTrack(folderTrack), isFalse);
    expect(LooseGenreActionPort.build(folderTrack, null), isNull);
    expect(LooseGenreActionPort.build(null, null), isNull);
    expect(find.byType(LooseChangeGenreAction), findsNothing);
  });

  testWidgets('closure del Hub: pista suelta -> Cambiar genero', (
    WidgetTester tester,
  ) async {
    final String p = mk(root, 'zzqq suelta uno.mp3');
    final ProviderContainer c = await pumpSlot(tester, p);
    await refresh(tester, c);
    expect(c.read(vibeHubProvider.notifier).isLooseTrack(p), isTrue);
    expect(
      LooseGenreActionPort.build(p, null),
      isA<LooseChangeGenreAction>(),
    );
    expect(find.byKey(const Key('loose-change-genre-btn')), findsOneWidget);
    expect(find.text('Cambiar género'), findsOneWidget);
  });

  testWidgets('reactividad: pasa a suelta tras la clasificacion sin cambiar '
      'de pista', (WidgetTester tester) async {
    final String p = mk(root, 'zzqq suelta dos.mp3');
    final ProviderContainer c = await pumpSlot(tester, p);
    // Antes de clasificar no es suelta: sin boton.
    expect(c.read(vibeHubProvider.notifier).isLooseTrack(p), isFalse);
    expect(find.text('Cambiar género'), findsNothing);
    await refresh(tester, c);
    expect(c.read(vibeHubProvider.notifier).isLooseTrack(p), isTrue);
    expect(find.text('Cambiar género'), findsOneWidget);
  });
}
