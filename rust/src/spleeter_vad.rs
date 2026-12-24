//! Detector offline de actividad vocal (VAD) para phraseGrid y DNA Mix.
//!
//! Modelo: Spleeter 2-stems `vocals.onnx` (Deezer, licencia MIT; export
//! `csukuangfj/sherpa-onnx-spleeter-2stems`, Apache-2.0; 37.50 MiB FP32;
//! SHA256 `bdc16ab6bf6117ddd4842c19e80e40e2be188fc555295064d424616b0224ac97`).
//! Motor: `rten` 0.24 (MIT/Apache-2.0, Rust puro, mismo motor que SCNet y
//! Beat This!, corre en Win/Mac/Android/iPhone sin DLLs C++ externas).
//!
//! Algoritmo validado en `spec_vad_phrasegrid_v1.md`:
//! - Audio 44.1 kHz estéreo f32, bloques de 512 cuadros STFT (524,288 muestras ≈ 11.89 s).
//! - STFT por canal: ventana Hann, n_fft = 4096, hop = 1024, magnitud sin normalizar.
//! - Conservar primeros 1024 bins (0..11,025 Hz) -> tensor [2, 1, 512, 1024].
//! - Relación de energía en banda vocal 300–4000 Hz (bins 28..372):
//!   `ratio[t] = mean_ch(sum y^2) / (mean_ch(sum x^2) + 1e-6)`, acotada a [0, 1].
//! - Rejilla de 0.5 s (mediana de frames en cada celda) + filtro de mediana de 1.5 s (3 celdas).
//! - Umbral binario `vocal_on = ratio_smooth >= 0.12`.

use rustfft::{num_complex::Complex, FftPlanner};
use std::fs::File;
use std::path::Path;
use std::sync::{Arc, Mutex, OnceLock};
use symphonia::core::audio::SampleBuffer;
use symphonia::core::codecs::{DecoderOptions, CODEC_TYPE_NULL};
use symphonia::core::errors::Error as SymError;
use symphonia::core::formats::FormatOptions;
use symphonia::core::io::MediaSourceStream;
use symphonia::core::meta::MetadataOptions;
use symphonia::core::probe::Hint;

pub const SR: u32 = 44100;
pub const N_FFT: usize = 4096;
pub const HOP: usize = 1024;
pub const BLOCK_FRAMES: usize = 512;
pub const KEEP_BINS: usize = 1024;
pub const VOCAL_BIN_LO: usize = 28; // ~301.5 Hz
pub const VOCAL_BIN_HI: usize = 372; // ~4005 Hz (exclusivo -> 28..=371)
pub const HOP_MS: u32 = 500;
pub const VOCAL_THRESH: f32 = 0.12;
pub const MIN_GAP_S: f64 = 4.0;
pub const MODEL_ID: &str = "spleeter-2stems-vocals";

/// Segmento RLE [start_s, end_s, mean_vocal_prob] en segundos.
#[derive(Clone, Debug, PartialEq)]
pub struct VocalSegment {
    pub start_s: f64,
    pub end_s: f64,
    pub mean_prob: f64,
}

/// Resultado del análisis VAD de una pista (compatible con vocalActivity de .gatomix.json).
#[derive(Clone, Debug)]
pub struct VocalActivityResult {
    pub dur_ms: u64,
    pub hop_ms: u32,
    pub thresh: f32,
    pub segments: Vec<VocalSegment>,
    pub intro_gap: Option<(f64, f64)>,
    pub out_60_80_gap: Option<(f64, f64)>,
    pub out_60_80_min_prob: Option<(f64, f64)>,
    pub out_60_90_gap: Option<(f64, f64)>,
}

/// Modelo Spleeter vocals.onnx cargado en rten.
pub struct RtenSpleeterVad {
    model: rten::Model,
    input: rten::NodeId,
    output: rten::NodeId,
    pool: Option<Arc<rten::ThreadPool>>,
    hann: Vec<f32>,
}

