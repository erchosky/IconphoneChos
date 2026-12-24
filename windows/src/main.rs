//! IconphoneChos — Copyright © 2026. Todos los derechos reservados.

use std::net::TcpListener;
use std::sync::Arc;

use iconos::{server, service, system};

fn main() {
    let mut demo = false;
    let mut open = true;
    let mut port = 0u16;
    let mut args = std::env::args().skip(1);
    while let Some(arg) = args.next() {
        match arg.as_str() {
            "--demo" => demo = true,
            "--no-open" => open = false,
            "--port" => port = args.next().and_then(|p| p.parse().ok()).unwrap_or(0),
            _ => {
                println!("Uso: IconphoneChos [--demo] [--no-open] [--port N]");
                return;
            }
        }
    }
    let token = std::env::var("ICONOS_TOKEN").ok().filter(|t| !t.is_empty()).unwrap_or_else(system::token);
    let listener = match TcpListener::bind(("127.0.0.1", port)) {
        Ok(listener) => listener,
        Err(error) => {
            eprintln!("No se pudo arrancar: {error}");
            std::process::exit(1);
        }
    };
    let actual = listener.local_addr().map(|a| a.port()).unwrap_or(port);
    let url = format!("http://127.0.0.1:{actual}/#t={token}");
    println!("IconphoneChos está en marcha: {url}\nCierra esta ventana (o pulsa Ctrl+C) para salir.");
    if open {
        system::open_window(&url);
    }
    // las pruebas con aparatos de mentira no se mezclan con las copias de verdad
    let data = if demo { std::env::temp_dir().join("iconphonechos-demo") } else { service::data_dir() };
    server::serve(listener, Arc::new(service::Service::new(demo, data)), token);
}
