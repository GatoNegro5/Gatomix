// #13B FIESTA-DJ-PRO-WIRING (Opcion 2): verifica el cableado de Fiesta DJ Pro
// en VibeHubNotifier con setSize = kFolderSetSize (8), persistencia atomica de
// FiestaProState en %TEMP%, publicacion de fiestaProSummaryProvider y entrega
// de TrackSet bajo persistentFiestaKey sin tocar livedj_provider ni ReGenial.
import 'dart:convert';
import 'dart:io';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:gatomix/core/fiesta_dance.dart';
import 'package:gatomix/core/fiesta_dance_store.dart';
import 'package:gatomix/core/fiesta_pro/fiesta_pro_summary.dart';
import 'package:gatomix/core/folder_sets.dart';
import 'package:gatomix/core/library_guard.dart';
import 'package:gatomix/core/persistent_lists.dart';
import 'package:gatomix/providers/dj_ui_provider.dart';
import 'package:gatomix/providers/livedj_provider.dart';
import 'package:gatomix/providers/session_provider.dart';
import 'package:gatomix/providers/vibe_hub_provider.dart';

final String _s = Platform.pathSeparator;

void _mp3(String p) {
  File(p)
    ..createSync(recursive: true)
    ..writeAsBytesSync(List<int>.filled(64, 7));
}

class _Call {
  _Call(this.set, this.activeKey, this.next);
  final TrackSet set;
  final String? activeKey;
  final Future<TrackSet> Function(List<String> exclude) next;
}

class _FakeLive extends LiveDjNotifier {
  final List<_Call> calls = <_Call>[];
  late final PersistentLists _lists = PersistentLists(
    PersistentListsStore.at(debugPersistentListsPath!),
    kPersistentSpaceLiveDj,
  );

  @override
  LiveDjState build() => LiveDjState();

  @override
  PersistentLists get setLists => _lists;

  @override
  Future<bool> playSet(
    TrackSet set, {
    required Future<TrackSet> Function(List<String> exclude) next,
    String? activeKey,
    int positionMs = 0,
  }) async {
    if (activeKey != null) _lists.activeKey = activeKey;
    calls.add(_Call(set, activeKey, next));
    state = state.copyWith(
      isPlaying: true,
      currentTrackPath: set.paths.first,
      queue: <File>[for (final String p in set.paths.skip(1)) File(p)],
    );
    return true;
  }
}

