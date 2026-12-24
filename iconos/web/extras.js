// IconphoneChos — Copyright © 2026. Todos los derechos reservados.
// Espacio que ocupan las apps y compartir. Como Extras.swift en la app de Mac.
"use strict";

// ---------------------------------------------------------------- espacio y desinstalar

function roomySheet(name, ...content) {
  const d = $("dialog");
  d.className = "roomy " + name;
  d.locked = false;
  d.replaceChildren(...content);
  if (!d.open) d.showModal();
  return d;
}

function bytes(n) {
  const [size, unit, digits] = n >= 1e9 ? [n / 1e9, "GB", 2] : n >= 1e6 ? [n / 1e6, "MB", 1] : [n / 1e3, "kB", 0];
  return `${size.toLocaleString("es", { maximumFractionDigits: digits })} ${unit}`;
}

/// Tarda (unos 30 s con 200 apps): se pide solo al abrir la hoja y no bloquea la app.
async function showSpace() {
  drawSpace();
  if (sizes || loadingSizes) return;
  const id = serial;
  loadingSizes = true; drawSpace();
  let problem = "";
  const found = await api("sizes", { serial: id }).catch((e) => { problem = e.message; });
  loadingSizes = false;
  if (id !== serial) return;
  sizes = found || null;
  if ($("dialog").open && $("dialog").classList.contains("space")) drawSpace(problem);
}

function drawSpace(problem = "") {
  const total = (s) => s.app + s.data, top = $("dialog").querySelector(".rows")?.scrollTop || 0;
  const row = (s) => line(appArt({ name: s.name, bundle: s.bundle }), s.name, `App ${bytes(s.app)} · Datos ${bytes(s.data)}`,
    make("em", {}, bytes(total(s))), make("button.use", { disabled: dirty() || busy, "aria-label": `Desinstalar ${s.name}`, onclick: () => confirmUninstall(s) }, "Desinstalar…"));
  const body = sizes ? make("div.rows", {}, ...[...sizes].sort((a, b) => total(b) - total(a) || Model.compare(a.name, b.name)).map(row))
    : make("div.wait", {}, loadingSizes ? make("i.spin") : make("span", { html: icon("warn") }), make("p", {}, loadingSizes ? "El aparato está midiendo cada app. Suele tardar medio minuto." : problem || "No se han podido leer los tamaños."));
  const d = roomySheet("space", make("div.head", {}, make("h2", {}, "Espacio que ocupan las apps"), make("small", {}, sizes ? bytes(sizes.reduce((n, s) => n + total(s), 0)) : "")), body,
    sizes && dirty() ? make("p.tip", {}, "Aplica o deshaz tus cambios antes de desinstalar.") : "",
    buttons(make("button", { onclick: () => d.close(), autofocus: true }, "Cerrar")));
  body.scrollTop = top;
}

function confirmUninstall(app) {
  const d = sheet(big("warn"), `¿Desinstalar «${app.name}»?`,
    make("p", {}, `Se borrará de «${device()?.name}» con sus datos (${bytes(app.data)}). No se puede deshacer: tendrías que volver a bajarla y sus datos pueden perderse.`),
    buttons(make("button", { onclick: showSpace, autofocus: true }, "Cancelar"), make("button.danger", { onclick: () => uninstall(app) }, "Desinstalar")));
  d.locked = false;
}

async function uninstall(app) {
  const d = sheet(big("remove", ".busy"), `Desinstalando «${app.name}»…`, make("p", {}, `No desconectes «${device()?.name}» hasta que termine.`));
  d.locked = true;
  let result = null, problem = "Ya hay otra operación en marcha. Espera a que termine.";
  await run("Desinstalando…", async () => {
    try { result = await api("uninstall", { serial, bundle: app.bundle }); } catch (e) { problem = e.message; }
  });
  if (result?.ok) sizes = sizes?.filter((s) => s.bundle !== app.bundle) ?? null;
  if (result) await load(serial);
  d.locked = false;
  sheet(big(result?.ok ? "check" : "warn", result?.ok ? ".ok" : ".bad"), result?.ok ? "Listo" : "No se ha podido", make("p", {}, result?.message || problem),
    buttons(make("button.primary", { onclick: showSpace, autofocus: true }, "Aceptar")));
}

