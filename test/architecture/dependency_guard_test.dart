// Paso 0 de la migracion (ARQUITECTURA.md §10): guardia de dependencias.
//
// Bloquea dependencias NUEVAS. Parte de la foto de hoy (docs/AUDITORIA_ESTRUCTURA.md
// §5.1 feature -> feature y §5.2 core -> feature) y de las lineas con condicional
// de plataforma fuera de lib/core/platform/ (142 en la auditoria). Las dos cosas SOLO pueden bajar:
// - un import nuevo entre modulos (o de core hacia una feature) falla;
// - si un import de la lista desaparece, la prueba pide borrarlo de la lista
//   (asi la lista nunca queda vieja ni sirve de cupo para otro import);
// - el conteo de plataforma no puede subir; si baja, se actualiza el numero.
//
// Prueba de solo lectura sobre el texto de lib/. No abre la app ni toca audio.
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';

/// Modulo de cada archivo de lib/ hoy (mapa de la auditoria, §2).
/// Archivos nuevos: se infiere por carpeta (`lib/features/<m>/`, `lib/core/<s>/`,
/// `lib/app/`). Un archivo nuevo fuera de esas carpetas debe agregarse aqui.
const Map<String, String> moduloDeArchivo = <String, String>{
  // app
  'core/headless_args.dart': 'app',
  'djiphone/main.dart': 'app',
  'main.dart': 'app',
  'ui/headless_karaoke_page.dart': 'app',
  'ui/headless_master_page.dart': 'app',
  'ui/widgets/app_version_label.dart': 'app',
  'ui/widgets/ticker_stack.dart': 'app',
  // carpetas
  'core/folder_cards.dart': 'carpetas',
  'core/folder_sets.dart': 'carpetas',
  'ui/folder_listen_view.dart': 'carpetas',
  'ui/workspaces/livedj_folder_picker.dart': 'carpetas',
  // comparte
  'core/lan_sync_plan.dart': 'comparte',
  'core/safe_media_path.dart': 'comparte',
  'services/tv_adb_deployment_service.dart': 'comparte',
  'services/tv_apk_cache.dart': 'comparte',
  'services/tv_sync_server.dart': 'comparte',
  'ui/workspaces/lan_sync_workspace.dart': 'comparte',
  // core/audio_os
  'core/audio/dj_audio_handler.dart': 'core/audio_os',
  'core/audio/playback_owner.dart': 'core/audio_os',
  'services/audio_interruption.dart': 'core/audio_os',
  // core/diag
  'core/dj_trace.dart': 'core/diag',
  // core/jobs
  'core/pipeline_controller.dart': 'core/jobs',
  'core/song_watchdog.dart': 'core/jobs',
  'core/thermal_status.dart': 'core/jobs',
  'providers/pipeline_provider.dart': 'core/jobs',
  // core/library
  'core/audio_path.dart': 'core/library',
  'core/beat_this_model_assets.dart': 'core/library',
  'core/bpm_backfill_worker.dart': 'core/library',
  'core/brand_paths.dart': 'core/library',
  'core/gatomix_store.dart': 'core/library',
  'core/id3_names.dart': 'core/library',
  'core/library_guard.dart': 'core/library',
  'core/station_key.dart': 'core/library',
  'core/track_energy.dart': 'core/library',
  'core/track_file_name.dart': 'core/library',
  'core/track_name_clean.dart': 'core/library',
  'models/track_metadata.dart': 'core/library',
  'models/track_metadata.g.dart': 'core/library',
  'providers/db_provider.dart': 'core/library',
  'providers/directory_provider.dart': 'core/library',
  'providers/metadata_provider.dart': 'core/library',
  'services/id3_title_artist.dart': 'core/library',
  'services/track_tags.dart': 'core/library',
  'ui/mobile/music_picker_screen.dart': 'core/library',
  // core/lyrics
  'core/lrc_timeline.dart': 'core/lyrics',
  'core/lyric_ai_align.dart': 'core/lyrics',
  'core/lyric_approx.dart': 'core/lyrics',
  'core/lyric_files.dart': 'core/lyrics',
  'core/lyric_match.dart': 'core/lyrics',
  'core/lyric_timing_check.dart': 'core/lyrics',
  'core/splice_detector.dart': 'core/lyrics',
  'core/splice_retry.dart': 'core/lyrics',
  'core/vocal_bounds.dart': 'core/lyrics',
  'providers/nlp_provider.dart': 'core/lyrics',
  'services/lyric_retry_queue.dart': 'core/lyrics',
  'ui/widgets/approx_lyric_icon.dart': 'core/lyrics',
  // core/mix_engine
  'core/audio/af_caps.dart': 'core/mix_engine',
  'core/audio/cue_preview.dart': 'core/mix_engine',
  'core/audio/mix_pause.dart': 'core/mix_engine',
  'core/audio/phase_lock.dart': 'core/mix_engine',
  'core/audio/tempo_drift.dart': 'core/mix_engine',
  'core/display_bpm.dart': 'core/mix_engine',
  'core/dna_mix.dart': 'core/mix_engine',
  'core/exact_mix.dart': 'core/mix_engine',
  'core/fiesta_set_mix.dart': 'core/mix_engine',
  'core/genre_mix_fx.dart': 'core/mix_engine',
  'core/livedj_next.dart': 'core/mix_engine',
  'core/livedj_order.dart': 'core/mix_engine',
  'core/phrase_grid.dart': 'core/mix_engine',
  'core/post_mix_tempo_recovery.dart': 'core/mix_engine',
  'core/queue_bpm.dart': 'core/mix_engine',
  'core/stored_grid.dart': 'core/mix_engine',
  'providers/equalizer_provider.dart': 'core/mix_engine',
  'providers/mix_formula.dart': 'core/mix_engine',
  'services/adaptive_eq.dart': 'core/mix_engine',
  'services/audio_equalizer_service.dart': 'core/mix_engine',
  // core/net
  'core/net/artist_info.dart': 'core/net',
  'core/net/safe_download.dart': 'core/net',
  // core/platform
  'core/hal/platform_strategy.dart': 'core/platform',
  'djiphone/iphone_library.dart': 'core/platform',
  // core/queue
  'core/persistent_lists.dart': 'core/queue',
  // core/session
  'core/mode_session.dart': 'core/session',
  'core/session_restore.dart': 'core/session',
  'core/session_store.dart': 'core/session',
  // core/theme
  'providers/theme_provider.dart': 'core/theme',
  // core/ui_kit
  'ui/widgets/hover_marquee_text.dart': 'core/ui_kit',
  // descargas_yt
  'core/yt_chunked_download.dart': 'descargas_yt',
  'ui/workspaces/yt_workspace.dart': 'descargas_yt',
  // descubre
  'core/discovery_dedup_controller.dart': 'descubre',
  'core/folder_router.dart': 'descubre',
  'providers/curator_provider.dart': 'descubre',
  'services/smart_discovery_service.dart': 'descubre',
  'ui/curator_inbox_dialog.dart': 'descubre',
  // dj
  'core/dj_lyrics.dart': 'dj',
  'providers/dj_ui_provider.dart': 'dj',
  'providers/livedj_provider.dart': 'dj',
  'ui/workspaces/dj_mode_bar.dart': 'dj',
  'ui/workspaces/livedj_artist_card.dart': 'dj',
  'ui/workspaces/livedj_bpm_badge.dart': 'dj',
  'ui/workspaces/livedj_deck_relevo.dart': 'dj',
  'ui/workspaces/livedj_dj_sheet.dart': 'dj',
  'ui/workspaces/livedj_folder_playlist.dart': 'dj',
  'ui/workspaces/livedj_layout.dart': 'dj',
  'ui/workspaces/livedj_mix_marker.dart': 'dj',
  'ui/workspaces/livedj_sort_button.dart': 'dj',
  'ui/workspaces/livedj_spotify_panel.dart': 'dj',
  'ui/workspaces/livedj_workspace.dart': 'dj',
  // estaciones
  'core/automix_genre_session.dart': 'estaciones',
  'core/genre_stations.dart': 'estaciones',
  'core/genre_track_pool.dart': 'estaciones',
  'providers/session_provider.dart': 'estaciones',
  'providers/vibe_hub_provider.dart': 'estaciones',
  'ui/startup_vibe_dialog.dart': 'estaciones',
  'ui/vibe_hub_android_picker.dart': 'estaciones',
  'ui/vibe_hub_view.dart': 'estaciones',
  // ffi
  'src/rust/api/core_dsp.dart': 'ffi',
  'src/rust/api/core_metadata.dart': 'ffi',
  'src/rust/api/similitud.dart': 'ffi',
  'src/rust/api/whisper_lrc.dart': 'ffi',
  'src/rust/frb_generated.dart': 'ffi',
  'src/rust/frb_generated.io.dart': 'ffi',
  'src/rust/frb_generated.web.dart': 'ffi',
  // fiesta
  'core/fiesta_dance.dart': 'fiesta',
  'core/fiesta_dance_store.dart': 'fiesta',
  'ui/fiesta_review_dialog.dart': 'fiesta',
  // karaoke
  'core/scnet_model_assets.dart': 'karaoke',
  'services/karaoke_engine.dart': 'karaoke',
  'ui/workspaces/karaoke_workspace.dart': 'karaoke',
  // laboratorio
  'core/lab_quarantine.dart': 'laboratorio',
  'ui/workspaces/lab_lyric_search.dart': 'laboratorio',
  'ui/workspaces/lab_preview_player.dart': 'laboratorio',
  'ui/workspaces/lab_workspace.dart': 'laboratorio',
  // masterizar
  'core/analysis_window.dart': 'masterizar',
  'core/bpm_range.dart': 'masterizar',
  'core/gmx_status.dart': 'masterizar',
  'core/master_cool.dart': 'masterizar',
  'core/master_pause.dart': 'masterizar',
  'core/master_profile.dart': 'masterizar',
  'core/master_skip.dart': 'masterizar',
  'providers/dsp_provider.dart': 'masterizar',
  'services/master_track.dart': 'masterizar',
  'ui/workspaces/dsp_workspace.dart': 'masterizar',
  // mix_con_letra
  'providers/automix_provider.dart': 'mix_con_letra',
  'ui/widgets/theater_lyrics_view.dart': 'mix_con_letra',
  'ui/workspaces/automix_workspace.dart': 'mix_con_letra',
  // radio
  'core/gatomix_radio.dart': 'radio',
  'core/radio_listen.dart': 'radio',
  'core/radio_one_click.dart': 'radio',
  'ui/widgets/radio_track_actions.dart': 'radio',
};

