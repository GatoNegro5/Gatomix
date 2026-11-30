# core/platform — problemas y soluciones (solo de este modulo)
| Fecha | Problema (sintoma real) | Causa (archivo:lineas) | Solucion | Prueba que lo fija | Plataforma | Estado |
|---|---|---|---|---|---|---|
| 2026-11-30 | La raiz "Music" se calculaba en 6 lugares independientes, mas 1 derivado (auditoria §7.2); arreglar una ruta exigia tocar varios modulos | `core/library_guard.dart:72-81`, `core/brand_paths.dart:138-148`, `core/radio_one_click.dart:19-30`, `ui/mobile/music_picker_screen.dart:28-37` (+ `automix_workspace.dart:226-244` y `livedj_provider.dart:2681-2694`, en veto) | DIF-48 paso 2: `PathsAdapter` con una implementacion por plataforma (`android/`, `windows/`, `macos/`, `ios/`) y `PlatformRegistry`, unico lugar con `Platform.isX`. Los 4 sitios fuera del veto delegan sin cambiar la ruta | `test/platform/<android,windows,macos,ios>/paths_*_test.dart` (registro forzado, rutas iguales a las previas) | las 4 | resuelto en 4 sitios; `livedj_provider._musicBase` y `automix_workspace` esperan OK (veto) |

Regla: un fallo de este modulo se arregla solo aqui o en su adaptador de plataforma.
Si exige cambiar core, se anota como "pedido aparte (core)" y se espera OK de Gabriel.
