import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../../providers/dj_ui_provider.dart';
import '../../../../providers/livedj_provider.dart';
import '../../../../providers/theme_provider.dart';
import '../../../../ui/workspaces/livedj_dj_sheet.dart'
    show showLiveDjModeDjSheet;
import '../../../../ui/workspaces/livedj_workspace.dart'
    show liveDjClearQueueByUser, liveDjPlaylistViewProvider, liveDjRestartList;

/// Lo que el menu necesita de FUERA del modulo Dj (filtro bailable de
/// Fiesta, dialogo Revisar Fiesta, bandeja de nuevas). Lo arma la pantalla
/// Dj (livedj_workspace.dart), que ya importa esos modulos.
class DjMenuPorts {
  const DjMenuPorts({
    required this.danceIndex,
    required this.danceLabels,
    required this.setDance,
    required this.openReview,
    required this.openInbox,
    this.internetOn = true,
    this.setInternet,
  });

  /// 0 Auto, 1 Manual, 2 Todas.
  final int danceIndex;
  final List<String> danceLabels;
  final ValueChanged<int> setDance;
  final void Function(BuildContext context) openReview;
  final void Function(BuildContext context) openInbox;
  final bool internetOn;
  final Future<void> Function(bool on)? setInternet;
}

/// Puertos del menu; los fija la pantalla Dj al arrancar.
DjMenuPorts Function(WidgetRef ref)? djMenuPortsBuilder;

/// DIF-86 (Gabriel 2026-12-10): lo secundario de la pantalla Dj vive en UN
/// menu de tres puntos (como el menu de Spotify): Modo DJ, vista disco,
/// listas, y en Fiesta el filtro bailable y Revisar Fiesta (opcional).
class DjOptionsMenu extends ConsumerWidget {
  const DjOptionsMenu({super.key, this.compact = false});

  final bool compact;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final DjMode mode = ref.watch(djUiProvider.select((DjUiState s) => s.mode));
    final LiveDjState s = ref.watch(liveDjProvider);
    final DjMenuPorts ports = djMenuPortsBuilder!(ref);
    final int dance = ports.danceIndex;
    final bool canReset =
        ref.read(liveDjProvider.notifier).activePersistentListKey != null;
    final bool fiesta = mode == DjMode.fiesta;

    PopupMenuItem<String> item(
      String value,
      IconData icon,
      String label, {
      String? sub,
      bool checked = false,
      bool enabled = true,
    }) {
      return PopupMenuItem<String>(
        key: Key('dj-menu-$value'),
        value: value,
        enabled: enabled,
        height: sub == null ? 44 : 56,
        child: Row(
          children: <Widget>[
            Icon(icon, size: 20, color: Colors.white70),
            const SizedBox(width: 12),
            Expanded(
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.start,
                children: <Widget>[
                  Text(
                    label,
                    style: const TextStyle(color: Colors.white, fontSize: 14),
                  ),
                  if (sub != null)
                    Text(
                      sub,
                      style: const TextStyle(
                        color: Colors.white54,
                        fontSize: 12,
                      ),
                    ),
                ],
              ),
            ),
            if (checked)
              const Icon(Icons.check_rounded, size: 18, color: Colors.white),
          ],
        ),
      );
    }

    const PopupMenuDivider divider = PopupMenuDivider(height: 8);

    return PopupMenuButton<String>(
      key: const Key('dj-options-menu'),
      tooltip: 'Opciones',
      color: const Color(0xFF1E2228),
      position: PopupMenuPosition.under,
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
      icon: const Icon(Icons.more_vert_rounded, color: Colors.white, size: 24),
      onSelected: (String v) {
        final LiveDjNotifier dj = ref.read(liveDjProvider.notifier);
        switch (v) {
          case 'modo-dj':
            showLiveDjModeDjSheet(context);
          case 'disco':
            ref.read(liveDjPlaylistViewProvider.notifier).state = true;
          case 'nuevas':
            ports.openInbox(context);
          case 'dance-0':
            ports.setDance(0);
          case 'dance-1':
            ports.setDance(1);
          case 'dance-2':
            ports.setDance(2);
          case 'revisar':
            ports.openReview(context);
          case 'guardar':
            dj.savePlaylist();
          case 'abrir':
            dj.loadPlaylist();
          case 'reiniciar':
            liveDjRestartList(ref);
          case 'borrar':
            liveDjClearQueueByUser(ref);
        }
      },
      itemBuilder: (BuildContext _) => <PopupMenuEntry<String>>[
        item(
          'modo-dj',
          Icons.tune_rounded,
          'Modo DJ',
          sub: 'Tipo de mezcla, fondo animado',
        ),
        item('disco', Icons.album_outlined, 'Vista disco'),
        item(
          'nuevas',
          Icons.auto_awesome_outlined,
          'Canciones nuevas (opcional)',
          sub: 'Revisar lo que trajo Descubre',
        ),
        if (fiesta) ...<PopupMenuEntry<String>>[
          divider,
          for (int i = 0; i < ports.danceLabels.length; i++)
            item(
              'dance-$i',
              Icons.nightlife_rounded,
              'Fiesta: ${ports.danceLabels[i]}',
              checked: i == dance,
            ),
          item(
            'revisar',
            Icons.fact_check_outlined,
            'Revisar Fiesta (opcional)',
            sub: 'No hace falta: en Auto la fiesta suena sola',
          ),
        ],
        divider,
        item(
          'guardar',
          Icons.bookmark_border_rounded,
          'Guardar lista',
          enabled: s.queue.isNotEmpty,
        ),
        item('abrir', Icons.folder_open_rounded, 'Abrir lista'),
        if (canReset)
          item('reiniciar', Icons.restart_alt_rounded, 'Reiniciar lista'),
        item(
          'borrar',
          Icons.delete_sweep_outlined,
          'Borrar cola',
          enabled: !s.radioOn && s.queue.isNotEmpty,
        ),
      ],
    );
  }
}

