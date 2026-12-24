import 'dart:math';

import 'genre_stations.dart'
    show kStationStoreWarm, stationPathKey, stationSmartShuffle, trackBlockKey;
import 'livedj_order.dart' show HarmonicDna, harmonicDnaOf, harmonicKeyOf;
import 'persistent_lists.dart';
import 'queue_bpm.dart' show memoryBpm, preloadQueueBpmAsync, preloadQueueBpmFromStore;

/// 3.2.29 Sets por carpeta y Modo Fiesta. Dart puro: arma los sets de
/// [kFolderSetSize] pistas desde las listas persistentes (`folder:<ruta>` y
/// `fiesta:<estacion>/<sub>`), sin repetir hasta agotar y retomando donde
/// quedo. No toca decks, fundidos, rampas ni preRoll.

/// Pistas por set (una carpeta elegida o un genero del Modo Fiesta).
const int kFolderSetSize = 8;

/// Grupo sin sub-genero propio en el Modo Fiesta.
const String kFiestaOtherSub = 'otros';

/// Sin tope (conservado por compatibilidad de API; las colas usan sets de 8 de v3.2.44).
const int kFolderQueueAll = 1 << 30;

/// Lista unica del Modo Fiesta (compatibilidad de API).
const String kFiestaAllSub = 'todos';

/// DIF-87: tope de un set por genero en Fiesta.
const int kFiestaBlockSize = 8;

/// DIF-87: mix largos (> ~15 min).
const String kFiestaLongMixSub = 'Mix largo';

/// DIF-87: pistas sin genero conocido.
const String kFiestaUnknownSub = 'Otros';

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

String fiestaThemeSub(Iterable<String> subs) {
  final List<String> s = <String>{
    for (final String x in subs)
      if (x.trim().isNotEmpty) x.trim().toLowerCase(),
  }.toList()..sort();
  return s.isEmpty ? kFiestaAllSub : s.join('+');
}


/// Genero (`<sub>`) de una clave [fiestaListKey]; null si no lo es.
String? fiestaSubOfKey(String? key) {
  if (key == null || !key.startsWith('fiesta:')) return null;
  final int slash = key.indexOf('/');
  return slash < 0 ? null : key.substring(slash + 1);
}

