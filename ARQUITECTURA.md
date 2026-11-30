# Arquitectura final de GatoMix (DIF-48, propuesta para aprobación)

Fecha: 2026-11-30. Estado: **PROPUESTA**. No se movió ni una línea de la app. La migración empieza solo cuando Gabriel apruebe este plano, y avanza un paso a la vez (§7).
Base: `docs/AUDITORIA_ESTRUCTURA.md` (mapa real con archivos y líneas) y la regla `.cursor/rules/metodo-control.mdc` (secciones 1-7).

## 1. Principios
1. **Cada módulo es independiente.** Vive en `lib/features/<modulo>/` y no importa otro módulo. Tiene sus propios problemas, sus propias soluciones, su propio `PROBLEMAS.md` y sus propias pruebas en `test/features/<modulo>/`.
2. **Lo compartido va en `lib/core/<servicio>/`.** Expone una interfaz pública (`<servicio>.dart`) y el resto es privado (`src/`). Los módulos llaman a la interfaz; no copian el servicio ni lo cambian por dentro. Un cambio en core es un pedido aparte, con OK de Gabriel y sus pruebas.
3. **Cada plataforma tiene su adaptador.** Lo que depende del sistema (Explorador, rutas, permisos, sesión de audio, temperatura, descargas nativas, forma de la UI) tiene una interfaz en `core/platform/` y una implementación por plataforma en `core/platform/<android|windows|macos|ios>/`. **Solo `core/platform/platform_registry.dart` usa `Platform.isX`.** Arreglar Android no abre el archivo de Windows.
4. **Un solo dueño por estado.** Una sola clase escribe cada estado; los demás lo leen o le piden cambios por su interfaz (§5).
5. **Prohibido el parche sobre parche.** Si un arreglo no cabe en la estructura, primero se corrige la estructura, con OK de Gabriel.
6. **El motor de mezcla está congelado.** Sus 20 archivos tienen huella en `test/freeze/mix_engine_freeze_test.dart`. Reubicarlos exige OK de Gabriel y la misma huella del contenido (§8).
7. **Android es la plataforma de control del día a día.** Las 4 plataformas comparten el mismo core, y cada una tiene sus adaptadores y su regla de Cursor (§10).

## 2. Árbol de carpetas final

```
lib/
  main.dart                      # entrada Android/Windows/macOS: solo arranca app/ (ruta fija, CI la usa)
  djiphone/main.dart             # entrada iPhone: solo arranca app/ con el registro iOS (CI: -t lib/djiphone/main.dart)
  src/rust/                      # generado por FRB: NO se mueve ni se regenera
  app/
    app_shell.dart               # MaterialApp, arranque, permisos via core/platform
    nav/gatomix_menu.dart        # menu ☰ 7 modulos (iPhone 5) + sidebar   [requiere OK]
    nav/module_router.dart       # rutas 0-6 (iguales a hoy)
  core/
    platform/                    # INTERFACES + registro (unico lugar con Platform.isX)
      platform_registry.dart
      explorer_adapter.dart      # explorador de carpetas/canciones
      paths_adapter.dart         # raiz Music, Descargas, DjPlaylists, AppData, temp
      permissions_adapter.dart   # almacenamiento, audio, red local, bateria
      audio_session_adapter.dart # pantalla de bloqueo, interrupciones, BT, salida
      device_ui_adapter.dart     # movil/escritorio/compacto (forma, no pixeles)
      thermal_adapter.dart  native_download_adapter.dart  mix_strategy.dart (hoy hal/platform_strategy.dart)
      android/  windows/  macos/  ios/   # una implementacion por archivo y plataforma
    mix_engine/                  # CONGELADO: exact_mix, dna_mix, phase_lock, tempo_drift, mix_pause,
                                 # genre_mix_fx, fiesta_set_mix, phrase_grid, stored_grid, livedj_order,
                                 # livedj_next, queue_bpm, display_bpm, adaptive_eq, af_caps, cue_preview,
                                 # equalizer + los 2 motores de decks (automix_engine, live_engine) [requiere OK]
      mix_engine.dart            # fachada publica (play/pause/seek/next/cola de decks)
    queue/                       # QueueService (unico escritor de cada cola) + ordenes puros
    library/                     # LibraryService: biblioteca, .gatomix.json, tags, BPM, nombres, guard
    lyrics/                      # LyricsService: Whisper local, LRC, timing, splices (sin red)
    session/  audio_os/  jobs/  net/  theme/ (GatoMixTheme, sin cambios)  ui_kit/  diag/
  features/
    dj/            # pantalla Dj + DjModeController (unico dueno de Automix/Radio/Fiesta)
    radio/         # Radio (motor de radio, origen biblioteca/internet, acciones de fila)
    estaciones/    # estaciones y generos (hoy vibe_hub: parte Estaciones)
    fiesta/        # filtro bailable, Revisar Fiesta
    descubre/      # curador, bandeja, dedup, ruteo de descargas aceptadas
    carpetas/      # escuchar por carpetas, sets de carpeta, listas persistentes de carpeta
    explorador/    # UI del explorador (panel/pantalla/arbol) sobre core/platform/explorer_adapter
    mix_con_letra/ # pantalla Automix + teatro de letras            [requiere OK]
    masterizar/  descargas_yt/  laboratorio/  comparte/  karaoke/
    <cada modulo>/
      ui/  logic/  data/
      <modulo>.dart              # API publica del modulo (lo unico que importa app/)
      PROBLEMAS.md               # registro propio de problemas y soluciones
test/
  freeze/                        # congelamiento (ya existe, §9)
  core/<servicio>/   features/<modulo>/   platform/<android|windows|macos|ios>/
  architecture/                  # guardia de dependencias (paso 0)
```

