import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:gatomix/core/track_energy.dart';

void main() {
  tearDown(debugResetCamelotDetect);

  test(
    'detectCamelotFromAudio arranca al 30 % cuando la pista dura mas de 60 s',
    () async {
      int? start;
      debugCamelotDurationSec = (String path) => 200;
      debugCamelotPcm =
          ({
            required String inputPath,
            required int startSecs,
            required int lengthSecs,
            required int targetRate,
          }) async {
            start = startSecs;
            return Uint8List(0);
          };
      await detectCamelotFromAudio('tema.mp3');
      expect(
        start,
        (200 * kCamelotStartFrac).round(),
        reason: '200 s * 0.30 = 60 s, no el segundo 0 (intros)',
      );
    },
  );

  test('pistas de 60 s o menos siguen arrancando en 0', () async {
    int? start;
    debugCamelotDurationSec = (String path) => 60;
    debugCamelotPcm =
        ({
          required String inputPath,
          required int startSecs,
          required int lengthSecs,
          required int targetRate,
        }) async {
          start = startSecs;
          return Uint8List(0);
        };
    await detectCamelotFromAudio('corta.mp3');
    expect(start, 0);
  });
}
