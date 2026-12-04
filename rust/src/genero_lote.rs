//! 3.2.56 (Genero Paso 1, Gabriel t504u/t505u): programa unico de genero por
//! carpeta con el motor `clap2_genre` (CLAP2-XS int8 + cabecita v2/v3).
//! 3.2.57 (t519u): `--artistas` aplica el catalogo `artistas_genero.json`
//! (modulo `artistas_genero`) sobre la prediccion del audio; opcional y
//! retrocompatible: sin el flag el resultado es identico al de antes.
//!
//! Por defecto SOLO LECTURA (`--dry-run`): no abre nada en escritura dentro de
//! `--dir`; el informe (JSONL + TSV + resumen) va a `--out`. El TSV trae por
//! cancion: archivo, carpeta actual, genero, p, segundo genero, carpeta
//! destino (`Por clasificar` si p < umbral) y sus archivos companeros (.lrc,
//! _K.mp3, .lrc.bak, .gmx_words.json...) que deben viajar juntos.
//! Este programa NUNCA mueve, renombra ni borra archivos.
//!
//! `--write` exige `--autorizado-gabriel` y `--backup <carpeta>` o
//! `--no-backup`; escribe solo etiquetas ID3: TCON (si p >= umbral) y TXXX
//! GMX_GENERO, GMX_GENERO_P, GMX_GENERO_V, GMX_TCON_ORIGINAL (el TCON que
//! habia antes; nunca se pisa una vez guardado).
use std::collections::{HashMap, HashSet};
use std::fs;
use std::io::Write;
use std::path::{Path, PathBuf};
use std::time::{Instant, SystemTime, UNIX_EPOCH};

use crate::artistas_genero::{self as ag, Catalogo, Intervencion, Observacion};
use crate::clap2_genre::{self, mini_json, Clap2Genre, Guess};

pub const DEFAULT_UMBRAL: f32 = 0.40;
pub const POR_CLASIFICAR: &str = "Por clasificar";

#[derive(Debug, Clone, PartialEq)]
pub struct Opts {
    pub dir: PathBuf,
    pub out: PathBuf,
    pub model_dir: Option<PathBuf>,
    pub write: bool,
    pub authorized: bool,
    pub backup: Option<PathBuf>,
    pub no_backup: bool,
    pub limit: Option<usize>,
    pub spread: bool,
    pub matches: Option<String>,
    pub umbral: f32,
    pub threads: u32,
    /// Generos que siempre van a `Por clasificar` (y nunca a TCON).
    pub revisar: Vec<String>,
    /// v3 (t517u): modo exportador de embeddings (solo lectura del audio).
    pub exportar: Option<PathBuf>,
    /// Posiciones relativas de los recortes a exportar (ordenadas).
    pub posiciones: Vec<f64>,
    /// t519u: catalogo de artistas (`artistas_genero.json`).
    pub artistas: Option<PathBuf>,
    /// Registro TSV de artistas nuevos propuestos y de donde intervino el catalogo.
    pub log_artistas: Option<PathBuf>,
    /// Incorpora al catalogo los artistas nuevos consistentes (p >= 0.80); nunca toca `reglas_fijas`.
    pub actualizar_artistas: bool,
    /// Re-aplica el catalogo sobre un informe JSONL ya calculado (sin inferencia).
    pub reaplicar: Option<PathBuf>,
}

pub const USAGE: &str = "gatomix_genero_lote --dir <carpeta> [--out <carpeta>] [--model-dir <carpeta>]\n\
  [--dry-run] [--umbral 0.40] [--revisar \"Genero A,Genero B\"] [--limit N] [--spread]\n\
  [--match <texto>] [--threads 2]\n\
  [--exportar-embeddings <archivo.jsonl> [--posiciones 0.12,0.22,...]]\n\
  [--artistas <artistas_genero.json> [--log-artistas <log.tsv>] [--actualizar-artistas]\n\
   [--reaplicar-informe <genero_solo_lectura.jsonl>]]\n\
  [--write --autorizado-gabriel (--backup <carpeta> | --no-backup)]\n\
Por defecto solo lectura: clasifica con CLAP2-XS int8 + cabecita y escribe el\n\
informe (JSONL, TSV, resumen) en --out. Nunca mueve ni borra archivos.\n\
Modelo: --model-dir, o GMX_CLAP2_DIR, o assets/models/clap2 junto al programa.";

fn default_out() -> PathBuf {
    let home = std::env::var_os("USERPROFILE")
        .or_else(|| std::env::var_os("HOME"))
        .map(PathBuf::from)
        .unwrap_or_else(|| PathBuf::from("."));
    home.join("Music").join("Laboratorio").join("genero_regenial")
}

pub fn parse_args(args: &[String]) -> Result<Opts, String> {
    let mut o = Opts {
        dir: PathBuf::new(),
        out: default_out(),
        model_dir: None,
        write: false,
        authorized: false,
        backup: None,
        no_backup: false,
        limit: None,
        spread: false,
        matches: None,
        umbral: DEFAULT_UMBRAL,
        threads: 2,
        revisar: Vec::new(),
        exportar: None,
        posiciones: Vec::new(),
        artistas: None,
        log_artistas: None,
        actualizar_artistas: false,
        reaplicar: None,
    };
    let mut posiciones: Option<Vec<f64>> = None;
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
            "--model-dir" => o.model_dir = Some(PathBuf::from(val("--model-dir")?)),
            "--dry-run" => o.write = false,
            "--write" => o.write = true,
            "--autorizado-gabriel" => o.authorized = true,
            "--backup" => o.backup = Some(PathBuf::from(val("--backup")?)),
            "--no-backup" => o.no_backup = true,
            "--limit" => {
                o.limit = Some(val("--limit")?.parse().map_err(|_| "--limit pide un entero".to_string())?);
            }
            "--spread" => o.spread = true,
            "--match" => o.matches = Some(val("--match")?.to_lowercase()),
            "--umbral" => {
                let u: f32 = val("--umbral")?.parse().map_err(|_| "--umbral pide un numero".to_string())?;
                if !(u.is_finite() && (0.0..=1.0).contains(&u)) {
                    return Err("--umbral debe estar entre 0 y 1".into());
                }
                o.umbral = u;
            }
            "--threads" => {
                o.threads = val("--threads")?.parse().map_err(|_| "--threads pide un entero".to_string())?;
                if o.threads == 0 {
                    return Err("--threads debe ser >= 1".into());
                }
            }
            "--revisar" => {
                o.revisar = val("--revisar")?
                    .split(',')
                    .map(|s| s.trim().to_string())
                    .filter(|s| !s.is_empty())
                    .collect();
            }
            "--exportar-embeddings" => o.exportar = Some(PathBuf::from(val("--exportar-embeddings")?)),
            "--posiciones" => {
                let mut v = Vec::new();
                for t in val("--posiciones")?.split(',').map(|t| t.trim()).filter(|t| !t.is_empty()) {
                    let p: f64 = t.parse().map_err(|_| format!("--posiciones: '{t}' no es un numero"))?;
                    if !(p.is_finite() && (0.0..=1.0).contains(&p)) {
                        return Err("--posiciones deben estar entre 0 y 1".into());
                    }
                    v.push(p);
                }
                if v.is_empty() {
                    return Err("--posiciones vacio".into());
                }
                posiciones = Some(clap2_genre::posiciones_union(&[&v]));
            }
            "--artistas" => o.artistas = Some(PathBuf::from(val("--artistas")?)),
            "--log-artistas" => o.log_artistas = Some(PathBuf::from(val("--log-artistas")?)),
            "--actualizar-artistas" => o.actualizar_artistas = true,
            "--reaplicar-informe" => o.reaplicar = Some(PathBuf::from(val("--reaplicar-informe")?)),
            "--help" | "-h" => return Err(String::new()),
            other => return Err(format!("argumento desconocido: {other}")),
        }
        i += 1;
    }
    if !have_dir {
        return Err("falta --dir".into());
    }
    match (&o.exportar, posiciones) {
        (Some(_), Some(p)) => o.posiciones = p,
        (Some(_), None) => o.posiciones = clap2_genre::posiciones_union(&[&clap2_genre::POS, &clap2_genre::POS8]),
        (None, Some(_)) => return Err("--posiciones solo con --exportar-embeddings".into()),
        (None, None) => {}
    }
    if o.exportar.is_some() && o.write {
        return Err("--exportar-embeddings es solo lectura: no se combina con --write".into());
    }
    if o.artistas.is_none() && (o.log_artistas.is_some() || o.actualizar_artistas || o.reaplicar.is_some()) {
        return Err("--log-artistas, --actualizar-artistas y --reaplicar-informe exigen --artistas".into());
    }
    if o.artistas.is_some() && o.exportar.is_some() {
        return Err("--artistas no se combina con --exportar-embeddings".into());
    }
    if o.reaplicar.is_some() && (o.write || o.exportar.is_some()) {
        return Err("--reaplicar-informe es solo lectura: no se combina con --write ni --exportar-embeddings".into());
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

// ------------------------------------------------------- destino y companeros

/// Carpeta de primer nivel propuesta para cada genero de la cabecita.
pub fn folder_for(genero: &str) -> &'static str {
    match genero {
        "80s Dance/Disco/Synth" => "80s Dance",
        "Bachata" => "Bachatas",
        "Balada EN" => "Baladas Ingles",
        "Balada ES" => "Baladas Espanol",
        "Cumbia" => "Cumbias",
        "Merengue" => "Merengues",
        "Nacional (Ecuador)" => "Nacional",
        "Pop Latino" => "Pop Latino",
        "Reggaeton" => "Reggaeton",
        "Rock EN" => "Rock Ingles",
        "Rock ES" => "Rock Espanol",
        "Salsa" => "Salsa",
        "Vallenato" => "Vallenatos",
        _ => POR_CLASIFICAR,
    }
}