**Letras:** el servicio vive en `core/lyrics/`, porque lo usan Mix con Letra, Laboratorio, Masterizar, Descargas y Karaoke. No hay una pantalla de Letras. Los widgets compartidos de letras (`approx_lyric_icon`, `theater_lyrics_view`) van a `core/ui_kit/lyrics/`.

### 2.1 Destino de cada archivo actual
La columna "Módulo" de `docs/AUDITORIA_ESTRUCTURA.md` §2 es el destino: `core/x` va a `lib/core/x/` y una feature va a `lib/features/<feature>/`. Casos especiales:

- **`providers/vibe_hub_provider.dart` (2.568 líneas) se parte en 4:**
  - `estaciones/logic/station_controller.dart`;
  - `fiesta/logic/fiesta_controller.dart`;
  - `descubre/logic/discovery_controller.dart`;
  - `carpetas/logic/folder_listen_controller.dart`.

  Lo que queda de Reanudar pasa a `core/session/resume_service.dart`.
- **`providers/dj_ui_provider.dart`** va a `features/dj/logic/dj_mode_controller.dart`, que es el único dueño del modo (§5).
- **`ui/mobile/music_picker_screen.dart`:**
  - las funciones de disco (`musicPickerReadFolder`, `DeepScan`, `SongsUnder`) van a `core/platform/*/explorer_*.dart`;
  - `gatomixMusicRoot` va a `PathsAdapter.musicRoot`;
  - la UI va a `features/explorador/ui/`.
- **`automix_workspace.dart:201-350` (`LibraryTreePanel`)** va a `features/explorador/ui/tree_panel.dart`.
- **`yt_workspace.dart`:** `moveFile` va a `core/library/file_ops.dart`; `mp3KbpsForSource` a `core/library/encode_rules.dart`; `ytNewPipe*` a `core/platform/android/native_download_android.dart`.
- **`master_track.dart` → `livedj_bpm_badge.forgetLiveDjBpm`:** pasa a `core/library/bpm_cache.dart`.
- **Huérfanos (auditoría §8):** se borran en el paso 1, con OK.

## 3. Reglas de dependencia (se hacen cumplir con prueba)

| Desde | Puede importar | Nunca |
|---|---|---|
| `features/X/**` | `core/**` (solo `core/<s>/<s>.dart`), `features/X/**` | `features/Y/**`, `core/platform/<plataforma>/**`, `dart:io Platform.isX` |
| `core/<s>/**` | `core/<t>/<t>.dart`, `src/rust/**` (solo `mix_engine`, `library`, `lyrics`) | `features/**`, `app/**`, UI de feature |
| `core/platform/<p>/**` | interfaces de `core/platform/`, plugins de esa plataforma | otra plataforma, `features/**` |
| `app/**` | `features/<m>/<m>.dart`, `core/**` | internos de una feature |

