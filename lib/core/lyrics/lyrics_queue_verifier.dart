// Verificador de sincronia de letras en cola (spec_cola_letras_v1.md).
// Lee estado_letras_regenial.json en tiempo de ejecucion, aplica invalidacion
// por lrc_sha256 + audio_mtime + audio_size, respeta exenta_mix (_K, regex y
// duracion >= 480 s), saca pistas malas/invalidadas de la cola interna de
// Automix (protegiendo pista actual y Deck B) y las reinserta al quedar ok.
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import '../audio_path.dart' show audioPathKey;
import '../library_guard.dart';
import 'lyrics_prefetch_worker.dart' show lyricsLrcPathOf;

const String kLyricsEstadoFileName = 'estado_letras_regenial.json';

/// Ruta por defecto del cache local del estado de letras.
String lyricsEstadoCachePath() =>
    '${libraryCacheRoot()}${Platform.pathSeparator}$kLyricsEstadoFileName';

/// Ruta entregada por GatoMix Lab en Descargas (si existe USERPROFILE/HOME).
String? lyricsEstadoDownloadsPath([Map<String, String>? env]) {
  final Map<String, String> e = env ?? Platform.environment;
  final String? home = e['USERPROFILE'] ?? e['HOME'];
  if (home == null || home.isEmpty) return null;
  final String s = Platform.pathSeparator;
  return '$home${s}Downloads$s$kLyricsEstadoFileName';
}

// ---- SHA-256 puro Dart (FIPS 180-4, cero dependencias externas) ----

const List<int> _sha256K = <int>[
  0x428a2f98, 0x71374491, 0xb5c0fbcf, 0xe9b5dba5, 0x3956c25b, 0x59f111f1,
  0x923f82a4, 0xab1c5ed5, 0xd807aa98, 0x12835b01, 0x243185be, 0x550c7dc3,
  0x72be5d74, 0x80deb1fe, 0x9bdc06a7, 0xc19bf174, 0xe49b69c1, 0xefbe4786,
  0x0fc19dc6, 0x240ca1cc, 0x2de92c6f, 0x4a7484aa, 0x5cb0a9dc, 0x76f988da,
  0x983e5152, 0xa831c66d, 0xb00327c8, 0xbf597fc7, 0xc6e00bf3, 0xd5a79147,
  0x06ca6351, 0x14292967, 0x27b70a85, 0x2e1b2138, 0x4d2c6dfc, 0x53380d13,
  0x650a7354, 0x766a0abb, 0x81c2c92e, 0x92722c85, 0xa2bfe8a1, 0xa81a664b,
  0xc24b8b70, 0xc76c51a3, 0xd192e819, 0xd6990624, 0xf40e3585, 0x106aa070,
  0x19a4c116, 0x1e376c08, 0x2748774c, 0x34b0bcb5, 0x391c0cb3, 0x4ed8aa4a,
  0x5b9cca4f, 0x682e6ff3, 0x748f82ee, 0x78a5636f, 0x84c87814, 0x8cc70208,
  0x90befffa, 0xa4506ceb, 0xbef9a3f7, 0xc67178f2,
];

int _rotr(int x, int n) => ((x >>> n) | (x << (32 - n))) & 0xffffffff;

