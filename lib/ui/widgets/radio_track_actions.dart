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
    return Column(
      mainAxisSize: MainAxisSize.min,
      children: <Widget>[
        // DESCUBRE-1: titulo discreto encima de Aceptar / Eliminar.
        Text(
          'INCLUYELA',
          key: const Key('descubre-incluyela-title'),
          maxLines: 1,
          overflow: TextOverflow.ellipsis,
          style:
              (Theme.of(context).textTheme.labelSmall ?? const TextStyle())
                  .copyWith(
                    fontSize: size <= 18 ? 8 : 9,
                    letterSpacing: 1.2,
                    height: 1.1,
                    color: Theme.of(context).colorScheme.onSurfaceVariant,
                  ),
        ),
        Row(
      mainAxisSize: MainAxisSize.min,
      children: <Widget>[
        // #16: Aceptar en 1 toque (sin dialogo bloqueante ni corte de audio) +
        // chip compacto "Cambiar" y toggle antes del cruce.
        ValueListenableBuilder<Map<String, String>>(
          valueListenable: cur.deferredAccepts,
          builder: (BuildContext context, Map<String, String> pending, _) {
            final bool waiting = pending.containsKey(e.id);
            return Row(
              mainAxisSize: MainAxisSize.min,
              children: <Widget>[
                Tooltip(
                  message: waiting
                      ? 'Toca de nuevo para cancelar antes del cruce'
                      : kDescubreAcceptTooltip,
                  child: TextButton.icon(
                    key: const Key('radio-save'),
                    style: style.copyWith(
                      foregroundColor: const WidgetStatePropertyAll<Color>(
                        Color(0xFF39FF14),
                      ),
                    ),
                    onPressed: () {
                      _attachRadioTrackWatcher(context, cur);
                      if (waiting) {
                        cur.toggleDeferredAccept(e.id);
                        return;
                      }
                      final String? dir = cur.toggleDeferredAccept(e.id);
                      if (dir == null) {
                        unawaited(_pickDeferredAcceptFolder(context, cur, e, msg));
                      }
                    },
                    icon: Icon(
                      waiting
                          ? Icons.favorite_rounded
                          : Icons.favorite_border_rounded,
                      size: size * 0.8,
                    ),
                    label: Text(
                      waiting ? 'Se guardará al mezclar' : 'Aceptar',
                      style: TextStyle(fontSize: font),
                    ),
                  ),
                ),
                if (waiting)
                  TextButton(
                    key: const Key('radio-save-change'),
                    style: style.copyWith(
                      foregroundColor: const WidgetStatePropertyAll<Color>(
                        Colors.white70,
                      ),
                    ),
                    onPressed: () => unawaited(
                      _pickDeferredAcceptFolder(context, cur, e, msg),
                    ),
                    child: Text('Cambiar', style: TextStyle(fontSize: font)),
                  ),
              ],
            );
          },
        ),
        // #16: Eliminar en 1 toque sin dialogo de confirmacion bloqueante.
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
              _attachRadioTrackWatcher(context, cur);
              unawaited(() async {
                await cur
                    .discardOneClickFromRadio(
                      e.id,
                      onSkip: onSkip,
                      currentTrackPath: p,
                    )
                    .catchError((Object _) {});
                if (msg != null && !msg.mounted) return;
                msg?.showSnackBar(
                  const SnackBar(
                    content: Text('Eliminada: pasando a la siguiente'),
                  ),
                );
              }());
            },
            icon: Icon(Icons.close_rounded, size: size * 0.8),
            label: Text('Eliminar', style: TextStyle(fontSize: font)),
          ),
        ),
      ],
        ),
      ],
    );
  }
}

/// DESCUBRE-2: contenido del selector: buscador compacto, carpeta sugerida
/// primero (con "Sugerida") y el resto alfabetico, con Scrollbar visible.
/// Todas las carpetas quedan accesibles (sin limite).
class _AcceptFolderPicker extends StatefulWidget {
  const _AcceptFolderPicker({required this.folders, required this.suggested});

  final List<RegenialAcceptFolder> folders;

  /// Ruta de la carpeta sugerida (o null).
  final String? suggested;

  @override
  State<_AcceptFolderPicker> createState() => _AcceptFolderPickerState();
}

class _AcceptFolderPickerState extends State<_AcceptFolderPicker> {
  final ScrollController _scroll = ScrollController();
  String _query = '';

  @override
  void dispose() {
    _scroll.dispose();
    super.dispose();
  }

