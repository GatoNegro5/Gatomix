import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:gatomix/core/audio/cue_preview.dart';
import 'package:gatomix/core/livedj_next.dart' show liveDjSidePaths;
import 'package:gatomix/core/platform/platform_registry.dart';
import 'package:gatomix/providers/dj_ui_provider.dart';
import 'package:gatomix/providers/livedj_provider.dart';
import 'package:gatomix/providers/theme_provider.dart';
import 'package:gatomix/ui/widgets/approx_lyric_icon.dart';
import 'package:gatomix/ui/workspaces/dj_mode_bar.dart' show djLyricsReady;
import 'package:gatomix/ui/workspaces/livedj_bpm_badge.dart';
import 'package:gatomix/ui/workspaces/livedj_layout.dart'
    show liveDjNowNextPaths;
import 'package:gatomix/ui/workspaces/livedj_spotify_panel.dart'
    show spotifyStationBadge, spotifyTrackLabels;
import 'package:gatomix/ui/workspaces/livedj_workspace.dart'
    show liveDjQueueSearchProvider;

import '../../modes/automix/ui/automix_desktop_view.dart';
import '../../modes/fiesta/ui/fiesta_desktop_view.dart';
import '../../modes/radio/ui/radio_desktop_view.dart';
import '../../modes/radio/ui/radio_lyrics_view.dart';
import '../logic/dj_text.dart';
import 'dj_ambient_background.dart' show djAmbientSlot;
import 'dj_cover.dart';
import 'dj_desktop_screen.dart';
import 'dj_options_menu.dart';
import 'dj_phone_ports.dart';
import 'dj_phone_screen.dart';

/// Identidad de cada modo en escritorio: nombre, frase corta y color.
class DjDesktopIdentity {
  const DjDesktopIdentity(this.name, this.tagline, this.accent);

  final String name;
  final String tagline;
  final Color accent;
}

const Map<DjMode, DjDesktopIdentity> kDjDesktopIdentity =
    <DjMode, DjDesktopIdentity>{
      DjMode.automix: DjDesktopIdentity(
        'Automix',
        'Tu música, sin pausas',
        GatoMixTheme.syncActive,
      ),
      DjMode.radio: DjDesktopIdentity(
        'Radio',
        'Descubre y sigue',
        Color(0xFFB388FF),
      ),
      DjMode.fiesta: DjDesktopIdentity(
        'Fiesta',
        'Para bailar',
        GatoMixTheme.fire,
      ),
    };

/// Panel de estaciones abierto u oculto (escritorio). Abierto por defecto.
final djDesktopLibraryOpenProvider = StateProvider<bool>((ref) => true);

/// DIF-86: pantalla Dj de escritorio (Windows y macOS). Lee el estado que ya
/// existe y llama solo acciones existentes; no escribe la cola ni toca el
/// motor. [library] es el panel de estaciones de la izquierda.
class DjDesktopHost extends ConsumerWidget {
  const DjDesktopHost({super.key, required this.ports, required this.library});

  final DjPhoneHostPorts ports;
  final Widget library;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final DjMode mode = ref.watch(djUiProvider.select((DjUiState u) => u.mode));
    final DjDesktopIdentity id = kDjDesktopIdentity[mode]!;
    final LiveDjState s = ref.watch(liveDjProvider);
    final LiveDjNotifier dj = ref.read(liveDjProvider.notifier);
    final bool lyricsOn = ref.watch(
      djUiProvider.select((DjUiState u) => u.lyrics),
    );
    final String query = ref.watch(liveDjQueueSearchProvider);
    final bool libraryOpen = ref.watch(djDesktopLibraryOpenProvider);

    final List<String> shown = liveDjSidePaths(
      radioOn: s.radioOn,
      queuePaths: <String>[for (final File f in s.queue) f.path],
      radioUpcoming: s.radioUpcoming,
    );
    final String q = query.trim().toLowerCase();
    DjPhoneRow rowOf(int i) {
      final ({String title, String artist}) l = spotifyTrackLabels(shown[i]);
      return DjPhoneRow(
        index: i,
        path: shown[i],
        title: l.title,
        artist: l.artist,
        isNew: ports.isNew(shown[i]),
      );
    }

    final List<DjPhoneRow> rows = <DjPhoneRow>[
      for (int i = 0; i < shown.length; i++)
        if (q.isEmpty ||
            shown[i]
                .replaceAll('\\', '/')
                .split('/')
                .last
                .toLowerCase()
                .contains(q))
          rowOf(i),
    ];

    final String? path =
        s.currentTrackPath ?? (s.queue.isNotEmpty ? s.queue.first.path : null);
    final ({String title, String artist}) now = spotifyTrackLabels(path);
    final ({String? now, String? next}) bpmPair = liveDjNowNextPaths(
      current: s.currentTrackPath,
      queue: <String>[
        if (s.radioOn) ...s.radioUpcoming,
        for (final File f in s.queue) f.path,
      ],
    );
    final String station = djTitleCase(spotifyStationBadge(ports.stationKey));

    final DjPhoneModel model = DjPhoneModel(
      title: now.title,
      artist: now.artist,
      chipLabel: '${id.name} · ${id.tagline}  ·  $station',
      position: s.position,
      duration: s.duration,
      mixOutMs: s.customMixOutMs,
      isPlaying: s.isPlaying,
      canToggle: s.currentTrackPath != null || s.queue.isNotEmpty,
      canSkip: s.queue.isNotEmpty,
      shuffle: s.mixStrategy == LiveDjMixStrategy.random,
      rows: rows,
      total: shown.length,
      emptyText: s.radioOn
          ? 'Eligiendo canciones…'
          : 'La cola está vacía\nElige una estación o carpeta a la izquierda.',
      query: query,
      foldersTab: ports.listenTab == kDjTabFolders,
      pendingNew: ports.pendingNew,
      clearEnabled: !s.radioOn && s.queue.isNotEmpty,
      resetEnabled: dj.activePersistentListKey != null,
      saveEnabled: s.queue.isNotEmpty,
    );

