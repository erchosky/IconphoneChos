//! IconphoneChos — Copyright © 2026. Todos los derechos reservados.
//! Operaciones sobre un iPhone o iPad.

use std::collections::{HashMap, HashSet};
use std::sync::{Arc, Mutex, MutexGuard};
use std::time::{Duration, SystemTime};

use crate::engine::{command, Conn, Found, Lockdown};
use crate::iconcache::IconCache;
use crate::layout::{AppInfo, Installed};
use crate::plist::{dict, Dict, Value};
use crate::{err, models, Result};

const SPRINGBOARD: &str = "com.apple.springboardservices";
const INSTALLATION_PROXY: &str = "com.apple.mobile.installation_proxy";
/// Servicios del sistema que iOS nunca muestra como icono
const HIDDEN: [&str; 2] = ["com.apple.NanoUniverse.AegirProxyApp", "com.apple.sidecar"];

pub struct Info {
    pub udid: String,
    pub connection: String,
    pub name: String,
    pub kind: String,
    pub model: String,
    pub ios: String,
}

/// Lo que ocupa una app instalada por la persona, en bytes.
pub struct AppSize {
    pub bundle: String,
    pub name: String,
    pub app: i64,
    pub data: i64,
}

pub trait Device: Send + Sync {
    fn serial(&self) -> String;
    fn wifi(&self) -> bool;
    fn info(&self) -> Result<Info>;
    fn read_state(&self) -> Result<Value>;
    fn metrics(&self) -> Result<Dict>;
    fn installed_apps(&self) -> Result<Installed>;
    fn icon(&self, bundle: &str) -> Option<Vec<u8>>;
    /// Foto PNG de una página, tal como la dibuja iOS (con iconos). La interfaz los borra.
    fn home_preview(&self) -> Option<Vec<u8>> {
        None
    }
    /// Género de la App Store de cada app (bundle → número).
    fn genres(&self) -> Vec<(String, i64)> {
        Vec::new()
    }
    /// Tarda: el aparato tiene que medir cada app.
    fn sizes(&self) -> Result<Vec<AppSize>>;
    /// Borra la app y sus datos. Llamar solo desde `Service::uninstall`.
    fn uninstall(&self, bundle: &str) -> Result<()>;
    fn write_state(&self, payload: &Value) -> Result<()>;
    fn enable_wifi(&self) -> Result<()>;
    fn reset(&self);
}

/// Un candado envenenado solo significa que otra petición falló: los datos siguen valiendo.
fn locked<T>(mutex: &Mutex<T>) -> MutexGuard<'_, T> {
    mutex.lock().unwrap_or_else(std::sync::PoisonError::into_inner)
}

pub struct IosDevice {
    found: Found,
    lockdown: Mutex<Option<Arc<Lockdown>>>,
    idle: Mutex<Vec<Conn>>,
    icons: Mutex<HashMap<String, Vec<u8>>>,
    versions: Mutex<HashMap<String, String>>,
    disk: IconCache,
}

impl IosDevice {
    pub fn new(found: Found) -> IosDevice {
        let disk = IconCache::standard(&found.serial);
        IosDevice {
            found,
            lockdown: Mutex::default(),
            idle: Mutex::default(),
            icons: Mutex::default(),
            versions: Mutex::default(),
            disk,
        }
    }

    fn session(&self) -> Result<Arc<Lockdown>> {
        let mut slot = locked(&self.lockdown);
        if let Some(open) = slot.as_ref() {
            return Ok(open.clone());
        }
        let new = Arc::new(Lockdown::connect(&self.found)?);
        *slot = Some(new.clone());
        Ok(new)
    }

    /// Abre el servicio, hace una pregunta y cierra.
    fn service(&self, name: &str, message: &Value) -> Result<Value> {
        let run = || self.session()?.service(name)?.request(message);
        run().or_else(|_| {
            // Una escritura puede tirar la conexión Wi-Fi entera: reconectar una vez
            self.reset();
            run()
        })
    }
}

impl Device for IosDevice {
    fn serial(&self) -> String {
        self.found.serial.clone()
    }

    fn wifi(&self) -> bool {
        self.found.wifi
    }

