// C3 similitud (Gabriel 2026-12-04, t569u): almacen persistente de vectores y
// paquete `gatomix_similitud_v1.json` hecho en la laptop (herramienta C1).
//
// El almacen vive en la carpeta de soporte de la app (la da quien llama), no
// en el espejo `folder_cache` (en Android cae en la carpeta temporal) ni en
// la biblioteca: aqui nunca se escribe dentro de ReGenial.
// Dos caminos: importar lo que trae el paquete y, si falta, calcular en el
// telefono (C8). Las pistas `_K` nunca entran: ni al importar ni al guardar.
import 'dart:convert';
import 'dart:io';

import '../audio_path.dart';
import 'similitud_math.dart';

const String kSimStoreFormat = 'gatomix_similitud_store';
const String kSimPackageFormat = 'gatomix_similitud';
const String kSimPackageFile = 'gatomix_similitud_v1.json';
const String kSimModel = 'clap2-xs-audioxl-s1B-int8';

/// De donde salio el vector.
const String kSimFromPackage = 'paquete';
const String kSimFromPhone = 'telefono';

/// Metadatos que viajan con el vector (lo nulo no se guarda).
class SimMeta {
  const SimMeta({
    this.bpm,
    this.camelot,
    this.energy,
    this.energyLevel,
    this.genre,
  });
  final double? bpm;
  final String? camelot;
  final double? energy;
  final int? energyLevel;
  final String? genre;

  factory SimMeta.fromJson(Map<String, dynamic> j) => SimMeta(
    bpm: (j['bpm'] as num?)?.toDouble(),
    camelot: j['camelot'] as String?,
    energy: (j['energy'] as num?)?.toDouble(),
    energyLevel: (j['energyLevel'] as num?)?.toInt(),
    genre: j['genre'] as String?,
  );

  Map<String, dynamic> toJson() => <String, dynamic>{
    if (bpm != null) 'bpm': bpm,
    if (camelot != null && camelot!.isNotEmpty) 'camelot': camelot,
    if (energy != null) 'energy': energy,
    if (energyLevel != null) 'energyLevel': energyLevel,
    if (genre != null && genre!.isNotEmpty) 'genre': genre,
  };
}

class SimEntry {
  const SimEntry({
    required this.path,
    required this.bytes,
    required this.vec,
    required this.source,
    this.clips = 13,
    this.meta = const SimMeta(),
  });
  final String path;
  final int bytes;
  final List<double> vec;
  final String source;
  final int clips;
  final SimMeta meta;

  Map<String, dynamic> toJson() => <String, dynamic>{
    'ruta': path,
    'bytes': bytes,
    'vec': simVecToBase64(vec),
    'origen': source,
    'recortes': clips,
    if (meta.toJson().isNotEmpty) 'meta': meta.toJson(),
  };
}

/// Resultado de importar un paquete (conteos exactos para el reporte).
class SimImportResult {
  int imported = 0;
  int kept = 0;
  int rejectedKaraoke = 0;
  int missing = 0;
  int sizeMismatch = 0;
  int badVector = 0;
  String? error;
  int get total =>
      imported + kept + rejectedKaraoke + missing + sizeMismatch + badVector;
}

class SimilitudStore {
  SimilitudStore(this.file);

  /// `<soporte>/similitud/similitud_v1.json` (lo arma el servicio).
  final File file;
  final Map<String, SimEntry> _byKey = <String, SimEntry>{};

  int get length => _byKey.length;
  Iterable<SimEntry> get entries => _byKey.values;

  SimEntry? entryOf(String path) => _byKey[audioPathKey(path)];

  /// Cierto si ya hay vector para [path] con el mismo tamano de archivo.
  bool hasVector(String path, {int? bytes}) {
    final SimEntry? e = entryOf(path);
    return e != null && (bytes == null || e.bytes == bytes);
  }

  /// Guarda (o reemplaza) un vector. `_K` nunca entra.
  bool put(SimEntry e) {
    if (isKaraokeAudioPath(e.path) || e.vec.isEmpty) return false;
    _byKey[audioPathKey(e.path)] = e;
    return true;
  }