/// Imports entre modulos que existen hoy (excepciones heredadas).
/// Formato 'origen.dart -> destino.dart' (relativo a lib/). Solo se borran.
const Set<String> excepcionesHeredadas = <String>{
  // core/audio_os -> dj [core -> feature (§5.2)]
  'services/audio_interruption.dart -> providers/livedj_provider.dart',
  // core/audio_os -> mix_con_letra [core -> feature (§5.2)]
  'services/audio_interruption.dart -> providers/automix_provider.dart',
  // core/jobs -> masterizar [core -> feature (§5.2)]
  'core/thermal_status.dart -> core/master_cool.dart',
  // core/library -> comparte [core -> feature (§5.2)]
  'ui/mobile/music_picker_screen.dart -> core/lan_sync_plan.dart',
  // core/library -> descubre [core -> feature (§5.2)]
  'core/track_energy.dart -> core/discovery_dedup_controller.dart',
  // core/library -> fiesta [core -> feature (§5.2)]
  'core/track_energy.dart -> core/fiesta_dance_store.dart',
  // core/library -> masterizar [core -> feature (§5.2)]
  'core/bpm_backfill_worker.dart -> core/analysis_window.dart',
  'core/bpm_backfill_worker.dart -> core/bpm_range.dart',
  // core/lyrics -> karaoke [core -> feature (§5.2)]
  'providers/nlp_provider.dart -> services/karaoke_engine.dart',
  // core/mix_engine -> dj [core -> feature (§5.2)]
  'services/audio_equalizer_service.dart -> providers/livedj_provider.dart',
  // core/mix_engine -> estaciones [core -> feature (§5.2)]
  'core/livedj_order.dart -> core/genre_stations.dart',
  // core/mix_engine -> masterizar [core -> feature (§5.2)]
  'core/display_bpm.dart -> core/bpm_range.dart',
  'core/stored_grid.dart -> core/master_skip.dart',
  // core/mix_engine -> mix_con_letra [core -> feature (§5.2)]
  'services/audio_equalizer_service.dart -> providers/automix_provider.dart',
  // core/mix_engine -> radio [core -> feature (§5.2)]
  'core/livedj_next.dart -> core/gatomix_radio.dart',
  // core/queue -> estaciones [core -> feature (§5.2)]
  'core/persistent_lists.dart -> core/automix_genre_session.dart',
  'core/persistent_lists.dart -> core/genre_stations.dart',
  // carpetas -> descubre [feature -> feature (§5.1)]
  'core/folder_cards.dart -> core/discovery_dedup_controller.dart',
  'ui/folder_listen_view.dart -> core/discovery_dedup_controller.dart',
  'ui/workspaces/livedj_folder_picker.dart -> core/discovery_dedup_controller.dart',
  // carpetas -> dj [feature -> feature (§5.1)]
  'ui/workspaces/livedj_folder_picker.dart -> providers/dj_ui_provider.dart',
  'ui/workspaces/livedj_folder_picker.dart -> providers/livedj_provider.dart',
  // carpetas -> estaciones [feature -> feature (§5.1)]
  'core/folder_sets.dart -> core/genre_stations.dart',
  'ui/folder_listen_view.dart -> providers/vibe_hub_provider.dart',
  'ui/workspaces/livedj_folder_picker.dart -> providers/vibe_hub_provider.dart',
  // carpetas -> radio [feature -> feature (§5.1)]
  'core/folder_sets.dart -> core/gatomix_radio.dart',
  'ui/folder_listen_view.dart -> core/radio_listen.dart',
  // comparte -> karaoke [feature -> feature (§5.1)]
  'ui/workspaces/lan_sync_workspace.dart -> ui/workspaces/karaoke_workspace.dart',
  // descargas_yt -> descubre [feature -> feature (§5.1)]
  'ui/workspaces/yt_workspace.dart -> core/folder_router.dart',
  'ui/workspaces/yt_workspace.dart -> services/smart_discovery_service.dart',
  // descargas_yt -> karaoke [feature -> feature (§5.1)]
  'ui/workspaces/yt_workspace.dart -> services/karaoke_engine.dart',
  // descargas_yt -> masterizar [feature -> feature (§5.1)]
  'ui/workspaces/yt_workspace.dart -> core/master_profile.dart',
  'ui/workspaces/yt_workspace.dart -> providers/dsp_provider.dart',
  'ui/workspaces/yt_workspace.dart -> services/master_track.dart',
  // descubre -> descargas_yt [feature -> feature (§5.1)]
  'providers/curator_provider.dart -> ui/workspaces/yt_workspace.dart',
  'services/smart_discovery_service.dart -> core/yt_chunked_download.dart',
  'services/smart_discovery_service.dart -> ui/workspaces/yt_workspace.dart',
  // descubre -> estaciones [feature -> feature (§5.1)]
  'core/folder_router.dart -> core/genre_stations.dart',
  'core/folder_router.dart -> providers/session_provider.dart',
  'providers/curator_provider.dart -> core/genre_stations.dart',
  'providers/curator_provider.dart -> providers/session_provider.dart',
  'ui/curator_inbox_dialog.dart -> core/genre_stations.dart',
  'ui/curator_inbox_dialog.dart -> providers/vibe_hub_provider.dart',
  // descubre -> mix_con_letra [feature -> feature (§5.1)]
  'providers/curator_provider.dart -> providers/automix_provider.dart',
  // descubre -> radio [feature -> feature (§5.1)]
  'providers/curator_provider.dart -> core/radio_one_click.dart',
  // dj -> carpetas [feature -> feature (§5.1)]
  'providers/livedj_provider.dart -> core/folder_sets.dart',
  'ui/workspaces/livedj_workspace.dart -> core/folder_cards.dart',
  'ui/workspaces/livedj_workspace.dart -> ui/workspaces/livedj_folder_picker.dart',
  // dj -> descubre [feature -> feature (§5.1)]
  'ui/workspaces/livedj_folder_playlist.dart -> ui/curator_inbox_dialog.dart',
  'ui/workspaces/livedj_workspace.dart -> providers/curator_provider.dart',
  'ui/workspaces/livedj_workspace.dart -> ui/curator_inbox_dialog.dart',
  // dj -> estaciones [feature -> feature (§5.1)]
  'providers/dj_ui_provider.dart -> providers/vibe_hub_provider.dart',
  'providers/livedj_provider.dart -> core/automix_genre_session.dart',
  'providers/livedj_provider.dart -> core/genre_track_pool.dart',
  'providers/livedj_provider.dart -> providers/vibe_hub_provider.dart',
  'ui/workspaces/dj_mode_bar.dart -> providers/vibe_hub_provider.dart',
  'ui/workspaces/livedj_dj_sheet.dart -> providers/vibe_hub_provider.dart',
  'ui/workspaces/livedj_folder_playlist.dart -> ui/vibe_hub_view.dart',
  'ui/workspaces/livedj_spotify_panel.dart -> core/genre_stations.dart',
  'ui/workspaces/livedj_spotify_panel.dart -> providers/vibe_hub_provider.dart',
  'ui/workspaces/livedj_workspace.dart -> providers/vibe_hub_provider.dart',
  'ui/workspaces/livedj_workspace.dart -> ui/vibe_hub_view.dart',
  // dj -> fiesta [feature -> feature (§5.1)]
  'ui/workspaces/dj_mode_bar.dart -> core/fiesta_dance.dart',
  'ui/workspaces/dj_mode_bar.dart -> ui/fiesta_review_dialog.dart',
  // dj -> mix_con_letra [feature -> feature (§5.1)]
  'providers/livedj_provider.dart -> providers/automix_provider.dart',
  'ui/workspaces/dj_mode_bar.dart -> ui/widgets/theater_lyrics_view.dart',
  'ui/workspaces/livedj_workspace.dart -> ui/workspaces/automix_workspace.dart',
  // dj -> radio [feature -> feature (§5.1)]
  'providers/livedj_provider.dart -> core/gatomix_radio.dart',
  'ui/workspaces/livedj_folder_playlist.dart -> ui/widgets/radio_track_actions.dart',
  'ui/workspaces/livedj_spotify_panel.dart -> ui/widgets/radio_track_actions.dart',
  'ui/workspaces/livedj_workspace.dart -> ui/widgets/radio_track_actions.dart',
  // estaciones -> carpetas [feature -> feature (§5.1)]
  'providers/vibe_hub_provider.dart -> core/folder_sets.dart',
  'ui/vibe_hub_view.dart -> ui/folder_listen_view.dart',
  // estaciones -> descubre [feature -> feature (§5.1)]
  'providers/vibe_hub_provider.dart -> core/discovery_dedup_controller.dart',
  'providers/vibe_hub_provider.dart -> providers/curator_provider.dart',
  'providers/vibe_hub_provider.dart -> services/smart_discovery_service.dart',
  'ui/vibe_hub_view.dart -> core/discovery_dedup_controller.dart',
  'ui/vibe_hub_view.dart -> providers/curator_provider.dart',
  'ui/vibe_hub_view.dart -> ui/curator_inbox_dialog.dart',
  // estaciones -> dj [feature -> feature (§5.1)]
  'providers/vibe_hub_provider.dart -> providers/dj_ui_provider.dart',
  'providers/vibe_hub_provider.dart -> providers/livedj_provider.dart',
  'ui/startup_vibe_dialog.dart -> providers/dj_ui_provider.dart',
  'ui/vibe_hub_view.dart -> providers/livedj_provider.dart',
  // estaciones -> fiesta [feature -> feature (§5.1)]
  'providers/vibe_hub_provider.dart -> core/fiesta_dance.dart',
  'providers/vibe_hub_provider.dart -> core/fiesta_dance_store.dart',
  'ui/vibe_hub_view.dart -> ui/fiesta_review_dialog.dart',
  // estaciones -> radio [feature -> feature (§5.1)]
  'providers/vibe_hub_provider.dart -> core/gatomix_radio.dart',
  'providers/vibe_hub_provider.dart -> core/radio_listen.dart',
  'ui/startup_vibe_dialog.dart -> core/radio_listen.dart',
  'ui/vibe_hub_view.dart -> core/radio_listen.dart',
  // fiesta -> estaciones [feature -> feature (§5.1)]
  'ui/fiesta_review_dialog.dart -> providers/vibe_hub_provider.dart',
  // karaoke -> comparte [feature -> feature (§5.1)]
  'ui/workspaces/karaoke_workspace.dart -> services/tv_adb_deployment_service.dart',
  'ui/workspaces/karaoke_workspace.dart -> services/tv_apk_cache.dart',
  'ui/workspaces/karaoke_workspace.dart -> services/tv_sync_server.dart',
  'ui/workspaces/karaoke_workspace.dart -> ui/workspaces/lan_sync_workspace.dart',
  // laboratorio -> dj [feature -> feature (§5.1)]
  'ui/workspaces/lab_preview_player.dart -> providers/livedj_provider.dart',
  // laboratorio -> karaoke [feature -> feature (§5.1)]
  'ui/workspaces/lab_workspace.dart -> services/karaoke_engine.dart',
  // laboratorio -> masterizar [feature -> feature (§5.1)]
  'ui/workspaces/lab_workspace.dart -> providers/dsp_provider.dart',
  // laboratorio -> mix_con_letra [feature -> feature (§5.1)]
  'ui/workspaces/lab_lyric_search.dart -> providers/automix_provider.dart',
  'ui/workspaces/lab_preview_player.dart -> providers/automix_provider.dart',
  // masterizar -> dj [feature -> feature (§5.1)]
  'services/master_track.dart -> ui/workspaces/livedj_bpm_badge.dart',
  'ui/workspaces/dsp_workspace.dart -> ui/workspaces/livedj_bpm_badge.dart',
  // masterizar -> karaoke [feature -> feature (§5.1)]
  'ui/workspaces/dsp_workspace.dart -> services/karaoke_engine.dart',
  // masterizar -> laboratorio [feature -> feature (§5.1)]
  'services/master_track.dart -> core/lab_quarantine.dart',
  'ui/workspaces/dsp_workspace.dart -> core/lab_quarantine.dart',
  // mix_con_letra -> carpetas [feature -> feature (§5.1)]
  'providers/automix_provider.dart -> core/folder_sets.dart',
  // mix_con_letra -> estaciones [feature -> feature (§5.1)]
  'providers/automix_provider.dart -> core/automix_genre_session.dart',
  'providers/automix_provider.dart -> core/genre_track_pool.dart',
  'providers/automix_provider.dart -> providers/session_provider.dart',
  'providers/automix_provider.dart -> providers/vibe_hub_provider.dart',
  'ui/workspaces/automix_workspace.dart -> core/automix_genre_session.dart',
  'ui/workspaces/automix_workspace.dart -> ui/vibe_hub_view.dart',
  // mix_con_letra -> laboratorio [feature -> feature (§5.1)]
  'ui/workspaces/automix_workspace.dart -> core/lab_quarantine.dart',
  // mix_con_letra -> radio [feature -> feature (§5.1)]
  'providers/automix_provider.dart -> core/gatomix_radio.dart',
  'ui/workspaces/automix_workspace.dart -> ui/widgets/radio_track_actions.dart',
  // radio -> descubre [feature -> feature (§5.1)]
  'core/radio_one_click.dart -> core/discovery_dedup_controller.dart',
  'ui/widgets/radio_track_actions.dart -> providers/curator_provider.dart',
  'ui/widgets/radio_track_actions.dart -> services/smart_discovery_service.dart',
  'ui/widgets/radio_track_actions.dart -> ui/curator_inbox_dialog.dart',
  // radio -> dj [feature -> feature (§5.1)]
  'ui/widgets/radio_track_actions.dart -> providers/livedj_provider.dart',
};

