/// 3.1.05: reglas puras de LAN Sync (sin I/O), iguales en las 4 plataformas.
/// Nombres sin distinguir mayusculas: Android e iPhone si las distinguen;
/// Windows y macOS no.
library;

/// Sufijo del archivo temporal mientras llega una pista.
const String lanPartSuffix = '.part';

/// Sufijo del sidecar de palabras sincronizadas por pista.
const String lanWordsSuffix = '.gmx_words.json';

/// Archivos `.txt` tecnicos en raiz de biblioteca que nunca viajan por LAN Sync.
const Set<String> lanRootTechnicalTxtNames = <String>{
  'wishlist_pedidos.txt',
  'vista_previa_clasificacion.txt',
};

/// Nombre del archivo (acepta `/` y `\`).
String lanBaseName(String path) {
  final int cut = path.lastIndexOf(RegExp(r'[\\/]'));
  return cut < 0 ? path : path.substring(cut + 1);
}

/// Temporal de un envio cortado: nunca se lista ni viaja.
bool lanIsPart(String name) => name.toLowerCase().endsWith(lanPartSuffix);

/// 3.1.15: pista karaoke `<base>_K.mp3` (sus `.lrc`/`.txt` viajan siempre).
bool lanIsKaraokeMp3(String name) =>
    lanBaseName(name).toLowerCase().endsWith('_k.mp3');

/// Sidecar de palabras `<base>.gmx_words.json`.
bool lanIsWordsJson(String name) =>
    lanBaseName(name).toLowerCase().endsWith(lanWordsSuffix);

/// Audio no permitido en LAN Sync (`.m4a`, `.mp4`): audio es solo `.mp3`.
bool lanIsBlockedAudio(String name) {
  final String n = lanBaseName(name).toLowerCase();
  return n.endsWith('.m4a') || n.endsWith('.mp4');
}

/// `.txt` tecnico de raiz (ej. `wishlist_pedidos.txt`, `vista_previa_clasificacion.txt`).
/// Con [atRoot] en true marca cualquier `.txt` suelto en la raiz del clon.
bool lanIsRootTechnicalTxt(String name, {bool atRoot = false}) {
  final String n = lanBaseName(name).toLowerCase();
  if (!n.endsWith('.txt')) return false;
  if (lanRootTechnicalTxtNames.contains(n)) return true;
  return atRoot;
}

/// Lo que LAN Sync lista y envia: `.mp3`, `.lrc`, `.gmx_words.json` y `.txt`
/// de pista; nunca `.part`, `.m4a`, `.mp4` ni `.txt` tecnicos de raiz.
bool lanSyncable(String name) {
  final String n = lanBaseName(name).toLowerCase();
  if (lanIsPart(n) || lanIsBlockedAudio(n) || lanIsRootTechnicalTxt(n)) {
    return false;
  }
  return n.endsWith('.mp3') ||
      n.endsWith('.lrc') ||
      n.endsWith(lanWordsSuffix) ||
      n.endsWith('.txt');
}

/// Interfaz Wi-Fi: `wlan0` (Android), `Wi-Fi` (Windows), `en0` (macOS/iPhone).
bool lanIsWlanName(String name) {
  final String n = name.toLowerCase();
  return n.contains('wlan') ||
      n.contains('wi-fi') ||
      n.contains('wifi') ||
      n == 'en0';
}

