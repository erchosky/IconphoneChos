//! IconphoneChos — Copyright © 2026. Todos los derechos reservados.
//! Lógica pura sobre la disposición de iconos (sin hablar con ningún aparato).
//!
//! Regla principal: **nunca reconstruimos un elemento de cero**. Cada icono, widget, enlace web
//! o carpeta se guarda tal cual lo entrega iOS y solo cambia de sitio.
//! Es la misma lógica que `mac/Sources/IconosCore/Layout.swift`.

use std::collections::{BTreeMap, BTreeSet, HashMap, HashSet};

use crate::json::{object, Json};
use crate::plist::{Dict, Value};
use crate::{err, Result};

const SAFARI: &str = "com.apple.mobilesafari";

#[derive(Clone, Debug)]
pub struct AppInfo {
    pub name: String,
    pub hidden: bool,
    /// Instalada por la persona: las del sistema no se pueden desinstalar desde aquí.
    pub removable: bool,
}

pub type Installed = BTreeMap<String, AppInfo>;
pub type Originals = HashMap<String, Value>;

/// Dock y páginas, tal como los da iOS.
#[derive(Clone, Debug, PartialEq)]
pub struct Screens {
    pub dock: Vec<Value>,
    pub pages: Vec<Vec<Value>>,
}

#[derive(Clone, Debug)]
pub struct Metrics {
    pub columns: usize,
    pub rows: usize,
    pub dock: usize,
    pub pages: usize,
    pub folder_columns: usize,
    pub folder_rows: usize,
    pub folder_pages: usize,
    /// Las páginas tal como las dio el aparato: caben seguro, aunque nuestro reparto diga otra cosa.
    pub as_read: HashSet<Vec<String>>,
}

impl Default for Metrics {
    fn default() -> Self {
        Metrics {
            columns: 4,
            rows: 6,
            dock: 4,
            pages: 15,
            folder_columns: 3,
            folder_rows: 3,
            folder_pages: 15,
            as_read: HashSet::new(),
        }
    }
}

const METRIC_NAMES: [&str; 7] = [
    "homeScreenIconColumns",
    "homeScreenIconRows",
    "homeScreenIconDockMaxCount",
    "homeScreenIconMaxPages",
    "homeScreenIconFolderColumns",
    "homeScreenIconFolderRows",
    "homeScreenIconFolderMaxPages",
];

impl Metrics {
    fn slots(&mut self) -> [&mut usize; 7] {
        [
            &mut self.columns,
            &mut self.rows,
            &mut self.dock,
            &mut self.pages,
            &mut self.folder_columns,
            &mut self.folder_rows,
            &mut self.folder_pages,
        ]
    }

    /// Lo que diga el aparato; lo que no diga, el valor de un iPhone.
    pub fn from_device(values: &Dict) -> Metrics {
        let mut metrics = Metrics::default();
        for (slot, name) in metrics.slots().into_iter().zip(METRIC_NAMES) {
            if let Some(n) = values.get(name).and_then(Value::as_int).filter(|n| *n > 0) {
                *slot = n as usize;
            }
        }
        metrics
    }

    pub fn json(&self) -> Json {
        let mut copy = self.clone();
        Json::Object(
            copy.slots()
                .into_iter()
                .zip(METRIC_NAMES)
                .map(|(v, name)| (name.to_string(), Json::from(*v as i64)))
                .collect(),
        )
    }
}

#[derive(Clone, Copy, Debug, PartialEq, Eq, PartialOrd, Ord)]
pub enum Kind {
    App,
    Extra,
    Folder,
    Webclip,
    Widget,
}

impl Kind {
    fn name(self) -> &'static str {
        match self {
            Kind::App => "app",
            Kind::Extra => "extra",
            Kind::Folder => "folder",
            Kind::Webclip => "webclip",
            Kind::Widget => "widget",
        }
    }
}

static EMPTY: Dict = Dict(Vec::new());

pub(crate) fn fields(item: &Value) -> &Dict {
    item.as_dict().unwrap_or(&EMPTY)
}

