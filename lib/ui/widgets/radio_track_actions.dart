import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import 'dart:io';

import '../../providers/curator_provider.dart';
import '../../providers/livedj_provider.dart';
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

/// 3.2.46: entrada pendiente de DESCUBRE para [path] (o null).
CuratorEntry? _pendingFor(CuratorState s, String path) {
  final String k = path.replaceAll('\\', '/').toLowerCase();
  for (final CuratorEntry x in s.entries) {
    if (x.status == CuratorStatus.pending &&
        x.file.replaceAll('\\', '/').toLowerCase() == k) {
      return x;
    }
  }
  return null;
}

/// 3.2.46: fila de la cola con una cancion nueva de DESCUBRE: marca
/// "Nueva" y, ahi mismo, Aceptar (entra a su genero con respaldo; sigue al
/// frente de la cola ya desde la biblioteca) o Eliminar (confirmacion,
/// borrado definitivo y lista negra; sale de la cola). Con cualquier otra
/// pista no ocupa espacio. Solo API publica de Live DJ.
class DescubreQueueActions extends ConsumerWidget {
  const DescubreQueueActions({super.key, required this.path});

  final String path;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final CuratorEntry? e = ref.watch(
      curatorProvider.select((CuratorState s) => _pendingFor(s, path)),
    );
    if (e == null) return const SizedBox.shrink();
    final CuratorNotifier cur = ref.read(curatorProvider.notifier);
    final ScaffoldMessengerState? msg = ScaffoldMessenger.maybeOf(context);
    final ButtonStyle style = TextButton.styleFrom(
      padding: const EdgeInsets.symmetric(horizontal: 6),
      minimumSize: const Size(0, 26),
      tapTargetSize: MaterialTapTargetSize.shrinkWrap,
      visualDensity: VisualDensity.compact,
    );
    return Row(
      mainAxisSize: MainAxisSize.min,
      children: <Widget>[
        Container(
          key: const Key('descubre-new-chip'),
          padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 1),
          decoration: BoxDecoration(
            color: const Color(0xFFFF5722).withValues(alpha: 0.18),
            borderRadius: BorderRadius.circular(8),
            border: Border.all(color: const Color(0xFFFF5722)),
          ),
          child: const Text(
            'Nueva',
            style: TextStyle(
              color: Color(0xFFFF5722),
              fontWeight: FontWeight.bold,
              fontSize: 10,
            ),
          ),
        ),
        const SizedBox(width: 4),
        Flexible(
          child: Tooltip(
            message: kDescubreAcceptTooltip,
            child: TextButton.icon(
              key: const Key('queue-descubre-accept'),
              style: style.copyWith(
                foregroundColor: const WidgetStatePropertyAll<Color>(
                  Color(0xFF39FF14),
                ),
              ),
              onPressed: () {
                unawaited(() async {
                  try {
                    final String? dst = await cur.saveFromRadio(e.id);
                    if (dst != null) {
                      final LiveDjNotifier dj = ref.read(
                        liveDjProvider.notifier,
                      );
                      dj.dropTracksLive(<String>[path]);
                      dj.interleaveDiscovery(<File>[File(dst)], every: 1);
                    }
                    msg?.showSnackBar(
                      SnackBar(
                        content: Text(
                          dst != null
                              ? 'Aceptada: entra a ${e.genre} (con respaldo)'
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
              icon: const Icon(Icons.favorite_border_rounded, size: 14),
              label: const Text('Aceptar', style: TextStyle(fontSize: 10)),
            ),
          ),
        ),
        Flexible(
          child: Tooltip(
            message: kDescubreDeleteTooltip,
            child: TextButton.icon(
              key: const Key('queue-descubre-delete'),
              style: style.copyWith(
                foregroundColor: const WidgetStatePropertyAll<Color>(
                  Colors.white70,
                ),
              ),
              onPressed: () {
                unawaited(() async {
                  if (!await confirmDescubreDelete(context, e.title)) return;
                  final bool ok = await cur
                      .discardFromRadio(
                        e.id,
                        skip: () async => ref
                            .read(liveDjProvider.notifier)
                            .dropTracksLive(<String>[path]),
                      )
                      .catchError((Object _) => false);
                  msg?.showSnackBar(
                    SnackBar(
                      content: Text(
                        ok
                            ? 'Eliminada: no vuelve a salir'
                            : 'Se quitó de la cola; se borrará al soltarla',
                      ),
                    ),
                  );
                }());
              },
              icon: const Icon(Icons.close_rounded, size: 14),
              label: const Text('Eliminar', style: TextStyle(fontSize: 10)),
            ),
          ),
        ),
      ],
    );
  }
}

/// 3.2.46: rutas (normalizadas) de las nuevas pendientes de DESCUBRE, para
/// marcar sus filas en la cola sin repintar de mas (texto comparable).
String descubrePendingKeys(CuratorState s) {
  final List<String> out = <String>[
    for (final CuratorEntry x in s.entries)
      if (x.status == CuratorStatus.pending)
        x.file.replaceAll('\\', '/').toLowerCase(),
  ]..sort();
  return out.join('\n');
}

/// 3.2.46: true si [path] esta entre [keys] (ver [descubrePendingKeys]).
bool isDescubrePending(String keys, String path) {
  if (keys.isEmpty) return false;
  final String k = path.replaceAll('\\', '/').toLowerCase();
  return keys.split('\n').contains(k);
}