/// Hermanos de [mp3Name] en [siblings] (misma carpeta): `.lrc`, `.txt`,
/// `_K.mp3`, `_K.lrc`, `_K.txt` y, si se eligio el `_K`, la pista normal.
/// Sin distinguir mayusculas; nunca `.part`; devuelve el nombre real en disco.
/// 3.1.15: con [withKaraoke] en false no agrega el `_K.mp3` hermano.
List<String> lanCompanions(
  String mp3Name,
  Iterable<String> siblings, {
  bool withKaraoke = true,
}) {
  final String lower = mp3Name.toLowerCase();
  if (!lower.endsWith('.mp3') || lanIsPart(lower)) return const <String>[];
  String base = lower.substring(0, lower.length - 4);
  final bool karaoke = base.endsWith('_k');
  if (karaoke) base = base.substring(0, base.length - 2);
  final Set<String> want = <String>{
    '$base.mp3',
    '$base.lrc',
    // PENDIENTE-3C: la letra corregida viaja con su mp3, nunca con un _K.
    if (!karaoke) '$base.desfase.lrc',
    if (!karaoke) '$base$lanWordsSuffix',
    '$base.txt',
    '${base}_k.mp3',
    '${base}_k.lrc',
    '${base}_k$lanWordsSuffix',
    '${base}_k.txt',
  };
  final List<String> out = <String>[];
  for (final String s in siblings) {
    final String sl = s.toLowerCase();
    if (sl == lower || lanIsPart(sl)) continue;
    if (!withKaraoke && lanIsKaraokeMp3(sl)) continue;
    if (want.contains(sl)) out.add(s);
  }
  return out;
}

/// Nombre a usar en destino: si ya existe con otras mayusculas, ese.
String lanResolveName(Iterable<String> existing, String incoming) {
  final String want = incoming.toLowerCase();
  for (final String e in existing) {
    if (!lanIsPart(e) && e.toLowerCase() == want) return e;
  }
  return incoming;
}

Map<dynamic, dynamic>? _remoteEntry(Iterable<dynamic> remote, String name) {
  final String want = name.toLowerCase();
  for (final dynamic r in remote) {
    if (r is Map && '${r['name']}'.toLowerCase() == want) return r;
  }
  return null;
}

/// El remoto tiene un archivo con ese nombre (sin distinguir mayusculas).
bool lanRemoteHas(Iterable<dynamic> remote, String name) =>
    _remoteEntry(remote, name) != null;

/// Ya esta completo en el remoto: mismo nombre y mismo tamano. Un parcial de
/// otro tamano se reenvia. Sin `size_bytes` (receptor viejo) vale el nombre.
bool lanAlreadyThere(Iterable<dynamic> remote, String name, int sizeBytes) {
  final Map<dynamic, dynamic>? r = _remoteEntry(remote, name);
  if (r == null) return false;
  final dynamic size = r['size_bytes'];
  if (size is! int) return true;
  return size == sizeBytes;
}

/// El remoto ya tiene [name] con tamano > 0 (o sin `size_bytes`, receptor viejo).
/// Usado por el modo no destructivo por defecto (`overwrite == false`).
bool lanRemoteHasNonEmpty(Iterable<dynamic> remote, String name) {
  final Map<dynamic, dynamic>? r = _remoteEntry(remote, name);
  if (r == null) return false;
  final dynamic size = r['size_bytes'];
  if (size is! int) return true;
  return size > 0;
}

/// Regla no destructiva de escritura sobre archivo destino:
/// cuando [overwrite] es false y el archivo ya existe con tamano > 0 (aunque
/// tenga distinto tamano), NO se sobrescribe.
bool lanShouldWriteExisting({
  required bool exists,
  required int existingSize,
  required bool overwrite,
}) {
  if (overwrite) return true;
  if (!exists) return true;
  return existingSize <= 0;
}

/// Lo que el receptor movil rechaza con 403: cualquier `_K` (audio o sidecars)
/// y audio bloqueado (`.m4a`/`.mp4`).
bool lanMobileRejects(String name) =>
    lanIsKaraokeFile(name) || lanIsBlockedAudio(name);

/// 3.1.17: BPM que viaja por LAN Sync (numero o texto), en rango musical
/// 40-250; fuera de rango, NaN o vacio da 0.
double lanBpm(Object? value) {
  final double bpm = value is num
      ? value.toDouble()
      : double.tryParse('${value ?? ''}'.trim()) ?? 0;
  return (bpm >= 40 && bpm <= 250) ? bpm : 0;
}

/// 3.1.17: BPM recibido que el receptor guarda; 0 si no se guarda. Gana el
/// destino: si ya conoce un BPM ([localBpm], de nombre, etiquetas o su
/// `.gatomix.json`) no se pisa. Nunca viaja una ruta, solo el numero.
double lanBpmToSave({required double localBpm, required Object? incoming}) {
  if (lanBpm(localBpm) > 0) return 0;
  return lanBpm(incoming);
}

