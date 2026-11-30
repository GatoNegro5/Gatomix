# Auditoría de estructura de GatoMix (DIF-48, fase 1)

Fecha: 2026-11-30. Rama `v3029` en `3ad9a20`, app v3.2.50.
Alcance: solo lectura de `lib/`, `rust/src/`, `test/`, `.cursor/`, las carpetas nativas y `.github/workflows/release.yml`. No se movió ni cambió código de la app. Las únicas pruebas nuevas son las de `test/freeze/`, ver la sección 9.
Método: grafo de imports de los 149 archivos `.dart` de `lib/`, con alcance desde `lib/main.dart` y `lib/djiphone/main.dart`, ciclos (SCC) y capas. Además, búsquedas con `rg`/`grep` de providers, escrituras de la cola, `Platform.isX` y duplicados con `difflib`. Las líneas citadas son de `v3029@3ad9a20`.

## 0. Resumen

- **Tamaño:** 149 archivos Dart en `lib/` (unas 72.000 líneas sin contar lo generado) y 13 archivos Rust en `rust/src`. Solo `api/core_dsp.rs` tiene 10.600 líneas. Hay 181 archivos `*_test.dart`.
- **No hay módulos reales.** El código está ordenado por tipo (`core/`, `providers/`, `services/`, `ui/`) y no por función. Radio, Fiesta, DESCUBRE, Carpetas y Estaciones viven repartidos entre los mismos 4 archivos gigantes.
- **Un ciclo de 8 archivos une a casi todos los cerebros de la app:** `automix_provider`, `livedj_provider`, `vibe_hub_provider`, `dj_ui_provider`, `curator_provider`, `equalizer_provider`, `audio_equalizer_service` y `audio_interruption`. Como cualquiera llega a cualquiera, arreglar uno puede romper otro. Es la causa estructural del "parche sobre parche".
- **Dos motores de reproducción casi copiados.** `automix_provider` (Mix con Letra, 3.938 líneas) y `livedj_provider` (Dj, 4.651 líneas) comparten 50 métodos con el mismo nombre. De esos, 10 son idénticos al 100 % y 20 se parecen más del 75 % (sección 4).
- **El modo Dj (Automix/Radio/Fiesta) tiene 3 dueños:** `djUi.mode`, `vibeHub.fiestaMode`/`discoveryOn` y `liveDj.radioOn`. Se sincronizan con listeners cruzados en `dj_ui_provider.dart`, líneas 173-184 y 232-269 (sección 5).
- **La cola tiene muchos escritores.** La de Live DJ se escribe desde su provider (31 `copyWith(queue:)`) y desde fuera en 16 sitios de `vibe_hub_provider` y en 6 archivos de UI. La de Mix con Letra la escribe también DESCUBRE (`curator_provider.dart:411`).
- **La carpeta de música se calcula de forma independiente en 6 lugares con `Platform.isX`**, ver la sección 7. El Explorador está repartido en 4 piezas y pide permisos en 3 sitios.
- **Hay 142 líneas con condicional de plataforma en 35 archivos**, la mayoría mezcladas con lógica de UI y de negocio. Solo existe un adaptador de plataforma real, `core/hal/platform_strategy.dart`.
- **Archivos muertos:** 5 en Dart y 0 en Rust. `dif29_harness.rs` es un módulo de pruebas incluido con `#[path]` (sección 8).
- **Hallazgo sobre el sidebar:** la regla dice "sidebar 160 px", pero el código tiene `SizedBox(width: 196, child: nav)` (`lib/main.dart:483`) desde la 3.1.62 (`ffe79a9`). Se congeló el valor real de hoy, 196. Decidir entre 160 y 196 requiere OK de Gabriel.

## 1. Pantallas (menú ☰) y su archivo raíz

| Ruta | Menú | Pantalla | Provider dueño | iPhone |
|---:|---|---|---|---|
| 5 | Dj | `ui/workspaces/livedj_workspace.dart` | `liveDjProvider` + `vibeHubProvider` + `djUiProvider` | sí |
| 0 | Mix con Letra | `ui/workspaces/automix_workspace.dart` | `automixProvider`, `automixQueueProvider` | sí |
| 2 | Descargas YT | `ui/workspaces/yt_workspace.dart` | estado local + `dspWorkerProvider`/`nlpWorkerProvider` | **no** (SizedBox) |
| 3 | Laboratorio | `ui/workspaces/lab_workspace.dart` | estado local + `directoryProvider` | sí |
| 1 | Masterizar | `ui/workspaces/dsp_workspace.dart` | `aiEngineProvider`, `dspWorkerProvider`, `pipelineProvider` | sí |
| 4 | Comparte Música | `ui/workspaces/lan_sync_workspace.dart` | estado local, `tvSyncProvider` | sí |
| 6 | Karaoke | `ui/workspaces/karaoke_workspace.dart` | `KaraokeEngine` | **no** (SizedBox) |

Hay dos entradas casi duplicadas:
- `lib/main.dart`, para Android, Windows y macOS (708 líneas);
- `lib/djiphone/main.dart`, para iPhone (513 líneas).

Se parecen un 56 % y cada una tiene su propio menú. En CI, iPhone compila con `-t lib/djiphone/main.dart` (`release.yml:382`).

## 2. Mapa por módulo (archivo, líneas, tests que lo importan y providers)

El módulo de cada archivo se asignó leyendo su contenido y sus imports. "core/…" es lo que hoy usan dos o más pantallas.

### HUERFANO (5 archivos, 1408 lineas)

| Archivo | Lineas | Tests que lo importan | Providers declarados |
|---|---:|---:|---|
| `lib/services/local_cdn_server.dart` | 61 | 0 | `cdnProvider` |
| `lib/services/lrc_shifter.dart` | 60 | 0 | - |
| `lib/test.dart` | 54 | 0 | - |
| `lib/ui/widgets/repair_dialog.dart` | 248 | 0 | - |
| `lib/yt_workspace.dart` | 985 | 0 | - |

### app (7 archivos, 1648 lineas)

| Archivo | Lineas | Tests que lo importan | Providers declarados |
|---|---:|---:|---|
| `lib/core/headless_args.dart` | 33 | 2 | - |
| `lib/djiphone/main.dart` | 555 | 0 | `djIphoneRouterProvider` |
| `lib/main.dart` | 771 | 1 | `routerProvider` |
| `lib/ui/headless_karaoke_page.dart` | 81 | 0 | - |
| `lib/ui/headless_master_page.dart` | 131 | 0 | - |
| `lib/ui/widgets/app_version_label.dart` | 52 | 2 | - |
| `lib/ui/widgets/ticker_stack.dart` | 25 | 2 | - |

### carpetas (4 archivos, 1032 lineas)

| Archivo | Lineas | Tests que lo importan | Providers declarados |
|---|---:|---:|---|
| `lib/core/folder_cards.dart` | 98 | 1 | - |
| `lib/core/folder_sets.dart` | 296 | 2 | - |
| `lib/ui/folder_listen_view.dart` | 349 | 0 | `folderChildrenProvider`, `folderTrackCountProvider` |
| `lib/ui/workspaces/livedj_folder_picker.dart` | 289 | 1 | `liveDjPickedFoldersProvider`, `liveDjFolderCardsProvider` |

### comparte (6 archivos, 5006 lineas)

| Archivo | Lineas | Tests que lo importan | Providers declarados |
|---|---:|---:|---|
| `lib/core/lan_sync_plan.dart` | 245 | 6 | - |
| `lib/core/safe_media_path.dart` | 109 | 1 | - |
| `lib/services/tv_adb_deployment_service.dart` | 626 | 0 | - |
| `lib/services/tv_apk_cache.dart` | 190 | 1 | - |
| `lib/services/tv_sync_server.dart` | 480 | 2 | `tvSyncProvider` |
| `lib/ui/workspaces/lan_sync_workspace.dart` | 3356 | 4 | - |

