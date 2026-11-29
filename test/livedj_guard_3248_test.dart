// 3.2.48 (DIF-45): seguro anti-silencio tras el cruce y cambio de modo
// diferido (Radio -> Fiesta a mitad de un cruce no corta: termina la mezcla,
// la entrante y la ya armada suenan completas; la cola nueva entra despues).
// Aislado: sin media_kit ni red; el deck es un objeto falso.
import 'dart:io';

import 'package:difogo/providers/livedj_provider.dart'
    show liveStationPin, kIncomingAudibleGuardDelay;
import 'package:difogo/services/adaptive_eq.dart';
import 'package:flutter_test/flutter_test.dart';

class _Deck {
  double volume = 0;
  String af = 'lowpass=f=800';
  bool playing = true;
  final List<String> log = <String>[];
}

Future<String?> _guard(_Deck d, {String base = 'volume=-2dB'}) =>
    AdaptiveEq.ensureAudible(
      d,
      playing: d.playing,
      volume: d.volume,
      baseAf: base,
      setVolume: (double v) async {
        d.volume = v;
        d.log.add('vol:$v');
      },
      setAf: (String af) {
        d.af = af;
        d.log.add('af:$af');
      },
      play: () async {
        d.playing = true;
        d.log.add('play');
      },
    );

void main() {
  test(
    'deck entrante mudo con corte pegado: se restaura y da la causa',
    () async {
      final _Deck d = _Deck();
      AdaptiveEq.holdAf(d, 'highpass=f=200');
      final String? cause = await _guard(d);
      expect(cause, contains('volumen 0.0'));
      expect(cause, contains('corte pegado'));
      expect(d.volume, 100);
      expect(d.af, 'volume=-2dB');
      expect(AdaptiveEq.afHoldFor(d), isNull);
      expect(d.log, <String>['af:volume=-2dB', 'vol:100.0']);
    },
  );

  test('deck parado con la sesion en Play: vuelve a sonar', () async {
    final _Deck d = _Deck()
      ..playing = false
      ..volume = 100;
    final String? cause = await _guard(d);
    expect(cause, 'parado');
    expect(d.playing, isTrue);
    expect(d.log.last, 'play');
  });

  test('deck que suena bien: no se toca nada', () async {
    final _Deck d = _Deck()..volume = 100;
    expect(await _guard(d), isNull);
    expect(d.log, isEmpty);
    expect(d.af, 'lowpass=f=800');
  });

  test('causas puras', () {
    expect(deckSilenceCause(playing: true, volume: 80), isNull);
    expect(deckSilenceCause(playing: true, volume: 80, trim: 0.5), isNull);
    expect(
      deckSilenceCause(playing: true, volume: 0, trim: 0.5),
      'volumen 0.0, rampa 0.50',
    );
    expect(kIncomingAudibleGuardDelay.inMilliseconds, greaterThan(0));
  });

  test('Radio -> Fiesta a mitad de cruce: la armada queda primera', () {
    // Cruce en curso (preRoll): la que entra queda fija.
    expect(
      liveStationPin(
        preRoll: true,
        standbyArmed: true,
        armedPath: 'Sparks - Sport.mp3',
      ),
      'Sparks - Sport.mp3',
    );
    expect(
      liveStationPin(
        preRoll: true,
        standbyArmed: false,
        driftNext: 'Sparks - Sport.mp3',
      ),
      'Sparks - Sport.mp3',
    );
    // Sin cruce pero ya armada en el deck: tambien suena completa.
    expect(
      liveStationPin(
        preRoll: false,
        standbyArmed: true,
        armedPath: 'Sparks - Sport.mp3',
      ),
      'Sparks - Sport.mp3',
    );
    // Nada armado: la cola nueva manda.
    expect(
      liveStationPin(preRoll: false, standbyArmed: false, driftNext: 'x'),
      isNull,
    );
  });

  test('loadStation espera el cruce y no corta la que suena', () {
    final String src = File(
      'lib${Platform.pathSeparator}providers${Platform.pathSeparator}'
      'livedj_provider.dart',
    ).readAsStringSync().replaceAll('\r\n', '\n');
    final int a = src.indexOf('  Future<bool> loadStation({');
    final String load = src.substring(a, src.indexOf('\n  }\n', a));
    expect(
      load.indexOf('_whenNoCrossfade()'),
      lessThan(load.indexOf('_loadStationLive(')),
    );
    final int b = src.indexOf('  Future<bool> _loadStationLive({');
    final String live = src.substring(b, src.indexOf('\n  }\n', b));
    expect(live.contains('if (_isCrossfading) return false;'), isTrue);
    expect(live.contains('liveStationPin('), isTrue);
    // Sin tocar decks: ni stop ni play en el cambio en vivo.
    expect(live.contains('.stop('), isFalse);
    expect(live.contains('togglePlayPause'), isFalse);
    // El cruce termina con el seguro anti-silencio.
    expect(
      src.contains('unawaited(_guardIncomingAudible(incomingPlayer));'),
      isTrue,
    );
  });
}
