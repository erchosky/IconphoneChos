//! IconphoneChos — Copyright © 2026. Todos los derechos reservados.
//! Pantallas guardadas con nombre («Trabajo», «Vacaciones») y cómo volver a ellas.
//! Es la misma lógica y el mismo archivo que `mac/Sources/IconosCore/SavedLayout.swift`.

use std::collections::{BTreeMap, BTreeSet};
use std::path::PathBuf;

use crate::json::{object, Json};
use crate::layout::{self, cells, fields, item_id, kind, Kind, Metrics, Originals, Screens};
use crate::plist::{self, dict, Value};
use crate::{err, Result};

pub struct Saved {
    pub id: String,
    pub name: String,
    /// Segundos desde 2001, como en los plist de Apple.
    pub date: f64,
    pub screens: Screens,
    /// Apps que al guardar estaban solo en la Biblioteca. Las que no salgan ni aquí ni en pantalla
    /// se instalaron después.
    pub library: BTreeSet<String>,
    /// El aparato del que salió; sirve para reconocerla desde otro.
    pub device: String,
}

/// Los archivos de un aparato. Contienen la lista de apps de una persona: no salen de este ordenador.
pub struct Shelf {
    folder: PathBuf,
}

/// Lo que no ha podido quedar igual que cuando se guardó.
#[derive(Debug, Default, PartialEq)]
pub struct Notes {
    pub missing: usize,
    pub widgets: usize,
    pub extra: usize,
}

/// Un identificador de aparato convertido en nombre de archivo, igual que en Mac.
pub(crate) fn safe(serial: &str) -> String {
    serial.chars().map(|c| if c.is_ascii_alphanumeric() || c == '-' { c } else { '_' }).collect()
}

impl Shelf {
    pub fn new(root: &std::path::Path, serial: &str) -> Shelf {
        Shelf { folder: root.join("layouts").join(safe(serial)) }
    }

    /// Las guardadas desde **otros** aparatos, para pasar su orden a este. Primero las más recientes.
    pub fn elsewhere(root: &std::path::Path, serial: &str) -> Vec<Saved> {
        let own = safe(serial);
        let mut found: Vec<Saved> = std::fs::read_dir(root.join("layouts"))
            .into_iter()
            .flatten()
            .flatten()
            .filter(|entry| entry.file_name() != own.as_str())
            .flat_map(|entry| Shelf { folder: entry.path() }.all())
            .collect();
        found.sort_by(|a, b| b.date.total_cmp(&a.date));
        found
    }

    /// Por nombre. Un archivo estropeado se salta, no impide ver los demás.
    pub fn all(&self) -> Vec<Saved> {
        let mut found: Vec<Saved> = std::fs::read_dir(&self.folder)
            .into_iter()
            .flatten()
            .flatten()
            .filter_map(|entry| {
                let id = entry.file_name().into_string().ok()?.strip_suffix(".plist")?.to_string();
                let content = plist::decode(&std::fs::read(entry.path()).ok()?).ok()?;
                let d = content.as_dict()?;
                Some(Saved {
                    id,
                    name: d.str("name")?.to_string(),
                    date: if let Some(Value::Date(when)) = d.get("date") { *when } else { 0.0 },
                    screens: layout::split(d.get("state")?).ok()?,
                    library: d.array("library").iter().filter_map(Value::as_str).map(str::to_string).collect(),
                    device: d.str("device").unwrap_or("").to_string(),
                })
            })
            .collect();
        found.sort_by_key(|s| s.name.to_lowercase());
        found
    }

    /// Solo encuentra lo que hay en la lista: una ruta no vale como identificador.
    pub fn find(&self, id: &str) -> Result<Saved> {
        self.all().into_iter().find(|s| s.id == id).ok_or_else(|| "Esa pantalla guardada ya no existe".into())
    }

    pub fn save(&self, saved: &Saved) -> Result<()> {
        let content = plist::encode(&dict([
            ("name", saved.name.as_str().into()),
            ("date", Value::Date(saved.date)),
            ("state", saved.screens.state()),
            ("library", Value::Array(saved.library.iter().map(|b| b.as_str().into()).collect())),
            ("device", saved.device.as_str().into()),
        ]));
        let file = self.folder.join(format!("{}.plist", saved.id));
        let part = file.with_extension("part");
        std::fs::create_dir_all(&self.folder)
            .and_then(|()| std::fs::write(&part, content))
            .and_then(|()| std::fs::rename(&part, &file))
            .map_err(|e| format!("No se pudo guardar la pantalla: {e}"))
    }

    pub fn delete(&self, id: &str) -> Result<()> {
        let known = self.find(id)?.id;
        std::fs::remove_file(self.folder.join(format!("{known}.plist")))
            .map_err(|e| format!("No se pudo eliminar la pantalla guardada: {e}"))
    }
}

