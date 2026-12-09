// 3.2.58: un toque de estacion mientras otra aun carga (Live DJ espera hasta
// 30 s a que acabe un cruce) se perdia en silencio (`playStation` devolvia 0
// por `busy`): sonaba lo mismo y parecia que la app no hacia caso. Ahora el
// ultimo toque gana: entra apenas termina la carga en curso.
// Todo en %TEMP%: sin Live DJ real ni biblioteca real.
import 'dart:async';
import 'dart:io';
import 'dart:math';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:gatomix/core/genre_stations.dart';
import 'package:gatomix/providers/dj_ui_provider.dart' show debugDjUiPath;
import 'package:gatomix/providers/session_provider.dart';
import 'package:gatomix/providers/vibe_hub_provider.dart';

final String _s = Platform.pathSeparator;

void _mp3(String path) {
  File(path)
    ..createSync(recursive: true)
    ..writeAsBytesSync(List<int>.filled(64, 7));
}

void main() {
  late Directory tmp;
  late String root;
  final List<StationPlan> plays = <StationPlan>[];
  Completer<void>? gate;

  setUp(() async {
    tmp = Directory.systemTemp.createTempSync('gmx_toque_');
    root = '${tmp.path}${_s}Music${_s}ReGenial';
    for (int i = 0; i < 4; i++) {
      _mp3('$root${_s}80s Ingles${_s}Pop 80s${_s}Ochentera $i.mp3');
      _mp3('$root${_s}Actualidad Espanol${_s}Pop Latino${_s}Nueva $i.mp3');
      _mp3('$root${_s}Salsa${_s}Salsa $i.mp3');
    }
    debugVibeRootOverride = root;
    debugTrackGenreIndexPath = '${tmp.path}${_s}idx.json';
    debugVibeHubStatePath = '${tmp.path}${_s}automix_state.json';
    debugStationSessionsPath = '${tmp.path}${_s}sessions.json';
    debugFolderListenPath = '${tmp.path}${_s}folder_listen.json';
    debugDjUiPath = '${tmp.path}${_s}_dj_ui.json';
    final List<VibeGenre> genres = await scanVibeGenres(root);
    debugVibeHubScan = (String r) async => genres;
    debugStationSplit = await scanStationSplit(root, genres);
    debugStationRng = Random(7);
    plays.clear();
    gate = null;
    debugStationPlay = (StationPlan p) async {
      plays.add(p);
      final Completer<void>? g = gate;
      if (g != null) await g.future;
    };
    debugStationLive = () => const StationLive(null, 0, <String>[]);
    debugStationAppend = (List<String> p) async {};
    debugStationFeed = (String k, StationFeed f, int n) async =>
        const <String>[];
  });

  tearDown(() {
    debugVibeRootOverride = null;
    debugTrackGenreIndexPath = null;
    debugVibeHubStatePath = null;
    debugStationSessionsPath = null;
    debugFolderListenPath = null;
    debugDjUiPath = null;
    debugVibeHubScan = null;
    debugStationSplit = null;
    debugStationRng = null;
    debugStationPlay = null;
    debugStationLive = null;
    debugStationAppend = null;
    debugStationFeed = null;
    try {
      tmp.deleteSync(recursive: true);
    } catch (_) {}
  });

  test('un toque con la carga en curso no se pierde: el ultimo gana', () async {
    final ProviderContainer c = ProviderContainer();
    addTearDown(c.dispose);
    final VibeHubNotifier hub = c.read(vibeHubProvider.notifier);
    await hub.refresh();
    gate = Completer<void>();
    final Future<int> first = hub.playStation('ochenteras', <String>['Pop']);
    await Future<void>.delayed(const Duration(milliseconds: 50));
    expect(c.read(vibeHubProvider).busy, isTrue);
    // Dos toques mas mientras carga: el segundo (Salsa) es el que vale.
    expect(await hub.playStation('momento', stationAllSubs('momento')), 0);
    expect(await hub.playStation('tropical', stationAllSubs('tropical')), 0);
    gate!.complete();
    gate = null;
    await first;
    await Future<void>.delayed(const Duration(milliseconds: 200));
    await hub.stationsSettled;
    expect(c.read(vibeHubProvider).activeStation, 'tropical');
    expect(hub.savedActiveStation(), 'tropical');
    expect(plays.length, 2);
  });

  test('sin toques extra todo sigue igual (una sola carga)', () async {
    final ProviderContainer c = ProviderContainer();
    addTearDown(c.dispose);
    final VibeHubNotifier hub = c.read(vibeHubProvider.notifier);
    await hub.refresh();
    expect(await hub.playStation('ochenteras', <String>['Pop']), 4);
    await Future<void>.delayed(const Duration(milliseconds: 100));
    expect(plays.length, 1);
    expect(c.read(vibeHubProvider).activeStation, 'ochenteras');
  });
}
