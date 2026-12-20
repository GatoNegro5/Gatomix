// LOOSE-2a: indice offline Discogs CC0 v4 (artista / par artista+titulo ->
// estacion de GatoMix) para pistas sueltas. Solo lectura del asset; carga
// diferida y en cache. Almacenamiento compacto en arreglos paralelos.
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:flutter/services.dart';

/// Resultado de [DiscogsArtistIndex.lookup]: etiqueta 'estacion/Sub' y anio
/// minimo (null si el indice no lo trae).
typedef DiscogsHit = ({String label, int? minYear});

/// Indice 'gatomix_discogs_cc0.txt.gz' (formato '#GATOMIX-DISCOGS-CC0 v4').
class DiscogsArtistIndex {
  DiscogsArtistIndex._(
    this._artists,
    this._artistYears,
    this._artistLabels,
    this._offsets,
    this._titles,
    this._titleYears,
    this._titleLabels,
    this._labels,
  );

  static const String assetPath = 'assets/data/gatomix_discogs_cc0.txt.gz';
  static const String _header = '#GATOMIX-DISCOGS-CC0 v4';

  /// Id de etiqueta sin mapeo en la leyenda '#L' (campo vacio).
  static const int _noLabel = 4;

  /// Etiqueta -1 del archivo (sin etiqueta) se guarda como 255.
  static const int _minusOne = 255;

  final List<String> _artists;
  final Uint16List _artistYears;
  final Uint8List _artistLabels;
  final Int32List _offsets;
  final List<String> _titles;
  final Uint16List _titleYears;
  final Uint8List _titleLabels;
  final List<String> _labels;

  int get artistCount => _artists.length;
  int get pairCount => _titles.length;

  static Future<DiscogsArtistIndex>? _cached;

  /// Carga el asset una sola vez por proceso.
  static Future<DiscogsArtistIndex> loadFromAsset({AssetBundle? bundle}) {
    return _cached ??= _load(bundle ?? rootBundle).catchError((Object e) {
      _cached = null;
      throw e;
    });
  }

  static Future<DiscogsArtistIndex> _load(AssetBundle bundle) async {
    final ByteData data = await bundle.load(assetPath);
    return fromGzipBytes(
      data.buffer.asUint8List(data.offsetInBytes, data.lengthInBytes),
    );
  }

  /// Solo pruebas: olvida la carga en cache.
  static void debugResetCache() => _cached = null;

  /// Descomprime y parsea linea por linea sobre los bytes (sin construir
  /// un unico String grande).
  static DiscogsArtistIndex fromGzipBytes(Uint8List gz) {
    final List<int> raw = gzip.decode(gz);
    final Uint8List b = raw is Uint8List ? raw : Uint8List.fromList(raw);
    final List<String> artists = <String>[];
    final List<int> aYears = <int>[];
    final List<int> aLabels = <int>[];
    final List<int> offsets = <int>[];
    final List<String> titles = <String>[];
    final List<int> tYears = <int>[];
    final List<int> tLabels = <int>[];
    List<String> labels = <String>[];
    bool headerOk = false;
    int lineNo = 0;
    int start = 0;
    final int n = b.length;
    for (int i = 0; i <= n; i++) {
      if (i != n && b[i] != 0x0A) continue;
      int end = i;
      if (end > start && b[end - 1] == 0x0D) end--;
      if (end > start) {
        final List<Uint8List> f = <Uint8List>[];
        int fs = start;
        for (int j = start; j <= end; j++) {
          if (j == end || b[j] == 0x09) {
            f.add(Uint8List.sublistView(b, fs, j));
            fs = j + 1;
          }
        }
        final String kind = latin1.decode(f[0], allowInvalid: true);
        lineNo++;
        if (lineNo == 1) {
          if (kind != _header) {
            throw FormatException('Cabecera Discogs desconocida: \$kind');
          }
          headerOk = true;
        } else if (kind == '#L') {
          labels = <String>[
            for (int k = 1; k < f.length; k++) utf8.decode(f[k]),
          ];
        } else if (kind == 'A' && f.length >= 6) {
          artists.add(utf8.decode(f[1]));
          aYears.add(_year(f[3]));
          aLabels.add(_labelId(f[4]));
          offsets.add(titles.length);
        } else if (kind == 'T' && f.length >= 4 && artists.isNotEmpty) {
          titles.add(utf8.decode(f[1]));
          tYears.add(_year(f[2]));
          tLabels.add(_labelId(f[3]));
        }
      }
      start = i + 1;
    }
    if (!headerOk) {
      throw const FormatException('Indice Discogs vacio');
    }
    offsets.add(titles.length);
    return DiscogsArtistIndex._(
      artists,
      Uint16List.fromList(aYears),
      Uint8List.fromList(aLabels),
      Int32List.fromList(offsets),
      titles,
      Uint16List.fromList(tYears),
      Uint8List.fromList(tLabels),
      labels,
    );
  }

