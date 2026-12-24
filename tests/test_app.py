# Iconos — Copyright © 2026. Todos los derechos reservados.
import asyncio
import http.client
import json
import threading
from copy import deepcopy

import pytest

from iconos import layout
from iconos.demo import demo_devices
from iconos.device import DeviceError
from iconos.models import model_name
from iconos.server import Server
from iconos.service import Service


def app(name, display=None, **extra):
    return {"bundleIdentifier": name, "displayIdentifier": display or name, "displayName": name, **extra}


STATE = [
    [app("a.phone")],
    [
        app("a.mail"),
        app("a.mail", "UUID-2", iconType="app"),  # segundo icono de la misma app
        {"displayIdentifier": "W", "iconType": "custom", "gridSize": "medium"},
        {"displayIdentifier": "C", "displayName": "web", "webClipURL": "https://x"},
        {"displayName": "Juegos", "listType": "folder", "iconLists": [[app("a.game")]], "campoNuevo": 1},
    ],
]
INSTALLED = {n: {"name": n} for n in ("a.phone", "a.mail", "a.game", "a.lib")}
METRICS = dict(layout.DEFAULT_METRICS)


def load():
    model, originals = layout.to_model(STATE, INSTALLED)
    return model, originals


def test_round_trip_keeps_everything_untouched():
    model, originals = load()
    dock, pages = layout.build(model, originals, METRICS)
    assert [dock, *pages] == STATE


def test_ignored_lists_only_apps_off_screen():
    model, originals = load()
    data = layout.payload(*layout.build(model, originals, METRICS), INSTALLED)
    assert data["ignored"] == ["a.lib"]
    assert set(data) == {"buttonBar", "iconLists", "ignored"}


@pytest.mark.parametrize(
    "break_it",
    [
        lambda m: m["pages"][0].pop(0),  # perder un icono
        lambda m: m["dock"].append(m["dock"][0]),  # duplicar
        lambda m: m["dock"].append(m["pages"][0].pop(2)),  # widget al Dock
        lambda m: m["library"].append(m["pages"][0].pop(3)),  # enlace web a la Biblioteca
    ],
)
def test_dangerous_layouts_are_refused(break_it):
    model, originals = load()
    break_it(model)
    with pytest.raises(layout.LayoutError):
        layout.build(model, originals, METRICS)


def test_widgets_can_be_removed_and_are_not_recreated():
    model, originals = load()
    model["library"].append(model["pages"][0].pop(2))
    dock, pages = layout.build(model, originals, METRICS)
    after = [dock, *pages]
    assert not layout.widget_ids(after)
    assert layout.recoverable(STATE, after) == after


def test_apps_no_longer_installed_are_left_out():
    left = {n: INSTALLED[n] for n in ("a.phone", "a.lib")}
    dock, page = layout.recoverable(STATE, STATE, left)
    # sin «a.mail», ni su segundo icono, ni la carpeta que se queda vacía
    assert dock == STATE[0]
    assert page == STATE[1][2:4]


def test_page_capacity_follows_the_device():
    model, originals = load()
    with pytest.raises(layout.LayoutError):
        layout.build(model, originals, {**METRICS, "homeScreenIconColumns": 2, "homeScreenIconRows": 2})


def test_widgets_must_fit_not_only_add_up():
    items = [app("a"), *({"displayIdentifier": n, "iconType": "custom", "gridSize": g}
                         for n, g in (("m1", "medium"), ("m2", "medium"), ("s", "small")))]
    model, originals = layout.to_model([[], items], {"a": {"name": "a"}})
    # 21 casillas de 24, pero el pequeño ocuparía una séptima fila
    with pytest.raises(layout.LayoutError, match="demasiado llena"):
        layout.build(model, originals, METRICS)
    # tal como lo dio el aparato, se respeta
    layout.build(model, originals, {**METRICS, "asRead": {layout.signature(model["pages"][0])}})


def test_models_have_names():
    assert model_name("iPhone16,2") == "iPhone 15 Pro Max"
    assert model_name("iPad14,1") == "iPad mini (6.ª gen.)"
    assert model_name("iPad16,3") == "iPad Pro 11″ (M4)"
    assert model_name("iPad99,9") == "iPad99,9"


def test_hiding_and_adding_from_library():
    model, originals = load()
    model["pages"][0].append(model["library"].pop())
    model["library"].append(model["dock"].pop())
    data = layout.payload(*layout.build(model, originals, METRICS), INSTALLED)
    assert data["ignored"] == ["a.phone"]


