//! 3.2.55 (BPM Paso 1, Gabriel t483u): arbitro de octava con Beat This!
//! (CPJKU, codigo y pesos MIT; crate `beat-this` MIT sobre `rten`, MIT/Apache).
//!
//! Regla hibrida: el motor de GatoMix mide el BPM con decimales y la rejilla;
//! Beat This! (final0 int8) da una referencia sobre 30 s de audio. De lo
//! medido x1/2, x1 y x2 gana el mas cercano (escala log) a la referencia; si
//! queda a <= 4 % se conserva ese valor (decimales de GatoMix). Si ninguno
//! calza, manda el valor de Beat This!. Sin modelo en disco (o si falla) no hay
//! referencia y queda lo medido, sin panico.
//!
//! Modelos (dos archivos en la misma carpeta):
//!   `beat_this_final0_int8.onnx` (entrada "spectrogram", salidas "beat"/"downbeat")
//!   `beat_this_mel.onnx` (entrada "audio_pcm")
//! Busqueda: `GMX_BEAT_THIS_DIR`, luego junto al ejecutable (`models/beat_this`,
//! `models`, la carpeta del ejecutable) y luego los assets de Flutter
//! (`data/flutter_assets/assets/models/beat_this` en Windows,
//! `../Frameworks/App.framework/Resources/flutter_assets/assets/models/beat_this`
//! en macOS, `Frameworks/App.framework/flutter_assets/...` en el bundle de
//! iPhone). 3.2.55 (Paso 2): en Android/iPhone Dart extrae los 2 archivos a
//! soporte/models/beat_this y fija `GMX_BEAT_THIS_DIR`
//! (`lib/core/beat_this_model_assets.dart`); "sin modelo" no se recuerda.

use std::path::{Path, PathBuf};
use std::sync::{Mutex, OnceLock};

use beat_this::{BeatThis, RtenRuntime, Runtime};

pub(crate) const ENV_MODEL_DIR: &str = "GMX_BEAT_THIS_DIR";
pub(crate) const BEAT_MODEL_FILE: &str = "beat_this_final0_int8.onnx";
pub(crate) const MEL_MODEL_FILE: &str = "beat_this_mel.onnx";
/// Ventana de audio que se le pasa a Beat This! (segundos).
pub(crate) const WINDOW_SECS: u32 = 30;
/// Tolerancia para conservar la octava medida (4 %).
const OCTAVE_TOL: f64 = 0.04;
const REF_LO: f64 = 40.0;
const REF_HI: f64 = 250.0;

type Tracker = BeatThis<<RtenRuntime as Runtime>::Model>;

static TRACKER: OnceLock<Mutex<Tracker>> = OnceLock::new();
/// Carpeta cuyo modelo ya fallo al cargar (no se reintenta en cada cancion).
static FAILED_DIR: Mutex<Option<PathBuf>> = Mutex::new(None);

/// Elige la octava: x1/2, x1 o x2 de `measured` mas cercana a `reference`.
pub(crate) fn choose_octave(measured: f64, reference: Option<f64>) -> f64 {
    if !(measured.is_finite() && measured > 0.0) {
        return measured;
    }
    let r = match reference {
        Some(r) if r.is_finite() && (REF_LO..=REF_HI).contains(&r) => r,
        _ => return measured,
    };
    let best = [0.5, 1.0, 2.0]
        .iter()
        .map(|f| measured * f)
        .filter(|c| (REF_LO..=REF_HI).contains(c))
        .min_by(|a, b| {
            let da = (a / r).ln().abs();
            let db = (b / r).ln().abs();
            da.partial_cmp(&db).unwrap_or(std::cmp::Ordering::Equal)
        });
    match best {
        Some(c) if (c / r).ln().abs() <= (1.0 + OCTAVE_TOL).ln() => c,
        _ => r,
    }
}

/// BPM de los golpes: media de los intervalos a +-8 % de la mediana
/// (si no queda ninguno, la mediana). Menos de 4 golpes: None.
pub(crate) fn bpm_from_beats(beats: &[f32]) -> Option<f64> {
    if beats.len() < 4 {
        return None;
    }
    let mut ibis: Vec<f64> = beats
        .windows(2)
        .map(|w| (w[1] - w[0]) as f64)
        .filter(|&d| d > 0.1 && d < 3.0)
        .collect();
    if ibis.len() < 3 {
        return None;
    }
    ibis.sort_by(|a, b| a.partial_cmp(b).unwrap_or(std::cmp::Ordering::Equal));
    let med = ibis[ibis.len() / 2];
    let close: Vec<f64> = ibis.iter().copied().filter(|d| ((d - med) / med).abs() <= 0.08).collect();
    let ibi = if close.is_empty() { med } else { close.iter().sum::<f64>() / close.len() as f64 };
    let bpm = 60.0 / ibi;
    bpm.is_finite().then_some(bpm)
}

