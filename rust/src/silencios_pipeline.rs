#![allow(dead_code)]

//! Capa de integracion interna (sin FFI) para el detector streaming `crate::silencios`.
//!
//! Conecta decodificacion streaming via `symphonia` (o chunks PCM arbitrarios)
//! con `SilenciosDetector` y proyecta `SilenciosResult` a un plan de recorte en
//! milisegundos (`SilenciosTrimPlan`), sin alterar `api::core_dsp::process_auto_trim`,
//! `api::core_dsp` ni `frb_generated.rs`.

use crate::silencios::{SilenciosDetector, SilenciosResult};
use std::fs::File;
use std::io::ErrorKind;
use std::path::Path;
use symphonia::core::audio::SampleBuffer;
use symphonia::core::codecs::{DecoderOptions, CODEC_TYPE_NULL};
use symphonia::core::errors::Error as SymError;
use symphonia::core::formats::FormatOptions;
use symphonia::core::io::MediaSourceStream;
use symphonia::core::meta::MetadataOptions;
use symphonia::core::probe::Hint;

/// Tamano de chunk (en frames) para alimentar slices PCM en streaming sin retener copias.
const STREAM_CHUNK_FRAMES: usize = 4096;

/// Proyeccion en milisegundos compatible con la convencion de cues/recorte de GatoMix.
#[derive(Debug, Clone, PartialEq, Eq)]
pub(crate) struct SilenciosTrimPlan {
    pub(crate) duration_ms: u64,
    pub(crate) start_ms: u64,
    pub(crate) end_ms: u64,
    pub(crate) lead_ms: u64,
    pub(crate) tail_ms: u64,
    pub(crate) should_trim: bool,
    pub(crate) is_all_silence: bool,
    pub(crate) has_inner_silence: bool,
}

/// Resultado completo del pipeline streaming de silencios v1.1.
#[derive(Debug, Clone, PartialEq)]
pub(crate) struct SilenciosPipelineOutput {
    pub(crate) sample_rate: u32,
    pub(crate) channels: usize,
    pub(crate) peak_memory_bytes: usize,
    pub(crate) skipped_packets: u32,
    pub(crate) result: SilenciosResult,
    pub(crate) trim: SilenciosTrimPlan,
}

#[inline]
fn secs_to_ms(secs: f64) -> u64 {
    if !secs.is_finite() || secs <= 0.0 {
        return 0;
    }
    (secs * 1000.0).round().max(0.0) as u64
}

/// Convierte un `SilenciosResult` en un plan de recorte acotado y seguro en milisegundos.
pub(crate) fn trim_plan_from_result(r: &SilenciosResult) -> SilenciosTrimPlan {
    let duration_ms = secs_to_ms(r.dur_s);
    let is_all_silence =
        r.lead_kind == "pista_casi_muda" && r.trail_kind == "pista_casi_muda";
    let start_ms = secs_to_ms(r.start_s).min(duration_ms);
    let end_ms = secs_to_ms(r.end_s).clamp(start_ms, duration_ms);
    let lead_ms = if is_all_silence { 0 } else { start_ms };
    let tail_ms = if is_all_silence {
        0
    } else {
        duration_ms.saturating_sub(end_ms)
    };
    let should_trim = !is_all_silence && (lead_ms > 0 || tail_ms > 0);
    SilenciosTrimPlan {
        duration_ms,
        start_ms,
        end_ms,
        lead_ms,
        tail_ms,
        should_trim,
        is_all_silence,
        has_inner_silence: !r.inner.is_empty(),
    }
}

/// Ejecuta `SilenciosDetector` en streaming sobre un iterador de chunks `f32` intercalados.
pub(crate) fn detect_silencios_chunks_f32<'a, I>(
    sample_rate: u32,
    channels: usize,
    chunks: I,
) -> SilenciosPipelineOutput
where
    I: IntoIterator<Item = &'a [f32]>,
{
    let ch = channels.max(1);
    let mut detector = SilenciosDetector::new(sample_rate, ch);
    let mut peak_memory_bytes = detector.memory_bytes();
    for chunk in chunks {
        if !chunk.is_empty() {
            detector.push_interleaved_f32(chunk);
            peak_memory_bytes = peak_memory_bytes.max(detector.memory_bytes());
        }
    }
    peak_memory_bytes = peak_memory_bytes.max(detector.memory_bytes());
    let result = detector.finalize();
    let trim = trim_plan_from_result(&result);
    SilenciosPipelineOutput {
        sample_rate,
        channels: ch,
        peak_memory_bytes,
        skipped_packets: 0,
        result,
        trim,
    }
}

