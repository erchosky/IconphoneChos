//! IconphoneChos — Copyright © 2026. Todos los derechos reservados.
//! TLS de Windows (SChannel).

use std::collections::HashMap;
use std::ffi::c_void;
use std::io::{Read, Write};
use std::ptr::{null, null_mut};
use std::sync::Mutex;

use super::{pem_to_der, pkcs1};
use crate::engine::{PairRecord, Socket};
use crate::{err, Result};

#[repr(C)]
#[derive(Clone, Copy, Default)]
struct SecHandle {
    lower: usize,
    upper: usize,
}

#[repr(C)]
#[derive(Clone, Copy)]
struct SecBuffer {
    length: u32,
    kind: u32,
    data: *mut u8,
}

#[repr(C)]
struct SecBufferDesc {
    version: u32,
    count: u32,
    buffers: *mut SecBuffer,
}

#[repr(C)]
struct SchannelCred {
    version: u32,
    cert_count: u32,
    certs: *const *const CertContext,
    root_store: *mut c_void,
    mapper_count: u32,
    mappers: *mut *mut c_void,
    algorithm_count: u32,
    algorithms: *mut u32,
    protocols: u32,
    min_strength: u32,
    max_strength: u32,
    session_lifespan: u32,
    flags: u32,
    cred_format: u32,
}

#[repr(C)]
struct CertContext {
    encoding: u32,
    encoded: *const u8,
    length: u32,
    info: *const c_void,
    store: *mut c_void,
}

#[repr(C)]
struct KeyProvInfo {
    container: *const u16,
    provider: *const u16,
    provider_type: u32,
    flags: u32,
    param_count: u32,
    params: *const c_void,
    key_spec: u32,
}

#[repr(C)]
#[derive(Default)]
struct StreamSizes {
    header: u32,
    trailer: u32,
    max_message: u32,
    buffers: u32,
    block: u32,
}

#[link(name = "secur32")]
extern "system" {
    fn AcquireCredentialsHandleW(
        principal: *const u16,
        package: *const u16,
        usage: u32,
        logon: *const c_void,
        auth: *const c_void,
        get_key: *const c_void,
        argument: *const c_void,
        credentials: *mut SecHandle,
        expiry: *mut i64,
    ) -> i32;
    fn InitializeSecurityContextW(
        credentials: *const SecHandle,
        context: *const SecHandle,
        target: *const u16,
        requirements: u32,
        reserved1: u32,
        representation: u32,
        input: *const SecBufferDesc,
        reserved2: u32,
        new_context: *mut SecHandle,
        output: *mut SecBufferDesc,
        attributes: *mut u32,
        expiry: *mut i64,
    ) -> i32;
    fn QueryContextAttributesW(context: *const SecHandle, attribute: u32, buffer: *mut c_void) -> i32;
    fn EncryptMessage(context: *const SecHandle, quality: u32, message: *mut SecBufferDesc, sequence: u32) -> i32;
    fn DecryptMessage(context: *const SecHandle, message: *mut SecBufferDesc, sequence: u32, quality: *mut u32) -> i32;
    fn FreeContextBuffer(buffer: *mut c_void) -> i32;
    fn DeleteSecurityContext(context: *const SecHandle) -> i32;
    fn FreeCredentialsHandle(credentials: *const SecHandle) -> i32;
}

#[link(name = "crypt32")]
extern "system" {
    fn CertCreateCertificateContext(encoding: u32, bytes: *const u8, length: u32) -> *const CertContext;
    fn CertFreeCertificateContext(context: *const CertContext) -> i32;
    fn CertSetCertificateContextProperty(context: *const CertContext, property: u32, flags: u32, data: *const c_void) -> i32;
    fn CryptDecodeObjectEx(
        encoding: u32,
        kind: *const u8,
        bytes: *const u8,
        length: u32,
        flags: u32,
        parameters: *const c_void,
        output: *mut c_void,
        output_length: *mut u32,
    ) -> i32;
}

#[link(name = "advapi32")]
extern "system" {
    fn CryptAcquireContextW(provider: *mut usize, container: *const u16, name: *const u16, kind: u32, flags: u32) -> i32;
    fn CryptImportKey(provider: usize, data: *const u8, length: u32, public_key: usize, flags: u32, key: *mut usize) -> i32;
    fn CryptDestroyKey(key: usize) -> i32;
    fn CryptReleaseContext(provider: usize, flags: u32) -> i32;
}

#[link(name = "kernel32")]
extern "system" {
    fn LocalFree(memory: *mut c_void) -> *mut c_void;
}

