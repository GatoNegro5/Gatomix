//! 3.2.55 (BPM lote, Gabriel t487u): programa unico de BPM.
//! Toda la logica vive en `rust_lib_gatomix_player::bpm_lote` (mismo motor que
//! la app). Por defecto solo lectura. Ver `gatomix_bpm_lote --help`.

fn main() {
    let code = rust_lib_gatomix_player::bpm_lote::run(std::env::args().skip(1).collect());
    std::process::exit(code);
}
