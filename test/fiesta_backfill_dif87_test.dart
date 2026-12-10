// DIF-87 (Gabriel 2026-12-10): el Live DJ mide BPM en segundo plano y, al
// terminar un lote, reordena la ventana de 48 con el shuffle armonico
// (_backfillReorder). Eso desarmaba los bloques de genero de 8 del Modo
// Fiesta (la cola quedaba "por BPM"). Prueba con el Live DJ REAL (sonando,
// sin motor de audio): playSet con una lista `fiesta:` y el reorden de
// relleno disparado como lo hace el trabajador. Control: con una lista
// `folder:` el mismo reorden SI cambia la cola (la prueba no es vacia).
import 'dart:io';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:gatomix/core/folder_sets.dart';
import 'package:gatomix/core/persistent_lists.dart';
import 'package:gatomix/providers/livedj_provider.dart';

final String _s = Platform.pathSeparator;

class _Playing extends LiveDjNotifier {
  _Playing(this.session, this.current);
  final String session;
  final String current;
  @override
  LiveDjState build() {
    useSessionFile(session);
    return LiveDjState(isPlaying: true, currentTrackPath: current);
  }
}

void main() {
  late Directory tmp;
  late List<String> songs;
  late String playing;

  setUp(() {
    tmp = Directory.systemTemp.createTempSync('gmx_dif87_');
    debugPersistentListsPath = '${tmp.path}${_s}lists.json';
    playing = '${tmp.path}${_s}Suena (100 BPM).mp3';
    File(playing).writeAsBytesSync(<int>[0]);
    // BPM en el nombre, desordenados: el shuffle armonico los reordena.
    const List<int> bpms = <int>[
      128,
      92,
      140,
      100,
      120,
      96,
      136,
      88,
      124,
      104,
      132,
      112,
    ];
    songs = <String>[
      for (int i = 0; i < 12; i++)
        '${tmp.path}${_s}Tema$i (${bpms[i]} BPM).mp3',
    ];
    for (final String p in songs) {
      File(p).writeAsBytesSync(<int>[0]);
    }
  });
  tearDown(() {
    debugPersistentListsPath = null;
    try {
      tmp.deleteSync(recursive: true);
    } catch (_) {}
  });

  Future<(ProviderContainer, LiveDjNotifier)> start(String key) async {
    final ProviderContainer c = ProviderContainer(
      overrides: [
        liveDjProvider.overrideWith(
          () => _Playing('${tmp.path}${_s}sesion.json', playing),
        ),
      ],
    );
    addTearDown(c.dispose);
    final LiveDjNotifier n = c.read(liveDjProvider.notifier);
    final bool ok = await n.playSet(
      TrackSet(key, songs),
      activeKey: key,
      next: (List<String> ex) async => TrackSet(key, const <String>[]),
    );
    expect(ok, isTrue);
    return (c, n);
  }

  List<String> queueOf(ProviderContainer c) => <String>[
    for (final File f in c.read(liveDjProvider).queue) f.path,
  ];

  test(
    'Fiesta: el relleno de BPM NO reordena la cola (bloques intactos)',
    () async {
      final (ProviderContainer c, LiveDjNotifier n) = await start(
        fiestaListKey('Fiesta MIX', 'todos'),
      );
      final List<String> before = queueOf(c);
      expect(before, isNotEmpty);
      n.backfillReorderForTest();
      expect(
        queueOf(c),
        before,
        reason: 'los bloques de Fiesta no se desarman',
      );
    },
  );

  test(
    'control: en una lista de carpeta el mismo reorden SI cambia la cola',
    () async {
      final (ProviderContainer c, LiveDjNotifier n) = await start(
        'folder:${tmp.path}',
      );
      final List<String> before = queueOf(c);
      n.backfillReorderForTest();
      expect(queueOf(c), isNot(before));
    },
  );
}
