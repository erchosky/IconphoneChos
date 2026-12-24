//! IconphoneChos — Copyright © 2026. Todos los derechos reservados.
//! Cargar un aparato y aplicar cambios de forma segura:
//! copia → escribir → releer → deshacer si no coincide.

use std::collections::{BTreeMap, BTreeSet, HashMap};
use std::path::{Path, PathBuf};
use std::sync::{Arc, Mutex};
use std::time::Duration;

use crate::device::{demo, Device, IosDevice};
use crate::engine;
use crate::json::{object, Json};
use crate::known::KnownApps;
use crate::layout::{self, Installed, Metrics, Originals, Screens};
use crate::plist::{self, dict, Value};
use crate::shelf::{self, Saved, Shelf};
use crate::{err, template, Result};

const VERIFY_ATTEMPTS: usize = 6;

struct Session {
    /// Lo que se leyó, en el formato del editor.
    model: Json,
    originals: Originals,
    metrics: Metrics,
    fingerprint: String,
}

pub struct Service {
    demo: bool,
    data: PathBuf,
    pause: Duration,
    devices: Mutex<BTreeMap<String, Arc<dyn Device>>>,
    sessions: Mutex<HashMap<String, Arc<Session>>>,
    writing: Mutex<()>,
}

/// La app se llamó «Iconos»: si hay datos de entonces (copias, disposiciones), se traen con su nombre
/// nuevo. Igual que `OwnFolder` en Mac.
pub fn own_folder(base: &Path) -> PathBuf {
    let (new, old) = (base.join("IconphoneChos"), base.join("Iconos"));
    if !new.exists() && old.exists() && std::fs::rename(&old, &new).is_err() {
        return old; // mejor el sitio antiguo que perderlos de vista
    }
    new
}

pub fn data_dir() -> PathBuf {
    if let Some(custom) = std::env::var_os("ICONOS_DATA") {
        return custom.into();
    }
    let home = || PathBuf::from(std::env::var_os("HOME").unwrap_or_default());
    if cfg!(windows) {
        own_folder(Path::new(&std::env::var_os("APPDATA").unwrap_or_default()))
    } else if cfg!(target_os = "macos") {
        own_folder(&home().join("Library/Application Support"))
    } else {
        home().join(".local/share/iconphonechos")
    }
}

fn poisoned<T>(_: T) -> String {
    "Algo falló por dentro; cierra IconphoneChos y vuelve a abrirlo".into()
}

impl Service {
    pub fn new(demo: bool, data: PathBuf) -> Service {
        let devices = if demo {
            demo::devices().into_iter().map(|d| (d.serial(), Arc::new(d) as Arc<dyn Device>)).collect()
        } else {
            BTreeMap::new()
        };
        let pause = if demo { Duration::ZERO } else { Duration::from_secs(3) };
        Service {
            demo,
            data,
            pause,
            devices: Mutex::new(devices),
            sessions: Mutex::default(),
            writing: Mutex::new(()),
        }
    }

    /// Para las pruebas: un aparato de mentira preparado a medida.
    pub fn add_device(&self, device: Arc<dyn Device>) {
        if let Ok(mut devices) = self.devices.lock() {
            devices.insert(device.serial(), device);
        }
    }

    pub fn list(&self) -> Result<Json> {
        let mut devices = self.devices.lock().map_err(poisoned)?;
        if !self.demo {
            let found = engine::list_devices()?;
            // conservar las conexiones ya abiertas
            let old = std::mem::take(&mut *devices);
            for one in found {
                let serial = one.serial.clone();
                let device = match old.get(&serial) {
                    Some(open) if open.wifi() == one.wifi => open.clone(),
                    _ => Arc::new(IosDevice::new(one)),
                };
                devices.insert(serial, device);
            }
        }
        Ok(Json::Array(
            devices
                .iter()
                .map(|(serial, device)| match device.info() {
                    Ok(info) => info_json(&info),
                    Err(error) => object([
                        ("udid", serial.as_str().into()),
                        ("name", "Aparato sin autorizar".into()),
                        ("error", error.into()),
                    ]),
                })
                .collect(),
        ))
    }

    pub fn device(&self, serial: &str) -> Result<Arc<dyn Device>> {
        self.devices
            .lock()
            .map_err(poisoned)?
            .get(serial)
            .cloned()
            .ok_or_else(|| "Ese aparato ya no está disponible. Pulsa «Buscar aparatos».".into())
    }

