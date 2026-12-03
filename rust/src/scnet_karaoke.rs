//! Karaoke IA (`_K`): SCNet estandar int8 (Tong et al., ICASSP 2024; pesos
//! MIT, export ONNX de audiojs MIT) sobre `rten` 0.24 (MIT/Apache, Rust puro,
//! el mismo motor de Beat This!). Corre igual en las 4 plataformas.
//!
//! Tuberia (igual a la referencia `sep2.py`, 2 pasadas con ventana Hann):
//! - Normaliza la mezcla con la media y la desviacion (ddof = 1) del mono de
//!   TODA la pista (primera pasada de decodificacion, `Stats`).
//! - Bordes reflejados de `border` muestras a cada lado; ventanas de `seg`
//!   muestras (11 s) con paso `seg / 2`.
//! - Por ventana: STFT n = 4096, hop = 1024, ventana rectangular, 1/sqrt(n),
//!   centrada con reflejo; 476 cuadros; entrada [1, 4, 2049, 476]
//!   (L re, L im, R re, R im); salida [1, 16, 2049, 476] = 4 stems x 2 canales
//!   x (re, im). Stems: 0 bateria, 1 bajo, 2 otros, 3 voz.
//! - Instrumental = bateria + bajo + otros (suma en el espectro: la ISTFT es
//!   lineal); voz = stem 3.
//! - Solape con Hann `0.5 - 0.5 cos(2 pi (i + 0.5) / seg)` (piso 1e-3),
//!   dividido por la suma de pesos y multiplicado por la desviacion.
//!
//! Streaming: en RAM quedan solo las muestras de una ventana y su solape; la
//! salida sale en cuanto ninguna ventana futura la toca.

use std::sync::Arc;

/// Frecuencia de trabajo del modelo.
pub const SR: u32 = 44100;
/// Nombre de la entrada del ONNX de SCNet.
pub const INPUT_NAME: &str = "mix_spec";
/// Stem de la voz en la salida (0 bateria, 1 bajo, 2 otros, 3 voz).
pub const VOCALS: usize = 3;
/// Numero de stems de la salida.
pub const STEMS: usize = 4;
/// Piso de la ventana Hann (sin ceros: los bordes siguen contando).
pub const HANN_FLOOR: f32 = 1e-3;

/// Geometria de la separacion. `SCNET` es la de produccion; las pruebas usan
/// una pequena con la misma logica.
#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub struct Geom {
    pub n_fft: usize,
    pub hop: usize,
    pub frames: usize,
    pub seg: usize,
}

/// SCNet estandar: n = 4096, hop = 1024, 476 cuadros, ventana de 485100 (11 s).
pub const SCNET: Geom = Geom {
    n_fft: 4096,
    hop: 1024,
    frames: 476,
    seg: 485100,
};

impl Geom {
    pub fn bins(&self) -> usize {
        self.n_fft / 2 + 1
    }
    /// Paso entre ventanas: 2 pasadas.
    pub fn step(&self) -> usize {
        self.seg / 2
    }
    /// Borde reflejado a cada lado de la pista.
    pub fn border(&self) -> usize {
        self.seg - self.step()
    }
    /// Largo de la senal que entra a la STFT (ventana + ceros).
    pub fn padded(&self) -> usize {
        self.seg.max((self.frames - 1) * self.hop)
    }
    /// Floats de la entrada del modelo: [1, 4, bins, frames].
    pub fn in_len(&self) -> usize {
        4 * self.bins() * self.frames
    }
    /// Floats de la salida del modelo: [1, 16, bins, frames].
    pub fn out_len(&self) -> usize {
        2 * 2 * STEMS * self.bins() * self.frames
    }
    fn scale(&self) -> f32 {
        1.0 / (self.n_fft as f32).sqrt()
    }
}

/// Indice reflejado como `numpy.pad(mode="reflect")` (sin repetir el borde).
pub fn refl(i: i64, n: usize) -> usize {
    if n <= 1 {
        return 0;
    }
    let per = 2 * (n as i64 - 1);
    let m = i.rem_euclid(per);
    if m < n as i64 {
        m as usize
    } else {
        (per - m) as usize
    }
}

/// Peso Hann simetrico de la muestra `i` de una ventana de `seg`.
pub fn hann(i: usize, seg: usize) -> f32 {
    let w = 0.5 - 0.5 * (std::f64::consts::TAU * (i as f64 + 0.5) / seg as f64).cos();
    (w as f32).max(HANN_FLOOR)
}

/// Inicios de las ventanas sobre una senal (ya con bordes) de `m` muestras.
pub fn segment_starts(m: usize, g: &Geom) -> Vec<usize> {
    let mut v = Vec::new();
    let mut s = 0usize;
    loop {
        v.push(s);
        if s + g.seg >= m {
            break;
        }
        s += g.step();
    }
    v
}

/// Media y desviacion (ddof = 1, + 1e-8) del mono de toda la pista.
#[derive(Clone, Copy, Debug, PartialEq)]
pub struct Stats {
    pub n: usize,
    pub mean: f64,
    pub std: f64,
}

/// Acumulador de `Stats` (Welford, f64).
#[derive(Default)]
pub struct StatsAcc {
    n: u64,
    mean: f64,
    m2: f64,
}

