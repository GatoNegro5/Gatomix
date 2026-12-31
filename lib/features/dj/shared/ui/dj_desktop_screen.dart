import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:gatomix/core/platform/platform_registry.dart';
import 'package:gatomix/providers/theme_provider.dart';
import 'package:gatomix/ui/workspaces/livedj_mix_marker.dart';

import 'dj_phone_screen.dart' show DjPhoneActions, DjPhoneModel, DjPhoneRow;

/// DIF-86 (Gabriel 2026-12-10): tipografia limpia del sistema para la
/// pantalla Dj de escritorio (la monoespaciada del tema amontonaba todo).
String djCleanFontFamily(TargetOs os) {
  switch (os) {
    case TargetOs.windows:
      return 'Segoe UI';
    case TargetOs.macos:
    case TargetOs.ios:
      return '.AppleSystemUIFont';
    case TargetOs.android:
    case TargetOs.linux:
    case TargetOs.other:
      return 'Roboto';
  }
}

/// Piezas que la pantalla de escritorio recibe ya armadas.
class DjDesktopSlots {
  const DjDesktopSlots({
    required this.modeTabs,
    required this.leading,
    this.internetButton,
    required this.lyricsButton,
    required this.menu,
    required this.cover,
    required this.nowBpm,
    required this.rowBpm,
    required this.rowLyric,
    required this.rowNewActions,
    required this.rowExtra,
    this.lyrics,
    this.ambient,
    this.nextLabel,
    this.trackActions,
  });

  final Widget modeTabs;

  /// Boton que muestra u oculta el panel de estaciones.
  final Widget leading;
  final Widget? internetButton;
  final Widget lyricsButton;

  /// Menu de opciones (tres puntos).
  final Widget menu;
  final Widget cover;
  final Widget nowBpm;
  final Widget Function(String path) rowBpm;
  final Widget Function(String path) rowLyric;
  final Widget Function(String path) rowNewActions;

  /// Accion extra de la fila (pre-escucha en Windows).
  final Widget Function(String path) rowExtra;

  /// Letra de la que suena: ocupa el lugar de la portada (mismo tamano).
  final Widget? lyrics;

  /// Fondo animado con los colores de la portada (null = apagado).
  final Widget? ambient;

  /// "Sigue: ..." ya resuelto (sin filtro de busqueda). Si falta, la
  /// primera fila visible.
  final String? nextLabel;

  /// #22: acciones 1-toque (Aceptar / Eliminar) en modo Radio para pista DESCUBRE.
  final Widget? trackActions;
}

const Color _muted = GatoMixTheme.textMuted;

/// DIF-86: pantalla Dj de escritorio (Windows y macOS) al estilo Spotify /
/// Apple Music: portada grande, titulo y artista, progreso, controles y
/// "Sigue"; debajo la cola con filas amplias. Lo secundario vive en el menu
/// de tres puntos. Las claves llevan [prefix] ("automix" / "radio" /
/// "fiesta").
class DjDesktopScreen extends StatelessWidget {
  const DjDesktopScreen({
    super.key,
    required this.prefix,
    required this.accent,
    required this.model,
    required this.actions,
    required this.slots,
  });

  final String prefix;
  final Color accent;
  final DjPhoneModel model;
  final DjPhoneActions actions;
  final DjDesktopSlots slots;

  Key _k(String s) => Key('$prefix-$s');

  @override
  Widget build(BuildContext context) {
    final ThemeData base = Theme.of(context);
    final ThemeData clean = base.copyWith(
      textTheme: base.textTheme.apply(
        fontFamily: djCleanFontFamily(PlatformRegistry.os),
      ),
    );
    final Widget body = LayoutBuilder(
      builder: (BuildContext context, BoxConstraints c) {
        // Alto fijo del escenario: la letra o la portada nunca lo mueven.
        // Gabriel t771u: lo que suena es lo protagonista; la zona superior
        // toma la mayor parte del alto y la cola queda mas baja.
        final double stageH = (c.maxHeight * 0.62).clamp(270.0, 620.0);
        return Column(
          children: <Widget>[
            _header(),
            SizedBox(height: stageH, child: _stage(stageH)),
            Expanded(child: _queue()),
          ],
        );
      },
    );
    return Theme(
      data: clean,
      child: Material(
        key: _k('screen'),
        color: GatoMixTheme.bgDark,
        child: Stack(
          fit: StackFit.expand,
          children: <Widget>[
            if (slots.ambient != null) Positioned.fill(child: slots.ambient!),
            Positioned.fill(child: body),
          ],
        ),
      ),
    );
  }

