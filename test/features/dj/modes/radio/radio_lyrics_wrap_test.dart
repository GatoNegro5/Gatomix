// LYRICS-UI-1: visor de letras exclusivo de Radio con altura variable por
// linea (sin recorte cuando una linea envuelve a 2 o 3 renglones).
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:gatomix/features/dj/modes/radio/ui/radio_lyrics_view.dart';
import 'package:gatomix/features/dj/shared/ui/dj_desktop_host.dart';
import 'package:gatomix/providers/dj_ui_provider.dart';
import 'package:gatomix/ui/workspaces/dj_mode_bar.dart' show DjLyricsPanel;

const String _long =
    'Y aunque pase el tiempo yo te sigo esperando en la misma esquina '
    'donde nos conocimos aquella tarde de verano';

const List<String> _lines = <String>[
  'Primera linea corta',
  'Segunda linea corta',
  _long,
  'Cuarta linea corta',
  'Quinta linea que tambien es bastante larga y puede envolver en dos renglones',
  'Sexta linea corta',
  'Septima linea corta',
  'Octava linea corta',
  'Novena linea corta',
  'Decima linea corta',
  'Onceava linea corta',
  'Doceava linea corta',
];

Widget _box(List<String> lines, int active) => MaterialApp(
  home: Scaffold(
    body: Center(
      child: SizedBox(
        width: 260,
        height: 360,
        child: RadioLyricsPanel(fill: true, lines: lines, activeIndex: active),
      ),
    ),
  ),
);

Rect _rect(WidgetTester t, int i) =>
    t.getRect(find.byKey(Key('radio-lyrics-line-$i')));

Color? _color(WidgetTester t, int i) => t
    .widget<Text>(find.byKey(Key('radio-lyrics-line-$i')))
    .style
    ?.color;

void main() {
  testWidgets('linea activa larga en 260x360 se ve completa y no se solapa', (
    WidgetTester t,
  ) async {
    await t.pumpWidget(_box(_lines, 2));
    await t.pumpAndSettle();
    expect(t.takeException(), isNull, reason: 'overflow o error');

    final Finder text = find.text(_long);
    expect(text, findsOneWidget);
    final RenderParagraph p = t.renderObject<RenderParagraph>(text);
    expect(p.didExceedMaxLines, isFalse, reason: 'linea truncada');
    expect(p.size.height, greaterThan(36), reason: 'debe ocupar 2+ renglones');
    final Text w = t.widget<Text>(text);
    expect(w.softWrap, isNot(false));
    expect(w.maxLines, isNull);
    expect(w.overflow, isNot(TextOverflow.ellipsis));

    final Rect active = _rect(t, 2);
    expect(active.height, greaterThan(36));
    expect(active.height, greaterThanOrEqualTo(p.size.height));
    expect(_rect(t, 1).bottom, lessThanOrEqualTo(active.top + 0.01));
    expect(active.bottom, lessThanOrEqualTo(_rect(t, 3).top + 0.01));
    expect(_color(t, 2), const Color(0xFF39FF14));
  });

  testWidgets('al avanzar, la nueva activa se destaca y queda visible', (
    WidgetTester t,
  ) async {
    await t.pumpWidget(_box(_lines, 2));
    await t.pumpAndSettle();
    await t.pumpWidget(_box(_lines, 10));
    await t.pumpAndSettle();
    expect(t.takeException(), isNull);

    expect(_color(t, 10), const Color(0xFF39FF14));
    expect(_color(t, 2), isNot(const Color(0xFF39FF14)));
    final Rect view = t.getRect(find.byKey(const Key('radio-lyrics-panel')));
    final Rect active = _rect(t, 10);
    expect(active.top, greaterThanOrEqualTo(view.top - 0.5));
    expect(active.bottom, lessThanOrEqualTo(view.bottom + 0.5));
    expect(
      (active.center.dy - view.center.dy).abs(),
      lessThan(view.height * 0.2),
      reason: 'la activa queda centrada',
    );

    await t.pumpWidget(const SizedBox());
    await t.pumpAndSettle();
    expect(t.takeException(), isNull);
  });

  testWidgets('sin letra muestra estado vacio limpio', (WidgetTester t) async {
    await t.pumpWidget(_box(const <String>[], 0));
    await t.pumpAndSettle();
    expect(t.takeException(), isNull);
    expect(find.byType(Text), findsNothing);
  });

  test('aislamiento: Radio usa RadioLyricsView; Automix y Fiesta DjLyricsPanel', () {
    final Widget radio = djDesktopLyricsFor(DjMode.radio);
    expect(radio, isA<RadioLyricsView>());
    expect((radio as RadioLyricsView).fill, isTrue);
    final Widget automix = djDesktopLyricsFor(DjMode.automix);
    expect(automix, isA<DjLyricsPanel>());
    expect((automix as DjLyricsPanel).fill, isTrue);
    expect(djDesktopLyricsFor(DjMode.fiesta), isA<DjLyricsPanel>());
  });
}