pub fn kind(item: &Value) -> Kind {
    let d = fields(item);
    if d.str("listType") == Some("folder") || d.str("iconType") == Some("folder") {
        return Kind::Folder;
    }
    if d.str("iconType") == Some("custom") || d.get("gridSize").is_some() {
        return Kind::Widget;
    }
    if d.get("webClipURL").is_some() {
        return Kind::Webclip;
    }
    match (d.str("bundleIdentifier"), d.str("displayIdentifier")) {
        // Un segundo icono de una app, o una web app de Safari
        (Some(bundle), Some(display)) if bundle != display => {
            if bundle == SAFARI {
                Kind::Webclip
            } else {
                Kind::Extra
            }
        }
        _ => Kind::App,
    }
}

/// Identificador único de un icono. Varios iconos pueden ser de la misma app.
pub fn item_id(item: &Value) -> Result<&str> {
    let d = fields(item);
    d.str("displayIdentifier")
        .filter(|s| !s.is_empty())
        .or_else(|| d.str("bundleIdentifier").filter(|s| !s.is_empty()))
        .ok_or_else(|| "Hay un elemento sin identificador".into())
}

/// La app a la que pertenece el icono (ninguna para widgets, carpetas y webs).
pub(crate) fn bundle_of(item: &Value) -> Option<&str> {
    if !matches!(kind(item), Kind::App | Kind::Extra) {
        return None;
    }
    let d = fields(item);
    d.str("bundleIdentifier").or_else(|| d.str("displayIdentifier"))
}

pub(crate) fn cells(item: &Value) -> (usize, usize) {
    if kind(item) != Kind::Widget {
        return (1, 1);
    }
    match fields(item).str("gridSize").unwrap_or("small").to_lowercase().as_str() {
        "medium" => (4, 2),
        "large" => (4, 4),
        "extralarge" => (8, 4),
        _ => (2, 2),
    }
}

fn list(value: &Value) -> Vec<Value> {
    value.as_array().map(<[Value]>::to_vec).unwrap_or_default()
}

pub fn split(state: &Value) -> Result<Screens> {
    match state {
        Value::Array(all) => Ok(Screens {
            dock: all.first().map(list).unwrap_or_default(),
            pages: all.iter().skip(1).map(list).collect(),
        }),
        Value::Dict(d) => Ok(Screens {
            dock: d.array("buttonBar").to_vec(),
            pages: d.array("iconLists").iter().map(list).collect(),
        }),
        _ => err("Formato de disposición desconocido"),
    }
}

impl Screens {
    /// El mismo formato que devuelve `getIconState`: [dock, página 1, …].
    pub fn state(&self) -> Value {
        let mut all = vec![Value::Array(self.dock.clone())];
        all.extend(self.pages.iter().cloned().map(Value::Array));
        Value::Array(all)
    }
}

pub fn shown_bundles(screens: &Screens) -> HashSet<String> {
    fn walk(items: &[Value], found: &mut HashSet<String>) {
        for item in items {
            if kind(item) == Kind::Folder {
                for page in fields(item).array("iconLists") {
                    walk(page.as_array().unwrap_or(&[]), found);
                }
            } else if let Some(bundle) = bundle_of(item) {
                found.insert(bundle.to_string());
            }
        }
    }
    let mut found = HashSet::new();
    walk(&screens.dock, &mut found);
    screens.pages.iter().for_each(|page| walk(page, &mut found));
    found
}

// ---------------------------------------------------------------- rejilla

/// Casilla (columna, fila) de cada elemento, en orden y rellenando huecos, como se dibuja.
pub fn positions(sizes: &[(usize, usize)], columns: usize) -> Vec<(usize, usize)> {
    let mut taken: HashSet<usize> = HashSet::new();
    let mut free = 0;
    sizes
        .iter()
        .map(|&(w, h)| {
            let w = w.min(columns);
            let mut index = free;
            loop {
                let (x, y) = (index % columns, index / columns);
                let wanted = || (0..h).flat_map(move |dy| (0..w).map(move |dx| (y + dy) * columns + x + dx));
                if x + w <= columns && wanted().all(|c| !taken.contains(&c)) {
                    taken.extend(wanted());
                    while taken.contains(&free) {
                        free += 1;
                    }
                    return (x, y);
                }
                index += 1;
            }
        })
        .collect()
}

