//! 3.2.55 (BPM lote, Gabriel t487u): programa unico de BPM para una carpeta.
//!
//! Usa EXACTAMENTE el motor de la app (`core_dsp::bpm_probe`: rejilla de
//! GatoMix + arbitro Beat This! final0 int8) y la misma escritura
//! (`core_dsp::bpm_commit`: TBPM + GMX_GRID + TLEN). Aqui solo hay lista de
//! archivos, reanudacion, informe y resumen.
//!
//! Por defecto SOLO LECTURA (`--dry-run`): no abre nada en escritura dentro de
//! `--dir`; el informe va a `--out`. `--write` exige ademas
//! `--autorizado-gabriel` y `--backup <carpeta>` (o `--no-backup`).

use std::collections::{HashMap, HashSet};
use std::fs;
use std::io::Write;
use std::path::{Path, PathBuf};
use std::time::{Instant, SystemTime, UNIX_EPOCH};

use crate::api::core_dsp::{bpm_commit, bpm_probe_bg, bpm_stored};

/// Tolerancia por defecto entre el TBPM del archivo y el nuevo.
pub const DEFAULT_TOL: f64 = 0.5;

#[derive(Debug, Clone, PartialEq)]
pub struct Opts {
    pub dir: PathBuf,
    pub out: PathBuf,
    pub models: Option<PathBuf>,
    pub write: bool,
    pub authorized: bool,
    pub backup: Option<PathBuf>,
    pub no_backup: bool,
    pub limit: Option<usize>,
    pub spread: bool,
    pub matches: Option<String>,
    pub tol: f64,
    pub threads: u32,
}

pub const USAGE: &str = "gatomix_bpm_lote --dir <carpeta> [--out <carpeta>] [--models <carpeta>]\n\
  [--dry-run] [--limit N] [--spread] [--match <texto>] [--tol 0.5] [--threads 2]\n\
  [--write --autorizado-gabriel (--backup <carpeta> | --no-backup)]\n\
Por defecto solo lectura: mide con el motor real (Beat This! final0 int8) y\n\
compara con el TBPM del archivo. Informe y reanudacion en --out.";

fn default_out() -> PathBuf {
    let home = std::env::var_os("USERPROFILE")
        .or_else(|| std::env::var_os("HOME"))
        .map(PathBuf::from)
        .unwrap_or_else(|| PathBuf::from("."));
    home.join("Music").join("Laboratorio").join("bpm_regenial")
}

pub fn parse_args(args: &[String]) -> Result<Opts, String> {
    let mut o = Opts {
        dir: PathBuf::new(),
        out: default_out(),
        models: None,
        write: false,
        authorized: false,
        backup: None,
        no_backup: false,
        limit: None,
        spread: false,
        matches: None,
        tol: DEFAULT_TOL,
        threads: 2,
    };
    let mut have_dir = false;
    let mut i = 0;
    while i < args.len() {
        let a = args[i].as_str();
        let mut val = |name: &str| -> Result<String, String> {
            i += 1;
            args.get(i).cloned().filter(|v| !v.is_empty()).ok_or(format!("falta el valor de {name}"))
        };
        match a {
            "--dir" => {
                o.dir = PathBuf::from(val("--dir")?);
                have_dir = true;
            }
            "--out" => o.out = PathBuf::from(val("--out")?),
            "--models" => o.models = Some(PathBuf::from(val("--models")?)),
            "--dry-run" => o.write = false,
            "--write" => o.write = true,
            "--autorizado-gabriel" => o.authorized = true,
            "--backup" => o.backup = Some(PathBuf::from(val("--backup")?)),
            "--no-backup" => o.no_backup = true,
            "--limit" => {
                let n: usize = val("--limit")?.parse().map_err(|_| "--limit pide un entero".to_string())?;
                o.limit = Some(n);
            }
            "--spread" => o.spread = true,
            "--match" => o.matches = Some(val("--match")?.to_lowercase()),
            "--tol" => {
                o.tol = val("--tol")?.parse().map_err(|_| "--tol pide un numero".to_string())?;
                if !(o.tol.is_finite() && o.tol >= 0.0) {
                    return Err("--tol debe ser >= 0".into());
                }
            }
            "--threads" => {
                o.threads = val("--threads")?.parse().map_err(|_| "--threads pide un entero".to_string())?;
                if o.threads == 0 {
                    return Err("--threads debe ser >= 1".into());
                }
            }
            "--help" | "-h" => return Err(String::new()),
            other => return Err(format!("argumento desconocido: {other}")),
        }
        i += 1;
    }
    if !have_dir {
        return Err("falta --dir".into());
    }
    if o.write {
        if !o.authorized {
            return Err("--write exige --autorizado-gabriel (solo con su OK explicito)".into());
        }
        if o.backup.is_none() && !o.no_backup {
            return Err("--write exige --backup <carpeta> o --no-backup".into());
        }
        if o.backup.is_some() && o.no_backup {
            return Err("--backup y --no-backup se contradicen".into());
        }
    } else if o.authorized || o.backup.is_some() || o.no_backup {
        return Err("--autorizado-gabriel/--backup/--no-backup solo con --write".into());
    }
    Ok(o)
}

