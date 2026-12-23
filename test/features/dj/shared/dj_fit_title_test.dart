// Gabriel 2026-12-23: el titulo de la pantalla Dj de escritorio (Automix,
// Radio y Fiesta) a 44 px en una linea cortaba "Karol G & Pes...". Ahora se
// ajusta: tamano responsivo y hasta 2 lineas; elipsis solo como ultimo recurso.
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:gatomix/features/dj/shared/ui/dj_desktop_screen.dart';

void main() {
  // Columna de info a ~1024x508: unos 300 px de ancho.
  const double col = 300;
  const Key k = Key('t');

  Future<RenderParagraph> pump(
    WidgetTester t,
    String text, {
    double width = col,
  }) async {
    t.view.physicalSize = const Size(1024, 508);
    t.view.devicePixelRatio = 1;
    addTearDown(t.view.reset);
    await t.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: Align(
            alignment: Alignment.topLeft,
            child: SizedBox(
              width: width,
              child: DjFitTitle(text, textKey: k),
            ),
          ),
        ),
      ),
    );
    return t.renderObject<RenderParagraph>(find.byKey(k));
  }

  // Lineas = alto del parrafo / alto de linea (height 1.15 de DjFitTitle).
  int lines(RenderParagraph rp, WidgetTester t) {
    final double fs = t.widget<Text>(find.byKey(k)).style!.fontSize!;
    return (rp.size.height / (fs * 1.15)).round();
  }

  // La fuente de las pruebas (Ahem) mide 1 em por letra, ~1.8x mas ancha que
  // Segoe UI Bold; 545 px de Ahem equivalen a la columna real de ~300 px.
  const double ahemCol = 545;

  testWidgets('titulo largo cabe completo, <= 2 lineas y sin elipsis', (
    WidgetTester t,
  ) async {
    const String title = 'Karol G & Peso Pluma - Qlona';
    final RenderParagraph rp = await pump(t, title, width: ahemCol);
    final Text w = t.widget<Text>(find.byKey(k));
    expect(t.takeException(), isNull, reason: 'overflow de render');
    expect(rp.size.width, lessThanOrEqualTo(ahemCol));
    expect(w.maxLines, lessThanOrEqualTo(2));
    expect(rp.didExceedMaxLines, isFalse, reason: 'se corto con elipsis');
    expect(lines(rp, t), lessThanOrEqualTo(2), reason: 'mas de 2 lineas');
    expect(w.style?.fontSize ?? 0, greaterThanOrEqualTo(DjFitTitle.minSize));
    expect(w.style?.fontSize ?? 99, lessThan(DjFitTitle.maxSize));
  });

  testWidgets('columna real de 300 px: sin overflow y <= 2 lineas', (
    WidgetTester t,
  ) async {
    final RenderParagraph rp = await pump(t, 'Karol G & Peso Pluma - Qlona');
    final Text w = t.widget<Text>(find.byKey(k));
    expect(t.takeException(), isNull, reason: 'overflow de render');
    expect(rp.size.width, lessThanOrEqualTo(col));
    expect(w.maxLines, lessThanOrEqualTo(2));
    expect(lines(rp, t), lessThanOrEqualTo(2));
  });
  testWidgets('titulo corto conserva los 44 px en una linea', (
    WidgetTester t,
  ) async {
    final RenderParagraph rp = await pump(t, 'Tusa');
    final Text w = t.widget<Text>(find.byKey(k));
    expect(w.style?.fontSize, DjFitTitle.maxSize);
    expect(w.maxLines, 1);
    expect(lines(rp, t), 1);
  });

  testWidgets('titulo enorme: nunca baja de 26 px y no desborda', (
    WidgetTester t,
  ) async {
    final String huge = List<String>.filled(14, 'Reggaeton Mix').join(' ');
    final RenderParagraph rp = await pump(t, huge);
    final Text w = t.widget<Text>(find.byKey(k));
    expect(t.takeException(), isNull);
    expect(w.style?.fontSize, DjFitTitle.minSize);
    expect(lines(rp, t), lessThanOrEqualTo(2));
  });
}
