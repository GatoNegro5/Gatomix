// DIF-79 (Gabriel pt696u): Fiesta es para bailar. Las MIX (enganchados
// largos de DJ) del tema elegido siempre entran en Fiesta Auto aunque el
// puntaje las deje fuera; la marca "nunca" (boton Lenta) gana siempre.
// Temas de Fiesta para el telefono: solo estaciones bailables con
// canciones suficientes; nunca Baladas ni sub-generos lentos.
import 'package:flutter_test/flutter_test.dart';
import 'package:gatomix/core/fiesta_dance.dart';
import 'package:gatomix/features/dj/modes/fiesta/logic/fiesta_themes.dart';

const String _r = 'C:/M/ReGenial';

void main() {
  group('MIX en Fiesta', () {
    test('reconoce MIX por nombre o carpeta, no los Remix', () {
      expect(
        isFiestaMixPath('$_r/Fiesta/Mix Hora Loca Para Farrear.mp3'),
        isTrue,
      );
      expect(
        isFiestaMixPath('$_r/Fiesta/Tierra Canela - Mix Exitos.mp3'),
        isTrue,
      );
      expect(
        isFiestaMixPath('$_r/Salsa/Oscar De Leon Mix Dj Angel.mp3'),
        isTrue,
      );
      expect(isFiestaMixPath('$_r/Fiesta/Mosaico Asi Se Goza.mp3'), isTrue);
      expect(isFiestaMixPath('$_r/Mix 2/Gocho - La Perfecta.mp3'), isTrue);
      expect(isFiestaMixPath('$_r/Fiesta/MIX Bellaqueo - DJ GABO.mp3'), isTrue);
      expect(
        isFiestaMixPath('$_r/Pop/Pedro Capo, Farruko - Calma Remix.mp3'),
        isFalse,
      );
      expect(isFiestaMixPath('$_r/Pop/Rosalia - Despecha Remix.mp3'), isFalse);
      expect(isFiestaMixPath('$_r/Mixtape/Gasolina.mp3'), isFalse);
      expect(
        isFiestaMixPath('$_r/Reggaeton/Daddy Yankee - Gasolina.mp3'),
        isFalse,
      );
    });

    test('Auto: la MIX que el puntaje dejo fuera vuelve, en su orden', () {
      final Map<String, List<String>> all = <String, List<String>>{
        'otros': <String>[
          '$_r/Fiesta/A - Gasolina.mp3',
          '$_r/Fiesta/Mix Cumbancheros 1.mp3',
          '$_r/Fiesta/Z - Danza Kuduro.mp3',
        ],
        'Cumbia': <String>['$_r/Cumbias/Medardo - Cumbia Chonera Mix.mp3'],
      };
      final Map<String, List<String>> picked = <String, List<String>>{
        'otros': <String>['$_r/Fiesta/Z - Danza Kuduro.mp3'],
      };
      final Map<String, List<String>> out = fiestaKeepMixes(all, picked);
      expect(out['otros'], <String>[
        '$_r/Fiesta/Mix Cumbancheros 1.mp3',
        '$_r/Fiesta/Z - Danza Kuduro.mp3',
      ]);
      expect(out['Cumbia'], <String>[
        '$_r/Cumbias/Medardo - Cumbia Chonera Mix.mp3',
      ]);
    });

    test('la marca nunca (Lenta) gana tambien a la MIX', () {
      final String mix = '$_r/Fiesta/Mix Salsa Romantica.mp3';
      final Map<String, List<String>> out = fiestaKeepMixes(
        <String, List<String>>{
          'Salsa': <String>[mix],
        },
        const <String, List<String>>{},
        markOf: (String p) => p == mix ? FiestaMark.never : null,
      );
      expect(out.containsKey('Salsa'), isFalse);
    });

    test('sin MIX nada cambia', () {
      final Map<String, List<String>> picked = <String, List<String>>{
        'Salsa': <String>['$_r/Salsa/a.mp3'],
      };
      expect(
        fiestaKeepMixes(<String, List<String>>{
          'Salsa': <String>['$_r/Salsa/a.mp3', '$_r/Salsa/b.mp3'],
        }, picked),
        picked,
      );
    });
  });

  group('temas de Fiesta', () {
    const List<FiestaStationInfo> st = <FiestaStationInfo>[
      FiestaStationInfo(
        key: 'momento',
        title: 'Música del Momento',
        subGenres: <String>['Reggaetón', 'Pop', 'R&B'],
        subCounts: <String, int>{'Reggaetón': 33, 'Pop': 38, 'R&B': 3},
      ),
      FiestaStationInfo(
        key: 'tropical',
        title: 'Tropical',
        subGenres: <String>['Salsa', 'Cumbia', 'Todas'],
        subCounts: <String, int>{'Salsa': 136, 'Cumbia': 74, 'Todas': 40},
      ),
      FiestaStationInfo(
        key: 'baladas',
        title: 'Baladas',
        subGenres: <String>['En Español'],
        subCounts: <String, int>{'En Español': 152},
      ),
      FiestaStationInfo(
        key: 'fiesta',
        title: 'Fiesta MIX',
        subGenres: <String>['Todas', 'Hits Bailables'],
        subCounts: <String, int>{'Todas': 18, 'Hits Bailables': 1},
      ),
    ];

    test('nunca Baladas ni temas con menos de 8; Fiesta MIX primero', () {
      final List<FiestaTheme> t = fiestaThemes(st);
      final List<String> labels = <String>[
        for (final FiestaTheme x in t) x.label,
      ];
      expect(labels.first, 'Fiesta MIX');
      expect(
        labels,
        containsAll(<String>['Reggaetón', 'Pop', 'Salsa', 'Cumbia']),
      );
      expect(labels, isNot(contains('En Español')));
      expect(labels, isNot(contains('R&B')));
      expect(labels, isNot(contains('Todas')));
    });

    test('Fiesta MIX suena con todos sus generos; los demas solo el suyo', () {
      final List<FiestaTheme> t = fiestaThemes(st);
      final FiestaTheme mix = t.firstWhere(
        (FiestaTheme x) => x.key == 'fiesta',
      );
      expect(mix.subs, <String>['Todas', 'Hits Bailables']);
      expect(mix.count, 19);
      final FiestaTheme reg = t.firstWhere(
        (FiestaTheme x) => x.label == 'Reggaetón',
      );
      expect(reg.key, 'momento');
      expect(reg.subs, <String>['Reggaetón']);
      expect(reg.count, 33);
    });

    test('sub-generos lentos (balada, bolero, romantica) nunca son tema', () {
      final List<FiestaTheme> t = fiestaThemes(const <FiestaStationInfo>[
        FiestaStationInfo(
          key: 'tropical',
          title: 'Tropical',
          subGenres: <String>['Salsa Romántica', 'Bolero'],
          subCounts: <String, int>{'Salsa Romántica': 20, 'Bolero': 20},
        ),
      ]);
      expect(t, isEmpty);
    });

    test(
      'tocar un tema: otra estacion cambia; misma estacion suma o quita',
      () {
        final FiestaTheme reg = fiestaThemes(
          st,
        ).firstWhere((FiestaTheme x) => x.label == 'Reggaetón');
        final FiestaTheme pop = fiestaThemes(
          st,
        ).firstWhere((FiestaTheme x) => x.label == 'Pop');
        final FiestaTheme salsa = fiestaThemes(
          st,
        ).firstWhere((FiestaTheme x) => x.label == 'Salsa');
        // Nada sonando: el tema solo.
        expect(
          fiestaTapSubs(reg, activeKey: null, activeSubs: const <String>[]),
          <String>['Reggaetón'],
        );
        // Misma estacion: suma (multiseleccion sin pantallas extra).
        expect(
          fiestaTapSubs(
            pop,
            activeKey: 'momento',
            activeSubs: const <String>['Reggaetón'],
          ),
          <String>['Reggaetón', 'Pop'],
        );
        // Misma estacion y ya marcado: lo quita.
        expect(
          fiestaTapSubs(
            pop,
            activeKey: 'momento',
            activeSubs: const <String>['Reggaetón', 'Pop'],
          ),
          <String>['Reggaetón'],
        );
        // El ultimo marcado no se quita (null = no hacer nada).
        expect(
          fiestaTapSubs(
            reg,
            activeKey: 'momento',
            activeSubs: const <String>['Reggaetón'],
          ),
          isNull,
        );
        // Otra estacion: cambia al tema solo.
        expect(
          fiestaTapSubs(
            salsa,
            activeKey: 'momento',
            activeSubs: const <String>['Reggaetón'],
          ),
          <String>['Salsa'],
        );
      },
    );
  });
}