const X509_ENCODING: u32 = 0x0001_0001;
const RSA_PRIVATE_KEY: usize = 43;
const DECODE_ALLOC: u32 = 0x8000;
const PROV_RSA_AES: u32 = 24;
const NEW_KEYSET: u32 = 0x8;
const DELETE_KEYSET: u32 = 0x10;
const KEY_PROV_INFO: u32 = 2;
const AT_KEYEXCHANGE: u32 = 1;

const OUTBOUND: u32 = 2;
/// Validamos nosotros el certificado y no usamos credenciales de la persona.
const CRED_FLAGS: u32 = 0x8 | 0x10;
/// Orden, repetición, cifrado, credenciales propias, memoria, flujo y validación manual.
const REQUIREMENTS: u32 = 0x4 | 0x8 | 0x10 | 0x80 | 0x100 | 0x8000 | 0x8_0000;

const OK: i32 = 0;
const CONTINUE_NEEDED: i32 = 0x0009_0312;
const INCOMPLETE_CREDENTIALS: i32 = 0x0009_0320;
const INCOMPLETE_MESSAGE: i32 = 0x8009_0318_u32 as i32;

const BUFFER_EMPTY: u32 = 0;
const BUFFER_DATA: u32 = 1;
const BUFFER_TOKEN: u32 = 2;
const BUFFER_EXTRA: u32 = 5;
const BUFFER_TRAILER: u32 = 6;
const BUFFER_HEADER: u32 = 7;

const ATTRIBUTE_SIZES: u32 = 4;
const ATTRIBUTE_REMOTE_CERT: u32 = 0x53;

const LOST: &str = "El aparato no responde. Desbloquéalo y prueba de nuevo.";

fn wide(text: &str) -> Vec<u16> {
    text.encode_utf16().chain([0]).collect()
}

fn buffer(kind: u32, data: *mut u8, length: usize) -> SecBuffer {
    SecBuffer { length: length as u32, kind, data }
}

fn describe(buffers: &mut [SecBuffer]) -> SecBufferDesc {
    SecBufferDesc { version: 0, count: buffers.len() as u32, buffers: buffers.as_mut_ptr() }
}

/// Certificados ya preparados, uno por autorización (como punteros, para poder compartirlos).
static IDENTITIES: Mutex<Option<HashMap<String, usize>>> = Mutex::new(None);

/// Junta el certificado y la clave del ordenador. SChannel no sabe usar claves que solo estén
/// en memoria, así que la clave queda en el almacén de claves del usuario de Windows (la misma
/// que ya guarda Apple en el registro de autorización).
fn identity(record: &PairRecord) -> Result<*const CertContext> {
    let mut cache = IDENTITIES.lock().unwrap_or_else(std::sync::PoisonError::into_inner);
    let cache = cache.get_or_insert_with(HashMap::new);
    if let Some(&known) = cache.get(&record.host_id) {
        return Ok(known as *const CertContext);
    }
    let certificate = pem_to_der(&record.host_certificate)?;
    let key = pkcs1(pem_to_der(&record.host_key)?)?;
    let container = wide(&format!("Iconos-{}", record.host_id));
    const FAILED: &str = "Windows no pudo usar la autorización de este ordenador";

    // SAFETY: llamadas a CryptoAPI con punteros a datos que viven durante cada llamada.
    unsafe {
        let context = CertCreateCertificateContext(X509_ENCODING, certificate.as_ptr(), certificate.len() as u32);
        if context.is_null() {
            return err(FAILED);
        }
        let mut blob: *mut u8 = null_mut();
        let mut size = 0u32;
        if CryptDecodeObjectEx(
            X509_ENCODING,
            RSA_PRIVATE_KEY as *const u8,
            key.as_ptr(),
            key.len() as u32,
            DECODE_ALLOC,
            null(),
            std::ptr::addr_of_mut!(blob).cast(),
            &mut size,
        ) == 0
        {
            return err(FAILED);
        }
        let mut provider = 0usize;
        CryptAcquireContextW(&mut provider, container.as_ptr(), null(), PROV_RSA_AES, DELETE_KEYSET);
        let mut handle = 0usize;
        let imported = CryptAcquireContextW(&mut provider, container.as_ptr(), null(), PROV_RSA_AES, NEW_KEYSET) != 0
            && CryptImportKey(provider, blob, size, 0, 0, &mut handle) != 0;
        LocalFree(blob.cast());
        if handle != 0 {
            CryptDestroyKey(handle);
        }
        if provider != 0 {
            CryptReleaseContext(provider, 0);
        }
        let info = KeyProvInfo {
            container: container.as_ptr(),
            provider: null(),
            provider_type: PROV_RSA_AES,
            flags: 0,
            param_count: 0,
            params: null(),
            key_spec: AT_KEYEXCHANGE,
        };
        if !imported
            || CertSetCertificateContextProperty(context, KEY_PROV_INFO, 0, std::ptr::addr_of!(info).cast()) == 0
        {
            return err(FAILED);
        }
        cache.insert(record.host_id.clone(), context as usize);
        Ok(context)
    }
}

