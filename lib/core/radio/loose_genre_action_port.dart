// LOOSE-3b: puerto en core para que Dj (Radio) muestre la accion
// "Cambiar genero" de pistas sueltas sin importar el modulo estaciones.
// Lo registra vibe_hub_provider al crear el Hub.
import 'package:flutter/widgets.dart';

typedef LooseGenreActionBuilder = Widget? Function(String? path, Widget? child);

/// Registro minimo: sin builder, [build] devuelve [child] tal cual.
class LooseGenreActionPort {
  LooseGenreActionPort._();

  static LooseGenreActionBuilder? _builder;

  static void register(LooseGenreActionBuilder builder) {
    _builder = builder;
  }

  @visibleForTesting
  static void resetForTest() {
    _builder = null;
  }

  static Widget? build(String? path, Widget? child) {
    final LooseGenreActionBuilder? b = _builder;
    if (b == null) return child;
    return b(path, child);
  }
}