/// Primera carpeta de la lista que tiene los dos modelos.
pub(crate) fn find_model_dir_in(candidates: &[PathBuf]) -> Option<PathBuf> {
    candidates
        .iter()
        .find(|d| d.join(BEAT_MODEL_FILE).is_file() && d.join(MEL_MODEL_FILE).is_file())
        .cloned()
}

fn candidate_dirs() -> Vec<PathBuf> {
    candidate_dirs_for(
        std::env::var_os(ENV_MODEL_DIR),
        std::env::current_exe().ok().and_then(|p| p.parent().map(Path::to_path_buf)),
    )
}

/// Carpetas donde buscar, en orden: la extraida (Android/iPhone, por
/// `GMX_BEAT_THIS_DIR`), junto al ejecutable y los assets de Flutter de cada
/// escritorio y del bundle de iPhone.
pub(crate) fn candidate_dirs_for(env_dir: Option<std::ffi::OsString>, exe_dir: Option<PathBuf>) -> Vec<PathBuf> {
    let mut out = Vec::new();
    if let Some(d) = env_dir.filter(|d| !d.is_empty()) {
        out.push(PathBuf::from(d));
    }
    if let Some(exe_dir) = exe_dir {
        let assets = |p: PathBuf| p.join("flutter_assets").join("assets").join("models").join("beat_this");
        out.push(exe_dir.join("models").join("beat_this"));
        out.push(exe_dir.join("models"));
        out.push(exe_dir.clone());
        // Windows y Linux: <exe>/data/flutter_assets
        out.push(assets(exe_dir.join("data")));
        // macOS: GatoMix.app/Contents/MacOS/<exe> -> ../Frameworks/App.framework/Resources
        out.push(assets(exe_dir.join("..").join("Frameworks").join("App.framework").join("Resources")));
        // iPhone: Runner.app/<exe> -> Frameworks/App.framework/flutter_assets
        out.push(assets(exe_dir.join("Frameworks").join("App.framework")));
    }
    out
}

pub(crate) fn load_from(dir: &Path) -> Result<Tracker, String> {
    BeatThis::new(&RtenRuntime, &dir.join(MEL_MODEL_FILE), &dir.join(BEAT_MODEL_FILE)).map_err(|e| e.to_string())
}

/// Carga el modelo de la primera carpeta completa. Sin modelo devuelve None
/// SIN recordarlo: en Android/iPhone la extraccion corre en segundo plano y el
/// modelo aparece despues. Un modelo que falla al cargar se anota y no se
/// reintenta en esa carpeta.
fn try_load(candidates: &[PathBuf]) -> Option<Tracker> {
    let dir = find_model_dir_in(candidates)?;
    if FAILED_DIR.lock().ok()?.as_deref() == Some(dir.as_path()) {
        return None;
    }
    match load_from(&dir) {
        Ok(t) => Some(t),
        Err(e) => {
            eprintln!("BEAT_THIS sin modelo util en {}: {e}", dir.display());
            if let Ok(mut f) = FAILED_DIR.lock() {
                *f = Some(dir);
            }
            None
        }
    }
}

fn tracker() -> Option<&'static Mutex<Tracker>> {
    if let Some(t) = TRACKER.get() {
        return Some(t);
    }
    let t = try_load(&candidate_dirs())?;
    let _ = TRACKER.set(Mutex::new(t));
    TRACKER.get()
}

/// Hay modelo cargable (evita decodificar audio si no lo hay).
pub(crate) fn available() -> bool {
    tracker().is_some()
}