// ---------------------------------------------------------------- clasificar

#[derive(Debug, Clone, Copy, PartialEq, Eq)]
pub enum Kind {
    SinTbpm,
    Ok,
    Fino,
    OctavaX2,
    OctavaX05,
    Otro,
}

impl Kind {
    pub fn name(self) -> &'static str {
        match self {
            Kind::SinTbpm => "sin_tbpm",
            Kind::Ok => "ok",
            Kind::Fino => "fino",
            Kind::OctavaX2 => "octava_x2",
            Kind::OctavaX05 => "octava_x0.5",
            Kind::Otro => "otro",
        }
    }
}

/// `old` = TBPM del archivo (0 si no hay), `new` = BPM arbitrado.
/// octava_x2: el nuevo es el doble del viejo; octava_x0.5: la mitad (4 %).
pub fn classify(old: f64, new: f64, tol: f64) -> Kind {
    if !(old.is_finite() && old > 0.0) {
        return Kind::SinTbpm;
    }
    let d = (new - old).abs();
    if d <= tol {
        return Kind::Ok;
    }
    let r = new / old;
    if ((r - 2.0) / 2.0).abs() <= 0.04 {
        Kind::OctavaX2
    } else if ((r - 0.5) / 0.5).abs() <= 0.04 {
        Kind::OctavaX05
    } else if d <= 2.0 {
        Kind::Fino
    } else {
        Kind::Otro
    }
}

/// BPM del encabezado de un GMX_GRID (`ancla;periodo[|...]`).
pub fn grid_head_bpm(grid: &str) -> Option<f64> {
    let head = grid.split('|').next()?;
    let period: f64 = head.split(';').nth(1)?.trim().parse().ok()?;
    (period.is_finite() && period > 0.0).then(|| 60_000.0 / period)
}

// ---------------------------------------------------------------- JSON plano

#[derive(Debug, Clone, PartialEq)]
pub enum Val {
    Str(String),
    Num(f64),
    Bool(bool),
    Null,
}

fn esc(s: &str) -> String {
    let mut o = String::with_capacity(s.len() + 2);
    for c in s.chars() {
        match c {
            '"' => o.push_str("\\\""),
            '\\' => o.push_str("\\\\"),
            '\n' => o.push_str("\\n"),
            '\r' => o.push_str("\\r"),
            '\t' => o.push_str("\\t"),
            c if (c as u32) < 0x20 => o.push_str(&format!("\\u{:04x}", c as u32)),
            c => o.push(c),
        }
    }
    o
}

pub fn to_json(fields: &[(&str, Val)]) -> String {
    let mut s = String::from("{");
    for (i, (k, v)) in fields.iter().enumerate() {
        if i > 0 {
            s.push(',');
        }
        s.push_str(&format!("\"{}\":", esc(k)));
        match v {
            Val::Str(t) => s.push_str(&format!("\"{}\"", esc(t))),
            Val::Num(n) if n.is_finite() => s.push_str(&format!("{n}")),
            Val::Num(_) | Val::Null => s.push_str("null"),
            Val::Bool(b) => s.push_str(if *b { "true" } else { "false" }),
        }
    }
    s.push('}');
    s
}

/// Lee un objeto plano (las filas que escribe `to_json`).
pub fn parse_json(line: &str) -> Option<HashMap<String, Val>> {
    let c: Vec<char> = line.trim().chars().collect();
    let mut i = 0;
    let str_at = |i: &mut usize| -> Option<String> {
        if c.get(*i) != Some(&'"') {
            return None;
        }
        *i += 1;
        let mut out = String::new();
        while *i < c.len() {
            match c[*i] {
                '"' => {
                    *i += 1;
                    return Some(out);
                }
                '\\' => {
                    *i += 1;
                    match *c.get(*i)? {
                        'n' => out.push('\n'),
                        'r' => out.push('\r'),
                        't' => out.push('\t'),
                        'u' => {
                            let hex: String = c.get(*i + 1..*i + 5)?.iter().collect();
                            out.push(char::from_u32(u32::from_str_radix(&hex, 16).ok()?)?);
                            *i += 4;
                        }
                        other => out.push(other),
                    }
                    *i += 1;
                }
                ch => {
                    out.push(ch);
                    *i += 1;
                }
            }
        }
        None
    };
    if c.first() != Some(&'{') {
        return None;
    }
    i += 1;
    let mut map = HashMap::new();
    loop {
        if c.get(i) == Some(&'}') {
            return Some(map);
        }
        let key = str_at(&mut i)?;
        if c.get(i) != Some(&':') {
            return None;
        }
        i += 1;
        let val = if c.get(i) == Some(&'"') {
            Val::Str(str_at(&mut i)?)
        } else {
            let start = i;
            while i < c.len() && c[i] != ',' && c[i] != '}' {
                i += 1;
            }
            let t: String = c[start..i].iter().collect();
            match t.trim() {
                "null" => Val::Null,
                "true" => Val::Bool(true),
                "false" => Val::Bool(false),
                n => Val::Num(n.parse().ok()?),
            }
        };
        map.insert(key, val);
        match c.get(i) {
            Some(',') => i += 1,
            Some('}') => return Some(map),
            _ => return None,
        }
    }
}

