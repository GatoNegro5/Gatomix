// EDITION-WIRE-YT: compuerta de edicion de las descargas/busquedas de YouTube.
// MethodChannel falso en ytNewPipeChannel: ninguna prueba usa red ni disco externo.
import 'dart:io';

import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:gatomix/core/edition/app_edition.dart';
import 'package:gatomix/ui/workspaces/yt_workspace.dart';

/// Devuelve el cuerpo (desde su "{" de apertura) de la funcion cuya firma
/// contiene [signature], por conteo de llaves.
String _functionBody(String src, String signature) {
  final int at = src.indexOf(signature);
  if (at < 0) {
    throw StateError('No se encontro la firma: $signature');
  }
  // El cuerpo abre en el primer '{' con parentesis balanceados (salta '{'
  // de parametros con nombre, como en ytNewPipeDownload({...})).
  int open = -1;
  int parens = 0;
  for (int i = at + signature.length; i < src.length; i++) {
    final String c = src[i];
    if (c == '(') parens++;
    if (c == ')') parens--;
    if (c == '{' && parens == 0) {
      open = i;
      break;
    }
  }
  if (open < 0) {
    throw StateError('Sin cuerpo para la firma');
  }
  int depth = 0;
  for (int i = open; i < src.length; i++) {
    final String c = src[i];
    if (c == '{') depth++;
    if (c == '}') {
      depth--;
      if (depth == 0) return src.substring(open, i + 1);
    }
  }
  throw StateError('Cuerpo sin cerrar: $signature');
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  int calls = 0;

  setUp(() {
    calls = 0;
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(ytNewPipeChannel, (MethodCall call) async {
          calls++;
          return null;
        });
  });

  tearDown(() {
    debugYtEdition = null;
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(ytNewPipeChannel, null);
  });

  test(
    'caso 1: sin override la edicion actual es personal y YouTube permitido',
    () {
      expect(debugYtEdition, isNull);
      expect(AppEdition.current.isPersonal, isTrue);
      expect(ytDownloadsAllowed(), isTrue);
    },
  );

  test('caso 2: store bloquea NewPipe sin invocar el MethodChannel', () async {
    debugYtEdition = AppEdition.store;
    expect(ytDownloadsAllowed(), isFalse);
    await expectLater(
      ytNewPipeAudioUrl('abc'),
      throwsA(isA<UnsupportedError>()),
    );
    await expectLater(
      ytNewPipeDownload(videoId: 'abc', destPath: 'x.m4a'),
      throwsA(isA<UnsupportedError>()),
    );
    expect(calls, 0, reason: 'store no invoca gatomix/newpipe');
  });

  test('caso 3: personal permite YouTube', () {
    debugYtEdition = AppEdition.personal;
    expect(ytDownloadsAllowed(), isTrue);
  });

  test('caso 4: fuente con la compuerta en los 7 puntos de entrada', () {
    final String src = File(
      'lib/ui/workspaces/yt_workspace.dart',
    ).readAsStringSync();

    const Map<String, String> points = <String, String>{
      'ytNewPipeAudioUrl': 'Future<String> ytNewPipeAudioUrl(String videoId)',
      'ytNewPipeDownload': 'Future<void> ytNewPipeDownload',
      '_resolveBinary': 'Future<String> _resolveBinary(String name)',
      '_handleInput': 'Future<void> _handleInput(String input)',
      '_executeSearch': 'Future<void> _executeSearch(String query)',
      '_togglePreview': 'Future<void> _togglePreview(String videoId)',
      '_executeDirectDownload':
          'Future<void> _executeDirectDownload(String targetUrl)',
    };
    int inBodies = 0;
    points.forEach((String name, String signature) {
      final String body = _functionBody(src, signature);
      final int n = 'ytDownloadsAllowed()'.allMatches(body).length;
      expect(n, greaterThanOrEqualTo(1), reason: 'sin compuerta en $name');
      inBodies += n;
    });

    // _resolveBinary: la compuerta va dentro de if (name == 'yt-dlp').
    final String resolve = _functionBody(
      src,
      'Future<String> _resolveBinary(String name)',
    );
    expect(
      resolve.indexOf("if (name == 'yt-dlp')"),
      lessThan(resolve.indexOf('ytDownloadsAllowed()')),
    );
    expect(
      resolve.indexOf('ytDownloadsAllowed()'),
      lessThan(resolve.indexOf('downloadFileRobust(')),
    );

    // Total de usos, sin contar la definicion bool ytDownloadsAllowed() =>.
    final int total = 'ytDownloadsAllowed()'.allMatches(src).length;
    final int definitions = 'bool ytDownloadsAllowed()'.allMatches(src).length;
    expect(definitions, 1);
    expect(total - definitions, greaterThanOrEqualTo(7));
    expect(inBodies, total - definitions);
  });
}
