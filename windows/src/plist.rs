//! IconphoneChos — Copyright © 2026. Todos los derechos reservados.
//! Listas de propiedades de Apple: lee XML y binario, escribe XML.

use std::fmt::Write;

use crate::{err, Result};

const MAX_DEPTH: usize = 64;
/// Segundos entre 1970 y 2001, que es desde donde Apple cuenta las fechas.
const APPLE_EPOCH: f64 = 978_307_200.0;

#[derive(Clone, Debug, PartialEq)]
pub enum Value {
    Bool(bool),
    Int(i128),
    Real(f64),
    String(String),
    Data(Vec<u8>),
    /// Segundos desde 2001.
    Date(f64),
    Array(Vec<Value>),
    Dict(Dict),
}

/// Diccionario que conserva el orden en que llegó.
#[derive(Clone, Debug, Default, PartialEq)]
pub struct Dict(pub Vec<(String, Value)>);

impl Dict {
    pub fn get(&self, key: &str) -> Option<&Value> {
        self.0.iter().find(|(k, _)| k == key).map(|(_, v)| v)
    }
    pub fn set(&mut self, key: &str, value: Value) {
        match self.0.iter_mut().find(|(k, _)| k == key) {
            Some(slot) => slot.1 = value,
            None => self.0.push((key.to_string(), value)),
        }
    }
    pub fn remove(&mut self, key: &str) {
        self.0.retain(|(k, _)| k != key);
    }
    pub fn str(&self, key: &str) -> Option<&str> {
        self.get(key).and_then(Value::as_str)
    }
    pub fn array(&self, key: &str) -> &[Value] {
        self.get(key).and_then(Value::as_array).unwrap_or(&[])
    }
}

/// Atajo para escribir mensajes: `dict([("Request", "GetValue".into())])`.
pub fn dict<const N: usize>(pairs: [(&str, Value); N]) -> Value {
    Value::Dict(Dict(pairs.into_iter().map(|(k, v)| (k.to_string(), v)).collect()))
}

impl From<&str> for Value {
    fn from(text: &str) -> Value {
        Value::String(text.to_string())
    }
}
impl From<String> for Value {
    fn from(text: String) -> Value {
        Value::String(text)
    }
}
impl From<bool> for Value {
    fn from(flag: bool) -> Value {
        Value::Bool(flag)
    }
}

impl Value {
    pub fn as_str(&self) -> Option<&str> {
        match self {
            Value::String(s) => Some(s),
            _ => None,
        }
    }
    pub fn as_dict(&self) -> Option<&Dict> {
        match self {
            Value::Dict(d) => Some(d),
            _ => None,
        }
    }
    pub fn as_array(&self) -> Option<&[Value]> {
        match self {
            Value::Array(a) => Some(a),
            _ => None,
        }
    }
    pub fn as_int(&self) -> Option<i64> {
        match self {
            Value::Int(n) => i64::try_from(*n).ok(),
            Value::Real(n) => Some(*n as i64),
            _ => None,
        }
    }
    pub fn as_data(&self) -> Option<&[u8]> {
        match self {
            Value::Data(d) => Some(d),
            _ => None,
        }
    }
}

pub fn decode(bytes: &[u8]) -> Result<Value> {
    if bytes.starts_with(b"bplist00") {
        binary(bytes)
    } else {
        let text = std::str::from_utf8(bytes).map_err(|_| "Lista de propiedades ilegible")?;
        Xml { text, at: 0 }.document()
    }
}

// ---------------------------------------------------------------- binario

struct Binary<'a> {
    bytes: &'a [u8],
    offsets: Vec<usize>,
    ref_size: usize,
    /// Tope de objetos: evita que un archivo malicioso se expanda sin fin.
    budget: usize,
}

fn be(bytes: &[u8]) -> u128 {
    bytes.iter().fold(0, |n, &b| n << 8 | u128::from(b))
}

fn slice(bytes: &[u8], at: usize, len: usize) -> Result<&[u8]> {
    at.checked_add(len)
        .and_then(|end| bytes.get(at..end))
        .ok_or_else(|| "Lista binaria cortada".into())
}

fn binary(bytes: &[u8]) -> Result<Value> {
    if bytes.len() < 40 {
        return err("Lista binaria cortada");
    }
    let trailer = &bytes[bytes.len() - 32..];
    let (offset_size, ref_size) = (trailer[6] as usize, trailer[7] as usize);
    let count = be(&trailer[8..16]) as usize;
    let top = be(&trailer[16..24]) as usize;
    let table = be(&trailer[24..32]) as usize;
    if !(1..=8).contains(&offset_size) || !(1..=8).contains(&ref_size) || count > bytes.len() {
        return err("Lista binaria no válida");
    }
    let offsets = slice(bytes, table, count * offset_size)?
        .chunks(offset_size)
        .map(|c| be(c) as usize)
        .collect();
    Binary { bytes, offsets, ref_size, budget: 2_000_000 }.object(top, 0)
}