// ---------------------------------------------------------------------- fila

#[derive(Debug, Clone, PartialEq)]
pub struct Row {
    pub path: String,
    pub size: u64,
    pub mtime_ms: i64,
    pub ok: bool,
    pub error: Option<String>,
    pub old: Option<f64>,
    pub grid_old: Option<f64>,
    pub measured: Option<f64>,
    pub reference: Option<f64>,
    pub new: Option<f64>,
    pub kind: String,
    pub secs: f64,
    pub scope: String,
    /// "medido" (solo lectura), "escrito" o "sin_cambio" (modo --write).
    pub action: String,
}

fn num(v: Option<f64>) -> Val {
    v.map(Val::Num).unwrap_or(Val::Null)
}

impl Row {
    pub fn to_json(&self) -> String {
        to_json(&[
            ("path", Val::Str(self.path.clone())),
            ("size", Val::Num(self.size as f64)),
            ("mtime_ms", Val::Num(self.mtime_ms as f64)),
            ("ok", Val::Bool(self.ok)),
            ("error", self.error.clone().map(Val::Str).unwrap_or(Val::Null)),
            ("tbpm_viejo", num(self.old)),
            ("grid_viejo", num(self.grid_old)),
            ("medido", num(self.measured)),
            ("beat_this", num(self.reference)),
            ("bpm_nuevo", num(self.new)),
            ("tipo", Val::Str(self.kind.clone())),
            ("segundos", Val::Num(self.secs)),
            ("alcance", Val::Str(self.scope.clone())),
            ("accion", Val::Str(self.action.clone())),
        ])
    }

    pub fn from_json(line: &str) -> Option<Row> {
        let m = parse_json(line)?;
        let s = |k: &str| match m.get(k) {
            Some(Val::Str(t)) => Some(t.clone()),
            _ => None,
        };
        let n = |k: &str| match m.get(k) {
            Some(Val::Num(x)) => Some(*x),
            _ => None,
        };
        Some(Row {
            path: s("path")?,
            size: n("size")? as u64,
            mtime_ms: n("mtime_ms")? as i64,
            ok: matches!(m.get("ok"), Some(Val::Bool(true))),
            error: s("error"),
            old: n("tbpm_viejo"),
            grid_old: n("grid_viejo"),
            measured: n("medido"),
            reference: n("beat_this"),
            new: n("bpm_nuevo"),
            kind: s("tipo").unwrap_or_default(),
            secs: n("segundos").unwrap_or(0.0),
            scope: s("alcance").unwrap_or_default(),
            action: s("accion").unwrap_or_default(),
        })
    }

    fn key(&self) -> (String, u64, i64) {
        (self.path.clone(), self.size, self.mtime_ms)
    }
}

pub fn file_stamp(path: &Path) -> Option<(u64, i64)> {
    let md = fs::metadata(path).ok()?;
    let ms = md.modified().ok()?.duration_since(UNIX_EPOCH).ok()?.as_millis() as i64;
    Some((md.len(), ms))
}

// ------------------------------------------------------------------- listado

/// MP3 de `dir` (recursivo, sin carpetas ocultas ni pistas `_K`), ordenados.
pub fn list_mp3(dir: &Path) -> Vec<PathBuf> {
    let mut out = Vec::new();
    let mut stack = vec![dir.to_path_buf()];
    while let Some(d) = stack.pop() {
        let Ok(rd) = fs::read_dir(&d) else { continue };
        for e in rd.flatten() {
            let p = e.path();
            let name = e.file_name().to_string_lossy().to_string();
            let Ok(ft) = e.file_type() else { continue };
            if ft.is_dir() {
                if !name.starts_with('.') {
                    stack.push(p);
                }
            } else if ft.is_file() {
                let lower = name.to_lowercase();
                if let Some(stem) = lower.strip_suffix(".mp3") {
                    if !stem.ends_with("_k") {
                        out.push(p);
                    }
                }
            }
        }
    }
    out.sort_by_key(|p| p.to_string_lossy().to_lowercase());
    out
}