/// Lineas con `Platform.isX`, `kIsWeb` o `defaultTargetPlatform` fuera de
/// lib/core/platform/. Auditoria §6.1: 142; 139 tras borrar lib/yt_workspace.dart
/// (paso 1); 128 con la raiz Music unica en core/platform (paso 2); 120 con el
/// Explorador en core/platform (paso 3).
/// Solo puede bajar.
const int maxLineasPlataformaFueraDeCore = 120;

final RegExp _importRe =
    RegExp(r'''^\s*(?:import|export|part)\s+['"]([^'"]+)['"]''', multiLine: true);
final RegExp _plataformaRe =
    RegExp(r'Platform\.is\w+|kIsWeb|defaultTargetPlatform');

List<String> _archivosLib() {
  final out = <String>[];
  for (final e in Directory('lib').listSync(recursive: true)) {
    if (e is File && e.path.endsWith('.dart')) {
      out.add(e.path.replaceAll('\\', '/').substring('lib/'.length));
    }
  }
  out.sort();
  return out;
}

String? moduloDe(String archivo) {
  final m = moduloDeArchivo[archivo];
  if (m != null) return m;
  final p = archivo.split('/');
  if (p.length >= 3 && p[0] == 'features') return p[1];
  if (p.length >= 3 && p[0] == 'core') return 'core/${p[1]}';
  if (p.length >= 2 && p[0] == 'app') return 'app';
  return null;
}