impl StatsAcc {
    pub fn push(&mut self, l: f32, r: f32) {
        let x = 0.5 * (l as f64 + r as f64);
        self.n += 1;
        let d = x - self.mean;
        self.mean += d / self.n as f64;
        self.m2 += d * (x - self.mean);
    }
    pub fn finish(&self) -> Stats {
        let var = if self.n > 1 {
            self.m2 / (self.n - 1) as f64
        } else {
            0.0
        };
        Stats {
            n: self.n as usize,
            mean: self.mean,
            std: var.max(0.0).sqrt() + 1e-8,
        }
    }
}

/// Primera pasada: consume la fuente y devuelve sus `Stats`.
pub fn stats_from(
    next: &mut dyn FnMut() -> Result<Option<Vec<(f32, f32)>>, String>,
) -> Result<Stats, String> {
    let mut acc = StatsAcc::default();
    while let Some(p) = next()? {
        for (l, r) in p {
            acc.push(l, r);
        }
    }
    Ok(acc.finish())
}

type C32 = rustfft::num_complex::Complex32;

/// STFT/ISTFT de SCNet (ventana rectangular, 1/sqrt(n), centrada con reflejo).
pub struct Stft {
    g: Geom,
    fwd: Arc<dyn rustfft::Fft<f32>>,
    inv: Arc<dyn rustfft::Fft<f32>>,
    buf: Vec<C32>,
    pad: Vec<f32>,
}

impl Stft {
    pub fn new(g: Geom) -> Self {
        let mut p = rustfft::FftPlanner::<f32>::new();
        Stft {
            g,
            fwd: p.plan_fft_forward(g.n_fft),
            inv: p.plan_fft_inverse(g.n_fft),
            buf: vec![C32::new(0.0, 0.0); g.n_fft],
            pad: Vec::new(),
        }
    }

    /// `x` (<= padded muestras; el resto son ceros) -> `re`/`im` [bins][frames].
    pub fn forward(&mut self, x: &[f32], re: &mut [f32], im: &mut [f32]) {
        let g = self.g;
        let (n, half, len, t_n, f_n) = (g.n_fft, g.n_fft / 2, g.padded(), g.frames, g.bins());
        let sc = g.scale();
        self.pad.clear();
        self.pad.extend((0..len + n).map(|k| {
            let j = refl(k as i64 - half as i64, len);
            if j < x.len() {
                x[j]
            } else {
                0.0
            }
        }));
        for t in 0..t_n {
            let fr = &self.pad[t * g.hop..t * g.hop + n];
            for (b, &v) in self.buf.iter_mut().zip(fr) {
                *b = C32::new(v, 0.0);
            }
            self.fwd.process(&mut self.buf);
            for f in 0..f_n {
                re[f * t_n + t] = self.buf[f].re * sc;
                im[f * t_n + t] = self.buf[f].im * sc;
            }
        }
    }

    /// Inversa del espectro `spec(f, t) -> (re, im)` (ya escalado como sale del
    /// modelo); escribe las primeras `out.len()` (<= seg) muestras.
    pub fn inverse(&mut self, spec: &dyn Fn(usize, usize) -> (f32, f32), out: &mut [f32]) {
        let g = self.g;
        let (n, half, hop, t_n, f_n) = (g.n_fft, g.n_fft / 2, g.hop, g.frames, g.bins());
        let k = 1.0 / (g.scale() * n as f32);
        let len = out.len();
        for o in out.iter_mut() {
            *o = 0.0;
        }
        for t in 0..t_n {
            // Muestras de salida que toca el cuadro t: posiciones t*hop..t*hop+n
            // del OLA, menos `half` del centrado.
            let lo = (t * hop).max(half);
            let hi = (t * hop + n).min(half + len);
            if lo >= hi {
                continue;
            }
            for b in self.buf.iter_mut() {
                *b = C32::new(0.0, 0.0);
            }
            for f in 0..f_n {
                let (r, i) = spec(f, t);
                let c = C32::new(r, i);
                self.buf[f] = c;
                if f > 0 && f < n - f {
                    self.buf[n - f] = c.conj();
                }
            }
            self.inv.process(&mut self.buf);
            for q in lo..hi {
                out[q - half] += self.buf[q - t * hop].re * k;
            }
        }
        for (j, o) in out.iter_mut().enumerate() {
            let c = frames_covering(j + half, &g);
            if c > 0 {
                *o /= c as f32;
            } else {
                *o = 0.0;
            }
        }
    }
}

/// Cuantos cuadros cubren la posicion `q` del OLA (ventana rectangular).
fn frames_covering(q: usize, g: &Geom) -> usize {
    let t_max = (q / g.hop).min(g.frames - 1);
    let t_min = if q + 1 > g.n_fft {
        (q + 1 - g.n_fft + g.hop - 1) / g.hop
    } else {
        0
    };
    if t_max >= t_min {
        t_max - t_min + 1
    } else {
        0
    }
}

/// Muestras normalizadas de la pista (indices de la pista sin bordes), con
/// las viejas ya soltadas.
struct Window {
    l: std::collections::VecDeque<f32>,
    r: std::collections::VecDeque<f32>,
    base: usize,
    eof: bool,
}

impl Window {
    fn loaded(&self) -> usize {
        self.base + self.l.len()
    }

