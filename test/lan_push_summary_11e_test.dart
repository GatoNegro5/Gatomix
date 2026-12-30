import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:gatomix/ui/workspaces/lan_sync_workspace.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';

void main() {
  late Directory tmp;
  late File copied;
  late File skipped;

  setUp(() {
    tmp = Directory.systemTemp.createTempSync('gmx_11e_');
    final String sep = Platform.pathSeparator;
    copied = File('${tmp.path}${sep}nueva.txt')..writeAsStringSync('nueva');
    skipped = File('${tmp.path}${sep}existente.txt')
      ..writeAsStringSync('existente');
  });

  tearDown(() {
    if (tmp.existsSync()) tmp.deleteSync(recursive: true);
  });

  for (final bool initiallySelected in <bool>[true, false]) {
    testWidgets(
      '#11E PUSH conserva su resumen tras el refresco automático '
      '(carpeta remota seleccionada: $initiallySelected); '
      'conexión y refresco manual muestran el árbol',
      (WidgetTester tester) async {
        final LanSyncSummaryTestDriver driver = LanSyncSummaryTestDriver();
        final List<String> requests = <String>[];
        Completer<void>? treeGate;
        Completer<void>? filesGate;

        http.Client client() => MockClient((http.Request req) async {
          final String path = req.url.path;
          requests.add('${req.method} $path');
          switch (path) {
            case '/api/upload':
              return http.Response('ok', 200);
            case '/api/sync_complete':
              return http.Response('ok', 200);
            case '/api/whoami':
              return http.Response(
                jsonEncode(<String, String>{'name': 'Prueba', 'os': 'windows'}),
                200,
              );
            case '/api/tree':
              if (treeGate != null) await treeGate!.future;
              return http.Response(jsonEncode(<String>['Rock', 'Salsa']), 200);
            case '/api/files':
              if (filesGate != null) await filesGate!.future;
              return http.Response(
                jsonEncode(<Map<String, Object>>[
                  <String, Object>{
                    'name': 'refrescado.txt',
                    'size_bytes': 3,
                  },
                ]),
                200,
              );
            default:
              return http.Response('inesperado', 404);
          }
        });

        await http.runWithClient(() async {
          Future<void> settle() async {
            for (int i = 0; i < 4; i++) {
              await tester.runAsync(
                () => Future<void>.delayed(const Duration(milliseconds: 30)),
              );
              await tester.pump(const Duration(milliseconds: 50));
            }
          }

          await tester.pumpWidget(
            ProviderScope(
              child: MaterialApp(
                home: Scaffold(
                  body: LanSyncSummaryTestHost(
                    driver: driver,
                    localPath: tmp.path,
                    remotePath: initiallySelected ? lanMusicRootToken : null,
                    remoteFiles: <dynamic>[
                      <String, Object>{
                        'name': 'existente.txt',
                        'size_bytes': skipped.lengthSync(),
                      },
                    ],
                  ),
                ),
              ),
            ),
          );

          treeGate = Completer<void>();
          filesGate = Completer<void>();
          bool pushed = false;
          await tester.runAsync(() async {
            await http.runWithClient(
              () => driver.push(<File>[copied, skipped]),
              client,
            ).timeout(const Duration(seconds: 10));
            pushed = true;
          });
          await settle();
          expect(pushed, isTrue);
          expect(requests, contains('POST /api/upload'));
          expect(
            requests.where((String r) => r == 'POST /api/upload').length,
            1,
          );
          expect(requests, contains('GET /api/tree'));

          const String summary =
              '✅ Job Finalizado. Éxito: 1 | Saltados/Fallos: 1';
          expect(find.text(summary), findsOneWidget);

          await tester.runAsync(() async {
            treeGate!.complete();
          });
          await settle();
          expect(driver.remoteFolders, containsAll(<String>['Rock', 'Salsa']));
          expect(find.text(summary), findsOneWidget);
          expect(find.textContaining('Árbol remoto obtenido'), findsNothing);

          if (!initiallySelected) {
            expect(requests, contains('GET /api/files'));
          }
          await tester.runAsync(() async {
            filesGate!.complete();
          });
          treeGate = null;
          filesGate = null;
          await settle();
          if (!initiallySelected) {
            expect(driver.remoteFiles.length, 1);
            expect(
              (driver.remoteFiles.single as Map<dynamic, dynamic>)['name'],
              'refrescado.txt',
            );
          }
          expect(find.text(summary), findsOneWidget);

          // Refresco manual explícito con una carpeta remota ya elegida.
          driver.selectRemotePath(lanMusicRootToken);
          await tester.runAsync(() => driver.refresh());
          await settle();
          expect(
            find.text('✅ Árbol remoto obtenido: 2 carpetas.'),
            findsOneWidget,
          );

          // Conexión manual: mantiene el mismo mensaje de árbol.
          driver.manualConnect();
          await tester.pump();
          await tester.enterText(find.byType(TextField), 'manual-test.invalid');
          await tester.tap(find.text('ENLAZAR'));
          await settle();
          expect(
            find.text('✅ Árbol remoto obtenido: 2 carpetas.'),
            findsOneWidget,
          );
          expect(find.text(summary), findsNothing);

          // Conexión manual sin carpeta elegida: conserva el flujo original.
          driver.selectRemotePath(null);
          treeGate = Completer<void>();
          filesGate = Completer<void>();
          driver.manualConnect();
          await tester.pump();
          await tester.enterText(find.byType(TextField), 'manual-test.invalid');
          await tester.tap(find.text('ENLAZAR'));
          await settle();
          expect(
            find.text('📡 Solicitando árbol de directorios a manual-test.invalid...'),
            findsOneWidget,
          );
          await tester.runAsync(() async {
            treeGate!.complete();
          });
          await settle();
          expect(
            find.text('📡 Solicitando metadata estructurada de ROOT...'),
            findsOneWidget,
          );
          await tester.runAsync(() async {
            filesGate!.complete();
          });
          treeGate = null;
          filesGate = null;
          await settle();
          expect(
            find.text('✅ 1 archivos obtenidos con metadata de ROOT.'),
            findsOneWidget,
          );

          await tester.pumpWidget(const SizedBox.shrink());
          await tester.pump();
        }, client);
      },
    );
  }
}
