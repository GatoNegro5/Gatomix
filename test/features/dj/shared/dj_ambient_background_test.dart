// DIF-91 (item 7b): pruebas del fondo ambiente (paleta, tope de cuadros,
// "reducir animaciones"). Base: pruebas de la respuesta 2, mas la paleta
// sacada de una imagen REAL (portada) y no solo de pixeles sueltos.
import 'dart:async';
import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:gatomix/features/dj/shared/ui/dj_ambient_background.dart';

Uint8List _px(List<List<int>> rgba) =>
    Uint8List.fromList(rgba.expand((List<int> p) => p).toList());

Future<Uint8List> _png(int w, int h, Color Function(int x, int y) at) async {
  final Uint8List px = Uint8List(w * h * 4);
  for (int y = 0; y < h; y++) {
    for (int x = 0; x < w; x++) {
      final Color c = at(x, y);
      final int i = (y * w + x) * 4;
      px[i] = (c.r * 255).round();
      px[i + 1] = (c.g * 255).round();
      px[i + 2] = (c.b * 255).round();
      px[i + 3] = 255;
    }
  }
  final Completer<ui.Image> done = Completer<ui.Image>();
  ui.decodeImageFromPixels(px, w, h, ui.PixelFormat.rgba8888, done.complete);
  final ui.Image img = await done.future;
  final ByteData? d = await img.toByteData(format: ui.ImageByteFormat.png);
  return d!.buffer.asUint8List();
}

void main() {
  test('paleta: rojo y azul dominan, siempre 3 colores', () {
    final AmbientPalette p = paletteFromRgba(
      _px(<List<int>>[
        <int>[220, 20, 20, 255],
        <int>[220, 20, 20, 255],
        <int>[220, 20, 20, 255],
        <int>[20, 20, 220, 255],
        <int>[20, 20, 220, 255],
      ]),
    );
    expect(p.colors.length, 3);
    expect(p.colors.any((Color c) => c.r > c.b && c.r > c.g), isTrue);
    expect(p.colors.any((Color c) => c.b > c.r && c.b > c.g), isTrue);
  });

  test('paleta: imagen vacia o transparente -> neutral', () {
    expect(paletteFromRgba(Uint8List(0)), AmbientPalette.neutral);
    expect(
      paletteFromRgba(
        _px(<List<int>>[
          <int>[10, 10, 10, 0],
        ]),
      ),
      AmbientPalette.neutral,
    );
  });

  test('semilla: estable y distinta por texto; vacia -> neutral', () {
    expect(paletteFromSeed('A - B'), paletteFromSeed('A - B'));
    expect(paletteFromSeed('A - B'), isNot(paletteFromSeed('C - D')));
    expect(paletteFromSeed(''), AmbientPalette.neutral);
  });

  testWidgets('la paleta sale de la PORTADA real (imagen), no de la semilla', (
    WidgetTester t,
  ) async {
    final Uint8List red = (await t.runAsync(
      () => _png(32, 32, (int x, int y) => const Color(0xFFD01818)),
    ))!;
    AmbientPalette? got;
    await t.pumpWidget(
      MaterialApp(
        home: DjAmbientBackground(
          image: MemoryImage(red),
          seed: 'otra cosa',
          onPalette: (AmbientPalette p) => got = p,
        ),
      ),
    );
    for (int i = 0; i < 20 && got == null; i++) {
      await t.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 25)),
      );
      await t.pump(const Duration(milliseconds: 16));
    }
    expect(got, isNotNull, reason: 'no calculo la paleta de la imagen');
    expect(got, isNot(paletteFromSeed('otra cosa')));
    final Color first = got!.colors.first;
    expect(first.r, greaterThan(first.g * 2), reason: 'no es rojizo: $first');
    expect(first.r, greaterThan(first.b * 2));
    await t.pumpWidget(const SizedBox());
    await t.pump(const Duration(seconds: 60));
  });

  testWidgets('no pasa de ~30 cuadros por segundo y drena timers', (
    WidgetTester t,
  ) async {
    int ticks = 0;
    await t.pumpWidget(
      MaterialApp(
        home: DjAmbientBackground(seed: 'x', bpm: 128, onTick: () => ticks++),
      ),
    );
    for (int i = 0; i < 125; i++) {
      await t.pump(const Duration(milliseconds: 16)); // ~2 s a 60 Hz
    }
    expect(ticks, lessThanOrEqualTo(62)); // <= 30 fps (+margen)
    expect(ticks, greaterThan(20));
    await t.pumpWidget(const SizedBox());
    await t.pump(const Duration(seconds: 60));
  });

  testWidgets('con "reducir animaciones" no anima', (WidgetTester t) async {
    int ticks = 0;
    await t.pumpWidget(
      MaterialApp(
        home: MediaQuery(
          data: const MediaQueryData(disableAnimations: true),
          child: DjAmbientBackground(seed: 'x', onTick: () => ticks++),
        ),
      ),
    );
    for (int i = 0; i < 30; i++) {
      await t.pump(const Duration(milliseconds: 16));
    }
    expect(ticks, 0);
    await t.pumpWidget(const SizedBox());
    await t.pump(const Duration(seconds: 60));
  });
}
