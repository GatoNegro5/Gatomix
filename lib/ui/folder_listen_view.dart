import 'dart:async';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../core/audio_path.dart' show isKaraokeAudioPath;
import '../core/discovery_dedup_controller.dart' show listLibraryAudioAsync;
import '../core/folder_cards.dart';
import '../core/folder_sets.dart' show motherFolderOf;
import '../core/radio_listen.dart';
import '../providers/theme_provider.dart';
import '../providers/vibe_hub_provider.dart';
import 'mobile/music_picker_screen.dart' show gatomixMusicRoot;

/// 3.2.44 Por carpetas: navegar ReGenial por carpetas y subcarpetas (migas
/// y conteos) y reproducir la carpeta abierta en Shuffle, con sus
/// subcarpetas. Sin relleno: al acabarse la cola no suena nada mas y sale
/// el aviso. Vive en el mismo panel de Dj (pestana), sin otra pantalla.

const Color _neon = GatoMixTheme.syncActive;

/// Raiz de Por carpetas: `Musica/ReGenial`.
String folderListenRoot() => regenialRoot(musicRoot: gatomixMusicRoot());

/// Subcarpetas de [dir] con audio (conteo recursivo, sin _K). Solo lectura.
Future<List<FolderCardInfo>> loadFolderChildren(String dir) async {
  final Directory d = Directory(dir);
  if (!await d.exists()) return const <FolderCardInfo>[];
  final List<Directory> subs = <Directory>[];
  try {
    await for (final FileSystemEntity e in d.list(followLinks: false)) {
      if (e is! Directory) continue;
      final String name = e.path.split(Platform.pathSeparator).last;
      if (name.startsWith('.')) continue;
      subs.add(e);
    }
  } catch (_) {
    return const <FolderCardInfo>[];
  }
  subs.sort(
    (Directory a, Directory b) =>
        a.path.toLowerCase().compareTo(b.path.toLowerCase()),
  );
  final List<FolderCardInfo> out = <FolderCardInfo>[];
  for (final Directory s in subs) {
    final int n = <String>[
      for (final String p in await listLibraryAudioAsync(<String>[s.path]))
        if (!isKaraokeAudioPath(p)) p,
    ].length;
    if (n == 0) continue;
    out.add(
      FolderCardInfo(
        path: s.path,
        name: s.path.split(Platform.pathSeparator).last,
        count: n,
      ),
    );
  }
  return out;
}

/// Hijos de una carpeta (la raiz reusa las cards de DIF-37).
final folderChildrenProvider = FutureProvider.autoDispose
    .family<List<FolderCardInfo>, String>((ref, String dir) {
      final String root = folderListenRoot();
      if (dir == root) {
        return loadRegenialFolderCards(musicRoot: gatomixMusicRoot());
      }
      return loadFolderChildren(dir);
    });

/// Canciones de una carpeta con sus subcarpetas (para el boton).
final folderTrackCountProvider = FutureProvider.autoDispose.family<int, String>(
  (ref, String dir) async {
    return <String>[
      for (final String p in await listLibraryAudioAsync(<String>[dir]))
        if (!isKaraokeAudioPath(p)) p,
    ].length;
  },
);

/// Carpeta cuyas subcarpetas se listan. En Radio, la abierta. En Fiesta y
/// Automix, si la abierta es una hoja (la dejo Radio u otra vista y no tiene
/// subcarpetas) se listan las de su carpeta madre, para escoger otra en vez de
/// quedar en un callejon con el aviso de Radio (Gabriel 2026-12-09).
String folderListDir({
  required String root,
  required String dir,
  required bool radio,
  required bool leaf,
}) {
  if (radio || !leaf || dir == root) return dir;
  final int cut = dir.lastIndexOf(Platform.pathSeparator);
  if (cut <= 0) return root;
  final String parent = dir.substring(0, cut);
  return parent.length < root.length ? root : parent;
}

/// 2026-12-09 (Gabriel pt691u): en Automix y Fiesta Por carpetas muestra
/// solo las carpetas madre (primer nivel de ReGenial) y, dentro de una, sus
/// subcarpetas con ✓/✗; la carpeta abierta se ve desde su madre. Radio
/// navega libre como siempre.
String folderViewDir({
  required String root,
  required String dir,
  required bool radio,
}) {
  if (radio || dir == root) return dir;
  return motherFolderOf(root, dir) ?? dir;
}

