// LOOSE-2a: indice Discogs CC0 v4 (artista/titulo -> estacion) y consulta
// opcional en classifyTracks. Todo en %TEMP%, sin red ni audio.
import 'dart:convert' show Utf8Encoder;
import 'dart:io';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:gatomix/core/gatomix_store.dart' show debugForgetTrackDnaMemory;
import 'package:gatomix/core/genre_stations.dart';
import 'package:gatomix/features/estaciones/discogs_artist_index.dart';

const String _legend =
    '#L\tmomento/Electrónica\tmomento/Pop\trock/Rock Clásico en Inglés'
    '\tochenteras/Disco\t\trock/Punk\trock/Heavy Metal\tmomento/HipHop'
    '\tmomento/R&B\tbaladas/Todas\tochenteras/Eurodance\ttropical/Salsa'
    '\trock/Rock Clásico Español\trock/Grunge\ttropical/Cumbia\ttropical/Todas'
    '\tmomento/Reggaetón\ttropical/Merengue\tbaladas/En Español'
    '\ttropical/Bachatas\ttropical/Vallenatos\tfiesta/Electro Fiesta & Guaracha';

Uint8List _gz(List<String> lines) =>
    Uint8List.fromList(gzip.encode(utf8Lines(lines)));

List<int> utf8Lines(List<String> lines) =>
    const Utf8Encoder().convert('${lines.join('\n')}\n');

// Fixture ya normalizado como lo escribe el Lab (norm).
final Uint8List _fixture = _gz(<String>[
  '#GATOMIX-DISCOGS-CC0 v4',
  _legend,
  'A\tzz ninol\t4\t1988\t0\t0',
  'A\tzzalpha\t5\t1995\t1\t1',
  'T\tsong one\t1985\t11',
  'A\tzzbeta and co\t3\t0\t4\t1',
  'T\tpair hit\t2001\t2',
  'A\tzzgamma\t2\t2010\t4\t0',
  'A\tzzgrupo delta\t9\t1990\t14\t0',
]);

