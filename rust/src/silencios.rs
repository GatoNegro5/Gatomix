#![allow(dead_code)]

//! Port Rust streaming del detector de silencios v1.1 (`silencios_core_v11.py`, GatoMix Lab).
//!
//! Entrada: PCM flotante por chunks arbitrarios (mono o intercalado multi-canal).
//! Salida: offsets de reproduccion (`start_s`, `end_s`), clasificacion de bordes y
//! silencios internos. No modifica audio ni retiene el PCM completo en memoria.

pub(crate) const WIN_S: f64 = 0.020;
pub(crate) const HOP_S: f64 = 0.010;
pub(crate) const REL_DB: f64 = 35.0;
pub(crate) const ABS_DB: f64 = -45.0;
pub(crate) const FLOOR_MARGIN_DB: f64 = 8.0;
pub(crate) const DIGITAL_DB: f64 = -80.0;
pub(crate) const MIN_EDGE_S: f64 = 0.30;
pub(crate) const MIN_INNER_S: f64 = 2.0;
pub(crate) const PREROLL_S: f64 = 0.050;
pub(crate) const POSTROLL_S: f64 = 0.100;
pub(crate) const FLAT_RANGE_DB: f64 = 8.0;
pub(crate) const FADE_SLOPE: f64 = 4.0;
pub(crate) const FADE_RISE_DB: f64 = 6.0;
pub(crate) const FADE_MIN_S: f64 = 0.30;
pub(crate) const TRANS_MAX_S: f64 = 15.0;
pub(crate) const EDGE_FLR_S: f64 = 0.20;

const ENERGY_EPS: f64 = 1e-12;
const MUTE_LREF_DB: f64 = -40.0;
const MEDIAN_WIN: usize = 5;
const MAX_FLOOR_GAP_FRAMES: usize = 5;

#[derive(Debug, Clone, PartialEq)]
pub(crate) struct InnerSilence {
    pub(crate) ini_s: f64,
    pub(crate) fin_s: f64,
    pub(crate) dur_s: f64,
    pub(crate) nivel_med_db: f64,
    pub(crate) tramo_bajo_ts_ini_s: f64,
    pub(crate) tramo_bajo_ts_fin_s: f64,
}

#[derive(Debug, Clone, PartialEq)]
pub(crate) struct SilenciosResult {
    pub(crate) dur_s: f64,
    pub(crate) start_s: f64,
    pub(crate) end_s: f64,
    pub(crate) lead_sil_s: f64,
    pub(crate) trail_sil_s: f64,
    pub(crate) lead_kind: &'static str,
    pub(crate) trail_kind: &'static str,
    pub(crate) lref_db: Option<f64>,
    pub(crate) ts_db: Option<f64>,
    pub(crate) lead_slope: Option<f64>,
    pub(crate) lead_floor_db: Option<f64>,
    pub(crate) trail_slope: Option<f64>,
    pub(crate) trail_floor_db: Option<f64>,
    pub(crate) inner: Vec<InnerSilence>,
}

/// Acumulador de energia por ventana de 20 ms / salto de 10 ms sin deriva numerica.
/// - Cuando `win == 2 * hop` (44.1 kHz, 48 kHz, etc.): suma exacta por sub-bloque de `hop`
///   muestras por canal; cada ventana es `prev_sub + cur_sub` sin restas incrementales.
/// - Cuando `win != 2 * hop`: anillo circular de `win` frames por canal con recalculo exacto
///   de suma de cuadrados en cada salto.
enum WindowAcc {
    SubBlocks {
        prev_sub_sq: Vec<f64>,
        cur_sub_sq: Vec<f64>,
        cur_sub_count: usize,
        has_prev: bool,
    },
    Ring {
        buf: Vec<f64>,
        pos: usize,
        filled: usize,
        since_hop: usize,
    },
}

pub(crate) struct SilenciosDetector {
    sr: u32,
    channels: usize,
    win: usize,
    hop: usize,
    total_frames: usize,
    partial_frame: Vec<f64>,
    acc: WindowAcc,
    levels: Vec<f64>,
}

impl SilenciosDetector {
    pub(crate) fn new(sample_rate: u32, channels: usize) -> Self {
        let ch = channels.max(1);
        let sr_f = sample_rate as f64;
        let win = if sample_rate == 0 {
            1
        } else {
            (WIN_S * sr_f).round().max(1.0) as usize
        };
        let hop = if sample_rate == 0 {
            1
        } else {
            (HOP_S * sr_f).round().max(1.0) as usize
        };
        let acc = if win == 2 * hop {
            WindowAcc::SubBlocks {
                prev_sub_sq: vec![0.0; ch],
                cur_sub_sq: vec![0.0; ch],
                cur_sub_count: 0,
                has_prev: false,
            }
        } else {
            WindowAcc::Ring {
                buf: vec![0.0; win * ch],
                pos: 0,
                filled: 0,
                since_hop: 0,
            }
        };
        Self {
            sr: sample_rate,
            channels: ch,
            win,
            hop,
            total_frames: 0,
            partial_frame: Vec::with_capacity(ch),
            acc,
            levels: Vec::new(),
        }
    }

