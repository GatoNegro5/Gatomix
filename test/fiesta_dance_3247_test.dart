// 3.2.47 Modo Fiesta bailable (Gabriel t348u + t349u): puntaje 0-100 en
// Dart, piso absoluto de energia, percentil por sub-genero, marcas ✓/✗ en
// el espejo y salvaguarda para que la fiesta no pare. Sin Rust ni red:
// PCM sintetico y decodificador falso; todo en %TEMP% (nunca ReGenial).
import 'dart:io';
import 'dart:math' as math;
import 'dart:typed_data';

import 'package:gatomix/core/fiesta_dance.dart';
import 'package:gatomix/core/fiesta_dance_store.dart';
import 'package:gatomix/core/genre_stations.dart';
import 'package:gatomix/core/library_guard.dart';
import 'package:gatomix/core/mode_session.dart' show readModeDoc;
import 'package:gatomix/providers/dj_ui_provider.dart';
import 'package:gatomix/providers/livedj_provider.dart';
import 'package:gatomix/providers/session_provider.dart';
import 'package:gatomix/providers/theme_provider.dart';
import 'package:gatomix/providers/vibe_hub_provider.dart';
import 'package:gatomix/ui/fiesta_review_dialog.dart';
import 'package:gatomix/ui/workspaces/dj_mode_bar.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';

final String _s = Platform.pathSeparator;

/// PCM s16le mono: golpes cada 60/[bpm] s sobre ruido suave.
Uint8List _clicks(double bpm, {int secs = 12, int rate = kDancePcmRate}) {
  final math.Random rng = math.Random(7);
  final int n = secs * rate;
  final ByteData b = ByteData(n * 2);
  final int period = (rate * 60 / bpm).round();
  final int burst = (rate * 0.03).round();
  for (int i = 0; i < n; i++) {
    final int k = i % period;
    double v = (rng.nextDouble() * 2 - 1) * 0.01;
    if (k < burst) v += (rng.nextDouble() * 2 - 1) * 0.8 * (1 - k / burst);
    b.setInt16(i * 2, (v.clamp(-1.0, 1.0) * 32000).round(), Endian.little);
  }
  return b.buffer.asUint8List();
}

Uint8List _noise({int secs = 12, int rate = kDancePcmRate}) {
  final math.Random rng = math.Random(3);
  final int n = secs * rate;
  final ByteData b = ByteData(n * 2);
  for (int i = 0; i < n; i++) {
    b.setInt16(
      i * 2,
      ((rng.nextDouble() * 2 - 1) * 9000).round(),
      Endian.little,
    );
  }
  return b.buffer.asUint8List();
}

const DanceInputs _salsa = DanceInputs(
  pulse: DancePulse(clarity: 0.9, onsetRate: 3.2, tempo: 96),
  beatDensity: 0.45,
  rms: 0.70,
  bass: 0.45,
  brightness: 0.52,
  energyRaw: 0.55,
  bpm: 96,
);

const DanceInputs _balada = DanceInputs(
  pulse: DancePulse(clarity: 0.25, onsetRate: 2.0, tempo: 70),
  beatDensity: 0.14,
  rms: 0.64,
  bass: 0.20,
  brightness: 0.40,
  energyRaw: 0.42,
  bpm: 70,
);

class _Hub extends VibeHubNotifier {
  _Hub(this.calls, this.rows);
  final List<String> calls;
  final List<FiestaReviewRow> rows;
  @override
  VibeHubState build() => const VibeHubState(fiestaMode: true);
  @override
  Future<void> setFiestaDance(FiestaDanceMode mode) async {
    calls.add('mode:${mode.name}');
    state = state.copyWith(fiestaDance: mode);
  }

  @override
  Future<List<FiestaReviewRow>> fiestaReview() async => rows;
  @override
  Future<void> setFiestaMark(String path, FiestaMark? mark) async =>
      calls.add('mark:${fiestaReviewName(path)}:${mark?.name}');
  @override
  void refreshFiesta() => calls.add('refresh');
}

class _Ui extends DjUiNotifier {
  _Ui(this.mode);
  final DjMode mode;
  @override
  DjUiState build() => DjUiState(mode: mode);
}

