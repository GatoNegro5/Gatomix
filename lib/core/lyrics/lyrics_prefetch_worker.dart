// DIF-92 (item 8b, Gabriel 2026-12-10): letras PROACTIVAS. Mientras una
// cancion espera en la cola y no tiene .lrc, el programa oficial local
// (GatoMix Letras v2: Whisper sobre el audio, por palabra) la prepara ANTES de
// que suene. Solo Windows y macOS la generan; Android e iPhone solo reciben
// (Sync LAN). NUNCA busca letras en internet y NUNCA crea karaoke (_K).
//
// Patron del trabajador de ritmo (FiestaPrefetchWorker): un solo trabajador a
// la vez con candado entre procesos, estado en el espejo (libraryCacheRoot),
// nunca repite lo hecho, cada vuelta relee la cola. Dos cosas nuevas que
// pide el costo real (7 min por cancion, medido): el latido del candado se
// renueva cada minuto MIENTRAS corre el programa (el candado vence a los
// 5 min y una cancion tarda mas), y la cola se relee antes de cada cancion
// (si una entra al frente, se hace antes que las de atras).
import 'dart:async';
import 'dart:convert';
import 'dart:io';

import '../audio_path.dart' show audioPathKey;
import '../library_guard.dart';
import '../platform/platform_registry.dart' show TargetOs;
import 'lyrics_queue_verifier.dart';

/// Solo Windows y macOS generan letras (Whisper local). Android e iPhone no:
/// el telefono tardaria muchas veces mas y gastaria bateria; reciben el .lrc
/// ya hecho por Sync LAN.
bool lyricsPrefetchEnabledOn(TargetOs os) =>
    os == TargetOs.windows || os == TargetOs.macos;

const String kLyricsPrefetchLockName = 'lyrics_prefetch.lock';
const String kLyricsPrefetchStateName = 'lyrics_prefetch_state.json';

/// Sin latido por este tiempo el candado es de un proceso muerto.
const Duration kLyricsPrefetchLockStale = Duration(minutes: 5);

String lyricsPrefetchLockPath() =>
    '${libraryCacheRoot()}${Platform.pathSeparator}$kLyricsPrefetchLockName';

String lyricsPrefetchStatePath() =>
    '${libraryCacheRoot()}${Platform.pathSeparator}$kLyricsPrefetchStateName';

/// Mismo nombre que usa la app para leer la letra (`.mp3`/`.webm` -> `.lrc`).
String lyricsLrcPathOf(String audioPath) => audioPath.replaceAll(
  RegExp(r'\.mp3$|\.webm$', caseSensitive: false),
  '.lrc',
);

/// Karaoke (`_K`): nunca se procesa.
bool lyricsIsKaraoke(String path) {
  final String name = path.split(RegExp(r'[\\/]')).last;
  final int dot = name.lastIndexOf('.');
  final String stem = dot > 0 ? name.substring(0, dot) : name;
  return stem.toUpperCase().endsWith('_K');
}

/// Solo el audio que la app reproduce y el programa acepta.
bool lyricsIsCandidate(String path) =>
    path.toLowerCase().endsWith('.mp3') && !lyricsIsKaraoke(path);

enum LyricsOutcome { ok, revisar, error }

class LyricsProgramResult {
  const LyricsProgramResult(this.outcome, {this.lrcPath, this.seconds});
  final LyricsOutcome outcome;

  /// `.lrc` que dejo el programa en su carpeta de salida (solo con ok).
  final String? lrcPath;

  /// Tiempo del programa para esta cancion (medicion).
  final double? seconds;
}

/// El programa oficial (o uno falso en las pruebas).
abstract class LyricsProgram {
  Future<LyricsProgramResult> run(String mp3, {required Duration timeout});

  /// Corta lo que este corriendo (al apagar o cerrar la app).
  void cancel();
}

enum LyricsRunStatus {
  /// Se hizo al menos una cancion.
  done,

  /// Nada pendiente en la cola.
  idle,

  /// Otra instancia (otra ventana o proceso) ya trabaja.
  busy,

  /// Plataforma que no genera (Android, iPhone).
  disabled,

  /// Se llego al tope de la vuelta.
  limitReached,

  /// Se perdio el candado a mitad de camino.
  lockLost,