/// SHA-256 en hexadecimal minusculas (FIPS 180-4).
String sha256Hex(List<int> bytes) {
  final int len = bytes.length;
  final int bitLen = len * 8;
  final int padLen = ((len + 9 + 63) ~/ 64) * 64;
  final Uint8List buf = Uint8List(padLen);
  buf.setRange(0, len, bytes);
  buf[len] = 0x80;
  final ByteData view = ByteData.sublistView(buf);
  view.setUint32(padLen - 8, (bitLen ~/ 0x100000000) & 0xffffffff, Endian.big);
  view.setUint32(padLen - 4, bitLen & 0xffffffff, Endian.big);

  int h0 = 0x6a09e667;
  int h1 = 0xbb67ae85;
  int h2 = 0x3c6ef372;
  int h3 = 0xa54ff53a;
  int h4 = 0x510e527f;
  int h5 = 0x9b05688c;
  int h6 = 0x1f83d9ab;
  int h7 = 0x5be0cd19;

  final Uint32List w = Uint32List(64);
  for (int offset = 0; offset < padLen; offset += 64) {
    for (int i = 0; i < 16; i++) {
      w[i] = view.getUint32(offset + i * 4, Endian.big);
    }
    for (int i = 16; i < 64; i++) {
      final int s0 =
          _rotr(w[i - 15], 7) ^ _rotr(w[i - 15], 18) ^ (w[i - 15] >>> 3);
      final int s1 =
          _rotr(w[i - 2], 17) ^ _rotr(w[i - 2], 19) ^ (w[i - 2] >>> 10);
      w[i] = (w[i - 16] + s0 + w[i - 7] + s1) & 0xffffffff;
    }

    int a = h0;
    int b = h1;
    int c = h2;
    int d = h3;
    int e = h4;
    int f = h5;
    int g = h6;
    int h = h7;

    for (int i = 0; i < 64; i++) {
      final int s1 = _rotr(e, 6) ^ _rotr(e, 11) ^ _rotr(e, 25);
      final int ch = (e & f) ^ ((~e & 0xffffffff) & g);
      final int temp1 = (h + s1 + ch + _sha256K[i] + w[i]) & 0xffffffff;
      final int s0 = _rotr(a, 2) ^ _rotr(a, 13) ^ _rotr(a, 22);
      final int maj = (a & b) ^ (a & c) ^ (b & c);
      final int temp2 = (s0 + maj) & 0xffffffff;

      h = g;
      g = f;
      f = e;
      e = (d + temp1) & 0xffffffff;
      d = c;
      c = b;
      b = a;
      a = (temp1 + temp2) & 0xffffffff;
    }

    h0 = (h0 + a) & 0xffffffff;
    h1 = (h1 + b) & 0xffffffff;
    h2 = (h2 + c) & 0xffffffff;
    h3 = (h3 + d) & 0xffffffff;
    h4 = (h4 + e) & 0xffffffff;
    h5 = (h5 + f) & 0xffffffff;
    h6 = (h6 + g) & 0xffffffff;
    h7 = (h7 + h) & 0xffffffff;
  }

  final StringBuffer out = StringBuffer();
  for (final int v in <int>[h0, h1, h2, h3, h4, h5, h6, h7]) {
    out.write(v.toRadixString(16).padLeft(8, '0'));
  }
  return out.toString();
}

/// SHA-256 hex minusculas de un archivo en disco, o null si no se puede leer.
String? sha256FileHex(File file) {
  try {
    if (!file.existsSync()) return null;
    return sha256Hex(file.readAsBytesSync());
  } catch (_) {
    return null;
  }
}

// ---- Regla exenta_mix (spec_cola_letras_v1.md §4) ----

final RegExp _kFolderRe = RegExp(r'(^|[\\/])_K([\\/]|$)', caseSensitive: false);
final RegExp _exemptMixNameRe = RegExp(
  r'(\b(?:megamix|enganchado|enganchados|medley|non[\s-]?stop|popurri|potpourri|videomix)\b|(?:^|[\\/])mix\s+|\bmix\s+exitos\b|\bmix\s+dj\b|\bmix\s+@|\s+mix(?:\s|\.mp3$))',
  caseSensitive: false,
);
final RegExp _mixWordRe = RegExp(r'\bmix\b', caseSensitive: false);

const Map<String, String> _diacritics = <String, String>{
  'á': 'a', 'à': 'a', 'ä': 'a', 'â': 'a', 'ã': 'a', 'å': 'a',
  'é': 'e', 'è': 'e', 'ë': 'e', 'ê': 'e',
  'í': 'i', 'ì': 'i', 'ï': 'i', 'î': 'i',
  'ó': 'o', 'ò': 'o', 'ö': 'o', 'ô': 'o', 'õ': 'o',
  'ú': 'u', 'ù': 'u', 'ü': 'u', 'û': 'u',
  'ñ': 'n', 'ç': 'c', 'ý': 'y', 'ÿ': 'y',
};

String _normalizeAsciiLower(String input) {
  final String lower = input.toLowerCase();
  final StringBuffer out = StringBuffer();
  for (int i = 0; i < lower.length; i++) {
    final int code = lower.codeUnitAt(i);
    if (code >= 0x0300 && code <= 0x036f) continue;
    final String ch = lower[i];
    out.write(_diacritics[ch] ?? ch);
  }
  return out.toString();
}