### core/audio_os (3 archivos, 711 lineas)

| Archivo | Lineas | Tests que lo importan | Providers declarados |
|---|---:|---:|---|
| `lib/core/audio/dj_audio_handler.dart` | 199 | 0 | - |
| `lib/core/audio/playback_owner.dart` | 45 | 1 | `playbackOwnerProvider` |
| `lib/services/audio_interruption.dart` | 467 | 1 | - |

### core/diag (1 archivos, 31 lineas)

| Archivo | Lineas | Tests que lo importan | Providers declarados |
|---|---:|---:|---|
| `lib/core/dj_trace.dart` | 31 | 5 | - |

### core/jobs (4 archivos, 376 lineas)

| Archivo | Lineas | Tests que lo importan | Providers declarados |
|---|---:|---:|---|
| `lib/core/pipeline_controller.dart` | 104 | 2 | - |
| `lib/core/song_watchdog.dart` | 11 | 1 | - |
| `lib/core/thermal_status.dart` | 65 | 0 | - |
| `lib/providers/pipeline_provider.dart` | 196 | 1 | `hardwareGovernorProvider`, `pipelineProvider` |

### core/library (17 archivos, 7260 lineas)

| Archivo | Lineas | Tests que lo importan | Providers declarados |
|---|---:|---:|---|
| `lib/core/audio_path.dart` | 216 | 11 | - |
| `lib/core/bpm_backfill_worker.dart` | 329 | 5 | - |
| `lib/core/brand_paths.dart` | 398 | 5 | - |
| `lib/core/gatomix_store.dart` | 1147 | 24 | - |
| `lib/core/id3_names.dart` | 180 | 2 | - |
| `lib/core/library_guard.dart` | 262 | 21 | - |
| `lib/core/track_energy.dart` | 630 | 3 | - |
| `lib/core/track_file_name.dart` | 98 | 1 | - |
| `lib/core/track_name_clean.dart` | 303 | 6 | - |
| `lib/models/track_metadata.dart` | 38 | 0 | - |
| `lib/models/track_metadata.g.dart` | 1464 | 0 | - |
| `lib/providers/db_provider.dart` | 107 | 0 | `isarInitProvider`, `dbServiceProvider` |
| `lib/providers/directory_provider.dart` | 232 | 1 | `directoryProvider`, `liveDjDirectoryProvider` |
| `lib/providers/metadata_provider.dart` | 273 | 0 | `metadataWorkerProvider` |
| `lib/services/id3_title_artist.dart` | 54 | 0 | - |
| `lib/services/track_tags.dart` | 163 | 7 | - |
| `lib/ui/mobile/music_picker_screen.dart` | 1366 | 7 | - |

### core/lyrics (12 archivos, 3830 lineas)

| Archivo | Lineas | Tests que lo importan | Providers declarados |
|---|---:|---:|---|
| `lib/core/lrc_timeline.dart` | 156 | 3 | - |
| `lib/core/lyric_ai_align.dart` | 371 | 2 | - |
| `lib/core/lyric_approx.dart` | 154 | 2 | - |
| `lib/core/lyric_files.dart` | 196 | 5 | - |
| `lib/core/lyric_match.dart` | 1280 | 10 | - |
| `lib/core/lyric_timing_check.dart` | 245 | 3 | - |
| `lib/core/splice_detector.dart` | 151 | 2 | - |
| `lib/core/splice_retry.dart` | 63 | 2 | - |
| `lib/core/vocal_bounds.dart` | 36 | 1 | - |
| `lib/providers/nlp_provider.dart` | 819 | 3 | `nlpWorkerProvider` |
| `lib/services/lyric_retry_queue.dart` | 249 | 1 | `lyricRetryQueueProvider` |
| `lib/ui/widgets/approx_lyric_icon.dart` | 110 | 1 | - |

### core/mix_engine (20 archivos, 7096 lineas)

| Archivo | Lineas | Tests que lo importan | Providers declarados |
|---|---:|---:|---|
| `lib/core/audio/af_caps.dart` | 117 | 0 | - |
| `lib/core/audio/cue_preview.dart` | 188 | 0 | `cuePreviewProvider` |
| `lib/core/audio/mix_pause.dart` | 200 | 1 | - |
| `lib/core/audio/phase_lock.dart` | 662 | 2 | - |
| `lib/core/audio/tempo_drift.dart` | 745 | 6 | - |
| `lib/core/display_bpm.dart` | 97 | 1 | - |
| `lib/core/dna_mix.dart` | 489 | 4 | - |
| `lib/core/exact_mix.dart` | 125 | 3 | - |
| `lib/core/fiesta_set_mix.dart` | 299 | 1 | - |
| `lib/core/genre_mix_fx.dart` | 327 | 5 | `mixFormulaLockedProvider` |
| `lib/core/livedj_next.dart` | 178 | 8 | - |
| `lib/core/livedj_order.dart` | 1177 | 7 | - |
| `lib/core/phrase_grid.dart` | 650 | 7 | - |
| `lib/core/post_mix_tempo_recovery.dart` | 139 | 3 | - |
| `lib/core/queue_bpm.dart` | 323 | 5 | - |
| `lib/core/stored_grid.dart` | 73 | 0 | - |
| `lib/providers/equalizer_provider.dart` | 105 | 0 | `automixEqualizerProvider`, `liveDjEqualizerProvider` |
| `lib/providers/mix_formula.dart` | 221 | 12 | `mixFormulaProvider` |
| `lib/services/adaptive_eq.dart` | 819 | 5 | - |
| `lib/services/audio_equalizer_service.dart` | 162 | 0 | - |

### core/net (2 archivos, 275 lineas)

| Archivo | Lineas | Tests que lo importan | Providers declarados |
|---|---:|---:|---|
| `lib/core/net/artist_info.dart` | 197 | 1 | - |
| `lib/core/net/safe_download.dart` | 78 | 0 | - |

### core/platform (2 archivos, 121 lineas)

| Archivo | Lineas | Tests que lo importan | Providers declarados |
|---|---:|---:|---|
| `lib/core/hal/platform_strategy.dart` | 100 | 0 | - |
| `lib/djiphone/iphone_library.dart` | 21 | 0 | - |

### core/queue (1 archivos, 867 lineas)

| Archivo | Lineas | Tests que lo importan | Providers declarados |
|---|---:|---:|---|
| `lib/core/persistent_lists.dart` | 867 | 5 | - |

### core/session (3 archivos, 791 lineas)

| Archivo | Lineas | Tests que lo importan | Providers declarados |
|---|---:|---:|---|
| `lib/core/mode_session.dart` | 411 | 5 | - |
| `lib/core/session_restore.dart` | 159 | 3 | - |
| `lib/core/session_store.dart` | 221 | 7 | - |

### core/theme (1 archivos, 174 lineas)

| Archivo | Lineas | Tests que lo importan | Providers declarados |
|---|---:|---:|---|
| `lib/providers/theme_provider.dart` | 174 | 15 | `themeProvider`, `mobileNavOpenProvider` |

### core/ui_kit (1 archivos, 134 lineas)

| Archivo | Lineas | Tests que lo importan | Providers declarados |
|---|---:|---:|---|
| `lib/ui/widgets/hover_marquee_text.dart` | 134 | 1 | - |

### descargas_yt (2 archivos, 1933 lineas)

| Archivo | Lineas | Tests que lo importan | Providers declarados |
|---|---:|---:|---|
| `lib/core/yt_chunked_download.dart` | 204 | 2 | - |
| `lib/ui/workspaces/yt_workspace.dart` | 1729 | 4 | - |

### descubre (5 archivos, 2784 lineas)

