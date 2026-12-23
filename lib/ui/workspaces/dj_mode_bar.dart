import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/dj_lyrics.dart';
import '../../core/fiesta_dance.dart';
import '../../providers/dj_ui_provider.dart';
import '../../providers/livedj_provider.dart';
import '../../providers/theme_provider.dart';
import '../../providers/vibe_hub_provider.dart';
import '../fiesta_review_dialog.dart';
import '../widgets/theater_lyrics_view.dart';
import '../../features/dj/shared/ui/dj_options_menu.dart'
    show DjMenuPorts, djMenuPortsBuilder;

/// 3.2.30: etiquetas del segmentado de Dj.
const Map<DjMode, String> kDjModeLabels = <DjMode, String>{
  DjMode.automix: 'Automix',
  DjMode.radio: 'Radio',
  DjMode.fiesta: 'Fiesta',
};

const Map<DjMode, String> kDjModeHelp = <DjMode, String>{
  DjMode.automix:
      'AUTOMIX: suena lo que elegiste (género o carpeta) con mezcla normal.',
  DjMode.radio:
      'RADIO: tu género con temas nuevos del curador (Radio Descubrimiento).',
  DjMode.fiesta:
      'FIESTA: cola completa con los géneros intercalados, sin repetir.',
};

const String kDjLyricsLabel = 'Letras';
const String kDjNoLyrics = 'Sin letra';

/// 3.2.30: segmentado [Automix | Radio | Fiesta] de la cabecera de Dj.
/// Cambiar de modo nunca corta la pista que suena.
class DjModeBar extends ConsumerWidget {
  const DjModeBar({super.key, this.compact = false});

  final bool compact;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final DjMode mode = ref.watch(djUiProvider.select((DjUiState s) => s.mode));
    final double h = compact ? 30 : 32;
    return Container(
      key: const Key('dj-mode-bar'),
      height: h,
      padding: const EdgeInsets.all(2),
      decoration: BoxDecoration(
        color: GatoMixTheme.bgPanel,
        border: Border.all(color: Colors.white24),
        borderRadius: BorderRadius.circular(h / 2),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: <Widget>[
          for (final DjMode m in DjMode.values)
            _segment(ref, m, selected: m == mode, height: h - 6),
        ],
      ),
    );
  }

  Widget _segment(
    WidgetRef ref,
    DjMode m, {
    required bool selected,
    required double height,
  }) {
    return Tooltip(
      message: kDjModeHelp[m]!,
      child: GestureDetector(
        key: Key('dj-mode-${m.name}'),
        behavior: HitTestBehavior.opaque,
        onTap: () => ref.read(djUiProvider.notifier).setMode(m),
        child: Container(
          height: height,
          constraints: BoxConstraints(minWidth: compact ? 58 : 68),
          padding: EdgeInsets.symmetric(horizontal: compact ? 8 : 12),
          alignment: Alignment.center,
          decoration: BoxDecoration(
            color: selected ? GatoMixTheme.fire : Colors.transparent,
            borderRadius: BorderRadius.circular(height / 2),
          ),
          child: Text(
            kDjModeLabels[m]!,
            maxLines: 1,
            style: TextStyle(
              color: selected ? Colors.black : Colors.white70,
              fontWeight: selected ? FontWeight.bold : FontWeight.w600,
              fontSize: compact ? 11 : 12,
            ),
          ),
        ),
      ),
    );
  }
}

/// 3.2.47: ayuda del filtro bailable de Fiesta.
const Map<FiestaDanceMode, String> kFiestaDanceHelp = <FiestaDanceMode, String>{
  FiestaDanceMode.auto:
      'AUTO: solo lo que en el baile es perfecto; fuera las lentas y las '
      'flojas de energía. Tus marcas ✓/✗ ganan siempre.',
  FiestaDanceMode.manual: 'MANUAL: solo las que marcaste con ✓ en Revisar.',
  FiestaDanceMode.todas: 'TODAS: suenan todas las canciones de la estación.',
};

/// 3.2.47: fila bajo el segmentado de Dj, solo en Fiesta: [Auto | Manual |
/// Todas] y Revisar. No toca la cola ni el candado.
class FiestaDanceBar extends ConsumerWidget {
  const FiestaDanceBar({super.key, this.compact = false});