/// Motivo de exencion (pista_karaoke_K, mix_sin_letra_nombre o
/// mix_largo_duracion) segun spec §4, o null si la pista NO es exenta.
String? lyricsExemptReason(String path, {double? durationSeconds}) {
  if (_kFolderRe.hasMatch(path)) return 'pista_karaoke_K';
  final String fileName = path.split(RegExp(r'[\\/]')).last;
  final int dot = fileName.lastIndexOf('.');
  final String stem = dot > 0 ? fileName.substring(0, dot) : fileName;
  if (stem.toUpperCase().endsWith('_K')) return 'pista_karaoke_K';

  final String norm = _normalizeAsciiLower(path);
  if (_exemptMixNameRe.hasMatch(norm)) return 'mix_sin_letra_nombre';
  if (durationSeconds != null &&
      durationSeconds >= 480.0 &&
      _mixWordRe.hasMatch(norm)) {
    return 'mix_largo_duracion';
  }
  return null;
}

/// true si la pista cumple §4 (exenta_mix: nunca se corrige ni se saca).
bool lyricsIsExemptMix(String path, {double? durationSeconds}) =>
    lyricsExemptReason(path, durationSeconds: durationSeconds) != null;

// ---- Esquema estado_letras_regenial.json v1 ----

enum LyricsTrackEstado {
  ok('ok'),
  mala('mala'),
  corrigiendo('corrigiendo'),
  noArreglable('no_arreglable'),
  exentaMix('exenta_mix');

  const LyricsTrackEstado(this.wire);
  final String wire;

  static LyricsTrackEstado? parse(Object? raw) {
    if (raw is! String) return null;
    final String v = raw.trim().toLowerCase();
    for (final LyricsTrackEstado e in LyricsTrackEstado.values) {
      if (e.wire == v) return e;
    }
    return null;
  }
}

class LyricsDesfaseResult {
  const LyricsDesfaseResult({
    required this.estado,
    required this.motivo,
    required this.detailStatus,
    required this.verificado,
    this.seconds,
  });

  final LyricsTrackEstado estado;
  final String motivo;
  final String detailStatus;
  final String verificado;
  final double? seconds;
}

/// Programa externo Desfase v2 (o falso en pruebas).
abstract class LyricsDesfaseProgram {
  Future<LyricsDesfaseResult> run(
    String mp3,
    String lrc, {
    required Duration timeout,
  });

  void cancel();
}

class LyricsEstadoEntry {
  const LyricsEstadoEntry({
    required this.estado,
    required this.motivo,
    required this.lrcCorregida,
    required this.lrcSha256,
    required this.audioMtime,
    required this.audioSize,
    required this.verificado,
  });

  final LyricsTrackEstado estado;
  final String motivo;
  final String? lrcCorregida;
  final String? lrcSha256;
  final int? audioMtime;
  final int? audioSize;
  final String verificado;

  Map<String, Object?> toJson() => <String, Object?>{
    'estado': estado.wire,
    'motivo': motivo,
    'lrc_corregida': lrcCorregida,
    'lrc_sha256': lrcSha256,
    'audio_mtime': audioMtime,
    'audio_size': audioSize,
    'verificado': verificado,
  };

  static LyricsEstadoEntry? fromJson(Object? raw) {
    if (raw is! Map) return null;
    final LyricsTrackEstado? est = LyricsTrackEstado.parse(raw['estado']);
    if (est == null) return null;
    return LyricsEstadoEntry(
      estado: est,
      motivo: raw['motivo'] is String ? raw['motivo'] as String : '',
      lrcCorregida: raw['lrc_corregida'] is String
          ? raw['lrc_corregida'] as String
          : null,
      lrcSha256: raw['lrc_sha256'] is String
          ? (raw['lrc_sha256'] as String).toLowerCase()
          : null,
      audioMtime: (raw['audio_mtime'] as num?)?.toInt(),
      audioSize: (raw['audio_size'] as num?)?.toInt(),
      verificado: raw['verificado'] is String ? raw['verificado'] as String : '',
    );
  }
}

class LyricsEstadoStore {
  LyricsEstadoStore({this.filePath, this.downloadsPath});

  final String? filePath;
  final String? downloadsPath;

  final Map<String, LyricsEstadoEntry> _byKey = <String, LyricsEstadoEntry>{};
  final Map<String, String> _rawPathByKey = <String, String>{};
  bool _loaded = false;
  int _lastLoadedMtime = -1;
  int _lastLoadedSize = -1;
  int _lastDownloadsMtime = -1;

  String get resolvedPath => filePath ?? lyricsEstadoCachePath();

  String? get _resolvedDownloads =>
      filePath != null ? downloadsPath : (downloadsPath ?? lyricsEstadoDownloadsPath());

  void _ensureLoaded() {
    if (!_loaded) {
      _loaded = true;
      reloadIfChanged(force: true);
    }
  }

