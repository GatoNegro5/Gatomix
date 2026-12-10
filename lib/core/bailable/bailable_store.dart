// DIF-82 (Gabriel t709u + t710u, 2026-12-09): lectura, escritura atomica y
// mezcla de la lista de bailable que viaja con la musica.
//
// - Archivo en la raiz de Musica: `.gatomix_bailable.json` (formato en
//   `bailable_list.dart`). Es la UNICA excepcion de escritura en la
//   biblioteca aprobada por Gabriel: solo ese archivo, su temporal y el
//   borrado de sus copias hechas por el sistema (`(1)`, `- Copy`); jamas se
//   toca una cancion ni otro archivo.
// - Copia maestra INTERNA en el espejo (`folder_cache/fiesta_bailable_master_
//   <hash>.json`): si otro dispositivo pisa el archivo de la carpeta, de ahi
//   se recuperan las entradas propias (40 de ella + 500 mias = 540).
// - Las canciones se emparejan por ruta relativa + tamano, no por mtime.
// - Marcas: gana la de fecha mas nueva (ver `mergeBailableEntry`).
// - Se importa UNA vez la cache vieja (por ruta absoluta + mtime):
//   `fiesta_dance_feats.json` y `fiesta_dance_marks.json` (siguen en disco).
// Solo dart:*; el modelo bailable lo pone quien llama (este servicio no
// importa nada de Fiesta).
import 'dart:async';
import 'dart:convert';
import 'dart:io';

import '../audio_path.dart';
import '../gatomix_store.dart' show hideOnWindows;
import '../library_guard.dart';
import 'bailable_list.dart';

/// Cache vieja (por ruta absoluta + mtime) que se importa una vez.
const String kBailableLegacyFeatsName = 'fiesta_dance_feats.json';
const String kBailableLegacyMarksName = 'fiesta_dance_marks.json';

/// Audio de la biblioteca (mismas extensiones que entrega el Explorador).
const Set<String> kBailableAudioExts = <String>{
  '.mp3',
  '.m4a',
  '.flac',
  '.wav',
  '.ogg',
  '.aac',
};

/// Carpetas propias de la app o del laboratorio dentro de Musica.
const Set<String> kBailableSkipDirs = <String>{
  'laboratorio',
  'djplaylists',
  'gatomix_lab',
  'difogo_lab',
  'djstudio_lab',
};

/// Espera antes de guardar tras un cambio (agrupa varias canciones).
const Duration kBailableSaveDelay = Duration(seconds: 15);

/// Audio de [root] (recursivo, solo lectura): sin `_K`, ocultas ni
/// laboratorio. Ordenado.
List<File> bailableAudioFiles(String root) {
  final List<File> out = <File>[];
  final String rn = root.replaceAll('\\', '/');
  try {
    final Directory d = Directory(root);
    if (!d.existsSync()) return out;
    for (final FileSystemEntity e in d.listSync(
      recursive: true,
      followLinks: false,
    )) {
      if (e is! File) continue;
      final String p = e.path;
      final String low = p.toLowerCase();
      final int dot = low.lastIndexOf('.');
      if (dot < 0 || !kBailableAudioExts.contains(low.substring(dot))) {
        continue;
      }
      if (isKaraokeAudioPath(p)) continue;
      final String tail = p
          .replaceAll('\\', '/')
          .substring(p.length >= rn.length ? rn.length : 0);
      bool skip = false;
      for (final String s in tail.split('/')) {
        if (s.startsWith('.') || kBailableSkipDirs.contains(s.toLowerCase())) {
          skip = true;
          break;
        }
      }
      if (!skip) out.add(e);
    }
  } catch (_) {}
  out.sort((File a, File b) => a.path.compareTo(b.path));
  return out;
}

int _sizeOfFile(String path) {
  try {
    return File(path).lengthSync();
  } catch (_) {
    return 0;
  }
}

/// Un archivo de lista (por raiz de Musica).
class BailableRoot {
  BailableRoot(this.root)
    : _rn = audioPathKey(root, foldCase: false),
      _rnLower = audioPathKey(root, foldCase: false).toLowerCase();

  final String root;
  final String _rn;
  final String _rnLower;

  final Map<String, BailableEntry> entries = <String, BailableEntry>{};
  final Map<String, String> _keyMemo = <String, String>{};
  final List<File> _copies = <File>[];

  bool _loaded = false;
  bool _legacyDone = false;
  bool _dirty = false;
  bool _mainBad = false;
  String? _mainSig;
  String _diskEncoded = '';
  String _masterEncoded = '';
  Timer? _timer;
  int _docModel = 1;

