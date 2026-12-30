// #19 RADIO-COVER-ART-MISMATCH: la foto de artista de Radio corresponde al
// artista pedido (sin aceptar otro artista de Deezer), la cache vieja con otro
// nombre no vale y una respuesta lenta de la pista anterior no pinta sobre la
// pista actual. 100 % en %TEMP%, sin red real ni ReGenial.
import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:gatomix/core/net/artist_info.dart';
import 'package:gatomix/features/dj/modes/radio/ui/radio_cover.dart';
import 'package:http/http.dart' as http;

// PNG 1x1 valido.
final List<int> _png = base64Decode(
  'iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAYAAAAfFcSJAAAADUlEQVR42mNkYPhDQPwCBGq4BQAAAABJRU5ErkJggg==',
);

http.Response _json(Object body) => http.Response(jsonEncode(body), 200);

Map<String, Object> _artist(String name, String pic) => <String, Object>{
  'name': name,
  'nb_fan': 10,
  'picture_medium': pic,
};

void main() {
  late Directory tmp;
  late List<Uri> calls;
  final String sep = Platform.pathSeparator;

  setUp(() {
    tmp = Directory.systemTemp.createTempSync('gmx_cover_19_');
    debugArtistCacheDir = '${tmp.path}${sep}artists';
    debugResetArtistInfoMemory();
    calls = <Uri>[];
  });

  tearDown(() {
    debugArtistHttpGet = null;
    debugArtistCacheDir = null;
    debugResetArtistInfoMemory();
    try {
      tmp.deleteSync(recursive: true);
    } catch (_) {}
  });

  List<String> cacheFiles() {
    final Directory d = Directory(debugArtistCacheDir!);
    if (!d.existsSync()) return <String>[];
    return <String>[
      for (final FileSystemEntity e in d.listSync()) e.path.split(sep).last,
    ]..sort();
  }

  Future<http.Response> reply(Uri u, List<Object> deezer) async {
    calls.add(u);
    if (u.host == 'api.deezer.com') {
      return _json(<String, Object>{'data': deezer});
    }
    if (u.host.contains('wikipedia')) return http.Response('', 404);
    return http.Response.bytes(_png, 200);
  }

  test('#19A resultado online de otro artista (Maelo Ruiz para Yiyo Sarante) '
      'se rechaza y no se cachea', () async {
    debugArtistHttpGet = (Uri u) => reply(u, <Object>[
      _artist('Maelo Ruiz', 'https://img.test/maelo.jpg'),
    ]);
    final ArtistInfo? info = await loadArtistInfo('Yiyo Sarante');
    expect(info, isNull);
    expect(
      calls.where((Uri u) => u.host == 'img.test'),
      isEmpty,
      reason: 'no se descarga la foto de otro artista',
    );
    expect(cacheFiles(), isEmpty);
  });

  test('#19A2 cache vieja guardada con otro artista no se usa', () async {
    final Directory d = Directory(debugArtistCacheDir!)
      ..createSync(recursive: true);
    File('${d.path}${sep}yiyo_sarante.jpg').writeAsBytesSync(_png);
    File('${d.path}${sep}yiyo_sarante.json').writeAsStringSync(
      jsonEncode(<String, Object>{
        'name': 'Maelo Ruiz',
        'photoPath': '${d.path}${sep}yiyo_sarante.jpg',
        'fans': 1,
        'bio': '',
      }),
    );
    debugArtistHttpGet = (Uri u) => reply(u, <Object>[
      _artist('Maelo Ruiz', 'https://img.test/maelo.jpg'),
      _artist('Yiyo Sarante', 'https://img.test/yiyo.jpg'),
    ]);
    final ArtistInfo? info = await loadArtistInfo('Yiyo Sarante');
    expect(calls.any((Uri u) => u.host == 'api.deezer.com'), isTrue);
    expect(info?.name, 'Yiyo Sarante');
    expect(calls.where((Uri u) => u.path == '/yiyo.jpg'), hasLength(1));
    expect(calls.where((Uri u) => u.path == '/maelo.jpg'), isEmpty);
  });

  test('#19C artista que coincide con tildes/mayusculas se acepta y cachea '
      'bajo clave propia', () async {
    debugArtistHttpGet = (Uri u) => reply(u, <Object>[
      _artist('Maelo Ruiz', 'https://img.test/maelo.jpg'),
      _artist('Yiyo Sarante', 'https://img.test/yiyo.jpg'),
    ]);
    final ArtistInfo? info = await loadArtistInfo('  YIYÓ   sarante ');
    expect(info, isNotNull);
    expect(info!.name, 'Yiyo Sarante');
    expect(info.photoPath, endsWith('yiyó_sarante.jpg'));
    expect(calls.where((Uri u) => u.path == '/maelo.jpg'), isEmpty);
    expect(cacheFiles(), <String>['yiyó_sarante.jpg', 'yiyó_sarante.json']);
    final Map<String, dynamic> meta =
        jsonDecode(
              File('${debugArtistCacheDir!}${sep}yiyó_sarante.json')
                  .readAsStringSync(),
            )
            as Map<String, dynamic>;
    expect(meta['name'], 'Yiyo Sarante');
    expect(normalizeArtistName('YIYÓ  Sarante'), 'yiyo sarante');
  });

  testWidgets('#19B respuesta lenta de la pista anterior no pisa la portada '
      'de la pista actual', (WidgetTester t) async {
    final Completer<void> slowMaelo = Completer<void>();
    debugArtistHttpGet = (Uri u) async {
      if (u.host == 'api.deezer.com' &&
          u.queryParameters['q'] == 'Maelo Ruiz') {
        calls.add(u);
        await slowMaelo.future;
        return _json(<String, Object>{
          'data': <Object>[_artist('Maelo Ruiz', 'https://img.test/maelo.jpg')],
        });
      }
      return reply(u, <Object>[
        _artist('Yiyo Sarante', 'https://img.test/yiyo.jpg'),
      ]);
    };

    Future<void> show(String artist) => t.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: SizedBox(
            width: 200,
            height: 200,
            child: RadioCover(artist: artist),
          ),
        ),
      ),
    );
    List<String> shown() => <String>[
      for (final Image img in t.widgetList<Image>(find.byType(Image)))
        if (img.image is FileImage) (img.image as FileImage).file.path,
    ];
    Future<void> settle() async {
      for (int i = 0; i < 15; i++) {
        await t.runAsync(
          () => Future<void>.delayed(const Duration(milliseconds: 20)),
        );
        await t.pump();
      }
    }

    await show('Maelo Ruiz');
    await t.pump();
    // Cambia de pista antes de que responda la anterior.
    await show('Yiyo Sarante');
    await settle();
    expect(shown(), hasLength(1));
    expect(shown().single, endsWith('yiyo_sarante.jpg'));

    // Llega tarde la respuesta de la pista anterior.
    slowMaelo.complete();
    await settle();
    expect(shown(), hasLength(1));
    expect(shown().single, endsWith('yiyo_sarante.jpg'));
    expect(t.takeException(), isNull);
  });

  testWidgets('#19B2 mientras carga la pista nueva no queda la foto anterior', (
    WidgetTester t,
  ) async {
    final Completer<void> slowYiyo = Completer<void>();
    debugArtistHttpGet = (Uri u) async {
      if (u.host == 'api.deezer.com' &&
          u.queryParameters['q'] == 'Yiyo Sarante') {
        calls.add(u);
        await slowYiyo.future;
        return _json(<String, Object>{'data': <Object>[]});
      }
      return reply(u, <Object>[
        _artist('Maelo Ruiz', 'https://img.test/maelo.jpg'),
      ]);
    };
    Future<void> show(String artist) => t.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: SizedBox(
            width: 200,
            height: 200,
            child: RadioCover(artist: artist),
          ),
        ),
      ),
    );
    int photos() => t
        .widgetList<Image>(find.byType(Image))
        .where((Image img) => img.image is FileImage)
        .length;
    Future<void> settle(int n) async {
      for (int i = 0; i < n; i++) {
        await t.runAsync(
          () => Future<void>.delayed(const Duration(milliseconds: 20)),
        );
        await t.pump();
      }
    }

    await show('Maelo Ruiz');
    for (int i = 0; i < 20 && photos() == 0; i++) {
      await settle(1);
    }
    expect(photos(), 1);
    await show('Yiyo Sarante');
    await t.pump();
    expect(photos(), 0, reason: 'la foto de Maelo no debe seguir en Yiyo');
    slowYiyo.complete();
    await settle(10);
    expect(photos(), 0);
    expect(find.byIcon(Icons.music_note), findsOneWidget);
  });
}