    fn info(&self) -> Result<Info> {
        let session = self.session()?;
        let value = |key: &str| session.values.str(key).unwrap_or("").to_string();
        Ok(Info {
            udid: self.serial(),
            connection: if self.found.wifi { "Wi-Fi" } else { "cable" }.into(),
            name: value("DeviceName"),
            kind: value("DeviceClass"),
            model: models::name(session.values.str("ProductType")),
            ios: value("ProductVersion"),
        })
    }

    fn read_state(&self) -> Result<Value> {
        let message = dict([("command", "getIconState".into()), ("formatVersion", "2".into())]);
        match self.service(SPRINGBOARD, &message)? {
            state @ Value::Array(_) => Ok(state),
            _ => err("El aparato devolvió una pantalla en un formato desconocido"),
        }
    }

    fn metrics(&self) -> Result<Dict> {
        let reply = self.service(SPRINGBOARD, &command("getHomeScreenIconMetrics"))?;
        Ok(reply.as_dict().cloned().unwrap_or_default())
    }

    fn installed_apps(&self) -> Result<Installed> {
        let attributes = [
            "CFBundleIdentifier", "CFBundleDisplayName", "CFBundleName",
            "ApplicationType", "SBAppTags", "CFBundleVersion",
        ];
        let message = dict([
            ("Command", "Lookup".into()),
            (
                "ClientOptions",
                dict([
                    ("ApplicationType", "Any".into()),
                    // Sin esto no salen las apps desinstaladas temporalmente
                    ("ShowPlaceholders", true.into()),
                    ("ReturnAttributes", Value::Array(attributes.iter().map(|a| (*a).into()).collect())),
                ]),
            ),
        ]);
        let reply = self.service(INSTALLATION_PROXY, &message)?;
        let found = reply.as_dict().and_then(|d| d.get("LookupResult")).and_then(Value::as_dict);
        let mut apps = Installed::new();
        let mut versions = HashMap::new();
        for (bundle, meta) in found.map(|d| d.0.as_slice()).unwrap_or(&[]) {
            let Some(meta) = meta.as_dict() else { continue };
            if !matches!(meta.str("ApplicationType"), Some("User" | "System")) {
                continue;
            }
            let tags: HashSet<&str> = meta.array("SBAppTags").iter().filter_map(Value::as_str).collect();
            if let Some(version) = meta.str("CFBundleVersion") {
                versions.insert(bundle.clone(), version.to_string());
            }
            let name = meta.str("CFBundleDisplayName").or_else(|| meta.str("CFBundleName")).unwrap_or(bundle);
            apps.insert(
                bundle.clone(),
                AppInfo {
                    name: name.to_string(),
                    hidden: HIDDEN.contains(&bundle.as_str()) || tags.contains("hidden"),
                    removable: meta.str("ApplicationType") == Some("User"),
                },
            );
        }
        if apps.is_empty() {
            return err("No se pudo leer la lista de apps; no se puede continuar con seguridad");
        }
        *locked(&self.versions) = versions;
        Ok(apps)
    }

    fn icon(&self, bundle: &str) -> Option<Vec<u8>> {
        if let Some(data) = locked(&self.icons).get(bundle) {
            return Some(data.clone());
        }
        let version = locked(&self.versions).get(bundle).cloned();
        let data = match self.disk.read(bundle, version.as_deref(), SystemTime::now()) {
            Some(saved) => saved,
            None => {
                let idle = locked(&self.idle).pop();
                let mut conn = match idle {
                    Some(conn) => conn,
                    None => self.session().ok()?.service(SPRINGBOARD).ok()?,
                };
                let message = dict([("command", "getIconPNGData".into()), ("bundleId", bundle.into())]);
                // si falla, la conexión se descarta y la siguiente vez se abre otra
                let reply = conn.request(&message).ok()?;
                locked(&self.idle).push(conn);
                let data = reply.as_dict()?.get("pngData")?.as_data()?.to_vec();
                self.disk.write(&data, bundle, version.as_deref());
                data
            }
        };
        locked(&self.icons).insert(bundle.to_string(), data.clone());
        Some(data)
    }

