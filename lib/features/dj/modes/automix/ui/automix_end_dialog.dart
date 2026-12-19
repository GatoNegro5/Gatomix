import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:gatomix/providers/dj_ui_provider.dart';
import 'package:gatomix/providers/livedj_provider.dart';

import '../../../shared/ui/dj_phone_ports.dart';

/// PENDIENTE-2B: eleccion del usuario al terminar la cola de Automix.
enum AutomixEndChoice { rearm, otherGenre, otherFolder, close }

/// PENDIENTE-2B: instantanea inmutable de fin de cola en Automix (modulo `dj`,
/// sin importar `vibe_hub_provider.dart`).
class AutomixEndSnapshot {
  const AutomixEndSnapshot({
    required this.isFolder,
    required this.isSimilar,
    required this.seq,
  });

  final bool isFolder;
  final bool isSimilar;
  final int seq;

  @override
  bool operator ==(Object other) =>
      identical(this, other) ||
      other is AutomixEndSnapshot &&
          other.isFolder == isFolder &&
          other.isSimilar == isSimilar &&
          other.seq == seq;

  @override
  int get hashCode => Object.hash(isFolder, isSimilar, seq);
}

/// PENDIENTE-2B: escucha el fin de cola en Automix (escritorio y movil) y abre
/// una sola vez el dialogo cuando la ultima cancion ya paro por completo.
class AutomixEndWatcher extends ConsumerStatefulWidget {
  const AutomixEndWatcher({
    super.key,
    required this.end,
    required this.fiestaMode,
    required this.ports,
    required this.onConsume,
    required this.onRearm,
    required this.child,
  });

  final AutomixEndSnapshot? end;
  final bool fiestaMode;
  final DjPhoneHostPorts ports;
  final VoidCallback onConsume;
  final Future<int> Function() onRearm;
  final Widget child;

  @override
  ConsumerState<AutomixEndWatcher> createState() => _AutomixEndWatcherState();
}

class _AutomixEndWatcherState extends ConsumerState<AutomixEndWatcher> {
  bool _dialogOpen = false;
  bool _scheduled = false;

  @override
  void initState() {
    super.initState();
    if (widget.end == null) return;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      unawaited(_maybeOpenDialog());
    });
  }

  @override
  void didUpdateWidget(covariant AutomixEndWatcher oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.end != widget.end ||
        oldWidget.fiestaMode != widget.fiestaMode) {
      _scheduleCheck();
    }
  }

  bool _shouldTrigger(LiveDjState live, DjUiState ui) {
    return widget.end != null &&
        !live.isPlaying &&
        live.currentTrackPath == null &&
        live.queue.isEmpty &&
        ui.mode == DjMode.automix &&
        !widget.fiestaMode &&
        !live.radioOn;
  }

  void _scheduleCheck() {
    if (widget.end == null) return;
    if (_dialogOpen || _scheduled) return;
    if (!_shouldTrigger(ref.read(liveDjProvider), ref.read(djUiProvider))) {
      return;
    }
    _scheduled = true;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      _scheduled = false;
      if (!mounted) return;
      unawaited(_maybeOpenDialog());
    });
  }

  Future<void> _maybeOpenDialog() async {
    if (!mounted || _dialogOpen) return;
    final LiveDjState live = ref.read(liveDjProvider);
    final DjUiState ui = ref.read(djUiProvider);
    if (!_shouldTrigger(live, ui)) return;

    final AutomixEndSnapshot snap = widget.end!;
    _dialogOpen = true;
    AutomixEndChoice? choice;
    try {
      widget.onConsume();
      if (!mounted) return;
      choice = await showDialog<AutomixEndChoice>(
        context: context,
        builder: (BuildContext dialogContext) =>
            _AutomixEndAlertDialog(isFolder: snap.isFolder),
      );
    } finally {
      _dialogOpen = false;
    }
    if (!mounted) return;

    switch (choice) {
      case AutomixEndChoice.rearm:
        final int added = await widget.onRearm();
        if (!mounted) return;
        if (added == 0 && snap.isSimilar) {
          final LiveDjState after = ref.read(liveDjProvider);
          if (!after.isPlaying &&
              after.currentTrackPath == null &&
              after.queue.isEmpty) {
            await widget.ports.onOpenTab(kDjTabGenres);
          }
        }
      case AutomixEndChoice.otherGenre:
        await widget.ports.onOpenTab(kDjTabGenres);
      case AutomixEndChoice.otherFolder:
        await widget.ports.onOpenTab(kDjTabFolders);
      case AutomixEndChoice.close:
      case null:
        break;
    }
  }

  @override
  Widget build(BuildContext context) {
    if (widget.end != null) {
      ref.listen<LiveDjState>(liveDjProvider, (_, _) => _scheduleCheck());
      ref.listen<DjUiState>(djUiProvider, (_, _) => _scheduleCheck());
    }
    return widget.child;
  }
}

class _AutomixEndAlertDialog extends StatelessWidget {
  const _AutomixEndAlertDialog({required this.isFolder});

  final bool isFolder;

  @override
  Widget build(BuildContext context) {
    final String body = isFolder
        ? 'Ya sonaron todas las canciones de esta carpeta. '
              '¿Quieres armar una nueva cola con un nuevo barajado?'
        : 'Ya sonaron todas las canciones de este género. '
              '¿Quieres armar una nueva cola con un nuevo barajado?';
    return AlertDialog(
      key: const Key('automix-end-dialog'),
      title: const Text('Se terminó la cola'),
      content: Text(body),
      actions: <Widget>[
        TextButton(
          key: const Key('automix-end-close'),
          onPressed: () => Navigator.of(context).pop(AutomixEndChoice.close),
          child: const Text('Cerrar'),
        ),
        if (isFolder)
          TextButton(
            key: const Key('automix-end-other-folder'),
            onPressed: () =>
                Navigator.of(context).pop(AutomixEndChoice.otherFolder),
            child: const Text('Escuchar otra carpeta'),
          )
        else
          TextButton(
            key: const Key('automix-end-other-genre'),
            onPressed: () =>
                Navigator.of(context).pop(AutomixEndChoice.otherGenre),
            child: const Text('Escuchar otro género'),
          ),
        FilledButton(
          key: const Key('automix-end-rearm'),
          onPressed: () => Navigator.of(context).pop(AutomixEndChoice.rearm),
          child: const Text('Armar de nuevo'),
        ),
      ],
    );
  }
}