/// Elige hasta `limit` archivos: los primeros o, con `spread`, repartidos
/// de forma pareja por toda la lista (varias carpetas).
pub fn pick(files: Vec<PathBuf>, limit: Option<usize>, spread: bool) -> Vec<PathBuf> {
    let Some(n) = limit else { return files };
    if n == 0 || files.is_empty() {
        return Vec::new();
    }
    if !spread || n >= files.len() {
        return files.into_iter().take(n).collect();
    }
    (0..n).map(|i| files[i * files.len() / n].clone()).collect()
}

// -------------------------------------------------------------- procesar uno

fn backup_copy(src: &Path, root: &Path, backup: &Path) -> Result<(), String> {
    let rel = src.strip_prefix(root).unwrap_or(src);
    let dest = backup.join(rel);
    if dest.exists() {
        return Ok(()); // la primera copia es el original: nunca se pisa
    }
    if let Some(parent) = dest.parent() {
        fs::create_dir_all(parent).map_err(|e| format!("respaldo: {e}"))?;
    }
    fs::copy(src, &dest).map_err(|e| format!("respaldo: {e}"))?;
    Ok(())
}

pub fn process_file(path: &Path, o: &Opts) -> Row {
    let t0 = Instant::now();
    let p = path.to_string_lossy().to_string();
    let (size, mtime_ms) = file_stamp(path).unwrap_or((0, 0));
    let mut row = Row {
        path: p.clone(),
        size,
        mtime_ms,
        ok: false,
        error: None,
        old: None,
        grid_old: None,
        measured: None,
        reference: None,
        new: None,
        kind: String::new(),
        secs: 0.0,
        scope: String::new(),
        action: "medido".into(),
    };
    let stored = bpm_stored(&p);
    row.old = (stored.old > 0.0).then_some(stored.old);
    row.grid_old = stored.grid.as_deref().and_then(grid_head_bpm);
    match bpm_probe_bg(&p) {
        Err(e) => row.error = Some(e),
        Ok(probe) => {
            row.measured = Some(probe.measured);
            row.reference = probe.reference;
            row.new = Some(probe.bpm);
            row.scope = probe.scope.to_string();
            row.kind = classify(stored.old, probe.bpm, o.tol).name().to_string();
            row.ok = true;
            if o.write {
                let grid_off = row.grid_old.map(|g| (g - probe.bpm).abs() > o.tol).unwrap_or(false);
                let changed = row.kind != Kind::Ok.name() || grid_off;
                if !changed {
                    row.action = "sin_cambio".into();
                } else {
                    let mut tag = stored.tag;
                    let r = match &o.backup {
                        Some(b) => backup_copy(path, &o.dir, b),
                        None => Ok(()),
                    }
                    .and_then(|_| bpm_commit(&p, &mut tag, &probe))
                    .and_then(|_| {
                        let back = bpm_stored(&p).old;
                        if (back - probe.bpm).abs() <= 0.011 {
                            Ok(())
                        } else {
                            Err(format!("verificacion: TBPM leido {back} != {}", probe.bpm))
                        }
                    });
                    match r {
                        Ok(()) => {
                            row.action = "escrito".into();
                            if let Some((sz, mt)) = file_stamp(path) {
                                row.size = sz;
                                row.mtime_ms = mt;
                            }
                        }
                        Err(e) => {
                            row.ok = false;
                            row.error = Some(e);
                        }
                    }
                }
            }
        }
    }
    row.secs = t0.elapsed().as_secs_f64();
    row
}

// ------------------------------------------------------------------- resumen

#[derive(Debug, Default, PartialEq)]
pub struct Summary {
    pub total: usize,
    pub errors: usize,
    pub ok: usize,
    pub fino: usize,
    pub octava_x2: usize,
    pub octava_x05: usize,
    pub otro: usize,
    pub sin_tbpm: usize,
    pub grid_distinto: usize,
    pub sin_referencia: usize,
    pub escritos: usize,
    pub avg_secs: f64,
}

impl Summary {
    pub fn changes(&self) -> usize {
        self.fino + self.octava_x2 + self.octava_x05 + self.otro + self.sin_tbpm
    }
}

pub fn summarize(rows: &[Row], tol: f64) -> Summary {
    let mut s = Summary { total: rows.len(), ..Default::default() };
    let mut secs = 0.0;
    for r in rows {
        if !r.ok {
            s.errors += 1;
            continue;
        }
        secs += r.secs;
        match r.kind.as_str() {
            "ok" => s.ok += 1,
            "fino" => s.fino += 1,
            "octava_x2" => s.octava_x2 += 1,
            "octava_x0.5" => s.octava_x05 += 1,
            "otro" => s.otro += 1,
            _ => s.sin_tbpm += 1,
        }
        if r.reference.is_none() {
            s.sin_referencia += 1;
        }
        if let (Some(g), Some(n)) = (r.grid_old, r.new) {
            if (g - n).abs() > tol {
                s.grid_distinto += 1;
            }
        }
        if r.action == "escrito" {
            s.escritos += 1;
        }
    }
    let n_ok = s.total - s.errors;
    s.avg_secs = if n_ok > 0 { secs / n_ok as f64 } else { 0.0 };
    s
}

