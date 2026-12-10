// DIF-79 (Gabriel pt696u + t697u): temas de Fiesta para el telefono. Un
// toque arranca un tema; otro toque cambia o suma. Solo estaciones
// bailables con canciones suficientes; nunca Baladas ni sub-generos lentos.
/// Lo que Fiesta necesita de cada estacion del Hub (lo arma la pantalla Dj;
/// esta feature no importa el modulo de estaciones).
class FiestaStationInfo {
  const FiestaStationInfo({
    required this.key,
    required this.title,
    required this.subGenres,
    this.subCounts = const <String, int>{},
  });

  final String key;
  final String title;
  final List<String> subGenres;
  final Map<String, int> subCounts;
}

/// Minimo de canciones locales para mostrar un tema (que la fiesta no pare).
const int kFiestaThemeMin = 8;

/// Estacion que suena entera como un solo tema (todas sus carpetas).
const String kFiestaMixStation = 'fiesta';

const List<String> _slowWords = <String>[
  'balada',
  'bolero',
  'romant',
  'lent',
  'slow',
  'acustic',
  'acoustic',
  'chill',
  // Gabriel 2026-12-10: en Fiesta nunca Rock ni Vallenatos.
  'rock',
  'metal',
  'grunge',
  'vallenat',
];

class FiestaTheme {
  const FiestaTheme({
    required this.key,
    required this.label,
    required this.subs,
    required this.count,
  });

  /// Estacion (clave del Hub).
  final String key;
  final String label;

  /// Sub-generos con los que suena al tocarlo.
  final List<String> subs;
  final int count;

  String get id => '$key|$label';
}

bool _slow(String s) {
  final String l = s
      .toLowerCase()
      .replaceAll('á', 'a')
      .replaceAll('é', 'e')
      .replaceAll('í', 'i')
      .replaceAll('ó', 'o')
      .replaceAll('ú', 'u');
  return _slowWords.any(l.contains);
}

/// Temas en orden: Fiesta MIX primero y luego por canciones (mayor primero).
List<FiestaTheme> fiestaThemes(List<FiestaStationInfo> stations) {
  final List<FiestaTheme> mix = <FiestaTheme>[];
  final List<FiestaTheme> rest = <FiestaTheme>[];
  for (final FiestaStationInfo s in stations) {
    if (s.key == 'baladas' || s.key == 'rock' || _slow(s.title)) continue;
    if (s.key == kFiestaMixStation) {
      final List<String> subs = <String>[
        for (final String g in s.subGenres)
          if ((s.subCounts[g] ?? 0) > 0 && !_slow(g)) g,
      ];
      int n = 0;
      for (final String g in subs) {
        n += s.subCounts[g] ?? 0;
      }
      if (n >= kFiestaThemeMin) {
        mix.add(FiestaTheme(key: s.key, label: s.title, subs: subs, count: n));
      }
      continue;
    }
    for (final String g in s.subGenres) {
      if (g == 'Todas' || g.startsWith('Todas ') || _slow(g)) continue;
      final int n = s.subCounts[g] ?? 0;
      if (n < kFiestaThemeMin) continue;
      rest.add(FiestaTheme(key: s.key, label: g, subs: <String>[g], count: n));
    }
  }
  rest.sort((FiestaTheme a, FiestaTheme b) => b.count.compareTo(a.count));
  return <FiestaTheme>[...mix, ...rest];
}

/// Sub-generos con los que debe sonar la estacion al tocar [t]. null = no
/// hacer nada (es el unico tema marcado de la estacion que suena).
List<String>? fiestaTapSubs(
  FiestaTheme t, {
  required String? activeKey,
  required List<String> activeSubs,
}) {
  if (activeKey != t.key || activeSubs.isEmpty || t.key == kFiestaMixStation) {
    if (activeKey == t.key && t.key == kFiestaMixStation) return null;
    return List<String>.from(t.subs);
  }
  final String g = t.subs.first;
  if (activeSubs.contains(g)) {
    if (activeSubs.length <= 1) return null;
    return <String>[
      for (final String s in activeSubs)
        if (s != g) s,
    ];
  }
  return <String>[...activeSubs, g];
}

/// Cierto si [t] esta sonando (su estacion activa con su sub-genero).
bool fiestaThemeOn(
  FiestaTheme t, {
  required String? activeKey,
  required List<String> activeSubs,
}) {
  if (activeKey != t.key) return false;
  if (t.key == kFiestaMixStation) return true;
  return activeSubs.contains(t.subs.first);
}
