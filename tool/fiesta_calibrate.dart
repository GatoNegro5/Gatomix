// 3.2.47: calibracion del puntaje bailable con una muestra estratificada
// pequena (3 por sub-genero: energia baja, media y alta). Solo lectura de
// la biblioteca y del espejo; no escribe nada. Uso (Windows):
//   dart run tool/fiesta_calibrate.dart <dll de rust_lib_gatomix_player>
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:gatomix/core/fiesta_dance.dart';
import 'package:gatomix/src/rust/api/core_dsp.dart' show decodeMonoPcm;
import 'package:gatomix/src/rust/frb_generated.dart';
import 'package:flutter_rust_bridge/flutter_rust_bridge_for_generated.dart'
    show ExternalLibrary;

const List<String> kSubs = <String>[
  'ReGenial/Salsa',
  'ReGenial/Cumbias',
  'ReGenial/Merengues',
  'ReGenial/Vallenatos',
  'ReGenial/Bachatas',
  'ReGenial/Fiesta',
  'ReGenial/Baladas Espanol',
  'ReGenial/Baladas Ingles',
  '80s Ingles/Rock',
  '80s Ingles/Disco',
  '80s Ingles/New Wave y Punk',
  'Actualidad Espanol/Reggaeton',
];

double bpmFromName(String name) {
  final RegExpMatch? m = RegExp(
    r'(\d{2,3}(?:[.,]\d)?)\s*bpm',
    caseSensitive: false,
  ).firstMatch(name);
  return m == null ? 0 : double.parse(m.group(1)!.replaceAll(',', '.'));
}

Future<void> main(List<String> args) async {
  await RustLib.init(externalLibrary: ExternalLibrary.open(args.first));
  final String root =
      '${Platform.environment['LOCALAPPDATA']}\\GatoMix\\folder_cache';
  final Map<String, List<MapEntry<String, Map<String, dynamic>>>> bySub =
      <String, List<MapEntry<String, Map<String, dynamic>>>>{};
  final Map<String, double> docBpm = <String, double>{};
  final Set<String> extras = <String>{
    for (final String a in args.skip(1)) a.toLowerCase(),
  };
  final Map<String, Map<String, dynamic>> extraDna =
      <String, Map<String, dynamic>>{};
  for (final FileSystemEntity f in Directory(root).listSync()) {
    if (f is! File || !f.path.endsWith('.gatomix.json')) continue;
    Object? d;
    try {
      d = jsonDecode(f.readAsStringSync());
    } catch (_) {
      continue;
    }
    if (d is! Map) continue;
    final Object? meta = d['djMetadata'];
    if (meta is Map) {
      for (final MapEntry<dynamic, dynamic> e in meta.entries) {
        final Object? v = e.value;
        final Object? b = v is num ? v : (v is Map ? v['bpm'] : null);
        if (b is num) docBpm[(e.key as String).toLowerCase()] = b.toDouble();
      }
    }
    final Object? dna = d['dna'];
    if (dna is! Map) continue;
    for (final MapEntry<dynamic, dynamic> e in dna.entries) {
      final String p = e.key as String;
      if (extras.contains(p.toLowerCase()) && e.value is Map) {
        extraDna[p.toLowerCase()] = Map<String, dynamic>.from(e.value as Map);
      }
      final List<String> parts = p.replaceAll('\\', '/').split('/');
      if (parts.length < 3) continue;
      final String sub =
          '${parts[parts.length - 3]}/${parts[parts.length - 2]}';
      if (!kSubs.contains(sub) || e.value is! Map) continue;
      bySub
          .putIfAbsent(sub, () => <MapEntry<String, Map<String, dynamic>>>[])
          .add(
            MapEntry<String, Map<String, dynamic>>(
              p,
              Map<String, dynamic>.from(e.value as Map),
            ),
          );
    }
  }
  // 3.2.48: rutas extra (despues del dll) con su ADN del espejo.
  final Map<String, Map<String, dynamic>> allDna =
      <String, Map<String, dynamic>>{
        for (final List<MapEntry<String, Map<String, dynamic>>> v
            in bySub.values)
          for (final MapEntry<String, Map<String, dynamic>> e in v)
            e.key.toLowerCase(): e.value,
      };
  allDna.addAll(extraDna);
  stdout.writeln('sub|cancion|eRaw|lvl|clar|ons|tempo|bpm|puntaje|piso');
  for (final String sub in <String>[...kSubs, 'EXTRA']) {
    final List<MapEntry<String, Map<String, dynamic>>> v = sub == 'EXTRA'
        ? <MapEntry<String, Map<String, dynamic>>>[
            for (final String x in args.skip(1))
              if (allDna[x.toLowerCase()] != null)
                MapEntry<String, Map<String, dynamic>>(
                  x,
                  allDna[x.toLowerCase()]!,
                ),
          ]
        : bySub[sub] ?? <MapEntry<String, Map<String, dynamic>>>[];
    if (v.isEmpty) continue;
    v.sort(
      (a, b) =>
          (a.value['energyRaw'] as num).compareTo(b.value['energyRaw'] as num),
    );
    final List<MapEntry<String, Map<String, dynamic>>> pick = sub == 'EXTRA'
        ? v
        : <MapEntry<String, Map<String, dynamic>>>[
            v.first,
            v[v.length ~/ 2],
            v.last,
          ];
    for (final MapEntry<String, Map<String, dynamic>> e in pick) {
      final String path = e.key;
      if (!File(path).existsSync()) continue;
      final List<DancePulse> wins = <DancePulse>[];
      for (final int start in <int>[40, 100]) {
        try {
          final Uint8List pcm = await decodeMonoPcm(
            inputPath: path,
            startSecs: start,
            lengthSecs: kDanceWindowSecs,
            targetRate: kDancePcmRate,
          );
          final DancePulse? p = dancePulseFromPcm(pcm, kDancePcmRate);
          if (p != null) wins.add(p);
        } catch (_) {}
      }
      final DancePulse? pulse = DancePulse.combine(wins);
      final String name = path.split('\\').last;
      double bpm = docBpm[path.toLowerCase()] ?? bpmFromName(name);
      final DanceInputs inp = DanceInputs(
        pulse: pulse,
        beatDensity: (e.value['beatDensity'] as num?)?.toDouble(),
        rms: (e.value['energy'] as num?)?.toDouble(),
        bass: (e.value['bassRatio'] as num?)?.toDouble(),
        brightness: (e.value['brightness'] as num?)?.toDouble(),
        energyRaw: (e.value['energyRaw'] as num?)?.toDouble(),
        bpm: bpm,
      );
      final List<String> pp = path.split('\\');
      final String s2 = sub == 'EXTRA'
          ? pp[pp.length - 2]
          : sub.split('/').last;
      final double? sc = danceScore(inp, sub: s2);
      stdout.writeln(
        '$s2|${name.length > 42 ? name.substring(0, 42) : name}|'
        '${inp.energyRaw?.toStringAsFixed(3)}|${e.value['energyLevel']}|'
        '${pulse?.clarity.toStringAsFixed(2)}|'
        '${pulse?.onsetRate.toStringAsFixed(2)}|'
        '${pulse?.tempo.toStringAsFixed(0)}|${bpm.toStringAsFixed(0)}|'
        '${sc?.toStringAsFixed(0)}|${fiestaBelowFloor(inp, sc) ? 'FLOJA' : 'ok'}',
      );
    }
  }
  exit(0);
}
