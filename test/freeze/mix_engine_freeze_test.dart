// DIF-48 congelamiento 1/4: motor de mezcla identico a v3.2.44.
//
// Prueba de cable trampa: si cambia UNA linea de un archivo del motor de
// mezcla (cruce, tempo de la entrante, EQ, efectos, phase lock, orden
// armonico), esta prueba falla. Las huellas se calcularon el 2026-11-30
// sobre v3029 (b906315) y son IGUALES a las de la etiqueta v3.2.44 tras
// normalizar solo 3 cosas que no cambian el sonido:
//   1. fin de linea CRLF -> LF (Windows vs CI Linux);
//   2. import del paquete viejo -> `package:gatomix/` (renombre v3.2.50);
//   3. el texto de log `${wantedFadeMs}` -> `$wantedFadeMs` (exact_mix,
//      lint de cd80045; solo cambia el formato de un log).
//
// REGLA: nadie actualiza una huella sin pedido explicito de Gabriel que
// nombre ese archivo. Si esta prueba falla, el cambio se revierte; no se
// "ajusta" la prueba (metodo-control.mdc, seccion 3 y 4).
//
// Pura: lee archivos de lib/, sin app, sin audio, sin Rust, sin red.
import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';

/// FNV-1a de 64 bits en hexadecimal (16 digitos).
String fnv1a64Hex(List<int> bytes) {
  int h = 0xcbf29ce484222325;
  for (final int b in bytes) {
    h ^= b;
    h *= 0x100000001b3;
  }
  String half(int v) => (v & 0xFFFFFFFF).toRadixString(16).padLeft(8, '0');
  return half(h >> 32) + half(h);
}

/// Normalizacion documentada arriba (no toca codigo que suena).
String normalizeMixSource(String s) => s
    .replaceAll('\r\n', '\n')
    .replaceAll('package:' 'difogo/', 'package:gatomix/')
    .replaceAll(r'${wantedFadeMs}', r'$wantedFadeMs');

