// DIF-82 (Gabriel t712u): la lista bailable viaja con Sync LAN, cancion por
// cancion y por el propio protocolo (igual que el BPM), sin copiar el archivo
// oculto: el emisor agrega `bl=<texto>` al envio (o `bl` en /api/files) y el
// receptor MEZCLA esos datos en SU lista con la ruta relativa a SU carpeta
// Musica (la subcarpeta donde Sync LAN dejo el archivo ya queda incluida).
// Nunca pisa lo del receptor: analisis mas nuevo y marca de fecha mas nueva
// ganan (misma mezcla que el resto). Nunca viaja una ruta, solo los datos.
import 'dart:convert';

import 'bailable_list.dart';
import 'bailable_store.dart';

/// Tope del texto que viaja (la URL no debe crecer sin limite).
const int kLanBailableMaxChars = 1200;

/// Datos de la cancion en [path] (analisis + marca) como texto base64url, o
/// '' si no hay nada que enviar. Sin ruta. Nunca lanza.
String lanBailablePack(String path) {
  try {
    final BailableRoot? r = BailableStore.forPath(path);
    final BailableEntry? e = r?.entryOf(path);
    if (e == null || e.isEmpty) return '';
    final Map<String, Object> j = e.toJson()..remove('p');
    final String s = base64Url.encode(utf8.encode(jsonEncode(j)));
    return s.length <= kLanBailableMaxChars ? s : '';
  } catch (_) {
    return '';
  }
}

/// Parametro `&bl=` para `/api/upload` ('' sin datos).
String lanBailableQuery(String path) {
  final String s = lanBailablePack(path);
  return s.isEmpty ? '' : '&bl=$s';
}

/// Lo que llego ([raw], texto de [lanBailablePack]) como entrada sin ruta
/// (la ruta la pone el receptor); null si no se entiende.
BailableEntry? lanBailableUnpack(Object? raw) {
  if (raw is! String || raw.isEmpty || raw.length > kLanBailableMaxChars) {
    return null;
  }
  try {
    final Object? j = jsonDecode(utf8.decode(base64Url.decode(raw)));
    if (j is! Map) return null;
    return BailableEntry.fromJson(<String, Object?>{...j, 'p': 'x'});
  } catch (_) {
    return null;
  }
}

/// Mezcla en la lista local lo recibido: [incoming] = ruta LOCAL del archivo
/// ya escrito -> texto recibido. Devuelve cuantas canciones aportaron datos.
/// Guarda una sola vez al final. Un fallo no corta la transferencia.
Future<int> lanSaveIncomingBailable(Map<String, Object?> incoming) async {
  int n = 0;
  try {
    incoming.forEach((String path, Object? raw) {
      if (!path.toLowerCase().endsWith('.mp3')) return;
      final BailableEntry? e = lanBailableUnpack(raw);
      if (e == null) return;
      final BailableRoot? r = BailableStore.forPath(path);
      if (r == null) return;
      r.mergeIncoming(path, e);
      n++;
    });
    if (n > 0) await BailableStore.flushAll();
  } catch (_) {}
  return n;
}