    fn fill(
        &mut self,
        upto: usize,
        next: &mut dyn FnMut() -> Result<Option<Vec<(f32, f32)>>, String>,
        st: &Stats,
    ) -> Result<(), String> {
        while !self.eof && self.loaded() < upto {
            match next()? {
                Some(p) => {
                    for (l, r) in p {
                        self.l.push_back(((l as f64 - st.mean) / st.std) as f32);
                        self.r.push_back(((r as f64 - st.mean) / st.std) as f32);
                    }
                }
                None => self.eof = true,
            }
        }
        Ok(())
    }

    fn get(&self, c: usize, i: usize) -> Result<f32, String> {
        if i < self.base {
            return Err(format!("SCNet: muestra {i} ya soltada (base {})", self.base));
        }
        let q = if c == 0 { &self.l } else { &self.r };
        // Fuente mas corta que la primera pasada: ceros.
        Ok(q.get(i - self.base).copied().unwrap_or(0.0))
    }

    fn drop_before(&mut self, i: usize) {
        let k = i.saturating_sub(self.base).min(self.l.len());
        self.l.drain(..k);
        self.r.drain(..k);
        self.base += k;
    }
}

/// Separacion en streaming. `next` entrega PCM estereo a `SR` (la misma
/// fuente que midio `stats`); `infer` es el modelo ([1,4,bins,frames] ->
/// [1,16,bins,frames]); `out(inst, voz)` recibe trozos entrelazados L/R del
/// instrumental y, con `want_vocals`, de la voz (vacio si no). `cancel` se
/// mira antes de cada ventana; `progress` recibe las muestras ya emitidas.
/// Devuelve las muestras por canal emitidas (= `stats.n`).
#[allow(clippy::too_many_arguments)]
pub fn separate(
    g: &Geom,
    stats: &Stats,
    next: &mut dyn FnMut() -> Result<Option<Vec<(f32, f32)>>, String>,
    infer: &mut dyn FnMut(&[f32]) -> Result<Vec<f32>, String>,
    want_vocals: bool,
    out: &mut dyn FnMut(&[f32], &[f32]) -> Result<(), String>,
    cancel: &dyn Fn() -> bool,
    progress: &mut dyn FnMut(usize),
) -> Result<usize, String> {
    let n = stats.n;
    if n < SR as usize {
        return Err("Pista demasiado corta".to_string());
    }
    let (seg, border) = (g.seg, g.border());
    let wide = n > 2 * border;
    let (m, off) = if wide { (n + 2 * border, border) } else { (n, 0) };
    let starts = segment_starts(m, g);
    let (f_n, t_n) = (g.bins(), g.frames);
    let plane = f_n * t_n;
    let std = stats.std as f32;

    let mut src = Window {
        l: Default::default(),
        r: Default::default(),
        base: 0,
        eof: false,
    };
    let xn_index = |i: usize| -> usize {
        if wide {
            refl(i as i64 - border as i64, n)
        } else {
            i
        }
    };
    let mut stft = Stft::new(*g);
    let mut segbuf = [vec![0f32; seg], vec![0f32; seg]];
    let mut input = vec![0f32; g.in_len()];
    let mut y = vec![0f32; seg];
    // Acumuladores sobre la senal con bordes, desde `abase`.
    let mut acc_i: [Vec<f32>; 2] = [Vec::new(), Vec::new()];
    let mut acc_v: [Vec<f32>; 2] = [Vec::new(), Vec::new()];
    let mut wsum: Vec<f32> = Vec::new();
    let mut abase = 0usize;
    let mut emitted = off;
    let end = off + n;
    let mut chunk_i: Vec<f32> = Vec::new();
    let mut chunk_v: Vec<f32> = Vec::new();

    for (k, &st) in starts.iter().enumerate() {
        if cancel() {
            return Err("Cancelado".to_string());
        }
        let ln = seg.min(m - st);
        let upto = if wide {
            (st + seg).saturating_sub(border).max(border + 1).min(n)
        } else {
            n
        };
        src.fill(upto, next, stats)?;
        let reflect = 2 * ln > seg;
        for j in 0..seg {
            let i = if j < ln {
                Some(st + j)
            } else if reflect {
                Some(st + refl(j as i64, ln))
            } else {
                None
            };
            for c in 0..2 {
                segbuf[c][j] = match i {
                    Some(i) => src.get(c, xn_index(i))?,
                    None => 0.0,
                };
            }
        }
        for c in 0..2 {
            let (a, b) = input[2 * c * plane..(2 * c + 2) * plane].split_at_mut(plane);
            stft.forward(&segbuf[c], a, b);
        }
        let o = infer(&input)?;
        if o.len() != g.out_len() {
            return Err(format!(
                "SCNet: salida de {} floats, se esperaban {}",
                o.len(),
                g.out_len()
            ));
        }
        // Crece los acumuladores hasta st + ln.
        let need = st + ln - abase;
        if wsum.len() < need {
            wsum.resize(need, 0.0);
            for c in 0..2 {
                acc_i[c].resize(need, 0.0);
                if want_vocals {
                    acc_v[c].resize(need, 0.0);
                }
            }
        }
        let w0 = st - abase;
        for j in 0..ln {
            wsum[w0 + j] += hann(j, seg);
        }
        // plano (stem s, canal c, re=0/im=1) = 2*(s*2 + c) + ri
        let pl = |s: usize, c: usize, ri: usize| (2 * (s * 2 + c) + ri) * plane;
        for c in 0..2 {
            let (r0, r1, r2) = (pl(0, c, 0), pl(1, c, 0), pl(2, c, 0));
            let (i0, i1, i2) = (pl(0, c, 1), pl(1, c, 1), pl(2, c, 1));
            stft.inverse(
                &|f, t| {
                    let q = f * t_n + t;
                    (o[r0 + q] + o[r1 + q] + o[r2 + q], o[i0 + q] + o[i1 + q] + o[i2 + q])
                },
                &mut y[..ln],
            );
            for j in 0..ln {
                acc_i[c][w0 + j] += y[j] * hann(j, seg);
            }
            if want_vocals {
                let (rv, iv) = (pl(VOCALS, c, 0), pl(VOCALS, c, 1));
                stft.inverse(&|f, t| (o[rv + f * t_n + t], o[iv + f * t_n + t]), &mut y[..ln]);
                for j in 0..ln {
                    acc_v[c][w0 + j] += y[j] * hann(j, seg);
                }
            }
        }
        drop(o);
        // Lo anterior a la proxima ventana ya no cambia.
        let fin = starts.get(k + 1).copied().unwrap_or(m);
        let upto_out = fin.min(end);
        if upto_out > emitted {
            chunk_i.clear();
            chunk_v.clear();
            for i in emitted..upto_out {
                let a = i - abase;
                let d = wsum[a].max(1e-12);
                for c in 0..2 {
                    let v = acc_i[c][a] / d * std;
                    chunk_i.push(if v.is_finite() { v } else { 0.0 });
                    if want_vocals {
                        let v = acc_v[c][a] / d * std;
                        chunk_v.push(if v.is_finite() { v } else { 0.0 });
                    }
                }
            }
            out(&chunk_i, &chunk_v)?;
            emitted = upto_out;
            progress(emitted - off);
        }
        let cut = fin - abase;
        wsum.drain(..cut.min(wsum.len()));
        for c in 0..2 {
            let a = cut.min(acc_i[c].len());
            acc_i[c].drain(..a);
            let a = cut.min(acc_v[c].len());
            acc_v[c].drain(..a);
        }
        abase = fin;
        if wide {
            // La ventana siguiente lee desde su inicio - border; el borde
            // final refleja las ultimas `border` muestras de la pista.
            src.drop_before(fin.min(n).saturating_sub(border + 2));
        }
    }
    Ok(emitted - off)
}