    /// Con su propia conexión y sin reintentos: si un iOS no conoce la orden, no contesta, y no
    /// debe estorbar a la carga de iconos.
    fn home_preview(&self) -> Option<Vec<u8>> {
        let mut conn = self.session().ok()?.service(SPRINGBOARD).ok()?;
        conn.set_timeout(Duration::from_secs(12));
        let message =
            dict([("command", "getWallpaperPreviewImage".into()), ("wallpaperName", "homescreen".into())]);
        Some(conn.request(&message).ok()?.as_dict()?.get("pngData")?.as_data()?.to_vec())
    }

    /// iOS lo da dentro de la ficha de compra, que también trae datos de la cuenta de Apple: aquí
    /// se saca solo el género y lo demás se descarta sin guardarlo ni mostrarlo.
    fn genres(&self) -> Vec<(String, i64)> {
        let ask = || -> Option<Value> {
            let mut conn = self.session().ok()?.service(INSTALLATION_PROXY).ok()?;
            conn.set_timeout(Duration::from_secs(25));
            let attributes = Value::Array(vec!["CFBundleIdentifier".into(), "iTunesMetadata".into()]);
            let options = dict([("ApplicationType", "User".into()), ("ReturnAttributes", attributes)]);
            conn.request(&dict([("Command", "Lookup".into()), ("ClientOptions", options)])).ok()
        };
        let genre = |meta: &Value| -> Option<i64> {
            let card = match meta.as_dict()?.get("iTunesMetadata")? {
                Value::Data(raw) => crate::plist::decode(raw).ok()?,
                other => other.clone(),
            };
            card.as_dict()?.get("genreId")?.as_int()
        };
        let reply = ask();
        let found = reply.as_ref().and_then(Value::as_dict).and_then(|d| d.get("LookupResult"));
        let found = found.and_then(Value::as_dict).map(|d| d.0.as_slice()).unwrap_or(&[]);
        found.iter().filter_map(|(bundle, meta)| Some((bundle.clone(), genre(meta)?))).collect()
    }

    fn sizes(&self) -> Result<Vec<AppSize>> {
        let mut conn = self.session()?.service(INSTALLATION_PROXY)?;
        conn.set_timeout(Duration::from_secs(180)); // con 200 apps son unos 30 s
        let attributes =
            ["CFBundleIdentifier", "CFBundleDisplayName", "CFBundleName", "StaticDiskUsage", "DynamicDiskUsage"];
        let options = dict([
            ("ApplicationType", "User".into()),
            ("ReturnAttributes", Value::Array(attributes.iter().map(|a| (*a).into()).collect())),
        ]);
        let reply = conn.request(&dict([("Command", "Lookup".into()), ("ClientOptions", options)]))?;
        let found = reply.as_dict().and_then(|d| d.get("LookupResult")).and_then(Value::as_dict);
        let Some(found) = found else { return err("El aparato no ha dicho cuánto ocupan las apps") };
        let one = |(bundle, meta): &(String, Value)| {
            let meta = meta.as_dict()?;
            let name = meta.str("CFBundleDisplayName").or_else(|| meta.str("CFBundleName")).unwrap_or(bundle);
            let bytes = |key: &str| meta.get(key).and_then(Value::as_int).unwrap_or(0);
            Some(AppSize {
                bundle: bundle.clone(),
                name: name.to_string(),
                app: bytes("StaticDiskUsage"),
                data: bytes("DynamicDiskUsage"),
            })
        };
        Ok(found.0.iter().filter_map(one).collect())
    }

    fn uninstall(&self, bundle: &str) -> Result<()> {
        let mut conn = self.session()?.service(INSTALLATION_PROXY)?;
        conn.set_timeout(Duration::from_secs(60));
        conn.send(&dict([("Command", "Uninstall".into()), ("ApplicationIdentifier", bundle.into())]))?;
        // Manda avisos de progreso hasta «Complete» o un error
        for _ in 0..500 {
            let reply = conn.receive()?;
            let Some(reply) = reply.as_dict() else { continue };
            if let Some(error) = reply.str("Error") {
                return err(format!("El aparato no pudo desinstalarla: {error}"));
            }
            if reply.str("Status") == Some("Complete") {
                return Ok(());
            }
        }
        err("El aparato no terminó de desinstalar")
    }