| Archivo | Lineas | Tests que lo importan | Providers declarados |
|---|---:|---:|---|
| `lib/core/discovery_dedup_controller.dart` | 315 | 4 | - |
| `lib/core/folder_router.dart` | 714 | 1 | - |
| `lib/providers/curator_provider.dart` | 641 | 10 | `discoveryDedupProvider`, `curatorProvider` |
| `lib/services/smart_discovery_service.dart` | 531 | 8 | - |
| `lib/ui/curator_inbox_dialog.dart` | 583 | 5 | - |

### dj (14 archivos, 10045 lineas)

| Archivo | Lineas | Tests que lo importan | Providers declarados |
|---|---:|---:|---|
| `lib/core/dj_lyrics.dart` | 68 | 1 | - |
| `lib/providers/dj_ui_provider.dart` | 294 | 6 | `djUiProvider`, `djLyricsProvider` |
| `lib/providers/livedj_provider.dart` | 4651 | 35 | `liveDjBpmCacheProvider`, `liveDjProvider` |
| `lib/ui/workspaces/dj_mode_bar.dart` | 355 | 2 | - |
| `lib/ui/workspaces/livedj_artist_card.dart` | 95 | 0 | - |
| `lib/ui/workspaces/livedj_bpm_badge.dart` | 371 | 1 | - |
| `lib/ui/workspaces/livedj_deck_relevo.dart` | 791 | 5 | - |
| `lib/ui/workspaces/livedj_dj_sheet.dart` | 247 | 2 | - |
| `lib/ui/workspaces/livedj_folder_playlist.dart` | 783 | 1 | - |
| `lib/ui/workspaces/livedj_layout.dart` | 31 | 2 | - |
| `lib/ui/workspaces/livedj_mix_marker.dart` | 32 | 1 | - |
| `lib/ui/workspaces/livedj_sort_button.dart` | 42 | 0 | - |
| `lib/ui/workspaces/livedj_spotify_panel.dart` | 531 | 10 | `liveDjSpotifyModeProvider` |
| `lib/ui/workspaces/livedj_workspace.dart` | 1754 | 15 | `liveDjQueueSearchProvider`, `liveDjPlaylistViewProvider` |

### estaciones (7 archivos, 7790 lineas)

| Archivo | Lineas | Tests que lo importan | Providers declarados |
|---|---:|---:|---|
| `lib/core/automix_genre_session.dart` | 461 | 3 | - |
| `lib/core/genre_stations.dart` | 2878 | 24 | - |
| `lib/core/genre_track_pool.dart` | 58 | 3 | - |
| `lib/providers/session_provider.dart` | 163 | 23 | `vibeProvider` |
| `lib/providers/vibe_hub_provider.dart` | 2568 | 27 | `liveDjClassicFolderViewProvider`, `stationLivePlayingProvider`, `vibeHubProvider` |
| `lib/ui/startup_vibe_dialog.dart` | 462 | 6 | - |
| `lib/ui/vibe_hub_view.dart` | 1200 | 11 | - |

### ffi (6 archivos, 3132 lineas)

| Archivo | Lineas | Tests que lo importan | Providers declarados |
|---|---:|---:|---|
| `lib/src/rust/api/core_dsp.dart` | 545 | 1 | - |
| `lib/src/rust/api/core_metadata.dart` | 14 | 0 | - |
| `lib/src/rust/api/whisper_lrc.dart` | 50 | 0 | - |
| `lib/src/rust/frb_generated.dart` | 2053 | 2 | - |
| `lib/src/rust/frb_generated.io.dart` | 235 | 0 | - |
| `lib/src/rust/frb_generated.web.dart` | 235 | 0 | - |

### fiesta (3 archivos, 1005 lineas)

| Archivo | Lineas | Tests que lo importan | Providers declarados |
|---|---:|---:|---|
| `lib/core/fiesta_dance.dart` | 462 | 2 | - |
| `lib/core/fiesta_dance_store.dart` | 264 | 1 | - |
| `lib/ui/fiesta_review_dialog.dart` | 279 | 1 | - |

### karaoke (2 archivos, 2878 lineas)

| Archivo | Lineas | Tests que lo importan | Providers declarados |
|---|---:|---:|---|
| `lib/services/karaoke_engine.dart` | 609 | 3 | - |
| `lib/ui/workspaces/karaoke_workspace.dart` | 2269 | 1 | - |

### laboratorio (4 archivos, 2936 lineas)

| Archivo | Lineas | Tests que lo importan | Providers declarados |
|---|---:|---:|---|
| `lib/core/lab_quarantine.dart` | 352 | 3 | - |
| `lib/ui/workspaces/lab_lyric_search.dart` | 558 | 2 | - |
| `lib/ui/workspaces/lab_preview_player.dart` | 202 | 1 | - |
| `lib/ui/workspaces/lab_workspace.dart` | 1824 | 1 | - |

### masterizar (10 archivos, 5041 lineas)

| Archivo | Lineas | Tests que lo importan | Providers declarados |
|---|---:|---:|---|
| `lib/core/analysis_window.dart` | 28 | 2 | - |
| `lib/core/bpm_range.dart` | 24 | 1 | - |
| `lib/core/gmx_status.dart` | 200 | 1 | - |
| `lib/core/master_cool.dart` | 184 | 1 | - |
| `lib/core/master_pause.dart` | 39 | 0 | - |
| `lib/core/master_profile.dart` | 51 | 1 | - |
| `lib/core/master_skip.dart` | 399 | 3 | - |
| `lib/providers/dsp_provider.dart` | 515 | 1 | `dspWorkerProvider` |
| `lib/services/master_track.dart` | 816 | 0 | - |
| `lib/ui/workspaces/dsp_workspace.dart` | 2785 | 0 | `aiEngineProvider` |

### mix_con_letra (3 archivos, 6611 lineas)

| Archivo | Lineas | Tests que lo importan | Providers declarados |
|---|---:|---:|---|
| `lib/providers/automix_provider.dart` | 3938 | 9 | `automixLyricApproxProvider`, `automixProvider`, `automixQueueProvider`, `playedTracksProvider`, `trackSortProvider`, `bpmCacheProvider`, `wasapiRecordProvider` |
| `lib/ui/widgets/theater_lyrics_view.dart` | 164 | 1 | - |
| `lib/ui/workspaces/automix_workspace.dart` | 2509 | 2 | - |

### radio (4 archivos, 2020 lineas)

| Archivo | Lineas | Tests que lo importan | Providers declarados |
|---|---:|---:|---|
| `lib/core/gatomix_radio.dart` | 1278 | 10 | - |
| `lib/core/radio_listen.dart` | 236 | 3 | - |
| `lib/core/radio_one_click.dart` | 129 | 3 | - |
| `lib/ui/widgets/radio_track_actions.dart` | 377 | 2 | - |

## 3. Quién lee y escribe la cola, y quién controla el audio

### 3.1 Cola de Dj (`LiveDjState.queue`)
- **Dueño nominal:** `LiveDjNotifier` (`providers/livedj_provider.dart`), con 31 asignaciones `queue:`.
- **Escritores externos:**
  - `providers/vibe_hub_provider.dart`, con 16 llamadas a `liveDjProvider.notifier`: `addAllTracks` (1308, 2095), `dropTracksLive` (2371), `interleaveDiscovery` (2432), `playFolderList` (1705), `toggleRadio` (1329, 2342), `togglePlayPause` (2322) y acceso directo a `dj` en 647, 1030, 1241, 1681, 1803, 1968 y 2216.
  - UI: `livedj_workspace.dart` (`addTrack` 185, `removeTrack` 188, `clearQueue`, `loadPlaylist`, `forceNext`), `livedj_folder_picker.dart` (`playFolderList`), `livedj_folder_playlist.dart`, `livedj_spotify_panel.dart:206`, `widgets/radio_track_actions.dart:194,237`, `vibe_hub_view.dart:476` y `dj_ui_provider.dart:243`.
