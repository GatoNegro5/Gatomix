// 3.2.83: caché en .gatomix.json (sección vocalActivity) del detector offline
// de actividad vocal Spleeter 2-stems (spec_vad_phrasegrid_v1.md §4).
// Se usa únicamente como respaldo cuando una pista no tiene letras válidas.
import 'dart:io';

import '../audio_path.dart';
import '../gatomix_store.dart';
import 'lyric_vocal_map.dart';

const String vocalActivitySection = 'vocalActivity';
const int kVocalActivityVersion = 1;
const String kVocalActivityModel = 'spleeter-2stems-vocals';
const double kVocalActivityDefaultThresh = 0.12;

/// Segmento RLE [startS, endS, meanProb] en segundos.
class VocalActivitySegment {
  final double startS;
  final double endS;
  final double meanProb;

  const VocalActivitySegment(this.startS, this.endS, this.meanProb);

  List<double> toJson() => <double>[startS, endS, meanProb];

  static VocalActivitySegment? fromJson(dynamic raw) {
    if (raw is! List || raw.length < 3) return null;
    final num? a = raw[0] is num ? raw[0] as num : null;
    final num? b = raw[1] is num ? raw[1] as num : null;
    final num? p = raw[2] is num ? raw[2] as num : null;
    if (a == null || b == null || p == null || b <= a) return null;
    return VocalActivitySegment(a.toDouble(), b.toDouble(), p.toDouble());
  }
}

/// Entrada cacheada de vocalActivity en .gatomix.json (schema 1).
class VocalActivityEntry {
  final int v;
  final String model;
  final int hopMs;
  final double thresh;
  final int durMs;
  final int? size;
  final int? mtimeMs;
  final List<VocalActivitySegment> segments;
  final List<double>? introGap;
  final List<double>? out6080Gap;
  final List<double>? out6080MinProb;
  final List<double>? out6090Gap;

  const VocalActivityEntry({
    this.v = kVocalActivityVersion,
    this.model = kVocalActivityModel,
    this.hopMs = 500,
    this.thresh = kVocalActivityDefaultThresh,
    required this.durMs,
    this.size,
    this.mtimeMs,
    required this.segments,
    this.introGap,
    this.out6080Gap,
    this.out6080MinProb,
    this.out6090Gap,
  });

  Map<String, dynamic> toJson() {
    final Map<String, dynamic> gaps = <String, dynamic>{};
    if (introGap != null) gaps['intro_0_25s'] = introGap;
    if (out6080Gap != null) gaps['out_60_80'] = out6080Gap;
    if (out6080MinProb != null) gaps['out_60_80_min_prob'] = out6080MinProb;
    if (out6090Gap != null) gaps['out_60_90'] = out6090Gap;
    return <String, dynamic>{
      'v': v,
      'model': model,
      'hop_ms': hopMs,
      'thresh': thresh,
      'dur_ms': durMs,
      if (size != null) 'size': size,
      if (mtimeMs != null) 'mtime_ms': mtimeMs,
      'segments': <List<double>>[
        for (final VocalActivitySegment s in segments) s.toJson(),
      ],
      'gaps': gaps,
    };
  }

  static VocalActivityEntry? fromJson(dynamic raw) {
    if (raw is! Map) return null;
    final int v = raw['v'] is num ? (raw['v'] as num).toInt() : 0;
    if (v != kVocalActivityVersion) return null;
    final String model = raw['model']?.toString() ?? '';
    if (model != kVocalActivityModel) return null;
    final int durMs = raw['dur_ms'] is num ? (raw['dur_ms'] as num).toInt() : 0;
    if (durMs <= 0) return null;
    final int hopMs =
        raw['hop_ms'] is num ? (raw['hop_ms'] as num).toInt() : 500;
    final double thresh = raw['thresh'] is num
        ? (raw['thresh'] as num).toDouble()
        : kVocalActivityDefaultThresh;
    final int? size = raw['size'] is num ? (raw['size'] as num).toInt() : null;
    final int? mtimeMs =
        raw['mtime_ms'] is num ? (raw['mtime_ms'] as num).toInt() : null;
    final dynamic rawSegs = raw['segments'];
    if (rawSegs is! List) return null;
    final List<VocalActivitySegment> segs = <VocalActivitySegment>[];
    for (final dynamic item in rawSegs) {
      final VocalActivitySegment? s = VocalActivitySegment.fromJson(item);
      if (s != null) segs.add(s);
    }
    List<double>? pair(dynamic v) {
      if (v is! List || v.length < 2) return null;
      if (v[0] is! num || v[1] is! num) return null;
      return <double>[(v[0] as num).toDouble(), (v[1] as num).toDouble()];
    }

    final dynamic rawGaps = raw['gaps'];
    return VocalActivityEntry(
      v: v,
      model: model,
      hopMs: hopMs,
      thresh: thresh,
      durMs: durMs,
      size: size,
      mtimeMs: mtimeMs,
      segments: segs,
      introGap: rawGaps is Map ? pair(rawGaps['intro_0_25s']) : null,
      out6080Gap: rawGaps is Map ? pair(rawGaps['out_60_80']) : null,
      out6080MinProb:
          rawGaps is Map ? pair(rawGaps['out_60_80_min_prob']) : null,
      out6090Gap: rawGaps is Map ? pair(rawGaps['out_60_90']) : null,
    );
  }

