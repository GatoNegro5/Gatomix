// DIF-80 (Gabriel t700u, 2026-12-09): Fiesta tiene SU cola por tema. Ir de
// Reggaeton a Merengue y volver a Reggaeton sigue EXACTO donde quedo (misma
// cancion, mismo orden, sin rearmar ni repetir), tambien tras reiniciar la
// app. La Radio (sesion de estacion) no se toca. Todo en %TEMP%.
import 'dart:io';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:gatomix/core/fiesta_dance.dart';
import 'package:gatomix/core/fiesta_dance_store.dart';
import 'package:gatomix/core/folder_sets.dart';
import 'package:gatomix/core/library_guard.dart';
import 'package:gatomix/core/persistent_lists.dart';
import 'package:gatomix/providers/dj_ui_provider.dart';
import 'package:gatomix/providers/livedj_provider.dart';
import 'package:gatomix/providers/session_provider.dart';
import 'package:gatomix/providers/vibe_hub_provider.dart';

final String _s = Platform.pathSeparator;

typedef _Call = ({List<String> paths, String? key, int pos, bool playing});

/// Live DJ falso: playSet pone la cola como el motor (sin cortar si suena).
class _FakeLive extends LiveDjNotifier {
  final List<_Call> calls = <_Call>[];

  @override
  LiveDjState build() => LiveDjState();

  @override
  Future<bool> playSet(
    TrackSet set, {
    required Future<TrackSet> Function(List<String> exclude) next,
    String? activeKey,
    int positionMs = 0,
  }) async {
    final bool playing = state.isPlaying && state.currentTrackPath != null;
    calls.add((
      paths: List<String>.from(set.paths),
      key: activeKey,
      pos: positionMs,
      playing: playing,
    ));
    if (activeKey != null) setLists.activeKey = activeKey;
    if (playing) {
      state = state.copyWith(queue: <File>[for (final p in set.paths) File(p)]);
    } else {
      state = state.copyWith(
        currentTrackPath: set.paths.first,
        queue: <File>[for (final p in set.paths.skip(1)) File(p)],
        isPlaying: true,
        position: Duration(milliseconds: positionMs),
      );
    }
    return true;
  }

  /// La que suena termina; entra la siguiente de la cola.
  void advance() {
    state = state.copyWith(
      currentTrackPath: state.queue.first.path,
      queue: state.queue.sublist(1),
      position: Duration.zero,
    );
  }
}

String _name(String p) => p.split(_s).last;

