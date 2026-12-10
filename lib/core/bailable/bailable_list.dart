// DIF-82 (Gabriel t709u + t710u, 2026-12-09): lista unica de "bailable" que
// viaja con la musica. Un JSON oculto en la raiz de Musica con una entrada por
// cancion (ruta RELATIVA a Musica + tamano, nunca mtime: al copiar cambia la
// fecha), con el puntaje bailable, la version del modelo y la marca
// Lenta/Bailable con SU fecha. Este archivo es solo el formato y la mezcla
// (puro, sin disco): la lectura, escritura atomica y el espejo interno viven en
// `bailable_store.dart`.
import 'dart:convert';

import '../audio_path.dart';

/// Archivo principal en la raiz de Musica (oculto por el punto).
const String kBailableFileName = '.gatomix_bailable.json';

/// Temporal de la escritura atomica (temp + rename).
const String kBailableTmpName = '.gatomix_bailable.json.tmp';

const String kBailableFormat = 'gatomix-bailable';
const int kBailableSchema = 1;

/// Copias que hacen Drive, Android o Windows al copiar el archivo encima de
/// otro: `.gatomix_bailable (1).json`, `.gatomix_bailable(2).json`,
/// `.gatomix_bailable - Copy.json` / `- Copia`. El principal NO coincide.
final RegExp _copyRe = RegExp(
  r'^\.gatomix_bailable(?:\s*\(\d+\)|\s*-\s*(?:copy|copia)(?:\s*\(\d+\))?)\.json$',
  caseSensitive: false,
);

/// Cierto si [name] (solo el nombre) es una copia de la lista hecha por el
/// sistema (nunca el principal ni otro archivo).
bool isBailableCopyName(String name) => _copyRe.hasMatch(name);

/// Marcas: `always` (Bailable), `never` (Lenta) y `none` (quitada; se guarda
/// para que el quitar tambien viaje por su fecha).
const String kBailableAlways = 'always';
const String kBailableNever = 'never';
const String kBailableNone = 'none';

/// Clave de una ruta relativa: separadores `/`, NFC, sin mayusculas (Windows
/// y Android se entienden aunque difieran en mayusculas).
String bailableKeyOf(String rel) =>
    audioPathKey(rel, foldCase: true, absolute: false);

/// Una cancion en la lista.
class BailableEntry {
  const BailableEntry({
    required this.rel,
    this.size = 0,
    this.prob,
    this.feats = const <String, double>{},
    this.model = 0,
    this.analyzedMs = 0,
    this.mark,
    this.markMs = 0,
  });

  /// Ruta relativa a la raiz de Musica, con `/`.
  final String rel;

  /// Bytes del archivo analizado (0 = solo tiene marca).
  final int size;

  /// Probabilidad bailable 0-1 (null = sin analizar, solo marca).
  final double? prob;
  final Map<String, double> feats;
  final int model;
  final int analyzedMs;

  /// null (nunca marcada), `always`, `never` o `none`.
  final String? mark;
  final int markMs;

  bool get hasAnalysis => prob != null;

  /// Sin analisis ni marca: no aporta nada.
  bool get isEmpty => prob == null && mark == null;

  String get key => bailableKeyOf(rel);

  Map<String, Object> toJson() => <String, Object>{
    'p': rel,
    if (size > 0) 's': size,
    'prob': ?prob,
    if (prob != null && feats.isNotEmpty) 'f': feats,
    if (prob != null) 'm': model,
    if (prob != null) 'a': analyzedMs,
    'mk': ?mark,
    if (mark != null) 'mt': markMs,
  };

  static BailableEntry? fromJson(Object? raw) {
    if (raw is! Map) return null;
    final Object? p = raw['p'];
    if (p is! String || p.isEmpty) return null;
    final Object? prob = raw['prob'];
    final Object? mk = raw['mk'];
    final Map<String, double> feats = <String, double>{};
    final Object? f = raw['f'];
    if (f is Map) {
      for (final MapEntry<dynamic, dynamic> e in f.entries) {
        if (e.key is String && e.value is num) {
          feats[e.key as String] = (e.value as num).toDouble();
        }
      }
    }
    int asInt(Object? v) => v is num ? v.toInt() : 0;
    final BailableEntry out = BailableEntry(
      rel: p.replaceAll('\\', '/'),
      size: asInt(raw['s']),
      prob: prob is num ? prob.toDouble() : null,
      feats: feats,
      model: asInt(raw['m']),
      analyzedMs: asInt(raw['a']),
      mark: mk == kBailableAlways || mk == kBailableNever || mk == kBailableNone
          ? mk as String
          : null,
      markMs: asInt(raw['mt']),
    );
    return out.isEmpty ? null : out;
  }
}

