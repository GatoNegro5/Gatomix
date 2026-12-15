import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:gatomix/providers/theme_provider.dart';
import 'package:gatomix/ui/workspaces/livedj_mix_marker.dart';

import 'dj_phone_ports.dart';

/// Una fila de la cola ya resuelta.
class DjPhoneRow {
  const DjPhoneRow({
    required this.index,
    required this.path,
    required this.title,
    required this.artist,
    required this.isNew,
  });

  /// Posicion en la lista que dibuja la cola (la de playTrackFromQueue).
  final int index;
  final String path;
  final String title;
  final String artist;
  final bool isNew;
}

/// Datos que dibuja [DjPhoneScreen] (salen de providers que ya existen).
class DjPhoneModel {
  const DjPhoneModel({
    required this.title,
    required this.artist,
    required this.chipLabel,
    required this.position,
    required this.duration,
    required this.mixOutMs,
    required this.isPlaying,
    required this.canToggle,
    required this.canSkip,
    required this.shuffle,
    required this.rows,
    required this.total,
    required this.emptyText,
    required this.query,
    required this.foldersTab,
    required this.pendingNew,
    required this.clearEnabled,
    required this.resetEnabled,
    required this.saveEnabled,
  });

  final String title;
  final String artist;

  /// Chip bajo el titulo: "Automix · Ochenteras" (abre las estaciones).
  final String chipLabel;
  final Duration position;
  final Duration duration;
  final int mixOutMs;
  final bool isPlaying;
  final bool canToggle;
  final bool canSkip;
  final bool shuffle;

  /// Filas visibles (ya filtradas por el buscador).
  final List<DjPhoneRow> rows;

  /// Canciones en la cola (sin filtro).
  final int total;
  final String emptyText;
  final String query;
  final bool foldersTab;
  final int pendingNew;
  final bool clearEnabled;
  final bool resetEnabled;
  final bool saveEnabled;
}

/// Acciones (todas llaman a funciones que ya existen).
class DjPhoneActions {
  const DjPhoneActions({
    required this.onTogglePlay,
    required this.onSkip,
    required this.onShuffle,
    required this.onSeek,
    required this.onPlayRow,
    required this.onRemoveRow,
    required this.onClear,
    required this.onReset,
    required this.onSave,
    required this.onOpen,
    required this.onOpenTab,
    required this.onOpenStations,
    required this.onOpenInbox,
    required this.onAddSongs,
    required this.onQuery,
  });

  final VoidCallback onTogglePlay;
  final VoidCallback onSkip;
  final VoidCallback onShuffle;
  final ValueChanged<Duration> onSeek;

  /// null = las filas no se tocan (igual que la cola de siempre).
  final ValueChanged<int>? onPlayRow;
  final ValueChanged<String>? onRemoveRow;
  final VoidCallback onClear;
  final VoidCallback onReset;
  final VoidCallback onSave;
  final VoidCallback onOpen;
  final ValueChanged<String> onOpenTab;
  final VoidCallback onOpenStations;
  final VoidCallback onOpenInbox;
  final VoidCallback onAddSongs;
  final ValueChanged<String> onQuery;
}

/// Piezas de la pantalla Dj que se reusan tal cual.
class DjPhoneSlots {
  const DjPhoneSlots({
    required this.menuButton,
    required this.modeTabs,
    required this.headerActions,
    required this.cover,
    required this.nowBpm,
    required this.rowBpm,
    required this.rowLyric,
    required this.rowNewActions,
    this.lyrics,
    this.lyricsFull,
    this.underTabs,
    this.ambient,
  });

  final Widget menuButton;
  final Widget modeTabs;
  final List<Widget> headerActions;
  final Widget cover;
  final Widget nowBpm;
  final Widget Function(String path) rowBpm;
  final Widget Function(String path) rowLyric;
  final Widget Function(String path) rowNewActions;

  /// Letra de la que suena (boton Letras): ocupa el lugar de la portada.
  final Widget? lyrics;

  /// Gabriel 2026-12-10: la misma letra en grande para la pantalla completa
  /// (si falta, se usa [lyrics]).
  final Widget? lyricsFull;

  /// Fila propia del modo bajo el segmentado (Fiesta: Auto/Manual/Todas).
  final Widget? underTabs;