  /// Recarga el JSON si cambio en disco (por ejemplo al terminar ronda de Lab).
  /// Tolera escrituras concurrentes o JSON parcial sin lanzar excepciones.
  bool reloadIfChanged({bool force = false}) {
    _loaded = true;
    final File cacheFile = File(resolvedPath);
    final String? dlPath = _resolvedDownloads;
    final File? dlFile = dlPath != null ? File(dlPath) : null;

    File? source;
    int srcMtime = -1;
    int srcSize = -1;
    bool fromDownloads = false;

    int cacheMtime = -1;
    int cacheSize = -1;
    try {
      if (cacheFile.existsSync()) {
        final FileStat st = cacheFile.statSync();
        cacheMtime = st.modified.millisecondsSinceEpoch;
        cacheSize = st.size;
      }
    } catch (_) {}

    int dlMtime = -1;
    int dlSize = -1;
    if (dlFile != null) {
      try {
        if (dlFile.existsSync()) {
          final FileStat st = dlFile.statSync();
          dlMtime = st.modified.millisecondsSinceEpoch;
          dlSize = st.size;
        }
      } catch (_) {}
    }

    if (dlMtime > 0 && (cacheMtime <= 0 || dlMtime > cacheMtime)) {
      if (force || dlMtime != _lastDownloadsMtime) {
        source = dlFile;
        srcMtime = dlMtime;
        srcSize = dlSize;
        fromDownloads = true;
      }
    } else if (cacheMtime > 0) {
      if (force || cacheMtime != _lastLoadedMtime || cacheSize != _lastLoadedSize) {
        source = cacheFile;
        srcMtime = cacheMtime;
        srcSize = cacheSize;
      }
    }

    if (source == null) return false;

    try {
      final Object? decoded = jsonDecode(source.readAsStringSync());
      if (decoded is! Map) return false;
      final Object? pistas = decoded['pistas'];
      if (pistas is! Map) return false;
      final Map<String, LyricsEstadoEntry> nextEntries =
          <String, LyricsEstadoEntry>{};
      final Map<String, String> nextRawPaths = <String, String>{};
      for (final MapEntry<dynamic, dynamic> e in pistas.entries) {
        if (e.key is! String) continue;
        final LyricsEstadoEntry? entry = LyricsEstadoEntry.fromJson(e.value);
        if (entry == null) continue;
        final String rawPath = e.key as String;
        final String k = audioPathKey(rawPath);
        nextEntries[k] = entry;
        nextRawPaths[k] = rawPath;
      }
      _byKey
        ..clear()
        ..addAll(nextEntries);
      _rawPathByKey
        ..clear()
        ..addAll(nextRawPaths);
      if (fromDownloads) {
        _lastDownloadsMtime = srcMtime;
      } else {
        _lastLoadedMtime = srcMtime;
        _lastLoadedSize = srcSize;
      }
      return true;
    } catch (_) {
      return false;
    }
  }

  LyricsEstadoEntry? get(String mp3Path) {
    _ensureLoaded();
    return _byKey[audioPathKey(mp3Path)];
  }

  void put(String mp3Path, LyricsEstadoEntry entry) {
    _ensureLoaded();
    final String k = audioPathKey(mp3Path);
    _byKey[k] = entry;
    _rawPathByKey[k] = _rawPathByKey[k] ?? mp3Path;
  }

  bool save() {
    _ensureLoaded();
    final String target = resolvedPath;
    if (libraryWriteBlocked(target, what: 'estado-letras')) return false;
    try {
      final File f = File(target);
      f.parent.createSync(recursive: true);
      final Map<String, Object?> pistas = <String, Object?>{};
      for (final MapEntry<String, LyricsEstadoEntry> e in _byKey.entries) {
        final String raw = _rawPathByKey[e.key] ?? e.key;
        pistas[raw] = e.value.toJson();
      }
      final String payload = const JsonEncoder.withIndent('  ').convert(
        <String, Object?>{
          'version': 1,
          'generado': DateTime.now().toIso8601String(),
          'pistas': pistas,
        },
      );
      final File tmp = File('$target.tmp');
      tmp.writeAsStringSync(payload, flush: true);
      tmp.renameSync(target);
      final FileStat st = f.statSync();
      _lastLoadedMtime = st.modified.millisecondsSinceEpoch;
      _lastLoadedSize = st.size;
      return true;
    } catch (_) {
      return false;
    }
  }
}

