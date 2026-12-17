import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:gatomix/core/platform/platform_registry.dart';
import 'package:gatomix/providers/theme_provider.dart';

import 'package:gatomix/ui/workspaces/livedj_mix_marker.dart';
import '../logic/radio_up_next.dart';
import 'radio_host_ports.dart';

/// Una fila de "A continuacion" ya resuelta (titulo, artista, origen).
class RadioRow {
  const RadioRow({
    required this.index,
    required this.path,
    required this.title,
    required this.artist,
    required this.internet,
  });

  final int index;
  final String path;
  final String title;
  final String artist;
  final bool internet;
}

/// Datos que dibuja [RadioScreen] (todo sale de providers que ya existen;
/// los arma `RadioModeView`).
class RadioScreenModel {
  const RadioScreenModel({
    required this.title,
    required this.artist,
    required this.genre,
    required this.position,
    required this.duration,
    required this.mixOutMs,
    required this.isPlaying,
    required this.canToggle,
    required this.canSkip,
    required this.shuffle,
    required this.next,
    required this.rows,
    required this.summary,
    required this.foldersTab,
    required this.pendingNew,
    required this.internetOn,
    required this.clearEnabled,
    required this.resetEnabled,
    required this.saveEnabled,
  });

  final String title;
  final String artist;
  final String genre;
  final Duration position;
  final Duration duration;
  final int mixOutMs;
  final bool isPlaying;
  final bool canToggle;
  final bool canSkip;
  final bool shuffle;

  /// Bloque Sigue (null = la Radio aun elige).
  final RadioRow? next;
  final List<RadioRow> rows;
  final String summary;
  final bool foldersTab;
  final int pendingNew;
  final bool internetOn;
  final bool clearEnabled;
  final bool resetEnabled;
  final bool saveEnabled;
}

/// Acciones de la vista (todas llaman a funciones que ya existen).
class RadioScreenActions {
  const RadioScreenActions({
    required this.onTogglePlay,
    required this.onSkip,
    required this.onShuffle,
    required this.onSeek,
    required this.onPlayRow,
    required this.onClear,
    required this.onReset,
    required this.onSave,
    required this.onOpen,
    required this.onOpenTab,
    required this.onOpenStations,
    required this.onOpenInbox,
    required this.onInternet,
    required this.onAddSongs,
    required this.onDiscView,
    this.onSimilarStation,
  });

  final VoidCallback onTogglePlay;
  final VoidCallback onSkip;
  final VoidCallback onShuffle;
  final ValueChanged<Duration> onSeek;

  /// null = las filas no se tocan (Radio encendida, igual que antes).
  final ValueChanged<int>? onPlayRow;
  final VoidCallback onClear;
  final VoidCallback onReset;
  final VoidCallback onSave;
  final VoidCallback onOpen;
  final ValueChanged<String> onOpenTab;
  final VoidCallback onOpenStations;
  final VoidCallback onOpenInbox;
  final ValueChanged<bool> onInternet;
  final VoidCallback onAddSongs;
  final VoidCallback onDiscView;

  /// Similitud C7: estacion desde la cancion que suena (null = sin opcion).
  final VoidCallback? onSimilarStation;
}

/// Piezas de la pantalla Dj que se reusan tal cual (menu ☰, segmentado de
/// modos, Letras, Modo DJ, portada, BPM, letra).
class RadioScreenSlots {
  const RadioScreenSlots({
    required this.menuButton,
    required this.modeTabs,
    required this.headerActions,
    required this.cover,
    required this.nowBpm,
    required this.rowBpm,
    this.lyrics,
    this.ambient,
    this.trackActions,
  });

  final Widget menuButton;
  final Widget modeTabs;
  final List<Widget> headerActions;
  final Widget cover;
  final Widget nowBpm;
  final Widget Function(String path) rowBpm;

  /// Letra de la que suena (boton Letras): ocupa el lugar de la portada.
  final Widget? lyrics;

  /// DIF-91: fondo ambiente detras de toda la pantalla (null = apagado).
  final Widget? ambient;

  /// PENDIENTE-1B: Aceptar / Eliminar si la que suena es DESCUBRE pendiente
  /// (lo arma LiveDjRadioHost). null = no aplica y ocupa 0 dp.
  final Widget? trackActions;
}