  /// DIF-91: fondo ambiente detras de toda la pantalla (null = apagado).
  final Widget? ambient;
}

const Color _fire = GatoMixTheme.fire;
const Color _muted = GatoMixTheme.textMuted;
const double _headerH = 50;
const double _rowH = 52;
const double _barH = 54;
const double _navH = 44;
const double _titleH = 34;

/// Lo minimo de la cola en vertical: fila de botones, titulo, barra y 4
/// filas.
const double _queueMin = _navH + _titleH + _barH + 4 * _rowH + 8;

/// DIF-52: pantalla Dj de Automix y Fiesta en el telefono, con el mismo
/// diseno que la Radio nueva (DIF-49). Horizontal: reproductor a la
/// izquierda y la cola completa con sus botones a la derecha. Vertical: la
/// cola debajo. Todas las claves llevan [prefix] ("automix" / "fiesta").
class DjPhoneScreen extends StatelessWidget {
  const DjPhoneScreen({
    super.key,
    required this.prefix,
    required this.model,
    required this.actions,
    required this.slots,
  });

  final String prefix;
  final DjPhoneModel model;
  final DjPhoneActions actions;
  final DjPhoneSlots slots;

  Key _k(String s) => Key('$prefix-$s');

  @override
  Widget build(BuildContext context) {
    final Widget body = LayoutBuilder(
      builder: (BuildContext context, BoxConstraints c) =>
          c.maxWidth > c.maxHeight ? _landscape(c.maxWidth) : _portrait(),
    );
    final Widget? ambient = slots.ambient;
    return ColoredBox(
      key: _k('screen'),
      color: GatoMixTheme.bgDark,
      // DIF-91: el fondo ambiente (si esta encendido) va DETRAS de todo.
      child: ambient == null
          ? body
          : Stack(
              fit: StackFit.expand,
              children: <Widget>[
                Positioned.fill(child: ambient),
                Positioned.fill(child: body),
              ],
            ),
    );
  }

  // ---- cabecera ----

  Widget _logo() => Image.asset(
    'assets/branding/gatomix_wordmark.png',
    key: _k('logo'),
    height: 30,
    fit: BoxFit.contain,
    errorBuilder: (BuildContext _, Object _, StackTrace? _) => const Text(
      'GatoMix',
      style: TextStyle(color: _fire, fontWeight: FontWeight.bold),
    ),
  );

  Widget _header({required bool withTabs}) {
    return SizedBox(
      height: _headerH,
      child: Row(
        children: <Widget>[
          slots.menuButton,
          const SizedBox(width: 6),
          Flexible(child: _logo()),
          // DIF-88: las pestanas a su tamano (nunca diminutas); el logo
          // cede espacio primero.
          if (withTabs) ...<Widget>[
            const Spacer(),
            slots.modeTabs,
            const Spacer(),
          ] else
            const Spacer(),
          ...slots.headerActions,
          const SizedBox(width: 6),
        ],
      ),
    );
  }

  // ---- reproductor ----

