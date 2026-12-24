//! IconphoneChos — Copyright © 2026. Todos los derechos reservados.
//! Motor: usbmuxd → lockdownd → servicios del aparato. Ver docs/PROTOCOL.md.
//!
//! En Windows, usbmuxd es el servicio que instala «Dispositivos Apple» (o iTunes) y escucha en
//! 127.0.0.1:27015. El ordenador tiene que estar ya autorizado: aquí no se crean autorizaciones.

use std::io::{self, Read, Write};
use std::sync::Mutex;
use std::time::Duration;

use crate::plist::{self, dict, Dict, Value};
use crate::tls::Tls;
use crate::{err, Result};

const LABEL: &str = "iconos";
const LOCKDOWN_PORT: u16 = 62078;
const MAX_FRAME: usize = 64 * 1024 * 1024;
pub const TIMEOUT: Duration = Duration::from_secs(15);
/// La interfaz lo reconoce y ofrece instalarlo (ver `server::failure`).
pub const NO_SERVICE: &str = "No encuentro el servicio de Apple. En Windows instala «Dispositivos Apple» o iTunes.";

#[cfg(windows)]
pub type Socket = std::net::TcpStream;
#[cfg(unix)]
pub type Socket = std::os::unix::net::UnixStream;

#[cfg(windows)]
fn open_usbmux() -> io::Result<Socket> {
    std::net::TcpStream::connect_timeout(&"127.0.0.1:27015".parse().expect("dirección fija"), TIMEOUT)
}
#[cfg(unix)]
fn open_usbmux() -> io::Result<Socket> {
    Socket::connect("/var/run/usbmuxd")
}

fn lost(_: io::Error) -> String {
    "El aparato no responde. Desbloquéalo y prueba de nuevo.".into()
}

/// Conexión abierta, cifrada o no.
pub struct Conn {
    socket: Socket,
    tls: Option<Tls>,
}

impl Conn {
    pub fn usbmux() -> Result<Conn> {
        let socket = open_usbmux().map_err(|_| NO_SERVICE)?;
        let conn = Conn { socket, tls: None };
        conn.set_timeout(TIMEOUT);
        Ok(conn)
    }

    pub fn set_timeout(&self, limit: Duration) {
        let _ = self.socket.set_read_timeout(Some(limit));
        let _ = self.socket.set_write_timeout(Some(limit));
    }

    fn secure(&mut self, record: &PairRecord) -> Result<()> {
        self.tls = Some(Tls::connect(&mut self.socket, record)?);
        Ok(())
    }

    pub fn write(&mut self, data: &[u8]) -> Result<()> {
        match &mut self.tls {
            Some(tls) => tls.write_all(&mut self.socket, data),
            None => self.socket.write_all(data).map_err(lost),
        }
    }

    pub fn read(&mut self, count: usize) -> Result<Vec<u8>> {
        let mut data = vec![0; count];
        match &mut self.tls {
            Some(tls) => tls.read_exact(&mut self.socket, &mut data)?,
            None => self.socket.read_exact(&mut data).map_err(lost)?,
        }
        Ok(data)
    }

    /// Mensajes con 4 bytes de longitud por delante (lockdownd y servicios).
    pub fn send(&mut self, message: &Value) -> Result<()> {
        let body = plist::encode(message);
        let mut packet = (body.len() as u32).to_be_bytes().to_vec();
        packet.extend(body);
        self.write(&packet)
    }

    pub fn receive(&mut self) -> Result<Value> {
        let header = self.read(4)?;
        let length = u32::from_be_bytes(header.try_into().map_err(|_| "Respuesta cortada")?) as usize;
        if length > MAX_FRAME {
            return err("Respuesta demasiado grande");
        }
        plist::decode(&self.read(length)?)
    }

    pub fn request(&mut self, message: &Value) -> Result<Value> {
        self.send(message)?;
        self.receive()
    }
}