void main() {
  late Directory tmp;
  late String root;
  late String proStatePath;

  setUp(() async {
    tmp = Directory.systemTemp.createTempSync('gmx_fiesta_pro_13b_');
    root = '${tmp.path}${_s}Music${_s}ReGenial';
    for (int i = 0; i < 10; i++) {
      _mp3('$root${_s}Tropical${_s}Salsa${_s}ArtS$i - Salsa $i.mp3');
      _mp3('$root${_s}Tropical${_s}Cumbias${_s}ArtC$i - Cumbia $i.mp3');
    }

    debugLibraryCacheRoot = '${tmp.path}${_s}cache';
    proStatePath = '${tmp.path}${_s}gatomix_fiesta_pro_state.json';
    debugFiestaProStatePath = proStatePath;
    debugPersistentListsPath = '${tmp.path}${_s}lists.json';
    debugVibeRootOverride = root;
    debugTrackGenreIndexPath = '${tmp.path}${_s}idx.json';
    debugVibeHubStatePath = '${tmp.path}${_s}hub.json';
    debugStationSessionsPath = '${tmp.path}${_s}sessions.json';
    debugFolderListenPath = '${tmp.path}${_s}folder_listen.json';
    debugDjUiPath = '${tmp.path}${_s}_dj_ui.json';

    final List<VibeGenre> genres = await scanVibeGenres(root);
    debugVibeHubScan = (String r) async => genres;
    debugStationSplit = await scanStationSplit(root, genres);
    debugFiestaInputs = (String p) => DanceInputs(
      pulse: const DancePulse(clarity: 0.9, onsetRate: 3.4, tempo: 118),
      beatDensity: 0.4,
      rms: 0.72,
      energyRaw: p.contains('Salsa') ? 0.65 : 0.78,
      bpm: p.contains('Salsa') ? 104 : 124,
      prob: 0.92,
    );
  });

  tearDown(() {
    debugFiestaProStatePath = null;
    debugLibraryCacheRoot = null;
    debugFiestaInputs = null;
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

  test(
    'Hub planifica sets de 8 (kFolderSetSize), publica resumen/FX y persiste FiestaProState en %TEMP%',
    () async {
      _FakeLive? live;
      final ProviderContainer c1 = ProviderContainer(
        overrides: [liveDjProvider.overrideWith(() => live = _FakeLive())],
      );
      addTearDown(c1.dispose);
      c1.read(liveDjProvider);
      final VibeHubNotifier hub1 = c1.read(vibeHubProvider.notifier);
      await hub1.refresh();
      await hub1.setFiestaMode(true);
      await hub1.setFiestaDance(FiestaDanceMode.auto);

      final int got = await hub1.playStation('tropical', stationAllSubs('tropical'));
      expect(got, 20);
      await hub1.fiestaProSettled;

      expect(live!.calls, hasLength(1));
      final _Call first = live!.calls.single;
      expect(first.activeKey, persistentFiestaKey('tropical'));
      expect(first.activeKey, 'fiesta:tropical');
      expect(first.set.paths, hasLength(kFolderSetSize));
      expect(first.set.owner.startsWith('fiesta:tropical/'), isTrue);

      final FiestaProActiveSummary? summary1 = c1.read(fiestaProSummaryProvider);
      expect(summary1, isNotNull);
      expect(summary1!.stationKey, 'tropical');
      expect(summary1.setSize, kFolderSetSize);
      expect(summary1.progressLabel, '1/8');
      expect(summary1.suggestedFx, isNotNull);

      hub1.noteFiestaPlayback(
        current: first.set.paths[1],
        positionMs: 12000,
        queue: first.set.paths.sublist(2),
        force: true,
      );
      expect(c1.read(fiestaProSummaryProvider)!.progressLabel, '2/8');

      final File stateFile = File(proStatePath);
      expect(stateFile.existsSync(), isTrue);
      final Map<String, dynamic> doc =
          jsonDecode(stateFile.readAsStringSync()) as Map<String, dynamic>;
      expect(doc['version'], 1);
      final Map<String, dynamic> states = doc['states'] as Map<String, dynamic>;
      expect(states, isNotEmpty);

      final TrackSet second = await first.next(<String>[first.set.paths.last]);
      await hub1.fiestaProSettled;
      expect(second.paths, hasLength(kFolderSetSize));
      expect(second.owner, isNot(first.set.owner));
      final FiestaProActiveSummary? summary2 = c1.read(fiestaProSummaryProvider);
      expect(summary2, isNotNull);
      expect(summary2!.blockName, isNot(summary1.blockName));
      expect(summary2.progressLabel, '1/8');
      expect(summary2.suggestedFx, isNotNull);

      _FakeLive? live2;
      final ProviderContainer c2 = ProviderContainer(
        overrides: [liveDjProvider.overrideWith(() => live2 = _FakeLive())],
      );
      addTearDown(c2.dispose);
      c2.read(liveDjProvider);
      final VibeHubNotifier hub2 = c2.read(vibeHubProvider.notifier);
      await hub2.refresh();
      await hub2.setFiestaMode(true);
      await hub2.setFiestaDance(FiestaDanceMode.auto);
      await hub2.playStation('tropical', stationAllSubs('tropical'));
      await hub2.fiestaProSettled;

      expect(live2!.calls, hasLength(1));
      expect(live2!.calls.single.activeKey, persistentFiestaKey('tropical'));
      final Map<String, dynamic> docAfter =
          jsonDecode(stateFile.readAsStringSync()) as Map<String, dynamic>;
      final Map<String, dynamic> stAfter =
          (docAfter['states'] as Map<String, dynamic>).values.first
              as Map<String, dynamic>;
      expect(stAfter['turnCounter'], greaterThanOrEqualTo(3));
    },
  );
}