/// Canciones que entran de una madre: [total] menos las subcarpetas en ✗.
int motherIncludedCount(
  int total,
  List<FolderCardInfo> subs,
  bool Function(String path) excluded,
) {
  int n = total;
  for (final FolderCardInfo c in subs) {
    if (excluded(c.path)) n -= c.count;
  }
  return n < 0 ? 0 : n;
}

/// Migas de [dir] bajo [root]: (rotulo, ruta).
List<MapEntry<String, String>> folderCrumbs(String root, String dir) {
  final String sep = Platform.pathSeparator;
  final List<MapEntry<String, String>> out = <MapEntry<String, String>>[
    MapEntry<String, String>('ReGenial', root),
  ];
  if (dir.length <= root.length ||
      !dir.toLowerCase().startsWith(root.toLowerCase())) {
    return out;
  }
  String acc = root;
  for (final String part in dir.substring(root.length).split(sep)) {
    if (part.isEmpty) continue;
    acc = '$acc$sep$part';
    out.add(MapEntry<String, String>(part, acc));
  }
  return out;
}

/// Pestanas "Por generos" / "Por carpetas" del panel izquierdo.
class ListenTabs extends StatelessWidget {
  const ListenTabs({super.key, required this.tab, required this.onTab});

  final String tab;
  final ValueChanged<String> onTab;

  @override
  Widget build(BuildContext context) {
    Widget one(String t, String label, IconData icon) {
      final bool on = tab == t;
      return Expanded(
        child: InkWell(
          key: Key('vibe-tab-$t'),
          borderRadius: BorderRadius.circular(14),
          onTap: () => onTab(t),
          child: Container(
            height: 30,
            alignment: Alignment.center,
            decoration: BoxDecoration(
              color: on ? _neon.withValues(alpha: 0.16) : Colors.transparent,
              borderRadius: BorderRadius.circular(14),
              border: Border.all(color: on ? _neon : Colors.white24),
            ),
            child: FittedBox(
              fit: BoxFit.scaleDown,
              child: Row(
                mainAxisSize: MainAxisSize.min,
                children: <Widget>[
                  Icon(icon, size: 14, color: on ? _neon : Colors.white54),
                  const SizedBox(width: 4),
                  Text(
                    label,
                    style: TextStyle(
                      color: on ? _neon : Colors.white70,
                      fontSize: 11,
                      fontWeight: on ? FontWeight.bold : FontWeight.normal,
                    ),
                  ),
                ],
              ),
            ),
          ),
        ),
      );
    }

    return Padding(
      padding: const EdgeInsets.fromLTRB(6, 4, 6, 2),
      child: Row(
        children: <Widget>[
          one(kListenTabGenres, 'Por géneros', Icons.library_music),
          const SizedBox(width: 6),
          one(kListenTabFolders, 'Por carpetas', Icons.folder_open),
        ],
      ),
    );
  }
}

/// Navegador de carpetas de ReGenial con "Reproducir carpeta en Shuffle".
class FolderListenPanel extends ConsumerWidget {
  const FolderListenPanel({super.key, this.onPlayed});