    /// iOS muchas veces no contesta a esto: quien llama tiene que releer.
    fn write_state(&self, payload: &Value) -> Result<()> {
        let mut conn = self.session()?.service(SPRINGBOARD)?;
        conn.send(&dict([("command", "setIconState".into()), ("iconState", payload.clone())]))?;
        conn.set_timeout(Duration::from_secs(3));
        let _ = conn.receive();
        Ok(())
    }

    fn enable_wifi(&self) -> Result<()> {
        self.session()?.set_value(
            "com.apple.mobile.wireless_lockdown",
            "EnableWifiConnections",
            Value::Bool(true),
        )
    }

    fn reset(&self) {
        *locked(&self.lockdown) = None;
        locked(&self.idle).clear();
    }
}

// ---------------------------------------------------------------- aparatos de mentira

pub mod demo {
    use super::*;
    use crate::layout::{recoverable, split};

    const NAMES: &str = "Ajustes Safari Mensajes Teléfono Fotos Cámara Mapas Reloj Calendario Notas Correo \
        Música Podcasts Tiempo Cartera Salud Libros Archivos Traductor Brújula Calculadora Bolsa \
        Recordatorios Freeform Banco Compras Recetas Series Cine Radio Viajes Trenes Vuelos Hotel Pizza \
        Súper Gimnasio Correr Meditar Idiomas Ajedrez Sudoku Carreras Fútbol Granja Puzzle Chat Vídeos \
        Directos Diseño Editor Escáner";

    pub fn app(name: &str) -> Value {
        let bundle = format!("demo.{}", name.to_lowercase());
        dict([
            ("bundleIdentifier", bundle.as_str().into()),
            ("displayIdentifier", bundle.as_str().into()),
            ("displayName", name.into()),
        ])
    }

    pub struct DemoDevice {
        serial: String,
        name: String,
        kind: String,
        size: [usize; 3],
        pub state: Mutex<Value>,
        /// Para las pruebas: la primera escritura deja el orden mal.
        pub break_first_write: bool,
        pub writes: Mutex<usize>,
        removed: Mutex<HashSet<String>>,
    }

    impl DemoDevice {
        pub fn new(serial: &str, name: &str, kind: &str, columns: usize, rows: usize, dock: usize) -> Self {
            let apps: Vec<Value> = NAMES.split_whitespace().map(app).collect();
            let widget = dict([
                ("displayIdentifier", "w-1".into()),
                ("iconType", "custom".into()),
                ("gridSize", "medium".into()),
                ("displayName", "Tiempo".into()),
            ]);
            let folder = dict([
                ("displayName", "Juegos".into()),
                ("listType", "folder".into()),
                ("iconLists", Value::Array(vec![Value::Array(apps[41..45].to_vec())])),
            ]);
            let first = columns * rows - 8;
            let mut page = vec![widget];
            page.extend_from_slice(&apps[dock..dock + first]);
            let mut second = vec![folder];
            second.extend_from_slice(&apps[dock + first..41]);
            // Una página casi vacía con una carpeta de una sola app, para probar «Revisar»
            let lonely = dict([
                ("displayName", "Cosas".into()),
                ("listType", "folder".into()),
                ("iconLists", Value::Array(vec![Value::Array(vec![apps[45].clone()])])),
            ]);
            let state = Value::Array(vec![
                Value::Array(apps[..dock].to_vec()),
                Value::Array(page),
                Value::Array(second),
                Value::Array(vec![lonely, apps[46].clone()]),
            ]);
            DemoDevice {
                serial: serial.into(),
                name: name.into(),
                kind: kind.into(),
                size: [columns, rows, dock],
                state: Mutex::new(state),
                break_first_write: false,
                writes: Mutex::new(0),
                removed: Mutex::default(),
            }
        }
    }

