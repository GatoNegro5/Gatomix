import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:gatomix/core/lyrics/lyric_vocal_map.dart';

String _json(List<List<Object>> words) =>
    jsonEncode(<String, Object>{'dur': 224.542, 'words': words});

void main() {
  group('Anotaciones de whisper en .gmx_words.json', () {
    test('Hungry Eyes: " (upbeat" sin cierre no cuenta y la voz empieza en 27.070 ms', () {
      final LyricVocalMap? m = LyricVocalMap.parseWordsJson(_json(<List<Object>>[
        <Object>[0.0, 1.33, ' (upbeat'],
        <Object>[26.62, 27.07, ' \u266a'],
        <Object>[27.07, 27.67, " I've"],
        <Object>[27.67, 28.27, ' been'],
        <Object>[28.27, 29.32, ' needing'],
        <Object>[29.32, 29.62, ' to'],
      ]));
      expect(m, isNotNull);
      expect(m!.firstVocalMs, 27070);
      expect(
        earlyLyricIncomingCue(
          lyrics: m,
          fadeMs: 8000,
          durationMs: 224542,
          bpm: 110,
        ),
        isNull,
        reason: 'primera voz >= 15 s: se conserva el cue actual',
      );
    });

    test('Coros cantados entre parentesis siguen contando como voz', () {
      final LyricVocalMap? gloria = LyricVocalMap.parseWordsJson(_json(<List<Object>>[
        <Object>[5.0, 5.2, ' ('],
        <Object>[5.2, 5.8, ' Gloria'],
        <Object>[5.8, 6.0, ' )'],
        <Object>[20.0, 20.5, ' I'],
        <Object>[20.5, 21.0, ' think'],
      ]));
      expect(gloria, isNotNull);
      expect(gloria!.firstVocalMs, 5200);
      expect(gloria.vocalMsInWindow(4900, 6100), greaterThan(0));

      final LyricVocalMap? sinAmor = LyricVocalMap.parseWordsJson(_json(<List<Object>>[
        <Object>[8.0, 8.3, ' (Sin'],
        <Object>[8.3, 8.5, ' el'],
        <Object>[8.5, 9.0, ' amor)'],
        <Object>[30.0, 30.5, ' Yo'],
        <Object>[30.5, 31.0, ' te'],
      ]));
      expect(sinAmor, isNotNull);
      expect(sinAmor!.firstVocalMs, 8000);
      expect(sinAmor.vocalMsInWindow(7700, 9300), greaterThan(0));
    });

    test('Descriptores no vocales se descartan: (car engine rumbling) y [Música]', () {
      final LyricVocalMap? car = LyricVocalMap.parseWordsJson(_json(<List<Object>>[
        <Object>[0.0, 0.36, ' (car'],
        <Object>[0.36, 1.35, ' engine'],
        <Object>[1.35, 2.5, ' rumbling)'],
        <Object>[2.87, 5.45, ' (upbeat'],
        <Object>[16.75, 17.2, ' Every'],
        <Object>[17.2, 17.6, ' breath'],
        <Object>[17.6, 18.0, ' you'],
      ]));
      expect(car, isNotNull);
      expect(car!.firstVocalMs, 16750);

      final LyricVocalMap? musica = LyricVocalMap.parseWordsJson(_json(<List<Object>>[
        <Object>[0.0, 2.0, ' [Música]'],
        <Object>[3.0, 4.0, ' [Música]'],
        <Object>[12.0, 12.5, ' Aunque'],
        <Object>[12.5, 12.8, ' no'],
        <Object>[12.8, 13.2, ' somos'],
      ]));
      expect(musica, isNotNull);
      expect(musica!.firstVocalMs, 12000);
    });

    test('"(hello)" se conserva; palabras sueltas sin parentesis no se tocan', () {
      final LyricVocalMap? hello = LyricVocalMap.parseWordsJson(_json(<List<Object>>[
        <Object>[4.0, 4.6, ' (hello)'],
        <Object>[6.0, 6.4, ' (yeah)'],
        <Object>[7.0, 7.3, ' Stop'],
        <Object>[7.3, 7.6, ' it.'],
      ]));
      expect(hello, isNotNull);
      expect(hello!.firstVocalMs, 4000);

      final LyricVocalMap? solo = LyricVocalMap.parseWordsJson(_json(<List<Object>>[
        <Object>[3.0, 3.4, ' solo'],
        <Object>[3.4, 3.9, ' silencio'],
        <Object>[3.9, 4.3, ' crowd'],
        <Object>[9.0, 9.4, ' Playing'],
      ]));
      expect(solo, isNotNull);
      expect(solo!.firstVocalMs, 3000);
    });

    test('Anotacion sin cierre descarta solo ese token, no la letra de detras', () {
      final LyricVocalMap? fut = LyricVocalMap.parseWordsJson(_json(<List<Object>>[
        <Object>[1.0, 1.5, ' (Futuristic'],
        <Object>[1.5, 2.0, ' Baby'],
        <Object>[2.0, 2.4, " don't"],
        <Object>[2.4, 2.8, ' hurt'],
      ]));
      expect(fut, isNotNull);
      expect(fut!.firstVocalMs, 1500);
    });
  });
}