bool _esCore(String modulo) => modulo.startsWith('core/') || modulo == 'ffi';

String _normalizar(String ruta) {
  final out = <String>[];
  for (final s in ruta.split('/')) {
    if (s == '..') {
      if (out.isNotEmpty) out.removeLast();
    } else if (s != '.' && s.isNotEmpty) {
      out.add(s);
    }
  }
  return out.join('/');
}

/// Imports internos de lib/ que cruzan de modulo hacia una feature
/// (feature -> otra feature, core -> feature). app/ puede importar todo;
/// cualquiera puede importar core/ o ffi.
Set<String> importsEntreModulos(List<String> archivos) {
  final out = <String>{};
  for (final a in archivos) {
    final ma = moduloDe(a);
    if (ma == null || ma == 'app') continue;
    final texto = File('lib/$a').readAsStringSync();
    for (final m in _importRe.allMatches(texto)) {
      var t = m.group(1)!;
      if (t.startsWith('package:gatomix/')) {
        t = t.substring('package:gatomix/'.length);
      } else if (t.contains(':')) {
        continue;
      } else {
        final dir = a.contains('/') ? a.substring(0, a.lastIndexOf('/')) : '';
        t = _normalizar(dir.isEmpty ? t : '$dir/$t');
      }
      final mb = moduloDe(t);
      if (mb == null || mb == ma || _esCore(mb)) continue;
      out.add('$a -> $t');
    }
  }
  return out;
}