  bool get loaded => _loaded;
  bool get dirty => _dirty;

  File get mainFile => File('$root${Platform.pathSeparator}$kBailableFileName');
  File get _tmpFile => File('$root${Platform.pathSeparator}$kBailableTmpName');
  File get masterFile => File(
    '${libraryCacheRoot()}${Platform.pathSeparator}'
    'fiesta_bailable_master_${libraryMirrorKey(root)}.json',
  );

  /// Ruta relativa de [path] a la raiz (con `/`), o null si no esta adentro.
  String? relOf(String path) {
    final String pn = audioPathKey(path, foldCase: false);
    if (pn.length <= _rn.length + 1) return null;
    if (pn[_rn.length] != '/') return null;
    if (pn.substring(0, _rn.length).toLowerCase() != _rnLower) return null;
    return pn.substring(_rn.length + 1);
  }

  /// Clave de la cancion (memorizada).
  String? keyOf(String path) {
    final String? hit = _keyMemo[path];
    if (hit != null) return hit;
    final String? rel = relOf(path);
    if (rel == null) return null;
    final String k = bailableKeyOf(rel);
    if (_keyMemo.length >= 20000) _keyMemo.clear();
    _keyMemo[path] = k;
    return k;
  }

  // ---------------------------------------------------------------- carga

  /// Carga (una vez): copia maestra, archivo de la carpeta, copias `(1)` y
  /// la cache vieja. Nunca lanza.
  void ensureLoaded() {
    if (_loaded) return;
    _loaded = true;
    try {
      _readMaster();
      _absorbDisk();
      _importLegacy();
    } catch (_) {}
    if (_dirty) _schedule(const Duration(seconds: 2));
  }

  void _readMaster() {
    final File f = masterFile;
    try {
      if (!f.existsSync()) return;
      final String text = f.readAsStringSync();
      final Map<String, BailableEntry>? d = decodeBailableDoc(text);
      if (d == null) return;
      mergeBailableInto(entries, d);
      _masterEncoded = encodeBailableTracks(d);
      final Object? raw = jsonDecode(text);
      if (raw is Map && raw['legacy'] == true) _legacyDone = true;
    } catch (_) {}
  }

  List<File> _listCopies() {
    final List<File> out = <File>[];
    try {
      final Directory d = Directory(root);
      if (!d.existsSync()) return out;
      for (final FileSystemEntity e in d.listSync(followLinks: false)) {
        if (e is! File) continue;
        final String name = e.path.replaceAll('\\', '/').split('/').last;
        if (isBailableCopyName(name)) out.add(e);
      }
    } catch (_) {}
    return out;
  }

  /// Une lo que haya en la carpeta (principal y copias) a la memoria. Marca
  /// sucio si hay que reescribir (faltaba, estaba roto, hay copias o tenia
  /// menos que lo que tenemos).
  void _absorbDisk() {
    final File m = mainFile;
    String sig = 'none';
    try {
      if (m.existsSync()) {
        final FileStat st = m.statSync();
        sig = '${st.size}|${st.modified.millisecondsSinceEpoch}';
      }
    } catch (_) {}
    final List<File> copies = _listCopies();
    if (sig == _mainSig &&
        copies.isEmpty &&
        (entries.isEmpty || encodeBailableTracks(entries) == _masterEncoded)) {
      return;
    }
    if (sig != _mainSig) {
      _mainSig = sig;
      Map<String, BailableEntry>? d;
      if (sig != 'none') {
        try {
          d = decodeBailableDoc(m.readAsStringSync());
        } catch (_) {}
      }
      if (d == null) {
        _mainBad = true;
        _diskEncoded = '';
      } else {
        _mainBad = false;
        mergeBailableInto(entries, d);
        _diskEncoded = encodeBailableTracks(d);
      }
    }
    for (final File c in copies) {
      Map<String, BailableEntry>? d;
      try {
        d = decodeBailableDoc(c.readAsStringSync());
      } catch (_) {}
      // Una copia que no se entiende NO se borra: puede ser de otra cosa.
      if (d == null) continue;
      mergeBailableInto(entries, d);
      if (!_copies.any((File x) => x.path == c.path)) _copies.add(c);
    }
    // Sucio si falta o esta roto el archivo de la carpeta, hay copias por
    // mezclar, la carpeta tiene menos que lo que sabemos o la copia interna
    // esta atrasada.
    if (_copies.isNotEmpty ||
        (entries.isNotEmpty &&
            (_mainBad ||
                encodeBailableTracks(entries) != _diskEncoded ||
                encodeBailableTracks(entries) != _masterEncoded))) {
      _dirty = true;
    }
    // Gabriel t713u: el archivo existe desde la instalacion; si falta se crea
    // (vacio si no hay nada que guardar). Uno que ya existe NUNCA se pisa.
    if (sig == 'none') _dirty = true;
  }

