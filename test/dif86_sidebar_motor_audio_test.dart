// DIF-86 punto 1 (aprobado por Gabriel t774u, 2026-12-15): el bloque
// "MOTOR AUDIO" del menu lateral ya no aparece, ni en escritorio
// (lib/main.dart) ni en el menu del iPhone (lib/djiphone/main.dart).
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:gatomix/core/audio/dj_audio_handler.dart';
import 'package:gatomix/core/automix_genre_session.dart';
import 'package:gatomix/core/hal/platform_strategy.dart'
    show debugSessionDirOverride;
import 'package:gatomix/djiphone/main.dart' as iphone;
import 'package:gatomix/main.dart' as desktop;
import 'package:gatomix/providers/automix_provider.dart';
import 'package:gatomix/providers/theme_provider.dart';

class _Auto extends AutomixNotifier {
  @override
  AutomixState build() => AutomixState(
    currentTrackPath: r'C:\Music\Tacones Rojos.mp3',
    isPlaying: true,
  );

  @override
  Future<AutomixGenreAction> ensureGenreQueue({
    String? stationKey,
    List<String>? subGenres,
    Future<List<String>> Function(String key, List<String> subs)? collect,
  }) async => AutomixGenreAction.none;
}

Future<void> settle(WidgetTester t, [int n = 8]) async {
  for (int i = 0; i < n; i++) {
    await t.pump(const Duration(milliseconds: 120));
  }
}

// Las pantallas de la app completa lanzan MediaKit.ensureInitialized en
// pruebas (sin motor de audio); no son del sidebar y se descartan.
void drainMediaKit(WidgetTester t) {
  for (Object? e = t.takeException(); e != null; e = t.takeException()) {
    final String m = e.toString();
    if (!m.contains('MediaKit.ensureInitialized') &&
        !m.contains('Multiple exceptions')) {
      fail('excepcion inesperada: $m');
    }
  }
}

void main() {
  late Directory tmp;

  setUpAll(() {
    globalAudioHandler = DjAudioHandler();
  });

  // TEST-ISOLATION-3128-DIF86: automix.json y _ui_route.json van al temporal.
  setUp(() {
    tmp = Directory.systemTemp.createTempSync('gmx_dif86_sidebar_');
    debugSessionDirOverride = tmp.path;
  });

  tearDown(() {
    debugSessionDirOverride = null;
    try {
      tmp.deleteSync(recursive: true);
    } catch (_) {}
  });
  testWidgets('DIF-86 escritorio: el sidebar no muestra MOTOR AUDIO', (
    WidgetTester t,
  ) async {
    t.view.physicalSize = const Size(1366, 768);
    t.view.devicePixelRatio = 1;
    addTearDown(t.view.reset);
    await t.pumpWidget(
      ProviderScope(
        overrides: [automixProvider.overrideWith(_Auto.new)],
        child: const desktop.GatoMixApp(),
      ),
    );
    await settle(t);
    // El menu lateral de escritorio esta a la vista.
    expect(find.text('Mix con Letra'), findsWidgets);
    expect(find.text('MOTOR AUDIO'), findsNothing);
    expect(find.textContaining('Tacones Rojos'), findsNothing);
    drainMediaKit(t);
    await t.pumpWidget(const SizedBox());
    await t.pump(const Duration(seconds: 5));
  });

  testWidgets('DIF-86 iPhone: el menu abierto no muestra MOTOR AUDIO', (
    WidgetTester t,
  ) async {
    t.view.physicalSize = const Size(915, 412);
    t.view.devicePixelRatio = 1;
    addTearDown(t.view.reset);
    await t.pumpWidget(
      ProviderScope(
        overrides: [automixProvider.overrideWith(_Auto.new)],
        child: const iphone.DjIphoneApp(),
      ),
    );
    await settle(t, 10);
    final ProviderContainer c = ProviderScope.containerOf(
      t.element(find.byType(iphone.DjIphoneApp)),
    );
    c.read(mobileNavOpenProvider.notifier).state = true;
    await settle(t);
    expect(find.text('Mix con Letra'), findsWidgets);
    expect(find.text('MOTOR AUDIO'), findsNothing);
    expect(find.textContaining('Tacones Rojos'), findsNothing);
    drainMediaKit(t);
    await t.pumpWidget(const SizedBox());
    await t.pump(const Duration(seconds: 5));
  });
}
