
// 2026-12-24 (Gabriel 11:21): regla doble para las nuevas de Internet en
// Musica del Momento. Usa los datos reales de la laptop (solo lectura):
// DESCUBRE\.gatomix.json, curator_inbox.json y la lista bailable.
import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:gatomix/core/fiesta_dance_store.dart' show FiestaFeatureCache;
import 'package:gatomix/core/gatomix_store.dart' show warmTrackDnaFor;
import 'package:gatomix/core/genre_stations.dart';
import 'package:gatomix/core/queue_bpm.dart' show memoryBpm, preloadQueueBpmFromStore;
import 'package:gatomix/core/track_energy.dart' show EnergyScale;
import 'package:gatomix/services/smart_discovery_service.dart' show CuratorEntry, CuratorStatus;

// En el runner Linux del CI no existe USERPROFILE: se usa HOME.
String get music =>
    (Platform.environment['USERPROFILE'] ??
        Platform.environment['HOME'] ??
        '') +
    r'\Music';

CuratorEntry? inboxEntry(String fileName) {
  final File f = File(music + r'\DESCUBRE\curator_inbox.json');
  final Map<String, dynamic> j = json.decode(f.readAsStringSync()) as Map<String, dynamic>;
  for (final dynamic e in j['entries'] as List<dynamic>) {
    final Map<String, dynamic> m = e as Map<String, dynamic>;
    final String file = m['file'] as String? ?? '';
    if (file.split(Platform.pathSeparator).last == fileName) {
      return CuratorEntry(
        id: m['id'] as String? ?? '',
        title: m['title'] as String? ?? '',
        genre: m['genre'] as String? ?? '',
        file: file,
        status: CuratorStatus.pending,
        addedAt: m['addedAt'] as String? ?? '',
        stationId: m['stationId'] as String?,
        subGenreId: m['subGenreId'] as String?,
      );
    }
  }
  return null;
}

MapEntry<String, String>? subOf(CuratorEntry? e) => e == null
    ? null
    : stationSubOfCurator(
        stationId: e.stationId,
        subGenreId: e.subGenreId,
        genre: e.genre,
        title: e.title,
      );