impl RtenSpleeterVad {
    pub fn load(path: &str) -> Result<Self, String> {
        if !Path::new(path).is_file() {
            return Err(format!("Modelo VAD no encontrado: {path}"));
        }
        let model = rten::Model::load_file(path)
            .map_err(|e| format!("Modelo VAD inválido ({path}): {e}"))?;
        let input = *model
            .input_ids()
            .first()
            .ok_or("Modelo VAD inválido: sin nodo de entrada")?;
        let output = *model
            .output_ids()
            .first()
            .ok_or("Modelo VAD inválido: sin nodo de salida")?;
        let hann = (0..N_FFT)
            .map(|i| 0.5 - 0.5 * (std::f64::consts::TAU * i as f64 / N_FFT as f64).cos())
            .map(|v| v as f32)
            .collect();
        Ok(Self {
            model,
            input,
            output,
            pool: None,
            hann,
        })
    }

    pub fn with_pool(mut self, pool: Arc<rten::ThreadPool>) -> Self {
        self.pool = Some(pool);
        self
    }

    /// Calcula el ratio vocal por cuadro STFT (hasta 512 cuadros) para un bloque
    /// de audio estéreo a 44.1 kHz. Si el bloque es más corto, rellena con ceros.
    pub fn infer_block_ratios(
        &self,
        left: &[f32],
        right: &[f32],
        valid_frames: usize,
    ) -> Result<Vec<f32>, String> {
        use rten_tensor::prelude::*;

        let frames = valid_frames.min(BLOCK_FRAMES);
        let total = 2 * BLOCK_FRAMES * KEEP_BINS;
        let mut x = vec![0.0f32; total];

        let mut planner = FftPlanner::<f32>::new();
        let fft = planner.plan_fft_forward(N_FFT);
        let mut buf = vec![Complex::new(0.0f32, 0.0f32); N_FFT];

        let channels = [left, right];
        for (ch, sig) in channels.iter().enumerate() {
            let ch_off = ch * BLOCK_FRAMES * KEEP_BINS;
            for f in 0..frames {
                let start = f * HOP;
                for i in 0..N_FFT {
                    let s = sig.get(start + i).copied().unwrap_or(0.0);
                    buf[i] = Complex::new(s * self.hann[i], 0.0);
                }
                fft.process(&mut buf);
                let row = &mut x[ch_off + f * KEEP_BINS..ch_off + (f + 1) * KEEP_BINS];
                for b in 0..KEEP_BINS {
                    row[b] = buf[b].norm();
                }
            }
        }

        let t = rten_tensor::NdTensor::from_data([2, 1, BLOCK_FRAMES, KEEP_BINS], x.clone());
        let mut opts = rten::RunOptions::default();
        opts.thread_pool = self.pool.clone();
        let mut outs = self
            .model
            .run(vec![(self.input, t.view().into())], &[self.output], Some(opts))
            .map_err(|e| format!("Spleeter VAD inferencia: {e}"))?;
        let v = outs.remove(0);
        let out: rten_tensor::Tensor<f32> = v
            .try_into()
            .map_err(|e| format!("Spleeter VAD salida no f32: {e:?}"))?;
        let y = out.to_vec();
        if y.len() < total {
            return Err(format!(
                "Spleeter VAD salida inesperada: {} floats (esperados >= {})",
                y.len(),
                total
            ));
        }

        let mut ratios = Vec::with_capacity(frames);
        for f in 0..frames {
            let mut ye = 0.0f64;
            let mut xe = 0.0f64;
            for ch in 0..2 {
                let base = ch * BLOCK_FRAMES * KEEP_BINS + f * KEEP_BINS;
                for b in VOCAL_BIN_LO..VOCAL_BIN_HI {
                    let yv = y[base + b] as f64;
                    let xv = x[base + b] as f64;
                    ye += yv * yv;
                    xe += xv * xv;
                }
            }
            ye *= 0.5;
            xe *= 0.5;
            let r = (ye / (xe + 1e-6)).clamp(0.0, 1.0) as f32;
            ratios.push(r);
        }
        Ok(ratios)
    }
}

static VAD_CACHE: OnceLock<Mutex<Option<(String, Arc<RtenSpleeterVad>)>>> = OnceLock::new();

