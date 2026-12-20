import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:gatomix/core/dj_lyrics.dart';
import 'package:gatomix/providers/dj_ui_provider.dart';
import 'package:gatomix/providers/livedj_provider.dart';
import 'package:gatomix/providers/theme_provider.dart';

/// LYRICS-UI-1: visor de letras exclusivo de Radio en escritorio. Cada linea
/// tiene altura propia (sin itemExtent fijo), asi una linea que envuelve a 2
/// o 3 renglones se ve completa. TheaterLyricsView y DjLyricsPanel (Mix con
/// Letra, Automix, Fiesta, livedj) no cambian.

/// Verde de la linea activa, igual que TheaterLyricsView.
const Color kRadioLyricsActive = Color(0xFF39FF14);

/// Panel conectado a la pista que suena: misma fuente de letra y posicion
/// que DjLyricsPanel (djLyricsProvider + djLyricIndexAt sobre la posicion).
class RadioLyricsView extends ConsumerWidget {
  const RadioLyricsView({super.key, this.fill = false});

  final bool fill;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final String? path = ref.watch(
      liveDjProvider.select((LiveDjState s) => s.currentTrackPath),
    );
    final List<DjLyricLine>? l = path == null
        ? null
        : ref
              .watch(djLyricsProvider(path))
              .whenOrNull(data: (List<DjLyricLine> l) => l);
    if (l == null || l.isEmpty) {
      return const SizedBox.shrink(key: Key('dj-lyrics-none'));
    }
    final int idx = ref.watch(
      liveDjProvider.select(
        (LiveDjState s) => djLyricIndexAt(l, s.position.inMilliseconds),
      ),
    );
    return RadioLyricsPanel(
      fill: fill,
      lines: <String>[for (final DjLyricLine line in l) line.text],
      activeIndex: idx,
    );
  }
}

/// Contenedor con el mismo estilo y borde que el panel de letras de Dj.
class RadioLyricsPanel extends StatelessWidget {
  const RadioLyricsPanel({
    super.key,
    required this.lines,
    required this.activeIndex,
    this.fill = false,
  });

  final List<String> lines;
  final int activeIndex;
  final bool fill;

  @override
  Widget build(BuildContext context) {
    if (lines.isEmpty) {
      return const SizedBox.shrink(key: Key('dj-lyrics-none'));
    }
    return Container(
      key: const Key('radio-lyrics-panel'),
      height: fill ? null : 140,
      margin: const EdgeInsets.fromLTRB(15, 4, 15, 4),
      decoration: BoxDecoration(
        color: GatoMixTheme.bgPanel,
        borderRadius: BorderRadius.circular(8),
        border: Border.all(color: Colors.white10),
      ),
      child: ClipRect(
        child: RadioLyricsBody(lines: lines, activeIndex: activeIndex),
      ),
    );
  }
}

/// Lista de lineas con altura variable; la activa se centra con suavidad.
class RadioLyricsBody extends StatefulWidget {
  const RadioLyricsBody({
    super.key,
    required this.lines,
    required this.activeIndex,
  });

  final List<String> lines;
  final int activeIndex;

  @override
  State<RadioLyricsBody> createState() => _RadioLyricsBodyState();
}

class _RadioLyricsBodyState extends State<RadioLyricsBody> {
  final ScrollController _controller = ScrollController();
  List<GlobalKey> _keys = <GlobalKey>[];

  void _syncKeys() {
    if (_keys.length != widget.lines.length) {
      _keys = List<GlobalKey>.generate(
        widget.lines.length,
        (int _) => GlobalKey(),
      );
    }
  }

  @override
  void initState() {
    super.initState();
    _syncKeys();
    WidgetsBinding.instance.addPostFrameCallback((_) => _center(false));
  }

  @override
  void didUpdateWidget(covariant RadioLyricsBody oldWidget) {
    super.didUpdateWidget(oldWidget);
    _syncKeys();
    if (oldWidget.activeIndex != widget.activeIndex ||
        oldWidget.lines != widget.lines) {
      final bool jump =
          (oldWidget.activeIndex - widget.activeIndex).abs() > 3 ||
          oldWidget.lines != widget.lines;
      WidgetsBinding.instance.addPostFrameCallback((_) => _center(!jump));
    }
  }

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  void _center(bool animate) {
    if (!mounted || !_controller.hasClients) return;
    final int i = widget.activeIndex < 0 ? 0 : widget.activeIndex;
    if (i >= _keys.length) return;
    final BuildContext? ctx = _keys[i].currentContext;
    if (ctx == null || !ctx.mounted) return;
    Scrollable.ensureVisible(
      ctx,
      alignment: 0.5,
      duration: animate ? const Duration(milliseconds: 450) : Duration.zero,
      curve: Curves.easeOutCubic,
    );
  }

  @override
  Widget build(BuildContext context) {
    return LayoutBuilder(
      builder: (BuildContext context, BoxConstraints c) {
        final double pad = c.maxHeight.isFinite ? c.maxHeight / 2 : 0.0;
        return ShaderMask(
          shaderCallback: (Rect rect) => const LinearGradient(
            begin: Alignment.topCenter,
            end: Alignment.bottomCenter,
            colors: <Color>[
              Colors.transparent,
              Colors.white,
              Colors.white,
              Colors.transparent,
            ],
            stops: <double>[0.0, 0.18, 0.82, 1.0],
          ).createShader(rect),
          blendMode: BlendMode.dstIn,
          child: SingleChildScrollView(
            key: const ValueKey<String>('radio-lyrics-scroll'),
            controller: _controller,
            physics: const BouncingScrollPhysics(),
            padding: EdgeInsets.symmetric(vertical: pad, horizontal: 6),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: <Widget>[
                for (int i = 0; i < widget.lines.length; i++) _line(i),
              ],
            ),
          ),
        );
      },
    );
  }

  Widget _line(int index) {
    final bool isCurrent = index == widget.activeIndex;
    final bool isPassed = index < widget.activeIndex;
    return Padding(
      key: _keys[index],
      padding: const EdgeInsets.symmetric(vertical: 6),
      child: DefaultTextStyle(
        textAlign: TextAlign.center,
        softWrap: true,
        style: TextStyle(
          color: isCurrent
              ? kRadioLyricsActive
              : (isPassed ? Colors.white38 : Colors.white70),
          fontSize: isCurrent ? 24 : 16,
          height: 1.15,
          fontWeight: isCurrent ? FontWeight.bold : FontWeight.normal,
          fontStyle: isPassed ? FontStyle.italic : FontStyle.normal,
        ),
        child: Text(
          widget.lines[index],
          style: TextStyle(
            color: isCurrent
                ? kRadioLyricsActive
                : (isPassed ? Colors.white38 : Colors.white70),
            fontSize: isCurrent ? 24 : 16,
            height: 1.15,
            fontWeight: isCurrent ? FontWeight.bold : FontWeight.normal,
            fontStyle: isPassed ? FontStyle.italic : FontStyle.normal,
          ),
          key: Key('radio-lyrics-line-$index'),
          textAlign: TextAlign.center,
          softWrap: true,
        ),
      ),
    );
  }
}
