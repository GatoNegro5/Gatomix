pub mod api;
pub(crate) mod beat_this_octave;
pub mod bpm_lote;
// 3.2.56: genero CLAP2-XS int8 (programa gatomix_genero_lote). Sin FFI.
pub mod clap2_genre;
pub mod artistas_genero;
pub mod genero_lote;
pub mod scnet_karaoke;
pub(crate) mod bpm_exact;
mod frb_generated;
pub(crate) mod anti_splice;
pub(crate) mod mp3_repair;
#[allow(dead_code)]
pub(crate) mod phrase_grid;
#[allow(dead_code)]
pub(crate) mod dna_dsp;
pub mod spleeter_vad;
pub(crate) mod silencios;
pub(crate) mod silencios_pipeline;
