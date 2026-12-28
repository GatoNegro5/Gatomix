# Licencias de modelos empaquetados

GatoMix lleva modelos de terceros dentro de `assets/models/`. Ninguno se descarga en tiempo de ejecucion.

| Carpeta | Modelo | Licencia | Uso |
|---|---|---|---|
| `assets/models/clap2/` | CLAP2-XS (`laion/clap2-xs-audioxl-s1B`), exportado a ONNX int8 | Pesos: Apache-2.0. Codigo de referencia open_clip: MIT | Vectores de sonido para "Estacion desde esta cancion" (Radio) y genero |
| `assets/models/beat_this/` | Beat This! final0 int8 | MIT | Arbitro de BPM |
| `assets/models/scnet/` | SCNet estandar int8 | MIT | Separacion de voz para karaoke `_K` |
| `assets/models/spleeter/` | Spleeter 2-stems `vocals.onnx` | MIT | Detector offline de voz (anadido en v3.2.83) |
| `desktop_models/` (fuera de git) | Whisper `ggml-large-v3-turbo-q8_0.bin` | MIT | Letras offline en escritorio (anadido en v3.2.85); lo empaqueta el instalador, no es asset de Flutter |

## Aviso Apache-2.0 (CLAP2-XS)

Pesos de CLAP2-XS: (c) sus autores, publicados en `laion/clap2-xs-audioxl-s1B`.

Licenciado bajo la Licencia Apache, Version 2.0 (la "Licencia"); no se puede usar este archivo salvo conforme a la Licencia. Copia en http://www.apache.org/licenses/LICENSE-2.0

Salvo que la ley lo exija o se acuerde por escrito, el software distribuido bajo la Licencia se distribuye "TAL CUAL", SIN GARANTIAS NI CONDICIONES DE NINGUN TIPO, expresas o implicitas. Ver la Licencia para los permisos y limitaciones concretos.

Modificaciones de GatoMix: exportacion a ONNX y cuantizacion int8 (`clap2_xs_int8.onnx`). La cabecita de genero (`clap2_genre_head.json`) y la proyeccion LDA (`similitud_lda.json`, version `lda-v1-20261204`) son propias, entrenadas con los vectores del catalogo de Gabriel.
