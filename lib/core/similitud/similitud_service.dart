// Similitud C6 (Gabriel pt569u, 2026-12-04): servicio de "canciones
// parecidas" para la Radio. Junta el almacen (C3), la matematica (C2) y la
// LDA versionada del bundle (C4). Sin Rust: el calculo en el telefono (C8)
// le entrega los recortes ya medidos.
//
// Dos caminos: el paquete de la laptop se importa (Gabriel) y lo que falte se
// calcula en el telefono (los demas usuarios). BPM, Camelot y energia del
// llamador mandan; los del paquete (SimMeta) solo rellenan lo que falte.
import 'dart:convert';
import 'dart:io';

import 'package:flutter/foundation.dart' show debugPrint, visibleForTesting;
import 'package:flutter/services.dart' show rootBundle;
import 'package:path_provider/path_provider.dart';

import '../audio_path.dart';
import 'clap2_model_assets.dart';
import 'similitud_math.dart';
import 'similitud_store.dart';

const String kSimStoreDir = 'similitud';
const String kSimStoreFile = 'similitud_v1.json';

class SimilitudService {
  SimilitudService({required this.store, this.lda});

  final SimilitudStore store;
  SimLda? lda;

  Map<String, SimPoint>? _points;

  static Future<SimilitudService>? _shared;

  /// Servicio unico de la app (se abre una vez).
  static Future<SimilitudService> shared() => _shared ??= open();

  @visibleForTesting
  static void debugSetShared(SimilitudService? s) =>
      _shared = s == null ? null : Future<SimilitudService>.value(s);

  /// `<soporte>/similitud/similitud_v1.json` + LDA del bundle. Sin LDA (o si
  /// falla) compara solo con el coseno centrado. Nunca lanza.
  static Future<SimilitudService> open({
    Future<String> Function()? supportDir,
    Future<String> Function(String key)? loadString,
  }) async {
    final String sep = Platform.pathSeparator;
    String base;
    try {
      base =
          await (supportDir ??
              () async => (await getApplicationSupportDirectory()).path)();
    } catch (e) {
      base = Directory.systemTemp.path;
    }
    final SimilitudStore store = SimilitudStore(
      File('$base$sep$kSimStoreDir$sep$kSimStoreFile'),
    );
    await store.load();
    SimLda? lda;
    try {
      final String txt = await (loadString ?? rootBundle.loadString)(
        Clap2ModelAssets.ldaAsset,
      );
      lda = SimLda.fromJson(jsonDecode(txt) as Map<String, dynamic>);
    } catch (e) {
      debugPrint('[SIMILITUD] sin LDA: $e');
    }
    return SimilitudService(store: store, lda: lda);
  }

  int get count => store.length;

  bool hasVector(String path, {int? bytes}) =>
      store.hasVector(path, bytes: bytes);

  /// Olvida los puntos calculados (tras importar o agregar vectores).
  void invalidate() => _points = null;

  Map<String, SimPoint> _pointsNow() {
    final Map<String, SimPoint>? p = _points;
    if (p != null) return p;
    final List<SimEntry> all = store.entries.toList();
    if (all.isEmpty) return _points = <String, SimPoint>{};
    final List<double> mean = simMean(all.map((SimEntry e) => e.vec));
    return _points = <String, SimPoint>{
      for (final SimEntry e in all) e.path: simPoint(e.vec, mean, lda),
    };
  }

  /// Hasta [n] rutas parecidas a [seed] (sin la semilla, sin [exclude], sin
  /// `_K`). Las rutas salen como las guarda el almacen. Vacio si la semilla
  /// no tiene vector.
  List<String> similarTo(
    String seed, {
    int n = 40,
    Iterable<String> exclude = const <String>[],
    double Function(String path)? bpmOf,
    String? Function(String path)? camelotOf,
    bool Function(String a, String b)? keyCompatible,
    String Function(String path)? artistOf,
  }) {
    final SimEntry? s = store.entryOf(seed);
    if (s == null) return const <String>[];
    final Set<String> out = <String>{
      for (final String p in exclude) audioPathKey(p),
    };
    double? bpm(String p) {
      final double? b = bpmOf?.call(p);
      if (b != null && b > 0) return b;
      return store.entryOf(p)?.meta.bpm;
    }

    String? camelot(String p) {
      final String? k = camelotOf?.call(p);
      if (k != null && k.isNotEmpty) return k;
      return store.entryOf(p)?.meta.camelot;
    }

    return <String>[
      for (final SimHit h in simRank(
        seed: s.path,
        points: _pointsNow(),
        n: n,
        mix: lda?.mix ?? kSimLdaMix,
        exclude: (String p) =>
            out.contains(audioPathKey(p)) || isKaraokeAudioPath(p),
        bpmOf: bpm,
        energyOf: (String p) => store.entryOf(p)?.meta.energy,
        camelotOf: camelot,
        keyCompatible: keyCompatible,
        artistOf: artistOf,
      ))
        h.path,
    ];
  }

  /// Importa el paquete de la laptop y guarda. [musicRoot] = carpeta a la que
  /// son relativas las rutas del paquete (la de Musica; empiezan por
  /// `ReGenial/`).
  Future<SimImportResult> importPackageFile(
    File pkg, {
    required String musicRoot,
    int? Function(String absPath)? sizeOf,
  }) async {
    SimImportResult r;
    try {
      final Object? j = jsonDecode(await pkg.readAsString());
      if (j is! Map) throw const FormatException('no es un objeto');
      r = store.importPackage(
        j.cast<String, dynamic>(),
        musicRoot: musicRoot,
        sizeOf: sizeOf ?? _sizeOf,
      );
    } catch (e) {
      return SimImportResult()..error = 'paquete ilegible: $e';
    }
    if (r.imported > 0) {
      await store.save();
      invalidate();
    }
    return r;
  }

  /// Vector calculado en el telefono: media de los recortes con RMS sobre
  /// -45 dB y L2. `_K` nunca entra. Guarda al momento.
  Future<bool> addComputed(
    String path, {
    required int bytes,
    required List<List<double>> clips,
    required List<double> rmsDb,
  }) async {
    if (clips.isEmpty || clips.length != rmsDb.length) return false;
    final bool ok = store.put(
      SimEntry(
        path: path,
        bytes: bytes,
        vec: simTrackVector(clips, rmsDb),
        source: kSimFromPhone,
        clips: clips.length,
      ),
    );
    if (!ok) return false;
    await store.save();
    invalidate();
    return true;
  }

  static int? _sizeOf(String p) {
    try {
      final File f = File(p);
      return f.existsSync() ? f.lengthSync() : null;
    } catch (_) {
      return null;
    }
  }
}