/// DIF-86: pestanas de modo como texto con subrayado (entrada simple para
/// elegir Automix, Radio o Fiesta). Mismas claves que el segmentado.
class DjModeTabs extends ConsumerWidget {
  const DjModeTabs({super.key, required this.accentOf});

  final Color Function(DjMode mode) accentOf;

  static const Map<DjMode, String> _labels = <DjMode, String>{
    DjMode.automix: 'Automix',
    DjMode.radio: 'Radio',
    DjMode.fiesta: 'Fiesta',
  };

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final DjMode mode = ref.watch(djUiProvider.select((DjUiState s) => s.mode));
    return Row(
      key: const Key('dj-mode-bar'),
      mainAxisSize: MainAxisSize.min,
      children: <Widget>[
        for (final DjMode m in DjMode.values)
          InkWell(
            key: Key('dj-mode-${m.name}'),
            borderRadius: BorderRadius.circular(8),
            onTap: () => ref.read(djUiProvider.notifier).setMode(m),
            child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 8),
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: <Widget>[
                  Text(
                    _labels[m]!,
                    style: TextStyle(
                      color: m == mode ? Colors.white : Colors.white54,
                      fontSize: 16,
                      fontWeight: m == mode ? FontWeight.w700 : FontWeight.w500,
                    ),
                  ),
                  const SizedBox(height: 5),
                  AnimatedContainer(
                    duration: const Duration(milliseconds: 180),
                    height: 3,
                    width: m == mode ? 28 : 0,
                    decoration: BoxDecoration(
                      color: accentOf(m),
                      borderRadius: BorderRadius.circular(2),
                    ),
                  ),
                ],
              ),
            ),
          ),
      ],
    );
  }
}

/// DIF-86: boton Letras discreto (icono + nombre), misma clave de siempre.
class DjDesktopLyricsButton extends ConsumerWidget {
  const DjDesktopLyricsButton({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final bool on = ref.watch(djUiProvider.select((DjUiState s) => s.lyrics));
    return TextButton.icon(
      key: const Key('dj-lyrics-toggle'),
      onPressed: () => ref.read(djUiProvider.notifier).toggleLyrics(),
      icon: Icon(
        Icons.lyrics_outlined,
        size: 20,
        color: on ? GatoMixTheme.syncActive : Colors.white70,
      ),
      label: Text(
        'Letras',
        style: TextStyle(
          color: on ? GatoMixTheme.syncActive : Colors.white70,
          fontSize: 14,
          fontWeight: FontWeight.w600,
        ),
      ),
    );
  }
}

/// Boton Internet junto a Letras en modo Radio (escritorio): activa o apaga
/// la descarga de musica nueva de la Red del mismo genero (vibeHub.radioInternet).
class DjDesktopInternetButton extends ConsumerWidget {
  const DjDesktopInternetButton({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final DjMenuPorts? ports = djMenuPortsBuilder?.call(ref);
    final bool on = ports?.internetOn ?? true;
    return Tooltip(
      message: on
          ? 'Nuevas de Internet: encendido (baja música nueva de la Red del mismo género)'
          : 'Nuevas de Internet: apagado (solo tu biblioteca local)',
      child: TextButton.icon(
        key: const Key('radio-internet-toggle'),
        onPressed: ports?.setInternet == null
            ? null
            : () => ports!.setInternet!(!on),
        icon: Icon(
          on ? Icons.public : Icons.public_off,
          key: Key(on ? 'radio-internet-on' : 'radio-internet-off'),
          size: 20,
          color: on ? GatoMixTheme.syncActive : Colors.white54,
        ),
        label: Text(
          'Internet',
          style: TextStyle(
            color: on ? GatoMixTheme.syncActive : Colors.white54,
            fontSize: 14,
            fontWeight: FontWeight.w600,
          ),
        ),
      ),
    );
  }
}