  /// Se pidio parar.
  stopped,
}

class LyricsRunSummary {
  const LyricsRunSummary(this.status, this.processed);
  final LyricsRunStatus status;

  /// Rutas procesadas en esta vuelta, en el orden en que se hicieron.
  final List<String> processed;
}

/// Revision de solo lectura de lo que hay en la cola.
class LyricsPrefetchAudit {
  const LyricsPrefetchAudit({
    required this.inQueue,
    required this.withLrc,
    required this.pending,
    required this.done,
    required this.failed,
  });
  final int inQueue;
  final int withLrc;
  final int pending;

  /// Ya generadas por el programa (ok o revisar): no se repiten.
  final int done;

  /// Con error y ya sin reintentos.
  final int failed;
}

class _Entry {
  _Entry(this.outcome, this.attempts, this.at);
  final LyricsOutcome outcome;
  final int attempts;
  final int at;
  Map<String, Object> toJson() => <String, Object>{
    'outcome': outcome.name,
    'attempts': attempts,
    'at': at,
  };
}

typedef LyricsPlaceFn = Future<bool> Function(String lrcPath, String mp3);

class LyricsPrefetchWorker {
  LyricsPrefetchWorker({
    required this.os,
    required this.upcoming,
    this.program,
    this.desfaseProgram,
    this.verifier,
    this.pendingCorrections,
    this.onDesfaseDone,
    required this.hasLrc,
    required this.place,
    this.statePath,
    this.lockPath,
    this.lookahead = 6,
    this.maxPerRun = 3,
    this.maxAttempts = 2,
    this.programTimeout = const Duration(minutes: 25),
    this.heartbeatEvery = const Duration(seconds: 60),
    this.idleWait = const Duration(minutes: 1),
  });

  final TargetOs os;

  /// Cola SOLO LECTURA: la que suena y las que siguen, en orden.
  final List<String> Function() upcoming;
  final LyricsProgram? program;
  final LyricsDesfaseProgram? desfaseProgram;
  final LyricsQueueVerifier? verifier;
  final List<String> Function()? pendingCorrections;
  final void Function(String mp3, LyricsDesfaseResult result)? onDesfaseDone;

  /// Ya hay letra (la de junto al audio o la del espejo).
  final bool Function(String mp3) hasLrc;

  /// Pone el `.lrc` generado donde la app lo lee (espejo de la biblioteca).
  /// true si lo dejo.
  final LyricsPlaceFn place;
  final String? statePath;
  final String? lockPath;

  /// Cuantas de las que siguen en la cola se miran.
  final int lookahead;

  /// Tope por vuelta (freno 1: nunca una corrida masiva).
  final int maxPerRun;
  final int maxAttempts;
  final Duration programTimeout;
  final Duration heartbeatEvery;
  final Duration idleWait;

  bool _stopped = false;
  bool _lockHeld = false;
  Timer? _loop;
  bool _running = false;
  Map<String, _Entry>? _state;

  /// Ultimo resumen (diagnostico).
  LyricsRunSummary? last;

  String get _sp => statePath ?? lyricsPrefetchStatePath();
  String get _lp => lockPath ?? lyricsPrefetchLockPath();

  Map<String, _Entry> _load() {
    final Map<String, _Entry>? m = _state;
    if (m != null) return m;
    final Map<String, _Entry> out = <String, _Entry>{};
    try {
      final File f = File(_sp);
      if (f.existsSync()) {
        final Object? d = jsonDecode(f.readAsStringSync());
        final Object? raw = d is Map ? d['songs'] : null;
        if (raw is Map) {
          for (final MapEntry<dynamic, dynamic> e in raw.entries) {
            final Object? v = e.value;
            if (e.key is! String || v is! Map) continue;
            final LyricsOutcome o = LyricsOutcome.values.firstWhere(
              (LyricsOutcome x) => x.name == v['outcome'],
              orElse: () => LyricsOutcome.error,
            );
            out[e.key as String] = _Entry(
              o,
              (v['attempts'] as num?)?.toInt() ?? 1,
              (v['at'] as num?)?.toInt() ?? 0,
            );
          }
        }
      }
    } catch (_) {}
    return _state = out;
  }