/// Las claves de una página del editor, para reconocerla (una carpeta vale por la suya).
pub fn signature(page: &[Json]) -> Vec<String> {
    let key = |e: &Json| e.str().or_else(|| e.get("folder").and_then(Json::str)).unwrap_or("").to_string();
    page.iter().map(key).collect()
}

/// El primero que se sale de la página, o nada si caben todos. Contar casillas no basta: un widget
/// puede no encajar en los huecos que quedan.
pub fn spill(page: &[Json], originals: &Originals, metrics: &Metrics) -> Option<usize> {
    if metrics.as_read.contains(&signature(page)) {
        return None;
    }
    let size = |e: &Json| e.str().and_then(|k| originals.get(k)).map_or((1, 1), cells);
    let sizes: Vec<_> = page.iter().map(size).collect();
    let placed = positions(&sizes, metrics.columns);
    placed.iter().zip(&sizes).position(|(at, size)| at.1 + size.1 > metrics.rows)
}

// ---------------------------------------------------------------- del aparato al editor

struct Modeler<'a> {
    installed: &'a Installed,
    originals: Originals,
    info: Vec<(String, Json)>,
    counter: usize,
}

impl Modeler<'_> {
    fn add(&mut self, item: &Value, key: &str) {
        let d = fields(item);
        let (w, h) = cells(item);
        let k = kind(item);
        let mut bundle = bundle_of(item).map(str::to_string);
        let mut name = d.str("displayName").unwrap_or("").to_string();
        let app_name = |b: &str| self.installed.get(b).map(|a| a.name.clone()).filter(|n| !n.is_empty());
        if name.is_empty() {
            if let Some(b) = &bundle {
                name = app_name(b).unwrap_or_else(|| b.clone());
            }
        }
        let mut stack = None;
        if k == Kind::Widget {
            let elements = d.array("elements");
            bundle = d
                .str("containerBundleIdentifier")
                .or_else(|| elements.first().and_then(|e| fields(e).str("containerBundleIdentifier")))
                .map(str::to_string);
            if name.is_empty() {
                name = bundle.as_deref().and_then(app_name).unwrap_or_else(|| "Widget".into());
            }
            stack = Some(elements.len());
        }
        let mut entry = vec![
            ("name".to_string(), Json::from(name)),
            ("kind".to_string(), Json::from(k.name())),
            ("bundle".to_string(), bundle.map_or(Json::Null, Json::from)),
            ("w".to_string(), Json::from(w as i64)),
            ("h".to_string(), Json::from(h as i64)),
        ];
        if let Some(n) = stack {
            entry.push(("stack".to_string(), Json::from(n as i64)));
        }
        self.info.push((key.to_string(), Json::Object(entry)));
        self.originals.insert(key.to_string(), item.clone());
    }

    fn entry(&mut self, item: &Value) -> Json {
        self.counter += 1;
        let key = format!("i{}", self.counter);
        self.add(item, &key);
        if kind(item) != Kind::Folder {
            return Json::from(key);
        }
        let d = fields(item);
        let pages = d
            .array("iconLists")
            .iter()
            .map(|page| {
                Json::Array(page.as_array().unwrap_or(&[]).iter().map(|c| self.entry(c)).collect())
            })
            .collect();
        object([
            ("folder", Json::from(key)),
            ("name", Json::from(d.str("displayName").filter(|n| !n.is_empty()).unwrap_or("Carpeta"))),
            ("pages", Json::Array(pages)),
        ])
    }
}