- **Cómo se coordinan dos features.** Una no llama a la otra. Por ejemplo, cuando DESCUBRE acepta una canción, no toca la cola de Mix con Letra: publica `TrackAccepted` en `core/queue` (`QueueService.offer`) y el dueño de cada cola decide.
- **Guardia automática** (`test/architecture/dependency_guard_test.dart`, paso 0): lee los imports de `lib/` y falla si aparece un import prohibido nuevo. Arranca con la lista actual de excepciones, que son las de la auditoría §5.1-5.2. Esa lista solo puede achicarse: cada paso de migración borra las suyas. También cuenta los `Platform.isX` fuera de `core/platform/`; hoy son 142 y ese número solo puede bajar.

## 4. Interfaces de los servicios comunes (contratos)

Se muestran como bosquejo en Dart. Los nombres se fijan al implementar cada paso.

```dart
// core/queue/queue_service.dart — UNICO escritor de cada cola.
enum QueueId { dj, mixConLetra }
abstract class QueueService {
  List<String> read(QueueId q);                       // copia inmutable
  Stream<List<String>> watch(QueueId q);
  void add(QueueId q, List<String> paths, {QueueSource source});
  void insertNext(QueueId q, List<String> paths, {QueueSource source});
  void remove(QueueId q, String path);
  void replace(QueueId q, List<String> paths, {required String reason}); // estacion/carpeta/fiesta
  void offer(TrackAccepted t);                        // DESCUBRE -> el dueno decide
}
// Ordenes puros (sin estado, ya congelados): buildHarmonicShuffle, stationSmartShuffle,
// stationRefillOrder, buildDifferentRound -> core/queue/order/*.dart (misma firma).

// core/mix_engine/mix_engine.dart — fachada sobre los 2 motores CONGELADOS.
abstract class MixEngine {
  Future<void> play();  Future<void> pause();  Future<void> seek(Duration d);
  Future<void> next();  Stream<EngineState> get state;   // isPlaying, actual, posicion, cruce
  void bindQueue(QueueId q);                              // el motor LEE la cola; no la escribe
}

// core/library/library_service.dart
abstract class LibraryService {
  String get musicRoot;                                   // via PathsAdapter (1 sola fuente)
  Future<List<String>> listAudio(String dir, {bool deep});
  double bpmOf(String path);  TrackDna? dnaOf(String path);  String? camelotOf(String path);
  Future<void> saveTrackMeta(String path, TrackMetaPatch p);   // nunca escribe en ReGenial sin guard
}

// core/lyrics/lyrics_service.dart — solo Whisper local, nunca red.
abstract class LyricsService {
  Future<LyricsResult> forTrack(String path);             // .lrc existente o null
  Future<LyricsResult> transcribeLocal(String path);      // Whisper local
  LrcTimeline timeline(String lrc, {int trimMs});
}

// core/platform/explorer_adapter.dart — EJEMPLO PRINCIPAL (§6.2)
abstract class ExplorerAdapter {
  Future<ExplorerAccess> ensureAccess();                  // permisos / acceso a carpeta
  String get rootLabel;  Future<String?> pickFolder();    // null si la plataforma no elige
  Future<FolderListing> readFolder(String dir);           // subcarpetas, canciones, portadas, LRC
  Future<DeepScan> deepScan(String dir);                  // conteo recursivo (Isolate)
  bool showsFile(String path);  bool isTechFolder(String path);
}
```

## 5. Un solo dueño por estado

| Estado | Hoy (escritores) | Dueño único propuesto |
|---|---|---|
| Cola de Dj | `livedj_provider` + `vibe_hub_provider` (16) + 6 archivos de UI | `core/queue/QueueService(QueueId.dj)` **[requiere OK]** |
| Cola de Mix con Letra | `automix_provider` + `automix_workspace` + `curator_provider:411` | `QueueService(QueueId.mixConLetra)` **[requiere OK]** |
| Modo Dj (Automix/Radio/Fiesta) | `djUi.mode` + `vibeHub.fiestaMode`/`discoveryOn` + `liveDj.radioOn` | `features/dj/DjModeController`; los otros solo lo leen **[requiere OK]** |
| Radio encendida / origen | `liveDj.radioOn` + `discoveryOn` | `features/radio/RadioController` |
| DESCUBRE encendido | `vibeHub.discoveryOn`, que además cambia el modo | `features/descubre/DiscoveryController` (ya no cambia el modo de Radio) **[requiere OK]** |
| Estación activa | `vibeHub.activeStation` | `features/estaciones/StationController` |
| Fiesta (modo y marcas) | `vibeHub` + `fiesta_dance_store` | `features/fiesta/FiestaController` |
| Carpeta en escucha | `vibeHub.folder*` + `dj_ui.noteFolder` | `features/carpetas/FolderListenController` |
| Raíz de música | 6 funciones + 1 derivada | `PathsAdapter.musicRoot` |
| Reproductor que suena | `PlaybackOwner` (ya está bien) | `core/audio_os/PlaybackOwner` (sin cambios) |
| Gobernador y CPU | `HardwareGovernor` (+ listeners en `main.dart`) | `core/jobs` (sin cambios de lógica) |

