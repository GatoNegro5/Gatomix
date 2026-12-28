import 'dart:convert';
import 'dart:io';

/// UX-LOCAL-FIRST-STORE: respaldo y restauracion local portable en JSON.
///
/// Clean-room, Dart puro (dart:io + dart:convert): sin Flutter, sin red, sin
/// dependencias nuevas y sin condicionales de plataforma. Sirve igual para
/// AppEdition.store y AppEdition.personal en Windows, macOS, Android e iPhone.
///
/// La carpeta raiz la pasa quien llama (por ejemplo, la carpeta de
/// getSessionPath(), Music/DjPlaylists). Solo se respaldan archivos .json de
/// estado local. Nunca se leen ni escriben audios, letras .lrc, copias .bak,
/// pistas _K ni nada dentro de ReGenial.

/// Version del esquema del archivo de respaldo.
const int kLocalBackupSchema = 1;

/// Prefijo del nombre: gatomix_backup_YYYY-MM-DD.json
const String kLocalBackupPrefix = 'gatomix_backup_';

/// Error de validacion o de ruta no permitida. Nunca deja escrituras a medias.
class LocalBackupException implements Exception {
  LocalBackupException(this.message);

  final String message;

  @override
  String toString() => 'LocalBackupException: $message';
}

/// Resultado de exportLocalBackup.
class LocalBackupExportResult {
  LocalBackupExportResult({
    required this.file,
    required this.included,
    required this.skipped,
  });

  /// Archivo de respaldo escrito.
  final File file;

  /// Rutas relativas (con '/') incluidas, ordenadas.
  final List<String> included;

  /// Rutas relativas .json omitidas (copia .bak, _K, JSON invalido, enlace).
  final List<String> skipped;
}

/// Contenido validado de un respaldo (inspectLocalBackup).
class LocalBackupInspection {
  LocalBackupInspection({
    required this.schema,
    required this.exportedAt,
    required this.appEdition,
    required this.files,
  });

  final int schema;
  final String exportedAt;
  final String appEdition;

  /// Ruta relativa segura -> contenido JSON ya decodificado.
  final Map<String, Object?> files;
}

/// Resultado de importLocalBackup.
class LocalBackupImportResult {
  LocalBackupImportResult();

  /// Archivos que no existian y se crearon.
  final List<String> added = <String>[];

  /// Archivos existentes conservados (overwrite: false).
  final List<String> kept = <String>[];

  /// Archivos existentes reemplazados (overwrite: true), con copia .bak.
  final List<String> replaced = <String>[];

  /// Copias .bak creadas antes de reemplazar.
  final List<String> backups = <String>[];

  /// Entradas omitidas por seguridad (por ejemplo, el destino es un enlace).
  final List<String> skipped = <String>[];
}

String _sep(String path) => path.replaceAll('\\', '/');

List<String> _segments(String path) =>
    _sep(path).split('/').where((String s) => s.isNotEmpty).toList();

bool _isInsideReGenial(String path) =>
    _segments(path).any((String s) => s.toLowerCase() == 'regenial');

String _baseName(String path) {
  final List<String> s = _segments(path);
  return s.isEmpty ? '' : s.last;
}

bool _isLink(String path) =>
    FileSystemEntity.typeSync(path, followLinks: false) ==
    FileSystemEntityType.link;

/// Lanza si [dir] (o su ruta real) esta dentro de ReGenial.
void _guardRoot(Directory dir, String label) {
  if (_isInsideReGenial(dir.absolute.path)) {
    throw LocalBackupException('$label dentro de ReGenial no esta permitido');
  }
  if (dir.existsSync()) {
    String real = dir.absolute.path;
    try {
      real = dir.resolveSymbolicLinksSync();
    } catch (_) {}
    if (_isInsideReGenial(real)) {
      throw LocalBackupException('$label dentro de ReGenial no esta permitido');
    }
  }
}

bool _isKaraokeName(String name) {
  final String n = name.toLowerCase();
  return n.contains('_k.') || n.endsWith('_k');
}