pub fn get_or_load_vad(
    model_path: &str,
    pool: Option<Arc<rten::ThreadPool>>,
) -> Result<Arc<RtenSpleeterVad>, String> {
    let lock = VAD_CACHE.get_or_init(|| Mutex::new(None));
    let mut guard = lock.lock().map_err(|_| "VAD mutex envenenado".to_string())?;
    if let Some((ref p, ref m)) = *guard {
        if p == model_path {
            return Ok(Arc::clone(m));
        }
    }
    let mut loaded = RtenSpleeterVad::load(model_path)?;
    if let Some(p) = pool {
        loaded = loaded.with_pool(p);
    }
    let arc = Arc::new(loaded);
    *guard = Some((model_path.to_string(), Arc::clone(&arc)));
    Ok(arc)
}

/// Decodifica una pista con Symphonia a estéreo f32 (hasta 15 min) manteniendo
/// en RAM solo las ventanas útiles cuando se conoce la duración total.
pub fn decode_stereo_symphonia(input_path: &str) -> Result<(Vec<f32>, Vec<f32>, u32), String> {
    let file = File::open(input_path).map_err(|e| format!("Abrir audio: {e}"))?;
    let mss = MediaSourceStream::new(Box::new(file), Default::default());
    let mut hint = Hint::new();
    if let Some(ext) = Path::new(input_path).extension().and_then(|s| s.to_str()) {
        hint.with_extension(ext);
    }
    let probed = symphonia::default::get_probe()
        .format(
            &hint,
            mss,
            &FormatOptions::default(),
            &MetadataOptions::default(),
        )
        .map_err(|e| format!("Formato no reconocido: {e}"))?;
    let mut format = probed.format;
    let track = format
        .tracks()
        .iter()
        .find(|t| t.codec_params.codec != CODEC_TYPE_NULL)
        .ok_or("Sin pista de audio")?;
    let track_id = track.id;
    let params = track.codec_params.clone();
    let rate = params.sample_rate.ok_or("Sin frecuencia de muestreo")?;
    let mut decoder = symphonia::default::get_codecs()
        .make(&params, &DecoderOptions::default())
        .map_err(|e| format!("Decodificador: {e}"))?;

    let max_frames = (rate as usize).saturating_mul(900); // máx 15 min
    let cap = params
        .n_frames
        .map(|n| (n as usize).min(max_frames))
        .unwrap_or((rate as usize) * 240);
    let mut left: Vec<f32> = Vec::with_capacity(cap);
    let mut right: Vec<f32> = Vec::with_capacity(cap);

    while left.len() < max_frames {
        let packet = match format.next_packet() {
            Ok(p) => p,
            Err(_) => break,
        };
        if packet.track_id() != track_id {
            continue;
        }
        match decoder.decode(&packet) {
            Ok(decoded) => {
                let spec = *decoded.spec();
                let n_ch = spec.channels.count().max(1);
                let mut buf = SampleBuffer::<f32>::new(decoded.capacity() as u64, spec);
                buf.copy_interleaved_ref(decoded);
                for frame in buf.samples().chunks(n_ch) {
                    let l = frame[0];
                    let r = if n_ch >= 2 { frame[1] } else { l };
                    left.push(l);
                    right.push(r);
                    if left.len() >= max_frames {
                        break;
                    }
                }
            }
            Err(SymError::DecodeError(_)) => continue,
            Err(_) => break,
        }
    }
    if left.is_empty() {
        return Err("Sin audio decodificable".to_string());
    }
    Ok((left, right, rate))
}

/// Resample lineal sencillo a 44.1 kHz cuando el archivo no viene a 44.1 kHz.
pub fn resample_linear(input: &[f32], src_rate: u32, dst_rate: u32) -> Vec<f32> {
    if src_rate == dst_rate || input.is_empty() || src_rate == 0 {
        return input.to_vec();
    }
    let ratio = src_rate as f64 / dst_rate as f64;
    let out_len = ((input.len() as f64) / ratio).round().max(1.0) as usize;
    let mut out = Vec::with_capacity(out_len);
    let last = input.len() - 1;
    for i in 0..out_len {
        let pos = i as f64 * ratio;
        let idx = (pos as usize).min(last);
        let next = (idx + 1).min(last);
        let frac = (pos - idx as f64) as f32;
        out.push(input[idx] * (1.0 - frac) + input[next] * frac);
    }
    out
}