  /// Importa UNA vez la cache vieja (por ruta absoluta + mtime y marcas).
  void _importLegacy() {
    if (_legacyDone) return;
    final String dir = libraryCacheRoot();
    final File feats = File(
      '$dir${Platform.pathSeparator}$kBailableLegacyFeatsName',
    );
    final File marks = File(
      '$dir${Platform.pathSeparator}$kBailableLegacyMarksName',
    );
    final bool hasF = feats.existsSync();
    final bool hasM = marks.existsSync();
    if (!hasF && !hasM) return;
    int n = 0;
    if (hasF) {
      Map<dynamic, dynamic>? tracks;
      try {
        final Object? d = jsonDecode(feats.readAsStringSync());
        if (d is Map && d['tracks'] is Map) {
          tracks = d['tracks'] as Map<dynamic, dynamic>;
        }
      } catch (_) {}
      if (tracks != null && tracks.isNotEmpty) {
        for (final File f in bailableAudioFiles(root)) {
          final Object? raw = tracks[audioPathKey(f.path)];
          if (raw is! Map) continue;
          final Object? prob = raw['prob'];
          final Object? mt = raw['mtimeMs'];
          if (prob is! num || mt is! num) continue;
          final FileStat st = f.statSync();
          if (st.modified.millisecondsSinceEpoch != mt.toInt()) continue;
          final String? rel = relOf(f.path);
          if (rel == null) continue;
          final Map<String, double> ft = <String, double>{
            for (final MapEntry<dynamic, dynamic> e in raw.entries)
              if (e.key is String &&
                  e.value is num &&
                  e.key != 'prob' &&
                  e.key != 'model' &&
                  e.key != 'mtimeMs')
                e.key as String: (e.value as num).toDouble(),
          };
          final Object? model = raw['model'];
          _merge(
            BailableEntry(
              rel: rel,
              size: st.size,
              prob: prob.toDouble(),
              feats: ft,
              model: model is num ? model.toInt() : 0,
              analyzedMs: st.modified.millisecondsSinceEpoch,
            ),
          );
          n++;
        }
      }
    }
    if (hasM) {
      int at = 0;
      try {
        at = marks.lastModifiedSync().millisecondsSinceEpoch;
      } catch (_) {}
      try {
        final Object? d = jsonDecode(marks.readAsStringSync());
        final Object? m = d is Map ? d['marks'] : null;
        if (m is Map) {
          for (final Object? v in m.values) {
            if (v is! Map) continue;
            final Object? p = v['path'];
            final Object? mk = v['mark'];
            if (p is! String || (mk != 'always' && mk != 'never')) continue;
            final String? rel = relOf(p);
            if (rel == null) continue;
            _merge(
              BailableEntry(
                rel: rel,
                size: _sizeOfFile(p),
                mark: mk as String,
                markMs: at,
              ),
            );
            n++;
          }
        }
      } catch (_) {}
    }
    _legacyDone = true;
    if (n > 0) _dirty = true;
  }

  void _merge(BailableEntry e) {
    final String k = e.key;
    final BailableEntry? cur = entries[k];
    entries[k] = cur == null ? e : mergeBailableEntry(cur, e);
  }

  // ------------------------------------------------------------- consulta

  BailableEntry? entryOf(String path) {
    ensureLoaded();
    final String? k = keyOf(path);
    return k == null ? null : entries[k];
  }

  /// Probabilidad guardada si es de este [model] y, con [size] > 0, del
  /// mismo tamano (otro tamano = otro archivo: se vuelve a analizar).
  double? probOf(String path, {required int model, int size = 0}) {
    final BailableEntry? e = entryOf(path);
    if (e == null || !e.hasAnalysis || e.model != model) return null;
    if (size > 0 && e.size != size) return null;
    return e.prob;
  }

  /// `always`, `never` o null (sin marca o quitada).
  String? markOf(String path) {
    final BailableEntry? e = entryOf(path);
    final String? m = e?.mark;
    return m == kBailableAlways || m == kBailableNever ? m : null;
  }

  // ------------------------------------------------------------- escritura

