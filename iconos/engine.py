# Iconos — Copyright © 2026. Todos los derechos reservados.
"""Motor propio para hablar con iPhone y iPad. Solo usa la biblioteca estándar de Python.

Tres capas, todas de «longitud + plist» (ver docs/PROTOCOL.md):

1. **usbmuxd**, el servicio de Apple que ya corre en el ordenador (macOS lo trae; en
   Windows lo instala «Dispositivos Apple»). Lista aparatos (cable o Wi-Fi), guarda el
   registro de confianza y abre un túnel a un puerto del aparato.
2. **lockdownd** (puerto 62078), que valida ese registro, cifra la conexión y arranca
   servicios.
3. Los **servicios** (la pantalla de inicio, la lista de apps).

Este ordenador tiene que estar ya autorizado por Finder o «Dispositivos Apple»: aquí no
se crean registros de confianza.
"""

from __future__ import annotations

import asyncio
import contextlib
import os
import plistlib
import socket
import ssl
import struct
import sys
import tempfile
from typing import Any

LABEL = "iconos"
LOCKDOWN_PORT = 62078
MAX_FRAME = 64 * 1024 * 1024
TIMEOUT = 15.0


class EngineError(RuntimeError):
    pass


class NotTrusted(EngineError):
    pass


def usbmux_address() -> tuple[str, int] | str:
    if sys.platform == "win32":
        return ("127.0.0.1", 27015)
    return "/var/run/usbmuxd"


async def _close(writer: asyncio.StreamWriter) -> None:
    writer.close()
    with contextlib.suppress(Exception):
        await asyncio.wait_for(writer.wait_closed(), 3)


# --------------------------------------------------------------------- usbmuxd


async def _mux_open():
    address = usbmux_address()
    try:
        if isinstance(address, str):
            return await asyncio.wait_for(asyncio.open_unix_connection(address), TIMEOUT)
        return await asyncio.wait_for(asyncio.open_connection(*address), TIMEOUT)
    except (OSError, TimeoutError) as exc:
        raise EngineError(
            "No encuentro el servicio de Apple. En Windows instala «Dispositivos Apple» o iTunes."
        ) from exc


async def _mux_call(reader, writer, message: str, **fields: Any) -> dict:
    body = plistlib.dumps(
        {"MessageType": message, "ClientVersionString": LABEL, "ProgName": LABEL, **fields}
    )
    # Cabecera: longitud total, versión 1, tipo 8 (plist), etiqueta
    writer.write(struct.pack("<IIII", 16 + len(body), 1, 8, 1) + body)
    await writer.drain()
    length = struct.unpack("<IIII", await reader.readexactly(16))[0]
    if not 16 <= length <= MAX_FRAME:
        raise EngineError("Respuesta no válida del servicio de Apple")
    return plistlib.loads(await reader.readexactly(length - 16))


async def _mux_once(message: str, **fields: Any) -> dict:
    reader, writer = await _mux_open()
    try:
        return await asyncio.wait_for(_mux_call(reader, writer, message, **fields), TIMEOUT)
    finally:
        await _close(writer)


async def list_devices() -> list[dict]:
    """[{"id", "serial", "connection"}], con connection "USB" o "Network"."""
    reply = await _mux_once("ListDevices")
    found = []
    for entry in reply.get("DeviceList", []):
        props = entry.get("Properties", {})
        if serial := props.get("SerialNumber"):
            found.append({"id": entry["DeviceID"], "serial": serial,
                          "connection": props.get("ConnectionType", "USB")})
    return found


async def pair_record(serial: str) -> dict:
    reply = await _mux_once("ReadPairRecord", PairRecordID=serial)
    if not reply.get("PairRecordData"):
        raise NotTrusted(
            "Este ordenador aún no está autorizado. Conecta el cable, desbloquea el aparato, "
            "pulsa «Confiar» (en Finder o en «Dispositivos Apple») y busca de nuevo."
        )
    return plistlib.loads(reply["PairRecordData"])


async def open_port(device_id: int, port: int):
    """Túnel hasta un puerto TCP del aparato."""
    reader, writer = await _mux_open()
    try:
        reply = await asyncio.wait_for(
            _mux_call(reader, writer, "Connect", DeviceID=device_id, PortNumber=socket.htons(port)),
            TIMEOUT,
        )
        if reply.get("Number") != 0:
            raise EngineError(f"No se pudo conectar con el aparato (código {reply.get('Number')})")
    except BaseException:
        await _close(writer)
        raise
    return reader, writer


# --------------------------------------------------------------------- canal de plists y TLS


