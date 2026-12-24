//! IconphoneChos — Copyright © 2026. Todos los derechos reservados.
//! Servidor local: solo escucha en 127.0.0.1 y exige una clave que cambia en cada arranque.

use std::io::{BufRead, BufReader, Read, Write};
use std::net::{TcpListener, TcpStream};
use std::sync::Arc;
use std::time::Duration;

use crate::json::{object, Json};
use crate::service::Service;
use crate::Result;

const JS: &str = "text/javascript; charset=utf-8";
/// La misma interfaz que usaba la versión en Python, metida dentro del ejecutable.
const STATIC: [(&str, &str, &str); 9] = [
    ("/", "text/html; charset=utf-8", include_str!("../../iconos/web/index.html")),
    ("/style.css", "text/css; charset=utf-8", include_str!("../../iconos/web/style.css")),
    ("/model.js", JS, include_str!("../../iconos/web/model.js")),
    ("/store.js", JS, include_str!("../../iconos/web/store.js")),
    ("/stage.js", JS, include_str!("../../iconos/web/stage.js")),
    ("/drag.js", JS, include_str!("../../iconos/web/drag.js")),
    ("/panels.js", JS, include_str!("../../iconos/web/panels.js")),
    ("/extras.js", JS, include_str!("../../iconos/web/extras.js")),
    ("/app.js", JS, include_str!("../../iconos/web/app.js")),
];
const MAX_BODY: usize = 4 * 1024 * 1024;
const MAX_HEAD: u64 = 32 * 1024;

pub fn serve(listener: TcpListener, service: Arc<Service>, token: String) {
    let token = Arc::new(token);
    for stream in listener.incoming().flatten() {
        let (service, token) = (service.clone(), token.clone());
        std::thread::spawn(move || {
            let _ = handle(stream, &service, &token);
        });
    }
}

struct Request {
    method: String,
    path: String,
    query: String,
    host: String,
    token: String,
    body: Vec<u8>,
}

fn read_request(stream: &TcpStream) -> std::io::Result<Option<Request>> {
    let mut reader = BufReader::new(stream);
    let mut head = (&mut reader).take(MAX_HEAD);
    let mut line = String::new();
    head.read_line(&mut line)?;
    let mut parts = line.split_whitespace();
    let (Some(method), Some(target)) = (parts.next(), parts.next()) else { return Ok(None) };
    let (path, query) = target.split_once('?').unwrap_or((target, ""));
    let mut request = Request {
        method: method.into(),
        path: path.into(),
        query: query.into(),
        host: String::new(),
        token: String::new(),
        body: Vec::new(),
    };
    let mut length = 0;
    loop {
        let mut header = String::new();
        if head.read_line(&mut header)? == 0 {
            return Ok(None);
        }
        if header.trim().is_empty() {
            break;
        }
        let Some((name, value)) = header.split_once(':') else { continue };
        let value = value.trim();
        match name.to_ascii_lowercase().as_str() {
            "host" => request.host = value.into(),
            "x-token" => request.token = value.into(),
            "content-length" => length = value.parse().unwrap_or(usize::MAX),
            _ => {}
        }
    }
    if length > MAX_BODY {
        return Ok(None);
    }
    request.body = vec![0; length];
    reader.read_exact(&mut request.body)?;
    Ok(Some(request))
}

fn decode_percent(text: &str) -> String {
    let bytes = text.as_bytes();
    let mut out = Vec::with_capacity(bytes.len());
    let mut at = 0;
    while at < bytes.len() {
        let hex = (bytes[at] == b'%')
            .then(|| text.get(at + 1..at + 3).and_then(|h| u8::from_str_radix(h, 16).ok()))
            .flatten();
        match hex {
            Some(byte) => {
                out.push(byte);
                at += 3;
            }
            None => {
                out.push(if bytes[at] == b'+' { b' ' } else { bytes[at] });
                at += 1;
            }
        }
    }
    String::from_utf8_lossy(&out).into_owned()
}

fn parameter(query: &str, name: &str) -> String {
    query
        .split('&')
        .filter_map(|pair| pair.split_once('='))
        .find(|(key, _)| *key == name)
        .map(|(_, value)| decode_percent(value))
        .unwrap_or_default()
}

fn reply(
    mut stream: &TcpStream,
    status: u16,
    kind: &str,
    cache: &str,
    body: &[u8],
) -> std::io::Result<()> {
    let mut packet = format!(
        "HTTP/1.1 {status} {}\r\nContent-Type: {kind}\r\nContent-Length: {}\r\n\
         Cache-Control: {cache}\r\nX-Content-Type-Options: nosniff\r\nConnection: close\r\n\r\n",
        if status == 200 { "OK" } else { "Error" },
        body.len()
    )
    .into_bytes();
    // todo en un solo envío: a trozos, Windows y macOS pueden retrasar cada respuesta
    packet.extend_from_slice(body);
    stream.write_all(&packet)
}