/// Ejecuta `SilenciosDetector` en streaming sobre un iterador de chunks `f64` intercalados.
pub(crate) fn detect_silencios_chunks_f64<'a, I>(
    sample_rate: u32,
    channels: usize,
    chunks: I,
) -> SilenciosPipelineOutput
where
    I: IntoIterator<Item = &'a [f64]>,
{
    let ch = channels.max(1);
    let mut detector = SilenciosDetector::new(sample_rate, ch);
    let mut peak_memory_bytes = detector.memory_bytes();
    for chunk in chunks {
        if !chunk.is_empty() {
            detector.push_interleaved_f64(chunk);
            peak_memory_bytes = peak_memory_bytes.max(detector.memory_bytes());
        }
    }
    peak_memory_bytes = peak_memory_bytes.max(detector.memory_bytes());
    let result = detector.finalize();
    let trim = trim_plan_from_result(&result);
    SilenciosPipelineOutput {
        sample_rate,
        channels: ch,
        peak_memory_bytes,
        skipped_packets: 0,
        result,
        trim,
    }
}

/// Analiza un slice PCM `f32` intercalado alimentando el detector por bloques acotados.
pub(crate) fn detect_silencios_pcm_f32(
    sample_rate: u32,
    channels: usize,
    interleaved: &[f32],
) -> SilenciosPipelineOutput {
    let ch = channels.max(1);
    let step = STREAM_CHUNK_FRAMES.saturating_mul(ch).max(1);
    detect_silencios_chunks_f32(sample_rate, ch, interleaved.chunks(step))
}

/// Analiza un slice PCM `f64` intercalado alimentando el detector por bloques acotados.
pub(crate) fn detect_silencios_pcm_f64(
    sample_rate: u32,
    channels: usize,
    interleaved: &[f64],
) -> SilenciosPipelineOutput {
    let ch = channels.max(1);
    let step = STREAM_CHUNK_FRAMES.saturating_mul(ch).max(1);
    detect_silencios_chunks_f64(sample_rate, ch, interleaved.chunks(step))
}