## 6. Plataformas: lo común y lo específico

| Común (core, igual en las 4) | Específico (adaptador por plataforma) |
|---|---|
| Motor de mezcla, orden de cola, Fiesta, estaciones, DESCUBRE (lógica), letras (lógica), biblioteca (`.gatomix.json`), tema | Explorador, raíz Music/Descargas/DjPlaylists/AppData, permisos, sesión de audio/pantalla de bloqueo/BT, temperatura, descarga nativa (NewPipe en Android), grabación del master, prelistening (`cue_preview`, hoy solo Windows), forma de la UI (móvil o escritorio) |

- **`platform_registry.dart`.** Elige las implementaciones una sola vez al arrancar: en `main.dart` para Android, Windows y macOS, y en `djiphone/main.dart` para iOS. Las pruebas pueden forzar `PlatformRegistry.debugForce(TargetOs.android)`, y así **las pruebas de Android corren en la laptop Windows**. Hoy eso no se puede, porque `Platform.isAndroid` está metido en la lógica.
- **Las features nunca preguntan la plataforma.** Preguntan por una capacidad, por ejemplo `explorer.pickFolder()`, que devuelve `null` en Android e iPhone, o `device.isCompact`.
- **iPhone conserva su entrada `lib/djiphone/main.dart`**, porque CI la usa, con su menú de 5 entradas. Las dos entradas pasan a ser finas y comparten `app/`.

### 6.1 Adaptadores por plataforma (un archivo por adaptador y plataforma)
| Adaptador | Android | Windows | macOS | iPhone |
|---|---|---|---|---|
| `paths` | `/storage/emulated/0/Music` (hoy) | `%USERPROFILE%\Music` | `~/Music` | `Documentos/Music` (`IphoneLibrary`) |
| `permissions` | `MANAGE_EXTERNAL_STORAGE` + `storage` (hoy, en 3 sitios), centralizado en 1 | nada | nada (sandbox o entitlements, si aplica) | red local (`NSLocalNetworkUsageDescription`) |
| `audio_session` | audio_service + foco/BT (`android_focus_bt`), `_guardOutput` | sin pantalla de bloqueo | audio_service | audio_service + interrupciones |
| `thermal` | canal `gatomix/thermal` (Kotlin) | sin canal | sin canal | canal `gatomix/thermal` (Swift) |
| `native_download` | canal `gatomix/newpipe` | yt-dlp | yt-dlp | youtube_explode m4a por trozos |
| `mix_strategy` | `AndroidMixStrategy` (ya existe) | `WindowsMixStrategy` | `MacOsMixStrategy` | `IphoneMixStrategy` |

### 6.2 Ejemplo principal: el Explorador
**Hoy** (auditoría §7):
- son 4 piezas: `music_picker_screen.dart` (1.366 líneas, en todas las plataformas), `LibraryTreePanel` dentro de `automix_workspace.dart`, `directory_provider` (`file_selector`) y las carpetas de la Radio;
- la raíz se calcula en 6 lugares;
- los permisos se piden en 3;
- en Android se lee `/storage/emulated/0/Music` con `dart:io`, bajo `MANAGE_EXTERNAL_STORAGE`, sin SAF ni MediaStore.

Arreglar la exploración en Android hoy obliga a tocar código que también corre en Windows.

