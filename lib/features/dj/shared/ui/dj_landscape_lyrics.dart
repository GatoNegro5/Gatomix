import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:gatomix/core/dj_lyrics.dart';
import 'package:gatomix/providers/dj_ui_provider.dart';
import 'package:gatomix/providers/livedj_provider.dart';
import 'package:gatomix/providers/theme_provider.dart';

/// Gabriel 2026-12-15 (captura, celular horizontal, Radio): con Letras la
/// letra quedaba en el recuadro chico de la portada y la linea activa salia
/// cortada. En el telefono horizontal la letra ocupa toda la columna
/// izquierda: anterior, activa y siguiente con ajuste de linea completo (sin
/// "...") y letra grande; si no cabe, se reduce solo lo necesario.
class DjLandscapeLyrics extends ConsumerWidget {
  const DjLandscapeLyrics({super.key, required this.prefix});

  final String prefix;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final String? path = ref.watch(
      liveDjProvider.select((LiveDjState s) => s.currentTrackPath),
    );
    final List<DjLyricLine>? lines = path == null
        ? null
        : ref
              .watch(djLyricsProvider(path))
              .whenOrNull(data: (List<DjLyricLine> l) => l);
    if (lines == null || lines.isEmpty) {
      return const SizedBox.shrink();
    }
    final int idx = ref.watch(
      liveDjProvider.select(
        (LiveDjState s) => djLyricIndexAt(lines, s.position.inMilliseconds),
      ),
    );
    final int active = idx < 0 ? 0 : idx;
    Widget line(int i, {required bool current}) {
      if (i < 0 || i >= lines.length) return const SizedBox.shrink();
      return Padding(
        padding: const EdgeInsets.symmetric(vertical: 4),
        child: Text(
          lines[i].text,
          key: current ? Key('$prefix-lyrics-active') : null,
          textAlign: TextAlign.center,
          softWrap: true,
          style: TextStyle(
            color: current
                ? const Color(0xFF39FF14)
                : (i < active ? Colors.white38 : Colors.white70),
            fontSize: current ? 30 : 20,
            height: 1.2,
            fontWeight: current ? FontWeight.bold : FontWeight.w500,
          ),
        ),
      );
    }

    return Container(
      key: const Key('dj-lyrics-panel'),
      width: double.infinity,
      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 6),
      decoration: BoxDecoration(
        color: GatoMixTheme.bgPanel.withValues(alpha: 0.55),
        borderRadius: BorderRadius.circular(12),
      ),
      child: LayoutBuilder(
        builder: (BuildContext context, BoxConstraints c) => Center(
          child: FittedBox(
            fit: BoxFit.scaleDown,
            child: SizedBox(
              width: c.maxWidth,
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: <Widget>[
                  if (idx > 0) line(active - 1, current: false),
                  line(active, current: true),
                  line(active + 1, current: false),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}