fn median_f32(vals: &mut [f32]) -> f32 {
    if vals.is_empty() {
        return 0.0;
    }
    vals.sort_by(|a, b| a.total_cmp(b));
    let mid = vals.len() / 2;
    if vals.len() % 2 == 1 {
        vals[mid]
    } else {
        0.5 * (vals[mid - 1] + vals[mid])
    }
}

/// Agrega ratios por frame STFT a celdas de 0.5 s tomando la mediana.
pub fn aggregate_to_grid(
    frame_ratios: &[(f64, f32)],
    dur_s: f64,
    hop_ms: u32,
) -> Vec<Option<f32>> {
    let step_s = hop_ms as f64 / 1000.0;
    let n_cells = ((dur_s / step_s).ceil() as usize).max(1);
    let mut buckets: Vec<Vec<f32>> = vec![Vec::new(); n_cells];
    for &(t_s, r) in frame_ratios {
        if t_s < 0.0 || t_s >= dur_s {
            continue;
        }
        let idx = ((t_s / step_s) as usize).min(n_cells - 1);
        buckets[idx].push(r);
    }
    buckets
        .into_iter()
        .map(|mut b| if b.is_empty() { None } else { Some(median_f32(&mut b)) })
        .collect()
}

/// Filtro de mediana de 1.5 s (3 celdas de 0.5 s) solo sobre celdas medidas.
pub fn smooth_grid_3(grid: &[Option<f32>]) -> Vec<Option<f32>> {
    let n = grid.len();
    let mut out = vec![None; n];
    for i in 0..n {
        let Some(c) = grid[i] else {
            continue;
        };
        let mut win = Vec::with_capacity(3);
        if i > 0 {
            if let Some(p) = grid[i - 1] {
                win.push(p);
            }
        }
        win.push(c);
        if i + 1 < n {
            if let Some(nx) = grid[i + 1] {
                win.push(nx);
            }
        }
        out[i] = Some(median_f32(&mut win));
    }
    out
}

/// Convierte la rejilla suavizada a segmentos RLE [start_s, end_s, mean_prob]
/// y calcula los huecos de intro (0–25 s) y salida (60–80 % y 60–90 %).
pub fn build_result_from_grid(
    smoothed: &[Option<f32>],
    dur_ms: u64,
    hop_ms: u32,
    thresh: f32,
) -> VocalActivityResult {
    let step_s = hop_ms as f64 / 1000.0;
    let dur_s = dur_ms as f64 / 1000.0;

    let mut segments: Vec<VocalSegment> = Vec::new();
    let mut cur_start: Option<usize> = None;
    let mut cur_on = false;
    let mut cur_sum = 0.0f64;
    let mut cur_cnt = 0usize;

    let flush = |start_idx: Option<usize>,
                 end_idx: usize,
                 sum: f64,
                 cnt: usize,
                 segs: &mut Vec<VocalSegment>| {
        if let Some(s) = start_idx {
            if cnt > 0 {
                let st = (s as f64 * step_s * 100.0).round() / 100.0;
                let en = ((end_idx as f64 * step_s).min(dur_s) * 100.0).round() / 100.0;
                let mp = ((sum / cnt as f64) * 1000.0).round() / 1000.0;
                if en > st {
                    segs.push(VocalSegment {
                        start_s: st,
                        end_s: en,
                        mean_prob: mp,
                    });
                }
            }
        }
    };

    for (i, cell) in smoothed.iter().enumerate() {
        match cell {
            None => {
                flush(cur_start, i, cur_sum, cur_cnt, &mut segments);
                cur_start = None;
                cur_sum = 0.0;
                cur_cnt = 0;
            }
            Some(p) => {
                let on = *p >= thresh;
                if cur_start.is_none() || on != cur_on {
                    flush(cur_start, i, cur_sum, cur_cnt, &mut segments);
                    cur_start = Some(i);
                    cur_on = on;
                    cur_sum = *p as f64;
                    cur_cnt = 1;
                } else {
                    cur_sum += *p as f64;
                    cur_cnt += 1;
                }
            }
        }
    }
    flush(cur_start, smoothed.len(), cur_sum, cur_cnt, &mut segments);

    let intro_gap = find_intro_gap(smoothed, step_s, dur_s, thresh);
    let lo60 = dur_s * 0.60;
    let hi80 = dur_s * 0.80;
    let hi90 = dur_s * 0.90;
    let out_60_80_gap = find_longest_gap(smoothed, step_s, lo60, hi80, thresh, MIN_GAP_S);
    let out_60_90_gap = find_longest_gap(smoothed, step_s, lo60, hi90, thresh, MIN_GAP_S);
    let out_60_80_min_prob = find_min_prob_window(smoothed, step_s, lo60, hi80, 4.0);

    VocalActivityResult {
        dur_ms,
        hop_ms,
        thresh,
        segments,
        intro_gap,
        out_60_80_gap,
        out_60_80_min_prob,
        out_60_90_gap,
    }
}