  void put(
    String path,
    Map<String, double> feats,
    double prob, {
    required int model,
    required int size,
  }) {
    ensureLoaded();
    final String? rel = relOf(path);
    final String? k = keyOf(path);
    if (rel == null || k == null) return;
    final BailableEntry? cur = entries[k];
    if (cur != null &&
        cur.prob == prob &&
        cur.size == size &&
        cur.model == model) {
      return;
    }
    entries[k] = BailableEntry(
      rel: cur?.rel ?? rel,
      size: size,
      prob: prob,
      feats: <String, double>{
        for (final MapEntry<String, double> e in feats.entries)
          e.key: double.parse(e.value.toStringAsFixed(6)),
      },
      model: model,
      analyzedMs: DateTime.now().millisecondsSinceEpoch,
      mark: cur?.mark,
      markMs: cur?.markMs ?? 0,
    );
    _docModel = model;
    _dirty = true;
    _schedule(kBailableSaveDelay);
  }

  /// Pone o quita ([mark] null) la marca; la fecha de ahora hace que gane.
  void setMark(String path, String? mark) {
    ensureLoaded();
    final String? rel = relOf(path);
    final String? k = keyOf(path);
    if (rel == null || k == null) return;
    final BailableEntry? cur = entries[k];
    final int now = DateTime.now().millisecondsSinceEpoch;
    final int at = cur != null && cur.markMs >= now ? cur.markMs + 1 : now;
    entries[k] = BailableEntry(
      rel: cur?.rel ?? rel,
      size: cur?.size ?? _sizeOfFile(path),
      prob: cur?.prob,
      feats: cur?.feats ?? const <String, double>{},
      model: cur?.model ?? 0,
      analyzedMs: cur?.analyzedMs ?? 0,
      mark: mark ?? kBailableNone,
      markMs: at,
    );
    _dirty = true;
  }

  /// Sync LAN: une lo que llego de otro dispositivo para [path] (ya escrito
  /// aqui) con lo que ya hay: por cancion, sin pisar nada de este lado.
  /// [e] trae solo datos; la ruta relativa es la de ESTE dispositivo.
  void mergeIncoming(String path, BailableEntry e) {
    ensureLoaded();
    final String? rel = relOf(path);
    if (rel == null) return;
    final int size = _sizeOfFile(path);
    // Otro tamano que el de lo recibido: ese analisis no es de este archivo.
    final bool sameFile = e.size > 0 && e.size == size;
    final BailableEntry mine = BailableEntry(
      rel: rel,
      size: sameFile ? size : 0,
      prob: sameFile ? e.prob : null,
      feats: sameFile ? e.feats : const <String, double>{},
      model: sameFile ? e.model : 0,
      analyzedMs: sameFile ? e.analyzedMs : 0,
      mark: e.mark,
      markMs: e.markMs,
    );
    if (mine.isEmpty) return;
    final String k = mine.key;
    final BailableEntry? cur = entries[k];
    final BailableEntry merged = cur == null
        ? mine
        : mergeBailableEntry(cur, mine);
    if (cur != null &&
        encodeBailableTracks(<String, BailableEntry>{k: cur}) ==
            encodeBailableTracks(<String, BailableEntry>{k: merged})) {
      return;
    }
    entries[k] = merged;
    _docModel = merged.hasAnalysis ? merged.model : _docModel;
    _dirty = true;
    _schedule(kBailableSaveDelay);
  }

  void _schedule(Duration d) {
    _timer?.cancel();
    _timer = Timer(d, () => unawaited(flush()));
  }

  /// Vuelve a mirar la carpeta (otro dispositivo pudo pisar el archivo o
  /// dejar copias) y guarda si hace falta.
  Future<void> refresh() async {
    if (!_loaded) return;
    try {
      _absorbDisk();
    } catch (_) {}
    if (_dirty) await flush();
  }

