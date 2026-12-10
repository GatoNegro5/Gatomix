// DIF-91 (item 7b): fondo ambiente opcional (apagado por defecto) para las
// pantallas Dj del telefono y la vista disco. Opcion 1 de la investigacion:
// colores de la portada, sin internet, sin paquetes y sin tocar el audio.
// Base: respuesta 2 (paleta real de la portada, tope de FPS, sin animacion si
// el sistema la reduce); de la respuesta 1 se toma el ajuste en DjUiState.
import 'dart:async';
import 'dart:io';
import 'dart:math' as math;
import 'dart:ui' as ui;

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/scheduler.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:gatomix/core/net/artist_info.dart';
import 'package:gatomix/providers/dj_ui_provider.dart';
import 'package:gatomix/ui/workspaces/livedj_deck_relevo.dart' show relevoBpm;

/// Tres colores (ya oscurecidos) para el fondo ambiente.
@immutable
class AmbientPalette {
  const AmbientPalette(this.colors);
  final List<Color> colors; // siempre 3

  static const AmbientPalette neutral = AmbientPalette([
    Color(0xFF16324F),
    Color(0xFF2B1B4A),
    Color(0xFF0E3B3F),
  ]);

  @override
  bool operator ==(Object other) =>
      other is AmbientPalette && listEquals(other.colors, colors);
  @override
  int get hashCode => Object.hashAll(colors);
}

Color _darken(Color c, [double amount = 0.35]) =>
    Color.lerp(c, const Color(0xFF000000), amount)!;

/// Paleta desde pixeles RGBA (4 bytes por pixel). PURA y testeable.
/// Cuantiza a 4 bits por canal, pesa mas los colores saturados, y toma
/// hasta 3 grupos que difieren entre si. Rellena hasta 3 con variantes.
AmbientPalette paletteFromRgba(Uint8List rgba) {
  final sum = <int, List<int>>{}; // key -> [r,g,b,peso*1000, n]
  for (var i = 0; i + 3 < rgba.length; i += 4) {
    final r = rgba[i], g = rgba[i + 1], b = rgba[i + 2], a = rgba[i + 3];
    if (a < 128) continue;
    final mx = math.max(r, math.max(g, b));
    final mn = math.min(r, math.min(g, b));
    final sat = mx == 0 ? 0.0 : (mx - mn) / mx;
    final w = ((1 + sat * 3) * 1000).round();
    final key = ((r >> 4) << 8) | ((g >> 4) << 4) | (b >> 4);
    final e = sum.putIfAbsent(key, () => [0, 0, 0, 0, 0]);
    e[0] += r;
    e[1] += g;
    e[2] += b;
    e[3] += w;
    e[4] += 1;
  }
  if (sum.isEmpty) return AmbientPalette.neutral;
  final groups = sum.values.toList()..sort((x, y) => y[3].compareTo(x[3]));
  final chosen = <Color>[];
  for (final e in groups) {
    final c = Color.fromARGB(255, e[0] ~/ e[4], e[1] ~/ e[4], e[2] ~/ e[4]);
    final far = chosen.every((o) {
      final dr = (o.r * 255 - c.r * 255).abs();
      final dg = (o.g * 255 - c.g * 255).abs();
      final db = (o.b * 255 - c.b * 255).abs();
      return dr + dg + db > 120;
    });
    if (far) chosen.add(c);
    if (chosen.length == 3) break;
  }
  return AmbientPalette(_pad(chosen));
}

List<Color> _pad(List<Color> base) {
  final out = [...base];
  var i = 0;
  while (out.length < 3) {
    final h = HSLColor.fromColor(
      out.isEmpty ? const Color(0xFF2B6CB0) : base[0],
    );
    out.add(h.withHue((h.hue + 40.0 * (++i)) % 360).toColor());
  }
  return out.take(3).map(_darken).toList(growable: false);
}

/// Paleta estable a partir de un texto (artista/titulo) cuando no hay portada.
AmbientPalette paletteFromSeed(String seed) {
  if (seed.isEmpty) return AmbientPalette.neutral;
  var h = 0;
  for (final u in seed.codeUnits) {
    h = (h * 31 + u) & 0x7fffffff;
  }
  final hue = (h % 360).toDouble();
  Color c(double dh) =>
      _darken(HSLColor.fromAHSL(1, (hue + dh) % 360, 0.55, 0.45).toColor());
  return AmbientPalette([c(0), c(50), c(300)]);
}

