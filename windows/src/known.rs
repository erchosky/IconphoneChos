//! IconphoneChos — Copyright © 2026. Todos los derechos reservados.
//! Las apps que ya se han visto en un aparato. Las demás son nuevas.
//! Es el mismo archivo que `KnownApps` en `mac/Sources/IconosCore/Cleanup.swift`.

use std::collections::BTreeSet;
use std::path::{Path, PathBuf};

use crate::plist::{self, Value};
use crate::Result;

pub struct KnownApps {
    file: PathBuf,
}

impl KnownApps {
    pub fn new(root: &Path, serial: &str) -> KnownApps {
        KnownApps { file: root.join("known").join(format!("{}.plist", crate::shelf::safe(serial))) }
    }

    /// Nada si es la primera vez que se ve el aparato.
    pub fn read(&self) -> Option<BTreeSet<String>> {
        let content = plist::decode(&std::fs::read(&self.file).ok()?).ok()?;
        Some(content.as_array()?.iter().filter_map(Value::as_str).map(str::to_string).collect())
    }

    pub fn write(&self, apps: &BTreeSet<String>) -> Result<()> {
        let content = plist::encode(&Value::Array(apps.iter().map(|b| b.as_str().into()).collect()));
        let part = self.file.with_extension("part");
        std::fs::create_dir_all(self.file.parent().unwrap_or(Path::new(".")))
            .and_then(|()| std::fs::write(&part, content))
            .and_then(|()| std::fs::rename(&part, &self.file))
            .map_err(|e| format!("No se pudo guardar qué apps ya has visto: {e}"))
    }
}
