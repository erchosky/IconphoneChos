//! IconphoneChos — Copyright © 2026. Todos los derechos reservados.
//! TLS de macOS. **Solo para probar en un Mac** el motor de la versión de Windows.

use std::ffi::c_void;
use std::io::Write as _;
use std::os::fd::AsRawFd;
use std::os::unix::fs::DirBuilderExt;
use std::process::{Command, Stdio};
use std::sync::Mutex;

use super::pem_to_der;
use crate::engine::{PairRecord, Socket};
use crate::{err, Result};

type Ref = *const c_void;
type ReadFn = extern "C" fn(*const c_void, *mut u8, *mut usize) -> i32;
type WriteFn = extern "C" fn(*const c_void, *const u8, *mut usize) -> i32;

#[link(name = "Security", kind = "framework")]
extern "C" {
    fn SSLCreateContext(allocator: Ref, side: i32, kind: i32) -> Ref;
    fn SSLSetIOFuncs(context: Ref, read: ReadFn, write: WriteFn) -> i32;
    fn SSLSetConnection(context: Ref, connection: *const c_void) -> i32;
    fn SSLSetSessionOption(context: Ref, option: i32, value: u8) -> i32;
    fn SSLSetCertificate(context: Ref, certificates: Ref) -> i32;
    fn SSLHandshake(context: Ref) -> i32;
    fn SSLCopyPeerTrust(context: Ref, trust: *mut Ref) -> i32;
    fn SSLRead(context: Ref, data: *mut u8, length: usize, done: *mut usize) -> i32;
    fn SSLWrite(context: Ref, data: *const u8, length: usize, done: *mut usize) -> i32;
    fn SecTrustCopyCertificateChain(trust: Ref) -> Ref;
    fn SecCertificateCopyData(certificate: Ref) -> Ref;
    fn SecPKCS12Import(data: Ref, options: Ref, items: *mut Ref) -> i32;
    static kSecImportExportPassphrase: Ref;
    static kSecImportItemIdentity: Ref;
    static kSecImportToMemoryOnly: Ref;
}

#[link(name = "CoreFoundation", kind = "framework")]
extern "C" {
    fn CFRelease(object: Ref);
    fn CFDataCreate(allocator: Ref, bytes: *const u8, length: isize) -> Ref;
    fn CFDataGetBytePtr(data: Ref) -> *const u8;
    fn CFDataGetLength(data: Ref) -> isize;
    fn CFStringCreateWithBytes(allocator: Ref, bytes: *const u8, length: isize, encoding: u32, external: u8) -> Ref;
    fn CFArrayCreate(allocator: Ref, values: *const Ref, count: isize, callbacks: *const c_void) -> Ref;
    fn CFArrayGetValueAtIndex(array: Ref, index: isize) -> Ref;
    fn CFDictionaryCreate(
        allocator: Ref,
        keys: *const Ref,
        values: *const Ref,
        count: isize,
        key_callbacks: *const c_void,
        value_callbacks: *const c_void,
    ) -> Ref;
    fn CFDictionaryGetValue(dictionary: Ref, key: Ref) -> Ref;
    static kCFTypeArrayCallBacks: [u8; 0];
    static kCFTypeDictionaryKeyCallBacks: [u8; 0];
    static kCFTypeDictionaryValueCallBacks: [u8; 0];
    static kCFBooleanTrue: Ref;
}

extern "C" {
    fn recv(socket: i32, buffer: *mut u8, length: usize, flags: i32) -> isize;
    fn send(socket: i32, buffer: *const u8, length: usize, flags: i32) -> isize;
}

const PEER_AUTH_COMPLETED: i32 = -9841;
const CLIENT_CERT_REQUESTED: i32 = -9842;
const WOULD_BLOCK: i32 = -9803;
const CLOSED_ABORT: i32 = -9806;
const LOST: &str = "El aparato no responde. Desbloquéalo y prueba de nuevo.";

extern "C" fn read_socket(connection: *const c_void, data: *mut u8, length: *mut usize) -> i32 {
    // SAFETY: `connection` es el descriptor guardado en `Tls`; `data` tiene `*length` bytes.
    unsafe {
        let socket = *connection.cast::<i32>();
        let wanted = *length;
        let mut done = 0;
        while done < wanted {
            let got = recv(socket, data.add(done), wanted - done, 0);
            if got <= 0 {
                *length = done;
                return CLOSED_ABORT;
            }
            done += got as usize;
        }
        0
    }
}

extern "C" fn write_socket(connection: *const c_void, data: *const u8, length: *mut usize) -> i32 {
    // SAFETY: igual que al leer.
    unsafe {
        let socket = *connection.cast::<i32>();
        let wanted = *length;
        let mut done = 0;
        while done < wanted {
            let sent = send(socket, data.add(done), wanted - done, 0);
            if sent <= 0 {
                *length = done;
                return CLOSED_ABORT;
            }
            done += sent as usize;
        }
        0
    }
}

