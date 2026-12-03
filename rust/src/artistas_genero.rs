//! 3.2.57 (Genero, Gabriel t519u): catalogo de artistas para el clasificador de
//! genero (`artistas_genero.json`). Apoya al audio (CLAP2-XS v3), nunca lo
//! reemplaza sin motivo:
//!   * `reglas_fijas`: artista -> genero; SIEMPRE gana (ej. Bronco = Balada ES).
//!   * `artistas`: artista -> genero; solo cuando p_audio < `umbral_respaldo`
//!     y el artista NO esta en `multigenero`.
//!   * `multigenero`: artistas a los que nunca se les aplica respaldo.
//! Rust puro, sin crates nuevos. Solo lee/escribe el JSON del catalogo y lee
//! (nunca escribe) las etiquetas ID3 TPE1 de los MP3.
use std::collections::{BTreeMap, BTreeSet};
use std::fs;
use std::path::Path;
use std::time::{SystemTime, UNIX_EPOCH};

use crate::clap2_genre::{mini_json, tcon_label};
use mini_json::V;

pub const VERSION_CATALOGO: i64 = 1;
pub const UMBRAL_RESPALDO_DEFECTO: f32 = 0.60;
/// Confianza minima del audio para que una cancion cuente al proponer artistas nuevos.
pub const UMBRAL_PROPUESTA: f32 = 0.80;
/// Canciones de alta confianza (mismo genero) para proponer un artista nuevo.
pub const MIN_CANCIONES_PROPUESTA: usize = 2;
pub const FUENTE_AUDIO: &str = "audio";
pub const FUENTE_FIJO: &str = "artista_fijo";
pub const FUENTE_RESPALDO: &str = "artista_respaldo";

/// Artista normalizado: `completo` (todo el texto), `principal` (lo que va antes
/// del primer separador de colaboracion) y si hubo colaboracion explicita.
#[derive(Debug, Clone, PartialEq, Default)]
pub struct ArtistaNorm {
    pub completo: String,
    pub principal: String,
    pub colab: bool,
}

#[derive(Debug, Clone, PartialEq)]
pub struct Catalogo {
    pub umbral_respaldo: f32,
    pub reglas_fijas: BTreeMap<String, String>,
    pub artistas: BTreeMap<String, String>,
    pub multigenero: BTreeSet<String>,
}

/// Una cancion con prediccion de audio (para proponer artistas nuevos).
#[derive(Debug, Clone, PartialEq)]
pub struct Observacion {
    pub artista: String,
    pub genero: String,
    pub p: f32,
    pub archivo: String,
}

#[derive(Debug, Clone, PartialEq)]
pub enum Accion {
    /// Artista de un solo genero (el indicado) en todas sus canciones de alta confianza.
    AgregarArtista(String),
    /// Aparece con 2 o mas generos distintos de alta confianza.
    AgregarMultigenero,
    /// Un artista nuevo con menos canciones de las necesarias: solo se registra.
    Observado,
}

#[derive(Debug, Clone, PartialEq)]
pub struct Propuesta {
    pub artista: String,
    pub accion: Accion,
    pub n: usize,
    pub generos: Vec<(String, usize)>,
    pub ejemplos: Vec<String>,
}

/// Una cancion donde el catalogo cambio el genero del audio.
#[derive(Debug, Clone, PartialEq)]
pub struct Intervencion {
    pub archivo: String,
    pub artista: String,
    pub genero_audio: String,
    pub p_audio: f32,
    pub genero_final: String,
    pub fuente: String,
}

// ------------------------------------------------------------- normalizacion

/// Agrega `c` (en minusculas y sin diacriticos) a `out`; cualquier simbolo que
/// no sea letra o digito queda como espacio. Las marcas combinantes se pierden.
fn plegar(c: char, out: &mut String) {
    for l in c.to_lowercase() {
        match l {
            'á' | 'à' | 'â' | 'ä' | 'ã' | 'å' | 'ā' | 'ă' | 'ą' => out.push('a'),
            'æ' => out.push_str("ae"),
            'ç' | 'ć' | 'č' => out.push('c'),
            'ď' => out.push('d'),
            'é' | 'è' | 'ê' | 'ë' | 'ē' | 'ė' | 'ę' | 'ě' => out.push('e'),
            'í' | 'ì' | 'î' | 'ï' | 'ī' | 'ı' => out.push('i'),
            'ł' => out.push('l'),
            'ñ' | 'ń' | 'ň' => out.push('n'),
            'ó' | 'ò' | 'ô' | 'ö' | 'õ' | 'ø' | 'ō' | 'ő' => out.push('o'),
            'œ' => out.push_str("oe"),
            'ř' => out.push('r'),
            'š' | 'ś' => out.push('s'),
            'ß' => out.push_str("ss"),
            'ť' => out.push('t'),
            'ú' | 'ù' | 'û' | 'ü' | 'ū' | 'ů' | 'ű' => out.push('u'),
            'ý' | 'ÿ' => out.push('y'),
            'ž' | 'ź' | 'ż' => out.push('z'),
            '\u{0300}'..='\u{036f}' => {}
            c if c.is_alphanumeric() => out.push(c),
            _ => out.push(' '),
        }
    }
}

fn es_separador(t: &str) -> bool {
    matches!(t, "," | "feat" | "ft" | "featuring" | "y" | "x" | "con" | "vs" | "versus" | "with")
}

/// Separadores que indican una colaboracion explicita ("y" puede ser un duo: Wisin y Yandel).
fn es_colab(t: &str) -> bool {
    es_separador(t) && t != "y"
}