  void _save() {
    final String file = _sp;
    if (libraryWriteBlocked(file, what: 'lyrics-prefetch')) return;
    try {
      final File f = File(file);
      f.parent.createSync(recursive: true);
      final File tmp = File('$file.tmp');
      tmp.writeAsStringSync(
        jsonEncode(<String, Object>{
          'schema': 1,
          'songs': <String, Object>{
            for (final MapEntry<String, _Entry> e in _load().entries)
              e.key: e.value.toJson(),
          },
        }),
        flush: true,
      );
      tmp.renameSync(file);
    } catch (_) {}
  }

  bool _skip(String key, Set<String> failedNow) {
    if (failedNow.contains(key)) return true;
    final _Entry? e = _load()[key];
    if (e == null) return false;
    // Lo hecho (ok o revisar) nunca se repite; un error se reintenta hasta
    // [maxAttempts].
    return e.outcome != LyricsOutcome.error || e.attempts >= maxAttempts;
  }

  /// Solo lectura: no escribe estado ni toca el candado.
  LyricsPrefetchAudit audit() {
    int withLrc = 0;
    int pending = 0;
    int done = 0;
    int failed = 0;
    final List<String> q = <String>[
      for (final String p in upcoming().take(lookahead + 1))
        if (lyricsIsCandidate(p)) p,
    ];
    for (final String p in q) {
      final _Entry? e = _load()[audioPathKey(p)];
      if (hasLrc(p)) {
        withLrc++;
      } else if (e != null && e.outcome != LyricsOutcome.error) {
        done++;
      } else if (e != null && e.attempts >= maxAttempts) {
        failed++;
      } else {
        pending++;
      }
    }
    return LyricsPrefetchAudit(
      inQueue: q.length,
      withLrc: withLrc,
      pending: pending,
      done: done,
      failed: failed,
    );
  }

  String? _pickNextCorrection(Set<String> failedNow) {
    if (desfaseProgram == null || verifier == null) return null;
    final List<String> pending =
        pendingCorrections?.call() ?? const <String>[];
    for (final String p in pending) {
      if (failedNow.contains(audioPathKey(p))) continue;
      final File lrc = lrcReadFile(p, lyricsLrcPathOf(p));
      if (!lrc.existsSync()) continue;
      return p;
    }
    return null;
  }

  /// Siguiente cancion a hacer, con la cola FRESCA: la que suena y las
  /// [lookahead] que siguen.
  String? _pickNext(Set<String> failedNow) {
    for (final String p in upcoming().take(lookahead + 1)) {
      if (!lyricsIsCandidate(p)) continue;
      if (hasLrc(p)) continue;
      if (_skip(audioPathKey(p), failedNow)) continue;
      return p;
    }
    return null;
  }

  // ---- candado entre procesos (mismo contrato que el del ritmo) ----

  bool _acquire() {
    final File f = File(_lp);
    for (int i = 0; i < 2; i++) {
      try {
        f.parent.createSync(recursive: true);
        f.createSync(exclusive: true);
        f.writeAsStringSync('$pid|${DateTime.now().millisecondsSinceEpoch}');
        _lockHeld = true;
        return true;
      } catch (_) {}
      try {
        final DateTime at = f.statSync().modified;
        if (DateTime.now().difference(at) < kLyricsPrefetchLockStale) {
          return false;
        }
        f.deleteSync();
      } catch (_) {
        return false;
      }
    }
    return false;
  }

  bool _beat() {
    if (!_lockHeld) return false;
    try {
      final File f = File(_lp);
      if (!f.existsSync()) return false;
      f.setLastModifiedSync(DateTime.now());
      return true;
    } catch (_) {
      return false;
    }
  }

  void _release() {
    if (!_lockHeld) return;
    _lockHeld = false;
    try {
      final File f = File(_lp);
      if (f.existsSync()) f.deleteSync();
    } catch (_) {}
  }