pub fn format_summary(title: &str, s: &Summary) -> String {
    format!(
        "{title}\n  analizados: {}\n  ya OK (<= tolerancia): {}\n  cambiarian de BPM: {} (fino 0,5-2: {} | octava x2: {} | octava x0,5: {} | otro: {} | sin TBPM: {})\n  con rejilla vieja distinta del BPM nuevo: {}\n  sin referencia de Beat This!: {}\n  escritos: {}\n  errores: {}\n  tiempo promedio por cancion: {:.2} s\n",
        s.total,
        s.ok,
        s.changes(),
        s.fino,
        s.octava_x2,
        s.octava_x05,
        s.otro,
        s.sin_tbpm,
        s.grid_distinto,
        s.sin_referencia,
        s.escritos,
        s.errors,
        s.avg_secs
    )
}

fn csv_cell(s: &str) -> String {
    if s.contains([',', '"', '\n']) {
        format!("\"{}\"", s.replace('"', "\"\""))
    } else {
        s.to_string()
    }
}

pub fn csv_text(rows: &[Row]) -> String {
    let f = |v: Option<f64>| v.map(|x| format!("{x:.2}")).unwrap_or_default();
    let mut s = String::from("archivo,tbpm_viejo,grid_viejo,medido_gatomix,beat_this,bpm_nuevo,delta,tipo,segundos,accion,error\r\n");
    for r in rows {
        let delta = match (r.old, r.new) {
            (Some(o), Some(n)) => format!("{:.2}", n - o),
            _ => String::new(),
        };
        s.push_str(&format!(
            "{},{},{},{},{},{},{},{},{:.2},{},{}\r\n",
            csv_cell(&r.path),
            f(r.old),
            f(r.grid_old),
            f(r.measured),
            f(r.reference),
            f(r.new),
            delta,
            r.kind,
            r.secs,
            r.action,
            csv_cell(r.error.as_deref().unwrap_or(""))
        ));
    }
    s
}

fn load_rows(path: &Path) -> Vec<Row> {
    fs::read_to_string(path)
        .map(|t| t.lines().filter_map(Row::from_json).collect())
        .unwrap_or_default()
}

// -------------------------------------------------------------------- modelo

fn find_repo_models() -> Option<PathBuf> {
    let exe = std::env::current_exe().ok()?;
    exe.ancestors()
        .map(|a| a.join("assets").join("models").join("beat_this"))
        .find(|d| crate::beat_this_octave::find_model_dir_in(&[d.clone()]).is_some())
}

// ----------------------------------------------------------------------- run