    pub fn load(&self, serial: &str) -> Result<Json> {
        let device = self.device(serial)?;
        let info = device.info()?;
        // las tres preguntas van a la vez: cada una usa su propia conexión
        let (state, metrics, installed) = std::thread::scope(|scope| {
            let metrics = scope.spawn(|| device.metrics());
            let installed = scope.spawn(|| device.installed_apps());
            (device.read_state(), metrics.join(), installed.join())
        });
        let screens = layout::split(&state?)?;
        let metrics = Metrics::from_device(&metrics.map_err(poisoned)??);
        let (model, originals) = layout::to_model(&screens, &installed.map_err(poisoned)??);
        let pages = model.get("pages").map(Json::list).unwrap_or(&[]);
        let as_read = pages.iter().map(|page| layout::signature(page.list())).collect();
        let metrics = Metrics { as_read, ..metrics };
        let webs = layout::repeated_webs(&originals)
            .into_iter()
            .map(|(name, times)| object([("name", name.into()), ("times", (times as i64).into())]))
            .collect();
        let reply = object([
            ("device", info_json(&info)),
            ("metrics", metrics.json()),
            ("model", model.clone()),
            ("new", self.new_apps(serial, &originals)),
            ("webs", Json::Array(webs)),
        ]);
        let session = Session { model, originals, metrics, fingerprint: layout::fingerprint(&screens)? };
        self.sessions.lock().map_err(poisoned)?.insert(serial.into(), Arc::new(session));
        Ok(reply)
    }

    // ------------------------------------------------------------ apps nuevas

    /// Las que no estaban la última vez. La primera vez todo cuenta como visto.
    fn new_apps(&self, serial: &str, originals: &Originals) -> Json {
        let mut now = app_ids(originals);
        let known = KnownApps::new(&self.data, serial);
        let new: Vec<String> = match known.read() {
            Some(seen) => now.difference(&seen).cloned().collect(),
            None => {
                // En la prueba se fingen tres nuevas, para poder ver cómo queda
                let pretend: &[&str] =
                    if self.demo { &["demo.chat", "demo.escáner", "demo.sudoku"] } else { &[] };
                let new = pretend.iter().filter_map(|b| now.take(*b)).collect();
                let _ = known.write(&now);
                new
            }
        };
        Json::Array(new.into_iter().map(Json::from).collect())
    }

    /// Da por vistas todas menos las que siguen en `new`.
    pub fn seen(&self, serial: &str, new: &Json) -> Result<Json> {
        let mut apps = app_ids(&self.session(serial)?.originals);
        for bundle in new.list().iter().filter_map(Json::str) {
            apps.remove(bundle);
        }
        KnownApps::new(&self.data, serial).write(&apps)?;
        Ok(object([("ok", true.into())]))
    }

    // ------------------------------------------------------------ copias de seguridad

    fn backup_dir(&self, serial: &str) -> PathBuf {
        let safe: String = serial
            .chars()
            .map(|c| if c.is_alphanumeric() || c == '-' || c == '_' { c } else { '_' })
            .collect();
        self.data.join("backups").join(safe)
    }

    fn save_backup(&self, serial: &str, state: &Value) -> Result<String> {
        let folder = self.backup_dir(serial);
        let name = format!("{}.plist", crate::system::stamp());
        let content = plist::encode(&dict([("udid", serial.into()), ("state", state.clone())]));
        std::fs::create_dir_all(&folder)
            .and_then(|()| std::fs::write(folder.join(&name), content))
            .map_err(|e| format!("No se pudo guardar la copia de seguridad, así que no se escribe: {e}"))?;
        Ok(name)
    }

    pub fn backups(&self, serial: &str) -> Vec<String> {
        let mut names: Vec<String> = std::fs::read_dir(self.backup_dir(serial))
            .into_iter()
            .flatten()
            .flatten()
            .filter_map(|entry| entry.file_name().into_string().ok())
            .filter(|name| name.ends_with(".plist"))
            .collect();
        names.sort_by(|a, b| b.cmp(a));
        names
    }

    fn read_backup(&self, serial: &str, name: &str) -> Result<Screens> {
        // solo nombres que estén en la lista: nada de rutas
        if !self.backups(serial).iter().any(|n| n == name) {
            return err("Esa copia no existe");
        }
        let bytes = std::fs::read(self.backup_dir(serial).join(name)).map_err(|e| e.to_string())?;
        let content = plist::decode(&bytes)?;
        let state = content.as_dict().and_then(|d| d.get("state")).ok_or("Copia ilegible")?;
        layout::split(state)
    }