void main() {
  final String risk = music + r'\DESCUBRE\Bruno Mars - Risk It All.mp3';
  final String una = music + r'\DESCUBRE\Ozuna - Una Aventura.mp3';
  final bool real =
      File(risk).existsSync() &&
      File(una).existsSync() &&
      File(music + r'\DESCUBRE\curator_inbox.json').existsSync() &&
      File(music + r'\DjPlaylists\gatomix_genre_sessions.json').existsSync();
  final Object skipReal = real ? false : 'sin datos reales de DESCUBRE en esta maquina';

  test('regla doble: solo Musica del Momento', () {
    expect(internetDoubleRuleFor('momento'), isTrue);
    for (final String s in <String>['baladas', 'ochenteras', 'tropical', 'rock', 'fiesta']) {
      expect(internetDoubleRuleFor(s), isFalse, reason: s);
    }
    expect(stationOwnSubs('momento'), <String>{'Pop', 'Reggaetón', 'HipHop', 'Electrónica', 'R&B'});
  });

  test('regla doble: logica', () {
    const MapEntry<String, String> pop = MapEntry<String, String>('momento', 'Pop');
    const MapEntry<String, String> reg = MapEntry<String, String>('momento', 'Reggaetón');
    const MapEntry<String, String> otras = MapEntry<String, String>('momento', 'Todas las Demás Nuevas');
    InternetDoubleRule c(MapEntry<String, String>? s, int? l, double? p) =>
        internetDoubleRuleCheck('momento', 'x.mp3', sub: s, level: l, danceProb: p);
    expect(c(pop, 1, 0.146), InternetDoubleRule.ballad);
    expect(c(reg, 5, 0.998), InternetDoubleRule.allow);
    expect(c(pop, 2, 0.9), InternetDoubleRule.allow, reason: 'nivel bajo pero bailable');
    expect(c(pop, 6, 0.2), InternetDoubleRule.allow, reason: 'poco bailable pero energia alta');
    expect(c(pop, 2, 0.49), InternetDoubleRule.ballad);
    expect(c(pop, 3, 0.1), InternetDoubleRule.allow);
    expect(c(pop, null, 0.1), InternetDoubleRule.noData);
    expect(c(pop, 1, null), InternetDoubleRule.noData);
    expect(c(otras, 8, 0.9), InternetDoubleRule.otherSub);
    expect(c(null, 8, 0.9), InternetDoubleRule.otherSub);
  });

  test('datos reales: Risk It All no entra, Ozuna - Una Aventura si', () async {
    // Sin calentar: como antes, el nivel de las nuevas no esta en memoria.
    // Luego se cargan del disco como hace _pumpDiscoveryOnce.
    await warmTrackDnaFor(<String>[risk, una]);
    EnergyScale.load();
    preloadQueueBpmFromStore(<String>[risk, una]);
    final CuratorEntry? er = inboxEntry('Bruno Mars - Risk It All.mp3');
    final CuratorEntry? eu = inboxEntry('Ozuna - Una Aventura.mp3');
    expect(er, isNotNull);
    expect(eu, isNotNull);
    final int? lr = radioEnergyDnaOf(risk)?.energyLevel;
    final int? lu = radioEnergyDnaOf(una)?.energyLevel;
    final double? pr = FiestaFeatureCache.peekProb(risk);
    final double? pu = FiestaFeatureCache.peekProb(una);
    final InternetDoubleRule vr = internetDoubleRuleCheck('momento', risk, sub: subOf(er), level: lr, danceProb: pr);
    final InternetDoubleRule vu = internetDoubleRuleCheck('momento', una, sub: subOf(eu), level: lu, danceProb: pu);
    // ignore: avoid_print
    print('RESULT REAL Risk It All sub=' + subOf(er).toString() + ' nivel=' + lr.toString() + ' bailable=' + pr.toString() + ' bpm=' + memoryBpm(risk).toString() + ' -> ' + vr.toString());
    // ignore: avoid_print
    print('RESULT REAL Una Aventura sub=' + subOf(eu).toString() + ' nivel=' + lu.toString() + ' bailable=' + pu.toString() + ' bpm=' + memoryBpm(una).toString() + ' -> ' + vu.toString());
    expect(lr, 1);
    expect(pr, isNotNull);
    expect(pr! < 0.5, isTrue);
    expect(vr, InternetDoubleRule.ballad);
    expect(lu, 5);
    expect(vu, InternetDoubleRule.allow);
  }, skip: skipReal);

  test('datos reales: estacion de 148, que marca la regla doble', () async {
    final String tmp =
        (Platform.environment['TEMP'] ?? Directory.systemTemp.path) +
        r'\gmx_salto\seq_info.json';
    if (!File(tmp).existsSync()) {
      // ignore: avoid_print
      print('RESULT sin seq_info');
      return;
    }
    final List<dynamic> rows = json.decode(File(tmp).readAsStringSync()) as List<dynamic>;
    final List<String> paths = <String>[for (final dynamic r in rows) (r as Map<String, dynamic>)['p'] as String];
    await warmTrackDnaFor(paths);
    EnergyScale.load();
    final List<String> marked = <String>[];
    final List<String> noData = <String>[];
    for (final String p in paths) {
      final int? l = radioEnergyDnaOf(p)?.energyLevel;
      final double? pr = FiestaFeatureCache.peekProb(p);
      final String tag = (p.toLowerCase().contains(r'\descubre\') ? '[Internet] ' : '') + p.split(Platform.pathSeparator).last;
      if (l == null || pr == null) {
        noData.add(tag + ' nivel=' + l.toString() + ' bailable=' + pr.toString());
      } else if (l <= kDoubleRuleBalladMaxLevel && pr < kDoubleRuleBalladMaxDanceProb) {
        marked.add(tag + ' nivel=' + l.toString() + ' bailable=' + pr.toStringAsFixed(3));
      }
    }
    // ignore: avoid_print
    print('RESULT ESTACION pistas=' + paths.length.toString() + ' baladas regla doble=' + marked.length.toString() + ' sin datos=' + noData.length.toString());
    for (final String m in marked) {
      // ignore: avoid_print
      print('RESULT BALADA ' + m);
    }
    for (final String m in noData) {
      // ignore: avoid_print
      print('RESULT SIN_DATOS ' + m);
    }
  });

  test('datos reales: reparto de las nuevas con datos cargados', () async {
    await warmTrackDnaFor(<String>[risk, una]);
    EnergyScale.load();
    preloadQueueBpmFromStore(<String>[risk, una]);
    final String ses = music + r'\DjPlaylists\gatomix_genre_sessions.json';
    final Map<String, dynamic> d = json.decode(File(ses).readAsStringSync()) as Map<String, dynamic>;
    final Map<String, dynamic> m = (d['stations'] as Map<String, dynamic>)['momento'] as Map<String, dynamic>;
    final List<String> lib = <String>[
      for (final dynamic p in <dynamic>[...?m['playedPaths'] as List<dynamic>?, m['currentTrackPath'], ...?m['remainingQueuePaths'] as List<dynamic>?])
        if (p is String && !p.toLowerCase().contains(r'\descubre\')) p,
    ];
    preloadQueueBpmFromStore(lib);
    await warmTrackDnaFor(lib);
    final List<String> queue = lib.sublist(1, 12);
    final List<String> ord = discoveryOrderForSlots(
      queue,
      <String>[risk, una],
      every: 2,
      bpmOf: memoryBpm,
      levelOf: (String p) => radioEnergyDnaOf(p)?.energyLevel,
    );
    // ignore: avoid_print
    print('RESULT REPARTO con datos: ' + ord.map((String p) => p.split(Platform.pathSeparator).last + ' E' + (radioEnergyDnaOf(p)?.energyLevel).toString() + ' b' + memoryBpm(p).toString()).join(' | '));
    // ignore: avoid_print
    print('RESULT REPARTO vecinos: ' + queue.take(4).map((String p) => p.split(Platform.pathSeparator).last + ' E' + (radioEnergyDnaOf(p)?.energyLevel).toString()).join(' | '));
  }, skip: skipReal);
}
