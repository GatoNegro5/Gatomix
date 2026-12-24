part of 'vibe_hub_view.dart';

/// DIF-72 (Gabriel 2026-12-09): Android. La hoja del 70 % de "Estaciones &
/// Géneros" era tan chica que no se veían ni las carpetas ni los géneros.
/// Esta es otra forma de escoger: una página a pantalla completa estilo
/// Explorar de Spotify, para usarla casi sin mirar.
///
/// - Pestañas grandes: Géneros | Carpetas.
/// - Géneros: tarjeta /DESCUBRE aparte y una cuadrícula de tarjetas de
///   colores (nombre y cantidad). Un toque = el Play de siempre de la
///   estación (`tapStation`). "Ajustar" (o mantener pulsada la tarjeta) abre
///   los sub-géneros como fichas de 48 dp, con Reiniciar lista.
/// - Carpetas: filas grandes; tocar la fila reproduce la carpeta en Shuffle
///   (`playFolderShuffle`) y la flecha la abre (`setFolderBrowse`).
///
/// Solo es interfaz: llama las acciones que ya existen del Hub. Windows,
/// macOS e iPhone siguen con la hoja de siempre.

/// Rótulo de cantidad de una tarjeta o carpeta.
String androidStationCountLabel(int n) => n == 1 ? '1 canción' : '$n canciones';

/// Colores de las tarjetas: solo los del tema de GatoMix.
const List<Color> _androidAccents = <Color>[
  GatoMixTheme.fire,
  GatoMixTheme.deckA,
  GatoMixTheme.statusReady,
  GatoMixTheme.ember,
  GatoMixTheme.techCyan,
];

/// Pantalla completa para escoger estación o carpeta (Android).
Future<void> showAndroidStationPicker(BuildContext context) {
  return Navigator.of(context).push<void>(
    MaterialPageRoute<void>(
      fullscreenDialog: true,
      builder: (BuildContext _) => const AndroidStationPicker(),
    ),
  );
}

class AndroidStationPicker extends ConsumerStatefulWidget {
  const AndroidStationPicker({super.key});

  @override
  ConsumerState<AndroidStationPicker> createState() =>
      _AndroidStationPickerState();
}

