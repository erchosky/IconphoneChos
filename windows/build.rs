//! IconphoneChos — Copyright © 2026. Todos los derechos reservados.
//! Mete el icono en el `.exe` con la herramienta de recursos de mingw. Si no está, el programa se
//! monta igual, solo que sin icono.

use std::path::PathBuf;
use std::process::Command;

fn main() {
    println!("cargo:rerun-if-changed=icon.ico");
    println!("cargo:rerun-if-changed=../iconos/web");
    if std::env::var("CARGO_CFG_TARGET_OS").as_deref() != Ok("windows") {
        return;
    }
    let out = PathBuf::from(std::env::var("OUT_DIR").unwrap());
    let (script, object) = (out.join("icon.rc"), out.join("icon.o"));
    let icon = std::env::current_dir().unwrap().join("icon.ico");
    std::fs::write(&script, format!("1 ICON \"{}\"\n", icon.display().to_string().replace('\\', "/"))).unwrap();
    for tool in ["x86_64-w64-mingw32-windres", "windres"] {
        if Command::new(tool).arg(&script).arg(&object).status().is_ok_and(|s| s.success()) {
            println!("cargo:rustc-link-arg-bins={}", object.display());
            return;
        }
    }
    println!("cargo:warning=sin windres: el .exe se monta sin icono");
}