void main() {
  group('DiscogsArtistIndex (fixture)', () {
    late DiscogsArtistIndex idx;
    setUp(() => idx = DiscogsArtistIndex.fromGzipBytes(_fixture));

    test('conteos: artistas A y pares T', () {
      expect(idx.artistCount, 5);
      expect(idx.pairCount, 2);
    });

    test('etiqueta del artista; id 4 (sin mapeo) = null', () {
      final DiscogsHit? a = idx.lookup('Zzalpha');
      expect(a, isNotNull);
      expect(a!.label, 'momento/Pop');
      expect(a.minYear, 1995);
      expect(idx.lookup('zzgamma'), isNull);
      expect(idx.lookup('no existe'), isNull);
    });

    test('par A+T con etiqueta manda sobre A', () {
      final DiscogsHit? h = idx.lookup('zzalpha', title: 'Song One');
      expect(h!.label, 'tropical/Salsa');
      expect(h.minYear, 1985);
    });

    test('par T sin etiqueta cae a la etiqueta de A; sin A ni T = null', () {
      expect(idx.lookup('zzalpha', title: 'otra')!.label, 'momento/Pop');
      expect(
        idx.lookup('zzbeta and co', title: 'pair hit')!.label,
        'rock/Rock Clásico en Inglés',
      );
      expect(idx.lookup('zzbeta and co'), isNull);
    });

    test('anio vacio = null', () {
      expect(idx.lookup('zzbeta & co', title: 'pair hit')!.minYear, 2001);
    });

    test('normalizacion Lab: & -> and, tildes, puntuacion', () {
      expect(DiscogsArtistIndex.normalize('Bêta & Co.'), 'beta and co');
      expect(DiscogsArtistIndex.normalize('  NiÑo   Ñandú '), 'nino nandu');
      expect(
        idx.lookup('ZZbeta & Co', title: 'pair hit')!.label,
        'rock/Rock Clásico en Inglés',
      );
      expect(idx.lookup('Zz niñol')!.label, 'momento/Electrónica');
      expect(idx.lookup('Zz niñol')!.minYear, 1988);
    });

    test('alias: Grupo X sin coincidencia reintenta sin grupo', () {
      expect(idx.lookup('Grupo Zzalpha')!.label, 'momento/Pop');
      expect(idx.lookup('grupo zzgamma'), isNull);
      expect(idx.lookup('Grupo Zzdelta'), isNull);
    });

    test('cabecera desconocida falla', () {
      expect(
        () => DiscogsArtistIndex.fromGzipBytes(
          _gz(<String>['#OTRO', 'A\tx\t1\t0\t1\t0']),
        ),
        throwsFormatException,
      );
    });
  });

  test('asset real: 330492 artistas, 84449 pares, orden y tiempos', () {
    final Uint8List bytes = File(
      'assets/data/gatomix_discogs_cc0.txt.gz',
    ).readAsBytesSync();
    expect(bytes.length, 3803139);
    final Stopwatch sw = Stopwatch()..start();
    final DiscogsArtistIndex idx = DiscogsArtistIndex.fromGzipBytes(bytes);
    final int loadMs = sw.elapsedMilliseconds;
    expect(idx.artistCount, 330492);
    expect(idx.pairCount, 84449);
    expect(idx.debugArtistsSorted, isTrue);
    expect(idx.lookup('marc anthony'), isNotNull);
    expect(idx.lookup('grupo niche'), isNotNull);
    final List<String> names = <String>[
      'marc anthony',
      'grupo niche',
      'the beatles',
      'gocho',
      'zz no existe',
    ];
    sw.reset();
    const int reps = 2000;
    for (int i = 0; i < reps; i++) {
      idx.lookup(names[i % names.length], title: 'vivir mi vida');
    }
    final double usPer = sw.elapsedMicroseconds / reps;
    // ignore: avoid_print
    print(
      'LOOSE-2a asset real: carga $loadMs ms, lookup '
      '${usPer.toStringAsFixed(1)} us/consulta',
    );
    expect(loadMs, lessThan(20000));
  });

  group('classifyTracks + discogsLookup', () {
    late Directory tmp;
    late String root;
    final String s = Platform.pathSeparator;

    setUp(() {
      tmp = Directory.systemTemp.createTempSync('gmx_discogs_');
      root = '${tmp.path}${s}Music';
      debugForgetTrackDnaMemory();
    });
    tearDown(() {
      try {
        tmp.deleteSync(recursive: true);
      } catch (_) {}
    });

    String f(String name) {
      final String p = '$root$s$name';
      File(p)
        ..createSync(recursive: true)
        ..writeAsBytesSync(List<int>.filled(64, 1));
      return p;
    }

    Map<String, String> flatten(TrackGenreBuckets b) => <String, String>{
      for (final MapEntry<String, Map<String, List<String>>> st
          in b.byStation.entries)
        for (final MapEntry<String, List<String>> sub in st.value.entries)
          for (final String p in sub.value)
            p.split(s).last: '${st.key}/${sub.key}',
      for (final String p in b.unknown) p.split(s).last: 'unknown',
    };

    Future<Map<String, String>> run(
      List<String> paths,
      String idxName, {
      DiscogsLookupFn? lookup,
      String? Function(String path)? artistOf,
      String? Function(String path)? titleOf,
    }) async {
      final TrackGenreBuckets b = await classifyTracks(
        paths,
        root: root,
        index: TrackGenreIndex('${tmp.path}$s$idxName'),
        mtimeOf: (String p) async => 1,
        tagsOf: (String p) => null,
        discogsLookup: lookup,
        id3ArtistOf: artistOf,
        id3TitleOf: titleOf,
      );
      return flatten(b);
    }

    DiscogsHit? fake(String artist, {String? title}) {
      final String a = artist.toLowerCase();
      if (a.contains('qqz')) {
        if (title != null && title.toLowerCase().contains('pair')) {
          return (label: 'rock/Grunge', minYear: 1992);
        }
        return (label: 'tropical/Cumbia', minYear: 2005);
      }
      if (a.contains('marc anthony')) {
        return (label: 'rock/Grunge', minYear: null);
      }
      if (a.contains('badlabel')) {
        return (label: 'nada/Nada', minYear: null);
      }
      return null;
    }

    test('sin discogsLookup: identico a la llamada de hoy', () async {
      final List<String> paths = <String>[
        f('Marc Anthony - Vivir Mi Vida.mp3'),
        f('Qqz Artist - Something.mp3'),
        f('zzqq unknown thing.mp3'),
        f('Badlabel Guy - Tune (1985).mp3'),
      ];
      final Map<String, String> base = await run(paths, 'a.json');
      final Map<String, String> withNull = await run(
        paths,
        'b.json',
        artistOf: (String p) => 'Qqz Artist',
      );
      expect(withNull, base);
      expect(base['Qqz Artist - Something.mp3'], 'unknown');
      expect(base['Badlabel Guy - Tune (1985).mp3'], 'ochenteras/Pop');
    });

    test('Discogs decide tras el lexico de artistas y antes del resto',
        () async {
      final List<String> paths = <String>[
        f('Marc Anthony - Vivir Mi Vida.mp3'),
        f('Qqz Artist - Something.mp3'),
        f('Qqz Artist - Pair Song.mp3'),
        f('Qqz Year - Tune (1985).mp3'),
        f('Badlabel Guy - Tune.mp3'),
        f('zzqq unknown thing.mp3'),
      ];
      final Map<String, String> r = await run(paths, 'c.json', lookup: fake);
      // Lexico de artistas existente manda.
      expect(r['Marc Anthony - Vivir Mi Vida.mp3'], 'tropical/Salsa');
      // Sin lexico: Discogs por segmento de artista del nombre.
      expect(r['Qqz Artist - Something.mp3'], 'tropical/Cumbia');
      // Par artista+titulo manda.
      expect(r['Qqz Artist - Pair Song.mp3'], 'rock/Grunge');
      // Antes de la regla generica de anio (1985 -> ochenteras/Pop).
      expect(r['Qqz Year - Tune (1985).mp3'], 'tropical/Cumbia');
      // Etiqueta fuera del catalogo: se ignora.
      expect(r['Badlabel Guy - Tune.mp3'], 'unknown');
      expect(r['zzqq unknown thing.mp3'], 'unknown');
    });

    test('palabra clave de genero manda sobre Discogs', () async {
      final List<String> paths = <String>[f('Qqz Artist - Salsa Night.mp3')];
      final Map<String, String> base = await run(paths, 'e.json');
      final Map<String, String> r = await run(paths, 'f.json', lookup: fake);
      expect(base['Qqz Artist - Salsa Night.mp3'], 'tropical/Salsa');
      // Discogs diria tropical/Cumbia: la palabra clave salsa se conserva.
      expect(r['Qqz Artist - Salsa Night.mp3'], 'tropical/Salsa');
    });

    test('id3ArtistOf / id3TitleOf tienen prioridad sobre el nombre', () async {
      final List<String> paths = <String>[f('zzqq plain name.mp3')];
      final Map<String, String> r = await run(
        paths,
        'd.json',
        lookup: fake,
        artistOf: (String p) => 'Qqz Artist',
        titleOf: (String p) => 'Pair Song',
      );
      expect(r['zzqq plain name.mp3'], 'rock/Grunge');
    });
  });
}
