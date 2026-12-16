// DIF-49 fase 2: dato unico de "Sigue" / "A continuacion" del modo Radio y
// textos de la vista (sin providers ni widgets).
import 'package:flutter_test/flutter_test.dart';
import 'package:gatomix/features/dj/modes/radio/logic/radio_up_next.dart';

void main() {
  test('Sigue = la primera del plan distinta de la que suena', () {
    final RadioUpNext u = radioUpNext(
      current: 'C:/M/Eurythmics - Sweet Dreams.mp3',
      upcoming: <String>[
        // Misma ruta que la que suena (mayusculas iguales: Linux distingue).
        'C:/M/Eurythmics - Sweet Dreams.mp3',
        'C:/M/The Human League - Dont You Want Me.mp3',
        'C:/M/a-ha - Take On Me.mp3',
        'C:/M/New Order - Blue Monday.mp3',
      ],
    );
    expect(u.next?.path, 'C:/M/The Human League - Dont You Want Me.mp3');
    expect(u.next?.index, 1);
    expect(<String>[for (final RadioUpItem i in u.after) i.path], <String>[
      'C:/M/a-ha - Take On Me.mp3',
      'C:/M/New Order - Blue Monday.mp3',
    ]);
    expect(u.after.first.index, 2);
    expect(u.total, 3);
  });

  test('sin plan no hay siguiente; sin la que suena, la primera es Sigue', () {
    expect(radioUpNext(current: null, upcoming: const <String>[]).next, isNull);
    final RadioUpNext u = radioUpNext(
      current: null,
      upcoming: <String>['C:/a.mp3', 'C:/b.mp3'],
    );
    expect(u.next?.path, 'C:/a.mp3');
    expect(u.after.single.path, 'C:/b.mp3');
  });

  test('etiqueta de Sigue con la cuenta al punto de mezcla', () {
    expect(
      radioNextLabel(mixOutMs: 286000, positionMs: 179000),
      'SIGUE · ENTRA EN 01:47',
    );
    expect(radioNextLabel(mixOutMs: -1, positionMs: 5000), 'SIGUE');
    expect(radioNextLabel(mixOutMs: 1000, positionMs: 5000), 'SIGUE');
  });

  test('genero legible y resumen del origen de la cola', () {
    expect(radioGenreTitle('OCHENTERAS'), 'Ochenteras');
    expect(radioGenreTitle('POP LATINO'), 'Pop Latino');
    expect(radioGenreTitle('R&B'), 'R&B');
    expect(radioGenreTitle('Salsa'), 'Salsa');
    // DIF-91 (Gabriel t788u): sin "todas de tu biblioteca".
    expect(radioQueueSummary(total: 137, internet: 0), '137 canciones');
    expect(radioQueueSummary(total: 20, internet: 3),
        '20 canciones · 3 nuevas de internet');
    expect(radioQueueSummary(total: 1, internet: 1),
        '1 canción · 1 nueva de internet');
    expect(radioQueueSummary(total: 0, internet: 0), 'Eligiendo canciones…');
  });
}