def tls_context(record: dict) -> ssl.SSLContext:
    context = ssl.SSLContext(ssl.PROTOCOL_TLS_CLIENT)
    context.check_hostname = False
    # El certificado del aparato no lo firma ninguna autoridad pública: en vez de
    # validarlo así, se compara byte a byte con el guardado al autorizar (_secure).
    context.verify_mode = ssl.CERT_NONE
    context.minimum_version = ssl.TLSVersion.TLSv1
    context.set_ciphers("ALL:@SECLEVEL=0")
    # load_cert_chain solo acepta rutas: archivo temporal privado que se borra al momento
    handle, path = tempfile.mkstemp()
    try:
        os.write(handle, record["HostCertificate"] + b"\n" + record["HostPrivateKey"])
        os.close(handle)
        context.load_cert_chain(path)
    finally:
        os.unlink(path)
    return context


class Channel:
    """Mensajes plist precedidos de su longitud (4 bytes, big-endian)."""

    def __init__(self, reader: asyncio.StreamReader, writer: asyncio.StreamWriter):
        self.reader, self.writer = reader, writer

    async def secure(self, context: ssl.SSLContext, record: dict) -> None:
        await asyncio.wait_for(self.writer.start_tls(context), TIMEOUT)
        got = self.writer.get_extra_info("ssl_object").getpeercert(binary_form=True)
        expected = ssl.PEM_cert_to_DER_cert(record["DeviceCertificate"].decode().strip())
        if got != expected:
            raise EngineError("El aparato no es el que se autorizó; conexión cancelada")

    async def send(self, message: Any) -> None:
        body = plistlib.dumps(message)
        self.writer.write(struct.pack(">I", len(body)) + body)
        await self.writer.drain()

    async def receive(self) -> Any:
        length = struct.unpack(">I", await self.reader.readexactly(4))[0]
        if length > MAX_FRAME:
            raise EngineError("Respuesta demasiado grande")
        return plistlib.loads(await self.reader.readexactly(length))

    async def request(self, message: Any, timeout: float = TIMEOUT) -> Any:
        await asyncio.wait_for(self.send(message), timeout)
        return await asyncio.wait_for(self.receive(), timeout)

    async def close(self) -> None:
        await _close(self.writer)


# --------------------------------------------------------------------- lockdownd


class Lockdown:
    """Sesión autorizada y cifrada con un aparato."""

    def __init__(self, device_id: int, record: dict, channel: Channel, context: ssl.SSLContext):
        self.device_id, self.record, self.channel, self.context = device_id, record, channel, context
        self._lock = asyncio.Lock()
        self.values: dict = {}

    @classmethod
    async def connect(cls, device_id: int, serial: str) -> "Lockdown":
        record = await pair_record(serial)
        context = tls_context(record)
        channel = Channel(*await open_port(device_id, LOCKDOWN_PORT))
        self = cls(device_id, record, channel, context)
        try:
            session = await self._ask(
                Request="StartSession", HostID=record["HostID"], SystemBUID=record["SystemBUID"]
            )
            if session.get("EnableSessionSSL"):
                await channel.secure(context, record)
            self.values = (await self._ask(Request="GetValue")).get("Value", {})
        except BaseException:
            await channel.close()
            raise
        return self

    async def _ask(self, **message: Any) -> dict:
        async with self._lock:
            reply = await self.channel.request({"Label": LABEL, **message})
        if error := reply.get("Error"):
            if error in ("InvalidHostID", "PairingDialogResponsePending", "UserDeniedPairing"):
                raise NotTrusted("El aparato ya no confía en este ordenador; vuelve a autorizarlo con cable.")
            if error == "PasswordProtected":
                raise EngineError("El aparato está bloqueado. Desbloquéalo y prueba de nuevo.")
            raise EngineError(f"El aparato rechazó {message.get('Request')}: {error}")
        return reply

    async def set_value(self, domain: str, key: str, value: Any) -> None:
        await self._ask(Request="SetValue", Domain=domain, Key=key, Value=value)

    async def service(self, name: str) -> Channel:
        reply = await self._ask(Request="StartService", Service=name)
        channel = Channel(*await open_port(self.device_id, reply["Port"]))
        try:
            if reply.get("EnableServiceSSL"):
                await channel.secure(self.context, self.record)
        except BaseException:
            await channel.close()
            raise
        return channel

    async def close(self) -> None:
        await self.channel.close()


SPRINGBOARD = "com.apple.springboardservices"
INSTALLATION_PROXY = "com.apple.mobile.installation_proxy"
