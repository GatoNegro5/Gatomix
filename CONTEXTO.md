# CONTEXTO — GatoMix (vigente · 2026-12-22)

> Historial completo archivado en `docs/HISTORIAL_LOG_CAMBIO.md` (NO inyectar ni leer entero; consultar puntual con `git --no-pager grep`).
> Reglas de rol y plantillas: cargadas en la Biblioteca de `Gatomix Dev` (fuera del repo). En disco rigen `CONTEXTO.md`, `AGENTS.md`, `.cursor/rules/` y `ARQUITECTURA.md`.

## 1. Estado actual verificado (disco 2026-12-22)
- **Identidad única:** **GatoMix** · `C:\GatoMix` · `https://github.com/GatoNegro5/Gatomix.git` · `package:gatomix` (`name: gatomix`).
- **Rama y versión:** rama `v3029` · `origin/v3029` `6498ec1` (v3.2.76, pubspec `3.2.76+30276`; patrón `pubspec` `3.X.Y+3XXYY`, ej. `3.2.67+30267` en `a2fd0c6`).
  - **v3.2.77 preparada en local sobre v3.2.76 (`6498ec1`), pubspec `3.2.77+30277`, SIN push ni tag** (pendiente de OK explícito de Gabriel). 9 commits locales + 1 commit de release (pubspec y este archivo):
    - `689970a` DESCUBRE-1 (título INCLUYELA en `radio_track_actions.dart`).
    - `93cda06` LOOSE-3d (`trackActions` retorna null sin pista suelta ni DESCUBRE).
    - `89b1ba8` DESCUBRE-2 (buscador, carpeta sugerida y scroll en Guardar en).
    - `d8ac30e` LOOSE-2c + FIX-B (2 fases, TTL id3, preservación manual y escrituras concurrentes).
    - `666121c` DSP-759-GUARD (guarda de solo lectura en `settleMasterBpmRespectingLibrary`).
    - `a81acfb` RUST-BPM-V3244-GUARD (`apply_octave` en `core_dsp.rs` solo escala TBPM/GMX_GRID en 0.5x/2x exactos; Beat This! se mantiene).
    - `cb106ed` FIESTA-HEAVY-GATE (`decodeMonoPcm` por ventana de `analyzeFiestaFeatures` dentro de `HeavyWorkGate`).
    - `b7b22e3` DESCUBRE-3 (pasada difusa conservadora en `discovery_dedup_controller.dart`).
    - `96f4a54` MIX-3221-RESTORE (motor de mezclas v3.2.21 restaurado sobre HEAD: salidas 65/80/75 %, Mix largo −30 s, fundido libre hasta 100 % sin techo 80 %, cue fallback 10 s sin piso 15 s ni `_coldStartCue`; conserva Fiesta DIF-38/80/87, Radio DIF-51 A/B2, Automix, DESCUBRE, LOOSE y fallback `mpvDur`).
  - **ENERGY-LEVEL-RESTORE: CANCELADO por orden de Gabriel** (no reabrir salvo pedido explícito). `reconcile_tbpm` (3.1.10) solo se evalúa si en Android aparecen saltos de octava 0.5x/2x.
  - **Pendiente al publicar v3.2.77:** validación real de oído en Android (mezclas v3.2.21 en DNA/Phrase 8/Stealth, Fiesta con `cb106ed`, DESCUBRE 1-3) y CI de Mac e iPhone (sin push no hay CI).
  - Commits locales de optimización CI sin subir: `b1e8f16` (paralelizar IPA y TV, caché Flutter/Gradle y filtrar ABIs) y `4c52216` (blindar descarga y publicación de `gatomix-tv.apk` en release).
  - Congeladas `test/freeze/`: 49/49 en verde.
  - Lab `v7.2.0` cerrado.
  - Tags recientes: `v3.2.74`, `v3.2.73`, `v3.2.72`, `v3.2.71`, `v3.2.70`, `v3.2.69`, `v3.2.68`, `v3.2.67`, `v3.2.66`, `v3.2.65`.
  - Hitos recientes confirmados en `git log`:
    - `v3.2.74` (`bdbefc6`): arreglo CI de dif86 (sin Player en Linux) y radio similar con modo Radio; release v3.2.74 tras CI rojo de `v3.2.73` (`15b3c8a`).
    - `v3.2.72` (`e5684ea`): DIF-94 Android horizontal Radio con Letras grande + Roboto base64 en prueba para CI Linux.
    - `v3.2.69` (`ccd644e`/`64b2b0d`): DIF-91 Radio por género recicla géneros activos al agotarse (sin mezclar otros géneros) + prueba congelada.
    - `v3.2.68` (`7ca2bc6`): Dj horizontal con Letras amplias (Radio, Automix, Fiesta).
    - `v3.2.66` (`9d1de99`): DIF-86 rediseño aprobado + sidebar `MOTOR AUDIO` congelado (`Dj` vertical sin letras; `Mix con Letra` vertical conserva letra).