/// Carpeta destino: `Por clasificar` si p < umbral o el genero esta en
/// `revisar`; si no, la carpeta del genero.
pub fn dest_folder(genero: &str, p: f32, umbral: f32, revisar: &[String]) -> &'static str {
    if p < umbral || revisar.iter().any(|r| r.eq_ignore_ascii_case(genero)) {
        POR_CLASIFICAR
    } else {
        folder_for(genero)
    }
}

fn is_audio_rest(rest: &str) -> bool {
    matches!(rest.to_lowercase().as_str(), "mp3" | "m4a" | "wav" | "flac" | "ogg" | "opus" | "aac")
}

fn strip_prefix_ci<'a>(s: &'a str, prefix: &str) -> Option<&'a str> {
    if s.len() >= prefix.len() && s.is_char_boundary(prefix.len()) && s[..prefix.len()].eq_ignore_ascii_case(prefix) {
        Some(&s[prefix.len()..])
    } else {
        None
    }
}

/// Companeros de `<stem>.mp3` entre los nombres de su misma carpeta: `stem.X`
/// (X no audio: .lrc, .lrc.bak, .gmx_words.json...) y `stem_K.*` (pista de
/// karaoke y sus derivados). Otra cancion `stem.algo.mp3` NO es companera.
pub fn companions_in(stem: &str, names: &[String]) -> Vec<String> {
    let own = format!("{stem}.mp3");
    let mut out: Vec<String> = names
        .iter()
        .filter(|n| !n.eq_ignore_ascii_case(&own))
        .filter(|n| {
            if let Some(rest) = strip_prefix_ci(n, &format!("{stem}_K.")) {
                return !rest.is_empty();
            }
            if let Some(rest) = strip_prefix_ci(n, &format!("{stem}.")) {
                return !rest.is_empty() && !is_audio_rest(rest) && !rest.to_lowercase().ends_with(".mp3");
            }
            false
        })
        .cloned()
        .collect();
    out.sort_by_key(|n| n.to_lowercase());
    out
}

pub fn companions(mp3: &Path) -> Vec<String> {
    let (Some(dir), Some(stem)) = (mp3.parent(), mp3.file_stem().map(|s| s.to_string_lossy().to_string())) else {
        return Vec::new();
    };
    let names: Vec<String> = fs::read_dir(dir)
        .map(|rd| {
            rd.flatten()
                .filter(|e| e.file_type().map(|t| t.is_file()).unwrap_or(false))
                .map(|e| e.file_name().to_string_lossy().to_string())
                .collect()
        })
        .unwrap_or_default();
    companions_in(&stem, &names)
}

// ---------------------------------------------------------------------- fila

#[derive(Debug, Clone, PartialEq)]
pub struct Row {
    pub path: String,
    pub carpeta: String,
    pub size: u64,
    pub mtime_ms: i64,
    pub ok: bool,
    pub error: Option<String>,
    pub genero: String,
    pub p: f32,
    pub genero2: String,
    pub p2: f32,
    pub nivel: String,
    pub destino: String,
    pub tcon_actual: String,
    pub companeros: Vec<String>,
    pub secs: f64,
    /// "medido" (solo lectura), "escrito" o "solo_txxx" (modo --write).
    pub accion: String,
    /// Catalogo de artistas (t519u): artista normalizado, quien decidio el genero
    /// ("audio" / "artista_fijo" / "artista_respaldo"; vacio si no se uso catalogo)
    /// y la prediccion original del audio.
    pub artista: String,
    pub fuente: String,
    pub genero_audio: String,
    pub p_audio: f32,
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

impl Row {
    pub fn to_json(&self) -> String {
        let s = |v: &str| format!("\"{}\"", esc(v));
        let comp = self.companeros.iter().map(|c| s(c)).collect::<Vec<_>>().join(",");
        format!(
            "{{\"path\":{},\"carpeta\":{},\"size\":{},\"mtime_ms\":{},\"ok\":{},\"error\":{},\"genero\":{},\"p\":{},\"genero2\":{},\"p2\":{},\"nivel\":{},\"destino\":{},\"tcon_actual\":{},\"companeros\":[{}],\"segundos\":{:.3},\"accion\":{},\"artista\":{},\"fuente\":{},\"genero_audio\":{},\"p_audio\":{}}}",
            s(&self.path),
            s(&self.carpeta),
            self.size,
            self.mtime_ms,
            self.ok,
            self.error.as_deref().map(s).unwrap_or_else(|| "null".into()),
            s(&self.genero),
            self.p,
            s(&self.genero2),
            self.p2,
            s(&self.nivel),
            s(&self.destino),
            s(&self.tcon_actual),
            comp,
            self.secs,
            s(&self.accion),
            s(&self.artista),
            s(&self.fuente),
            s(&self.genero_audio),
            self.p_audio
        )
    }

    pub fn from_json(line: &str) -> Option<Row> {
        let v = mini_json::parse(line).ok()?;
        let st = |k: &str| v.get(k).and_then(|x| x.str()).map(|x| x.to_string());
        let n = |k: &str| v.get(k).and_then(|x| x.num());
        Some(Row {
            path: st("path")?,
            carpeta: st("carpeta").unwrap_or_default(),
            size: n("size")? as u64,
            mtime_ms: n("mtime_ms")? as i64,
            ok: v.get("ok").and_then(|x| x.boolean()).unwrap_or(false),
            error: st("error"),
            genero: st("genero").unwrap_or_default(),
            p: n("p").unwrap_or(0.0) as f32,
            genero2: st("genero2").unwrap_or_default(),
            p2: n("p2").unwrap_or(0.0) as f32,
            nivel: st("nivel").unwrap_or_default(),
            destino: st("destino").unwrap_or_default(),
            tcon_actual: st("tcon_actual").unwrap_or_default(),
            companeros: v
                .get("companeros")
                .and_then(|x| x.arr())
                .map(|a| a.iter().filter_map(|x| x.str().map(|s| s.to_string())).collect())
                .unwrap_or_default(),
            secs: n("segundos").unwrap_or(0.0),
            accion: st("accion").unwrap_or_default(),
            artista: st("artista").unwrap_or_default(),
            fuente: st("fuente").unwrap_or_default(),
            genero_audio: st("genero_audio").unwrap_or_default(),
            p_audio: n("p_audio").unwrap_or(0.0) as f32,
        })
    }

    fn key(&self) -> (String, u64, i64) {
        (self.path.clone(), self.size, self.mtime_ms)
    }