    /// Alimenta muestras intercaladas `f32` en chunks de cualquier tamano.
    pub(crate) fn push_interleaved_f32(&mut self, samples: &[f32]) {
        for &s in samples {
            self.push_sample(s as f64);
        }
    }

    /// Alimenta muestras intercaladas `f64` en chunks de cualquier tamano.
    pub(crate) fn push_interleaved_f64(&mut self, samples: &[f64]) {
        for &s in samples {
            self.push_sample(s);
        }
    }

    #[inline]
    fn push_sample(&mut self, s: f64) {
        if self.channels == 1 {
            self.push_frame_mono(s);
            return;
        }
        self.partial_frame.push(s);
        if self.partial_frame.len() == self.channels {
            let mut frame = std::mem::take(&mut self.partial_frame);
            self.push_frame_slice(&frame);
            frame.clear();
            self.partial_frame = frame;
        }
    }

    #[inline]
    fn push_frame_mono(&mut self, s: f64) {
        let frame = [s];
        self.push_frame_slice(&frame);
    }

    fn push_frame_slice(&mut self, frame: &[f64]) {
        self.total_frames += 1;
        let win = self.win;
        let hop = self.hop;
        let ch = self.channels;
        match &mut self.acc {
            WindowAcc::SubBlocks {
                prev_sub_sq,
                cur_sub_sq,
                cur_sub_count,
                has_prev,
            } => {
                for c in 0..ch {
                    let v = frame[c];
                    cur_sub_sq[c] += v * v;
                }
                *cur_sub_count += 1;
                if *cur_sub_count == hop {
                    if *has_prev {
                        let mut max_e = 0.0_f64;
                        let inv_w = 1.0 / (win as f64);
                        for c in 0..ch {
                            let e = ((prev_sub_sq[c] + cur_sub_sq[c]).max(0.0)) * inv_w;
                            if e > max_e {
                                max_e = e;
                            }
                        }
                        self.levels.push(10.0 * (max_e.max(0.0) + ENERGY_EPS).log10());
                    }
                    for c in 0..ch {
                        prev_sub_sq[c] = cur_sub_sq[c];
                        cur_sub_sq[c] = 0.0;
                    }
                    *has_prev = true;
                    *cur_sub_count = 0;
                }
            }
            WindowAcc::Ring {
                buf,
                pos,
                filled,
                since_hop,
            } => {
                let base = *pos * ch;
                for c in 0..ch {
                    buf[base + c] = frame[c];
                }
                *pos = (*pos + 1) % win;
                if *filled < win {
                    *filled += 1;
                    if *filled == win {
                        let db = ring_window_db(buf, win, ch);
                        self.levels.push(db);
                        *since_hop = 0;
                    }
                } else {
                    *since_hop += 1;
                    if *since_hop == hop {
                        let db = ring_window_db(buf, win, ch);
                        self.levels.push(db);
                        *since_hop = 0;
                    }
                }
            }
        }
    }

    /// Memoria aproximada en bytes retenida por las estructuras del detector en streaming.
    pub(crate) fn memory_bytes(&self) -> usize {
        let mut bytes = std::mem::size_of::<Self>();
        bytes += self.partial_frame.capacity() * std::mem::size_of::<f64>();
        bytes += self.levels.capacity() * std::mem::size_of::<f64>();
        match &self.acc {
            WindowAcc::SubBlocks {
                prev_sub_sq,
                cur_sub_sq,
                ..
            } => {
                bytes += prev_sub_sq.capacity() * std::mem::size_of::<f64>();
                bytes += cur_sub_sq.capacity() * std::mem::size_of::<f64>();
            }
            WindowAcc::Ring { buf, .. } => {
                bytes += buf.capacity() * std::mem::size_of::<f64>();
            }
        }
        bytes
    }