/// Punto de entrada del programa. Devuelve el codigo de salida.
pub fn run(args: Vec<String>) -> i32 {
    let o = match parse_args(&args) {
        Ok(o) => o,
        Err(e) => {
            if !e.is_empty() {
                eprintln!("gatomix_bpm_lote: {e}");
            }
            eprintln!("{USAGE}");
            return 2;
        }
    };
    if !o.dir.is_dir() {
        eprintln!("gatomix_bpm_lote: no existe --dir {}", o.dir.display());
        return 4;
    }
    if std::env::var_os("RTEN_NUM_THREADS").is_none() {
        std::env::set_var("RTEN_NUM_THREADS", o.threads.to_string());
    }
    let models = o.models.clone().or_else(find_repo_models);
    if let Some(m) = &models {
        std::env::set_var(crate::beat_this_octave::ENV_MODEL_DIR, m);
    }
    if !crate::beat_this_octave::available() {
        eprintln!(
            "gatomix_bpm_lote: Beat This! final0 int8 NO disponible (carpeta de modelos: {}). Sin el arbitro el resultado seria solo lo medido: no se corre.",
            models.as_ref().map(|m| m.display().to_string()).unwrap_or_else(|| "ninguna".into())
        );
        return 3;
    }
    if let Err(e) = fs::create_dir_all(&o.out) {
        eprintln!("gatomix_bpm_lote: no se pudo crear --out {}: {e}", o.out.display());
        return 4;
    }
    let mode = if o.write { "escritura" } else { "solo_lectura" };
    let jsonl = o.out.join(if o.write { "bpm_escritura.jsonl" } else { "bpm_solo_lectura.jsonl" });
    let csv = o.out.join(if o.write { "bpm_escritura.csv" } else { "bpm_solo_lectura.csv" });

    let all = list_mp3(&o.dir);
    let done: HashSet<(String, u64, i64)> =
        load_rows(&jsonl).into_iter().filter(|r| r.ok).map(|r| r.key()).collect();
    let candidates: Vec<PathBuf> = all
        .iter()
        .filter(|p| {
            o.matches
                .as_ref()
                .map(|m| p.file_name().map(|n| n.to_string_lossy().to_lowercase().contains(m)).unwrap_or(false))
                .unwrap_or(true)
        })
        .cloned()
        .collect();
    let pending: Vec<PathBuf> = candidates
        .iter()
        .filter(|p| {
            let key = file_stamp(p).map(|(s, m)| (p.to_string_lossy().to_string(), s, m));
            !key.map(|k| done.contains(&k)).unwrap_or(false)
        })
        .cloned()
        .collect();
    let skipped = candidates.len() - pending.len();
    let todo = pick(pending, o.limit, o.spread);
    println!(
        "gatomix_bpm_lote [{mode}] dir={} mp3={} (sin _K) saltados_por_reanudacion={} a_procesar={} modelo={}",
        o.dir.display(),
        all.len(),
        skipped,
        todo.len(),
        models.map(|m| m.display().to_string()).unwrap_or_default()
    );
    let mut out_f = match fs::OpenOptions::new().create(true).append(true).open(&jsonl) {
        Ok(f) => f,
        Err(e) => {
            eprintln!("gatomix_bpm_lote: no se pudo abrir {}: {e}", jsonl.display());
            return 4;
        }
    };
    let t_all = Instant::now();
    let mut this_run: Vec<Row> = Vec::new();
    for (i, p) in todo.iter().enumerate() {
        let r = process_file(p, &o);
        let name = p.file_name().map(|n| n.to_string_lossy().to_string()).unwrap_or_default();
        let show = |v: Option<f64>| v.map(|x| format!("{x:.2}")).unwrap_or_else(|| "-".into());
        println!(
            "[{}/{}] {} viejo={} medido={} beat_this={} nuevo={} {:.1}s {}{}  {}",
            i + 1,
            todo.len(),
            if r.ok { r.kind.as_str() } else { "ERROR" },
            show(r.old),
            show(r.measured),
            show(r.reference),
            show(r.new),
            r.secs,
            r.action,
            r.error.as_ref().map(|e| format!(" ({e})")).unwrap_or_default(),
            name
        );
        let _ = writeln!(out_f, "{}", r.to_json());
        let _ = out_f.flush();
        this_run.push(r);
    }
    let all_rows = load_rows(&jsonl);
    let _ = fs::write(&csv, csv_text(&all_rows));
    let s_run = summarize(&this_run, o.tol);
    let s_all = summarize(&all_rows, o.tol);
    let stamp = SystemTime::now().duration_since(UNIX_EPOCH).map(|d| d.as_secs()).unwrap_or(0);
    let mut text = format_summary(&format!("== RESUMEN de esta corrida [{mode}] =="), &s_run);
    text.push_str(&format!("  tiempo total de la corrida: {:.1} s\n", t_all.elapsed().as_secs_f64()));
    text.push_str(&format_summary("== ACUMULADO en el informe ==", &s_all));
    text.push_str(&format!("Informe: {}\nCSV: {}\n", jsonl.display(), csv.display()));
    println!("\n{text}");
    let _ = fs::write(o.out.join(format!("resumen_{mode}_{stamp}.txt")), &text);
    0
}

#[cfg(test)]
mod tests {
    use super::*;

    fn a(v: &[&str]) -> Vec<String> {
        v.iter().map(|s| s.to_string()).collect()
    }

    #[test]
    fn lote_3255_por_defecto_solo_lectura_y_dir_obligatorio() {
        assert!(parse_args(&a(&[])).is_err());
        let o = parse_args(&a(&["--dir", "X"])).unwrap();
        assert!(!o.write && o.limit.is_none() && o.tol == 0.5 && o.threads == 2);
        let o = parse_args(&a(&["--dir", "X", "--limit", "5", "--spread", "--match", "SOL", "--out", "O", "--models", "M"])).unwrap();
        assert_eq!(o.limit, Some(5));
        assert!(o.spread);
        assert_eq!(o.matches.as_deref(), Some("sol"));
        assert_eq!(o.models, Some(PathBuf::from("M")));
        assert!(parse_args(&a(&["--dir", "X", "--limit", "x"])).is_err());
        assert!(parse_args(&a(&["--dir", "X", "--bogus"])).is_err());
    }

