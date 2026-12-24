# Iconos — Copyright © 2026. Todos los derechos reservados.
"""Aparatos de mentira para probar la app sin conectar nada (``--demo``)."""

from __future__ import annotations

from copy import deepcopy

from .layout import split

NAMES = """Ajustes Safari Mensajes Teléfono Fotos Cámara Mapas Reloj Calendario Notas Correo Música
Podcasts Tiempo Cartera Salud Libros Archivos Traductor Brújula Calculadora Bolsa Recordatorios Freeform
Banco Compras Recetas Series Cine Radio Viajes Trenes Vuelos Hotel Pizza Súper Gimnasio Correr Meditar
Idiomas Ajedrez Sudoku Carreras Fútbol Granja Puzzle Chat Vídeos Directos Diseño Editor Escáner""".split()


def _app(name: str) -> dict:
    bundle = f"demo.{name.lower()}"
    return {"bundleIdentifier": bundle, "displayIdentifier": bundle, "displayName": name}


class DemoDevice:
    def __init__(self, serial: str, name: str, kind: str, columns: int, rows: int, dock: int):
        self.serial, self.connection, self.name, self.kind = serial, "Network", name, kind
        self._metrics = {
            "homeScreenIconColumns": columns,
            "homeScreenIconRows": rows,
            "homeScreenIconDockMaxCount": dock,
            "homeScreenIconMaxPages": 15,
            "homeScreenIconFolderColumns": 3,
            "homeScreenIconFolderRows": 3,
            "homeScreenIconFolderMaxPages": 15,
        }
        apps = [_app(n) for n in NAMES]
        widget = {"displayIdentifier": "w-1", "iconType": "custom", "gridSize": "medium", "displayName": "Tiempo"}
        folder = {"displayName": "Juegos", "listType": "folder", "iconLists": [apps[41:45]]}
        first = columns * rows - 8
        self._state = [apps[:dock], [widget, *apps[dock : dock + first]], [folder, *apps[dock + first : 41]]]

    async def reset(self) -> None: ...
    async def enable_wifi(self) -> None: ...

    async def info(self) -> dict:
        return {"udid": self.serial, "connection": "demo", "name": self.name, "type": self.kind,
                "model": f"{self.kind} de prueba", "ios": "demo"}

    async def read_state(self) -> list:
        return deepcopy(self._state)

    async def metrics(self) -> dict:
        return dict(self._metrics)

    async def installed_apps(self) -> dict:
        return {a["bundleIdentifier"]: {"name": a["displayName"], "hidden": False} for a in map(_app, NAMES)}

    async def icon(self, bundle: str) -> None:
        return None

    async def write_state(self, data: dict) -> None:
        dock, pages = split(deepcopy(data))
        self._state = [dock, *pages]


def demo_devices() -> list[DemoDevice]:
    return [
        DemoDevice("demo-iphone", "iPhone de prueba", "iPhone", 4, 6, 4),
        DemoDevice("demo-ipad", "iPad de prueba", "iPad", 6, 5, 10),
    ]