- **Lectores externos de `.queue`:** `vibe_hub_provider`, `livedj_workspace`, `livedj_spotify_panel`, `livedj_folder_playlist` y `livedj_dj_sheet`.
- **Otras representaciones de la misma cola:**
  - `RadioPlan`/`RadioMemory` en `core/gatomix_radio.dart`;
  - `GenreSession.remainingQueuePaths` por estación (`genre_stations.dart`, `vibe_hub_provider.dart`, 22 usos);
  - listas persistentes (`core/persistent_lists.dart`);
  - `LiveQueueFreeze` en `gatomix_radio.dart:199`.

  Son 4 copias del mismo concepto.

### 3.2 Cola de Mix con Letra (`automixQueueProvider`)
- **Dueño:** `AutomixQueueNotifier` (`automix_provider.dart:3356`).
- **Escritores:** `automix_workspace.dart` (135, 138, 151, 563, 765, 967, 1166, 2025) y **`curator_provider.dart:411`**. Al aceptar en DESCUBRE, la canción entra en la cola de Mix con Letra.

### 3.3 Orden de la cola (4 motores de orden)
- **`buildHarmonicShuffle`** (`core/livedj_order.dart:219`): lo usan `automix_provider:756,1492`, `livedj_provider:1452,4622`, `gatomix_radio:605` y `genre_stations:840`.
- **`stationSmartShuffle`** / **`stationRefillOrder`** (`core/genre_stations.dart:881,1047`): estaciones, relleno de Radio (`vibe_hub_provider:1789`) y carpetas (`folder_sets.dart:118,210`).
- **`buildDifferentRound`** / **`syncRadioPlan`** (`core/gatomix_radio.dart:579,677`): Radio clásica.
- **Backfill** de BPM con reorden propio, duplicado en los dos motores (`_backfillReorder`, ver la sección 4).

### 3.4 Audio
- **2 motores de 2 decks `media_kit`:**
  - `automix_provider.dart:242-243`;
  - `livedj_provider.dart:261-262`.
- La exclusión mutua entre los dos está en `core/audio/playback_owner.dart`, que funciona bien y no importa providers.
- **Players sueltos:** `cue_preview.dart:70` (solo en Windows), `af_caps.dart:55`, `curator_inbox_dialog.dart:156`, `yt_workspace.dart:168,1569`, `lab_preview_player.dart:72` y `repair_dialog.dart:23` (huérfano).
- **SO:** `core/audio/dj_audio_handler.dart` (audio_service, pantalla de bloqueo) y `services/audio_interruption.dart` (llamadas, Bluetooth). Este último importa los dos motores directamente.
- **EQ:** `services/audio_equalizer_service.dart` importa los dos motores para leer `deckPlayers`. Lo hace del lado al revés: el servicio depende de la feature.

## 4. Código duplicado

### 4.1 `automix_provider` frente a `livedj_provider`
Mismos nombres de método. La similitud es la proporción de líneas iguales (`difflib`).

| Similitud | Método | automix | livedj |
|---:|---|---|---|
| 1.00 | persistSession / markOutputDirty / dropInterruptionResume / claimPlaybackForTest / armMixForTest | 349-413, 551 | 680-741, 888 |
| 1.00 | `_whenNoCrossfade`, `_playDecksHeld`, `_planManualMixDurationMs`, `_extractBpm`, `_deckPlaying` | 505-529, 1081, 1519, 1692 | 306-324, 836-865, 1146 |
| 0.88-0.95 | `_backfillBatch`, `parkIdleDecks`, `yieldPlayback`, `_stopAbortedIncoming`, `pauseForInterruption`, `_guardOutput`, `_toggleMixHold`, `_releaseMix`, `resumeAfterInterruption`, `_dropPhase` | 380-548, 1457, 2164, 3109 | 709-885, 1471, 2604, 4395 |
| 0.73-0.80 | `seek`, `_claimPlayback`, `_startPostMixRecovery`, `_stopWhenNoNext`, `_startBackfill`, `_backfillOnTrackChange`, `_trueDuration` | 366, 1415-1517, 1830, 2388, 2524 | 695, 1404-1489, 2094, 2549-2599, 4372 |
| 0.15-0.53 | `_triggerCrossfade`, `_executeMixEngine`, `togglePlayPause`, `_attachListeners`, `_initPersistence`, `_topUpSet`, … | | |

En total son 50 métodos con el mismo nombre: 20 casi copiados y el resto con el mismo papel pero diferente. **El cruce (`_triggerCrossfade`, `_executeMixEngine`) es distinto en cada motor** (similitud de 0,15 a 0,32). Por eso unificarlos SÍ cambiaría el sonido, y no se propone.

### 4.2 Otros duplicados
- **Carpeta de música:** 6 implementaciones independientes, más 1 derivada (sección 7.2).
- **`lib/yt_workspace.dart`** (huérfano, 895 líneas) frente a `lib/ui/workspaces/yt_workspace.dart`: 46 % de similitud, es una versión vieja.
- **`services/lrc_shifter.dart`** (huérfano) duplica `shiftLrcText` / `unshiftLrcText` de `core/lrc_timeline.dart:86,123`.
- **Pedido de permisos de almacenamiento en Android en 3 sitios:** `main.dart:99-106`, `main.dart:318-330` y `lan_sync_workspace.dart:373-376,571-573`.
- **Explorador de carpetas en 4 piezas** (sección 7).

## 5. Acoplamientos peligrosos (los peores primero)

1. **Ciclo de 8 providers y servicios** (SCC del grafo de imports):
   - `livedj_provider` → `automix_provider` (`show bpmCacheProvider`, línea 30) y → `vibe_hub_provider` (línea 51; usos en 1257, 1273, 4010, 4019);
   - `automix_provider` → `vibe_hub_provider` (línea 45; usos en 964, 993, 1004);
   - `vibe_hub_provider` → `livedj_provider`, `dj_ui_provider` y `curator_provider`;
   - `dj_ui_provider` → `livedj_provider` y `vibe_hub_provider`;
   - `curator_provider` → `automix_provider`;
   - `audio_equalizer_service` y `audio_interruption` → los dos motores.

   Consecuencia: un cambio en Radio (`vibe_hub_provider`) compila y corre dentro de los motores de mezcla.
2. **El modo Dj tiene 3 dueños** (`dj_ui_provider.dart`):
   - los listeners de 173-184 convierten `fiestaMode`, `discoveryOn` y `radioOn` en `DjMode`;
   - `setMode` (232-269) apaga y enciende los otros 3 flags.

   **Radio sigue acoplada a DESCUBRE:** `setMode(radio)` llama a `hub.setDiscovery(true)` (línea 259) y el listener de `discoveryOn` (177-180) pone el modo en radio. Es lo mismo que la 3.2.46 describió como causa (1) y se sigue cumpliendo en el código.
3. **`vibe_hub_provider.dart` (2.568 líneas) hace 5 trabajos:** Estaciones (`playStation` 855), Fiesta (`_playFiesta` 1029, `setFiestaMode` 1057, `fiestaReview` 1148), DESCUBRE (`_autoDiscovery` 1318, `_autoStartFromCurator` 1276, `injectAccepted` 2081, `searchActiveGenres` 2102), Carpetas (`playFolderShuffle` 1865, `noteFolderPlayback` 2011) y Reanudar (`resumeActive` 1608, `resumeFiesta` 1713, `resumeAutomixLive` 1694). Arreglar Fiesta toca el archivo de Radio.
4. **DESCUBRE escribe en Mix con Letra:** `curator_provider.dart:411` hace `ref.read(automixQueueProvider.notifier).addTrack(...)`.
5. **Capas invertidas.** El provider o servicio importa UI:
   - `curator_provider.dart:20` → `ui/workspaces/yt_workspace.dart` (`moveFile`);
   - `smart_discovery_service.dart:15` → `yt_workspace.dart` (`mp3KbpsForSource`, `moveFile`, `ytNewPipeChannel`, `ytNewPipeDownload`);
   - `session_provider.dart:8` y `vibe_hub_provider.dart:24` → `ui/mobile/music_picker_screen.dart` (`gatomixMusicRoot`, `musicPickerShowsFile`, `musicPickerTechFolder`);
   - `master_track.dart:16` → `ui/workspaces/livedj_bpm_badge.dart` (`forgetLiveDjBpm`).