/// Une dos entradas de la MISMA cancion (misma clave):
/// - analisis: gana el de modelo mas nuevo y luego el analizado despues (si
///   solo uno tiene, ese); un archivo con otro tamano es otro archivo y gana
///   el analisis mas reciente;
/// - marca: gana la de fecha mas nueva; si empatan, Lenta > quitada > Bailable
///   (lo seguro: lo dudoso no entra a la fiesta).
BailableEntry mergeBailableEntry(BailableEntry a, BailableEntry b) {
  BailableEntry? an;
  if (a.hasAnalysis && b.hasAnalysis) {
    if (a.model != b.model) {
      an = a.model > b.model ? a : b;
    } else if (a.analyzedMs != b.analyzedMs) {
      an = a.analyzedMs > b.analyzedMs ? a : b;
    } else {
      an = (a.prob! >= b.prob!) ? a : b;
    }
  } else if (a.hasAnalysis) {
    an = a;
  } else if (b.hasAnalysis) {
    an = b;
  }
  BailableEntry? mk;
  if (a.mark != null && b.mark != null) {
    if (a.markMs != b.markMs) {
      mk = a.markMs > b.markMs ? a : b;
    } else {
      mk = _markRank(a.mark!) >= _markRank(b.mark!) ? a : b;
    }
  } else {
    mk = a.mark != null ? a : (b.mark != null ? b : null);
  }
  final BailableEntry base = an ?? mk ?? a;
  return BailableEntry(
    rel: base.rel,
    size: an?.size ?? (a.size > b.size ? a.size : b.size),
    prob: an?.prob,
    feats: an?.feats ?? const <String, double>{},
    model: an?.model ?? 0,
    analyzedMs: an?.analyzedMs ?? 0,
    mark: mk?.mark,
    markMs: mk?.markMs ?? 0,
  );
}

int _markRank(String m) =>
    m == kBailableNever ? 2 : (m == kBailableNone ? 1 : 0);

/// Une [src] dentro de [into] por cancion (no toca [src]).
void mergeBailableInto(
  Map<String, BailableEntry> into,
  Map<String, BailableEntry> src,
) {
  for (final MapEntry<String, BailableEntry> e in src.entries) {
    final BailableEntry? cur = into[e.key];
    into[e.key] = cur == null ? e.value : mergeBailableEntry(cur, e.value);
  }
}

/// Texto de las canciones (claves ordenadas: igual contenido = igual texto).
String encodeBailableTracks(Map<String, BailableEntry> entries) {
  final List<String> keys = entries.keys.toList()..sort();
  return jsonEncode(<String, Object>{
    for (final String k in keys) k: entries[k]!.toJson(),
  });
}

/// Documento completo.
String encodeBailableDoc(
  Map<String, BailableEntry> entries, {
  required int model,
  int? updatedMs,
  Map<String, Object>? extra,
}) {
  final List<String> keys = entries.keys.toList()..sort();
  return jsonEncode(<String, Object>{
    'format': kBailableFormat,
    'schema': kBailableSchema,
    'model': model,
    'updatedMs': updatedMs ?? DateTime.now().millisecondsSinceEpoch,
    ...?extra,
    'tracks': <String, Object>{
      for (final String k in keys) k: entries[k]!.toJson(),
    },
  });
}

/// Lee un documento; null si no es JSON o no es de esta lista (jamas lanza).
/// Las entradas malas se saltan; las claves se recalculan de la ruta.
Map<String, BailableEntry>? decodeBailableDoc(String text) {
  try {
    final Object? d = jsonDecode(text);
    if (d is! Map || d['format'] != kBailableFormat) return null;
    final Object? t = d['tracks'];
    if (t is! Map) return null;
    final Map<String, BailableEntry> out = <String, BailableEntry>{};
    for (final Object? v in t.values) {
      final BailableEntry? e = BailableEntry.fromJson(v);
      if (e == null) continue;
      final BailableEntry? cur = out[e.key];
      out[e.key] = cur == null ? e : mergeBailableEntry(cur, e);
    }
    return out;
  } catch (_) {
    return null;
  }
}
