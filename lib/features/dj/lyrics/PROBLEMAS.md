# PROBLEMAS: letras proactivas (DIF-92)

Modulo: `lib/features/dj/lyrics/` (cableado y ajuste) + `lib/core/lyrics/lyrics_prefetch_worker.dart` y `lyrics_program_runner.dart` (logica). Cada problema se arregla solo aqui.

| Fecha | Problema | Causa | Arreglo | Prueba | Plataformas | Estado |
|---|---|---|---|---|---|---|
| 2026-12-10 | DIF-92 (Gabriel, item 8b): la letra solo existia si se generaba a mano, y una cancion sin letra sonaba sin ella | No habia trabajo en segundo plano que preparara las de la cola | Trabajador unico (candado + latido cada 60 s + estado propio) que lanza el programa oficial con `--baja` para las que siguen en la cola; ajuste `proactiveLyrics` apagado por defecto | `test/features/dj/lyrics/proactive_lyrics_test.dart` (27) + 1 cancion real medida (700,8 s para 263,6 s de audio) | Windows y macOS generan; Android e iPhone NO (mismo dato: ~11 min en laptop; en telefono mucho mas) y solo reciben | Hecho en la laptop; macOS no tiene el programa instalado: no hace nada |
| 2026-12-10 | DIF-92 PENDIENTE: la letra generada no llega al telefono por Sync LAN | `lanCompanions` (core/lan_sync_plan.dart) solo toma los hermanos `.lrc` que estan JUNTO al mp3; el trabajador escribe en el espejo (`libraryLrcMirror`) porque la biblioteca es de solo lectura | Falta que el envio LAN (lan_sync_workspace.dart, modulo comparte) tambien envie `libraryLrcMirror(mp3)` con el nombre `<base>.lrc` y la carpeta relativa del mp3 | (sin prueba aun) | Windows -> Android / iPhone | PENDIENTE: pedido aparte, necesita OK de Gabriel |