fn find_intro_gap(
    smoothed: &[Option<f32>],
    step_s: f64,
    dur_s: f64,
    thresh: f32,
) -> Option<(f64, f64)> {
    let max_t = 25.0f64.min(dur_s);
    let max_cells = (max_t / step_s).floor() as usize;
    if max_cells == 0 || smoothed.is_empty() {
        return None;
    }
    let check_start = 4.min(smoothed.len());
    for i in 0..check_start {
        match smoothed[i] {
            Some(p) if p >= thresh => return None,
            None => return None,
            _ => {}
        }
    }
    let mut end_cell = 0usize;
    for i in 0..max_cells.min(smoothed.len()) {
        match smoothed[i] {
            Some(p) if p < thresh => end_cell = i + 1,
            _ => break,
        }
    }
    let gap_end = (end_cell as f64 * step_s).min(max_t);
    if gap_end >= MIN_GAP_S {
        Some((0.0, (gap_end * 100.0).round() / 100.0))
    } else {
        None
    }
}

fn find_longest_gap(
    smoothed: &[Option<f32>],
    step_s: f64,
    lo_s: f64,
    hi_s: f64,
    thresh: f32,
    min_gap_s: f64,
) -> Option<(f64, f64)> {
    if hi_s <= lo_s || smoothed.is_empty() {
        return None;
    }
    let i_lo = ((lo_s / step_s).floor() as usize).min(smoothed.len());
    let i_hi = ((hi_s / step_s).ceil() as usize).min(smoothed.len());
    let mut best: Option<(f64, f64)> = None;
    let mut best_len = 0.0f64;
    let mut run_start: Option<usize> = None;

    for i in i_lo..=i_hi {
        let is_quiet = i < i_hi && matches!(smoothed[i], Some(p) if p < thresh);
        if is_quiet {
            if run_start.is_none() {
                run_start = Some(i);
            }
        } else if let Some(s) = run_start.take() {
            let a = (s as f64 * step_s).max(lo_s);
            let b = (i as f64 * step_s).min(hi_s);
            let len = b - a;
            if len >= min_gap_s && len > best_len {
                best_len = len;
                best = Some(((a * 100.0).round() / 100.0, (b * 100.0).round() / 100.0));
            }
        }
    }
    best
}

fn find_min_prob_window(
    smoothed: &[Option<f32>],
    step_s: f64,
    lo_s: f64,
    hi_s: f64,
    win_s: f64,
) -> Option<(f64, f64)> {
    if hi_s <= lo_s || smoothed.is_empty() {
        return None;
    }
    let win_cells = ((win_s / step_s).round() as usize).max(1);
    let i_lo = ((lo_s / step_s).floor() as usize).min(smoothed.len());
    let i_hi = ((hi_s / step_s).ceil() as usize).min(smoothed.len());
    if i_hi <= i_lo + win_cells {
        return None;
    }
    let mut best: Option<(f64, f64)> = None;
    for i in i_lo..=(i_hi - win_cells) {
        let mut sum = 0.0f64;
        let mut ok = true;
        for j in i..(i + win_cells) {
            if let Some(p) = smoothed[j] {
                sum += p as f64;
            } else {
                ok = false;
                break;
            }
        }
        if !ok {
            continue;
        }
        let mean = sum / win_cells as f64;
        if best.map_or(true, |(_, bp)| mean < bp) {
            let t = ((i as f64 * step_s) * 100.0).round() / 100.0;
            best = Some((t, (mean * 1000.0).round() / 1000.0));
        }
    }
    best
}