**Final:**
```
core/platform/explorer_adapter.dart          # interfaz (§4) + modelos FolderListing/DeepScan
core/platform/android/explorer_android.dart  # dart:io sobre /storage/emulated/0/Music + Isolate;
                                             # permisos via permissions_android.dart; mas adelante,
                                             # si Gabriel lo pide, MediaStore/SAF aqui SOLO.
core/platform/windows/explorer_windows.dart  # dart:io + file_selector.getDirectoryPath
core/platform/macos/explorer_macos.dart      # dart:io + file_selector (sandbox si aplica)
core/platform/ios/explorer_ios.dart          # Documentos/Music (Archivos > En mi iPhone > GatoMix)
features/explorador/ui/{picker_panel,picker_screen,tree_panel}.dart   # usan solo ExplorerAdapter
features/explorador/PROBLEMAS.md
test/platform/android/explorer_android_test.dart     # carpeta sintetica en %TEMP%, registro forzado a Android
test/features/explorador/picker_ui_test.dart          # con ExplorerAdapter falso
```

**Regla.** Un problema del Explorador en Android se arregla en `explorer_android.dart` (o `permissions_android.dart`) y se prueba en `test/platform/android/`. Los archivos de Windows, macOS e iPhone no se abren.

**Primer paso sin cambio visible.** Se mueve el código actual detrás de la interfaz con comportamiento idéntico, y las pruebas de paridad comparan el listado antes y después sobre la misma carpeta sintética. El arreglo de "la exploración en Android es una desgracia" va después, como pedido propio, con su prueba en rojo.

## 7. Plan de migración (un módulo por paso, cada paso con OK de Gabriel)

En cada paso:
1. leer el código;
2. decir qué se toca y qué no;
3. esperar el OK de Gabriel;
4. escribir antes del cambio las pruebas de congelamiento del módulo y verificarlas en verde;
5. mover el código con un cambio mínimo;
6. verificar en verde `test/freeze/` (4 archivos, en 2 corridas de 2), las pruebas del módulo y la guardia de dependencias;
7. cerrar con el LOG CAMBIO;
8. crear el `PROBLEMAS.md` del módulo.

**No di tiempos:** no medí ningún paso. Se medirá el primero, con una muestra real, antes de estimar el resto.

| Paso | Qué | Pruebas de congelamiento antes de mover | Riesgo | OK especial |
|---:|---|---|---|---|
| 0 | Guardia de dependencias (`test/architecture/`), con excepciones actuales y conteo de `Platform.isX`. No mueve código | – | nulo | – |
| 1 | Borrar los 5 huérfanos (auditoría §8) | build y `dart analyze` de `lib/` sin nuevos errores | bajo | borrar archivos |
| 2 | `core/platform/` con interfaces y registro, más `paths` (raíz Music única). Reemplaza 5 copias; la de `livedj_provider._musicBase` queda hasta el paso 12 | rutas por plataforma con registro forzado (Android, Windows, macOS, iOS) iguales a las de hoy | bajo | – |
| 3 | **Explorador**: 4 adaptadores + `features/explorador` (§6.2) | listado y conteo idénticos sobre carpeta sintética; selector en Mix con Letra y Dj | medio | toca Mix con Letra (abre el panel) |
| 4 | `permissions`: 3 sitios pasan a 1 adaptador por plataforma (mismo orden de pedidos en Android) | prueba del orden de pedidos con fake de `permission_handler` | medio | – |
| 5 | Romper capas invertidas: `moveFile`, `mp3KbpsForSource`, `ytNewPipe*`, helpers del picker y `forgetLiveDjBpm` pasan a core | pruebas existentes de yt, descubre y master | bajo | – |
| 6 | **Fiesta** sale de `vibe_hub` a `features/fiesta` | `fiesta_filter_freeze_test` + nueva: misma lista que suena en modo Fiesta | medio | – |
| 7 | **DESCUBRE** sale a `features/descubre`, más `QueueService.offer` en lugar de `automixQueueProvider` directo | aceptar, eliminar, lista negra, dedup y "Nueva" primero (de 3.2.46) | medio | sí: deja de escribir directo en la cola de Mix con Letra |
| 8 | **Carpetas** sale a `features/carpetas` | escuchar por carpetas (se detiene con aviso), sets de 8 | medio | – |
| 9 | **Estaciones + Radio** a sus features; `DjModeController` como dueño único del modo | `radio_queue_freeze_test` + transiciones de modo (Automix → Radio → Fiesta) iguales | alto | **sí**: modo con un solo dueño; separar Radio de DESCUBRE (decidir si Radio sigue encendiendo DESCUBRE) |
| 10 | `QueueService` como único escritor de la cola de Dj | cola idéntica tras cada acción de UI (agregar, quitar, siguiente, estación, carpeta) | alto | **sí**: veto cola y `liveDjProvider` |
| 11 | Pantalla **Mix con Letra** a `features/mix_con_letra` (sin cambiar widgets) | prueba de widget del layout móvil y de escritorio | alto | **sí**: veto Mix con Letra |
| 12 | Motores de decks a `core/mix_engine/` (archivos movidos tal cual, solo cambian imports) + fachada `MixEngine` | `mix_engine_freeze_test` con huella sobre el contenido sin imports | alto | **sí**: veto `automixProvider`/`liveDjProvider` y sonido |
| 13 | Masterizar, Descargas YT, Laboratorio, Comparte y Karaoke (uno por paso) | pruebas actuales de cada uno + flujo principal | bajo a medio | – |
| 14 | `app/` (menú y sidebar en su widget) + prueba de widget en lugar de la prueba de fuente | `menu_sidebar_freeze_test` y la prueba de widget nueva dan lo mismo | medio | **sí**: veto menú, sidebar y GatoMixTheme |