- **Plataforma diaria de control:** **Android** (el código cubre Android, Windows, macOS e iPhone; Mac e iPhone se validan por CI).
- **Pendientes activos (cerrar en orden):**
  1. Botones **Aceptar** y **Eliminar** en Radio.
  2. Regla de **Automix** al acabarse la cola (parar y preguntar si se arma nueva cola).
  3. **Sincronía de letras** (detenida): Etapa 1 = validar similitud texto-audio en ventanas distribuidas (`OK_ALINEAR | LETRA_ERRONEA | BAJA_CONFIANZA`); Etapa 2 = alinear en ms con consenso multi-ancla solo si pasa Etapa 1. Prohibido desfase fijo/global.

## 2. Panorama técnico del sistema
- **Stack:** Flutter/Dart + Riverpod + `media_kit`/libmpv + **Rust** (`symphonia`, `LAME`, `rten`) vía `flutter_rust_bridge` (FRB/FFI).
- **Estructura real:** `lib/features/` tiene actualmente `dj` y `fiesta` (otros módulos aún viven fuera de `features/`). Arreglo modular objetivo: features aisladas sin imports entre sí; compartido en `lib/core/`; código de SO detrás de interfaz en `core/platform/` (sin `Platform.isX` fuera de `platform_registry.dart`); un solo dueño por estado; `PROBLEMAS.md` y pruebas en `test/features/<modulo>/`.
- **Árboles que siempre se auditan juntos:** `lib/main.dart` (escritorio/Android) y `lib/djiphone/` (iPhone). En cada `grep` de callers incluir `lib/djiphone/`. Satélite TV: `gatomix_tv/` (`gatomix-tv.apk`).
- **Motor de audio y DSP:**
  - Exactamente **2 decks** (`media_kit`); prohibido un 3.er `Player` para medir (usar Rust/`symphonia`). FFmpeg erradicado en Dart.
  - BPM: árbitro Beat This! final0 int8 (publicado en `v3.2.56` solo Android; validación real en dispositivo pendiente).
  - Karaoke `_K`: SCNet int8 sobre `rten 0.24` (UI desactivada; validación real pendiente). No correr `_K` masivo hasta aprobar letras.
  - Concurrencia y colas: `HeavyWorkGate` serializa trabajos pesados offline (FIFO; `AdaptiveEq` queda fuera); ventana deslizante de 48 pistas en cola para evitar ANR.
- **Datos y blindaje:**
  - `ReGenial`: solo lectura para la app (cachés en espejo `folder_cache`). Nunca borrar ni sobrescribir `.mp3`, `.lrc` ni `_K` (letra corregida = archivo nuevo; respaldos en `C:\Users\ASUS\GatoMix_Respaldo\audio_pegado`).
  - Listas persistentes en `Music/DjPlaylists/persistent_lists.json`; bandeja en `Music/DESCUBRE` (`curator_inbox.json`); bitácora en `%TEMP%\gatomix_livedj_trace.txt`.
- **Modos independientes:**
  - **Radio:** solo géneros activos (DIF-91: recicla los activos al agotarse); con Internet inserta canciones nuevas de ese género; nunca toda la biblioteca.
  - **Automix:** toca toda la cola del género o carpeta; al acabarse **para** y pregunta si se arma nueva cola.
  - **Fiesta:** independiente; no comparte reglas con Radio ni Automix.
  - **Teléfono vertical:** `Dj` oculta la letra; `Mix con Letra` la muestra (DIF-86). Android horizontal Radio con Letras grande (DIF-94).
- **Letras (regla única):** solo Whisper local (nunca Internet, LRCLIB ni subtítulos de YouTube). Mixes sin letra. DESCUBRE sin letra (al aceptar pasa a su carpeta y ahí se generan letra + `_K`). `_K` nunca va a Android ni iPhone.

## 3. Congelados (`test/freeze/`), Zero-Touch e inmutables
- **6 archivos reales en `test/freeze/` (nunca romper; si falla, revertir):**
  1. `fiesta_filter_freeze_test.dart`
  2. `freeze_fixtures.dart`
  3. `menu_sidebar_freeze_test.dart` (sidebar **196 px**, menú de 7 módulos; 5 en iPhone: sin Descargas YT ni Karaoke)
  4. `mix_engine_freeze_test.dart` (sonido intocable; motor de mezclas restaurado a `v3.2.21` sobre HEAD en `96f4a54` con autorización explícita de Gabriel; huellas FNV-1a actualizadas: `lib/core/dna_mix.dart` → `420e21aea5def8b5` y `lib/providers/livedj_provider.dart` → `09aaf98844098ef9`; las otras 18 huellas intactas; antes: `b84435ca9773e056` y `97f83ef46acb0bb2`)
  5. `radio_queue_freeze_test.dart`
  6. `radio_solo_generos_activos_freeze_test.dart` (DIF-91)