/// Convierte lo que da iOS en el modelo del editor. El editor solo maneja claves;
/// `Originals` guarda el diccionario de iOS de cada clave.
pub fn to_model(screens: &Screens, installed: &Installed) -> (Json, Originals) {
    let mut m = Modeler { installed, originals: HashMap::new(), info: Vec::new(), counter: 0 };
    let dock: Vec<Json> = screens.dock.iter().map(|i| m.entry(i)).collect();
    let pages: Vec<Json> = screens
        .pages
        .iter()
        .map(|page| Json::Array(page.iter().map(|i| m.entry(i)).collect()))
        .collect();

    let shown = shown_bundles(screens);
    let mut spare: Vec<(&String, &AppInfo)> =
        installed.iter().filter(|(b, a)| !shown.contains(*b) && !a.hidden).collect();
    spare.sort_by_key(|(_, a)| a.name.to_lowercase());
    let library = spare
        .into_iter()
        .map(|(bundle, app)| {
            let item = crate::plist::dict([
                ("bundleIdentifier", bundle.as_str().into()),
                ("displayIdentifier", bundle.as_str().into()),
                ("displayName", app.name.as_str().into()),
            ]);
            let key = format!("lib:{bundle}");
            m.add(&item, &key);
            Json::from(key)
        })
        .collect();

    let model = object([
        ("dock", Json::Array(dock)),
        ("pages", Json::Array(pages)),
        ("library", Json::Array(library)),
        ("items", Json::Object(m.info)),
    ]);
    (model, m.originals)
}

// ---------------------------------------------------------------- del editor al aparato

struct Builder<'a> {
    originals: &'a Originals,
    metrics: &'a Metrics,
    used: HashSet<String>,
}

impl Builder<'_> {
    fn take(&mut self, key: &Json) -> Result<Value> {
        let key = key.str().ok_or("El editor ha mandado algo que no es un icono")?;
        let item = self
            .originals
            .get(key)
            .ok_or("El editor pide un elemento que no existe; recarga el aparato")?;
        if !self.used.insert(key.to_string()) {
            return err("Un mismo icono aparece dos veces");
        }
        Ok(item.clone())
    }

    fn plain(&mut self, key: &Json) -> Result<Value> {
        let item = self.take(key)?;
        if kind(&item) == Kind::Folder {
            return err("Una carpeta no puede ir dentro de otra");
        }
        Ok(item)
    }

    fn folder(&mut self, spec: &Json) -> Result<Value> {
        let name = spec.get("name").and_then(Json::str).unwrap_or("").trim().to_string();
        if name.is_empty() {
            return err("Todas las carpetas necesitan nombre");
        }
        let mut item = match spec.get("folder").filter(|f| f.str().is_some_and(|s| !s.is_empty())) {
            Some(key) => {
                let original = self.take(key)?;
                if kind(&original) != Kind::Folder {
                    return err("Se esperaba una carpeta");
                }
                fields(&original).clone()
            }
            None => Dict::default(),
        };
        let mut pages: Vec<Vec<Value>> = Vec::new();
        for page in spec.get("pages").map(Json::list).unwrap_or(&[]) {
            if !page.list().is_empty() {
                pages.push(page.list().iter().map(|k| self.plain(k)).collect::<Result<_>>()?);
            }
        }
        if pages.is_empty() {
            return err(format!("La carpeta «{name}» está vacía"));
        }
        let capacity = self.metrics.folder_columns * self.metrics.folder_rows;
        if pages.iter().flatten().any(|i| kind(i) == Kind::Widget) {
            return err("Los widgets no pueden ir en carpetas");
        }
        if pages.iter().any(|p| p.len() > capacity) {
            return err(format!("Una página de «{name}» tiene más de {capacity} iconos"));
        }
        if pages.len() > self.metrics.folder_pages {
            return err(format!("La carpeta «{name}» tiene demasiadas páginas"));
        }
        item.remove("iconType");
        item.set("displayName", Value::String(name));
        item.set("listType", "folder".into());
        item.set("iconLists", Value::Array(pages.into_iter().map(Value::Array).collect()));
        Ok(Value::Dict(item))
    }

    fn entry(&mut self, value: &Json) -> Result<Value> {
        if matches!(value, Json::Object(_)) {
            self.folder(value)
        } else {
            self.plain(value)
        }
    }
}

