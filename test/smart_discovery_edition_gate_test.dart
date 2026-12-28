import 'dart:io';

import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:gatomix/core/edition/app_edition.dart';
import 'package:gatomix/services/smart_discovery_service.dart';
import 'package:gatomix/ui/workspaces/yt_workspace.dart' show ytNewPipeChannel;

/// Extrae el cuerpo entre `{` y `}` de la funcion que empieza con [signature].
String _functionBody(String src, String signature) {
  final int start = src.indexOf(signature);
  if (start < 0) {
    throw StateError('No se encontro la firma: $signature');
  }
  int parens = 0;
  int open = -1;
  for (int i = start + signature.length; i < src.length; i++) {
    final String c = src[i];
    if (c == '(') parens++;
    if (c == ')') parens--;
    if (c == '{' && parens == 0) {
      open = i;
      break;
    }
  }
  if (open < 0) {
    throw StateError('Sin cuerpo para la firma: $signature');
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
  late Directory tempRoot;

  setUp(() {
    calls = 0;
    tempRoot = Directory.systemTemp.createTempSync('gmx_discovery_gate_');
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(ytNewPipeChannel, (MethodCall call) async {
          calls++;
          return null;
        });
  });

  tearDown(() {
    debugDiscoveryEdition = null;
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(ytNewPipeChannel, null);
    if (tempRoot.existsSync()) {
      tempRoot.deleteSync(recursive: true);
    }
  });

  test(
    'caso 1: sin override la edicion actual es personal y Descubre permitido',
    () {
      expect(debugDiscoveryEdition, isNull);
      expect(AppEdition.current.isPersonal, isTrue);
      expect(discoveryYtAllowed(), isTrue);
    },
  );

  test(
    'caso 2: store bloquea busqueda, descarga y discover sin efectos secundarios',
    () async {
      debugDiscoveryEdition = AppEdition.store;
      expect(discoveryYtAllowed(), isFalse);

      final List<DiscoveryCandidate> found = await ytDiscoverySearch('salsa');
      expect(found, isEmpty);

      final String tmpMp3 =
          '${tempRoot.path}${Platform.pathSeparator}blocked.mp3';
      await expectLater(
        ytDiscoveryDownload(
          const DiscoveryCandidate(id: 'abc', title: 'Tema'),
          tmpMp3,
        ),
        throwsA(isA<UnsupportedError>()),
      );
      expect(File(tmpMp3).existsSync(), isFalse);
      expect(calls, 0);

      final String noExiste =
          '${tempRoot.path}${Platform.pathSeparator}no_existe_inbox';
      int searchCalls = 0;
      int downloadCalls = 0;
      final SmartDiscoveryService service = SmartDiscoveryService(
        inboxDir: noExiste,
        search: (String q) async {
          searchCalls++;
          return const <DiscoveryCandidate>[
            DiscoveryCandidate(id: 'x1', title: 'Tema 1'),
          ];
        },
        download: (DiscoveryCandidate c, String path) async {
          downloadCalls++;
        },
      );
      final List<CuratorEntry> entries = await service.discover(
        genre: 'salsa',
        count: 2,
        knownIds: const <String>{},
      );
      expect(entries, isEmpty);
      expect(searchCalls, 0);
      expect(downloadCalls, 0);
      expect(Directory(noExiste).existsSync(), isFalse);
    },
  );

  test(
    'caso 3: con edicion personal explicita Descubre invoca search inyectado',
    () async {
      debugDiscoveryEdition = AppEdition.personal;
      expect(discoveryYtAllowed(), isTrue);

      final String inbox =
          '${tempRoot.path}${Platform.pathSeparator}personal_inbox';
      int searchCalls = 0;
      final SmartDiscoveryService service = SmartDiscoveryService(
        inboxDir: inbox,
        search: (String q) async {
          searchCalls++;
          return const <DiscoveryCandidate>[];
        },
        download: (DiscoveryCandidate c, String path) async {},
      );
      final List<CuratorEntry> entries = await service.discover(
        genre: 'salsa',
        count: 2,
        knownIds: const <String>{},
      );
      expect(entries, isEmpty);
      expect(searchCalls, 1);
    },
  );

  test(
    'caso 4: _ytDlpBinary contiene discoveryYtAllowed() antes de downloadFileRobust',
    () {
      final String src = File(
        'lib/services/smart_discovery_service.dart',
      ).readAsStringSync();
      final String body = _functionBody(src, 'Future<String> _ytDlpBinary()');
      final int gateIdx = body.indexOf('discoveryYtAllowed()');
      final int dlIdx = body.indexOf('downloadFileRobust');
      expect(gateIdx, greaterThanOrEqualTo(0));
      expect(dlIdx, greaterThan(0));
      expect(gateIdx, lessThan(dlIdx));
    },
  );
}