    impl Device for DemoDevice {
        fn serial(&self) -> String {
            self.serial.clone()
        }
        fn wifi(&self) -> bool {
            true
        }
        fn info(&self) -> Result<Info> {
            Ok(Info {
                udid: self.serial(),
                connection: "demo".into(),
                name: self.name.clone(),
                kind: self.kind.clone(),
                model: format!("{} de prueba", self.kind),
                ios: "demo".into(),
            })
        }
        fn read_state(&self) -> Result<Value> {
            Ok(locked(&self.state).clone())
        }
        fn metrics(&self) -> Result<Dict> {
            let mut d = Dict::default();
            let [columns, rows, dock] = self.size;
            for (key, n) in [
                ("homeScreenIconColumns", columns),
                ("homeScreenIconRows", rows),
                ("homeScreenIconDockMaxCount", dock),
            ] {
                d.set(key, Value::Int(n as i128));
            }
            Ok(d)
        }
        fn installed_apps(&self) -> Result<Installed> {
            let removed = locked(&self.removed);
            Ok(NAMES
                .split_whitespace()
                .map(|n| {
                    let app = AppInfo { name: n.into(), hidden: false, removable: n != "Ajustes" };
                    (format!("demo.{}", n.to_lowercase()), app)
                })
                .filter(|(bundle, _)| !removed.contains(bundle))
                .collect())
        }
        fn sizes(&self) -> Result<Vec<AppSize>> {
            let removed = locked(&self.removed);
            Ok(NAMES
                .split_whitespace()
                .enumerate()
                .map(|(i, name)| {
                    let i = i as i64;
                    AppSize {
                        bundle: format!("demo.{}", name.to_lowercase()),
                        name: name.into(),
                        app: (40 + (i * 137) % 900) * 1_000_000,
                        data: (i * i * 53) % 2400 * 1_000_000,
                    }
                })
                .filter(|size| size.name != "Ajustes" && !removed.contains(&size.bundle))
                .collect())
        }
        fn uninstall(&self, bundle: &str) -> Result<()> {
            locked(&self.removed).insert(bundle.into());
            let installed = self.installed_apps()?;
            let mut state = locked(&self.state);
            let screens = split(&state)?;
            *state = recoverable(&screens, &screens, Some(&installed)).state();
            Ok(())
        }
        fn icon(&self, _: &str) -> Option<Vec<u8>> {
            None
        }
        fn genres(&self) -> Vec<(String, i64)> {
            let groups = [
                (6002, "Ajustes Safari Reloj Tiempo Traductor Brújula Calculadora Escáner"),
                (6005, "Mensajes Teléfono Correo Chat"),
                (6007, "Calendario Notas Archivos Recordatorios Freeform"),
                (6008, "Fotos Cámara Editor"),
                (6010, "Mapas"),
                (6011, "Música Radio"),
                (6016, "Podcasts Series Cine Vídeos Directos"),
                (6015, "Cartera Bolsa Banco"),
                (6013, "Salud Gimnasio Correr Meditar"),
                (6018, "Libros"),
                (6024, "Compras Súper"),
                (6023, "Recetas Pizza"),
                (6003, "Viajes Trenes Vuelos Hotel"),
                (6017, "Idiomas"),
                (6014, "Ajedrez Sudoku Carreras Fútbol Granja Puzzle"),
                (6027, "Diseño"),
            ];
            let one = |id: i64, apps: &str| -> Vec<(String, i64)> {
                apps.split(' ').map(|a| (format!("demo.{}", a.to_lowercase()), id)).collect()
            };
            groups.iter().flat_map(|(id, apps)| one(*id, apps)).collect()
        }
        fn write_state(&self, payload: &Value) -> Result<()> {
            let mut screens = split(payload)?;
            let mut writes = locked(&self.writes);
            *writes += 1;
            if self.break_first_write && *writes == 1 {
                screens.pages.reverse();
            }
            *locked(&self.state) = screens.state();
            Ok(())
        }
        fn enable_wifi(&self) -> Result<()> {
            Ok(())
        }
        fn reset(&self) {}
    }

    pub fn devices() -> Vec<DemoDevice> {
        vec![
            DemoDevice::new("demo-iphone", "iPhone de prueba", "iPhone", 4, 6, 4),
            DemoDevice::new("demo-ipad", "iPad de prueba", "iPad", 6, 5, 10),
        ]
    }
}
