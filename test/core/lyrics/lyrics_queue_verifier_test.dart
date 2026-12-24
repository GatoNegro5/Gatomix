import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:gatomix/core/audio_path.dart' show audioPathKey;
import 'package:gatomix/core/library_guard.dart';
import 'package:gatomix/core/lyrics/lyrics_prefetch_worker.dart';
import 'package:gatomix/core/lyrics/lyrics_program_runner.dart';
import 'package:gatomix/core/lyrics/lyrics_queue_verifier.dart';
import 'package:gatomix/core/platform/platform_registry.dart';

final String _s = Platform.pathSeparator;

class _FakeDesfaseProgram implements LyricsDesfaseProgram {
  final List<String> calls = <String>[];
  final Map<String, LyricsDesfaseResult> results = <String, LyricsDesfaseResult>{};
  void Function(String mp3, String lrc)? onRun;
  int cancels = 0;

  @override
  Future<LyricsDesfaseResult> run(
    String mp3,
    String lrc, {
    required Duration timeout,
  }) async {
    calls.add(mp3);
    onRun?.call(mp3, lrc);
    return results[mp3] ??
        const LyricsDesfaseResult(
          estado: LyricsTrackEstado.ok,
          motivo: 'corregida_v2',
          detailStatus: 'CORREGIBLE',
          verificado: '2026-12-23T12:00:00-05:00',
          seconds: 1.5,
        );
  }

  @override
  void cancel() => cancels++;
}

