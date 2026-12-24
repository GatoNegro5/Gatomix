// LOOSE-1a: raices extra (includeDownloads + extraMusicRoots) para pistas
// sueltas, filtro < 512 KB solo en raices extra y switch "Incluir carpeta
// Descargas". Todo en %TEMP%, sin red ni audio; no toca la biblioteca.
import 'dart:convert';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:gatomix/core/mode_session.dart' show readModeDoc;
import 'package:gatomix/core/platform/platform_registry.dart';
import 'package:gatomix/providers/session_provider.dart';
import 'package:gatomix/providers/vibe_hub_provider.dart';
import 'package:gatomix/ui/vibe_hub_view.dart';

final String _s = Platform.pathSeparator;
const int _big = 512 * 1024;

void _mp3(String path, int bytes) {
  File(path)
    ..createSync(recursive: true)
    ..writeAsBytesSync(List<int>.filled(bytes, 7));
}

void main() {
  late Directory tmp;
  late String root;
  late String dl;
  late String state;

  setUp(() {
    tmp = Directory.systemTemp.createTempSync('gmx_loose_roots_');
    root = '${tmp.path}${_s}Music${_s}ReGenial';
    dl = '${tmp.path}${_s}Downloads';
    state = '${tmp.path}${_s}automix_state.json';
    _mp3('$root${_s}Salsa${_s}Salsa lib.mp3', 64);
    _mp3('$root${_s}Rock${_s}Rock lib.mp3', 64);
    Directory(dl).createSync(recursive: true);
    debugVibeRootOverride = root;
    debugTrackGenreIndexPath = '${tmp.path}${_s}idx.json';
    debugVibeHubStatePath = state;
    debugStationSessionsPath = '${tmp.path}${_s}sessions.json';
    debugDownloadsDirOverride = () => dl;
    debugExtraRootMinBytes = null;
  });

  tearDown(() {
    PlatformRegistry.debugReset();
    debugVibeRootOverride = null;
    debugTrackGenreIndexPath = null;
    debugVibeHubStatePath = null;
    debugStationSessionsPath = null;
    debugDownloadsDirOverride = null;
    debugExtraRootMinBytes = null;
    try {
      tmp.deleteSync(recursive: true);
    } catch (_) {}
  });

  ProviderContainer container() {
    final ProviderContainer c = ProviderContainer();
    addTearDown(c.dispose);
    return c;
  }

  Future<List<String>> salsa(VibeHubNotifier hub) =>
      hub.stationTracksFor('tropical', <String>['Salsa']);

  bool has(List<String> l, String name) =>
      l.any((String p) => p.endsWith('$_s$name'));

  Map<String, dynamic> savedHub() =>
      (readModeDoc(state)['vibeHub'] as Map).cast<String, dynamic>();

  test('por defecto apagado y vacio: Descargas no entra', () async {
    _mp3('$dl${_s}Marc Anthony - Vivir Mi Vida.mp3', _big);
    final ProviderContainer c = container();
    final VibeHubNotifier hub = c.read(vibeHubProvider.notifier);
    expect(c.read(vibeHubProvider).includeDownloads, isFalse);
    expect(c.read(vibeHubProvider).extraMusicRoots, isEmpty);
    await hub.refresh();
    expect(has(await salsa(hub), 'Marc Anthony - Vivir Mi Vida.mp3'), isFalse);
  });

  test('persistencia en automix.json bajo vibeHub; la poda de checked no la borra',
      () async {
    File(state).writeAsStringSync(jsonEncode(<String, dynamic>{
      'vibeHub': <String, dynamic>{
        'checked': <String>['Salsa', 'GeneroQueYaNoExiste'],
      },
    }));
    final ProviderContainer c = container();
    final VibeHubNotifier hub = c.read(vibeHubProvider.notifier);
    final String extra = '${tmp.path}${_s}Otra';
    await hub.setIncludeDownloads(true);
    await hub.setExtraMusicRoots(<String>[extra]);
    expect(savedHub()['includeDownloads'], isTrue);
    expect(savedHub()['extraMusicRoots'], <String>[extra]);
    // Guardar otra cosa (checked podado) conserva las claves nuevas.
    await hub.toggle('Salsa');
    expect(savedHub()['includeDownloads'], isTrue);
    expect(savedHub()['extraMusicRoots'], <String>[extra]);
    expect(savedHub()['checked'], isNot(contains('GeneroQueYaNoExiste')));
    // Otro arranque lee lo guardado.
    final ProviderContainer c2 = container();
    final VibeHubState s2 = c2.read(vibeHubProvider);
    expect(s2.includeDownloads, isTrue);
    expect(s2.extraMusicRoots, <String>[extra]);
  });

  test('raiz extra: recursivo, filtro de tamano, sin _K y sin repetir',
      () async {
    _mp3('$dl${_s}Marc Anthony - Vivir Mi Vida.mp3', _big);
    _mp3('$dl${_s}sub${_s}Marc Anthony - Valio La Pena.mp3', _big + 10);
    _mp3('$dl${_s}Marc Anthony - Ahora Quien.mp3', _big - 1);
    _mp3('$dl${_s}Salsa corta.mp3', 64);
    _mp3('$dl${_s}Marc Anthony - Vivir Mi Vida_K.mp3', _big);
    _mp3('$dl${_s}notas.txt', _big);
    final ProviderContainer c = container();
    final VibeHubNotifier hub = c.read(vibeHubProvider.notifier);
    await hub.refresh();
    // Misma raiz dos veces (con / y con \): no se repite.
    await hub.setExtraMusicRoots(<String>[dl, dl.replaceAll('\\', '/')]);
    final List<String> t = await salsa(hub);
    expect(has(t, 'Marc Anthony - Vivir Mi Vida.mp3'), isTrue, reason: '$t');
    expect(has(t, 'Marc Anthony - Valio La Pena.mp3'), isTrue,
        reason: 'subcarpeta: $t');
    expect(has(t, 'Marc Anthony - Ahora Quien.mp3'), isFalse,
        reason: '< 512 KB');
    expect(has(t, 'Salsa corta.mp3'), isFalse, reason: '< 512 KB');
    expect(t.where((String p) => p.toLowerCase().endsWith('_k.mp3')), isEmpty);
    expect(
      t.where((String p) => p.endsWith('Marc Anthony - Vivir Mi Vida.mp3'))
          .length,
      1,
    );
    // Las pistas chicas de la biblioteca siguen igual (filtro solo extra).
    expect(has(t, 'Salsa lib.mp3'), isTrue);
  });

  test('el filtro no toca el escaneo actual de la biblioteca', () async {
    // 2026-12-24: la carpeta Mix es exclusiva de Fiesta MIX; se usa una
    // carpeta suelta neutra para probar que el filtro no toca la biblioteca.
    _mp3('$root${_s}Varios${_s}Marc Anthony - Valio La Pena.mp3', 32);
    final ProviderContainer c = container();
    final VibeHubNotifier hub = c.read(vibeHubProvider.notifier);
    await hub.refresh();
    expect(has(await salsa(hub), 'Marc Anthony - Valio La Pena.mp3'),
        isTrue);
  });

  test('umbral configurable solo para pruebas', () async {
    debugExtraRootMinBytes = 16;
    _mp3('$dl${_s}Marc Anthony - Vivir Mi Vida.mp3', 32);
    final ProviderContainer c = container();
    final VibeHubNotifier hub = c.read(vibeHubProvider.notifier);
    await hub.setIncludeDownloads(true);
    expect(has(await salsa(hub), 'Marc Anthony - Vivir Mi Vida.mp3'), isTrue);
  });

  test('includeDownloads: encender agrega, apagar retira de _virtual',
      () async {
    _mp3('$dl${_s}sub${_s}Marc Anthony - Vivir Mi Vida.mp3', _big);
    final ProviderContainer c = container();
    final VibeHubNotifier hub = c.read(vibeHubProvider.notifier);
    await hub.refresh();
    expect(has(await salsa(hub), 'Marc Anthony - Vivir Mi Vida.mp3'), isFalse);
    await hub.setIncludeDownloads(true);
    expect(c.read(vibeHubProvider).includeDownloads, isTrue);
    expect(has(await salsa(hub), 'Marc Anthony - Vivir Mi Vida.mp3'), isTrue);
    await hub.setIncludeDownloads(false);
    expect(has(await salsa(hub), 'Marc Anthony - Vivir Mi Vida.mp3'), isFalse);
    expect(File('$dl${_s}sub${_s}Marc Anthony - Vivir Mi Vida.mp3').existsSync(),
        isTrue);
  });

  test('includeDownloads: solo entran del genero especifico (nunca unknown)',
      () async {
    _mp3('$dl${_s}Marc Anthony - Vivir Mi Vida.mp3', _big);
    _mp3('$dl${_s}Audio Sin Genero 98765.mp3', _big);
    final ProviderContainer c = container();
    final VibeHubNotifier hub = c.read(vibeHubProvider.notifier);
    await hub.setIncludeDownloads(true);
    final List<String> tropicalSalsa = await salsa(hub);
    final List<String> tropicalTodas =
        await hub.stationTracksFor('tropical', <String>['Salsa', 'Todas']);
    final List<String> tropicalCumbia =
        await hub.stationTracksFor('tropical', <String>['Cumbia']);
    final List<String> rockTracks =
        await hub.stationTracksFor('rock', <String>['Grunge', 'Alternativo']);
    final List<String> ochenterasTodas =
        await hub.stationTracksFor('ochenteras', <String>['Pop', 'Todas']);
    expect(has(tropicalSalsa, 'Marc Anthony - Vivir Mi Vida.mp3'), isTrue);
    expect(has(tropicalCumbia, 'Marc Anthony - Vivir Mi Vida.mp3'), isFalse);
    expect(has(rockTracks, 'Marc Anthony - Vivir Mi Vida.mp3'), isFalse);
    expect(has(tropicalTodas, 'Audio Sin Genero 98765.mp3'), isFalse);
    expect(has(ochenterasTodas, 'Audio Sin Genero 98765.mp3'), isFalse);
  });

  test('raiz extra dentro de la biblioteca se ignora (sin duplicar)', () async {
    _mp3('$root${_s}Salsa${_s}Otra Salsa.mp3', _big);
    final ProviderContainer c = container();
    final VibeHubNotifier hub = c.read(vibeHubProvider.notifier);
    await hub.setExtraMusicRoots(<String>[root, '$root${_s}Salsa']);
    final List<String> t = await salsa(hub);
    expect(t.where((String p) => p.endsWith('Otra Salsa.mp3')).length, 1);
  });

  test('carpeta inexistente: degrada sin error', () async {
    debugDownloadsDirOverride = () => '${tmp.path}${_s}NoExiste';
    final ProviderContainer c = container();
    final VibeHubNotifier hub = c.read(vibeHubProvider.notifier);
    await hub.setIncludeDownloads(true);
    await hub.setExtraMusicRoots(<String>['${tmp.path}${_s}TampocoExiste']);
    expect(c.read(vibeHubProvider).loading, isFalse);
    expect(has(await salsa(hub), 'Salsa lib.mp3'), isTrue);
  });

  test('carpeta Descargas del sistema por plataforma', () {
    debugDownloadsDirOverride = null;
    final String sep = Platform.pathSeparator;
    PlatformRegistry.debugForce(TargetOs.windows,
        environment: <String, String>{'USERPROFILE': 'C:${sep}Users${sep}X'});
    expect(systemDownloadsDir(), 'C:${sep}Users${sep}X${sep}Downloads');
    PlatformRegistry.debugForce(TargetOs.macos,
        environment: <String, String>{'HOME': '/Users/x'});
    expect(systemDownloadsDir(), '/Users/x${sep}Downloads');
    PlatformRegistry.debugForce(TargetOs.android);
    expect(systemDownloadsDir(), '/storage/emulated/0/Download');
    PlatformRegistry.debugForce(TargetOs.ios);
    expect(systemDownloadsDir(), isNull);
  });

  Future<void> settle(WidgetTester t) async {
    for (int i = 0; i < 10; i++) {
      await t.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 10)),
      );
      await t.pump(const Duration(milliseconds: 60));
    }
  }

  for (final TargetOs os in <TargetOs>[
    TargetOs.android,
    TargetOs.windows,
    TargetOs.macos,
    TargetOs.ios,
  ]) {
    final bool visible = os != TargetOs.ios;
    testWidgets('switch Descargas en VibeHubView (${os.name})', (
      WidgetTester t,
    ) async {
      PlatformRegistry.debugForce(os);
      t.view.physicalSize = const Size(1200, 900);
      t.view.devicePixelRatio = 1;
      addTearDown(t.view.reset);
      await t.pumpWidget(
        const ProviderScope(child: MaterialApp(home: VibeHubView())),
      );
      await settle(t);
      final Finder sw = find.byKey(const Key('include-downloads-toggle'));
      expect(sw, visible ? findsOneWidget : findsNothing);
      if (visible) {
        expect(find.text('Incluir carpeta Descargas'), findsOneWidget);
        final ProviderContainer c = ProviderScope.containerOf(
          t.element(find.byType(VibeHubView)),
        );
        expect(c.read(vibeHubProvider).includeDownloads, isFalse);
        await t.tap(sw);
        await settle(t);
        expect(c.read(vibeHubProvider).includeDownloads, isTrue);
      }
      expect(t.takeException(), isNull);
    });
  }

  testWidgets('switch Descargas en AndroidStationPicker', (
    WidgetTester t,
  ) async {
    PlatformRegistry.debugForce(TargetOs.android);
    t.view.physicalSize = const Size(420, 900);
    t.view.devicePixelRatio = 1;
    addTearDown(t.view.reset);
    await t.pumpWidget(
      const ProviderScope(
        child: MaterialApp(home: AndroidStationPicker()),
      ),
    );
    await settle(t);
    final Finder sw = find.byKey(const Key('include-downloads-toggle'));
    expect(sw, findsOneWidget);
    await t.tap(sw);
    await settle(t);
    final ProviderContainer c = ProviderScope.containerOf(
      t.element(find.byType(AndroidStationPicker)),
    );
    expect(c.read(vibeHubProvider).includeDownloads, isTrue);
    expect(t.takeException(), isNull);
  });
}