/// Las apps del editor que están solo en la Biblioteca, por su identificador de iOS.
pub fn library_of(model: &Json, originals: &Originals) -> BTreeSet<String> {
    model
        .get("library")
        .map(Json::list)
        .unwrap_or(&[])
        .iter()
        .filter_map(|key| item_id(originals.get(key.str()?)?).ok().map(str::to_string))
        .collect()
}

/// Nombres de las apps que salían en ella y que este aparato no tiene.
pub fn absent(saved: &Saved, originals: &Originals) -> Vec<String> {
    let have: BTreeSet<&str> =
        originals.values().filter(|i| kind(i) == Kind::App).filter_map(|i| layout::bundle_of(i)).collect();
    let mut missing = BTreeMap::new();
    for item in saved.screens.dock.iter().chain(saved.screens.pages.iter().flatten()) {
        let apps: Vec<&Value> = if kind(item) == Kind::Folder { inside(item).collect() } else { vec![item] };
        for app in apps.into_iter().filter(|i| kind(i) == Kind::App) {
            if let Some(id) = layout::bundle_of(app).filter(|id| !have.contains(id)) {
                missing.insert(id, fields(app).str("displayName").unwrap_or(id).to_string());
            }
        }
    }
    let mut names: Vec<String> = missing.into_values().collect();
    names.sort_by_key(|n| n.to_lowercase());
    names
}

struct Adopter<'a> {
    originals: &'a Originals,
    metrics: &'a Metrics,
    free: BTreeMap<(Kind, String), Vec<&'a str>>,
    folders: Vec<&'a str>,
    notes: Notes,
}

/// Con qué se empareja un icono. Los segundos iconos y las webs tienen un identificador distinto en
/// cada aparato, así que valen por su app o por su dirección.
fn token(item: &Value) -> (Kind, String) {
    let d = fields(item);
    let name = match (kind(item), d.str("bundleIdentifier"), d.get("webClipURL")) {
        (Kind::Extra, Some(bundle), _) => bundle.to_string(),
        (Kind::Webclip, _, Some(url)) => url.as_str().map_or_else(|| format!("{url:?}"), str::to_string),
        _ => item_id(item).unwrap_or("").to_string(),
    };
    (kind(item), name)
}

fn inside(folder: &Value) -> impl Iterator<Item = &Value> {
    fields(folder).array("iconLists").iter().flat_map(|page| page.as_array().unwrap_or(&[]))
}

impl Adopter<'_> {
    fn take(&mut self, item: &Value) -> Option<Json> {
        if let Some(keys) = self.free.get_mut(&token(item)).filter(|keys| !keys.is_empty()) {
            // Si hay varios que valen (dos segundos iconos de una app), mejor el mismo que se guardó
            let same = keys.iter().rposition(|k| item_id(&self.originals[*k]) == item_id(item));
            return Some(keys.remove(same.unwrap_or(keys.len() - 1)).into());
        }
        if kind(item) == Kind::Widget {
            self.notes.widgets += 1;
        } else {
            self.notes.missing += 1;
        }
        None
    }

    fn entry(&mut self, item: &Value) -> Option<Json> {
        if kind(item) != Kind::Folder {
            return self.take(item);
        }
        let mut pages: Vec<Vec<Json>> = fields(item)
            .array("iconLists")
            .iter()
            .map(|page| page.as_array().unwrap_or(&[]).iter().filter_map(|i| self.take(i)).collect())
            .filter(|page: &Vec<Json>| !page.is_empty())
            .collect();
        if pages.is_empty() {
            return None;
        }
        // En este aparato las carpetas pueden ser más pequeñas
        let capacity = self.metrics.folder_columns * self.metrics.folder_rows;
        if pages.iter().any(|page| page.len() > capacity) {
            pages = pages.concat().chunks(capacity).map(<[Json]>::to_vec).collect();
        }
        let pages = pages.into_iter().map(Json::Array).collect();
        let name = fields(item).str("displayName").unwrap_or("Carpeta");
        // Reutilizar la carpeta de iOS conserva los datos que no entendemos
        let wanted: BTreeSet<_> = inside(item).map(token).collect();
        let shared = |key: &str| inside(&self.originals[key]).filter(|i| wanted.contains(&token(i))).count();
        let best = (0..self.folders.len())
            .filter(|i| fields(&self.originals[self.folders[*i]]).str("displayName") == Some(name))
            .max_by_key(|i| (shared(self.folders[*i]), std::cmp::Reverse(*i)));
        let key = best.map_or(Json::Null, |i| self.folders.remove(i).into());
        Some(object([("folder", key), ("name", name.into()), ("pages", Json::Array(pages))]))
    }
}

