import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:gatomix/core/livedj_next.dart' show liveDjSidePaths;
import 'package:gatomix/providers/dj_ui_provider.dart';
import 'package:gatomix/providers/livedj_provider.dart';
import 'package:gatomix/providers/theme_provider.dart';
import 'package:gatomix/ui/workspaces/dj_mode_bar.dart';
import 'package:gatomix/ui/workspaces/livedj_bpm_badge.dart';
import 'package:gatomix/ui/workspaces/livedj_spotify_panel.dart'
    show spotifyStationBadge;

import '../../../shared/ui/dj_ambient_background.dart' show djAmbientSlot;
import '../../../shared/ui/dj_desktop_host.dart'
    show RadioLabelsOf, radioTrackLabelsFor;
import '../../../shared/ui/dj_options_menu.dart';
import '../../../shared/ui/dj_landscape_lyrics.dart';
import '../logic/radio_up_next.dart';
import 'radio_cover.dart';
import 'radio_host_ports.dart';
import 'radio_screen.dart';

/// DIF-49: pantalla Dj en modo Radio en el telefono. Lee el estado que ya
/// existe (liveDjProvider, djUiProvider) y llama solo a acciones que ya
/// existen; no escribe la cola ni toca el motor.
class RadioModeView extends ConsumerWidget {
  const RadioModeView({super.key, required this.ports});

  final RadioHostPorts ports;

  RadioRow _row(RadioUpItem it, RadioLabelsOf labelsOf) {
    final ({String title, String artist}) l = labelsOf(it.path);
    return RadioRow(
      index: it.index,
      path: it.path,
      title: l.title,
      artist: l.artist,
      internet: ports.isInternet(it.path),
    );
  }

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

    final List<String> queuePaths = <String>[
      for (final File f in s.queue) f.path,
    ];
    // Lo que viene: con la Radio encendida es su plan (radioUpcoming), la
    // misma fuente que la cola de siempre.
    final List<String> upcoming = liveDjSidePaths(
      radioOn: s.radioOn,
      queuePaths: queuePaths,
      radioUpcoming: s.radioUpcoming,
    );
    final RadioUpNext up = radioUpNext(
      current: s.currentTrackPath,
      upcoming: upcoming,
    );
    final String? path =
        s.currentTrackPath ?? (s.queue.isNotEmpty ? s.queue.first.path : null);
    // #11C1: tags ID3 reales; mientras cargan o si faltan, el nombre.
    final RadioLabelsOf labelsOf = radioTrackLabelsFor(ref, <String?>[
      path,
      ...upcoming,
    ]);
    final List<RadioRow> rows = <RadioRow>[
      for (final RadioUpItem it in up.after) _row(it, labelsOf),
    ];
    final RadioRow? next = up.next == null ? null : _row(up.next!, labelsOf);
    final int internet =
        rows.where((RadioRow r) => r.internet).length +
        ((next?.internet ?? false) ? 1 : 0);

    final ({String title, String artist}) now = labelsOf(path);
    final bool resetOn = dj.activePersistentListKey != null;

    final RadioScreenModel model = RadioScreenModel(
      title: now.title,
      artist: now.artist,
      genre: radioGenreTitle(spotifyStationBadge(ports.stationKey)),
      position: s.position,
      duration: s.duration,
      mixOutMs: s.customMixOutMs,
      isPlaying: s.isPlaying,
      canToggle: s.currentTrackPath != null || s.queue.isNotEmpty,
      canSkip: s.queue.isNotEmpty || s.radioOn,
      shuffle: s.mixStrategy == LiveDjMixStrategy.random,
      next: next,
      rows: rows,
      summary: radioQueueSummary(
        total: up.total,
        internet: internet,
        genre: ports.stationKey == null
            ? null
            : radioGenreTitle(spotifyStationBadge(ports.stationKey)),
      ),
      foldersTab: ports.listenTab == kRadioTabFolders,
      pendingNew: ports.pendingNew,
      internetOn: ports.internetOn,
      // Igual que la barra de siempre: con la Radio encendida no se borra.
      clearEnabled: !s.radioOn && s.queue.isNotEmpty,
      resetEnabled: resetOn,
      // PENDIENTE OK (PROBLEMAS.md): savePlaylist guarda `queue`, no el plan
      // de la Radio; cambiarlo toca liveDjProvider (veto).
      saveEnabled: s.queue.isNotEmpty,
    );

    // Similitud C7: estacion desde la cancion que suena.
    final Future<String> Function(String)? goSimilar = ports.onSimilarStation;
    final String? seedNow = s.currentTrackPath;

    final RadioScreenActions actions = RadioScreenActions(
      onTogglePlay: dj.togglePlayPause,
      onSkip: () => dj.forceNext(),
      onShuffle: dj.toggleMixStrategy,
      onSeek: (Duration d) => dj.seek(d),
      onPlayRow: s.radioOn ? null : (int i) => dj.playTrackFromQueue(i),
      onClear: dj.clearQueue,
      onReset: () => ports.runReset(dj.restartActivePersistentList),
      onSave: () => dj.savePlaylist(),
      onOpen: () => dj.loadPlaylist(),
      onOpenTab: (String tab) => ports.onOpenTab(tab),
      onOpenStations: ports.onOpenStations,
      onOpenInbox: ports.onOpenInbox,
      onInternet: ports.onInternet,
      onAddSongs: ports.onAddSongs,
      onDiscView: ports.onDiscView,
      onSimilarStation: goSimilar == null || seedNow == null
          ? null
          : () async {
              final String msg = await goSimilar(seedNow);
              if (context.mounted) {
                ScaffoldMessenger.maybeOf(
                  context,
                )?.showSnackBar(SnackBar(content: Text(msg)));
              }
            },
    );

    final RadioScreenSlots slots = RadioScreenSlots(
      menuButton: GatoMixMobileModeBar(
        title: 'Dj',
        accent: GatoMixTheme.syncActive,
        open: menuOpen,
        expand: false,
        onTap: () => ref.read(mobileNavOpenProvider.notifier).state = !menuOpen,
      ),
      modeTabs: const DjModeBar(compact: true),
      headerActions: <Widget>[
        if (!portraitPhone) DjLyricsButton(compact: true),
        SizedBox(width: 4),
        DjOptionsMenu(compact: true),
      ],
      cover: RadioCover(artist: now.artist),
      ambient: djAmbientSlot(
        ref,
        prefix: 'radio',
        artist: now.artist,
        path: path,
      ),
      nowBpm: LiveDjBpmChip(path: path),
      rowBpm: (String p) => LiveDjBpmBadge(path: p),
      lyrics: !portraitPhone && lyricsOn && djLyricsReady(ref)
          ? const DjLandscapeLyrics(prefix: 'radio')
          : null,
      // PENDIENTE-1B: slot Aceptar / Eliminar (null = 0 dp).
      trackActions: ports.trackActions,
    );

    return RadioScreen(model: model, actions: actions, slots: slots);
  }
}
