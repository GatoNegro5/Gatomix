// DIF-82 (Gabriel t710u): al abrir la app (todas las plataformas) la lista de
// bailable de la carpeta Musica se carga, se mezcla con la copia interna y con
// las copias `(1)` que haya dejado otro dispositivo, se importa una vez la
// cache vieja (asi el analisis y las marcas que la laptop ya tenia quedan en
// el archivo de SU carpeta Musica) y se guarda. Nunca bloquea ni lanza.
import 'dart:async';

import 'package:flutter/foundation.dart' show debugPrint;

import '../../../core/bailable/bailable_store.dart';

bool _started = false;

/// Reintenta cada [retry] hasta que el archivo quede escrito en cada Musica
/// (Gabriel t713u: si aun no hay permiso de almacenamiento, se crea apenas se
/// conceda). Nunca bloquea ni lanza.
void startBailableListSync({
  Duration delay = const Duration(seconds: 20),
  Duration retry = const Duration(seconds: 20),
}) {
  if (_started) return;
  _started = true;
  unawaited(() async {
    await Future<void>.delayed(delay);
    while (true) {
      try {
        if (await BailableStore.syncAll()) return;
      } catch (e) {
        debugPrint('[BAILABLE] no se pudo sincronizar la lista: $e');
      }
      await Future<void>.delayed(retry);
    }
  }());
}