    // ------------------------------------------------------------ disposiciones con nombre

    fn session(&self, serial: &str) -> Result<Arc<Session>> {
        let sessions = self.sessions.lock().map_err(poisoned)?;
        sessions.get(serial).cloned().ok_or_else(|| "Carga primero el aparato".into())
    }

    /// `current` es lo que hay en el editor: sirve para marcar la que coincide.
    pub fn layouts(&self, serial: &str, current: &Json) -> Result<Json> {
        let session = self.session(serial)?;
        let now = layout::build(current, &session.originals, &session.metrics)
            .and_then(|screens| layout::fingerprint(&screens))
            .ok();
        let one = |saved: Saved| {
            object([
                ("current", (now.is_some() && layout::fingerprint(&saved.screens).ok() == now).into()),
                ("pages", (saved.screens.pages.len() as i64).into()),
                ("thumb", shelf::thumb(&saved.screens)),
                ("date", ((saved.date + 978_307_200.0) as i64).into()),
                ("name", saved.name.into()),
                ("id", saved.id.into()),
            ])
        };
        Ok(Json::Array(Shelf::new(&self.data, serial).all().into_iter().map(one).collect()))
    }

    /// Las guardadas en otros aparatos.
    pub fn foreign(&self, serial: &str) -> Json {
        let one = |s: Saved| object([("id", s.id.into()), ("name", s.name.into()), ("device", s.device.into())]);
        Json::Array(Shelf::elsewhere(&self.data, serial).into_iter().map(one).collect())
    }

    /// Guarda cómo está el editor, aunque no se haya aplicado. El mismo nombre (o el mismo
    /// identificador) actualiza la que ya había, en vez de dejar dos iguales.
    pub fn save_layout(&self, serial: &str, name: &str, id: &str, model: &Json) -> Result<Json> {
        let name = shelf::check_name(name)?;
        let session = self.session(serial)?;
        let screens = layout::build(model, &session.originals, &session.metrics)?;
        let shelf = Shelf::new(&self.data, serial);
        let old = shelf.all().into_iter().find(|s| {
            if id.is_empty() { s.name.to_lowercase() == name.to_lowercase() } else { s.id == id }
        });
        let updated = old.is_some();
        shelf.save(&Saved {
            id: old.map_or_else(crate::system::token, |s| s.id),
            name: name.into(),
            date: crate::system::since_2001(),
            screens,
            library: shelf::library_of(model, &session.originals),
            device: self.device(serial).and_then(|d| d.info()).map(|i| i.name).unwrap_or_default(),
        })?;
        Ok(object([("updated", updated.into())]))
    }

    pub fn rename_layout(&self, serial: &str, id: &str, name: &str) -> Result<Json> {
        let shelf = Shelf::new(&self.data, serial);
        let mut saved = shelf.find(id)?;
        saved.name = shelf::check_name(name)?.into();
        shelf.save(&saved)?;
        Ok(object([("ok", true.into())]))
    }

    pub fn delete_layout(&self, serial: &str, id: &str) -> Result<Json> {
        Shelf::new(&self.data, serial).delete(id)?;
        Ok(object([("ok", true.into())]))
    }

    /// Devuelve cómo quedaría el editor. No escribe nada en el aparato.
    pub fn use_layout(&self, serial: &str, id: &str) -> Result<Json> {
        let saved = Shelf::new(&self.data, serial).find(id).or_else(|error| {
            Shelf::elsewhere(&self.data, serial).into_iter().find(|s| s.id == id).ok_or(error)
        })?;
        self.adopt(serial, &saved)
    }

    /// Lee (solo lee) la pantalla de otro aparato conectado y la coloca en este.
    pub fn copy_from(&self, serial: &str, other: &str) -> Result<Json> {
        let device = self.device(other)?;
        let screens = layout::split(&device.read_state()?)?;
        let shown = layout::shown_bundles(&screens);
        let library = device.installed_apps()?.into_keys().filter(|b| !shown.contains(b)).collect();
        let name = device.info()?.name;
        self.adopt(serial, &Saved { id: String::new(), device: name.clone(), name, date: 0.0, screens, library })
    }

    pub fn use_template(&self, serial: &str, file: &str) -> Result<Json> {
        self.adopt(serial, &template::decode(file.as_bytes())?)
    }