  /// Minusculas y sin tildes, para buscar "reggaeton" y hallar "Reggaetón".
  static String _fold(String s) {
    const String from = 'áàäâãéèëêíìïîóòöôõúùüûñç';
    const String to = 'aaaaaeeeeiiiiooooouuuunc';
    final StringBuffer b = StringBuffer();
    for (final int r in s.toLowerCase().runes) {
      final String ch = String.fromCharCode(r);
      final int i = from.indexOf(ch);
      b.write(i >= 0 ? to[i] : ch);
    }
    return b.toString().trim();
  }

  RegenialAcceptFolder? get _suggestedFolder {
    final String? s = widget.suggested;
    if (s == null) return null;
    for (final RegenialAcceptFolder f in widget.folders) {
      if (f.path == s) return f;
    }
    return null;
  }

  Widget _option(
    BuildContext ctx,
    RegenialAcceptFolder f, {
    required bool suggested,
  }) {
    final Widget option = SimpleDialogOption(
      onPressed: () => Navigator.of(ctx).pop(f.path),
      child: suggested
          ? Row(
              children: <Widget>[
                Expanded(child: Text(f.label)),
                const SizedBox(width: 6),
                Text(
                  'Sugerida',
                  style: (Theme.of(ctx).textTheme.labelSmall ??
                          const TextStyle())
                      .copyWith(
                        fontSize: 10,
                        color: Theme.of(ctx).colorScheme.primary,
                      ),
                ),
              ],
            )
          : Text(f.label),
    );
    return suggested
        ? KeyedSubtree(key: const Key('descubre-folder-suggested'), child: option)
        : option;
  }

  @override
  Widget build(BuildContext context) {
    final String q = _fold(_query);
    final RegenialAcceptFolder? sug = _suggestedFolder;
    final bool sugVisible =
        sug != null && (q.isEmpty || _fold(sug.label).contains(q));
    final List<RegenialAcceptFolder> rest = <RegenialAcceptFolder>[
      for (final RegenialAcceptFolder f in widget.folders)
        if ((sug == null || f.path != sug.path) &&
            (q.isEmpty || _fold(f.label).contains(q)))
          f,
    ];
    return Column(
      mainAxisSize: MainAxisSize.min,
      children: <Widget>[
        Padding(
          padding: const EdgeInsets.fromLTRB(24, 0, 24, 4),
          child: TextField(
            key: const Key('descubre-folder-search'),
            onChanged: (String v) => setState(() => _query = v),
            style: const TextStyle(fontSize: 13),
            decoration: const InputDecoration(
              isDense: true,
              hintText: 'Buscar carpeta…',
              prefixIcon: Icon(Icons.search, size: 18),
              prefixIconConstraints: BoxConstraints(minWidth: 28, minHeight: 28),
              contentPadding: EdgeInsets.symmetric(vertical: 6),
            ),
          ),
        ),
        SizedBox(
          width: 360,
          height: 320,
          child: Scrollbar(
            controller: _scroll,
            thumbVisibility: true,
            child: ListView(
              controller: _scroll,
              children: <Widget>[
                if (sugVisible) _option(context, sug, suggested: true),
                for (final RegenialAcceptFolder f in rest)
                  _option(context, f, suggested: false),
              ],
            ),
          ),
        ),
      ],
    );
  }
}