/// Minusculas, sin tildes, sin lo que va entre parentesis/corchetes, sin
/// articulo inicial (el/la/los/las/the) y con espacios colapsados. `&` pasa a
/// "y"; `,` `;` `/` `+` `feat.` `ft.` `featuring` `x` `con` `vs` `with` separan
/// al artista principal de sus invitados.
pub fn normalizar_artista(raw: &str) -> ArtistaNorm {
    let mut s = String::with_capacity(raw.len() + 8);
    let mut depth = 0usize;
    for c in raw.chars() {
        match c {
            '(' | '[' | '{' => {
                depth += 1;
                s.push(' ');
            }
            ')' | ']' | '}' => {
                depth = depth.saturating_sub(1);
                s.push(' ');
            }
            _ if depth > 0 => {}
            '&' => s.push_str(" y "),
            ',' | ';' | '/' | '+' | '|' | '\0' => s.push_str(" , "),
            '\'' | '\u{2019}' | '`' | '\u{00b4}' => s.push(' '),
            c => plegar(c, &mut s),
        }
    }
    let mut toks: Vec<&str> = s.split_whitespace().collect();
    if toks.len() > 1 && matches!(toks[0], "el" | "la" | "los" | "las" | "the") {
        toks.remove(0);
    }
    let sep = (1..toks.len().saturating_sub(1)).find(|&i| es_separador(toks[i]));
    let completo = toks.iter().filter(|t| **t != ",").cloned().collect::<Vec<_>>().join(" ");
    match sep {
        Some(i) => ArtistaNorm {
            principal: toks[..i].iter().filter(|t| **t != ",").cloned().collect::<Vec<_>>().join(" "),
            colab: es_colab(toks[i]),
            completo,
        },
        None => ArtistaNorm { principal: completo.clone(), colab: false, completo },
    }
}

/// Textos a probar contra el catalogo: primero el artista completo y luego el principal.
pub fn candidatos(raw: &str) -> Vec<String> {
    let n = normalizar_artista(raw);
    let mut v = Vec::new();
    if !n.completo.is_empty() {
        v.push(n.completo.clone());
    }
    if !n.principal.is_empty() && n.principal != n.completo {
        v.push(n.principal);
    }
    v
}

/// Nombre con el que se agrupa un artista (el principal si hubo colaboracion).
pub fn clave_artista(raw: &str) -> String {
    let n = normalizar_artista(raw);
    if n.colab {
        n.principal
    } else {
        n.completo
    }
}

/// Artista = lo que va antes de " - " (o " – ", " — ") en el nombre del archivo.
pub fn artista_de_archivo(nombre: &str) -> Option<String> {
    let base = Path::new(nombre)
        .file_name()
        .map(|n| n.to_string_lossy().to_string())
        .unwrap_or_else(|| nombre.to_string());
    let stem = match base.rsplit_once('.') {
        Some((s, ext)) if !ext.is_empty() && ext.len() <= 4 && ext.chars().all(|c| c.is_ascii_alphanumeric()) => s.to_string(),
        _ => base.clone(),
    };
    let i = [" - ", " \u{2013} ", " \u{2014} ", " \u{2012} ", " \u{2212} "].iter().filter_map(|sep| stem.find(sep)).min()?;
    let a = stem[..i].trim();
    if a.is_empty() {
        None
    } else {
        Some(a.to_string())
    }
}

fn es_artista_basura(t: &str) -> bool {
    let n = normalizar_artista(t).completo;
    n.is_empty()
        || matches!(
            n.as_str(),
            "unknown" | "unknown artist" | "various artists" | "various" | "varios" | "varios artistas" | "va" | "desconocido"
                | "artista desconocido" | "sin artista" | "no artist" | "artist" | "artista" | "n a" | "none"
        )
}

/// TPE1 si existe y sirve; si no, el artista del nombre del archivo; si no, "".
pub fn elegir_artista(tpe1: Option<&str>, nombre: &str) -> String {
    if let Some(t) = tpe1 {
        let t = t.replace('\0', " , ");
        let t = t.trim();
        if !es_artista_basura(t) {
            return t.to_string();
        }
    }
    artista_de_archivo(nombre).filter(|a| !es_artista_basura(a)).unwrap_or_default()
}

/// Artista de un MP3 (solo lectura): tag TPE1 y, si no hay, el nombre del archivo.
pub fn leer_artista(path: &Path) -> String {
    use id3::TagLike;
    let tpe1 = id3::Tag::read_from_path(path).ok().and_then(|t| t.artist().map(|a| a.to_string()));
    let nombre = path.file_name().map(|n| n.to_string_lossy().to_string()).unwrap_or_default();
    elegir_artista(tpe1.as_deref(), &nombre)
}

// ------------------------------------------------------------------ catalogo

