// LOOSE-3b: boton "Cambiar genero" para la pista suelta que suena en Radio.
// Solo pistas sueltas (isLooseTrack); nunca mueve ni toca el .mp3.
import 'dart:io' show File;

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/genre_stations.dart' show TrackGenre, TrackGenreIndex;
import '../../providers/session_provider.dart' show trackGenreIndexPath;
import '../../providers/vibe_hub_provider.dart';
import 'change_genre_dialog.dart';

/// Envuelve [child] (Aceptar / Eliminar de DESCUBRE, si hay) y, si [path] es
/// una pista suelta, agrega al lado el boton "Cambiar genero".
class LooseChangeGenreAction extends ConsumerWidget {
  const LooseChangeGenreAction({super.key, required this.path, this.child});

  final String? path;
  final Widget? child;

  /// Genero actual guardado en el indice (solo lectura) para resaltarlo.
  (String, String)? _current(String p) {
    try {
      final TrackGenreIndex idx = TrackGenreIndex.read(trackGenreIndexPath());
      int mt = 0;
      try {
        mt = File(p).statSync().modified.millisecondsSinceEpoch;
      } catch (_) {}
      final TrackGenre? g = idx.lookup(p, mt);
      final String? st = g?.stationId;
      final String? sub = g?.subGenreId;
      if (st == null || sub == null) return null;
      return (st, sub);
    } catch (_) {
      return null;
    }
  }

  Future<void> _open(BuildContext context, WidgetRef ref, String p) async {
    final (String, String)? cur = _current(p);
    final (String, String)? r = await ChangeGenreDialog.show(
      context,
      currentStationId: cur?.$1,
      currentSubGenreId: cur?.$2,
    );
    if (r == null) return;
    final bool ok = await ref
        .read(vibeHubProvider.notifier)
        .setManualGenre(p, r.$1, r.$2);
    if (!context.mounted) return;
    ScaffoldMessenger.maybeOf(context)?.showSnackBar(
      SnackBar(
        content: Text(
          ok ? 'Género cambiado a ${r.$2}' : 'No se pudo cambiar el género',
        ),
        duration: const Duration(seconds: 2),
      ),
    );
  }

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    // Reconstruye cuando cambia el Hub (estaciones tras refresh o cambio).
    ref.watch(vibeHubProvider);
    final String? p = path;
    final bool loose = p != null &&
        p.isNotEmpty &&
        ref.read(vibeHubProvider.notifier).isLooseTrack(p);
    if (!loose) return child ?? const SizedBox.shrink();
    final Widget button = TextButton.icon(
      key: const Key('loose-change-genre-btn'),
      style: TextButton.styleFrom(
        padding: const EdgeInsets.symmetric(horizontal: 6),
        minimumSize: const Size(0, 32),
        tapTargetSize: MaterialTapTargetSize.shrinkWrap,
        visualDensity: VisualDensity.compact,
      ),
      icon: const Icon(Icons.swap_horiz, size: 18),
      label: const Text('Cambiar género', style: TextStyle(fontSize: 11)),
      onPressed: () => _open(context, ref, p),
    );
    if (child == null) return button;
    return Row(
      mainAxisSize: MainAxisSize.min,
      children: <Widget>[child!, button],
    );
  }
}
