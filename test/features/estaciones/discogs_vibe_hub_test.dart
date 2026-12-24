// LOOSE-2b: _classifyLoose conecta DiscogsArtistIndex (lazy) y el ID3
// artist/title. Todo en %TEMP%, sin red ni audio.
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:gatomix/core/gatomix_store.dart' show debugForgetTrackDnaMemory;
import 'package:gatomix/core/genre_stations.dart';
import 'package:gatomix/features/estaciones/discogs_artist_index.dart';
import 'package:gatomix/providers/session_provider.dart';
import 'package:gatomix/providers/vibe_hub_provider.dart';
import 'package:gatomix/services/id3_title_artist.dart';

final String _s = Platform.pathSeparator;

const String _legend =
    '#L\tmomento/Electrónica\tmomento/Pop\trock/Rock Clásico en Inglés'
    '\tochenteras/Disco\t\trock/Punk\trock/Heavy Metal\tmomento/HipHop'
    '\tmomento/R&B\tbaladas/Todas\tochenteras/Eurodance\ttropical/Salsa'
    '\trock/Rock Clásico Español\trock/Grunge\ttropical/Cumbia\ttropical/Todas'
    '\tmomento/Reggaetón\ttropical/Merengue\tbaladas/En Español'
    '\ttropical/Bachatas\ttropical/Vallenatos\tfiesta/Electro Fiesta & Guaracha';

DiscogsArtistIndex _miniIndex() {
  final String txt = <String>[
    '#GATOMIX-DISCOGS-CC0 v4',
    _legend,
    'A\tqqz discogs band\t5\t2005\t14\t0',
    'A\tqqz plain artist\t5\t2005\t11\t0',
    '',
  ].join('\n');
  return DiscogsArtistIndex.fromGzipBytes(
    Uint8List.fromList(gzip.encode(utf8.encode(txt))),
  );
}

List<int> _frame(String id, String text) {
  final List<int> data = <int>[0, ...latin1.encode(text)];
  final int n = data.length;
  return <int>[
    ...id.codeUnits,
    (n >> 24) & 0xFF,
    (n >> 16) & 0xFF,
    (n >> 8) & 0xFF,
    n & 0xFF,
    0,
    0,
    ...data,
  ];
}

/// MP3 falso con cabecera ID3v2.3 (TIT2 + TPE1) y relleno.
List<int> _tagged(String title, String artist) {
  final List<int> frames = <int>[
    ..._frame('TIT2', title),
    ..._frame('TPE1', artist),
    ...List<int>.filled(64, 0),
  ];
  final int n = frames.length;
  return <int>[
    0x49, 0x44, 0x33, 3, 0, 0,
    (n >> 21) & 0x7F, (n >> 14) & 0x7F, (n >> 7) & 0x7F, n & 0x7F,
    ...frames,
    ...List<int>.filled(256, 0x55),
  ];
}

