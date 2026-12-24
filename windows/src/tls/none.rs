//! IconphoneChos — Copyright © 2026. Todos los derechos reservados.
//! Sistemas sin versión de Iconos (Linux): compila, pero no puede hablar con un aparato.

use crate::engine::{PairRecord, Socket};
use crate::{err, Result};

pub struct Tls;

impl Tls {
    pub fn connect(_: &mut Socket, _: &PairRecord) -> Result<Tls> {
        err("Este sistema no está soportado")
    }
    pub fn write_all(&mut self, _: &mut Socket, _: &[u8]) -> Result<()> {
        err("Este sistema no está soportado")
    }
    pub fn read_exact(&mut self, _: &mut Socket, _: &mut [u8]) -> Result<()> {
        err("Este sistema no está soportado")
    }
}