/// Modelo SCNet cargado en rten.
pub struct RtenScnet {
    model: rten::Model,
    input: rten::NodeId,
    output: rten::NodeId,
    pool: Option<Arc<rten::ThreadPool>>,
    g: Geom,
}

impl RtenScnet {
    /// Carga el ONNX (pesos fp32/int8; rten 0.24 no acepta iniciales FLOAT16).
    /// Corre en el pool global de rten salvo que se de uno con `with_pool`.
    pub fn load(path: &str) -> Result<Self, String> {
        if !std::path::Path::new(path).is_file() {
            return Err(format!("Modelo de karaoke no encontrado: {path}"));
        }
        let model = rten::Model::load_file(path).map_err(|e| format!("Modelo inválido: {e}"))?;
        let input = model
            .find_node(INPUT_NAME)
            .ok_or_else(|| format!("Modelo inválido: no es SCNet (falta '{INPUT_NAME}')"))?;
        let output = *model
            .output_ids()
            .first()
            .ok_or("Modelo inválido: sin salida")?;
        Ok(RtenScnet {
            model,
            input,
            output,
            pool: None,
            g: SCNET,
        })
    }

    /// Hilos propios para la inferencia (p. ej. pocos y de baja prioridad).
    pub fn with_pool(mut self, pool: Arc<rten::ThreadPool>) -> Self {
        self.pool = Some(pool);
        self
    }

