// TITULOS-V3-CORE: pruebas autocontenidas en memoria del nucleo titulos_v3.
// No lee Laboratorio ni ReGenial. Los valores esperados salen de ejecutar
// titulos_v3.py (protect / has_marker / clean_allowed_junk) sobre estos casos.
import 'package:gatomix/core/titles/title_v3_guard.dart';
import 'package:flutter_test/flutter_test.dart';

TitleV3Marker? markerOf(
  String fileName, {
  String t = '',
  String a = '',
  Set<String> k = const <String>{},
}) => detectCollabMashupMarker(
  stemWithoutExtAndK: titleV3StemWithoutExtAndK(fileName),
  id3Title: t,
  id3Artist: a,
  knownArtistsFolded: k,
);

void main() {
  final Set<String> known = <String>{
    foldTitleV3('Artista A'),
    foldTitleV3('Artista B'),
    foldTitleV3('Chino'),
    foldTitleV3('Nacho'),
  };

  group('casos reales del spec', () {
    test(
      'Bee Gees Vs. Bruno Mars_K.mp3 sin ID3: protegido m1Vs, no renombra',
      () {
        final TitleV3Decision d = evaluateTitleV3Protection(
          fileName: 'Bee Gees Vs. Bruno Mars_K.mp3',
        );
        expect(d.isProtected, isTrue);
        expect(d.marker, TitleV3Marker.m1Vs);
        expect(d.allowRename, isFalse);
        expect(d.proposedFileName, 'Bee Gees Vs. Bruno Mars_K.mp3');
        expect(d.hasKaraokeSuffix, isTrue);
        expect(d.proposedArtist, '');
        expect(d.proposedTitle, '');
        expect(d.decision, 'SE_QUEDA');
        expect(d.reason, 'proteccion_colaboracion');
      },
    );

    test('Earth, Wind & Fire- The Emotions_K.mp3 sin ID3: protegido', () {
      final TitleV3Decision d = evaluateTitleV3Protection(
        fileName: 'Earth, Wind & Fire- The Emotions_K.mp3',
      );
      expect(d.isProtected, isTrue);
      expect(
        d.marker,
        anyOf(TitleV3Marker.m3Ampersand, TitleV3Marker.m9IrregularHyphen),
      );
      expect(d.allowRename, isFalse);
      expect(d.proposedFileName, 'Earth, Wind & Fire- The Emotions_K.mp3');
      expect(d.proposedArtist, '');
      expect(d.decision, 'SE_QUEDA');
    });

    test('Mashup - Bee Gees Vs Bruno Mars.mp3: conserva Mashup completo', () {
      final TitleV3Decision d = evaluateTitleV3Protection(
        fileName: 'Mashup - Bee Gees Vs Bruno Mars.mp3',
        id3Title: 'Mashup - Bee Gees Vs Bruno Mars',
      );
      expect(d.isProtected, isTrue);
      expect(d.marker, anyOf(TitleV3Marker.m7MashupMedley, TitleV3Marker.m1Vs));
      expect(d.allowRename, isFalse);
      expect(d.proposedTitle, 'Mashup - Bee Gees Vs Bruno Mars');
      expect(d.proposedTitle, contains('Mashup'));
      expect(d.proposedFileName, 'Mashup - Bee Gees Vs Bruno Mars.mp3');
    });
  });

  group('cobertura M1-M9', () {
    test('M1 vs / versus', () {
      expect(markerOf('Juanes Versus Fonseca.mp3'), TitleV3Marker.m1Vs);
      expect(markerOf('Bee Gees Vs. Bruno Mars_K.mp3'), TitleV3Marker.m1Vs);
    });
    test('M2 feat / featuring / ft.', () {
      expect(markerOf('Maluma feat. Thalia.mp3'), TitleV3Marker.m2Feat);
      expect(markerOf('Maluma feat Thalia.mp3'), TitleV3Marker.m2Feat);
      expect(
        markerOf('Marc Anthony featuring Jennifer Lopez.mp3'),
        TitleV3Marker.m2Feat,
      );
      expect(markerOf('Ricky Martin ft. Wisin.mp3'), TitleV3Marker.m2Feat);
      final TitleV3Decision ft = evaluateTitleV3Protection(
        fileName: 'Ricky Martin ft. Wisin.mp3',
      );
      expect(ft.isProtected, isTrue);
      expect(ft.marker, TitleV3Marker.m2Feat);
      expect(ft.allowRename, isFalse);
      expect(ft.proposedFileName, 'Ricky Martin ft. Wisin.mp3');
      expect(markerOf('Artista Cancion (ft. Guest).mp3'), TitleV3Marker.m2Feat);
      expect(
        evaluateTitleV3Protection(
          fileName: 'Artista Cancion (ft. Guest).mp3',
        ).isProtected,
        isTrue,
      );
    });
    test('M2 sin falsos positivos: 6 ft under, ft.com, Feature Film', () {
      for (final String n in <String>[
        '6 ft under.mp3',
        'ft.com.mp3',
        'Feature Film.mp3',
      ]) {
        expect(markerOf(n), isNull, reason: n);
        expect(markerOf(n), isNot(TitleV3Marker.m2Feat), reason: n);
        final TitleV3Decision d = evaluateTitleV3Protection(fileName: n);
        expect(d.isProtected, isFalse, reason: n);
        expect(d.marker, isNull, reason: n);
      }
    });
    test('M3 &', () {
      expect(
        markerOf(
          'Karol G & Shakira - Tqg.mp3',
          a: 'Karol G & Shakira',
          t: 'Tqg',
        ),
        TitleV3Marker.m3Ampersand,
      );
      expect(
        markerOf('Huelepega.mp3', a: 'Sandy & Papo', t: 'Huelepega'),
        TitleV3Marker.m3Ampersand,
      );
      expect(markerOf('Cancion (Spotify & Deezer).mp3'), isNull);
    });
    test('M4 x entre nombres', () {
      expect(markerOf('Daddy Yankee x Ozuna - Dura.mp3'), TitleV3Marker.m4X);
      expect(markerOf('X Ambassadors - Renegades.mp3'), isNull);
    });
    test('M5 con', () {
      expect(markerOf('Romeo Santos con Drake.mp3'), TitleV3Marker.m5Con);
    });
    test('M6 y entre artistas conocidos', () {
      expect(
        markerOf('Artista A y Artista B.mp3', k: known),
        TitleV3Marker.m6YKnownArtists,
      );
      expect(
        evaluateTitleV3Protection(
          fileName: 'Artista A y Artista B.mp3',
          knownArtistsFolded: known,
        ).isProtected,
        isTrue,
      );
      expect(markerOf('Palabras y Palabras.mp3', k: known), isNull);
      expect(
        evaluateTitleV3Protection(
          fileName: 'Palabras y Palabras.mp3',
          knownArtistsFolded: known,
        ).isProtected,
        isFalse,
      );
      expect(markerOf('Artista A y Palabras.mp3', k: known), isNull);
      expect(markerOf('Chino y Nacho - Me Voy Enamorando.mp3'), isNull);
      expect(
        markerOf('Chino y Nacho - Me Voy Enamorando.mp3', k: known),
        TitleV3Marker.m6YKnownArtists,
      );
      expect(
        markerOf(
          'Beyonce y Shakira - S.mp3',
          k: <String>{foldTitleV3('Beyonc\u00E9'), 'shakira'},
        ),
        TitleV3Marker.m6YKnownArtists,
      );
    });
    test('M7 mashup / medley / megamix', () {
      expect(markerOf('Mashup Latino 2020.mp3'), TitleV3Marker.m7MashupMedley);
      expect(markerOf('Medley Juan Gabriel.mp3'), TitleV3Marker.m7MashupMedley);
      expect(markerOf('Megamix 80s.mp3'), TitleV3Marker.m7MashupMedley);
    });
    test('M8 mix', () {
      expect(
        markerOf('Mix Juan Gabriel.mp3', a: 'Unknown', t: 'Mix Juan Gabriel'),
        TitleV3Marker.m8Mix,
      );
      expect(markerOf('Remix Juan Gabriel.mp3'), isNull);
    });
    test('M9 guion irregular', () {
      expect(
        detectCollabMashupMarker(
          stemWithoutExtAndK: 'Earth, Wind Fire- The Emotions',
        ),
        TitleV3Marker.m9IrregularHyphen,
      );
      expect(
        markerOf('Artista Uno -El Titulo.mp3'),
        TitleV3Marker.m9IrregularHyphen,
      );
      for (final String n in <String>[
        'Jean-Michel Jarre - Oxygene.mp3',
        'A-ha - Take On Me.mp3',
        'Blink-182 - All The Small Things.mp3',
        'Rosalia-weeknd - La Fama.mp3',
        'Artista -El Titulo.mp3',
        'Artista- El Titulo.mp3',
      ]) {
        expect(markerOf(n), isNot(TitleV3Marker.m9IrregularHyphen), reason: n);
        expect(
          evaluateTitleV3Protection(fileName: n).isProtected,
          isFalse,
          reason: n,
        );
      }
    });
  });

  group('limpieza de basura permitida en pistas protegidas', () {
    const List<List<String>> cases = <List<String>>[
      <String>[
        'Bee Gees Vs Bruno Mars (Official Video)',
        'Bee Gees Vs Bruno Mars',
      ],
      <String>['A & B Video Oficial', 'A & B'],
      <String>['A Vs B Lyrics', 'A Vs B'],
      <String>['A Vs B Letra', 'A Vs B'],
      <String>['A Vs B Lyricsletra', 'A Vs B'],
      <String>['A Vs B HD', 'A Vs B'],
      <String>['A Vs B HQ', 'A Vs B'],
      <String>['A Vs B Spotify', 'A Vs B'],
      <String>['A Vs B (Deezer)', 'A Vs B'],
      <String>['A Vs B 320kbps', 'A Vs B'],
      <String>['A Vs B 128 kbps', 'A Vs B'],
      <String>['A Vs B (Spotify & Deezer)', 'A Vs B'],
      <String>['Mashup Mix Feat Vs (Official Video)', 'Mashup Mix Feat Vs'],
    ];
    for (final List<String> c in cases) {
      test('limpia ${c[0]}', () {
        expect(stripTitleV3Junk(c[0]), c[1]);
        final TitleV3Decision d = evaluateTitleV3Protection(
          fileName: 'Pista protegida.mp3',
          id3Title: c[0],
        );
        expect(d.isProtected, isTrue);
        expect(d.decision, 'CAMBIA');
        expect(d.changeType, 'solo_mostrar');
        expect(d.reason, 'proteccion_colaboracion_basura');
        expect(d.allowRename, isFalse);
        expect(d.proposedFileName, 'Pista protegida.mp3');
        expect(d.proposedTitle, c[1]);
        for (final String w in <String>['Mashup', 'Mix', 'Vs', 'Feat']) {
          if (c[0].contains(w)) expect(d.proposedTitle, contains(w));
        }
      });
    }

    test('Deezer suelto al final no se limpia (igual que .py)', () {
      expect(stripTitleV3Junk('A Vs B Deezer'), 'A Vs B Deezer');
      final TitleV3Decision d = evaluateTitleV3Protection(
        fileName: 'A Vs B.mp3',
        id3Title: 'A Vs B Deezer',
      );
      expect(d.decision, 'SE_QUEDA');
      expect(d.proposedTitle, 'A Vs B Deezer');
    });

    test('nunca deja el texto vacio', () {
      expect(stripTitleV3Junk('(Official Video)'), '(Official Video)');
      expect(stripTitleV3Junk('Lyrics'), 'Lyrics');
      final TitleV3Decision d = evaluateTitleV3Protection(
        fileName: 'A Vs B.mp3',
        id3Title: '(Official Video)',
      );
      expect(d.decision, 'SE_QUEDA');
      expect(d.proposedTitle, '(Official Video)');
    });

    test('artista protegido se conserva, no se rellena partiendo', () {
      final TitleV3Decision d = evaluateTitleV3Protection(
        fileName: 'A Vs B.mp3',
        id3Artist: 'A Vs B',
        id3Title: 'Song Lyrics',
      );
      expect(d.proposedArtist, 'A Vs B');
      expect(d.proposedTitle, 'Song');
      expect(d.reason, 'proteccion_colaboracion_basura');
    });

    test(
      'solo mayusculas con propuesta v2: solo_mostrar / solo_mayusculas',
      () {
        final TitleV3Decision d = evaluateTitleV3Protection(
          fileName: 'A Vs B.mp3',
          id3Title: 'song title',
          v2ProposedTitle: 'Song Title',
        );
        expect(d.decision, 'CAMBIA');
        expect(d.changeType, 'solo_mostrar');
        expect(d.reason, 'solo_mayusculas');
        expect(d.proposedTitle, 'Song Title');
        expect(d.allowRename, isFalse);
      },
    );
  });

  group('pista normal', () {
    test('Marc Anthony - Vivir Mi Vida.mp3 no esta protegida', () {
      final TitleV3Decision d = evaluateTitleV3Protection(
        fileName: 'Marc Anthony - Vivir Mi Vida.mp3',
        id3Artist: 'Marc Anthony',
        id3Title: 'Vivir Mi Vida',
      );
      expect(d.isProtected, isFalse);
      expect(d.marker, isNull);
      expect(d.decision, '');
    });
  });
}
