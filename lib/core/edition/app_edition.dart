// EDITION-FLAG: compuerta de edicion de GatoMix (personal vs store).
//
// Dart puro: sin Flutter, UI, providers ni dart:io. Se elige en compilacion
// con --dart-define=GATOMIX_EDITION=store; sin define, la edicion es personal.
// Un valor vacio o desconocido cae de forma segura a personal (nunca lanza).

/// Ediciones de GatoMix.
enum GatomixEdition { personal, store }

/// Valor crudo de la edicion recibido por --dart-define (por defecto personal).
const String kGatomixEditionRaw = String.fromEnvironment(
  'GATOMIX_EDITION',
  defaultValue: 'personal',
);

/// Convierte [raw] en una edicion: recorta espacios y pasa a minusculas.
/// 'store' -> store; 'personal', vacio o desconocido -> personal.
GatomixEdition parseGatomixEdition(String raw) {
  final String v = raw.trim().toLowerCase();
  if (v == 'store') return GatomixEdition.store;
  return GatomixEdition.personal;
}

/// Edicion activa y sus banderas de funciones (inmutable).
class AppEdition {
  const AppEdition(this.edition);

  final GatomixEdition edition;

  static const AppEdition personal = AppEdition(GatomixEdition.personal);
  static const AppEdition store = AppEdition(GatomixEdition.store);

  factory AppEdition.fromRaw(String raw) =>
      AppEdition(parseGatomixEdition(raw));

  /// Edicion de esta compilacion (segun GATOMIX_EDITION).
  static AppEdition get current => AppEdition.fromRaw(kGatomixEditionRaw);

  bool get isPersonal => edition == GatomixEdition.personal;
  bool get isStore => edition == GatomixEdition.store;

  /// Descargas desde YouTube: solo edicion personal.
  bool get allowYtDownloads => isPersonal;

  /// Cascada de letras desde la web: solo edicion personal.
  bool get allowWebLyricsCascade => isPersonal;

  /// Consulta AcoustID: permitida en ambas ediciones.
  bool get allowAcoustIdLookup => true;
}