  /// Guarda: primero la copia maestra interna y luego el archivo de la
  /// carpeta (temporal + rename, verificado); solo entonces borra las copias
  /// `(1)` ya mezcladas. Devuelve si el archivo de la carpeta quedo bien.
  Future<bool> flush() async {
    _timer?.cancel();
    _timer = null;
    if (!_loaded) return true;
    try {
      _absorbDisk();
    } catch (_) {}
    if (!_dirty) return true;
    final String master = encodeBailableDoc(
      entries,
      model: _docModel,
      extra: <String, Object>{'legacy': _legacyDone},
    );
    if (await _writeAtomic(
      masterFile,
      File('${masterFile.path}.tmp'),
      master,
    )) {
      _masterEncoded = encodeBailableTracks(entries);
    }
    if (!Directory(root).existsSync()) return false;
    // Solo la copia interna estaba atrasada: el archivo de la carpeta ya dice
    // lo mismo y no se toca (ni su fecha).
    if (!_mainBad &&
        _copies.isEmpty &&
        _mainSig != null &&
        _mainSig != 'none' &&
        encodeBailableTracks(entries) == _diskEncoded) {
      _dirty = false;
      return true;
    }
    final String text = encodeBailableDoc(entries, model: _docModel);
    final bool ok = await _writeAtomic(mainFile, _tmpFile, text);
    if (!ok) {
      _schedule(const Duration(minutes: 5));
      return false;
    }
    bool verified = false;
    try {
      final Map<String, BailableEntry>? back = decodeBailableDoc(
        await mainFile.readAsString(),
      );
      verified = back != null && back.length == entries.length;
    } catch (_) {}
    if (!verified) {
      _schedule(const Duration(minutes: 5));
      return false;
    }
    try {
      final FileStat st = mainFile.statSync();
      _mainSig = '${st.size}|${st.modified.millisecondsSinceEpoch}';
    } catch (_) {}
    _diskEncoded = encodeBailableTracks(entries);
    _mainBad = false;
    _dirty = false;
    hideOnWindows(mainFile.path);
    _deleteMergedCopies();
    return true;
  }

  /// Borra SOLO las copias de la lista hechas por el sistema ya mezcladas
  /// (nombre `(1)` / `- Copy` en la raiz). Nada mas.
  void _deleteMergedCopies() {
    for (final File c in List<File>.of(_copies)) {
      try {
        final String name = c.path.replaceAll('\\', '/').split('/').last;
        final String parent = audioPathKey(c.parent.path, foldCase: false);
        if (!isBailableCopyName(name) || parent.toLowerCase() != _rnLower) {
          continue;
        }
        if (c.existsSync()) c.deleteSync();
      } catch (_) {}
    }
    _copies.clear();
  }

  Future<bool> _writeAtomic(File target, File tmp, String text) async {
    try {
      await tmp.parent.create(recursive: true);
      await tmp.writeAsString(text, flush: true);
      await tmp.rename(target.path);
      return true;
    } catch (_) {
      try {
        if (tmp.existsSync()) tmp.deleteSync();
      } catch (_) {}
      return false;
    }
  }

  void dispose() {
    _timer?.cancel();
    _timer = null;
  }
}

/// Listas por raiz de Musica.
class BailableStore {
  BailableStore._();

  static final Map<String, BailableRoot> _roots = <String, BailableRoot>{};

  static BailableRoot _rootFor(String root) =>
      _roots.putIfAbsent(root, () => BailableRoot(root));

  /// Lista de la raiz de Musica que contiene [path] (null si esta fuera de
  /// la biblioteca: ahi sigue valiendo la cache vieja por ruta absoluta).
  static BailableRoot? forPath(String path) {
    for (final String r in libraryRoots()) {
      if (r.isEmpty) continue;
      final BailableRoot b = _rootFor(r);
      if (b.relOf(path) != null) {
        b.ensureLoaded();
        return b;
      }
    }
    return null;
  }

  /// Arranque: carga cada raiz que exista (importa la cache vieja, mezcla el
  /// archivo, las copias y la copia maestra) y guarda lo que falte.
  /// Devuelve true si todas las raices quedaron con su archivo bien escrito
  /// (false = falta permiso o la carpeta aun no existe: reintentar luego).
  static Future<bool> syncAll() async {
    bool ok = true;
    for (final String r in libraryRoots()) {
      if (r.isEmpty) continue;
      if (!Directory(r).existsSync()) {
        ok = false;
        continue;
      }
      final BailableRoot b = _rootFor(r);
      b.ensureLoaded();
      await b.refresh();
      if (b.dirty || !b.mainFile.existsSync()) ok = false;
    }
    return ok;
  }

  /// Vuelve a mirar las raices YA cargadas (no carga ninguna nueva).
  static Future<void> refreshAll() async {
    for (final BailableRoot b in List<BailableRoot>.of(_roots.values)) {
      await b.refresh();
    }
  }

  static Future<void> flushAll() async {
    for (final BailableRoot b in List<BailableRoot>.of(_roots.values)) {
      await b.flush();
    }
  }

  /// Solo pruebas: olvida todo lo cargado (como reiniciar la app).
  static void debugReset() {
    for (final BailableRoot b in _roots.values) {
      b.dispose();
    }
    _roots.clear();
  }
}
