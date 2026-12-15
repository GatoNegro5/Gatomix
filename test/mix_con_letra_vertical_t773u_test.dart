// Gabriel 2026-12-14 (t773u): la regla de no mostrar letras en el telefono
// vertical es solo del modulo Dj. Mix con Letra sigue mostrando la letra en
// vertical en Android e iPhone.
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:gatomix/core/automix_genre_session.dart';
import 'package:gatomix/core/platform/platform_registry.dart';
import 'package:gatomix/providers/automix_provider.dart';
import 'package:gatomix/providers/theme_provider.dart';
import 'package:gatomix/ui/workspaces/automix_workspace.dart';

class _Auto extends AutomixNotifier {
  @override
  AutomixState build() => AutomixState(
    currentTrackPath: 'Rosalía - Despechá (Remix).mp3',
    isPlaying: true,
    lyrics: <LyricLine>[
      LyricLine(timestamp: Duration.zero, text: 'Despecha, despecha'),
      LyricLine(
        timestamp: const Duration(seconds: 5),
        text: 'Baila como si nadie te mirara',
      ),
      LyricLine(
        timestamp: const Duration(seconds: 9),
        text: 'Que la noche es larga',
      ),
    ],
  );

  @override
  Future<AutomixGenreAction> ensureGenreQueue({
    String? stationKey,
    List<String>? subGenres,
    Future<List<String>> Function(String key, List<String> subs)? collect,
  }) async => AutomixGenreAction.none;
}

void main() {
  tearDown(() {
    debugAutomixForceMobile = null;
  });

  for (final (String label, TargetOs os) p in <(String, TargetOs)>[
    ('Android', TargetOs.android),
    ('iPhone', TargetOs.ios),
  ]) {
    testWidgets(
      't773u Mix con Letra ${p.$1} vertical: la letra sigue visible',
      (WidgetTester t) async {
        PlatformRegistry.debugForce(p.$2);
        debugAutomixForceMobile = true;
        t.view.physicalSize = const Size(800, 1200);
        t.view.devicePixelRatio = 1;
        addTearDown(t.view.reset);
        await t.pumpWidget(
          ProviderScope(
            overrides: [automixProvider.overrideWith(_Auto.new)],
            child: MaterialApp(
              theme: GatoMixTheme.darkTheme,
              home: const Scaffold(
                body: Column(children: <Widget>[Expanded(child: MixerPanel())]),
              ),
            ),
          ),
        );
        for (int i = 0; i < 6; i++) {
          await t.pump(const Duration(milliseconds: 100));
        }
        expect(find.byType(LyricsSyncPanel), findsOneWidget);
        expect(find.byType(ListWheelScrollView), findsOneWidget);
        expect(find.text('Despecha, despecha'), findsOneWidget);
        final Size box = t.getSize(find.byType(LyricsSyncPanel));
        expect(box.height, greaterThan(40), reason: 'caja de letra: $box');
        expect(t.takeException(), isNull);
        await t.pumpWidget(const SizedBox());
        await t.pump(const Duration(seconds: 5));
      },
    );
  }
}