- **Zero-Touch (solo con parche preparado y OK explícito):** `livedj`, `automix`, cola interna, candado, menú 7 módulos (5 en iPhone), sidebar 196 px, tema (`GatoMixTheme`), rueda de letras (`Mix con Letra`), `SET IN/OUT`, `Sync I/O`.
- **Inmutables:** `PRODUCT_BUNDLE_IDENTIFIER com.gatonegro5.gatomix`, `namespace`/`applicationId`, `AppId=GatoMix`, crate `rust_lib_gatomix_player`, `rust/vendor/mp3lame-sys` (+ `[patch]` y bit `+x`), artefacto `gatomix-tv.apk`.
- **Secretos y archivos excluidos de git:** nunca secretos en chat/repo (`%USERPROFILE%\gatomix-keys`, `.jks`, `key.properties`). No incorporar código de repos externos. Nunca commitear `macos/Flutter/GeneratedPluginRegistrant.swift`, `windows/flutter/generated_plugin_registrant.*` ni `windows/flutter/generated_plugins.cmake`.

## 4. GitHub, versionado y creación de versiones (CI/CD)
- **Ramas:** `v3029` (trabajo diario) · `qa/v20` (integración) · `main` (producción, fast-forward). Prohibido force-push y ramas adicionales.
- **Commits:** rutas explícitas (`git add <rutas>`). 1 cambio lógico por commit (tope 2–4 archivos de código/prueba).
- **Versionado:** vista/tag/docs **`3.X.YY`** (sin `+N`); `pubspec.yaml` **`3.X.Y+build`** con `build = 30000 + (X * 100) + YY` (siempre creciente para evitar `VERSION_DOWNGRADE`).
- **Tags y releases:** solo Gabriel crea tags (o bajo orden literal nombrándolo). Tag anotado `v3.X.YY` en **push aparte**, **máximo 1 tag por push**. Nunca mover, reescribir ni borrar tags publicados. Al publicar, avisar **sin mandar el enlace**.
- **Alcance de `.github/workflows/release.yml` (único workflow):**
  - Commit **con `[solo-android]`**: compila solo Android (`app-release.apk` + `gatomix-tv.apk`).
  - Commit **sin `[solo-android]`**: compila Android + Windows + macOS + `djiphone` (IPA).
- **Pins verificados en `release.yml`:** Flutter `'3.47.4'` (líneas 41, 138, 312, 380) · Rust `1.99.1` (líneas 20, 106, 361). *(No tocar los `shared-key` de caché en líneas 26/116/368 salvo ticket de CI).*
- **Artefactos y firma verificados:**
  - Android: `app-release.apk` (`aarch64`, `x86_64`, `armv7`) + `gatomix-tv.apk`; keystore temporal `$RUNNER_TEMP/gatomix-release.jks` desde los 4 secretos `ANDROID_*`.
  - Windows: `GatoMix-Installer.exe` (`x86_64-pc-windows-msvc`, `windows_setup.iss`: `AppId=GatoMix`, `AppName=GatoMix`, `OutputBaseFilename=GatoMix-Installer`).
  - macOS: `GatoMix-MacOS.zip` (`x86_64`, `aarch64`, setup CocoaPods + `ditto`).
  - iOS: `djiphone` en `macos-latest` (`-t lib/djiphone/main.dart`).
- **Checklist pre-tag:** (1) `pubspec.yaml` con build nuevo; (2) pruebas tocadas + `test/freeze/` verdes y `dart analyze <tocados>` en 0 errores; (3) si cambió Rust `api/`, revisar `#[frb(ignore)]` y codegen; (4) pruebas multiplataforma seguras en Linux (sin `\` fijas ni depender de fuentes de Windows sin incrustarlas o `markTestSkipped`); (5) si un tag falla en CI, crear commit/versión `3.X.(YY+1)` y tag nuevo (nunca mover el viejo).

## 5. Comandos, pruebas y ahorro de tokens
- **Búsqueda:** `git --no-pager grep` (nunca `git grep` sin `--no-pager`).
- **TDD (primer plano):** `flutter test --no-pub --timeout 30s` (máx. 2 archivos por corrida; nunca recorrer biblioteca) y `dart analyze <solo archivos tocados>`. Nunca `cargo test --release` sin filtro.
- **Anti-hang:** prohibido polling en segundo plano, `flutter run`, abrir app o capturas salvo orden explícita; no matar procesos ajenos (`VS Code`, `dart`).
- **Ahorro máximo de tokens:** para tareas repetitivas, lotes, auditorías o verificaciones múltiples, crear **1 script local autónomo (`.ps1`/`.py`)** que produzca 1 reporte final; leer solo el reporte.
- **Cierre:** entregar `LOG CAMBIO` con la fila `Plataformas (Win | Mac | Android | iPhone): ...`.
