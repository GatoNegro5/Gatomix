import 'dart:async';
import 'dart:collection';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:gatomix/core/audio/cue_preview.dart';
import 'package:gatomix/core/id3_names.dart' show Id3Names;
import 'package:gatomix/core/livedj_next.dart' show liveDjSidePaths;
import 'package:gatomix/core/lyric_match.dart'
    show lyricFieldBlank, lyricNorm, repairLyricText;
import 'package:gatomix/core/platform/platform_registry.dart';
import 'package:gatomix/core/track_name_clean.dart'
    show stripBpmTag, stripTrailingYtJunk;
import 'package:gatomix/providers/dj_ui_provider.dart';
import 'package:gatomix/providers/livedj_provider.dart';
import 'package:gatomix/providers/theme_provider.dart';
import 'package:gatomix/services/id3_title_artist.dart' show loadId3TitleArtist;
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
    final String? path =
        s.currentTrackPath ?? (s.queue.isNotEmpty ? s.queue.first.path : null);
    // #11C1: solo Radio muestra los tags ID3; Fiesta y Automix, como siempre.
    final RadioLabelsOf labelsOf = mode == DjMode.radio
        ? radioTrackLabelsFor(ref, <String?>[path, ...shown])
        : spotifyTrackLabels;
    DjPhoneRow rowOf(int i) {
      final ({String title, String artist}) l = labelsOf(shown[i]);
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

    final ({String title, String artist}) now = labelsOf(path);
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
      final ({String title, String artist}) n = labelsOf(shown.first);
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

/// #11C1: titulo y artista visibles de una pista.
typedef RadioTrackLabels = ({String title, String artist});
typedef RadioLabelsOf = RadioTrackLabels Function(String? path);

/// #11C1 Solo pruebas: lector ID3 de Radio (null = [loadId3TitleArtist]).
@visibleForTesting
Future<Id3Names> Function(String path)? debugRadioId3Reader;

final RegExp _topicTail = RegExp(r'\s+-\s+topic\s*$', caseSensitive: false);

/// Un campo ID3 limpio; vacio si no sirve (Unknown, Desconocido, ...).
String _radioId3Field(String raw, {required bool title}) {
  String v = stripBpmTag(repairLyricText(raw));
  v = title ? stripTrailingYtJunk(v) : v.replaceFirst(_topicTail, '').trim();
  if (v.isEmpty) return '';
  // lyricNorm solo deja a-z0-9: un texto en otro alfabeto no es vacio.
  if (lyricNorm(v).isNotEmpty && lyricFieldBlank(v)) return '';
  return v;
}

/// #11C1: tags ID3 validos mandan; cada campo que falte sale del nombre de
/// archivo ([spotifyTrackLabels]). null si no hay ningun tag valido.
RadioTrackLabels? radioId3Labels(String path, Id3Names id3) {
  final String title = _radioId3Field(id3.title, title: true);
  final String artist = _radioId3Field(id3.artist, title: false);
  if (title.isEmpty && artist.isEmpty) return null;
  final RadioTrackLabels base = spotifyTrackLabels(path);
  return (
    title: title.isEmpty ? base.title : title,
    artist: artist.isEmpty ? base.artist : artist,
  );
}

/// #11C1: etiquetas ID3 de Radio ya leidas, en memoria y por ruta. El estado
/// es solo un contador de cambios. Cada lectura se guarda bajo SU ruta, asi
/// una lectura vieja nunca pinta la pista que suena ahora.
class RadioId3LabelsNotifier extends Notifier<int> {
  static const int _kParallel = 4;
  static const int _kMaxCached = 4000;
  static const Duration _kEmptyTtl = Duration(seconds: 45);

  final Map<String, RadioTrackLabels> _ready = <String, RadioTrackLabels>{};
  final Map<String, DateTime> _empty = <String, DateTime>{};
  final Set<String> _inFlight = <String>{};
  final Queue<String> _pending = Queue<String>();
  final Set<String> _queued = <String>{};
  Set<String> _wanted = <String>{};
  int _epoch = 0;
  bool _alive = false;
  bool _pumpScheduled = false;
  bool _notifyScheduled = false;

  @override
  int build() {
    _alive = true;
    ref.onDispose(() {
      _alive = false;
      _epoch++;
      _pending.clear();
      _queued.clear();
      _inFlight.clear();
      _pumpScheduled = false;
      _notifyScheduled = false;
    });
    return 0;
  }

  /// Etiquetas de [path]: ID3 si ya se leyo; si no, el nombre de archivo.
  RadioTrackLabels labelsOf(String? path) {
    if (path == null || path.isEmpty) return spotifyTrackLabels(path);
    return _ready[path] ?? spotifyTrackLabels(path);
  }

  /// Pide los tags que faltan de [paths] (la primera va antes). No lee en
  /// el build ni repite lo ya leido o en curso.
  void request(Iterable<String?> paths) {
    if (!_alive) return;
    final Set<String> wanted = <String>{};
    final DateTime now = DateTime.now();
    for (final String? p in paths) {
      if (p == null || p.isEmpty || !wanted.add(p)) continue;
      if (_ready.containsKey(p) || _inFlight.contains(p)) continue;
      final DateTime? retry = _empty[p];
      if (retry != null && now.isBefore(retry)) continue;
      if (_queued.add(p)) _pending.add(p);
    }
    _wanted = wanted;
    if (_queued.any((String p) => !wanted.contains(p))) {
      _pending.removeWhere((String p) => !wanted.contains(p));
      _queued.removeWhere((String p) => !wanted.contains(p));
    }
    final String? first = wanted.isEmpty ? null : wanted.first;
    if (first != null && _queued.contains(first) && _pending.first != first) {
      _pending.remove(first);
      _pending.addFirst(first);
    }
    if (_pending.isEmpty || _pumpScheduled) return;
    _pumpScheduled = true;
    final int epoch = _epoch;
    scheduleMicrotask(() {
      if (epoch != _epoch) return;
      _pumpScheduled = false;
      _pump();
    });
  }

  void _pump() {
    // La que suena no espera detras de lecturas lentas de la cola.
    final String? first = _wanted.isEmpty ? null : _wanted.first;
    while (_alive &&
        _pending.isNotEmpty &&
        (_inFlight.length < _kParallel || _pending.first == first)) {
      final String p = _pending.removeFirst();
      _queued.remove(p);
      if (!_wanted.contains(p)) continue;
      _inFlight.add(p);
      unawaited(_load(p, _epoch));
    }
  }

  Future<void> _load(String path, int epoch) async {
    Id3Names id3 = const Id3Names();
    try {
      id3 = await (debugRadioId3Reader ?? loadId3TitleArtist)(path);
    } catch (_) {}
    if (!_alive || epoch != _epoch) return;
    _inFlight.remove(path);
    final RadioTrackLabels? labels = radioId3Labels(path, id3);
    if (labels == null) {
      if (_empty.length >= _kMaxCached) _empty.clear();
      _empty[path] = DateTime.now().add(_kEmptyTtl);
    } else {
      _empty.remove(path);
      if (_ready.length >= _kMaxCached) {
        _ready.removeWhere(
          (String k, RadioTrackLabels _) => !_wanted.contains(k),
        );
      }
      _ready[path] = labels;
      if (_wanted.contains(path)) _notify(epoch);
    }
    _pump();
  }

  void _notify(int epoch) {
    if (_notifyScheduled) return;
    _notifyScheduled = true;
    scheduleMicrotask(() {
      if (!_alive || epoch != _epoch) return;
      _notifyScheduled = false;
      state = state + 1;
    });
  }
}

final radioId3LabelsProvider = NotifierProvider<RadioId3LabelsNotifier, int>(
  RadioId3LabelsNotifier.new,
);

/// #11C1: resolutor de etiquetas para las pantallas de Radio (escritorio y
/// telefono). Redibuja cuando llegan tags nuevos.
RadioLabelsOf radioTrackLabelsFor(WidgetRef ref, Iterable<String?> paths) {
  ref.watch(radioId3LabelsProvider);
  final RadioId3LabelsNotifier n = ref.read(radioId3LabelsProvider.notifier);
  n.request(paths);
  return n.labelsOf;
}
