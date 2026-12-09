import 'dart:convert';
import 'dart:io';
import 'dart:math';

/// 3.2.44 Radio por generos que nunca para, escucha Por carpetas (se
/// detiene al acabar la cola) y a donde vuelve el aviso de "seguir
/// escuchando". Dart puro: no toca decks, cola ni biblioteca.

/// Pestanas del panel izquierdo de Dj.
const String kListenTabGenres = 'generos';
const String kListenTabFolders = 'carpetas';

String listenTabOf(Object? raw) =>
    raw == kListenTabFolders ? kListenTabFolders : kListenTabGenres;

/// Radio: con esta cantidad (o menos) en cola se agregan temas.
const int kStationRefillAt = 2;

/// Radio: temas que entran en cada relleno.
const int kStationRefillBatch = 10;

/// Por carpetas: aviso al acabarse la cola (no suena nada mas).
const String kFolderQueueEndMessage =
    'Ya sonaron todas las canciones de la cola. Elige más canciones o '
    'carpetas para seguir.';

String _key(String p) =>
    p.replaceAll('\\', '/').replaceAll(RegExp(r'/+'), '/').toLowerCase();

/// Relleno de la Radio: hasta [count] pistas de [tiers] (en orden: filtro,
/// estacion completa, biblioteca), barajadas, sin [exclude] (la que suena y
/// la cola) ni repetidas. Primero las no sonadas ([played]); con
/// [allowReplay] y si aun faltan, vuelven las sonadas menos las ultimas
/// [recent] (ciclo nuevo: la Radio nunca se queda sin temas).
List<String> stationRefillPick(
  List<List<String>> tiers, {
  Iterable<String> played = const <String>[],
  Iterable<String> exclude = const <String>[],
  int count = kStationRefillBatch,
  bool allowReplay = true,
  int recent = 20,
  Random? rng,
}) {
  final Random r = rng ?? Random();
  final Set<String> skip = <String>{for (final String p in exclude) _key(p)};
  final List<String> playedList = <String>[for (final String p in played) p];
  final Set<String> done = <String>{for (final String p in playedList) _key(p)};
  final List<String> out = <String>[];
  void take(bool Function(String k) ok) {
    for (final List<String> tier in tiers) {
      if (out.length >= count) return;
      final List<String> c = <String>[
        for (final String p in tier)
          if (!skip.contains(_key(p)) && ok(_key(p))) p,
      ]..shuffle(r);
      for (final String p in c) {
        if (out.length >= count) return;
        if (skip.add(_key(p))) out.add(p);
      }
    }
  }

  take((String k) => !done.contains(k));
  if (out.length < count && allowReplay) {
    final int n = playedList.length;
    final Set<String> last = <String>{
      for (final String p in playedList.sublist(n > recent ? n - recent : 0))
        _key(p),
    };
    take((String k) => !last.contains(k));
    take((String k) => true);
  }
  return out;
}

/// Por carpetas: la cola se acabo y la ultima termino (no una pausa).
bool folderQueueEnded({
  required bool listening,
  required bool playing,
  required int queueLength,
  required String? current,
  required int positionMs,
  required int durationMs,
}) {
  if (!listening || playing || queueLength > 0) return false;
  if (current == null) return true;
  return durationMs > 0 && positionMs >= durationMs - 2000;
}

/// Por carpetas: carpeta que suena, carpeta abierta en el navegador, pista,
/// segundo y cola. [active] es false cuando suena otra cosa (estacion).
/// 2026-12-09 (Gabriel pt691u): [mother] = suena una carpeta madre de
/// Automix/Fiesta (cola completa que se baraja de nuevo al acabarse);
/// [excluded] = subcarpetas en ✗ por carpeta madre (clave normalizada).
class FolderListenSession {
  const FolderListenSession({
    this.folder,
    this.browse,
    this.current,
    this.positionMs = 0,
    this.queue = const <String>[],
    this.active = false,
    this.mother = false,
    this.excluded = const <String, List<String>>{},
  });

  final String? folder;
  final String? browse;
  final String? current;
  final int positionMs;
  final List<String> queue;
  final bool active;
  final bool mother;
  final Map<String, List<String>> excluded;