void main() {
  group('puntaje', () {
    test('salsa de pista arriba, balada lenta abajo, sin datos = null', () {
      final double salsa = danceScore(_salsa, sub: 'Salsa')!;
      final double balada = danceScore(_balada, sub: 'Baladas Espanol')!;
      expect(salsa, greaterThan(75));
      expect(balada, lessThan(kFiestaScoreFloor));
      expect(danceScore(const DanceInputs(bpm: 120)), isNull);
      expect(danceSubPrior('Baladas Ingles'), lessThan(0));
      expect(danceSubPrior('Merengues'), greaterThan(0));
    });

    test('medio tiempo: manda el pulso (onsets), no el BPM bruto', () {
      const DancePulse doble = DancePulse(
        clarity: 0.8,
        onsetRate: 3.0,
        tempo: 128,
      );
      expect(danceEffectiveBpm(64, doble), 128);
      expect(
        danceEffectiveBpm(
          70,
          const DancePulse(clarity: 0.8, onsetRate: 3.0, tempo: 70),
        ),
        140,
      );
      expect(
        danceEffectiveBpm(
          70,
          const DancePulse(clarity: 0.3, onsetRate: 1.5, tempo: 70),
        ),
        70,
      );
      expect(danceTempoFit(120), 1);
      expect(danceTempoFit(60), 0);
    });

    test('pulso de PCM: golpes a 120 BPM claros; ruido sin pulso', () {
      final DancePulse p = dancePulseFromPcm(_clicks(120), kDancePcmRate)!;
      expect(p.tempo, inInclusiveRange(110, 130));
      expect(p.clarity, greaterThan(0.6));
      expect(p.onsetRate, inInclusiveRange(1.5, 2.6));
      final DancePulse? n = dancePulseFromPcm(_noise(), kDancePcmRate);
      expect(n == null || n.clarity < p.clarity * 0.6, isTrue);
      expect(dancePulseFromPcm(Uint8List(100), kDancePcmRate), isNull);
      expect(
        dancePulseFromPcm(Uint8List(kDancePcmRate * 8), kDancePcmRate),
        isNull,
      );
    });

    test('piso absoluto: flojo de energia fuera aunque el pulso sea bueno', () {
      const DanceInputs floja = DanceInputs(
        pulse: DancePulse(clarity: 1, onsetRate: 3.5, tempo: 128),
        beatDensity: 0.5,
        rms: 0.7,
        energyRaw: 0.33,
        bpm: 128,
      );
      final double sc = danceScore(floja, sub: 'Salsa')!;
      expect(sc, greaterThan(kFiestaScoreFloor));
      expect(fiestaBelowFloor(floja, sc), isTrue);
      expect(fiestaBelowFloor(_salsa, danceScore(_salsa)), isFalse);
    });
  });

  group('seleccion', () {
    // Salsa: s0..s11 (s0 y s1 flojas), Baladas: b0..b9 lentas salvo b0.
    final Map<String, List<String>> groups = <String, List<String>>{
      'Salsa': <String>[for (int i = 0; i < 12; i++) 'C:/M/Salsa/s$i.mp3'],
      'Baladas Espanol': <String>[
        for (int i = 0; i < 10; i++) 'C:/M/Baladas/b$i.mp3',
      ],
    };
    DanceInputs? inputs(String p) {
      final String n = p.split('/').last;
      final int i = int.parse(n.substring(1, n.length - 4));
      if (n.startsWith('s')) {
        return DanceInputs(
          pulse: DancePulse(clarity: 0.5 + i * 0.04, onsetRate: 3, tempo: 96),
          beatDensity: 0.30 + i * 0.015,
          rms: 0.68,
          energyRaw: i < 2 ? 0.33 : 0.45 + i * 0.01,
          bpm: 96,
          // DIF-80: probabilidad bailable del modelo.
          prob: i < 2 ? 0.20 : 0.52 + i * 0.04,
        );
      }
      return DanceInputs(prob: i == 0 ? 0.90 : 0.10);
    }

    test('Auto: fuera flojas y lentas; la marca manual gana', () {
      final Map<String, FiestaMark> marks = <String, FiestaMark>{
        'C:/M/Salsa/s0.mp3': FiestaMark.always,
        'C:/M/Salsa/s11.mp3': FiestaMark.never,
      };
      final FiestaSelection sel = fiestaDanceSelect(
        groups,
        mode: FiestaDanceMode.auto,
        inputsOf: inputs,
        markOf: (String p) => marks[p],
      );
      final List<String> salsa = sel.groups['Salsa']!;
      expect(salsa, contains('C:/M/Salsa/s0.mp3'));
      expect(salsa, isNot(contains('C:/M/Salsa/s1.mp3')));
      expect(salsa, isNot(contains('C:/M/Salsa/s11.mp3')));
      expect(sel.why['C:/M/Salsa/s1.mp3'], FiestaWhy.low);
      expect(sel.why['C:/M/Salsa/s0.mp3'], FiestaWhy.marked);
      expect(sel.why['C:/M/Salsa/s11.mp3'], FiestaWhy.banned);
      // Orden de la lista conservado.
      expect(salsa, <String>[
        for (final String p in groups['Salsa']!)
          if (salsa.contains(p)) p,
      ]);
      // Baladas: solo la bailable (las lentas no llegan al 70 %).
      expect(sel.groups['Baladas Espanol'], <String>['C:/M/Baladas/b0.mp3']);
      expect(sel.why['C:/M/Baladas/b5.mp3'], FiestaWhy.low);
    });

    test('DIF-80: entra solo con probabilidad >= 0.70; sin analizar no '
        'entra (sin relleno ni porcentaje)', () {
      final Map<String, List<String>> big = <String, List<String>>{
        'Salsa': <String>[for (int i = 2; i < 12; i++) 'C:/M/Salsa/s$i.mp3'],
      };
      final FiestaSelection a = fiestaDanceSelect(
        big,
        mode: FiestaDanceMode.auto,
        inputsOf: inputs,
      );
      // s5 (0.72) a s11 entran; s2..s4 (bajo 0.70) quedan fuera.
      expect(a.groups['Salsa'], <String>[
        for (int i = 5; i < 12; i++) 'C:/M/Salsa/s$i.mp3',
      ]);
      expect(a.why['C:/M/Salsa/s4.mp3'], FiestaWhy.low);
      // Con medidas y sin analizar mezcladas: las sin analizar no entran.
      final Map<String, List<String>> mixed = <String, List<String>>{
        'Salsa': <String>[
          'C:/M/Salsa/s9.mp3',
          'C:/M/Salsa/s10.mp3',
          for (int i = 0; i < 9; i++) 'C:/M/Nuevas/u$i.mp3',
        ],
      };
      final FiestaSelection c = fiestaDanceSelect(
        mixed,
        mode: FiestaDanceMode.auto,
        inputsOf: (String p) => p.contains('/u') ? null : inputs(p),
      );
      expect(c.groups['Salsa'], <String>[
        'C:/M/Salsa/s9.mp3',
        'C:/M/Salsa/s10.mp3',
      ]);
      expect(c.why['C:/M/Nuevas/u0.mp3'], FiestaWhy.unmeasured);
    });

    test(
      'Manual solo las marcadas; Todas sin cambios; nada analizado = nada '
      'entra (DIF-80)',
      () {
        final FiestaSelection m = fiestaDanceSelect(
          groups,
          mode: FiestaDanceMode.manual,
          inputsOf: inputs,
          markOf: (String p) => p.endsWith('b3.mp3') ? FiestaMark.always : null,
        );
        expect(m.groups, <String, List<String>>{
          'Baladas Espanol': <String>['C:/M/Baladas/b3.mp3'],
        });
        final FiestaSelection t = fiestaDanceSelect(
          groups,
          mode: FiestaDanceMode.todas,
          inputsOf: inputs,
        );
        expect(t.groups, groups);
        final FiestaSelection u = fiestaDanceSelect(
          groups,
          mode: FiestaDanceMode.auto,
          inputsOf: (_) => null,
        );
        expect(u.groups, isEmpty);
        expect(fiestaDanceModeFrom('manual'), FiestaDanceMode.manual);
        expect(fiestaDanceModeFrom(null), FiestaDanceMode.auto);
      },
    );
  });

  group('espejo y hub', () {
    late Directory tmp;
    late String root;

    setUp(() async {
      tmp = Directory.systemTemp.createTempSync('gmx3247_');
      root = '${tmp.path}${_s}Music${_s}ReGenial';
      for (int i = 0; i < 6; i++) {
        File('$root${_s}80s Ingles${_s}New Wave y Punk${_s}Punk $i.mp3')
          ..createSync(recursive: true)
          ..writeAsBytesSync(List<int>.filled(64, 7));
      }
      debugLibraryCacheRoot = '${tmp.path}${_s}folder_cache';
      FiestaMarks.debugReset();
      FiestaPulseCache.debugReset();
      debugVibeRootOverride = root;
      debugTrackGenreIndexPath = '${tmp.path}${_s}idx.json';
      debugVibeHubStatePath = '${tmp.path}${_s}automix_state.json';
      debugStationSessionsPath = '${tmp.path}${_s}sessions.json';
      debugFolderListenPath = '${tmp.path}${_s}folder_listen.json';
      debugDjUiPath = '${tmp.path}${_s}_dj_ui.json';
      final List<VibeGenre> genres = await scanVibeGenres(root);
      debugVibeHubScan = (String r) async => genres;
      debugStationSplit = await scanStationSplit(root, genres);
    });

    tearDown(() {
      debugLibraryCacheRoot = null;
      debugFiestaDanceDecode = null;
      debugFiestaInputs = null;
      debugFiestaMarks = null;
      debugFiestaGroups = null;
      FiestaMarks.debugReset();
      FiestaPulseCache.debugReset();
      debugVibeRootOverride = null;
      debugTrackGenreIndexPath = null;
      debugVibeHubStatePath = null;
      debugStationSessionsPath = null;
      debugFolderListenPath = null;
      debugDjUiPath = null;
      debugVibeHubScan = null;
      debugStationSplit = null;
      debugStationPlay = null;
      try {
        tmp.deleteSync(recursive: true);
      } catch (_) {}
    });

    test('marcas ✓/✗ en folder_cache (nunca en la biblioteca) y pulso '
        'cacheado por mtime con una sola pasada', () async {
      final String song =
          '$root${_s}80s Ingles${_s}New Wave y Punk'
          '${_s}Punk 1.mp3';
      await FiestaMarks.set(song, FiestaMark.always);
      final File marks = File(fiestaMarksPath());
      expect(marks.existsSync(), isTrue);
      expect(marks.path.startsWith(debugLibraryCacheRoot!), isTrue);
      expect(marks.readAsStringSync(), contains('"mtimeMs"'));
      FiestaMarks.debugReset();
      expect(FiestaMarks.of(song), FiestaMark.always);
      await FiestaMarks.set(song, null);
      expect(FiestaMarks.of(song), isNull);
      // Nada nuevo dentro de la biblioteca.
      final List<String> inLib = <String>[
        for (final FileSystemEntity e in Directory(
          root,
        ).listSync(recursive: true))
          if (e is File && !e.path.endsWith('.mp3')) e.path,
      ];
      expect(inLib, isEmpty);
      int decodes = 0;
      debugFiestaDanceDecode = (String p, int start, int len) async {
        decodes++;
        return _clicks(124, secs: len);
      };
      final DancePulse p1 = (await analyzeDancePulse(song))!;
      expect(decodes, 2); // dos ventanas
      expect(p1.tempo, inInclusiveRange(114, 134));
      await analyzeDancePulse(song);
      expect(decodes, 2); // cacheado
      await FiestaPulseCache.flush();
      expect(File(fiestaPulsePath()).existsSync(), isTrue);
      FiestaPulseCache.debugReset();
      expect(FiestaPulseCache.peek(song), isNotNull);
      // mtime nuevo: se vuelve a medir.
      File(song).setLastModifiedSync(DateTime(2030));
      await analyzeDancePulse(song);
      expect(decodes, 4);
      // El PCM de Camelot tambien deja pulso (sin otra decodificacion).
      final String other = song.replaceAll('Punk 1', 'Punk 2');
      noteDancePcm(other, _clicks(100), kDancePcmRate);
      expect(FiestaPulseCache.peek(other), isNotNull);
    });

    test('Fiesta Auto en la estacion: fuera las flojas, la ✓ entra, el '
        'filtro se guarda; Automix sigue con todas', () async {
      debugStationPlay = (StationPlan p) async {};
      final List<Map<String, List<String>>> seen =
          <Map<String, List<String>>>[];
      debugFiestaGroups = seen.add;
      debugFiestaInputs = (String p) {
        final bool weak = p.contains('Punk 0') || p.contains('Punk 1');
        return DanceInputs(
          pulse: const DancePulse(clarity: 0.9, onsetRate: 3.5, tempo: 160),
          beatDensity: 0.4,
          rms: 0.7,
          energyRaw: weak ? 0.30 : 0.50,
          bpm: 160,
          prob: weak ? 0.30 : 0.90,
        );
      };
      final Map<String, FiestaMark> marks = <String, FiestaMark>{};
      debugFiestaMarks = (String p) {
        for (final MapEntry<String, FiestaMark> e in marks.entries) {
          if (p.contains(e.key)) return e.value;
        }
        return null;
      };
      final ProviderContainer c = ProviderContainer(
        overrides: [liveDjProvider.overrideWith(_IdleLive.new)],
      );
      addTearDown(c.dispose);
      final VibeHubNotifier hub = c.read(vibeHubProvider.notifier);
      await hub.refresh();
      // Automix (Fiesta apagada): todas, sin filtro.
      expect(await hub.playStation('ochenteras', <String>['Punk']), 6);
      expect(seen, isEmpty);
      await hub.setFiestaMode(true);
      expect(await hub.playStation('ochenteras', <String>['Punk']), 4);
      List<String> names() => <String>[
        for (final List<String> g in seen.last.values)
          for (final String p in g) p.split(_s).last,
      ]..sort();
      expect(names(), <String>[
        'Punk 2.mp3',
        'Punk 3.mp3',
        'Punk 4.mp3',
        'Punk 5.mp3',
      ]);
      expect(c.read(vibeHubProvider).message, contains('4 bailables de 6'));
      marks['Punk 0'] = FiestaMark.always;
      marks['Punk 5'] = FiestaMark.never;
      expect(await hub.playStation('ochenteras', <String>['Punk']), 4);
      expect(names(), contains('Punk 0.mp3'));
      expect(names(), isNot(contains('Punk 5.mp3')));
      // Todas: como antes de 3.2.47 salvo la marcada Lenta/nunca (Punk 5):
      // Gabriel 2026-12-10, en Fiesta nunca lentas, tampoco en Todas.
      await hub.setFiestaDance(FiestaDanceMode.todas);
      expect(await hub.playStation('ochenteras', <String>['Punk']), 5);
      final Object? doc = readModeDoc(debugVibeHubStatePath!)['vibeHub'];
      expect((doc! as Map<Object?, Object?>)['fiestaDance'], 'todas');
      final ProviderContainer c2 = ProviderContainer(
        overrides: [liveDjProvider.overrideWith(_IdleLive.new)],
      );
      addTearDown(c2.dispose);
      expect(c2.read(vibeHubProvider).fiestaDance, FiestaDanceMode.todas);
      // Revisar Fiesta: filas por genero con puntaje y marca.
      await hub.setFiestaDance(FiestaDanceMode.auto);
      final List<FiestaReviewRow> rows = await hub.fiestaReview();
      expect(rows, hasLength(6));
      final FiestaReviewRow r0 = rows.firstWhere(
        (FiestaReviewRow r) => r.path.contains('Punk 0'),
      );
      expect(r0.mark, FiestaMark.always);
      expect(r0.plays, isTrue);
      final FiestaReviewRow r1 = rows.firstWhere(
        (FiestaReviewRow r) => r.path.contains('Punk 1'),
      );
      expect(r1.plays, isFalse);
      expect(r1.why, FiestaWhy.low);
      expect(r1.score, isNotNull);
      await hub.stationsSettled;
    });

    test('cableado: Dart puro, sin FFI nuevo ni bindings; veto intacto', () {
      String src(String p) => File(p.replaceAll('/', _s)).readAsStringSync();
      final String core = src('lib/core/fiesta_dance.dart');
      expect(core.contains('package:flutter'), isFalse);
      expect(core.contains('src/rust'), isFalse);
      final String store = src('lib/core/fiesta_dance_store.dart');
      expect(store, contains('decodeMonoPcm'));
      expect(store, contains('libraryCacheRoot()'));
      expect(src('lib/core/track_energy.dart'), contains('noteDancePcm('));
      final String hub = src('lib/providers/vibe_hub_provider.dart');
      expect(hub, contains('Future<Map<String, List<String>>> _fiestaDance('));
      expect(hub, contains('fiestaGroups(all)'));
      for (final String v in <String>[
        'lib/providers/livedj_provider.dart',
        'lib/providers/automix_provider.dart',
      ]) {
        if (!File(v.replaceAll('/', _s)).existsSync()) continue;
        expect(src(v).contains('fiesta_dance'), isFalse, reason: v);
      }
    });
  });

  group('pantalla', () {
    bool realFont = false;

    setUpAll(() async {
      final String win = Platform.environment['WINDIR'] ?? r'C:\Windows';
      final Map<String, String> fonts = <String, String>{
        'Consolas': '$win\\Fonts\\consola.ttf',
        'Roboto': '$win\\Fonts\\segoeui.ttf',
      };
      bool all = true;
      for (final MapEntry<String, String> e in fonts.entries) {
        final File f = File(e.value);
        if (!f.existsSync()) {
          all = false;
          continue;
        }
        await (FontLoader(e.key)..addFont(
              Future<ByteData>.value(ByteData.sublistView(f.readAsBytesSync())),
            ))
            .load();
      }
      realFont = all;
    });

    final List<FiestaReviewRow> rows = <FiestaReviewRow>[
      const FiestaReviewRow(
        sub: 'Salsa',
        path: 'C:/M/Salsa/Grupo Niche - Cali Pachanguero.mp3',
        plays: true,
        score: 88,
        why: FiestaWhy.top,
      ),
      const FiestaReviewRow(
        sub: 'Salsa',
        path: 'C:/M/Salsa/Victor Manuelle - Como Una Estrella.mp3',
        plays: false,
        score: 55,
        why: FiestaWhy.floor,
      ),
      const FiestaReviewRow(
        sub: 'Baladas Espanol',
        path: 'C:/M/Baladas/Luis Miguel - Usted.mp3',
        plays: false,
        score: 27,
        why: FiestaWhy.floor,
      ),
    ];

    for (final Size size in const <Size>[
      Size(360, 640),
      Size(393, 852),
      Size(1400, 900),
    ]) {
      testWidgets('Fiesta ${size.width.toInt()}x${size.height.toInt()}: '
          'Auto | Manual | Todas y Revisar sin desbordar', (
        WidgetTester t,
      ) async {
        t.view.physicalSize = size;
        t.view.devicePixelRatio = 1;
        addTearDown(t.view.reset);
        final List<String> calls = <String>[];
        await t.pumpWidget(
          ProviderScope(
            overrides: [
              djUiProvider.overrideWith(() => _Ui(DjMode.fiesta)),
              vibeHubProvider.overrideWith(() => _Hub(calls, rows)),
              liveDjProvider.overrideWith(_IdleLive.new),
            ],
            child: MaterialApp(
              theme: GatoMixTheme.darkTheme,
              home: Scaffold(
                body: Column(
                  children: <Widget>[
                    DjModeBar(compact: size.width < 600),
                    FiestaDanceBar(compact: size.width < 600),
                  ],
                ),
              ),
            ),
          ),
        );
        await t.pump();
        expect(t.takeException(), isNull, reason: 'fuente real: $realFont');
        expect(find.byKey(const Key('fiesta-dance-bar')), findsOneWidget);
        for (final String m in <String>['Auto', 'Manual', 'Todas']) {
          expect(find.text(m), findsOneWidget);
        }
        await t.tap(find.byKey(const Key('fiesta-dance-todas')));
        await t.pump();
        expect(calls, <String>['mode:todas']);
        await t.tap(find.byKey(const Key('fiesta-review-open')));
        await t.pumpAndSettle();
        expect(t.takeException(), isNull);
        expect(find.byKey(const Key('fiesta-review-dialog')), findsOneWidget);
        expect(find.text('Salsa · suenan 1 de 2'), findsOneWidget);
        expect(find.text('Baladas Espanol · suenan 0 de 1'), findsOneWidget);
        expect(find.textContaining('Floja de energía'), findsNWidgets(2));
        // Fila 2 = Victor Manuelle (tras la cabecera Baladas y Usted no:
        // orden de la lista dada: Salsa, Salsa, Baladas -> items 0 cab,
        // 1, 2, 3 cab, 4).
        await t.tap(find.byKey(const Key('fiesta-mark-always-2')));
        await t.pumpAndSettle();
        expect(calls.last, 'mark:Victor Manuelle - Como Una Estrella:always');
        await t.tap(find.byKey(const Key('fiesta-review-close')));
        await t.pumpAndSettle();
        expect(calls.last, 'refresh');
        expect(find.byKey(const Key('fiesta-review-dialog')), findsNothing);
      });
    }

    testWidgets('fuera de Fiesta la fila no aparece', (WidgetTester t) async {
      await t.pumpWidget(
        ProviderScope(
          overrides: [
            djUiProvider.overrideWith(() => _Ui(DjMode.automix)),
            vibeHubProvider.overrideWith(() => _Hub(<String>[], rows)),
          ],
          child: const MaterialApp(home: Scaffold(body: FiestaDanceBar())),
        ),
      );
      expect(find.byKey(const Key('fiesta-dance-bar')), findsNothing);
    });
  });
}

class _IdleLive extends LiveDjNotifier {
  @override
  LiveDjState build() => LiveDjState();
}