const Color _fire = GatoMixTheme.fire;
const Color _muted = GatoMixTheme.textMuted;
const double _headerH = 50;
const double _nextH = 64;
const double _rowH = 52;
const double _barH = 54;

/// DIF-49: pantalla Dj en modo Radio en el telefono (propuesta aprobada).
/// Horizontal: reproductor a la izquierda y la cola en la columna derecha
/// completa. Vertical: la cola debajo. Sin FittedBox global: nada se encoge.
class RadioScreen extends StatelessWidget {
  const RadioScreen({
    super.key,
    required this.model,
    required this.actions,
    required this.slots,
  });

  final RadioScreenModel model;
  final RadioScreenActions actions;
  final RadioScreenSlots slots;

  @override
  Widget build(BuildContext context) {
    final Widget body = LayoutBuilder(
      builder: (BuildContext context, BoxConstraints c) {
        final bool wide = c.maxWidth > c.maxHeight;
        return wide ? _landscape(context, c.maxWidth) : _portrait(context);
      },
    );
    final Widget? ambient = slots.ambient;
    return ColoredBox(
      key: const Key('radio-screen'),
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
    key: const Key('radio-logo'),
    height: 30,
    fit: BoxFit.contain,
    errorBuilder: (BuildContext _, Object _, StackTrace? _) => const Text(
      'GatoMix',
      style: TextStyle(color: _fire, fontWeight: FontWeight.bold),
    ),
  );

  Widget _more() {
    final int n = model.pendingNew;
    return PopupMenuButton<String>(
      key: const Key('radio-more'),
      tooltip: 'Más opciones de la Radio',
      color: GatoMixTheme.surfaceHover,
      constraints: const BoxConstraints(minWidth: 300, maxWidth: 380),
      icon: Stack(
        clipBehavior: Clip.none,
        children: <Widget>[
          const Icon(Icons.more_vert, color: GatoMixTheme.textMain),
          if (n > 0)
            Positioned(
              right: -6,
              top: -4,
              child: Container(
                padding: const EdgeInsets.symmetric(horizontal: 4),
                decoration: BoxDecoration(
                  color: _fire,
                  borderRadius: BorderRadius.circular(7),
                ),
                child: Text(
                  '$n',
                  style: const TextStyle(
                    color: Colors.white,
                    fontSize: 9,
                    fontWeight: FontWeight.bold,
                  ),
                ),
              ),
            ),
        ],
      ),
      onSelected: (String v) {
        switch (v) {
          case 'inbox':
            actions.onOpenInbox();
          case 'internet':
            actions.onInternet(!model.internetOn);
          case 'add':
            actions.onAddSongs();
          case 'disc':
            actions.onDiscView();
          case 'similar':
            actions.onSimilarStation?.call();
        }
      },
      itemBuilder: (BuildContext _) => <PopupMenuEntry<String>>[
        _item(
          'inbox',
          Icons.inbox,
          'Canciones nuevas por revisar ($n)',
          'Bajadas de internet que esperan tu OK',
          accent: true,
        ),
        _item(
          'internet',
          Icons.cloud,
          'Sumar canciones nuevas de internet',
          model.internetOn
              ? 'Encendido: tu música + nuevas del género'
              : 'Apagado: solo suena tu música',
          trailing: IgnorePointer(
            child: Switch(
              value: model.internetOn,
              activeThumbColor: _fire,
              onChanged: (bool _) {},
            ),
          ),
        ),
        _item(
          'add',
          Icons.add,
          'Agregar canciones',
          'Busca y suma canciones a mano',
        ),
        _item(
          'disc',
          Icons.album,
          'Vista disco',
          'La canción a pantalla completa',
        ),
        if (actions.onSimilarStation != null)
          _item(
            'similar',
            Icons.auto_awesome,
            'Estación desde esta canción',
            'Canciones que suenan parecido a la que está sonando',
          ),
      ],
    );
  }

  PopupMenuItem<String> _item(
    String value,
    IconData icon,
    String title,
    String sub, {
    bool accent = false,
    Widget? trailing,
  }) {
    return PopupMenuItem<String>(
      value: value,
      child: Row(
        children: <Widget>[
          Icon(icon, size: 20, color: accent ? _fire : GatoMixTheme.textMain),
          const SizedBox(width: 12),
          Expanded(
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: <Widget>[
                Text(
                  title,
                  maxLines: 2,
                  style: const TextStyle(fontSize: 13, color: Colors.white),
                ),
                Text(
                  sub,
                  maxLines: 2,
                  style: const TextStyle(fontSize: 10, color: _muted),
                ),
              ],
            ),
          ),
          ?trailing,
        ],
      ),
    );
  }