    pub fn infer(&self, data: &[f32]) -> Result<Vec<f32>, String> {
        use rten_tensor::prelude::*;
        let g = self.g;
        if data.len() != g.in_len() {
            return Err(format!("SCNet: entrada de {} floats", data.len()));
        }
        let t = rten_tensor::NdTensor::from_data([1, 4, g.bins(), g.frames], data.to_vec());
        let mut opts = rten::RunOptions::default();
        opts.thread_pool = self.pool.clone();
        let mut outs = self
            .model
            .run(vec![(self.input, t.view().into())], &[self.output], Some(opts))
            .map_err(|e| format!("SCNet: {e}"))?;
        let v = outs.remove(0);
        let out: rten_tensor::Tensor<f32> =
            v.try_into().map_err(|e| format!("SCNet: salida no f32 ({e:?})"))?;
        let v = out.to_vec();
        if v.len() != g.out_len() {
            return Err(format!("SCNet: salida de {} floats", v.len()));
        }
        Ok(v)
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    /// Geometria chica (misma logica, pruebas rapidas): ventana ancha.
    const G1: Geom = Geom {
        n_fft: 64,
        hop: 16,
        frames: 64,
        seg: 1000,
    };
    /// Ventana de mas de 2 s: deja probar pistas sin bordes (n <= seg).
    const G2: Geom = Geom {
        n_fft: 256,
        hop: 64,
        frames: 1500,
        seg: 95000,
    };

    type Pcm = Vec<(f32, f32)>;

    fn senal(n: usize, seed: u64) -> Pcm {
        let mut s = seed;
        let mut ruido = move || {
            s = s.wrapping_mul(6364136223846793005).wrapping_add(1442695040888963407);
            ((s >> 33) as f32 / (1u64 << 31) as f32) - 0.5
        };
        (0..n)
            .map(|i| {
                let t = i as f32 / SR as f32;
                let l = 0.4 * (std::f32::consts::TAU * 440.0 * t).sin() + 0.1 * ruido() + 0.05;
                let r = 0.3 * (std::f32::consts::TAU * 97.0 * t).sin() + 0.1 * ruido() - 0.02;
                (l, r)
            })
            .collect()
    }

    /// Fuente por paquetes de tamano variable (1152, 1000, 7) para mover cortes.
    fn fuente(x: &Pcm) -> impl FnMut() -> Result<Option<Pcm>, String> + '_ {
        let mut pos = 0usize;
        let mut k = 0usize;
        move || {
            if pos >= x.len() {
                return Ok(None);
            }
            let step = [1152, 1000, 7, 1152, 4096][k % 5];
            k += 1;
            let end = (pos + step).min(x.len());
            let p = x[pos..end].to_vec();
            pos = end;
            Ok(Some(p))
        }
    }

    fn stats_de(x: &Pcm) -> Stats {
        let mut f = fuente(x);
        stats_from(&mut f).unwrap()
    }

    /// Modelo falso lineal: stem s, canal c = a_s * X_c + b_s * X_(1-c), con
    /// ganancia que cambia en cada llamada (para ver el peso de las costuras).
    fn falso(g: Geom, a: [f32; 4], b: [f32; 4], deriva: f32) -> impl FnMut(&[f32]) -> Result<Vec<f32>, String> {
        let mut llamada = 0usize;
        move |d: &[f32]| {
            let plane = g.bins() * g.frames;
            assert_eq!(d.len(), g.in_len());
            let k = 1.0 + deriva * llamada as f32;
            llamada += 1;
            let mut o = vec![0f32; g.out_len()];
            for s in 0..STEMS {
                for c in 0..2 {
                    for ri in 0..2 {
                        let dst = (2 * (s * 2 + c) + ri) * plane;
                        let x0 = (2 * c + ri) * plane;
                        let x1 = (2 * (1 - c) + ri) * plane;
                        for q in 0..plane {
                            o[dst + q] = k * (a[s] * d[x0 + q] + b[s] * d[x1 + q]);
                        }
                    }
                }
            }
            Ok(o)
        }
    }

    struct Salida {
        inst: Vec<f32>,
        voz: Vec<f32>,
        n: usize,
        progreso: usize,
        llamadas_out: usize,
    }

    fn correr(
        g: Geom,
        x: &Pcm,
        infer: &mut dyn FnMut(&[f32]) -> Result<Vec<f32>, String>,
        voz: bool,
    ) -> Result<Salida, String> {
        let st = stats_de(x);
        let mut next = fuente(x);
        let mut s = Salida {
            inst: Vec::new(),
            voz: Vec::new(),
            n: 0,
            progreso: 0,
            llamadas_out: 0,
        };
        let mut prog = 0usize;
        let (inst, vz, lo) = (&mut s.inst, &mut s.voz, &mut s.llamadas_out);
        let n = separate(
            &g,
            &st,
            &mut next,
            infer,
            voz,
            &mut |i, v| {
                inst.extend_from_slice(i);
                vz.extend_from_slice(v);
                *lo += 1;
                Ok(())
            },
            &|| false,
            &mut |p| prog = p,
        )?;
        s.n = n;
        s.progreso = prog;
        Ok(s)
    }