pub struct Tls {
    credentials: SecHandle,
    context: SecHandle,
    sizes: StreamSizes,
    /// Cifrado recibido y aún sin descifrar.
    incoming: Vec<u8>,
    /// Descifrado y aún sin entregar.
    plain: Vec<u8>,
}

impl Drop for Tls {
    fn drop(&mut self) {
        // SAFETY: los dos manejadores son nuestros y se liberan una sola vez.
        unsafe {
            if self.context.lower != 0 || self.context.upper != 0 {
                DeleteSecurityContext(&self.context);
            }
            FreeCredentialsHandle(&self.credentials);
        }
    }
}

fn receive(socket: &mut Socket, into: &mut Vec<u8>) -> Result<()> {
    let mut chunk = [0u8; 16 * 1024];
    match socket.read(&mut chunk) {
        Ok(0) | Err(_) => err(LOST),
        Ok(n) => {
            into.extend_from_slice(&chunk[..n]);
            Ok(())
        }
    }
}

impl Tls {
    pub fn connect(socket: &mut Socket, record: &PairRecord) -> Result<Tls> {
        let expected = pem_to_der(&record.device_certificate)?;
        let certificate = identity(record)?;
        let certificates = [certificate];
        let settings = SchannelCred {
            version: 4,
            cert_count: 1,
            certs: certificates.as_ptr(),
            root_store: null_mut(),
            mapper_count: 0,
            mappers: null_mut(),
            algorithm_count: 0,
            algorithms: null_mut(),
            protocols: 0,
            min_strength: 0,
            max_strength: 0,
            session_lifespan: 0,
            flags: CRED_FLAGS,
            cred_format: 0,
        };
        let package = wide("Microsoft Unified Security Protocol Provider");
        let mut tls = Tls {
            credentials: SecHandle::default(),
            context: SecHandle::default(),
            sizes: StreamSizes::default(),
            incoming: Vec::new(),
            plain: Vec::new(),
        };
        let mut expiry = 0i64;
        // SAFETY: estructuras completas y vivas durante la llamada.
        let status = unsafe {
            AcquireCredentialsHandleW(
                null(),
                package.as_ptr(),
                OUTBOUND,
                null(),
                std::ptr::addr_of!(settings).cast(),
                null(),
                null(),
                &mut tls.credentials,
                &mut expiry,
            )
        };
        if status != OK {
            return err(format!("No se pudo iniciar el cifrado (0x{status:08x})"));
        }
        tls.handshake(socket)?;
        tls.verify(&expected)?;
        Ok(tls)
    }

    fn handshake(&mut self, socket: &mut Socket) -> Result<()> {
        let mut started = false;
        let mut need_more = false;
        for _ in 0..64 {
            if need_more {
                receive(socket, &mut self.incoming)?;
            }
            let mut input = [
                buffer(BUFFER_TOKEN, self.incoming.as_mut_ptr(), self.incoming.len()),
                buffer(BUFFER_EMPTY, null_mut(), 0),
            ];
            let input_description = describe(&mut input);
            let mut output = [buffer(BUFFER_TOKEN, null_mut(), 0)];
            let mut output_description = describe(&mut output);
            let (mut attributes, mut expiry) = (0u32, 0i64);
            let existing: *const SecHandle = if started { &self.context } else { null() };
            let mut context = self.context;
            // SAFETY: los búferes apuntan a memoria viva; la salida la reserva SChannel.
            let status = unsafe {
                InitializeSecurityContextW(
                    &self.credentials,
                    existing,
                    null(),
                    REQUIREMENTS,
                    0,
                    0,
                    if started { &input_description } else { null() },
                    0,
                    &mut context,
                    &mut output_description,
                    &mut attributes,
                    &mut expiry,
                )
            };
            let mut sent = Ok(());
            if !output[0].data.is_null() {
                // SAFETY: SChannel indica el tamaño del búfer que ha reservado.
                unsafe {
                    if output[0].length > 0 {
                        sent = socket.write_all(std::slice::from_raw_parts(output[0].data, output[0].length as usize));
                    }
                    FreeContextBuffer(output[0].data.cast());
                }
            }
            sent.map_err(|_| LOST)?;
            match status {
                OK | CONTINUE_NEEDED => {
                    self.context = context;
                    // Lo que sobra pertenece al siguiente paso
                    let extra = if started && input[1].kind == BUFFER_EXTRA { input[1].length as usize } else { 0 };
                    self.incoming.drain(..self.incoming.len() - extra);
                    started = true;
                    if status == OK {
                        return Ok(());
                    }
                    need_more = self.incoming.is_empty();
                }
                INCOMPLETE_MESSAGE => need_more = true,
                INCOMPLETE_CREDENTIALS => need_more = false,
                other => return err(format!("Falló el cifrado con el aparato (0x{other:08x})")),
            }
        }
        err("El cifrado con el aparato no termina")
    }