/// 3.1.17: parametro `&bpm=` para la URL de `/api/upload` ('' sin BPM
/// valido). Un receptor viejo ignora el parametro.
String lanBpmQuery(double bpm) {
  final double v = lanBpm(bpm);
  return v > 0 ? '&bpm=${v.toStringAsFixed(2)}' : '';
}

/// 3.1.36: carpetas auxiliares que nunca son DESTINO (ni sus subcarpetas):
/// Descargas, DjPlaylists, DiFogo_LAB / GatoMix_LAB (3.1.75), DiFogo_Inbox /
/// GatoMix_Inbox y el LAB de la marca anterior.
const Set<String> lanHiddenDestFolders = <String>{
  'descargas',
  'djplaylists',
  'difogo_lab',
  'gatomix_lab',
  'difogo_inbox',
  'gatomix_inbox',
  'dj'
      'studio_lab',
};

List<String> _lanSegs(String rel) => rel
    .replaceAll('\\', '/')
    .split('/')
    .where((String s) => s.isNotEmpty)
    .toList();

/// 3.1.36: quita el prefijo `ROOT` / `ROOT/` del destino remoto.
String lanStripRoot(String rel) {
  final String r = rel.replaceAll('\\', '/');
  if (r == 'ROOT') return '';
  if (r.startsWith('ROOT/')) return r.substring(5);
  return r;
}

/// 3.1.36: carpeta auxiliar (o dentro de una), sin distinguir mayusculas.
bool lanIsHiddenDest(String rel) {
  final List<String> s = _lanSegs(lanStripRoot(rel));
  return s.isNotEmpty && lanHiddenDestFolders.contains(s.first.toLowerCase());
}

/// 3.1.36: ruta remota insegura: `..`, absoluta (`/x`, `\\x`) o con unidad (`C:`).
bool lanUnsafeRel(String rel) {
  final String r = rel.replaceAll('\\', '/');
  if (r.startsWith('/') || RegExp(r'^[A-Za-z]:').hasMatch(r)) return true;
  return _lanSegs(r).any((String s) => s == '..' || s.contains(':'));
}

/// 3.1.36: dentro de `Musica/ReGenial` (biblioteca de produccion de la laptop).
bool lanUnderReGenial(String rel) {
  final List<String> s = _lanSegs(lanStripRoot(rel));
  return s.isNotEmpty && s.first.toLowerCase() == 'regenial';
}

/// 3.1.36: DESTINO de LAN Sync en las 4 plataformas: la carpeta referencia de
/// musica ([rootToken]) primero y luego el resto alfabetico, sin auxiliares.
List<String> lanDestFolders(Iterable<String> folders, String rootToken) {
  final List<String> rest =
      folders
          .where(
            (String f) => f.isNotEmpty && f != rootToken && !lanIsHiddenDest(f),
          )
          .toList()
        ..sort(
          (String a, String b) => a.toLowerCase().compareTo(b.toLowerCase()),
        );
  return <String>[rootToken, ...rest];
}

/// 3.1.36: ruta relativa (con `/`) de [path] dentro de [base]; null si fuera.
String? lanRelUnder(String base, String path) {
  final String b = base.replaceAll('\\', '/').replaceAll(RegExp(r'/+$'), '');
  final String p = path.replaceAll('\\', '/');
  if (b.isEmpty) return null;
  final String bl = b.toLowerCase();
  final String pl = p.toLowerCase();
  if (pl == bl) return '';
  if (!pl.startsWith('$bl/')) return null;
  return p.substring(b.length + 1);
}