6. **Ciclos chicos:**
   - `genre_stations` ↔ `livedj_order` (el orden de mezcla congelado depende del archivo de estaciones);
   - `fiesta_dance_store` ↔ `track_energy`;
   - `karaoke_workspace` ↔ `lan_sync_workspace` (`pickLanIpv4`);
   - `smart_discovery_service` ↔ `yt_workspace`.
7. **Una pantalla importa otra pantalla:**
   - `livedj_workspace.dart:14` importa `automix_workspace.dart` (usa `LibraryTreePanel`);
   - `lab_preview_player.dart:8-9` importa los 2 motores;
   - `dsp_workspace` y `master_track` importan `livedj_bpm_badge`.

### 5.1 Imports entre módulos (feature → feature)
| De (feature) | A (feature) | Imports | Ejemplos |
|---|---|---:|---|
| dj | estaciones | 11 | `providers/livedj_provider.dart -> core/automix_genre_session.dart`; `providers/livedj_provider.dart -> core/genre_track_pool.dart`; `providers/livedj_provider.dart -> providers/vibe_hub_provider.dart` |
| estaciones | descubre | 6 | `providers/vibe_hub_provider.dart -> core/discovery_dedup_controller.dart`; `providers/vibe_hub_provider.dart -> providers/curator_provider.dart`; `providers/vibe_hub_provider.dart -> services/smart_discovery_service.dart` |
| mix_con_letra | estaciones | 6 | `providers/automix_provider.dart -> core/automix_genre_session.dart`; `providers/automix_provider.dart -> core/genre_track_pool.dart`; `providers/automix_provider.dart -> providers/session_provider.dart` |
| descubre | estaciones | 6 | `providers/curator_provider.dart -> core/genre_stations.dart`; `providers/curator_provider.dart -> providers/session_provider.dart`; `core/folder_router.dart -> core/genre_stations.dart` |
| estaciones | radio | 4 | `providers/vibe_hub_provider.dart -> core/gatomix_radio.dart`; `providers/vibe_hub_provider.dart -> core/radio_listen.dart`; `ui/vibe_hub_view.dart -> core/radio_listen.dart` |
| estaciones | dj | 4 | `providers/vibe_hub_provider.dart -> providers/dj_ui_provider.dart`; `providers/vibe_hub_provider.dart -> providers/livedj_provider.dart`; `ui/vibe_hub_view.dart -> providers/livedj_provider.dart` |
| dj | radio | 4 | `providers/livedj_provider.dart -> core/gatomix_radio.dart`; `ui/workspaces/livedj_spotify_panel.dart -> ui/widgets/radio_track_actions.dart`; `ui/workspaces/livedj_folder_playlist.dart -> ui/widgets/radio_track_actions.dart` |
| radio | descubre | 4 | `core/radio_one_click.dart -> core/discovery_dedup_controller.dart`; `ui/widgets/radio_track_actions.dart -> providers/curator_provider.dart`; `ui/widgets/radio_track_actions.dart -> services/smart_discovery_service.dart` |
| karaoke | comparte | 4 | `ui/workspaces/karaoke_workspace.dart -> services/tv_adb_deployment_service.dart`; `ui/workspaces/karaoke_workspace.dart -> services/tv_apk_cache.dart`; `ui/workspaces/karaoke_workspace.dart -> services/tv_sync_server.dart` |
| estaciones | fiesta | 3 | `providers/vibe_hub_provider.dart -> core/fiesta_dance.dart`; `providers/vibe_hub_provider.dart -> core/fiesta_dance_store.dart`; `ui/vibe_hub_view.dart -> ui/fiesta_review_dialog.dart` |
| dj | carpetas | 3 | `providers/livedj_provider.dart -> core/folder_sets.dart`; `ui/workspaces/livedj_workspace.dart -> core/folder_cards.dart`; `ui/workspaces/livedj_workspace.dart -> ui/workspaces/livedj_folder_picker.dart` |
| dj | mix_con_letra | 3 | `providers/livedj_provider.dart -> providers/automix_provider.dart`; `ui/workspaces/livedj_workspace.dart -> ui/workspaces/automix_workspace.dart`; `ui/workspaces/dj_mode_bar.dart -> ui/widgets/theater_lyrics_view.dart` |
| descubre | descargas_yt | 3 | `providers/curator_provider.dart -> ui/workspaces/yt_workspace.dart`; `services/smart_discovery_service.dart -> core/yt_chunked_download.dart`; `services/smart_discovery_service.dart -> ui/workspaces/yt_workspace.dart` |
| carpetas | descubre | 3 | `core/folder_cards.dart -> core/discovery_dedup_controller.dart`; `ui/folder_listen_view.dart -> core/discovery_dedup_controller.dart`; `ui/workspaces/livedj_folder_picker.dart -> core/discovery_dedup_controller.dart` |
| carpetas | estaciones | 3 | `core/folder_sets.dart -> core/genre_stations.dart`; `ui/folder_listen_view.dart -> providers/vibe_hub_provider.dart`; `ui/workspaces/livedj_folder_picker.dart -> providers/vibe_hub_provider.dart` |
| descargas_yt | masterizar | 3 | `ui/workspaces/yt_workspace.dart -> core/master_profile.dart`; `ui/workspaces/yt_workspace.dart -> providers/dsp_provider.dart`; `ui/workspaces/yt_workspace.dart -> services/master_track.dart` |
| dj | descubre | 3 | `ui/workspaces/livedj_folder_playlist.dart -> ui/curator_inbox_dialog.dart`; `ui/workspaces/livedj_workspace.dart -> providers/curator_provider.dart`; `ui/workspaces/livedj_workspace.dart -> ui/curator_inbox_dialog.dart` |
| estaciones | carpetas | 2 | `providers/vibe_hub_provider.dart -> core/folder_sets.dart`; `ui/vibe_hub_view.dart -> ui/folder_listen_view.dart` |
| mix_con_letra | radio | 2 | `providers/automix_provider.dart -> core/gatomix_radio.dart`; `ui/workspaces/automix_workspace.dart -> ui/widgets/radio_track_actions.dart` |
| carpetas | radio | 2 | `core/folder_sets.dart -> core/gatomix_radio.dart`; `ui/folder_listen_view.dart -> core/radio_listen.dart` |
| carpetas | dj | 2 | `ui/workspaces/livedj_folder_picker.dart -> providers/dj_ui_provider.dart`; `ui/workspaces/livedj_folder_picker.dart -> providers/livedj_provider.dart` |
| descargas_yt | descubre | 2 | `ui/workspaces/yt_workspace.dart -> core/folder_router.dart`; `ui/workspaces/yt_workspace.dart -> services/smart_discovery_service.dart` |
| laboratorio | mix_con_letra | 2 | `ui/workspaces/lab_preview_player.dart -> providers/automix_provider.dart`; `ui/workspaces/lab_lyric_search.dart -> providers/automix_provider.dart` |
| masterizar | laboratorio | 2 | `ui/workspaces/dsp_workspace.dart -> core/lab_quarantine.dart`; `services/master_track.dart -> core/lab_quarantine.dart` |
| masterizar | dj | 2 | `ui/workspaces/dsp_workspace.dart -> ui/workspaces/livedj_bpm_badge.dart`; `services/master_track.dart -> ui/workspaces/livedj_bpm_badge.dart` |
| dj | fiesta | 2 | `ui/workspaces/dj_mode_bar.dart -> core/fiesta_dance.dart`; `ui/workspaces/dj_mode_bar.dart -> ui/fiesta_review_dialog.dart` |
| HUERFANO | masterizar | 1 | `yt_workspace.dart -> providers/dsp_provider.dart` |
| mix_con_letra | carpetas | 1 | `providers/automix_provider.dart -> core/folder_sets.dart` |
| descubre | radio | 1 | `providers/curator_provider.dart -> core/radio_one_click.dart` |
| descubre | mix_con_letra | 1 | `providers/curator_provider.dart -> providers/automix_provider.dart` |
| fiesta | estaciones | 1 | `ui/fiesta_review_dialog.dart -> providers/vibe_hub_provider.dart` |
| descargas_yt | karaoke | 1 | `ui/workspaces/yt_workspace.dart -> services/karaoke_engine.dart` |
| laboratorio | dj | 1 | `ui/workspaces/lab_preview_player.dart -> providers/livedj_provider.dart` |
| laboratorio | masterizar | 1 | `ui/workspaces/lab_workspace.dart -> providers/dsp_provider.dart` |
| laboratorio | karaoke | 1 | `ui/workspaces/lab_workspace.dart -> services/karaoke_engine.dart` |
| mix_con_letra | laboratorio | 1 | `ui/workspaces/automix_workspace.dart -> core/lab_quarantine.dart` |
| masterizar | karaoke | 1 | `ui/workspaces/dsp_workspace.dart -> services/karaoke_engine.dart` |
| comparte | karaoke | 1 | `ui/workspaces/lan_sync_workspace.dart -> ui/workspaces/karaoke_workspace.dart` |
| radio | dj | 1 | `ui/widgets/radio_track_actions.dart -> providers/livedj_provider.dart` |

