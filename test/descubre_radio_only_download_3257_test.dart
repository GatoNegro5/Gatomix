import 'dart:convert';
import 'dart:io';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:gatomix/providers/automix_provider.dart';
import 'package:gatomix/providers/curator_provider.dart';
import 'package:gatomix/providers/session_provider.dart';
import 'package:gatomix/services/smart_discovery_service.dart';

// 3.2.57 (Gabriel pt676u): solo RADIO baja canciones nuevas de internet.
// El curador (`CuratorNotifier.discover`, el unico que baja a DESCUBRE)
// solo baja si el modo de Dj guardado en `_dj_ui.json` es Radio y la
// casilla "Nuevas de internet" (`vibeHub.internet`) no esta apagada.
// Todo en %TEMP%: sin red, sin audio, sin tocar la biblioteca real.

class _FakeQueue extends AutomixQueueNotifier {
  @override
  List<File> build() => <File>[];

  @override
  void addTrack(File file) => state = <File>[...state, file];
}

void main() {
  final String sep = Platform.pathSeparator;
  late Directory tmp;
  late String root;
  late String inbox;
  late String djUi;
  late String hubState;
  int downloads = 0;

  Future<List<DiscoveryCandidate>> fakeSearch(String q) async =>
      const <DiscoveryCandidate>[
        DiscoveryCandidate(
          id: 'v1',
          title: 'Tema Uno (Official Audio)',
          duration: Duration(minutes: 4),
        ),
        DiscoveryCandidate(
          id: 'v2',
          title: 'Tema Dos',
          duration: Duration(minutes: 5),
        ),
        DiscoveryCandidate(
          id: 'v3',
          title: 'Tema Tres',
          duration: Duration(minutes: 3),
        ),
      ];

  Future<void> fakeDownload(DiscoveryCandidate c, String mp3) async {
    downloads++;
    File(mp3).writeAsStringSync('mp3:${c.id}');
  }

  void writeDjUi(String mode) {
    File(djUi).writeAsStringSync(
      jsonEncode(<String, Object?>{'schema': 1, 'mode': mode}),
    );
  }

  void writeInternet(bool on) {
    File(hubState).writeAsStringSync(
      jsonEncode(<String, Object?>{
        'vibeHub': <String, Object?>{'internet': on},
      }),
    );
  }

  ProviderContainer make() {
    debugCuratorService = SmartDiscoveryService(
      search: fakeSearch,
      download: fakeDownload,
      inboxDir: inbox,
      now: () => DateTime(2026, 12, 8, 10),
    );
    return ProviderContainer(
      overrides: [automixQueueProvider.overrideWith(_FakeQueue.new)],
    );
  }

  setUp(() {
    tmp = Directory.systemTemp.createTempSync('gmx_curator_radio_only_');
    root = '${tmp.path}${sep}Musica';
    inbox = '${tmp.path}${sep}Downloads${sep}GatoMix_Inbox';
    djUi = '${tmp.path}${sep}DjPlaylists${sep}_dj_ui.json';
    hubState = '${tmp.path}${sep}DjPlaylists${sep}automix.json';
    Directory(root).createSync(recursive: true);
    Directory('${tmp.path}${sep}DjPlaylists').createSync(recursive: true);
    debugVibeRootOverride = root;
    debugVibeStatePath = '${tmp.path}${sep}state.json';
    debugDisableCuratorWorker = true;
    debugCuratorDjUiPath = djUi;
    debugCuratorHubStatePath = hubState;
    downloads = 0;
  });

  tearDown(() {
    debugVibeRootOverride = null;
    debugVibeStatePath = null;
    debugCuratorService = null;
    debugCuratorDjUiPath = null;
    debugCuratorHubStatePath = null;
    try {
      tmp.deleteSync(recursive: true);
    } catch (_) {}
  });

  test('Automix: la corrida diaria no baja nada', () async {
    writeDjUi('automix');
    final ProviderContainer c = make();
    addTearDown(c.dispose);
    await c.read(vibeProvider.notifier).choose('Salsa');
    expect(await c.read(curatorProvider.notifier).runDaily(), 0);
    expect(downloads, 0);
    expect(c.read(curatorProvider).pending, isEmpty);
  });

  test('Fiesta: buscar temas nuevos no baja nada', () async {
    writeDjUi('fiesta');
    final ProviderContainer c = make();
    addTearDown(c.dispose);
    expect(
      await c.read(curatorProvider.notifier).discover(genre: 'Salsa', count: 2),
      0,
    );
    expect(downloads, 0);
    expect(c.read(curatorProvider).pending, isEmpty);
  });

  test('sin modo guardado no baja nada', () async {
    final ProviderContainer c = make();
    addTearDown(c.dispose);
    await c.read(vibeProvider.notifier).choose('Salsa');
    expect(File(djUi).existsSync(), isFalse);
    expect(await c.read(curatorProvider.notifier).runDaily(), 0);
    expect(
      await c.read(curatorProvider.notifier).discover(genre: 'Salsa', count: 2),
      0,
    );
    expect(downloads, 0);
  });

  test('Radio con "Nuevas de internet" apagada no baja nada', () async {
    writeDjUi('radio');
    writeInternet(false);
    final ProviderContainer c = make();
    addTearDown(c.dispose);
    await c.read(vibeProvider.notifier).choose('Salsa');
    expect(await c.read(curatorProvider.notifier).runDaily(), 0);
    expect(
      await c.read(curatorProvider.notifier).discover(genre: 'Salsa', count: 2),
      0,
    );
    expect(downloads, 0);
  });

  test('Radio con "Nuevas de internet" encendida baja 2', () async {
    writeDjUi('radio');
    writeInternet(true);
    final ProviderContainer c = make();
    addTearDown(c.dispose);
    await c.read(vibeProvider.notifier).choose('Salsa');
    expect(await c.read(curatorProvider.notifier).runDaily(), 2);
    expect(downloads, 2);
    expect(c.read(curatorProvider).pending.length, 2);
  });
}