class _AndroidStationPickerState extends ConsumerState<AndroidStationPicker> {
  StationChecks? _checks;
  String? _followed;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) ref.read(vibeHubProvider.notifier).refresh();
    });
  }

  void _close() {
    if (mounted) Navigator.of(context).maybePop();
  }

  /// Los vistos de cada estación (mismos que el panel de escritorio).
  StationChecks _checksFor(VibeHubState s, VibeHubNotifier n) {
    final StationChecks? c = _checks;
    if (c != null) {
      c.updateStations(s.stations);
      final String? act = s.activeStation;
      if (act != null && act != _followed) {
        _followed = act;
        c.follow(act, saved: n.stationSession(act)?.subGenresChecked);
      }
      return c;
    }
    _followed = s.activeStation;
    final String? key = n.savedActiveStation();
    final StationChecks fresh = StationChecks(s.stations)
      ..seed(
        key: key,
        saved: key == null ? null : n.stationSession(key)?.subGenresChecked,
      );
    if (s.stations.isNotEmpty) _checks = fresh;
    return fresh;
  }

  /// Un toque: el Play de la estación (pausa/reanuda la que suena).
  Future<void> _tapPlay(GenreStation st) async {
    final VibeHubNotifier n = ref.read(vibeHubProvider.notifier);
    final StationChecks checks = _checksFor(ref.read(vibeHubProvider), n);
    final List<String> subs = stationTapSubs(
      st,
      checks.picked(st.key),
      n.stationSession(st.key)?.subGenresChecked,
    );
    final int got = await n.tapStation(st.key, subs);
    if (got > 0) _close();
  }

  Future<void> _openAdjust(GenreStation st) async {
    final VibeHubNotifier n = ref.read(vibeHubProvider.notifier);
    final StationChecks checks = _checksFor(ref.read(vibeHubProvider), n);
    checks.follow(st.key, saved: n.stationSession(st.key)?.subGenresChecked);
    await showModalBottomSheet<void>(
      context: context,
      isScrollControlled: true,
      useSafeArea: true,
      backgroundColor: GatoMixTheme.bgPanel,
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(24)),
      ),
      builder: (BuildContext sheetCtx) => _AndroidAdjustSheet(
        station: st,
        checks: checks,
        onPlayed: () {
          Navigator.of(sheetCtx).pop();
          _close();
        },
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final VibeHubState s = ref.watch(vibeHubProvider);
    final VibeHubNotifier n = ref.read(vibeHubProvider.notifier);
    final bool folders = s.listenTab == kListenTabFolders;
    return Scaffold(
      key: const Key('android-station-picker'),
      backgroundColor: GatoMixTheme.bgDark,
      appBar: AppBar(
        backgroundColor: GatoMixTheme.bgPanel,
        foregroundColor: Colors.white,
        elevation: 0,
        automaticallyImplyLeading: false,
        titleSpacing: 0,
        leading: IconButton(
          key: const Key('android-picker-close'),
          tooltip: 'Cerrar',
          iconSize: 28,
          constraints: const BoxConstraints.tightFor(width: 56, height: 56),
          icon: const Icon(Icons.close),
          onPressed: _close,
        ),
        title: const Text(
          'Escoge qué escuchar',
          maxLines: 1,
          overflow: TextOverflow.ellipsis,
          style: TextStyle(fontSize: 22, fontWeight: FontWeight.bold),
        ),
      ),
      body: SafeArea(
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: <Widget>[
            _tabs(s, n),
            const Padding(
              padding: EdgeInsets.symmetric(horizontal: 12),
              child: Align(
                alignment: Alignment.centerLeft,
                child: IncludeDownloadsToggle(),
              ),
            ),
            if (s.busy)
              const LinearProgressIndicator(
                minHeight: 3,
                color: GatoMixTheme.fire,
                backgroundColor: Colors.transparent,
              ),
            Expanded(child: folders ? _foldersView(s, n) : _genresView(s, n)),
            if (!folders && s.message != null)
              Padding(
                padding: const EdgeInsets.fromLTRB(16, 4, 16, 8),
                child: Text(
                  s.message!,
                  key: const Key('android-picker-message'),
                  maxLines: 2,
                  overflow: TextOverflow.ellipsis,
                  style: const TextStyle(color: Colors.white70, fontSize: 14),
                ),
              ),
          ],
        ),
      ),
    );
  }

  Widget _tabs(VibeHubState s, VibeHubNotifier n) {
    Widget one(String t, String label, IconData icon) {
      final bool on = s.listenTab == t;
      return Expanded(
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 4),
          child: Material(
            color: on
                ? GatoMixTheme.fire.withValues(alpha: 0.2)
                : Colors.white10,
            shape: RoundedRectangleBorder(
              borderRadius: BorderRadius.circular(28),
              side: BorderSide(
                color: on ? GatoMixTheme.fire : Colors.transparent,
                width: 2,
              ),
            ),
            child: InkWell(
              key: Key('android-tab-$t'),
              borderRadius: BorderRadius.circular(28),
              onTap: () => unawaited(n.setListenTab(t)),
              child: SizedBox(
                height: 56,
                child: Center(
                  child: FittedBox(
                    fit: BoxFit.scaleDown,
                    child: Row(
                      mainAxisSize: MainAxisSize.min,
                      children: <Widget>[
                        Icon(
                          icon,
                          size: 24,
                          color: on ? GatoMixTheme.fire : Colors.white70,
                        ),
                        const SizedBox(width: 8),
                        Text(
                          label,
                          style: TextStyle(
                            fontSize: 18,
                            fontWeight: FontWeight.bold,
                            color: on ? GatoMixTheme.fire : Colors.white,
                          ),
                        ),
                      ],
                    ),
                  ),
                ),
              ),
            ),
          ),
        ),
      );
    }

    return Padding(
      padding: const EdgeInsets.fromLTRB(8, 8, 8, 4),
      child: Row(
        children: <Widget>[
          one(kListenTabGenres, 'Géneros', Icons.library_music),
          one(kListenTabFolders, 'Carpetas', Icons.folder),
        ],
      ),
    );
  }

  // ---------------------------------------------------------------- Géneros

  Widget _genresView(VibeHubState s, VibeHubNotifier n) {
    _checksFor(s, n);
    final bool livePlaying = ref.watch(stationLivePlayingProvider);
    final bool empty = s.stations.isEmpty;
    return CustomScrollView(
      slivers: <Widget>[
        SliverToBoxAdapter(child: _descubreCard()),
        if (empty)
          SliverToBoxAdapter(
            child: Padding(
              padding: const EdgeInsets.all(24),
              child: Center(
                child: s.loading
                    ? const SizedBox(
                        width: 28,
                        height: 28,
                        child: CircularProgressIndicator(strokeWidth: 3),
                      )
                    : const Text(
                        'Sin estaciones en la carpeta de música',
                        textAlign: TextAlign.center,
                        style: TextStyle(color: Colors.white60, fontSize: 16),
                      ),
              ),
            ),
          )
        else
          SliverPadding(
            padding: const EdgeInsets.fromLTRB(12, 6, 12, 16),
            sliver: SliverGrid(
              gridDelegate: const SliverGridDelegateWithMaxCrossAxisExtent(
                maxCrossAxisExtent: 240,
                mainAxisExtent: 196,
                mainAxisSpacing: 12,
                crossAxisSpacing: 12,
              ),
              delegate: SliverChildBuilderDelegate((BuildContext _, int i) {
                final GenreStation st = s.stations[i];
                return _stationCard(st, i, s, livePlaying);
              }, childCount: s.stations.length),
            ),
          ),
      ],
    );
  }

  Widget _descubreCard() {
    final int pending = ref.watch(
      curatorProvider.select((s) => s.pending.length),
    );
    return Padding(
      padding: const EdgeInsets.fromLTRB(12, 6, 12, 6),
      child: Material(
        color: Colors.transparent,
        child: Ink(
          decoration: BoxDecoration(
            borderRadius: BorderRadius.circular(20),
            gradient: LinearGradient(
              colors: <Color>[
                Color.lerp(GatoMixTheme.bgPanel, GatoMixTheme.fire, 0.5)!,
                GatoMixTheme.bgPanel,
              ],
            ),
            border: Border.all(
              color: pending > 0 ? GatoMixTheme.fire : Colors.white12,
              width: pending > 0 ? 2 : 1,
            ),
          ),
          child: InkWell(
            key: const Key('android-descubre-card'),
            borderRadius: BorderRadius.circular(20),
            onTap: () => unawaited(DescubreStationCard(onPlayed: _close)._play(ref)),
            child: ConstrainedBox(
              constraints: const BoxConstraints(minHeight: 84),
              child: Padding(
                padding: const EdgeInsets.fromLTRB(14, 10, 10, 10),
                child: Row(
                  children: <Widget>[
                    const Icon(Icons.explore, size: 40, color: Colors.white),
                    const SizedBox(width: 12),
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        mainAxisSize: MainAxisSize.min,
                        children: <Widget>[
                          const Text(
                            '/DESCUBRE',
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: TextStyle(
                              color: Colors.white,
                              fontWeight: FontWeight.bold,
                              fontSize: 20,
                            ),
                          ),
                          Text(
                            descubreCountLabel(pending),
                            key: const Key('android-descubre-count'),
                            maxLines: 2,
                            overflow: TextOverflow.ellipsis,
                            style: const TextStyle(
                              color: Colors.white70,
                              fontSize: 14,
                            ),
                          ),
                        ],
                      ),
                    ),
                    const SizedBox(width: 8),
                    OutlinedButton.icon(
                      key: const Key('android-descubre-inbox'),
                      onPressed: () => showCuratorInbox(context),
                      icon: const Icon(Icons.fact_check_outlined, size: 20),
                      label: Text(
                        descubreReviewLabel(pending),
                        style: const TextStyle(fontSize: 16),
                      ),
                      style: OutlinedButton.styleFrom(
                        foregroundColor: Colors.white,
                        side: const BorderSide(color: Colors.white54),
                        minimumSize: const Size(48, 48),
                        padding: const EdgeInsets.symmetric(horizontal: 12),
                      ),
                    ),
                  ],
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }

  Widget _stationCard(
    GenreStation st,
    int index,
    VibeHubState s,
    bool livePlaying,
  ) {
    final bool active = st.key == s.activeStation;
    final bool playing = active && livePlaying;
    final Color accent = _androidAccents[index % _androidAccents.length];
    return Material(
      color: Colors.transparent,
      child: Ink(
        decoration: BoxDecoration(
          borderRadius: BorderRadius.circular(20),
          gradient: LinearGradient(
            begin: Alignment.topLeft,
            end: Alignment.bottomRight,
            colors: <Color>[
              Color.lerp(GatoMixTheme.bgPanel, accent, 0.8)!,
              Color.lerp(GatoMixTheme.bgPanel, accent, 0.35)!,
            ],
          ),
          border: Border.all(
            color: active ? Colors.white : Colors.white12,
            width: active ? 3 : 1,
          ),
        ),
        child: InkWell(
          key: Key('android-st-${st.key}'),
          borderRadius: BorderRadius.circular(20),
          onTap: () => unawaited(_tapPlay(st)),
          onLongPress: () => unawaited(_openAdjust(st)),
          child: Padding(
            padding: const EdgeInsets.fromLTRB(14, 12, 8, 4),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: <Widget>[
                Row(
                  children: <Widget>[
                    Icon(
                      playing
                          ? Icons.pause_circle_filled
                          : Icons.play_circle_fill,
                      size: 40,
                      color: Colors.white,
                    ),
                    if (active) ...<Widget>[
                      const SizedBox(width: 6),
                      Flexible(
                        child: FittedBox(
                          fit: BoxFit.scaleDown,
                          child: Container(
                            key: Key('android-mark-${st.key}'),
                            padding: const EdgeInsets.symmetric(
                              horizontal: 8,
                              vertical: 3,
                            ),
                            decoration: BoxDecoration(
                              color: Colors.white,
                              borderRadius: BorderRadius.circular(12),
                            ),
                            child: Text(
                              playing ? 'SONANDO' : 'ACTIVA',
                              style: const TextStyle(
                                color: Colors.black,
                                fontSize: 12,
                                fontWeight: FontWeight.bold,
                              ),
                            ),
                          ),
                        ),
                      ),
                    ],
                  ],
                ),
                Expanded(
                  child: LayoutBuilder(
                    builder: (BuildContext _, BoxConstraints box) => Align(
                      alignment: Alignment.bottomLeft,
                      child: FittedBox(
                        fit: BoxFit.scaleDown,
                        alignment: Alignment.bottomLeft,
                        child: ConstrainedBox(
                          constraints: BoxConstraints(maxWidth: box.maxWidth),
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            mainAxisSize: MainAxisSize.min,
                            children: <Widget>[
                              Text(
                                st.title,
                                maxLines: 2,
                                overflow: TextOverflow.ellipsis,
                                style: const TextStyle(
                                  color: Colors.white,
                                  fontWeight: FontWeight.bold,
                                  fontSize: 20,
                                  height: 1.15,
                                ),
                              ),
                              Text(
                                androidStationCountLabel(st.count),
                                maxLines: 1,
                                style: const TextStyle(
                                  color: Colors.white70,
                                  fontSize: 14,
                                ),
                              ),
                            ],
                          ),
                        ),
                      ),
                    ),
                  ),
                ),
                SizedBox(
                  height: 48,
                  child: Align(
                    alignment: Alignment.centerLeft,
                    child: TextButton.icon(
                      key: Key('android-adjust-${st.key}'),
                      onPressed: () => unawaited(_openAdjust(st)),
                      icon: const Icon(Icons.tune, size: 22),
                      label: const Text(
                        'Ajustar',
                        style: TextStyle(
                          fontSize: 16,
                          fontWeight: FontWeight.bold,
                        ),
                      ),
                      style: TextButton.styleFrom(
                        foregroundColor: Colors.white,
                        minimumSize: const Size(48, 48),
                        padding: const EdgeInsets.symmetric(horizontal: 8),
                      ),
                    ),
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }

  // --------------------------------------------------------------- Carpetas

  Widget _foldersView(VibeHubState s, VibeHubNotifier n) {
    final String root = folderListenRoot();
    String dir = s.folderBrowse ?? root;
    if (!dir.toLowerCase().startsWith(root.toLowerCase()) ||
        !Directory(dir).existsSync()) {
      dir = root;
    }
    // Solo Radio reproduce la carpeta abierta aunque no tenga subcarpetas;
    // en Fiesta y Automix una hoja deja ver las carpetas de su madre.
    final bool radio = ref.watch(hubRadioModeProvider);
    // 2026-12-09 (Gabriel pt691u): Automix y Fiesta ven solo carpetas madre
    // y, dentro de una, sus subcarpetas con ✓/✗ (cola completa de la madre).
    dir = folderViewDir(root: root, dir: dir, radio: radio);
    final bool motherView = !radio && dir != root;
    var kids = ref.watch(folderChildrenProvider(dir));
    String listDir = dir;
    if (!radio && kids.hasValue) {
      listDir = folderListDir(
        root: root,
        dir: dir,
        radio: false,
        leaf: kids.requireValue.isEmpty,
      );
      if (listDir != dir) kids = ref.watch(folderChildrenProvider(listDir));
    }
    final int? total = ref.watch(folderTrackCountProvider(dir)).value;
    final bool subsView = motherView && listDir == dir;
    bool isOff(String p) => motherView && n.motherSubOff(dir, p);
    final int? included = total == null || !subsView || !kids.hasValue
        ? total
        : motherIncludedCount(total, kids.requireValue, isOff);
    final List<MapEntry<String, String>> crumbs = folderCrumbs(root, dir);
    final bool atRoot = dir == root;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: <Widget>[
        SizedBox(
          height: 56,
          child: ListView(
            scrollDirection: Axis.horizontal,
            padding: const EdgeInsets.symmetric(horizontal: 8),
            children: <Widget>[
              for (int i = 0; i < crumbs.length; i++) ...<Widget>[
                if (i > 0)
                  const Padding(
                    padding: EdgeInsets.symmetric(vertical: 16),
                    child: Icon(Icons.chevron_right, color: Colors.white38),
                  ),
                TextButton(
                  key: Key('android-crumb-$i'),
                  onPressed: () => unawaited(
                    n.setFolderBrowse(i == 0 ? null : crumbs[i].value),
                  ),
                  style: TextButton.styleFrom(
                    minimumSize: const Size(48, 48),
                    foregroundColor: i == crumbs.length - 1
                        ? GatoMixTheme.fire
                        : Colors.white70,
                  ),
                  child: Text(
                    crumbs[i].key,
                    style: TextStyle(
                      fontSize: 16,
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
        if (!atRoot)
          Padding(
            padding: const EdgeInsets.fromLTRB(12, 0, 12, 8),
            child: SizedBox(
              height: 56,
              child: FilledButton.icon(
                key: const Key('android-folder-play-here'),
                onPressed: s.busy || total == 0
                    ? null
                    : () async {
                        final int got = radio
                            ? await n.playFolderShuffle(dir)
                            : await n.playMotherFolder(dir);
                        if (got > 0) _close();
                      },
                icon: Icon(
                  radio ? Icons.shuffle : Icons.queue_music,
                  size: 24,
                ),
                label: FittedBox(
                  fit: BoxFit.scaleDown,
                  child: Text(
                    !radio
                        ? (included == null
                              ? 'Escuchar completa'
                              : 'Escuchar completa (${androidStationCountLabel(included)})')
                        : total == null
                        ? 'Reproducir esta carpeta en Shuffle'
                        : 'Reproducir esta carpeta (${androidStationCountLabel(total)})',
                    maxLines: 1,
                    style: const TextStyle(
                      fontSize: 16,
                      fontWeight: FontWeight.bold,
                    ),
                  ),
                ),
                style: FilledButton.styleFrom(
                  backgroundColor: GatoMixTheme.fire,
                  foregroundColor: Colors.black,
                ),
              ),
            ),
          ),
        Expanded(
          child: kids.when(
            loading: () => const Center(
              child: SizedBox(
                width: 28,
                height: 28,
                child: CircularProgressIndicator(strokeWidth: 3),
              ),
            ),
            error: (Object e, StackTrace _) => const Center(
              child: Text(
                'No se pudo leer la carpeta',
                style: TextStyle(color: Colors.white60, fontSize: 16),
              ),
            ),
            data: (list) => list.isEmpty
                ? Center(
                    child: Padding(
                      padding: const EdgeInsets.all(24),
                      child: Text(
                        radio
                            ? 'Sin subcarpetas: reproduce esta carpeta'
                            : 'No hay carpetas con audio para escoger aquí',
                        textAlign: TextAlign.center,
                        style: const TextStyle(
                          color: Colors.white60,
                          fontSize: 16,
                        ),
                      ),
                    ),
                  )
                : ListView(
                    padding: const EdgeInsets.fromLTRB(12, 0, 12, 16),
                    children: <Widget>[
                      for (final c in list)
                        if (subsView)
                          _motherSubRow(
                            name: c.name,
                            count: c.count,
                            off: isOff(c.path),
                            onTap: () =>
                                unawaited(n.toggleMotherSub(dir, c.path)),
                          )
                        else
                          _folderRow(
                            name: c.name,
                            path: c.path,
                            count: c.count,
                            n: n,
                            mother: !radio,
                          ),
                    ],
                  ),
          ),
        ),
        if (s.folderMessage != null)
          Container(
            key: const Key('android-folder-queue-end-msg'),
            margin: const EdgeInsets.fromLTRB(12, 4, 12, 8),
            padding: const EdgeInsets.all(12),
            decoration: BoxDecoration(
              color: GatoMixTheme.fire.withValues(alpha: 0.12),
              border: Border.all(color: GatoMixTheme.fire),
              borderRadius: BorderRadius.circular(12),
            ),
            child: Text(
              s.folderMessage!,
              style: const TextStyle(color: Colors.white, fontSize: 14),
            ),
          )
        else if (s.message != null)
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 4, 16, 8),
            child: Text(
              s.message!,
              key: const Key('android-picker-message'),
              maxLines: 2,
              overflow: TextOverflow.ellipsis,
              style: const TextStyle(color: Colors.white70, fontSize: 14),
            ),
          ),
      ],
    );
  }

  Widget _folderRow({
    required String name,
    required String path,
    required int count,
    required VibeHubNotifier n,
    bool mother = false,
  }) {
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 4),
      child: Material(
        color: Colors.white10,
        borderRadius: BorderRadius.circular(16),
        clipBehavior: Clip.antiAlias,
        child: IntrinsicHeight(
          child: Row(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: <Widget>[
              Expanded(
                child: InkWell(
                  key: Key('android-folder-$name'),
                  onTap: () async {
                    final int got = mother
                        ? await n.playMotherFolder(path)
                        : await n.playFolderShuffle(path);
                    if (got > 0) _close();
                  },
                  child: ConstrainedBox(
                    constraints: const BoxConstraints(minHeight: 72),
                    child: Padding(
                      padding: const EdgeInsets.fromLTRB(14, 8, 8, 8),
                      child: Row(
                        children: <Widget>[
                          const Icon(
                            Icons.folder,
                            size: 36,
                            color: GatoMixTheme.ember,
                          ),
                          const SizedBox(width: 12),
                          Expanded(
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              mainAxisSize: MainAxisSize.min,
                              children: <Widget>[
                                Text(
                                  name,
                                  maxLines: 2,
                                  overflow: TextOverflow.ellipsis,
                                  style: const TextStyle(
                                    color: Colors.white,
                                    fontWeight: FontWeight.bold,
                                    fontSize: 18,
                                  ),
                                ),
                                Text(
                                  '${androidStationCountLabel(count)} · toca para escuchar',
                                  maxLines: 2,
                                  overflow: TextOverflow.ellipsis,
                                  style: const TextStyle(
                                    color: Colors.white60,
                                    fontSize: 14,
                                  ),
                                ),
                              ],
                            ),
                          ),
                        ],
                      ),
                    ),
                  ),
                ),
              ),
              InkWell(
                key: Key('android-folder-open-$name'),
                onTap: () => unawaited(n.setFolderBrowse(path)),
                child: const SizedBox(
                  width: 56,
                  child: Tooltip(
                    message: 'Abrir carpeta',
                    child: Icon(
                      Icons.chevron_right,
                      size: 32,
                      color: Colors.white70,
                    ),
                  ),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }

  /// Subcarpeta de una madre (Automix y Fiesta): fila grande; tocar alterna
  /// ✓ (entra a la cola) / ✗ (fuera).
  Widget _motherSubRow({
    required String name,
    required int count,
    required bool off,
    required VoidCallback onTap,
  }) {
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 4),
      child: Material(
        color: off ? Colors.white10 : GatoMixTheme.fire.withValues(alpha: 0.16),
        borderRadius: BorderRadius.circular(16),
        clipBehavior: Clip.antiAlias,
        child: InkWell(
          key: Key('android-sub-$name'),
          onTap: onTap,
          child: ConstrainedBox(
            constraints: const BoxConstraints(minHeight: 64),
            child: Padding(
              padding: const EdgeInsets.fromLTRB(14, 8, 14, 8),
              child: Row(
                children: <Widget>[
                  Icon(
                    off ? Icons.cancel : Icons.check_circle,
                    key: Key(off ? 'android-sub-off-$name' : 'android-sub-on-$name'),
                    size: 32,
                    color: off ? Colors.white38 : GatoMixTheme.fire,
                  ),
                  const SizedBox(width: 12),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      mainAxisSize: MainAxisSize.min,
                      children: <Widget>[
                        Text(
                          name,
                          maxLines: 2,
                          overflow: TextOverflow.ellipsis,
                          style: TextStyle(
                            color: off ? Colors.white38 : Colors.white,
                            fontWeight: FontWeight.bold,
                            fontSize: 17,
                            decoration: off
                                ? TextDecoration.lineThrough
                                : null,
                          ),
                        ),
                        Text(
                          off
                              ? '${androidStationCountLabel(count)} · fuera de la cola'
                              : '${androidStationCountLabel(count)} · en la cola',
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: const TextStyle(
                            color: Colors.white60,
                            fontSize: 14,
                          ),
                        ),
                      ],
                    ),
                  ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}

/// Sub-géneros de una estación en fichas grandes (mínimo 48 dp), con
/// Reiniciar lista y el Play con los géneros marcados.
class _AndroidAdjustSheet extends ConsumerStatefulWidget {
  const _AndroidAdjustSheet({
    required this.station,
    required this.checks,
    required this.onPlayed,
  });

  final GenreStation station;
  final StationChecks checks;
  final VoidCallback onPlayed;

  @override
  ConsumerState<_AndroidAdjustSheet> createState() =>
      _AndroidAdjustSheetState();
}

class _AndroidAdjustSheetState extends ConsumerState<_AndroidAdjustSheet> {
  bool _empty = false;

  /// En la estación que suena, marcar/desmarcar filtra la cola en vivo
  /// (igual que el panel de escritorio).
  void _liveFilter(VibeHubState s, VibeHubNotifier n) {
    final GenreStation st = widget.station;
    if (st.key != s.activeStation) return;
    final List<String> subs = widget.checks.picked(st.key);
    if (subs.isEmpty) return;
    unawaited(n.applyLiveSubFilter(st.key, subs).catchError((Object _) => 0));
  }

  Widget _chip(String g, bool on, VoidCallback onTap) {
    final int c = widget.station.subCounts[g] ?? 0;
    return Material(
      color: on ? GatoMixTheme.fire.withValues(alpha: 0.22) : Colors.white10,
      shape: StadiumBorder(
        side: BorderSide(
          color: on ? GatoMixTheme.fire : Colors.white24,
          width: on ? 2 : 1,
        ),
      ),
      child: InkWell(
        key: Key('android-chip-$g'),
        customBorder: const StadiumBorder(),
        onTap: onTap,
        child: ConstrainedBox(
          constraints: const BoxConstraints(minHeight: 48, minWidth: 48),
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 8),
            child: Row(
              mainAxisSize: MainAxisSize.min,
              children: <Widget>[
                if (on) ...<Widget>[
                  const Icon(Icons.check, size: 20, color: GatoMixTheme.fire),
                  const SizedBox(width: 6),
                ],
                Flexible(
                  child: Text(
                    c > 0 ? '$g · $c' : g,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(
                      color: on ? Colors.white : Colors.white70,
                      fontSize: 16,
                      fontWeight: on ? FontWeight.bold : FontWeight.normal,
                    ),
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final VibeHubState s = ref.watch(vibeHubProvider);
    final VibeHubNotifier n = ref.read(vibeHubProvider.notifier);
    final GenreStation st = widget.station;
    final StationChecks checks = widget.checks;
    final List<String> visSubs = stationVisibleSubs(st.subGenres);
    final bool allOn = checks.picked(st.key).length == visSubs.length;
    final bool progress = n.hasStationProgress(st.key);
    return ConstrainedBox(
      constraints: BoxConstraints(
        maxHeight: MediaQuery.of(context).size.height * 0.92,
      ),
      child: Padding(
        key: const Key('android-adjust-sheet'),
        padding: const EdgeInsets.fromLTRB(16, 8, 16, 12),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: <Widget>[
            Row(
              children: <Widget>[
                Expanded(
                  child: Text(
                    st.title,
                    maxLines: 2,
                    overflow: TextOverflow.ellipsis,
                    style: const TextStyle(
                      color: Colors.white,
                      fontSize: 22,
                      fontWeight: FontWeight.bold,
                    ),
                  ),
                ),
                IconButton(
                  tooltip: 'Cerrar',
                  iconSize: 28,
                  constraints: const BoxConstraints.tightFor(
                    width: 48,
                    height: 48,
                  ),
                  icon: const Icon(Icons.close, color: Colors.white70),
                  onPressed: () => Navigator.of(context).pop(),
                ),
              ],
            ),
            Text(
              '${androidStationCountLabel(st.count)} · marca los géneros que quieres',
              style: const TextStyle(color: Colors.white60, fontSize: 14),
            ),
            const SizedBox(height: 12),
            Flexible(
              child: SingleChildScrollView(
                child: Wrap(
                  spacing: 8,
                  runSpacing: 8,
                  children: <Widget>[
                    for (final String g in visSubs)
                      _chip(g, checks.isOn(st.key, g), () {
                        setState(() {
                          checks.toggleSub(st.key, g);
                          if (checks.any) _empty = false;
                        });
                        _liveFilter(s, n);
                      }),
                  ],
                ),
              ),
            ),
            const SizedBox(height: 8),
            Align(
              alignment: Alignment.centerLeft,
              child: TextButton(
                key: const Key('android-adjust-all'),
                onPressed: () {
                  setState(() {
                    if (allOn) {
                      checks.toggleMaster(st.key);
                    } else {
                      for (final String g in visSubs) {
                        if (!checks.isOn(st.key, g)) checks.toggleSub(st.key, g);
                      }
                      _empty = false;
                    }
                  });
                  _liveFilter(s, n);
                },
                style: TextButton.styleFrom(
                  minimumSize: const Size(48, 48),
                  foregroundColor: Colors.white70,
                ),
                child: Text(
                  allOn ? 'Quitar todos' : 'Marcar todos',
                  style: const TextStyle(fontSize: 16),
                ),
              ),
            ),
            if (_empty)
              const Padding(
                padding: EdgeInsets.only(bottom: 8),
                child: Text(
                  'Marca al menos un género para reproducir',
                  key: Key('android-adjust-empty'),
                  style: TextStyle(color: GatoMixTheme.ember, fontSize: 16),
                ),
              ),
            if (progress)
              Padding(
                padding: const EdgeInsets.only(bottom: 8),
                child: SizedBox(
                  height: 52,
                  child: OutlinedButton.icon(
                    key: const Key('android-adjust-reset'),
                    onPressed: s.busy
                        ? null
                        : () async {
                            await runPersistentListReset(
                              context,
                              () => n.resetStationList(st.key),
                            );
                            if (mounted) setState(() {});
                          },
                    icon: const Icon(Icons.restart_alt, size: 24),
                    label: const Text(
                      kPersistentListResetLabel,
                      style: TextStyle(fontSize: 16),
                    ),
                    style: OutlinedButton.styleFrom(
                      foregroundColor: Colors.white,
                      side: const BorderSide(color: Colors.white38),
                    ),
                  ),
                ),
              ),
            SizedBox(
              height: 56,
              child: FilledButton.icon(
                key: const Key('android-adjust-play'),
                onPressed: s.busy
                    ? null
                    : () async {
                        final List<String> subs = checks.picked(st.key);
                        if (subs.isEmpty) {
                          setState(() => _empty = true);
                          return;
                        }
                        final int got = await n.playStation(st.key, subs);
                        if (got > 0 && mounted) widget.onPlayed();
                      },
                icon: s.busy
                    ? const SizedBox(
                        width: 20,
                        height: 20,
                        child: CircularProgressIndicator(strokeWidth: 2),
                      )
                    : const Icon(Icons.play_arrow, size: 28),
                label: const FittedBox(
                  fit: BoxFit.scaleDown,
                  child: Text(
                    'Reproducir con estos géneros',
                    maxLines: 1,
                    style: TextStyle(fontSize: 18, fontWeight: FontWeight.bold),
                  ),
                ),
                style: FilledButton.styleFrom(
                  backgroundColor: GatoMixTheme.fire,
                  foregroundColor: Colors.black,
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}
