// DIF-79 (Gabriel t697u): lo peor de la fiesta fue escoger en el telefono.
// Fiesta en Android: un toque arranca un tema (cuadros grandes con su
// cantidad), un toque cambia o suma con la musica sonando (fila de temas
// fija), boton Lenta (saca la que suena y nunca vuelve). Todo >= 56 dp.
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:gatomix/features/dj/modes/fiesta/logic/fiesta_themes.dart';
import 'package:gatomix/features/dj/modes/fiesta/ui/fiesta_theme_picker.dart';

const List<FiestaTheme> _themes = <FiestaTheme>[
  FiestaTheme(
    key: 'fiesta',
    label: 'Fiesta MIX',
    subs: <String>['Todas'],
    count: 19,
  ),
  FiestaTheme(
    key: 'tropical',
    label: 'Salsa',
    subs: <String>['Salsa'],
    count: 136,
  ),
  FiestaTheme(
    key: 'tropical',
    label: 'Cumbia',
    subs: <String>['Cumbia'],
    count: 74,
  ),
  FiestaTheme(
    key: 'momento',
    label: 'Reggaetón',
    subs: <String>['Reggaetón'],
    count: 33,
  ),
  FiestaTheme(key: 'momento', label: 'Pop', subs: <String>['Pop'], count: 38),
];

Widget _app(Widget child, {Size size = const Size(400, 800)}) => MaterialApp(
  home: MediaQuery(
    data: MediaQueryData(size: size),
    child: Scaffold(body: Column(children: <Widget>[child])),
  ),
);