/// Decodifica la portada a 16x16 UNA vez y saca la paleta. null si falla.
Future<AmbientPalette?> paletteFromImage(ImageProvider provider) async {
  final completer = Completer<ui.Image?>();
  final stream = ResizeImage(
    provider,
    width: 16,
    height: 16,
  ).resolve(const ImageConfiguration());
  late ImageStreamListener l;
  l = ImageStreamListener(
    (info, _) {
      if (!completer.isCompleted) completer.complete(info.image);
      stream.removeListener(l);
    },
    onError: (_, _) {
      if (!completer.isCompleted) completer.complete(null);
      stream.removeListener(l);
    },
  );
  stream.addListener(l);
  final img = await completer.future;
  if (img == null) return null;
  final data = await img.toByteData(format: ui.ImageByteFormat.rawRgba);
  if (data == null) return null;
  return paletteFromRgba(data.buffer.asUint8List());
}

class _Clock extends ChangeNotifier {
  _Clock(AmbientPalette p) : from = p.colors, to = p.colors;
  List<Color> from;
  List<Color> to;
  double t = 0; // segundos
  double mix = 1;
  Color color(int i) => Color.lerp(from[i], to[i], mix)!;
  void tick() => notifyListeners();
}

/// Fondo ambiente. Va DETRAS del contenido; no recibe toques (IgnorePointer).
/// Cuesta: 1 RepaintBoundary, 3 gradientes radiales por cuadro, a [fps].
class DjAmbientBackground extends StatefulWidget {
  const DjAmbientBackground({
    super.key,
    this.image,
    this.seed = '',
    this.bpm,
    this.fps = 30,
    this.onTick,
    this.onPalette,
  });

  final ImageProvider? image;
  final String seed;
  final double? bpm;
  final int fps;
  @visibleForTesting
  final VoidCallback? onTick;
  @visibleForTesting
  final ValueChanged<AmbientPalette>? onPalette;

  @override
  State<DjAmbientBackground> createState() => _DjAmbientBackgroundState();
}

class _DjAmbientBackgroundState extends State<DjAmbientBackground>
    with SingleTickerProviderStateMixin {
  late final _Clock _clock;
  late final Ticker _ticker;
  int _lastMs = -1000;
  int _token = 0;
  bool _reduce = false;

  @override
  void initState() {
    super.initState();
    _clock = _Clock(paletteFromSeed(widget.seed));
    _ticker = createTicker(_onTick);
    _loadPalette();
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _reduce = MediaQuery.maybeDisableAnimationsOf(context) ?? false;
    if (_reduce) {
      _ticker.stop();
      _clock.tick();
    } else if (!_ticker.isActive) {
      _ticker.start();
    }
  }

  @override
  void didUpdateWidget(DjAmbientBackground old) {
    super.didUpdateWidget(old);
    if (old.image != widget.image || old.seed != widget.seed) _loadPalette();
  }

  Future<void> _loadPalette() async {
    final my = ++_token;
    AmbientPalette? p;
    if (widget.image != null) {
      try {
        p = await paletteFromImage(widget.image!);
      } catch (_) {}
    }
    p ??= paletteFromSeed(widget.seed);
    if (!mounted || my != _token) return;
    _clock.from = List.generate(3, _clock.color);
    _clock.to = p.colors;
    _clock.mix = 0;
    widget.onPalette?.call(p);
  }

  int _lastFrameMs = 0;
  void _onTick(Duration d) {
    final ms = d.inMilliseconds;
    if (ms - _lastMs < 1000 ~/ widget.fps) return; // limita a ~fps
    final dt = (ms - _lastFrameMs) / 1000.0;
    _lastFrameMs = ms;
    _lastMs = ms;
    _clock.t = ms / 1000.0;
    if (_clock.mix < 1) _clock.mix = math.min(1, _clock.mix + dt / 1.2);
    _clock.tick();
    widget.onTick?.call();
  }

  @override
  void dispose() {
    _ticker.dispose();
    _clock.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return IgnorePointer(
      child: ExcludeSemantics(
        child: RepaintBoundary(
          child: CustomPaint(
            size: Size.infinite,
            painter: _AmbientPainter(_clock, widget.bpm),
          ),
        ),
      ),
    );
  }
}