/// Reconstruye dock y páginas desde lo que pide el editor, comprobando todo. Ningún elemento
/// puede desaparecer ni duplicarse. Solo apps y widgets se pueden quitar.
pub fn build(wanted: &Json, originals: &Originals, metrics: &Metrics) -> Result<Screens> {
    let mut b = Builder { originals, metrics, used: HashSet::new() };
    let part = |name: &str| wanted.get(name).map(Json::list).unwrap_or(&[]);

    let dock: Vec<Value> = part("dock").iter().map(|v| b.entry(v)).collect::<Result<_>>()?;
    if dock.len() > metrics.dock {
        return err("El Dock tiene demasiados iconos");
    }
    if dock.iter().any(|i| kind(i) == Kind::Widget) {
        return err("Los widgets no pueden ir en el Dock");
    }

    let mut pages: Vec<Vec<Value>> = Vec::new();
    for page in part("pages") {
        if !page.list().is_empty() {
            pages.push(page.list().iter().map(|v| b.entry(v)).collect::<Result<_>>()?);
        }
    }
    let filled = part("pages").iter().filter(|p| !p.list().is_empty());
    for (number, page) in filled.enumerate() {
        if spill(page.list(), originals, metrics).is_some() {
            return err(format!("La página {} está demasiado llena", number + 1));
        }
    }
    if pages.len() > metrics.pages {
        return err(format!(
            "Hay {} páginas y el aparato admite {}. Junta algunas y vuelve a aplicar.",
            pages.len(),
            metrics.pages
        ));
    }

    for key in part("library") {
        let item = b.take(key)?;
        if !matches!(kind(&item), Kind::App | Kind::Extra | Kind::Widget) {
            return err("Solo se pueden quitar apps y widgets");
        }
    }

    let missing = originals
        .iter()
        .filter(|(k, i)| !b.used.contains(*k) && !k.starts_with("lib:") && kind(i) != Kind::Folder)
        .count();
    if missing > 0 {
        return err(format!("Faltan {missing} elementos; no se escribe nada"));
    }
    Ok(Screens { dock, pages })
}

/// Lo único que se manda a `setIconState`. `ignored` son las apps instaladas que no van en
/// pantalla: si falta, iOS las añade todas al final de la pantalla de inicio.
pub fn payload(screens: &Screens, installed: &Installed) -> Value {
    let shown = shown_bundles(screens);
    crate::plist::dict([
        ("buttonBar", Value::Array(screens.dock.clone())),
        ("iconLists", Value::Array(screens.pages.iter().cloned().map(Value::Array).collect())),
        (
            "ignored",
            Value::Array(
                installed.keys().filter(|b| !shown.contains(*b)).map(|b| b.as_str().into()).collect(),
            ),
        ),
    ])
}

pub fn widget_ids(screens: &Screens) -> BTreeSet<String> {
    screens
        .pages
        .iter()
        .flatten()
        .filter(|i| kind(i) == Kind::Widget)
        .filter_map(|i| item_id(i).ok().map(str::to_string))
        .collect()
}

/// Lo que se puede volver a poner. Un widget que ya no está en el aparato no se puede crear desde el
/// ordenador. Con `installed`, tampoco salen las apps ya desinstaladas ni las carpetas que queden vacías.
pub fn recoverable(saved: &Screens, current: &Screens, installed: Option<&Installed>) -> Screens {
    let present = widget_ids(current);
    let here = |item: &Value| match (installed, bundle_of(item)) {
        (Some(apps), Some(bundle)) => apps.contains_key(bundle),
        _ => true,
    };
    let keep = |item: &Value| -> Option<Value> {
        match kind(item) {
            Kind::Widget => item_id(item).is_ok_and(|id| present.contains(id)).then(|| item.clone()),
            Kind::Folder if installed.is_some() => {
                let mut folder = fields(item).clone();
                let pages: Vec<Value> = folder
                    .array("iconLists")
                    .iter()
                    .map(|page| list(page).into_iter().filter(|i| here(i)).collect::<Vec<_>>())
                    .filter(|page| !page.is_empty())
                    .map(Value::Array)
                    .collect();
                if pages.is_empty() {
                    return None;
                }
                folder.set("iconLists", Value::Array(pages));
                Some(Value::Dict(folder))
            }
            _ => here(item).then(|| item.clone()),
        }
    };
    let pages = saved
        .pages
        .iter()
        .map(|page| page.iter().filter_map(keep).collect::<Vec<_>>())
        .filter(|page| !page.is_empty())
        .collect();
    Screens { dock: saved.dock.iter().filter_map(keep).collect(), pages }
}