### 5.2 "core" que hoy depende de una feature (debería ser al revés)
| core | importa feature | Archivo |
|---|---|---|
| core/library | masterizar | `core/bpm_backfill_worker.dart` -> `core/analysis_window.dart` |
| core/library | masterizar | `core/bpm_backfill_worker.dart` -> `core/bpm_range.dart` |
| core/mix_engine | masterizar | `core/display_bpm.dart` -> `core/bpm_range.dart` |
| core/mix_engine | radio | `core/livedj_next.dart` -> `core/gatomix_radio.dart` |
| core/mix_engine | estaciones | `core/livedj_order.dart` -> `core/genre_stations.dart` |
| core/queue | estaciones | `core/persistent_lists.dart` -> `core/automix_genre_session.dart` |
| core/queue | estaciones | `core/persistent_lists.dart` -> `core/genre_stations.dart` |
| core/mix_engine | masterizar | `core/stored_grid.dart` -> `core/master_skip.dart` |
| core/jobs | masterizar | `core/thermal_status.dart` -> `core/master_cool.dart` |
| core/library | descubre | `core/track_energy.dart` -> `core/discovery_dedup_controller.dart` |
| core/library | fiesta | `core/track_energy.dart` -> `core/fiesta_dance_store.dart` |
| core/lyrics | karaoke | `providers/nlp_provider.dart` -> `services/karaoke_engine.dart` |
| core/mix_engine | mix_con_letra | `services/audio_equalizer_service.dart` -> `providers/automix_provider.dart` |
| core/mix_engine | dj | `services/audio_equalizer_service.dart` -> `providers/livedj_provider.dart` |
| core/audio_os | mix_con_letra | `services/audio_interruption.dart` -> `providers/automix_provider.dart` |
| core/audio_os | dj | `services/audio_interruption.dart` -> `providers/livedj_provider.dart` |
| core/library | comparte | `ui/mobile/music_picker_screen.dart` -> `core/lan_sync_plan.dart` |

## 6. Código condicionado por plataforma

### 6.1 Dart (`Platform.isX`, `kIsWeb`)
| Archivo | Modulo | Usos | Plataformas | Lineas |
|---|---|---:|---|---|
| `lib/ui/workspaces/automix_workspace.dart` | mix_con_letra | 14 | Android, IOS, Linux, MacOS, Windows | 32, 227, 232, 235, 237, 585, 586, 591, 629, 1270, 1307, 1942 ... |
| `lib/ui/workspaces/yt_workspace.dart` | descargas_yt | 13 | Android, IOS, Linux, MacOS, Windows | 197, 202, 215, 296, 297, 461, 477, 479, 607, 647, 666, 884 ... |
| `lib/services/tv_adb_deployment_service.dart` | comparte | 13 | Linux, MacOS, Windows | 70, 72, 77, 85, 86, 100, 107, 110, 115, 117, 127, 168 ... |
| `lib/ui/workspaces/lab_workspace.dart` | laboratorio | 11 | Android, IOS, Linux, MacOS, Windows | 205, 209, 212, 215, 387, 389, 391, 626, 701, 703, 724 |
| `lib/ui/workspaces/lan_sync_workspace.dart` | comparte | 10 | Android, IOS, Windows | 283, 344, 345, 347, 371, 380, 570, 727, 884, 922 |
| `lib/core/library_guard.dart` | core/library | 8 | Android, IOS, Windows | 68, 73, 74, 78, 126, 133, 149, 156 |
| `lib/ui/workspaces/dsp_workspace.dart` | masterizar | 6 | Android, IOS, Linux, MacOS, Windows | 297, 441, 1209, 1211, 1213, 1336 |
| `lib/services/smart_discovery_service.dart` | descubre | 6 | Android, IOS, Linux, MacOS, Windows | 120, 121, 122, 424, 461, 470 |
| `lib/main.dart` | app | 6 | Android, IOS, MacOS | 99, 110, 289, 319, 322, 463 |
| `lib/core/thermal_status.dart` | core/jobs | 6 | Android, IOS, MacOS, Windows | 13, 14, 15, 16, 21, 36 |
| `lib/core/brand_paths.dart` | core/library | 5 | Android, IOS, Windows | 141, 143, 144, 251, 306 |
| `lib/ui/mobile/music_picker_screen.dart` | core/library | 4 | Android, IOS, MacOS, Windows | 29, 30, 34, 173 |
| `lib/providers/livedj_provider.dart` | dj | 4 | Android, IOS, Windows | 746, 2682, 2684, 2686 |
| `lib/core/hal/platform_strategy.dart` | core/platform | 4 | Android, IOS, MacOS, Windows | 82, 83, 84, 85 |
| `lib/yt_workspace.dart` | HUERFANO | 3 | Linux, MacOS, Windows | 59, 64, 436 |
| `lib/services/audio_interruption.dart` | core/audio_os | 3 | Android, IOS | 187, 212, 423 |
| `lib/providers/automix_provider.dart` | mix_con_letra | 3 | Android, IOS, Windows | 418, 3744, 3757 |
| `lib/ui/workspaces/karaoke_workspace.dart` | karaoke | 2 | Linux, MacOS, Windows | 234, 858 |
| `lib/services/tv_apk_cache.dart` | comparte | 2 | MacOS, Windows | 29, 32 |
| `lib/core/radio_one_click.dart` | radio | 2 | Android, Windows | 23, 27 |
| `lib/core/audio/cue_preview.dart` | core/mix_engine | 2 | Windows | 55, 66 |
| `lib/core/audio/af_caps.dart` | core/mix_engine | 2 | kIsWeb | 88, 93 |
| `lib/ui/workspaces/livedj_workspace.dart` | dj | 1 | Android, IOS | 47 |
| `lib/services/karaoke_engine.dart` | karaoke | 1 | MacOS, Windows | 263 |
| `lib/providers/pipeline_provider.dart` | core/jobs | 1 | Windows | 92 |
| `lib/providers/nlp_provider.dart` | core/lyrics | 1 | MacOS, Windows | 72 |
| `lib/providers/directory_provider.dart` | core/library | 1 | Windows | 57 |
| `lib/djiphone/main.dart` | app | 1 | IOS | 76 |
| `lib/core/safe_media_path.dart` | comparte | 1 | Windows | 31 |
| `lib/core/net/safe_download.dart` | core/net | 1 | Windows | 24 |
| `lib/core/net/artist_info.dart` | core/net | 1 | Windows | 73 |
| `lib/core/master_profile.dart` | masterizar | 1 | Android, IOS | 48 |
| `lib/core/gatomix_store.dart` | core/library | 1 | Windows | 1062 |
| `lib/core/gatomix_radio.dart` | radio | 1 | Windows | 1110 |
| `lib/core/audio_path.dart` | core/library | 1 | IOS, MacOS, Windows | 10 |