    /// El archivo para compartir, con lo que hay en el editor.
    pub fn template(&self, serial: &str, name: &str, model: &Json) -> Result<Json> {
        let session = self.session(serial)?;
        let screens = layout::build(model, &session.originals, &session.metrics)?;
        let file = String::from_utf8(template::encode(&screens, name)).map_err(|e| e.to_string())?;
        Ok(object([("file", file.into())]))
    }

    fn adopt(&self, serial: &str, saved: &Saved) -> Result<Json> {
        let session = self.session(serial)?;
        let (model, notes) = shelf::adopt(saved, &session.model, &session.originals, &session.metrics)?;
        let absent = shelf::absent(saved, &session.originals);
        Ok(object([
            ("name", saved.name.as_str().into()),
            ("absent", Json::Array(absent.into_iter().map(Json::from).collect())),
            ("model", model),
            ("missing", (notes.missing as i64).into()),
            ("widgets", (notes.widgets as i64).into()),
            ("extra", (notes.extra as i64).into()),
        ]))
    }

    pub fn genres(&self, serial: &str) -> Result<Json> {
        let found = self.device(serial)?.genres();
        Ok(Json::Object(found.into_iter().map(|(bundle, id)| (bundle, id.into())).collect()))
    }

    // ------------------------------------------------------------ escribir

    pub fn apply(&self, serial: &str, wanted: &Json) -> Result<Json> {
        let session = self.session(serial)?;
        self.write(serial, |current, installed| {
            if layout::fingerprint(current)? != session.fingerprint {
                return err("La pantalla del aparato ha cambiado desde que la cargaste. Recarga y repite los cambios.");
            }
            let screens = layout::build(wanted, &session.originals, &session.metrics)?;
            Ok(layout::payload(&screens, installed))
        })
        .map(Outcome::json)
    }

    pub fn restore(&self, serial: &str, name: &str) -> Result<Json> {
        let saved = self.read_backup(serial, name)?;
        // Las apps desinstaladas después de la copia no se pueden volver a poner
        let apps = self.device(serial)?.installed_apps()?;
        let note = match layout::shown_bundles(&saved).iter().filter(|b| !apps.contains_key(*b)).count() {
            0 => None,
            1 => Some("1 app de la copia ya no está instalada.".to_string()),
            n => Some(format!("{n} apps de la copia ya no están instaladas.")),
        };
        let mut first = self.write(serial, |_, installed| {
            Ok(layout::payload(&layout::recoverable(&saved, &saved, Some(installed)), installed))
        })?;
        if first.ok {
            first.note = note.map(|n| format!("Restaurado. {n}"));
            return Ok(first.json());
        }
        // Si la copia tiene widgets ya quitados, se restaura todo lo demás
        // Si no se puede leer, vale lo ya averiguado: el aviso no se puede perder
        let device = self.device(serial)?;
        let Ok(current) = device.read_state().and_then(|s| layout::split(&s)) else {
            return Ok(first.json());
        };
        let lost = layout::widget_ids(&saved).difference(&layout::widget_ids(&current)).count();
        if lost == 0 {
            return Ok(first.json());
        }
        let mut second = self.write(serial, |now, installed| {
            Ok(layout::payload(&layout::recoverable(&saved, now, Some(installed)), installed))
        })?;
        if second.ok {
            let widgets = if lost == 1 { "1 widget: añádelo".into() } else { format!("{lost} widgets: añádelos") };
            let more = note.map(|n| format!(" {n}")).unwrap_or_default();
            second.note = Some(format!("Restaurado, salvo {widgets} de nuevo en el aparato.{more}"));
        }
        Ok(second.json())
    }

    // ------------------------------------------------------------ espacio y desinstalar

    pub fn sizes(&self, serial: &str) -> Result<Json> {
        let one = |s: crate::device::AppSize| {
            object([
                ("bundle", s.bundle.into()),
                ("name", s.name.into()),
                ("app", s.app.into()),
                ("data", s.data.into()),
            ])
        };
        Ok(Json::Array(self.device(serial)?.sizes()?.into_iter().map(one).collect()))
    }

