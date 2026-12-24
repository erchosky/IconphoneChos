# Iconos — Copyright © 2026. Todos los derechos reservados.
"""Casos de uso: cargar un aparato y aplicar cambios de forma segura."""

from __future__ import annotations

import asyncio
import datetime
import os
import plistlib
import re
import sys
from pathlib import Path
from typing import Any

from . import layout
from .demo import demo_devices
from .device import DeviceError, discover

VERIFY_ATTEMPTS = 6
VERIFY_PAUSE = 3.0
BACKUP_NAME = re.compile(r"^[\w-]+\.plist$")


def data_dir() -> Path:
    if custom := os.environ.get("ICONOS_DATA"):
        return Path(custom)
    if sys.platform == "win32":
        return Path(os.environ.get("APPDATA", Path.home())) / "IconphoneChos"
    if sys.platform == "darwin":
        return Path.home() / "Library" / "Application Support" / "IconphoneChos"
    return Path.home() / ".local" / "share" / "iconos"


class Service:
    def __init__(self, demo: bool = False):
        self.demo = demo
        self.devices: dict[str, Any] = {d.serial: d for d in demo_devices()} if demo else {}
        self.sessions: dict[str, dict] = {}
        self.write_lock = asyncio.Lock()
        self.verify_pause = 0.0 if demo else VERIFY_PAUSE

    async def list(self) -> list[dict]:
        if not self.demo:
            found = {d.serial: d for d in await discover()}
            for serial, old in list(self.devices.items()):
                if serial in found and old.connection == found[serial].connection:
                    found[serial] = old  # conservar la conexión ya abierta
                else:
                    await old.reset()
            self.devices = found
        result = []
        for serial, device in self.devices.items():
            try:
                result.append(await device.info())
            except DeviceError as exc:
                result.append({"udid": serial, "name": "Aparato sin autorizar", "error": str(exc)})
        return result

    def device(self, serial: str):
        if serial not in self.devices:
            raise DeviceError("Ese aparato ya no está disponible. Pulsa «Buscar aparatos».")
        return self.devices[serial]

    async def load(self, serial: str) -> dict:
        device = self.device(serial)
        # las tres preguntas van a la vez: cada una usa su propia conexión
        state, metrics, installed = await asyncio.gather(
            device.read_state(), device.metrics(), device.installed_apps()
        )
        model, originals = layout.to_model(state, installed)
        self.sessions[serial] = {
            "originals": originals,
            "metrics": {**metrics, "asRead": {layout.signature(p) for p in model["pages"]}},
            "fingerprint": layout.fingerprint(state),
        }
        return {"device": await device.info(), "metrics": {**layout.DEFAULT_METRICS, **metrics}, "model": model}

    # ------------------------------------------------------------- copias de seguridad

    def backup_dir(self, serial: str) -> Path:
        return data_dir() / "backups" / re.sub(r"[^\w-]", "_", serial)

    def save_backup(self, serial: str, state: list) -> Path:
        folder = self.backup_dir(serial)
        folder.mkdir(parents=True, exist_ok=True)
        path = folder / f"{datetime.datetime.now():%Y%m%d-%H%M%S-%f}.plist"
        path.write_bytes(plistlib.dumps({"udid": serial, "state": state}, fmt=plistlib.FMT_BINARY))
        return path

    def backups(self, serial: str) -> list[str]:
        return sorted((p.name for p in self.backup_dir(serial).glob("*.plist")), reverse=True)

    def read_backup(self, serial: str, name: str) -> list:
        if not BACKUP_NAME.match(name) or name not in self.backups(serial):
            raise layout.LayoutError("Esa copia no existe")
        return plistlib.loads((self.backup_dir(serial) / name).read_bytes())["state"]

    # ------------------------------------------------------------- escribir

    async def apply(self, serial: str, wanted: dict) -> dict:
        session = self.sessions.get(serial)
        if not session:
            raise layout.LayoutError("Carga primero el aparato")

        def target(current: list, installed: dict) -> dict:
            if layout.fingerprint(current) != session["fingerprint"]:
                raise layout.LayoutError(
                    "La pantalla del aparato ha cambiado desde que la cargaste. Recarga y repite los cambios."
                )
            dock, pages = layout.build(wanted, session["originals"], session["metrics"])
            return layout.payload(dock, pages, installed)

        return await self._write(serial, target)

    async def restore(self, serial: str, name: str) -> dict:
        saved = self.read_backup(serial, name)

        def target(current: list, installed: dict) -> dict:
            # Las apps desinstaladas después de la copia no se pueden volver a poner
            dock, pages = layout.split(layout.recoverable(saved, saved, installed))
            return layout.payload(dock, pages, installed)

        first = await self._write(serial, target)
        if first["ok"]:
            return first
        # Si la copia tiene widgets ya quitados, se restaura todo lo demás
        # Si no se puede leer, vale lo ya averiguado: el aviso no se puede perder
        try:
            current = await self.device(serial).read_state()
        except DeviceError:
            return first
        lost = len(layout.widget_ids(saved) - layout.widget_ids(current))
        if not lost:
            return first

        def partial(now: list, installed: dict) -> dict:
            dock, pages = layout.split(layout.recoverable(saved, now, installed))
            return layout.payload(dock, pages, installed)

        second = await self._write(serial, partial)
        if second["ok"]:
            second["note"] = f"Restaurado, salvo {lost} widgets: añádelos de nuevo en el aparato."
        return second

    async def _write(self, serial: str, make_target) -> dict:
        """Copia de seguridad → escribir → releer → deshacer si no coincide."""
        if self.write_lock.locked():
            raise DeviceError("Ya hay un cambio en marcha; espera a que termine")
        async with self.write_lock:
            device = self.device(serial)
            before = await device.read_state()
            installed = await device.installed_apps()
            data = make_target(before, installed)  # si falla, no se ha escrito nada
            backup = self.save_backup(serial, before)
            if await self._send_and_check(device, data, before):
                self.sessions.pop(serial, None)
                return {"ok": True, "backup": backup.name}
            # Si la conexión se ha caído no se puede leer, pero hay que intentar la vuelta atrás igual
            try:
                now = await device.read_state()
            except DeviceError:
                now = before
            dock, pages = layout.split(layout.recoverable(before, now))
            undone = await self._send_and_check(device, layout.payload(dock, pages, installed), before)
            self.sessions.pop(serial, None)
            message = (
                "El aparato no aceptó el cambio y se ha dejado como estaba."
                if undone
                else "ATENCIÓN: no se pudo confirmar la vuelta atrás. Abre el menú ⋯, «Copias de seguridad», y restaura la más reciente."
            )
            return {"ok": False, "backup": backup.name, "message": message + " ¿Estaba desbloqueado?"}

    async def _send_and_check(self, device, data: dict, before: list) -> bool:
        try:
            await device.write_state(data)
        except DeviceError:
            pass  # aunque falle el envío, lo que manda es releer
        for attempt in range(VERIFY_ATTEMPTS):
            if attempt:
                await asyncio.sleep(self.verify_pause)
            try:
                if layout.matches(await device.read_state(), data, before):
                    return True
            except DeviceError:
                continue
        return False
