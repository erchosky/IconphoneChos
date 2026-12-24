//! IconphoneChos — Copyright © 2026. Todos los derechos reservados.
//! Iconos guardados en este ordenador para no volver a bajarlos (unos 20 MB en un iPhone lleno).

use std::fs;
use std::path::PathBuf;
use std::time::{Duration, SystemTime};

/// Luego se vuelve a pedir, por si se cambió el icono desde la propia app.
pub const LIFETIME: Duration = Duration::from_secs(7 * 24 * 3600);
/// Su dibujo cambia solo (la fecha, la hora): nunca se guardan.
const CHANGING: [&str; 2] = ["com.apple.mobilecal", "com.apple.mobiletimer"];

pub struct IconCache {
    pub folder: PathBuf,
}

fn clean(text: &str) -> String {
    text.chars().map(|c| if c.is_ascii_alphanumeric() || c == '.' || c == '-' { c } else { '_' }).collect()
}

impl IconCache {
    pub fn standard(serial: &str) -> IconCache {
        let home = || PathBuf::from(std::env::var_os("HOME").unwrap_or_default());
        let root = if cfg!(windows) {
            PathBuf::from(std::env::var_os("LOCALAPPDATA").unwrap_or_default()).join("IconphoneChos").join("cache")
        } else if cfg!(target_os = "macos") {
            home().join("Library/Caches/IconphoneChos")
        } else {
            home().join(".cache/iconphonechos")
        };
        IconCache { folder: root.join(clean(serial)) }
    }

    /// Sin versión conocida no se guarda: no sabríamos cuándo ha cambiado.
    fn file(&self, bundle: &str, version: Option<&str>) -> Option<PathBuf> {
        let version = version?;
        if CHANGING.contains(&bundle) || bundle != clean(bundle) {
            return None;
        }
        Some(self.folder.join(format!("{bundle}~{}.png", clean(version))))
    }

    pub fn read(&self, bundle: &str, version: Option<&str>, now: SystemTime) -> Option<Vec<u8>> {
        let file = self.file(bundle, version)?;
        let saved = fs::metadata(&file).ok()?.modified().ok()?;
        if now.duration_since(saved).unwrap_or_default() >= LIFETIME {
            return None;
        }
        fs::read(file).ok()
    }

    pub fn write(&self, data: &[u8], bundle: &str, version: Option<&str>) {
        let Some(file) = self.file(bundle, version) else { return };
        // si algo falla, solo se vuelve a bajar
        let _ = fs::create_dir_all(&self.folder);
        let prefix = format!("{bundle}~");
        for old in fs::read_dir(&self.folder).into_iter().flatten().flatten() {
            if old.path() != file && old.file_name().to_string_lossy().starts_with(&prefix) {
                let _ = fs::remove_file(old.path());
            }
        }
        let part = file.with_extension("part");
        if fs::write(&part, data).is_ok() {
            let _ = fs::rename(&part, &file);
        }
    }
}