    /// Finaliza el analisis y devuelve el resultado equivalente a `silencios_core_v11.detect`.
    pub(crate) fn finalize(mut self) -> SilenciosResult {
        if self.sr == 0 {
            return SilenciosResult {
                dur_s: 0.0,
                start_s: 0.0,
                end_s: 0.0,
                lead_sil_s: 0.0,
                trail_sil_s: 0.0,
                lead_kind: "too_short",
                trail_kind: "too_short",
                lref_db: None,
                ts_db: None,
                lead_slope: None,
                lead_floor_db: None,
                trail_slope: None,
                trail_floor_db: None,
                inner: Vec::new(),
            };
        }

        // Caso n < w (incluye vacio): paridad con frame_levels (1 cuadro).
        let eff_w = if self.total_frames < self.win {
            let w_eff = self.total_frames.max(1);
            if self.levels.is_empty() {
                let db = match &self.acc {
                    WindowAcc::SubBlocks {
                        prev_sub_sq,
                        cur_sub_sq,
                        has_prev,
                        ..
                    } => {
                        let mut max_e = 0.0_f64;
                        let inv_w = 1.0 / (w_eff as f64);
                        for c in 0..self.channels {
                            let s = cur_sub_sq[c] + if *has_prev { prev_sub_sq[c] } else { 0.0 };
                            let e = s.max(0.0) * inv_w;
                            if e > max_e {
                                max_e = e;
                            }
                        }
                        10.0 * (max_e.max(0.0) + ENERGY_EPS).log10()
                    }
                    WindowAcc::Ring { buf, filled, .. } => {
                        let mut max_e = 0.0_f64;
                        let inv_w = 1.0 / (w_eff as f64);
                        for c in 0..self.channels {
                            let mut s = 0.0_f64;
                            for i in 0..*filled {
                                let v = buf[i * self.channels + c];
                                s += v * v;
                            }
                            let e = s.max(0.0) * inv_w;
                            if e > max_e {
                                max_e = e;
                            }
                        }
                        10.0 * (max_e.max(0.0) + ENERGY_EPS).log10()
                    }
                };
                self.levels.push(db);
            }
            w_eff
        } else {
            self.win
        };

        detect_from_levels(&self.levels, self.total_frames, self.sr, eff_w, self.hop)
    }
}

fn ring_window_db(buf: &[f64], win: usize, ch: usize) -> f64 {
    let mut max_e = 0.0_f64;
    let inv_w = 1.0 / (win as f64);
    for c in 0..ch {
        let mut sum_sq = 0.0_f64;
        for i in 0..win {
            let v = buf[i * ch + c];
            sum_sq += v * v;
        }
        let e = sum_sq.max(0.0) * inv_w;
        if e > max_e {
            max_e = e;
        }
    }
    10.0 * (max_e.max(0.0) + ENERGY_EPS).log10()
}

fn round_dec(x: f64, dec: i32) -> f64 {
    let factor = 10_f64.powi(dec);
    let r = (x * factor).round() / factor;
    if r == 0.0 { 0.0 } else { r }
}

/// Percentil con interpolacion lineal (identico a `numpy.percentile` por defecto).
fn percentile_linear(vals: &[f64], q: f64) -> f64 {
    debug_assert!(!vals.is_empty());
    let mut sorted = vals.to_vec();
    sorted.sort_by(f64::total_cmp);
    let n = sorted.len();
    if n == 1 {
        return sorted[0];
    }
    let pos = (q / 100.0) * ((n - 1) as f64);
    let lo = pos.floor() as usize;
    let hi = pos.ceil() as usize;
    let frac = pos - (lo as f64);
    sorted[lo] + frac * (sorted[hi] - sorted[lo])
}

fn median(vals: &[f64]) -> f64 {
    percentile_linear(vals, 50.0)
}

fn slope(y: &[f64]) -> f64 {
    let n = y.len();
    if n < 3 {
        return 0.0;
    }
    let nf = n as f64;
    let tm = ((n - 1) as f64) * 0.5 * HOP_S;
    let ym = y.iter().sum::<f64>() / nf;
    let mut num = 0.0_f64;
    let mut den = 0.0_f64;
    for (i, &yi) in y.iter().enumerate() {
        let dt = (i as f64) * HOP_S - tm;
        den += dt * dt;
        num += dt * (yi - ym);
    }
    if den > 0.0 { num / den } else { 0.0 }
}

fn median_filter(y: &[f64], k: usize) -> Vec<f64> {
    let n = y.len();
    if n < k {
        return y.to_vec();
    }
    let p = k / 2;
    let mut out = Vec::with_capacity(n);
    let mut win = vec![0.0_f64; k];
    for i in 0..n {
        for j in 0..k {
            let idx = (i + j).saturating_sub(p).min(n - 1);
            win[j] = y[idx];
        }
        win.sort_by(f64::total_cmp);
        out.push(win[p]);
    }
    out
}

fn is_flat(seg: &[f64]) -> bool {
    if seg.is_empty() {
        return true;
    }
    (percentile_linear(seg, 90.0) - percentile_linear(seg, 10.0)) <= FLAT_RANGE_DB
}

