// 3.2.59: `_dedupRadio` no debe bloquear una nueva de DESCUBRE por estar ella
// misma en el indice (el indice incluye Musica/DESCUBRE). Solo se bloquea si
// esta en la biblioteca (fuera de DESCUBRE) o descartada. Todo en %TEMP%.
import 'dart:io';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:gatomix/core/brand_paths.dart';
import 'package:gatomix/core/genre_stations.dart';
import 'package:gatomix/core/radio_one_click.dart';
import 'package:gatomix/providers/curator_provider.dart';
import 'package:gatomix/providers/livedj_provider.dart';
import 'package:gatomix/providers/session_provider.dart';
import 'package:gatomix/providers/vibe_hub_provider.dart';

final String _s = Platform.pathSeparator;

void _mp3(String path) {
  File(path)
    ..createSync(recursive: true)
    ..writeAsBytesSync(List<int>.filled(64, 7));
}

String _name(String p) => p.split(_s).last;

class _Live extends LiveDjNotifier {
  _Live(this.calls);
  final List<String> calls;
  @override
  LiveDjState build() => LiveDjState();
  @override
  int interleaveDiscovery(List<File> files, {int every = 3}) {
    calls.add('in:${files.map((File f) => _name(f.path)).join(',')}');
    return files.length;
  }
}

void main() {
  late Directory tmp;
  late String music;
  late String root;
  late String descubre;
  late String nueva;
  late String repetida;
  final List<String> calls = <String>[];

  setUp(() async {
    tmp = Directory.systemTemp.createTempSync('gmx_dedupradio_');
    music = '${tmp.path}${_s}Music';
    root = '$music${_s}ReGenial';
    descubre = '$music$_s$kDescubreName';
    for (int i = 0; i < 6; i++) {
      _mp3('$root${_s}80s Ingles${_s}New Wave y Punk${_s}Punk $i.mp3');
    }
    _mp3('$root${_s}80s Ingles${_s}New Wave y Punk${_s}Banda Vieja - Ya La Tengo.mp3');
    nueva = '$descubre${_s}Artista Nuevo - Tema Inedito.mp3';
    repetida = '$descubre${_s}Banda Vieja - Ya La Tengo.mp3';
    _mp3(nueva);
    _mp3(repetida);
    debugVibeRootOverride = root;
    debugTrackGenreIndexPath = '${tmp.path}${_s}idx.json';
    debugVibeHubStatePath = '${tmp.path}${_s}automix_state.json';
    debugStationSessionsPath = '${tmp.path}${_s}sessions.json';
    debugFolderListenPath = '${tmp.path}${_s}folder_listen.json';
    debugDiscoveryDiscardPath = '${tmp.path}${_s}discards.json';
    debugDescubreMusicRoot = music;
    debugDiscoveryMusicRoot = music;
    debugRadioFallbackRoot = '$music${_s}Descargas';
    final List<VibeGenre> genres = await scanVibeGenres(root);
    debugVibeHubScan = (String r) async => genres;
    debugStationSplit = await scanStationSplit(root, genres);
    debugStationPlay = (StationPlan p) async {};
    calls.clear();
  });

  tearDown(() {
    debugVibeRootOverride = null;
    debugTrackGenreIndexPath = null;
    debugVibeHubStatePath = null;
    debugStationSessionsPath = null;
    debugFolderListenPath = null;
    debugDiscoveryDiscardPath = null;
    debugDescubreMusicRoot = null;
    debugDiscoveryMusicRoot = null;
    debugRadioFallbackRoot = null;
    debugStationPlay = null;
    debugStationFeed = null;
    try {
      tmp.deleteSync(recursive: true);
    } catch (_) {}
  });

  Future<List<String>> pump(List<String> feed) async {
    debugStationFeed = (String k, StationFeed f, int n) async => feed;
    final ProviderContainer c = ProviderContainer(
      overrides: [liveDjProvider.overrideWith(() => _Live(calls))],
    );
    addTearDown(c.dispose);
    final VibeHubNotifier hub = c.read(vibeHubProvider.notifier);
    await hub.refresh();
    hub.restoreDiscoveryFlag(true);
    await hub.playStation('ochenteras', <String>['Punk']);
    await hub.pumpDiscovery();
    await hub.pumpDiscovery();
    return List<String>.of(calls);
  }

  test('una nueva que solo esta en DESCUBRE no se bloquea a si misma', () async {
    expect(await pump(<String>[nueva]), <String>['in:Artista Nuevo - Tema Inedito.mp3']);
  });

  test('una nueva que ya esta en la biblioteca si se bloquea', () async {
    expect(await pump(<String>[repetida]), isEmpty);
  });
}
