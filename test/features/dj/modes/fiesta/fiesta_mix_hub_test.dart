// DIF-79 (Gabriel pt696u): en el Hub, Fiesta Auto deja entrar la MIX del
// tema aunque el puntaje la saque; la marca nunca (Lenta) la saca; Todas
// y Automix no cambian. Todo en %TEMP% (nunca ReGenial), sin Rust ni red.
import 'dart:io';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:gatomix/core/fiesta_dance.dart';
import 'package:gatomix/core/fiesta_dance_store.dart';
import 'package:gatomix/core/genre_stations.dart';
import 'package:gatomix/core/library_guard.dart';
import 'package:gatomix/providers/dj_ui_provider.dart';
import 'package:gatomix/providers/livedj_provider.dart';
import 'package:gatomix/providers/session_provider.dart';
import 'package:gatomix/providers/vibe_hub_provider.dart';

final String _s = Platform.pathSeparator;

class _IdleLive extends LiveDjNotifier {
  @override
  LiveDjState build() => LiveDjState();
}

void main() {
  late Directory tmp;
  late String root;

  setUp(() async {
    tmp = Directory.systemTemp.createTempSync('gmxdif79_');
    root = '${tmp.path}${_s}Music${_s}ReGenial';
    for (final String n in <String>[
      'Punk 0',
      'Punk 1',
      'Punk 2',
      'Punk 3',
      'Punk Mix 9',
    ]) {
      File('$root${_s}80s Ingles${_s}New Wave y Punk$_s$n.mp3')
        ..createSync(recursive: true)
        ..writeAsBytesSync(List<int>.filled(64, 7));
    }
    debugLibraryCacheRoot = '${tmp.path}${_s}folder_cache';
    FiestaMarks.debugReset();
    FiestaPulseCache.debugReset();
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
    debugFiestaInputs = null;
    debugFiestaMarks = null;
    debugFiestaGroups = null;
    FiestaMarks.debugReset();
    FiestaPulseCache.debugReset();
    debugVibeRootOverride = null;
    debugTrackGenreIndexPath = null;
    debugVibeHubStatePath = null;
    debugStationSessionsPath = null;
    debugFolderListenPath = null;
    debugDjUiPath = null;
    debugVibeHubScan = null;
    debugStationSplit = null;
    debugStationPlay = null;
    try {
      tmp.deleteSync(recursive: true);
    } catch (_) {}
  });

  test(
    'Fiesta Auto: la MIX floja entra; con Lenta sale; Todas igual',
    () async {
      debugStationPlay = (StationPlan p) async {};
      final List<Map<String, List<String>>> seen =
          <Map<String, List<String>>>[];
      debugFiestaGroups = seen.add;
      // La MIX y Punk 0 quedan bajo el piso de energia (flojas).
      debugFiestaInputs = (String p) => DanceInputs(
        pulse: const DancePulse(clarity: 0.9, onsetRate: 3.5, tempo: 160),
        beatDensity: 0.4,
        rms: 0.7,
        energyRaw: p.contains('Mix') || p.contains('Punk 0') ? 0.30 : 0.50,
        bpm: 160,
        prob: p.contains('Mix') || p.contains('Punk 0') ? 0.30 : 0.90,
      );
      final Map<String, FiestaMark> marks = <String, FiestaMark>{};
      debugFiestaMarks = (String p) {
        for (final MapEntry<String, FiestaMark> e in marks.entries) {
          if (p.contains(e.key)) return e.value;
        }
        return null;
      };
      final ProviderContainer c = ProviderContainer(
        overrides: [liveDjProvider.overrideWith(_IdleLive.new)],
      );
      addTearDown(c.dispose);
      final VibeHubNotifier hub = c.read(vibeHubProvider.notifier);
      await hub.refresh();
      await hub.setFiestaMode(true);
      List<String> names() => <String>[
        for (final List<String> g in seen.last.values)
          for (final String p in g) p.split(_s).last,
      ]..sort();
      await hub.playStation('ochenteras', <String>['Punk']);
      expect(names(), <String>[
        'Punk 1.mp3',
        'Punk 2.mp3',
        'Punk 3.mp3',
        'Punk Mix 9.mp3',
      ]);
      marks['Punk Mix 9'] = FiestaMark.never;
      await hub.playStation('ochenteras', <String>['Punk']);
      expect(names(), <String>['Punk 1.mp3', 'Punk 2.mp3', 'Punk 3.mp3']);
    },
  );
}