  Widget _chip() {
    return InkWell(
      key: _k('chip'),
      borderRadius: BorderRadius.circular(14),
      onTap: actions.onOpenStations,
      child: Container(
        padding: const EdgeInsets.fromLTRB(7, 3, 6, 3),
        decoration: BoxDecoration(
          color: _fire.withValues(alpha: 0.15),
          border: Border.all(color: _fire),
          borderRadius: BorderRadius.circular(14),
        ),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: <Widget>[
            const Icon(Icons.auto_awesome, size: 14, color: _fire),
            const SizedBox(width: 5),
            Flexible(
              child: Text(
                model.chipLabel,
                // DIF-88: la estacion completa (hasta 3 lineas), sin "CO...".
                maxLines: 3,
                overflow: TextOverflow.ellipsis,
                style: const TextStyle(
                  color: _fire,
                  fontSize: 12,
                  fontWeight: FontWeight.bold,
                ),
              ),
            ),
            const Icon(Icons.expand_more, size: 16, color: _fire),
          ],
        ),
      ),
    );
  }

  Widget _lyricsBox() => _DjLyricsBox(
    prefix: prefix,
    lyrics: slots.lyrics!,
    full: slots.lyricsFull ?? slots.lyrics!,
  );

  /// [lyricsAbove] (horizontal, Gabriel 2026-12-10): la letra ancha encima
  /// de la linea de progreso y la linea un poco mas abajo.
  Widget _info({
    required bool compact,
    bool lyricsAbove = false,
    bool big = false,
    bool small = false,
  }) {
    return Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.start,
      children: <Widget>[
        _chip(),
        SizedBox(height: compact ? 6 : 10),
        Text(
          model.title,
          key: _k('title'),
          maxLines: compact ? 1 : 2,
          overflow: TextOverflow.ellipsis,
          style: TextStyle(
            color: Colors.white,
            // Gabriel t771u: titulo mas grande en horizontal.
            fontSize: small ? 15 : (big ? 28 : (compact ? 16 : 19)),
            fontWeight: FontWeight.bold,
            height: 1.2,
          ),
        ),
        const SizedBox(height: 4),
        Row(
          children: <Widget>[
            Flexible(
              child: Text(
                model.artist.isEmpty ? '—' : model.artist,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: TextStyle(
                  color: _muted,
                  fontSize: small ? 13 : (big ? 18 : 14),
                ),
              ),
            ),
            const SizedBox(width: 8),
            slots.nowBpm,
          ],
        ),
        if (lyricsAbove && slots.lyrics != null) ...<Widget>[
          const SizedBox(height: 8),
          SizedBox(key: _k('lyrics'), child: _lyricsBox()),
          const SizedBox(height: 14),
        ] else
          SizedBox(height: compact ? 6 : 12),
        _DjProgress(prefix: prefix, model: model, onSeek: actions.onSeek),
        _controls(compact: compact),
      ],
    );
  }

  Widget _controls({required bool compact}) {
    return Row(
      mainAxisAlignment: MainAxisAlignment.spaceBetween,
      children: <Widget>[
        IconButton(
          key: _k('shuffle'),
          tooltip: model.shuffle ? 'Shuffle activo' : 'Orden de la cola',
          onPressed: actions.onShuffle,
          icon: Icon(
            Icons.shuffle_rounded,
            size: 24,
            // DIF-88: apagado tambien se ve (antes white38).
            color: model.shuffle ? _fire : Colors.white70,
          ),
        ),
        IconButton(
          key: _k('play'),
          iconSize: compact ? 46 : 56,
          padding: EdgeInsets.zero,
          onPressed: model.canToggle ? actions.onTogglePlay : null,
          icon: Icon(
            model.isPlaying
                ? Icons.pause_circle_filled_rounded
                : Icons.play_circle_fill_rounded,
            color: Colors.white.withValues(alpha: model.canToggle ? 1 : 0.3),
          ),
        ),
        IconButton(
          key: _k('skip'),
          tooltip: 'Siguiente',
          onPressed: model.canSkip ? actions.onSkip : null,
          icon: Icon(
            Icons.skip_next_rounded,
            size: 30,
            color: model.canSkip ? Colors.white : Colors.white24,
          ),
        ),
      ],
    );
  }

  /// Telefono vertical chico: portada en miniatura junto al titulo para
  /// que la cola conserve su alto (DIF-52).
  Widget _infoSmall() {
    return Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.start,
      children: <Widget>[
        Row(
          children: <Widget>[
            SizedBox(
              key: _k('cover'),
              width: 72,
              height: 72,
              child: slots.cover,
            ),
            const SizedBox(width: 12),
            Expanded(
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.start,
                children: <Widget>[
                  _chip(),
                  const SizedBox(height: 4),
                  Text(
                    model.title,
                    key: _k('title'),
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: const TextStyle(
                      color: Colors.white,
                      fontSize: 16,
                      fontWeight: FontWeight.bold,
                      height: 1.2,
                    ),
                  ),
                  const SizedBox(height: 2),
                  Row(
                    children: <Widget>[
                      Flexible(
                        child: Text(
                          model.artist.isEmpty ? '—' : model.artist,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: const TextStyle(color: _muted, fontSize: 13),
                        ),
                      ),
                      const SizedBox(width: 6),
                      slots.nowBpm,
                    ],
                  ),
                ],
              ),
            ),
          ],
        ),
        const SizedBox(height: 4),
        _DjProgress(prefix: prefix, model: model, onSeek: actions.onSeek),
        _controls(compact: true),
      ],
    );
  }

  Widget _coverBox(double side) {
    return SizedBox(
      key: _k('cover'),
      width: side,
      height: side,
      child: slots.lyrics == null
          ? slots.cover
          : Align(alignment: Alignment.topCenter, child: slots.lyrics),
    );
  }

  // ---- cola ----

  Widget _pill({
    required String key,
    required IconData icon,
    required String label,
    required VoidCallback onTap,
    bool on = false,
    bool accent = false,
  }) {
    final Color col = on || accent ? _fire : GatoMixTheme.textMain;
    return Expanded(
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 3),
        child: InkWell(
          key: _k(key),
          borderRadius: BorderRadius.circular(16),
          onTap: onTap,
          child: Container(
            height: 34,
            padding: const EdgeInsets.symmetric(horizontal: 6),
            decoration: BoxDecoration(
              color: on ? _fire.withValues(alpha: 0.12) : Colors.transparent,
              border: Border.all(
                color: on || accent ? _fire : GatoMixTheme.borderSubtle,
              ),
              borderRadius: BorderRadius.circular(16),
            ),
            child: Center(
              child: FittedBox(
                fit: BoxFit.scaleDown,
                child: Row(
                  mainAxisSize: MainAxisSize.min,
                  children: <Widget>[
                    Icon(icon, size: 17, color: col),
                    const SizedBox(width: 5),
                    Text(
                      label,
                      maxLines: 1,
                      style: TextStyle(
                        color: col,
                        fontSize: 12,
                        fontWeight: on ? FontWeight.bold : FontWeight.normal,
                      ),
                    ),
                  ],
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }

  Widget _row(int i, DjPhoneRow r) {
    final ValueChanged<int>? play = actions.onPlayRow;
    final ValueChanged<String>? remove = actions.onRemoveRow;
    return InkWell(
      key: _k('queue-row-$i'),
      onTap: play == null ? null : () => play(r.index),
      child: Container(
        constraints: const BoxConstraints(minHeight: _rowH),
        padding: const EdgeInsets.only(left: 8, right: 2),
        decoration: const BoxDecoration(
          border: Border(bottom: BorderSide(color: Color(0x0DFFFFFF))),
        ),
        child: Row(
          children: <Widget>[
            SizedBox(
              width: 24,
              child: Text(
                '${r.index + 1}',
                textAlign: TextAlign.right,
                style: const TextStyle(color: Colors.white38, fontSize: 11),
              ),
            ),
            const SizedBox(width: 8),
            Expanded(
              child: Padding(
                padding: const EdgeInsets.symmetric(vertical: 4),
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: <Widget>[
                    Text(
                      r.title,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: const TextStyle(
                        color: Colors.white,
                        fontSize: 13,
                        fontWeight: FontWeight.bold,
                      ),
                    ),
                    if (r.artist.isNotEmpty)
                      Text(
                        r.artist,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: const TextStyle(color: _muted, fontSize: 11),
                      ),
                    if (r.isNew) slots.rowNewActions(r.path),
                  ],
                ),
              ),
            ),
            slots.rowLyric(r.path),
            const SizedBox(width: 4),
            slots.rowBpm(r.path),
            IconButton(
              tooltip: 'Play',
              padding: EdgeInsets.zero,
              constraints: const BoxConstraints.tightFor(width: 32, height: 32),
              onPressed: play == null ? null : () => play(r.index),
              icon: Icon(
                Icons.play_arrow,
                size: 20,
                color: play == null ? Colors.white24 : const Color(0xFF39FF14),
              ),
            ),
            IconButton(
              tooltip: 'Quitar de la cola',
              padding: EdgeInsets.zero,
              constraints: const BoxConstraints.tightFor(width: 32, height: 32),
              onPressed: remove == null ? null : () => remove(r.path),
              icon: Icon(
                Icons.close,
                size: 18,
                color: remove == null ? Colors.white24 : Colors.redAccent,
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _queuePanel({required bool wide}) {
    final int n = model.pendingNew;
    return Container(
      key: _k('queue-panel'),
      decoration: BoxDecoration(
        color: GatoMixTheme.bgPanel,
        border: wide
            ? const Border(left: BorderSide(color: GatoMixTheme.borderSubtle))
            : const Border(top: BorderSide(color: GatoMixTheme.borderSubtle)),
      ),
      child: Column(
        children: <Widget>[
          // Lo que estaba encima de la cola, en una sola fila.
          SizedBox(
            height: _navH,
            child: Padding(
              padding: const EdgeInsets.fromLTRB(7, 6, 7, 4),
              child: Row(
                children: <Widget>[
                  _pill(
                    key: 'add',
                    icon: Icons.add,
                    label: 'Agregar canciones',
                    onTap: actions.onAddSongs,
                  ),
                  _pill(
                    key: 'inbox',
                    icon: Icons.auto_awesome,
                    label: n > 0 ? 'Nuevas ($n)' : 'Nuevas',
                    onTap: actions.onOpenInbox,
                    accent: n > 0,
                  ),
                  _pill(
                    key: 'nav-genres',
                    icon: Icons.library_music,
                    label: 'Géneros',
                    on: !model.foldersTab,
                    onTap: () => actions.onOpenTab(kDjTabGenres),
                  ),
                  _pill(
                    key: 'nav-folders',
                    icon: Icons.folder_open,
                    label: 'Carpetas',
                    on: model.foldersTab,
                    onTap: () => actions.onOpenTab(kDjTabFolders),
                  ),
                ],
              ),
            ),
          ),
          SizedBox(
            height: _titleH,
            child: _QueueTitle(
              prefix: prefix,
              total: model.total,
              query: model.query,
              onQuery: actions.onQuery,
            ),
          ),
          Expanded(
            child: model.rows.isEmpty
                ? Center(
                    key: _k('queue-list'),
                    child: Padding(
                      padding: const EdgeInsets.all(12),
                      child: Text(
                        model.emptyText,
                        textAlign: TextAlign.center,
                        style: const TextStyle(
                          color: Colors.white38,
                          fontSize: 12,
                        ),
                      ),
                    ),
                  )
                : ListView.builder(
                    key: _k('queue-list'),
                    itemCount: model.rows.length,
                    itemBuilder: (BuildContext _, int i) =>
                        _row(i, model.rows[i]),
                  ),
          ),
          Container(
            height: _barH,
            decoration: const BoxDecoration(
              color: Color(0xFF14171C),
              border: Border(top: BorderSide(color: GatoMixTheme.borderSubtle)),
            ),
            child: Row(
              children: <Widget>[
                _BarButton(
                  key: _k('bar-stations'),
                  icon: Icons.auto_awesome,
                  label: 'Estaciones',
                  onTap: actions.onOpenStations,
                ),
                _BarButton(
                  key: _k('bar-clear'),
                  icon: Icons.delete_sweep,
                  label: 'Borrar cola',
                  onTap: model.clearEnabled ? actions.onClear : null,
                ),
                _BarButton(
                  key: _k('bar-reset'),
                  icon: Icons.restart_alt,
                  label: 'Reiniciar cola',
                  onTap: model.resetEnabled ? actions.onReset : null,
                ),
                _BarButton(
                  key: _k('bar-save'),
                  icon: Icons.save,
                  label: 'Guardar lista',
                  onTap: model.saveEnabled ? actions.onSave : null,
                ),
                _BarButton(
                  key: _k('bar-open'),
                  icon: Icons.folder_open,
                  label: 'Abrir lista',
                  onTap: actions.onOpen,
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }

  // ---- armado ----

  Widget _landscape(double width) {
    // Gabriel t771u: la cola toma menos ancho; lo que suena es protagonista.
    final double queueW = (width * 0.36).clamp(280.0, 400.0);
    return Column(
      children: <Widget>[
        _header(withTabs: true),
        Expanded(
          child: Row(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: <Widget>[
              Expanded(
                child: Column(
                  children: <Widget>[
                    ?slots.underTabs,
                    Expanded(
                      child: Padding(
                        padding: const EdgeInsets.fromLTRB(14, 8, 14, 10),
                        child: LayoutBuilder(
                          builder: (BuildContext context, BoxConstraints c) {
                            final double side = math.min(
                              c.maxHeight,
                              math.min(c.maxWidth * 0.56, 380),
                            );
                            final bool compact = c.maxHeight < 230;
                            // Gabriel 2026-12-15: con Letras, la letra amplia
                            // ocupa el lugar de la portada y el titulo; debajo
                            // quedan la cancion en pequeno, el progreso y los
                            // controles.
                            if (slots.lyrics != null) {
                              return Column(
                                crossAxisAlignment: CrossAxisAlignment.stretch,
                                children: <Widget>[
                                  Expanded(
                                    child: KeyedSubtree(
                                      key: _k('lyrics'),
                                      child: slots.lyrics!,
                                    ),
                                  ),
                                  const SizedBox(height: 4),
                                  _info(compact: true, small: true),
                                ],
                              );
                            }
                            return Row(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: <Widget>[
                                if (side >= 96) ...<Widget>[
                                  _coverBox(side),
                                  const SizedBox(width: 16),
                                ],
                                Expanded(
                                  child: SingleChildScrollView(
                                    child: _info(
                                      compact: compact,
                                      lyricsAbove: true,
                                      big: true,
                                    ),
                                  ),
                                ),
                              ],
                            );
                          },
                        ),
                      ),
                    ),
                  ],
                ),
              ),
              SizedBox(width: queueW, child: _queuePanel(wide: true)),
            ],
          ),
        ),
      ],
    );
  }

  Widget _portrait() {
    return Column(
      children: <Widget>[
        _header(withTabs: false),
        SizedBox(
          height: 38,
          child: Center(
            child: FittedBox(fit: BoxFit.scaleDown, child: slots.modeTabs),
          ),
        ),
        ?slots.underTabs,
        Expanded(
          child: LayoutBuilder(
            builder: (BuildContext context, BoxConstraints c) {
              // Estimacion solo para elegir la portada grande o la miniatura;
              // con la grande, el alto real del reproductor lo mide
              // [_DjPortraitLayout] (DIF-52: la cola conserva 4 filas).
              const double infoH = 226;
              final double side = (c.maxHeight - infoH - _queueMin - 26).clamp(
                0.0,
                math.min(c.maxWidth - 40, 320.0),
              );
              if (side >= 96) {
                return CustomMultiChildLayout(
                  delegate: _DjPortraitLayout(
                    maxSide: math.min(c.maxWidth - 40, 320.0),
                  ),
                  children: <Widget>[
                    LayoutId(
                      id: _PortraitSlot.cover,
                      child: SizedBox(
                        key: _k('cover'),
                        child: slots.lyrics == null
                            ? slots.cover
                            : Align(
                                alignment: Alignment.topCenter,
                                child: SizedBox(
                                  key: _k('lyrics'),
                                  child: _lyricsBox(),
                                ),
                              ),
                      ),
                    ),
                    LayoutId(
                      id: _PortraitSlot.info,
                      child: _info(compact: false),
                    ),
                    LayoutId(
                      id: _PortraitSlot.queue,
                      child: _queuePanel(wide: false),
                    ),
                  ],
                );
              }
              return Column(
                children: <Widget>[
                  Padding(
                    padding: const EdgeInsets.fromLTRB(20, 4, 20, 0),
                    child: Column(
                      mainAxisSize: MainAxisSize.min,
                      children: <Widget>[
                        // Sin lugar para la portada grande: miniatura
                        // junto al titulo y la letra (si esta) encima.
                        if (slots.lyrics != null) ...<Widget>[
                          SizedBox(
                            key: _k('lyrics'),
                            height: 92,
                            child: Align(
                              alignment: Alignment.topCenter,
                              child: _lyricsBox(),
                            ),
                          ),
                          const SizedBox(height: 6),
                        ],
                        _infoSmall(),
                      ],
                    ),
                  ),
                  const SizedBox(height: 10),
                  Expanded(child: _queuePanel(wide: false)),
                ],
              );
            },
          ),
        ),
      ],
    );
  }
}

enum _PortraitSlot { cover, info, queue }

/// DIF-52: telefono vertical con portada grande. Mide el bloque real del
/// reproductor (titulo de 1 o 2 lineas, BPM, progreso, controles) y le da
/// a la portada solo lo que sobra despues de dejar la cola con 4 filas.
class _DjPortraitLayout extends MultiChildLayoutDelegate {
  _DjPortraitLayout({required this.maxSide});

  final double maxSide;

  static const double _pad = 20;
  static const double _top = 4;
  static const double _coverGap = 12;
  static const double _queueGap = 10;

  @override
  void performLayout(Size size) {
    final double w = math.max(0.0, size.width - 2 * _pad);
    final Size info = layoutChild(
      _PortraitSlot.info,
      BoxConstraints(minWidth: w, maxWidth: w, maxHeight: size.height),
    );
    double side =
        size.height - _top - _coverGap - info.height - _queueGap - _queueMin;
    side = side.clamp(0.0, math.min(w, maxSide));
    if (side < 96) side = 0;
    layoutChild(_PortraitSlot.cover, BoxConstraints.tight(Size(side, side)));
    double y = _top;
    positionChild(_PortraitSlot.cover, Offset((size.width - side) / 2, y));
    if (side > 0) y += side + _coverGap;
    positionChild(_PortraitSlot.info, Offset(_pad, y));
    y += info.height + _queueGap;
    final double qh = math.max(0.0, size.height - y);
    layoutChild(
      _PortraitSlot.queue,
      BoxConstraints.tight(Size(size.width, qh)),
    );
    positionChild(_PortraitSlot.queue, Offset(0, y));
  }

  @override
  bool shouldRelayout(_DjPortraitLayout old) => old.maxSide != maxSide;
}

/// "Cola (N)" con la lupa del buscador de siempre (liveDjQueueSearch).
class _QueueTitle extends StatefulWidget {
  const _QueueTitle({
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
  State<_QueueTitle> createState() => _QueueTitleState();
}

class _QueueTitleState extends State<_QueueTitle> {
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
    return Padding(
      padding: const EdgeInsets.fromLTRB(12, 0, 4, 0),
      child: Row(
        children: <Widget>[
          const Icon(Icons.queue_music_rounded, color: _fire, size: 18),
          const SizedBox(width: 8),
          Expanded(
            child: _open
                ? TextField(
                    controller: _c,
                    autofocus: true,
                    onChanged: widget.onQuery,
                    style: const TextStyle(color: Colors.white, fontSize: 13),
                    decoration: const InputDecoration(
                      isDense: true,
                      hintText: 'Buscar en la cola',
                      hintStyle: TextStyle(color: Colors.white38, fontSize: 13),
                      border: InputBorder.none,
                    ),
                  )
                : Text(
                    'Cola (${widget.total})',
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: const TextStyle(
                      color: Colors.white,
                      fontSize: 14,
                      fontWeight: FontWeight.bold,
                    ),
                  ),
          ),
          IconButton(
            key: Key('${widget.prefix}-search'),
            tooltip: _open ? 'Cerrar búsqueda' : 'Buscar en la cola',
            padding: EdgeInsets.zero,
            constraints: const BoxConstraints.tightFor(width: 32, height: 32),
            icon: Icon(
              _open ? Icons.close : Icons.search,
              size: 18,
              color: GatoMixTheme.textMain,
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
    );
  }
}

/// Barra de progreso con arrastre (seek) y la linea del punto de mezcla.
class _DjProgress extends StatefulWidget {
  const _DjProgress({
    required this.prefix,
    required this.model,
    required this.onSeek,
  });

  final String prefix;
  final DjPhoneModel model;
  final ValueChanged<Duration> onSeek;

  @override
  State<_DjProgress> createState() => _DjProgressState();
}

class _DjProgressState extends State<_DjProgress> {
  double? _drag;

  String _clock(Duration d) {
    final Duration v = d.isNegative ? Duration.zero : d;
    return '${v.inMinutes.toString().padLeft(2, '0')}:'
        '${(v.inSeconds % 60).toString().padLeft(2, '0')}';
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
          height: 24,
          child: SliderTheme(
            data: SliderTheme.of(context).copyWith(
              trackHeight: 5,
              activeTrackColor: _fire,
              inactiveTrackColor: Colors.white12,
              thumbColor: Colors.white,
              overlayShape: SliderComponentShape.noOverlay,
              thumbShape: const RoundSliderThumbShape(enabledThumbRadius: 8),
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
              style: const TextStyle(color: _muted, fontSize: 11),
            ),
            const Spacer(),
            Text(
              '-${_clock(dur - Duration(milliseconds: value.round()))}',
              style: const TextStyle(color: _muted, fontSize: 11),
            ),
          ],
        ),
      ],
    );
  }
}

/// Boton de la barra de la cola: icono con su texto debajo. Sin accion se
/// dibuja gris (deshabilitado).
class _BarButton extends StatelessWidget {
  const _BarButton({
    super.key,
    required this.icon,
    required this.label,
    required this.onTap,
  });

  final IconData icon;
  final String label;
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) {
    final Color c = onTap == null ? Colors.white24 : GatoMixTheme.textMain;
    return Expanded(
      child: InkWell(
        onTap: onTap,
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 3),
          child: Column(
            mainAxisAlignment: MainAxisAlignment.center,
            children: <Widget>[
              Icon(icon, size: 20, color: c),
              const SizedBox(height: 3),
              FittedBox(
                fit: BoxFit.scaleDown,
                child: Text(
                  label,
                  maxLines: 1,
                  style: TextStyle(color: c, fontSize: 11),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

/// Gabriel 2026-12-10: caja de la letra en el telefono con boton de pantalla
/// completa (y volver). La letra misma (rueda) no cambia.
/// DIF-88: icono de la cabecera del telefono con su nombre debajo (44 dp).
class DjHeaderIcon extends StatelessWidget {
  const DjHeaderIcon({
    super.key,
    required this.icon,
    required this.label,
    required this.tooltip,
    required this.onTap,
    this.color = _fire,
  });

  final IconData icon;
  final String label;
  final String tooltip;
  final VoidCallback? onTap;
  final Color color;

  @override
  Widget build(BuildContext context) {
    return Tooltip(
      message: tooltip,
      child: InkWell(
        borderRadius: BorderRadius.circular(10),
        onTap: onTap,
        child: ConstrainedBox(
          constraints: const BoxConstraints(minWidth: 44, minHeight: 44),
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 4, vertical: 2),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              mainAxisAlignment: MainAxisAlignment.center,
              children: <Widget>[
                Icon(icon, size: 22, color: color),
                Text(
                  label,
                  maxLines: 1,
                  textScaler: TextScaler.noScaling,
                  style: TextStyle(
                    color: color,
                    fontSize: 10,
                    fontWeight: FontWeight.bold,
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

class _DjLyricsBox extends StatelessWidget {
  const _DjLyricsBox({
    required this.prefix,
    required this.lyrics,
    required this.full,
  });

  final String prefix;
  final Widget lyrics;
  final Widget full;

  void _open(BuildContext context) {
    Navigator.of(context).push(
      PageRouteBuilder<void>(
        opaque: true,
        pageBuilder:
            (BuildContext ctx, Animation<double> _, Animation<double> _) =>
                Scaffold(
                  key: Key('$prefix-lyrics-fullscreen'),
                  backgroundColor: GatoMixTheme.bgDark,
                  body: SafeArea(
                    child: Stack(
                      children: <Widget>[
                        Positioned.fill(
                          child: Padding(
                            padding: const EdgeInsets.fromLTRB(16, 52, 16, 16),
                            child: full,
                          ),
                        ),
                        Positioned(
                          top: 4,
                          right: 4,
                          child: IconButton(
                            key: Key('$prefix-lyrics-close'),
                            tooltip: 'Volver',
                            iconSize: 30,
                            onPressed: () => Navigator.of(ctx).pop(),
                            icon: const Icon(
                              Icons.fullscreen_exit_rounded,
                              color: Colors.white,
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

  @override
  Widget build(BuildContext context) {
    return Stack(
      children: <Widget>[
        lyrics,
        Positioned(
          top: 0,
          right: 0,
          child: IconButton(
            key: Key('$prefix-lyrics-full'),
            tooltip: 'Letra en pantalla completa',
            visualDensity: VisualDensity.compact,
            onPressed: () => _open(context),
            icon: const Icon(Icons.fullscreen_rounded, color: Colors.white70),
          ),
        ),
      ],
    );
  }
}
