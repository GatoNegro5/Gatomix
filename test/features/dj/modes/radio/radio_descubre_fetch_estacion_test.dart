// 3.2.58 (Gabriel pt687u): lo que `_fetchFeed` devuelve a la cola de una
// estacion son SOLO las nuevas que el curador trajo para ESA estacion, aunque
// otra busqueda (la diaria, otra estacion) haya dejado pendientes entre medio.
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:gatomix/providers/vibe_hub_provider.dart';
import 'package:gatomix/services/smart_discovery_service.dart';

CuratorEntry _e(String id, String? station) => CuratorEntry(
  id: id,
  title: id,
  genre: 'x',
  file: 'D${Platform.pathSeparator}$id.mp3',
  status: CuratorStatus.pending,
  addedAt: '2026-12-09',
  stationId: station,
  subGenreId: station == null ? null : 's',
);

void main() {
  test('stationFreshArrivals: nuevas desde antes y solo de la estacion', () {
    final List<CuratorEntry> pending = <CuratorEntry>[
      _e('viejo', 'rock'),
      _e('rock1', 'rock'),
      _e('tropical1', 'tropical'),
      _e('diaria', null),
      _e('rock2', 'rock'),
    ];
    expect(
      stationFreshArrivals(
        <String>{'viejo'},
        pending,
        'rock',
        exists: (String p) => true,
      ).map((String p) => p.split(Platform.pathSeparator).last),
      <String>['rock1.mp3', 'rock2.mp3'],
    );
    expect(
      stationFreshArrivals(
        <String>{'viejo'},
        pending,
        'tropical',
        exists: (String p) => p.contains('tropical'),
      ).length,
      1,
    );
  });
}