/// Analiza las ventanas útiles (0–36 s y 55–92 %, o completa si <= 105 s).
pub fn analyze_stereo_windows(
    vad: &RtenSpleeterVad,
    left_src: &[f32],
    right_src: &[f32],
    src_rate: u32,
) -> Result<VocalActivityResult, String> {
    if left_src.is_empty() || src_rate == 0 {
        return Err("Audio vacío para VAD".to_string());
    }
    let n_src = left_src.len().min(right_src.len());
    let dur_s = n_src as f64 / src_rate as f64;
    let dur_ms = (dur_s * 1000.0).round() as u64;

    let mut ranges: Vec<(f64, f64)> = Vec::new();
    let intro_end = 36.0f64.min(dur_s);
    let out_start = (dur_s * 0.55).max(0.0);
    let out_end = (dur_s * 0.92).min(dur_s);
    if out_start <= intro_end + 1.0 {
        ranges.push((0.0, out_end.max(intro_end)));
    } else {
        ranges.push((0.0, intro_end));
        if out_end > out_start + 1.0 {
            ranges.push((out_start, out_end));
        }
    }

    let block_samples_44k = BLOCK_FRAMES * HOP;
    let mut frame_ratios: Vec<(f64, f32)> = Vec::new();

    for (r_start_s, r_end_s) in ranges {
        let s0 = ((r_start_s * src_rate as f64).floor() as usize).min(n_src);
        let s1 = ((r_end_s * src_rate as f64).ceil() as usize).min(n_src);
        if s1 <= s0 {
            continue;
        }
        let l44 = resample_linear(&left_src[s0..s1], src_rate, SR);
        let r44 = resample_linear(&right_src[s0..s1], src_rate, SR);
        let seg_len = l44.len().min(r44.len());

        let mut offset = 0usize;
        while offset < seg_len {
            let rem = seg_len - offset;
            let valid_frames = ((rem + HOP - 1) / HOP).min(BLOCK_FRAMES);
            let slice_end = (offset + valid_frames * HOP + N_FFT).min(seg_len);
            let ratios = vad.infer_block_ratios(
                &l44[offset..slice_end],
                &r44[offset..slice_end],
                valid_frames,
            )?;
            let block_t0 = r_start_s + offset as f64 / SR as f64;
            for (fi, &rv) in ratios.iter().enumerate() {
                let t_s = block_t0 + (fi * HOP + N_FFT / 2) as f64 / SR as f64;
                frame_ratios.push((t_s, rv));
            }
            offset += block_samples_44k;
        }
    }

    let grid = aggregate_to_grid(&frame_ratios, dur_s, HOP_MS);
    let smoothed = smooth_grid_3(&grid);
    Ok(build_result_from_grid(&smoothed, dur_ms, HOP_MS, VOCAL_THRESH))
}