/// Hasta [size] pendientes de [pending] (en su orden), sin [exclude] (por
/// clave de ruta) ni repetidas.
List<String> takeFolderSet(
  List<String> pending, {
  Iterable<String> exclude = const <String>[],
  int size = kFolderSetSize,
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

/// Siguiente set de la lista [key] con las pistas [all]. Retoma en la
/// siguiente pendiente; las de [exclude] (la que suena, la cola) no entran.
/// Si no queda ninguna pendiente fuera de [exclude], la lista se reinicia
/// (ciclo nuevo con [buildOrder]) y el set sale del ciclo nuevo.
List<String> nextListSet(
  PersistentLists lists,
  String key,
  List<String> all, {
  required PersistentBuildOrder buildOrder,
  Iterable<String> exclude = const <String>[],
  int size = kFolderSetSize,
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

/// Orden dentro del set por energia (BPM, Camelot, ADN) con las reglas de
/// 3.2.28; con menos de 2 BPM conocidos queda como vino de la lista.
List<String> folderSetOrder(
  List<String> set, {
  String? after,
  Random? rng,
  double Function(String path)? bpmOf,
  String? Function(String path)? keyOf,
  HarmonicDna? Function(String path)? dnaOf,
}) {
  if (set.length < 2 || bpmOf == null) return List<String>.from(set);
  var known = 0;
  for (final String p in set) {
    if (bpmOf(p) > 0) known++;
  }
  if (known < 2) return List<String>.from(set);
  return stationSmartShuffle(
    set,
    rng ?? Random(),
    after: after,
    blockOf: (_) => null,
    bpmOf: bpmOf,
    keyOf: keyOf,
    dnaOf: dnaOf,
  );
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

/// Modo Fiesta: siguiente genero. El que hace mas tiempo no suena
/// ([lastUsedMs], 0 = nunca), distinto de [current] si hay otro; empate por
/// nombre. Con un solo genero devuelve ese.
String? fiestaNextSub(Map<String, int> lastUsedMs, {String? current}) {
  if (lastUsedMs.isEmpty) return null;
  final List<String> subs = lastUsedMs.keys.toList()..sort();
  String? best;
  for (final String s in subs) {
    if (subs.length > 1 && s == current) continue;
    if (best == null || lastUsedMs[s]! < lastUsedMs[best]!) best = s;
  }
  return best ?? subs.first;
}

/// Modo Fiesta: siguiente set de [station]. Elige el genero con
/// [fiestaNextSub] (fecha de su lista persistente), toma sus proximas
/// [size] sin repetir (ciclo por genero) y las ordena con [order].
/// [current] es el genero del set anterior.
TrackSet fiestaNextSet(
  PersistentLists lists,
  String station,
  Map<String, List<String>> groups, {
  required PersistentBuildOrder buildOrder,
  String? current,
  Iterable<String> exclude = const <String>[],
  int size = kFolderSetSize,
  List<String> Function(List<String> set)? order,
}) {
  final Map<String, int> used = <String, int>{
    for (final MapEntry<String, List<String>> e in groups.entries)
      if (e.value.isNotEmpty)
        e.key: lists.get(fiestaListKey(station, e.key))?.updatedAtMs ?? 0,
  };
  final List<String> ex = List<String>.from(exclude);
  String? sub = fiestaNextSub(used, current: current);
  while (sub != null) {
    final String key = fiestaListKey(station, sub);
    final List<String> set = nextListSet(
      lists,
      key,
      groups[sub]!,
      buildOrder: buildOrder,
      exclude: ex,
      size: size,
    );
    if (set.isNotEmpty) {
      return TrackSet(key, order == null ? set : order(set));
    }
    used.remove(sub);
    sub = used.isEmpty ? null : fiestaNextSub(used, current: current);
  }
  return const TrackSet('', <String>[]);
}

/// Orden de las listas nuevas de sets (Smart Shuffle de 3.1.70/3.2.1).
List<String> folderSetBuildOrder(List<String> xs) =>
    stationSmartShuffle(xs, Random());

/// BPM y ADN del set a memoria, con tope [kDnaWarmWait]. Nunca falla.
Future<void> warmFolderSet(List<String> set) async {
  if (set.isEmpty) return;
  try {
    preloadQueueBpmFromStore(set);
  } catch (_) {}
  try {
    await preloadQueueBpmAsync(set).timeout(
      const Duration(seconds: 2),
      onTimeout: () {},
    );
  } catch (_) {}
}

/// Orden de energia del set con lo que ya esta en memoria (sin disco).
List<String> folderSetEnergyOrder(List<String> set, {String? after}) =>
    folderSetOrder(
      set,
      after: after,
      bpmOf: memoryBpm,
      keyOf: harmonicKeyOf,
      dnaOf: harmonicDnaOf,
    );

/// Set de la carpeta [key] listo para la cola: siguiente de su lista
/// persistente, calentado ([warm]) y ordenado por energia. Con [keepHead]
/// la primera (la retomada) queda primera.
Future<TrackSet> folderSetFor(
  PersistentLists lists,
  String key,
  List<String> all, {
  List<String> exclude = const <String>[],
  bool keepHead = false,
  bool warm = true,
  bool energyOrder = true,
  PersistentBuildOrder buildOrder = folderSetBuildOrder,
}) async {
  final List<String> raw = nextListSet(
    lists,
    key,
    all,
    buildOrder: buildOrder,
    exclude: exclude,
  );
  if (raw.isEmpty) return TrackSet(key, const <String>[]);
  if (!energyOrder) return TrackSet(key, raw);
  if (warm) await warmFolderSet(raw);
  final String? after = exclude.isEmpty ? null : exclude.first;
  final List<String> ordered = keepHead
      ? <String>[
          raw.first,
          ...folderSetEnergyOrder(raw.sublist(1), after: raw.first),
        ]
      : folderSetEnergyOrder(raw, after: after);
  return TrackSet(key, ordered);
}

/// Modo Fiesta: siguiente set de [station] calentado y ordenado por
/// energia (ver [fiestaNextSet]).
Future<TrackSet> fiestaSetFor(
  PersistentLists lists,
  String station,
  Map<String, List<String>> groups, {
  String? current,
  List<String> exclude = const <String>[],
  bool warm = true,
  bool energyOrder = true,
  PersistentBuildOrder buildOrder = folderSetBuildOrder,
}) async {
  final TrackSet raw = fiestaNextSet(
    lists,
    station,
    groups,
    buildOrder: buildOrder,
    current: current,
    exclude: exclude,
  );
  if (raw.isEmpty) return raw;
  if (!energyOrder) return raw;
  if (warm) await warmFolderSet(raw.paths);
  return TrackSet(
    raw.owner,
    folderSetEnergyOrder(
      raw.paths,
      after: exclude.isEmpty ? null : exclude.first,
    ),
  );
}

// ---- Compatibilidad API post-3.2.44 (conservadas para UI/carpetas madre) ----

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

/// DIF-87 (Gabriel 2026-12-10, revierte pt691u): como un DJ de fiesta, SETS
/// por genero de hasta [size] canciones. No cambia de genero antes de
/// cerrar el bloque mientras a ese genero le queden canciones. Por rondas:
/// cada genero pone un bloque (primero el de mas pendientes) antes de que
/// otro repita. Dentro del
/// bloque, BPM ascendente si todas tienen BPM medido. Los mix largos
/// ([kFiestaLongMixSub]) van de a uno entre bloques.
List<String> fiestaBlocks(
  Map<String, List<String>> groups,
  PersistentBuildOrder order, {
  int size = kFiestaBlockSize,
  double Function(String path) bpmOf = memoryBpm,
}) {
  final List<String> subs = groups.keys.toList()..sort();
  final Map<String, List<String>> left = <String, List<String>>{
    for (final String s in subs)
      if (groups[s]!.isNotEmpty) s: order(List<String>.from(groups[s]!)),
  };
  final List<String> out = <String>[];
  String? last;
  // Ronda: cada genero pone su bloque antes de que otro repita.
  final Set<String> round = <String>{};
  while (left.isNotEmpty) {
    if (left.keys.every(round.contains)) round.clear();
    String? pick;
    for (final String s in subs) {
      final List<String>? xs = left[s];
      if (xs == null || round.contains(s)) continue;
      if (s == last && left.length > 1) continue;
      if (pick == null || xs.length > left[pick]!.length) pick = s;
    }
    pick ??= left.keys.first;
    round.add(pick);
    final List<String> xs = left[pick]!;
    final int n = min(pick == kFiestaLongMixSub ? 1 : size, xs.length);
    final List<String> block = xs.sublist(0, n);
    xs.removeRange(0, n);
    if (xs.isEmpty) left.remove(pick);
    if (block.every((String p) => bpmOf(p) > 0)) {
      final List<int> ix = List<int>.generate(block.length, (int i) => i);
      ix.sort((int a, int b) {
        final int c = bpmOf(block[a]).compareTo(bpmOf(block[b]));
        return c != 0 ? c : a.compareTo(b);
      });
      out.addAll(<String>[for (final int i in ix) block[i]]);
    } else {
      out.addAll(block);
    }
    last = pick;
  }
  return out;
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
  String sub = kFiestaAllSub,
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
    return fiestaBlocks(g, buildOrder);
  }

  final String key = fiestaListKey(station, sub);
  return TrackSet(
    key,
    nextListSet(lists, key, all, buildOrder: order, exclude: exclude),
  );
}

/// Orden de las listas nuevas (Smart Shuffle de 3.1.70/3.2.1).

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

String _folderNorm(String p) {
  String s = p.replaceAll('\\', '/').toLowerCase();
  while (s.length > 1 && s.endsWith('/')) {
    s = s.substring(0, s.length - 1);
  }
  return s;
}

String _trimSep(String p) {
  String s = p;
  while (s.length > 1 && (s.endsWith('/') || s.endsWith('\\'))) {
    s = s.substring(0, s.length - 1);
  }
  return s;
}

/// Carpeta madre de [dir]: su carpeta de primer nivel bajo [root] (la ruta
/// real, con el separador que traiga). Null si [dir] es [root] o no esta
/// debajo.
String? motherFolderOf(String root, String dir) {
  final String r = _trimSep(root);
  final String d = _trimSep(dir);
  final String rn = _folderNorm(r);
  final String dn = _folderNorm(d);
  if (dn.length <= rn.length || !dn.startsWith('$rn/')) return null;
  final String rest = d.substring(r.length + 1);
  final int cut = rest.indexOf(RegExp(r'[\\/]'));
  return cut < 0 ? d : d.substring(0, r.length + 1 + cut);
}

/// Subcarpetas excluidas (✗) de [mother] en [excluded] (clave normalizada).
List<String> motherExcludedOf(
  Map<String, List<String>> excluded,
  String mother,
) => excluded[_folderNorm(mother)] ?? const <String>[];

/// true si [sub] de [mother] esta excluida (✗).
bool motherSubExcluded(
  Map<String, List<String>> excluded,
  String mother,
  String sub,
) {
  final String k = _folderNorm(sub);
  return motherExcludedOf(
    excluded,
    mother,
  ).any((String s) => _folderNorm(s) == k);
}

/// Alterna ✓/✗ de [sub] dentro de [mother]. Devuelve el mapa nuevo.
Map<String, List<String>> motherToggleExcluded(
  Map<String, List<String>> excluded,
  String mother,
  String sub,
) {
  final String mk = _folderNorm(mother);
  final String sk = _folderNorm(sub);
  final List<String> cur = <String>[...?excluded[mk]];
  final int at = cur.indexWhere((String s) => _folderNorm(s) == sk);
  if (at >= 0) {
    cur.removeAt(at);
  } else {
    cur.add(_trimSep(sub));
  }
  final Map<String, List<String>> out = <String, List<String>>{
    for (final MapEntry<String, List<String>> e in excluded.entries)
      if (e.key != mk) e.key: e.value,
  };
  if (cur.isNotEmpty) out[mk] = cur;
  return out;
}

/// Canciones de la madre sin las de sus subcarpetas excluidas (todas las
/// demas, a cualquier profundidad, y las sueltas de la madre).
List<String> motherFolderTracks(
  List<String> all,
  Iterable<String> excludedSubs,
) {
  final List<String> ex = <String>[
    for (final String s in excludedSubs) '${_folderNorm(s)}/',
  ];
  if (ex.isEmpty) return List<String>.from(all);
  return <String>[
    for (final String p in all)
      if (!ex.any((String e) => _folderNorm(p).startsWith(e))) p,
  ];
}

/// Cola COMPLETA de la madre [key] con [all]: la pista con que arranca
/// ([current], la retomada con su segundo si nada suena) y el resto. Retoma
/// donde quedo sin rearmar; agotada, ciclo nuevo con [buildOrder].
({String? current, int positionMs, List<String> queue}) motherFolderPlan(
  PersistentLists lists,
  String key,
  List<String> all, {
  Iterable<String> exclude = const <String>[],
  PersistentBuildOrder buildOrder = folderSetBuildOrder,
}) {
  final List<String> q = nextListSet(
    lists,
    key,
    all,
    buildOrder: buildOrder,
    exclude: exclude,
  );
  if (q.isEmpty) {
    return (current: null, positionMs: 0, queue: const <String>[]);
  }
  final PersistentList? saved = lists.get(key);
  final String? sc = saved?.currentPath;
  final int pos =
      sc != null && persistentPathKey(sc) == persistentPathKey(q.first)
      ? saved!.positionMs
      : 0;
  return (current: q.first, positionMs: pos, queue: q.sublist(1));
}
