// 3.2.48 (DIF-43 + DIF-44): contraste del pulso en el puntaje bailable
// (White Wedding ya no pasa por pulso ambiguo) y origen visible en la cola
// de Radio (chip internet/biblioteca, contador y tooltip corto). Sin red.
import 'package:gatomix/core/fiesta_dance.dart';
import 'package:gatomix/ui/vibe_hub_view.dart';
import 'package:gatomix/ui/widgets/radio_track_actions.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

DanceInputs _in(double clarity) => DanceInputs(
  pulse: DancePulse(clarity: clarity, onsetRate: 4.5, tempo: 148),
  beatDensity: 0.6,
  rms: 0.2,
  bass: 0.3,
  brightness: 0.3,
  energyRaw: 0.5,
  bpm: 148,
);

void main() {
  test('pulso ambiguo (0.77) resta mucho mas que antes frente a 0.99', () {
    final double clear = danceScore(_in(0.99), sub: 'Punk')!;
    final double vague = danceScore(_in(0.77), sub: 'Punk')!;
    // Sin contraste la diferencia era 0.30 * 0.22 = 6.6 puntos.
    expect(clear - vague, greaterThan(12));
    expect(kDancePulseContrast, 3);
    // Un pulso perfecto no pierde nada con el contraste.
    expect(danceScore(_in(1.0), sub: 'Punk'), greaterThan(clear));
  });

  test('contador de origen de la cola de Radio', () {
    final List<String> q = <String>[
      'C:/Users/x/Music/DESCUBRE/A.mp3',
      'C:/Users/x/Music/Ochenteras/Punk/Devo.mp3',
      'C:/Users/x/Music/Ochenteras/Punk/Sparks.mp3',
    ];
    const String keys = 'c:/users/x/music/descubre/a.mp3';
    final ({int internet, int library}) c = radioOriginCounts(q, keys);
    expect(c.internet, 1);
    expect(c.library, 2);
    expect(
      radioOriginSummary(c.internet, c.library),
      '1 nueva de internet · 2 de tu biblioteca',
    );
    expect(
      radioOriginSummary(3, 20),
      '3 nuevas de internet · 20 de tu biblioteca',
    );
    final ({int internet, int library}) none = radioOriginCounts(q, '');
    expect(none.internet, 0);
    expect(none.library, 3);
  });

  test('tooltip de la casilla de origen en una sola linea', () {
    for (final bool on in <bool>[true, false]) {
      final String t = radioSourceTooltip(on);
      expect(t.contains('\n'), isFalse);
      expect(t.length, lessThan(70));
    }
  });

  testWidgets('chips de origen: internet con nube, biblioteca discreta', (
    WidgetTester t,
  ) async {
    await t.pumpWidget(
      const MaterialApp(
        home: Scaffold(
          body: Column(
            children: <Widget>[
              RadioOriginChip(internet: true),
              RadioOriginChip(internet: false),
            ],
          ),
        ),
      ),
    );
    expect(find.text(kRadioOriginInternet), findsOneWidget);
    expect(find.text(kRadioOriginLibrary), findsOneWidget);
    expect(find.byIcon(Icons.cloud_download_rounded), findsOneWidget);
    expect(find.byIcon(Icons.folder_rounded), findsOneWidget);
  });
}
