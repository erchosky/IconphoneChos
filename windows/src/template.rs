//! IconphoneChos — Copyright © 2026. Todos los derechos reservados.
//! Plantillas para pasar un orden a otra persona. Solo llevan apps y carpetas: ni widgets ni enlaces
//! web, que pueden contener datos privados. Mismo formato que `mac/Sources/IconosCore/Template.swift`.

use std::collections::BTreeSet;

use crate::layout::{self, fields, kind, Kind, Screens};
use crate::plist::{self, dict, Dict, Value};
use crate::shelf::Saved;
use crate::{err, Result};

/// No cambiar sin cambiarlo también en Mac: es lo que hace que una abra los archivos de la otra.
const FORMAT: &str = "iconos-plantilla";
const MAX_BYTES: usize = 2_000_000;
const MAX_ITEMS: usize = 3000;
const MAX_TEXT: usize = 200;
const WRONG: &str = "Ese archivo no es una plantilla de IconphoneChos válida.";

pub fn encode(screens: &Screens, name: &str) -> Vec<u8> {
    fn item(raw: &Value) -> Option<Value> {
        let d = fields(raw);
        match kind(raw) {
            Kind::App => {
                let id = layout::bundle_of(raw)?;
                Some(dict([("app", id.into()), ("name", d.str("displayName").unwrap_or(id).into())]))
            }
            Kind::Folder => {
                let pages = lists(d.array("iconLists"));
                let name = d.str("displayName").unwrap_or("Carpeta");
                (!pages.is_empty()).then(|| dict([("folder", name.into()), ("pages", Value::Array(pages))]))
            }
            _ => None,
        }
    }
    fn lists(pages: &[Value]) -> Vec<Value> {
        pages
            .iter()
            .map(|page| page.as_array().unwrap_or(&[]).iter().filter_map(item).collect::<Vec<_>>())
            .filter(|page| !page.is_empty())
            .map(Value::Array)
            .collect()
    }
    let pages: Vec<Value> = screens.pages.iter().cloned().map(Value::Array).collect();
    plist::encode(&dict([
        ("format", FORMAT.into()),
        ("version", Value::Int(1)),
        ("name", name.into()),
        ("dock", Value::Array(screens.dock.iter().filter_map(item).collect())),
        ("pages", Value::Array(lists(&pages))),
    ]))
}

struct Reader {
    count: usize,
}

impl Reader {
    fn text(&self, d: &Dict, key: &str) -> Result<Value> {
        match d.str(key) {
            Some(text) if !text.is_empty() && text.chars().count() <= MAX_TEXT => Ok(text.into()),
            _ => err(WRONG),
        }
    }

    fn list(&mut self, value: Option<&Value>, in_folder: bool) -> Result<Vec<Value>> {
        let items = value.and_then(Value::as_array).ok_or(WRONG)?;
        items.iter().map(|raw| self.item(raw, in_folder)).collect()
    }

    fn pages(&mut self, d: &Dict, in_folder: bool) -> Result<Vec<Vec<Value>>> {
        let pages = d.get("pages").and_then(Value::as_array).ok_or(WRONG)?;
        pages.iter().map(|page| self.list(Some(page), in_folder)).collect()
    }

    fn item(&mut self, raw: &Value, in_folder: bool) -> Result<Value> {
        self.count += 1;
        let d = raw.as_dict().ok_or(WRONG)?;
        if self.count > MAX_ITEMS || (in_folder && d.get("app").is_none()) {
            return err(WRONG);
        }
        if d.get("app").is_some() {
            let id = self.text(d, "app")?;
            return Ok(dict([
                ("bundleIdentifier", id.clone()),
                ("displayIdentifier", id),
                ("displayName", self.text(d, "name")?),
            ]));
        }
        Ok(dict([
            ("listType", "folder".into()),
            ("displayName", self.text(d, "folder")?),
            ("iconLists", Value::Array(self.pages(d, true)?.into_iter().map(Value::Array).collect())),
        ]))
    }
}

/// El archivo viene de fuera: se comprueba todo y solo se usan nombres e identificadores.
pub fn decode(data: &[u8]) -> Result<Saved> {
    if data.len() > MAX_BYTES {
        return err("Ese archivo es demasiado grande para ser una plantilla.");
    }
    let content = plist::decode(data).map_err(|_| WRONG)?;
    let d = content.as_dict().ok_or(WRONG)?;
    if d.str("format") != Some(FORMAT) || d.get("version").and_then(Value::as_int) != Some(1) {
        return err(WRONG);
    }
    let mut reader = Reader { count: 0 };
    let screens = Screens { dock: reader.list(d.get("dock"), false)?, pages: reader.pages(d, false)? };
    let name: String = d.str("name").unwrap_or("").chars().take(MAX_TEXT).collect();
    Ok(Saved {
        id: String::new(),
        name: if name.is_empty() { "Plantilla".into() } else { name },
        date: 0.0,
        screens,
        library: BTreeSet::new(),
        device: String::new(),
    })
}