  Widget _header() {
    return SizedBox(
      key: _k('header'),
      height: 64,
      // Ventanas angostas: la cabecera se achica en vez de desbordar.
      child: LayoutBuilder(
        builder: (BuildContext context, BoxConstraints hc) => FittedBox(
          fit: BoxFit.scaleDown,
          alignment: Alignment.centerLeft,
          child: SizedBox(
            width: hc.maxWidth < 720 ? 720 : hc.maxWidth,
            height: 64,
            child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: 20),
              child: Row(
                children: <Widget>[
                  slots.leading,
                  const SizedBox(width: 12),
                  slots.modeTabs,
                  const Spacer(),
                  if (slots.internetButton != null) ...<Widget>[
                    slots.internetButton!,
                    const SizedBox(width: 4),
                  ],
                  slots.lyricsButton,
                  const SizedBox(width: 4),
                  slots.menu,
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }

  Widget _stage(double stageH) {
    return LayoutBuilder(
      builder: (BuildContext context, BoxConstraints c) {
        final double side = math.max(
          120,
          math.min(stageH - 16, (c.maxWidth - 64) * 0.46),
        );
        return Padding(
          padding: const EdgeInsets.fromLTRB(32, 0, 32, 8),
          child: Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: <Widget>[
              Container(
                key: _k('cover'),
                width: side,
                height: side,
                decoration: BoxDecoration(
                  borderRadius: BorderRadius.circular(14),
                  boxShadow: const <BoxShadow>[
                    BoxShadow(
                      color: Color(0x99000000),
                      blurRadius: 32,
                      offset: Offset(0, 12),
                    ),
                  ],
                ),
                child: ClipRRect(
                  borderRadius: BorderRadius.circular(14),
                  child: slots.lyrics != null
                      ? ColoredBox(
                          key: _k('lyrics'),
                          color: GatoMixTheme.bgPanel,
                          child: slots.lyrics,
                        )
                      : slots.cover,
                ),
              ),
              const SizedBox(width: 32),
              Expanded(
                child: LayoutBuilder(
                  builder: (BuildContext _, BoxConstraints ic) =>
                      _info(side, ic.maxWidth),
                ),
              ),
            ],
          ),
        );
      },
    );
  }

  Widget _info(double side, double infoWidth) {
    final String? nextText =
        slots.nextLabel ??
        (model.rows.isEmpty
            ? null
            : (model.rows.first.artist.isEmpty
                  ? model.rows.first.title
                  : '${model.rows.first.title} · ${model.rows.first.artist}'));
    return SizedBox(
      height: side,
      // Ventanas bajas (1024x600): se achica un poco en vez de desbordar.
      child: FittedBox(
        fit: BoxFit.scaleDown,
        alignment: Alignment.centerLeft,
        child: SizedBox(
          width: infoWidth,
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: <Widget>[
              Row(
                children: <Widget>[
                  Container(
                    width: 8,
                    height: 8,
                    decoration: BoxDecoration(
                      color: accent,
                      shape: BoxShape.circle,
                    ),
                  ),
                  const SizedBox(width: 8),
                  Flexible(
                    child: Text(
                      model.chipLabel,
                      key: _k('chip'),
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(
                        color: accent,
                        fontSize: 13,
                        fontWeight: FontWeight.w600,
                        letterSpacing: 0.4,
                      ),
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 8),
              DjFitTitle(model.title, textKey: _k('title')),

              const SizedBox(height: 4),
              Row(
                children: <Widget>[
                  Flexible(
                    child: Text(
                      model.artist.isEmpty ? '—' : model.artist,
                      key: _k('artist'),
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: const TextStyle(color: _muted, fontSize: 22),
                    ),
                  ),
                  const SizedBox(width: 10),
                  slots.nowBpm,
                ],
              ),
              const SizedBox(height: 14),
              _DeskProgress(
                prefix: prefix,
                accent: accent,
                model: model,
                onSeek: actions.onSeek,
              ),
              const SizedBox(height: 6),
              _controls(),
              if (slots.trackActions != null) ...<Widget>[
                const SizedBox(height: 4),
                KeyedSubtree(
                  key: const Key('radio-track-actions'),
                  child: slots.trackActions!,
                ),
              ],
              const SizedBox(height: 8),
              SizedBox(
                height: 22,
                child: nextText == null
                    ? null
                    : Text.rich(
                        key: _k('next'),
                        TextSpan(
                          children: <InlineSpan>[
                            const TextSpan(
                              text: 'Sigue  ',
                              style: TextStyle(
                                color: _muted,
                                fontWeight: FontWeight.w600,
                              ),
                            ),
                            TextSpan(
                              text: nextText,
                              style: const TextStyle(color: Colors.white70),
                            ),
                          ],
                        ),
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: const TextStyle(fontSize: 14),
                      ),
              ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _controls() {
    final bool can = model.canToggle;
    return Row(
      children: <Widget>[
        IconButton(
          key: _k('shuffle'),
          tooltip: model.shuffle ? 'Aleatorio activo' : 'Orden de la cola',
          onPressed: actions.onShuffle,
          icon: Icon(
            Icons.shuffle_rounded,
            size: 24,
            color: model.shuffle ? accent : Colors.white70,
          ),
        ),
        const SizedBox(width: 14),
        Material(
          color: Colors.white.withValues(alpha: can ? 1 : 0.3),
          shape: const CircleBorder(),
          child: InkWell(
            key: _k('play'),
            customBorder: const CircleBorder(),
            onTap: can ? actions.onTogglePlay : null,
            child: SizedBox(
              width: 68,
              height: 68,
              child: Icon(
                model.isPlaying
                    ? Icons.pause_rounded
                    : Icons.play_arrow_rounded,
                size: 38,
                color: Colors.black,
              ),
            ),
          ),
        ),
        const SizedBox(width: 14),
        IconButton(
          key: _k('skip'),
          tooltip: 'Siguiente',
          onPressed: model.canSkip ? actions.onSkip : null,
          icon: Icon(
            Icons.skip_next_rounded,
            size: 36,
            color: model.canSkip ? Colors.white : Colors.white24,
          ),
        ),
      ],
    );
  }

  Widget _queue() {
    return Container(
      key: _k('queue-panel'),
      decoration: const BoxDecoration(
        border: Border(top: BorderSide(color: Color(0x14FFFFFF))),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: <Widget>[
          _QueueHeader(
            prefix: prefix,
            total: model.total,
            query: model.query,
            onQuery: actions.onQuery,
          ),
          Expanded(
            child: model.rows.isEmpty
                ? Center(
                    key: _k('queue-list'),
                    child: Text(
                      model.emptyText,
                      textAlign: TextAlign.center,
                      style: const TextStyle(
                        color: Colors.white38,
                        fontSize: 15,
                      ),
                    ),
                  )
                : ListView.builder(
                    key: _k('queue-list'),
                    padding: const EdgeInsets.fromLTRB(20, 0, 20, 16),
                    itemCount: model.rows.length,
                    itemBuilder: (BuildContext _, int i) => _DeskRow(
                      key: _k('queue-row-$i'),
                      row: model.rows[i],
                      slots: slots,
                      actions: actions,
                      accent: accent,
                    ),
                  ),
          ),
        ],
      ),
    );
  }
}

class _QueueHeader extends StatefulWidget {
  const _QueueHeader({
    required this.prefix,
    required this.total,
    required this.query,
    required this.onQuery,
  });

  final String prefix;
  final int total;
  final String query;
  final ValueChanged<String> onQuery;

  @override
  State<_QueueHeader> createState() => _QueueHeaderState();
}

class _QueueHeaderState extends State<_QueueHeader> {
  late bool _open = widget.query.isNotEmpty;
  late final TextEditingController _c = TextEditingController(
    text: widget.query,
  );

  @override
  void dispose() {
    _c.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return SizedBox(
      height: 56,
      child: Padding(
        padding: const EdgeInsets.fromLTRB(32, 6, 24, 0),
        child: Row(
          children: <Widget>[
            Expanded(
              child: _open
                  ? TextField(
                      key: Key('${widget.prefix}-search-field'),
                      controller: _c,
                      autofocus: true,
                      onChanged: widget.onQuery,
                      style: const TextStyle(color: Colors.white, fontSize: 15),
                      decoration: const InputDecoration(
                        isDense: true,
                        hintText: 'Buscar en la cola',
                        hintStyle: TextStyle(color: Colors.white38),
                        border: InputBorder.none,
                      ),
                    )
                  : Text.rich(
                      TextSpan(
                        children: <InlineSpan>[
                          const TextSpan(
                            text: 'A continuación',
                            style: TextStyle(
                              color: Colors.white,
                              fontSize: 18,
                              fontWeight: FontWeight.w700,
                            ),
                          ),
                          TextSpan(
                            text: '   ${widget.total}',
                            style: const TextStyle(color: _muted, fontSize: 14),
                          ),
                        ],
                      ),
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                    ),
            ),
            IconButton(
              key: Key('${widget.prefix}-search'),
              tooltip: _open ? 'Cerrar búsqueda' : 'Buscar en la cola',
              icon: Icon(
                _open ? Icons.close : Icons.search,
                size: 22,
                color: Colors.white70,
              ),
              onPressed: () {
                setState(() => _open = !_open);
                if (!_open) {
                  _c.clear();
                  widget.onQuery('');
                }
              },
            ),
          ],
        ),
      ),
    );
  }
}

class _DeskRow extends StatefulWidget {
  const _DeskRow({
    super.key,
    required this.row,
    required this.slots,
    required this.actions,
    required this.accent,
  });

  final DjPhoneRow row;
  final DjDesktopSlots slots;
  final DjPhoneActions actions;
  final Color accent;

  @override
  State<_DeskRow> createState() => _DeskRowState();
}

class _DeskRowState extends State<_DeskRow> {
  bool _hover = false;

  @override
  Widget build(BuildContext context) {
    final DjPhoneRow r = widget.row;
    final ValueChanged<int>? play = widget.actions.onPlayRow;
    final ValueChanged<String>? remove = widget.actions.onRemoveRow;
    return MouseRegion(
      onEnter: (_) => setState(() => _hover = true),
      onExit: (_) => setState(() => _hover = false),
      child: InkWell(
        borderRadius: BorderRadius.circular(8),
        onTap: play == null ? null : () => play(r.index),
        child: Container(
          height: 50,
          padding: const EdgeInsets.symmetric(horizontal: 12),
          decoration: BoxDecoration(
            color: _hover ? const Color(0x0DFFFFFF) : Colors.transparent,
            borderRadius: BorderRadius.circular(8),
          ),
          child: Row(
            children: <Widget>[
              SizedBox(
                width: 34,
                child: Text(
                  '${r.index + 1}',
                  style: const TextStyle(color: Colors.white38, fontSize: 14),
                ),
              ),
              Expanded(
                child: Column(
                  mainAxisAlignment: MainAxisAlignment.center,
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: <Widget>[
                    Text(
                      r.title,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: const TextStyle(
                        color: Colors.white,
                        fontSize: 16,
                        fontWeight: FontWeight.w600,
                      ),
                    ),
                    if (r.artist.isNotEmpty)
                      Text(
                        r.artist,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: const TextStyle(color: _muted, fontSize: 14),
                      ),
                    if (r.isNew) widget.slots.rowNewActions(r.path),
                  ],
                ),
              ),
              widget.slots.rowLyric(r.path),
              const SizedBox(width: 8),
              widget.slots.rowBpm(r.path),
              const SizedBox(width: 4),
              Opacity(
                opacity: _hover ? 1 : 0,
                child: Row(
                  mainAxisSize: MainAxisSize.min,
                  children: <Widget>[
                    widget.slots.rowExtra(r.path),
                    IconButton(
                      tooltip: 'Reproducir',
                      onPressed: play == null ? null : () => play(r.index),
                      icon: Icon(
                        Icons.play_arrow_rounded,
                        size: 24,
                        color: widget.accent,
                      ),
                    ),
                    IconButton(
                      tooltip: 'Quitar de la cola',
                      onPressed: remove == null ? null : () => remove(r.path),
                      icon: const Icon(
                        Icons.close_rounded,
                        size: 20,
                        color: Colors.white54,
                      ),
                    ),
                  ],
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

/// Barra de progreso delgada con arrastre (seek) y la marca del punto de
/// mezcla.
class _DeskProgress extends StatefulWidget {
  const _DeskProgress({
    required this.prefix,
    required this.accent,
    required this.model,
    required this.onSeek,
  });

  final String prefix;
  final Color accent;
  final DjPhoneModel model;
  final ValueChanged<Duration> onSeek;

  @override
  State<_DeskProgress> createState() => _DeskProgressState();
}

class _DeskProgressState extends State<_DeskProgress> {
  double? _drag;

  String _clock(Duration d) {
    final Duration v = d.isNegative ? Duration.zero : d;
    return '${v.inMinutes}:${(v.inSeconds % 60).toString().padLeft(2, '0')}';
  }

  @override
  Widget build(BuildContext context) {
    final Duration dur = widget.model.duration;
    final double maxMs = dur.inMilliseconds > 0
        ? dur.inMilliseconds.toDouble()
        : 1.0;
    final double value =
        _drag ??
        widget.model.position.inMilliseconds.toDouble().clamp(0.0, maxMs);
    return Column(
      mainAxisSize: MainAxisSize.min,
      children: <Widget>[
        SizedBox(
          key: Key('${widget.prefix}-progress'),
          height: 28,
          child: SliderTheme(
            data: SliderTheme.of(context).copyWith(
              trackHeight: 8,
              activeTrackColor: widget.accent,
              inactiveTrackColor: Colors.white12,
              thumbColor: Colors.white,
              overlayShape: SliderComponentShape.noOverlay,
              thumbShape: const RoundSliderThumbShape(enabledThumbRadius: 9),
            ),
            child: Stack(
              alignment: Alignment.center,
              children: <Widget>[
                Slider(
                  value: value,
                  max: maxMs,
                  onChangeStart: (double v) => setState(() => _drag = v),
                  onChanged: (double v) => setState(() => _drag = v),
                  onChangeEnd: (double v) {
                    if (dur.inMilliseconds > 0) {
                      widget.onSeek(Duration(milliseconds: v.round()));
                    }
                    setState(() => _drag = null);
                  },
                ),
                liveDjMixMarker(6, widget.model.mixOutMs, dur.inMilliseconds),
              ],
            ),
          ),
        ),
        Row(
          children: <Widget>[
            Text(
              _clock(Duration(milliseconds: value.round())),
              style: const TextStyle(color: _muted, fontSize: 14),
            ),
            const Spacer(),
            Text(
              _clock(dur),
              style: const TextStyle(color: _muted, fontSize: 14),
            ),
          ],
        ),
      ],
    );
  }
}

/// Titulo de la pantalla Dj de escritorio: el mas grande que quepa (44 -> 32
/// en una linea) y, si el nombre es largo, hasta 2 lineas (32 -> 26) para
/// que se lea completo como en Spotify/Apple Music. La elipsis queda solo
/// como ultimo recurso (a 26 px y 2 lineas). Flutter puro: LayoutBuilder +
/// TextPainter, sin paquetes.
class DjFitTitle extends StatelessWidget {
  const DjFitTitle(this.text, {super.key, this.textKey});

  final String text;

  /// Llave del Text interno (las pruebas leen su estilo y lineas).
  final Key? textKey;

  static const double maxSize = 44;
  static const double oneLineMin = 32;
  static const double minSize = 26;

  /// Tamano y lineas que le tocan a [text] en [width] px.
  @visibleForTesting
  static ({double size, int lines}) fit(
    String text,
    double width,
    TextStyle base,
    TextScaler scaler,
  ) {
    bool fits(double size, int lines) {
      final TextPainter p = TextPainter(
        text: TextSpan(
          text: text,
          style: base.copyWith(fontSize: size),
        ),
        textDirection: TextDirection.ltr,
        textScaler: scaler,
        maxLines: lines,
      )..layout(maxWidth: width);
      final bool ok = !p.didExceedMaxLines;
      p.dispose();
      return ok;
    }

    for (double s = maxSize; s >= oneLineMin; s -= 2) {
      if (fits(s, 1)) return (size: s, lines: 1);
    }
    for (double s = oneLineMin; s >= minSize; s -= 2) {
      if (fits(s, 2)) return (size: s, lines: 2);
    }
    return (size: minSize, lines: 2);
  }

  @override
  Widget build(BuildContext context) {
    const TextStyle style = TextStyle(
      color: Colors.white,
      fontSize: maxSize,
      fontWeight: FontWeight.w800,
      height: 1.15,
    );
    final TextStyle base = DefaultTextStyle.of(context).style.merge(style);
    final TextScaler scaler = MediaQuery.textScalerOf(context);
    return LayoutBuilder(
      builder: (BuildContext _, BoxConstraints c) {
        final ({double size, int lines}) f = fit(
          text,
          c.maxWidth,
          base,
          scaler,
        );
        return Text(
          text,
          key: textKey,
          maxLines: f.lines,
          overflow: TextOverflow.ellipsis,
          style: style.copyWith(fontSize: f.size),
        );
      },
    );
  }
}