    /// Referencia en RAM, traduccion directa de `sep2.py` (f64, 4 stems por
    /// separado, ISTFT de cada stem y suma en el tiempo).
    fn referencia(
        g: Geom,
        x: &Pcm,
        infer: &mut dyn FnMut(&[f32]) -> Result<Vec<f32>, String>,
    ) -> (Vec<f64>, Vec<f64>) {
        let n = x.len();
        let mono: Vec<f64> = x.iter().map(|&(l, r)| 0.5 * (l as f64 + r as f64)).collect();
        let mean = mono.iter().sum::<f64>() / n as f64;
        let var = mono.iter().map(|v| (v - mean) * (v - mean)).sum::<f64>() / (n - 1) as f64;
        let std = var.sqrt() + 1e-8;
        let xn: [Vec<f64>; 2] = [
            x.iter().map(|p| (p.0 as f64 - mean) / std).collect(),
            x.iter().map(|p| (p.1 as f64 - mean) / std).collect(),
        ];
        let (seg, border) = (g.seg, g.border());
        let wide = n > 2 * border;
        let xx: [Vec<f64>; 2] = if wide {
            let m = n + 2 * border;
            [
                (0..m).map(|i| xn[0][refl(i as i64 - border as i64, n)]).collect(),
                (0..m).map(|i| xn[1][refl(i as i64 - border as i64, n)]).collect(),
            ]
        } else {
            xn.clone()
        };
        let m = xx[0].len();
        let plane = g.bins() * g.frames;
        let mut acc = vec![vec![vec![0f64; m]; 2]; STEMS];
        let mut wsum = vec![0f64; m];
        let mut stft = Stft::new(g);
        let mut input = vec![0f32; g.in_len()];
        for st in segment_starts(m, &g) {
            let ln = seg.min(m - st);
            let reflect = 2 * ln > seg;
            for c in 0..2 {
                let s: Vec<f32> = (0..seg)
                    .map(|j| {
                        if j < ln {
                            xx[c][st + j] as f32
                        } else if reflect {
                            xx[c][st + refl(j as i64, ln)] as f32
                        } else {
                            0.0
                        }
                    })
                    .collect();
                let (a, b) = input[2 * c * plane..(2 * c + 2) * plane].split_at_mut(plane);
                stft.forward(&s, a, b);
            }
            let o = infer(&input).unwrap();
            for j in 0..ln {
                wsum[st + j] += hann(j, seg) as f64;
            }
            let mut y = vec![0f32; ln];
            for s in 0..STEMS {
                for c in 0..2 {
                    let r0 = (2 * (s * 2 + c)) * plane;
                    let i0 = r0 + plane;
                    stft.inverse(&|f, t| (o[r0 + f * g.frames + t], o[i0 + f * g.frames + t]), &mut y);
                    for j in 0..ln {
                        acc[s][c][st + j] += y[j] as f64 * hann(j, seg) as f64;
                    }
                }
            }
        }
        let off = if wide { border } else { 0 };
        let mut inst = Vec::with_capacity(2 * n);
        let mut voz = Vec::with_capacity(2 * n);
        for i in off..off + n {
            let d = wsum[i].max(1e-12);
            for c in 0..2 {
                inst.push((acc[0][c][i] + acc[1][c][i] + acc[2][c][i]) / d * std);
                voz.push(acc[VOCALS][c][i] / d * std);
            }
        }
        (inst, voz)
    }

    fn peor(a: &[f32], b: &[f64]) -> f64 {
        assert_eq!(a.len(), b.len());
        a.iter().zip(b).map(|(x, y)| (*x as f64 - y).abs()).fold(0.0, f64::max)
    }

    #[test]
    fn scnet_karaoke_refl_como_numpy() {
        // np.pad([0..5), 4, mode="reflect") -> 4 3 2 1 | 0 1 2 3 4 | 3 2 1 0
        let got: Vec<usize> = (-4..9).map(|i| refl(i, 5)).collect();
        assert_eq!(got, vec![4, 3, 2, 1, 0, 1, 2, 3, 4, 3, 2, 1, 0]);
        assert_eq!(refl(9, 5), 1);
        assert_eq!(refl(-9, 5), 1);
        assert_eq!(refl(7, 1), 0);
    }

    #[test]
    fn scnet_karaoke_geometria_de_produccion() {
        assert_eq!(SR, 44100);
        assert_eq!(SCNET.bins(), 2049);
        assert_eq!(SCNET.step(), 242550);
        assert_eq!(SCNET.border(), 242550);
        assert_eq!(SCNET.padded(), 486400);
        assert_eq!(SCNET.in_len(), 4 * 2049 * 476);
        assert_eq!(SCNET.out_len(), 16 * 2049 * 476);
        assert_eq!(INPUT_NAME, "mix_spec");
        assert_eq!(VOCALS, 3);
    }

    #[test]
    fn scnet_karaoke_hann_suma_uno_al_50_por_ciento() {
        let seg = SCNET.seg;
        let h = seg / 2;
        let mut peor = 0f64;
        for j in (0..h).step_by(97).chain([0, 1, h - 1]) {
            let s = hann(j, seg) as f64 + hann(j + h, seg) as f64;
            peor = peor.max((s - 1.0).abs());
        }
        assert!(peor < 1.5e-3, "suma Hann {peor}");
        assert!(hann(0, seg) >= HANN_FLOOR && hann(seg - 1, seg) >= HANN_FLOOR);
        assert!((hann(seg / 2, seg) - 1.0).abs() < 1e-6);
    }

    #[test]
    fn scnet_karaoke_inicios_de_ventana() {
        let g = G1;
        for m in [1000usize, 1001, 1500, 1501, 46000, 46001, 46499] {
            let s = segment_starts(m, &g);
            assert_eq!(s[0], 0);
            assert!(s.windows(2).all(|w| w[1] - w[0] == g.step()));
            assert!(s.last().unwrap() + g.seg >= m, "m={m}");
            if s.len() > 1 {
                assert!(s[s.len() - 2] + g.seg < m, "m={m}");
            }
        }
    }

    #[test]
    fn scnet_karaoke_estadisticas_como_numpy() {
        // mono [1, 2, 3, 4]: media 2,5; std ddof=1 = sqrt(5/3)
        let x: Pcm = vec![(1.0, 1.0), (2.0, 2.0), (2.0, 4.0), (4.0, 4.0)];
        let s = stats_de(&x);
        assert_eq!(s.n, 4);
        assert!((s.mean - 2.5).abs() < 1e-12);
        assert!((s.std - ((5.0f64 / 3.0).sqrt() + 1e-8)).abs() < 1e-12);
        let s1 = stats_de(&vec![(0.3, 0.3)]);
        assert_eq!(s1.n, 1);
        assert!((s1.std - 1e-8).abs() < 1e-15);
    }