  /// Una vuelta: toma el candado, hace de a UNA hasta [maxPerRun] y suelta.
  Future<LyricsRunSummary> runOnce() async {
    final List<String> processed = <String>[];
    LyricsRunSummary done(LyricsRunStatus s) =>
        last = LyricsRunSummary(s, processed);
    if (!lyricsPrefetchEnabledOn(os)) return done(LyricsRunStatus.disabled);
    if (_stopped) return done(LyricsRunStatus.stopped);
    if (!_acquire()) return done(LyricsRunStatus.busy);
    bool lost = false;
    final Timer hb = Timer.periodic(heartbeatEvery, (_) {
      if (!_beat()) lost = true;
    });
    final Set<String> failedNow = <String>{};
    try {
      while (true) {
        if (_stopped) return done(LyricsRunStatus.stopped);
        if (lost || !_beat()) return done(LyricsRunStatus.lockLost);
        if (processed.length >= maxPerRun) {
          return done(LyricsRunStatus.limitReached);
        }
        final String? fixMp3 = _pickNextCorrection(failedNow);
        if (fixMp3 != null) {
          final String fixKey = audioPathKey(fixMp3);
          final String lrcPath = lyricsLrcPathOf(fixMp3);
          LyricsDesfaseResult dres;
          try {
            dres = await desfaseProgram!.run(
              fixMp3,
              lrcPath,
              timeout: programTimeout,
            );
          } catch (_) {
            dres = LyricsDesfaseResult(
              estado: LyricsTrackEstado.noArreglable,
              motivo: 'error_worker',
              detailStatus: 'ERROR',
              verificado: DateTime.now().toIso8601String(),
            );
          }
          if (_stopped) return done(LyricsRunStatus.stopped);
          verifier!.recordResult(fixMp3, dres);
          onDesfaseDone?.call(fixMp3, dres);
          if (dres.estado != LyricsTrackEstado.ok &&
              dres.estado != LyricsTrackEstado.exentaMix) {
            failedNow.add(fixKey);
          }
          processed.add(fixMp3);
          continue;
        }
        final LyricsProgram? prog = program;
        if (prog == null) break;
        final String? mp3 = _pickNext(failedNow);
        if (mp3 == null) break;
        final String key = audioPathKey(mp3);
        final _Entry? prev = _load()[key];
        LyricsProgramResult res;
        try {
          res = await prog.run(mp3, timeout: programTimeout);
        } catch (_) {
          res = const LyricsProgramResult(LyricsOutcome.error);
        }
        if (_stopped) return done(LyricsRunStatus.stopped);
        LyricsOutcome outcome = res.outcome;
        // Solo la letra "ok" entra a la app; "revisar" (pocas palabras,
        // confianza baja o bucle) queda anotada y sin colocar.
        if (outcome == LyricsOutcome.ok) {
          bool placed = false;
          try {
            placed = res.lrcPath != null && await place(res.lrcPath!, mp3);
          } catch (_) {}
          if (!placed) outcome = LyricsOutcome.error;
        }
        _load()[key] = _Entry(
          outcome,
          outcome == LyricsOutcome.error ? (prev?.attempts ?? 0) + 1 : 1,
          DateTime.now().millisecondsSinceEpoch,
        );
        _save();
        if (outcome == LyricsOutcome.error) failedNow.add(key);
        processed.add(mp3);
      }
      return done(
        processed.isEmpty ? LyricsRunStatus.idle : LyricsRunStatus.done,
      );
    } finally {
      hb.cancel();
      _release();
    }
  }

  /// Arranca el ciclo: una vuelta, espera, otra... hasta [stop].
  void start() {
    if (!lyricsPrefetchEnabledOn(os) || _loop != null || _stopped) return;
    void tick() {
      if (_stopped) return;
      if (_running) return;
      _running = true;
      runOnce()
          .catchError(
            (Object _) =>
                LyricsRunSummary(LyricsRunStatus.idle, const <String>[]),
          )
          .whenComplete(() => _running = false);
    }

    _loop = Timer.periodic(idleWait, (_) => tick());
    tick();
  }

  /// Despierta una corrida inmediata si el trabajador esta libre.
  void wake() {
    if (!lyricsPrefetchEnabledOn(os) || _stopped || _running) return;
    _running = true;
    runOnce()
        .catchError(
          (Object _) =>
              LyricsRunSummary(LyricsRunStatus.idle, const <String>[]),
        )
        .whenComplete(() => _running = false);
  }

  void stop() {
    _stopped = true;
    _loop?.cancel();
    _loop = null;
    try {
      program?.cancel();
    } catch (_) {}
    try {
      desfaseProgram?.cancel();
    } catch (_) {}
  }
}