  /// Verifica vigencia frente al archivo en disco (size + mtime).
  bool matchesFileStat(FileStat stat) {
    if (stat.type == FileSystemEntityType.notFound) return true;
    if (size != null && stat.size != size) return false;
    if (mtimeMs != null &&
        (stat.modified.millisecondsSinceEpoch - mtimeMs!).abs() > 2000) {
      return false;
    }
    return true;
  }

  /// Convierte los segmentos RLE en un [LyricVocalMap] con origen [LyricVocalSource.vad].
  /// Margen previo de 500 ms (spec §2.3: intro libre hasta gap_end - 0.5 s).
  LyricVocalMap toVocalMap() {
    final List<VocalSpan> spans = <VocalSpan>[];
    var firstMs = durMs;
    var lastMs = 0;
    for (final VocalActivitySegment s in segments) {
      if (s.meanProb < thresh) continue;
      final int a = (s.startS * 1000).round();
      final int b = (s.endS * 1000).round();
      if (b <= a) continue;
      if (a < firstMs) firstMs = a;
      if (b > lastMs) lastMs = b;
      if (spans.isNotEmpty && a <= spans.last.endMs) {
        final VocalSpan prev = spans.last;
        spans[spans.length - 1] = VocalSpan(
          prev.startMs,
          b > prev.endMs ? b : prev.endMs,
        );
      } else {
        spans.add(VocalSpan(a, b));
      }
    }
    return LyricVocalMap(
      source: LyricVocalSource.vad,
      firstVocalMs: firstMs,
      lastVocalMs: lastMs,
      marginBeforeMs: 500,
      marginAfterMs: 0,
      spans: spans,
    );
  }
}

/// Caché en memoria + espejo .gatomix.json de vocalActivity.
class VocalActivityCache {
  static final Map<String, VocalActivityEntry> _entries =
      <String, VocalActivityEntry>{};
  static final Map<String, LyricVocalMap> _maps = <String, LyricVocalMap>{};
  static final Set<String> _loadedDirs = <String>{};
  static final Set<String> _gaveUp = <String>{};

  static LyricVocalMap? peek(String? audioPath) {
    if (audioPath == null || audioPath.isEmpty) return null;
    final String key = audioPathKey(audioPath);
    final LyricVocalMap? hit = _maps[key];
    if (hit != null) return hit;
    try {
      final String dir = File(audioPath).parent.path;
      if (dir.isNotEmpty && !_loadedDirs.contains(audioPathKey(dir))) {
        absorbDir(dir);
      }
    } catch (_) {}
    return _maps[key];
  }

  static VocalActivityEntry? peekEntry(String? audioPath) {
    if (audioPath == null || audioPath.isEmpty) return null;
    peek(audioPath);
    return _entries[audioPathKey(audioPath)];
  }

  static bool gaveUp(String? audioPath) {
    if (audioPath == null || audioPath.isEmpty) return false;
    return _gaveUp.contains(audioPathKey(audioPath));
  }

  static void giveUp(String? audioPath) {
    if (audioPath == null || audioPath.isEmpty) return;
    _gaveUp.add(audioPathKey(audioPath));
  }

  /// Carga en memoria las entradas vocalActivity del .gatomix.json de [dir].
  static void absorbDir(String dir) {
    final String dirKey = audioPathKey(dir);
    _loadedDirs.add(dirKey);
    try {
      final Map<String, dynamic> map =
          GatomixStore.readMap(dir, vocalActivitySection);
      if (map.isEmpty) return;
      for (final MapEntry<String, dynamic> e in map.entries) {
        final VocalActivityEntry? entry = VocalActivityEntry.fromJson(e.value);
        if (entry == null) continue;
        final String path = e.key;
        try {
          final FileStat st = File(path).statSync();
          if (!entry.matchesFileStat(st)) continue;
        } catch (_) {}
        final String k = audioPathKey(path);
        _entries[k] = entry;
        _maps[k] = entry.toVocalMap();
      }
    } catch (_) {}
  }

  /// Guarda en memoria y en el .gatomix.json espejo de la carpeta.
  static void remember(
    String audioPath,
    VocalActivityEntry entry, {
    bool persist = true,
  }) {
    final String key = audioPathKey(audioPath);
    _gaveUp.remove(key);
    _entries[key] = entry;
    _maps[key] = entry.toVocalMap();
    if (!persist) return;
    try {
      final String dir = File(audioPath).parent.path;
      if (dir.isEmpty) return;
      final Map<String, dynamic> map =
          GatomixStore.readMap(dir, vocalActivitySection);
      map[audioPath] = entry.toJson();
      GatomixStore.writeMap(dir, vocalActivitySection, map);
    } catch (_) {}
  }

  static void clearForTest() {
    _entries.clear();
    _maps.clear();
    _loadedDirs.clear();
    _gaveUp.clear();
  }
}
