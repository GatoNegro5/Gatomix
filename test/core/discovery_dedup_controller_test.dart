// DESCUBRE-3: antiduplicados difuso conservador. Erratas leves, feat.,
// mayusculas/tildes y ruido de video/remaster cuentan como repetida; otra
// version (live, acustico, remix, cover...), otro artista, otros numeros o
// titulos cortos distintos NO. Todo en memoria, sin disco.
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:gatomix/core/discovery_dedup_controller.dart';

final String _sep = Platform.pathSeparator;

DiscoveryDedupController _lib(List<String> names) {
  final DiscoveryDedupController d = DiscoveryDedupController();
  for (final String n in names) {
    d.addLibraryPath('C:${_sep}Musica${_sep}ReGenial${_sep}Carpeta$_sep$n');
  }
  return d;
}

void main() {
  group('DESCUBRE-3 DEBEN coincidir', () {
    test('tildes, mayusculas y puntuacion', () {
      final DiscoveryDedupController d = _lib(<String>[
        'Juanes - La Camisa Negra.mp3',
      ]);
      expect(
        d.blocksCandidate(filename: "JUANES - LA CAMÍSA, NEGRÁ!.mp3"),
        isTrue,
      );
      expect(
        d.blocksCandidate(artist: 'Juanés', title: "La_Camisa 'Negra'"),
        isTrue,
      );
    });

    test('(Official Video), (2009 Remaster) y Audio Oficial', () {
      final DiscoveryDedupController d = _lib(<String>[
        'Soda Stereo - De Musica Ligera.mp3',
        'Michael Jackson - Billie Jean.mp3',
      ]);
      expect(
        d.blocksCandidate(
          filename: 'Soda Stereo - De Musica Ligera (Official Video).mp3',
        ),
        isTrue,
      );
      expect(
        d.blocksCandidate(
          filename: 'Michael Jackson - Billie Jean (2009 Remaster).mp3',
        ),
        isTrue,
      );
      expect(
        d.blocksCandidate(
          filename: 'Michael Jackson - Billie Jean - Remasterizado 2009.mp3',
        ),
        isTrue,
      );
      expect(
        d.blocksCandidate(filename: 'Soda Stereo - De Musica Ligera Audio Oficial.mp3'),
        isTrue,
      );
    });

    test('feat. en el titulo o en el artista, mismo artista principal', () {
      final DiscoveryDedupController d = _lib(<String>[
        'Shakira - Hips Don\'t Lie.mp3',
        'Bad Bunny - Titi Me Pregunto.mp3',
      ]);
      expect(
        d.blocksCandidate(
          filename: "Shakira - Hips Don't Lie (feat. Wyclef Jean).mp3",
        ),
        isTrue,
      );
      expect(
        d.blocksCandidate(
          filename: 'Bad Bunny ft. Someone - Titi Me Pregunto.mp3',
        ),
        isTrue,
      );
      final DiscoveryDedupController f = _lib(<String>[
        'Shakira feat. Wyclef Jean - Hips Don\'t Lie.mp3',
      ]);
      expect(
        f.blocksCandidate(filename: "Shakira - Hips Don't Lie.mp3"),
        isTrue,
      );
    });

    test('1 errata en un titulo de 6 a 11 caracteres', () {
      final DiscoveryDedupController d = _lib(<String>['Karol G - Bichota.mp3']);
      expect(d.blocksCandidate(filename: 'Karol G - Bichot.mp3'), isTrue);
      expect(d.blocksCandidate(filename: 'Karol G - Bichotaa.mp3'), isTrue);
    });

    test('2 erratas o una transposicion en un titulo de 12 o mas', () {
      // Titulo de 20 caracteres: con 16, 2 erratas dan similitud 0.875 < 0.88.
      final DiscoveryDedupController largo = _lib(<String>[
        'Soda Stereo - De Musica Ligera Hoy.mp3',
      ]);
      expect(
        largo.blocksCandidate(filename: 'Soda Stereo - De Musika Ligrea Hoy.mp3'),
        isTrue,
        reason: '2 erratas',
      );
      final DiscoveryDedupController d = _lib(<String>[
        'Soda Stereo - De Musica Ligera.mp3',
      ]);
      expect(
        d.blocksCandidate(filename: 'Soda Stereo - De Musica Ligeera.mp3'),
        isTrue,
      );
      expect(
        d.blocksCandidate(filename: 'Soda Stereo - De Musica Ligea.mp3'),
        isTrue,
      );
      expect(
        d.blocksCandidate(filename: 'Soda Stereo - De Musica Ligrea.mp3'),
        isTrue,
        reason: 'transposicion Ligrea',
      );
      expect(
        d.blocksCandidate(filename: 'Soda Stereo - De Musika Ligrea.mp3'),
        isFalse,
        reason: '16 caracteres y 2 erratas: similitud 0.875 < 0.88',
      );
    });
  });

  group('DESCUBRE-3 NO DEBEN coincidir', () {
    test('mismo titulo de otro artista (c894cde)', () {
      final DiscoveryDedupController d = _lib(<String>[
        'Soda Stereo - De Musica Ligera.mp3',
      ]);
      expect(
        d.blocksCandidate(filename: 'Gustavo Cerati - De Musica Ligera.mp3'),
        isFalse,
      );
      expect(
        d.blocksCandidate(filename: 'Gustavo Cerati - De Musica Ligeera.mp3'),
        isFalse,
      );
    });

    test('live / en vivo frente a la version de estudio', () {
      final DiscoveryDedupController d = _lib(<String>[
        'Soda Stereo - De Musica Ligera.mp3',
      ]);
      expect(
        d.blocksCandidate(filename: 'Soda Stereo - De Musica Ligera (Live).mp3'),
        isFalse,
      );
      expect(
        d.blocksCandidate(
          filename: 'Soda Stereo - De Musica Ligera (En Vivo).mp3',
        ),
        isFalse,
      );
      expect(
        d.blocksCandidate(filename: 'Soda Stereo - De Musica Ligeera (Live).mp3'),
        isFalse,
      );
    });

    test('acoustic / unplugged, remix, cover', () {
      final DiscoveryDedupController d = _lib(<String>[
        'Soda Stereo - De Musica Ligera.mp3',
      ]);
      for (final String n in <String>[
        'Soda Stereo - De Musica Ligera (Acustico).mp3',
        'Soda Stereo - De Musica Ligera (Unplugged).mp3',
        'Soda Stereo - De Musica Ligera (Remix).mp3',
        'Soda Stereo - De Musica Ligeera (Remix).mp3',
        'Soda Stereo - De Musica Ligera (Cover).mp3',
      ]) {
        expect(d.blocksCandidate(filename: n), isFalse, reason: n);
      }
    });

    test('extended frente a radio edit', () {
      final DiscoveryDedupController d = _lib(<String>[
        'Daft Punk - Around The World (Extended).mp3',
      ]);
      expect(
        d.blocksCandidate(
          filename: 'Daft Punk - Around The World (Radio Edit).mp3',
        ),
        isFalse,
      );
    });

    test('instrumental / karaoke', () {
      final DiscoveryDedupController d = _lib(<String>[
        'Soda Stereo - De Musica Ligera.mp3',
      ]);
      expect(
        d.blocksCandidate(
          filename: 'Soda Stereo - De Musica Ligera (Instrumental).mp3',
        ),
        isFalse,
      );
      expect(
        d.blocksCandidate(
          filename: 'Soda Stereo - De Musica Ligera (Karaoke).mp3',
        ),
        isFalse,
      );
    });

    test('Parte 1 frente a Parte 2', () {
      final DiscoveryDedupController d = _lib(<String>[
        'Artista Uno - La Historia Parte 1.mp3',
      ]);
      expect(
        d.blocksCandidate(filename: 'Artista Uno - La Historia Parte 2.mp3'),
        isFalse,
      );
      expect(
        d.blocksCandidate(filename: 'Artista Uno - La Historia Parte 1.mp3'),
        isTrue,
      );
    });

    test('Amor frente a Amos (titulo corto: solo exacto)', () {
      final DiscoveryDedupController d = _lib(<String>['Artista Uno - Amor.mp3']);
      expect(d.blocksCandidate(filename: 'Artista Uno - Amos.mp3'), isFalse);
    });
  });

  test('16a1fc3: una nueva que solo coincide (difuso) consigo misma en '
      'DESCUBRE no se bloquea; si esta fuera si', () {
    final String inbox = 'C:${_sep}Musica${_sep}DESCUBRE';
    final DiscoveryDedupController d = DiscoveryDedupController();
    d.addLibraryPath('$inbox${_sep}Karol G - Bichotaa.mp3');
    expect(
      d.blocksOutsideInbox('$inbox${_sep}Karol G - Bichota.mp3', inbox: inbox),
      isFalse,
    );
    d.addLibraryPath(
      'C:${_sep}Musica${_sep}ReGenial${_sep}R${_sep}Karol G - Bichotaa.mp3',
    );
    expect(
      d.blocksOutsideInbox('$inbox${_sep}Karol G - Bichota.mp3', inbox: inbox),
      isTrue,
    );
  });
}