fn detect_from_levels(
    levels: &[f64],
    total_frames: usize,
    sr: u32,
    w: usize,
    h: usize,
) -> SilenciosResult {
    let sr_f = sr as f64;
    let dur = (total_frames as f64) / sr_f;
    let k = levels.len();
    let mut res = SilenciosResult {
        dur_s: round_dec(dur, 3),
        start_s: 0.0,
        end_s: round_dec(dur, 3),
        lead_sil_s: 0.0,
        trail_sil_s: 0.0,
        lead_kind: "none",
        trail_kind: "none",
        lref_db: None,
        ts_db: None,
        lead_slope: None,
        lead_floor_db: None,
        trail_slope: None,
        trail_floor_db: None,
        inner: Vec::new(),
    };

    if k < 10 || dur < 1.0 {
        res.lead_kind = "too_short";
        res.trail_kind = "too_short";
        return res;
    }

    let lref = percentile_linear(levels, 95.0);
    let ts = (lref - REL_DB).min(ABS_DB);
    res.lref_db = Some(round_dec(lref, 2));
    res.ts_db = Some(round_dec(ts, 2));

    if lref < MUTE_LREF_DB {
        res.lead_kind = "pista_casi_muda";
        res.trail_kind = "pista_casi_muda";
        return res;
    }

    let silent: Vec<bool> = levels.iter().map(|&v| v < ts).collect();
    let lm = median_filter(levels, MEDIAN_WIN);
    let loud_thr = lref - 10.0;
    let nedge = ((EDGE_FLR_S / HOP_S).round().max(1.0)) as usize;
    let trans_max_frames = (TRANS_MAX_S / HOP_S) as usize;

    // ---------------- INICIO ----------------
    if silent[0] {
        let mut j = 0usize;
        while j < k && silent[j] {
            j += 1;
        }
        if j >= k {
            res.lead_kind = "all_silent";
        } else {
            let seg = &levels[..j];
            let t_sil_end = (j as f64) * HOP_S;
            let f_db = median(&levels[..nedge.min(j)]);
            let tf = f_db + FLOOR_MARGIN_DB; // sin clamp a -80 dBFS
            let mut jf = 0usize;
            while jf < j && levels[jf] <= tf {
                jf += 1;
            }
            let mut m = j;
            let lim = k.min(j + trans_max_frames);
            while m < lim && lm[m] < loud_thr {
                m += 1;
            }
            let sl = slope(&lm[j..(m + 1).min(k)]);
            let rise = lm[m.min(k - 1)] - lm[j];
            let tdur = ((m - j) as f64) * HOP_S;
            let fade_in = m < k && tdur >= FADE_MIN_S && sl >= FADE_SLOPE && rise >= FADE_RISE_DB;
            let flat = is_flat(seg);
            res.lead_slope = Some(round_dec(sl, 2));
            res.lead_floor_db = Some(round_dec(f_db, 1));

            let (mut kind, mut bnd) = if fade_in {
                if f_db <= DIGITAL_DB
                    && (jf as f64) * HOP_S >= MIN_EDGE_S
                    && is_flat(&levels[..jf])
                {
                    ("silencio_digital_antes_de_fade_in", (jf as f64) * HOP_S)
                } else {
                    ("fade_in", 0.0)
                }
            } else if flat {
                ("silencio", t_sil_end)
            } else if jf < j && is_flat(&levels[..jf]) && (jf as f64) * HOP_S >= MIN_EDGE_S {
                ("silencio", (jf as f64) * HOP_S)
            } else if f_db <= DIGITAL_DB
                && is_flat(&levels[..jf])
                && (jf as f64) * HOP_S >= MIN_EDGE_S
            {
                ("silencio_digital", (jf as f64) * HOP_S)
            } else {
                ("intro_suave_o_modulada", 0.0)
            };

            if bnd > 0.0 && bnd < MIN_EDGE_S {
                kind = "silencio_corto";
                bnd = 0.0;
            }
            res.lead_kind = kind;
            res.lead_sil_s = round_dec(bnd, 3);
            res.start_s = if bnd > 0.0 {
                round_dec((bnd - PREROLL_S).max(0.0), 3)
            } else {
                0.0
            };
        }
    }

    // ---------------- FINAL ----------------
    if silent[k - 1] {
        let mut j = k;
        while j > 0 && silent[j - 1] {
            j -= 1;
        }
        if j == 0 {
            res.trail_kind = "all_silent";
        } else {
            let seg = &levels[j..];
            let t_sil_start = (((j - 1) * h + w) as f64) / sr_f;
            let f_start = j.max(k.saturating_sub(nedge));
            let f_db = median(&levels[f_start..]);
            let tf = f_db + FLOOR_MARGIN_DB; // sin clamp a -80 dBFS

            let mut i = k - 1;
            let mut last_floor = k;
            let mut gap = 0usize;
            loop {
                if levels[i] <= tf {
                    last_floor = i;
                    gap = 0;
                } else {
                    gap += 1;
                    if gap > MAX_FLOOR_GAP_FRAMES {
                        break;
                    }
                }
                if i == j {
                    break;
                }
                i -= 1;
            }
            let mut kf = last_floor;
            let floor_start = if kf < k {
                ((kf * h) as f64) / sr_f
            } else {
                dur
            };

            let mut m = j - 1;
            let lim = (j - 1).saturating_sub(trans_max_frames);
            while m > lim && lm[m] < loud_thr {
                m -= 1;
            }
            let sl = slope(&lm[m..j]);
            res.trail_slope = Some(round_dec(sl, 2));
            res.trail_floor_db = Some(round_dec(f_db, 1));

            let flat_all = is_flat(seg);
            if kf < k {
                let back_step = (3.0 / HOP_S) as usize;
                while kf > j {
                    let a3 = j.max(kf.saturating_sub(back_step));
                    let prev = &levels[a3..kf];
                    if prev.len() < 30 {
                        break;
                    }
                    let tail_ref = &levels[kf..k.min(kf + 20)];
                    if is_flat(prev)
                        && slope(prev) > -2.0
                        && (median(prev) - median(tail_ref)) <= 12.0
                    {
                        kf = a3;
                        if a3 == j {
                            break;
                        }
                    } else {
                        break;
                    }
                }
            }
            let flat_floor = if kf < k {
                is_flat(&levels[kf..])
            } else {
                true
            };

            let (mut kind, mut bnd) = if flat_all {
                ("silencio", t_sil_start)
            } else if flat_floor && kf > j {
                ("silencio_tras_cola", floor_start)
            } else if flat_floor && kf == j {
                ("silencio", t_sil_start)
            } else {
                ("fade_out_hasta_el_final", dur)
            };

            if bnd < dur && (dur - bnd) < MIN_EDGE_S {
                kind = "silencio_corto";
                bnd = dur;
            }
            res.trail_kind = kind;
            res.trail_sil_s = round_dec(dur - bnd, 3);
            res.end_s = if bnd < dur {
                round_dec((bnd + POSTROLL_S).min(dur), 3)
            } else {
                round_dec(dur, 3)
            };
        }
    }

    // ---------------- INTERNOS ----------------
    let mut inner = Vec::new();
    let mut i = 0usize;
    while i < k {
        if silent[i] {
            let s0 = i;
            while i < k && silent[i] {
                i += 1;
            }
            let s1 = i;
            if s0 > 0 && s1 < k && ((s1 - s0) as f64) * HOP_S >= MIN_INNER_S {
                let seg = &levels[s0..s1];
                let f_db = percentile_linear(seg, 20.0);
                let tf = f_db + FLOOR_MARGIN_DB; // sin clamp a -80 dBFS
                let mut best: (usize, usize, usize) = (0, 0, 0);
                let mut a: Option<usize> = None;
                let mut gap = 0usize;
                let mut last = 0usize;
                for q in s0..=s1 {
                    let on = q < s1 && levels[q] <= tf;
                    if on {
                        if a.is_none() {
                            a = Some(q);
                        }
                        gap = 0;
                        last = q;
                    } else if let Some(start_a) = a {
                        gap += 1;
                        if gap > MAX_FLOOR_GAP_FRAMES || q == s1 {
                            let run_len = last - start_a + 1;
                            if run_len > best.0 {
                                best = (run_len, start_a, last + 1);
                            }
                            a = None;
                            gap = 0;
                        }
                    }
                }
                let (ln, a_idx, b_idx) = best;
                if ln > 0 {
                    let ca = (a_idx as f64) * HOP_S;
                    let cb = (((b_idx - 1) * h + w) as f64) / sr_f;
                    if (cb - ca) >= MIN_INNER_S && is_flat(&levels[a_idx..b_idx]) {
                        inner.push(InnerSilence {
                            ini_s: round_dec(ca, 3),
                            fin_s: round_dec(cb, 3),
                            dur_s: round_dec(cb - ca, 3),
                            nivel_med_db: round_dec(median(&levels[a_idx..b_idx]), 1),
                            tramo_bajo_ts_ini_s: round_dec((s0 as f64) * HOP_S, 3),
                            tramo_bajo_ts_fin_s: round_dec(
                                (((s1 - 1) * h + w) as f64) / sr_f,
                                3,
                            ),
                        });
                    }
                }
            }
        } else {
            i += 1;
        }
    }
    res.inner = inner;
    res
}