void main() {
  testWidgets('sin musica: cuadros grandes; un toque arranca el tema', (
    WidgetTester t,
  ) async {
    final List<String> calls = <String>[];
    await t.pumpWidget(
      _app(
        FiestaThemePicker(
          themes: _themes,
          activeKey: null,
          activeSubs: const <String>[],
          playing: false,
          onPlay: (String k, List<String> s) => calls.add('$k:${s.join('+')}'),
        ),
      ),
    );
    expect(find.byKey(const Key('fiesta-theme-grid')), findsOneWidget);
    expect(find.text('Reggaetón'), findsOneWidget);
    expect(find.text('33 canciones'), findsOneWidget);
    expect(find.byKey(const Key('fiesta-slow')), findsNothing);
    await t.ensureVisible(
      find.byKey(const Key('fiesta-theme-momento|Reggaetón')),
    );
    await t.pumpAndSettle();
    await t.tap(find.byKey(const Key('fiesta-theme-momento|Reggaetón')));
    expect(calls, <String>['momento:Reggaetón']);
    for (final FiestaTheme x in _themes) {
      final Size s = t.getSize(find.byKey(Key('fiesta-theme-${x.id}')));
      expect(s.height, greaterThanOrEqualTo(56), reason: x.label);
      expect(s.width, greaterThanOrEqualTo(120), reason: x.label);
    }
  });

  testWidgets('sonando: fila fija; un toque cambia de tema o suma sin parar', (
    WidgetTester t,
  ) async {
    final List<String> calls = <String>[];
    int slow = 0;
    await t.pumpWidget(
      _app(
        FiestaThemePicker(
          themes: _themes,
          activeKey: 'momento',
          activeSubs: const <String>['Reggaetón'],
          playing: true,
          onPlay: (String k, List<String> s) => calls.add('$k:${s.join('+')}'),
          onSlow: () => slow++,
        ),
      ),
    );
    expect(find.byKey(const Key('fiesta-theme-strip')), findsOneWidget);
    expect(find.byKey(const Key('fiesta-theme-grid')), findsNothing);
    // El que suena se ve marcado.
    expect(
      t
          .widget<Semantics>(
            find.byKey(const Key('fiesta-on-momento|Reggaetón')),
          )
          .properties
          .selected,
      isTrue,
    );
    // Misma estacion: suma Pop (Reggaetón + Pop).
    await t.tap(find.byKey(const Key('fiesta-theme-momento|Pop')));
    // Otra estacion: cambia a Cumbia sola.
    await t.scrollUntilVisible(
      find.byKey(const Key('fiesta-theme-tropical|Cumbia')),
      150,
      scrollable: find.descendant(
        of: find.byKey(const Key('fiesta-theme-strip')),
        matching: find.byType(Scrollable),
      ),
    );
    await t.ensureVisible(
      find.byKey(const Key('fiesta-theme-tropical|Cumbia')),
    );
    await t.pumpAndSettle();
    await t.tap(find.byKey(const Key('fiesta-theme-tropical|Cumbia')));
    // El unico que suena: no hace nada (no corta la musica).
    await t.scrollUntilVisible(
      find.byKey(const Key('fiesta-theme-momento|Reggaetón')),
      -150,
      scrollable: find.descendant(
        of: find.byKey(const Key('fiesta-theme-strip')),
        matching: find.byType(Scrollable),
      ),
    );
    await t.ensureVisible(
      find.byKey(const Key('fiesta-theme-momento|Reggaetón')),
    );
    await t.pumpAndSettle();
    await t.tap(find.byKey(const Key('fiesta-theme-momento|Reggaetón')));
    expect(calls, <String>['momento:Reggaetón+Pop', 'tropical:Cumbia']);
    await t.scrollUntilVisible(
      find.byKey(const Key('fiesta-slow')),
      -150,
      scrollable: find.descendant(
        of: find.byKey(const Key('fiesta-theme-strip')),
        matching: find.byType(Scrollable),
      ),
    );
    await t.ensureVisible(find.byKey(const Key('fiesta-slow')));
    await t.pumpAndSettle();
    await t.tap(find.byKey(const Key('fiesta-slow')));
    expect(slow, 1);
    for (final String k in <String>[
      'fiesta-slow',
      'fiesta-theme-momento|Pop',
    ]) {
      expect(
        t.getSize(find.byKey(Key(k))).height,
        greaterThanOrEqualTo(56),
        reason: k,
      );
    }
  });

  testWidgets('DIF-80: boton Bailable (fuerza que entre) junto a Lenta', (
    WidgetTester t,
  ) async {
    int dance = 0;
    await t.pumpWidget(
      _app(
        FiestaThemePicker(
          themes: _themes,
          activeKey: 'momento',
          activeSubs: const <String>['Reggaetón'],
          playing: true,
          onPlay: (_, _) {},
          onSlow: () {},
          onDance: () => dance++,
        ),
      ),
    );
    expect(find.text('Bailable'), findsOneWidget);
    await t.tap(find.byKey(const Key('fiesta-dance')));
    expect(dance, 1);
    expect(
      t.getSize(find.byKey(const Key('fiesta-dance'))).height,
      greaterThanOrEqualTo(56),
    );
  });

  testWidgets('sin temas: aviso claro, sin lista diminuta', (
    WidgetTester t,
  ) async {
    await t.pumpWidget(
      _app(
        FiestaThemePicker(
          themes: const <FiestaTheme>[],
          activeKey: null,
          activeSubs: const <String>[],
          playing: false,
          onPlay: (_, _) {},
        ),
      ),
    );
    expect(find.textContaining('No hay temas bailables'), findsOneWidget);
  });

  testWidgets('telefono acostado bajo: sin desbordes', (WidgetTester t) async {
    await t.binding.setSurfaceSize(const Size(780, 360));
    addTearDown(() => t.binding.setSurfaceSize(null));
    await t.pumpWidget(
      _app(
        FiestaThemePicker(
          themes: _themes,
          activeKey: null,
          activeSubs: const <String>[],
          playing: false,
          onPlay: (_, _) {},
        ),
        size: const Size(780, 360),
      ),
    );
    expect(t.takeException(), isNull);
  });
}