// ---------------------------------------------------------------- usbmuxd

fn mux_call(conn: &mut Conn, kind: &str, fields: Vec<(&str, Value)>) -> Result<Dict> {
    let mut message = Dict::default();
    message.set("MessageType", kind.into());
    message.set("ClientVersionString", LABEL.into());
    message.set("ProgName", LABEL.into());
    for (key, value) in fields {
        message.set(key, value);
    }
    let body = plist::encode(&Value::Dict(message));
    // Cabecera: longitud total, versión 1, tipo 8 (plist), etiqueta
    let mut packet = Vec::new();
    for word in [16 + body.len() as u32, 1, 8, 1] {
        packet.extend(word.to_le_bytes());
    }
    packet.extend(body);
    conn.write(&packet)?;
    let header = conn.read(16)?;
    let length = u32::from_le_bytes([header[0], header[1], header[2], header[3]]) as usize;
    if !(16..=MAX_FRAME).contains(&length) {
        return err("Respuesta no válida del servicio de Apple");
    }
    match plist::decode(&conn.read(length - 16)?)? {
        Value::Dict(reply) => Ok(reply),
        _ => err("Respuesta no válida del servicio de Apple"),
    }
}

#[derive(Clone, Debug, PartialEq)]
pub struct Found {
    pub id: i64,
    pub serial: String,
    pub wifi: bool,
}

pub fn list_devices() -> Result<Vec<Found>> {
    let reply = mux_call(&mut Conn::usbmux()?, "ListDevices", vec![])?;
    let mut found: Vec<Found> = Vec::new();
    for entry in reply.array("DeviceList").iter().filter_map(Value::as_dict) {
        let Some(properties) = entry.get("Properties").and_then(Value::as_dict) else { continue };
        let (Some(id), Some(serial)) =
            (entry.get("DeviceID").and_then(Value::as_int), properties.str("SerialNumber"))
        else {
            continue;
        };
        let wifi = properties.str("ConnectionType") == Some("Network");
        // Si está por cable y por Wi-Fi, gana el cable
        match found.iter_mut().find(|d| d.serial == serial) {
            Some(old) if !wifi => *old = Found { id, serial: serial.into(), wifi },
            Some(_) => {}
            None => found.push(Found { id, serial: serial.into(), wifi }),
        }
    }
    found.sort_by(|a, b| a.serial.cmp(&b.serial));
    Ok(found)
}

/// Túnel hasta un puerto del aparato.
fn open_port(device_id: i64, port: u16) -> Result<Conn> {
    let mut conn = Conn::usbmux()?;
    // el puerto va con los bytes en orden de red
    let swapped = u16::from_ne_bytes(port.to_be_bytes());
    let reply = mux_call(
        &mut conn,
        "Connect",
        vec![("DeviceID", Value::Int(device_id.into())), ("PortNumber", Value::Int(swapped.into()))],
    )?;
    if reply.get("Number").and_then(Value::as_int) != Some(0) {
        return err("No se pudo conectar con el aparato");
    }
    Ok(conn)
}

// ---------------------------------------------------------------- autorización

/// La que creó Finder o «Dispositivos Apple» al pulsar «Confiar».
pub struct PairRecord {
    pub host_id: String,
    pub system_buid: String,
    /// PEM
    pub host_certificate: Vec<u8>,
    /// PEM
    pub host_key: Vec<u8>,
    /// PEM
    pub device_certificate: Vec<u8>,
}

