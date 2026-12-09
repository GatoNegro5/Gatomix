// DIF-80 (Gabriel pt699u): el puntaje bailable se analiza una vez por
// cancion (3 ventanas), se guarda en el espejo (folder_cache, nunca junto al
// audio) por mtime y lo usa Fiesta Auto. Sin Rust: PCM sintetico.
import 'dart:io';
import 'dart:math' as math;
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:gatomix/core/fiesta_dance.dart';
import 'package:gatomix/core/fiesta_dance_store.dart';
import 'package:gatomix/core/library_guard.dart';

final String _s = Platform.pathSeparator;

/// Bombo cada 0.5 s (120 BPM) con ruido: bailable claro.
Uint8List _beat(int secs, {bool kick = true}) {
  const int r = kDancePcmRate;
  final math.Random rnd = math.Random(3);
  final ByteData b = ByteData(secs * r * 2);
  for (int i = 0; i < secs * r; i++) {
    final double t = i / r;
    final double ph = t % 0.5;
    double v = 0.05 * (rnd.nextDouble() - 0.5) + 0.1 * math.sin(2 * math.pi * 220 * t);
    if (kick && ph < 0.08) {
      v += 0.8 * math.exp(-ph * 40) * math.sin(2 * math.pi * 60 * t);
    }
    b.setInt16(2 * i, (v.clamp(-1.0, 1.0) * 32000).round(), Endian.little);
  }
  return b.buffer.asUint8List();
}

void main() {
  late Directory tmp;
  setUp(() {
    tmp = Directory.systemTemp.createTempSync('gmxdif80m_');
    debugLibraryCacheRoot = '${tmp.path}${_s}folder_cache';
    FiestaFeatureCache.debugReset();
  });
  tearDown(() {
    debugFiestaDanceDecode = null;
    debugLibraryCacheRoot = null;
    FiestaFeatureCache.debugReset();
    try {
      tmp.deleteSync(recursive: true);
    } catch (_) {}
  });

  test('analiza 3 ventanas una vez, guarda la probabilidad y Auto la usa',
      () async {
    final File song = File('${tmp.path}${_s}m${_s}Bailable.mp3')
      ..createSync(recursive: true)
      ..writeAsBytesSync(List<int>.filled(64, 1));
    final File slow = File('${tmp.path}${_s}m${_s}Lenta.mp3')
      ..writeAsBytesSync(List<int>.filled(64, 1));
    final List<int> starts = <int>[];
    debugFiestaDanceDecode = (String p, int start, int len) async {
      starts.add(start);
      return _beat(len, kick: !p.contains('Lenta'));
    };
    expect(fiestaDanceInputsOf(song.path)?.prob, isNull);
    final double? pb = await analyzeFiestaFeatures(song.path);
    final double? ps = await analyzeFiestaFeatures(slow.path);
    expect(starts, <int>[...kFiestaFeatureStarts, ...kFiestaFeatureStarts]);
    expect(pb, isNotNull);
    expect(ps, isNotNull);
    expect(pb!, inInclusiveRange(0, 1));
    expect(ps!, inInclusiveRange(0, 1));
    // Una sola pasada: la segunda vez sale de la cache.
    await analyzeFiestaFeatures(song.path);
    expect(starts, hasLength(2 * kFiestaFeatureStarts.length));
    await FiestaFeatureCache.flush();
    FiestaFeatureCache.debugReset();
    expect(fiestaDanceInputsOf(song.path)?.prob, closeTo(pb, 1e-9));
    expect(
      File('${tmp.path}${_s}folder_cache$_s$kFiestaFeatsName').existsSync(),
      isTrue,
    );
    // Todo lo pendiente se mide (sin tope de 48).
    final List<String> many = <String>[
      for (int i = 0; i < 60; i++)
        (File('${tmp.path}${_s}m${_s}n$i.mp3')
              ..writeAsBytesSync(List<int>.filled(64, 1)))
            .path,
    ];
    expect(await measureFiestaDance(many), 60);
    expect(many.every((String p) => FiestaFeatureCache.peekProb(p) != null),
        isTrue);
  });
}