/// BPM de referencia de Beat This! sobre `mono` (cualquier frecuencia; el crate
/// remuestrea a 22,05 kHz). None sin modelo, con error o con pocos golpes.
pub(crate) fn reference_bpm(mono: &[f32], rate: u32) -> Option<f64> {
    if mono.is_empty() || rate == 0 {
        return None;
    }
    let t = tracker()?;
    let mut guard = t.lock().ok()?;
    match guard.analyze_audio(mono, rate) {
        Ok(a) => bpm_from_beats(&a.beats),
        Err(e) => {
            eprintln!("BEAT_THIS fallo: {e}");
            None
        }
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    fn tmp_dir(tag: &str) -> PathBuf {
        let d = std::env::temp_dir().join(format!("gmx_bto_{tag}_{}", std::process::id()));
        let _ = std::fs::remove_dir_all(&d);
        std::fs::create_dir_all(&d).unwrap();
        d
    }

    #[test]
    fn bto_3255_octava_doble_y_mitad_se_corrigen() {
        // Medido 60 (mitad) y Beat This! 121 -> la octava x2 de lo medido.
        assert!((choose_octave(60.0, Some(121.0)) - 120.0).abs() < 1e-9);
        // Medido 181 (doble) y Beat This! 92 -> 90,5 (x1/2 de lo medido).
        assert!((choose_octave(181.0, Some(92.0)) - 90.5).abs() < 1e-9);
        // Medido 184 y Beat This! 92 -> 92.
        assert!((choose_octave(184.0, Some(92.0)) - 92.0).abs() < 1e-9);
    }

    #[test]
    fn bto_3255_misma_octava_conserva_los_decimales_medidos() {
        assert!((choose_octave(120.37, Some(119.2)) - 120.37).abs() < 1e-9);
        assert!((choose_octave(96.04, Some(95.1)) - 96.04).abs() < 1e-9);
    }

    #[test]
    fn bto_3255_sin_octava_que_calce_manda_beat_this() {
        // 100 vs 133: ni x1/2, x1 ni x2 calzan (4 %) -> el valor de Beat This!.
        assert!((choose_octave(100.0, Some(133.0)) - 133.0).abs() < 1e-9);
    }

    #[test]
    fn bto_3255_sin_referencia_o_referencia_absurda_queda_lo_medido() {
        for r in [None, Some(f64::NAN), Some(0.0), Some(1.0), Some(999.0), Some(f64::INFINITY)] {
            assert!((choose_octave(120.0, r) - 120.0).abs() < 1e-9, "ref {r:?}");
        }
        // Medido invalido: se devuelve tal cual (el llamador ya lo trata).
        assert_eq!(choose_octave(0.0, Some(120.0)), 0.0);
    }

    #[test]
    fn bto_3255_bpm_de_golpes_media_robusta() {
        let mut beats: Vec<f32> = (0..40).map(|i| i as f32 * 0.5).collect();
        beats.insert(10, 4.75); // golpe falso entre dos reales
        let b = bpm_from_beats(&beats).unwrap();
        assert!((b - 120.0).abs() < 0.5, "bpm {b}");
        assert_eq!(bpm_from_beats(&[0.0, 0.5, 1.0]), None);
        assert_eq!(bpm_from_beats(&[]), None);
    }

    #[test]
    fn bto_3255_sin_modelo_en_disco_cae_limpio() {
        let vacio = tmp_dir("vacio");
        let solo_beat = tmp_dir("solo_beat");
        std::fs::write(solo_beat.join(BEAT_MODEL_FILE), b"x").unwrap();
        assert!(find_model_dir_in(&[vacio.clone(), solo_beat.clone(), vacio.join("no_existe")]).is_none());
        // Sin GMX_BEAT_THIS_DIR ni modelo junto al ejecutable de pruebas:
        // no hay referencia y no hay panico.
        if std::env::var_os(ENV_MODEL_DIR).is_none() {
            assert!(reference_bpm(&vec![0.0f32; 44_100], 44_100).is_none());
        }
        let _ = std::fs::remove_dir_all(&vacio);
        let _ = std::fs::remove_dir_all(&solo_beat);
    }

    #[test]
    fn bto_3255_modelo_encontrado_y_modelo_corrupto_no_revienta() {
        let d = tmp_dir("corrupto");
        std::fs::write(d.join(BEAT_MODEL_FILE), b"no es onnx").unwrap();
        std::fs::write(d.join(MEL_MODEL_FILE), b"tampoco").unwrap();
        let found = find_model_dir_in(&[d.join("no_existe"), d.clone()]);
        assert_eq!(found.as_deref(), Some(d.as_path()));
        assert!(load_from(&d).is_err());
        let _ = std::fs::remove_dir_all(&d);
    }

    /// 3.2.55 (Paso 2): rutas de las 4 plataformas junto al ejecutable.
    #[test]
    fn bto_paso2_rutas_de_las_4_plataformas() {
        let exe = PathBuf::from("app_dir");
        let dirs = candidate_dirs_for(Some(std::ffi::OsString::from("extraida")), Some(exe.clone()));
        assert_eq!(dirs[0], PathBuf::from("extraida"), "GMX_BEAT_THIS_DIR va primero");
        let fa = |p: PathBuf| p.join("flutter_assets").join("assets").join("models").join("beat_this");
        let win = fa(exe.join("data"));
        let mac = fa(exe.join("..").join("Frameworks").join("App.framework").join("Resources"));
        let ios = fa(exe.join("Frameworks").join("App.framework"));
        for (name, want) in [("windows/linux", win), ("macos", mac), ("ios", ios)] {
            assert!(dirs.contains(&want), "falta la ruta {name}: {}", want.display());
        }
        assert!(candidate_dirs_for(None, None).is_empty());
    }

    /// 3.2.55: un modelo que aparece despues (extraccion en segundo plano en
    /// Android/iPhone) se encuentra en la siguiente llamada.
    #[test]
    fn bto_paso2_modelo_que_aparece_despues_se_encuentra() {
        let d = tmp_dir("tarde");
        assert!(try_load(&[d.clone()]).is_none());
        std::fs::write(d.join(MEL_MODEL_FILE), b"x").unwrap();
        std::fs::write(d.join(BEAT_MODEL_FILE), b"x").unwrap();
        assert_eq!(find_model_dir_in(&[d.clone()]).as_deref(), Some(d.as_path()));
        let _ = std::fs::remove_dir_all(&d);
    }

    fn repo_models() -> PathBuf {
        PathBuf::from(env!("CARGO_MANIFEST_DIR")).join("..").join("assets").join("models").join("beat_this")
    }

    /// Bateria sintetica a 120 BPM (bombo, caja, hi-hat en corcheas), 30 s.
    fn drums_120(rate: u32) -> Vec<f32> {
        let n = (rate * 30) as usize;
        let mut x = vec![0f32; n];
        let mut seed: u32 = 7;
        let mut noise = move || {
            seed = seed.wrapping_mul(1_664_525).wrapping_add(1_013_904_223);
            (seed >> 8) as f32 / (1u32 << 24) as f32 * 2.0 - 1.0
        };
        let beat = 0.5f32;
        let add = |x: &mut Vec<f32>, t: f32, dur: f32, f: &mut dyn FnMut(f32) -> f32| {
            let i0 = (t * rate as f32) as usize;
            let len = (dur * rate as f32) as usize;
            for k in 0..len {
                if i0 + k < x.len() {
                    x[i0 + k] += f(k as f32 / rate as f32);
                }
            }
        };
        let mut k = 0u32;
        let mut t = 0f32;
        while t < 30.0 {
            if k % 2 == 0 {
                add(&mut x, t, 0.15, &mut |s| {
                    (2.0 * std::f32::consts::PI * (50.0 + 80.0 * (-s * 40.0).exp()) * s).sin() * (-s * 25.0).exp()
                });
            } else {
                add(&mut x, t, 0.12, &mut |s| noise() * 0.5 * (-s * 30.0).exp());
            }
            for h in [t, t + beat / 2.0] {
                add(&mut x, h, 0.03, &mut |s| noise() * 0.15 * (-s * 150.0).exp());
            }
            k += 1;
            t += beat;
        }
        let peak = x.iter().fold(0f32, |m, v| m.max(v.abs())).max(1e-6);
        x.iter_mut().for_each(|v| *v /= peak * 1.1);
        x
    }

    /// 3.2.55: el modelo REAL de assets/models/beat_this (final0 int8) carga,
    /// da 120 en la bateria sintetica y arbitra la octava (60 -> 120, 240 -> 120).
    /// Imprime el tiempo de UNA inferencia sobre 30 s.
    #[test]
    fn bto_paso2_modelo_real_carga_y_arbitra() {
        let dir = repo_models();
        if find_model_dir_in(&[dir.clone()]).is_none() {
            panic!("modelo real ausente en {}", dir.display());
        }
        let t0 = std::time::Instant::now();
        let mut bt = load_from(&dir).expect("final0 int8 debe cargar");
        let load = t0.elapsed();
        let pcm = drums_120(44_100);
        let t1 = std::time::Instant::now();
        let a = bt.analyze_audio(&pcm, 44_100).expect("inferencia");
        let infer = t1.elapsed();
        let r = bpm_from_beats(&a.beats).expect("golpes");
        println!(
            "BEAT_THIS real: carga {:.2} s, 1 inferencia 30 s {:.2} s, {} golpes, ref {r:.2} BPM",
            load.as_secs_f64(),
            infer.as_secs_f64(),
            a.beats.len()
        );
        assert!((r - 120.0).abs() < 1.5, "referencia {r}");
        assert!((choose_octave(60.0, Some(r)) - 120.0).abs() < 1e-9);
        assert!((choose_octave(240.0, Some(r)) - 120.0).abs() < 1e-9);
        assert!((choose_octave(120.4, Some(r)) - 120.4).abs() < 1e-9);
    }
}
