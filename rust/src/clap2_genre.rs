//! 3.2.56 (Genero Paso 1, Gabriel t504u/t505u): clasificador de genero
//! CLAP2-XS int8 + cabecita lineal, Rust puro sobre rten 0.24 (el mismo motor
//! de Beat This! y SCNet). Sin FFI nuevo ni cambios en frb_generated: lo usa el
//! programa `gatomix_genero_lote` (ver `genero_lote.rs`).
//!
//! Modelo: torre de audio de laion/clap2-xs-audioxl-s1B (codigo MIT, pesos
//! Apache-2.0) exportada a ONNX y cuantizada int8 dinamico
//! (`clap2_xs_int8.onnx`, entrada `patches` [1,504,256], salida emb [1,320]).
//! Cabecita: regresion logistica multinomial (escalador plegado) en
//! `clap2_genre_head.json`, entrenada con los embeddings de ESTE mismo
//! pipeline (paridad entreno = servicio).
//!
//! Frontal = open_clip AudioNaFlexPatchify: 32 kHz, n_fft 1024, hop 320,
//! Hann periodica, STFT centrada (reflect), potencia, mel HTK 128 bandas
//! 50..16000 Hz sin normalizar, 10*log10(max(p,1e-10)), 1001 frames ->
//! relleno "floor" a 1008 -> parches 16x16 -> [504,256] (frecuencia fuera,
//! tiempo dentro; dentro del parche (p_f, p_t)).
//! Decodificacion igual a `ffmpeg -ac 1`: gapless (sin retardo del
//! codificador) y estereo -> (L+R)/sqrt(2).
use rustfft::{num_complex::Complex32, FftPlanner};
use std::path::{Path, PathBuf};

pub const SR: u32 = 32000;
pub const N_FFT: usize = 1024;
pub const HOP: usize = 320;
pub const N_MELS: usize = 128;
pub const F_MIN: f64 = 50.0;
pub const F_MAX: f64 = 16000.0;
pub const PF: usize = 16;
pub const PT: usize = 16;
pub const CLIP_S: f64 = 10.0;
pub const CLIP_N: usize = 320_000;
pub const EMB_DIM: usize = 320;
pub const POS: [f64; 5] = [0.20, 0.35, 0.50, 0.65, 0.80];
/// v3 (Gabriel t517u): 8 recortes repartidos en el cuerpo del tema (12..88 %),
/// lejos de la intro y del final.
pub const POS8: [f64; 8] = [0.12, 0.22, 0.33, 0.44, 0.55, 0.66, 0.77, 0.88];
/// Piso del RMS en dBFS (silencio digital).
pub const RMS_FLOOR_DB: f32 = -120.0;
/// Con `rms_descartar_db`, un recorte por debajo de este nivel cuenta como
/// silencio/intro y no entra al agregado.
pub const RMS_SILENCIO_DB: f32 = -45.0;

pub const MODEL_FILE: &str = "clap2_xs_int8.onnx";
pub const HEAD_FILE: &str = "clap2_genre_head.json";
/// Carpeta de los 2 archivos del modelo (misma idea que GMX_BEAT_THIS_DIR).
pub const ENV_MODEL_DIR: &str = "GMX_CLAP2_DIR";

// ------------------------------------------------------------- decodificar

/// Decodifica a mono, sin el retardo del codificador (gapless, como ffmpeg).
pub fn decode_mono(path: &Path) -> Result<(Vec<f32>, u32), String> {
    use symphonia::core::audio::SampleBuffer;
    use symphonia::core::codecs::DecoderOptions;
    use symphonia::core::errors::Error;
    use symphonia::core::formats::FormatOptions;
    use symphonia::core::io::MediaSourceStream;
    use symphonia::core::meta::MetadataOptions;
    use symphonia::core::probe::Hint;
    let f = std::fs::File::open(path).map_err(|e| e.to_string())?;
    let mss = MediaSourceStream::new(Box::new(f), Default::default());
    let mut hint = Hint::new();
    if let Some(ext) = path.extension().and_then(|e| e.to_str()) {
        hint.with_extension(ext);
    }
    let fmt_opts = FormatOptions { enable_gapless: true, ..Default::default() };
    let probed = symphonia::default::get_probe()
        .format(&hint, mss, &fmt_opts, &MetadataOptions::default())
        .map_err(|e| e.to_string())?;
    let mut fmt = probed.format;
    let track = fmt.default_track().ok_or("sin pista de audio")?.clone();
    let rate = track.codec_params.sample_rate.ok_or("sin sample_rate")?;
    let mut dec = symphonia::default::get_codecs()
        .make(&track.codec_params, &DecoderOptions::default())
        .map_err(|e| e.to_string())?;
    let mut out: Vec<f32> = Vec::new();
    let mut sbuf: Option<SampleBuffer<f32>> = None;
    loop {
        let pkt = match fmt.next_packet() {
            Ok(p) => p,
            Err(Error::IoError(_)) | Err(Error::ResetRequired) => break,
            Err(e) => return Err(e.to_string()),
        };
        if pkt.track_id() != track.id {
            continue;
        }
        let d = match dec.decode(&pkt) {
            Ok(d) => d,
            Err(Error::DecodeError(_)) => continue,
            Err(e) => return Err(e.to_string()),
        };
        let spec = *d.spec();
        let ch = spec.channels.count().max(1);
        if sbuf.as_ref().map_or(true, |b| b.capacity() < d.capacity() * ch) {
            sbuf = Some(SampleBuffer::<f32>::new(d.capacity() as u64, spec));
        }
        let b = sbuf.as_mut().unwrap();
        b.copy_interleaved_ref(d);
        downmix_into(b.samples(), ch, &mut out);
    }
    if out.is_empty() {
        return Err("audio vacio".into());
    }
    Ok((out, rate))
}

/// Mono igual que `ffmpeg -ac 1` (con lo que se entreno la cabecita):
/// estereo -> (L+R)/sqrt(2); mono tal cual; otros -> media.
pub fn downmix_into(interleaved: &[f32], ch: usize, out: &mut Vec<f32>) {
    let ch = ch.max(1);
    let g = if ch == 2 { std::f32::consts::FRAC_1_SQRT_2 } else { 1.0 / ch as f32 };
    for fr in interleaved.chunks_exact(ch) {
        out.push(fr.iter().sum::<f32>() * g);
    }
}

// ------------------------------------------------- remuestreo (= torchaudio)

fn gcd(a: u64, b: u64) -> u64 {
    if b == 0 { a } else { gcd(b, a % b) }
}

