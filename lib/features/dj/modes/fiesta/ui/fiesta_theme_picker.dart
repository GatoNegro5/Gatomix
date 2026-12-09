// DIF-79 (Gabriel t697u, 2026-12-09): lo peor de la fiesta de su hermana
// fue escoger en el telefono. Fiesta en Android escoge asi:
// - Sin musica: cuadros grandes (2 columnas) con cada tema y su cantidad;
//   un toque arranca la fiesta.
// - Sonando: fila fija de temas grandes; un toque cambia de tema (otra
//   estacion) o suma / quita (misma estacion) sin parar la musica; boton
//   Lenta: saca la que suena y nunca vuelve a Fiesta.
// Todo toque mide 56 dp o mas (una mano). Solo llama acciones del Hub.
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:gatomix/providers/livedj_provider.dart';
import 'package:gatomix/providers/theme_provider.dart';

import '../logic/fiesta_themes.dart';

/// Alto minimo de todo lo que se toca (Material pide 48; aqui 56).
const double kFiestaTapMin = 56;

class FiestaThemePicker extends StatelessWidget {
  const FiestaThemePicker({
    super.key,
    required this.themes,
    required this.activeKey,
    required this.activeSubs,
    required this.playing,
    required this.onPlay,
    this.onSlow,
    this.onDance,
  });

  final List<FiestaTheme> themes;
  final String? activeKey;
  final List<String> activeSubs;

  /// Hay una cancion cargada: fila fija en vez de cuadros.
  final bool playing;
  final void Function(String key, List<String> subs) onPlay;

  /// Boton Lenta (null = no se muestra).
  final VoidCallback? onSlow;

  /// DIF-80 boton Bailable: la que suena SIEMPRE entra a Fiesta (lo
  /// contrario de Lenta). null = no se muestra.
  final VoidCallback? onDance;

  void _tap(FiestaTheme t) {
    final List<String>? subs = fiestaTapSubs(
      t,
      activeKey: playing ? activeKey : null,
      activeSubs: playing ? activeSubs : const <String>[],
    );
    if (subs != null) onPlay(t.key, subs);
  }

  @override
  Widget build(BuildContext context) {
    if (themes.isEmpty) {
      // Sonando sin temas: nada (la cola conserva su espacio).
      if (playing) return const SizedBox.shrink();
      return const Padding(
        padding: EdgeInsets.all(12),
        child: Text(
          'No hay temas bailables con 8 canciones o más en tu Música.',
          style: TextStyle(color: Colors.white70, fontSize: 15),
        ),
      );
    }
    return playing ? _strip() : _grid(context);
  }