    /// Borra una app y sus datos. No se puede deshacer: se comprueba antes, se guarda dónde estaba
    /// cada cosa y se vuelve a leer para confirmar que ya no está.
    pub fn uninstall(&self, serial: &str, bundle: &str) -> Result<Json> {
        let Ok(_busy) = self.writing.try_lock() else {
            return err("Ya hay un cambio en marcha; espera a que termine");
        };
        let device = self.device(serial)?;
        let apps = device.installed_apps()?;
        let app = apps.get(bundle).ok_or("Esa app ya no está instalada.")?;
        if !app.removable {
            return err("Las apps del sistema no se pueden desinstalar desde aquí.");
        }
        self.save_backup(serial, &device.read_state()?)?;
        let failure = device.uninstall(bundle).err();
        self.sessions.lock().map_err(poisoned)?.remove(serial);
        let answer = |ok: bool, message: String| Ok(object([("ok", ok.into()), ("message", message.into())]));
        for attempt in 0..VERIFY_ATTEMPTS {
            if attempt > 0 {
                std::thread::sleep(self.pause);
            }
            if device.installed_apps().is_ok_and(|apps| !apps.contains_key(bundle)) {
                return answer(true, format!("«{}» desinstalada.", app.name));
            }
        }
        let message = failure.unwrap_or_else(|| format!("El aparato no ha desinstalado «{}».", app.name));
        answer(false, message)
    }

    fn write(
        &self,
        serial: &str,
        target: impl Fn(&Screens, &Installed) -> Result<Value>,
    ) -> Result<Outcome> {
        let Ok(_busy) = self.writing.try_lock() else {
            return err("Ya hay un cambio en marcha; espera a que termine");
        };
        let device = self.device(serial)?;
        let state = device.read_state()?;
        let before = layout::split(&state)?;
        let installed = device.installed_apps()?;
        let data = target(&before, &installed)?; // si falla, no se ha escrito nada
        let backup = self.save_backup(serial, &state)?;
        let done = self.send_and_check(device.as_ref(), &data, &before)?;
        let mut outcome = Outcome { ok: done, backup, message: None, note: None };
        if !done {
            // Si la conexión se ha caído no se puede leer, pero hay que intentar la vuelta atrás igual
            let now = device.read_state().and_then(|s| layout::split(&s)).unwrap_or_else(|_| before.clone());
            let undo = layout::payload(&layout::recoverable(&before, &now, None), &installed);
            let message = if self.send_and_check(device.as_ref(), &undo, &before)? {
                "El aparato no aceptó el cambio y se ha dejado como estaba."
            } else {
                "ATENCIÓN: no se pudo confirmar la vuelta atrás. Abre el menú ⋯, «Copias de seguridad», y restaura la más reciente."
            };
            outcome.message = Some(format!("{message} ¿Estaba desbloqueado?"));
        }
        self.sessions.lock().map_err(poisoned)?.remove(serial);
        Ok(outcome)
    }

    fn send_and_check(&self, device: &dyn Device, data: &Value, before: &Screens) -> Result<bool> {
        let _ = device.write_state(data); // aunque falle el envío, lo que manda es releer
        let target = layout::split(data)?;
        for attempt in 0..VERIFY_ATTEMPTS {
            if attempt > 0 {
                std::thread::sleep(self.pause);
            }
            let read = device.read_state().and_then(|state| layout::split(&state));
            if read.and_then(|now| layout::matches(&now, &target, before)) == Ok(true) {
                return Ok(true);
            }
        }
        Ok(false)
    }
}

/// Las apps que tiene el aparato, sin contar los segundos iconos.
fn app_ids(originals: &Originals) -> BTreeSet<String> {
    let apps = originals.values().filter(|i| layout::kind(i) == layout::Kind::App);
    apps.filter_map(layout::bundle_of).map(str::to_string).collect()
}

struct Outcome {
    ok: bool,
    backup: String,
    message: Option<String>,
    note: Option<String>,
}

impl Outcome {
    fn json(self) -> Json {
        let mut pairs = vec![("ok".to_string(), self.ok.into()), ("backup".to_string(), self.backup.into())];
        for (key, value) in [("message", self.message), ("note", self.note)] {
            if let Some(value) = value {
                pairs.push((key.to_string(), value.into()));
            }
        }
        Json::Object(pairs)
    }
}

fn info_json(info: &crate::device::Info) -> Json {
    object([
        ("udid", info.udid.as_str().into()),
        ("connection", info.connection.as_str().into()),
        ("name", info.name.as_str().into()),
        ("type", info.kind.as_str().into()),
        ("model", info.model.as_str().into()),
        ("ios", info.ios.as_str().into()),
    ])
}