**Orden:** primero lo de menor riesgo. El Explorador entra temprano (paso 3) porque es lo que hoy más afecta a Gabriel en Android. Los motores van casi al final.

## 8. Lo que requiere OK de Gabriel
1. **Aprobar este plano** completo o por partes. Sin eso no se migra nada.
2. **Sidebar:** la regla dice 160 px y el código tiene 196 px (desde 3.1.62). ¿Se mantiene 196, que es lo que se ve hoy y quedó congelado, o se corrige a 160?
3. Borrar los 5 huérfanos (paso 1).
4. Paso 3: el Explorador cambia de archivo dentro de Mix con Letra y de Dj (mismo aspecto).
5. Paso 7: DESCUBRE deja de escribir directo en la cola de Mix con Letra y pasa por `QueueService`. ¿Las aceptadas deben seguir entrando en Mix con Letra? Hoy sí lo hacen.
6. Paso 9: un solo dueño del modo Dj, y la decisión de si Radio sigue encendiendo DESCUBRE (hoy `setMode(radio)` llama a `setDiscovery(true)`, `dj_ui_provider.dart:259`).
7. Paso 10: la cola de Dj con un solo escritor (veto cola y `liveDjProvider`).
8. Paso 11: mover la pantalla Mix con Letra (veto).
9. Paso 12: mover los motores (`automixProvider`, `liveDjProvider` y el resto del motor) sin cambiar ni una línea de lógica, con la huella del motor recalculada solo sobre los imports.
10. Paso 14: menú ☰, sidebar y GatoMixTheme a `app/` (veto).
11. Toda actualización de una huella o de un orden esperado en `test/freeze/`.

## 9. Pruebas de congelamiento

### 9.1 Escritas y en verde (`test/freeze/`, puras: sin app, sin audio, sin red, sin ReGenial)
| Archivo | Qué fija | Tests |
|---|---|---:|
| `mix_engine_freeze_test.dart` | Huella FNV-1a 64 de los 20 archivos del motor. Es **igual a v3.2.44** tras normalizar CRLF, `package:difogo/` → `gatomix/` y un texto de log (verificado contra `git archive v3.2.44`); incluye vectores oficiales de FNV | 22 |
| `radio_queue_freeze_test.dart` | Orden exacto de `stationSmartShuffle`/`stationRefillOrder` en 6 casos (semillas fijas, 24 pistas sintéticas); constantes; sin artista repetido; nada de 168 → 86/84; sin BPM al final | 11 |
| `fiesta_filter_freeze_test.dart` | `fiestaDanceSelect` en Auto, Manual, Todas y Auto sin medir (grupos y motivo por pista); `danceScore` de 16 pistas; constantes (0,39 / 3 / 35 / 0,65 / 8); la marca manual gana | 7 |
| `menu_sidebar_freeze_test.dart` | Prueba de fuente: menú de 7 (orden, ruta, icono), menú iPhone de 5, pantallas por ruta, títulos, sidebar 196 px, menú móvil de 228 px y su 72 %, colores y letra del menú | 6 |
| `freeze_fixtures.dart` | Datos sintéticos compartidos (no es un test) | – |

