# Iconos — Copyright © 2026. Todos los derechos reservados.
"""Arranca la app: servidor local + ventana del navegador sin barras."""

from __future__ import annotations

import argparse
import os
import secrets
import shutil
import subprocess
import webbrowser
from pathlib import Path

from .server import Server
from .service import Service


def open_window(url: str) -> None:
    """En Windows, Edge viene de serie y puede abrir una ventana sin barras."""
    if os.name == "nt":
        edge = shutil.which("msedge")
        for base in ("ProgramFiles(x86)", "ProgramFiles"):
            candidate = Path(os.environ.get(base, "")) / "Microsoft/Edge/Application/msedge.exe"
            if not edge and candidate.is_file():
                edge = str(candidate)
        if edge:
            subprocess.Popen([edge, f"--app={url}"])
            return
    webbrowser.open(url)


def main() -> None:
    parser = argparse.ArgumentParser(prog="iconos", description="Ordena los iconos de tu iPhone o iPad")
    parser.add_argument("--demo", action="store_true", help="aparatos de mentira, sin conectar nada")
    parser.add_argument("--no-open", action="store_true", help="no abrir nada; solo mostrar la dirección")
    parser.add_argument("--port", type=int, default=0)
    args = parser.parse_args()

    token = os.environ.get("ICONOS_TOKEN") or secrets.token_urlsafe(24)
    server = Server(Service(demo=args.demo), token, args.port)
    url = f"http://127.0.0.1:{server.server_port}/#t={token}"
    print(f"IconphoneChos está en marcha: {url}\nCierra esta ventana (o pulsa Ctrl+C) para salir.", flush=True)
    if not args.no_open:
        open_window(url)
    try:
        server.serve_forever()
    except KeyboardInterrupt:
        pass


if __name__ == "__main__":
    main()