int lineasPlataformaFueraDeCore(List<String> archivos) {
  var n = 0;
  for (final a in archivos) {
    if (a.startsWith('core/platform/')) continue;
    for (final linea in File('lib/$a').readAsLinesSync()) {
      if (_plataformaRe.hasMatch(linea)) n++;
    }
  }
  return n;
}

void main() {
  final archivos = _archivosLib();

  test('todo archivo de lib/ tiene modulo (mapa o carpeta de la estructura)', () {
    final sinModulo = archivos.where((a) => moduloDe(a) == null).toList();
    expect(sinModulo, isEmpty,
        reason: 'Archivo nuevo fuera de la estructura. Crealo en lib/features/<modulo>/ '
            'o lib/core/<servicio>/ (ARQUITECTURA.md §2), o agregalo a moduloDeArchivo '
            'con su modulo: $sinModulo');
  });

  test('ningun import NUEVO entre modulos ni de core hacia una feature', () {
    final hoy = importsEntreModulos(archivos);
    final nuevos = hoy.difference(excepcionesHeredadas).toList()..sort();
    expect(nuevos, isEmpty,
        reason: 'Dependencia nueva prohibida (ARQUITECTURA.md §3). Una feature no '
            'importa otra; core no importa features. Usa una interfaz de core/: $nuevos');
  });

  test('la lista de excepciones solo baja: borra las que ya no existen', () {
    final hoy = importsEntreModulos(archivos);
    final resueltas = excepcionesHeredadas.difference(hoy).toList()..sort();
    expect(resueltas, isEmpty,
        reason: 'Estos imports ya no existen. Borralos de excepcionesHeredadas '
            '(la lista solo puede bajar): $resueltas');
  });

  test('condicionales de plataforma fuera de lib/core/platform/ solo bajan', () {
    final n = lineasPlataformaFueraDeCore(archivos);
    expect(n, lessThanOrEqualTo(maxLineasPlataformaFueraDeCore),
        reason: 'Condicional de plataforma nuevo fuera de lib/core/platform/. '
            'Va en un adaptador de core/platform (ARQUITECTURA.md §4).');
    expect(n, maxLineasPlataformaFueraDeCore,
        reason: 'Bajaron a $n. Actualiza maxLineasPlataformaFueraDeCore a $n '
            '(solo puede bajar).');
  });

  test('las excepciones heredadas son las de la auditoria (§5.1 + §5.2)', () {
    final coreAFeature = excepcionesHeredadas
        .where((e) => _esCore(moduloDe(e.split(' -> ').first) ?? ''))
        .length;
    expect(coreAFeature, lessThanOrEqualTo(17));
    expect(excepcionesHeredadas.length, lessThanOrEqualTo(120));
  });
}
