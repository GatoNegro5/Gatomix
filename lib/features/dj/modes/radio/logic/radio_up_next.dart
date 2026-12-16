import 'package:gatomix/core/audio_path.dart' show sameAudioPath;

/// DIF-49: una cancion de lo que viene en la Radio: su posicion en la lista
/// de origen ([index]) y su ruta.
class RadioUpItem {
  const RadioUpItem(this.index, this.path);

  final int index;
  final String path;
}

/// DIF-49: dato unico de "Sigue" y "A continuacion" del modo Radio.
class RadioUpNext {
  const RadioUpNext({required this.next, required this.after});

  /// La que entra despues de la que suena (null = la Radio aun elige).
  final RadioUpItem? next;

  /// Las que vienen despues de [next], en el orden del plan.
  final List<RadioUpItem> after;

  /// Cuantas vienen en total (Sigue + A continuacion).
  int get total => (next == null ? 0 : 1) + after.length;
}

/// Parte la lista de lo que viene ([upcoming], la misma que dibuja la cola:
/// con la Radio encendida es su plan `radioUpcoming`) en "Sigue" y
/// "A continuacion". Sigue es la primera distinta de la que suena; asi la
/// pantalla y la lista nunca dicen dos cosas distintas.
RadioUpNext radioUpNext({
  required String? current,
  required List<String> upcoming,
}) {
  RadioUpItem? next;
  final List<RadioUpItem> after = <RadioUpItem>[];
  for (int i = 0; i < upcoming.length; i++) {
    final String p = upcoming[i];
    if (current != null && current.isNotEmpty && sameAudioPath(p, current)) {
      continue;
    }
    if (next == null) {
      next = RadioUpItem(i, p);
    } else {
      after.add(RadioUpItem(i, p));
    }
  }
  return RadioUpNext(next: next, after: after);
}

String _clock(int ms) {
  final int s = ms ~/ 1000;
  return '${(s ~/ 60).toString().padLeft(2, '0')}:'
      '${(s % 60).toString().padLeft(2, '0')}';
}

/// Rotulo del bloque Sigue: con punto de mezcla conocido, la cuenta hasta
/// que entra ("SIGUE · ENTRA EN 01:47"); si no, solo "SIGUE".
String radioNextLabel({required int mixOutMs, required int positionMs}) {
  if (mixOutMs <= 0) return 'SIGUE';
  final int left = mixOutMs - positionMs;
  if (left < 0) return 'SIGUE';
  return 'SIGUE · ENTRA EN ${_clock(left)}';
}

/// "OCHENTERAS" -> "Ochenteras". Palabras con simbolos o numeros quedan
/// igual ("R&B"); un titulo ya en minusculas no se toca.
String radioGenreTitle(String raw) {
  if (raw != raw.toUpperCase()) return raw;
  return raw
      .split(' ')
      .map((String w) {
        if (w.isEmpty || RegExp(r'[^A-ZÁÉÍÓÚÑÜ]').hasMatch(w)) return w;
        return w[0] + w.substring(1).toLowerCase();
      })
      .join(' ');
}

/// Cabecera de la cola: cuantas vienen y de que genero ([genre], el de la
/// estacion que suena; null o vacio = sin genero, solo el numero).
/// DIF-91 (Gabriel t788u): ya no dice "todas de tu biblioteca" (confundia).
String radioQueueSummary({
  required int total,
  required int internet,
  String? genre,
}) {
  if (total <= 0) return 'Eligiendo canciones…';
  final String n = '$total ${total == 1 ? 'canción' : 'canciones'}';
  final String g = (genre ?? '').trim();
  final String head = g.isEmpty ? n : '$n · $g';
  if (internet <= 0) return head;
  return '$head · $internet ${internet == 1 ? 'nueva' : 'nuevas'} de internet';
}