/// #16: suscribe cambios de currentTrackPath e isPlaying a nivel de
/// ProviderContainer (sobrevive al desmontaje del widget, sin miembros @visibleForTesting de LiveDJ).
void _attachRadioTrackWatcher(BuildContext context, CuratorNotifier cur) {
  cur.ensureTrackWatcher(() {
    final ProviderContainer box = ProviderScope.containerOf(
      context,
      listen: false,
    );
    final ProviderSubscription<String?> subPath = box.listen<String?>(
      liveDjProvider.select((LiveDjState s) => s.currentTrackPath),
      (String? prev, String? next) {
        if (prev != next) unawaited(cur.handleTrackChanged(next));
      },
    );
    final ProviderSubscription<bool> subPlay = box.listen<bool>(
      liveDjProvider.select((LiveDjState s) => s.isPlaying),
      (bool? prev, bool next) {
        if (!next) unawaited(cur.drainPendingMaster(isPlaying: false));
      },
    );
    return () {
      subPath.close();
      subPlay.close();
    };
  });
}
/// #16: selector rapido de carpeta destino para Aceptar diferido (se abre solo
/// si no se pudo inferir destino seguro o si el usuario toca "Cambiar").
Future<void> _pickDeferredAcceptFolder(
  BuildContext context,
  CuratorNotifier cur,
  CuratorEntry e,
  ScaffoldMessengerState? msg,
) async {
  try {
    final List<RegenialAcceptFolder> folders = await regenialAcceptFolders();
    if (folders.isEmpty) {
      throw StateError(
        !acceptRegenialExists()
            ? 'No hay carpetas en Música para guardar'
            : 'No hay carpetas en ReGenial para guardar',
      );
    }
    if (!context.mounted) return;
    final String? dest = await showDialog<String>(
      context: context,
      builder: (BuildContext ctx) => SimpleDialog(
        key: const Key('radio-accept-folders'),
        title: Text('Guardar "${e.title}" en…'),
        children: <Widget>[
          SizedBox(
            width: 360,
            height: 360,
            child: _AcceptFolderPicker(
              folders: folders,
              suggested: suggestAcceptFolder(
                folders: folders,
                stationId: e.stationId,
                subGenreId: e.subGenreId,
                genre: e.genre,
              ),
            ),
          ),
          Align(
            alignment: Alignment.centerRight,
            child: TextButton(
              key: const Key('radio-accept-cancel'),
              onPressed: () => Navigator.of(ctx).pop(),
              child: const Text('Cancelar'),
            ),
          ),
        ],
      ),
    );
    if (dest == null) return;
    cur.setDeferredAcceptDir(e.id, dest);
  } catch (err) {
    if (msg != null && !msg.mounted) return;
    msg?.showSnackBar(SnackBar(content: Text('No se pudo aceptar: $err')));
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
        // 3.2.48: chip de origen "NUEVA · Internet" (antes solo "Nueva").
        const Flexible(
          child: RadioOriginChip(key: Key('descubre-new-chip'), internet: true),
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

/// 3.2.48: textos del origen de cada cancion de la Radio.
const String kRadioOriginInternet = 'NUEVA · Internet';
const String kRadioOriginLibrary = 'Biblioteca';

/// 3.2.48: chip de origen de una cancion de la Radio: "NUEVA · Internet"
/// (nube, color de acento) para las bajadas por DESCUBRE pendientes de
/// revisar, o "Biblioteca" (carpeta, gris discreto) para las tuyas.
class RadioOriginChip extends StatelessWidget {
  const RadioOriginChip({super.key, required this.internet, this.size = 10});

  final bool internet;
  final double size;

  @override
  Widget build(BuildContext context) {
    const Color fire = Color(0xFFFF5722);
    final Color fg = internet ? fire : Colors.white38;
    return Container(
      key: Key(internet ? 'radio-origin-internet' : 'radio-origin-library'),
      padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 1),
      decoration: BoxDecoration(
        color: internet
            ? fire.withValues(alpha: 0.18)
            : Colors.white.withValues(alpha: 0.05),
        borderRadius: BorderRadius.circular(8),
        border: Border.all(color: internet ? fire : Colors.white12),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: <Widget>[
          Icon(
            internet ? Icons.cloud_download_rounded : Icons.folder_rounded,
            size: size + 2,
            color: fg,
          ),
          const SizedBox(width: 3),
          Flexible(
            child: Text(
              internet ? kRadioOriginInternet : kRadioOriginLibrary,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: TextStyle(
                color: fg,
                fontWeight: internet ? FontWeight.bold : FontWeight.normal,
                fontSize: size,
              ),
            ),
          ),
        ],
      ),
    );
  }
}

/// 3.2.48: chip de origen para [path] segun la bandeja de DESCUBRE.
class RadioOriginChipFor extends ConsumerWidget {
  const RadioOriginChipFor({super.key, required this.path, this.size = 10});

  final String? path;
  final double size;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final String? p = path;
    if (p == null || p.isEmpty) return const SizedBox.shrink();
    final bool internet = ref.watch(
      curatorProvider.select((CuratorState s) => _pendingFor(s, p) != null),
    );
    return RadioOriginChip(
      key: const Key('radio-now-origin'),
      internet: internet,
      size: size,
    );
  }
}

/// 3.2.48: cuantas canciones de la cola son nuevas de internet y cuantas de
/// la biblioteca ([keys] de [descubrePendingKeys]).
({int internet, int library}) radioOriginCounts(
  Iterable<String> paths,
  String keys,
) {
  int net = 0;
  int lib = 0;
  for (final String p in paths) {
    if (isDescubrePending(keys, p)) {
      net++;
    } else {
      lib++;
    }
  }
  return (internet: net, library: lib);
}

/// 3.2.48: "3 nuevas de internet · 20 locales".
/// DIF-91 (Gabriel t788u): sin "de tu biblioteca" (confundia).
String radioOriginSummary(int internet, int library) =>
    '$internet ${internet == 1 ? 'nueva' : 'nuevas'} de internet · '
    '$library ${library == 1 ? 'local' : 'locales'}';