#[cfg(test)]
mod tests {
    use super::*;
    use std::f64::consts::TAU;

    fn sine_samples(sr: u32, dur_s: f64, freq_hz: f64, amp: f64) -> Vec<f64> {
        let n = (dur_s * sr as f64).round() as usize;
        (0..n)
            .map(|i| amp * (TAU * freq_hz * (i as f64) / (sr as f64)).sin())
            .collect()
    }

    fn db_to_amp_rms(db: f64) -> f64 {
        // Para senoide, amp_pico = sqrt(2) * rms, rms = 10^(db/20).
        2.0_f64.sqrt() * 10.0_f64.powf(db / 20.0)
    }

    #[test]
    fn cabeza_y_cola_piso_muy_bajo_sin_clamp_menos_80() {
        // Piso real ~ -96 dBFS (< -88 dBFS) seguido de sub-ruido a -84 dBFS (entre F+8=-88 y -80).
        // Sin clamp a -80, Tf = -96 + 8 = -88 dBFS, asi que el tramo a -84 dBFS NO entra al nucleo
        // de piso: el borde del nucleo de piso queda en 1.0 s (no 2.0 s).
        let sr = 48_000;
        let mut pcm = Vec::new();
        // Cabeza: 1.0 s a -96 dBFS + 1.0 s a -84 dBFS + 0.5 s a -60 dBFS (rango > 8 dB -> no plano)
        pcm.extend(sine_samples(sr, 1.0, 440.0, db_to_amp_rms(-96.0)));
        pcm.extend(sine_samples(sr, 1.0, 440.0, db_to_amp_rms(-84.0)));
        pcm.extend(sine_samples(sr, 0.5, 440.0, db_to_amp_rms(-60.0)));
        // Cuerpo musical: 4.0 s a -10 dBFS
        pcm.extend(sine_samples(sr, 4.0, 440.0, db_to_amp_rms(-10.0)));
        // Cola: 0.5 s a -60 dBFS + 1.0 s a -84 dBFS + 1.0 s a -96 dBFS
        pcm.extend(sine_samples(sr, 0.5, 440.0, db_to_amp_rms(-60.0)));
        pcm.extend(sine_samples(sr, 1.0, 440.0, db_to_amp_rms(-84.0)));
        pcm.extend(sine_samples(sr, 1.0, 440.0, db_to_amp_rms(-96.0)));

        let mut det = SilenciosDetector::new(sr, 1);
        det.push_interleaved_f64(&pcm);
        let res = det.finalize();

        assert!(
            res.lead_floor_db.unwrap() < -90.0,
            "piso inicial esperado < -90 dBFS, obtenido {:?}",
            res.lead_floor_db
        );
        assert!(
            res.trail_floor_db.unwrap() < -90.0,
            "piso final esperado < -90 dBFS, obtenido {:?}",
            res.trail_floor_db
        );
        // Sin clamp -80: el nucleo de piso inicial termina cerca de 1.0 s (NO 2.0 s).
        assert_eq!(res.lead_kind, "silencio");
        assert!(
            (res.lead_sil_s - 1.0).abs() <= 0.05,
            "lead_sil_s esperado ~1.0 s (Tf sin clamp -80), obtenido {}",
            res.lead_sil_s
        );
        // Sin clamp -80: el nucleo de piso final dura ~1.0 s (NO 2.0 s).
        assert_eq!(res.trail_kind, "silencio_tras_cola");
        assert!(
            (res.trail_sil_s - 1.0).abs() <= 0.05,
            "trail_sil_s esperado ~1.0 s (Tf sin clamp -80), obtenido {}",
            res.trail_sil_s
        );
    }