def test_matches_tolerates_only_widget_moves():
    data = layout.payload(*layout.split(STATE), INSTALLED)
    moved = deepcopy(STATE)
    moved[1].insert(0, moved[1].pop(2))
    assert layout.matches(moved, data, STATE)
    swapped = deepcopy(STATE)
    swapped[1][0], swapped[1][1] = swapped[1][1], swapped[1][0]
    assert not layout.matches(swapped, data, STATE)


class Deaf(type(demo_devices()[0])):
    """Aparato que al escribir estropea el orden la primera vez."""

    writes = 0

    async def write_state(self, data):
        self.writes += 1
        if self.writes == 1:
            data = {**data, "iconLists": list(reversed(data["iconLists"]))}
        await super().write_state(data)


def test_bad_write_is_rolled_back(tmp_path, monkeypatch):
    monkeypatch.setenv("ICONOS_DATA", str(tmp_path))

    async def scenario():
        service = Service(demo=True)
        device = Deaf("x", "x", "iPhone", 4, 6, 4)
        service.devices = {"x": device}
        before = await device.read_state()
        model = (await service.load("x"))["model"]
        model["dock"].reverse()
        result = await service.apply("x", model)
        assert not result["ok"] and device.writes == 2
        assert await device.read_state() == before
        assert service.backups("x") == [result["backup"]]

    asyncio.run(scenario())


class Drops(type(demo_devices()[0])):
    """Tras la primera escritura no se deja leer `lost` veces, como un Wi-Fi que se cae."""

    writes = 0
    lost = 0

    async def read_state(self):
        if self.writes and self.lost:
            self.lost -= 1
            raise DeviceError("El aparato no responde")
        return await super().read_state()

    async def write_state(self, data):
        self.writes += 1
        await super().write_state(data)


# 7 = seis intentos de comprobar y la lectura de antes de deshacer; luego vuelve
@pytest.mark.parametrize("lost, says", [(7, "como estaba"), (10**9, "ATENCIÓN")])
def test_dropped_connection_is_still_rolled_back(tmp_path, monkeypatch, lost, says):
    monkeypatch.setenv("ICONOS_DATA", str(tmp_path))

    async def scenario():
        service = Service(demo=True)
        service.verify_pause = 0
        device = Drops("x", "x", "iPhone", 4, 6, 4)
        service.devices = {"x": device}
        model = (await service.load("x"))["model"]
        model["dock"].reverse()
        device.lost = lost
        result = await service.apply("x", model)
        assert says in result["message"] and device.writes == 2
        # restaurar con el mismo corte tampoco puede perder el aviso
        device.writes, device.lost = 0, lost
        restored = await service.restore("x", service.backups("x")[0])
        assert restored["ok"] or says in restored["message"]

    asyncio.run(scenario())


def test_api_apply_restore_and_token(tmp_path, monkeypatch):
    monkeypatch.setenv("ICONOS_DATA", str(tmp_path))
    server = Server(Service(demo=True), "k")
    threading.Thread(target=server.serve_forever, daemon=True).start()

    def call(path, body=None, token="k", host=None):
        connection = http.client.HTTPConnection("127.0.0.1", server.server_port, timeout=10)
        headers = {"X-Token": token}
        if host:
            headers["Host"] = host
        connection.request("POST" if body is not None else "GET", path, json.dumps(body) if body is not None else None, headers)
        response = connection.getresponse()
        data = response.read()
        connection.close()
        return response.status, json.loads(data) if path.startswith("/api/") else data

    assert call("/api/devices", token="mala")[0] == 403
    assert call("/api/devices", host="evil.example")[0] == 403
    assert call("/")[0] == 200 and call("/../service.py")[0] == 404
    for device in call("/api/devices")[1]:
        serial = {"serial": device["udid"]}

        def dock_names():
            model = call("/api/load", serial)[1]["model"]
            return model, [model["items"][k]["name"] for k in model["dock"]]

        model, before = dock_names()
        model["dock"].reverse()
        result = call("/api/apply", {**serial, "layout": model})[1]
        assert result["ok"], result
        assert dock_names()[1] == before[::-1]
        assert call("/api/restore", {**serial, "name": result["backup"]})[1]["ok"]
    assert call("/api/restore", {**serial, "name": "../x.plist"})[0] == 409
    server.shutdown()
