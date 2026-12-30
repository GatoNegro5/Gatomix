import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:gatomix/core/fiesta_pro/fiesta_pro_core.dart' show FiestaCabinFx;
import 'package:gatomix/core/fiesta_pro/fiesta_pro_summary.dart';
import 'package:gatomix/core/livedj_next.dart' show liveDjSidePaths;
import 'package:gatomix/providers/dj_ui_provider.dart';
import 'package:gatomix/providers/livedj_provider.dart';
import 'package:gatomix/providers/theme_provider.dart';
import 'package:gatomix/ui/widgets/approx_lyric_icon.dart';
import 'package:gatomix/ui/workspaces/dj_mode_bar.dart';
import 'package:gatomix/ui/workspaces/livedj_bpm_badge.dart';
import 'package:gatomix/ui/workspaces/livedj_layout.dart'
    show liveDjNowNextPaths;
import 'package:gatomix/ui/workspaces/livedj_spotify_panel.dart'
    show spotifyStationBadge, spotifyTrackLabels;
import 'package:gatomix/ui/workspaces/livedj_workspace.dart'
    show liveDjQueueSearchProvider;

import '../../../shared/logic/dj_text.dart';
import '../../../shared/ui/dj_ambient_background.dart' show djAmbientSlot;
import '../../../shared/ui/dj_cover.dart';
import '../../../shared/ui/dj_phone_ports.dart';
import '../../../shared/ui/dj_options_menu.dart';
import '../../../shared/ui/dj_landscape_lyrics.dart';
import '../../../shared/ui/dj_phone_screen.dart';
import 'fiesta_theme_picker.dart';

/// DIF-52: pantalla Dj en modo Fiesta en el telefono, con el diseno de la
/// Radio nueva: reproductor a la izquierda y la cola con sus botones a la
/// derecha. Lee el estado que ya existe y llama solo a acciones que ya
/// existen (las mismas de la cola de siempre); no escribe la cola por su
/// cuenta ni toca el motor.
class FiestaModeView extends ConsumerWidget {
  const FiestaModeView({super.key, required this.ports, this.themes});

  final DjPhoneHostPorts ports;

  /// DIF-79: temas de un toque (null = sin fila de temas).
  final FiestaThemePorts? themes;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final LiveDjState s = ref.watch(liveDjProvider);
    final LiveDjNotifier dj = ref.read(liveDjProvider.notifier);
    final bool lyricsOn = ref.watch(
      djUiProvider.select((DjUiState u) => u.lyrics),
    );
    final bool menuOpen = ref.watch(mobileNavOpenProvider);
    // Gabriel 2026-12-14 (t772u): en el telefono vertical no salen las letras
    // (ni el boton Letras); quedan para el horizontal y el escritorio.
    final bool portraitPhone =
        MediaQuery.orientationOf(context) == Orientation.portrait;
    final String query = ref.watch(liveDjQueueSearchProvider);
    final FiestaProActiveSummary? proSummary = ref.watch(
      fiestaProSummaryProvider,
    );

    // La misma lista que dibuja la cola de siempre.
    final List<String> shown = liveDjSidePaths(
      radioOn: s.radioOn,
      queuePaths: <String>[for (final File f in s.queue) f.path],
      radioUpcoming: s.radioUpcoming,
    );
    final List<DjPhoneRow> rows = <DjPhoneRow>[
      for (final int i in djQueueMatches(shown, query))
        () {
          final ({String title, String artist}) l = spotifyTrackLabels(
            shown[i],
          );
          return DjPhoneRow(
            index: i,
            path: shown[i],
            title: l.title,
            artist: l.artist,
            isNew: ports.isNew(shown[i]),
          );
        }(),
    ];

    final String? path =
        s.currentTrackPath ?? (s.queue.isNotEmpty ? s.queue.first.path : null);
    final ({String title, String artist}) now = spotifyTrackLabels(path);
    // BPM de la que suena y de la siguiente (badge de consola, 3.2.45).
    final ({String? now, String? next}) bpmPair = liveDjNowNextPaths(
      current: s.currentTrackPath,
      queue: <String>[
        if (s.radioOn) ...s.radioUpcoming,
        for (final File f in s.queue) f.path,
      ],
    );