    #[test]
    fn pista_plana_vs_dinamica_rama_flat() {
        let sr = 48_000;
        // 1) Tramo inicial plano bajo Ts: 1.5 s constante a -70 dBFS (P90 - P10 = 0 <= 8 dB).
        let mut flat_pcm = Vec::new();
        flat_pcm.extend(sine_samples(sr, 1.5, 440.0, db_to_amp_rms(-70.0)));
        flat_pcm.extend(sine_samples(sr, 4.0, 440.0, db_to_amp_rms(-10.0)));
        let mut det_flat = SilenciosDetector::new(sr, 1);
        det_flat.push_interleaved_f64(&flat_pcm);
        let res_flat = det_flat.finalize();
        assert_eq!(res_flat.lead_kind, "silencio");
        assert!((res_flat.lead_sil_s - 1.5).abs() <= 0.05);

        // 2) Tramo inicial dinamico (P90 - P10 > 8 dB) sin nucleo de piso >= 0.30 s ni fade-in:
        // oscila entre -70 dBFS y -52 dBFS cada 0.10 s durante 1.6 s -> intro_suave_o_modulada.
        let mut dyn_pcm = Vec::new();
        for k in 0..16 {
            let db = if k % 2 == 0 { -52.0 } else { -70.0 };
            dyn_pcm.extend(sine_samples(sr, 0.1, 440.0, db_to_amp_rms(db)));
        }
        dyn_pcm.extend(sine_samples(sr, 4.0, 440.0, db_to_amp_rms(-10.0)));
        let mut det_dyn = SilenciosDetector::new(sr, 1);
        det_dyn.push_interleaved_f64(&dyn_pcm);
        let res_dyn = det_dyn.finalize();
        assert_eq!(res_dyn.lead_kind, "intro_suave_o_modulada");
        assert_eq!(res_dyn.start_s, 0.0);
        assert_eq!(res_dyn.lead_sil_s, 0.0);
    }