// ---------------------------------------------------------------- compartir

/// El fondo va apagado a propósito: puede ser una foto personal.
const sharing = { names: true, background: false };

function showShare() {
  const picture = sharePicture(), option = (key, text) => make("label.option", {}, make("input", { type: "checkbox", checked: sharing[key], onchange: (e) => { sharing[key] = e.target.checked; showShare(); } }), text);
  const save = (blob, name, text) => {
    const link = make("a", { href: URL.createObjectURL(blob), download: name });
    link.click();
    setTimeout(() => URL.revokeObjectURL(link.href), 60000);
    d.close();
    say(text, "success");
  };
  const template = async () => {
    try {
      const { file } = await api("template", { serial, name: "Mi orden", layout: layoutNow() });
      save(new Blob([file], { type: "application/octet-stream" }), "Mi orden.iconos", "Plantilla guardada en tus descargas. Quien tenga IconphoneChos puede abrirla en «Guardadas».");
    } catch (e) { d.close(); say(e.message, "error"); }
  };
  const d = roomySheet("share", make("div.head", {}, make("h2", {}, "Compartir tu pantalla")), make("div.preview", {}, picture),
    option("names", "Con los nombres de las apps"), wallpaper ? option("background", "Con mi fondo de pantalla") : "",
    make("p.tip", {}, "La imagen y la plantilla enseñan qué apps tienes. La plantilla no lleva widgets ni enlaces web."),
    buttons(make("button", { onclick: () => d.close() }, "Cerrar"), make("button", { onclick: template }, "Guardar plantilla"),
      make("button.primary", { onclick: () => picture.toBlob((blob) => (blob ? save(blob, "Mi pantalla.png", "Imagen guardada en tus descargas.") : say("No se pudo dibujar la imagen.", "error")), "image/png") }, "Guardar imagen")));
}

/// Todas las páginas, de cinco en cinco, con el Dock debajo. Es exactamente lo que se guarda.
function sharePicture() {
  const { homeScreenIconColumns: columns, homeScreenIconRows: rows } = ed.metrics, unit = units(1), gap = 18, edge = 24;
  const w = columns * unit.w + 28, h = rows * unit.h + 28, { dock } = ed.model, pages = ed.model.pages.filter((p) => p.length);
  const lines = Math.ceil(pages.length / 5), dockW = dock.length * unit.w + 28;
  const width = Math.max(Math.min(pages.length, 5) * (w + gap) - gap, dockW), height = lines * (h + gap) + (dock.length ? unit.h : -gap);
  const canvas = make("canvas", { width: (width + edge * 2) * 2, height: (height + edge * 2) * 2 }), c = canvas.getContext("2d");
  c.scale(2, 2);
  c.imageSmoothingQuality = "high";
  c.fillStyle = "#fff";
  c.fillRect(0, 0, width + edge * 2, height + edge * 2);
  const board = (x, y, bw, bh, list, across, top, names) => {
    c.save();
    c.beginPath(); c.roundRect(x, y, bw, bh, 30); c.clip();
    paintBackground(c, x, y, bw, bh);
    for (const s of spotsOf(ed, list, across, unit, x + 14, y + top)) paintSpot(c, s, unit, names);
    c.restore();
  };
  pages.forEach((page, i) => {
    const line = Math.floor(i / 5), inLine = Math.min(5, pages.length - line * 5), left = edge + (width - inLine * (w + gap) + gap) / 2;
    board(left + (i % 5) * (w + gap), edge + line * (h + gap), w, h, page, columns, 14, sharing.names);
  });
  if (dock.length) board(edge + (width - dockW) / 2, edge + lines * (h + gap), dockW, unit.h, dock, dock.length, (unit.h - unit.icon) / 2 - unit.top, false);
  return canvas;
}