    #[test]
    fn lote_3255_write_exige_autorizacion_y_respaldo() {
        assert!(parse_args(&a(&["--dir", "X", "--write"])).is_err());
        assert!(parse_args(&a(&["--dir", "X", "--write", "--autorizado-gabriel"])).is_err());
        assert!(parse_args(&a(&["--dir", "X", "--write", "--backup", "B"])).is_err());
        assert!(parse_args(&a(&["--dir", "X", "--write", "--autorizado-gabriel", "--backup", "B", "--no-backup"])).is_err());
        assert!(parse_args(&a(&["--dir", "X", "--write", "--autorizado-gabriel", "--backup", "B"])).unwrap().write);
        assert!(parse_args(&a(&["--dir", "X", "--write", "--autorizado-gabriel", "--no-backup"])).unwrap().write);
        // Las banderas de escritura sin --write se rechazan (no hay escritura "a medias").
        assert!(parse_args(&a(&["--dir", "X", "--autorizado-gabriel"])).is_err());
        assert!(parse_args(&a(&["--dir", "X", "--backup", "B"])).is_err());
    }

    #[test]
    fn lote_3255_clasifica_octavas_y_tolerancia() {
        assert_eq!(classify(0.0, 120.0, 0.5), Kind::SinTbpm);
        assert_eq!(classify(120.3, 120.7, 0.5), Kind::Ok);
        assert_eq!(classify(120.0, 121.5, 0.5), Kind::Fino);
        assert_eq!(classify(92.0, 181.0, 0.5), Kind::OctavaX2);
        assert_eq!(classify(184.0, 92.0, 0.5), Kind::OctavaX05);
        assert_eq!(classify(96.0, 177.44, 0.5), Kind::Otro);
        assert_eq!(classify(100.0, 100.5, 0.5), Kind::Ok);
    }

    #[test]
    fn lote_3255_bpm_del_encabezado_de_la_rejilla() {
        assert!((grid_head_bpm("812.000;500.000").unwrap() - 120.0).abs() < 1e-9);
        assert!((grid_head_bpm("0.000;1000.000|0.000,0.000,1000.000").unwrap() - 60.0).abs() < 1e-9);
        assert_eq!(grid_head_bpm("basura"), None);
        assert_eq!(grid_head_bpm("1;0"), None);
    }

    #[test]
    fn lote_3255_json_ida_y_vuelta_con_comillas_barras_y_acentos() {
        let r = Row {
            path: "C:\\Música\\Ñandú \"en vivo\", (1).mp3".into(),
            size: 7_654_321,
            mtime_ms: 1_764_700_000_123,
            ok: true,
            error: None,
            old: Some(92.0),
            grid_old: None,
            measured: Some(181.37),
            reference: Some(91.8),
            new: Some(90.69),
            kind: "octava_x0.5".into(),
            secs: 12.34,
            scope: "FULL".into(),
            action: "medido".into(),
        };
        let line = r.to_json();
        assert!(!line.contains('\n'));
        assert_eq!(Row::from_json(&line).unwrap(), r);
        let e = Row { ok: false, error: Some("Sin periodicidad".into()), old: None, new: None, measured: None, reference: None, ..r.clone() };
        assert_eq!(Row::from_json(&e.to_json()).unwrap(), e);
        assert!(Row::from_json("no es json").is_none());
        assert!(Row::from_json("{\"path\":\"x\"").is_none());
    }

    #[test]
    fn lote_3255_listado_sin_k_ocultas_ni_otros_formatos() {
        let d = std::env::temp_dir().join(format!("gmx_lote_ls_{}", std::process::id()));
        let _ = fs::remove_dir_all(&d);
        fs::create_dir_all(d.join("Salsa")).unwrap();
        fs::create_dir_all(d.join(".gatomix_original")).unwrap();
        for f in ["Salsa/B.mp3", "Salsa/A.MP3", "Salsa/A_K.mp3", "Salsa/a_k.MP3", "Salsa/A.lrc", "Salsa/x.m4a", ".gatomix_original/Z.mp3", "C.mp3"] {
            fs::write(d.join(f), b"x").unwrap();
        }
        let names: Vec<String> = list_mp3(&d)
            .iter()
            .map(|p| p.strip_prefix(&d).unwrap().to_string_lossy().replace('\\', "/"))
            .collect();
        assert_eq!(names, vec!["C.mp3", "Salsa/A.MP3", "Salsa/B.mp3"]);
        let _ = fs::remove_dir_all(&d);
    }

    #[test]
    fn lote_3255_limit_primeros_y_repartidos() {
        let files: Vec<PathBuf> = (0..100).map(|i| PathBuf::from(format!("{i:03}.mp3"))).collect();
        let first = pick(files.clone(), Some(5), false);
        assert_eq!(first.iter().map(|p| p.to_string_lossy().to_string()).collect::<Vec<_>>(), vec!["000.mp3", "001.mp3", "002.mp3", "003.mp3", "004.mp3"]);
        let spread = pick(files.clone(), Some(5), true);
        assert_eq!(spread.iter().map(|p| p.to_string_lossy().to_string()).collect::<Vec<_>>(), vec!["000.mp3", "020.mp3", "040.mp3", "060.mp3", "080.mp3"]);
        assert_eq!(pick(files.clone(), None, true).len(), 100);
        assert_eq!(pick(files.clone(), Some(500), true).len(), 100);
        assert!(pick(files, Some(0), false).is_empty());
    }