Total: 142 lineas con condicional de plataforma en 35 archivos.


**Mezclado con lógica, que es lo que más duele:**
- Pantallas como `automix_workspace` (14), `yt_workspace` (13), `lab_workspace` (11), `lan_sync_workspace` (10) y `dsp_workspace` (6) deciden rutas, permisos y descargas dentro de `build` y de callbacks.
- Motores congelados con plataforma adentro:
  - `livedj_provider.dart:746` (`_guardOutput`, solo Android);
  - `livedj_provider.dart:2681-2690` (`_musicBase`, otra copia de la carpeta de música);
  - `automix_provider.dart:418`, y `3744-3760` (grabación, ruta `GrabacionesDj`);
  - `cue_preview.dart:55,66` (prelistening solo en Windows).

  Moverlos requiere OK de Gabriel, ver ARQUITECTURA §8.
- Ya existe un adaptador: `core/hal/platform_strategy.dart`. Usa `PlatformMixStrategy` con `Windows`, `MacOs`, `Android` e `Iphone`, y la fábrica `MixStrategyFactory` en 80-86. Es el modelo a extender.

### 6.2 Nativo
- **Android:** `android/app/src/main/kotlin/com/gatonegro5/gatomix/MainActivity.kt` (227 líneas), con los canales `gatomix/thermal` (108), `gatomix/newpipe` (144) y `gatomix/newpipe/progress` (131-133). El manifiesto declara `READ/WRITE_EXTERNAL_STORAGE`, `MANAGE_EXTERNAL_STORAGE`, `FOREGROUND_SERVICE_MEDIA_PLAYBACK` y `requestLegacyExternalStorage="true"`. Tiene `compileSdk = 37`; `namespace` y `applicationId` son `com.gatonegro5.gatomix`.
- **iPhone:** `ios/Runner/AppDelegate.swift` (canal `gatomix/thermal`, línea 15) e `Info.plist` (`UIFileSharingEnabled`, `NSLocalNetworkUsageDescription`). Entrada propia en `lib/djiphone/main.dart` y biblioteca en `lib/djiphone/iphone_library.dart` (Documentos/Music).
- **macOS:** `macos/Runner/*.swift` estándar y `PRODUCT_BUNDLE_IDENTIFIER = com.gatonegro5.gatomix`.
- **Windows:** `windows/runner/*.cpp` estándar; el binario es `gatomix.exe` y el instalador se arma con Inno (`windows_setup.iss`).
- **Google TV:** proyecto aparte en `gatomix_tv/`, artefacto `gatomix-tv.apk`.

## 7. El Explorador hoy (archivos y carpetas de música)

### 7.1 Piezas
| Pieza | Archivo | Plataforma | Qué hace |
|---|---|---|---|
| Selector de canciones (panel y pantalla) | `ui/mobile/music_picker_screen.dart` (1.366 líneas) | las 4 (está en `mobile/` pero lo abren las dos pantallas en todas) | Lee carpetas con `dart:io` `listSync`/`Isolate.run` (77-121, 194-299), cubiertas y LRC; vista compacta móvil (512, 726, 789) |
| Árbol de carpetas de escritorio | `ui/workspaces/automix_workspace.dart:201-350` (`LibraryTreePanel`) | escritorio (y Live DJ lo importa) | Raíz por plataforma en 227-245 |
| Estado del explorador | `providers/directory_provider.dart` (2 instancias: `directoryProvider`, `liveDjDirectoryProvider`) | escritorio | `getDirectoryPath()` de `file_selector` (112) |
| Carpetas de la Radio | `ui/workspaces/livedj_folder_picker.dart`, `ui/folder_listen_view.dart`, `core/folder_cards.dart`, `core/folder_sets.dart` | las 4 | Tarjetas, escuchar por carpetas |

Puntos de entrada: `MusicPickerAddButton` → `showMusicPickerPanel` en `automix_workspace.dart:888` y `livedj_workspace.dart:1458`, y `MusicPickerScreen` en `automix_workspace.dart:129` y `livedj_workspace.dart:180`.

### 7.2 La raíz "Music" se calcula en 6 lugares independientes, más 1 derivado
1. `core/library_guard.dart:73-78`
2. `core/brand_paths.dart:141-146`
3. `core/radio_one_click.dart:23-27` (Descargas)
4. `ui/mobile/music_picker_screen.dart:28-37` (`gatomixMusicRoot`, importado por 2 providers y 3 pantallas)
5. `ui/workspaces/automix_workspace.dart:227-245`, más 585-595 para las playlists
6. `providers/livedj_provider.dart:2681-2690` (`_musicBase`, archivo congelado)
7. `providers/session_provider.dart:34-40` (`vibeMusicRoot`): no es una copia independiente, porque deriva de la n.º 4 y le agrega `ReGenial`

En Android, las 6 independientes devuelven el texto fijo `/storage/emulated/0/Music`. No se usa SAF (Storage Access Framework) ni MediaStore: se depende de `MANAGE_EXTERNAL_STORAGE`, el permiso de "acceso a todos los archivos".

### 7.3 Permisos de Android
- Se piden en `main.dart:99-106` (antes de `runApp`), otra vez en `main.dart:318-330` y otra en `lan_sync_workspace.dart:373-376`, más la verificación de 571-573.
- **Posible hallazgo:** `lan_sync_workspace.dart:373` pide `Permission.audio`, que corresponde a `READ_MEDIA_AUDIO` en Android 13+, pero el manifiesto no declara `READ_MEDIA_AUDIO`. En Android 13+ ese pedido se niega solo. **No lo verifiqué en un teléfono**, sale de leer el manifiesto.
- No existe un adaptador de almacenamiento. Por eso el "Explorador de Android" no se puede arreglar sin tocar el código que también corre en Windows.

## 8. Archivos muertos o huérfanos (no se llega a ellos desde ninguna entrada)
| Archivo | Líneas | Tests | Nota |
|---|---:|---:|---|
| `lib/test.dart` | 49 | 0 | `main()` de un servidor de prueba en el puerto 55055 |
| `lib/yt_workspace.dart` | 895 | 0 | copia vieja de `ui/workspaces/yt_workspace.dart` |
| `lib/services/local_cdn_server.dart` | 54 | 0 | `cdnProvider` sin uso |
| `lib/services/lrc_shifter.dart` | 47 | 0 | duplica `core/lrc_timeline.dart` |
| `lib/ui/widgets/repair_dialog.dart` | 230 | 0 | diálogo sin uso |
| `lib/src/rust/frb_generated.web.dart` | 163 | – | generado por FRB (web); **no tocar** |

En Rust no hay módulos sueltos:
- `dif29_harness.rs` entra con `#[path]` en `core_dsp.rs:10599`, con pruebas `dif29_*`/`dif30_*`;
- `phrase_grid.rs` y `dna_dsp.rs` llevan `#[allow(dead_code)]` (`lib.rs`).

Borrar los huérfanos es un pedido aparte, con OK de Gabriel.