/// Sinc con ventana Hann, ancho 6, rolloff 0.99 (open_clip.audio.dsp.resample
/// = torchaudio sinc_interp_hann). Largo de salida ceil(len*to/from).
pub fn resample(x: &[f32], from: u32, to: u32) -> Vec<f32> {
    if from == to || x.is_empty() {
        return x.to_vec();
    }
    let g = gcd(from as u64, to as u64);
    let (orig, new) = ((from as u64 / g) as usize, (to as u64 / g) as usize);
    let lw = 6.0f64;
    let base = (orig.min(new) as f64) * 0.99;
    let width = (lw * orig as f64 / base).ceil() as usize;
    let taps = 2 * width + orig;
    let mut ker = vec![0f32; new * taps];
    for j in 0..new {
        for k in 0..taps {
            let idx = (k as f64 - width as f64) / orig as f64;
            let t = ((-(j as f64) / new as f64 + idx) * base).clamp(-lw, lw);
            let w = (t * std::f64::consts::PI / lw / 2.0).cos().powi(2);
            let tp = t * std::f64::consts::PI;
            let s = if tp == 0.0 { 1.0 } else { tp.sin() / tp };
            ker[j * taps + k] = (s * w * (base / orig as f64)) as f32;
        }
    }
    let len = x.len();
    let mut p = vec![0f32; width + len + width + orig];
    p[width..width + len].copy_from_slice(x);
    let frames = (p.len() - taps) / orig + 1;
    let n_out = ((new as f64) * (len as f64) / (orig as f64)).ceil() as usize;
    let mut y = Vec::with_capacity(frames * new);
    for i in 0..frames {
        let seg = &p[i * orig..i * orig + taps];
        for j in 0..new {
            let kr = &ker[j * taps..(j + 1) * taps];
            let mut acc = 0f32;
            for (a, b) in seg.iter().zip(kr) {
                acc += a * b;
            }
            y.push(acc);
        }
    }
    y.truncate(n_out);
    y
}

// --------------------------------------------------------------------- mel

pub struct Frontal {
    win: Vec<f32>,
    fb: Vec<f32>, // [513][128]
    fft: std::sync::Arc<dyn rustfft::Fft<f32>>,
}

impl Default for Frontal {
    fn default() -> Self {
        Self::new()
    }
}

impl Frontal {
    pub fn new() -> Self {
        let win: Vec<f32> = (0..N_FFT)
            .map(|n| (0.5 - 0.5 * (2.0 * std::f64::consts::PI * n as f64 / N_FFT as f64).cos()) as f32)
            .collect();
        let nf = N_FFT / 2 + 1;
        let hz2mel = |f: f64| 2595.0 * (1.0 + f / 700.0).log10();
        let mel2hz = |m: f64| 700.0 * (10f64.powf(m / 2595.0) - 1.0);
        let (m0, m1) = (hz2mel(F_MIN), hz2mel(F_MAX));
        let fpts: Vec<f64> = (0..N_MELS + 2)
            .map(|i| mel2hz(m0 + (m1 - m0) * i as f64 / (N_MELS + 1) as f64))
            .collect();
        let mut fb = vec![0f32; nf * N_MELS];
        for b in 0..nf {
            let f = (SR / 2) as f64 * b as f64 / (nf - 1) as f64;
            for m in 0..N_MELS {
                let down = -(fpts[m] - f) / (fpts[m + 1] - fpts[m]);
                let up = (fpts[m + 2] - f) / (fpts[m + 2] - fpts[m + 1]);
                fb[b * N_MELS + m] = down.min(up).max(0.0) as f32;
            }
        }
        let fft = FftPlanner::<f32>::new().plan_fft_forward(N_FFT);
        Frontal { win, fb, fft }
    }

    /// log-mel [T][128] (T = 1 + n/hop). Exige n >= 2.
    pub fn log_mel(&self, x: &[f32]) -> Vec<[f32; N_MELS]> {
        let half = N_FFT / 2;
        let n = x.len();
        // reflect (sin repetir el borde), como torch.stft(center=True)
        let refl = |i: isize| -> f32 {
            let mut i = i;
            let n = n as isize;
            while i < 0 || i >= n {
                if i < 0 { i = -i; }
                if i >= n { i = 2 * (n - 1) - i; }
            }
            x[i as usize]
        };
        let mut p = Vec::with_capacity(n + N_FFT);
        for i in 0..(n + N_FFT) {
            p.push(refl(i as isize - half as isize));
        }
        let t = 1 + n / HOP;
        let nf = half + 1;
        let mut buf = vec![Complex32::new(0.0, 0.0); N_FFT];
        let mut scratch = vec![Complex32::new(0.0, 0.0); self.fft.get_inplace_scratch_len()];
        let mut out = Vec::with_capacity(t);
        for f in 0..t {
            let s = &p[f * HOP..f * HOP + N_FFT];
            for i in 0..N_FFT {
                buf[i] = Complex32::new(s[i] * self.win[i], 0.0);
            }
            self.fft.process_with_scratch(&mut buf, &mut scratch);
            let mut row = [0f32; N_MELS];
            for b in 0..nf {
                let v = buf[b].norm_sqr();
                if v == 0.0 {
                    continue;
                }
                let fr = &self.fb[b * N_MELS..(b + 1) * N_MELS];
                for m in 0..N_MELS {
                    row[m] += v * fr[m];
                }
            }
            for v in row.iter_mut() {
                *v = 10.0 * v.max(1e-10).log10();
            }
            out.push(row);
        }
        out
    }

    /// Parches NaFlex planos [N*256], N = 8 * ceil(T/16), relleno "floor".
    pub fn patches(&self, x: &[f32]) -> (Vec<f32>, usize) {
        let mel = self.log_mel(x);
        let t = mel.len();
        let tt = ((t + PT - 1) / PT).max(1);
        let floor = mel.iter().flat_map(|r| r.iter()).cloned().fold(f32::INFINITY, f32::min);
        let fq = N_MELS / PF;
        let mut v = Vec::with_capacity(fq * tt * PF * PT);
        for f in 0..fq {
            for ti in 0..tt {
                for pf in 0..PF {
                    for pt in 0..PT {
                        let fr = ti * PT + pt;
                        v.push(if fr < t { mel[fr][f * PF + pf] } else { floor });
                    }
                }
            }
        }
        (v, fq * tt)
    }
}

/// Muestra de inicio de cada recorte para posiciones relativas `pos`:
/// max(0, dur*pos - 5 s), redondeado a 0,01 s como la referencia de entrenamiento.
pub fn clip_starts_at(n_samples: usize, rate: u32, pos: &[f64]) -> Vec<usize> {
    let dur = n_samples as f64 / rate as f64;
    pos.iter()
        .map(|p| {
            let st = ((dur * p - 5.0).max(0.0) * 100.0).round() / 100.0;
            ((st * rate as f64).round() as usize).min(n_samples)
        })
        .collect()
}