  FolderListenSession copyWith({
    String? folder,
    String? browse,
    bool clearBrowse = false,
    String? current,
    bool clearCurrent = false,
    int? positionMs,
    List<String>? queue,
    bool? active,
    bool? mother,
    Map<String, List<String>>? excluded,
  }) => FolderListenSession(
    folder: folder ?? this.folder,
    browse: clearBrowse ? null : (browse ?? this.browse),
    current: clearCurrent ? null : (current ?? this.current),
    positionMs: positionMs ?? this.positionMs,
    queue: queue ?? this.queue,
    active: active ?? this.active,
    mother: mother ?? this.mother,
    excluded: excluded ?? this.excluded,
  );

  Map<String, Object?> toJson() => <String, Object?>{
    'schema': 1,
    'folder': folder,
    'browse': browse,
    'current': current,
    'positionMs': positionMs,
    'queue': queue,
    'active': active,
    if (mother) 'mother': true,
    if (excluded.isNotEmpty) 'excluded': excluded,
  };

  static FolderListenSession fromJson(Object? raw) {
    if (raw is! Map) return const FolderListenSession();
    String? str(Object? v) => v is String && v.isNotEmpty ? v : null;
    final Object? q = raw['queue'];
    final Object? pos = raw['positionMs'];
    final Object? ex = raw['excluded'];
    return FolderListenSession(
      folder: str(raw['folder']),
      browse: str(raw['browse']),
      current: str(raw['current']),
      positionMs: pos is int && pos > 0 ? pos : 0,
      queue: <String>[
        if (q is List)
          for (final Object? e in q)
            if (e is String && e.isNotEmpty) e,
      ],
      active: raw['active'] == true,
      mother: raw['mother'] == true,
      excluded: <String, List<String>>{
        if (ex is Map)
          for (final MapEntry<dynamic, dynamic> e in ex.entries)
            if (e.key is String && e.value is List)
              e.key as String: <String>[
                for (final Object? s in e.value as List)
                  if (s is String && s.isNotEmpty) s,
              ],
      },
    );
  }

  static FolderListenSession read(String path) {
    try {
      final File f = File(path);
      if (!f.existsSync()) return const FolderListenSession();
      return fromJson(jsonDecode(f.readAsStringSync()));
    } catch (_) {
      return const FolderListenSession();
    }
  }

  /// Escritura atomica (temporal y renombrar).
  Future<void> write(String path) async {
    final File f = File(path);
    await f.parent.create(recursive: true);
    final File tmp = File('$path.tmp');
    await tmp.writeAsString(jsonEncode(toJson()), flush: true);
    if (await f.exists()) await f.delete();
    await tmp.rename(path);
  }

  /// Hay algo que seguir: la pista o alguna de la cola existe en disco.
  bool get hasSomething =>
      (current != null && File(current!).existsSync()) ||
      queue.any((String p) => File(p).existsSync());
}

/// A donde vuelve el aviso de "seguir escuchando" al reabrir la app.
enum StartupResumeRoute {
  /// Automix con su estacion (fuente genero): misma pista, segundo y cola.
  automixStation,

  /// Automix con lo que Live DJ guardo (fuente carpeta): sigue igual.
  automixLive,

  /// Fiesta: sigue la pista y vuelven los sets por genero.
  fiesta,

  /// Radio > Por generos: la estacion donde quedo.
  radioGenres,

  /// Por carpetas: carpeta, pista y cola donde quedo.
  folders,

  /// Lo que sonaba ya no tiene nada que seguir: cae a Radio.
  radioFallback,
}

/// [mode] es el nombre del modo de Dj guardado (automix, radio, fiesta);
/// [source] `genero` o `carpeta`; [tab] la pestana del panel.
StartupResumeRoute startupResumeRoute({
  required String mode,
  required String source,
  required String tab,
  required bool stationHasTrack,
  required bool liveHasTrack,
  required bool folderHasTrack,
}) {
  final bool folders = tab == kListenTabFolders && folderHasTrack;
  switch (mode) {
    case 'fiesta':
      return liveHasTrack || stationHasTrack
          ? StartupResumeRoute.fiesta
          : StartupResumeRoute.radioFallback;
    case 'radio':
      if (folders) return StartupResumeRoute.folders;
      return stationHasTrack
          ? StartupResumeRoute.radioGenres
          : StartupResumeRoute.radioFallback;
    default:
      if (folders) return StartupResumeRoute.folders;
      if (source == 'carpeta') {
        return liveHasTrack
            ? StartupResumeRoute.automixLive
            : StartupResumeRoute.radioFallback;
      }
      if (stationHasTrack) return StartupResumeRoute.automixStation;
      return liveHasTrack
          ? StartupResumeRoute.automixLive
          : StartupResumeRoute.radioFallback;
  }
}