  Widget _tile(FiestaTheme t, {required bool big}) {
    final bool on =
        playing &&
        fiestaThemeOn(t, activeKey: activeKey, activeSubs: activeSubs);
    return Semantics(
      key: Key('fiesta-on-${t.id}'),
      button: true,
      selected: on,
      label: '${t.label}, ${t.count} canciones',
      child: Material(
        color: on ? GatoMixTheme.fire : GatoMixTheme.bgPanel,
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(14),
          side: BorderSide(color: on ? GatoMixTheme.fire : Colors.white24),
        ),
        child: InkWell(
          key: Key('fiesta-theme-${t.id}'),
          borderRadius: BorderRadius.circular(14),
          onTap: () => _tap(t),
          child: ConstrainedBox(
            constraints: BoxConstraints(
              minHeight: big ? 72 : kFiestaTapMin,
              minWidth: 120,
            ),
            child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 6),
              child: Column(
                mainAxisSize: MainAxisSize.min,
                mainAxisAlignment: MainAxisAlignment.center,
                crossAxisAlignment: CrossAxisAlignment.start,
                children: <Widget>[
                  Text(
                    t.label,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(
                      color: on ? Colors.black : Colors.white,
                      fontWeight: FontWeight.bold,
                      fontSize: big ? 18 : 16,
                    ),
                  ),
                  Text(
                    '${t.count} canciones',
                    maxLines: 1,
                    style: TextStyle(
                      color: on ? Colors.black87 : Colors.white60,
                      fontSize: 12,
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

  Widget _grid(BuildContext context) {
    final double h = MediaQuery.sizeOf(context).height;
    // Hasta 3 filas visibles; el resto se desliza.
    final double maxH = (h * 0.45).clamp(80.0, 3 * 80.0 + 40);
    return ConstrainedBox(
      key: const Key('fiesta-theme-grid'),
      constraints: BoxConstraints(maxHeight: maxH),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: <Widget>[
          const Padding(
            padding: EdgeInsets.fromLTRB(12, 6, 12, 4),
            child: Text(
              'Toca un tema y empieza la fiesta',
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: TextStyle(
                color: Colors.white,
                fontWeight: FontWeight.bold,
                fontSize: 15,
              ),
            ),
          ),
          Flexible(
            child: GridView.builder(
              shrinkWrap: true,
              padding: const EdgeInsets.fromLTRB(10, 0, 10, 8),
              gridDelegate: const SliverGridDelegateWithMaxCrossAxisExtent(
                maxCrossAxisExtent: 220,
                mainAxisExtent: 72,
                crossAxisSpacing: 8,
                mainAxisSpacing: 8,
              ),
              itemCount: themes.length,
              itemBuilder: (BuildContext c, int i) =>
                  _tile(themes[i], big: true),
            ),
          ),
        ],
      ),
    );
  }

  Widget _strip() {
    // Los temas de la estacion que suena van primero: sumar uno queda a
    // un toque, sin deslizar.
    final List<FiestaTheme> order = <FiestaTheme>[
      for (final FiestaTheme t in themes)
        if (t.key == activeKey) t,
      for (final FiestaTheme t in themes)
        if (t.key != activeKey) t,
    ];
    return SizedBox(
      key: const Key('fiesta-theme-strip'),
      height: kFiestaTapMin + 12,
      child: ListView(
        scrollDirection: Axis.horizontal,
        padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 6),
        children: <Widget>[
          if (onSlow != null) ...<Widget>[
            Tooltip(
              message: 'Lenta: la saca ya y nunca vuelve a Fiesta',
              child: Material(
                color: Colors.black,
                shape: RoundedRectangleBorder(
                  borderRadius: BorderRadius.circular(14),
                  side: const BorderSide(color: GatoMixTheme.fire, width: 2),
                ),
                child: InkWell(
                  key: const Key('fiesta-slow'),
                  borderRadius: BorderRadius.circular(14),
                  onTap: onSlow,
                  child: const SizedBox(
                    height: kFiestaTapMin,
                    child: Padding(
                      padding: EdgeInsets.symmetric(horizontal: 14),
                      child: Row(
                        mainAxisSize: MainAxisSize.min,
                        children: <Widget>[
                          Icon(Icons.snooze, color: GatoMixTheme.fire),
                          SizedBox(width: 6),
                          Text(
                            'Lenta',
                            style: TextStyle(
                              color: Colors.white,
                              fontWeight: FontWeight.bold,
                              fontSize: 16,
                            ),
                          ),
                        ],
                      ),
                    ),
                  ),
                ),
              ),
            ),
            const SizedBox(width: 8),
          ],
          if (onDance != null) ...<Widget>[
            Tooltip(
              message: 'Bailable: siempre entra a Fiesta',
              child: Material(
                color: Colors.black,
                shape: RoundedRectangleBorder(
                  borderRadius: BorderRadius.circular(14),
                  side: const BorderSide(color: Colors.greenAccent, width: 2),
                ),
                child: InkWell(
                  key: const Key('fiesta-dance'),
                  borderRadius: BorderRadius.circular(14),
                  onTap: onDance,
                  child: const SizedBox(
                    height: kFiestaTapMin,
                    child: Padding(
                      padding: EdgeInsets.symmetric(horizontal: 14),
                      child: Row(
                        mainAxisSize: MainAxisSize.min,
                        children: <Widget>[
                          Icon(Icons.celebration, color: Colors.greenAccent),
                          SizedBox(width: 6),
                          Text(
                            'Bailable',
                            style: TextStyle(
                              color: Colors.white,
                              fontWeight: FontWeight.bold,
                              fontSize: 16,
                            ),
                          ),
                        ],
                      ),
                    ),
                  ),
                ),
              ),
            ),
            const SizedBox(width: 8),
          ],
          for (final FiestaTheme t in order) ...<Widget>[
            _tile(t, big: false),
            const SizedBox(width: 8),
          ],
        ],
      ),
    );
  }
}

/// DIF-79: lo que los temas de Fiesta necesitan de FUERA del modulo Dj (Hub
/// de estaciones y marcas de Fiesta). Lo arma `LiveDjFiestaHost` en
/// livedj_workspace.dart con acciones que ya existen.
class FiestaThemePorts {
  const FiestaThemePorts({
    required this.stations,
    required this.activeStation,
    required this.activeSubs,
    required this.onPlayStation,
    required this.onBanSlow,
    this.onMarkDance,
    this.onRestartList,
  });

  final List<FiestaStationInfo> stations;
  final String? activeStation;
  final List<String> activeSubs;

  /// `VibeHubNotifier.playStation` (la musica no se corta).
  final void Function(String key, List<String> subs) onPlayStation;

  /// Marca nunca en Fiesta (null = el filtro Todas no la aplicaria).
  final Future<void> Function(String path)? onBanSlow;

  /// DIF-80: marca siempre en Fiesta (boton Bailable).
  final Future<void> Function(String path)? onMarkDance;

  /// DIF-80: "Reiniciar lista" de Fiesta (solo la cola del tema que suena).
  final Future<bool> Function()? onRestartList;
}

/// Une [FiestaThemePicker] con los puertos y Live DJ (forceNext de siempre).
class FiestaThemeHost extends ConsumerWidget {
  const FiestaThemeHost({super.key, required this.ports});

  final FiestaThemePorts ports;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final String? current = ref.watch(
      liveDjProvider.select((LiveDjState s) => s.currentTrackPath),
    );
    final Future<void> Function(String)? ban = ports.onBanSlow;
    final Future<void> Function(String)? keep = ports.onMarkDance;
    return FiestaThemePicker(
      themes: fiestaThemes(ports.stations),
      activeKey: ports.activeStation,
      activeSubs: ports.activeSubs,
      playing: current != null,
      onPlay: ports.onPlayStation,
      onSlow: current == null || ban == null
          ? null
          : () async {
              await ban(current);
              await ref.read(liveDjProvider.notifier).forceNext();
              if (context.mounted) {
                ScaffoldMessenger.maybeOf(context)?.showSnackBar(
                  const SnackBar(
                    content: Text('Fuera de Fiesta: ya no vuelve a sonar aquí'),
                  ),
                );
              }
            },
      onDance: current == null || keep == null
          ? null
          : () async {
              await keep(current);
              if (context.mounted) {
                ScaffoldMessenger.maybeOf(context)?.showSnackBar(
                  const SnackBar(
                    content: Text('Bailable: siempre entra a Fiesta'),
                  ),
                );
              }
            },
    );
  }
}