    #[test]
    fn cola_con_fade_gradual_reporta_trail_slope_sin_alterar_bordes() {
        let sr = 48_000;
        let mut pcm = Vec::new();
        // Cuerpo: 3.0 s a -10 dBFS
        pcm.extend(sine_samples(sr, 3.0, 440.0, db_to_amp_rms(-10.0)));
        // Fade-out gradual de -10 dBFS a -55 dBFS en 3.0 s (-15 dB/s)
        let n_fade = (3.0 * sr as f64) as usize;
        for i in 0..n_fade {
            let frac = (i as f64) / (n_fade as f64);
            let db = -10.0 - 45.0 * frac;
            let s = db_to_amp_rms(db) * (TAU * 440.0 * (i as f64) / (sr as f64)).sin();
            pcm.push(s);
        }
        // Silencio digital final de 1.5 s
        pcm.extend(vec![0.0; (1.5 * sr as f64) as usize]);

        let mut det = SilenciosDetector::new(sr, 1);
        det.push_interleaved_f64(&pcm);
        let res = det.finalize();

        let ts = res.trail_slope.expect("trail_slope debe reportarse");
        assert!(ts < -5.0, "trail_slope esperado negativo en fade-out, obtenido {ts}");
        assert_eq!(res.start_s, 0.0);
        assert_eq!(res.trail_kind, "silencio_tras_cola");
        // El piso digital empieza en 6.0 s -> end_s = 6.0 + 0.100 postroll = 6.1 s (sin influencia de trail_slope).
        assert!(
            (res.end_s - 6.1).abs() <= 0.05,
            "end_s esperado ~6.1 s, obtenido {}",
            res.end_s
        );
    }

    #[test]
    fn estabilidad_numerica_pico_seguido_de_silencio_largo() {
        let sr = 48_000;
        let mut det = SilenciosDetector::new(sr, 2);
        // 5.0 s de pico 1.0 intercalado en estereo (> 5% de 70 s para que P95 = 0 dBFS)
        let peak_block = vec![1.0_f64; sr as usize * 2];
        for _ in 0..5 {
            det.push_interleaved_f64(&peak_block);
        }
        // 65 s de silencio digital absoluto alimentados por bloques (sin Vec PCM completo)
        let zero_block = vec![0.0_f64; sr as usize * 2];
        for _ in 0..65 {
            det.push_interleaved_f64(&zero_block);
        }
        // Verificar que ningun nivel acumulado es NaN, Inf o positivo irreal
        assert!(det.levels.iter().all(|v| v.is_finite()));
        // Los cuadros del silencio largo deben ser exactamente -120.0 dBFS (10*log10(1e-12))
        let tail_min = det.levels[det.levels.len() - 100..]
            .iter()
            .copied()
            .fold(f64::INFINITY, f64::min);
        let tail_max = det.levels[det.levels.len() - 100..]
            .iter()
            .copied()
            .fold(f64::NEG_INFINITY, f64::max);
        assert!((tail_min - (-120.0)).abs() < 1e-9);
        assert!((tail_max - (-120.0)).abs() < 1e-9);

        let res = det.finalize();
        assert!(res.dur_s.is_finite() && res.start_s.is_finite() && res.end_s.is_finite());
        assert_eq!(res.trail_kind, "silencio");
        assert!((res.trail_sil_s - 65.0).abs() <= 0.05);
    }

    #[test]
    fn invarianza_por_chunking_impar_vs_bloque_unico() {
        let sr = 44_100;
        let ch = 2usize;
        // Estereo: 1.0 s silencio + 3.0 s tono + 2.5 s silencio interno + 2.0 s tono + 1.0 s silencio
        let mut mono = Vec::new();
        mono.extend(vec![0.0; sr as usize]);
        mono.extend(sine_samples(sr, 3.0, 440.0, 0.5));
        mono.extend(vec![0.0; (2.5 * sr as f64) as usize]);
        mono.extend(sine_samples(sr, 2.0, 660.0, 0.5));
        mono.extend(vec![0.0; sr as usize]);

        let mut stereo = Vec::with_capacity(mono.len() * ch);
        for s in mono {
            stereo.push(s as f32);
            stereo.push((s * 0.5) as f32);
        }

        let mut det_one = SilenciosDetector::new(sr, ch);
        det_one.push_interleaved_f32(&stereo);
        let res_one = det_one.finalize();

        // Chunks pequenos e impares (incluye cortar a mitad de frame estereo)
        let mut det_chunks = SilenciosDetector::new(sr, ch);
        let sizes = [1usize, 3, 7, 13, 31, 97, 257, 1021];
        let mut idx = 0usize;
        let mut si = 0usize;
        while idx < stereo.len() {
            let take = sizes[si % sizes.len()].min(stereo.len() - idx);
            det_chunks.push_interleaved_f32(&stereo[idx..idx + take]);
            idx += take;
            si += 1;
        }
        let res_chunks = det_chunks.finalize();

        assert_eq!(res_one, res_chunks);
        assert_eq!(res_one.inner.len(), 1);
        assert_eq!(res_one.lead_kind, "silencio");
        assert_eq!(res_one.trail_kind, "silencio");
    }