/// Los 5 inicios de siempre (POS).
pub fn clip_starts(n_samples: usize, rate: u32) -> [usize; 5] {
    let v = clip_starts_at(n_samples, rate, &POS);
    [v[0], v[1], v[2], v[3], v[4]]
}

/// Recortes de 10 s a 32 kHz en las posiciones `pos` (ceros al final si el
/// tema es corto).
pub fn clips_at(mono: &[f32], rate: u32, pos: &[f64]) -> Vec<Vec<f32>> {
    clips_rms_at(mono, rate, pos).into_iter().map(|(c, _)| c).collect()
}

/// Igual que `clips_at`, mas el RMS (dBFS) del audio real de cada recorte
/// (antes del relleno con ceros).
pub fn clips_rms_at(mono: &[f32], rate: u32, pos: &[f64]) -> Vec<(Vec<f32>, f32)> {
    let seg = (CLIP_S * rate as f64).round() as usize;
    clip_starts_at(mono.len(), rate, pos)
        .iter()
        .map(|&a| {
            let b = (a + seg).min(mono.len());
            let mut c = resample(&mono[a..b], rate, SR);
            let r = rms_dbfs(&c);
            c.resize(CLIP_N, 0.0);
            (c, r)
        })
        .collect()
}

/// Los 5 recortes de siempre (POS).
pub fn clips(mono: &[f32], rate: u32) -> Vec<Vec<f32>> {
    clips_at(mono, rate, &POS)
}

/// RMS en dBFS (20*log10(rms)), con piso RMS_FLOOR_DB.
pub fn rms_dbfs(x: &[f32]) -> f32 {
    if x.is_empty() {
        return RMS_FLOOR_DB;
    }
    let ms = x.iter().map(|v| (*v as f64) * (*v as f64)).sum::<f64>() / x.len() as f64;
    if ms <= 1e-12 {
        return RMS_FLOOR_DB;
    }
    ((10.0 * ms.log10()) as f32).max(RMS_FLOOR_DB)
}

/// Union ordenada y sin repetidos de varios juegos de posiciones.
pub fn posiciones_union(sets: &[&[f64]]) -> Vec<f64> {
    let mut v: Vec<f64> = sets.iter().flat_map(|s| s.iter().cloned()).collect();
    v.sort_by(|a, b| a.partial_cmp(b).unwrap_or(std::cmp::Ordering::Equal));
    v.dedup_by(|a, b| (*a - *b).abs() < 1e-9);
    v
}

/// Embedding de un recorte con su posicion relativa y su RMS (exportador).
#[derive(Debug, Clone, PartialEq)]
pub struct ClipEmb {
    pub pos: f64,
    pub rms_db: f32,
    pub emb: Vec<f32>,
}

// ------------------------------------------------------------------ cabecita

/// Como se juntan los recortes de una cancion (bloque "recortes.agregado" de
/// la cabecita). v2 = ProbMedia; v3 (t517u) decide la cabecita.
#[derive(Debug, Clone, Copy, PartialEq)]
pub enum Agregado {
    /// Media de las probabilidades de cada recorte.
    ProbMedia,
    /// Media de log-probabilidades (media geometrica renormalizada).
    LogProbMedia,
    /// Media de los embeddings L2 (renormalizada) y una sola pasada lineal.
    EmbMedia,
}

impl Agregado {
    pub fn parse(s: &str) -> Result<Agregado, String> {
        Ok(match s {
            "media_de_probabilidades_por_recorte" | "prob_media" => Agregado::ProbMedia,
            "media_de_log_probabilidades" | "logprob_media" => Agregado::LogProbMedia,
            "media_de_embeddings_l2" | "emb_media" => Agregado::EmbMedia,
            o => return Err(format!("cabecita: agregado desconocido '{o}'")),
        })
    }
}

#[derive(Debug, Clone)]
pub struct Head {
    pub version: i64,
    pub generos: Vec<String>,
    pub w: Vec<Vec<f32>>,
    pub b: Vec<f32>,
    pub alto: f32,
    pub medio: f32,
    pub model_sha256: String,
    /// Posiciones relativas de los recortes (por defecto POS).
    pub posiciones: Vec<f64>,
    pub agregado: Agregado,
    /// Si esta, se ignoran los recortes con RMS < (max RMS - este valor) o
    /// < RMS_SILENCIO_DB (intros y silencios); nunca quedan cero recortes.
    pub rms_descartar_db: Option<f32>,
}

impl Head {
    pub fn from_json(s: &str) -> Result<Head, String> {
        let v = mini_json::parse(s)?;
        let arr = |k: &str| v.get(k).and_then(|x| x.arr()).ok_or(format!("cabecita: falta {k}"));
        let generos: Vec<String> = arr("generos")?.iter().map(|x| x.str().unwrap_or("").to_string()).collect();
        let b: Vec<f32> = arr("b")?.iter().map(|x| x.num().unwrap_or(f64::NAN) as f32).collect();
        let w: Vec<Vec<f32>> = arr("W")?
            .iter()
            .map(|r| r.arr().unwrap_or(&[]).iter().map(|x| x.num().unwrap_or(f64::NAN) as f32).collect())
            .collect();
        let um = v.get("umbrales").ok_or("cabecita: falta umbrales")?;
        let alto = um.get("alto").and_then(|x| x.num()).ok_or("cabecita: falta umbrales.alto")? as f32;
        let medio = um.get("medio").and_then(|x| x.num()).ok_or("cabecita: falta umbrales.medio")? as f32;
        let version = v.get("version").and_then(|x| x.num()).unwrap_or(0.0) as i64;
        let model_sha256 = v
            .get("modelo")
            .and_then(|m| m.get("sha256"))
            .and_then(|x| x.str())
            .unwrap_or("")
            .to_string();
        let rec = v.get("recortes");
        let posiciones = match rec.and_then(|r| r.get("posiciones")) {
            None => POS.to_vec(),
            Some(p) => {
                let p: Vec<f64> = p.arr().ok_or("cabecita: recortes.posiciones no es lista")?.iter().map(|x| x.num().unwrap_or(f64::NAN)).collect();
                if p.is_empty() || p.iter().any(|x| !(x.is_finite() && (0.0..=1.0).contains(x))) {
                    return Err("cabecita: recortes.posiciones invalidas".into());
                }
                p
            }
        };
        let agregado = match rec.and_then(|r| r.get("agregado")) {
            None => Agregado::ProbMedia,
            Some(a) => Agregado::parse(a.str().ok_or("cabecita: recortes.agregado no es texto")?)?,
        };
        let rms_descartar_db = match rec.and_then(|r| r.get("rms_descartar_db")) {
            None | Some(mini_json::V::Null) => None,
            Some(x) => match x.num() {
                Some(d) if d.is_finite() && d > 0.0 => Some(d as f32),
                _ => return Err("cabecita: recortes.rms_descartar_db debe ser > 0".into()),
            },
        };
        let dim = w.first().map(|r| r.len()).unwrap_or(0);
        if generos.is_empty()
            || generos.iter().any(|g| g.is_empty())
            || generos.len() != b.len()
            || w.len() != b.len()
            || dim == 0
            || w.iter().any(|r| r.len() != dim)
            || b.iter().chain(w.iter().flatten()).any(|x| !x.is_finite())
        {
            return Err("cabecita con dimensiones o valores invalidos".into());
        }
        // `Fiesta` es un uso, no un genero musical: nunca es clase de la cabecita.
        if generos.iter().any(|g| g.to_lowercase().contains("fiesta")) {
            return Err("cabecita: la clase Fiesta no existe".into());
        }
        Ok(Head { version, generos, w, b, alto, medio, model_sha256, posiciones, agregado, rms_descartar_db })
    }

