//! IconphoneChos — Copyright © 2026. Todos los derechos reservados.
//! Ordena la pantalla de inicio de un iPhone o iPad. Versión para Windows.

pub mod device;
pub mod engine;
pub mod iconcache;
pub mod json;
pub mod known;
pub mod layout;
pub mod models;
pub mod plist;
pub mod server;
pub mod service;
pub mod shelf;
pub mod system;
pub mod template;
pub mod tls;

/// Los errores son el texto que verá la persona.
pub type Result<T> = std::result::Result<T, String>;

pub fn err<T>(message: impl Into<String>) -> Result<T> {
    Err(message.into())
}
