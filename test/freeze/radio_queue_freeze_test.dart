// DIF-48 congelamiento 2/4: cola de Radio / Por generos (v3.2.49).
//
// Fija el orden EXACTO que hoy arman `stationSmartShuffle` (cola de una
// estacion) y `stationRefillOrder` (relleno de la Radio) con 24 pistas
// sinteticas y semillas fijas, mas las reglas aprobadas: sin artista
// repetido seguido, saltos de BPM <= 8 % mientras haya alternativa, sin
// pares medio/doble tiempo (168 -> 86) si hay otra opcion, y las pistas
// sin BPM al final. Orden capturado el 2026-11-30 sobre v3029 (3ad9a20).
//
// Si falla: algo cambio el orden de la cola de Radio. No se actualiza el
// orden esperado sin pedido explicito de Gabriel que nombre la cola de
// Radio; si no hubo pedido, el cambio se revierte.
//
// Pura: sin disco, sin audio, sin Rust, sin red, sin ReGenial.
import 'package:flutter_test/flutter_test.dart';
import 'package:gatomix/core/genre_stations.dart';

import 'freeze_fixtures.dart';

String _short(String p) =>
    p.replaceFirst('C:/GmxFreeze/', '').replaceFirst(RegExp(r'\.mp3$'), '');

const Map<String, List<String>> kRadioGolden = <String, List<String>>{
  'radio_armonica_s7_tras_billy': <String>[
      'rock/ZZ Top - Got Me Under Pressure',
      'rock/Foreigner - Women',
      'pop/Hombres G - Voy A Pasarmelo Bien',
      'pop/Michael Jackson - Beat It',
      'pop/Madonna - Into The Groove',
      'rock/Loverboy - Working For The Weekend',
      'rock/Queen - Dont Stop Me Now',
      'rock/Kiss - Actrack04',
      'salsa/Gilberto Santa Rosa - Conciencia',
      'salsa/Grupo Niche - Cali Pachanguero',
      'salsa/Gilberto Santa Rosa - Que Alguien Me Diga',
      'salsa/Marc Anthony - Vivir Mi Vida',
      'salsa/Oscar D Leon - Detalles',
      'salsa/Marc Anthony - Valio La Pena',
      'salsa/Oscar D Leon - Lloraras',
      'salsa/Victor Manuelle - Tengo Ganas',
      'rock/Foreigner - Lockin Forension',
      'pop/Mecano - Hoy No Me Puedo Levantar',
      'pop/Cyndi Lauper - Girls Just Want',
      'pop/Michael Jackson - Billie Jean',
      'rock/Queen - Another One Bites The Dust',
      'pop/Madonna - Holiday',
      'pop/Prince - Kiss',
  ],
  'radio_armonica_s42_sin_previa': <String>[
      'rock/Loverboy - Working For The Weekend',
      'rock/Queen - Dont Stop Me Now',
      'rock/ZZ Top - Got Me Under Pressure',
      'rock/Billy Squier - All Night Long',
      'salsa/Gilberto Santa Rosa - Conciencia',
      'rock/Foreigner - Women',
      'rock/Kiss - Actrack04',
      'pop/Hombres G - Voy A Pasarmelo Bien',
      'pop/Michael Jackson - Beat It',
      'pop/Madonna - Into The Groove',
      'pop/Cyndi Lauper - Girls Just Want',
      'pop/Michael Jackson - Billie Jean',
      'rock/Queen - Another One Bites The Dust',
      'pop/Madonna - Holiday',
      'pop/Prince - Kiss',
      'pop/Mecano - Hoy No Me Puedo Levantar',
      'rock/Foreigner - Lockin Forension',
      'salsa/Victor Manuelle - Tengo Ganas',
      'salsa/Oscar D Leon - Detalles',
      'salsa/Gilberto Santa Rosa - Que Alguien Me Diga',
      'salsa/Marc Anthony - Vivir Mi Vida',
      'salsa/Oscar D Leon - Lloraras',
      'salsa/Marc Anthony - Valio La Pena',
      'salsa/Grupo Niche - Cali Pachanguero',
  ],
  'radio_armonica_tonalidad_s3': <String>[
      'rock/ZZ Top - Got Me Under Pressure',
      'rock/Foreigner - Women',
      'pop/Hombres G - Voy A Pasarmelo Bien',
      'pop/Michael Jackson - Beat It',
      'pop/Madonna - Into The Groove',
      'rock/Loverboy - Working For The Weekend',
      'rock/Queen - Dont Stop Me Now',
      'rock/Kiss - Actrack04',
      'salsa/Gilberto Santa Rosa - Conciencia',
      'salsa/Grupo Niche - Cali Pachanguero',
      'salsa/Gilberto Santa Rosa - Que Alguien Me Diga',
      'salsa/Marc Anthony - Vivir Mi Vida',
      'salsa/Oscar D Leon - Detalles',
      'salsa/Marc Anthony - Valio La Pena',
      'salsa/Oscar D Leon - Lloraras',
      'salsa/Victor Manuelle - Tengo Ganas',
      'rock/Foreigner - Lockin Forension',
      'pop/Mecano - Hoy No Me Puedo Levantar',
      'pop/Cyndi Lauper - Girls Just Want',
      'pop/Michael Jackson - Billie Jean',
      'pop/Madonna - Holiday',
      'rock/Queen - Another One Bites The Dust',
      'pop/Prince - Kiss',
  ],
  'radio_sin_bpm_s3': <String>[
      'pop/Prince - Kiss',
      'pop/Hombres G - Voy A Pasarmelo Bien',
      'pop/Michael Jackson - Billie Jean',
      'pop/Mecano - Hoy No Me Puedo Levantar',
      'rock/Loverboy - Working For The Weekend',
      'rock/Kiss - Actrack04',
      'rock/Foreigner - Women',
      'rock/ZZ Top - Got Me Under Pressure',
      'salsa/Gilberto Santa Rosa - Conciencia',
      'salsa/Marc Anthony - Valio La Pena',
      'salsa/Gilberto Santa Rosa - Que Alguien Me Diga',
      'salsa/Marc Anthony - Vivir Mi Vida',
      'rock/Foreigner - Lockin Forension',
      'rock/Queen - Another One Bites The Dust',
      'rock/Billy Squier - All Night Long',
      'rock/Queen - Dont Stop Me Now',
      'pop/Madonna - Holiday',
      'pop/Cyndi Lauper - Girls Just Want',
      'pop/Michael Jackson - Beat It',
      'pop/Madonna - Into The Groove',
      'salsa/Oscar D Leon - Detalles',
      'salsa/Victor Manuelle - Tengo Ganas',
      'salsa/Oscar D Leon - Lloraras',
      'salsa/Grupo Niche - Cali Pachanguero',
  ],
  'radio_relleno_s11_count5': <String>[
      'rock/ZZ Top - Got Me Under Pressure',
      'rock/Foreigner - Women',
      'rock/Queen - Dont Stop Me Now',
      'rock/Loverboy - Working For The Weekend',
      'pop/Hombres G - Voy A Pasarmelo Bien',
  ],
  'radio_rock_s5_tras_billy': <String>[
      'rock/ZZ Top - Got Me Under Pressure',
      'rock/Foreigner - Women',
      'rock/Queen - Dont Stop Me Now',
      'rock/Loverboy - Working For The Weekend',
      'rock/Kiss - Actrack04',
      'rock/Queen - Another One Bites The Dust',
      'rock/Foreigner - Lockin Forension',
  ],
};

