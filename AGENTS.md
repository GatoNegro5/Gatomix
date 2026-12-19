# AGENTS.md — GatoMix (resumen alineado · 2026-12-17)

**Lee `CONTEXTO.md` y `.cursor/rules/contexto.mdc` primero.** Ellos mandan; este archivo no los sustituye. Responde en español.

## Reglas duras
1. **4 plataformas:** todo cambio cubre Windows, Android (plataforma de control), macOS e iPhone (`lib/djiphone/`). Si una queda fuera, dilo explícito.
2. **Permisos:** lectura, `git --no-pager grep`, auditorías de solo lectura y pruebas filtradas son libres. Editar el repo requiere Plan de 5 líneas + OK (o una `ORDEN GROK` aprobada). `git push`, tags (solo Gabriel; 1 tag por push; nunca mover/borrar), release, FFI/FRB, congelados/Zero-Touch, borrar/renombrar en `ReGenial` y cambios de sistema Windows siempre requieren OK aparte.
3. **Cero borrado colateral:** `Se elimina: NADA` salvo lo autorizado. No tocar `automixProvider`, `liveDjProvider` ni el sonido congelado `v3.2.44` sin OK explícito.
4. **Datos e instalación:** nunca desinstalar la app ni borrar sus datos (se pierde Isar; instalar con `adb install -r`). Nunca borrar ni sobrescribir `.mp3`, `.lrc` ni `_K`. Secretos nunca en chat ni repo.
5. **Audio y arquitectura:** solo 2 decks (`media_kit`); medir en Rust/`symphonia`, nunca 3.er `Player` ni FFmpeg. No incorporar código de repos externos. Letras solo con Whisper local (nunca Internet, LRCLIB ni subtítulos YT). `_K` nunca va a Android ni iPhone.
6. **No fijar valores** (BPM, offsets, LUFS…) por nombre de archivo o título.

## Comandos y ahorro de tokens (primer plano)
- Búsqueda: `git --no-pager grep` (nunca `git grep` sin `--no-pager`).
- Flutter: `flutter test --no-pub --timeout 30s` (máx. 2 archivos; `test/freeze/` intacto; si falla una congelada, revertir) y `dart analyze <solo archivos tocados>`.
- Rust: `cd rust && cargo test --locked --lib <filtro>` (nunca `cargo test --release` sin filtro).
- Tareas largas, lotes o auditorías: **1 script local autónomo** (`.ps1`/`.py`) que produzca 1 reporte final; cero polling.
- Tras **2 intentos fallidos**: parar de parchar, replantear causa raíz o escalar (`ESCALADO CLAUDE` / `PEDIDO GEMINI`).
- **No commitear generados:** `macos/Flutter/GeneratedPluginRegistrant.swift`, `windows/flutter/generated_plugin_registrant.cc`, `windows/flutter/generated_plugin_registrant.h`, `windows/flutter/generated_plugins.cmake`.

## Audio, DSP y modelos
- **Probar con 1 canción real** antes de cualquier lote; las pruebas sintéticas no bastan.
- **Modelos empaquetados (`docs/LICENCIAS_MODELOS.md`):** `CLAP2-XS` (Apache-2.0, conservar aviso), `Beat This! final0 int8` (MIT, árbitro de BPM) y `SCNet int8` (MIT, `_K`).
- **Criterios de aceptación (MP3 final):** true peak ≤ −1 dBTP · sonoridad −14 LUFS ±0.3 tras encode · gapless ≤ 1 ms · bitrate nunca sube (≤160→192, 161–255→256, ≥256→320; 1 encode LAME) · duración decodificando · errores de decodificación no se recodifican (`GMX_REASON=decode_errors=N`) · letra re-sincronizada `TRIM_MS` + `LYR=SYNC`.
- **Corpus real de referencia BPM (±2 BPM, plegado ×2/÷2 a 60–180):** Hello (Lionel Richie) ~62 · Take On Me (a-ha) ~169 · Los Mirlos ~89–92 · The Heat Is On (Glenn Frey) ~148 · Kool & The Gang ~110 · Diana Ross ~108 · Samantha Fox ~105. Generalizar (no ajustar a esta tabla).
- **Ante un fallo:** adoptar método probado de software establecido (Rekordbox, Serato, Mixxx…), revisar licencia y escribir desde cero si no permite copiar.
