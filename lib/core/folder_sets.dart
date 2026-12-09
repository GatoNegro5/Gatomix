import 'dart:math';

import 'genre_stations.dart'
    show kStationStoreWarm, stationPathKey, stationSmartShuffle, trackBlockKey;
import 'livedj_order.dart' show harmonicDnaOf, harmonicKeyOf;
import 'persistent_lists.dart';
import 'queue_bpm.dart' show memoryBpm, preloadQueueBpmFromStore;

/// 3.2.29 Sets por carpeta y Modo Fiesta. Dart puro: arma la cola desde las
/// listas persistentes (`folder:<ruta>` y `fiesta:<estacion>/todos`), sin
/// repetir hasta agotar y retomando donde quedo. No toca decks, fundidos,
/// rampas ni preRoll.
/// 2026-12-09 (Gabriel pt691u): "nunca traigas canciones de 20 en 20 eso
/// causa muchos problemas". Ya no hay sets de 8: la cola es la lista
/// COMPLETA de pendientes de la carpeta (o de la estacion en Fiesta). Cada
/// lista guarda su orden y su punto; solo cuando se acabo entera se arma de
/// nuevo con otro shuffle.

/// Sin tope: la cola lleva todas las pendientes.
const int kFolderQueueAll = 1 << 30;

/// Grupo sin sub-genero propio en el Modo Fiesta.
const String kFiestaOtherSub = 'otros';

/// Lista unica del Modo Fiesta con todos sus generos intercalados.
const String kFiestaAllSub = 'todos';

/// Set listo para la cola: [owner] es la clave de la lista persistente que
/// anota como sonadas sus pistas.
class TrackSet {
  const TrackSet(this.owner, this.paths);
  final String owner;
  final List<String> paths;
  bool get isEmpty => paths.isEmpty;
}

/// Clave persistente de un genero del Modo Fiesta de [station].
String fiestaListKey(String station, String sub) =>
    'fiesta:${station.trim().toLowerCase()}/${sub.trim().toLowerCase()}';

/// Genero (`<sub>`) de una clave [fiestaListKey]; null si no lo es.
String? fiestaSubOfKey(String? key) {
  if (key == null || !key.startsWith('fiesta:')) return null;
  final int slash = key.indexOf('/');
  return slash < 0 ? null : key.substring(slash + 1);
}

/// Pendientes de [pending] (en su orden, todas salvo [size]), sin [exclude]
/// (por clave de ruta) ni repetidas.
List<String> takeFolderSet(
  List<String> pending, {
  Iterable<String> exclude = const <String>[],
  int size = kFolderQueueAll,
}) {
  final Set<String> skip = <String>{
    for (final String p in exclude) persistentPathKey(p),
  };
  final List<String> out = <String>[];
  for (final String p in pending) {
    if (out.length >= size) break;
    if (skip.add(persistentPathKey(p))) out.add(p);
  }
  return out;
}

/// Cola completa de la lista [key] con las pistas [all]: todas las
/// pendientes desde la siguiente; las de [exclude] (la que suena) no entran.
/// Si no queda ninguna pendiente fuera de [exclude], la lista se reinicia
/// (ciclo nuevo con [buildOrder], "shuffle 2") y la cola sale del ciclo nuevo.
List<String> nextListSet(
  PersistentLists lists,
  String key,
  List<String> all, {
  required PersistentBuildOrder buildOrder,
  Iterable<String> exclude = const <String>[],
  int size = kFolderQueueAll,
}) {
  if (all.isEmpty) return const <String>[];
  final List<String> ex = List<String>.from(exclude);
  final PersistentPlan plan = lists.planOrResume(key, all, buildOrder);
  List<String> set = takeFolderSet(plan.queue, exclude: ex, size: size);
  if (set.isEmpty && !plan.fresh) {
    lists.reset(key);
    final PersistentPlan again = lists.planOrResume(key, all, buildOrder);
    set = takeFolderSet(again.queue, exclude: ex, size: size);
  }
  return set;
}

/// Cola tras elegir un set con musica sonando: [pinned] (siguiente ya
/// comprometida por el preRoll) primero y luego el set. Nunca la que suena
/// ni repetidas; nada del set anterior.
List<String> folderSetQueue({
  required List<String> set,
  String? current,
  List<String> pinned = const <String>[],
}) {
  final Set<String> seen = <String>{
    if (current != null) persistentPathKey(current),
  };
  final List<String> out = <String>[];
  for (final String p in <String>[...pinned, ...set]) {
    if (p.isEmpty) continue;
    if (seen.add(persistentPathKey(p))) out.add(p);
  }
  return out;
}