void main() {
  test('constantes de la cola de Radio sin cambios', () {
    expect(kRadioConstants, <String, num>{
      'kStationBpmStep': 0.08,
      'kStationBlockMin': 3,
      'kStationBlockMax': 4,
      'kStationWarmWindow': 96,
      'kStationStoreWarm': 1500,
      'kStationRefillPool': 4,
    });
  });

  test('reglas de BPM: medio/doble tiempo no cuenta como cercana', () {
    expect(stationBpmNear(168, 86), isFalse);
    expect(stationBpmOctaveNear(168, 86), isTrue);
    expect(stationBpmNear(100, 108), isTrue);
    expect(stationBpmNear(100, 108.1), isFalse);
  });

  for (final RadioCase c in kRadioCases) {
    test('orden congelado: ${c.name}', () {
      final List<String> got = runRadioCase(c);
      expect(
        got.map(_short).toList(),
        kRadioGolden[c.name],
        reason: 'la cola de Radio cambio (${c.name}): revertir',
      );
      if (c.refillCount == null) {
        expect(got.toSet(), radioTracksFor(c).toSet(), reason: 'pistas perdidas');
      }
    });
  }

  test('nunca el mismo artista dos veces seguidas', () {
    for (final RadioCase c in kRadioCases) {
      final List<String> got = runRadioCase(c);
      String prev = c.after == null ? '' : stationArtistKey(c.after!);
      for (final String p in got) {
        final String a = stationArtistKey(p);
        expect(a.isNotEmpty && a == prev, isFalse, reason: '${c.name} $p');
        prev = a;
      }
    }
  });

  test('tras Billy Squier (168) no sigue el 86 ni el 84', () {
    for (final RadioCase c in kRadioCases.where((RadioCase c) => c.after == kBilly)) {
      final double first = radioBpmOf(runRadioCase(c).first);
      expect(first, isNot(anyOf(86.0, 84.0)), reason: c.name);
    }
  });

  test('armonica (v3.2.44): conserva todas las pistas sin BPM sin perder ninguna', () {
    for (final RadioCase c in kRadioCases.where((RadioCase c) => c.harmonic && c.refillCount == null)) {
      final List<String> got = runRadioCase(c);
      final int wantZeros = radioTracksFor(c).where((String p) => radioBpmOf(p) == 0).length;
      final int gotZeros = got.where((String p) => radioBpmOf(p) == 0).length;
      expect(gotZeros, wantZeros, reason: c.name);
    }
  });
}