fn reply_json(stream: &TcpStream, status: u16, data: &Json) -> std::io::Result<()> {
    reply(stream, status, "application/json", "no-store", data.text().as_bytes())
}

pub fn failure(message: &str) -> Json {
    if message == crate::engine::NO_SERVICE {
        return object([("error", message.into()), ("code", "no-service".into())]);
    }
    object([("error", message.into())])
}

fn handle(stream: TcpStream, service: &Service, token: &str) -> std::io::Result<()> {
    stream.set_read_timeout(Some(Duration::from_secs(30)))?;
    let Some(request) = read_request(&stream)? else { return Ok(()) };
    // Comprobar Host evita que una web ajena llegue aquí con trucos de DNS
    let host = request.host.rsplit_once(':').map_or(request.host.as_str(), |(h, _)| h);
    if host != "127.0.0.1" && host != "localhost" {
        return reply_json(&stream, 403, &failure("host no permitido"));
    }
    let Some(call) = request.path.strip_prefix("/api/") else {
        return match STATIC.iter().find(|(path, _, _)| *path == request.path) {
            Some((_, kind, body)) if request.method == "GET" => {
                reply(&stream, 200, kind, "no-store", body.as_bytes())
            }
            _ => reply_json(&stream, 404, &failure("no existe")),
        };
    };
    let given =
        if request.token.is_empty() { parameter(&request.query, "t") } else { request.token.clone() };
    if given != token {
        return reply_json(&stream, 403, &failure("clave incorrecta"));
    }

    if request.method == "GET" && (call == "icon" || call == "wallpaper") {
        let device = service.device(&parameter(&request.query, "serial")).ok();
        // el fondo puede ser una foto personal: que el navegador no lo guarde
        let (found, cache) = if call == "icon" {
            (device.and_then(|d| d.icon(&parameter(&request.query, "bundle"))), "max-age=3600")
        } else {
            (device.and_then(|d| d.home_preview()), "no-store")
        };
        return match found {
            Some(png) => reply(&stream, 200, "image/png", cache, &png),
            None => reply_json(&stream, 404, &failure("no existe")),
        };
    }
    match answer(service, &request, call) {
        Some(Ok(data)) => reply_json(&stream, 200, &data),
        Some(Err(message)) => reply_json(&stream, 409, &failure(&message)),
        None => reply_json(&stream, 404, &failure("no existe")),
    }
}

fn answer(service: &Service, request: &Request, call: &str) -> Option<Result<Json>> {
    if request.method == "GET" {
        return (call == "devices").then(|| service.list());
    }
    let body = match std::str::from_utf8(&request.body) {
        Ok("") => Json::Object(Vec::new()),
        Ok(text) => match Json::parse(text) {
            Ok(body) => body,
            Err(error) => return Some(Err(error)),
        },
        Err(_) => return Some(Err("Petición ilegible".into())),
    };
    let text = |key: &str| body.get(key).and_then(Json::str).unwrap_or("").to_string();
    let serial = text("serial");
    let layout = body.get("layout").unwrap_or(&Json::Null);
    Some(match call {
        "load" => service.load(&serial),
        "apply" => service.apply(&serial, layout),
        "restore" => service.restore(&serial, &text("name")),
        "backups" => Ok(Json::Array(service.backups(&serial).into_iter().map(Json::from).collect())),
        "genres" => service.genres(&serial),
        "layouts" => service.layouts(&serial, layout),
        "layout-save" => service.save_layout(&serial, &text("name"), &text("id"), layout),
        "layout-rename" => service.rename_layout(&serial, &text("id"), &text("name")),
        "layout-delete" => service.delete_layout(&serial, &text("id")),
        "layout-use" => service.use_layout(&serial, &text("id")),
        "layouts-foreign" => Ok(service.foreign(&serial)),
        "copy-from" => service.copy_from(&serial, &text("other")),
        "template" => service.template(&serial, &text("name"), layout),
        "template-use" => service.use_template(&serial, &text("file")),
        "seen" => service.seen(&serial, body.get("new").unwrap_or(&Json::Null)),
        "sizes" => service.sizes(&serial),
        "uninstall" => service.uninstall(&serial, &text("bundle")),
        "apple-install" => crate::system::open_store().map(|()| object([("ok", true.into())])),
        "wifi" => service
            .device(&serial)
            .and_then(|d| d.enable_wifi())
            .map(|()| object([("ok", true.into())])),
        _ => return None,
    })
}