void main() {
  late Directory tmp;
  late String root;

  setUp(() async {
    tmp = Directory.systemTemp.createTempSync('gmxdif80q_');
    root = '${tmp.path}${_s}Music${_s}ReGenial';
    for (int i = 0; i < 7; i++) {
      File('$root${_s}Actualidad Espanol${_s}Reggaeton${_s}Regg $i.mp3')
        ..createSync(recursive: true)
        ..writeAsBytesSync(List<int>.filled(64, 7));
    }
    for (int i = 0; i < 5; i++) {
      File('$root${_s}Merengues${_s}Mere $i.mp3')
        ..createSync(recursive: true)
        ..writeAsBytesSync(List<int>.filled(64, 7));
    }
    debugLibraryCacheRoot = '${tmp.path}${_s}folder_cache';
    FiestaMarks.debugReset();
    FiestaPulseCache.debugReset();
    PersistentListsStore.debugForgetAll();
    debugPersistentListsPath = '${tmp.path}${_s}persistent_lists.json';
    debugVibeRootOverride = root;
    debugTrackGenreIndexPath = '${tmp.path}${_s}idx.json';
    debugVibeHubStatePath = '${tmp.path}${_s}automix_state.json';
    debugStationSessionsPath = '${tmp.path}${_s}sessions.json';
    debugFolderListenPath = '${tmp.path}${_s}folder_listen.json';
    debugDjUiPath = '${tmp.path}${_s}_dj_ui.json';
    final List<VibeGenre> genres = await scanVibeGenres(root);
    debugVibeHubScan = (String r) async => genres;
    debugStationSplit = await scanStationSplit(root, genres);
  });

  tearDown(() {
    debugLibraryCacheRoot = null;
    FiestaMarks.debugReset();
    FiestaPulseCache.debugReset();
    PersistentListsStore.debugForgetAll();
    debugPersistentListsPath = null;
    debugVibeRootOverride = null;
    debugTrackGenreIndexPath = null;
    debugVibeHubStatePath = null;
    debugStationSessionsPath = null;
    debugFolderListenPath = null;
    debugDjUiPath = null;
    debugVibeHubScan = null;
    debugStationSplit = null;
    try {
      tmp.deleteSync(recursive: true);
    } catch (_) {}
  });

  test('t700u: Reggaeton -> Merengue -> Reggaeton sigue exacto, '
      'tambien tras reiniciar; la Radio no se toca', () async {
    _FakeLive? live;
    ProviderContainer make() {
      final ProviderContainer c = ProviderContainer(
        overrides: [liveDjProvider.overrideWith(() => live = _FakeLive())],
      );
      c.read(liveDjProvider);
      return c;
    }

    ProviderContainer c = make();
    VibeHubNotifier hub = c.read(vibeHubProvider.notifier);
    await hub.refresh();
    await hub.setFiestaMode(true);
    await hub.setFiestaDance(FiestaDanceMode.todas);
    ({String st, String sub}) find(String word) {
      for (final s in c.read(vibeHubProvider).stations) {
        for (final String g in s.subGenres) {
          if (g.toLowerCase().contains(word)) return (st: s.key, sub: g);
        }
      }
      throw StateError('sin $word');
    }

    final regg = find('regg');
    final mere = find('meren');

    // 1) Reggaeton: arranca su cola completa; suenan 2 y va en la 3.
    await hub.playStation(regg.st, <String>[regg.sub]);
    final List<String> orderR = live!.calls.last.paths;
    expect(orderR.length, 7);
    // #11A: _playFiesta marca la lista activa como fiesta:<estacion>,
    // nunca genre:<estacion> (esa es la sesion de la Radio).
    expect(live!.calls.last.key, persistentFiestaKey(regg.st));
    expect(live!.calls.last.key, 'fiesta:${regg.st}');
    live!.advance();
    live!.advance();
    expect(live!.state.currentTrackPath, orderR[2]);

    // 2) Merengue: su propia cola completa, sin pistas de Reggaeton.
    await hub.playStation(mere.st, <String>[mere.sub]);
    final List<String> orderM = live!.calls.last.paths;
    expect(orderM.length, 5);
    expect(orderM.every((String p) => p.contains('Mere')), isTrue);
    expect(live!.calls.last.key, persistentFiestaKey(mere.st));
    expect(live!.calls.last.key, 'fiesta:${mere.st}');
    live!.advance(); // termina Regg (la 3) y entra Mere
    live!.advance();

    // 3) De vuelta a Reggaeton. #11A: la lista activa es fiesta:<estacion>,
    // asi que el tema vuelve a salir como un set de hasta 8 de Reggaeton
    // (las 7), ya no retomando exacto en la 4 de la cola por tema (DIF-80).
    await hub.playStation(regg.st, <String>[regg.sub]);
    final List<String> back1 = live!.calls.last.paths;
    expect(back1, hasLength(7));
    expect(back1.map(_name).toSet(), orderR.map(_name).toSet());
    expect(live!.calls.last.key, persistentFiestaKey(regg.st));
    expect(live!.calls.last.key, 'fiesta:${regg.st}');
    live!.advance(); // termina Mere y entra la primera de Reggaeton
    expect(
      back1.map(_name),
      contains(_name(live!.state.currentTrackPath!)),
    );
    live!.state = live!.state.copyWith(
      position: const Duration(seconds: 50),
    );
    live!.state = live!.state.copyWith(isPlaying: false); // pausa: se anota
    await PersistentListsStore.at(debugPersistentListsPath!).flush();

    // La Radio (sesion de estacion) no guardo nada de Fiesta.
    expect(hub.hasStationProgress(regg.st), isFalse);
    expect(hub.hasStationProgress(mere.st), isFalse);
    // #11A: la lista persistente genre:<estacion> de la Radio no se escribio.
    final PersistentListsStore store =
        PersistentListsStore.at(debugPersistentListsPath!);
    expect(store.get(kPersistentSpaceLiveDj, persistentGenreKey(regg.st)), isNull);
    expect(store.get(kPersistentSpaceLiveDj, persistentGenreKey(mere.st)), isNull);
    // Reiniciar lista de Fiesta: la clave activa es fiesta:<estacion>, asi
    // que pasa por restartFiestaList y no toca la lista de la Radio.
    expect(hub.activePersistentListKey, persistentFiestaKey(regg.st));
    expect(await hub.restartFiestaList(), isTrue);
    expect(live!.calls.last.key, persistentFiestaKey(regg.st));
    expect(hub.activePersistentListKey, 'fiesta:${regg.st}');
    await store.flush();
    expect(store.get(kPersistentSpaceLiveDj, persistentGenreKey(regg.st)), isNull);
    expect(store.get(kPersistentSpaceLiveDj, persistentGenreKey(mere.st)), isNull);
    expect(hub.hasStationProgress(regg.st), isFalse);
    expect(hub.hasStationProgress(mere.st), isFalse);

    // 4) Reinicio de la app: la misma pista, su segundo y el resto igual.
    c.dispose();
    PersistentListsStore.debugForgetAll();
    c = make();
    hub = c.read(vibeHubProvider.notifier);
    await hub.refresh();
    await hub.playStation(regg.st, <String>[regg.sub]);
    final _Call back = live!.calls.last;
    expect(back.playing, isFalse);
    // Tras reiniciar, Reggaeton vuelve a salir como set de sus 7.
    expect(back.paths, hasLength(7));
    expect(
      back.paths.map(_name).toSet(),
      orderR.map(_name).toSet(),
    );
    // v3.2.44: sin lista propia por tema no se retoma el segundo guardado.
    expect(back.pos, 0);
    // #11A: tras reiniciar, Fiesta sigue con su clave propia.
    expect(back.key, persistentFiestaKey(regg.st));
    expect(store.get(kPersistentSpaceLiveDj, persistentGenreKey(regg.st)), isNull);
    c.dispose();
  });

  test('DIF-80: sin analizar no entra; se analiza todo y el tema arranca '
      'solo con las bailables', () async {
    _FakeLive? live;
    final ProviderContainer c = ProviderContainer(
      overrides: [liveDjProvider.overrideWith(() => live = _FakeLive())],
    );
    addTearDown(c.dispose);
    c.read(liveDjProvider);
    final VibeHubNotifier hub = c.read(vibeHubProvider.notifier);
    await hub.refresh();
    await hub.setFiestaMode(true);
    String? sub;
    String? st;
    for (final s in c.read(vibeHubProvider).stations) {
      for (final String g in s.subGenres) {
        if (g.toLowerCase().contains('regg')) {
          st = s.key;
          sub = g;
        }
      }
    }
    // Analisis falso (sin Rust): Regg 0..2 lentas, 3..6 bailables.
    int analyzed = 0;
    debugFiestaAnalyze = (String path) async {
      analyzed++;
      return RegExp(r'Regg [0-2]\.').hasMatch(path) ? 0.2 : 0.9;
    };
    addTearDown(() => debugFiestaAnalyze = null);
    expect(await hub.playStation(st!, <String>[sub!]), 0);
    expect(c.read(vibeHubProvider).message, contains('analizando 7'));
    for (int i = 0; i < 100 && live!.calls.isEmpty; i++) {
      await Future<void>.delayed(const Duration(milliseconds: 50));
    }
    expect(analyzed, 7);
    expect(live!.calls, isNotEmpty);
    expect(
      live!.calls.last.paths.map(_name).toList()..sort(),
      <String>['Regg 3.mp3', 'Regg 4.mp3', 'Regg 5.mp3', 'Regg 6.mp3'],
    );
  });
}