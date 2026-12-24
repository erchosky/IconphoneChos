# Iconos — Copyright © 2026. Todos los derechos reservados.
"""Lógica pura sobre la disposición de iconos (sin hablar con ningún aparato).

Regla principal: **nunca reconstruimos un elemento de cero**. Cada icono, widget,
enlace web o carpeta se guarda tal cual lo entrega iOS y solo cambia de sitio. Así
no se pierde ningún dato que no entendamos (Apple puede añadir campos nuevos).

El protocolo y la forma segura de escribir están en docs/PROTOCOL.md.
"""

from __future__ import annotations

import hashlib
from copy import deepcopy
from typing import Any

SAFARI = "com.apple.mobilesafari"

# (columnas, filas) que ocupa cada tamaño de widget
WIDGET_SIZES = {"small": (2, 2), "medium": (4, 2), "large": (4, 4), "extralarge": (8, 4)}

DEFAULT_METRICS = {
    "homeScreenIconColumns": 4,
    "homeScreenIconRows": 6,
    "homeScreenIconDockMaxCount": 4,
    "homeScreenIconMaxPages": 15,
    "homeScreenIconFolderColumns": 3,
    "homeScreenIconFolderRows": 3,
    "homeScreenIconFolderMaxPages": 15,
}


class LayoutError(ValueError):
    """La disposición pedida no se puede aplicar sin romper algo."""


def metric(metrics: dict, name: str) -> int:
    return int(metrics.get(name) or DEFAULT_METRICS[name])


def split(state: Any) -> tuple[list, list[list]]:
    """Devuelve (dock, páginas) tanto del formato lista como del diccionario."""
    if isinstance(state, list):
        return (list(state[0]) if state else []), [list(p) for p in state[1:]]
    if isinstance(state, dict):
        return list(state.get("buttonBar") or []), [list(p) for p in state.get("iconLists") or []]
    raise LayoutError(f"Formato de disposición desconocido: {type(state).__name__}")


def kind(item: dict) -> str:
    if item.get("listType") == "folder" or item.get("iconType") == "folder":
        return "folder"
    if item.get("iconType") == "custom" or "gridSize" in item:
        return "widget"
    if "webClipURL" in item:
        return "webclip"
    bundle, display = item.get("bundleIdentifier"), item.get("displayIdentifier")
    if bundle and display and bundle != display:
        # Un segundo icono de una app, o una web app de Safari
        return "webclip" if bundle == SAFARI else "extra"
    return "app"


def item_id(item: dict) -> str:
    """Identificador único de un icono. Varios iconos pueden ser de la misma app."""
    ident = item.get("displayIdentifier") or item.get("bundleIdentifier")
    if not ident:
        raise LayoutError("Hay un elemento sin identificador")
    return str(ident)


def bundle_of(item: dict) -> str | None:
    """La app a la que pertenece el icono (None para widgets, carpetas y webs)."""
    if kind(item) not in ("app", "extra"):
        return None
    return item.get("bundleIdentifier") or item.get("displayIdentifier")


def cells(item: dict) -> tuple[int, int]:
    if kind(item) != "widget":
        return (1, 1)
    return WIDGET_SIZES.get(str(item.get("gridSize", "small")).lower(), (2, 2))


def positions(sizes: list[tuple[int, int]], columns: int) -> list[tuple[int, int]]:
    """Casilla (columna, fila) de cada elemento, en orden y rellenando huecos, como se dibuja."""
    taken: set[int] = set()
    found = []
    free = 0
    for width, height in sizes:
        width, index = min(width, columns), free
        while True:
            x, y = index % columns, index // columns
            wanted = {(y + dy) * columns + x + dx for dy in range(height) for dx in range(width)}
            if x + width <= columns and not wanted & taken:
                break
            index += 1
        taken |= wanted
        while free in taken:
            free += 1
        found.append((x, y))
    return found


def signature(page: list) -> tuple:
    """Las claves de una página del editor, para reconocerla (una carpeta vale por la suya)."""
    return tuple((e.get("folder") or "") if isinstance(e, dict) else e for e in page)


def shown_bundles(dock: list, pages: list[list]) -> set[str]:
    found: set[str] = set()

    def walk(items: list) -> None:
        for item in items:
            if kind(item) == "folder":
                for page in item.get("iconLists") or []:
                    walk(page)
            elif bundle := bundle_of(item):
                found.add(bundle)

    walk(dock)
    for page in pages:
        walk(page)
    return found


# --------------------------------------------------------------------- del aparato al editor


