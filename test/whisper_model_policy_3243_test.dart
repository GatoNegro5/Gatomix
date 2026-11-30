// 3.2.43: politica de modelo de la letra offline (igual que el lote):
// base-q5_1 para ingles; small-q5_1 para espanol y auto, con base de
// respaldo mientras small no este bajado.
import 'dart:io';

import 'package:gatomix/services/karaoke_engine.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  test('ingles pide base; espanol, auto y otros piden small', () {
    expect(KaraokeEngine.whisperWantsSmall('en'), isFalse);
    expect(KaraokeEngine.whisperWantsSmall('es'), isTrue);
    expect(KaraokeEngine.whisperWantsSmall(null), isTrue);
    expect(KaraokeEngine.whisperWantsSmall('pt'), isTrue);
  });

  test(
    'eleccion: small si esta, base de respaldo, y descarga si falta todo',
    () {
      String pick(String? l, bool s, bool b) =>
          KaraokeEngine.whisperModelPick(lang: l, smallReady: s, baseReady: b);
      expect(pick('es', true, true), 'small');
      expect(pick(null, true, false), 'small');
      expect(pick('es', false, true), 'base');
      expect(pick(null, false, true), 'base');
      expect(pick('es', false, false), 'download-small');
      expect(pick('en', true, true), 'base');
      expect(pick('en', true, false), 'download-base');
    },
  );

  test('small oficial: nombre, URL de ggerganov y tamano exacto', () {
    expect(KaraokeEngine.whisperSmallModelFile, 'ggml-small-q5_1.bin');
    expect(
      KaraokeEngine.whisperSmallModelUrl,
      'https://huggingface.co/ggerganov/whisper.cpp/resolve/main/ggml-small-q5_1.bin',
    );
    expect(KaraokeEngine.whisperSmallBytes, 190085487);
    expect(KaraokeEngine.whisperModelFile, 'ggml-base-q5_1.bin');
  });

  test('las dos rutas de la app pasan el idioma conocido de la pista', () {
    final String sep = Platform.pathSeparator;
    final String k = File(
      'lib${sep}services${sep}karaoke_engine.dart',
    ).readAsStringSync();
    final String n = File(
      'lib${sep}providers${sep}nlp_provider.dart',
    ).readAsStringSync();
    expect(k, contains('lang: whisperLangHint(src)'));
    expect(
      k,
      contains(
        'ae85e4a935d7a567bd102fe55afc16bb595bdb618e11b2fc7591bc08120411bb',
      ),
    );
    expect(n, contains('KaraokeEngine.whisperLangHint(audio)'));
    expect(
      n,
      contains('deps.fetchModelFor?.call(audioPath) ?? deps.fetchModel()'),
    );
  });
}