void main() {
  late Directory tmp;
  late String musicDir;
  late String cacheDir;
  late String estadoPath;

  String mkMp3(String relPath, {String content = 'fake-mp3-bytes'}) {
    final String full = '$musicDir$_s${relPath.replaceAll('/', _s)}';
    final File f = File(full);
    f.parent.createSync(recursive: true);
    f.writeAsStringSync(content);
    return full;
  }

  File mkLrc(String mp3Path, String text) {
    final File f = File(lyricsLrcPathOf(mp3Path));
    f.parent.createSync(recursive: true);
    f.writeAsStringSync(text);
    return f;
  }

  setUp(() {
    tmp = Directory.systemTemp.createTempSync('gatomix_lyrics_q_');
    musicDir = '${tmp.path}${_s}Music';
    cacheDir = '${tmp.path}${_s}Cache';
    Directory(musicDir).createSync(recursive: true);
    Directory(cacheDir).createSync(recursive: true);
    estadoPath = '$cacheDir${_s}estado_letras_regenial.json';
    debugLibraryRoots = <String>[musicDir];
    debugLibraryCacheRoot = cacheDir;
    debugLegacyLibraryCacheRoot = null;
  });

  tearDown(() {
    debugLibraryRoots = null;
    debugLibraryCacheRoot = null;
    debugLegacyLibraryCacheRoot = null;
    try {
      tmp.deleteSync(recursive: true);
    } catch (_) {}
  });

  test('sha256Hex coincide con vectores oficiales FIPS 180-4', () {
    expect(
      sha256Hex(utf8.encode('')),
      'e3b0c44298fc1c149afbf4c8996fb92427ae41e4649b934ca495991b7852b855',
    );
    expect(
      sha256Hex(utf8.encode('abc')),
      'ba7816bf8f01cfea414140de5dae2223b00361a396177a9cb410ff61f20015ad',
    );
  });

  test('regla exenta_mix: _K (sufijo y carpeta), regex con tildes y duracion >= 480s', () {
    expect(
      lyricsExemptReason(r'C:\Music\ReGenial\Emmanuel - Humo_K.mp3'),
      'pista_karaoke_K',
    );
    expect(
      lyricsExemptReason(r'C:\Music\ReGenial\_K\Emmanuel - Humo.mp3'),
      'pista_karaoke_K',
    );
    expect(
      lyricsIsExemptMix(r'C:\Music\ReGenial\Pop\normal.mp3'),
      isFalse,
    );

    for (final String p in <String>[
      r'C:\Music\ReGenial\90s\Megamix 90s.mp3',
      r'C:\Music\ReGenial\Cumbia\Enganchado Tropical.mp3',
      r'C:\Music\ReGenial\Fiesta\Popurrí Latino.mp3',
      r'C:\Music\ReGenial\Dj\Mix Éxitos 2025.mp3',
      r'C:\Music\ReGenial\Dj\Mix DJ Loco.mp3',
      r'C:\Music\ReGenial\Dj\Mix @Club.mp3',
      r'C:\Music\ReGenial\Dj\Verano Mix.mp3',
      r'C:\Music\ReGenial\Dj\Non-Stop Dance.mp3',
    ]) {
      expect(lyricsIsExemptMix(p), isTrue, reason: 'debio ser exenta_mix: $p');
    }

    expect(
      lyricsIsExemptMix(r'C:\Music\ReGenial\Pop\Artista - Tema (Remix).mp3', durationSeconds: 210),
      isFalse,
    );
    expect(
      lyricsIsExemptMix(r'C:\Music\ReGenial\Pop\Especial (Mix Largo).mp3', durationSeconds: 480.0),
      isTrue,
    );
    expect(
      lyricsIsExemptMix(r'C:\Music\ReGenial\Pop\Especial (Mix Corto).mp3', durationSeconds: 240.0),
      isFalse,
    );
  });

  test('invalidacion por lrc_sha256, audio_mtime y audio_size', () {
    final String mp3 = mkMp3('Pop/tema.mp3', content: 'audio-v1');
    final File lrc = mkLrc(mp3, '[00:01.00]linea uno\n');
    final FileStat st = File(mp3).statSync();
    final String sha = sha256FileHex(lrc)!;

    final LyricsEstadoStore store = LyricsEstadoStore(filePath: estadoPath);
    store.put(
      mp3,
      LyricsEstadoEntry(
        estado: LyricsTrackEstado.ok,
        motivo: 'corregida_v2',
        lrcCorregida: null,
        lrcSha256: sha,
        audioMtime: st.modified.millisecondsSinceEpoch,
        audioSize: st.size,
        verificado: '2026-12-23T11:18:00-05:00',
      ),
    );

    final LyricsQueueVerifier verifier = LyricsQueueVerifier(store: store);
    final LyricsQueueEval e1 = verifier.evaluate(mp3);
    expect(e1.decision, LyricsQueueDecision.allow);
    expect(e1.invalidated, isFalse);

    lrc.writeAsStringSync('[00:02.00]linea modificada\n');
    final LyricsQueueEval e2 = verifier.evaluate(mp3);
    expect(e2.decision, LyricsQueueDecision.removeAndVerify);
    expect(e2.invalidated, isTrue);

    lrc.writeAsStringSync('[00:01.00]linea uno\n');
    File(mp3).writeAsStringSync('audio-v2-mas-largo');
    final LyricsQueueEval e3 = verifier.evaluate(mp3);
    expect(e3.decision, LyricsQueueDecision.removeAndVerify);
    expect(e3.invalidated, isTrue);

    final FileStat st2 = File(mp3).statSync();
    store.put(
      mp3,
      LyricsEstadoEntry(
        estado: LyricsTrackEstado.ok,
        motivo: 'corregida_v2',
        lrcCorregida: null,
        lrcSha256: sha,
        audioMtime: st2.modified.millisecondsSinceEpoch - 5000,
        audioSize: st2.size,
        verificado: '2026-12-23T11:18:00-05:00',
      ),
    );
    final LyricsQueueEval e4 = verifier.evaluate(mp3);
    expect(e4.decision, LyricsQueueDecision.removeAndVerify);
    expect(e4.invalidated, isTrue);
  });

  test('cola Automix: saca pista mala, protege actual/deck B, no reintenta no_arreglable y reinserta al quedar ok', () async {
    final String okMp3 = mkMp3('Pop/buena.mp3');
    final File okLrc = mkLrc(okMp3, '[00:01.00]ok\n');
    final String badMp3 = mkMp3('Pop/mala.mp3');
    mkLrc(badMp3, '[00:01.00]mala\n');
    final String unfixMp3 = mkMp3('Pop/no_arreglable.mp3');
    final File unfixLrc = mkLrc(unfixMp3, '[00:01.00]tapada\n');
    final String mixMp3 = mkMp3('Dj/Megamix 90s.mp3');
    final String deckBMp3 = mkMp3('Pop/precargada_deck_b.mp3');
    mkLrc(deckBMp3, '[00:01.00]precargada\n');

    final File oldDesfase = File(
      '${badMp3.substring(0, badMp3.length - 4)}.desfase.lrc',
    )..writeAsStringSync('[00:09.00]viejo\n');

    final LyricsEstadoStore store = LyricsEstadoStore(filePath: estadoPath);
    final FileStat okSt = File(okMp3).statSync();
    store.put(
      okMp3,
      LyricsEstadoEntry(
        estado: LyricsTrackEstado.ok,
        motivo: 'sincronizada_v2',
        lrcCorregida: null,
        lrcSha256: sha256FileHex(okLrc),
        audioMtime: okSt.modified.millisecondsSinceEpoch,
        audioSize: okSt.size,
        verificado: '2026-12-23T11:18:00-05:00',
      ),
    );
    final FileStat badSt = File(badMp3).statSync();
    store.put(
      badMp3,
      LyricsEstadoEntry(
        estado: LyricsTrackEstado.mala,
        motivo: 'desfase_alto',
        lrcCorregida: null,
        lrcSha256: sha256FileHex(File(lyricsLrcPathOf(badMp3))),
        audioMtime: badSt.modified.millisecondsSinceEpoch,
        audioSize: badSt.size,
        verificado: '2026-12-23T11:18:00-05:00',
      ),
    );
    final FileStat unfixSt = File(unfixMp3).statSync();
    store.put(
      unfixMp3,
      LyricsEstadoEntry(
        estado: LyricsTrackEstado.noArreglable,
        motivo: 'voz_tapada',
        lrcCorregida: null,
        lrcSha256: sha256FileHex(unfixLrc),
        audioMtime: unfixSt.modified.millisecondsSinceEpoch,
        audioSize: unfixSt.size,
        verificado: '2026-12-23T11:18:00-05:00',
      ),
    );

    final List<String> queue = <String>[
      okMp3,
      deckBMp3,
      badMp3,
      unfixMp3,
      mixMp3,
    ];
    final Set<String> protected = <String>{
      audioPathKey(okMp3),
      audioPathKey(deckBMp3),
    };
    final List<String> needVerify = <String>[];

    final LyricsQueueVerifier verifier = LyricsQueueVerifier(store: store);
    final AutomixLyricsQueueController ctrl = AutomixLyricsQueueController(
      verifier: verifier,
      readQueue: () => List<String>.from(queue),
      readProtected: () => protected,
      removeTrack: (String p) => queue.removeWhere((String q) => q == p),
      reinsertTrack: (String p) {
        if (!queue.contains(p)) queue.add(p);
      },
      onNeedVerify: needVerify.add,
    );

    ctrl.filterQueue();

    expect(queue, <String>[okMp3, deckBMp3, mixMp3]);
    expect(needVerify, <String>[badMp3]);
    expect(store.get(badMp3)?.estado, LyricsTrackEstado.corrigiendo);

    final _FakeDesfaseProgram fakeV2 = _FakeDesfaseProgram()
      ..onRun = (String mp3, String lrc) {
        File(lrc).writeAsStringSync('[00:01.20]letra corregida v2\n');
      };

    final LyricsPrefetchWorker worker = LyricsPrefetchWorker(
      os: TargetOs.windows,
      upcoming: () => queue,
      hasLrc: (String p) => File(lyricsLrcPathOf(p)).existsSync(),
      place: (_, _) async => true,
      desfaseProgram: fakeV2,
      verifier: verifier,
      pendingCorrections: ctrl.pendingCorrections,
      onDesfaseDone: ctrl.onCorrectionFinished,
      statePath: '$cacheDir${_s}prefetch_state.json',
      lockPath: '$cacheDir${_s}prefetch.lock',
    );

    final LyricsRunSummary summary = await worker.runOnce();
    expect(summary.status, LyricsRunStatus.done);
    expect(fakeV2.calls, <String>[badMp3]);
    expect(oldDesfase.existsSync(), isFalse);
    expect(store.get(badMp3)?.estado, LyricsTrackEstado.ok);
    expect(
      store.get(badMp3)?.lrcSha256,
      sha256FileHex(File(lyricsLrcPathOf(badMp3))),
    );
    expect(queue.contains(badMp3), isTrue);
    expect(queue.contains(unfixMp3), isFalse);
  });

  test('DesfaseV2Program.discover solo habilita Windows (null en Android/iOS/macOS)', () {
    expect(DesfaseV2Program.discover(TargetOs.android), isNull);
    expect(DesfaseV2Program.discover(TargetOs.ios), isNull);
    expect(DesfaseV2Program.discover(TargetOs.macos), isNull);
  });
}