  Future<void> load() async {
    _byKey.clear();
    if (!await file.exists()) return;
    try {
      final Object? j = jsonDecode(await file.readAsString());
      if (j is! Map || j['formato'] != kSimStoreFormat) return;
      for (final Object? o
          in (j['canciones'] as List<Object?>? ?? const <Object?>[])) {
        if (o is! Map) continue;
        final Map<String, dynamic> m = o.cast<String, dynamic>();
        final String? p = m['ruta'] as String?;
        final String? v = m['vec'] as String?;
        if (p == null || v == null) continue;
        put(
          SimEntry(
            path: p,
            bytes: (m['bytes'] as num?)?.toInt() ?? -1,
            vec: simVecFromBase64(v),
            source: m['origen'] as String? ?? kSimFromPhone,
            clips: (m['recortes'] as num?)?.toInt() ?? 13,
            meta: m['meta'] is Map
                ? SimMeta.fromJson((m['meta'] as Map).cast<String, dynamic>())
                : const SimMeta(),
          ),
        );
      }
    } catch (_) {
      _byKey.clear();
    }
  }

  /// Escritura atomica (`.part` + rename): nunca queda un archivo a medias.
  Future<void> save() async {
    await file.parent.create(recursive: true);
    final File tmp = File('${file.path}.part');
    final List<SimEntry> list = _byKey.values.toList()
      ..sort((SimEntry a, SimEntry b) => a.path.compareTo(b.path));
    await tmp.writeAsString(
      jsonEncode(<String, dynamic>{
        'formato': kSimStoreFormat,
        'version': 1,
        'modelo': kSimModel,
        'canciones': <Map<String, dynamic>>[
          for (final SimEntry e in list) e.toJson(),
        ],
      }),
      flush: true,
    );
    if (await file.exists()) await file.delete();
    await tmp.rename(file.path);
  }

  /// Importa un paquete de la laptop. [musicRoot] es la raiz de Musica del
  /// telefono (las rutas del paquete son relativas a ella). [sizeOf] da el
  /// tamano real del archivo (null si no existe). No pisa lo que ya hay con
  /// el mismo tamano.
  SimImportResult importPackage(
    Map<String, dynamic> pkg, {
    required String musicRoot,
    required int? Function(String absPath) sizeOf,
  }) {
    final SimImportResult r = SimImportResult();
    if (pkg['formato'] != kSimPackageFormat || pkg['version'] != 1) {
      r.error = 'formato o version desconocidos';
      return r;
    }
    if (pkg['modelo'] != kSimModel) {
      r.error = 'modelo distinto: ${pkg['modelo']}';
      return r;
    }
    final int clips = (pkg['recortes'] as num?)?.toInt() ?? 13;
    final String root = musicRoot
        .replaceAll('\\', '/')
        .replaceFirst(RegExp(r'/+$'), '');
    for (final Object? o
        in (pkg['canciones'] as List<Object?>? ?? const <Object?>[])) {
      if (o is! Map) continue;
      final Map<String, dynamic> m = o.cast<String, dynamic>();
      final String rel = (m['ruta'] as String? ?? '').replaceAll('\\', '/');
      if (rel.isEmpty || rel.split('/').contains('..')) {
        r.missing++;
        continue;
      }
      if (isKaraokeAudioPath(rel)) {
        r.rejectedKaraoke++;
        continue;
      }
      final String abs = '$root/$rel';
      final int? size = sizeOf(abs);
      if (size == null) {
        r.missing++;
        continue;
      }
      if (size != (m['bytes'] as num?)?.toInt()) {
        r.sizeMismatch++;
        continue;
      }
      if (hasVector(abs, bytes: size)) {
        r.kept++;
        continue;
      }
      List<double> vec;
      try {
        vec = simVecFromBase64(m['vec'] as String);
      } catch (_) {
        r.badVector++;
        continue;
      }
      if (vec.length != 320) {
        r.badVector++;
        continue;
      }
      put(
        SimEntry(
          path: abs,
          bytes: size,
          vec: vec,
          source: kSimFromPackage,
          clips: clips,
          meta: SimMeta.fromJson(m),
        ),
      );
      r.imported++;
    }
    return r;
  }
}
