# Iconos — Copyright © 2026. Todos los derechos reservados.
"""Servidor local hecho solo con la biblioteca estándar.

Escucha en 127.0.0.1 y exige una clave que cambia en cada arranque.
"""

from __future__ import annotations

import asyncio
import json
import threading
from http.server import BaseHTTPRequestHandler, ThreadingHTTPServer
from pathlib import Path
from urllib.parse import parse_qs, urlsplit

from .device import DeviceError
from .layout import LayoutError
from .service import Service

WEB = Path(__file__).parent / "web"
STATIC = {
    "/": ("index.html", "text/html; charset=utf-8"),
    **{
        f"/{name}.js": (f"{name}.js", "text/javascript; charset=utf-8")
        for name in ("model", "store", "stage", "drag", "panels", "extras", "app")
    },
    "/style.css": ("style.css", "text/css; charset=utf-8"),
}
MAX_BODY = 4 * 1024 * 1024


class Server(ThreadingHTTPServer):
    daemon_threads = True

    def __init__(self, service: Service, token: str, port: int = 0):
        super().__init__(("127.0.0.1", port), Handler)
        self.service, self.token = service, token
        # Un único bucle asyncio para todas las conexiones con los aparatos
        self.loop = asyncio.new_event_loop()
        threading.Thread(target=self.loop.run_forever, daemon=True).start()

    def run(self, coroutine):
        return asyncio.run_coroutine_threadsafe(coroutine, self.loop).result()


class Handler(BaseHTTPRequestHandler):
    server: Server

    def log_message(self, *args) -> None:  # sin registro: la clave va en algunas direcciones
        pass

    def reply(self, status: int, body: bytes, kind: str, cache: str = "no-store") -> None:
        self.send_response(status)
        self.send_header("Content-Type", kind)
        self.send_header("Content-Length", str(len(body)))
        self.send_header("Cache-Control", cache)
        self.send_header("X-Content-Type-Options", "nosniff")
        self.end_headers()
        self.wfile.write(body)

    def json(self, data, status: int = 200) -> None:
        self.reply(status, json.dumps(data).encode(), "application/json")

    def allowed(self, path: str, query: dict) -> bool:
        # Comprobar Host evita que una web ajena llegue aquí con trucos de DNS
        host = (self.headers.get("Host") or "").rsplit(":", 1)[0]
        if host not in ("127.0.0.1", "localhost"):
            self.json({"error": "host no permitido"}, 403)
            return False
        given = self.headers.get("X-Token") or query.get("t", [""])[0]
        if path.startswith("/api/") and given != self.server.token:
            self.json({"error": "clave incorrecta"}, 403)
            return False
        return True

    def handle_api(self, call) -> None:
        try:
            call()
        except (DeviceError, LayoutError) as exc:
            self.json({"error": str(exc)}, 409)
        except Exception as exc:  # que la interfaz vea el fallo en vez de quedarse colgada
            self.json({"error": f"Error interno: {type(exc).__name__}: {exc}"}, 500)

    def do_GET(self) -> None:
        url = urlsplit(self.path)
        query = parse_qs(url.query)
        if not self.allowed(url.path, query):
            return
        if url.path in STATIC:
            name, kind = STATIC[url.path]
            return self.reply(200, (WEB / name).read_bytes(), kind)

        def api() -> None:
            service, run = self.server.service, self.server.run
            if url.path == "/api/devices":
                return self.json(run(service.list()))
            if url.path == "/api/icon":
                device = service.device(query.get("serial", [""])[0])
                data = run(device.icon(query.get("bundle", [""])[0]))
                if data:
                    return self.reply(200, data, "image/png", "max-age=3600")
            self.json({"error": "no existe"}, 404)

        self.handle_api(api)

    def do_POST(self) -> None:
        url = urlsplit(self.path)
        if not self.allowed(url.path, parse_qs(url.query)):
            return

        def api() -> None:
            length = int(self.headers.get("Content-Length") or 0)
            if length > MAX_BODY:
                return self.json({"error": "petición demasiado grande"}, 413)
            body = json.loads(self.rfile.read(length) or b"{}")
            service, run = self.server.service, self.server.run
            serial = str(body.get("serial", ""))
            if url.path == "/api/load":
                return self.json(run(service.load(serial)))
            if url.path == "/api/apply":
                return self.json(run(service.apply(serial, body.get("layout") or {})))
            if url.path == "/api/restore":
                return self.json(run(service.restore(serial, str(body.get("name", "")))))
            if url.path == "/api/backups":
                return self.json(service.backups(serial))
            if url.path == "/api/wifi":
                run(service.device(serial).enable_wifi())
                return self.json({"ok": True})
            self.json({"error": "no existe"}, 404)

        self.handle_api(api)