    fn file_name(&self) -> String {
        Path::new(&self.path).file_name().map(|n| n.to_string_lossy().to_string()).unwrap_or_default()
    }
}

pub fn file_stamp(path: &Path) -> Option<(u64, i64)> {
    let md = fs::metadata(path).ok()?;
    let ms = md.modified().ok()?.duration_since(UNIX_EPOCH).ok()?.as_millis() as i64;
    Some((md.len(), ms))
}

/// Indices de filas cuyo archivo (o un companero) caeria con el MISMO nombre
/// en la misma carpeta destino que otra fila (sin distinguir mayusculas).
pub fn collisions(rows: &[Row]) -> HashSet<usize> {
    let mut seen: HashMap<(String, String), Vec<usize>> = HashMap::new();
    for (i, r) in rows.iter().enumerate() {
        if !r.ok {
            continue;
        }
        let mut names = vec![r.file_name()];
        names.extend(r.companeros.iter().cloned());
        let mut mine = HashSet::new();
        for n in names {
            let k = (r.destino.to_lowercase(), n.to_lowercase());
            if mine.insert(k.clone()) {
                seen.entry(k).or_default().push(i);
            }
        }
    }
    seen.values().filter(|v| v.len() > 1).flatten().cloned().collect()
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

// ---------------------------------------------------------------- etiquetas

pub const TXXX_GENERO: &str = "GMX_GENERO";
pub const TXXX_P: &str = "GMX_GENERO_P";
pub const TXXX_V: &str = "GMX_GENERO_V";
pub const TXXX_TCON_ORIGINAL: &str = "GMX_TCON_ORIGINAL";

fn txxx(tag: &id3::Tag, desc: &str) -> Option<String> {
    tag.extended_texts().find(|t| t.description == desc).map(|t| t.value.clone())
}

fn set_txxx(tag: &mut id3::Tag, desc: &str, value: &str) {
    use id3::TagLike;
    tag.remove_extended_text(Some(desc), None);
    tag.add_frame(id3::frame::ExtendedText { description: desc.to_string(), value: value.to_string() });
}

/// Escribe las etiquetas de genero. Con `tcon = Some(label)` fija TCON y, la
/// primera vez, guarda el TCON anterior en GMX_TCON_ORIGINAL. Devuelve el TCON
/// que habia antes.
pub fn apply_tags(path: &Path, genero: &str, p: f32, version: &str, tcon: Option<&str>) -> Result<String, String> {
    use id3::TagLike;
    let mut tag = id3::Tag::read_from_path(path).unwrap_or_else(|_| id3::Tag::new());
    let before = tag.genre().unwrap_or("").to_string();
    if let Some(label) = tcon {
        if txxx(&tag, TXXX_TCON_ORIGINAL).is_none() {
            set_txxx(&mut tag, TXXX_TCON_ORIGINAL, &before);
        }
        tag.set_genre(label);
    }
    set_txxx(&mut tag, TXXX_GENERO, genero);
    set_txxx(&mut tag, TXXX_P, &format!("{p:.4}"));
    set_txxx(&mut tag, TXXX_V, version);
    tag.write_to_path(path, id3::Version::Id3v24).map_err(|e| format!("Fallo I/O al guardar etiquetas: {e}"))?;
    let back = id3::Tag::read_from_path(path).map_err(|e| format!("verificacion: {e}"))?;
    if let Some(label) = tcon {
        if back.genre() != Some(label) {
            return Err(format!("verificacion: TCON leido {:?} != {label}", back.genre()));
        }
    }
    if txxx(&back, TXXX_GENERO).as_deref() != Some(genero) {
        return Err("verificacion: GMX_GENERO no quedo escrito".into());
    }
    Ok(before)
}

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

// -------------------------------------------------------------- procesar uno

pub fn new_row(path: &Path, root: &Path) -> Row {
    let (size, mtime_ms) = file_stamp(path).unwrap_or((0, 0));
    let carpeta = path
        .parent()
        .and_then(|d| d.strip_prefix(root).ok())
        .map(|d| d.to_string_lossy().to_string())
        .unwrap_or_default();
    let tcon_actual = {
        use id3::TagLike;
        id3::Tag::read_from_path(path).ok().and_then(|t| t.genre().map(|g| g.to_string())).unwrap_or_default()
    };
    Row {
        path: path.to_string_lossy().to_string(),
        carpeta,
        size,
        mtime_ms,
        ok: false,
        error: None,
        genero: String::new(),
        p: 0.0,
        genero2: String::new(),
        p2: 0.0,
        nivel: String::new(),
        destino: String::new(),
        tcon_actual,
        companeros: companions(path),
        secs: 0.0,
        accion: "medido".into(),
        artista: String::new(),
        fuente: String::new(),
        genero_audio: String::new(),
        p_audio: 0.0,
    }
}

/// Llena la fila con un resultado del motor (separado para probarlo sin modelo).
pub fn fill_guess(row: &mut Row, g: &Guess, generos: &[String], nivel: &str, o: &Opts) {
    row.genero = generos[g.best].clone();
    row.p = g.p;
    row.genero2 = generos[g.second].clone();
    row.p2 = g.p2;
    row.nivel = nivel.to_string();
    row.destino = dest_folder(&row.genero, g.p, o.umbral, &o.revisar).to_string();
    row.ok = true;
}

/// t519u: pasa la prediccion del audio por el catalogo de artistas. `p` y
/// `genero2` siguen siendo los del audio; si el catalogo cambia el genero, el
/// destino es la carpeta de ese genero (salvo `--revisar`).
pub fn aplicar_catalogo(row: &mut Row, cat: &Catalogo, artista_raw: &str, o: &Opts) {
    let mut artista_raw = artista_raw.to_string();
    if ag::clave_artista(&artista_raw).is_empty() {
        // sin tag ni " - ": ultimo recurso, artista conocido al inicio del nombre
        if let Some(k) = cat.artista_por_prefijo(&row.file_name()) {
            artista_raw = k;
        }
    }
    let artista_raw = artista_raw.as_str();
    row.artista = ag::clave_artista(artista_raw);
    row.genero_audio = row.genero.clone();
    row.p_audio = row.p;
    let (g, fuente) = cat.resolver(artista_raw, &row.genero_audio, row.p_audio);
    row.fuente = fuente.to_string();
    if fuente != ag::FUENTE_AUDIO {
        row.genero = g;
        row.destino = dest_folder(&row.genero, 1.0, o.umbral, &o.revisar).to_string();
    }
}

/// Vuelve a la prediccion del audio (para re-aplicar otro catalogo).
fn restaurar_audio(row: &mut Row, o: &Opts) {
    if !row.fuente.is_empty() {
        row.genero = row.genero_audio.clone();
        row.destino = dest_folder(&row.genero, row.p, o.umbral, &o.revisar).to_string();
    }
}

/// Re-aplica el catalogo a filas ya calculadas (sin inferencia). `leer` da el
/// artista bruto de cada archivo (TPE1 o nombre). Las filas con error pasan intactas.
pub fn reaplicar_filas(rows: Vec<Row>, cat: &Catalogo, o: &Opts, leer: &dyn Fn(&Path) -> String) -> Vec<Row> {
    rows.into_iter()
        .map(|mut r| {
            if r.ok {
                restaurar_audio(&mut r, o);
                let art = leer(Path::new(&r.path));
                aplicar_catalogo(&mut r, cat, &art, o);
            }
            r
        })
        .collect()
}

/// Canciones con artista y prediccion de audio, para proponer artistas nuevos.
pub fn observaciones(rows: &[Row]) -> Vec<Observacion> {
    rows.iter()
        .filter(|r| r.ok && !r.fuente.is_empty() && !r.artista.is_empty())
        .map(|r| Observacion { artista: r.artista.clone(), genero: r.genero_audio.clone(), p: r.p_audio, archivo: r.file_name() })
        .collect()
}

/// Canciones donde el catalogo cambio el genero del audio.
pub fn intervenciones(rows: &[Row]) -> Vec<Intervencion> {
    rows.iter()
        .filter(|r| r.ok && (r.fuente == ag::FUENTE_FIJO || r.fuente == ag::FUENTE_RESPALDO))
        .map(|r| Intervencion {
            archivo: r.file_name(),
            artista: r.artista.clone(),
            genero_audio: r.genero_audio.clone(),
            p_audio: r.p_audio,
            genero_final: r.genero.clone(),
            fuente: r.fuente.clone(),
        })
        .collect()
}

/// Cierre de una corrida con catalogo: resumen, `--log-artistas` y `--actualizar-artistas`.
pub fn cierre_artistas(o: &Opts, mut cat: Catalogo, rows: &[Row]) {
    let props = cat.proponer(&observaciones(rows));
    let inter = intervenciones(rows);
    let fijo = inter.iter().filter(|i| i.fuente == ag::FUENTE_FIJO).count();
    let (pa, pm, po) = props.iter().fold((0, 0, 0), |(a, m, x), p| match p.accion {
        ag::Accion::AgregarArtista(_) => (a + 1, m, x),
        ag::Accion::AgregarMultigenero => (a, m + 1, x),
        ag::Accion::Observado => (a, m, x + 1),
    });
    println!(
        "catalogo de artistas: {} canciones cambiadas ({} artista_fijo, {} artista_respaldo); propuestas: {} artistas, {} multigenero, {} observados",
        inter.len(),
        fijo,
        inter.len() - fijo,
        pa,
        pm,
        po
    );
    if let Some(l) = &o.log_artistas {
        if let Some(parent) = l.parent().filter(|d| !d.as_os_str().is_empty()) {
            let _ = fs::create_dir_all(parent);
        }
        match fs::write(l, ag::log_tsv(&props, &inter)) {
            Ok(_) => println!("log de artistas: {}", l.display()),
            Err(e) => eprintln!("gatomix_genero_lote: no se pudo escribir {}: {e}", l.display()),
        }
    }
    if o.actualizar_artistas {
        if let Some(p) = &o.artistas {
            let (a, m) = cat.aplicar(&props);
            if a + m == 0 {
                println!("--actualizar-artistas: sin artistas nuevos que agregar");
            } else {
                match cat.guardar(p) {
                    Ok(_) => println!("--actualizar-artistas: +{a} artistas, +{m} multigenero en {}", p.display()),
                    Err(e) => eprintln!("gatomix_genero_lote: {e}"),
                }
            }
        }
    }
}

pub fn process_file(path: &Path, engine: &Clap2Genre, o: &Opts) -> Row {
    process_file_con(path, engine, o, None)
}

/// Igual que `process_file`, con el catalogo de artistas aplicado ANTES de escribir etiquetas.
pub fn process_file_con(path: &Path, engine: &Clap2Genre, o: &Opts, cat: Option<&Catalogo>) -> Row {
    let t0 = Instant::now();
    let mut row = new_row(path, &o.dir);
    match engine.classify_path(path) {
        Err(e) => row.error = Some(e),
        Ok(g) => {
            let nivel = engine.head.nivel(g.p);
            fill_guess(&mut row, &g, &engine.head.generos, nivel, o);
            if let Some(c) = cat {
                aplicar_catalogo(&mut row, c, &ag::leer_artista(path), o);
            }
            if o.write {
                let version = format!("clap2-xs-int8;cabecita v{}", engine.head.version);
                let tcon = (row.destino != POR_CLASIFICAR).then(|| clap2_genre::tcon_label(&row.genero)).flatten();
                let r = match &o.backup {
                    Some(b) => backup_copy(path, &o.dir, b),
                    None => Ok(()),
                }
                .and_then(|_| apply_tags(path, &row.genero, row.p, &version, tcon));
                match r {
                    Ok(_) => {
                        row.accion = if tcon.is_some() { "escrito".into() } else { "solo_txxx".into() };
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
    row.secs = t0.elapsed().as_secs_f64();
    row
}

// ------------------------------------------------------------------- informe

fn cell(s: &str) -> String {
    s.replace(['\t', '\r', '\n'], " ")
}

pub fn tsv_text(rows: &[Row]) -> String {
    let col = collisions(rows);
    let con_cat = rows.iter().any(|r| !r.fuente.is_empty());
    let mut s = String::from(
        "archivo\tcarpeta_actual\tgenero\tp\tgenero2\tp2\tnivel\tcarpeta_destino\ttcon_actual\tn_companeros\tcompaneros\tcolision\tsegundos\taccion\terror",
    );
    if con_cat {
        s.push_str("\tartista\tfuente\tgenero_audio\tp_audio");
    }
    s.push_str("\r\n");
    for (i, r) in rows.iter().enumerate() {
        s.push_str(&format!(
            "{}\t{}\t{}\t{:.4}\t{}\t{:.4}\t{}\t{}\t{}\t{}\t{}\t{}\t{:.2}\t{}\t{}",
            cell(&r.file_name()),
            cell(&r.carpeta),
            cell(&r.genero),
            r.p,
            cell(&r.genero2),
            r.p2,
            r.nivel,
            cell(&r.destino),
            cell(&r.tcon_actual),
            r.companeros.len(),
            cell(&r.companeros.join(" | ")),
            if col.contains(&i) { "si" } else { "" },
            r.secs,
            r.accion,
            cell(r.error.as_deref().unwrap_or(""))
        ));
        if con_cat {
            s.push_str(&format!("\t{}\t{}\t{}\t{:.4}", cell(&r.artista), r.fuente, cell(&r.genero_audio), r.p_audio));
        }
        s.push_str("\r\n");
    }
    s
}

#[derive(Debug, Default, PartialEq)]
pub struct Summary {
    pub total: usize,
    pub errors: usize,
    pub por_clasificar: usize,
    pub colisiones: usize,
    pub con_companeros: usize,
    pub escritos: usize,
    pub por_destino: Vec<(String, usize)>,
    pub por_nivel: Vec<(String, usize)>,
    /// Cuantas canciones decidio cada fuente (solo con catalogo de artistas).
    pub por_fuente: Vec<(String, usize)>,
    pub avg_secs: f64,
}

pub fn summarize(rows: &[Row]) -> Summary {
    let mut s = Summary { total: rows.len(), ..Default::default() };
    let mut dest: HashMap<String, usize> = HashMap::new();
    let mut niv: HashMap<String, usize> = HashMap::new();
    let mut fue: HashMap<String, usize> = HashMap::new();
    let mut secs = 0.0;
    for r in rows {
        if !r.ok {
            s.errors += 1;
            continue;
        }
        secs += r.secs;
        *dest.entry(r.destino.clone()).or_default() += 1;
        *niv.entry(r.nivel.clone()).or_default() += 1;
        if !r.fuente.is_empty() {
            *fue.entry(r.fuente.clone()).or_default() += 1;
        }
        if r.destino == POR_CLASIFICAR {
            s.por_clasificar += 1;
        }
        if !r.companeros.is_empty() {
            s.con_companeros += 1;
        }
        if r.accion == "escrito" || r.accion == "solo_txxx" {
            s.escritos += 1;
        }
    }
    s.colisiones = collisions(rows).len();
    let mut d: Vec<(String, usize)> = dest.into_iter().collect();
    d.sort_by(|a, b| b.1.cmp(&a.1).then(a.0.cmp(&b.0)));
    let mut n: Vec<(String, usize)> = niv.into_iter().collect();
    n.sort();
    s.por_destino = d;
    s.por_nivel = n;
    let mut f: Vec<(String, usize)> = fue.into_iter().collect();
    f.sort();
    s.por_fuente = f;
    let ok = s.total - s.errors;
    s.avg_secs = if ok > 0 { secs / ok as f64 } else { 0.0 };
    s
}

pub fn format_summary(title: &str, s: &Summary) -> String {
    let mut t = format!(
        "{title}\n  analizadas: {}\n  errores: {}\n  a 'Por clasificar': {}\n  con companeros (.lrc/_K/...): {}\n  con colision de nombre en destino: {}\n  etiquetas escritas: {}\n  tiempo promedio por cancion: {:.2} s\n  por carpeta destino:\n",
        s.total, s.errors, s.por_clasificar, s.con_companeros, s.colisiones, s.escritos, s.avg_secs
    );
    for (k, v) in &s.por_destino {
        t.push_str(&format!("    {k}: {v}\n"));
    }
    t.push_str("  por nivel de confianza:\n");
    for (k, v) in &s.por_nivel {
        t.push_str(&format!("    {k}: {v}\n"));
    }
    if !s.por_fuente.is_empty() {
        t.push_str("  por fuente del genero (catalogo de artistas):\n");
        for (k, v) in &s.por_fuente {
            t.push_str(&format!("    {k}: {v}\n"));
        }
    }
    t
}

fn load_rows(path: &Path) -> Vec<Row> {
    fs::read_to_string(path).map(|t| t.lines().filter_map(Row::from_json).collect()).unwrap_or_default()
}

/// Ultima fila por archivo (la reanudacion agrega; el informe muestra la mas nueva).
fn latest_rows(rows: Vec<Row>) -> Vec<Row> {
    let mut idx: HashMap<String, usize> = HashMap::new();
    let mut out: Vec<Row> = Vec::new();
    for r in rows {
        match idx.get(&r.path) {
            Some(&i) => out[i] = r,
            None => {
                idx.insert(r.path.clone(), out.len());
                out.push(r);
            }
        }
    }
    out
}

// ----------------------------------------------------------------------- run

// ------------------------------------------------- exportador de embeddings

/// Una linea JSONL del exportador: ruta, carpeta, duracion, posiciones, RMS
/// (dBFS) y embeddings L2 de cada recorte.
pub fn export_line(path: &str, carpeta: &str, dur: f64, clips: &[clap2_genre::ClipEmb], secs: f64) -> String {
    let pos = clips.iter().map(|c| format!("{:.4}", c.pos)).collect::<Vec<_>>().join(",");
    let rms = clips.iter().map(|c| format!("{:.2}", c.rms_db)).collect::<Vec<_>>().join(",");
    let emb = clips
        .iter()
        .map(|c| format!("[{}]", c.emb.iter().map(|x| format!("{x:.6}")).collect::<Vec<_>>().join(",")))
        .collect::<Vec<_>>()
        .join(",");
    format!(
        "{{\"path\":\"{}\",\"carpeta\":\"{}\",\"dur\":{dur:.3},\"segundos\":{secs:.3},\"pos\":[{pos}],\"rms_db\":[{rms}],\"emb\":[{emb}]}}",
        esc(path),
        esc(carpeta)
    )
}

/// Ruta de una linea ya exportada sin error (para reanudar); None si hubo error.
pub fn exported_path(line: &str) -> Option<String> {
    let v = mini_json::parse(line).ok()?;
    if v.get("error").map_or(false, |e| *e != mini_json::V::Null) {
        return None;
    }
    v.get("path").and_then(|x| x.str()).map(|x| x.to_string())
}

fn run_export(o: &Opts, engine: &Clap2Genre, out: &Path) -> i32 {
    if out.starts_with(&o.dir) {
        eprintln!("gatomix_genero_lote: --exportar-embeddings no puede ir dentro de --dir (solo lectura)");
        return 2;
    }
    if let Some(parent) = out.parent().filter(|p| !p.as_os_str().is_empty()) {
        if let Err(e) = fs::create_dir_all(parent) {
            eprintln!("gatomix_genero_lote: no se pudo crear {}: {e}", parent.display());
            return 4;
        }
    }
    let done: HashSet<String> = fs::read_to_string(out)
        .unwrap_or_default()
        .lines()
        .filter_map(exported_path)
        .collect();
    let all = list_mp3(&o.dir);
    let pending: Vec<PathBuf> = all
        .iter()
        .filter(|p| {
            o.matches
                .as_ref()
                .map(|m| p.file_name().map(|n| n.to_string_lossy().to_lowercase().contains(m)).unwrap_or(false))
                .unwrap_or(true)
        })
        .filter(|p| !done.contains(&p.to_string_lossy().to_string()))
        .cloned()
        .collect();
    let todo = pick(pending, o.limit, o.spread);
    println!(
        "gatomix_genero_lote [exportar_embeddings] dir={} mp3={} ya_exportados={} a_procesar={} recortes={} -> {}",
        o.dir.display(),
        all.len(),
        done.len(),
        todo.len(),
        o.posiciones.len(),
        out.display()
    );
    let mut f = match fs::OpenOptions::new().create(true).append(true).open(out) {
        Ok(f) => f,
        Err(e) => {
            eprintln!("gatomix_genero_lote: no se pudo abrir {}: {e}", out.display());
            return 4;
        }
    };
    let (t_all, mut errores) = (Instant::now(), 0usize);
    for (i, p) in todo.iter().enumerate() {
        let t0 = Instant::now();
        let ps = p.to_string_lossy().to_string();
        let carpeta = p
            .parent()
            .and_then(|d| d.strip_prefix(&o.dir).ok())
            .map(|d| d.to_string_lossy().to_string())
            .unwrap_or_default();
        let res = clap2_genre::decode_mono(p).and_then(|(m, r)| {
            let dur = m.len() as f64 / r as f64;
            engine.embed_clips(&m, r, &o.posiciones).map(|c| (dur, c))
        });
        let line = match &res {
            Ok((dur, c)) => export_line(&ps, &carpeta, *dur, c, t0.elapsed().as_secs_f64()),
            Err(e) => {
                errores += 1;
                format!("{{\"path\":\"{}\",\"error\":\"{}\"}}", esc(&ps), esc(e))
            }
        };
        let _ = writeln!(f, "{line}");
        let _ = f.flush();
        println!(
            "[{}/{}] {:.2}s {}{}",
            i + 1,
            todo.len(),
            t0.elapsed().as_secs_f64(),
            ps,
            res.as_ref().err().map(|e| format!(" ERROR {e}")).unwrap_or_default()
        );
    }
    let tt = t_all.elapsed().as_secs_f64();
    println!(
        "exportar_embeddings: {} procesados, {} errores, {:.1} s ({:.2} s/cancion)",
        todo.len(),
        errores,
        tt,
        if todo.is_empty() { 0.0 } else { tt / todo.len() as f64 }
    );
    if errores > 0 { 1 } else { 0 }
}

/// `--reaplicar-informe`: aplica el catalogo sobre un informe JSONL ya calculado
/// (sin modelo ni inferencia). Escribe `genero_reaplicado_artistas.{jsonl,tsv}` en `--out`.
fn run_reaplicar(o: &Opts, cat: &Catalogo, informe: &Path) -> i32 {
    let rows = latest_rows(load_rows(informe));
    if rows.is_empty() {
        eprintln!("gatomix_genero_lote: el informe {} no tiene filas", informe.display());
        return 4;
    }
    if let Err(e) = fs::create_dir_all(&o.out) {
        eprintln!("gatomix_genero_lote: no se pudo crear --out {}: {e}", o.out.display());
        return 4;
    }
    let rows = reaplicar_filas(rows, cat, o, &|p| ag::leer_artista(p));
    let jsonl = o.out.join("genero_reaplicado_artistas.jsonl");
    let tsv = o.out.join("genero_reaplicado_artistas.tsv");
    let _ = fs::write(&jsonl, rows.iter().map(|r| r.to_json() + "\n").collect::<String>());
    let _ = fs::write(&tsv, tsv_text(&rows));
    let text = format_summary("== RESUMEN del informe reaplicado con catalogo de artistas ==", &summarize(&rows));
    println!("{text}Informe: {}\nTSV: {}", jsonl.display(), tsv.display());
    let _ = fs::write(o.out.join("resumen_genero_reaplicado_artistas.txt"), &text);
    cierre_artistas(o, cat.clone(), &rows);
    0
}

pub fn run(args: Vec<String>) -> i32 {
    let o = match parse_args(&args) {
        Ok(o) => o,
        Err(e) => {
            if !e.is_empty() {
                eprintln!("gatomix_genero_lote: {e}");
            }
            eprintln!("{USAGE}");
            return 2;
        }
    };
    if !o.dir.is_dir() {
        eprintln!("gatomix_genero_lote: no existe --dir {}", o.dir.display());
        return 4;
    }
    let catalogo: Option<Catalogo> = match &o.artistas {
        None => None,
        Some(p) => {
            if p.starts_with(&o.dir) || o.log_artistas.as_ref().map(|l| l.starts_with(&o.dir)).unwrap_or(false) {
                eprintln!("gatomix_genero_lote: --artistas y --log-artistas no pueden ir dentro de --dir (solo lectura)");
                return 2;
            }
            match Catalogo::cargar(p) {
                Ok(c) => Some(c),
                Err(e) => {
                    eprintln!("gatomix_genero_lote: {e}");
                    return 3;
                }
            }
        }
    };
    if let (Some(inf), Some(c)) = (&o.reaplicar, &catalogo) {
        return run_reaplicar(&o, c, inf);
    }
    if std::env::var_os("RTEN_NUM_THREADS").is_none() {
        std::env::set_var("RTEN_NUM_THREADS", o.threads.to_string());
    }
    let Some(mdir) = clap2_genre::find_model_dir(o.model_dir.as_deref()) else {
        eprintln!(
            "gatomix_genero_lote: modelo CLAP2 no encontrado ({} y {} en --model-dir, {} o assets/models/clap2)",
            clap2_genre::MODEL_FILE,
            clap2_genre::HEAD_FILE,
            clap2_genre::ENV_MODEL_DIR
        );
        return 3;
    };
    let engine = match Clap2Genre::load(&mdir) {
        Ok(e) => e,
        Err(e) => {
            eprintln!("gatomix_genero_lote: no se pudo cargar el modelo: {e}");
            return 3;
        }
    };
    if let Some(out) = &o.exportar {
        return run_export(&o, &engine, out);
    }
    if let Err(e) = fs::create_dir_all(&o.out) {
        eprintln!("gatomix_genero_lote: no se pudo crear --out {}: {e}", o.out.display());
        return 4;
    }
    let mode = if o.write { "escritura" } else { "solo_lectura" };
    let suf = if catalogo.is_some() { "_artistas" } else { "" };
    let jsonl = o.out.join(format!("genero_{mode}{suf}.jsonl"));
    let tsv = o.out.join(format!("genero_{mode}{suf}.tsv"));
    let all = list_mp3(&o.dir);
    let done: HashSet<(String, u64, i64)> = load_rows(&jsonl).into_iter().filter(|r| r.ok).map(|r| r.key()).collect();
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
        "gatomix_genero_lote [{mode}] dir={} mp3={} (sin _K) saltados_por_reanudacion={} a_procesar={} umbral={:.2} modelo={} cabecita=v{}{}",
        o.dir.display(),
        all.len(),
        skipped,
        todo.len(),
        o.umbral,
        mdir.display(),
        engine.head.version,
        o.artistas.as_ref().map(|p| format!(" artistas={}", p.display())).unwrap_or_default()
    );
    let mut out_f = match fs::OpenOptions::new().create(true).append(true).open(&jsonl) {
        Ok(f) => f,
        Err(e) => {
            eprintln!("gatomix_genero_lote: no se pudo abrir {}: {e}", jsonl.display());
            return 4;
        }
    };
    let t_all = Instant::now();
    let mut this_run: Vec<Row> = Vec::new();
    for (i, p) in todo.iter().enumerate() {
        let r = process_file_con(p, &engine, &o, catalogo.as_ref());
        println!(
            "[{}/{}] {} p={:.3} ({}) -> {} | 2o {} {:.3} | {:.1}s {}{}  {}\\{}",
            i + 1,
            todo.len(),
            if r.ok { r.genero.as_str() } else { "ERROR" },
            r.p,
            r.nivel,
            r.destino,
            r.genero2,
            r.p2,
            r.secs,
            r.accion,
            r.error.as_ref().map(|e| format!(" ({e})")).unwrap_or_default(),
            r.carpeta,
            r.file_name()
        );
        if r.fuente == ag::FUENTE_FIJO || r.fuente == ag::FUENTE_RESPALDO {
            println!("    catalogo: {} (audio {} p={:.3}) -> {}  artista={}", r.fuente, r.genero_audio, r.p_audio, r.genero, r.artista);
        }
        let _ = writeln!(out_f, "{}", r.to_json());
        let _ = out_f.flush();
        this_run.push(r);
    }
    let all_rows = latest_rows(load_rows(&jsonl));
    let _ = fs::write(&tsv, tsv_text(&all_rows));
    let stamp = SystemTime::now().duration_since(UNIX_EPOCH).map(|d| d.as_secs()).unwrap_or(0);
    let mut text = format_summary(&format!("== RESUMEN de esta corrida [{mode}] =="), &summarize(&this_run));
    text.push_str(&format!("  tiempo total de la corrida: {:.1} s\n", t_all.elapsed().as_secs_f64()));
    text.push_str(&format_summary("== ACUMULADO en el informe ==", &summarize(&all_rows)));
    text.push_str(&format!("Informe: {}\nTSV: {}\n", jsonl.display(), tsv.display()));
    println!("\n{text}");
    let _ = fs::write(o.out.join(format!("resumen_genero_{mode}{suf}_{stamp}.txt")), &text);
    if let Some(c) = catalogo {
        cierre_artistas(&o, c, &all_rows);
    }
    0
}

#[cfg(test)]
mod tests {
    use super::*;

    fn a(v: &[&str]) -> Vec<String> {
        v.iter().map(|s| s.to_string()).collect()
    }
    fn names(v: &[&str]) -> Vec<String> {
        a(v)
    }
    fn opts() -> Opts {
        parse_args(&a(&["--dir", "X"])).unwrap()
    }

    /// t534u: ningun genero del clasificador manda a una carpeta `Fiesta`.
    #[test]
    fn genero_lote_sin_carpeta_fiesta() {
        assert_eq!(folder_for("Fiesta (mezcla)"), POR_CLASIFICAR);
        assert_eq!(folder_for("Fiesta"), POR_CLASIFICAR);
        for g in ["80s Dance/Disco/Synth", "Bachata", "Balada EN", "Balada ES", "Cumbia", "Merengue", "Nacional (Ecuador)",
            "Pop Latino", "Reggaeton", "Rock EN", "Rock ES", "Salsa", "Vallenato"] {
            assert_ne!(folder_for(g), POR_CLASIFICAR, "{g}");
            assert!(!folder_for(g).to_lowercase().contains("fiesta"), "{g}");
        }
    }

    #[test]
    fn genero_lote_por_defecto_solo_lectura_y_dir_obligatorio() {
        assert!(parse_args(&a(&[])).is_err());
        let o = opts();
        assert!(!o.write && o.limit.is_none() && o.umbral == 0.40 && o.threads == 2 && o.revisar.is_empty());
        let o = parse_args(&a(&["--dir", "X", "--umbral", "0.5", "--model-dir", "M", "--limit", "5", "--spread",
            "--revisar", "Nacional (Ecuador), Fiesta (mezcla)", "--match", "SOL"])).unwrap();
        assert_eq!(o.umbral, 0.5);
        assert_eq!(o.model_dir, Some(PathBuf::from("M")));
        assert_eq!(o.revisar, vec!["Nacional (Ecuador)".to_string(), "Fiesta (mezcla)".to_string()]);
        assert_eq!(o.matches.as_deref(), Some("sol"));
        for bad in [&["--dir", "X", "--umbral", "1.5"][..], &["--dir", "X", "--umbral", "x"], &["--dir", "X", "--bogus"], &["--dir", "X", "--threads", "0"]] {
            assert!(parse_args(&a(bad)).is_err(), "{bad:?}");
        }
    }

    #[test]
    fn genero_lote_exportar_embeddings_flags() {
        let o = parse_args(&a(&["--dir", "X", "--exportar-embeddings", "E.jsonl"])).unwrap();
        assert_eq!(o.exportar, Some(PathBuf::from("E.jsonl")));
        assert_eq!(o.posiciones.len(), 13); // por defecto: union de las 5 + las 8
        let o = parse_args(&a(&["--dir", "X", "--exportar-embeddings", "E.jsonl", "--posiciones", "0.5, 0.2"])).unwrap();
        assert_eq!(o.posiciones, vec![0.2, 0.5]);
        assert_eq!(opts().exportar, None);
        for bad in [
            &["--dir", "X", "--exportar-embeddings", "E", "--posiciones", "1.5"][..],
            &["--dir", "X", "--exportar-embeddings", "E", "--posiciones", "x"],
            &["--dir", "X", "--exportar-embeddings", "E", "--posiciones", ","],
            &["--dir", "X", "--posiciones", "0.5"],
            &["--dir", "X", "--exportar-embeddings", "E", "--write", "--autorizado-gabriel", "--no-backup"],
        ] {
            assert!(parse_args(&a(bad)).is_err(), "{bad:?}");
        }
    }

    #[test]
    fn genero_lote_linea_de_embeddings_ida_y_vuelta() {
        let clips = vec![
            clap2_genre::ClipEmb { pos: 0.12, rms_db: -18.25, emb: vec![0.6, -0.8] },
            clap2_genre::ClipEmb { pos: 0.5, rms_db: -9.5, emb: vec![1.0, 0.0] },
        ];
        let l = export_line("C:\\M\\Salsa\\a \"b\".mp3", "Salsa", 201.5, &clips, 1.25);
        let v = mini_json::parse(&l).unwrap();
        assert_eq!(v.get("path").unwrap().str(), Some("C:\\M\\Salsa\\a \"b\".mp3"));
        assert_eq!(v.get("dur").unwrap().num(), Some(201.5));
        assert_eq!(v.get("pos").unwrap().arr().unwrap().len(), 2);
        assert_eq!(v.get("rms_db").unwrap().arr().unwrap()[0].num(), Some(-18.25));
        let e = v.get("emb").unwrap().arr().unwrap();
        assert_eq!(e[0].arr().unwrap().iter().map(|x| x.num().unwrap()).collect::<Vec<_>>(), vec![0.6, -0.8]);
        assert_eq!(exported_path(&l).as_deref(), Some("C:\\M\\Salsa\\a \"b\".mp3"));
        assert_eq!(exported_path("{\"path\":\"x\",\"error\":\"malo\"}"), None); // con error se reintenta
    }

    #[test]
    fn genero_lote_write_exige_autorizacion_y_respaldo() {
        assert!(parse_args(&a(&["--dir", "X", "--write"])).is_err());
        assert!(parse_args(&a(&["--dir", "X", "--write", "--autorizado-gabriel"])).is_err());
        assert!(parse_args(&a(&["--dir", "X", "--write", "--backup", "B"])).is_err());
        assert!(parse_args(&a(&["--dir", "X", "--write", "--autorizado-gabriel", "--backup", "B", "--no-backup"])).is_err());
        assert!(parse_args(&a(&["--dir", "X", "--write", "--autorizado-gabriel", "--backup", "B"])).unwrap().write);
        assert!(parse_args(&a(&["--dir", "X", "--write", "--autorizado-gabriel", "--no-backup"])).unwrap().write);
        assert!(parse_args(&a(&["--dir", "X", "--autorizado-gabriel"])).is_err());
        assert!(parse_args(&a(&["--dir", "X", "--no-backup"])).is_err());
    }

    #[test]
    fn genero_lote_destino_por_clasificar_bajo_umbral_o_revisar() {
        assert_eq!(dest_folder("Salsa", 0.86, 0.40, &[]), "Salsa");
        assert_eq!(dest_folder("Salsa", 0.39, 0.40, &[]), POR_CLASIFICAR);
        assert_eq!(dest_folder("Salsa", 0.40, 0.40, &[]), "Salsa"); // >= umbral entra
        assert_eq!(dest_folder("Cumbia", 0.45, 0.50, &[]), POR_CLASIFICAR);
        let rev = vec!["nacional (ecuador)".to_string()];
        assert_eq!(dest_folder("Nacional (Ecuador)", 0.99, 0.40, &rev), POR_CLASIFICAR);
        assert_eq!(dest_folder("Balada ES", 0.9, 0.40, &rev), "Baladas Espanol");
        assert_eq!(dest_folder("desconocido", 0.9, 0.40, &[]), POR_CLASIFICAR);
    }

    #[test]
    fn genero_lote_companeros_lrc_y_k_viajan_juntos() {
        let n = names(&[
            "Mana - Rayando El Sol.mp3",
            "Mana - Rayando El Sol.lrc",
            "Mana - Rayando El Sol.lrc.bak",
            "Mana - Rayando El Sol_K.mp3",
            "Mana - Rayando El Sol.gmx_words.json",
            "MANA - RAYANDO EL SOL.lrc.app_sn_hallucinado",
            "Mana - Rayando El Sol (live).mp3",
            "Mana - Rayando El Sol (live).lrc",
            "Mana.mp3",
            "Mana.lrc",
            "Mana.otra.mp3",
            "Mana.m4a",
            ".gatomix.json",
            "Folder.jpg",
        ]);
        assert_eq!(
            companions_in("Mana - Rayando El Sol", &n),
            names(&[
                "Mana - Rayando El Sol.gmx_words.json",
                "Mana - Rayando El Sol.lrc",
                "MANA - RAYANDO EL SOL.lrc.app_sn_hallucinado",
                "Mana - Rayando El Sol.lrc.bak",
                "Mana - Rayando El Sol_K.mp3",
            ])
        );
        // Otra cancion que empieza igual NO es companera; el audio tampoco.
        assert_eq!(companions_in("Mana", &n), names(&["Mana.lrc"]));
        assert!(companions_in("Sin Nada", &n).is_empty());
    }

    fn row(path: &str, destino: &str, comp: &[&str]) -> Row {
        Row {
            path: path.into(),
            carpeta: String::new(),
            size: 1,
            mtime_ms: 1,
            ok: true,
            error: None,
            genero: "Salsa".into(),
            p: 0.9,
            genero2: "Cumbia".into(),
            p2: 0.05,
            nivel: "alto".into(),
            destino: destino.into(),
            tcon_actual: String::new(),
            companeros: a(comp),
            secs: 1.0,
            accion: "medido".into(),
            artista: String::new(),
            fuente: String::new(),
            genero_audio: String::new(),
            p_audio: 0.0,
        }
    }

    #[test]
    fn genero_lote_colisiones_de_nombre_en_destino() {
        let rows = vec![
            row("R/80s Espanol/Pop Rock/Mana.mp3", "Baladas Espanol", &["Mana.lrc"]),
            row("R/Baladas Espanol/MANA.mp3", "baladas espanol", &[]),
            row("R/Salsa/Otra.mp3", "Salsa", &["Otra.lrc"]),
            row("R/Cumbias/Otra.mp3", "Cumbias", &[]), // mismo nombre, otro destino: sin colision
            row("R/A/x.mp3", "Salsa", &["Otra.lrc"]), // companero choca con el de Salsa/Otra
        ];
        let c = collisions(&rows);
        assert_eq!(c, [0usize, 1, 2, 4].into_iter().collect());
        let t = tsv_text(&rows);
        assert!(t.lines().next().unwrap().contains("carpeta_destino"));
        assert!(t.lines().nth(4).unwrap().contains("\tCumbias\t") && !t.lines().nth(4).unwrap().contains("\tsi\t"));
    }

    #[test]
    fn genero_lote_fila_json_ida_y_vuelta_y_resumen() {
        let mut r = row("C:\\R\\Sal\"sa\\a\tb.mp3", POR_CLASIFICAR, &["a\tb.lrc", "a\tb_K.mp3"]);
        r.error = Some("x\ny".into());
        r.tcon_actual = "Español".into();
        let back = Row::from_json(&r.to_json()).unwrap();
        assert_eq!(back.path, r.path);
        assert_eq!(back.companeros, r.companeros);
        assert_eq!(back.error, r.error);
        assert_eq!(back.tcon_actual, "Español");
        assert!((back.p - r.p).abs() < 1e-6);
        assert!(tsv_text(&[r.clone()]).lines().nth(1).unwrap().matches('\t').count() == 14);
        let mut e = row("e.mp3", "", &[]);
        e.ok = false;
        let s = summarize(&[r, row("b.mp3", "Salsa", &[]), e]);
        assert_eq!((s.total, s.errors, s.por_clasificar, s.con_companeros), (3, 1, 1, 1));
        assert_eq!(s.por_destino.len(), 2);
    }

    #[test]
    fn genero_lote_fill_guess_aplica_umbral() {
        let gen = a(&["Salsa", "Cumbia", "Rock EN"]);
        let mut r = row("a.mp3", "", &[]);
        let o = opts();
        fill_guess(&mut r, &Guess::from_probs(vec![0.35, 0.33, 0.32]), &gen, "bajo", &o);
        assert_eq!((r.genero.as_str(), r.genero2.as_str(), r.destino.as_str()), ("Salsa", "Cumbia", POR_CLASIFICAR));
        fill_guess(&mut r, &Guess::from_probs(vec![0.1, 0.2, 0.7]), &gen, "alto", &o);
        assert_eq!((r.genero.as_str(), r.destino.as_str(), r.nivel.as_str()), ("Rock EN", "Rock Ingles", "alto"));
    }


    fn cat_t() -> Catalogo {
        Catalogo::from_json(
            r#"{"version":1,"umbral_respaldo":0.6,"reglas_fijas":{"Bronco":"Balada ES"},"artistas":{"Tito Gomez":"Salsa"},"multigenero":["Marc Anthony"]}"#,
        )
        .unwrap()
    }

    fn fila_audio(path: &str, g: &str, p: f32, dest: &str) -> Row {
        let mut r = row(path, dest, &[]);
        r.genero = g.into();
        r.p = p;
        r
    }

    #[test]
    fn genero_lote_artistas_flags_y_compatibilidad() {
        let o = opts();
        assert!(o.artistas.is_none() && o.log_artistas.is_none() && !o.actualizar_artistas && o.reaplicar.is_none());
        let o = parse_args(&a(&["--dir", "X", "--artistas", "A.json", "--log-artistas", "L.tsv", "--actualizar-artistas"])).unwrap();
        assert_eq!(o.artistas, Some(PathBuf::from("A.json")));
        assert_eq!(o.log_artistas, Some(PathBuf::from("L.tsv")));
        assert!(o.actualizar_artistas && o.reaplicar.is_none() && !o.write);
        let o = parse_args(&a(&["--dir", "X", "--artistas", "A.json", "--reaplicar-informe", "I.jsonl"])).unwrap();
        assert_eq!(o.reaplicar, Some(PathBuf::from("I.jsonl")));
        for bad in [
            &["--dir", "X", "--log-artistas", "L.tsv"][..],
            &["--dir", "X", "--actualizar-artistas"],
            &["--dir", "X", "--reaplicar-informe", "I.jsonl"],
            &["--dir", "X", "--artistas"],
            &["--dir", "X", "--artistas", "A.json", "--exportar-embeddings", "E.jsonl"],
            &["--dir", "X", "--artistas", "A.json", "--reaplicar-informe", "I.jsonl", "--write", "--autorizado-gabriel", "--no-backup"],
        ] {
            assert!(parse_args(&a(bad)).is_err(), "{bad:?}");
        }
    }

    #[test]
    fn genero_lote_catalogo_cambia_genero_destino_y_fuente() {
        let (o, c) = (opts(), cat_t());
        // regla fija: gana aunque el audio dude (p < umbral -> iba a Por clasificar)
        let mut r = fila_audio("Bronco - Adoro.mp3", "Cumbia", 0.33, POR_CLASIFICAR);
        aplicar_catalogo(&mut r, &c, "Bronco", &o);
        assert_eq!((r.genero.as_str(), r.destino.as_str(), r.fuente.as_str()), ("Balada ES", "Baladas Espanol", "artista_fijo"));
        assert_eq!((r.genero_audio.as_str(), r.artista.as_str()), ("Cumbia", "bronco"));
        assert!((r.p - 0.33).abs() < 1e-6 && (r.p_audio - 0.33).abs() < 1e-6); // p sigue siendo la del audio
        // respaldo (p < 0.60) aunque supere el umbral de destino 0.40
        let mut r = fila_audio("Tito Gomez - Volver.mp3", "Cumbia", 0.45, "Cumbias");
        aplicar_catalogo(&mut r, &c, "Tito Gomez", &o);
        assert_eq!((r.genero.as_str(), r.destino.as_str(), r.fuente.as_str()), ("Salsa", "Salsa", "artista_respaldo"));
        // audio seguro: no se toca
        let mut r = fila_audio("Tito Gomez - Dejala.mp3", "Cumbia", 0.90, "Cumbias");
        aplicar_catalogo(&mut r, &c, "Tito Gomez", &o);
        assert_eq!((r.genero.as_str(), r.destino.as_str(), r.fuente.as_str()), ("Cumbia", "Cumbias", "audio"));
        // multigenero y artista desconocido o vacio: audio (y el destino por umbral sigue igual)
        let mut r = fila_audio("Marc Anthony - X.mp3", "Merengue", 0.3, POR_CLASIFICAR);
        aplicar_catalogo(&mut r, &c, "Marc Anthony", &o);
        assert_eq!((r.genero.as_str(), r.destino.as_str(), r.fuente.as_str()), ("Merengue", POR_CLASIFICAR, "audio"));
        let mut r = fila_audio("Dame Veneno.mp3", "Merengue", 0.3, POR_CLASIFICAR);
        aplicar_catalogo(&mut r, &c, "", &o);
        assert_eq!((r.fuente.as_str(), r.artista.as_str()), ("audio", ""));
        // --revisar sigue mandando: el catalogo no salta esa regla
        let mut o2 = opts();
        o2.revisar = a(&["Balada ES"]);
        let mut r = fila_audio("Bronco - Adoro.mp3", "Cumbia", 0.33, POR_CLASIFICAR);
        aplicar_catalogo(&mut r, &c, "Bronco", &o2);
        assert_eq!((r.genero.as_str(), r.destino.as_str()), ("Balada ES", POR_CLASIFICAR));
    }

    #[test]
    fn genero_lote_tsv_con_catalogo_agrega_columnas_y_sin_catalogo_queda_igual() {
        let sin = row("a.mp3", "Salsa", &[]);
        let t = tsv_text(&[sin.clone()]);
        assert!(!t.lines().next().unwrap().contains("fuente"));
        assert_eq!(t.lines().nth(1).unwrap().matches('\t').count(), 14); // igual que antes
        let mut con = row("Bronco - Adoro.mp3", "Baladas Espanol", &[]);
        con.artista = "bronco".into();
        con.fuente = "artista_fijo".into();
        con.genero_audio = "Cumbia".into();
        con.p_audio = 0.3266;
        let t = tsv_text(&[con, sin]);
        let l: Vec<&str> = t.lines().collect();
        assert!(l[0].ends_with("\taccion\terror\tartista\tfuente\tgenero_audio\tp_audio"), "{}", l[0]);
        assert!(l[1].ends_with("\tbronco\tartista_fijo\tCumbia\t0.3266"), "{}", l[1]);
        assert!(l.iter().all(|x| x.matches('\t').count() == 18), "{t}");
    }

    #[test]
    fn genero_lote_fila_json_guarda_fuente_y_acepta_informes_viejos() {
        let mut r = row("C:\\R\\Bronco - Adoro.mp3", "Baladas Espanol", &[]);
        r.artista = "bronco".into();
        r.fuente = "artista_fijo".into();
        r.genero_audio = "Cumbia".into();
        r.p_audio = 0.3266;
        let back = Row::from_json(&r.to_json()).unwrap();
        assert_eq!((back.artista.as_str(), back.fuente.as_str(), back.genero_audio.as_str()), ("bronco", "artista_fijo", "Cumbia"));
        assert!((back.p_audio - 0.3266).abs() < 1e-6);
        // una linea de un informe anterior (sin los campos nuevos) sigue leyendose
        let vieja = r#"{"path":"a.mp3","carpeta":"","size":1,"mtime_ms":1,"ok":true,"error":null,"genero":"Salsa","p":0.9,"genero2":"Cumbia","p2":0.05,"nivel":"alto","destino":"Salsa","tcon_actual":"","companeros":[],"segundos":1.0,"accion":"medido"}"#;
        let v = Row::from_json(vieja).unwrap();
        assert_eq!((v.artista.as_str(), v.fuente.as_str(), v.genero_audio.as_str(), v.p_audio), ("", "", "", 0.0));
    }

    #[test]
    fn genero_lote_reaplicar_filas_sin_inferencia() {
        let (o, c) = (opts(), cat_t());
        let r1 = fila_audio("R/Bronco - Adoro.mp3", "Cumbia", 0.33, POR_CLASIFICAR);
        let r2 = fila_audio("R/Tito - Volver.mp3", "Cumbia", 0.45, "Cumbias");
        let r3 = fila_audio("R/Otro.mp3", "Salsa", 0.90, "Salsa");
        let mut e = row("R/e.mp3", "", &[]);
        e.ok = false;
        let leer = |p: &Path| match p.file_name().unwrap().to_str().unwrap() {
            "Bronco - Adoro.mp3" => "Bronco".to_string(),
            "Tito - Volver.mp3" => "Tito Gomez".to_string(),
            _ => String::new(),
        };
        let out = reaplicar_filas(vec![r1, r2, r3, e], &c, &o, &leer);
        assert_eq!(out.len(), 4);
        assert_eq!(out.iter().map(|r| r.fuente.as_str()).collect::<Vec<_>>(), vec!["artista_fijo", "artista_respaldo", "audio", ""]);
        assert_eq!((out[0].genero.as_str(), out[0].destino.as_str()), ("Balada ES", "Baladas Espanol"));
        assert_eq!((out[1].genero.as_str(), out[1].destino.as_str()), ("Salsa", "Salsa"));
        assert!(!out[3].ok && out[3].fuente.is_empty()); // los errores pasan intactos
        // aplicar otra vez es lo mismo; con un catalogo vacio se vuelve al audio
        assert_eq!(reaplicar_filas(out.clone(), &c, &o, &leer), out);
        let back = reaplicar_filas(out, &Catalogo::vacio(), &o, &leer);
        assert_eq!((back[0].genero.as_str(), back[0].destino.as_str(), back[0].fuente.as_str()), ("Cumbia", POR_CLASIFICAR, "audio"));
        assert_eq!((back[1].genero.as_str(), back[1].destino.as_str()), ("Cumbia", "Cumbias"));
    }

    #[test]
    fn genero_lote_observaciones_intervenciones_y_resumen_por_fuente() {
        let (o, c) = (opts(), cat_t());
        let leer = |p: &Path| {
            let n = p.file_name().unwrap().to_str().unwrap();
            n.split(" - ").next().unwrap().to_string()
        };
        let rows = reaplicar_filas(
            vec![
                fila_audio("R/Bronco - Adoro.mp3", "Cumbia", 0.33, POR_CLASIFICAR),
                fila_audio("R/Tito Gomez - Volver.mp3", "Cumbia", 0.45, "Cumbias"),
                fila_audio("R/Willie Colon - Idilio.mp3", "Salsa", 0.95, "Salsa"),
                fila_audio("R/Willie Colon - Calle Luna.mp3", "Salsa", 0.90, "Salsa"),
            ],
            &c,
            &o,
            &leer,
        );
        let obs = observaciones(&rows);
        assert_eq!(obs.len(), 4);
        assert_eq!((obs[0].artista.as_str(), obs[0].genero.as_str(), obs[0].archivo.as_str()), ("bronco", "Cumbia", "Bronco - Adoro.mp3"));
        assert!((obs[0].p - 0.33).abs() < 1e-6); // la del audio, no la del catalogo
        let inter = intervenciones(&rows);
        assert_eq!(inter.len(), 2);
        assert_eq!((inter[0].fuente.as_str(), inter[0].genero_final.as_str(), inter[0].genero_audio.as_str()), ("artista_fijo", "Balada ES", "Cumbia"));
        assert_eq!(inter[1].fuente, "artista_respaldo");
        let props = c.proponer(&obs);
        assert_eq!(props.len(), 1); // Willie Colon: 2 canciones Salsa >= 0.80
        assert_eq!(props[0].accion, crate::artistas_genero::Accion::AgregarArtista("Salsa".into()));
        let s = summarize(&rows);
        assert_eq!(s.por_fuente, vec![("artista_fijo".to_string(), 1), ("artista_respaldo".to_string(), 1), ("audio".to_string(), 2)]);
        assert!(format_summary("T", &s).contains("artista_fijo: 1"));
        assert!(!format_summary("T", &summarize(&[row("a.mp3", "Salsa", &[])])).contains("catalogo"));
    }

    #[test]
    fn genero_lote_catalogo_json_en_disco_y_log_de_artistas() {
        let p = tmp_file("catalogo");
        let d = p.parent().unwrap().to_path_buf();
        let cj = d.join("artistas_genero.json");
        let lg = d.join("log").join("artistas.tsv");
        cat_t().guardar(&cj).unwrap();
        let o = parse_args(&a(&["--dir", "X", "--artistas", cj.to_str().unwrap(), "--log-artistas", lg.to_str().unwrap(), "--actualizar-artistas"])).unwrap();
        let rows = reaplicar_filas(
            vec![
                fila_audio("R/Willie Colon - Idilio.mp3", "Salsa", 0.95, "Salsa"),
                fila_audio("R/Willie Colon - Calle Luna.mp3", "Salsa", 0.90, "Salsa"),
                fila_audio("R/Selena - A.mp3", "Cumbia", 0.90, "Cumbias"),
                fila_audio("R/Selena - B.mp3", "Pop Latino", 0.90, "Pop Latino"),
                fila_audio("R/Bronco - Adoro.mp3", "Cumbia", 0.33, POR_CLASIFICAR),
            ],
            &Catalogo::cargar(&cj).unwrap(),
            &o,
            &|p: &Path| p.file_name().unwrap().to_str().unwrap().split(" - ").next().unwrap().to_string(),
        );
        cierre_artistas(&o, Catalogo::cargar(&cj).unwrap(), &rows);
        let log = fs::read_to_string(&lg).unwrap();
        assert!(log.contains("agregar_artista\twillie colon\tSalsa"), "{log}");
        assert!(log.contains("agregar_multigenero\tselena"), "{log}");
        assert!(log.contains("intervencion_artista_fijo\tbronco"), "{log}");
        let nuevo = Catalogo::cargar(&cj).unwrap();
        assert_eq!(nuevo.artistas.get("willie colon").map(|s| s.as_str()), Some("Salsa"));
        assert!(nuevo.multigenero.contains("selena"));
        assert_eq!(nuevo.reglas_fijas, cat_t().reglas_fijas); // reglas_fijas intactas
        // sin --actualizar-artistas el JSON no cambia
        let o2 = parse_args(&a(&["--dir", "X", "--artistas", cj.to_str().unwrap()])).unwrap();
        let antes = fs::read_to_string(&cj).unwrap();
        cierre_artistas(&o2, Catalogo::cargar(&cj).unwrap(), &rows);
        assert_eq!(fs::read_to_string(&cj).unwrap(), antes);
        let _ = fs::remove_dir_all(&d);
    }

    #[test]
    fn genero_lote_catalogo_artista_por_prefijo_cuando_no_hay_tag_ni_guion() {
        let (o, c) = (opts(), cat_t());
        // sin artista (tag "Unknown" y sin " - "): se reconoce por el inicio del nombre
        let mut r = fila_audio("R/Vallenatos/Bronco Pastillas De Amnesia.mp3", "Vallenato", 0.37, POR_CLASIFICAR);
        aplicar_catalogo(&mut r, &c, "", &o);
        assert_eq!((r.genero.as_str(), r.destino.as_str(), r.fuente.as_str()), ("Balada ES", "Baladas Espanol", "artista_fijo"));
        assert_eq!(r.artista, "bronco");
        let mut r = fila_audio("R/Salsa/Tito Gomez Volver.mp3", "Cumbia", 0.45, "Cumbias");
        aplicar_catalogo(&mut r, &c, "", &o);
        assert_eq!((r.genero.as_str(), r.fuente.as_str()), ("Salsa", "artista_respaldo"));
        // cancion cualquiera sigue sin artista; y si el tag trae artista no se usa el prefijo
        let mut r = fila_audio("R/Dame Veneno.mp3", "Merengue", 0.3, POR_CLASIFICAR);
        aplicar_catalogo(&mut r, &c, "", &o);
        assert_eq!((r.fuente.as_str(), r.artista.as_str()), ("audio", ""));
        let mut r = fila_audio("R/Bronco Algo.mp3", "Cumbia", 0.9, "Cumbias");
        aplicar_catalogo(&mut r, &c, "Otro Artista", &o);
        assert_eq!((r.fuente.as_str(), r.artista.as_str()), ("audio", "otro artista"));
    }

    fn tmp_file(name: &str) -> PathBuf {
        let d = std::env::temp_dir().join(format!("gmx_genero_lote_{}_{}", std::process::id(), name));
        let _ = fs::remove_dir_all(&d);
        fs::create_dir_all(&d).unwrap();
        let p = d.join("t.mp3");
        fs::write(&p, vec![0u8; 512]).unwrap();
        p
    }

    #[test]
    fn genero_lote_etiquetas_tcon_y_original_nunca_se_pisa() {
        use id3::TagLike;
        let p = tmp_file("tags");
        let mut t = id3::Tag::new();
        t.set_genre("Rock");
        t.write_to_path(&p, id3::Version::Id3v24).unwrap();
        assert_eq!(apply_tags(&p, "Salsa", 0.8642, "v2", Some("Salsa")).unwrap(), "Rock");
        let t = id3::Tag::read_from_path(&p).unwrap();
        assert_eq!(t.genre(), Some("Salsa"));
        assert_eq!(txxx(&t, TXXX_TCON_ORIGINAL).as_deref(), Some("Rock"));
        assert_eq!(txxx(&t, TXXX_P).as_deref(), Some("0.8642"));
        // Segunda pasada: el original sigue siendo "Rock".
        apply_tags(&p, "Cumbia", 0.6, "v2", Some("Cumbia")).unwrap();
        let t = id3::Tag::read_from_path(&p).unwrap();
        assert_eq!((t.genre(), txxx(&t, TXXX_TCON_ORIGINAL).as_deref()), (Some("Cumbia"), Some("Rock")));
        // Bajo umbral: no toca TCON, solo TXXX.
        apply_tags(&p, "Bachata", 0.2, "v2", None).unwrap();
        let t = id3::Tag::read_from_path(&p).unwrap();
        assert_eq!((t.genre(), txxx(&t, TXXX_GENERO).as_deref()), (Some("Cumbia"), Some("Bachata")));
        assert_eq!(t.extended_texts().filter(|x| x.description == TXXX_GENERO).count(), 1);
        let _ = fs::remove_dir_all(p.parent().unwrap());
    }

    #[test]
    fn genero_lote_lista_sin_k_y_companeros_en_disco() {
        let p = tmp_file("lista");
        let d = p.parent().unwrap().to_path_buf();
        fs::create_dir_all(d.join("Sub")).unwrap();
        fs::create_dir_all(d.join(".oculta")).unwrap();
        for f in ["Sub/A.mp3", "Sub/A.lrc", "Sub/A_K.mp3", "Sub/B.MP3", ".oculta/C.mp3"] {
            fs::write(d.join(f), b"x").unwrap();
        }
        let l: Vec<String> = list_mp3(&d).iter().map(|x| x.file_name().unwrap().to_string_lossy().to_string()).collect();
        assert_eq!(l, a(&["A.mp3", "B.MP3", "t.mp3"]));
        assert_eq!(companions(&d.join("Sub").join("A.mp3")), a(&["A.lrc", "A_K.mp3"]));
        let r = new_row(&d.join("Sub").join("A.mp3"), &d);
        assert_eq!((r.carpeta.as_str(), r.companeros.len(), r.accion.as_str()), ("Sub", 2, "medido"));
        let _ = fs::remove_dir_all(&d);
    }
}
