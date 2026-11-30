// DIF-52: textos comunes de la pantalla de telefono de Dj.

/// "OCHENTERAS" -> "Ochenteras". Palabras con simbolos o numeros quedan
/// igual ("R&B"); un titulo que no esta todo en mayusculas no se toca.
String djTitleCase(String raw) {
  if (raw != raw.toUpperCase()) return raw;
  return raw
      .split(' ')
      .map((String w) {
        if (w.isEmpty || RegExp(r'[^A-ZÁÉÍÓÚÑÜ]').hasMatch(w)) return w;
        return w[0] + w.substring(1).toLowerCase();
      })
      .join(' ');
}

/// Indices de [paths] cuyo nombre de archivo contiene [query] (sin
/// mayusculas), igual que el buscador de la cola de siempre.
List<int> djQueueMatches(List<String> paths, String query) {
  final String q = query.trim().toLowerCase();
  return <int>[
    for (int i = 0; i < paths.length; i++)
      if (q.isEmpty ||
          paths[i]
              .replaceAll('\\', '/')
              .split('/')
              .last
              .toLowerCase()
              .contains(q))
        i,
  ];
}