## 9. Tests existentes y qué cubren
Son 181 archivos `*_test.dart` en `test/` y 1 en `integration_test/` (`smoke_app_test.dart`). La mayoría son tests por ticket (`<tema>_<version>_test.dart`), no por módulo. La cobertura por módulo se cuenta según lo que importa cada test (un test puede contar en varios):

| Modulo | Tests | Ejemplos |
|---|---:|---|
| HUERFANO | 0 |  |
| app | 7 | `app_version_label_test.dart`, `dup_path_3022_test.dart`, `headless_args_test.dart`, `lab_quarantine_test.dart`, `lan_idle_bass_3121_test.dart`, `ticker_stack_3118_test.dart` ... |
| carpetas | 4 | `fiesta_mode_rotation_3229_test.dart`, `folder_mode_3238_test.dart`, `folder_sets_3229_test.dart`, `vibe_hub_3154_test.dart` |
| comparte | 12 | `difogo_brand_migration_3175_test.dart`, `difogo_store_name_3181_test.dart`, `karaoke_security_and_lrc_3224_test.dart`, `lan_bpm_3117_test.dart`, `lan_desktop_retry_test.dart`, `lan_idle_bass_3121_test.dart` ... |
| core/audio_os | 2 | `android_focus_bt_3196_test.dart`, `playback_exclusive_3128_test.dart` |
| core/diag | 5 | `batch_save_3035_test.dart`, `brand_file_migration_3235_test.dart`, `mix_pause_3030_test.dart`, `playback_exclusive_3128_test.dart`, `radio_ahead_3033_test.dart` |
| core/jobs | 4 | `bpm_fallback_3039_test.dart`, `heavy_gate_3119_test.dart`, `song_watchdog_test.dart`, `yt_lab_3038_test.dart` |
| core/library | 59 | `automix_anr_and_resume_3186_test.dart`, `backfill_order_3114_test.dart`, `batch_save_3035_test.dart`, `bpm_backfill_3142_test.dart`, `bpm_cache_3111_test.dart`, `bpm_display_3143_test.dart` ... |
| core/lyrics | 25 | `anti_splice_3232_test.dart`, `approx80s_real_files_test.dart`, `auto_splice_retry_3233_test.dart`, `brand_file_migration_3235_test.dart`, `lab_lrc_restore_test.dart`, `lab_lyric_preview_test.dart` ... |
| core/mix_engine | 42 | `adaptive_glide_3120_test.dart`, `adaptive_sound_check_test.dart`, `adaptive_warm_3133_test.dart`, `automixdj_cue_window_3222_test.dart`, `bpm_display_3143_test.dart`, `bpm_guard_3114_test.dart` ... |
| core/net | 1 | `radio_cpu_3022_test.dart` |
| core/platform | 0 |  |
| core/queue | 5 | `descubre_3210_test.dart`, `fiesta_mode_rotation_3229_test.dart`, `folder_sets_3229_test.dart`, `persistent_lists_3206_test.dart`, `persistent_lists_ui_3207_test.dart` |
| core/session | 11 | `automix_anr_and_resume_3186_test.dart`, `dup_path_3022_test.dart`, `fiesta_dance_3247_test.dart`, `livedj_state_shuffle_test.dart`, `mode_state_3022_test.dart`, `radio_cpu_3022_test.dart` ... |
| core/theme | 15 | `automixdj_bar_3209_test.dart`, `difogo_accept_new_music_3168_test.dart`, `difogo_clean_mode_3184_test.dart`, `difogo_genre_picker_ux_3169_test.dart`, `difogo_platforms_3155_test.dart`, `difogo_smart_automix_3156_test.dart` ... |
| core/ui_kit | 1 | `hover_marquee_3141_test.dart` |
| descargas_yt | 6 | `anti_splice_3232_test.dart`, `yt_403_resume_3045_test.dart`, `yt_chunked_download_test.dart`, `yt_master_test.dart`, `yt_move_3045_test.dart`, `yt_preview_timeout_3046_test.dart` |
| descubre | 12 | `brand_file_migration_3235_test.dart`, `curator_inbox_3153_test.dart`, `descubre_3210_test.dart`, `descubre_review_3244_test.dart`, `difogo_accept_new_music_3168_test.dart`, `difogo_clean_mode_3184_test.dart` ... |
| dj | 40 | `automixdj_bar_3209_test.dart`, `batch_save_3035_test.dart`, `descubre_3210_test.dart`, `difogo_accept_new_music_3168_test.dart`, `difogo_active_beatmatching_dsp_3171_test.dart`, `difogo_clean_mode_3184_test.dart` ... |
| estaciones | 38 | `automix_anr_and_resume_3186_test.dart`, `automix_genre_sessions_3198_test.dart`, `automixdj_bar_3209_test.dart`, `brand_file_migration_3235_test.dart`, `curator_inbox_3153_test.dart`, `descubre_3210_test.dart` ... |
| ffi | 3 | `dna_order_3204_test.dart`, `energy_backfill_job_3237_test.dart`, `tbpm_preload_3146_test.dart` |
| fiesta | 2 | `fiesta_dance_3247_test.dart`, `fiesta_radio_3248_test.dart` |
| karaoke | 4 | `karaoke_cap_3108_test.dart`, `karaoke_security_and_lrc_3224_test.dart`, `whisper_lyrics_offline_3193_test.dart`, `whisper_model_policy_3243_test.dart` |
| laboratorio | 7 | `lab_grouping_test.dart`, `lab_lyric_dialog_test.dart`, `lab_lyric_preview_test.dart`, `lab_preview_player_test.dart`, `lab_quarantine_test.dart`, `lab_siblings_3036_test.dart` ... |
| masterizar | 9 | `analysis_window_test.dart`, `bpm_range_test.dart`, `gmx_status_test.dart`, `harmonic_shuffle_3022_test.dart`, `heavy_gate_3119_test.dart`, `lyric_approx_test.dart` ... |
| mix_con_letra | 11 | `curator_inbox_3153_test.dart`, `descubre_3210_test.dart`, `difogo_accept_new_music_3168_test.dart`, `difogo_platforms_3155_test.dart`, `dna_wiring_3205_test.dart`, `livedj_rolling_window_3188_test.dart` ... |
| radio | 17 | `descubre_3210_test.dart`, `descubre_review_3244_test.dart`, `difogo_station_left_play_spotify_3172_test.dart`, `discovery_dedup_and_oneclick_3187_test.dart`, `dna_wiring_3205_test.dart`, `fiesta_radio_3248_test.dart` ... |

Tests sin import de lib/ (leen archivos/fuentes o son de assets): 8: `brand_rename_3250_test.dart`, `difogo_branding_3165_test.dart`, `difogo_branding_assets_3159_test.dart`, `difogo_branding_assets_3160_test.dart`, `difogo_installer_3158_test.dart`, `difogo_launcher_icons_3182_test.dart`, `difogo_rebrand_3157_test.dart`, `whisper_opt_3242_test.dart`

- CI (`release.yml:38`) corre `flutter test` completo (todos los tests) y `cargo test` solo al publicar.
- Hoy no hay una carpeta de pruebas por módulo, ni un conjunto de congelamiento separado.
- **Nuevas (este ticket):** `test/freeze/`, con 4 archivos de prueba y un archivo de datos sinteticos fijos (`freeze_fixtures.dart`). Ver ARQUITECTURA §9.

## 10. `.cursor/` hoy
- `rules/contexto.mdc` (`alwaysApply`): remite a `CONTEXTO.md`. Su texto dice "No hay `REGLAS.md` ni otros `.mdc`", y eso ya no es cierto. Queda anotado; no lo edité.
- `rules/metodo-control.mdc` (`alwaysApply`, secciones 1-7).
- No hay reglas por plataforma ni por módulo con `globs`. Este commit agrega las 4 reglas de plataforma (ARQUITECTURA §10).