impl Binary<'_> {
    fn count(&self, at: &mut usize, low: u8) -> Result<usize> {
        if low != 0x0F {
            return Ok(low as usize);
        }
        let marker = slice(self.bytes, *at, 1)?[0];
        let size = 1usize << (marker & 0x0F).min(3);
        let n = be(slice(self.bytes, *at + 1, size)?) as usize;
        *at += 1 + size;
        if n > self.bytes.len() {
            return err("Lista binaria no válida");
        }
        Ok(n)
    }

    fn refs(&self, at: usize, n: usize) -> Result<Vec<usize>> {
        Ok(slice(self.bytes, at, n * self.ref_size)?
            .chunks(self.ref_size)
            .map(|c| be(c) as usize)
            .collect())
    }

    fn object(&mut self, index: usize, depth: usize) -> Result<Value> {
        if depth > MAX_DEPTH || self.budget == 0 {
            return err("Lista binaria demasiado compleja");
        }
        self.budget -= 1;
        let mut at = *self.offsets.get(index).ok_or("Lista binaria no válida")?;
        let marker = slice(self.bytes, at, 1)?[0];
        let (high, low) = (marker >> 4, marker & 0x0F);
        at += 1;
        Ok(match high {
            0x0 => Value::Bool(low == 0x9),
            0x1 => {
                let size = 1usize << low.min(4);
                let n = be(slice(self.bytes, at, size)?);
                // los de 8 bytes llevan signo; los más cortos, no
                Value::Int(if size == 8 { i128::from(n as u64 as i64) } else { n as i128 })
            }
            0x2 => {
                let size = 1usize << low.min(3);
                let raw = be(slice(self.bytes, at, size)?);
                Value::Real(if size == 4 {
                    f64::from(f32::from_bits(raw as u32))
                } else {
                    f64::from_bits(raw as u64)
                })
            }
            0x3 => Value::Date(f64::from_bits(be(slice(self.bytes, at, 8)?) as u64)),
            0x4 => {
                let n = self.count(&mut at, low)?;
                Value::Data(slice(self.bytes, at, n)?.to_vec())
            }
            0x5 => {
                let n = self.count(&mut at, low)?;
                Value::String(String::from_utf8_lossy(slice(self.bytes, at, n)?).into_owned())
            }
            0x6 => {
                let n = self.count(&mut at, low)?;
                let units: Vec<u16> =
                    slice(self.bytes, at, n * 2)?.chunks(2).map(|c| be(c) as u16).collect();
                Value::String(String::from_utf16_lossy(&units))
            }
            0x8 => Value::Int(be(slice(self.bytes, at, low as usize + 1)?) as i128),
            0xA => {
                let n = self.count(&mut at, low)?;
                let refs = self.refs(at, n)?;
                Value::Array(
                    refs.into_iter().map(|r| self.object(r, depth + 1)).collect::<Result<_>>()?,
                )
            }
            0xD => {
                let n = self.count(&mut at, low)?;
                let keys = self.refs(at, n)?;
                let values = self.refs(at + n * self.ref_size, n)?;
                let mut pairs = Vec::with_capacity(n);
                for (k, v) in keys.into_iter().zip(values) {
                    let Value::String(key) = self.object(k, depth + 1)? else {
                        return err("Clave no válida en la lista");
                    };
                    pairs.push((key, self.object(v, depth + 1)?));
                }
                Value::Dict(Dict(pairs))
            }
            _ => return err("Tipo desconocido en la lista"),
        })
    }
}

// ---------------------------------------------------------------- XML

struct Xml<'a> {
    text: &'a str,
    at: usize,
}