    #[test]
    fn lote_3255_resumen_cuenta_cada_tipo_y_promedia() {
        let mk = |kind: &str, ok: bool, old: Option<f64>, new: Option<f64>, grid: Option<f64>, secs: f64, reference: Option<f64>| Row {
            path: format!("{kind}.mp3"),
            size: 1,
            mtime_ms: 1,
            ok,
            error: (!ok).then(|| "x".to_string()),
            old,
            grid_old: grid,
            measured: new,
            reference,
            new,
            kind: kind.into(),
            secs,
            scope: "FULL".into(),
            action: "medido".into(),
        };
        let rows = vec![
            mk("ok", true, Some(120.0), Some(120.2), Some(120.0), 10.0, Some(120.0)),
            mk("octava_x2", true, Some(92.0), Some(181.0), Some(92.0), 20.0, Some(181.0)),
            mk("octava_x0.5", true, Some(184.0), Some(92.0), None, 30.0, None),
            mk("fino", true, Some(120.0), Some(121.5), None, 10.0, Some(121.0)),
            mk("otro", true, Some(96.0), Some(177.4), None, 10.0, Some(177.0)),
            mk("sin_tbpm", true, None, Some(100.0), None, 10.0, Some(100.0)),
            mk("", false, None, None, None, 99.0, None),
        ];
        let s = summarize(&rows, 0.5);
        assert_eq!((s.total, s.errors, s.ok, s.fino, s.octava_x2, s.octava_x05, s.otro, s.sin_tbpm), (7, 1, 1, 1, 1, 1, 1, 1));
        assert_eq!(s.changes(), 5);
        assert_eq!(s.grid_distinto, 1);
        assert_eq!(s.sin_referencia, 1);
        assert!((s.avg_secs - 15.0).abs() < 1e-9, "promedio {}", s.avg_secs);
        let txt = format_summary("T", &s);
        assert!(txt.contains("analizados: 7") && txt.contains("octava x2: 1") && txt.contains("errores: 1"));
    }

    #[test]
    fn lote_3255_csv_escapa_y_calcula_delta() {
        let r = Row {
            path: "a,b \"c\".mp3".into(),
            size: 1,
            mtime_ms: 1,
            ok: true,
            error: None,
            old: Some(92.0),
            grid_old: None,
            measured: Some(181.0),
            reference: Some(181.2),
            new: Some(181.0),
            kind: "octava_x2".into(),
            secs: 3.0,
            scope: "FULL".into(),
            action: "medido".into(),
        };
        let t = csv_text(&[r]);
        let mut lines = t.lines();
        assert!(lines.next().unwrap().starts_with("archivo,tbpm_viejo"));
        assert_eq!(lines.next().unwrap(), "\"a,b \"\"c\"\".mp3\",92.00,,181.00,181.20,181.00,89.00,octava_x2,3.00,medido,");
    }

    #[test]
    fn lote_3255_reanudacion_por_ruta_tamano_y_mtime() {
        let d = std::env::temp_dir().join(format!("gmx_lote_rs_{}", std::process::id()));
        let _ = fs::remove_dir_all(&d);
        fs::create_dir_all(&d).unwrap();
        let f = d.join("t.mp3");
        fs::write(&f, b"abc").unwrap();
        let (sz, mt) = file_stamp(&f).unwrap();
        let row = Row { path: f.to_string_lossy().to_string(), size: sz, mtime_ms: mt, ok: true, error: None, old: None, grid_old: None, measured: None, reference: None, new: None, kind: "ok".into(), secs: 1.0, scope: String::new(), action: "medido".into() };
        let jl = d.join("r.jsonl");
        fs::write(&jl, format!("{}\n{}\n", row.to_json(), "basura")).unwrap();
        let rows = load_rows(&jl);
        assert_eq!(rows.len(), 1, "la linea rota se ignora");
        let done: HashSet<_> = rows.iter().map(|r| r.key()).collect();
        assert!(done.contains(&(f.to_string_lossy().to_string(), sz, mt)));
        fs::write(&f, b"abcd").unwrap(); // cambia el tamano: ya no coincide
        let (sz2, mt2) = file_stamp(&f).unwrap();
        assert!(!done.contains(&(f.to_string_lossy().to_string(), sz2, mt2)));
        let _ = fs::remove_dir_all(&d);
    }
}