### 9.2 Por escribir antes de cada paso (requieren app o providers; no se escribieron ahora)
- **Cruce v3.2.44 en ejecución:** ventanas de cruce, rampa simétrica, phase lock y pausa en cruce. Hay pruebas que ya lo cubren y entran al conjunto congelado: `transparent_mix_3197`, `symmetric_bpm_ramp_3199`, `preroll_lock_3200`, `phase_lock_test`, `mix_pause_3030`, `tempo_ramp_3029`, `post_mix_tempo_recovery_3190` y `automixdj_cue_window_3222`. Antes del paso 12 hay que correrlas en verde de a 2.
- **Cola de Radio dentro del provider:** `refillStationIfLow` y `rearmRadioIfShort` con su store en %TEMP% (antes del paso 9). Base: `radio_source_3246`, `radio_folders_3244`, `station_bpm_ramp_3245` y `mobile_queue_bpm_3245`.
- **Fiesta en vivo:** lo que suena al activar Fiesta (`fiesta_radio_3248`, `fiesta_dance_3247`), antes del paso 6.
- **Menú y sidebar como widget:** pump de `_GatoMixNavColumn` una vez extraído (paso 14). Hoy es privado y vive en `main.dart`, y montar `MainWorkspace` arrancaría los motores.
- **Explorador:** paridad de listado por plataforma (paso 3). **Permisos:** orden de pedidos en Android (paso 4).

## 10. Cursor: una regla por plataforma
Este commit agrega 4 reglas en `.cursor/rules/`, con `globs` y sin `alwaysApply`. Cursor las carga solo cuando se abren o tocan archivos de esa plataforma. `metodo-control.mdc` y `contexto.mdc` no se tocaron; siguen aplicando siempre.

| Regla | Aplica a (globs) |
|---|---|
| `plataforma-android.mdc` | `android/**`, `gatomix_tv/android/**`, `lib/core/platform/android/**`, `test/platform/android/**` |
| `plataforma-windows.mdc` | `windows/**`, `windows_setup.iss`, `build_installer.iss`, `lib/core/platform/windows/**`, `test/platform/windows/**` |
| `plataforma-macos.mdc` | `macos/**`, `install_mac.sh`, `lib/core/platform/macos/**`, `test/platform/macos/**` |
| `plataforma-iphone.mdc` | `ios/**`, `lib/djiphone/**`, `lib/core/platform/ios/**`, `test/platform/ios/**` |

Cada regla trae: qué archivos son de esa plataforma, permisos, rutas, cómo compila CI, identificadores intocables y cómo probar. Además, `contexto.mdc` dice "No hay … otros `.mdc`", y eso ya no es cierto desde `metodo-control.mdc`. Para corregirlo hace falta pedido de Gabriel.

## 11. Cómo se verifica que Android no cambie
1. **En cada paso:**
   - `test/freeze/` en verde: 46 tests en 2 corridas de 2 archivos, `flutter test --no-pub --timeout 30s`;
   - las pruebas del módulo en verde;
   - `test/architecture/` en verde (paso 0);
   - `dart analyze` de los archivos tocados.
2. **Paridad con registro forzado a Android:** desde el paso 2, las pruebas de `test/platform/android/` y de las features corren con `PlatformRegistry.debugForce(TargetOs.android)` en la laptop. Comparan rutas, permisos pedidos, listado del Explorador y cola contra el resultado anterior al cambio.
3. **Motor:** la huella del motor no cambia en ningún paso salvo el 12, que solo mueve el archivo y cambia imports, con OK.
4. **Compilación:** CI compila el APK al publicar. Release y tag solo con autorización de Gabriel. Un APK de prueba local (`flutter build apk`) solo si Gabriel lo pide; nunca `flutter run` ni capturas.
5. **Nada se declara listo sin la salida real de las pruebas** en el LOG CAMBIO.

## 12. Plantilla de `lib/features/<modulo>/PROBLEMAS.md`
```
# <Modulo> — problemas y soluciones (solo de este modulo)
| Fecha | Problema (sintoma real) | Causa (archivo:lineas) | Solucion | Prueba que lo fija | Plataforma | Estado |
|---|---|---|---|---|---|---|
Regla: un fallo de este modulo se arregla solo aqui o en su adaptador de plataforma.
Si exige cambiar core, se anota como "pedido aparte (core)" y se espera OK de Gabriel.
```
Se crea en el paso de migración de cada módulo, no antes, para no dejar carpetas vacías fuera de la estructura aprobada.
