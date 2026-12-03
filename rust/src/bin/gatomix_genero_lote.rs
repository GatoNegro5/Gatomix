//! 3.2.56 (Genero Paso 1, Gabriel t504u/t505u): programa unico de genero.
//! Toda la logica vive en `rust_lib_gatomix_player::genero_lote` (motor
//! `clap2_genre`). Por defecto solo lectura. Ver `gatomix_genero_lote --help`.

fn main() {
    let code = rust_lib_gatomix_player::genero_lote::run(std::env::args().skip(1).collect());
    std::process::exit(code);
}