  /// Movil: cierra la hoja despues de sonar.
  final VoidCallback? onPlayed;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final VibeHubState s = ref.watch(vibeHubProvider);
    final VibeHubNotifier n = ref.read(vibeHubProvider.notifier);
    final String root = folderListenRoot();
    String dir = s.folderBrowse ?? root;
    if (!dir.toLowerCase().startsWith(root.toLowerCase()) ||
        !Directory(dir).existsSync()) {
      dir = root;
    }
    // Solo Radio reproduce la carpeta abierta aunque no tenga subcarpetas;
    // Fiesta y Automix siempre muestran carpetas para escoger.
    final bool radio = ref.watch(hubRadioModeProvider);
    dir = folderViewDir(root: root, dir: dir, radio: radio);
    // Automix y Fiesta dentro de una madre: subcarpetas con ✓/✗.
    final bool motherView = !radio && dir != root;
    AsyncValue<List<FolderCardInfo>> kids = ref.watch(
      folderChildrenProvider(dir),
    );
    String listDir = dir;
    if (!radio && kids.hasValue) {
      listDir = folderListDir(
        root: root,
        dir: dir,
        radio: false,
        leaf: kids.requireValue.isEmpty,
      );
      if (listDir != dir) {
        kids = ref.watch(folderChildrenProvider(listDir));
      }
    }
    final int? total = ref.watch(folderTrackCountProvider(dir)).value;
    final List<MapEntry<String, String>> crumbs = folderCrumbs(root, dir);
    final String name = crumbs.last.key;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: <Widget>[
        Padding(
          padding: const EdgeInsets.fromLTRB(8, 4, 8, 2),
          child: Wrap(
            crossAxisAlignment: WrapCrossAlignment.center,
            children: <Widget>[
              for (int i = 0; i < crumbs.length; i++) ...<Widget>[
                if (i > 0)
                  const Text(
                    ' › ',
                    style: TextStyle(color: Colors.white38, fontSize: 11),
                  ),
                InkWell(
                  key: Key('folder-crumb-$i'),
                  onTap: () => unawaited(
                    n.setFolderBrowse(i == 0 ? null : crumbs[i].value),
                  ),
                  child: Text(
                    crumbs[i].key,
                    style: TextStyle(
                      color: i == crumbs.length - 1 ? _neon : Colors.white70,
                      fontSize: 11,
                      fontWeight: i == crumbs.length - 1
                          ? FontWeight.bold
                          : FontWeight.normal,
                    ),
                  ),
                ),
              ],
            ],
          ),
        ),
        const Divider(height: 1, color: Colors.white10),
        Expanded(
          child: kids.when(
            loading: () => const Center(
              child: SizedBox(
                width: 22,
                height: 22,
                child: CircularProgressIndicator(strokeWidth: 2),
              ),
            ),
            error: (Object e, StackTrace _) => const Center(
              child: Text(
                'No se pudo leer la carpeta',
                style: TextStyle(color: Colors.white38, fontSize: 11),
              ),
            ),
            data: (List<FolderCardInfo> list) => list.isEmpty
                ? Center(
                    child: Padding(
                      padding: const EdgeInsets.all(12),
                      child: Text(
                        radio
                            ? 'Sin subcarpetas: reproduce esta carpeta'
                            : 'No hay carpetas con audio para escoger aquí',
                        textAlign: TextAlign.center,
                        style: const TextStyle(
                          color: Colors.white38,
                          fontSize: 11,
                        ),
                      ),
                    ),
                  )
                : ListView(
                    padding: const EdgeInsets.symmetric(vertical: 4),
                    children: <Widget>[
                      if (listDir != dir)
                        Padding(
                          key: const Key('folder-siblings-hint'),
                          padding: const EdgeInsets.fromLTRB(16, 4, 16, 4),
                          child: Text(
                            'Esta carpeta no tiene subcarpetas. Otras en ${listDir.split(Platform.pathSeparator).last}:',
                            style: const TextStyle(
                              color: Colors.white38,
                              fontSize: 11,
                            ),
                          ),
                        ),
                      if (motherView && listDir == dir)
                        for (final FolderCardInfo c in list)
                          _MotherSubRow(
                            info: c,
                            excluded: n.motherSubOff(dir, c.path),
                            onTap: () =>
                                unawaited(n.toggleMotherSub(dir, c.path)),
                          )
                      else
                      for (final FolderCardInfo c in list)
                        ListTile(
                          key: Key('folder-row-${c.name}'),
                          dense: true,
                          visualDensity: VisualDensity.compact,
                          leading: const Icon(
                            Icons.folder,
                            color: Colors.white54,
                            size: 20,
                          ),
                          title: Text(
                            c.name,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: const TextStyle(
                              color: Colors.white,
                              fontSize: 13,
                            ),
                          ),
                          subtitle: Text(
                            c.count == 1 ? '1 canción' : '${c.count} canciones',
                            style: const TextStyle(
                              color: Colors.white54,
                              fontSize: 10,
                            ),
                          ),
                          trailing: radio
                              ? const Icon(
                                  Icons.chevron_right,
                                  color: Colors.white38,
                                )
                              : IconButton(
                                  key: Key('folder-play-${c.name}'),
                                  tooltip: 'Escuchar ${c.name} completa',
                                  icon: const Icon(
                                    Icons.play_circle_fill,
                                    color: _neon,
                                  ),
                                  onPressed: s.busy
                                      ? null
                                      : () async {
                                          final int got = await n
                                              .playMotherFolder(c.path);
                                          if (got > 0) onPlayed?.call();
                                        },
                                ),
                          onTap: () => unawaited(n.setFolderBrowse(c.path)),
                        ),
                    ],
                  ),
          ),
        ),
        if (s.folderMessage != null)
          Container(
            key: const Key('folder-queue-end-msg'),
            margin: const EdgeInsets.fromLTRB(8, 4, 8, 0),
            padding: const EdgeInsets.all(8),
            decoration: BoxDecoration(
              color: GatoMixTheme.fire.withValues(alpha: 0.12),
              border: Border.all(color: GatoMixTheme.fire),
              borderRadius: BorderRadius.circular(8),
            ),
            child: Text(
              s.folderMessage!,
              style: const TextStyle(color: Colors.white, fontSize: 12),
            ),
          )
        else if (s.message != null)
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 2),
            child: Text(
              s.message!,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: const TextStyle(color: Colors.white54, fontSize: 10),
            ),
          ),
        if (motherView)
          Padding(
            padding: const EdgeInsets.fromLTRB(8, 6, 8, 8),
            child: SizedBox(
              height: 48,
              child: ElevatedButton.icon(
                key: const Key('folder-play-mother'),
                onPressed: s.busy || total == 0
                    ? null
                    : () async {
                        final int got = await n.playMotherFolder(dir);
                        if (got > 0) onPlayed?.call();
                      },
                icon: const Icon(Icons.queue_music, size: 20),
                label: FittedBox(
                  fit: BoxFit.scaleDown,
                  child: Text(
                    total == null
                        ? 'Escuchar $name completa'
                        : 'Escuchar $name completa (${listDir == dir && kids.hasValue ? motherIncludedCount(total, kids.requireValue, (String p) => n.motherSubOff(dir, p)) : total})',
                    maxLines: 1,
                    style: const TextStyle(fontSize: 12),
                  ),
                ),
                style: ElevatedButton.styleFrom(
                  backgroundColor: _neon,
                  foregroundColor: Colors.black,
                  padding: const EdgeInsets.symmetric(horizontal: 8),
                ),
              ),
            ),
          )
        else if (radio)
        Padding(
          padding: const EdgeInsets.fromLTRB(8, 6, 8, 8),
          child: SizedBox(
            height: 48,
            child: ElevatedButton.icon(
              key: const Key('folder-play-shuffle'),
              onPressed: s.busy || total == 0
                  ? null
                  : () async {
                      final int got = await n.playFolderShuffle(dir);
                      if (got > 0) onPlayed?.call();
                    },
              icon: s.busy
                  ? const SizedBox(
                      width: 14,
                      height: 14,
                      child: CircularProgressIndicator(strokeWidth: 2),
                    )
                  : const Icon(Icons.shuffle, size: 20),
              label: FittedBox(
                fit: BoxFit.scaleDown,
                child: Text(
                  total == null
                      ? 'Reproducir carpeta en Shuffle'
                      : 'Reproducir carpeta en Shuffle · $name ($total)',
                  maxLines: 1,
                  style: const TextStyle(fontSize: 12),
                ),
              ),
              style: ElevatedButton.styleFrom(
                backgroundColor: _neon,
                foregroundColor: Colors.black,
                padding: const EdgeInsets.symmetric(horizontal: 8),
              ),
            ),
          ),
        ),
      ],
    );
  }
}