def to_model(state: Any, installed: dict[str, dict]) -> tuple[dict, dict[str, dict]]:
    """Convierte el estado de iOS en el modelo del editor.

    Devuelve (modelo, originales). El editor solo maneja claves; ``originales``
    guarda el diccionario de iOS de cada clave.
    """
    originals: dict[str, dict] = {}
    info: dict[str, dict] = {}

    def add(item: dict, key: str) -> str:
        originals[key] = item
        w, h = cells(item)
        k = kind(item)
        name = item.get("displayName") or ""
        bundle = bundle_of(item)
        if not name and bundle:
            name = (installed.get(bundle) or {}).get("name") or bundle
        info[key] = {"name": name, "kind": k, "bundle": bundle, "w": w, "h": h}
        if k == "widget":
            owner = item.get("containerBundleIdentifier") or (
                (item.get("elements") or [{}])[0].get("containerBundleIdentifier")
            )
            info[key]["bundle"] = owner
            info[key]["name"] = name or (installed.get(owner) or {}).get("name") or "Widget"
            info[key]["stack"] = len(item.get("elements") or [])
        return key

    counter = 0

    def entry(item: dict) -> Any:
        nonlocal counter
        counter += 1
        key = add(item, f"i{counter}")
        if kind(item) != "folder":
            return key
        return {
            "folder": key,
            "name": item.get("displayName") or "Carpeta",
            "pages": [[entry(child) for child in page] for page in item.get("iconLists") or []],
        }

    dock, pages = split(state)
    model = {
        "dock": [entry(i) for i in dock],
        "pages": [[entry(i) for i in page] for page in pages],
        "library": [],
    }
    shown = shown_bundles(dock, pages)
    for bundle, meta in sorted(installed.items(), key=lambda kv: kv[1].get("name", "").lower()):
        if bundle in shown or meta.get("hidden"):
            continue
        item = {"bundleIdentifier": bundle, "displayIdentifier": bundle, "displayName": meta.get("name", bundle)}
        model["library"].append(add(item, f"lib:{bundle}"))
    model["items"] = info
    return model, originals


# --------------------------------------------------------------------- del editor al aparato


def build(layout: dict, originals: dict[str, dict], metrics: dict) -> tuple[list, list[list]]:
    """Reconstruye (dock, páginas) desde lo que pide el editor, comprobando todo.

    Ningún elemento puede desaparecer ni duplicarse. Solo las apps se pueden
    mandar a la Biblioteca; un widget o un enlace web se perdería.
    """
    used: set[str] = set()

    def take(key: str) -> dict:
        if key not in originals:
            raise LayoutError("El editor pide un elemento que no existe; recarga el aparato")
        if key in used:
            raise LayoutError("Un mismo icono aparece dos veces")
        used.add(key)
        return originals[key]

    def plain(key: str) -> dict:
        item = take(key)
        if kind(item) == "folder":
            raise LayoutError("Una carpeta no puede ir dentro de otra")
        return deepcopy(item)

    columns, rows = metric(metrics, "homeScreenIconColumns"), metric(metrics, "homeScreenIconRows")
    folder_capacity = metric(metrics, "homeScreenIconFolderColumns") * metric(metrics, "homeScreenIconFolderRows")

    def folder(spec: dict) -> dict:
        name = str(spec.get("name") or "").strip()
        if not name:
            raise LayoutError("Todas las carpetas necesitan nombre")
        if spec.get("folder"):
            item = deepcopy(take(spec["folder"]))
            if kind(item) != "folder":
                raise LayoutError("Se esperaba una carpeta")
        else:
            item = {}
        pages = [[plain(k) for k in page] for page in spec.get("pages") or [] if page]
        if not pages:
            raise LayoutError(f"La carpeta «{name}» está vacía")
        if any(kind(i) == "widget" for page in pages for i in page):
            raise LayoutError("Los widgets no pueden ir en carpetas")
        if any(len(page) > folder_capacity for page in pages):
            raise LayoutError(f"Una página de «{name}» tiene más de {folder_capacity} iconos")
        if len(pages) > metric(metrics, "homeScreenIconFolderMaxPages"):
            raise LayoutError(f"La carpeta «{name}» tiene demasiadas páginas")
        item.pop("iconType", None)
        item.update(displayName=name, listType="folder", iconLists=pages)
        return item

    def entry(value: Any) -> dict:
        return folder(value) if isinstance(value, dict) else plain(value)

    dock = [entry(v) for v in layout.get("dock") or []]
    if len(dock) > metric(metrics, "homeScreenIconDockMaxCount"):
        raise LayoutError("El Dock tiene demasiados iconos")
    if any(kind(i) == "widget" for i in dock):
        raise LayoutError("Los widgets no pueden ir en el Dock")

    wanted = [page for page in layout.get("pages") or [] if page]
    pages = [[entry(v) for v in page] for page in wanted]
    for number, (keys, page) in enumerate(zip(wanted, pages), 1):
        # Las que vienen así del aparato caben seguro. En las demás no basta con contar casillas.
        if signature(keys) in metrics.get("asRead", ()):
            continue
        sizes = [cells(i) for i in page]
        if any(y + h > rows for (_, y), (_, h) in zip(positions(sizes, columns), sizes)):
            raise LayoutError(f"La página {number} está demasiado llena")
    if len(pages) > (most := metric(metrics, "homeScreenIconMaxPages")):
        raise LayoutError(f"Hay {len(pages)} páginas y el aparato admite {most}. Junta algunas y vuelve a aplicar.")

    for key in layout.get("library") or []:
        item = take(key)
        if kind(item) not in ("app", "extra", "widget"):
            raise LayoutError("Solo se pueden quitar apps y widgets")

    missing = [
        k for k, i in originals.items() if k not in used and not k.startswith("lib:") and kind(i) != "folder"
    ]
    if missing:
        raise LayoutError(f"Faltan {len(missing)} elementos; no se escribe nada")
    return dock, pages