    pub fn dim(&self) -> usize {
        self.w[0].len()
    }

    /// Softmax(W e + b).
    pub fn proba(&self, e: &[f32]) -> Vec<f32> {
        let z: Vec<f64> = self
            .w
            .iter()
            .zip(&self.b)
            .map(|(r, b)| r.iter().zip(e).map(|(a, x)| (*a as f64) * (*x as f64)).sum::<f64>() + *b as f64)
            .collect();
        let m = z.iter().cloned().fold(f64::NEG_INFINITY, f64::max);
        let ex: Vec<f64> = z.iter().map(|v| (v - m).exp()).collect();
        let s: f64 = ex.iter().sum();
        ex.iter().map(|v| (v / s) as f32).collect()
    }

    /// Junta los recortes de una cancion segun `agregado` (y el descarte por
    /// RMS si la cabecita lo pide). Devuelve probabilidades que suman 1.
    pub fn aggregate(&self, clips: &[ClipEmb]) -> Vec<f32> {
        let k = self.b.len();
        if clips.is_empty() {
            return vec![1.0 / k as f32; k];
        }
        let mut sel: Vec<&ClipEmb> = match self.rms_descartar_db {
            None => clips.iter().collect(),
            Some(d) => {
                let mx = clips.iter().map(|c| c.rms_db).fold(f32::NEG_INFINITY, f32::max);
                clips.iter().filter(|c| c.rms_db >= mx - d && c.rms_db > RMS_SILENCIO_DB).collect()
            }
        };
        if sel.is_empty() {
            sel = clips.iter().collect();
        }
        let n = sel.len() as f32;
        match self.agregado {
            Agregado::ProbMedia => {
                let mut pm = vec![0f32; k];
                for c in &sel {
                    for (s, v) in pm.iter_mut().zip(self.proba(&c.emb)) {
                        *s += v / n;
                    }
                }
                pm
            }
            Agregado::LogProbMedia => {
                let mut lm = vec![0f64; k];
                for c in &sel {
                    for (s, v) in lm.iter_mut().zip(self.proba(&c.emb)) {
                        *s += (v as f64 + 1e-9).ln() / n as f64;
                    }
                }
                let m = lm.iter().cloned().fold(f64::NEG_INFINITY, f64::max);
                let ex: Vec<f64> = lm.iter().map(|v| (v - m).exp()).collect();
                let s: f64 = ex.iter().sum();
                ex.iter().map(|v| (v / s) as f32).collect()
            }
            Agregado::EmbMedia => {
                let d = sel[0].emb.len();
                let mut e = vec![0f32; d];
                for c in &sel {
                    for (s, v) in e.iter_mut().zip(&c.emb) {
                        *s += v;
                    }
                }
                let nrm = e.iter().map(|x| x * x).sum::<f32>().sqrt().max(1e-12);
                e.iter_mut().for_each(|x| *x /= nrm);
                self.proba(&e)
            }
        }
    }

    /// "alto" (>= alto), "medio" (>= medio) o "bajo".
    pub fn nivel(&self, p: f32) -> &'static str {
        if p >= self.alto {
            "alto"
        } else if p >= self.medio {
            "medio"
        } else {
            "bajo"
        }
    }
}

/// Resultado de una cancion (probabilidades ya agregadas por la cabecita).
#[derive(Debug, Clone, PartialEq)]
pub struct Guess {
    pub probs: Vec<f32>,
    pub best: usize,
    pub p: f32,
    pub second: usize,
    pub p2: f32,
}

impl Guess {
    pub fn from_probs(probs: Vec<f32>) -> Guess {
        let mut idx: Vec<usize> = (0..probs.len()).collect();
        idx.sort_by(|a, b| probs[*b].partial_cmp(&probs[*a]).unwrap_or(std::cmp::Ordering::Equal).then(a.cmp(b)));
        let best = idx[0];
        let second = *idx.get(1).unwrap_or(&best);
        Guess { p: probs[best], p2: probs[second], best, second, probs }
    }
}

/// Texto canonico para el TCON de cada genero de la cabecita. Son palabras
/// que `stationSubOf` (genre_stations.dart) ya reconoce.
pub fn tcon_label(genero: &str) -> Option<&'static str> {
    Some(match genero {
        "80s Dance/Disco/Synth" => "80s Dance",
        "Bachata" => "Bachata",
        "Balada EN" => "Balada Inglés",
        "Balada ES" => "Balada Español",
        "Cumbia" => "Cumbia",
        "Merengue" => "Merengue",
        "Nacional (Ecuador)" => "Nacional",
        "Pop Latino" => "Pop Latino",
        "Reggaeton" => "Reggaeton",
        "Rock EN" => "Rock Inglés",
        "Rock ES" => "Rock Español",
        "Salsa" => "Salsa",
        "Vallenato" => "Vallenato",
        _ => return None,
    })
}

// -------------------------------------------------------------------- motor

/// Carpeta con los 2 archivos: la explicita, la de GMX_CLAP2_DIR o
/// `assets/models/clap2` subiendo desde el ejecutable.
pub fn find_model_dir(explicit: Option<&Path>) -> Option<PathBuf> {
    let ok = |d: &Path| d.join(MODEL_FILE).is_file() && d.join(HEAD_FILE).is_file();
    if let Some(d) = explicit {
        return ok(d).then(|| d.to_path_buf());
    }
    if let Some(d) = std::env::var_os(ENV_MODEL_DIR).map(PathBuf::from) {
        if ok(&d) {
            return Some(d);
        }
    }
    let exe = std::env::current_exe().ok()?;
    exe.ancestors()
        .map(|a| a.join("assets").join("models").join("clap2"))
        .find(|d| ok(d))
}