    final DjPhoneModel model = DjPhoneModel(
      title: now.title,
      artist: now.artist,
      chipLabel:
          'Fiesta · ${djTitleCase(spotifyStationBadge(ports.stationKey))}',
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
          : 'Cola vacía\nElige una estación o agrega canciones.',
      query: query,
      foldersTab: ports.listenTab == kDjTabFolders,
      pendingNew: ports.pendingNew,
      // Mismas reglas que la barra de la cola de siempre.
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
      onReset: () => ports.runReset(
        themes?.onRestartList ?? dj.restartActivePersistentList,
      ),
      onSave: () => dj.savePlaylist(),
      onOpen: () => dj.loadPlaylist(),
      onOpenTab: (String tab) => ports.onOpenTab(tab),
      onOpenStations: ports.onOpenStations,
      onOpenInbox: ports.onOpenInbox,
      onAddSongs: ports.onAddSongs,
      onQuery: (String q) =>
          ref.read(liveDjQueueSearchProvider.notifier).state = q,
    );

    final DjPhoneSlots slots = DjPhoneSlots(
      menuButton: GatoMixMobileModeBar(
        title: 'Dj',
        accent: GatoMixTheme.syncActive,
        open: menuOpen,
        expand: false,
        onTap: () => ref.read(mobileNavOpenProvider.notifier).state = !menuOpen,
      ),
      modeTabs: const DjModeBar(compact: true),
      headerActions: <Widget>[
        // DIF-88: con su nombre (antes un disco naranja sin rotulo).
        DjHeaderIcon(
          key: const Key('fiesta-disc'),
          icon: Icons.album,
          label: 'Disco',
          tooltip: 'Vista disco',
          onTap: ports.onDiscView,
        ),
        if (!portraitPhone) const DjLyricsButton(compact: true),
        const SizedBox(width: 4),
        const DjOptionsMenu(compact: true),
      ],
      cover: DjCover(artist: now.artist),
      ambient: djAmbientSlot(
        ref,
        prefix: 'fiesta',
        artist: now.artist,
        path: path,
      ),
      nowBpm: LiveDjNowNextBpm(
        now: bpmPair.now,
        next: bpmPair.next,
        compact: true,
      ),
      rowBpm: (String p) => LiveDjBpmBadge(path: p),
      rowLyric: (String p) => ApproxLyricIcon(path: p),
      rowNewActions: ports.newActions,
      lyrics: !portraitPhone && lyricsOn && djLyricsReady(ref)
          ? const DjLandscapeLyrics(prefix: 'fiesta')
          : null,
      lyricsFull: !portraitPhone && lyricsOn && djLyricsReady(ref)
          ? const DjLyricsPanel(fill: true)
          : null,
      // DIF-79 (t697u): temas de un toque (cuadros sin musica, fila fija
      // sonando, boton Lenta) y el filtro bailable de siempre.
      underTabs: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: <Widget>[
          if (themes != null) FiestaThemeHost(ports: themes!),
          if (proSummary != null) _FiestaProMobileStrip(summary: proSummary),
          // DIF-86: la fila Auto | Manual | Todas y Revisar sale de la
          // vista; vive en el menu de tres puntos (Auto por defecto).
        ],
      ),
    );

    return DjPhoneScreen(
      prefix: 'fiesta',
      model: model,
      actions: actions,
      slots: slots,
    );
  }
}

class _FiestaProMobileStrip extends StatelessWidget {
  const _FiestaProMobileStrip({required this.summary});

  final FiestaProActiveSummary summary;

  @override
  Widget build(BuildContext context) {
    final FiestaCabinFx? fx = summary.suggestedFx;
    return Padding(
      key: const Key('fiesta-pro-summary'),
      padding: const EdgeInsets.fromLTRB(12, 4, 12, 2),
      child: Row(
        children: <Widget>[
          const Icon(
            Icons.local_fire_department,
            size: 14,
            color: GatoMixTheme.fire,
          ),
          const SizedBox(width: 5),
          Expanded(
            child: Text(
              '${summary.blockName} · ${summary.progressLabel}',
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: const TextStyle(
                color: Colors.white70,
                fontSize: 12,
                fontWeight: FontWeight.w600,
              ),
            ),
          ),
          if (fx != null)
            Container(
              key: const Key('fiesta-pro-fx-chip'),
              padding: const EdgeInsets.symmetric(horizontal: 7, vertical: 2),
              decoration: BoxDecoration(
                color: GatoMixTheme.fire.withValues(alpha: 0.16),
                borderRadius: BorderRadius.circular(10),
                border: Border.all(
                  color: GatoMixTheme.fire.withValues(alpha: 0.45),
                ),
              ),
              child: Text(
                'FX: ${FiestaProActiveSummary.fxLabel(fx)}',
                style: const TextStyle(
                  color: GatoMixTheme.fire,
                  fontSize: 11,
                  fontWeight: FontWeight.w600,
                ),
              ),
            ),
        ],
      ),
    );
  }
}
