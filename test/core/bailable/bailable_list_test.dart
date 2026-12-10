// DIF-82 (Gabriel t709u + t710u): formato y mezcla de la lista de bailable
// que viaja con la musica. Puro: sin disco ni audio.
import 'package:flutter_test/flutter_test.dart';
import 'package:gatomix/core/bailable/bailable_list.dart';

BailableEntry _a(
  String rel, {
  int size = 100,
  double prob = 0.8,
  int model = 1,
  int at = 1000,
  String? mark,
  int markMs = 0,
}) => BailableEntry(
  rel: rel,
  size: size,
  prob: prob,
  model: model,
  analyzedMs: at,
  mark: mark,
  markMs: markMs,
);

BailableEntry _m(String rel, String mark, int ms) =>
    BailableEntry(rel: rel, mark: mark, markMs: ms);

void main() {
  test('clave: separadores, mayusculas y acentos no importan', () {
    expect(
      bailableKeyOf(r'Salsa\Tema Uno.MP3'),
      bailableKeyOf('salsa/tema uno.mp3'),
    );
    expect(
      bailableKeyOf('ReGenial/Salsa/Año.mp3'),
      bailableKeyOf('regenial/salsa/año.mp3'),
    );
    expect(
      bailableKeyOf('ReGenial/Salsa/Año.mp3'),
      isNot(bailableKeyOf('ReGenial/Salsa/Ano.mp3')),
    );
  });

  test('copias del sistema: (1), (2), - Copy; nunca el principal ni otros', () {
    for (final String n in <String>[
      '.gatomix_bailable (1).json',
      '.gatomix_bailable(2).json',
      '.gatomix_bailable (12).json',
      '.gatomix_bailable - Copy.json',
      '.gatomix_bailable - Copia (2).json',
    ]) {
      expect(isBailableCopyName(n), isTrue, reason: n);
    }
    for (final String n in <String>[
      kBailableFileName,
      kBailableTmpName,
      '.gatomix_bailable.json.bak',
      '.gatomix_bailable (1).json.tmp',
      'gatomix_bailable (1).json',
      'notas (1).json',
      '.gatomix_bailable_x.json',
      'Cancion (1).mp3',
    ]) {
      expect(isBailableCopyName(n), isFalse, reason: n);
    }
  });

  test('ida y vuelta del documento; las entradas malas se saltan', () {
    final Map<String, BailableEntry> m = <String, BailableEntry>{};
    for (final BailableEntry e in <BailableEntry>[
      _a('Salsa/Uno.mp3', prob: 0.91, mark: kBailableNever, markMs: 5),
      _m('Salsa/Solo marca.mp3', kBailableAlways, 7),
    ]) {
      m[e.key] = e;
    }
    final String text = encodeBailableDoc(m, model: 1);
    final Map<String, BailableEntry> back = decodeBailableDoc(text)!;
    expect(back.keys.toSet(), m.keys.toSet());
    expect(back[bailableKeyOf('Salsa/Uno.mp3')]!.prob, 0.91);
    expect(back[bailableKeyOf('Salsa/Uno.mp3')]!.mark, kBailableNever);
    expect(back[bailableKeyOf('Salsa/Solo marca.mp3')]!.size, 0);
    expect(encodeBailableTracks(back), encodeBailableTracks(m));
    // Entradas rotas: se saltan, el resto vive.
    final String partly =
        '{"format":"gatomix-bailable","schema":1,"tracks":{"a":5,"b":{"p":""},'
        '"c":{"p":"X/Ok.mp3","prob":0.5,"m":1,"s":3}}}';
    expect(decodeBailableDoc(partly)!.keys, <String>[
      bailableKeyOf('X/Ok.mp3'),
    ]);
  });

  test('archivo roto o de otra cosa: null, jamas lanza', () {
    expect(decodeBailableDoc('{no es json'), isNull);
    expect(decodeBailableDoc(''), isNull);
    expect(decodeBailableDoc('[]'), isNull);
    expect(decodeBailableDoc('{"format":"otra-cosa","tracks":{}}'), isNull);
    expect(decodeBailableDoc('{"format":"gatomix-bailable"}'), isNull);
  });

  test('mezcla por cancion: 40 de ella + 500 mios = 540', () {
    final Map<String, BailableEntry> mine = <String, BailableEntry>{
      for (int i = 0; i < 500; i++)
        bailableKeyOf('ReGenial/Mia $i.mp3'): _a('ReGenial/Mia $i.mp3'),
    };
    final Map<String, BailableEntry> hers = <String, BailableEntry>{
      for (int i = 0; i < 40; i++)
        bailableKeyOf('Diana/Suya $i.mp3'): _a('Diana/Suya $i.mp3'),
    };
    mergeBailableInto(mine, hers);
    expect(mine, hasLength(540));
    mergeBailableInto(mine, hers); // idempotente
    expect(mine, hasLength(540));
  });

  test('marcas en conflicto: gana la de fecha mas nueva; empate = Lenta', () {
    expect(
      mergeBailableEntry(
        _m('A.mp3', kBailableNever, 100),
        _m('A.mp3', kBailableAlways, 200),
      ).mark,
      kBailableAlways,
    );
    expect(
      mergeBailableEntry(
        _m('A.mp3', kBailableNever, 300),
        _m('A.mp3', kBailableAlways, 200),
      ).mark,
      kBailableNever,
    );
    // El orden de los argumentos no cambia el resultado.
    expect(
      mergeBailableEntry(
        _m('A.mp3', kBailableAlways, 200),
        _m('A.mp3', kBailableNever, 300),
      ).mark,
      kBailableNever,
    );
    // Quitar la marca tambien viaja por su fecha.
    final BailableEntry quitada = mergeBailableEntry(
      _m('A.mp3', kBailableNever, 100),
      _m('A.mp3', kBailableNone, 200),
    );
    expect(quitada.mark, kBailableNone);
    expect(quitada.markMs, 200);
    // Empate exacto: Lenta gana (lo dudoso no entra a la fiesta).
    expect(
      mergeBailableEntry(
        _m('A.mp3', kBailableAlways, 50),
        _m('A.mp3', kBailableNever, 50),
      ).mark,
      kBailableNever,
    );
    // La marca y el analisis se mezclan por separado.
    final BailableEntry both = mergeBailableEntry(
      _a('A.mp3', prob: 0.9),
      _m('A.mp3', kBailableNever, 9),
    );
    expect(both.prob, 0.9);
    expect(both.mark, kBailableNever);
  });

  test('analisis: modelo mas nuevo gana, luego el analizado despues', () {
    expect(
      mergeBailableEntry(
        _a('A.mp3', prob: 0.2, model: 1, at: 9000),
        _a('A.mp3', prob: 0.9, model: 2, at: 10),
      ).prob,
      0.9,
    );
    expect(
      mergeBailableEntry(
        _a('A.mp3', prob: 0.2, at: 10),
        _a('A.mp3', prob: 0.9, at: 20),
      ).prob,
      0.9,
    );
    // Otro tamano = otro archivo: gana el analisis mas reciente y trae su tamano.
    final BailableEntry e = mergeBailableEntry(
      _a('A.mp3', size: 100, at: 10),
      _a('A.mp3', size: 250, at: 20),
    );
    expect(e.size, 250);
  });
}