pub struct Clap2Genre {
    model: rten::Model,
    in_id: rten::NodeId,
    out_id: rten::NodeId,
    pub head: Head,
    frontal: Frontal,
}

impl Clap2Genre {
    pub fn load(dir: &Path) -> Result<Clap2Genre, String> {
        let head = Head::from_json(
            &std::fs::read_to_string(dir.join(HEAD_FILE)).map_err(|e| format!("{HEAD_FILE}: {e}"))?,
        )?;
        if head.dim() != EMB_DIM {
            return Err(format!("cabecita de dimension {} (se esperaba {EMB_DIM})", head.dim()));
        }
        let model = rten::Model::load_file(dir.join(MODEL_FILE)).map_err(|e| format!("{MODEL_FILE}: {e}"))?;
        let in_id = model.find_node("patches").ok_or("el modelo no tiene la entrada 'patches'")?;
        let out_id = *model.output_ids().first().ok_or("el modelo no tiene salida")?;
        Ok(Clap2Genre { model, in_id, out_id, head, frontal: Frontal::new() })
    }

    /// Embedding L2 de un recorte de 10 s a 32 kHz.
    pub fn embed(&self, clip: &[f32]) -> Result<Vec<f32>, String> {
        use rten_tensor::prelude::*;
        use rten_tensor::NdTensor;
        let (p, n) = self.frontal.patches(clip);
        let input = NdTensor::from_data([1, n, PF * PT], p);
        let mut outs = self
            .model
            .run(vec![(self.in_id, input.view().into())], &[self.out_id], None)
            .map_err(|e| format!("rten: {e}"))?;
        let o: NdTensor<f32, 2> = outs.remove(0).try_into().map_err(|_| "salida no es [1,D] f32".to_string())?;
        let mut e = o.to_vec();
        let nrm = e.iter().map(|x| x * x).sum::<f32>().sqrt().max(1e-12);
        e.iter_mut().for_each(|x| *x /= nrm);
        Ok(e)
    }

    /// Recortes y agregado segun la cabecita (v2: 5 recortes, media de
    /// probabilidades; v3: lo que diga su bloque "recortes").
    pub fn classify_pcm(&self, mono: &[f32], rate: u32) -> Result<Guess, String> {
        let cl = self.embed_clips(mono, rate, &self.head.posiciones)?;
        Ok(Guess::from_probs(self.head.aggregate(&cl)))
    }

    /// Embeddings (con RMS) de los recortes en las posiciones `pos`.
    pub fn embed_clips(&self, mono: &[f32], rate: u32, pos: &[f64]) -> Result<Vec<ClipEmb>, String> {
        clips_rms_at(mono, rate, pos)
            .into_iter()
            .zip(pos)
            .map(|((c, r), p)| Ok(ClipEmb { pos: *p, rms_db: r, emb: self.embed(&c)? }))
            .collect()
    }

    pub fn classify_path(&self, path: &Path) -> Result<Guess, String> {
        let (m, r) = decode_mono(path)?;
        self.classify_pcm(&m, r)
    }
}

