import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:gatomix/core/genre_stations.dart';

// #11D: una carpeta contenedora Actualidad* no absorbe subcarpetas que
// pertenecen a otra estacion o a otro sub-genero. Todo en memoria.

final String _s = Platform.pathSeparator;

String _k(MapEntry<String, String>? m) =>
    m == null ? 'null' : '${m.key}/${m.value}';

void main() {
  // Estructura real de ReGenial (solo nombres y conteos; nada en disco).
  const Map<String, Map<String, int>> kids = <String, Map<String, int>>{
    'Actualidad Espanol': <String, int>{
      'Merengue': 3,
      'Pop en Ingles': 3,
      'Pop Latino': 153,
      'Reggaeton': 99,
      'Regional Mexicano': 7,
      'Salsa': 4,
      'Vallenato': 4,
    },
    'Actualidad Ingles': <String, int>{
      'Electronica': 31,
      'Eurodance 90s': 58,
      'Hip Hop y Rap': 7,
      'Pop': 73,
      'Pop Rock': 11,
      'R&B y Soul': 17,
      'Reggaeton': 14,
    },
    '80s Ingles': <String, int>{'New Wave y Punk': 24, 'Pop 80s': 6},
  };
  const List<MapEntry<String, int>> tops = <MapEntry<String, int>>[
    MapEntry<String, int>('Actualidad Espanol', 275),
    MapEntry<String, int>('Actualidad Ingles', 211),
    MapEntry<String, int>('80s Ingles', 30),
  ];

  String rel(String top, String child) => top + _s + child;

  test('subcarpetas de otra estacion bajo Actualidad* se clasifican solas', () {
    expect(_k(stationSubOf('Actualidad Espanol')), 'momento/Pop');
    expect(_k(stationSubOf('Actualidad Ingles')), 'momento/Pop');
    expect(
      _k(stationSubOf(rel('Actualidad Espanol', 'Merengue'))),
      'tropical/Merengue',
    );
    expect(
      _k(stationSubOf('Actualidad Espanol/Salsa')),
      'tropical/Salsa',
    );
    expect(
      _k(stationSubOf(rel('Actualidad Espanol', 'Vallenato'))),
      'cuchilleras/Vallenatos',
    );
    expect(
      _k(stationSubOf(rel('Actualidad Ingles', 'Pop Rock'))),
      'rock/Rock Clásico en Inglés',
    );
    expect(
      _k(stationSubOf(rel('Actualidad Espanol', 'Pop Rock'))),
      'rock/Rock Clásico Español',
    );
    expect(
      _k(stationSubOf(rel('Actualidad Ingles', 'Eurodance 90s'))),
      'ochenteras/Eurodance',
    );
  });

  test('Pop Latino sigue la regla canonica de momento/Pop', () {
    expect(_k(stationSubOf('Pop Latino')), 'momento/Pop');
    expect(
      _k(stationSubOf(rel('Actualidad Espanol', 'Pop Latino'))),
      'momento/Pop',
    );
  });

  test('subcarpetas propias de Música del Momento conservan su sub-genero', () {
    expect(
      _k(stationSubOf(rel('Actualidad Espanol', 'Reggaeton'))),
      'momento/Reggaetón',
    );
    expect(
      _k(stationSubOf(rel('Actualidad Ingles', 'Electronica'))),
      'momento/Electrónica',
    );
    expect(
      _k(stationSubOf(rel('Actualidad Ingles', 'Hip Hop y Rap'))),
      'momento/HipHop',
    );
    expect(
      _k(stationSubOf(rel('Actualidad Ingles', 'R&B y Soul'))),
      'momento/R&B',
    );
    expect(_k(stationSubOf(rel('Actualidad Ingles', 'Pop'))), 'momento/Pop');
  });

  test('sin genero propio o pista suelta: hereda del padre Actualidad*', () {
    expect(
      _k(stationSubOf(rel('Actualidad Espanol', 'Regional Mexicano'))),
      'momento/Pop',
    );
    expect(_k(stationSubOf('Actualidad Espanol')), 'momento/Pop');
    // Fuera de Actualidad* no cambia nada.
    expect(_k(stationSubOf('Eurodance 90s')), 'null');
    expect(_k(stationSubOf('80s Ingles/New Wave y Punk')), 'ochenteras/Punk');
  });

  test('split: separa subcarpetas reconocibles y deja las demas', () {
    final Map<String, Map<String, int>> split = stationSplitChildren(kids);
    final Map<String, int> es = split['Actualidad Espanol']!;
    expect(es[rel('Actualidad Espanol', 'Merengue')], 3);
    expect(es[rel('Actualidad Espanol', 'Salsa')], 4);
    expect(es[rel('Actualidad Espanol', 'Vallenato')], 4);
    expect(es[rel('Actualidad Espanol', 'Pop Latino')], 153);
    expect(es[rel('Actualidad Espanol', 'Pop en Ingles')], 3);
    expect(es[rel('Actualidad Espanol', 'Reggaeton')], 99);
    expect(es.containsKey(rel('Actualidad Espanol', 'Regional Mexicano')),
        isFalse);
    final Map<String, int> en = split['Actualidad Ingles']!;
    expect(en[rel('Actualidad Ingles', 'Eurodance 90s')], 58);
    expect(en[rel('Actualidad Ingles', 'Pop Rock')], 11);
    expect(en[rel('Actualidad Ingles', 'Pop')], 73);
    expect(en[rel('Actualidad Ingles', 'Electronica')], 31);
    expect(en[rel('Actualidad Ingles', 'Hip Hop y Rap')], 7);
    expect(en[rel('Actualidad Ingles', 'R&B y Soul')], 17);
    expect(en[rel('Actualidad Ingles', 'Reggaeton')], 14);
    // Regla previa de 80s intacta.
    expect(split['80s Ingles']!.keys, <String>[rel('80s Ingles', 'New Wave y Punk')]);
  });

  test('cada pista en una sola estacion: sin duplicados ni perdidas', () {
    final Map<String, Map<String, int>> split = stationSplitChildren(kids);
    final List<MapEntry<String, int>> lib = stationLibraryEntries(tops, split);
    final int total = lib.fold<int>(
      0,
      (int a, MapEntry<String, int> e) => a + e.value,
    );
    expect(total, 275 + 211 + 30);
    final List<GenreStation> st = groupStations(lib);
    int count(String key) =>
        st.firstWhere((GenreStation s) => s.key == key).count;
    Map<String, int> subs(String key) =>
        st.firstWhere((GenreStation s) => s.key == key).subCounts;
    expect(count('tropical'), 3 + 4);
    expect(subs('tropical')['Merengue'], 3);
    expect(subs('tropical')['Salsa'], 4);
    expect(count('cuchilleras'), 4);
    expect(subs('cuchilleras')['Vallenatos'], 4);
    expect(count('rock'), 11);
    expect(count('ochenteras'), 30 + 58);
    expect(subs('ochenteras')['Eurodance'], 58);
    // momento: todo Actualidad menos lo que se fue a otra estacion.
    expect(count('momento'), 275 + 211 - 3 - 4 - 4 - 58 - 11);
    expect(subs('momento')['Reggaetón'], 99 + 14);
    expect(subs('momento')['Electrónica'], 31);
    expect(subs('momento')['HipHop'], 7);
    expect(subs('momento')['R&B'], 17);
    final int sum = st.fold<int>(0, (int a, GenreStation s) => a + s.count);
    expect(sum, total);
  });

  test('stationDropSplit saca de Actualidad lo que es de otra estacion', () {
    final Map<String, Map<String, int>> split = stationSplitChildren(kids);
    const String root = 'R';
    String p(String a, String b, String f) =>
        root + _s + a + _s + b + _s + f;
    final List<String> tracks = <String>[
      p('Actualidad Espanol', 'Merengue', 'm.mp3'),
      p('Actualidad Espanol', 'Salsa', 's.mp3'),
      p('Actualidad Espanol', 'Pop Latino', 'p.mp3'),
      p('Actualidad Espanol', 'Regional Mexicano', 'r.mp3'),
      '$root${_s}Actualidad Espanol${_s}suelta.mp3',
      p('Actualidad Ingles', 'Eurodance 90s', 'e.mp3'),
    ];
    final List<String> momento = stationDropSplit(
      tracks,
      <String>['Actualidad Espanol', 'Actualidad Ingles'],
      split,
      root,
    );
    expect(momento, <String>[
      p('Actualidad Espanol', 'Regional Mexicano', 'r.mp3'),
      '$root${_s}Actualidad Espanol${_s}suelta.mp3',
    ]);
    final List<String> salsa = stationDropSplit(
      tracks,
      <String>[rel('Actualidad Espanol', 'Salsa')],
      split,
      root,
    );
    expect(salsa, tracks);
  });
}