/// Webs que están varias veces: (nombre, cuántas). Solo aviso: no se pueden borrar desde el ordenador.
pub fn repeated_webs(originals: &Originals) -> Vec<(String, usize)> {
    let mut groups: BTreeMap<String, Vec<&str>> = BTreeMap::new();
    for item in originals.values().filter(|i| kind(i) == Kind::Webclip) {
        if let Some(url) = fields(item).get("webClipURL") {
            groups.entry(format!("{url:?}")).or_default().push(fields(item).str("displayName").unwrap_or("Web"));
        }
    }
    let mut found: Vec<(String, usize)> = groups
        .into_values()
        .filter(|names| names.len() > 1)
        .map(|names| (names.iter().min().copied().unwrap_or("Web").to_string(), names.len()))
        .collect();
    found.sort();
    found
}

// ---------------------------------------------------------------- comparar

/// Vista estructural: identificadores, orden y carpetas. Ignora fechas y versiones.
#[derive(Clone, Debug, PartialEq, Eq, PartialOrd, Ord)]
pub struct Canon {
    kind: Kind,
    id: String,
    extra: Vec<String>,
    children: Vec<Vec<Canon>>,
}

fn canon(item: &Value) -> Result<Canon> {
    let d = fields(item);
    let k = kind(item);
    let mut out = Canon { kind: k, id: String::new(), extra: Vec::new(), children: Vec::new() };
    if k == Kind::Folder {
        out.id = d.str("displayName").unwrap_or("").to_string();
        for page in d.array("iconLists") {
            out.children.push(page.as_array().unwrap_or(&[]).iter().map(canon).collect::<Result<_>>()?);
        }
        return Ok(out);
    }
    out.id = item_id(item)?.to_string();
    if k == Kind::Widget {
        out.extra.push(d.str("gridSize").unwrap_or("").to_string());
        out.extra.extend(
            d.array("elements").iter().map(|e| fields(e).str("uniqueIdentifier").unwrap_or("").to_string()),
        );
    }
    Ok(out)
}

type CanonScreens = (Vec<Canon>, Vec<Vec<Canon>>);

fn canonical(screens: &Screens) -> Result<CanonScreens> {
    let section = |items: &[Value]| items.iter().map(canon).collect::<Result<Vec<_>>>();
    Ok((section(&screens.dock)?, screens.pages.iter().map(|p| section(p)).collect::<Result<_>>()?))
}

pub fn fingerprint(screens: &Screens) -> Result<String> {
    Ok(format!("{:?}", canonical(screens)?))
}

/// ¿Lo que hay ahora en el aparato es lo que pedimos? Toleramos dos cosas que iOS hace por su
/// cuenta: mover un widget dentro de su página y mostrar un enlace web que antes no listaba.
pub fn matches(read: &Screens, target: &Screens, before: &Screens) -> Result<bool> {
    let (got, want) = (canonical(read)?, canonical(target)?);
    let old = canonical(before)?;
    let known: HashSet<&str> = [&want, &old]
        .iter()
        .flat_map(|s| s.0.iter().chain(s.1.iter().flatten()))
        .filter(|c| c.kind == Kind::Webclip)
        .map(|c| c.id.as_str())
        .collect();
    let clean = |section: &[Canon]| -> Vec<Canon> {
        section.iter().filter(|c| c.kind != Kind::Webclip || known.contains(c.id.as_str())).cloned().collect()
    };
    if clean(&got.0) != want.0 || got.1.len() != want.1.len() {
        return Ok(false);
    }
    for (have, wanted) in got.1.iter().zip(&want.1) {
        let have = clean(have);
        let fixed = |s: &[Canon]| s.iter().filter(|c| c.kind != Kind::Widget).cloned().collect::<Vec<_>>();
        let sorted = |s: &[Canon]| {
            let mut s = s.to_vec();
            s.sort();
            s
        };
        if fixed(&have) != fixed(wanted) || sorted(&have) != sorted(wanted) {
            return Ok(false);
        }
    }
    Ok(true)
}