/// Huella congelada por archivo (= v3.2.44 normalizado).
const Map<String, String> kMixEngineFreeze = <String, String>{
    'lib/core/audio/af_caps.dart': '9720b873478c45ab',
    'lib/core/audio/cue_preview.dart': '11670e60d65f5d2e',
    'lib/core/audio/dj_audio_handler.dart': 'a05a969065e6d287',
    'lib/core/audio/mix_pause.dart': 'da9a4afc0e6d6ff6',
    'lib/core/audio/phase_lock.dart': '4cbd9f38897ef2d1',
    'lib/core/audio/playback_owner.dart': 'a2f48f43658875b1',
    // Opcion B (autorizado por Gabriel 2026-12-23): master lock v3.1.71,
    // outgoingRamp = false (A a 1.0x nativo, sin rampa previa ni scaletempo2).
    // Antes: d642bcc6b4432e2e.
    'lib/core/audio/tempo_drift.dart': 'd642bcc6b4432e2e',
    'lib/core/display_bpm.dart': 'eb478c5254257b79',
    // MIX-3221-RESTORE (autorizado por Gabriel sobre HEAD): dna_mix.dart vuelve
    // a la mezcla de v3.2.21 (7fe371a, blob 39a9b9f). Antes: b84435ca9773e056.
    // Inicio de mezcla sin voces por letras (autorizado por Gabriel 2026-12-24
    // 11:43, solo punto de inicio). Antes: b84435ca9773e056.
    'lib/core/dna_mix.dart': '83560b27af2ae79c',
    'lib/core/exact_mix.dart': '417e10c3138ce0ba',
    'lib/core/fiesta_set_mix.dart': 'f95ca94aa92d340c',
    'lib/core/genre_mix_fx.dart': '7d84a6ed86e3f6fb',
    'lib/core/livedj_next.dart': '00ddd512af9ddb6c',
    'lib/core/livedj_order.dart': '3d8ae8ae4807882b',
    // Inicio de mezcla sin voces por letras (autorizado por Gabriel 2026-12-24
    // 11:43, solo punto de inicio). Antes: 6bca911e5c24156e.
    'lib/core/phrase_grid.dart': '40e49a9c2e313778',
    'lib/core/queue_bpm.dart': 'cf0d26dc49302413',
    'lib/core/stored_grid.dart': '1d2f2528c5642d7b',
    'lib/providers/automix_provider.dart': '83a067146852ce95',
    // DIF-51 A (OK de Gabriel 2026-11-30): _schedulePhraseGrid(next) al
    // elegir la siguiente de la Radio. Antes: c8f88479d232be3f (v3.2.44).
    // DIF-51 B2 (OK de Gabriel t419s2009): Stealth recibe la voz del perfil
    // de frases de la entrante. Antes: 43fe7289949a9b6f (DIF-51 A).
    // DIF-87 (OK explicito de Gabriel 2026-12-10 18:51, parche Zero-Touch
    // nombrando este archivo): _backfillReorder no reordena la cola de
    // Fiesta + gancho @visibleForTesting. No toca cruce, tempo, EQ ni
    // efectos. Antes: a3c590d3f9c0d800.
    // MIX-3221-RESTORE (autorizado por Gabriel sobre HEAD): livedj_provider.dart
    // vuelve a la mezcla de v3.2.21 (cue 10 s, 65/80/75 %, Mix -30 s, sin
    // arranque en frio), conservando Fiesta, DIF-51 A/B2, DIF-87 y el
    // fallback mpvDur. Antes: 97f83ef46acb0bb2.
    // Opcion B (autorizado por Gabriel 2026-12-23): masterLockEntry +
    // transparentLockRate (<2%) y post-mix recovery 4-8 s (A a 1.0x).
    // Antes: 09aaf98844098ef9.
    // Inicio de mezcla sin voces por letras (autorizado por Gabriel 2026-12-24
    // 11:43, solo punto de inicio). Antes: c8f88479d232be3f.
    'lib/providers/livedj_provider.dart': '0909af96fda7e2dd', // #15 (autorizado por Gabriel 2026-12-30): cero nuevas pegadas y anti-artista prefijo en interleaveDiscovery/_discoverySlotFor/_discoveryArtistKey. Antes: a6defe07c7c1880c. | #CI-FIX-3172 (autorizado por Gabriel 2026-12-29): promedio por vecino en _discoverySlotCost. Antes: 6aa1ddd9ae022302. | #11C2 (autorizado por Gabriel 2026-12-29): orden exacto de Radio y afinidad/anti-repeticion en DESCUBRE. Antes: 679e369aaa6ddd82.
    'lib/services/adaptive_eq.dart': 'afd24fd5c6f6884b',
};

void main() {
  test('el motor de mezcla tiene los mismos 20 archivos congelados', () {
    expect(kMixEngineFreeze.length, 20);
    for (final String f in kMixEngineFreeze.keys) {
      expect(File(f).existsSync(), isTrue, reason: 'falta $f');
    }
  });

  for (final MapEntry<String, String> e in kMixEngineFreeze.entries) {
    test('sin cambios desde v3.2.44: ${e.key}', () {
      final String src = File(e.key).readAsStringSync();
      final String got = fnv1a64Hex(utf8.encode(normalizeMixSource(src)));
      expect(
        got,
        e.value,
        reason:
            '${e.key} cambio respecto de v3.2.44. El sonido de las mezclas '
            'es intocable sin pedido explicito de Gabriel: revertir.',
      );
    });
  }

  test('la huella detecta un cambio de un solo caracter', () {
    final String a = fnv1a64Hex(utf8.encode('fadeMs = 8000;'));
    final String b = fnv1a64Hex(utf8.encode('fadeMs = 8001;'));
    expect(a, isNot(b));
    expect(a.length, 16);
    // Vectores oficiales de FNV-1a 64 (misma huella en Windows y Android).
    expect(fnv1a64Hex(<int>[]), 'cbf29ce484222325');
    expect(fnv1a64Hex(utf8.encode('a')), 'af63dc4c8601ec8c');
  });
}
