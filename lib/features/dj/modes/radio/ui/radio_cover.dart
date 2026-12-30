import 'dart:io';

import 'package:flutter/material.dart';
import 'package:gatomix/core/net/artist_info.dart';

/// DIF-49: portada grande del modo Radio. Hoy no existe caratula por
/// cancion: usa la foto del artista en cache (la misma fuente que el
/// reproductor de siempre) o el respaldo con nota musical.
class RadioCover extends StatefulWidget {
  const RadioCover({super.key, required this.artist});

  final String artist;

  @override
  State<RadioCover> createState() => _RadioCoverState();
}

class _RadioCoverState extends State<RadioCover> {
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
                  // #19: al cambiar de artista se recrea el estado; si no,
                  // FutureBuilder conserva la foto anterior mientras carga.
                  key: ValueKey<String>(widget.artist),
                  future: f,
                  builder: (BuildContext context, AsyncSnapshot<ArtistInfo?> s) {
                    final String? p = s.data?.photoPath;
                    if (p == null || !File(p).existsSync()) return fallback;
                    return Image.file(
                      File(p),
                      fit: BoxFit.cover,
                      errorBuilder: (BuildContext _, Object _, StackTrace? _) =>
                          fallback,
                    );
                  },
                ),
        );
      },
    );
  }
}