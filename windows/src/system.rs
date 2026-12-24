//! IconphoneChos — Copyright © 2026. Todos los derechos reservados.
//! Las pocas cosas que Rust no trae: azar seguro, hora local y abrir la ventana.

use std::process::Command;
use std::time::{SystemTime, UNIX_EPOCH};

use crate::{err, Result};

#[cfg(windows)]
mod os {
    #[link(name = "bcrypt")]
    extern "system" {
        fn BCryptGenRandom(algorithm: *mut u8, buffer: *mut u8, length: u32, flags: u32) -> i32;
    }
    #[repr(C)]
    #[derive(Default)]
    struct SystemTime {
        year: u16,
        month: u16,
        weekday: u16,
        day: u16,
        hour: u16,
        minute: u16,
        second: u16,
        milliseconds: u16,
    }
    #[link(name = "kernel32")]
    extern "system" {
        fn GetLocalTime(time: *mut SystemTime);
    }

    pub fn random(buffer: &mut [u8]) -> bool {
        // 2 = usar el generador preferido del sistema
        unsafe { BCryptGenRandom(std::ptr::null_mut(), buffer.as_mut_ptr(), buffer.len() as u32, 2) == 0 }
    }

    /// Año, mes, día, hora, minuto y segundo de aquí.
    pub fn local_time(_: i64) -> [i64; 6] {
        let mut t = SystemTime::default();
        unsafe { GetLocalTime(&mut t) };
        [t.year, t.month, t.day, t.hour, t.minute, t.second].map(i64::from)
    }
}

#[cfg(unix)]
mod os {
    use std::io::Read;

    #[repr(C)]
    struct Tm {
        fields: [i32; 9],
        offset: i64,
        zone: *const u8,
    }
    extern "C" {
        fn localtime_r(time: *const i64, result: *mut Tm) -> *mut Tm;
    }

    pub fn random(buffer: &mut [u8]) -> bool {
        std::fs::File::open("/dev/urandom").and_then(|mut f| f.read_exact(buffer)).is_ok()
    }

    pub fn local_time(now: i64) -> [i64; 6] {
        let mut t = Tm { fields: [0; 9], offset: 0, zone: std::ptr::null() };
        unsafe { localtime_r(&now, &mut t) };
        let [second, minute, hour, day, month, year, ..] = t.fields.map(i64::from);
        [year + 1900, month + 1, day, hour, minute, second]
    }
}

/// Clave de 48 letras para que nadie más en el ordenador use el servidor.
pub fn token() -> String {
    let mut bytes = [0u8; 24];
    assert!(os::random(&mut bytes), "el sistema no da números al azar");
    bytes.iter().map(|b| format!("{b:02x}")).collect()
}

/// «AAAAMMDD-HHMMSS-micros», como las copias de la versión anterior.
pub fn stamp() -> String {
    let now = SystemTime::now().duration_since(UNIX_EPOCH).unwrap_or_default();
    let [y, mo, d, h, mi, s] = os::local_time(now.as_secs() as i64);
    format!("{y:04}{mo:02}{d:02}-{h:02}{mi:02}{s:02}-{:06}", now.subsec_micros())
}

/// Segundos desde 2001, que es como cuentan las fechas los plist.
pub fn since_2001() -> f64 {
    SystemTime::now().duration_since(UNIX_EPOCH).unwrap_or_default().as_secs() as f64 - 978_307_200.0
}

/// En Windows, Edge viene de serie y abre una ventana sin barras.
pub fn open_window(url: &str) {
    if cfg!(windows) {
        for base in ["ProgramFiles(x86)", "ProgramFiles"] {
            let Some(base) = std::env::var_os(base) else { continue };
            let edge = std::path::PathBuf::from(base).join("Microsoft/Edge/Application/msedge.exe");
            if edge.is_file() && Command::new(edge).arg(format!("--app={url}")).spawn().is_ok() {
                return;
            }
        }
        let _ = Command::new("rundll32").args(["url.dll,FileProtocolHandler", url]).spawn();
    } else {
        let _ = Command::new("open").arg(url).spawn();
    }
}

/// La ficha de «Dispositivos Apple» en la Microsoft Store. Solo la abre: instalar lo decide la persona.
/// No se mete dentro del `.exe`: la licencia de iTunes prohíbe repartirlo y así se actualiza solo.
pub fn open_store() -> Result<()> {
    if !cfg!(windows) {
        return err("«Dispositivos Apple» solo hace falta en Windows.");
    }
    let page = "ms-windows-store://pdp/?ProductId=9NP83LWLPZ9K";
    match Command::new("rundll32").args(["url.dll,FileProtocolHandler", page]).spawn() {
        Ok(_) => Ok(()),
        Err(error) => err(format!("No se pudo abrir la Microsoft Store: {error}")),
    }
}