    fn verify(&mut self, expected: &[u8]) -> Result<()> {
        let mut remote: *const CertContext = null();
        // SAFETY: pedimos el certificado remoto y lo liberamos después de compararlo.
        unsafe {
            if QueryContextAttributesW(&self.context, ATTRIBUTE_REMOTE_CERT, std::ptr::addr_of_mut!(remote).cast()) != OK
                || remote.is_null()
            {
                return err("El aparato no se ha identificado");
            }
            let same = std::slice::from_raw_parts((*remote).encoded, (*remote).length as usize) == expected;
            CertFreeCertificateContext(remote);
            if !same {
                return err("El aparato no es el que se autorizó; conexión cancelada");
            }
            let sizes = std::ptr::addr_of_mut!(self.sizes).cast();
            if QueryContextAttributesW(&self.context, ATTRIBUTE_SIZES, sizes) != OK {
                return err("Falló el cifrado con el aparato");
            }
        }
        Ok(())
    }

    pub fn write_all(&mut self, socket: &mut Socket, data: &[u8]) -> Result<()> {
        let (header, trailer) = (self.sizes.header as usize, self.sizes.trailer as usize);
        for chunk in data.chunks(self.sizes.max_message.max(1) as usize) {
            let mut packet = vec![0u8; header + chunk.len() + trailer];
            packet[header..header + chunk.len()].copy_from_slice(chunk);
            let start = packet.as_mut_ptr();
            // SAFETY: los tres tramos están dentro de `packet`.
            let mut buffers = unsafe {
                [
                    buffer(BUFFER_HEADER, start, header),
                    buffer(BUFFER_DATA, start.add(header), chunk.len()),
                    buffer(BUFFER_TRAILER, start.add(header + chunk.len()), trailer),
                    buffer(BUFFER_EMPTY, null_mut(), 0),
                ]
            };
            let mut description = describe(&mut buffers);
            // SAFETY: cifra en el mismo `packet`, que sigue vivo.
            if unsafe { EncryptMessage(&self.context, 0, &mut description, 0) } != OK {
                return err("No se pudo cifrar el mensaje");
            }
            let total = buffers[..3].iter().map(|b| b.length as usize).sum::<usize>();
            socket.write_all(&packet[..total]).map_err(|_| LOST)?;
        }
        Ok(())
    }

    pub fn read_exact(&mut self, socket: &mut Socket, out: &mut [u8]) -> Result<()> {
        while self.plain.len() < out.len() {
            self.decrypt(socket)?;
        }
        out.copy_from_slice(&self.plain[..out.len()]);
        self.plain.drain(..out.len());
        Ok(())
    }

    fn decrypt(&mut self, socket: &mut Socket) -> Result<()> {
        if self.incoming.is_empty() {
            receive(socket, &mut self.incoming)?;
        }
        loop {
            let mut buffers = [
                buffer(BUFFER_DATA, self.incoming.as_mut_ptr(), self.incoming.len()),
                buffer(BUFFER_EMPTY, null_mut(), 0),
                buffer(BUFFER_EMPTY, null_mut(), 0),
                buffer(BUFFER_EMPTY, null_mut(), 0),
            ];
            let mut description = describe(&mut buffers);
            // SAFETY: descifra en el mismo `incoming`; los resultados apuntan dentro de él.
            match unsafe { DecryptMessage(&self.context, &mut description, 0, null_mut()) } {
                OK => {
                    let mut extra = 0;
                    for part in buffers {
                        if part.kind == BUFFER_DATA {
                            // SAFETY: tramo descifrado dentro de `incoming`, aún sin tocar.
                            let data = unsafe { std::slice::from_raw_parts(part.data, part.length as usize) };
                            self.plain.extend_from_slice(data);
                        } else if part.kind == BUFFER_EXTRA {
                            extra = part.length as usize;
                        }
                    }
                    self.incoming.drain(..self.incoming.len() - extra);
                    return Ok(());
                }
                INCOMPLETE_MESSAGE => receive(socket, &mut self.incoming)?,
                _ => return err(LOST),
            }
        }
    }
}
