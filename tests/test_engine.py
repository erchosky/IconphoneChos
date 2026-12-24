# Iconos — Copyright © 2026. Todos los derechos reservados.
"""El motor contra un servicio de Apple y un aparato simulados."""

import asyncio
import plistlib
import shutil
import ssl
import struct
import subprocess

import pytest

from iconos import engine
from iconos.device import discover

STATE = [[{"bundleIdentifier": "a", "displayIdentifier": "a", "displayName": "A"}], []]


def make_certificate(folder, name):
    cert, key = folder / f"{name}.crt", folder / f"{name}.key"
    subprocess.run(
        ["openssl", "req", "-x509", "-newkey", "rsa:2048", "-nodes", "-days", "1",
         "-subj", f"/CN={name}", "-keyout", str(key), "-out", str(cert)],
        check=True, capture_output=True,
    )
    return cert, key


class FakeApple:
    def __init__(self, record, server_tls=None, trusted=True):
        self.record, self.server_tls, self.trusted = record, server_tls, trusted
        self.written = None

    async def handle(self, reader, writer):
        try:
            while True:
                size = struct.unpack("<IIII", await reader.readexactly(16))[0]
                msg = plistlib.loads(await reader.readexactly(size - 16))
                if msg["MessageType"] == "ListDevices":
                    props = {"SerialNumber": "UDID", "ConnectionType": "Network"}
                    reply = {"DeviceList": [{"DeviceID": 7, "Properties": props}]}
                elif msg["MessageType"] == "ReadPairRecord":
                    reply = {"PairRecordData": plistlib.dumps(self.record)} if self.trusted else {"Number": 2}
                else:
                    port = struct.unpack("<H", struct.pack(">H", msg["PortNumber"]))[0]
                    self.mux_send(writer, {"Number": 0})
                    await self.tunnel(reader, writer, port)
                    return
                self.mux_send(writer, reply)
        except (asyncio.IncompleteReadError, ConnectionError, ssl.SSLError):
            pass
        finally:
            writer.close()

    def mux_send(self, writer, message):
        body = plistlib.dumps(message)
        writer.write(struct.pack("<IIII", 16 + len(body), 1, 8, 1) + body)

    async def tunnel(self, reader, writer, port):
        channel = engine.Channel(reader, writer)
        secure = self.server_tls is not None
        if secure and port != engine.LOCKDOWN_PORT:
            await writer.start_tls(self.server_tls)
        while True:
            msg = await channel.receive()
            if port == engine.LOCKDOWN_PORT:
                request = msg["Request"]
                if request == "StartSession":
                    await channel.send({"SessionID": "1", "EnableSessionSSL": secure})
                    if secure:
                        await writer.start_tls(self.server_tls)
                elif request == "GetValue":
                    await channel.send({"Value": {"DeviceName": "Falso", "ProductType": "iPhone12,1"}})
                else:
                    name = msg["Service"]
                    await channel.send({"Port": 100 if name == engine.SPRINGBOARD else 200, "EnableServiceSSL": secure})
            elif port == 200:
                await channel.send({"LookupResult": {"a": {"ApplicationType": "User", "CFBundleName": "A"}}})
            elif msg["command"] == "getIconState":
                await channel.send(STATE)
            elif msg["command"] == "setIconState":
                self.written = msg["iconState"]  # como iOS: a veces no contesta
                return
            else:
                await channel.send({"pngData": b"png"})


async def with_apple(fake, monkeypatch, scenario):
    server = await asyncio.start_server(fake.handle, "127.0.0.1", 0)
    monkeypatch.setattr(engine, "usbmux_address", lambda: server.sockets[0].getsockname()[:2])
    async with server:
        await scenario()


PLAIN_RECORD = {"HostID": "h", "SystemBUID": "s"}


def test_engine_reads_and_writes(monkeypatch):
    monkeypatch.setattr(engine, "tls_context", lambda record: None)
    fake = FakeApple(PLAIN_RECORD)

    async def scenario():
        device = (await discover())[0]
        assert (await device.info())["model"] == "iPhone 11"
        assert await device.read_state() == STATE
        assert (await device.installed_apps())["a"]["name"] == "A"
        assert await device.icon("a") == b"png"
        await device.write_state({"buttonBar": [], "iconLists": [], "ignored": []})
        await device.reset()
        assert fake.written == {"buttonBar": [], "iconLists": [], "ignored": []}

    asyncio.run(with_apple(fake, monkeypatch, scenario))


def test_untrusted_computer_is_explained(monkeypatch):
    fake = FakeApple(PLAIN_RECORD, trusted=False)

    async def scenario():
        with pytest.raises(Exception, match="autorizado"):
            await (await discover())[0].info()

    asyncio.run(with_apple(fake, monkeypatch, scenario))


@pytest.mark.skipif(not shutil.which("openssl"), reason="hace falta openssl")
@pytest.mark.parametrize("impostor", [False, True])
def test_tls_accepts_only_the_paired_device(tmp_path, monkeypatch, impostor):
    host_cert, host_key = make_certificate(tmp_path, "host")
    device_cert, device_key = make_certificate(tmp_path, "device")
    served = make_certificate(tmp_path, "otro") if impostor else (device_cert, device_key)
    record = {
        **PLAIN_RECORD,
        "HostCertificate": host_cert.read_bytes(),
        "HostPrivateKey": host_key.read_bytes(),
        "DeviceCertificate": device_cert.read_bytes(),
    }
    server_tls = ssl.SSLContext(ssl.PROTOCOL_TLS_SERVER)
    server_tls.load_cert_chain(*served)
    fake = FakeApple(record, server_tls)

    async def scenario():
        device = (await discover())[0]
        if impostor:
            with pytest.raises(Exception, match="no es el que se autorizó"):
                await device.read_state()
        else:
            assert await device.read_state() == STATE
        await device.reset()

    asyncio.run(with_apple(fake, monkeypatch, scenario))