/// 3.1.36: carpeta destino (con `/`) de [filePath] al clonar [selectedPath].
/// Estructura espejo: si la seleccion esta dentro de la raiz de Musica local
/// ([musicBase]) se conserva desde ahi (`ReGenial/Salsa`); si no, desde el
/// nombre de la carpeta elegida (comportamiento anterior).
String lanMirrorFolder({
  required String musicBase,
  required String selectedPath,
  required String filePath,
}) {
  final String f = filePath.replaceAll('\\', '/');
  final int cut = f.lastIndexOf('/');
  final String parent = cut < 0 ? '' : f.substring(0, cut);
  final String? underMusic = lanRelUnder(musicBase, selectedPath);
  // 3.1.37: tambien con la raiz elegida (underMusic vacio): sin `Music/` extra.
  if (underMusic != null) {
    return lanRelUnder(musicBase, parent) ?? underMusic;
  }
  final List<String> sel = _lanSegs(selectedPath);
  final String name = sel.isEmpty ? '' : sel.last;
  final String sub = lanRelUnder(selectedPath, parent) ?? '';
  return sub.isEmpty ? name : '$name/$sub';
}

/// 3.1.37: al clonar la raiz de Musica entera se saltan las carpetas
/// auxiliares (Descargas, DjPlaylists, LAB) y las ocultas (`.x`).
bool lanSkipOnClone({
  required String musicBase,
  required String selectedPath,
  required String filePath,
}) {
  if (lanRelUnder(musicBase, selectedPath) != '') return false;
  final String? rel = lanRelUnder(musicBase, filePath);
  if (rel == null) return false;
  final List<String> s = _lanSegs(rel);
  if (s.length < 2) return false;
  return lanIsHiddenDest(rel) || s.first.startsWith('.');
}

/// 3.1.36: carpeta que borra WIPE en un receptor movil (`Musica/<clonada>`);
/// null = no se borra nada (vacia, insegura, auxiliar u oculta).
String? lanWipeTarget(String? rel) {
  if (rel == null) return null;
  final String r = lanStripRoot(rel);
  final List<String> s = _lanSegs(r);
  if (s.isEmpty || lanUnsafeRel(r) || lanIsHiddenDest(r)) return null;
  if (s.any((String x) => x.startsWith('.'))) return null;
  return s.join('/');
}

/// DIF-94: archivo de karaoke: `<base>_K.mp3`, `<base>_K.lrc`,
/// `<base>_K.desfase.lrc`, `<base>_K.gmx_words.json` o `<base>_K.txt`
/// (sin distinguir mayusculas; nunca `.part`).
bool lanIsKaraokeFile(String name) {
  final String n = lanBaseName(name).toLowerCase();
  if (lanIsPart(n)) return false;
  return n.endsWith('_k.mp3') ||
      n.endsWith('_k.lrc') ||
      n.endsWith('_k.desfase.lrc') ||
      n.endsWith('_k$lanWordsSuffix') ||
      n.endsWith('_k.txt');
}

/// DIF-94: plataforma del equipo remoto segun `/api/whoami`. Campo `os`
/// (apps nuevas) o el prefijo del nombre `SO - equipo` (apps viejas).
/// null si no se sabe (conexion manual, sin respuesta).
String? lanPeerOsFromWhoami(Object? data) {
  if (data is! Map) return null;
  final Object? os = data['os'];
  if (os is String && os.trim().isNotEmpty) return os.trim().toLowerCase();
  final String name = '${data['name'] ?? ''}'.trim().toLowerCase();
  final int cut = name.indexOf(' - ');
  if (cut <= 0) return null;
  return name.substring(0, cut).trim();
}

bool _lanOsIsPhone(String os) => os == 'android' || os == 'ios';

bool _lanOsIsDesktop(String os) =>
    os == 'windows' || os == 'macos' || os == 'linux';

/// DIF-94 (Gabriel 2026-12-10): los karaoke `_K` solo viajan entre
/// computadoras. La regla la decide la plataforma del DESTINO:
/// - PUSH: destino = equipo remoto ([peerOs]).
/// - PULL: destino = este equipo ([localOs]).
/// Telefono (Android/iPhone) como destino: nunca `_K`. Si no se sabe que es
/// el remoto, tampoco (por si es un telefono).
bool lanKaraokeAllowed({
  required bool push,
  required String localOs,
  required String? peerOs,
}) {
  final String? dest = push ? peerOs?.toLowerCase() : localOs.toLowerCase();
  if (dest == null) return false;
  if (_lanOsIsPhone(dest)) return false;
  return _lanOsIsDesktop(dest);
}