enum Tag<'a> {
    Open(&'a str),
    Close(&'a str),
    Empty(&'a str),
}

impl<'a> Xml<'a> {
    fn tag(&mut self) -> Result<Tag<'a>> {
        loop {
            let rest = &self.text[self.at..];
            let start = rest.find('<').ok_or("XML cortado")?;
            let rest = &rest[start..];
            if let Some(comment) = rest.strip_prefix("<!--") {
                self.at += start + 4 + comment.find("-->").ok_or("XML cortado")? + 3;
                continue;
            }
            let end = rest.find('>').ok_or("XML cortado")?;
            self.at += start + end + 1;
            let inside = &rest[1..end];
            if inside.starts_with('?') || inside.starts_with('!') {
                continue;
            }
            if let Some(name) = inside.strip_prefix('/') {
                return Ok(Tag::Close(name.trim()));
            }
            let empty = inside.ends_with('/');
            let name = inside.trim_end_matches('/').split_whitespace().next().unwrap_or("");
            return Ok(if empty { Tag::Empty(name) } else { Tag::Open(name) });
        }
    }

    /// Texto hasta la etiqueta de cierre `name`, con las entidades traducidas.
    fn content(&mut self, name: &str) -> Result<String> {
        let mut out = String::new();
        loop {
            let rest = &self.text[self.at..];
            let next = rest.find('<').ok_or("XML cortado")?;
            unescape(&rest[..next], &mut out)?;
            self.at += next;
            if let Some(cdata) = self.text[self.at..].strip_prefix("<![CDATA[") {
                let end = cdata.find("]]>").ok_or("XML cortado")?;
                out.push_str(&cdata[..end]);
                self.at += 9 + end + 3;
                continue;
            }
            return match self.tag()? {
                Tag::Close(n) if n == name => Ok(out),
                _ => err("XML no válido"),
            };
        }
    }

    fn document(mut self) -> Result<Value> {
        match self.tag()? {
            Tag::Open("plist") => {}
            _ => return err("No es una lista de propiedades"),
        }
        let first = self.tag()?;
        self.value(first, 0)
    }

    fn value(&mut self, tag: Tag<'a>, depth: usize) -> Result<Value> {
        if depth > MAX_DEPTH {
            return err("XML demasiado anidado");
        }
        Ok(match tag {
            Tag::Empty("true") => Value::Bool(true),
            Tag::Empty("false") => Value::Bool(false),
            Tag::Empty("dict") => Value::Dict(Dict::default()),
            Tag::Empty("array") => Value::Array(Vec::new()),
            Tag::Empty("string") => Value::String(String::new()),
            Tag::Empty("data") => Value::Data(Vec::new()),
            Tag::Open("string") => Value::String(self.content("string")?),
            Tag::Open("integer") => Value::Int(
                self.content("integer")?.trim().parse().map_err(|_| "Número no válido")?,
            ),
            Tag::Open("real") => {
                Value::Real(self.content("real")?.trim().parse().map_err(|_| "Número no válido")?)
            }
            Tag::Open("data") => Value::Data(base64_decode(&self.content("data")?)?),
            Tag::Open("date") => Value::Date(parse_date(self.content("date")?.trim())?),
            Tag::Open("array") => {
                let mut items = Vec::new();
                loop {
                    match self.tag()? {
                        Tag::Close("array") => break,
                        tag => items.push(self.value(tag, depth + 1)?),
                    }
                }
                Value::Array(items)
            }
            Tag::Open("dict") => {
                let mut pairs = Vec::new();
                loop {
                    let key = match self.tag()? {
                        Tag::Close("dict") => break,
                        Tag::Open("key") => self.content("key")?,
                        Tag::Empty("key") => String::new(),
                        _ => return err("Falta una clave en el diccionario"),
                    };
                    let tag = self.tag()?;
                    pairs.push((key, self.value(tag, depth + 1)?));
                }
                Value::Dict(Dict(pairs))
            }
            _ => return err("Etiqueta desconocida en el XML"),
        })
    }
}

fn unescape(mut text: &str, out: &mut String) -> Result<()> {
    while let Some(amp) = text.find('&') {
        out.push_str(&text[..amp]);
        let end = text[amp..].find(';').ok_or("Entidad XML cortada")? + amp;
        let name = &text[amp + 1..end];
        out.push(match name {
            "amp" => '&',
            "lt" => '<',
            "gt" => '>',
            "quot" => '"',
            "apos" => '\'',
            _ => {
                let code = if let Some(hex) = name.strip_prefix("#x") {
                    u32::from_str_radix(hex, 16).ok()
                } else {
                    name.strip_prefix('#').and_then(|n| n.parse().ok())
                };
                code.and_then(char::from_u32).ok_or("Entidad XML desconocida")?
            }
        });
        text = &text[end + 1..];
    }
    out.push_str(text);
    Ok(())
}

pub fn encode(value: &Value) -> Vec<u8> {
    let mut out = String::from(
        "<?xml version=\"1.0\" encoding=\"UTF-8\"?>\n\
         <!DOCTYPE plist PUBLIC \"-//Apple//DTD PLIST 1.0//EN\" \
         \"http://www.apple.com/DTDs/PropertyList-1.0.dtd\">\n<plist version=\"1.0\">\n",
    );
    write_value(value, &mut out);
    out.push_str("\n</plist>\n");
    out.into_bytes()
}

fn escape(text: &str, out: &mut String) {
    for c in text.chars() {
        match c {
            '&' => out.push_str("&amp;"),
            '<' => out.push_str("&lt;"),
            '>' => out.push_str("&gt;"),
            '\r' => out.push_str("&#13;"),
            c => out.push(c),
        }
    }
}

fn write_value(value: &Value, out: &mut String) {
    match value {
        Value::Bool(true) => out.push_str("<true/>"),
        Value::Bool(false) => out.push_str("<false/>"),
        Value::Int(n) => {
            let _ = write!(out, "<integer>{n}</integer>");
        }
        Value::Real(n) => {
            let _ = write!(out, "<real>{n}</real>");
        }
        Value::String(s) => {
            out.push_str("<string>");
            escape(s, out);
            out.push_str("</string>");
        }
        Value::Data(d) => {
            let _ = write!(out, "<data>{}</data>", base64_encode(d));
        }
        Value::Date(d) => {
            let _ = write!(out, "<date>{}</date>", format_date(*d));
        }
        Value::Array(items) => {
            out.push_str("<array>");
            items.iter().for_each(|item| write_value(item, out));
            out.push_str("</array>");
        }
        Value::Dict(d) => {
            out.push_str("<dict>");
            for (key, item) in &d.0 {
                out.push_str("<key>");
                escape(key, out);
                out.push_str("</key>");
                write_value(item, out);
            }
            out.push_str("</dict>");
        }
    }
}

// ---------------------------------------------------------------- base64 y fechas

const ALPHABET: &[u8; 64] = b"ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789+/";

pub fn base64_encode(data: &[u8]) -> String {
    let mut out = String::with_capacity(data.len().div_ceil(3) * 4);
    for chunk in data.chunks(3) {
        let n = chunk.iter().enumerate().fold(0u32, |n, (i, &b)| n | u32::from(b) << (16 - 8 * i));
        for i in 0..4 {
            out.push(if i <= chunk.len() {
                ALPHABET[(n >> (18 - 6 * i) & 63) as usize] as char
            } else {
                '='
            });
        }
    }
    out
}

pub fn base64_decode(text: &str) -> Result<Vec<u8>> {
    let mut out = Vec::with_capacity(text.len() / 4 * 3);
    let (mut bits, mut n) = (0u32, 0u32);
    for c in text.bytes() {
        if c == b'=' || c.is_ascii_whitespace() {
            continue;
        }
        let v = ALPHABET.iter().position(|&a| a == c).ok_or("Base64 no válido")?;
        n = n << 6 | v as u32;
        bits += 6;
        if bits >= 8 {
            bits -= 8;
            out.push((n >> bits) as u8);
        }
    }
    Ok(out)
}

/// Días desde 1970 a partir de una fecha del calendario, y al revés (algoritmo de H. Hinnant).
fn days_from_civil(year: i64, month: i64, day: i64) -> i64 {
    let y = if month <= 2 { year - 1 } else { year };
    let era = y.div_euclid(400);
    let yoe = y - era * 400;
    let doy = (153 * (month + if month > 2 { -3 } else { 9 }) + 2) / 5 + day - 1;
    era * 146_097 + yoe * 365 + yoe / 4 - yoe / 100 + doy - 719_468
}

pub fn civil_from_days(days: i64) -> (i64, i64, i64) {
    let z = days + 719_468;
    let era = z.div_euclid(146_097);
    let doe = z - era * 146_097;
    let yoe = (doe - doe / 1460 + doe / 36524 - doe / 146_096) / 365;
    let doy = doe - (365 * yoe + yoe / 4 - yoe / 100);
    let mp = (5 * doy + 2) / 153;
    let day = doy - (153 * mp + 2) / 5 + 1;
    let month = if mp < 10 { mp + 3 } else { mp - 9 };
    (if month <= 2 { yoe + era * 400 + 1 } else { yoe + era * 400 }, month, day)
}

fn format_date(since_2001: f64) -> String {
    let seconds = (since_2001 + APPLE_EPOCH).floor() as i64;
    let (y, m, d) = civil_from_days(seconds.div_euclid(86_400));
    let s = seconds.rem_euclid(86_400);
    format!("{y:04}-{m:02}-{d:02}T{:02}:{:02}:{:02}Z", s / 3600, s / 60 % 60, s % 60)
}

fn parse_date(text: &str) -> Result<f64> {
    let parts: Vec<i64> =
        text.split(['-', 'T', ':', 'Z']).filter(|p| !p.is_empty()).filter_map(|p| p.parse().ok()).collect();
    let [y, mo, d, h, mi, s] = parts[..] else { return err("Fecha no válida") };
    Ok((days_from_civil(y, mo, d) * 86_400 + h * 3600 + mi * 60 + s) as f64 - APPLE_EPOCH)
}
