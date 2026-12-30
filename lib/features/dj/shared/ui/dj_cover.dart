import 'dart:io';

import 'package:flutter/material.dart';
import 'package:gatomix/core/net/artist_info.dart';

/// DIF-52: portada grande de la pantalla Dj del telefono (copia de RadioCover:
/// un modo no importa a otro). Hoy no existe caratula por
/// cancion: usa la foto del artista en cache (la misma fuente que el
/// reproductor de siempre) o el respaldo con nota musical.
class DjCover extends StatefulWidget {
  const DjCover({super.key, required this.artist});

  final String artist;

  @override
  State<DjCover> createState() => _DjCoverState();
}

class _DjCoverState extends State<DjCover> {
  Future<ArtistInfo?>? _info;
  String _for = '';

  Future<ArtistInfo?>? _future() {
    if (widget.artist.isEmpty) return null;
    if (_info == null || _for != widget.artist) {
      _for = widget.artist;
      _info = loadArtistInfo(widget.artist);
    }
    return _info;
  }

  @override
  Widget build(BuildContext context) {
    return LayoutBuilder(
      builder: (BuildContext context, BoxConstraints c) {
        final double side = c.biggest.shortestSide;
        final Widget fallback = DecoratedBox(
          decoration: const BoxDecoration(
            gradient: LinearGradient(
              begin: Alignment.topLeft,
              end: Alignment.bottomRight,
              colors: <Color>[Color(0xFF1B4F72), Color(0xFF0B1A2A)],
            ),
          ),
          child: Center(
            child: Icon(
              Icons.music_note,
              color: Colors.white38,
              size: side.isFinite ? side * 0.4 : 48,
            ),
          ),
        );
        final Future<ArtistInfo?>? f = _future();
        return ClipRRect(
          borderRadius: BorderRadius.circular(10),
          child: f == null
              ? fallback
              : FutureBuilder<ArtistInfo?>(
                  key: ValueKey<String>(widget.artist),
                  future: f,
                  builder:
                      (BuildContext context, AsyncSnapshot<ArtistInfo?> s) {
                        final String? p = s.data?.photoPath;
                        if (p == null || !File(p).existsSync()) return fallback;
                        return Image.file(
                          File(p),
                          fit: BoxFit.cover,
                          errorBuilder:
                              (BuildContext _, Object _, StackTrace? _) =>
                                  fallback,
                        );
                      },
                ),
        );
      },
    );
  }
}
