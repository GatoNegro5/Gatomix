import 'dart:convert';
import 'dart:io';

import 'package:gatomix/core/discovery_dedup_controller.dart';
import 'package:gatomix/core/radio_listen.dart';
import 'package:gatomix/core/radio_one_click.dart';
import 'package:gatomix/providers/curator_provider.dart';
import 'package:gatomix/providers/session_provider.dart';
import 'package:flutter_test/flutter_test.dart';

/// 3.2.44: revisar DESCUBRE (Eliminar definitivo + lista negra), el
/// anti-duplicados contra toda la carpeta de Musica y a donde vuelve el
/// aviso de "seguir escuchando". Todo en carpetas temporales: nunca la
/// biblioteca real.
final String _s = Platform.pathSeparator;

void _touch(String path) {
  final File f = File(path);
  f.parent.createSync(recursive: true);
  f.writeAsBytesSync(<int>[1, 2, 3]);
}

StartupResumeRoute _route(
  String mode, {
  String source = 'genero',
  String tab = kListenTabGenres,
  bool station = false,
  bool live = false,
  bool folder = false,
}) => startupResumeRoute(
  mode: mode,
  source: source,
  tab: tab,
  stationHasTrack: station,
  liveHasTrack: live,
  folderHasTrack: folder,
);