void main() {
  late Directory tmp;
  late String root;
  late String mix;

  setUp(() {
    tmp = Directory.systemTemp.createTempSync('gmx_discogs_hub_');
    root = '${tmp.path}${_s}Music${_s}ReGenial';
    mix = '$root${_s}Varios';
    Directory('$root${_s}Salsa').createSync(recursive: true);
    Directory(mix).createSync(recursive: true);
    debugVibeRootOverride = root;
    debugTrackGenreIndexPath = '${tmp.path}${_s}idx.json';
    debugVibeHubStatePath = '${tmp.path}${_s}automix_state.json';
    debugStationSessionsPath = '${tmp.path}${_s}sessions.json';
    debugDownloadsDirOverride = () => '${tmp.path}${_s}Downloads';
    debugDiscogsIndexOverride = _miniIndex();
    debugDiscogsLoadAttempts = 0;
    debugForgetTrackDnaMemory();
  });

  tearDown(() {
    debugVibeRootOverride = null;
    debugTrackGenreIndexPath = null;
    debugVibeHubStatePath = null;
    debugStationSessionsPath = null;
    debugDownloadsDirOverride = null;
    debugDiscogsIndexOverride = null;
    debugDiscogsLoadAttempts = 0;
    try {
      tmp.deleteSync(recursive: true);
    } catch (_) {}
  });

  void write(String path, List<int> bytes) {
    File(path)
      ..createSync(recursive: true)
      ..writeAsBytesSync(bytes);
  }

  Future<VibeHubNotifier> hubOf() async {
    final ProviderContainer c = ProviderContainer();
    addTearDown(c.dispose);
    final VibeHubNotifier hub = c.read(vibeHubProvider.notifier);
    await hub.refresh();
    return hub;
  }

  bool has(List<String> l, String name) =>
      l.any((String p) => p.endsWith('$_s$name'));

  test('fixture ID3: TPE1 y TIT2 legibles', () async {
    final String p = '$mix${_s}check.mp3';
    write(p, _tagged('Some Song', 'Qqz Discogs Band'));
    final n = await loadId3TitleArtist(p);
    expect(n.artist, 'Qqz Discogs Band');
    expect(n.title, 'Some Song');
  });

  test('suelto con TPE1 en Discogs va a la estacion de Discogs', () async {
    write(
      '$mix${_s}zzqq track uno.mp3',
      _tagged('Some Song', 'Qqz Discogs Band'),
    );
    final VibeHubNotifier hub = await hubOf();
    final List<String> cumbia = await hub.stationTracksFor(
      'tropical',
      <String>['Cumbia'],
    );
    expect(has(cumbia, 'zzqq track uno.mp3'), isTrue, reason: '$cumbia');
  });

  test('suelto con artista en el nombre presente en Discogs', () async {
    write(
      '$mix${_s}Qqz Plain Artist - Whatever.mp3',
      List<int>.filled(300, 3),
    );
    final VibeHubNotifier hub = await hubOf();
    final List<String> salsa = await hub.stationTracksFor(
      'tropical',
      <String>['Salsa'],
    );
    expect(has(salsa, 'Qqz Plain Artist - Whatever.mp3'), isTrue,
        reason: '$salsa');
  });

  test('archivo chico o sin ID3 valido: sin fallo', () async {
    write('$mix${_s}zzqq tiny.mp3', List<int>.filled(40, 1));
    write('$mix${_s}zzqq truncated.mp3', <int>[0x49, 0x44, 0x33, 3, 0]);
    final VibeHubNotifier hub = await hubOf();
    final List<String> salsa = await hub.stationTracksFor(
      'tropical',
      <String>['Salsa'],
    );
    expect(has(salsa, 'zzqq tiny.mp3'), isFalse);
  });

  test('pista ya vigente en TrackGenreIndex conserva su resultado', () async {
    final String p = '$mix${_s}zzqq cached.mp3';
    write(p, _tagged('Some Song', 'Qqz Discogs Band'));
    final int mt = File(p).statSync().modified.millisecondsSinceEpoch;
    final TrackGenreIndex idx = TrackGenreIndex(debugTrackGenreIndexPath!);
    idx.put(p, mt, const TrackGenre('rock', 'Grunge', 2));
    await idx.write();
    final VibeHubNotifier hub = await hubOf();
    final List<String> grunge = await hub.stationTracksFor(
      'rock',
      <String>['Grunge'],
    );
    expect(has(grunge, 'zzqq cached.mp3'), isTrue, reason: '$grunge');
    expect(debugDiscogsLoadAttempts, 0);
  });

  test('sin sueltos nuevos no se intenta cargar el asset Discogs', () async {
    debugDiscogsIndexOverride = null;
    write('$root${_s}Salsa${_s}Salsa lib.mp3', List<int>.filled(64, 1));
    await hubOf();
    expect(debugDiscogsLoadAttempts, 0);
  });

  test('asset no disponible: degrada sin error y cuenta el intento', () async {
    debugDiscogsIndexOverride = null;
    write('$mix${_s}zzqq plain two.mp3', List<int>.filled(300, 2));
    final VibeHubNotifier hub = await hubOf();
    expect(debugDiscogsLoadAttempts, 1);
    // Segundo escaneo sin novedades: no reintenta.
    await hub.refresh();
    expect(debugDiscogsLoadAttempts, 1);
  });
}
