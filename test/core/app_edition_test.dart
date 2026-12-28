import 'package:flutter_test/flutter_test.dart';
import 'package:gatomix/core/edition/app_edition.dart';

// EDITION-FLAG: compuerta personal vs store.
void main() {
  test('por defecto (sin --dart-define) la edicion es personal', () {
    expect(kGatomixEditionRaw, 'personal');
    expect(AppEdition.current.edition, GatomixEdition.personal);
    expect(AppEdition.current.isPersonal, isTrue);
    expect(AppEdition.current.isStore, isFalse);
  });

  test('modo personal: permite YouTube, cascada web de letras y AcoustID', () {
    for (final String raw in <String>['personal', 'PERSONAL', ' personal ']) {
      final AppEdition e = AppEdition.fromRaw(raw);
      expect(e.edition, GatomixEdition.personal, reason: raw);
      expect(e.isPersonal, isTrue, reason: raw);
      expect(e.isStore, isFalse, reason: raw);
      expect(e.allowYtDownloads, isTrue, reason: raw);
      expect(e.allowWebLyricsCascade, isTrue, reason: raw);
      expect(e.allowAcoustIdLookup, isTrue, reason: raw);
    }
  });

  test('modo store: bloquea YouTube y cascada web; AcoustID sigue', () {
    for (final String raw in <String>['store', 'STORE', ' store ']) {
      final AppEdition e = AppEdition.fromRaw(raw);
      expect(e.edition, GatomixEdition.store, reason: raw);
      expect(e.isStore, isTrue, reason: raw);
      expect(e.isPersonal, isFalse, reason: raw);
      expect(e.allowYtDownloads, isFalse, reason: raw);
      expect(e.allowWebLyricsCascade, isFalse, reason: raw);
      expect(e.allowAcoustIdLookup, isTrue, reason: raw);
    }
  });

  test('valores vacios o desconocidos caen a personal sin lanzar', () {
    for (final String raw in <String>['', 'otra', 'beta']) {
      expect(() => parseGatomixEdition(raw), returnsNormally, reason: raw);
      expect(parseGatomixEdition(raw), GatomixEdition.personal, reason: raw);
      expect(AppEdition.fromRaw(raw).isPersonal, isTrue, reason: raw);
    }
  });

  test('constantes personal y store', () {
    expect(AppEdition.personal.edition, GatomixEdition.personal);
    expect(AppEdition.store.edition, GatomixEdition.store);
  });
}
