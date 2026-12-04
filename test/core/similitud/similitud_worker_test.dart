// Similitud C8: trabajador en segundo plano. Importa el paquete primero (lo
// que trae no se calcula), luego de a una cancion lo que falta; pausa por
// bateria, calor o musica sonando. Sin Rust (calculo falso); %TEMP%.
import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:gatomix/core/similitud/similitud_math.dart';
import 'package:gatomix/core/similitud/similitud_service.dart';
import 'package:gatomix/core/similitud/similitud_store.dart';
import 'package:gatomix/core/similitud/similitud_worker.dart';

List<double> _v(int i) {
  final List<double> v = List<double>.filled(320, 0);
  v[i % 320] = 1;
  return v;
}

void main() {
  late Directory tmp;
  late String music;
  late String lib;
  final String sep = Platform.pathSeparator;
  late List<String> embedded;
  late int inFlight;
  late int maxInFlight;

  setUp(() {
    tmp = Directory.systemTemp.createTempSync('gmx_simwork_');
    music = '${tmp.path}${sep}Music';
    lib = '$music${sep}ReGenial';
    for (final String n in <String>['a', 'b', 'c', 'd', 'b_K']) {
      File('$lib$sep$n.mp3')
        ..createSync(recursive: true)
        ..writeAsBytesSync(List<int>.filled(10, 1));
    }
    embedded = <String>[];
    inFlight = 0;
    maxInFlight = 0;
  });

  tearDown(() {
    if (tmp.existsSync()) tmp.deleteSync(recursive: true);
  });

  Future<SimilitudService> svc() => SimilitudService.open(
    supportDir: () async => '${tmp.path}${sep}soporte',
    loadString: (String k) async => throw StateError('sin bundle'),
  );

  Future<SimClipsData> fakeEmbed(String p, int n) async {
    inFlight++;
    if (inFlight > maxInFlight) maxInFlight = inFlight;
    embedded.add('${p.split(RegExp(r'[\\/]')).last}:$n');
    await Future<void>.delayed(const Duration(milliseconds: 5));
    inFlight--;
    return SimClipsData(
      <List<double>>[_v(embedded.length), _v(7)],
      <double>[-20, -20],
    );
  }

  void writePackage(List<String> names) {
    File('$music$sep$kSimPackageFile').writeAsStringSync(
      jsonEncode(<String, dynamic>{
        'formato': kSimPackageFormat,
        'version': 1,
        'modelo': kSimModel,
        'recortes': 13,
        'canciones': <Map<String, dynamic>>[
          for (final String n in names)
            <String, dynamic>{
              'ruta': 'ReGenial/$n.mp3',
              'bytes': 10,
              'vec': simVecToBase64(simL2(_v(n.codeUnitAt(0)))),
            },
        ],
      }),
    );
  }

  SimilitudWorker worker(
    SimilitudService s, {
    SimEmbedFn? embed,
    Future<SimHealth> Function()? health,
    bool Function()? playing,
    int recortes = kSimClipsDefault,
  }) => SimilitudWorker(
    service: s,
    roots: () => <String>[lib],
    embed: embed ?? fakeEmbed,
    health: health,
    isPlaying: playing,
    recortes: recortes,
    gap: Duration.zero,
  );

  test(
    'con paquete: importa y calcula solo lo que falta, de a una, sin _K',
    () async {
      writePackage(<String>['a', 'b', 'c']);
      final SimilitudService s = await svc();
      final SimWorkerReport r = await worker(s).runBatch();
      expect(r.imported?.imported, 3);
      expect(embedded, <String>[
        'd.mp3:13',
      ], reason: 'a, b, c vienen del paquete; b_K nunca');
      expect(maxInFlight, 1);
      expect(r.computed, 1);
      expect(s.count, 4);
      // Segunda pasada: nada nuevo, el paquete no se reimporta.
      embedded.clear();
      final SimWorkerReport again = await worker(s).runBatch();
      expect(embedded, isEmpty);
      expect(again.pending, 0);
    },
  );

  test(
    'sin paquete: calcula todo desde cero (modo rapido = 5 recortes) y persiste',
    () async {
      final SimilitudService s = await svc();
      final SimWorkerReport r = await worker(
        s,
        recortes: kSimClipsFast,
      ).runBatch();
      expect(r.imported, isNull);
      expect(embedded, <String>['a.mp3:5', 'b.mp3:5', 'c.mp3:5', 'd.mp3:5']);
      expect(maxInFlight, 1);
      final SimilitudService reopened = await svc();
      expect(reopened.count, 4);
      expect(reopened.store.entryOf('$lib${sep}a.mp3')?.source, kSimFromPhone);
    },
  );

  test('pausa: bateria baja sin cargar, calor o musica sonando', () async {
    final SimilitudService s = await svc();
    Future<SimHealth> low() async => const SimHealth(battery: 20);
    Future<SimHealth> lowCharging() async =>
        const SimHealth(battery: 20, charging: true);
    Future<SimHealth> hot() async => const SimHealth(battery: 90, hot: true);
    expect(
      (await worker(s, health: low).runBatch()).pausedBy,
      SimPause.battery,
    );
    expect((await worker(s, health: hot).runBatch()).pausedBy, SimPause.hot);
    expect(
      (await worker(s, playing: () => true).runBatch()).pausedBy,
      SimPause.playing,
    );
    expect(embedded, isEmpty);
    final SimWorkerReport ok = await worker(
      s,
      health: lowCharging,
    ).runBatch(max: 2);
    expect(ok.pausedBy, SimPause.none);
    expect(embedded.length, 2);
  });

  test(
    'una cancion que falla no frena las demas; sin modelo solo importa',
    () async {
      final SimilitudService s = await svc();
      Future<SimClipsData> flaky(String p, int n) async {
        if (p.endsWith('b.mp3')) throw StateError('mp3 roto');
        return fakeEmbed(p, n);
      }

      final SimWorkerReport r = await worker(s, embed: flaky).runBatch();
      expect(<int>[r.computed, r.failed], <int>[3, 1]);
      writePackage(<String>['b']);
      final SimilitudService s2 = await svc();
      final SimWorkerReport onlyImport = await SimilitudWorker(
        service: s2,
        roots: () => <String>[lib],
        gap: Duration.zero,
      ).runBatch();
      expect(onlyImport.imported?.imported, 1);
      expect(onlyImport.computed, 0);
    },
  );
}