    #[test]
    fn scnet_karaoke_stft_igual_a_dft_directa() {
        // Centrado con reflejo, ventana rectangular, 1/sqrt(n): igual a
        // np.fft.rfft(np.pad(x, n/2, "reflect")[t*hop:t*hop+n]) / sqrt(n).
        let g = G1;
        let x: Vec<f32> = senal(g.seg, 7).iter().map(|p| p.0).collect();
        let plane = g.bins() * g.frames;
        let (mut re, mut im) = (vec![0f32; plane], vec![0f32; plane]);
        Stft::new(g).forward(&x, &mut re, &mut im);
        let len = g.padded();
        let p = |k: usize| {
            let j = refl(k as i64 - (g.n_fft / 2) as i64, len);
            if j < x.len() {
                x[j] as f64
            } else {
                0.0
            }
        };
        let mut peor = 0f64;
        for t in [0usize, 1, 31, g.frames - 1] {
            for f in [0usize, 1, 5, g.bins() - 1] {
                let (mut a, mut b) = (0f64, 0f64);
                for k in 0..g.n_fft {
                    let ang = -std::f64::consts::TAU * (f * k) as f64 / g.n_fft as f64;
                    let v = p(t * g.hop + k);
                    a += v * ang.cos();
                    b += v * ang.sin();
                }
                let sc = 1.0 / (g.n_fft as f64).sqrt();
                peor = peor
                    .max((re[f * g.frames + t] as f64 - a * sc).abs())
                    .max((im[f * g.frames + t] as f64 - b * sc).abs());
            }
        }
        assert!(peor < 1e-4, "STFT vs DFT {peor}");
    }

    #[test]
    fn scnet_karaoke_stft_ida_y_vuelta_scnet() {
        // Geometria real: la ISTFT devuelve la ventana de 11 s sin error.
        let g = SCNET;
        let x: Vec<f32> = senal(g.seg, 3).iter().map(|p| p.1).collect();
        let plane = g.bins() * g.frames;
        let (mut re, mut im) = (vec![0f32; plane], vec![0f32; plane]);
        let mut s = Stft::new(g);
        s.forward(&x, &mut re, &mut im);
        let mut y = vec![0f32; g.seg];
        s.inverse(&|f, t| (re[f * g.frames + t], im[f * g.frames + t]), &mut y);
        let peor = x.iter().zip(&y).map(|(a, b)| (a - b).abs()).fold(0f32, f32::max);
        assert!(peor < 1e-5, "ida y vuelta {peor}");
    }

    #[test]
    fn scnet_karaoke_ganancias_reconstruyen_sin_costuras() {
        // Modelo = ganancias fijas: inst = (a0+a1+a2)(x - media), voz = a3(x - media),
        // en todas las muestras (bordes y costuras incluidos).
        let a = [0.1f32, 0.2, 0.3, 0.4];
        for (g, n) in [(G1, 44100usize), (G1, 45001), (G2, 45000), (G2, 60000), (G2, 100000)] {
            let x = senal(n, n as u64);
            let st = stats_de(&x);
            let mut inf = falso(g, a, [0.0; 4], 0.0);
            let s = correr(g, &x, &mut inf, true).unwrap();
            assert_eq!((s.n, s.progreso), (n, n));
            assert_eq!((s.inst.len(), s.voz.len()), (2 * n, 2 * n));
            let mut p = 0f64;
            for i in 0..n {
                let m = [x[i].0 as f64 - st.mean, x[i].1 as f64 - st.mean];
                for c in 0..2 {
                    p = p
                        .max((s.inst[2 * i + c] as f64 - 0.6 * m[c]).abs())
                        .max((s.voz[2 * i + c] as f64 - 0.4 * m[c]).abs());
                }
            }
            assert!(p < 2e-5, "{g:?} n={n}: peor {p}");
        }
    }

    #[test]
    fn scnet_karaoke_streaming_igual_a_referencia_en_ram() {
        // Modelo que mezcla canales y cambia de ganancia en cada ventana: el
        // streaming (paquetes desparejos, memoria acotada) = sep2.py en RAM.
        let a = [0.5f32, -0.25, 0.75, 0.6];
        let b = [0.1f32, 0.2, -0.3, 0.05];
        for (g, n) in [
            (G1, 44100usize),
            (G1, 44999),
            (G1, 45000),
            (G1, 45001),
            (G1, 46377),
            (G2, 45000),
            (G2, 60000),
            (G2, 95000),
            (G2, 95001),
            (G2, 100000),
        ] {
            let x = senal(n, 11 + n as u64);
            let (ri, rv) = referencia(g, &x, &mut falso(g, a, b, 0.07));
            let s = correr(g, &x, &mut falso(g, a, b, 0.07), true).unwrap();
            let (pi, pv) = (peor(&s.inst, &ri), peor(&s.voz, &rv));
            assert!(pi < 2e-5 && pv < 2e-5, "{g:?} n={n}: inst {pi} voz {pv}");
            // Sin voz: el instrumental sale identico y la voz vacia.
            let s2 = correr(g, &x, &mut falso(g, a, b, 0.07), false).unwrap();
            assert!(s2.inst == s.inst, "{g:?} n={n}: el _K cambio sin voz");
            assert!(s2.voz.is_empty());
        }
    }