class _AmbientPainter extends CustomPainter {
  _AmbientPainter(this.clock, this.bpm) : super(repaint: clock);
  final _Clock clock;
  final double? bpm;

  @override
  void paint(Canvas canvas, Size size) {
    final rect = Offset.zero & size;
    canvas.drawRect(rect, Paint()..color = const Color(0xFF05070B));
    final s = clock.t;
    final b = bpm;
    final pulse = (b == null || b < 40 || b > 220)
        ? 0.0
        : 0.03 * math.cos(2 * math.pi * s * b / 60);
    for (var i = 0; i < 3; i++) {
      final ph = i * 2.1;
      final cx = size.width * (0.5 + 0.32 * math.sin(s * 0.21 + ph));
      final cy = size.height * (0.5 + 0.30 * math.cos(s * 0.17 + ph * 1.3));
      final r = size.longestSide * (0.55 + pulse);
      final c = clock.color(i);
      final shader = RadialGradient(
        colors: [c.withAlpha(140), c.withAlpha(0)],
      ).createShader(Rect.fromCircle(center: Offset(cx, cy), radius: r));
      canvas.drawRect(rect, Paint()..shader = shader);
    }
    // Velo oscuro: protege el contraste de textos y botones.
    canvas.drawRect(rect, Paint()..color = const Color(0x59000000));
  }

  @override
  bool shouldRepaint(_AmbientPainter old) => old.bpm != bpm;
}

/// Capa lista para poner detras de una pantalla Dj: busca la foto del artista
/// (la misma que muestra [DjCover], ya en cache) y la usa para la paleta; sin
/// foto usa una paleta estable sacada del [seed] (ruta de la pista).
class DjAmbientLayer extends StatefulWidget {
  const DjAmbientLayer({
    super.key,
    required this.artist,
    this.seed = '',
    this.bpm,
    this.fps = 30,
  });

  final String artist;
  final String seed;
  final double? bpm;
  final int fps;

  @override
  State<DjAmbientLayer> createState() => _DjAmbientLayerState();
}

class _DjAmbientLayerState extends State<DjAmbientLayer> {
  ImageProvider? _image;
  String _for = '\u0000';

  @override
  void initState() {
    super.initState();
    _resolve();
  }

  @override
  void didUpdateWidget(DjAmbientLayer old) {
    super.didUpdateWidget(old);
    if (old.artist != widget.artist) _resolve();
  }

  Future<void> _resolve() async {
    final String artist = widget.artist;
    if (artist == _for) return;
    _for = artist;
    if (artist.isEmpty) {
      if (_image != null) setState(() => _image = null);
      return;
    }
    try {
      final ArtistInfo? info = await loadArtistInfo(artist);
      final String? p = info?.photoPath;
      if (!mounted || artist != widget.artist) return;
      final bool ok = p != null && File(p).existsSync();
      setState(() => _image = ok ? FileImage(File(p)) : null);
    } catch (_) {
      if (mounted) setState(() => _image = null);
    }
  }

  @override
  Widget build(BuildContext context) => DjAmbientBackground(
    image: _image,
    seed: widget.seed.isEmpty ? widget.artist : widget.seed,
    bpm: widget.bpm,
    fps: widget.fps,
  );
}

/// El fondo ambiente de una pantalla Dj, o null si el ajuste esta apagado
/// (por defecto). [prefix] da la clave `<prefix>-ambient`.
Widget? djAmbientSlot(
  WidgetRef ref, {
  required String prefix,
  required String artist,
  String? path,
}) {
  if (!ref.watch(djUiProvider.select((DjUiState u) => u.ambientBackground))) {
    return null;
  }
  final double bpm = relevoBpm(path);
  return DjAmbientLayer(
    key: Key('$prefix-ambient'),
    artist: artist,
    seed: path ?? '',
    bpm: bpm > 0 ? bpm : null,
  );
}
