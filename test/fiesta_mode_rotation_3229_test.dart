import 'dart:io';
import 'dart:math';

import 'package:flutter_test/flutter_test.dart';
import 'package:gatomix/core/folder_sets.dart';
import 'package:gatomix/core/persistent_lists.dart';

// 3.2.29 Modo Fiesta: una estacion con varios generos. 2026-12-09 (Gabriel
// pt691u): ya no por sets de 8 con rotacion: una sola cola COMPLETA con los
// generos intercalados, persistente y sin repetir hasta agotar.
// Todo en %TEMP%.

String get _sep => Platform.pathSeparator;

String _src(String rel) =>
    File(rel).readAsStringSync().replaceAll('\r\n', '\n');

PersistentBuildOrder _seeded(int seed) =>
    (List<String> xs) => List<String>.from(xs)..shuffle(Random(seed));

void main() {
  late Directory tmp;
  late String listsPath;

  setUp(() {
    tmp = Directory.systemTemp.createTempSync('gmx_fiesta_3229_');
    listsPath = '${tmp.path}${_sep}DjPlaylists$_sep$kPersistentListsName';
    PersistentListsStore.debugForgetAll();
    int clock = 1000;
    debugPersistentNow = () => clock += 10;
  });

  tearDown(() {
    debugPersistentNow = null;
    PersistentListsStore.debugForgetAll();
    try {
      tmp.deleteSync(recursive: true);
    } catch (_) {}
  });

  PersistentLists open() =>
      PersistentLists(PersistentListsStore.at(listsPath), 'livedj');

  Map<String, List<String>> groups() => <String, List<String>>{
    'salsa': <String>[for (int i = 0; i < 100; i++) 'C:/b/salsa/s$i.mp3'],
    'merengue': <String>[for (int i = 0; i < 50; i++) 'C:/b/merengue/m$i.mp3'],
    'cumbia': <String>[for (int i = 0; i < 40; i++) 'C:/b/cumbia/c$i.mp3'],
  };

  test('claves por estacion y genero', () {
    expect(fiestaListKey('Bailables', 'Salsa'), 'fiesta:bailables/salsa');
    expect(fiestaSubOfKey('fiesta:bailables/salsa'), 'salsa');
    expect(fiestaSubOfKey('folder:C:/x'), isNull);
  });

  // DIF-87 (Gabriel 2026-12-10, revierte pt691u): sets por genero de 8.
  test('una sola cola completa: bloques de genero de 8', () async {
    final PersistentLists lists = open();
    await lists.store.load();
    final TrackSet s = fiestaQueueFor(
      lists,
      'bailables',
      groups(),
      buildOrder: _seeded(3),
    );
    expect(s.owner, fiestaListKey('bailables', kFiestaAllSub));
    expect(s.paths, hasLength(190));
    expect(s.paths.toSet(), hasLength(190));
    String g(String p) => p.split('/')[2];
    expect(s.paths.take(8).map(g).toSet(), hasLength(1));
    expect(s.paths.skip(8).take(8).map(g).toSet(), hasLength(1));
    expect(g(s.paths[8]), isNot(g(s.paths[7])));
    expect(
      s.paths.take(24).map(g).toSet(),
      <String>{'salsa', 'merengue', 'cumbia'},
    );
  });

  test('sin repetir hasta agotar; agotada, ciclo nuevo completo', () async {
    final PersistentLists lists = open();
    await lists.store.load();
    final TrackSet s1 = fiestaQueueFor(
      lists,
      'tropical',
      groups(),
      buildOrder: _seeded(1),
    );
    for (final String p in s1.paths) {
      expect(lists.markPlayed(s1.owner, p), isTrue);
    }
    final TrackSet s2 = fiestaQueueFor(
      lists,
      'tropical',
      groups(),
      buildOrder: _seeded(2),
    );
    expect(s2.paths, hasLength(190));
    expect(s2.paths.toSet(), s1.paths.toSet());
  });

  test('grupos por sub-genero; las generales en "otros"', () {
    final Map<String, List<String>> g = fiestaGroups(
      <String>['C:/x/s1.mp3', 'C:/x/m1.mp3', 'C:/x/z.mp3', 'C:/x/s2.mp3'],
      subOf: (String p) => p.contains('/s')
          ? 'bailables|salsa'
          : p.contains('/m')
          ? 'bailables|merengue'
          : null,
    );
    expect(g.keys.toSet(), <String>{'salsa', 'merengue', kFiestaOtherSub});
    expect(g['salsa'], hasLength(2));
  });

  test('Hub: interruptor Modo Fiesta persistente y rama de cola completa', () {
    final String hub = _src('lib/providers/vibe_hub_provider.dart');
    expect(hub, contains('final bool fiestaMode;'));
    expect(hub, contains("'fiesta': state.fiestaMode"));
    expect(hub, contains("v['fiesta'] == true"));
    expect(hub, contains('Future<void> setFiestaMode(bool on)'));
    expect(hub, contains('fiestaGroups(all)'));
    expect(hub, contains('fiestaQueueFor('));
    expect(hub, contains('dj.playSet('));
    final String view = _src('lib/ui/vibe_hub_view.dart');
    expect(view, contains('class FiestaModeButton'));
    expect(view, contains('GatoMixTheme.fire'));
    // 3.2.30: en la cabecera de Dj, Fiesta es un segmento de DjModeBar.
    expect(
      _src('lib/ui/workspaces/livedj_workspace.dart'),
      contains('DjModeBar('),
    );
    expect(
      _src('lib/providers/dj_ui_provider.dart'),
      contains('await hub.setFiestaMode(true);'),
    );
  });
}