/// Decodifica un archivo de audio en streaming via `symphonia` y corre `SilenciosDetector`
/// paquete a paquete sin retener el PCM completo en memoria.
pub(crate) fn detect_silencios_file<P: AsRef<Path>>(
    path: P,
) -> Result<SilenciosPipelineOutput, String> {
    let path = path.as_ref();
    let file = File::open(path).map_err(|e| format!("No se pudo abrir archivo de audio: {e}"))?;
    let mss = MediaSourceStream::new(Box::new(file), Default::default());
    let mut hint = Hint::new();
    if let Some(ext) = path.extension().and_then(|s| s.to_str()) {
        hint.with_extension(ext);
    }
    let probed = symphonia::default::get_probe()
        .format(
            &hint,
            mss,
            &FormatOptions::default(),
            &MetadataOptions::default(),
        )
        .map_err(|e| format!("Formato de audio no reconocido: {e}"))?;
    let mut format = probed.format;

    let track = format
        .default_track()
        .filter(|t| t.codec_params.codec != CODEC_TYPE_NULL)
        .or_else(|| {
            format
                .tracks()
                .iter()
                .find(|t| t.codec_params.codec != CODEC_TYPE_NULL)
        })
        .ok_or_else(|| "Sin pista de audio decodificable".to_string())?;

    let track_id = track.id;
    let params = track.codec_params.clone();
    let fallback_sr = params.sample_rate.unwrap_or(0);
    let fallback_ch = params.channels.map(|c| c.count()).unwrap_or(1).max(1);

    let mut decoder = symphonia::default::get_codecs()
        .make(&params, &DecoderOptions::default())
        .map_err(|e| format!("Codec no soportado: {e}"))?;

    let mut detector: Option<SilenciosDetector> = None;
    let mut sample_rate = fallback_sr;
    let mut channels = fallback_ch;
    let mut sample_buf: Option<(SampleBuffer<f32>, usize)> = None;
    let mut peak_memory_bytes: usize = 0;
    let mut skipped_packets: u32 = 0;

    loop {
        let packet = match format.next_packet() {
            Ok(p) => p,
            Err(SymError::IoError(ref e)) if e.kind() == ErrorKind::UnexpectedEof => break,
            Err(_) => break,
        };
        if packet.track_id() != track_id {
            continue;
        }
        match decoder.decode(&packet) {
            Ok(decoded) => {
                let spec = *decoded.spec();
                let sr = if spec.rate > 0 { spec.rate } else { fallback_sr };
                let ch = spec.channels.count().max(1);
                if detector.is_none() {
                    sample_rate = sr;
                    channels = ch;
                    detector = Some(SilenciosDetector::new(sr, ch));
                }
                let needed_frames = decoded.capacity();
                let need_realloc = match &sample_buf {
                    Some((buf, cap_frames)) => {
                        *cap_frames < needed_frames || buf.samples().len() < decoded.frames() * ch
                    }
                    None => true,
                };
                if need_realloc {
                    let buf = SampleBuffer::<f32>::new(needed_frames as u64, spec);
                    sample_buf = Some((buf, needed_frames));
                }
                if let Some((buf, cap_frames)) = sample_buf.as_mut() {
                    buf.copy_interleaved_ref(decoded);
                    let samples = buf.samples();
                    if let Some(det) = detector.as_mut() {
                        det.push_interleaved_f32(samples);
                        let buf_bytes = (*cap_frames)
                            .saturating_mul(ch)
                            .saturating_mul(std::mem::size_of::<f32>());
                        peak_memory_bytes =
                            peak_memory_bytes.max(det.memory_bytes().saturating_add(buf_bytes));
                    }
                }
            }
            Err(SymError::DecodeError(_)) => {
                skipped_packets = skipped_packets.saturating_add(1);
                continue;
            }
            Err(_) => break,
        }
    }

    let det = detector.unwrap_or_else(|| SilenciosDetector::new(sample_rate, channels));
    peak_memory_bytes = peak_memory_bytes.max(det.memory_bytes());
    let result = det.finalize();
    let trim = trim_plan_from_result(&result);

    Ok(SilenciosPipelineOutput {
        sample_rate,
        channels,
        peak_memory_bytes,
        skipped_packets,
        result,
        trim,
    })
}

#[cfg(test)]
mod tests {
    use super::*;
    use std::f64::consts::PI;
    use std::fs;
    use std::future::Future;
    use std::io::Write;
    use std::path::PathBuf;
    use std::pin::Pin;
    use std::sync::atomic::{AtomicU64, Ordering};
    use std::task::{Context, Poll, RawWaker, RawWakerVTable, Waker};

    static TMP_SEQ: AtomicU64 = AtomicU64::new(0);

    fn temp_path(tag: &str, ext: &str) -> PathBuf {
        let id = TMP_SEQ.fetch_add(1, Ordering::Relaxed);
        std::env::temp_dir().join(format!(
            "gatomix_silencios_7b_{}_{}_{}.{}",
            std::process::id(),
            tag,
            id,
            ext
        ))
    }

    /// Ejecutor minimo sin dependencias externas para probar `async fn` sincronas.
    fn block_on_ready<F: Future>(fut: F) -> F::Output {
        unsafe fn clone_waker(_: *const ()) -> RawWaker {
            RawWaker::new(std::ptr::null(), &VTABLE)
        }
        unsafe fn noop(_: *const ()) {}
        static VTABLE: RawWakerVTable = RawWakerVTable::new(clone_waker, noop, noop, noop);
        let waker = unsafe { Waker::from_raw(RawWaker::new(std::ptr::null(), &VTABLE)) };
        let mut cx = Context::from_waker(&waker);
        let mut pinned = Pin::from(Box::new(fut));
        loop {
            if let Poll::Ready(out) = pinned.as_mut().poll(&mut cx) {
                return out;
            }
            std::thread::yield_now();
        }
    }