  /// 3.2.58 (Gabriel 2026-12-09): icono grande 'Nuevas de Internet' solo en
  /// Radio. Reusa model.internetOn / actions.onInternet (DIF-44, el mismo del
  /// menu ⋮ y el que se guarda en el estado del hub).
  Widget _internetToggle() {
    final bool on = model.internetOn;
    return Tooltip(
      message: on
          ? 'Nuevas de Internet: encendido'
          : 'Nuevas de Internet: apagado',
      child: InkWell(
        key: const Key('radio-internet-toggle'),
        borderRadius: BorderRadius.circular(10),
        onTap: () => actions.onInternet(!on),
        child: Container(
          constraints: const BoxConstraints(minWidth: 52, minHeight: 40),
          padding: const EdgeInsets.symmetric(horizontal: 4),
          decoration: BoxDecoration(
            color: on ? _fire.withValues(alpha: 0.18) : Colors.transparent,
            border: Border.all(color: on ? _fire : Colors.white24),
            borderRadius: BorderRadius.circular(10),
          ),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            mainAxisAlignment: MainAxisAlignment.center,
            children: <Widget>[
              Icon(
                on ? Icons.public : Icons.public_off,
                key: Key(on ? 'radio-internet-on' : 'radio-internet-off'),
                size: 24,
                color: on ? _fire : Colors.white38,
              ),
              Text(
                'Nuevas',
                maxLines: 1,
                overflow: TextOverflow.clip,
                style: TextStyle(
                  color: on ? _fire : Colors.white38,
                  fontSize: 9,
                  fontWeight: FontWeight.bold,
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }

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
          _internetToggle(),
          ...slots.headerActions,
          _more(),
        ],
      ),
    );
  }

  // ---- reproductor ----

  Widget _genreChip() {
    return InkWell(
      key: const Key('radio-genre-chip'),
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
            const Icon(Icons.radio, size: 14, color: _fire),
            const SizedBox(width: 5),
            Flexible(
              child: Text(
                'Radio · ${model.genre}',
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

  Widget _info({
    required bool compact,
    bool big = false,
    bool small = false,
    bool hideChip = false,
    bool tight = false,
  }) {
    return Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.start,
      children: <Widget>[
        if (!hideChip) ...<Widget>[
          _genreChip(),
          SizedBox(height: compact ? 6 : 10),
        ],
        if (hideChip)
          Row(
            children: <Widget>[
              _genreChip(),
              const SizedBox(width: 10),
              Expanded(
                child: Text(
                  model.title,
                  key: const Key('radio-title'),
                  maxLines: compact ? 1 : 2,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(
                    color: Colors.white,
                    fontSize: small ? 15 : (compact ? 16 : (big ? 28 : 19)),
                    fontWeight: FontWeight.bold,
                    height: 1.2,
                  ),
                ),
              ),
            ],
          )
        else
          Text(
            model.title,
            key: const Key('radio-title'),
            maxLines: compact ? 1 : 2,
            overflow: TextOverflow.ellipsis,
            style: TextStyle(
              color: Colors.white,
              fontSize: small ? 15 : (compact ? 16 : (big ? 28 : 19)),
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
        SizedBox(height: compact ? 6 : 12),
        if (!tight) _RadioProgress(model: model, onSeek: actions.onSeek),
        Row(
          mainAxisAlignment: MainAxisAlignment.spaceBetween,
          children: <Widget>[
            if (tight) ...<Widget>[
              Expanded(
                child: _RadioProgress(model: model, onSeek: actions.onSeek),
              ),
              const SizedBox(width: 8),
            ],
            IconButton(
              key: const Key('radio-shuffle'),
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
              key: const Key('radio-play'),
              iconSize: compact ? 46 : 56,
              padding: EdgeInsets.zero,
              onPressed: model.canToggle ? actions.onTogglePlay : null,
              icon: Icon(
                model.isPlaying
                    ? Icons.pause_circle_filled_rounded
                    : Icons.play_circle_fill_rounded,
                color: Colors.white.withValues(
                  alpha: model.canToggle ? 1 : 0.3,
                ),
              ),
            ),
            IconButton(
              key: const Key('radio-skip'),
              tooltip: 'Siguiente',
              onPressed: model.canSkip ? actions.onSkip : null,
              icon: Icon(
                Icons.skip_next_rounded,
                size: 30,
                color: model.canSkip ? Colors.white : Colors.white24,
              ),
            ),
          ],
        ),
      ],
    );
  }

  Widget _coverBox(double side) {
    return SizedBox(
      key: const Key('radio-cover'),
      width: side,
      height: side,
      child: slots.lyrics == null
          ? slots.cover
          : Align(alignment: Alignment.topCenter, child: slots.lyrics),
    );
  }

  Widget _nextCard() {
    final RadioRow? n = model.next;
    return Container(
      key: const Key('radio-next'),
      height: _nextH,
      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 3),
      decoration: BoxDecoration(
        color: GatoMixTheme.bgPanel,
        border: Border.all(color: GatoMixTheme.borderSubtle),
        borderRadius: BorderRadius.circular(10),
      ),
      child: Row(
        children: <Widget>[
          _Thumb(seed: n?.artist ?? '', side: 42),
          const SizedBox(width: 10),
          // DIF-88: con letra grande del sistema (x1.3) las 3 lineas no
          // cabian en los 64 dp (desborde de 13 px).
          Expanded(
            child: MediaQuery.withClampedTextScaling(
              maxScaleFactor: 1.1,
              child: Column(
                mainAxisAlignment: MainAxisAlignment.center,
                crossAxisAlignment: CrossAxisAlignment.start,
                children: <Widget>[
                  Text(
                    radioNextLabel(
                      mixOutMs: model.mixOutMs,
                      positionMs: model.position.inMilliseconds,
                    ),
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: const TextStyle(
                      color: _fire,
                      fontSize: 10,
                      fontWeight: FontWeight.bold,
                      letterSpacing: 1.2,
                    ),
                  ),
                  Text(
                    n?.title ?? 'La Radio está eligiendo la siguiente…',
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: const TextStyle(
                      color: Colors.white,
                      fontSize: 13,
                      fontWeight: FontWeight.bold,
                    ),
                  ),
                  if (n != null && n.artist.isNotEmpty)
                    Text(
                      n.artist,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: const TextStyle(color: _muted, fontSize: 11),
                    ),
                ],
              ),
            ),
          ),
          if (n != null) slots.rowBpm(n.path),
          IconButton(
            tooltip: 'Saltar a la siguiente',
            onPressed: model.canSkip ? actions.onSkip : null,
            icon: const Icon(Icons.skip_next_rounded, color: _muted),
          ),
        ],
      ),
    );
  }

  // ---- cola ----

  Widget _navButton(String key, String tab, IconData icon, String label) {
    final bool on = (tab == kRadioTabFolders) == model.foldersTab;
    final Color col = on ? _fire : GatoMixTheme.textMain;
    return Expanded(
      child: InkWell(
        key: Key(key),
        borderRadius: BorderRadius.circular(16),
        onTap: () => actions.onOpenTab(tab),
        child: Container(
          height: 34,
          decoration: BoxDecoration(
            color: on ? _fire.withValues(alpha: 0.12) : Colors.transparent,
            border: Border.all(color: on ? _fire : GatoMixTheme.borderSubtle),
            borderRadius: BorderRadius.circular(16),
          ),
          child: Center(
            child: FittedBox(
              fit: BoxFit.scaleDown,
              child: Row(
                mainAxisSize: MainAxisSize.min,
                children: <Widget>[
                  Icon(icon, size: 18, color: col),
                  const SizedBox(width: 6),
                  Text(
                    label,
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
    );
  }

  Widget _row(int i, RadioRow r) {
    return InkWell(
      key: Key('radio-queue-row-$i'),
      onTap: actions.onPlayRow == null
          ? null
          : () => actions.onPlayRow!(r.index),
      child: Container(
        height: _rowH,
        padding: const EdgeInsets.symmetric(horizontal: 12),
        decoration: const BoxDecoration(
          border: Border(bottom: BorderSide(color: Color(0x0DFFFFFF))),
        ),
        child: Row(
          children: <Widget>[
            SizedBox(
              width: 22,
              child: Text(
                '${i + 2}',
                textAlign: TextAlign.right,
                style: const TextStyle(color: Colors.white38, fontSize: 11),
              ),
            ),
            const SizedBox(width: 8),
            _Thumb(seed: r.artist.isEmpty ? r.title : r.artist, side: 38),
            const SizedBox(width: 10),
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
                ],
              ),
            ),
            if (r.internet)
              Container(
                margin: const EdgeInsets.only(left: 6),
                padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 1),
                decoration: BoxDecoration(
                  border: Border.all(color: GatoMixTheme.techCyan),
                  borderRadius: BorderRadius.circular(8),
                ),
                child: const Text(
                  'Nueva de internet',
                  style: TextStyle(color: GatoMixTheme.techCyan, fontSize: 10),
                ),
              ),
            const SizedBox(width: 6),
            slots.rowBpm(r.path),
          ],
        ),
      ),
    );
  }

  Widget _queuePanel({required bool wide}) {
    return Container(
      key: const Key('radio-queue-panel'),
      decoration: BoxDecoration(
        color: GatoMixTheme.bgPanel,
        border: wide
            ? const Border(left: BorderSide(color: GatoMixTheme.borderSubtle))
            : const Border(top: BorderSide(color: GatoMixTheme.borderSubtle)),
      ),
      child: Column(
        children: <Widget>[
          Padding(
            padding: const EdgeInsets.fromLTRB(10, 8, 10, 2),
            child: Row(
              children: <Widget>[
                _navButton(
                  'radio-nav-genres',
                  kRadioTabGenres,
                  Icons.library_music,
                  'Géneros',
                ),
                const SizedBox(width: 8),
                _navButton(
                  'radio-nav-folders',
                  kRadioTabFolders,
                  Icons.folder_open,
                  'Carpetas',
                ),
              ],
            ),
          ),
          Padding(
            padding: const EdgeInsets.fromLTRB(12, 8, 12, 4),
            child: Row(
              crossAxisAlignment: CrossAxisAlignment.baseline,
              textBaseline: TextBaseline.alphabetic,
              children: <Widget>[
                const Text(
                  'A continuación',
                  style: TextStyle(
                    color: Colors.white,
                    fontSize: 14,
                    fontWeight: FontWeight.bold,
                  ),
                ),
                const SizedBox(width: 8),
                Expanded(
                  child: Text(
                    model.summary,
                    key: const Key('radio-queue-summary'),
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: const TextStyle(color: _muted, fontSize: 11),
                  ),
                ),
              ],
            ),
          ),
          Expanded(
            child: model.rows.isEmpty
                ? Center(
                    key: const Key('radio-queue-list'),
                    child: Text(
                      model.next == null
                          ? 'La Radio está eligiendo canciones…'
                          : 'Después de «Sigue» no hay más por ahora',
                      textAlign: TextAlign.center,
                      style: const TextStyle(
                        color: Colors.white38,
                        fontSize: 12,
                      ),
                    ),
                  )
                : ListView.builder(
                    key: const Key('radio-queue-list'),
                    itemExtent: _rowH,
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
                  key: const Key('radio-bar-clear'),
                  icon: Icons.delete_sweep,
                  label: 'Borrar cola',
                  onTap: model.clearEnabled ? actions.onClear : null,
                ),
                _BarButton(
                  key: const Key('radio-bar-reset'),
                  icon: Icons.restart_alt,
                  label: 'Reiniciar cola',
                  onTap: model.resetEnabled ? actions.onReset : null,
                ),
                _BarButton(
                  key: const Key('radio-bar-save'),
                  icon: Icons.save,
                  label: 'Guardar lista',
                  onTap: model.saveEnabled ? actions.onSave : null,
                ),
                _BarButton(
                  key: const Key('radio-bar-open'),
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

  Widget _landscape(BuildContext context, double width) {
    // Gabriel t771u: la cola toma menos ancho.
    final double queueW = (width * 0.36).clamp(280.0, 400.0);
    return Column(
      children: <Widget>[
        _header(withTabs: true),
        Expanded(
          child: Row(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: <Widget>[
              Expanded(
                // PENDIENTE-1B: con DESCUBRE pendiente, Aceptar / Eliminar
                // debajo de los controles y Sigue (sin atarse a
                // reservaBajoPause, que es solo de la letra). El panel de
                // arriba cede ese alto solo. Sin botones: 0 dp.
                child: slots.trackActions == null
                    ? _landscapePane()
                    : Column(
                        children: <Widget>[
                          Expanded(child: _landscapePane()),
                          Padding(
                            padding: const EdgeInsets.only(bottom: 4),
                            child: KeyedSubtree(
                              key: const Key('radio-track-actions'),
                              child: slots.trackActions!,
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

  Widget _landscapePane() {
    return Padding(
                  padding:
                      (slots.lyrics != null &&
                          PlatformRegistry.os == TargetOs.android)
                      ? const EdgeInsets.fromLTRB(14, 2, 14, 2)
                      : const EdgeInsets.fromLTRB(14, 8, 14, 10),
                  child: LayoutBuilder(
                    builder: (BuildContext context, BoxConstraints c) {
                      const double gap = 10;
                      final double rowH = math.max(
                        0,
                        c.maxHeight - _nextH - gap,
                      );
                      final double side = math.min(
                        rowH,
                        math.min(c.maxWidth * 0.56, 380),
                      );
                      final bool compact = rowH < 230;
                      // Gabriel 2026-12-15: con Letras, la letra amplia ocupa
                      // el lugar de la portada y el titulo; debajo quedan la
                      // cancion en pequeno, el progreso y los controles.
                      final bool lyricsWide = slots.lyrics != null;
                      // Gabriel pt811u: debajo de Pause iran 2 botones
                      // (Aceptar/Eliminar, ~40 dp). Solo si sobra alto sin
                      // encoger la letra (pantallas de ~412 dp de alto).
                      double reservaBajoPause(double h) => h >= 340 ? 40 : 0;
                      return Column(
                        children: <Widget>[
                          SizedBox(
                            height:
                                (lyricsWide &&
                                    PlatformRegistry.os == TargetOs.android)
                                ? c.maxHeight - reservaBajoPause(c.maxHeight)
                                : rowH,
                            child: lyricsWide
                                ? Column(
                                    crossAxisAlignment:
                                        CrossAxisAlignment.stretch,
                                    children: <Widget>[
                                      Expanded(
                                        child: KeyedSubtree(
                                          key: const Key('radio-lyrics'),
                                          child: slots.lyrics!,
                                        ),
                                      ),
                                      SizedBox(
                                        height:
                                            PlatformRegistry.os ==
                                                TargetOs.android
                                            ? 0
                                            : 4,
                                      ),
                                      // DIF-94 (Gabriel 2026-12-16, Android
                                      // horizontal): la letra salia diminuta
                                      // porque el chip de genero encima del
                                      // titulo le quitaba alto. Solo en
                                      // Android el chip va al lado del titulo
                                      // y la letra gana ese alto.
                                      if (PlatformRegistry.os ==
                                          TargetOs.android)
                                        Row(
                                          crossAxisAlignment:
                                              CrossAxisAlignment.center,
                                          children: <Widget>[
                                            Expanded(
                                              child: _info(
                                                compact: true,
                                                small: true,
                                                hideChip: true,
                                                tight: true,
                                              ),
                                            ),
                                            const SizedBox(width: 10),
                                            SizedBox(
                                              width: (c.maxWidth * 0.34).clamp(
                                                170.0,
                                                240.0,
                                              ),
                                              child: _nextCard(),
                                            ),
                                          ],
                                        )
                                      else
                                        _info(compact: true, small: true),
                                    ],
                                  )
                                : Row(
                                    crossAxisAlignment:
                                        CrossAxisAlignment.start,
                                    children: <Widget>[
                                      if (side >= 96) ...<Widget>[
                                        _coverBox(side),
                                        const SizedBox(width: 16),
                                      ],
                                      Expanded(
                                        child: SingleChildScrollView(
                                          child: _info(
                                            compact: compact,
                                            big: true,
                                          ),
                                        ),
                                      ),
                                    ],
                                  ),
                          ),
                          if (lyricsWide &&
                              PlatformRegistry.os == TargetOs.android &&
                              reservaBajoPause(c.maxHeight) > 0)
                            SizedBox(height: reservaBajoPause(c.maxHeight)),
                          if (!(lyricsWide &&
                              PlatformRegistry.os ==
                                  TargetOs.android)) ...<Widget>[
                            const SizedBox(height: gap),
                            _nextCard(),
                          ],
                        ],
                      );
                    },
                  ),
    );
  }

  Widget _portrait(BuildContext context) {
    return Column(
      children: <Widget>[
        _header(withTabs: false),
        SizedBox(
          height: 38,
          child: Center(
            child: FittedBox(fit: BoxFit.scaleDown, child: slots.modeTabs),
          ),
        ),
        Expanded(
          child: LayoutBuilder(
            builder: (BuildContext context, BoxConstraints c) {
              // Alto de titulo + controles, Sigue y lo minimo de la cola
              // (botones, cabecera, barra y 3 filas): la portada toma el resto.
              const double infoH = 226;
              const double queueMin = 44 + 30 + _barH + 3 * _rowH;
              // PENDIENTE-1B: fila Aceptar / Eliminar (~40 dp) solo si hay
              // botones; la portada cede ese alto y la cola conserva 3 filas.
              final double actionsH = slots.trackActions == null ? 0 : 40;
              final double side =
                  (c.maxHeight - infoH - _nextH - queueMin - 40 - actionsH)
                      .clamp(0.0, math.min(c.maxWidth - 40, 320.0));
              return Column(
                children: <Widget>[
                  Padding(
                    padding: const EdgeInsets.fromLTRB(20, 4, 20, 0),
                    child: Column(
                      mainAxisSize: MainAxisSize.min,
                      children: <Widget>[
                        if (side >= 96) ...<Widget>[
                          Center(child: _coverBox(side)),
                          const SizedBox(height: 12),
                        ],
                        _info(compact: false),
                        const SizedBox(height: 8),
                        _nextCard(),
                      ],
                    ),
                  ),
                  if (slots.trackActions != null)
                    KeyedSubtree(
                      key: const Key('radio-track-actions'),
                      child: slots.trackActions!,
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

/// Barra de progreso con arrastre (seek) y la linea del punto de mezcla.
class _RadioProgress extends StatefulWidget {
  const _RadioProgress({required this.model, required this.onSeek});

  final RadioScreenModel model;
  final ValueChanged<Duration> onSeek;

  @override
  State<_RadioProgress> createState() => _RadioProgressState();
}

class _RadioProgressState extends State<_RadioProgress> {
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
          key: const Key('radio-progress'),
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
          padding: const EdgeInsets.symmetric(horizontal: 4),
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

/// Miniatura de respaldo (hoy no hay caratula por cancion): iniciales sobre
/// un degradado estable por artista.
class _Thumb extends StatelessWidget {
  const _Thumb({required this.seed, required this.side});

  final String seed;
  final double side;

  static const List<List<Color>> _grads = <List<Color>>[
    <Color>[Color(0xFF2B5876), Color(0xFF4E4376)],
    <Color>[Color(0xFFC94B4B), Color(0xFF4B134F)],
    <Color>[Color(0xFF0F2027), Color(0xFF2C5364)],
    <Color>[Color(0xFF614385), Color(0xFF516395)],
    <Color>[Color(0xFF232526), Color(0xFF606C88)],
    <Color>[Color(0xFFFF512F), Color(0xFFDD2476)],
  ];

  @override
  Widget build(BuildContext context) {
    final String s = seed.trim();
    final String ini = s.isEmpty
        ? ''
        : s
              .split(RegExp(r'\s+'))
              .where((String w) => w.isNotEmpty)
              .take(2)
              .map((String w) => w.characters.first.toUpperCase())
              .join();
    final List<Color> g = _grads[s.hashCode.abs() % _grads.length];
    return Container(
      width: side,
      height: side,
      alignment: Alignment.center,
      decoration: BoxDecoration(
        borderRadius: BorderRadius.circular(6),
        gradient: LinearGradient(
          begin: Alignment.topLeft,
          end: Alignment.bottomRight,
          colors: g,
        ),
      ),
      child: ini.isEmpty
          ? Icon(Icons.music_note, size: side * 0.45, color: Colors.white54)
          : Text(
              ini,
              style: TextStyle(
                color: Colors.white.withValues(alpha: 0.85),
                fontWeight: FontWeight.bold,
                fontSize: side * 0.34,
              ),
            ),
    );
  }
}
