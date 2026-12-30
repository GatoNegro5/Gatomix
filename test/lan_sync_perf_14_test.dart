import 'dart:async';
import 'dart:io';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:mime/mime.dart';
import 'package:gatomix/core/lan_sync_plan.dart';
import 'package:gatomix/ui/workspaces/lan_sync_workspace.dart'
    show
        LanCancelToken,
        LanCancelledException,
        LanUploadBatchAccumulator,
        lanDownloadOnce,
        lanReceiveUploadFile,
        lanSendWithRetry,
        lanUploadOnce,
        lanUploadRawOnce;

Uint8List _makePayload(int sizeBytes, int seed) {
  final Uint8List data = Uint8List(sizeBytes);
  for (int i = 0; i < sizeBytes; i++) {
    data[i] = ((i * 31) + seed) & 0xff;
  }
  return data;
}

void main() {
  HttpOverrides.global = null;

  const int kFileSize = 5 * 1024 * 1024; // 5 MB por archivo (15 MB lote)

  group('#14 LAN-SYNC-PERF loopback (100% %TEMP%)', () {
    late Directory tmpRoot;
    late Directory srcDir;
    late Directory dstDir;
    late Directory pullDir;
    late List<File> srcFiles;
    late List<Uint8List> payloads;

    setUp(() async {
      tmpRoot = await Directory.systemTemp.createTemp('gatomix_lan_perf_14_');
      srcDir = Directory('${tmpRoot.path}${Platform.pathSeparator}src')..createSync();
      dstDir = Directory('${tmpRoot.path}${Platform.pathSeparator}dst')..createSync();
      pullDir = Directory('${tmpRoot.path}${Platform.pathSeparator}pull')..createSync();
      srcFiles = <File>[];
      payloads = <Uint8List>[];
      for (int i = 0; i < 3; i++) {
        final Uint8List p = _makePayload(kFileSize, i * 17 + 3);
        final File f = File('${srcDir.path}${Platform.pathSeparator}pista_$i.mp3');
        await f.writeAsBytes(p, flush: true);
        srcFiles.add(f);
        payloads.add(p);
      }
    });

    tearDown(() async {
      if (tmpRoot.existsSync()) {
        await tmpRoot.delete(recursive: true);
      }
    });

    test('PUSH binario directo (3x5 MB): integridad, 0 .part, 0 recargas por archivo (solo 1 al cierre) y tiempo acotado', () async {
      final LanUploadBatchAccumulator batch = LanUploadBatchAccumulator();
      int saveMetaCalls = 0;
      int reloadCalls = 0;
      int scanCalls = 0;
      int loadFolderCalls = 0;
      int savedBpmCount = 0;
      int uploadRequests = 0;

      final HttpServer server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
      addTearDown(() => server.close(force: true));

      server.listen((HttpRequest req) async {
        if (req.method == 'POST' && req.uri.path == '/api/upload') {
          batch.beginRequest();
          final List<String> receivedMp3 = <String>[];
          final Set<String> receivedDirs = <String>{};
          try {
            uploadRequests++;
            final String rawHeader = req.headers.value('x-lan-filename') ?? '';
            final String name = rawHeader.isNotEmpty
                ? Uri.decodeComponent(rawHeader)
                : (req.uri.queryParameters['name'] ?? '');
            final List<String> present = await batch.listDirNames(dstDir);
            final String resolved = lanResolveName(present, name);
            final String savePath = '${dstDir.path}${Platform.pathSeparator}$resolved';
            final bool wrote = await lanReceiveUploadFile(
              savePath: savePath,
              part: req.cast<List<int>>(),
              overwrite: req.uri.queryParameters['ow'] == '1',
              receivedMp3: receivedMp3,
              receivedDirs: receivedDirs,
            );
            if (wrote) batch.rememberWrittenName(dstDir.path, resolved);
          } finally {
            batch.endRequest();
          }
          req.response
            ..statusCode = 200
            ..write('OK')
            ..close();
          batch.recordUpload(
            receivedMp3: receivedMp3,
            receivedDirs: receivedDirs,
            receivedLrc: false,
            query: req.uri.queryParameters,
          );
          return;
        }
        if (req.method == 'POST' && req.uri.path == '/api/sync_complete') {
          await batch.flush(
            saveMeta: (bpm, bl, dna, dnaOw) async {
              saveMetaCalls++;
              savedBpmCount = bpm.length;
            },
            reload: (dirs, bumpLyrics, bumpStore) async {
              reloadCalls++;
            },
            scanFolders: () => scanCalls++,
            reloadFolder: () => loadFolderCalls++,
          );
          req.response
            ..statusCode = 200
            ..write('OK')
            ..close();
          return;
        }
        req.response
          ..statusCode = 404
          ..close();
      });

      final HttpClient client = HttpClient();
      addTearDown(() => client.close(force: true));

      final Stopwatch sw = Stopwatch()..start();
      for (int i = 0; i < srcFiles.length; i++) {
        final String name = 'pista_$i.mp3';
        final Uri uri = Uri.parse(
          'http://127.0.0.1:${server.port}/api/upload?dir=ROOT&rel=&ow=0&raw=1&name=$name&bpm=${120 + i}',
        );
        final int code = await lanSendWithRetry(
          () => lanUploadRawOnce(client, uri, srcFiles[i].path, fileName: name),
        );
        expect(code, 200);
        // Cero trabajo pesado/recargas por archivo durante la rafaga.
        expect(saveMetaCalls, 0);
        expect(reloadCalls, 0);
        expect(scanCalls, 0);
        expect(loadFolderCalls, 0);
      }
      final HttpClientRequest doneReq = await client.postUrl(
        Uri.parse('http://127.0.0.1:${server.port}/api/sync_complete'),
      );
      final HttpClientResponse doneResp = await doneReq.close();
      await doneResp.drain<void>();
      sw.stop();

      expect(doneResp.statusCode, 200);
      expect(uploadRequests, 3);
      // Exactamente 1 persistencia y 1 recarga al final del lote.
      expect(saveMetaCalls, 1);
      expect(savedBpmCount, 3);
      expect(reloadCalls, 1);
      expect(scanCalls, 1);
      expect(loadFolderCalls, 1);

      // Integridad byte a byte y cero .part residuales.
      final List<File> outFiles = dstDir.listSync().whereType<File>().toList();
      expect(outFiles.where((File f) => f.path.endsWith(lanPartSuffix)), isEmpty);
      expect(outFiles.length, 3);
      for (int i = 0; i < 3; i++) {
        final File out = File('${dstDir.path}${Platform.pathSeparator}pista_$i.mp3');
        expect(out.existsSync(), isTrue);
        expect(await out.readAsBytes(), payloads[i]);
      }

      final double secs = sw.elapsedMilliseconds / 1000.0;
      final double mbps = secs > 0 ? (15.0 / secs) : 0;
      // ignore: avoid_print
      print('METRIC_PUSH_RAW_3x5MB: ${sw.elapsedMilliseconds} ms (${mbps.toStringAsFixed(1)} MB/s)');
      expect(sw.elapsedMilliseconds, lessThan(5000));
    });

    test('PULL directo (3x5 MB): integridad byte a byte, 0 .part y tiempo acotado', () async {
      final HttpServer server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
      addTearDown(() => server.close(force: true));

      server.listen((HttpRequest req) async {
        if (req.method == 'GET' && req.uri.path == '/api/download') {
          final String name = req.uri.queryParameters['file'] ?? '';
          final File f = File('${srcDir.path}${Platform.pathSeparator}$name');
          req.response
            ..headers.contentType = ContentType('audio', 'mpeg')
            ..headers.add('content-length', f.lengthSync().toString());
          await req.response.addStream(f.openRead());
          await req.response.close();
          return;
        }
        req.response
          ..statusCode = 404
          ..close();
      });

      final HttpClient client = HttpClient();
      addTearDown(() => client.close(force: true));

      final Stopwatch sw = Stopwatch()..start();
      for (int i = 0; i < 3; i++) {
        final String name = 'pista_$i.mp3';
        final File dst = File('${pullDir.path}${Platform.pathSeparator}$name');
        bool wrote = false;
        final int code = await lanSendWithRetry(
          () => lanDownloadOnce(
            client,
            Uri.parse('http://127.0.0.1:${server.port}/api/download?file=$name'),
            dst,
            overwrite: false,
            isLrc: false,
            onWritten: (bool w) => wrote = w,
          ),
        );
        expect(code, 200);
        expect(wrote, isTrue);
      }
      sw.stop();

      final List<File> outFiles = pullDir.listSync().whereType<File>().toList();
      expect(outFiles.where((File f) => f.path.endsWith(lanPartSuffix)), isEmpty);
      expect(outFiles.length, 3);
      for (int i = 0; i < 3; i++) {
        final File out = File('${pullDir.path}${Platform.pathSeparator}pista_$i.mp3');
        expect(await out.readAsBytes(), payloads[i]);
      }

      final double secs = sw.elapsedMilliseconds / 1000.0;
      final double mbps = secs > 0 ? (15.0 / secs) : 0;
      // ignore: avoid_print
      print('METRIC_PULL_3x5MB: ${sw.elapsedMilliseconds} ms (${mbps.toStringAsFixed(1)} MB/s)');
      expect(sw.elapsedMilliseconds, lessThan(5000));
    });

    test('Compatibilidad Multipart + backpressure + limpieza .part ante corte en PULL + KILL SWITCH', () async {
      // 1) Multipart retrocompatible sigue funcionando byte a byte.
      final HttpServer server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
      addTearDown(() => server.close(force: true));

      server.listen((HttpRequest req) async {
        if (req.method == 'POST' && req.uri.path == '/api/upload') {
          final String boundary = req.headers.contentType!.parameters['boundary']!;
          final Stream<MimeMultipart> parts = req
              .cast<List<int>>()
              .transform(MimeMultipartTransformer(boundary));
          final List<String> mp3s = <String>[];
          final Set<String> dirs = <String>{};
          await for (final MimeMultipart part in parts) {
            final String savePath = '${dstDir.path}${Platform.pathSeparator}compat.mp3';
            await lanReceiveUploadFile(
              savePath: savePath,
              part: part,
              overwrite: true,
              receivedMp3: mp3s,
              receivedDirs: dirs,
            );
          }
          req.response
            ..statusCode = 200
            ..write('OK')
            ..close();
          return;
        }
        if (req.method == 'GET' && req.uri.path == '/api/download_cut') {
          // Envia Content-Length grande y corta el socket a la mitad.
          final Socket s = await req.response.detachSocket(writeHeaders: false);
          s.write('HTTP/1.1 200 OK\r\nContent-Length: 1048576\r\n\r\n');
          s.add(Uint8List(1024));
          await s.flush();
          s.destroy();
          return;
        }
        req.response
          ..statusCode = 404
          ..close();
      });

      final http.Client httpClient = http.Client();
      addTearDown(httpClient.close);
      final int mpCode = await lanUploadOnce(
        httpClient,
        Uri.parse('http://127.0.0.1:${server.port}/api/upload'),
        srcFiles[0].path,
      );
      expect(mpCode, 200);
      expect(
        await File('${dstDir.path}${Platform.pathSeparator}compat.mp3').readAsBytes(),
        payloads[0],
      );
      expect(
        dstDir.listSync().where((FileSystemEntity e) => e.path.endsWith(lanPartSuffix)),
        isEmpty,
      );

      // 2) Corte real de red en PULL borra el .part y no deja archivo parcial.
      final HttpClient pullClient = HttpClient();
      addTearDown(() => pullClient.close(force: true));
      final File cutTarget = File('${pullDir.path}${Platform.pathSeparator}cortado.mp3');
      await expectLater(
        lanDownloadOnce(
          pullClient,
          Uri.parse('http://127.0.0.1:${server.port}/api/download_cut'),
          cutTarget,
          overwrite: false,
          isLrc: false,
          idleTimeout: const Duration(seconds: 2),
        ),
        throwsA(anything),
      );
      expect(cutTarget.existsSync(), isFalse);
      expect(File('${cutTarget.path}$lanPartSuffix').existsSync(), isFalse);

      // 3) KILL SWITCH inmediato en lanSendWithRetry.
      final LanCancelToken cancel = LanCancelToken();
      cancel.cancel();
      await expectLater(
        lanSendWithRetry(() async => 200, cancel: cancel),
        throwsA(isA<LanCancelledException>()),
      );
    });
  });
}