    fn write_wav_i16(path: &Path, sr: u32, channels: u16, samples_f32: &[f32]) {
        let data_bytes = (samples_f32.len() * 2) as u32;
        let riff_size = 36u32 + data_bytes;
        let byte_rate = sr * (channels as u32) * 2;
        let block_align = channels * 2;
        let mut f = File::create(path).expect("create temp wav");
        f.write_all(b"RIFF").unwrap();
        f.write_all(&riff_size.to_le_bytes()).unwrap();
        f.write_all(b"WAVE").unwrap();
        f.write_all(b"fmt ").unwrap();
        f.write_all(&16u32.to_le_bytes()).unwrap();
        f.write_all(&1u16.to_le_bytes()).unwrap();
        f.write_all(&channels.to_le_bytes()).unwrap();
        f.write_all(&sr.to_le_bytes()).unwrap();
        f.write_all(&byte_rate.to_le_bytes()).unwrap();
        f.write_all(&block_align.to_le_bytes()).unwrap();
        f.write_all(&16u16.to_le_bytes()).unwrap();
        f.write_all(b"data").unwrap();
        f.write_all(&data_bytes.to_le_bytes()).unwrap();
        for &s in samples_f32 {
            let v = (s.clamp(-1.0, 1.0) * 32767.0).round() as i16;
            f.write_all(&v.to_le_bytes()).unwrap();
        }
        f.flush().unwrap();
    }

    fn sine_interleaved_f32(
        sr: u32,
        channels: usize,
        dur_s: f64,
        freq: f64,
        amp: f32,
    ) -> Vec<f32> {
        let frames = (sr as f64 * dur_s).round() as usize;
        let mut out = Vec::with_capacity(frames * channels);
        for i in 0..frames {
            let t = (i as f64) / (sr as f64);
            let s = (2.0 * PI * freq * t).sin() as f32 * amp;
            for _ in 0..channels {
                out.push(s);
            }
        }
        out
    }

    // ------------------------------------------------------------------
    // (a) Compatibilidad y no-regresion de api::core_dsp::process_auto_trim
    // ------------------------------------------------------------------

    #[test]
    fn silencios_compat_process_auto_trim_missing_file_returns_err() {
        let missing = temp_path("missing", "mp3");
        let _ = fs::remove_file(&missing);
        let res = block_on_ready(crate::api::core_dsp::process_auto_trim(
            missing.to_string_lossy().into_owned(),
        ));
        assert!(res.is_err(), "archivo inexistente debe devolver Err");
    }

    #[test]
    fn silencios_compat_process_auto_trim_wav_returns_ok_false() {
        let wav = temp_path("compat_wav", "wav");
        let pcm = sine_interleaved_f32(44_100, 2, 1.0, 440.0, 0.4);
        write_wav_i16(&wav, 44_100, 2, &pcm);
        let res = block_on_ready(crate::api::core_dsp::process_auto_trim(
            wav.to_string_lossy().into_owned(),
        ));
        let _ = fs::remove_file(&wav);
        assert_eq!(res, Ok(false), "WAV no-MP3 debe mantener contrato Ok(false)");
    }

