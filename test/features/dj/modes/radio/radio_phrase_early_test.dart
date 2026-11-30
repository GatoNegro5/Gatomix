// DIF-51 A: en la Radio el perfil de voz/frases de la siguiente se programa
// apenas se elige (no recien al armar la mezcla, ~10 s antes): en Android el
// analisis tarda y llegaba tarde. Prueba de cableado sobre la fuente (el
// notifier real necesita reproductor nativo y sesion hidratada).
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';

final String _sep = Platform.pathSeparator;

String _provider() => File(
  'lib${_sep}providers${_sep}livedj_provider.dart',
).readAsStringSync().replaceAll('\r\n', '\n');

void main() {
  test('los 2 lugares que eligen la siguiente de la Radio existen', () {
    final RegExp pick = RegExp(
      r'_radioPending = next;\s*_driftNextPath = next;',
    );
    expect(pick.allMatches(_provider()).length, 2);
  });

  test('al elegir la siguiente se programa su analisis de frases', () {
    final RegExp scheduled = RegExp(
      r'_radioPending = next;\s*_driftNextPath = next;\s*'
      r'(//[^\n]*\n\s*)?_schedulePhraseGrid\(next\);',
    );
    expect(
      scheduled.allMatches(_provider()).length,
      2,
      reason:
          '_radioNextPath y el armado del plan deben llamar '
          '_schedulePhraseGrid(next) apenas fijan _driftNextPath',
    );
  });

  test('_schedulePhraseGrid sigue con sus guardas (sin trabajo doble)', () {
    final String src = _provider();
    final int a = src.indexOf('void _schedulePhraseGrid(String? path) {');
    expect(a, greaterThan(0));
    final String body = src.substring(
      a,
      src.indexOf('Future<void> _buildPhraseGrid', a),
    );
    expect(body.contains('_wantsPhraseProfile()'), isTrue);
    expect(body.contains('PhraseGridMemory.peek(path) != null'), isTrue);
    expect(body.contains('_phrasePending.add(key)'), isTrue);
  });
}
