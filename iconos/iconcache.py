# Iconos — Copyright © 2026. Todos los derechos reservados.
"""Iconos guardados en este ordenador para no volver a bajarlos (unos 20 MB en un iPhone lleno)."""

from __future__ import annotations

import os
import re
import sys
import time
from pathlib import Path

LIFETIME = 7 * 24 * 3600  # luego se vuelve a pedir, por si se cambió el icono desde la app
CHANGING = {"com.apple.mobilecal", "com.apple.mobiletimer"}  # su dibujo cambia solo
SAFE = re.compile(r"[^A-Za-z0-9.-]")


def standard_folder(serial: str) -> Path:
    if os.name == "nt":
        root = Path(os.environ.get("LOCALAPPDATA") or Path.home()) / "IconphoneChos" / "cache"
    elif sys.platform == "darwin":
        root = Path.home() / "Library" / "Caches" / "IconphoneChos"
    else:
        root = Path.home() / ".cache" / "iconos"
    return root / SAFE.sub("_", serial)


class IconCache:
    def __init__(self, folder: Path):
        self.folder = folder

    def _file(self, bundle: str, version: str | None) -> Path | None:
        # sin versión conocida no se guarda: no sabríamos cuándo ha cambiado
        if not version or bundle in CHANGING or SAFE.search(bundle):
            return None
        return self.folder / f"{bundle}~{SAFE.sub('_', version)}.png"

    def read(self, bundle: str, version: str | None) -> bytes | None:
        path = self._file(bundle, version)
        try:
            if path is None or time.time() - path.stat().st_mtime >= LIFETIME:
                return None
            return path.read_bytes()
        except OSError:
            return None

    def write(self, data: bytes, bundle: str, version: str | None) -> None:
        path = self._file(bundle, version)
        if path is None:
            return
        try:
            self.folder.mkdir(parents=True, exist_ok=True)
            for old in self.folder.glob(f"{bundle}~*.png"):
                if old != path:
                    old.unlink()
            part = path.with_suffix(".part")
            part.write_bytes(data)
            part.replace(path)
        except OSError:
            pass  # solo se volverá a bajar
