# Iconos — Copyright © 2026. Todos los derechos reservados.
"""Conexión con el iPhone o iPad (USB o Wi-Fi) mediante el motor propio."""

from __future__ import annotations

import asyncio
import contextlib
from typing import Any

from . import engine
from .iconcache import IconCache, standard_folder
from .models import model_name

READ_TIMEOUT = 30.0
SEND_TIMEOUT = 10.0
REPLY_TIMEOUT = 3.0
ICON_CONNECTIONS = 8  # iconos en paralelo; por Wi-Fi de uno en uno es muy lento
# Servicios del sistema que iOS nunca muestra como icono
HIDDEN = {"com.apple.NanoUniverse.AegirProxyApp", "com.apple.sidecar"}


class DeviceError(RuntimeError):
    pass


async def _timed(awaitable, seconds: float, what: str):
    try:
        return await asyncio.wait_for(awaitable, seconds)
    except TimeoutError as exc:
        raise DeviceError(f"{what}: el aparato no responde. Desbloquéalo y prueba de nuevo.") from exc
    except (DeviceError, engine.EngineError) as exc:
        raise DeviceError(str(exc)) from exc
    except Exception as exc:
        raise DeviceError(f"{what} falló ({type(exc).__name__}: {exc})") from exc


class IOSDevice:
    def __init__(self, serial: str, connection: str, device_id: int):
        self.serial = serial
        self.connection = connection  # "USB" o "Network" (Wi-Fi)
        self.device_id = device_id
        self._lockdown: engine.Lockdown | None = None
        self._icon_cache: dict[str, bytes] = {}
        self._versions: dict[str, str] = {}
        self._disk = IconCache(standard_folder(serial))
        self._icon_pool: asyncio.Queue = asyncio.Queue()
        for _ in range(ICON_CONNECTIONS):
            self._icon_pool.put_nowait(None)  # las conexiones se abren al usarlas
        self._connecting = asyncio.Lock()

    async def lockdown(self) -> engine.Lockdown:
        async with self._connecting:
            if self._lockdown is None:
                self._lockdown = await _timed(
                    engine.Lockdown.connect(self.device_id, self.serial), READ_TIMEOUT, "Conectar"
                )
            return self._lockdown

    async def reset(self) -> None:
        """Cierra las conexiones; la siguiente operación abre otras nuevas."""
        idle = [self._icon_pool.get_nowait() for _ in range(self._icon_pool.qsize())]
        for _ in idle:
            self._icon_pool.put_nowait(None)
        for thing in (*idle, self._lockdown):
            if thing is not None:
                with contextlib.suppress(Exception):
                    await asyncio.wait_for(thing.close(), REPLY_TIMEOUT)
        self._lockdown = None

    async def enable_wifi(self) -> None:
        """Activa en el aparato la conexión por Wi-Fi con ordenadores de confianza."""
        ld = await self.lockdown()
        await _timed(
            ld.set_value("com.apple.mobile.wireless_lockdown", "EnableWifiConnections", True),
            READ_TIMEOUT,
            "Activar Wi-Fi",
        )

    async def info(self) -> dict[str, Any]:
        values = (await self.lockdown()).values
        return {
            "udid": self.serial,
            "connection": "Wi-Fi" if self.connection == "Network" else "cable",
            "name": values.get("DeviceName"),
            "type": values.get("DeviceClass"),
            "model": model_name(values.get("ProductType")),
            "ios": values.get("ProductVersion"),
        }

    async def _service(self, name: str, message: dict, what: str) -> Any:
        """Abre el servicio, hace una pregunta y cierra."""

        async def run():
            channel = await (await self.lockdown()).service(name)
            try:
                return await channel.request(message)
            finally:
                await channel.close()

        try:
            return await _timed(run(), READ_TIMEOUT, what)
        except DeviceError:
            # Una escritura puede tirar la conexión Wi-Fi entera: reconectar una vez
            await self.reset()
            return await _timed(run(), READ_TIMEOUT, what)

    async def read_state(self) -> list:
        state = await self._service(
            engine.SPRINGBOARD, {"command": "getIconState", "formatVersion": "2"}, "Leer la pantalla"
        )
        if not isinstance(state, list):
            raise DeviceError("El aparato devolvió una pantalla en un formato desconocido")
        return state

    async def metrics(self) -> dict:
        return await self._service(
            engine.SPRINGBOARD, {"command": "getHomeScreenIconMetrics"}, "Leer medidas"
        )

    async def installed_apps(self) -> dict[str, dict]:
        reply = await self._service(
            engine.INSTALLATION_PROXY,
            {
                "Command": "Lookup",
                "ClientOptions": {
                    "ApplicationType": "Any",
                    # Sin esto no salen las apps desinstaladas temporalmente
                    "ShowPlaceholders": True,
                    "ReturnAttributes": [
                        "CFBundleIdentifier", "CFBundleDisplayName", "CFBundleName",
                        "ApplicationType", "SBAppTags", "CFBundleVersion",
                    ],
                },
            },
            "Leer las apps",
        )
        apps = {}
        for bundle, meta in (reply.get("LookupResult") or {}).items():
            if meta.get("ApplicationType") not in ("User", "System"):
                continue
            self._versions[bundle] = meta.get("CFBundleVersion")
            apps[bundle] = {
                "name": meta.get("CFBundleDisplayName") or meta.get("CFBundleName") or bundle,
                "hidden": bundle in HIDDEN or "hidden" in (meta.get("SBAppTags") or []),
            }
        if not apps:
            raise DeviceError("No se pudo leer la lista de apps; no se puede continuar con seguridad")
        return apps

    async def icon(self, bundle: str) -> bytes | None:
        if bundle in self._icon_cache:
            return self._icon_cache[bundle]
        version = self._versions.get(bundle)
        if saved := self._disk.read(bundle, version):
            self._icon_cache[bundle] = saved
            return saved
        channel = await self._icon_pool.get()
        try:
            if channel is None:
                channel = await (await self.lockdown()).service(engine.SPRINGBOARD)
            data = (await channel.request({"command": "getIconPNGData", "bundleId": bundle}, 10)).get("pngData")
            if data:
                self._icon_cache[bundle] = data
                self._disk.write(data, bundle, version)
            return data
        except Exception:
            if channel is not None:
                with contextlib.suppress(Exception):
                    await channel.close()
            channel = None  # conexión rota: la siguiente vez se abre otra
            return None
        finally:
            self._icon_pool.put_nowait(channel)

    async def write_state(self, data: dict) -> None:
        """Manda ``setIconState``. iOS muchas veces no contesta: hay que releer después."""
        channel = await _timed(
            (await self.lockdown()).service(engine.SPRINGBOARD), SEND_TIMEOUT, "Conectar para escribir"
        )
        try:
            await _timed(
                channel.send({"command": "setIconState", "iconState": data}),
                SEND_TIMEOUT,
                "Enviar la disposición",
            )
            with contextlib.suppress(Exception):
                await asyncio.wait_for(channel.receive(), REPLY_TIMEOUT)
        finally:
            await channel.close()


async def discover() -> list[IOSDevice]:
    """Aparatos visibles. Si uno está por cable y por Wi-Fi, gana el cable."""
    try:
        found = await engine.list_devices()
    except engine.EngineError as exc:
        raise DeviceError(str(exc)) from exc
    best: dict[str, dict] = {}
    for device in found:
        if device["serial"] not in best or device["connection"] == "USB":
            best[device["serial"]] = device
    return [IOSDevice(d["serial"], d["connection"], d["id"]) for d in best.values()]
