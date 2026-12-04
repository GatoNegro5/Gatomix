import 'dart:io';

import 'audio_path.dart' show audioPathKey;
import 'gatomix_store.dart' show GatomixStore, peekTrackDna, readDjMetadata;
import 'livedj_order.dart' show camelotFromPath;
import 'track_energy.dart' show kCamelotUnknown;

/// Tonalidad Camelot de una pista para las colas de Radio y Fiesta.
///
/// Misma prioridad y mismo resultado que `harmonicKeyOf` (Automix):
/// nombre de archivo -> espejo DNA (`peekTrackDna`, solo memoria) ->
/// `.gatomix.json` (`djMetadata`: ruta exacta en la cadena de carpetas y
/// luego el mismo nombre de archivo). La diferencia es el costo: el tercer
/// paso usa un indice por carpeta (se arma una vez por carpeta y por
/// `GatomixStore.generation`); `harmonicKeyOf` recorre todas las entradas
/// del JSON por pista (N^2: 2000 pistas sin clave ~7,7 s medidos en el hilo
/// de UI) y vive en archivos congelados (livedj_order.dart, queue_bpm.dart).
String? stationKeyOf(String path) {
  if (path.isEmpty) return null;
  final String? named = camelotFromPath(path);
  if (named != null && named.isNotEmpty) return named;
  final String? dnaKey = peekTrackDna(path)?.camelot;
  if (dnaKey != null &&
      dnaKey.trim().isNotEmpty &&
      dnaKey.trim() != kCamelotUnknown) {
    final String? parsed = _norm(dnaKey);
    if (parsed != null) return parsed;
  }
  final String? stored = _stored(path);
  if (stored == null) return null;
  return _norm(stored);
}

String? _norm(String raw) {
  final RegExpMatch? m = RegExp(r'^(\d{1,2})\s*([abAB])$').firstMatch(raw.trim());
  if (m == null) return null;
  final int n = int.parse(m.group(1)!);
  if (n < 1 || n > 12) return null;
  return '$n${m.group(2)!.toUpperCase()}';
}

/// Primera clave no vacia de un `djMetadata`, por ruta normalizada y por
/// nombre de archivo, en el orden del mapa.
class _DirKeys {
  _DirKeys(Map<String, dynamic> map) {
    for (final MapEntry<String, dynamic> e in map.entries) {
      final dynamic v = e.value;
      if (v is! Map || v['key'] is! String) continue;
      final String s = (v['key'] as String).trim();
      if (s.isEmpty) continue;
      byPath.putIfAbsent(audioPathKey(e.key), () => s);
      byName.putIfAbsent(_baseName(e.key), () => s);
    }
  }

  final Map<String, String> byPath = <String, String>{};
  final Map<String, String> byName = <String, String>{};
}

String _baseName(String p) =>
    p.replaceAll('\\', '/').split('/').last.toLowerCase();

int _gen = -1;
final Map<String, List<_DirKeys>> _chains = <String, List<_DirKeys>>{};

/// Cadena de carpetas (la de la pista y hasta 5 padres) con `djMetadata`.
List<_DirKeys> _chainOf(String dir) {
  if (_gen != GatomixStore.generation) {
    _gen = GatomixStore.generation;
    _chains.clear();
  }
  final List<_DirKeys>? hit = _chains[dir];
  if (hit != null) return hit;
  final List<_DirKeys> out = <_DirKeys>[];
  Directory cursor = Directory(dir);
  for (int depth = 0; depth < 6; depth++) {
    final Map<String, dynamic> m = readDjMetadata(cursor.path);
    if (m.isNotEmpty) out.add(_DirKeys(m));
    final Directory parent = cursor.parent;
    if (parent.path == cursor.path) break;
    cursor = parent;
  }
  _chains[dir] = out;
  return out;
}

String? _stored(String path) {
  final List<_DirKeys> chain = _chainOf(File(path).parent.path);
  if (chain.isEmpty) return null;
  final String key = audioPathKey(path);
  for (final _DirKeys d in chain) {
    final String? k = d.byPath[key];
    if (k != null) return k;
  }
  final String name = _baseName(path);
  for (final _DirKeys d in chain) {
    final String? k = d.byName[name];
    if (k != null) return k;
  }
  return null;
}