/// Modo Fiesta: pistas de la estacion por sub-genero (las generales en
/// [kFiestaOtherSub]), en orden de ruta dentro de cada grupo.
Map<String, List<String>> fiestaGroups(
  List<String> all, {
  String? Function(String path)? subOf,
}) {
  final String? Function(String) f = subOf ?? trackBlockKey;
  final Map<String, List<String>> out = <String, List<String>>{};
  final Set<String> seen = <String>{};
  for (final String p in all) {
    if (!seen.add(stationPathKey(p))) continue;
    final String? raw = f(p);
    String sub = kFiestaOtherSub;
    if (raw != null && raw.isNotEmpty) {
      final int bar = raw.indexOf('|');
      sub = bar >= 0 ? raw.substring(bar + 1) : raw;
    }
    out.putIfAbsent(sub, () => <String>[]).add(p);
  }
  for (final List<String> g in out.values) {
    g.sort();
  }
  return out;
}

/// Modo Fiesta: [groups] (genero -> pistas) en una sola cola intercalada.
/// Cada genero se baraja con [order] y sus pistas se reparten parejo a lo
/// largo de toda la cola (posicion (i + 0.5) / n), sin lotes por genero.
List<String> fiestaInterleave(
  Map<String, List<String>> groups,
  PersistentBuildOrder order,
) {
  final List<String> subs = groups.keys.toList()..sort();
  final List<(double, int, String)> slots = <(double, int, String)>[];
  for (int g = 0; g < subs.length; g++) {
    final List<String> xs = groups[subs[g]]!;
    if (xs.isEmpty) continue;
    final List<String> mixed = order(List<String>.from(xs));
    for (int i = 0; i < mixed.length; i++) {
      slots.add(((i + 0.5) / mixed.length, g, mixed[i]));
    }
  }
  slots.sort(((double, int, String) a, (double, int, String) b) {
    final int c = a.$1.compareTo(b.$1);
    return c != 0 ? c : a.$2.compareTo(b.$2);
  });
  return <String>[for (final (double, int, String) s in slots) s.$3];
}

/// Modo Fiesta: cola COMPLETA de [station] con todos sus generos
/// intercalados ([fiestaInterleave]) en la lista persistente
/// `fiesta:<estacion>/todos`. Retoma donde quedo; agotada, ciclo nuevo.
TrackSet fiestaQueueFor(
  PersistentLists lists,
  String station,
  Map<String, List<String>> groups, {
  PersistentBuildOrder buildOrder = folderSetBuildOrder,
  Iterable<String> exclude = const <String>[],
}) {
  final Map<String, String> subOf = <String, String>{};
  final List<String> all = <String>[];
  for (final MapEntry<String, List<String>> e in groups.entries) {
    for (final String p in e.value) {
      final String k = persistentPathKey(p);
      if (subOf.containsKey(k)) continue;
      subOf[k] = e.key;
      all.add(p);
    }
  }
  List<String> order(List<String> xs) {
    final Map<String, List<String>> g = <String, List<String>>{};
    for (final String p in xs) {
      g
          .putIfAbsent(
            subOf[persistentPathKey(p)] ?? kFiestaOtherSub,
            () => <String>[],
          )
          .add(p);
    }
    return fiestaInterleave(g, buildOrder);
  }

  final String key = fiestaListKey(station, kFiestaAllSub);
  return TrackSet(
    key,
    nextListSet(lists, key, all, buildOrder: order, exclude: exclude),
  );
}

/// Orden de las listas nuevas (Smart Shuffle de 3.1.70/3.2.1).
List<String> folderSetBuildOrder(List<String> xs) =>
    stationSmartShuffle(xs, Random());

/// Orden de una lista nueva con energia pareja (BPM guardado sin abrir los
/// MP3, Camelot y ADN en memoria). Solo al armarla: la lista guardada no se
/// reordena al volver.
List<String> folderEnergyBuildOrder(List<String> xs) {
  try {
    preloadQueueBpmFromStore(
      xs.length > kStationStoreWarm ? xs.sublist(0, kStationStoreWarm) : xs,
    );
  } catch (_) {}
  return stationSmartShuffle(
    xs,
    Random(),
    bpmOf: memoryBpm,
    keyOf: harmonicKeyOf,
    dnaOf: harmonicDnaOf,
  );
}

/// Cola COMPLETA de la carpeta [key]: todas sus pendientes desde donde
/// quedo, en el orden guardado de su lista (sin rearmar). [keepHead] queda
/// por compatibilidad (la retomada siempre va primera). Con [energyOrder]
/// una lista nueva se arma con energia pareja ([folderEnergyBuildOrder]);
/// [warm] no lee nada mas (sin tandas ni esperas). [buildOrder] manda si se
/// pasa.
Future<TrackSet> folderSetFor(
  PersistentLists lists,
  String key,
  List<String> all, {
  List<String> exclude = const <String>[],
  bool keepHead = false,
  bool warm = true,
  bool energyOrder = true,
  PersistentBuildOrder? buildOrder,
}) async {
  final PersistentBuildOrder order =
      buildOrder ??
      (energyOrder && warm ? folderEnergyBuildOrder : folderSetBuildOrder);
  return TrackSet(
    key,
    nextListSet(lists, key, all, buildOrder: order, exclude: exclude),
  );
}