fn esc_json(s: &str) -> String {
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

fn celda(s: &str) -> String {
    s.replace(['\t', '\r', '\n'], " ")
}

fn lee_mapa(v: &V, k: &str) -> Result<BTreeMap<String, String>, String> {
    let mut out = BTreeMap::new();
    match v.get(k) {
        None | Some(V::Null) => {}
        Some(V::O(o)) => {
            for (a, g) in o {
                let g = g.str().ok_or(format!("catalogo: {k}[{a}] no es texto"))?;
                if tcon_label(g).is_none() {
                    return Err(format!("catalogo: {k}[{a}]: genero '{g}' no es un nombre canonico de la cabecita"));
                }
                let n = normalizar_artista(a).completo;
                if n.is_empty() {
                    return Err(format!("catalogo: {k}: artista vacio '{a}'"));
                }
                if let Some(prev) = out.insert(n, g.to_string()) {
                    if prev != g {
                        return Err(format!("catalogo: {k}: '{a}' repetido con generos distintos"));
                    }
                }
            }
        }
        _ => return Err(format!("catalogo: {k} debe ser un objeto")),
    }
    Ok(out)
}

impl Catalogo {
    pub fn vacio() -> Catalogo {
        Catalogo {
            umbral_respaldo: UMBRAL_RESPALDO_DEFECTO,
            reglas_fijas: BTreeMap::new(),
            artistas: BTreeMap::new(),
            multigenero: BTreeSet::new(),
        }
    }

    pub fn from_json(s: &str) -> Result<Catalogo, String> {
        let v = mini_json::parse(s.trim_start_matches('\u{feff}'))?;
        if !matches!(v, V::O(_)) {
            return Err("catalogo: el JSON debe ser un objeto".into());
        }
        match v.get("version").and_then(|x| x.num()) {
            Some(n) if n == VERSION_CATALOGO as f64 => {}
            Some(n) => return Err(format!("catalogo: version {n} no soportada (solo {VERSION_CATALOGO})")),
            None => return Err("catalogo: falta version".into()),
        }
        let umbral_respaldo = match v.get("umbral_respaldo") {
            None | Some(V::Null) => UMBRAL_RESPALDO_DEFECTO,
            Some(x) => match x.num() {
                Some(u) if u.is_finite() && (0.0..=1.0).contains(&u) => u as f32,
                _ => return Err("catalogo: umbral_respaldo debe ser un numero entre 0 y 1".into()),
            },
        };
        let mut multigenero = BTreeSet::new();
        match v.get("multigenero") {
            None | Some(V::Null) => {}
            Some(V::A(a)) => {
                for x in a {
                    let t = x.str().ok_or("catalogo: multigenero solo admite texto")?;
                    let n = normalizar_artista(t).completo;
                    if n.is_empty() {
                        return Err(format!("catalogo: multigenero: artista vacio '{t}'"));
                    }
                    multigenero.insert(n);
                }
            }
            _ => return Err("catalogo: multigenero debe ser una lista".into()),
        }
        Ok(Catalogo {
            umbral_respaldo,
            reglas_fijas: lee_mapa(&v, "reglas_fijas")?,
            artistas: lee_mapa(&v, "artistas")?,
            multigenero,
        })
    }

    /// JSON legible y ordenado (artista normalizado -> genero canonico).
    pub fn to_json(&self) -> String {
        let mapa = |m: &BTreeMap<String, String>| -> String {
            if m.is_empty() {
                return "{}".into();
            }
            let l: Vec<String> = m.iter().map(|(a, g)| format!("    \"{}\": \"{}\"", esc_json(a), esc_json(g))).collect();
            format!("{{\n{}\n  }}", l.join(",\n"))
        };
        let multi = if self.multigenero.is_empty() {
            "[]".to_string()
        } else {
            let l: Vec<String> = self.multigenero.iter().map(|a| format!("    \"{}\"", esc_json(a))).collect();
            format!("[\n{}\n  ]", l.join(",\n"))
        };
        format!(
            "{{\n  \"version\": {VERSION_CATALOGO},\n  \"umbral_respaldo\": {},\n  \"reglas_fijas\": {},\n  \"artistas\": {},\n  \"multigenero\": {}\n}}\n",
            self.umbral_respaldo,
            mapa(&self.reglas_fijas),
            mapa(&self.artistas),
            multi
        )
    }

    pub fn cargar(p: &Path) -> Result<Catalogo, String> {
        let t = fs::read_to_string(p).map_err(|e| format!("catalogo {}: {e}", p.display()))?;
        Catalogo::from_json(&t).map_err(|e| format!("{} ({})", e, p.display()))
    }

    /// Guarda el catalogo (archivo temporal + renombrar). Si ya existia, deja
    /// antes una copia `<archivo>.<segundos>.bak`; nunca pisa un respaldo.
    pub fn guardar(&self, p: &Path) -> Result<(), String> {
        if let Some(parent) = p.parent().filter(|d| !d.as_os_str().is_empty()) {
            fs::create_dir_all(parent).map_err(|e| format!("catalogo: {e}"))?;
        }
        if p.exists() {
            let stamp = SystemTime::now().duration_since(UNIX_EPOCH).map(|d| d.as_secs()).unwrap_or(0);
            let mut bak = p.as_os_str().to_os_string();
            bak.push(format!(".{stamp}.bak"));
            let mut bak = std::path::PathBuf::from(bak);
            let mut k = 1;
            while bak.exists() {
                let mut b = p.as_os_str().to_os_string();
                b.push(format!(".{stamp}_{k}.bak"));
                bak = std::path::PathBuf::from(b);
                k += 1;
            }
            fs::copy(p, &bak).map_err(|e| format!("catalogo: respaldo: {e}"))?;
        }
        let mut tmp = p.as_os_str().to_os_string();
        tmp.push(".tmp");
        let tmp = std::path::PathBuf::from(tmp);
        fs::write(&tmp, self.to_json()).map_err(|e| format!("catalogo: {e}"))?;
        fs::rename(&tmp, p).map_err(|e| format!("catalogo: {e}"))
    }

    /// Ultimo recurso cuando no hay tag ni " - ": el artista CONOCIDO (clave del
    /// catalogo) con el que empieza el nombre del archivo, por palabras completas
    /// y gana la clave mas larga. Una clave de una sola palabra solo cuenta si es
    /// regla fija o es el nombre completo. Sin coincidencia devuelve `None`.
    pub fn artista_por_prefijo(&self, nombre: &str) -> Option<String> {
        let stem = match nombre.rfind('.') {
            Some(i) if nombre.len() - i <= 5 => &nombre[..i],
            _ => nombre,
        };
        let toks_n: Vec<String> = normalizar_artista(stem).completo.split_whitespace().map(String::from).collect();
        if toks_n.is_empty() {
            return None;
        }
        let mut mejor: Option<&String> = None;
        let mut mejor_n = 0usize;
        let claves = self.reglas_fijas.keys().chain(self.artistas.keys()).chain(self.multigenero.iter());
        for k in claves {
            let kt: Vec<&str> = k.split_whitespace().collect();
            if kt.is_empty() || kt.len() > toks_n.len() || kt.len() <= mejor_n {
                continue;
            }
            // palabra suelta (Kiss, Queen...): solo si es regla fija o el nombre es justo esa palabra
            if kt.len() == 1 && toks_n.len() > 1 && !self.reglas_fijas.contains_key(k) {
                continue;
            }
            if kt.iter().zip(toks_n.iter()).all(|(a, b)| *a == b.as_str()) {
                mejor = Some(k);
                mejor_n = kt.len();
            }
        }
        mejor.cloned()
    }

    /// El artista (completo o principal) ya esta en reglas, artistas o multigenero.
    pub fn conocido(&self, raw: &str) -> bool {
        candidatos(raw)
            .iter()
            .any(|c| self.reglas_fijas.contains_key(c) || self.artistas.contains_key(c) || self.multigenero.contains(c))
    }

    /// Genero final y quien decidio. Solo se considera `artista_*` si el catalogo
    /// CAMBIO el genero del audio; si coincide (o no hay regla) la fuente es `audio`.
    ///  1. `reglas_fijas` (siempre gana, p_audio no importa);
    ///  2. multigenero: nunca respaldo;
    ///  3. `artistas` solo si p_audio < `umbral_respaldo`.
    pub fn resolver(&self, artista_raw: &str, genero_audio: &str, p_audio: f32) -> (String, &'static str) {
        let audio = || (genero_audio.to_string(), FUENTE_AUDIO);
        let cands = candidatos(artista_raw);
        if cands.is_empty() {
            return audio();
        }
        if let Some(g) = cands.iter().find_map(|c| self.reglas_fijas.get(c)) {
            return if g == genero_audio { audio() } else { (g.clone(), FUENTE_FIJO) };
        }
        if cands.iter().any(|c| self.multigenero.contains(c)) {
            return audio();
        }
        if p_audio < self.umbral_respaldo {
            if let Some(g) = cands.iter().find_map(|c| self.artistas.get(c)) {
                return if g == genero_audio { audio() } else { (g.clone(), FUENTE_RESPALDO) };
            }
        }
        audio()
    }

    /// Artistas nuevos (que no estan en el catalogo) a partir de predicciones de
    /// audio con p >= 0.80: mismo genero en todas -> `AgregarArtista`; dos o mas
    /// generos distintos -> `AgregarMultigenero`. Con menos de
    /// `MIN_CANCIONES_PROPUESTA` canciones solo se `Observado`.
    pub fn proponer(&self, obs: &[Observacion]) -> Vec<Propuesta> {
        let mut por: BTreeMap<String, (BTreeMap<String, usize>, Vec<String>, usize)> = BTreeMap::new();
        for o in obs {
            if !(o.p >= UMBRAL_PROPUESTA) {
                continue;
            }
            let clave = clave_artista(&o.artista);
            if clave.is_empty() || self.conocido(&o.artista) || self.conocido(&clave) {
                continue;
            }
            let e = por.entry(clave).or_default();
            *e.0.entry(o.genero.clone()).or_default() += 1;
            e.2 += 1;
            if e.1.len() < 5 {
                e.1.push(o.archivo.clone());
            }
        }
        por.into_iter()
            .map(|(artista, (g, ejemplos, n))| {
                let generos: Vec<(String, usize)> = g.into_iter().collect();
                let accion = if generos.len() >= 2 {
                    Accion::AgregarMultigenero
                } else if n >= MIN_CANCIONES_PROPUESTA {
                    Accion::AgregarArtista(generos[0].0.clone())
                } else {
                    Accion::Observado
                };
                Propuesta { artista, accion, n, generos, ejemplos }
            })
            .collect()
    }

    /// Incorpora propuestas de `proponer` (artistas y multigenero). NUNCA toca
    /// `reglas_fijas` ni pisa un artista conocido. Devuelve (artistas, multigenero) agregados.
    pub fn aplicar(&mut self, props: &[Propuesta]) -> (usize, usize) {
        let (mut a, mut m) = (0, 0);
        for p in props {
            if self.conocido(&p.artista) {
                continue;
            }
            match &p.accion {
                Accion::AgregarArtista(g) if tcon_label(g).is_some() => {
                    self.artistas.insert(p.artista.clone(), g.clone());
                    a += 1;
                }
                Accion::AgregarMultigenero => {
                    self.multigenero.insert(p.artista.clone());
                    m += 1;
                }
                _ => {}
            }
        }
        (a, m)
    }
}

/// Registro legible (TSV) de lo que propone el catalogo y de donde intervino.
pub fn log_tsv(props: &[Propuesta], inter: &[Intervencion]) -> String {
    let mut s = String::from("tipo\tartista\tgenero\tp\tn\tdetalle\tejemplos\r\n");
    for p in props {
        let (tipo, genero) = match &p.accion {
            Accion::AgregarArtista(g) => ("agregar_artista", g.clone()),
            Accion::AgregarMultigenero => ("agregar_multigenero", p.generos.iter().map(|g| g.0.as_str()).collect::<Vec<_>>().join(" | ")),
            Accion::Observado => ("observado_pocas_canciones", p.generos.iter().map(|g| g.0.as_str()).collect::<Vec<_>>().join(" | ")),
        };
        let detalle = p.generos.iter().map(|(g, n)| format!("{g}={n}")).collect::<Vec<_>>().join("; ");
        s.push_str(&format!(
            "{tipo}\t{}\t{}\t\t{}\t{}\t{}\r\n",
            celda(&p.artista),
            celda(&genero),
            p.n,
            celda(&detalle),
            celda(&p.ejemplos.join(" | "))
        ));
    }
    for i in inter {
        s.push_str(&format!(
            "intervencion_{}\t{}\t{}\t{:.4}\t1\taudio={} -> {}\t{}\r\n",
            i.fuente,
            celda(&i.artista),
            celda(&i.genero_final),
            i.p_audio,
            celda(&i.genero_audio),
            celda(&i.genero_final),
            celda(&i.archivo)
        ));
    }
    s
}

#[cfg(test)]
mod tests {
    use super::*;
    use std::path::PathBuf;

    fn cat() -> Catalogo {
        Catalogo::from_json(
            r#"{"version":1,"umbral_respaldo":0.60,
              "reglas_fijas":{"Bronco":"Balada ES"},
              "artistas":{"Tito Gómez":"Salsa","Los Ángeles Azules":"Cumbia","Wisin y Yandel":"Reggaeton","Medardo":"Cumbia"},
              "multigenero":["Marc Anthony","Juan Luis Guerra","Shakira"]}"#,
        )
        .unwrap()
    }
    fn n(s: &str) -> String {
        normalizar_artista(s).completo
    }
    fn tmp_dir(name: &str) -> PathBuf {
        use std::sync::atomic::{AtomicUsize, Ordering};
        static C: AtomicUsize = AtomicUsize::new(0);
        let d = std::env::temp_dir().join(format!("gmx_art_{}_{}_{}", name, std::process::id(), C.fetch_add(1, Ordering::SeqCst)));
        let _ = fs::remove_dir_all(&d);
        fs::create_dir_all(&d).unwrap();
        d
    }
    fn o(art: &str, g: &str, p: f32, f: &str) -> Observacion {
        Observacion { artista: art.into(), genero: g.into(), p, archivo: f.into() }
    }

    #[test]
    fn artistas_genero_normaliza_tildes_parentesis_y_articulos() {
        assert_eq!(n("Américo"), "americo");
        assert_eq!(n("Los Ángeles Azules (Live)"), "angeles azules");
        assert_eq!(n("Oscar D'León"), "oscar d leon");
        assert_eq!(n("Oscar D Leon"), "oscar d leon");
        assert_eq!(n("The Police"), "police");
        assert_eq!(n("Marc Anthony [Intro]"), "marc anthony");
        assert_eq!(n("  Gilberto   Santa-Rosa "), "gilberto santa rosa");
        assert_eq!(n("Ñengo Flow"), "nengo flow");
        assert_eq!(n("N\u{0303}engo Flow"), "nengo flow"); // tilde combinante
        assert_eq!(n("Céline Dion"), "celine dion");
        assert_eq!(n("Mötley Crüe"), "motley crue");
        assert_eq!(n("Françoise Hardy"), "francoise hardy");
        assert_eq!(n("João Gilberto"), "joao gilberto");
        assert_eq!(n("La India"), "india");
        assert_eq!(n("2 Unlimited"), "2 unlimited");
        assert_eq!(n("AC/DC"), "ac dc");
        assert_eq!(n("The"), "the"); // un articulo solo no se borra
        assert_eq!(n(""), "");
        assert_eq!(n("(Live)"), "");
        assert_eq!(n("Artista (Live"), "artista"); // parentesis sin cerrar
    }

    #[test]
    fn artistas_genero_colaboraciones_principal_y_candidatos() {
        let a = normalizar_artista("Daddy Yankee feat. Snow");
        assert_eq!((a.completo.as_str(), a.principal.as_str(), a.colab), ("daddy yankee feat snow", "daddy yankee", true));
        assert_eq!(normalizar_artista("Bad Bunny ft. Drake").principal, "bad bunny");
        assert_eq!(normalizar_artista("Shakira Featuring Wyclef Jean").principal, "shakira");
        let t = normalizar_artista("Tito Nieves, Gilberto Santa Rosa");
        assert_eq!((t.completo.as_str(), t.principal.as_str(), t.colab), ("tito nieves gilberto santa rosa", "tito nieves", true));
        let w = normalizar_artista("Wisin & Yandel");
        assert_eq!((w.completo.as_str(), w.principal.as_str(), w.colab), ("wisin y yandel", "wisin", false));
        assert_eq!(normalizar_artista("Calle 13 x Residente").principal, "calle 13");
        // "x" o "con" sin nada a un lado no separan
        assert_eq!(normalizar_artista("Malcolm X").principal, "malcolm x");
        assert_eq!(normalizar_artista("Con Funk Shun").principal, "con funk shun");
        assert_eq!(candidatos("Wisin & Yandel"), vec!["wisin y yandel".to_string(), "wisin".to_string()]);
        assert_eq!(candidatos("Bronco"), vec!["bronco".to_string()]);
        assert!(candidatos("  ").is_empty());
        assert_eq!(clave_artista("Daddy Yankee feat. Snow"), "daddy yankee");
        assert_eq!(clave_artista("Wisin & Yandel"), "wisin y yandel");
        // la clave es estable: normalizarla otra vez no la cambia
        assert_eq!(clave_artista(&clave_artista("Los Ángeles Azules feat. X")), "angeles azules");
    }

    #[test]
    fn artistas_genero_artista_desde_archivo_y_tag() {
        assert_eq!(artista_de_archivo("Americo - Te Vas.mp3").as_deref(), Some("Americo"));
        assert_eq!(artista_de_archivo("Bronco – Adoro.mp3").as_deref(), Some("Bronco")); // raya larga
        assert_eq!(artista_de_archivo("Bronco — Adoro.MP3").as_deref(), Some("Bronco"));
        assert_eq!(artista_de_archivo("A - B - C.mp3").as_deref(), Some("A")); // el primero
        assert_eq!(artista_de_archivo("Bronco Pastillas De Amnesia.mp3"), None);
        assert_eq!(artista_de_archivo("Mana- Hechicera.mp3"), None);
        assert_eq!(artista_de_archivo(" - Solo titulo.mp3"), None);
        // TPE1 manda; si esta vacio o es basura, el nombre del archivo
        assert_eq!(elegir_artista(Some("Bronco"), "x - y.mp3"), "Bronco");
        assert_eq!(elegir_artista(Some("A\0B"), "x - y.mp3"), "A , B");
        for basura in ["", "   ", "Unknown", "Various Artists", "Desconocido", "Artista Desconocido", "<unknown>"] {
            assert_eq!(elegir_artista(Some(basura), "Tito Gomez - Volver.mp3"), "Tito Gomez", "{basura:?}");
        }
        assert_eq!(elegir_artista(None, "Tito Gomez - Volver.mp3"), "Tito Gomez");
        assert_eq!(elegir_artista(None, "Dame Veneno.mp3"), "");
    }

    #[test]
    fn artistas_genero_leer_artista_tpe1_del_mp3() {
        use id3::TagLike;
        let d = tmp_dir("tpe1");
        let con = d.join("Otro Nombre - Cancion.mp3");
        fs::write(&con, b"x").unwrap();
        let mut t = id3::Tag::new();
        t.set_artist("Bronco");
        t.write_to_path(&con, id3::Version::Id3v24).unwrap();
        assert_eq!(leer_artista(&con), "Bronco"); // el tag gana al nombre
        let sin = d.join("Tito Gomez - Volver.mp3");
        fs::write(&sin, b"x").unwrap();
        assert_eq!(leer_artista(&sin), "Tito Gomez");
        assert_eq!(leer_artista(&d.join("No Existe - Cancion.mp3")), "No Existe");
        let _ = fs::remove_dir_all(&d);
    }

    #[test]
    fn artistas_genero_json_carga_normaliza_y_valida() {
        let c = cat();
        assert_eq!(c.umbral_respaldo, 0.60);
        assert_eq!(c.reglas_fijas.get("bronco").map(|s| s.as_str()), Some("Balada ES"));
        assert_eq!(c.artistas.get("tito gomez").map(|s| s.as_str()), Some("Salsa"));
        assert_eq!(c.artistas.get("angeles azules").map(|s| s.as_str()), Some("Cumbia"));
        assert!(c.multigenero.contains("juan luis guerra") && c.multigenero.len() == 3);
        // el umbral es configurable y tiene valor por defecto
        let c2 = Catalogo::from_json(r#"{"version":1,"umbral_respaldo":0.5}"#).unwrap();
        assert_eq!(c2.umbral_respaldo, 0.5);
        let c3 = Catalogo::from_json("\u{feff}{\"version\":1}").unwrap(); // BOM de Windows
        assert_eq!((c3.umbral_respaldo, c3.artistas.len()), (UMBRAL_RESPALDO_DEFECTO, 0));
        assert_eq!(Catalogo::vacio().umbral_respaldo, UMBRAL_RESPALDO_DEFECTO);
        for malo in [
            "{",
            "[]",
            r#"{"umbral_respaldo":0.6}"#,
            r#"{"version":2}"#,
            r#"{"version":1,"umbral_respaldo":1.5}"#,
            r#"{"version":1,"umbral_respaldo":"x"}"#,
            r#"{"version":1,"artistas":{"X":"Rock en español"}}"#, // genero no canonico
            r#"{"version":1,"reglas_fijas":{"X":5}}"#,
            r#"{"version":1,"artistas":["X"]}"#,
            r#"{"version":1,"artistas":{"(live)":"Salsa"}}"#, // artista vacio
            r#"{"version":1,"artistas":{"Medardo":"Cumbia","medardo":"Salsa"}}"#, // repetido con otro genero
            r#"{"version":1,"multigenero":"Shakira"}"#,
        ] {
            assert!(Catalogo::from_json(malo).is_err(), "{malo}");
        }
    }

    #[test]
    fn artistas_genero_json_ida_y_vuelta_ordenado() {
        let c = cat();
        let t = c.to_json();
        assert_eq!(Catalogo::from_json(&t).unwrap(), c);
        assert!(t.contains("\"version\": 1") && t.contains("\"umbral_respaldo\": 0.6"), "{t}");
        assert!(t.find("angeles azules").unwrap() < t.find("medardo").unwrap()); // ordenado
        assert!(t.find("\"reglas_fijas\"").unwrap() < t.find("\"artistas\"").unwrap());
        assert!(t.find("\"artistas\"").unwrap() < t.find("\"multigenero\"").unwrap());
        assert_eq!(Catalogo::from_json(&Catalogo::vacio().to_json()).unwrap(), Catalogo::vacio());
    }

    #[test]
    fn artistas_genero_guardar_cargar_y_respaldo() {
        let d = tmp_dir("guardar");
        let p = d.join("sub").join("artistas_genero.json");
        let c = cat();
        c.guardar(&p).unwrap();
        assert_eq!(Catalogo::cargar(&p).unwrap(), c);
        assert_eq!(fs::read_dir(p.parent().unwrap()).unwrap().count(), 1); // sin respaldo la primera vez
        let mut c2 = c.clone();
        c2.artistas.insert("nuevo".into(), "Salsa".into());
        c2.guardar(&p).unwrap();
        assert_eq!(Catalogo::cargar(&p).unwrap(), c2);
        let nombres: Vec<String> = fs::read_dir(p.parent().unwrap()).unwrap().flatten().map(|e| e.file_name().to_string_lossy().to_string()).collect();
        assert_eq!(nombres.iter().filter(|n| n.ends_with(".bak")).count(), 1, "{nombres:?}"); // el anterior queda respaldado
        assert!(Catalogo::cargar(&d.join("no_existe.json")).is_err());
        let _ = fs::remove_dir_all(&d);
    }

    #[test]
    fn artistas_genero_regla_fija_siempre_gana() {
        let c = cat();
        // aunque el audio este muy seguro de otro genero
        assert_eq!(c.resolver("Bronco", "Vallenato", 0.99), ("Balada ES".to_string(), FUENTE_FIJO));
        assert_eq!(c.resolver("BRONCO (En Vivo)", "Cumbia", 0.95), ("Balada ES".to_string(), FUENTE_FIJO));
        assert_eq!(c.resolver("Bronco feat. Otro", "Cumbia", 0.95).1, FUENTE_FIJO); // por el artista principal
        // si el audio ya coincide, no intervino nadie
        assert_eq!(c.resolver("Bronco", "Balada ES", 0.2), ("Balada ES".to_string(), FUENTE_AUDIO));
        // una regla fija gana incluso a multigenero
        let mut m = c.clone();
        m.multigenero.insert("bronco".into());
        assert_eq!(m.resolver("Bronco", "Vallenato", 0.9).1, FUENTE_FIJO);
    }

    #[test]
    fn artistas_genero_respaldo_solo_bajo_umbral_y_fuera_de_multigenero() {
        let c = cat();
        assert_eq!(c.resolver("Tito Gomez", "Cumbia", 0.45), ("Salsa".to_string(), FUENTE_RESPALDO));
        assert_eq!(c.resolver("Tito Gómez", "Cumbia", 0.5999), ("Salsa".to_string(), FUENTE_RESPALDO));
        assert_eq!(c.resolver("Tito Gomez", "Cumbia", 0.60), ("Cumbia".to_string(), FUENTE_AUDIO)); // >= umbral: manda el audio
        assert_eq!(c.resolver("Tito Gomez", "Cumbia", 0.95).1, FUENTE_AUDIO);
        assert_eq!(c.resolver("Tito Gomez", "Salsa", 0.2).1, FUENTE_AUDIO); // ya coincide
        assert_eq!(c.resolver("Wisin & Yandel", "Salsa", 0.3), ("Reggaeton".to_string(), FUENTE_RESPALDO));
        assert_eq!(c.resolver("Los Angeles Azules Pepe Aguilar", "Salsa", 0.3).1, FUENTE_AUDIO); // sin separador: no adivina
        assert_eq!(c.resolver("Los Ángeles Azules, Pepe Aguilar", "Salsa", 0.3), ("Cumbia".to_string(), FUENTE_RESPALDO));
        // multigenero nunca recibe respaldo, aunque este en artistas
        let mut m = c.clone();
        m.artistas.insert("shakira".into(), "Pop Latino".into());
        assert_eq!(m.resolver("Shakira", "Rock ES", 0.2), ("Rock ES".to_string(), FUENTE_AUDIO));
        assert_eq!(m.resolver("Shakira feat. Otro", "Rock ES", 0.2).1, FUENTE_AUDIO);
        assert_eq!(c.resolver("Marc Anthony", "Merengue", 0.2).1, FUENTE_AUDIO);
        // el umbral sale del JSON
        let mut u = c.clone();
        u.umbral_respaldo = 0.3;
        assert_eq!(u.resolver("Tito Gomez", "Cumbia", 0.45).1, FUENTE_AUDIO);
        assert_eq!(u.resolver("Tito Gomez", "Cumbia", 0.25).1, FUENTE_RESPALDO);
    }

    #[test]
    fn artistas_genero_desconocido_vacio_o_nan_deja_el_audio() {
        let c = cat();
        for a in ["", "   ", "Artista Que No Existe", "(Live)"] {
            assert_eq!(c.resolver(a, "Salsa", 0.1), ("Salsa".to_string(), FUENTE_AUDIO), "{a:?}");
        }
        assert_eq!(c.resolver("Tito Gomez", "Cumbia", f32::NAN).1, FUENTE_AUDIO);
        assert_eq!(Catalogo::vacio().resolver("Bronco", "Cumbia", 0.1).1, FUENTE_AUDIO);
    }

    #[test]
    fn artistas_genero_propone_artistas_nuevos_y_multigenero() {
        let c = cat();
        let obs = vec![
            // Nuevo y consistente: 3 canciones de alta confianza, todas Salsa
            o("Willie Colon", "Salsa", 0.95, "a1.mp3"),
            o("Willie Colon", "Salsa", 0.85, "a2.mp3"),
            o("Willie Colon", "Salsa", 0.80, "a3.mp3"), // 0.80 justo cuenta
            o("Willie Colon", "Cumbia", 0.55, "a4.mp3"), // baja confianza: no cuenta ni veta
            // Nuevo multigenero: 2 generos distintos con alta confianza
            o("Selena", "Cumbia", 0.9, "b1.mp3"),
            o("Selena", "Pop Latino", 0.88, "b2.mp3"),
            // Una sola cancion: solo se observa
            o("Grupo Raro", "Vallenato", 0.99, "c1.mp3"),
            // Baja confianza: ignorado del todo
            o("Otro", "Salsa", 0.7, "d1.mp3"),
            o("Otro", "Salsa", 0.79, "d2.mp3"),
            // Ya conocidos: ignorados
            o("Bronco", "Cumbia", 0.99, "e1.mp3"),
            o("Bronco", "Cumbia", 0.99, "e2.mp3"),
            o("Tito Gomez", "Salsa", 0.99, "f1.mp3"),
            o("Tito Gomez", "Salsa", 0.99, "f2.mp3"),
            o("Shakira", "Pop Latino", 0.99, "g1.mp3"),
            o("Shakira", "Rock ES", 0.99, "g2.mp3"),
            // Colaboracion: se agrupa por el artista principal; sin artista: se ignora
            o("Willie Colon feat. Hector Lavoe", "Salsa", 0.9, "h1.mp3"),
            o("", "Salsa", 0.99, "i1.mp3"),
        ];
        let p = c.proponer(&obs);
        let por = |a: &str| p.iter().find(|x| x.artista == a);
        assert_eq!(p.len(), 3, "{p:?}");
        let w = por("willie colon").unwrap();
        assert_eq!(w.accion, Accion::AgregarArtista("Salsa".into()));
        assert_eq!((w.n, w.generos.clone()), (4, vec![("Salsa".to_string(), 4)]));
        assert!(w.ejemplos.contains(&"a1.mp3".to_string()) && !w.ejemplos.contains(&"a4.mp3".to_string()));
        let s = por("selena").unwrap();
        assert_eq!(s.accion, Accion::AgregarMultigenero);
        assert_eq!(s.generos, vec![("Cumbia".to_string(), 1), ("Pop Latino".to_string(), 1)]);
        assert_eq!(por("grupo raro").unwrap().accion, Accion::Observado);
        assert!(por("otro").is_none() && por("bronco").is_none() && por("tito gomez").is_none() && por("shakira").is_none());
        // ordenadas por artista
        assert_eq!(p.iter().map(|x| x.artista.as_str()).collect::<Vec<_>>(), vec!["grupo raro", "selena", "willie colon"]);
        assert!(c.proponer(&[]).is_empty());
    }

    #[test]
    fn artistas_genero_aplicar_propuestas_no_toca_reglas_fijas_y_es_idempotente() {
        let mut c = cat();
        let antes_fijas = c.reglas_fijas.clone();
        let props = vec![
            Propuesta { artista: "willie colon".into(), accion: Accion::AgregarArtista("Salsa".into()), n: 3, generos: vec![], ejemplos: vec![] },
            Propuesta { artista: "selena".into(), accion: Accion::AgregarMultigenero, n: 2, generos: vec![], ejemplos: vec![] },
            Propuesta { artista: "grupo raro".into(), accion: Accion::Observado, n: 1, generos: vec![], ejemplos: vec![] },
            // un artista que ya es conocido nunca se pisa
            Propuesta { artista: "bronco".into(), accion: Accion::AgregarArtista("Cumbia".into()), n: 9, generos: vec![], ejemplos: vec![] },
            Propuesta { artista: "medardo".into(), accion: Accion::AgregarArtista("Salsa".into()), n: 9, generos: vec![], ejemplos: vec![] },
        ];
        assert_eq!(c.aplicar(&props), (1, 1));
        assert_eq!(c.artistas.get("willie colon").map(|s| s.as_str()), Some("Salsa"));
        assert_eq!(c.artistas.get("medardo").map(|s| s.as_str()), Some("Cumbia")); // intacto
        assert!(c.multigenero.contains("selena") && !c.artistas.contains_key("grupo raro"));
        assert_eq!(c.reglas_fijas, antes_fijas);
        assert_eq!(c.aplicar(&props), (0, 0)); // segunda vez: nada nuevo
        // lo agregado ya se usa
        assert_eq!(c.resolver("Willie Colon", "Cumbia", 0.3).0, "Salsa");
    }

    #[test]
    fn artistas_genero_log_tsv_legible() {
        let props = vec![
            Propuesta { artista: "willie colon".into(), accion: Accion::AgregarArtista("Salsa".into()), n: 4, generos: vec![("Salsa".into(), 4)], ejemplos: vec!["a1.mp3".into(), "a\t2.mp3".into()] },
            Propuesta { artista: "selena".into(), accion: Accion::AgregarMultigenero, n: 2, generos: vec![("Cumbia".into(), 1), ("Pop Latino".into(), 1)], ejemplos: vec!["b1.mp3".into()] },
            Propuesta { artista: "grupo raro".into(), accion: Accion::Observado, n: 1, generos: vec![("Vallenato".into(), 1)], ejemplos: vec!["c1.mp3".into()] },
        ];
        let inter = vec![Intervencion {
            archivo: "Bronco - Adoro.mp3".into(),
            artista: "bronco".into(),
            genero_audio: "Cumbia".into(),
            p_audio: 0.3266,
            genero_final: "Balada ES".into(),
            fuente: FUENTE_FIJO.into(),
        }];
        let t = log_tsv(&props, &inter);
        let l: Vec<&str> = t.lines().collect();
        assert_eq!(l[0], "tipo\tartista\tgenero\tp\tn\tdetalle\tejemplos");
        assert_eq!(l.len(), 5);
        assert!(l.iter().all(|x| x.matches('\t').count() == 6), "{t}");
        assert!(t.contains("agregar_artista\twillie colon\tSalsa\t\t4\tSalsa=4\ta1.mp3 | a 2.mp3"), "{t}");
        assert!(t.contains("agregar_multigenero\tselena\tCumbia | Pop Latino\t\t2\tCumbia=1; Pop Latino=1"), "{t}");
        assert!(t.contains("observado_pocas_canciones\tgrupo raro\tVallenato"), "{t}");
        assert!(t.contains("intervencion_artista_fijo\tbronco\tBalada ES\t0.3266\t1\taudio=Cumbia -> Balada ES\tBronco - Adoro.mp3"), "{t}");
        assert_eq!(log_tsv(&[], &[]).lines().count(), 1); // solo el encabezado
    }

    #[test]
    fn artistas_genero_artista_por_prefijo_del_nombre_sin_separador() {
        let mut c = cat();
        c.multigenero.insert("julio iglesias".into());
        c.multigenero.insert("luis".into());
        c.multigenero.insert("luis miguel".into());
        c.artistas.insert("gran combo".into(), "Salsa".into());
        // sin " - " ni tag: el artista conocido al inicio del nombre
        assert_eq!(c.artista_por_prefijo("Bronco Pastillas De Amnesia.mp3").as_deref(), Some("bronco"));
        assert_eq!(c.artista_por_prefijo("Julio Iglesias Lo Mejor De Tu Vida.mp3").as_deref(), Some("julio iglesias"));
        assert_eq!(c.artista_por_prefijo("El Gran Combo -el Aguacero.mp3").as_deref(), Some("gran combo")); // articulo y guion
        assert_eq!(c.artista_por_prefijo("Luis Miguel -la Barca.mp3").as_deref(), Some("luis miguel")); // gana el mas largo
        assert_eq!(c.artista_por_prefijo("Bronco.mp3").as_deref(), Some("bronco")); // nombre exacto
        assert_eq!(c.artista_por_prefijo("Tito Gómez Volver.mp3").as_deref(), Some("tito gomez")); // tildes
        // limite de palabra: "broncos" no es "bronco"; y una cancion cualquiera no coincide
        assert_eq!(c.artista_por_prefijo("Broncos Locos.mp3"), None);
        assert_eq!(c.artista_por_prefijo("Dame Veneno.mp3"), None);
        assert_eq!(c.artista_por_prefijo(""), None);
        // guarda de palabras comunes: una clave de UNA palabra solo vale si es regla fija o es el nombre completo
        c.artistas.insert("kiss".into(), "Rock EN".into());
        assert_eq!(c.artista_por_prefijo("Kiss Me Baby.mp3"), None);
        assert_eq!(c.artista_por_prefijo("Queen Of My Heart.mp3"), None);
        assert_eq!(c.artista_por_prefijo("Kiss.mp3").as_deref(), Some("kiss"));
        assert_eq!(c.artista_por_prefijo("Bronco Pastillas De Amnesia.mp3").as_deref(), Some("bronco")); // regla fija: una palabra basta
        assert_eq!(Catalogo::vacio().artista_por_prefijo("Bronco Adoro.mp3"), None);
        // y el resultado se resuelve como cualquier artista
        let k = c.artista_por_prefijo("Bronco Pastillas De Amnesia.mp3").unwrap();
        assert_eq!(c.resolver(&k, "Vallenato", 0.37), ("Balada ES".to_string(), FUENTE_FIJO));
    }
}