// ---- Evaluador de cola y controlador Automix ----

enum LyricsQueueDecision {
  allow,
  removeAndVerify,
  removeUnfixable,
}

class LyricsQueueEval {
  const LyricsQueueEval({
    required this.decision,
    required this.estado,
    required this.motivo,
    required this.invalidated,
  });

  final LyricsQueueDecision decision;
  final LyricsTrackEstado estado;
  final String motivo;
  final bool invalidated;
}

class LyricsQueueVerifier {
  LyricsQueueVerifier({required this.store});

  final LyricsEstadoStore store;

  LyricsQueueEval evaluate(String mp3Path, {double? durationSeconds}) {
    final String? exempt = lyricsExemptReason(
      mp3Path,
      durationSeconds: durationSeconds,
    );
    if (exempt != null) {
      return LyricsQueueEval(
        decision: LyricsQueueDecision.allow,
        estado: LyricsTrackEstado.exentaMix,
        motivo: exempt,
        invalidated: false,
      );
    }

    store.reloadIfChanged();
    final File mp3File = File(mp3Path);
    FileStat? mp3Stat;
    try {
      if (mp3File.existsSync()) mp3Stat = mp3File.statSync();
    } catch (_) {}
    if (mp3Stat == null) {
      return const LyricsQueueEval(
        decision: LyricsQueueDecision.allow,
        estado: LyricsTrackEstado.ok,
        motivo: 'archivo_no_encontrado',
        invalidated: false,
      );
    }

    final int curMtime = mp3Stat.modified.millisecondsSinceEpoch;
    final int curSize = mp3Stat.size;
    final LyricsEstadoEntry? entry = store.get(mp3Path);
    final File lrcFile = lrcReadFile(mp3Path, lyricsLrcPathOf(mp3Path));
    final bool hasLrc = lrcFile.existsSync();

    if (!hasLrc) {
      if (entry != null &&
          entry.estado == LyricsTrackEstado.noArreglable &&
          entry.audioMtime == curMtime &&
          entry.audioSize == curSize) {
        return LyricsQueueEval(
          decision: LyricsQueueDecision.removeUnfixable,
          estado: LyricsTrackEstado.noArreglable,
          motivo: entry.motivo,
          invalidated: false,
        );
      }
      return const LyricsQueueEval(
        decision: LyricsQueueDecision.allow,
        estado: LyricsTrackEstado.ok,
        motivo: 'sin_lrc',
        invalidated: false,
      );
    }

    final String? curSha = sha256FileHex(lrcFile);
    final bool invalidated = entry == null ||
        entry.audioMtime != curMtime ||
        entry.audioSize != curSize ||
        entry.lrcSha256 != curSha;

    if (invalidated) {
      return LyricsQueueEval(
        decision: LyricsQueueDecision.removeAndVerify,
        estado: LyricsTrackEstado.mala,
        motivo: entry == null ? 'sin_entrada_estado' : 'entrada_invalidada',
        invalidated: true,
      );
    }

    switch (entry.estado) {
      case LyricsTrackEstado.ok:
      case LyricsTrackEstado.exentaMix:
        return LyricsQueueEval(
          decision: LyricsQueueDecision.allow,
          estado: entry.estado,
          motivo: entry.motivo,
          invalidated: false,
        );
      case LyricsTrackEstado.noArreglable:
        return LyricsQueueEval(
          decision: LyricsQueueDecision.removeUnfixable,
          estado: LyricsTrackEstado.noArreglable,
          motivo: entry.motivo,
          invalidated: false,
        );
      case LyricsTrackEstado.mala:
      case LyricsTrackEstado.corrigiendo:
        return LyricsQueueEval(
          decision: LyricsQueueDecision.removeAndVerify,
          estado: entry.estado,
          motivo: entry.motivo,
          invalidated: false,
        );
    }
  }

  /// Marca la pista como corrigiendo preservando sus metadatos actuales.
  void markCorrigiendo(String mp3Path, {String motivo = 'en_cola_v2'}) {
    final LyricsEstadoEntry? prev = store.get(mp3Path);
    FileStat? st;
    try {
      final File f = File(mp3Path);
      if (f.existsSync()) st = f.statSync();
    } catch (_) {}
    final File lrcFile = lrcReadFile(mp3Path, lyricsLrcPathOf(mp3Path));
    store.put(
      mp3Path,
      LyricsEstadoEntry(
        estado: LyricsTrackEstado.corrigiendo,
        motivo: prev?.motivo.isNotEmpty == true ? prev!.motivo : motivo,
        lrcCorregida: null,
        lrcSha256: sha256FileHex(lrcFile) ?? prev?.lrcSha256,
        audioMtime: st?.modified.millisecondsSinceEpoch ?? prev?.audioMtime,
        audioSize: st?.size ?? prev?.audioSize,
        verificado: DateTime.now().toIso8601String(),
      ),
    );
    store.save();
  }

