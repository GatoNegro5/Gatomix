// DIF-92 (item 8b): letras proactivas. Lee la cola del Dj SOLO en lectura
// (no la modifica ni toca el motor) y prepara, con el programa oficial local,
// la letra de las canciones que siguen y aun no la tienen. Apagado por
// defecto (usa el procesador de la laptop: ~7 min por cancion, medido) y
// solo en Windows y macOS; Android e iPhone reciben el .lrc por Sync LAN.
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:gatomix/core/livedj_next.dart' show liveDjSidePaths;
import 'package:gatomix/core/lyrics/lyrics_prefetch_worker.dart';
import 'package:gatomix/core/lyrics/lyrics_program_runner.dart';
import 'package:gatomix/core/lyrics/lyrics_queue_verifier.dart';
import 'package:gatomix/core/platform/platform_registry.dart';
import 'package:gatomix/providers/dj_ui_provider.dart';
import 'package:gatomix/providers/livedj_provider.dart';

/// El programa oficial de esta maquina (null si no esta instalado). Las
/// pruebas lo reemplazan por uno falso.
final Provider<LyricsProgram?> lyricsProgramProvider = Provider<LyricsProgram?>(
  (Ref ref) => OfficialLyricsProgram.discover(PlatformRegistry.os),
);

/// Correctora de desfase v2 (solo Windows; null en Android/iOS/macOS).
final Provider<LyricsDesfaseProgram?> lyricsDesfaseProgramProvider =
    Provider<LyricsDesfaseProgram?>(
      (Ref ref) => DesfaseV2Program.discover(PlatformRegistry.os),
    );

/// El trabajador, mientras el ajuste este encendido. Se mira desde el
/// espacio Dj (ref.watch) para que viva con el.
final Provider<LyricsPrefetchWorker?> proactiveLyricsProvider =
    Provider<LyricsPrefetchWorker?>((Ref ref) {
      final TargetOs os = PlatformRegistry.os;
      if (!lyricsPrefetchEnabledOn(os)) return null;
      final bool on = ref.watch(
        djUiProvider.select((DjUiState u) => u.proactiveLyrics),
      );
      if (!on) return null;
      final LyricsProgram? program = ref.watch(lyricsProgramProvider);
      final LyricsDesfaseProgram? desfaseProgram = ref.watch(
        lyricsDesfaseProgramProvider,
      );
      if (program == null && desfaseProgram == null) return null;
      final LyricsPrefetchWorker w = LyricsPrefetchWorker(
        os: os,
        upcoming: () {
          final LiveDjState s = ref.read(liveDjProvider);
          final String? now = s.currentTrackPath;
          return <String>[
            ?now,
            ...liveDjSidePaths(
              radioOn: s.radioOn,
              queuePaths: <String>[for (final f in s.queue) f.path],
              radioUpcoming: s.radioUpcoming,
            ).where((String p) => p != now),
          ];
        },
        program: program,
        desfaseProgram: desfaseProgram,
        verifier: AutomixLyricsBridge.verifier,
        pendingCorrections: AutomixLyricsBridge.pendingCorrections,
        onDesfaseDone: AutomixLyricsBridge.onCorrectionFinished,
        hasLrc: lyricsHasLrc,
        place: lyricsPlaceBesideAudio,
      );
      w.start();
      ref.onDispose(w.stop);
      return w;
    });