function paintBackground(c, x, y, w, h) {
  if (sharing.background && wallpaper) {
    const zoom = Math.max(w / wallpaper.width, h / wallpaper.height);
    c.drawImage(wallpaper, x + (w - wallpaper.width * zoom) / 2, y, wallpaper.width * zoom, wallpaper.height * zoom);
    c.fillStyle = dimming();
    return c.fillRect(x, y, w, h);
  }
  // El mismo degradado que --ours en style.css, siempre en claro
  const base = c.createLinearGradient(x, y, x + w, y + h);
  [[0, "#1b4db1"], [0.45, "#2f6fd0"], [1, "#3b97e3"]].forEach(([at, color]) => base.addColorStop(at, color));
  c.fillStyle = base;
  c.fillRect(x, y, w, h);
  for (const [cx, cy, rx, ry, color] of [[1, 0.36, 0.7, 0.6, "#5cc0d8"], [0.45, 1, 0.8, 0.6, "#8a84c9"], [1, 1, 0.9, 0.6, "#f2a48c"]]) {
    c.save();
    c.translate(x + w * cx, y + h * cy); c.scale(w * rx, h * ry);
    const glow = c.createRadialGradient(0, 0, 0, 0, 0, 0.75);
    glow.addColorStop(0, color); glow.addColorStop(1, color + "00");
    c.fillStyle = glow;
    c.fillRect(-2, -2, 4, 4);
    c.restore();
  }
}

function paintSpot(c, spot, unit, names) {
  const { entry } = spot, item = ed.items[entry], middle = spot.x + spot.w / 2, y = spot.y + unit.top;
  c.textAlign = "center"; c.textBaseline = "middle";
  const box = (x, y, w, h, radius, fill) => { c.beginPath(); c.roundRect(x, y, w, h, radius); c.fillStyle = fill; c.fill(); };
  const app = (item, x, y, side) => {
    const image = item.bundle && icons.get(item.bundle)?.image;
    c.save();
    c.beginPath(); c.roundRect(x, y, side, side, side * 0.2257); c.clip();
    if (image) c.drawImage(image, x, y, side, side);
    else {
      const fill = c.createLinearGradient(0, y, 0, y + side);
      letterColors(item.name).forEach((color, i) => fill.addColorStop(i, color));
      c.fillStyle = fill; c.fillRect(x, y, side, side);
      if (side > 20) { c.fillStyle = "#fff"; c.font = `600 ${side * 0.45}px "Segoe UI",system-ui,sans-serif`; c.fillText(item.name.slice(0, 1).toUpperCase(), x + side / 2, y + side / 2); }
    }
    c.restore();
  };
  const write = (text, x, y, room, size) => {
    c.font = `500 ${size}px "Segoe UI",system-ui,sans-serif`;
    let shown = text;
    while (shown && c.measureText(shown === text ? text : shown + "…").width > room) shown = shown.slice(0, -1);
    c.save();
    c.shadowColor = "#00000073"; c.shadowBlur = 4; c.fillStyle = "#fff";
    c.fillText(shown === text ? text : shown.trimEnd() + "…", x, y);
    c.restore();
  };
  if (item?.kind === "widget") {
    const w = spot.w - 18, h = spot.h - 25;
    box(middle - w / 2, y, w, h, 24, "#ffffff2e");
    app(item, middle - 19, y + h / 2 - 30, 38);
    return names && write(widgetText(item), middle, y + h / 2 + 24, w - 16, 12.5);
  }
  const x = middle - unit.icon / 2;
  if (item) app(item, x, y, unit.icon);
  else {
    box(x, y, unit.icon, unit.icon, unit.icon * 0.2257, "#ffffff47");
    entry.pages.flat().slice(0, 9).forEach((key, i) => app(ed.items[key], x + unit.icon * (0.1175 + (i % 3) * 0.275), y + unit.icon * (0.1175 + Math.floor(i / 3) * 0.275), unit.icon * 0.215));
  }
  if (names) write(ed.name(entry), middle, y + unit.icon + 13, unit.w - 4, 12);
}