/// JSON minimo (objetos, arreglos, numeros, cadenas, true/false/null) para
/// no sumar serde_json: GatoMix no lo tiene en Cargo.toml.
pub mod mini_json {
    #[derive(Debug, Clone, PartialEq)]
    pub enum V {
        N(f64),
        S(String),
        A(Vec<V>),
        O(Vec<(String, V)>),
        B(bool),
        Null,
    }
    impl V {
        pub fn get(&self, k: &str) -> Option<&V> {
            if let V::O(o) = self { o.iter().find(|(a, _)| a == k).map(|(_, v)| v) } else { None }
        }
        pub fn arr(&self) -> Option<&[V]> {
            if let V::A(a) = self { Some(a) } else { None }
        }
        pub fn num(&self) -> Option<f64> {
            if let V::N(n) = self { Some(*n) } else { None }
        }
        pub fn str(&self) -> Option<&str> {
            if let V::S(s) = self { Some(s) } else { None }
        }
        pub fn boolean(&self) -> Option<bool> {
            if let V::B(b) = self { Some(*b) } else { None }
        }
    }
    pub fn parse(s: &str) -> Result<V, String> {
        let b = s.as_bytes();
        let mut i = 0;
        let v = val(b, &mut i, 0)?;
        ws(b, &mut i);
        if i != b.len() {
            return Err(format!("json: sobra texto en {i}"));
        }
        Ok(v)
    }
    fn ws(b: &[u8], i: &mut usize) {
        while *i < b.len() && b[*i].is_ascii_whitespace() {
            *i += 1;
        }
    }
    fn lit(b: &[u8], i: &mut usize, w: &str, v: V) -> Result<V, String> {
        if b[*i..].starts_with(w.as_bytes()) {
            *i += w.len();
            Ok(v)
        } else {
            Err(format!("json: literal invalido en {i}"))
        }
    }
    fn string(b: &[u8], i: &mut usize) -> Result<String, String> {
        *i += 1;
        let mut out: Vec<u8> = Vec::new();
        loop {
            match b.get(*i) {
                None => return Err("json: cadena sin cerrar".into()),
                Some(b'"') => {
                    *i += 1;
                    return String::from_utf8(out).map_err(|_| "json: utf8 invalido".into());
                }
                Some(b'\\') => {
                    *i += 1;
                    match b.get(*i) {
                        Some(b'n') => out.push(b'\n'),
                        Some(b'r') => out.push(b'\r'),
                        Some(b't') => out.push(b'\t'),
                        Some(b'b') => out.push(8),
                        Some(b'f') => out.push(12),
                        Some(b'u') => {
                            let hex = b.get(*i + 1..*i + 5).ok_or("json: \\u corto")?;
                            let cp = u32::from_str_radix(std::str::from_utf8(hex).map_err(|_| "json: \\u")?, 16)
                                .map_err(|_| "json: \\u invalido")?;
                            let ch = char::from_u32(cp).unwrap_or('\u{fffd}');
                            let mut tmp = [0u8; 4];
                            out.extend_from_slice(ch.encode_utf8(&mut tmp).as_bytes());
                            *i += 4;
                        }
                        Some(&c) => out.push(c),
                        None => return Err("json: escape al final".into()),
                    }
                    *i += 1;
                }
                Some(&c) => {
                    out.push(c);
                    *i += 1;
                }
            }
        }
    }
    fn val(b: &[u8], i: &mut usize, depth: usize) -> Result<V, String> {
        if depth > 64 {
            return Err("json: demasiado anidado".into());
        }
        ws(b, i);
        match b.get(*i) {
            None => Err("json: vacio".into()),
            Some(b'{') => {
                *i += 1;
                let mut o = Vec::new();
                ws(b, i);
                if b.get(*i) == Some(&b'}') {
                    *i += 1;
                    return Ok(V::O(o));
                }
                loop {
                    ws(b, i);
                    if b.get(*i) != Some(&b'"') {
                        return Err(format!("json: clave en {i}"));
                    }
                    let k = string(b, i)?;
                    ws(b, i);
                    if b.get(*i) != Some(&b':') {
                        return Err(format!("json: falta ':' en {i}"));
                    }
                    *i += 1;
                    o.push((k, val(b, i, depth + 1)?));
                    ws(b, i);
                    match b.get(*i) {
                        Some(b',') => *i += 1,
                        Some(b'}') => {
                            *i += 1;
                            return Ok(V::O(o));
                        }
                        _ => return Err(format!("json: objeto en {i}")),
                    }
                }
            }
            Some(b'[') => {
                *i += 1;
                let mut a = Vec::new();
                ws(b, i);
                if b.get(*i) == Some(&b']') {
                    *i += 1;
                    return Ok(V::A(a));
                }
                loop {
                    a.push(val(b, i, depth + 1)?);
                    ws(b, i);
                    match b.get(*i) {
                        Some(b',') => *i += 1,
                        Some(b']') => {
                            *i += 1;
                            return Ok(V::A(a));
                        }
                        _ => return Err(format!("json: arreglo en {i}")),
                    }
                }
            }
            Some(b'"') => Ok(V::S(string(b, i)?)),
            Some(b't') => lit(b, i, "true", V::B(true)),
            Some(b'f') => lit(b, i, "false", V::B(false)),
            Some(b'n') => lit(b, i, "null", V::Null),
            _ => {
                let st = *i;
                while *i < b.len() && (b"+-.eE".contains(&b[*i]) || b[*i].is_ascii_digit()) {
                    *i += 1;
                }
                std::str::from_utf8(&b[st..*i])
                    .ok()
                    .and_then(|t| t.parse::<f64>().ok())
                    .filter(|x| x.is_finite())
                    .map(V::N)
                    .ok_or(format!("json: numero invalido en {st}"))
            }
        }
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    // Golden de PyTorch (open_clip.audio.dsp.resample y AudioNaFlexPatchify de
    // clap2-xs-audioxl-s1B) sobre una senal sintetica fija; generado en el box
    // (investigacion_genero/golden/golden_sintetico.json).
    fn senal(sr: u32, n: usize) -> Vec<f32> {
        (0..n)
            .map(|i| {
                let t = i as f64 / sr as f64;
                let tau = 2.0 * std::f64::consts::PI;
                (0.5 * (tau * 440.0 * t).sin()
                    + 0.25 * (tau * 3000.0 * t).sin() * (0.5 + 0.5 * (tau * 0.5 * t).sin())
                    + 0.1 * (tau * 9000.0 * t).sin()) as f32
            })
            .collect()
    }
    const G_IDX: [usize; 12] = [0, 1, 2, 3, 100, 1001, 54321, 160000, 250007, 319997, 319998, 319999];
    const G_R48: [f32; 12] = [0.02132401615381241, 0.20556198060512543, 0.16591154038906097, 0.16617442667484283, 0.5136250853538513, -0.631935179233551, -0.36904025077819824, 1.8619331854097254e-08, -0.21866820752620697, -0.1661023050546646, -0.1658661663532257, -0.20554852485656738];
    const G_R44: [f32; 12] = [0.018808381631970406, 0.20583897829055786, 0.16581808030605316, 0.16621637344360352, 0.513653039932251, -0.6319092512130737, -0.3690376579761505, 2.4644855045607983e-08, -0.21866019070148468, -0.16614313423633575, -0.16577208042144775, -0.2058267444372177];
    const G_SEL: [usize; 32] = [0, 1256, 2524, 3792, 5060, 6328, 7596, 8864, 10132, 11400, 12668, 13936, 15204, 16456, 17740, 19024, 20308, 21592, 22876, 24160, 25444, 26728, 28012, 29296, 30580, 31864, 66849, 70697, 74524, 78378, 99227, 106159];
    const G_SEL_DB: [f32; 32] = [20.212080001831055, 3.1670773029327393, -7.330405235290527, -7.3303961753845215, -12.869306564331055, -18.381683349609375, -22.73135757446289, -22.73128890991211, -27.369781494140625, -31.085586547851562, -33.272918701171875, -33.272891998291016, -33.755882263183594, -8.534457206726074, -8.542376518249512, -16.26479721069336, -16.25364112854004, -16.26479148864746, -16.282928466796875, -22.138362884521484, -22.117733001708984, -22.138198852539062, -22.17159080505371, -26.92235565185547, -26.889219284057617, -26.922407150268555, -10.725440979003906, 25.12179183959961, 35.603858947753906, 32.013118743896484, 27.620990753173828, 26.07657241821289];
    const G_PMAX: f32 = 40.67234802246094;

    #[test]
    fn clap2_genre_resample_48k_igual_a_torch() {
        let y = resample(&senal(48000, 480_000), 48000, SR);
        assert_eq!(y.len(), 320_000);
        for (k, &i) in G_IDX.iter().enumerate() {
            assert!((y[i] - G_R48[k]).abs() < 2e-5, "i={i} rust={} torch={}", y[i], G_R48[k]);
        }
    }

    #[test]
    fn clap2_genre_resample_44k_igual_a_torch() {
        let y = resample(&senal(44100, 441_000), 44100, SR);
        assert_eq!(y.len(), 320_000);
        for (k, &i) in G_IDX.iter().enumerate() {
            assert!((y[i] - G_R44[k]).abs() < 2e-5, "i={i} rust={} torch={}", y[i], G_R44[k]);
        }
        assert_eq!(resample(&[1.0, 2.0], SR, SR), vec![1.0, 2.0]);
    }

    #[test]
    fn clap2_genre_mel_y_parches_igual_a_torch() {
        let x = resample(&senal(48000, 480_000), 48000, SR);
        let (p, n) = Frontal::new().patches(&x);
        assert_eq!((n, p.len()), (504, 504 * 256));
        for (k, &i) in G_SEL.iter().enumerate() {
            assert!((p[i] - G_SEL_DB[k]).abs() < 0.05, "parche[{i}] rust={} torch={}", p[i], G_SEL_DB[k]);
        }
        let mx = p.iter().cloned().fold(f32::NEG_INFINITY, f32::max);
        let mn = p.iter().cloned().fold(f32::INFINITY, f32::min);
        assert!((mx - G_PMAX).abs() < 0.05, "max {mx}");
        assert_eq!(mn, -100.0);
        // Ultimo parche de tiempo (frames 992..1007): 1001..1007 son relleno "floor" = minimo.
        let last = &p[62 * 256..63 * 256];
        for pf in 0..PF {
            for pt in 9..PT {
                assert_eq!(last[pf * PT + pt], mn);
            }
        }
    }

    #[test]
    fn clap2_genre_mezcla_mono_como_ffmpeg() {
        let mut o = Vec::new();
        downmix_into(&[1.0, 1.0, 0.5, -0.5], 2, &mut o);
        assert!((o[0] - 2f32.sqrt()).abs() < 1e-6 && o[1].abs() < 1e-7);
        let mut m = Vec::new();
        downmix_into(&[0.25, -0.5], 1, &mut m);
        assert_eq!(m, vec![0.25, -0.5]);
    }

    #[test]
    fn clap2_genre_posiciones_de_los_5_recortes() {
        // 200 s a 48 kHz: 20/35/50/65/80 % menos 5 s = 35, 65, 95, 125, 155 s.
        assert_eq!(clip_starts(200 * 48000, 48000), [35 * 48000, 65 * 48000, 95 * 48000, 125 * 48000, 155 * 48000]);
        // Tema corto (8 s): 20/35/50 % desde 0; 65 % -> 0,2 s; 80 % -> 1,4 s.
        assert_eq!(clip_starts(8 * 44100, 44100), [0, 0, 0, 8820, 61740]);
        // Redondeo a 0,01 s: 279.656 s -> 0.2*279.656-5 = 50.9312 -> 50.93 s.
        assert_eq!(clip_starts(13_423_488, 48000)[0], 2_444_640);
        let c = clips(&vec![0.1f32; 8 * 44100], 44100);
        assert_eq!(c.len(), 5);
        assert!(c.iter().all(|v| v.len() == CLIP_N));
        assert_eq!(c[0][CLIP_N - 1], 0.0); // relleno con ceros tras 8 s
    }

    #[test]
    fn clap2_genre_posiciones_configurables_8_recortes_y_rms() {
        // Las 5 de siempre salen igual por la ruta generica.
        let n = 200 * 48000;
        assert_eq!(clip_starts_at(n, 48000, &POS), clip_starts(n, 48000).to_vec());
        // 8 recortes en el cuerpo: 12..88 % de 200 s menos 5 s.
        let s8: Vec<usize> = [19, 39, 61, 83, 105, 127, 149, 171].iter().map(|s| s * 48000).collect();
        assert_eq!(clip_starts_at(n, 48000, &POS8), s8);
        let c = clips_at(&vec![0.1f32; 20 * 44100], 44100, &POS8);
        assert_eq!(c.len(), 8);
        assert!(c.iter().all(|v| v.len() == CLIP_N));
        // RMS en dBFS: constante 0,5 -> -6,02 dB; silencio -> piso -120 dB.
        assert!((rms_dbfs(&vec![0.5f32; 1000]) + 6.0206).abs() < 1e-3);
        assert_eq!(rms_dbfs(&vec![0.0f32; 1000]), -120.0);
        assert_eq!(rms_dbfs(&[]), -120.0);
        // La union 5 + 8 queda ordenada y sin repetidos (13 posiciones).
        let u = posiciones_union(&[&POS, &POS8]);
        assert_eq!(u.len(), 13);
        assert!(u.windows(2).all(|w| w[0] < w[1]));
    }

    #[test]
    fn clap2_genre_json_minimo() {
        let v = mini_json::parse(r#" {"a":[1,-2.5e-3,3E2],"s":"Espa\u00f1ol \"x\"","o":{"t":true,"n":null}} "#).unwrap();
        let a = v.get("a").unwrap().arr().unwrap();
        assert_eq!(a.iter().map(|x| x.num().unwrap()).collect::<Vec<_>>(), vec![1.0, -0.0025, 300.0]);
        assert_eq!(v.get("s").unwrap().str(), Some("Español \"x\""));
        assert_eq!(v.get("o").unwrap().get("t").unwrap().boolean(), Some(true));
        assert_eq!(v.get("o").unwrap().get("n"), Some(&mini_json::V::Null));
        for bad in ["", "{", "[1,]", "{\"a\" 1}", "[1] x", "nul", "[1e999]"] {
            assert!(mini_json::parse(bad).is_err(), "deberia fallar: {bad:?}");
        }
    }

    fn head_json(w: &str, b: &str) -> String {
        format!(r#"{{"version":2,"modelo":{{"sha256":"abc"}},"umbrales":{{"alto":0.5,"medio":0.4}},"generos":["Salsa","Cumbia","Rock EN"],"b":{b},"W":{w}}}"#)
    }

    #[test]
    fn clap2_genre_cabecita_softmax_y_umbrales() {
        let h = Head::from_json(&head_json("[[1,0],[0,1],[0,0]]", "[0,0,0]")).unwrap();
        assert_eq!((h.version, h.dim(), h.model_sha256.as_str()), (2, 2, "abc"));
        let p = h.proba(&[2.0, 0.0]);
        assert!((p.iter().sum::<f32>() - 1.0).abs() < 1e-6);
        let e2 = 2f32.exp();
        assert!((p[0] - e2 / (e2 + 2.0)).abs() < 1e-6);
        let g = Guess::from_probs(p);
        assert_eq!((g.best, g.second), (0, 1)); // empate 1/2: gana el indice menor
        assert_eq!(h.nivel(0.50), "alto");
        assert_eq!(h.nivel(0.45), "medio");
        assert_eq!(h.nivel(0.39), "bajo");
        // Invalidas: dimensiones distintas, b corto, NaN.
        assert!(Head::from_json(&head_json("[[1,0],[0],[0,0]]", "[0,0,0]")).is_err());
        assert!(Head::from_json(&head_json("[[1,0],[0,1],[0,0]]", "[0,0]")).is_err());
        assert!(Head::from_json(r#"{"generos":["a"],"b":[0],"W":[[1]]}"#).is_err()); // sin umbrales
    }

    #[test]
    fn clap2_genre_cabecita_v3_recortes_y_agregado_desde_json() {
        // v2 sin bloque "recortes": las 5 posiciones y media de probabilidades.
        let h = Head::from_json(&head_json("[[1,0],[0,1],[0,0]]", "[0,0,0]")).unwrap();
        assert_eq!((h.posiciones.clone(), h.agregado, h.rms_descartar_db), (POS.to_vec(), Agregado::ProbMedia, None));
        // v2 real trae la descripcion larga del agregado: sigue siendo ProbMedia.
        let v2 = r#"{"version":2,"recortes":{"posiciones":[0.2,0.35,0.5,0.65,0.8],"agregado":"media_de_probabilidades_por_recorte"},"umbrales":{"alto":0.5,"medio":0.4},"generos":["a","b"],"b":[0,0],"W":[[1],[0]]}"#;
        let h = Head::from_json(v2).unwrap();
        assert_eq!((h.posiciones.clone(), h.agregado), (POS.to_vec(), Agregado::ProbMedia));
        let v3 = |rec: &str| format!(r#"{{"version":3,"recortes":{rec},"umbrales":{{"alto":0.5,"medio":0.4}},"generos":["a","b"],"b":[0,0],"W":[[1],[0]]}}"#);
        let h = Head::from_json(&v3(r#"{"posiciones":[0.12,0.22,0.33,0.44,0.55,0.66,0.77,0.88],"agregado":"media_de_embeddings_l2","rms_descartar_db":10}"#)).unwrap();
        assert_eq!((h.version, h.posiciones.clone(), h.agregado, h.rms_descartar_db), (3, POS8.to_vec(), Agregado::EmbMedia, Some(10.0)));
        assert_eq!(Head::from_json(&v3(r#"{"agregado":"media_de_log_probabilidades"}"#)).unwrap().agregado, Agregado::LogProbMedia);
        for bad in [r#"{"posiciones":[1.5]}"#, r#"{"posiciones":[]}"#, r#"{"agregado":"moda"}"#, r#"{"rms_descartar_db":-3}"#] {
            assert!(Head::from_json(&v3(bad)).is_err(), "{bad}");
        }
    }

    #[test]
    fn clap2_genre_agregado_prob_logprob_emb_y_descarte_rms() {
        let mut h = Head::from_json(&head_json("[[1,0],[0,1],[0,0]]", "[0,0,0]")).unwrap();
        let ce = |e: [f32; 2], r: f32| ClipEmb { pos: 0.5, rms_db: r, emb: e.to_vec() };
        let cl = vec![ce([2.0, 0.0], -12.0), ce([0.0, 2.0], -14.0)];
        let (pa, pb) = (h.proba(&[2.0, 0.0]), h.proba(&[0.0, 2.0]));
        // Media de probabilidades.
        let m = h.aggregate(&cl);
        for k in 0..3 {
            assert!((m[k] - (pa[k] + pb[k]) / 2.0).abs() < 1e-6);
        }
        // Media de log-probabilidades (media geometrica renormalizada).
        h.agregado = Agregado::LogProbMedia;
        let g: Vec<f32> = (0..3).map(|k| (pa[k] * pb[k]).sqrt()).collect();
        let gs: f32 = g.iter().sum();
        let m = h.aggregate(&cl);
        for k in 0..3 {
            assert!((m[k] - g[k] / gs).abs() < 1e-5);
        }
        // Media de embeddings L2: (2,0)+(0,2) -> (1,1)/sqrt2.
        h.agregado = Agregado::EmbMedia;
        let r = std::f32::consts::FRAC_1_SQRT_2;
        let m = h.aggregate(&cl);
        let want = h.proba(&[r, r]);
        for k in 0..3 {
            assert!((m[k] - want[k]).abs() < 1e-6);
        }
        // Descarte por RMS: el recorte 30 dB por debajo del mas fuerte no cuenta.
        h.rms_descartar_db = Some(10.0);
        let cl2 = vec![ce([2.0, 0.0], -12.0), ce([0.0, 2.0], -42.0)];
        let m = h.aggregate(&cl2);
        let want = h.proba(&[1.0, 0.0]);
        for k in 0..3 {
            assert!((m[k] - want[k]).abs() < 1e-6);
        }
        // Si todos son silencio se usan todos (nunca queda vacio).
        let cl3 = vec![ce([2.0, 0.0], -120.0), ce([0.0, 2.0], -120.0)];
        assert!((h.aggregate(&cl3).iter().sum::<f32>() - 1.0).abs() < 1e-5);
    }

    #[test]
    fn clap2_genre_tcon_canonico_para_los_13_generos() {
        let g = ["80s Dance/Disco/Synth", "Bachata", "Balada EN", "Balada ES", "Cumbia", "Merengue",
            "Nacional (Ecuador)", "Pop Latino", "Reggaeton", "Rock EN", "Rock ES", "Salsa", "Vallenato"];
        for x in g {
            assert!(tcon_label(x).is_some(), "{x}");
        }
        assert_eq!(tcon_label("Balada ES"), Some("Balada Español"));
        assert_eq!(tcon_label("otro"), None);
    }

    /// t534u (2026-12-04): `Fiesta` es un uso, no un genero musical: la
    /// cabecita nunca la trae, `tcon_label` no la conoce y el top-1 no puede
    /// ser Fiesta.
    #[test]
    fn clap2_genre_sin_clase_fiesta() {
        let h = |gen: &str| format!(r#"{{"version":3,"umbrales":{{"alto":0.5,"medio":0.4}},"generos":{gen},"b":[0,0],"W":[[1],[0]]}}"#);
        assert!(Head::from_json(&h(r#"["Salsa","Fiesta (mezcla)"]"#)).is_err(), "cabecita con Fiesta debe rechazarse");
        assert!(Head::from_json(&h(r#"["Salsa","fiesta"]"#)).is_err(), "Fiesta en cualquier grafia");
        assert!(Head::from_json(&h(r#"["Salsa","Cumbia"]"#)).is_ok());
        assert_eq!(tcon_label("Fiesta (mezcla)"), None);
        assert_eq!(tcon_label("Fiesta"), None);
        // Cabecita real (si esta la carpeta del modelo): sin Fiesta y su top-1 nunca es Fiesta.
        if let Some(d) = find_model_dir(None) {
            let m = Clap2Genre::load(&d).expect("carga");
            assert!(!m.head.generos.iter().any(|g| g.to_lowercase().contains("fiesta")), "{:?}", m.head.generos);
            let g = m.classify_pcm(&senal(48000, 30 * 48000), 48000).unwrap();
            assert!(!m.head.generos[g.best].to_lowercase().contains("fiesta"));
        }
    }

    /// Modelo real (solo si esta la carpeta: GMX_CLAP2_DIR o assets/models/clap2).
    #[test]
    fn clap2_genre_modelo_real_si_esta() {
        let Some(d) = find_model_dir(None) else {
            eprintln!("clap2_genre: modelo no disponible, prueba omitida");
            return;
        };
        let m = Clap2Genre::load(&d).expect("carga");
        assert_eq!(m.head.generos.len(), 13);
        let x = resample(&senal(48000, 480_000), 48000, SR);
        let e = m.embed(&x).unwrap();
        assert_eq!(e.len(), EMB_DIM);
        assert!((e.iter().map(|v| v * v).sum::<f32>() - 1.0).abs() < 1e-4);
        let g = m.classify_pcm(&senal(48000, 30 * 48000), 48000).unwrap();
        assert!((g.probs.iter().sum::<f32>() - 1.0).abs() < 1e-4 && g.p >= g.p2);
    }
}