def payload(dock: list, pages: list[list], installed: dict[str, dict]) -> dict:
    """Lo único que se manda a ``setIconState``.

    ``ignored`` son las apps instaladas que no van en pantalla. Si falta, iOS las
    añade todas al final de la pantalla de inicio.
    """
    shown = shown_bundles(dock, pages)
    return {
        "buttonBar": dock,
        "iconLists": pages,
        "ignored": sorted(b for b in installed if b not in shown),
    }


def widget_ids(state: Any) -> set[str]:
    return {item_id(i) for page in split(state)[1] for i in page if kind(i) == "widget"}


def recoverable(saved: Any, current: Any, installed: dict | None = None) -> list:
    """Lo que se puede volver a poner. Un widget que ya no está en el aparato no se puede crear desde
    el ordenador. Con `installed`, tampoco salen las apps ya desinstaladas ni las carpetas que queden vacías."""
    present = widget_ids(current)

    def keep(item: dict) -> dict | None:
        k = kind(item)
        if k == "widget":
            return item if item_id(item) in present else None
        if installed is None:
            return item
        if k == "folder":
            pages = [[i for i in p if keep(i)] for p in item.get("iconLists") or []]
            pages = [p for p in pages if p]
            return {**item, "iconLists": pages} if pages else None
        if k in ("app", "extra"):
            return item if bundle_of(item) in installed else None
        return item

    dock, pages = split(saved)
    pages = [[i for i in map(keep, p) if i] for p in pages]
    return [[i for i in map(keep, dock) if i], *[p for p in pages if p]]


# --------------------------------------------------------------------- comparar


def _canon(item: dict) -> tuple:
    k = kind(item)
    if k == "folder":
        return (k, item.get("displayName", ""), tuple(tuple(map(_canon, p)) for p in item.get("iconLists") or []))
    if k == "widget":
        elements = tuple(e.get("uniqueIdentifier") for e in item.get("elements") or [])
        return (k, item_id(item), str(item.get("gridSize", "")), elements)
    return (k, item_id(item))


def canonical(state: Any) -> tuple:
    """Vista estructural: identificadores, orden y carpetas. Ignora fechas y versiones."""
    dock, pages = split(state)
    return tuple(map(_canon, dock)), tuple(tuple(map(_canon, p)) for p in pages)


def fingerprint(state: Any) -> str:
    return hashlib.sha256(repr(canonical(state)).encode()).hexdigest()


def _webclips(canon: tuple) -> set[str]:
    dock, pages = canon
    return {c[1] for section in (dock, *pages) for c in section if c[0] == "webclip"}


def matches(read: Any, target: Any, before: Any) -> bool:
    """¿Lo que hay ahora en el aparato es lo que pedimos?

    Toleramos dos cosas que iOS hace por su cuenta: mover un widget dentro de su
    página y mostrar un enlace web que antes no listaba.
    """
    got, want = canonical(read), canonical(target)
    known = _webclips(want) | _webclips(canonical(before))

    def clean(section: tuple) -> tuple:
        return tuple(c for c in section if not (c[0] == "webclip" and c[1] not in known))

    if clean(got[0]) != want[0] or len(got[1]) != len(want[1]):
        return False
    for have, wanted in zip(map(clean, got[1]), want[1]):
        without_widgets = lambda s: [c for c in s if c[0] != "widget"]
        if without_widgets(have) != without_widgets(wanted) or sorted(have, key=repr) != sorted(wanted, key=repr):
            return False
    return True