/// La identidad (certificado + clave) solo en memoria, como en la app de Mac.
fn identity(record: &PairRecord) -> Result<Ref> {
    static CACHE: Mutex<Vec<(String, usize)>> = Mutex::new(Vec::new());
    let mut cache = CACHE.lock().unwrap_or_else(std::sync::PoisonError::into_inner);
    if let Some((_, known)) = cache.iter().find(|(id, _)| *id == record.host_id) {
        return Ok(*known as Ref);
    }
    let folder = std::env::temp_dir().join(format!("iconos-{}", crate::system::token()));
    std::fs::DirBuilder::new().mode(0o700).create(&folder).map_err(|e| e.to_string())?;
    let password = crate::system::token();
    let bundle = std::fs::write(folder.join("c.pem"), &record.host_certificate)
        .and_then(|()| std::fs::write(folder.join("k.pem"), &record.host_key))
        .and_then(|()| {
            Command::new("/usr/bin/openssl")
                .args(["pkcs12", "-export", "-in", "c.pem", "-inkey", "k.pem", "-out", "i.p12", "-passout", "env:P12"])
                .env("P12", &password)
                .current_dir(&folder)
                .stderr(Stdio::null())
                .status()
        })
        .and_then(|_| std::fs::read(folder.join("i.p12")));
    let _ = std::fs::remove_dir_all(&folder);
    let bundle = bundle.map_err(|_| "No se pudo usar la autorización de este Mac")?;

    // SAFETY: objetos de CoreFoundation recién creados y claves constantes del sistema.
    unsafe {
        let data = CFDataCreate(std::ptr::null(), bundle.as_ptr(), bundle.len() as isize);
        let text = CFStringCreateWithBytes(std::ptr::null(), password.as_ptr(), password.len() as isize, 0x0800_0100, 0);
        let keys = [kSecImportExportPassphrase, kSecImportToMemoryOnly];
        let values = [text, kCFBooleanTrue];
        let options = CFDictionaryCreate(
            std::ptr::null(),
            keys.as_ptr(),
            values.as_ptr(),
            2,
            kCFTypeDictionaryKeyCallBacks.as_ptr().cast(),
            kCFTypeDictionaryValueCallBacks.as_ptr().cast(),
        );
        let mut items: Ref = std::ptr::null();
        if SecPKCS12Import(data, options, &mut items) != 0 || items.is_null() {
            return err("No se pudo usar la autorización de este Mac");
        }
        let identity = CFDictionaryGetValue(CFArrayGetValueAtIndex(items, 0), kSecImportItemIdentity);
        if identity.is_null() {
            return err("No se pudo usar la autorización de este Mac");
        }
        cache.push((record.host_id.clone(), identity as usize));
        Ok(identity)
    }
}

pub struct Tls {
    context: Ref,
    // SecureTransport guarda un puntero a este número: no puede moverse
    _socket: Box<i32>,
}

// SAFETY: cada conexión la usa un solo hilo a la vez (va dentro de un `Mutex` o se entrega entera).
unsafe impl Send for Tls {}

impl Drop for Tls {
    fn drop(&mut self) {
        // SAFETY: el contexto es nuestro.
        unsafe { CFRelease(self.context) }
    }
}

impl Tls {
    pub fn connect(socket: &mut Socket, record: &PairRecord) -> Result<Tls> {
        let expected = pem_to_der(&record.device_certificate)?;
        let identity = identity(record)?;
        socket.flush().map_err(|_| LOST)?;
        let number = Box::new(socket.as_raw_fd());
        // SAFETY: contexto nuevo, funciones de E/S válidas y un descriptor que vive en `Tls`.
        unsafe {
            let context = SSLCreateContext(std::ptr::null(), 1, 0);
            if context.is_null() {
                return err("No se pudo iniciar el cifrado");
            }
            let tls = Tls { context, _socket: number };
            SSLSetIOFuncs(context, read_socket, write_socket);
            SSLSetConnection(context, std::ptr::from_ref::<i32>(&tls._socket).cast());
            SSLSetSessionOption(context, 0, 1); // parar para comprobar nosotros el certificado
            let list = [identity];
            let certificates =
                CFArrayCreate(std::ptr::null(), list.as_ptr(), 1, kCFTypeArrayCallBacks.as_ptr().cast());
            SSLSetCertificate(context, certificates);
            CFRelease(certificates);

            let mut verified = false;
            loop {
                match SSLHandshake(context) {
                    0 if verified => return Ok(tls),
                    0 => return err("El aparato no se ha identificado"),
                    PEER_AUTH_COMPLETED => {
                        let mut trust: Ref = std::ptr::null();
                        SSLCopyPeerTrust(context, &mut trust);
                        if trust.is_null() {
                            return err("El aparato no se ha identificado");
                        }
                        let chain = SecTrustCopyCertificateChain(trust);
                        let data = SecCertificateCopyData(CFArrayGetValueAtIndex(chain, 0));
                        let got = std::slice::from_raw_parts(CFDataGetBytePtr(data), CFDataGetLength(data) as usize);
                        let same = got == expected;
                        CFRelease(data);
                        CFRelease(chain);
                        CFRelease(trust);
                        if !same {
                            return err("El aparato no es el que se autorizó; conexión cancelada");
                        }
                        verified = true;
                    }
                    WOULD_BLOCK | CLIENT_CERT_REQUESTED => {}
                    code => return err(format!("Falló el cifrado con el aparato (código {code})")),
                }
            }
        }
    }

    pub fn write_all(&mut self, _: &mut Socket, data: &[u8]) -> Result<()> {
        let mut offset = 0;
        while offset < data.len() {
            let mut done = 0;
            // SAFETY: tramo pendiente de `data`.
            let status = unsafe { SSLWrite(self.context, data[offset..].as_ptr(), data.len() - offset, &mut done) };
            offset += done;
            if status != 0 && !(status == WOULD_BLOCK && done > 0) {
                return err(LOST);
            }
        }
        Ok(())
    }

    pub fn read_exact(&mut self, _: &mut Socket, out: &mut [u8]) -> Result<()> {
        let mut offset = 0;
        while offset < out.len() {
            let mut done = 0;
            let wanted = out.len() - offset;
            // SAFETY: tramo pendiente de `out`.
            let status = unsafe { SSLRead(self.context, out[offset..].as_mut_ptr(), wanted, &mut done) };
            offset += done;
            if done == 0 && status != 0 {
                return err(LOST);
            }
        }
        Ok(())
    }
}
