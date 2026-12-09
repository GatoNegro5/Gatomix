import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:gatomix/core/discovery_dedup_controller.dart';

// 3.2.58 (Gabriel 2026-12-09): el curador nunca baja una cancion que ya esta
// en Musica ni una de la lista negra. SI puede bajar otra VERSION de la misma
// cancion (en vivo, acustico, remix, version, cover) y el mismo titulo de OTRO
// artista. Mismo titulo y mismo artista sin marca de version = repetida.

final String _sep = Platform.pathSeparator;

DiscoveryDedupController _lib(List<String> names) {
  final DiscoveryDedupController d = DiscoveryDedupController();
  for (final String n in names) {
    d.addLibraryPath('C:${_sep}Musica${_sep}ReGenial${_sep}Rock$_sep$n');
  }
  return d;
}

void main() {
  final DiscoveryDedupController d = _lib(<String>[
    'Soda Stereo - De Musica Ligera.mp3',
    'Karol G - Bichota.mp3',
  ]);

  group('otra version de la misma cancion SI se puede bajar', () {
    for (final String name in <String>[
      'Soda Stereo - De Música Ligera (Live).mp3',
      'Soda Stereo - De Música Ligera (En Vivo).mp3',
      'Soda Stereo - De Musica Ligera (Official Live Video).mp3',
      'Soda Stereo - De Musica Ligera - En Vivo en River.mp3',
      'Soda Stereo - De Musica Ligera (Acústico).mp3',
      'Soda Stereo - De Musica Ligera (Acoustic Version).mp3',
      'Soda Stereo - De Musica Ligera (Remix).mp3',
      'Soda Stereo - De Musica Ligera (Versión 2007).mp3',
      'Soda Stereo - De Musica Ligera (Cover).mp3',
      'Karol G - Bichota [Live at Coachella].mp3',
    ]) {
      test(name, () {
        expect(d.blocksCandidate(filename: name), isFalse);
      });
    }
  });

  group('mismo titulo de OTRO artista SI se puede bajar', () {
    for (final String name in <String>[
      'Gustavo Cerati - De Musica Ligera.mp3',
      'Bichota - Rosalia.mp3',
      'Maluma, J Balvin - Bichota.mp3',
    ]) {
      test(name, () {
        expect(d.blocksCandidate(filename: name), isFalse);
      });
    }
  });

  group('mismo titulo y mismo artista sin marca de version es repetida', () {
    for (final String name in <String>[
      'Soda Stereo - De Musica Ligera.mp3',
      'Soda Stereo - De Música Ligera (Official Video).mp3',
      'Soda Stereo - De Musica Ligera (Official Version).mp3',
      'Soda Stereo ft. Alguien - De Musica Ligera (Lyric Video) #hd.mp3',
      'De Musica Ligera - Soda Stereo.mp3',
      'Karol G - BICHOTA (Video Oficial).mp3',
    ]) {
      test(name, () {
        expect(d.blocksCandidate(filename: name), isTrue);
      });
    }
  });

  test('si la biblioteca tiene la version en vivo, la de estudio es otra', () {
    final DiscoveryDedupController live = _lib(<String>[
      'Soda Stereo - De Musica Ligera (En Vivo).mp3',
    ]);
    expect(
      live.blocksCandidate(filename: 'Soda Stereo - De Musica Ligera.mp3'),
      isFalse,
    );
    expect(
      live.blocksCandidate(
        filename: 'Soda Stereo - De Musica Ligera (Live).mp3',
      ),
      isFalse,
      reason: 'otro marcador de la misma idea no es el mismo archivo',
    );
  });

  test('lista negra: huella descartada y id eliminado se bloquean', () async {
    final DiscoveryDedupController b = DiscoveryDedupController();
    await b.discard(
      artist: 'Los Prisioneros',
      title: 'Estoy Pagando Mi Error',
      id: 'abc123XYZ_9',
    );
    expect(
      b.blocksCandidate(
        filename: 'Los Prisioneros - Estoy Pagando Mi Error (Official Video)',
      ),
      isTrue,
    );
    expect(b.isDiscardedId('https://youtu.be/abc123XYZ_9'), isTrue);
    expect(
      b.blocksCandidate(filename: 'Otro Artista - Otra Cancion.mp3'),
      isFalse,
    );
  });
}
