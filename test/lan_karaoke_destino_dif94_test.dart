// DIF-94 (Gabriel 2026-12-10): los karaoke _K (audio o letra) no viajan a un
// telefono (Android/iPhone) por LAN Sync; entre computadoras si. La regla la
// decide la plataforma del DESTINO. Las letras normales .lrc viajan a todos.
// La cola PUSH es la real (lanPushQueue, la que usa _executeTransferJob).
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:gatomix/core/lan_sync_plan.dart';
import 'package:gatomix/ui/workspaces/lan_sync_workspace.dart'
    show lanPushQueue;

final String _s = Platform.pathSeparator;

void main() {
  group('regla por destino', () {
    test('PUSH a telefono: sin _K; a escritorio: con _K', () {
      for (final String phone in <String>['android', 'ios']) {
        expect(
          lanKaraokeAllowed(push: true, localOs: 'windows', peerOs: phone),
          isFalse,
          reason: 'laptop -> $phone',
        );
      }
      for (final String desk in <String>['windows', 'macos', 'linux']) {
        expect(
          lanKaraokeAllowed(push: true, localOs: 'android', peerOs: desk),
          isTrue,
          reason: 'telefono -> $desk (destino escritorio)',
        );
      }
    });

    test('PUSH a remoto desconocido (manual): sin _K por si es telefono', () {
      expect(
        lanKaraokeAllowed(push: true, localOs: 'windows', peerOs: null),
        isFalse,
      );
    });

    test('PULL: decide este equipo (el que recibe)', () {
      expect(
        lanKaraokeAllowed(push: false, localOs: 'android', peerOs: 'windows'),
        isFalse,
      );
      expect(
        lanKaraokeAllowed(push: false, localOs: 'ios', peerOs: 'macos'),
        isFalse,
      );
      expect(
        lanKaraokeAllowed(push: false, localOs: 'windows', peerOs: 'android'),
        isTrue,
      );
      expect(
        lanKaraokeAllowed(push: false, localOs: 'macos', peerOs: 'ios'),
        isTrue,
      );
    });

    test('plataforma del remoto desde /api/whoami (nuevo y viejo)', () {
      expect(
        lanPeerOsFromWhoami(<String, Object?>{
          'name': 'ANDROID - Pixel',
          'os': 'android',
        }),
        'android',
      );
      // App vieja: solo el nombre "SO - equipo".
      expect(
        lanPeerOsFromWhoami(<String, Object?>{'name': 'IOS - iPhone'}),
        'ios',
      );
      expect(
        lanPeerOsFromWhoami(<String, Object?>{'name': 'WINDOWS - LAPTOP'}),
        'windows',
      );
      expect(
        lanPeerOsFromWhoami(<String, Object?>{'name': 'Dispositivo Manual'}),
        isNull,
      );
      expect(lanPeerOsFromWhoami(null), isNull);
    });

    test('lanIsKaraokeFile: _K.mp3, _K.lrc, _K.txt; no la letra normal', () {
      expect(lanIsKaraokeFile('Tema_K.mp3'), isTrue);
      expect(lanIsKaraokeFile('Tema_K.lrc'), isTrue);
      expect(lanIsKaraokeFile(r'C:\M\tema_k.TXT'), isTrue);
      expect(lanIsKaraokeFile('Tema.lrc'), isFalse);
      expect(lanIsKaraokeFile('Tema.mp3'), isFalse);
      expect(lanIsKaraokeFile('Tema_K.mp3.part'), isFalse);
    });
  });

  group('cola PUSH real', () {
    late Directory tmp;
    late String dir;
    setUp(() {
      tmp = Directory.systemTemp.createTempSync('gmx_dif94_');
      dir = '${tmp.path}${_s}Salsa';
      Directory(dir).createSync();
      for (final String n in <String>[
        'Tema.mp3',
        'Tema.lrc',
        'Tema_K.mp3',
        'Tema_K.lrc',
      ]) {
        File('$dir$_s$n').writeAsStringSync(n);
      }
    });
    tearDown(() {
      try {
        tmp.deleteSync(recursive: true);
      } catch (_) {}
    });

    Future<Set<String>> names({
      required bool sendKaraoke,
      bool clone = false,
      List<String>? selected,
    }) async {
      final List<File> q = await lanPushQueue(
        selected: selected ?? <String>['$dir${_s}Tema.mp3'],
        directoryClone: clone,
        selectedLocalPath: dir,
        musicBase: tmp.path,
        sendKaraoke: sendKaraoke,
      );
      return <String>{for (final File f in q) lanBaseName(f.path)};
    }

    test(
      'destino telefono: no se envia ningun _K y si la letra normal',
      () async {
        final bool k = lanKaraokeAllowed(
          push: true,
          localOs: 'windows',
          peerOs: 'android',
        );
        expect(await names(sendKaraoke: k), <String>{'Tema.mp3', 'Tema.lrc'});
        expect(await names(sendKaraoke: k, clone: true), <String>{
          'Tema.mp3',
          'Tema.lrc',
        });
        // _K elegido a mano tampoco viaja.
        expect(
          await names(
            sendKaraoke: k,
            selected: <String>['$dir${_s}Tema_K.mp3'],
          ),
          <String>{'Tema.mp3', 'Tema.lrc'},
        );
      },
    );

    test('destino escritorio: viajan los _K igual que antes', () async {
      final bool k = lanKaraokeAllowed(
        push: true,
        localOs: 'windows',
        peerOs: 'macos',
      );
      expect(await names(sendKaraoke: k), <String>{
        'Tema.mp3',
        'Tema.lrc',
        'Tema_K.mp3',
        'Tema_K.lrc',
      });
    });
  });

  test('UI: las dos opciones _K se ocultan si el destino no admite _K; el '
      'receptor telefono rechaza un _K entrante', () {
    final String src = File(
      'lib/ui/workspaces/lan_sync_workspace.dart',
    ).readAsStringSync();
    expect(
      RegExp(r'if \(_karaokeDestOk\)\s*_lanPill\(\s*\x27_K\x27').hasMatch(src),
      isTrue,
    );
    expect(
      RegExp(r'if \(_karaokeDestOk\) \.\.\.<Widget>\[').hasMatch(src),
      isTrue,
    );
    expect(src.contains('"os": Platform.operatingSystem'), isTrue);
    expect(
      src.contains('lanMobile && lanIsKaraokeFile(lanBaseName(savePath))'),
      isTrue,
    );
  });
}