    #[test]
    fn scnet_karaoke_emite_por_ventanas_no_al_final() {
        let g = G1;
        let n = 46377;
        let x = senal(n, 5);
        let s = correr(g, &x, &mut falso(g, [0.5; 4], [0.0; 4], 0.0), false).unwrap();
        let ventanas = segment_starts(n + 2 * g.border(), &g).len();
        assert!(s.llamadas_out + 3 >= ventanas, "{} de {ventanas}", s.llamadas_out);
    }

    #[test]
    fn scnet_karaoke_corta_cancelada_y_errores() {
        let g = G1;
        // Menos de 1 s: error y nada emitido, sin llamar al modelo.
        let x = senal(44099, 1);
        let mut llamadas = 0usize;
        let mut inf = |_d: &[f32]| -> Result<Vec<f32>, String> {
            llamadas += 1;
            Ok(vec![])
        };
        let e = correr(g, &x, &mut inf, true).err().unwrap();
        assert_eq!(e, "Pista demasiado corta");
        assert_eq!(llamadas, 0);

        // Cancelado antes de la primera ventana.
        let x = senal(50000, 2);
        let st = stats_de(&x);
        let mut next = fuente(&x);
        let mut emit = 0usize;
        let e = separate(
            &g,
            &st,
            &mut next,
            &mut falso(g, [1.0; 4], [0.0; 4], 0.0),
            false,
            &mut |i, _| {
                emit += i.len();
                Ok(())
            },
            &|| true,
            &mut |_| {},
        )
        .unwrap_err();
        assert_eq!(e, "Cancelado");
        assert_eq!(emit, 0);

        // El error del modelo sube tal cual.
        let mut n_inf = 0usize;
        let mut base = falso(g, [1.0; 4], [0.0; 4], 0.0);
        let mut inf = |d: &[f32]| -> Result<Vec<f32>, String> {
            n_inf += 1;
            if n_inf >= 3 {
                Err("falla simulada".to_string())
            } else {
                base(d)
            }
        };
        assert_eq!(correr(g, &x, &mut inf, true).err().unwrap(), "falla simulada");

        // Salida de otro tamano: error claro.
        let mut inf = |_d: &[f32]| -> Result<Vec<f32>, String> { Ok(vec![0.0; 10]) };
        let e = correr(g, &x, &mut inf, false).err().unwrap();
        assert!(e.contains("salida de 10 floats"), "{e}");
    }

    #[test]
    fn scnet_karaoke_modelo_ausente_o_invalido() {
        let dir = std::env::temp_dir().join(format!("scnet_karaoke_{}", std::process::id()));
        let _ = std::fs::create_dir_all(&dir);
        let falta = dir.join("no_existe.onnx");
        let e = RtenScnet::load(&falta.to_string_lossy()).err().unwrap();
        assert!(e.contains("no encontrado"), "{e}");
        let basura = dir.join("basura.onnx");
        std::fs::write(&basura, b"esto no es un modelo onnx").unwrap();
        let e = RtenScnet::load(&basura.to_string_lossy()).err().unwrap();
        assert!(e.starts_with("Modelo inválido"), "{e}");
        let _ = std::fs::remove_dir_all(&dir);
    }

    /// Modelo real solo si `GMX_SCNET_MODEL` apunta al ONNX (scnet.int8.f32init);
    /// si no, se salta (no hay modelo en el repo hasta el Paso 2).
    #[test]
    fn scnet_karaoke_modelo_real_rten_si_hay_ruta() {
        let Some(ruta) = std::env::var_os("GMX_SCNET_MODEL") else {
            println!("SCNET modelo real: GMX_SCNET_MODEL sin definir, se salta");
            return;
        };
        let pool = Arc::new(rten::ThreadPool::with_num_threads(2));
        let m = RtenScnet::load(&ruta.to_string_lossy()).unwrap().with_pool(pool);
        // 12 s: 4 ventanas con bordes.
        let n = SR as usize * 12;
        let x = senal(n, 9);
        let t0 = std::time::Instant::now();
        let mut inf = |d: &[f32]| m.infer(d);
        let s = correr(SCNET, &x, &mut inf, true).unwrap();
        assert_eq!(s.n, n);
        assert!(s.inst.iter().chain(&s.voz).all(|v| v.is_finite()));
        // Los stems suman la mezcla (menos la media): error < 10 % de la energia.
        let st = stats_de(&x);
        let (mut e, mut p) = (0f64, 0f64);
        for i in 0..n {
            for c in 0..2 {
                let mx = if c == 0 { x[i].0 } else { x[i].1 } as f64 - st.mean;
                let d = s.inst[2 * i + c] as f64 + s.voz[2 * i + c] as f64 - mx;
                e += d * d;
                p += mx * mx;
            }
        }
        let snr = 10.0 * (p / e.max(1e-20)).log10();
        println!("SCNET modelo real: 12 s en {:?}, suma de stems vs mezcla {snr:.1} dB", t0.elapsed());
        assert!(snr > 10.0, "suma de stems {snr:.1} dB");
    }
}