/// Coloca lo que hay **ahora** en el aparato (`now`, el modelo recién leído) como estaba en `saved`, venga
/// de este aparato o de otro con otra rejilla. Nunca pierde nada: lo que no salía al guardar se añade al
/// final, los widgets propios se quedan en su página y los datos de cada icono son los actuales.
pub fn adopt(saved: &Saved, now: &Json, originals: &Originals, metrics: &Metrics) -> Result<(Json, Notes)> {
    let mut keys: Vec<&str> = originals.keys().map(String::as_str).collect();
    keys.sort_unstable();
    let (folders, items): (Vec<&str>, Vec<&str>) =
        keys.into_iter().partition(|k| kind(&originals[*k]) == Kind::Folder);
    let mut free: BTreeMap<_, Vec<&str>> = BTreeMap::new();
    for key in items {
        free.entry(token(&originals[key])).or_default().push(key);
    }
    let mut a = Adopter { originals, metrics, free, folders, notes: Notes::default() };

    let mut dock: Vec<Json> = saved.screens.dock.iter().filter_map(|i| a.entry(i)).collect();
    let mut pages: Vec<Vec<Json>> = saved
        .screens
        .pages
        .iter()
        .map(|page| page.iter().filter_map(|i| a.entry(i)).collect::<Vec<_>>())
        .filter(|page| !page.is_empty())
        .collect();

    // Un Dock más pequeño: lo que sobra pasa al principio de la primera página
    if dock.len() > metrics.dock {
        let extra = dock.split_off(metrics.dock);
        if pages.is_empty() {
            pages.push(Vec::new());
        }
        pages[0].splice(0..0, extra);
    }
    // Los widgets de este aparato que no salían en la guardada no se mueven de página
    for (index, page) in now.get("pages").map(Json::list).unwrap_or(&[]).iter().enumerate() {
        let mut widgets = Vec::new();
        for key in page.list().iter().filter_map(Json::str) {
            let Some(item) = originals.get(key).filter(|i| kind(i) == Kind::Widget) else { continue };
            let Some(keys) = a.free.get_mut(&token(item)) else { continue };
            if let Some(at) = keys.iter().position(|k| *k == key) {
                keys.remove(at);
                widgets.push(Json::from(key));
            }
        }
        if widgets.is_empty() {
            continue;
        }
        match pages.get_mut(index) {
            Some(page) => drop(page.splice(0..0, widgets)),
            None => pages.push(widgets),
        }
    }

    let mut rest: Vec<&str> = std::mem::take(&mut a.free).into_values().flatten().collect();
    rest.sort_by_key(|k| fields(&originals[*k]).str("displayName").unwrap_or("").to_lowercase());
    let (library, late): (Vec<&str>, Vec<&str>) = rest.into_iter().partition(|key| {
        let item = &originals[*key];
        key.starts_with("lib:")
            || kind(item) == Kind::App && item_id(item).is_ok_and(|id| saved.library.contains(id))
    });
    a.notes.extra = late.len();

    let room = metrics.columns * metrics.rows;
    let size = |key: &str| originals.get(key).map_or(1, |i| cells(i).0 * cells(i).1);
    // una carpeta no es una clave: ocupa un hueco
    let used = |page: &[Json]| page.iter().map(|e| e.str().map_or(1, size)).sum::<usize>();
    // Lo que no cabe pasa a la página siguiente, como hace iOS
    let mut i = 0;
    while i < pages.len() {
        let mut extra = Vec::new();
        while pages[i].len() > 1 {
            match layout::spill(&pages[i], originals, metrics) {
                Some(at) if at > 0 => extra.push(pages[i].remove(at)),
                _ => break,
            }
        }
        if !extra.is_empty() {
            if i + 1 == pages.len() {
                pages.push(Vec::new());
            }
            pages[i + 1].splice(0..0, extra);
        }
        i += 1;
    }
    for key in late {
        if pages.last().map_or(room, |p| used(p)) + size(key) > room {
            pages.push(Vec::new());
        }
        if let Some(page) = pages.last_mut() {
            page.push(key.into());
        }
    }
    let model = object([
        ("dock", Json::Array(dock)),
        ("pages", Json::Array(pages.into_iter().map(Json::Array).collect())),
        ("library", Json::Array(library.into_iter().map(Json::from).collect())),
    ]);
    layout::build(&model, originals, metrics)?; // si algo no cuadra, se sabe ahora y no al aplicar
    Ok((model, a.notes))
}

/// La primera página, para dibujarla en miniatura.
pub fn thumb(screens: &Screens) -> Json {
    let first = screens.pages.first().map(Vec::as_slice).unwrap_or(&[]);
    Json::Array(
        first
            .iter()
            .map(|item| {
                let (w, h) = cells(item);
                let bundle = layout::bundle_of(item).map_or(Json::Null, Json::from);
                object([("bundle", bundle), ("w", (w as i64).into()), ("h", (h as i64).into())])
            })
            .collect(),
    )
}

pub fn check_name(name: &str) -> Result<&str> {
    let clean = name.trim();
    if clean.is_empty() {
        return err("Ponle un nombre");
    }
    Ok(clean)
}