bool _isBackupArtifact(String name) =>
    name.toLowerCase().startsWith(kLocalBackupPrefix);

/// Motivo para omitir un .json, o null si se puede respaldar.
String? _skipReason(String relative) {
  final String name = _baseName(relative);
  final String lower = name.toLowerCase();
  if (!lower.endsWith('.json')) return 'no es .json';
  if (lower.contains('.bak')) return 'copia .bak';
  if (_isKaraokeName(name)) return 'pista _K';
  if (_isBackupArtifact(name)) return 'archivo de respaldo';
  if (_segments(relative).any((String s) => s.toLowerCase() == 'regenial')) {
    return 'ReGenial';
  }
  return null;
}

/// Valida una ruta relativa guardada en el respaldo. Lanza si es insegura.
void _validateRelative(String relative) {
  if (relative.isEmpty) {
    throw LocalBackupException('Ruta vacia en el respaldo');
  }
  if (relative.contains('\\')) {
    throw LocalBackupException('Ruta con \\ no permitida: $relative');
  }
  if (relative.startsWith('/') ||
      RegExp(r'^[A-Za-z]:').hasMatch(relative) ||
      relative.contains(':')) {
    throw LocalBackupException('Ruta absoluta no permitida: $relative');
  }
  for (final String p in relative.split('/')) {
    if (p.isEmpty || p == '.' || p == '..') {
      throw LocalBackupException('Ruta no permitida: $relative');
    }
    if (p.toLowerCase() == 'regenial') {
      throw LocalBackupException('Ruta hacia ReGenial no permitida: $relative');
    }
  }
  final String? reason = _skipReason(relative);
  if (reason != null) {
    throw LocalBackupException('Entrada no permitida ($reason): $relative');
  }
}

String _two(int n) => n.toString().padLeft(2, '0');

/// Fecha local YYYY-MM-DD.
String localBackupDateStamp(DateTime when) {
  final DateTime d = when.toLocal();
  return '${d.year.toString().padLeft(4, '0')}-${_two(d.month)}-${_two(d.day)}';
}

/// ISO-8601 con zona horaria (por ejemplo 2026-12-28T17:40:00.000-05:00).
String localBackupTimestamp(DateTime when) {
  final Duration off = when.timeZoneOffset;
  final String base = when.toIso8601String();
  final String body =
      base.endsWith('Z') ? base.substring(0, base.length - 1) : base;
  final String sign = off.isNegative ? '-' : '+';
  final Duration abs = off.abs();
  return '$body$sign${_two(abs.inHours)}:${_two(abs.inMinutes % 60)}';
}

/// Nombre libre en [destinationDir]: gatomix_backup_YYYY-MM-DD.json, o con
/// sufijo _2, _3... si ya existe.
String nextLocalBackupFileName(Directory destinationDir, {DateTime? now}) {
  final String stamp = localBackupDateStamp(now ?? DateTime.now());
  final String sep = Platform.pathSeparator;
  final String first = '$kLocalBackupPrefix$stamp.json';
  if (!File('${destinationDir.path}$sep$first').existsSync()) return first;
  for (int i = 2; i < 100000; i++) {
    final String name = '$kLocalBackupPrefix${stamp}_$i.json';
    if (!File('${destinationDir.path}$sep$name').existsSync()) return name;
  }
  throw LocalBackupException('No hay nombre libre para el respaldo');
}

void _writeAtomic(File target, String text) {
  final File tmp = File('${target.path}.tmp');
  if (tmp.existsSync()) tmp.deleteSync();
  tmp.writeAsStringSync(text, flush: true);
  try {
    tmp.renameSync(target.path);
  } catch (_) {
    if (tmp.existsSync()) tmp.deleteSync();
    rethrow;
  }
}

