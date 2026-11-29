import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../providers/curator_provider.dart';
import '../../services/smart_discovery_service.dart'
    show CuratorEntry, CuratorStatus;
import '../curator_inbox_dialog.dart'
    show confirmDescubreDelete, kDescubreAcceptTooltip, kDescubreDeleteTooltip;

/// 3.1.87: Guardar y Descartar en 1 clic para la pista que suena cuando es
/// de la Radio Descubrimiento (temporal, aun no guardada). Con cualquier
/// otra pista no ocupa espacio.
/// 3.2.44: botones con texto ("Aceptar" / "Eliminar") y aviso antes de
/// borrar. Salen con cualquier pista de DESCUBRE pendiente de revisar, no
/// solo con la Radio Descubrimiento encendida.
class RadioTrackActions extends ConsumerWidget {
  const RadioTrackActions({
    super.key,
    required this.path,
    required this.onSkip,
    this.size = 22,
  });

  /// Pista que suena ahora.
  final String? path;

  /// Siguiente por el camino normal del motor (con cruce).
  final Future<void> Function() onSkip;

  final double size;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final String? p = path;
    if (p == null || p.isEmpty) return const SizedBox.shrink();
    final String k = p.replaceAll('\\', '/').toLowerCase();
    final CuratorEntry? e = ref.watch(
      curatorProvider.select((CuratorState s) {
        for (final CuratorEntry x in s.entries) {
          if (x.status == CuratorStatus.pending &&
              x.file.replaceAll('\\', '/').toLowerCase() == k) {
            return x;
          }
        }
        return null;
      }),
    );
    if (e == null) return const SizedBox.shrink();
    final CuratorNotifier cur = ref.read(curatorProvider.notifier);
    final ScaffoldMessengerState? msg = ScaffoldMessenger.maybeOf(context);
    final double font = size <= 18 ? 10 : 11;
    final ButtonStyle style = TextButton.styleFrom(
      padding: const EdgeInsets.symmetric(horizontal: 6),
      minimumSize: Size(0, size + 10),
      tapTargetSize: MaterialTapTargetSize.shrinkWrap,
      visualDensity: VisualDensity.compact,
    );
    return Row(
      mainAxisSize: MainAxisSize.min,
      children: <Widget>[
        Tooltip(
          message: kDescubreAcceptTooltip,
          child: TextButton.icon(
            key: const Key('radio-save'),
            style: style.copyWith(
              foregroundColor: const WidgetStatePropertyAll<Color>(
                Color(0xFF39FF14),
              ),
            ),
            onPressed: () {
              unawaited(() async {
                try {
                  final String? dst = await cur.saveFromRadio(e.id);
                  msg?.showSnackBar(
                    SnackBar(
                      content: Text(
                        dst != null
                            ? 'Aceptada: guardada en tu carpeta de género'
                            : 'No se pudo aceptar la canción',
                      ),
                    ),
                  );
                } catch (err) {
                  msg?.showSnackBar(
                    SnackBar(content: Text('No se pudo aceptar: $err')),
                  );
                }
              }());
            },
            icon: Icon(Icons.favorite_border_rounded, size: size * 0.8),
            label: Text('Aceptar', style: TextStyle(fontSize: font)),
          ),
        ),
        Tooltip(
          message: kDescubreDeleteTooltip,
          child: TextButton.icon(
            key: const Key('radio-discard'),
            style: style.copyWith(
              foregroundColor: const WidgetStatePropertyAll<Color>(
                Colors.white70,
              ),
            ),
            onPressed: () {
              unawaited(() async {
                if (!await confirmDescubreDelete(context, e.title)) return;
                final bool ok = await cur
                    .discardFromRadio(e.id, skip: onSkip)
                    .catchError((Object _) => false);
                msg?.showSnackBar(
                  SnackBar(
                    content: Text(
                      ok
                          ? 'Eliminada: no vuelve a salir'
                          : 'Se saltó; se borrará al soltarla el reproductor',
                    ),
                  ),
                );
              }());
            },
            icon: Icon(Icons.close_rounded, size: size * 0.8),
            label: Text('Eliminar', style: TextStyle(fontSize: font)),
          ),
        ),
      ],
    );
  }
}