    #[test]
    fn silencios_compat_process_auto_trim_mp3_and_silencios_file_e2e() {
        let wav = temp_path("compat_src", "wav");
        let mp3 = temp_path("compat_dst", "mp3");
        let sr = 44_100u32;
        let ch = 2usize;
        let mut pcm = vec![0.0_f32; (sr as usize) * ch * 2];
        pcm.extend(sine_interleaved_f32(sr, ch, 3.0, 440.0, 0.45));
        pcm.extend(vec![0.0_f32; (sr as usize) * ch * 2]);
        write_wav_i16(&wav, sr, ch as u16, &pcm);

        let enc = crate::api::core_dsp::encode_to_mp3(
            wav.to_string_lossy().into_owned(),
            mp3.to_string_lossy().into_owned(),
            192,
            false,
        );
        assert_eq!(enc, Ok(true), "encode_to_mp3 de prueba debe terminar Ok(true)");

        // 1) Contrato intacto de process_auto_trim sobre MP3.
        let trim_res = block_on_ready(crate::api::core_dsp::process_auto_trim(
            mp3.to_string_lossy().into_owned(),
        ));
        assert_eq!(trim_res, Ok(true), "process_auto_trim debe devolver Ok(true)");
        let tags = block_on_ready(crate::api::core_dsp::read_master_tags(
            mp3.to_string_lossy().into_owned(),
        ));
        assert!(
            tags.lead_ms >= 900 && tags.tail_ms >= 900,
            "process_auto_trim debe conservar cues lead/tail (lead={} tail={})",
            tags.lead_ms,
            tags.tail_ms
        );

        // 2) Pipeline streaming silencios.rs sobre el mismo MP3.
        let out = detect_silencios_file(&mp3).expect("detect_silencios_file en MP3");
        let _ = fs::remove_file(&wav);
        let _ = fs::remove_file(&mp3);

        assert_eq!(out.result.lead_kind, "silencio");
        assert_eq!(out.result.trail_kind, "silencio");
        assert!(out.trim.should_trim);
        assert!(
            out.trim.lead_ms >= 1500 && out.trim.lead_ms <= 2200,
            "lead_ms={}",
            out.trim.lead_ms
        );
        assert!(
            out.trim.tail_ms >= 1500 && out.trim.tail_ms <= 2200,
            "tail_ms={}",
            out.trim.tail_ms
        );
        assert!(
            out.peak_memory_bytes < 1_000_000,
            "peak_memory_bytes={}",
            out.peak_memory_bytes
        );
    }

    // ------------------------------------------------------------------
    // (b) Integracion end-to-end con silencios.rs
    // ------------------------------------------------------------------

    #[test]
    fn silencios_pipeline_lead_and_trail_mono_and_stereo() {
        for (sr, ch) in [(44_100u32, 1usize), (44_100, 2), (48_000, 1), (48_000, 2)] {
            let mut pcm = vec![0.0_f32; (sr as usize) * ch];
            pcm.extend(sine_interleaved_f32(sr, ch, 3.0, 440.0, 0.5));
            pcm.extend(vec![0.0_f32; (sr as usize) * ch]);

            let out = detect_silencios_pcm_f32(sr, ch, &pcm);
            assert_eq!(out.sample_rate, sr);
            assert_eq!(out.channels, ch);
            assert_eq!(out.result.lead_kind, "silencio", "sr={sr} ch={ch}");
            assert_eq!(out.result.trail_kind, "silencio", "sr={sr} ch={ch}");
            assert!(out.trim.should_trim, "sr={sr} ch={ch}");
            assert!(!out.trim.is_all_silence, "sr={sr} ch={ch}");
            assert!(
                (out.result.start_s - 0.95).abs() <= 0.05,
                "sr={sr} ch={ch} start_s={}",
                out.result.start_s
            );
            assert!(
                (out.result.end_s - 4.10).abs() <= 0.05,
                "sr={sr} ch={ch} end_s={}",
                out.result.end_s
            );
            assert!(
                out.trim.lead_ms >= 900 && out.trim.lead_ms <= 1050,
                "sr={sr} ch={ch} lead_ms={}",
                out.trim.lead_ms
            );
            assert!(
                out.trim.tail_ms >= 850 && out.trim.tail_ms <= 1050,
                "sr={sr} ch={ch} tail_ms={}",
                out.trim.tail_ms
            );
        }
    }

    #[test]
    fn silencios_pipeline_all_silence_and_no_silence_no_panic() {
        for ch in [1usize, 2usize] {
            let zeros = vec![0.0_f32; 44_100 * ch * 3];
            let out_zero = detect_silencios_pcm_f32(44_100, ch, &zeros);
            assert_eq!(out_zero.result.lead_kind, "pista_casi_muda");
            assert_eq!(out_zero.result.trail_kind, "pista_casi_muda");
            assert!(out_zero.trim.is_all_silence);
            assert!(!out_zero.trim.should_trim);
            assert_eq!(out_zero.trim.lead_ms, 0);
            assert_eq!(out_zero.trim.tail_ms, 0);

            let tone = sine_interleaved_f32(44_100, ch, 3.0, 440.0, 0.5);
            let out_tone = detect_silencios_pcm_f32(44_100, ch, &tone);
            assert_eq!(out_tone.result.lead_kind, "none");
            assert_eq!(out_tone.result.trail_kind, "none");
            assert!(!out_tone.trim.is_all_silence);
            assert!(!out_tone.trim.should_trim);
            assert_eq!(out_tone.trim.start_ms, 0);
        }
    }

