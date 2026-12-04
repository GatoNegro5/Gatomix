//! Similitud C5 (Gabriel pt569u, 2026-12-04): vectores de sonido CLAP2-XS de
//! una cancion para "Estacion desde esta cancion" (Radio) y para el
//! trabajador del telefono (C8). Reusa `crate::clap2_genre` sin tocarlo.
//!
//! Devuelve los embeddings L2 de cada recorte y su RMS; Dart junta
//! (`simTrackVector`: media de los recortes por encima de -45 dB y L2), asi la
//! regla vive en un solo lugar. 13 recortes (POS + POS8) por defecto, 5 (POS)
//! en modo rapido. El modelo se carga una vez y queda en memoria.
use crate::clap2_genre::{self, Clap2Genre, EMB_DIM, POS, POS8};
use std::path::{Path, PathBuf};
use std::sync::Mutex;

/// Recortes de una cancion: `emb` plano (recortes x 320) y `rms_db` por
/// recorte, en el orden de `posiciones`.
pub struct SimClips {
    pub posiciones: Vec<f64>,
    pub rms_db: Vec<f32>,
    pub emb: Vec<f32>,
    pub dim: u32,
}

/// Posiciones relativas para 13 (por defecto) o 5 recortes (rapido).
pub fn clap2_posiciones(recortes: u32) -> Result<Vec<f64>, String> {
    match recortes {
        13 => Ok(clap2_genre::posiciones_union(&[&POS, &POS8])),
        5 => Ok(POS.to_vec()),
        n => Err(format!("recortes {n} no soportado (13 o 5)")),
    }
}

static MOTOR: Mutex<Option<(PathBuf, Clap2Genre)>> = Mutex::new(None);

/// Embeddings de los recortes de `path`. `model_dir` vacio = GMX_CLAP2_DIR o
/// `assets/models/clap2` junto al ejecutable.
pub fn clap2_embed_track(path: String, recortes: u32, model_dir: String) -> Result<SimClips, String> {
    let pos = clap2_posiciones(recortes)?;
    let explicit = (!model_dir.is_empty()).then(|| PathBuf::from(&model_dir));
    let dir = clap2_genre::find_model_dir(explicit.as_deref()).ok_or("modelo CLAP2 no disponible")?;
    let (mono, rate) = clap2_genre::decode_mono(Path::new(&path))?;
    let mut guard = MOTOR.lock().map_err(|_| "motor CLAP2 bloqueado".to_string())?;
    if guard.as_ref().map(|(d, _)| d != &dir).unwrap_or(true) {
        *guard = Some((dir.clone(), Clap2Genre::load(&dir)?));
    }
    let (_, m) = guard.as_ref().ok_or("motor CLAP2 sin cargar")?;
    let clips = m.embed_clips(&mono, rate, &pos)?;
    let mut emb = Vec::with_capacity(clips.len() * EMB_DIM);
    let mut rms_db = Vec::with_capacity(clips.len());
    for c in &clips {
        if c.emb.len() != EMB_DIM {
            return Err(format!("embedding de {} (se esperaba {EMB_DIM})", c.emb.len()));
        }
        emb.extend_from_slice(&c.emb);
        rms_db.push(c.rms_db);
    }
    Ok(SimClips { posiciones: pos, rms_db, emb, dim: EMB_DIM as u32 })
}

#[cfg(test)]
mod tests {
    use super::*;

    fn media(c: &SimClips, rms_min: f32) -> Vec<f32> {
        let d = c.dim as usize;
        let keep: Vec<usize> = (0..c.rms_db.len()).filter(|&i| c.rms_db[i] > rms_min).collect();
        let idx: Vec<usize> = if keep.is_empty() { (0..c.rms_db.len()).collect() } else { keep };
        let mut v = vec![0f64; d];
        for i in &idx {
            for j in 0..d {
                v[j] += c.emb[i * d + j] as f64;
            }
        }
        let n = v.iter().map(|x| x * x).sum::<f64>().sqrt().max(1e-12);
        v.iter().map(|x| (x / n) as f32).collect()
    }

    #[test]
    fn clap2_embed_posiciones_13_y_5() {
        let p13 = clap2_posiciones(13).unwrap();
        assert_eq!(p13.len(), 13);
        assert!(p13.windows(2).all(|w| w[0] < w[1]));
        assert_eq!(clap2_posiciones(5).unwrap(), POS.to_vec());
        assert!(clap2_posiciones(7).is_err());
    }

    #[test]
    fn clap2_embed_sin_modelo_o_sin_archivo_da_error() {
        let r = clap2_embed_track("no_existe.mp3".into(), 13, "carpeta_que_no_existe".into());
        assert!(r.is_err());
    }

    /// Con GMX_SIM_REF = archivo "ruta absoluta del mp3\nvector 320 floats" (del
    /// paquete gatomix_similitud_v1): el vector del motor coincide (cos >= 0.999).
    #[test]
    fn clap2_embed_coincide_con_el_paquete_si_hay_referencia() {
        let Some(refp) = std::env::var_os("GMX_SIM_REF") else {
            eprintln!("clap2_embed: sin GMX_SIM_REF, prueba omitida");
            return;
        };
        let txt = std::fs::read_to_string(refp).expect("ref");
        let mut it = txt.lines();
        let mp3 = it.next().expect("ruta").trim().to_string();
        let want: Vec<f32> = it.next().expect("vector").split_whitespace().map(|x| x.parse().unwrap()).collect();
        assert_eq!(want.len(), EMB_DIM);
        let c = clap2_embed_track(mp3, 13, String::new()).expect("embed");
        assert_eq!(c.rms_db.len(), 13);
        assert_eq!(c.emb.len(), 13 * EMB_DIM);
        let got = media(&c, -45.0);
        let cos: f32 = got.iter().zip(&want).map(|(a, b)| a * b).sum();
        eprintln!("clap2_embed: cos = {cos:.6}");
        assert!(cos >= 0.999, "cos {cos}");
    }
}