/// Decodifica y analiza una pista de audio usando el modelo cacheado en memoria.
pub fn analyze_file_cached(
    input_path: &str,
    model_path: &str,
    pool: Option<Arc<rten::ThreadPool>>,
) -> Result<VocalActivityResult, String> {
    let vad = get_or_load_vad(model_path, pool)?;
    let (l, r, rate) = decode_stereo_symphonia(input_path)?;
    analyze_stereo_windows(&vad, &l, &r, rate)
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn spleeter_vad_grid_and_rle_basic() {
        let mut g: Vec<Option<f32>> = vec![Some(0.50); 400];
        for i in 0..40 {
            g[i] = Some(0.02);
        }
        for i in 290..304 {
            g[i] = Some(0.03);
        }
        let sm = smooth_grid_3(&g);
        let res = build_result_from_grid(&sm, 200_000, HOP_MS, VOCAL_THRESH);
        assert_eq!(res.intro_gap, Some((0.0, 20.0)));
        assert_eq!(res.out_60_80_gap, Some((145.0, 152.0)));
        assert_eq!(res.segments.len(), 4);
    }

    #[test]
    fn spleeter_vad_extends_to_90_when_60_80_is_sung() {
        let mut g: Vec<Option<f32>> = vec![Some(0.45); 400];
        for i in 328..352 {
            g[i] = Some(0.03);
        }
        let sm = smooth_grid_3(&g);
        let res = build_result_from_grid(&sm, 200_000, HOP_MS, VOCAL_THRESH);
        assert_eq!(res.out_60_80_gap, None);
        assert_eq!(res.out_60_90_gap, Some((164.0, 176.0)));
    }

    #[test]
    #[ignore]
    fn spleeter_vad_reference_tracks_parity() {
        let model = Path::new("..\\assets\\models\\spleeter\\vocals.onnx");
        if !model.is_file() {
            return;
        }
        let refs = [
            (
                "Cold Heart",
                r"C:\Users\ASUS\Music\ReGenial\Actualidad Ingles\Pop\Elton John, Dua Lipa - Cold Heart.mp3",
            ),
            (
                "Las Guapas",
                r"C:\Users\ASUS\Music\ReGenial\Actualidad Espanol\Pop Latino\Alejandro Sanz - Las Guapas.mp3",
            ),
            (
                "Fulanito",
                r"C:\Users\ASUS\Music\ReGenial\Actualidad Espanol\Reggaeton\Becky-g - Fulanito.mp3",
            ),
            (
                "Andas En Mi Cabeza",
                r"C:\Users\ASUS\Music\ReGenial\Actualidad Espanol\Reggaeton\Chino Y Nacho - Andas En Mi Cabeza.mp3",
            ),
        ];
        for (name, p) in refs {
            if !Path::new(p).is_file() {
                continue;
            }
            let t0 = std::time::Instant::now();
            let res = analyze_file_cached(p, model.to_str().unwrap(), None)
                .expect("analisis VAD de referencia");
            let ms = t0.elapsed().as_millis();
            eprintln!(
                "REF {:20} | {:4}ms | dur={:.1}s | intro={:?} | out60_80={:?} | out60_90={:?} | segs={}",
                name,
                ms,
                res.dur_ms as f64 / 1000.0,
                res.intro_gap,
                res.out_60_80_gap,
                res.out_60_90_gap,
                res.segments.len()
            );
            if name == "Cold Heart" {
                assert!(res.intro_gap.is_some(), "Cold Heart debe detectar intro limpio");
            }
            if name == "Andas En Mi Cabeza" {
                assert!(res.intro_gap.is_none(), "Andas En Mi Cabeza canta en 0s");
            }
        }
    }

    #[test]
    #[ignore]
    fn spleeter_vad_audit_no_lyrics() {
        let model = Path::new("..\\assets\\models\\spleeter\\vocals.onnx");
        if !model.is_file() {
            return;
        }
        let tracks = [
            ("Farruko - Esta Vida", r"C:\Users\ASUS\Music\ReGenial\Actualidad Espanol\Reggaeton\Farruko - Esta Vida.mp3"),
            ("Mix Shakira", r"C:\Users\ASUS\Music\ReGenial\Actualidad Espanol\Pop Latino\Mix Shakira.mp3"),
            ("Rosalia - Despecha", r"C:\Users\ASUS\Music\ReGenial\Actualidad Espanol\Pop Latino\Rosalía - Despechá.mp3"),
            ("2 Unlimited - No Limit", r"C:\Users\ASUS\Music\ReGenial\Actualidad Ingles\Eurodance 90s\2 Unlimited - No Limit.mp3"),
        ];
        let mut with_60_80 = 0usize;
        let mut with_60_90 = 0usize;
        let mut with_intro = 0usize;
        for (name, p) in tracks {
            if !Path::new(p).is_file() {
                eprintln!("MISSING: {name}");
                continue;
            }
            let t0 = std::time::Instant::now();
            let res = analyze_file_cached(p, model.to_str().unwrap(), None).expect("VAD audit");
            let ms = t0.elapsed().as_millis();
            if res.intro_gap.is_some() { with_intro += 1; }
            if res.out_60_80_gap.is_some() { with_60_80 += 1; }
            if res.out_60_90_gap.is_some() { with_60_90 += 1; }
            eprintln!(
                "NO_LYR {:24} | {:5}ms | dur={:5.1}s | intro={:?} | out60_80={:?} | out60_90={:?} | segs={}",
                name,
                ms,
                res.dur_ms as f64 / 1000.0,
                res.intro_gap,
                res.out_60_80_gap,
                res.out_60_90_gap,
                res.segments.len()
            );
        }
        eprintln!("NO_LYR_SUMMARY: intro={with_intro}/4 out60_80={with_60_80}/4 out60_90={with_60_90}/4");
    }
}
