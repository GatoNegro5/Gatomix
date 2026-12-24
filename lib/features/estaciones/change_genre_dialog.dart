// LOOSE-3a: selector "Cambiar genero" (7 estaciones, 36 subgeneros).
// Solo UI: no escribe nada; devuelve (stationId, subGenreId) elegido.
import 'package:flutter/material.dart';

import '../../core/genre_stations.dart'
    show StationSub, isHiddenFallbackSub, kUniversalStations;

/// Dialogo reutilizable en Win, Mac, Android e iPhone.
class ChangeGenreDialog extends StatelessWidget {
  const ChangeGenreDialog({
    super.key,
    this.currentStationId,
    this.currentSubGenreId,
  });

  final String? currentStationId;
  final String? currentSubGenreId;

  /// Abre el dialogo. Devuelve el destino elegido o null si se cancela.
  static Future<(String, String)?> show(
    BuildContext context, {
    String? currentStationId,
    String? currentSubGenreId,
  }) {
    return showDialog<(String, String)>(
      context: context,
      builder: (BuildContext _) => ChangeGenreDialog(
        currentStationId: currentStationId,
        currentSubGenreId: currentSubGenreId,
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final ThemeData theme = Theme.of(context);
    final ColorScheme cs = theme.colorScheme;
    return AlertDialog(
      key: const Key('change-genre-dialog'),
      title: const Text('Cambiar género'),
      contentPadding: const EdgeInsets.fromLTRB(8, 12, 8, 0),
      content: SizedBox(
        width: 420,
        child: ListView(
          shrinkWrap: true,
          children: <Widget>[
            for (final st in kUniversalStations) ...<Widget>[
              Padding(
                key: Key('change-genre-station-${st.key}'),
                padding: const EdgeInsets.fromLTRB(16, 12, 16, 4),
                child: Text(
                  st.title,
                  style: theme.textTheme.titleSmall?.copyWith(
                    color: cs.primary,
                    fontWeight: FontWeight.bold,
                  ),
                ),
              ),
              for (final StationSub sub in st.subs)
                if (!isHiddenFallbackSub(sub.label))
                  _subTile(context, st.key, sub.label),
            ],
          ],
        ),
      ),
      actions: <Widget>[
        TextButton(
          key: const Key('change-genre-cancel'),
          onPressed: () => Navigator.of(context).pop(),
          child: const Text('Cancelar'),
        ),
      ],
    );
  }

  Widget _subTile(BuildContext context, String station, String sub) {
    final bool current =
        station == currentStationId && sub == currentSubGenreId;
    final ColorScheme cs = Theme.of(context).colorScheme;
    return ListTile(
      key: Key('change-genre-$station-$sub'),
      dense: true,
      selected: current,
      selectedTileColor: cs.primary.withValues(alpha: 0.15),
      title: Text(sub),
      trailing: current
          ? Icon(
              Icons.check,
              key: const Key('change-genre-current'),
              color: cs.primary,
            )
          : null,
      onTap: () => Navigator.of(context).pop((station, sub)),
    );
  }
}