  static int _year(List<int> f) {
    final int v = int.tryParse(latin1.decode(f)) ?? 0;
    return v < 0 || v > 0xFFFF ? 0 : v;
  }

  static int _labelId(List<int> f) {
    final int v = int.tryParse(latin1.decode(f)) ?? -1;
    return v < 0 || v > 254 ? _minusOne : v;
  }

  // --- normalizacion (Lab V4: build_indice_v3.norm) ---------------------
  static const String _from =
      'àáâãäåāçćčèéêëēěìíîïīñńòóôõöøōùúûüūýÿšśžźÀÁÂÃÄÅĀÇĆČÈÉÊËĒĚÌÍÎÏĪÑŃÒÓÔÕÖØŌÙÚÛÜŪÝŠŚŽŹ';
  static const String _to =
      'aaaaaaaccceeeeeeiiiiinnooooooouuuuuyysszzaaaaaaaccceeeeeeiiiiinnooooooouuuuuysszz';

  /// Minusculas, sin tildes (NFD sin marcas), '&' -> 'and', todo lo que no
  /// sea [a-z0-9] pasa a espacio y se colapsan espacios.
  static String normalize(String s) {
    final StringBuffer sb = StringBuffer();
    bool gap = false;
    void put(String c) {
      if (gap && sb.isNotEmpty) sb.write(' ');
      gap = false;
      sb.write(c);
    }

    for (final int r0 in s.runes) {
      if (r0 >= 0x0300 && r0 <= 0x036F) continue;
      if (r0 == 0x26) {
        put('and');
        gap = true;
        continue;
      }
      int r = r0;
      String c = '';
      if (r < 0x80) {
        if (r >= 0x41 && r <= 0x5A) r += 0x20;
        c = String.fromCharCode(r);
      } else {
        final int m = _from.indexOf(String.fromCharCode(r));
        if (m >= 0) c = _to[m].toLowerCase();
      }
      final int u = c.isEmpty ? 0 : c.codeUnitAt(0);
      final bool ok = (u >= 0x61 && u <= 0x7A) || (u >= 0x30 && u <= 0x39);
      if (ok) {
        put(c);
      } else {
        gap = true;
      }
    }
    return sb.toString();
  }

  static final RegExp _paren = RegExp(r'[\(\[\{][^\)\]\}]*[\)\]\}]');
  static final RegExp _noise = RegExp(
    r'\b(official (music )?video|official audio|official|lyrics?( video)?|video oficial|audio oficial|hd|hq|4k|remaster(ed)?( \d{4})?|\d{4} remaster(ed)?|visuali[sz]er|with lyrics|letra)\b',
    caseSensitive: false,
  );

  /// Lab V4 'norm_title': quita parentesis y ruido, luego [normalize].
  static String normalizeTitle(String s) =>
      normalize(s.replaceAll(_paren, ' ').replaceAll(_noise, ' '));

  int _find(String key) {
    int lo = 0;
    int hi = _artists.length - 1;
    while (lo <= hi) {
      final int mid = (lo + hi) >> 1;
      final int c = _artists[mid].compareTo(key);
      if (c == 0) return mid;
      if (c < 0) {
        lo = mid + 1;
      } else {
        hi = mid - 1;
      }
    }
    return -1;
  }

  String? _label(int id) {
    if (id == _noLabel || id == _minusOne || id >= _labels.length) return null;
    final String l = _labels[id];
    return l.isEmpty ? null : l;
  }

  /// Busca [artist] (normalizado) y, si hay [title], prioriza el par
  /// artista+titulo cuando ese par tiene etiqueta. null si no hay nada.
  DiscogsHit? lookup(String artist, {String? title}) {
    final String key = normalize(artist);
    if (key.isEmpty) return null;
    int a = _find(key);
    if (a < 0 && key.startsWith('grupo ')) {
      a = _find(key.substring(6));
    }
    if (a < 0) return null;
    if (title != null) {
      final String t = normalizeTitle(title);
      if (t.isNotEmpty) {
        for (int j = _offsets[a]; j < _offsets[a + 1]; j++) {
          if (_titles[j] == t) {
            final String? l = _label(_titleLabels[j]);
            if (l != null) {
              final int y = _titleYears[j];
              return (label: l, minYear: y > 0 ? y : null);
            }
            break;
          }
        }
      }
    }
    final String? l = _label(_artistLabels[a]);
    if (l == null) return null;
    final int y = _artistYears[a];
    return (label: l, minYear: y > 0 ? y : null);
  }

  /// Solo pruebas: artistas ordenados por compareTo y sin repetidos.
  bool get debugArtistsSorted {
    for (int i = 1; i < _artists.length; i++) {
      if (_artists[i - 1].compareTo(_artists[i]) >= 0) return false;
    }
    return true;
  }
}