/// Exporta los .json de estado local de [sourceDir] (recursivo) a un archivo
/// nuevo en [destinationDir]. [appEdition] es 'store' o 'personal'.
LocalBackupExportResult exportLocalBackup({
  required Directory sourceDir,
  required Directory destinationDir,
  required String appEdition,
  DateTime? now,
}) {
  _guardRoot(sourceDir, 'Carpeta de origen');
  _guardRoot(destinationDir, 'Carpeta de destino');
  if (!sourceDir.existsSync()) {
    throw LocalBackupException('No existe la carpeta de origen');
  }
  final String edition = appEdition.trim().toLowerCase();
  if (edition != 'store' && edition != 'personal') {
    throw LocalBackupException('appEdition debe ser store o personal');
  }
  destinationDir.createSync(recursive: true);

  final Map<String, Object?> files = <String, Object?>{};
  final List<String> skipped = <String>[];
  final String rootReal = _sep(sourceDir.resolveSymbolicLinksSync())
      .replaceAll(RegExp(r'/+$'), '');
  final String rootPrefix =
      _sep(sourceDir.absolute.path).replaceAll(RegExp(r'/+$'), '');

  void walk(Directory dir) {
    final List<FileSystemEntity> entries = dir.listSync(followLinks: false)
      ..sort((FileSystemEntity a, FileSystemEntity b) =>
          a.path.compareTo(b.path));
    for (final FileSystemEntity e in entries) {
      final String abs = _sep(e.absolute.path);
      final String rel = abs.toLowerCase().startsWith('${rootPrefix.toLowerCase()}/')
          ? abs.substring(rootPrefix.length + 1)
          : _baseName(abs);
      final FileSystemEntityType type =
          FileSystemEntity.typeSync(e.path, followLinks: false);
      if (type == FileSystemEntityType.link) {
        if (rel.toLowerCase().endsWith('.json')) skipped.add(rel);
        continue;
      }
      if (type == FileSystemEntityType.directory) {
        final String dirName = _baseName(rel);
        if (dirName.toLowerCase() == 'regenial' || dirName.startsWith('.')) {
          continue;
        }
        walk(Directory(e.path));
        continue;
      }
      if (type != FileSystemEntityType.file) continue;
      if (!rel.toLowerCase().endsWith('.json')) continue;
      final String? reason = _skipReason(rel);
      if (reason != null) {
        skipped.add(rel);
        continue;
      }
      // La ruta real no puede salir de la raiz ni caer en ReGenial.
      String real = e.path;
      try {
        real = File(e.path).resolveSymbolicLinksSync();
      } catch (_) {}
      if (_isInsideReGenial(real) ||
          !_sep(real)
              .toLowerCase()
              .startsWith('${rootReal.toLowerCase()}/')) {
        skipped.add(rel);
        continue;
      }
      try {
        files[rel] = jsonDecode(File(e.path).readAsStringSync());
      } catch (_) {
        skipped.add(rel);
      }
    }
  }

  walk(sourceDir);

  final List<String> included = files.keys.toList()..sort();
  final DateTime when = now ?? DateTime.now();
  final Map<String, Object?> doc = <String, Object?>{
    'schema': kLocalBackupSchema,
    'exportedAt': localBackupTimestamp(when),
    'appEdition': edition,
    'files': <String, Object?>{for (final String k in included) k: files[k]},
  };
  final String text =
      '${const JsonEncoder.withIndent('  ').convert(doc)}\n';
  final File out = File(
    '${destinationDir.path}${Platform.pathSeparator}${nextLocalBackupFileName(destinationDir, now: when)}',
  );
  _writeAtomic(out, text);
  skipped.sort();
  return LocalBackupExportResult(
    file: out,
    included: included,
    skipped: skipped,
  );
}