void main() {
  late Directory tmp;

  setUp(() {
    tmp = Directory.systemTemp.createTempSync('gmx_descubre_3244_');
  });

  tearDown(() {
    debugVibeRootOverride = null;
    debugDiscoveryMusicRoot = null;
    debugDiscoveryDiscardPath = null;
    debugRadioFallbackRoot = null;
    try {
      tmp.deleteSync(recursive: true);
    } catch (_) {}
  });

  group('seguir escuchando vuelve al mismo modo', () {
    test('Automix por genero sigue en Automix (no en Radio)', () {
      expect(
        _route('automix', station: true, live: true),
        StartupResumeRoute.automixStation,
      );
    });
    test('Automix por carpeta sigue con lo que guardo Live DJ', () {
      expect(
        _route('automix', source: 'carpeta', station: true, live: true),
        StartupResumeRoute.automixLive,
      );
    });
    test('Fiesta sigue en Fiesta', () {
      expect(_route('fiesta', live: true), StartupResumeRoute.fiesta);
      expect(_route('fiesta', station: true), StartupResumeRoute.fiesta);
    });
    test('Radio vuelve a su pestana', () {
      expect(_route('radio', station: true), StartupResumeRoute.radioGenres);
      expect(
        _route('radio', tab: kListenTabFolders, station: true, folder: true),
        StartupResumeRoute.folders,
      );
    });
    test('solo cae a Radio si no queda nada que seguir', () {
      expect(_route('automix'), StartupResumeRoute.radioFallback);
      expect(
        _route('automix', source: 'carpeta', station: true),
        StartupResumeRoute.radioFallback,
      );
      expect(_route('fiesta'), StartupResumeRoute.radioFallback);
      expect(_route('radio'), StartupResumeRoute.radioFallback);
    });
  });

  test('Eliminar en DESCUBRE: borrado definitivo, sin Cuarentena, y lista '
      'negra con id', () async {
    final String descubre = '${tmp.path}${_s}DESCUBRE';
    final String song = '$descubre${_s}Daft Punk - Something About Us.mp3';
    _touch(song);
    final String json = '${tmp.path}${_s}discards.json';
    final DiscoveryDedupController d = DiscoveryDedupController(
      discardPath: json,
    );
    int skips = 0;
    final bool ok = await radioDiscardTrack(
      tempPath: song,
      title: 'Daft Punk - Something About Us',
      dedup: d,
      skip: () async => skips++,
      id: 'https://www.youtube.com/watch?v=sOS9aOIXPEk',
      retryEvery: const Duration(milliseconds: 10),
    );
    expect(ok, isTrue);
    expect(skips, 1);
    expect(File(song).existsSync(), isFalse);
    // Nada de basura: ni Cuarentena ni copia de respaldo.
    final List<String> left = <String>[
      for (final FileSystemEntity e in tmp.listSync(recursive: true))
        if (e is File) e.path,
    ];
    expect(left, <String>[json]);
    expect(
      left.any((String p) => p.toLowerCase().contains('cuarentena')),
      isFalse,
    );
    // Lista negra persistente: huella normalizada + id de video.
    final Map<String, Object?> raw =
        jsonDecode(File(json).readAsStringSync()) as Map<String, Object?>;
    expect(raw['ids'], <String>['sOS9aOIXPEk']);
    expect((raw['discarded'] as List<Object?>).isNotEmpty, isTrue);
    // Al reabrir la app sigue bloqueada (por titulo y por id).
    final DiscoveryDedupController again = DiscoveryDedupController(
      discardPath: json,
    );
    await again.loadDiscards();
    expect(again.isDiscardedId('sOS9aOIXPEk'), isTrue);
    expect(again.isDiscardedId('https://youtu.be/sOS9aOIXPEk'), isTrue);
    expect(again.isDiscardedId('otroVideo01'), isFalse);
    expect(
      again.blocksCandidate(artist: 'Daft Punk', title: 'Something About Us'),
      isTrue,
    );
  });

  test('discoveryIdKey saca el id de la URL', () {
    expect(
      discoveryIdKey('https://www.youtube.com/watch?v=sOS9aOIXPEk&t=3'),
      'sOS9aOIXPEk',
    );
    expect(discoveryIdKey('https://youtu.be/sOS9aOIXPEk'), 'sOS9aOIXPEk');
    expect(discoveryIdKey('  sOS9aOIXPEk '), 'sOS9aOIXPEk');
    expect(discoveryIdKey(''), '');
  });

  test(
    'el curador no baja lo que ya hay en Musica (ReGenial incluido)',
    () async {
      final String music = '${tmp.path}${_s}Music';
      final String regenial = '$music${_s}ReGenial';
      _touch('$regenial${_s}80s Ingles${_s}a-ha - Take On Me.mp3');
      _touch('$music${_s}Sueltas${_s}Soda Stereo - De Musica Ligera.mp3');
      debugVibeRootOverride = regenial;
      debugDiscoveryMusicRoot = music;
      debugRadioFallbackRoot = '${tmp.path}${_s}Descargas';
      final DiscoveryDedupController d = DiscoveryDedupController();
      await ensureDiscoveryLibrary(d);
      expect(d.libraryReady, isTrue);
      expect(d.blocksCandidate(artist: 'a-ha', title: 'Take On Me'), isTrue);
      // Fuera de ReGenial tambien cuenta (toda la carpeta de Musica).
      expect(
        d.blocksCandidate(artist: 'Soda Stereo', title: 'De Musica Ligera'),
        isTrue,
      );
      expect(
        d.blocksCandidate(artist: 'Daft Punk', title: 'Digital Love'),
        isFalse,
      );
    },
  );

  test('sin ruta de pruebas y biblioteca en %TEMP%: nunca la Musica real', () {
    debugVibeRootOverride = '${tmp.path}${_s}ReGenial';
    expect(discoveryMusicRoot(), isNull);
  });

  test('cableado: rechazar y descartar pasan el id a la lista negra', () {
    final String src = File(
      'lib${_s}providers${_s}curator_provider.dart',
    ).readAsStringSync();
    expect(src.contains('...dedup.discardedIds'), isTrue);
    expect(RegExp(r'id: e\.id').allMatches(src).length >= 2, isTrue);
    final String ui = File(
      'lib${_s}ui${_s}curator_inbox_dialog.dart',
    ).readAsStringSync();
    expect(ui.contains('confirmDescubreDelete'), isTrue);
    expect(ui.contains('Cuarentena'), isTrue);
  });
}