impl PairRecord {
    fn load(serial: &str) -> Result<PairRecord> {
        const UNTRUSTED: &str = "Este ordenador aún no está autorizado. Conecta el cable, desbloquea el \
                                 aparato, pulsa «Confiar» y busca de nuevo.";
        let reply =
            mux_call(&mut Conn::usbmux()?, "ReadPairRecord", vec![("PairRecordID", serial.into())])?;
        let data = reply.get("PairRecordData").and_then(Value::as_data).ok_or(UNTRUSTED)?;
        let Value::Dict(record) = plist::decode(data)? else { return err(UNTRUSTED) };
        let text = |key: &str| record.str(key).map(str::to_string).ok_or(UNTRUSTED);
        let bytes = |key: &str| record.get(key).and_then(Value::as_data).map(<[u8]>::to_vec).ok_or(UNTRUSTED);
        Ok(PairRecord {
            host_id: text("HostID")?,
            system_buid: text("SystemBUID")?,
            host_certificate: bytes("HostCertificate")?,
            host_key: bytes("HostPrivateKey")?,
            device_certificate: bytes("DeviceCertificate")?,
        })
    }
}

// ---------------------------------------------------------------- lockdownd

/// Sesión autorizada y cifrada con un aparato.
pub struct Lockdown {
    device_id: i64,
    record: PairRecord,
    conn: Mutex<Conn>,
    pub values: Dict,
}

fn ask(conn: &mut Conn, fields: Vec<(&str, Value)>) -> Result<Dict> {
    let mut message = Dict::default();
    message.set("Label", LABEL.into());
    for (key, value) in fields {
        message.set(key, value);
    }
    let Value::Dict(reply) = conn.request(&Value::Dict(message))? else {
        return err("Respuesta no válida del aparato");
    };
    match reply.str("Error") {
        Some("PasswordProtected") => err("El aparato está bloqueado. Desbloquéalo y prueba de nuevo."),
        Some("InvalidHostID" | "PairingDialogResponsePending" | "UserDeniedPairing") => {
            err("El aparato ya no confía en este ordenador; vuelve a autorizarlo con cable.")
        }
        Some(other) => err(format!("El aparato rechazó la petición: {other}")),
        None => Ok(reply),
    }
}

impl Lockdown {
    pub fn connect(device: &Found) -> Result<Lockdown> {
        let record = PairRecord::load(&device.serial)?;
        let mut conn = open_port(device.id, LOCKDOWN_PORT)?;
        let session = ask(
            &mut conn,
            vec![
                ("Request", "StartSession".into()),
                ("HostID", record.host_id.as_str().into()),
                ("SystemBUID", record.system_buid.as_str().into()),
            ],
        )?;
        if session.get("EnableSessionSSL") == Some(&Value::Bool(true)) {
            conn.secure(&record)?;
        }
        let values = ask(&mut conn, vec![("Request", "GetValue".into())])?
            .get("Value")
            .and_then(Value::as_dict)
            .cloned()
            .unwrap_or_default();
        Ok(Lockdown { device_id: device.id, record, conn: Mutex::new(conn), values })
    }

    fn ask(&self, fields: Vec<(&str, Value)>) -> Result<Dict> {
        let mut conn = self.conn.lock().map_err(|_| "Conexión rota")?;
        ask(&mut conn, fields)
    }

    pub fn set_value(&self, domain: &str, key: &str, value: Value) -> Result<()> {
        self.ask(vec![
            ("Request", "SetValue".into()),
            ("Domain", domain.into()),
            ("Key", key.into()),
            ("Value", value),
        ])?;
        Ok(())
    }

    pub fn service(&self, name: &str) -> Result<Conn> {
        let reply = self.ask(vec![("Request", "StartService".into()), ("Service", name.into())])?;
        let port = reply
            .get("Port")
            .and_then(Value::as_int)
            .and_then(|p| u16::try_from(p).ok())
            .ok_or_else(|| format!("No se pudo abrir {name}"))?;
        let mut conn = open_port(self.device_id, port)?;
        if reply.get("EnableServiceSSL") == Some(&Value::Bool(true)) {
            conn.secure(&self.record)?;
        }
        Ok(conn)
    }
}

/// `dict` con un solo comando, que es lo que piden casi todos los servicios.
pub fn command(name: &str) -> Value {
    dict([("command", name.into())])
}