/// Subcarpeta de una madre (Automix y Fiesta): ✓ entra a la cola, ✗ no.
class _MotherSubRow extends StatelessWidget {
  const _MotherSubRow({
    required this.info,
    required this.excluded,
    required this.onTap,
  });

  final FolderCardInfo info;
  final bool excluded;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    return ListTile(
      key: Key('folder-sub-${info.name}'),
      dense: true,
      visualDensity: VisualDensity.compact,
      leading: Icon(
        excluded ? Icons.cancel : Icons.check_circle,
        key: Key(excluded ? 'folder-sub-off-${info.name}' : 'folder-sub-on-${info.name}'),
        color: excluded ? GatoMixTheme.fire : _neon,
        size: 22,
      ),
      title: Text(
        info.name,
        maxLines: 1,
        overflow: TextOverflow.ellipsis,
        style: TextStyle(
          color: excluded ? Colors.white38 : Colors.white,
          fontSize: 13,
          decoration: excluded ? TextDecoration.lineThrough : null,
        ),
      ),
      subtitle: Text(
        '${info.count == 1 ? '1 canción' : '${info.count} canciones'}'
        '${excluded ? ' · fuera' : ''}',
        style: const TextStyle(color: Colors.white54, fontSize: 10),
      ),
      onTap: onTap,
    );
  }
}
