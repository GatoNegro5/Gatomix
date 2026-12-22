import 'dart:io';
import 'dart:typed_data';

import 'package:flutter/foundation.dart' show visibleForTesting;

import '../core/id3_names.dart';

const Duration _kEmptyTtl = Duration(seconds: 45);

/// LOOSE-2c Solo pruebas: reloj inyectable para TTL del cache ID3.
@visibleForTesting
DateTime Function() id3CacheClock = DateTime.now;

/// LOOSE-2c Solo pruebas: limpia el cache ID3 en memoria.
@visibleForTesting
void debugClearId3Cache() => _cache.clear();

/// LOOSE-2c Solo pruebas: cantidad actual de entradas en cache.
@visibleForTesting
int get debugId3CacheLength => _cache.length;

class _Id3CacheEntry {
  _Id3CacheEntry(this.future);
  final Future<Id3Names> future;
  DateTime? expiresAt;
}

final Map<String, _Id3CacheEntry> _cache = <String, _Id3CacheEntry>{};

bool _isExpired(_Id3CacheEntry e, DateTime now) {
  final DateTime? exp = e.expiresAt;
  return exp != null && !now.isBefore(exp);
}

/// TIT2 / TPE1 / TALB de un archivo, sin decodificar el audio y sin abrir un
/// reproductor. Igual en Windows, Android, macOS e iPhone: solo lee la
/// cabecera ID3v2. Sin etiqueta, cadenas vacías y el nombre de archivo manda.
Future<Id3Names> loadId3TitleArtist(String path) {
  final DateTime now = id3CacheClock();
  final _Id3CacheEntry? hit = _cache[path];
  if (hit != null) {
    if (!_isExpired(hit, now)) return hit.future;
    _cache.remove(path);
  }
  _cache.removeWhere((String _, _Id3CacheEntry e) => _isExpired(e, now));
  final Future<Id3Names> fut = _read(path);
  final _Id3CacheEntry entry = _Id3CacheEntry(fut);
  _cache[path] = entry;
  fut.then((Id3Names v) {
    if (v.title.isEmpty &&
        v.artist.isEmpty &&
        identical(_cache[path], entry)) {
      entry.expiresAt = id3CacheClock().add(_kEmptyTtl);
    }
  });
  return fut;
}

Future<Id3Names> _read(String path) async {
  RandomAccessFile? raf;
  try {
    final File file = File(path);
    if (!await file.exists()) return const Id3Names();
    raf = await file.open();
    final List<int> head = await raf.read(10);
    if (head.length < 10 ||
        head[0] != 0x49 ||
        head[1] != 0x44 ||
        head[2] != 0x33) {
      return const Id3Names();
    }
    final int size =
        (head[6] << 21) | (head[7] << 14) | (head[8] << 7) | head[9];
    if (size <= 0 || size > 4 * 1024 * 1024) return const Id3Names();
    final List<int> body = await raf.read(size);
    final Uint8List bytes = Uint8List(10 + body.length);
    bytes.setRange(0, head.length, head);
    bytes.setRange(10, 10 + body.length, body);
    return parseId3Names(bytes);
  } catch (_) {
    return const Id3Names();
  } finally {
    try {
      await raf?.close();
    } catch (_) {}
  }
}