/// Lee y valida un respaldo sin escribir nada. Lanza [LocalBackupException]
/// si el JSON esta corrupto, el esquema no es valido o alguna ruta es insegura.
LocalBackupInspection inspectLocalBackup(File backupFile) {
  if (!backupFile.existsSync()) {
    throw LocalBackupException('No existe el archivo de respaldo');
  }
  Object? decoded;
  try {
    decoded = jsonDecode(backupFile.readAsStringSync());
  } catch (_) {
    throw LocalBackupException('El respaldo no es JSON valido');
  }
  if (decoded is! Map<String, dynamic>) {
    throw LocalBackupException('El respaldo no es un objeto JSON');
  }
  final Object? schema = decoded['schema'];
  if (schema is! int || schema != kLocalBackupSchema) {
    throw LocalBackupException('Version de respaldo no soportada: $schema');
  }
  final Object? exportedAt = decoded['exportedAt'];
  if (exportedAt is! String || DateTime.tryParse(exportedAt) == null) {
    throw LocalBackupException('exportedAt invalido');
  }
  final Object? edition = decoded['appEdition'];
  if (edition is! String ||
      (edition != 'store' && edition != 'personal')) {
    throw LocalBackupException('appEdition invalido: $edition');
  }
  final Object? rawFiles = decoded['files'];
  if (rawFiles is! Map<String, dynamic>) {
    throw LocalBackupException('files invalido');
  }
  final Map<String, Object?> files = <String, Object?>{};
  for (final MapEntry<String, dynamic> e in rawFiles.entries) {
    _validateRelative(e.key);
    files[e.key] = e.value;
  }
  return LocalBackupInspection(
    schema: schema,
    exportedAt: exportedAt,
    appEdition: edition,
    files: files,
  );
}

/// Restaura un respaldo en [targetDir].
///
/// Por defecto ([overwrite] = false) es no destructivo: solo agrega archivos
/// que no existen y conserva los del receptor. Con [overwrite] = true, antes
/// de reemplazar un archivo existente guarda una copia ``<archivo>.bak``.
/// Nunca borra archivos del receptor que no esten en el respaldo.
LocalBackupImportResult importLocalBackup({
  required File backupFile,
  required Directory targetDir,
  bool overwrite = false,
}) {
  final LocalBackupInspection info = inspectLocalBackup(backupFile);
  _guardRoot(targetDir, 'Carpeta de destino');
  targetDir.createSync(recursive: true);
  _guardRoot(targetDir, 'Carpeta de destino');

  final String sep = Platform.pathSeparator;
  final String rootAbs =
      _sep(targetDir.absolute.path).replaceAll(RegExp(r'/+$'), '');
  final LocalBackupImportResult result = LocalBackupImportResult();

  // Primero se validan todos los destinos; despues se escribe.
  final Map<String, File> targets = <String, File>{};
  for (final String rel in info.files.keys) {
    final List<String> parts = rel.split('/');
    String current = rootAbs;
    for (int i = 0; i < parts.length - 1; i++) {
      current = '$current/${parts[i]}';
      if (_isLink(current)) {
        throw LocalBackupException('Carpeta destino es un enlace: $rel');
      }
      if (File(current).existsSync()) {
        throw LocalBackupException('Una carpeta destino es un archivo: $rel');
      }
    }
    final File f = File('$rootAbs/${parts.join('/')}'
        .replaceAll('/', sep));
    if (_isLink(f.path)) {
      result.skipped.add(rel);
      continue;
    }
    targets[rel] = f;
  }

  final List<String> rels = targets.keys.toList()..sort();
  for (final String rel in rels) {
    final File f = targets[rel]!;
    final String text =
        '${const JsonEncoder.withIndent('  ').convert(info.files[rel])}\n';
    if (f.existsSync()) {
      if (!overwrite) {
        result.kept.add(rel);
        continue;
      }
      final File bak = File('${f.path}.bak');
      if (_isLink(bak.path)) {
        result.skipped.add(rel);
        continue;
      }
      f.copySync(bak.path);
      result.backups.add('$rel.bak');
      _writeAtomic(f, text);
      result.replaced.add(rel);
    } else {
      f.parent.createSync(recursive: true);
      _writeAtomic(f, text);
      result.added.add(rel);
    }
  }
  return result;
}