  /// Registra el resultado del CLI v2: elimina el .desfase.lrc viejo si
  /// quedo ok o CORREGIBLE, recalcula lrc_sha256, actualiza y guarda.
  void recordResult(String mp3Path, LyricsDesfaseResult result) {
    final String lrcPath = lyricsLrcPathOf(mp3Path);
    if (result.detailStatus == 'CORREGIBLE' ||
        result.estado == LyricsTrackEstado.ok) {
      final File? oldDesfase = lrcDesfaseFile(mp3Path, lrcPath);
      if (oldDesfase != null && oldDesfase.existsSync()) {
        try {
          oldDesfase.deleteSync();
        } catch (_) {}
      }
    }

    FileStat? st;
    try {
      final File f = File(mp3Path);
      if (f.existsSync()) st = f.statSync();
    } catch (_) {}
    final File lrcFile = File(lrcPath);
    final String? sha = sha256FileHex(lrcFile);

    store.put(
      mp3Path,
      LyricsEstadoEntry(
        estado: result.estado,
        motivo: result.motivo,
        lrcCorregida: null,
        lrcSha256: sha,
        audioMtime: st?.modified.millisecondsSinceEpoch,
        audioSize: st?.size,
        verificado: result.verificado.isNotEmpty
            ? result.verificado
            : DateTime.now().toIso8601String(),
      ),
    );
    store.save();
  }
}

class AutomixLyricsQueueController {
  AutomixLyricsQueueController({
    required this.verifier,
    required this.readQueue,
    required this.readProtected,
    required this.removeTrack,
    required this.reinsertTrack,
    this.onNeedVerify,
  });

  final LyricsQueueVerifier verifier;
  final List<String> Function() readQueue;
  final Set<String> Function() readProtected;
  final void Function(String mp3Path) removeTrack;
  final void Function(String mp3Path) reinsertTrack;
  final void Function(String mp3Path)? onNeedVerify;

  final List<String> _pending = <String>[];
  final Set<String> _pendingKeys = <String>{};

  List<String> pendingCorrections() => List<String>.unmodifiable(_pending);

  void filterQueue() {
    final List<String> queue = readQueue();
    final Set<String> protected = readProtected();
    for (final String mp3 in queue) {
      final String key = audioPathKey(mp3);
      if (protected.contains(key)) continue;
      final LyricsQueueEval ev = verifier.evaluate(mp3);
      if (ev.decision == LyricsQueueDecision.allow) continue;
      if (ev.decision == LyricsQueueDecision.removeUnfixable) {
        removeTrack(mp3);
        continue;
      }
      removeTrack(mp3);
      verifier.markCorrigiendo(mp3, motivo: ev.motivo);
      if (_pendingKeys.add(key)) {
        _pending.add(mp3);
        onNeedVerify?.call(mp3);
      }
    }
  }

  void onCorrectionFinished(String mp3, LyricsDesfaseResult result) {
    final String key = audioPathKey(mp3);
    _pendingKeys.remove(key);
    _pending.removeWhere((String p) => audioPathKey(p) == key);
    if (result.estado == LyricsTrackEstado.ok ||
        result.estado == LyricsTrackEstado.exentaMix) {
      reinsertTrack(mp3);
    }
  }
}

/// Puente en core/ para coordinar Automix (mix_con_letra) con el trabajador
/// proactivo (dj) sin introducir dependencias cruzadas entre modulos.
class AutomixLyricsBridge {
  AutomixLyricsBridge._();

  static AutomixLyricsQueueController? _active;

  static void attach(AutomixLyricsQueueController controller) {
    _active = controller;
  }

  static void detach(AutomixLyricsQueueController controller) {
    if (identical(_active, controller)) _active = null;
  }

  static LyricsQueueVerifier? get verifier => _active?.verifier;

  static List<String> pendingCorrections() =>
      _active?.pendingCorrections() ?? const <String>[];

  static void onCorrectionFinished(String mp3, LyricsDesfaseResult result) {
    _active?.onCorrectionFinished(mp3, result);
  }
}