    final DjPhoneActions actions = DjPhoneActions(
      onTogglePlay: dj.togglePlayPause,
      onSkip: () => dj.forceNext(),
      onShuffle: dj.toggleMixStrategy,
      onSeek: (Duration d) => dj.seek(d),
      onPlayRow: s.radioOn ? null : (int i) => dj.playTrackFromQueue(i),
      onRemoveRow: s.radioOn ? null : (String p) => dj.removeTrack(p),
      onClear: dj.clearQueue,
      onReset: () => ports.runReset(dj.restartActivePersistentList),
      onSave: () => dj.savePlaylist(),
      onOpen: () => dj.loadPlaylist(),
      onOpenTab: (String tab) => ports.onOpenTab(tab),
      onOpenStations: ports.onOpenStations,
      onOpenInbox: ports.onOpenInbox,
      onAddSongs: ports.onAddSongs,
      onQuery: (String v) =>
          ref.read(liveDjQueueSearchProvider.notifier).state = v,
    );

    String? nextLabel;
    if (shown.isNotEmpty) {
      final ({String title, String artist}) n = spotifyTrackLabels(shown.first);
      nextLabel = n.artist.isEmpty ? n.title : '${n.title} · ${n.artist}';
    }
    final bool lyrics = lyricsOn && djLyricsReady(ref);
    final DjDesktopSlots slots = DjDesktopSlots(
      modeTabs: DjModeTabs(
        accentOf: (DjMode m) => kDjDesktopIdentity[m]!.accent,
      ),
      leading: IconButton(
        key: const Key('dj-library-toggle'),
        tooltip: libraryOpen ? 'Ocultar estaciones' : 'Mostrar estaciones',
        onPressed: () => ref.read(djDesktopLibraryOpenProvider.notifier).state =
            !libraryOpen,
        icon: Icon(
          libraryOpen
              ? Icons.keyboard_double_arrow_left_rounded
              : Icons.library_music_outlined,
          color: Colors.white70,
        ),
      ),
      internetButton: mode == DjMode.radio
          ? const DjDesktopInternetButton()
          : null,
      lyricsButton: const DjDesktopLyricsButton(),
      menu: const DjOptionsMenu(),
      cover: DjCover(artist: now.artist),
      nowBpm: LiveDjNowNextBpm(now: bpmPair.now, next: bpmPair.next),
      rowBpm: (String p) => LiveDjBpmBadge(path: p),
      rowLyric: (String p) => ApproxLyricIcon(path: p),
      rowNewActions: ports.newActions,
      rowExtra: (String p) => CuePreviewNotifier.supported
          ? _CueButton(path: p)
          : const SizedBox.shrink(),
      lyrics: lyrics ? djDesktopLyricsFor(mode) : null,
      nextLabel: nextLabel,
      ambient: djAmbientSlot(
        ref,
        prefix: mode.name,
        artist: now.artist,
        path: path,
      ),
    );

    // Cada modo arma su pantalla en su propia carpeta (misma base).
    final Widget screen = switch (mode) {
      DjMode.automix => AutomixDesktopView(
        model: model,
        actions: actions,
        slots: slots,
        accent: id.accent,
      ),
      DjMode.radio => RadioDesktopView(
        model: model,
        actions: actions,
        slots: slots,
        accent: id.accent,
      ),
      DjMode.fiesta => FiestaDesktopView(
        model: model,
        actions: actions,
        slots: slots,
        accent: id.accent,
      ),
    };

    return LayoutBuilder(
      builder: (BuildContext context, BoxConstraints c) {
        // Ventana angosta: el panel de estaciones no cabe junto al
        // reproductor; queda oculto.
        final bool showLibrary = libraryOpen && c.maxWidth >= 760;
        return Row(
          children: <Widget>[
            if (showLibrary) ...<Widget>[
              // Gabriel t771u: panel de estaciones mas angosto y discreto.
              SizedBox(width: 280, child: library),
              const VerticalDivider(width: 1, color: Colors.white10),
            ],
            Expanded(child: screen),
          ],
        );
      },
    );
  }
}

/// Pre-escucha por audifono (solo Windows), como en la cola de siempre.
class _CueButton extends ConsumerWidget {
  const _CueButton({required this.path});

  final String path;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final CueState cue = ref.watch(cuePreviewProvider);
    return IconButton(
      tooltip: cue.available
          ? 'Pre-escucha (solo audífono)'
          : 'Conecta un audífono para pre-escuchar',
      onPressed: cue.available
          ? () => ref.read(cuePreviewProvider.notifier).toggle(path)
          : null,
      icon: Icon(
        cue.playingPath == path ? Icons.stop : Icons.headphones_rounded,
        size: 20,
        color: cue.available ? Colors.redAccent : Colors.white24,
      ),
    );
  }
}

/// LYRICS-UI-1 / 2026-12-23: Radio, Automix y Fiesta en escritorio usan el
/// visor de altura variable para evitar solape/recorte al envolver lineas.
/// La rueda TheaterLyricsView (Mix con Letra) queda intacta.
@visibleForTesting
Widget djDesktopLyricsFor(DjMode mode) => const RadioLyricsView(fill: true);

/// Plataforma de escritorio para la pantalla nueva (Windows, macOS, Linux).
bool djIsDesktopOs() {
  final TargetOs os = PlatformRegistry.os;
  return os == TargetOs.windows || os == TargetOs.macos || os == TargetOs.linux;
}
