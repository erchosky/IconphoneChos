//! IconphoneChos — Copyright © 2026. Todos los derechos reservados.
//! TLS con lo que trae cada sistema: se presenta nuestra identidad y se exige que el aparato
//! enseñe exactamente el certificado guardado al autorizar el ordenador.

use crate::plist::base64_decode;
use crate::{err, Result};

#[cfg(windows)]
#[path = "schannel.rs"]
mod backend;

/// Solo para probar en Mac el mismo motor que irá en Windows.
#[cfg(target_os = "macos")]
#[path = "securetransport.rs"]
mod backend;

#[cfg(not(any(windows, target_os = "macos")))]
#[path = "none.rs"]
mod backend;

pub use backend::Tls;

pub fn pem_to_der(pem: &[u8]) -> Result<Vec<u8>> {
    let text = std::str::from_utf8(pem).map_err(|_| "Certificado ilegible")?;
    base64_decode(&text.lines().filter(|l| !l.starts_with("-----")).collect::<String>())
}

/// Un elemento DER: (etiqueta, contenido, lo que viene detrás).
fn element(der: &[u8]) -> Option<(u8, &[u8], &[u8])> {
    let (&tag, rest) = der.split_first()?;
    let (&first, mut rest) = rest.split_first()?;
    let mut length = first as usize;
    if first & 0x80 != 0 {
        let bytes = (first & 0x7F) as usize;
        if bytes > 4 || bytes > rest.len() {
            return None;
        }
        length = rest[..bytes].iter().fold(0, |n, &b| n << 8 | b as usize);
        rest = &rest[bytes..];
    }
    (length <= rest.len()).then(|| (tag, &rest[..length], &rest[length..]))
}

/// La clave puede venir como PKCS#1 («RSA PRIVATE KEY») o envuelta en PKCS#8 («PRIVATE KEY»).
/// Windows solo sabe importar la primera.
pub fn pkcs1(der: Vec<u8>) -> Result<Vec<u8>> {
    let inner = || {
        let (0x30, body, _) = element(&der)? else { return None };
        let (0x02, _, after_version) = element(body)? else { return None };
        let (0x30, _, after_algorithm) = element(after_version)? else { return None };
        let (0x04, key, _) = element(after_algorithm)? else { return None };
        Some(key.to_vec())
    };
    match inner() {
        Some(key) => Ok(key),
        None if der.first() == Some(&0x30) => Ok(der),
        None => err("Clave privada ilegible"),
    }
}