    #[test]
    fn silencios_pipeline_empty_and_degenerate_inputs_no_panic() {
        let out_empty = detect_silencios_pcm_f32(48_000, 2, &[]);
        assert_eq!(out_empty.result.lead_kind, "too_short");
        assert_eq!(out_empty.result.trail_kind, "too_short");
        assert!(!out_empty.trim.should_trim);

        let out_sr0 = detect_silencios_pcm_f32(0, 0, &[0.1, -0.1, 0.2]);
        assert_eq!(out_sr0.result.lead_kind, "too_short");
        assert_eq!(out_sr0.channels, 1);

        let out_f64 = detect_silencios_pcm_f64(44_100, 0, &[]);
        assert_eq!(out_f64.result.lead_kind, "too_short");
        assert_eq!(out_f64.channels, 1);
    }

    #[test]
    fn silencios_pipeline_wav_streaming_mono_and_stereo_e2e() {
        for ch in [1u16, 2u16] {
            let wav = temp_path(&format!("e2e_ch{ch}"), "wav");
            let sr = 48_000u32;
            let mut pcm = vec![0.0_f32; (sr as usize) * (ch as usize)];
            pcm.extend(sine_interleaved_f32(sr, ch as usize, 2.5, 520.0, 0.5));
            pcm.extend(vec![0.0_f32; (sr as usize) * (ch as usize)]);
            write_wav_i16(&wav, sr, ch, &pcm);

            let out = detect_silencios_file(&wav).expect("detect_silencios_file WAV");
            let _ = fs::remove_file(&wav);

            assert_eq!(out.sample_rate, sr);
            assert_eq!(out.channels, ch as usize);
            assert_eq!(out.skipped_packets, 0);
            assert_eq!(out.result.lead_kind, "silencio");
            assert_eq!(out.result.trail_kind, "silencio");
            assert!(out.trim.should_trim);
            assert!(out.peak_memory_bytes < 1_000_000);
        }
    }

    #[test]
    fn silencios_pipeline_streaming_10_min_48khz_stereo_memory_bound() {
        let sr = 48_000u32;
        let ch = 2usize;
        let total_secs = 600usize;
        let lead_secs = 2usize;
        let trail_secs = 2usize;
        let chunk_frames = 4096usize;
        let total_frames = (sr as usize) * total_secs;
        let lead_frames = (sr as usize) * lead_secs;
        let trail_start_frame = total_frames - (sr as usize) * trail_secs;

        let mut detector = SilenciosDetector::new(sr, ch);
        let mut peak_bytes = detector.memory_bytes();
        let mut buf = vec![0.0_f32; chunk_frames * ch];

        let mut frame_idx = 0usize;
        while frame_idx < total_frames {
            let n = (total_frames - frame_idx).min(chunk_frames);
            for i in 0..n {
                let g = frame_idx + i;
                let s = if g < lead_frames || g >= trail_start_frame {
                    0.0_f32
                } else if ((g / 54) & 1) == 0 {
                    0.4_f32
                } else {
                    -0.4_f32
                };
                buf[i * ch] = s;
                buf[i * ch + 1] = s;
            }
            detector.push_interleaved_f32(&buf[..n * ch]);
            peak_bytes = peak_bytes.max(detector.memory_bytes());
            frame_idx += n;
        }

        let result = detector.finalize();
        let trim = trim_plan_from_result(&result);

        assert_eq!(result.lead_kind, "silencio");
        assert_eq!(result.trail_kind, "silencio");
        assert!(trim.should_trim);
        assert!(
            (result.start_s - 1.95).abs() <= 0.05,
            "start_s={}",
            result.start_s
        );
        assert!(
            (result.end_s - 598.10).abs() <= 0.05,
            "end_s={}",
            result.end_s
        );
        assert!(
            peak_bytes < 1_000_000,
            "memoria streaming 10 min @ 48 kHz estereo excedio 1 MB: {} B",
            peak_bytes
        );
        assert!(
            peak_bytes < 100 * 1024 * 1024,
            "memoria excedio tope 100 MB: {} B",
            peak_bytes
        );
    }
}