    #[test]
    fn cota_de_memoria_streaming_10_min_48khz() {
        let sr = 48_000u32;
        let ch = 2usize;
        let mut det = SilenciosDetector::new(sr, ch);
        // 1 s de bloque estereo reutilizado 600 veces (10 min = 600 s, sin Vec PCM completo).
        let one_sec_tone: Vec<f32> = (0..sr as usize)
            .flat_map(|i| {
                let s = (0.25 * (TAU * 440.0 * (i as f64) / (sr as f64)).sin()) as f32;
                [s, s]
            })
            .collect();
        let one_sec_zero = vec![0.0_f32; sr as usize * ch];

        // 2 s silencio inicial + 596 s tono + 2 s silencio final = 600 s
        det.push_interleaved_f32(&one_sec_zero);
        det.push_interleaved_f32(&one_sec_zero);
        for _ in 0..596 {
            det.push_interleaved_f32(&one_sec_tone);
        }
        det.push_interleaved_f32(&one_sec_zero);
        det.push_interleaved_f32(&one_sec_zero);

        let mem_bytes = det.memory_bytes();
        // ~60,000 cuadros f64 (~480 KB, con capacidad Vec < 1 MB), muy por debajo de 10 MB.
        assert!(
            mem_bytes < 10 * 1024 * 1024,
            "memoria streaming excede 10 MB: {mem_bytes} bytes"
        );
        eprintln!("SILENCIOS_MEM_10MIN_48KHZ_BYTES={mem_bytes}");

        let res = det.finalize();
        assert_eq!(res.dur_s, 600.0);
        assert_eq!(res.lead_kind, "silencio");
        assert_eq!(res.trail_kind, "silencio");
    }

    #[test]
    fn casos_borde_v11() {
        // 1) Vacio
        let r_empty = SilenciosDetector::new(48_000, 2).finalize();
        assert_eq!(r_empty.lead_kind, "too_short");
        assert_eq!(r_empty.trail_kind, "too_short");
        assert_eq!(r_empty.dur_s, 0.0);

        // 2) Menor a 20 ms (10 ms a 44.1 kHz)
        let mut d_short = SilenciosDetector::new(44_100, 1);
        d_short.push_interleaved_f64(&sine_samples(44_100, 0.010, 440.0, 0.5));
        let r_short = d_short.finalize();
        assert_eq!(r_short.lead_kind, "too_short");
        assert_eq!(r_short.trail_kind, "too_short");

        // 3) Todo silencio digital (3 s a 44.1 kHz) -> Lref = -120 < -40 -> pista_casi_muda
        let mut d_zero = SilenciosDetector::new(44_100, 1);
        d_zero.push_interleaved_f64(&vec![0.0; 44_100 * 3]);
        let r_zero = d_zero.finalize();
        assert_eq!(r_zero.lead_kind, "pista_casi_muda");
        assert_eq!(r_zero.trail_kind, "pista_casi_muda");
        assert_eq!(r_zero.lref_db, Some(-120.0));

        // 4) Paridad basica 44.1 kHz y 48 kHz
        for sr in [44_100u32, 48_000u32] {
            let mut pcm = Vec::new();
            pcm.extend(vec![0.0; sr as usize]);
            pcm.extend(sine_samples(sr, 3.0, 440.0, 0.5));
            pcm.extend(vec![0.0; sr as usize]);
            let mut d = SilenciosDetector::new(sr, 1);
            d.push_interleaved_f64(&pcm);
            let r = d.finalize();
            assert_eq!(r.lead_kind, "silencio");
            assert_eq!(r.trail_kind, "silencio");
            assert!((r.start_s - 0.95).abs() <= 0.05, "sr={sr} start_s={}", r.start_s);
            assert!((r.end_s - 4.10).abs() <= 0.05, "sr={sr} end_s={}", r.end_s);
        }

        // 5) Ruta Ring (win != 2 * hop): ej. sr = 125 Hz -> win = round(2.5) = 3, hop = round(1.25) = 1
        let sr_odd = 125u32;
        let mut pcm_odd = Vec::new();
        pcm_odd.extend(vec![0.0; sr_odd as usize]);
        pcm_odd.extend(sine_samples(sr_odd, 3.0, 20.0, 0.5));
        pcm_odd.extend(vec![0.0; sr_odd as usize]);
        let mut d_odd = SilenciosDetector::new(sr_odd, 1);
        d_odd.push_interleaved_f64(&pcm_odd);
        let r_odd = d_odd.finalize();
        assert_eq!(r_odd.lead_kind, "silencio");
        assert_eq!(r_odd.trail_kind, "silencio");
    }
}