  final bool compact;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final DjMode mode = ref.watch(djUiProvider.select((DjUiState s) => s.mode));
    if (mode != DjMode.fiesta) return const SizedBox.shrink();
    final FiestaDanceMode dance = ref.watch(
      vibeHubProvider.select((VibeHubState s) => s.fiestaDance),
    );
    final double h = compact ? 26 : 28;
    return ColoredBox(
      color: GatoMixTheme.bgDark,
      child: Padding(
        padding: const EdgeInsets.fromLTRB(6, 0, 6, 4),
        child: Center(
          child: FittedBox(
            fit: BoxFit.scaleDown,
            child: Row(
              mainAxisSize: MainAxisSize.min,
              children: <Widget>[
                Container(
                  key: const Key('fiesta-dance-bar'),
                  height: h,
                  padding: const EdgeInsets.all(2),
                  decoration: BoxDecoration(
                    color: GatoMixTheme.bgPanel,
                    border: Border.all(color: Colors.white24),
                    borderRadius: BorderRadius.circular(h / 2),
                  ),
                  child: Row(
                    mainAxisSize: MainAxisSize.min,
                    children: <Widget>[
                      for (final FiestaDanceMode m in FiestaDanceMode.values)
                        Tooltip(
                          message: kFiestaDanceHelp[m]!,
                          child: GestureDetector(
                            key: Key('fiesta-dance-${m.name}'),
                            behavior: HitTestBehavior.opaque,
                            onTap: () => ref
                                .read(vibeHubProvider.notifier)
                                .setFiestaDance(m),
                            child: Container(
                              height: h - 6,
                              padding: const EdgeInsets.symmetric(
                                horizontal: 10,
                              ),
                              alignment: Alignment.center,
                              decoration: BoxDecoration(
                                color: m == dance
                                    ? GatoMixTheme.fire
                                    : Colors.transparent,
                                borderRadius: BorderRadius.circular(
                                  (h - 6) / 2,
                                ),
                              ),
                              child: Text(
                                kFiestaDanceLabels[m]!,
                                maxLines: 1,
                                style: TextStyle(
                                  color: m == dance
                                      ? Colors.black
                                      : Colors.white70,
                                  fontWeight: m == dance
                                      ? FontWeight.bold
                                      : FontWeight.w600,
                                  fontSize: 11,
                                ),
                              ),
                            ),
                          ),
                        ),
                    ],
                  ),
                ),
                const SizedBox(width: 6),
                Tooltip(
                  message: 'Revisar Fiesta: puntaje por género y marcas ✓/✗',
                  child: GestureDetector(
                    key: const Key('fiesta-review-open'),
                    onTap: () => showFiestaReviewDialog(context),
                    child: Container(
                      height: h,
                      padding: const EdgeInsets.symmetric(horizontal: 10),
                      decoration: BoxDecoration(
                        border: Border.all(color: Colors.white24),
                        borderRadius: BorderRadius.circular(h / 2),
                      ),
                      child: const Row(
                        mainAxisSize: MainAxisSize.min,
                        children: <Widget>[
                          Icon(
                            Icons.fact_check_outlined,
                            size: 14,
                            color: GatoMixTheme.fire,
                          ),
                          SizedBox(width: 4),
                          Text(
                            'Revisar',
                            style: TextStyle(
                              color: Colors.white70,
                              fontWeight: FontWeight.w600,
                              fontSize: 11,
                            ),
                          ),
                        ],
                      ),
                    ),
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

/// 3.2.30: boton Letras: muestra u oculta la letra sincronizada de la pista
/// que suena (se recuerda al salir).
class DjLyricsButton extends ConsumerWidget {
  const DjLyricsButton({super.key, this.compact = false});

  final bool compact;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final bool on = ref.watch(djUiProvider.select((DjUiState s) => s.lyrics));
    final Color color = on ? GatoMixTheme.syncActive : Colors.white54;
    return Tooltip(
      message: on
          ? 'LETRAS VISIBLES: la letra de la canción que suena. Toca para ocultar.'
          : 'Toca para ver la letra sincronizada de la canción que suena.',
      child: GestureDetector(
        key: const Key('dj-lyrics-toggle'),
        onTap: () => ref.read(djUiProvider.notifier).toggleLyrics(),
        child: Container(
          padding: EdgeInsets.symmetric(
            horizontal: compact ? 8 : 10,
            vertical: compact ? 3 : 4,
          ),
          decoration: BoxDecoration(
            color: color.withValues(alpha: on ? 0.14 : 0.04),
            border: Border.all(color: on ? color : Colors.white24),
            borderRadius: BorderRadius.circular(12),
          ),
          // DIF-88: en el telefono icono y nombre a 44 dp, sin achicarse.
          child: compact
              ? SizedBox(
                  height: 36,
                  child: Column(
                    mainAxisAlignment: MainAxisAlignment.center,
                    children: <Widget>[
                      Icon(Icons.lyrics_outlined, size: 18, color: color),
                      Text(
                        kDjLyricsLabel,
                        maxLines: 1,
                        textScaler: TextScaler.noScaling,
                        style: TextStyle(
                          color: on ? color : Colors.white,
                          fontWeight: FontWeight.bold,
                          fontSize: 10,
                        ),
                      ),
                    ],
                  ),
                )
              : ConstrainedBox(
                  constraints: BoxConstraints(maxWidth: compact ? 80 : 110),
                  child: FittedBox(
                    fit: BoxFit.scaleDown,
                    child: Row(
                      mainAxisSize: MainAxisSize.min,
                      children: <Widget>[
                        Icon(Icons.lyrics_outlined, size: 14, color: color),
                        const SizedBox(width: 3),
                        Text(
                          kDjLyricsLabel,
                          maxLines: 1,
                          style: TextStyle(
                            color: color,
                            fontWeight: FontWeight.bold,
                            fontSize: 11,
                          ),
                        ),
                      ],
                    ),
                  ),
                ),
        ),
      ),
    );
  }
}

/// 3.2.30: letra de la pista actual de Live DJ bajo la portada. Reusa
/// [TheaterLyricsView] de Mix con Letra sin cambiarlo; al entrar la pista
/// nueva en la mezcla cambia a su letra. Sin letra: "Sin letra" (el audio
/// no se entera).
/// DIF-89: la que suena tiene letra (las pantallas del telefono solo
/// reservan lugar para la letra si la hay).
bool djLyricsReady(WidgetRef ref) {
  final String? path = ref.watch(
    liveDjProvider.select((LiveDjState s) => s.currentTrackPath),
  );
  if (path == null) return false;
  final List<DjLyricLine>? l = ref
      .watch(djLyricsProvider(path))
      .whenOrNull(data: (List<DjLyricLine> l) => l);
  return l != null && l.isNotEmpty;
}

class DjLyricsPanel extends ConsumerWidget {
  const DjLyricsPanel({super.key, this.compact = false, this.fill = false});

  final bool compact;

  /// Gabriel 2026-12-10: pantalla completa del telefono (todo el alto).
  final bool fill;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final String? path = ref.watch(
      liveDjProvider.select((LiveDjState s) => s.currentTrackPath),
    );
    // DIF-89 (Gabriel 2026-12-10): sin letra no hay caja gris ni "Sin
    // letra"; la pantalla usa ese lugar.
    final List<DjLyricLine>? l = path == null
        ? null
        : ref
              .watch(djLyricsProvider(path))
              .whenOrNull(data: (List<DjLyricLine> l) => l);
    if (l == null || l.isEmpty) {
      return const SizedBox.shrink(key: Key('dj-lyrics-none'));
    }
    final Widget body = _DjLyricsWheel(lines: l, compact: compact);
    return Container(
      key: const Key('dj-lyrics-panel'),
      height: fill ? null : (compact ? 104 : 140),
      margin: EdgeInsets.fromLTRB(compact ? 6 : 15, 4, compact ? 6 : 15, 4),
      decoration: BoxDecoration(
        color: GatoMixTheme.bgPanel,
        borderRadius: BorderRadius.circular(8),
        border: Border.all(color: Colors.white10),
      ),
      child: ClipRect(child: body),
    );
  }
}

class _DjLyricsWheel extends ConsumerWidget {
  const _DjLyricsWheel({required this.lines, required this.compact});

  final List<DjLyricLine> lines;
  final bool compact;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final int idx = ref.watch(
      liveDjProvider.select(
        (LiveDjState s) => djLyricIndexAt(lines, s.position.inMilliseconds),
      ),
    );
    return TheaterLyricsView(
      lines: <String>[for (final DjLyricLine l in lines) l.text],
      activeIndex: idx,
      compact: compact,
    );
  }
}

/// DIF-86: puertos del menu de tres puntos (acciones de Fiesta y Descubre).
/// Vive aqui porque este archivo ya importa esos modulos.
/// Lo fija livedj_workspace.dart, que ya importa la bandeja de Descubre.
void Function(BuildContext context)? djMenuOpenInbox;

void djRegisterMenuPorts() {
  djMenuPortsBuilder = (WidgetRef r) => DjMenuPorts(
    danceIndex: FiestaDanceMode.values.indexOf(
      r.watch(vibeHubProvider.select((VibeHubState h) => h.fiestaDance)),
    ),
    danceLabels: <String>[
      for (final FiestaDanceMode m in FiestaDanceMode.values)
        kFiestaDanceLabels[m]!,
    ],
    setDance: (int i) => r
        .read(vibeHubProvider.notifier)
        .setFiestaDance(FiestaDanceMode.values[i]),
    openReview: (BuildContext c) => showFiestaReviewDialog(c),
    openInbox: djMenuOpenInbox!,
    internetOn: r.watch(
      vibeHubProvider.select((VibeHubState h) => h.radioInternet),
    ),
    setInternet: (bool on) =>
        r.read(vibeHubProvider.notifier).setRadioInternet(on),
  );
}
