// IconphoneChos — Copyright © 2026. Todos los derechos reservados.
// Estado, aparatos y edición con deshacer. Como Store.swift en la app de Mac.
// La interfaz son scripts sueltos que comparten nombres, en este orden: model (reglas, sin pantalla) → store →
// stage (dibujo) → drag (ratón) → panels → extras → app (teclado y arranque).
"use strict";

const { Editor, idOf, isFolder, newId, plain } = Model;
const $ = (id) => document.getElementById(id);
const token = new URLSearchParams(location.hash.slice(1)).get("t");
const reduced = matchMedia("(prefers-reduced-motion: reduce)").matches;
const clamp = (v, low, high) => Math.min(Math.max(v, low), high);
const icon = (name) => `<svg viewBox="0 0 20 20" aria-hidden="true"><use href="#i-${name}"/></svg>`;

/// make("button.primary", {onclick}, "texto", nodo…)
function make(tag, props = {}, ...children) {
  const [name, ...classes] = tag.split("."), node = document.createElement(name);
  if (classes.length) node.className = classes.join(" ");
  for (const [key, value] of Object.entries(props)) if (key === "html") node.innerHTML = value; else if (key in node) node[key] = value; else node.setAttribute(key, value);
  node.append(...children.filter((c) => c !== null && c !== undefined));
  return node;
}

// ================================================================ estado

let devices = [], serial = "", ed = null, base = null, preview = null;
let selection = new Set(), lifted = new Set(), lastClicked = null, cursor = null, bouncing = null;
let undoStack = [], redoStack = [], busy = false, zoom = 1, openFolder = null, heldFolder = null;
let genres = {}, loadingGenres = false, brightness = 0, wallpaper = null;
let noApple = false, storeOpened = false, appleProblem = ""; // Windows sin «Dispositivos Apple»
let connecting = false, watchTimer = null; // aún no hay ningún aparato autorizado
let news = new Set(), webs = [], sizes = null, loadingSizes = false; // apps nuevas, webs repetidas y espacio
const icons = new Map(); // bundle → {url, state: "loading" | "ok" | "none", color, image}

const shown = () => preview || ed;
const device = () => devices.find((d) => d.udid === serial);
/// Cuántos cambios hay sin aplicar. Se guarda la cuenta: se pregunta en cada redibujado.
const counted = { model: null, n: 0 };
function pending() {
  if (!ed) return 0;
  if (counted.model !== ed.model) Object.assign(counted, { model: ed.model, n: Object.values(Model.changes(base, ed)).reduce((a, b) => a + b, 0) });
  return counted.n;
}
const dirty = () => !!ed && JSON.stringify(ed.model) !== JSON.stringify(base.model);
const loadingIcons = () => [...icons.values()].some((i) => i.state === "loading");

/// Siempre con los campos en el mismo orden: así dos modelos iguales dan el mismo texto y se pueden comparar.
const folderOf = (e, uid) => ({ uid, folder: e.folder, name: e.name, pages: e.pages });

async function api(path, body) {
  const res = await fetch("/api/" + path, {
    method: body ? "POST" : "GET", headers: { "x-token": token, "content-type": "application/json" },
    body: body ? JSON.stringify(body) : undefined,
  });
  const data = await res.json().catch(() => ({}));
  if (!res.ok) throw Object.assign(new Error(data.error || `Error ${res.status}`), { code: data.code });
  return data;
}

let notice = null, noticeTimer = null;
/// Las pistas y los aciertos se van solos; los errores y lo que está en marcha se quedan.
/// `action` es lo que más probablemente se quiera hacer después: { text, run }.
function say(text, style = "info", action = null) {
  clearTimeout(noticeTimer);
  notice = text ? { text, style, action } : null;
  drawNotice();
  if (text && (style === "info" || style === "success")) noticeTimer = setTimeout(() => say(""), action ? 8000 : 5000);
}
const UNDO = { text: "Deshacer", run: () => undo() };
/// Lo primero que ve quien no conoce la app; se va para siempre con el primer clic o arrastre.
const HINT = { text: "Haz clic para elegir iconos y arrástralos a donde quieras.", style: "info" };
let touched = false;

async function run(text, task) {
  if (busy) return;
  busy = true; say(text, "working"); render();
  try { await task(); if (notice?.style === "working") say(""); }
  catch (e) { say(e.message, "error"); }
  finally { busy = false; render(); }
}

// ---------------------------------------------------------------- aparatos

async function refresh() {
  await run("Buscando aparatos…", async () => {
    try { devices = await api("devices"); noApple = false; }
    catch (e) { noApple = e.code === "no-service"; if (noApple) devices = []; throw e; }
  });
  const ready = devices.filter((d) => !d.error);
  connecting = !noApple && !notice && !ready.length;
  if (!ready.length) {
    clear();
    if (noApple || connecting) watch();
    return render();
  }
  await load((ready.find((d) => d.udid === serial) || ready.find((d) => d.type === "iPhone") || ready[0]).udid);
}

/// Mientras falte el servicio de Apple o un aparato autorizado se mira cada poco: la app sigue sola, sin
/// tener que pulsar nada.
function watch() {
  clearTimeout(watchTimer);
  watchTimer = setTimeout(async () => {
    if (busy || ed) return;
    try {
      const found = await api("devices");
      if (connecting && !found.some((d) => !d.error)) return watch();
    } catch (e) { if (noApple && e.code === "no-service") return watch(); }
    refresh();
  }, 3000);
}

async function installApple() {
  try { await api("apple-install", {}); storeOpened = true; appleProblem = ""; } catch (e) { appleProblem = e.message; }
  render();
}

function clear() {
  ed = base = preview = null;
  selection.clear(); lifted.clear();
  undoStack = []; redoStack = [];
  cursor = openFolder = heldFolder = lastClicked = null;
}

async function load(id) {
  if (busy) return;
  if (id !== serial) { icons.clear(); genres = {}; sizes = null; setWallpaper(null); }
  serial = id;
  clear();
  if (device()?.error) { say(device().error, "error"); return render(); }
  await run("Leyendo la pantalla de inicio…", async () => {
    const data = await api("load", { serial });
    const wrap = (e) => (typeof e === "string" ? e : folderOf(e, newId()));
    const { dock, pages, library, items } = data.model;
    ed = new Editor({ dock: dock.map(wrap), pages: pages.map((p) => p.map(wrap)), library }, items, data.metrics);
    ed.rememberPages();
    base = ed.copy();
    news = new Set(data.new); webs = data.webs || [];
  });
  if (!ed) return;
  if (news.size) say(news.size === 1 ? "Hay 1 app nueva desde la última vez." : `Hay ${news.size} apps nuevas desde la última vez.`, "info", { text: "Revisar", run: () => $("review").click() });
  for (const item of Object.values(ed.items)) loadIcon(item.bundle);
  loadWallpaper(id);
  loadGenres(id);
}

function loadIcon(bundle) {
  if (!bundle || icons.has(bundle)) return;
  const entry = { state: "loading", color: null, image: null, url: `/api/icon?serial=${encodeURIComponent(serial)}&bundle=${encodeURIComponent(bundle)}&t=${token}` };
  icons.set(bundle, entry);
  const image = new Image();
  const done = (state) => {
    entry.state = state;
    document.querySelectorAll(`.art[data-bundle="${CSS.escape(bundle)}"]`).forEach((n) => paintIcon(n, entry));
  };
  image.onload = () => {
    try {
      const canvas = new OffscreenCanvas(24, 24), context = canvas.getContext("2d");
      context.drawImage(image, 0, 0, 24, 24);
      entry.color = Model.iconColor(context.getImageData(0, 0, 24, 24).data);
    } catch { /* sin color va al final */ }
    entry.image = image;
    done("ok");
  };
  image.onerror = () => done("none");
  image.src = entry.url;
}

async function loadGenres(id) {
  if (Object.keys(genres).length || loadingGenres) return;
  loadingGenres = true;
  const found = await api("genres", { serial: id }).catch(() => ({}));
  if (id === serial) genres = found;
  loadingGenres = false;
}

/// El fondo del aparato vive solo en memoria: puede ser una foto personal.
async function loadWallpaper(id) {
  if (document.body.style.getPropertyValue("--wall")) return;
  try {
    const res = await fetch(`/api/wallpaper?serial=${encodeURIComponent(id)}&t=${token}`);
    if (!res.ok) return;
    const image = await createImageBitmap(await res.blob()), w = 216, h = Math.round((image.height * w) / image.width);
    const canvas = make("canvas", { width: w, height: h }), context = canvas.getContext("2d");
    context.imageSmoothingQuality = "high";
    context.drawImage(image, 0, 0, w, h);
    const pixels = context.getImageData(0, 0, w, h);
    if (!Model.cleanBackdrop(pixels.data, w, h) || id !== serial) return;
    context.putImageData(pixels, 0, 0);
    let light = 0;
    for (let i = 0; i < pixels.data.length; i += 4) light += pixels.data[i] * 0.299 + pixels.data[i + 1] * 0.587 + pixels.data[i + 2] * 0.114;
    brightness = light / (w * h) / 255;
    setWallpaper(canvas.toDataURL(), canvas);
  } catch { /* nos quedamos con el fondo propio */ }
}

/// Sobre un fondo claro los nombres, que son blancos, no se leerían.
const dimming = () => `rgb(0 0 0 / ${Math.max(0, brightness - 0.5) * 0.6})`;

function setWallpaper(url, canvas = null) {
  wallpaper = canvas;
  if (!url) return document.body.style.removeProperty("--wall");
  const dim = dimming();
  document.body.style.setProperty("--wall", `linear-gradient(${dim}, ${dim}), url(${url})`);
}

// ---------------------------------------------------------------- editar

/// Aplica un cambio sobre una copia y guarda lo anterior para deshacer. `edit` devuelve el motivo si no se puede.
function change(edit) {
  if (!ed || busy) return false;
  const copy = ed.copy(), why = edit(copy);
  if (why) { say(why, "error"); return false; }
  const before = JSON.stringify(ed.model);
  if (JSON.stringify(copy.model) === before) return false;
  undoStack.push(before);
  if (undoStack.length > 100) undoStack.shift();
  redoStack = [];
  ed = copy; touched = true;
  if (notice?.style !== "working") say("");
  render();
  return true;
}

function travel(from, to) {
  if (!from.length || busy) return;
  to.push(JSON.stringify(ed.model));
  ed.model = JSON.parse(from.pop());
  selection.clear(); openFolder = null;
  if (notice?.style !== "working") say("");
  render();
}
const undo = () => travel(undoStack, redoStack), redo = () => travel(redoStack, undoStack);

const selected = () => (ed ? ed.ordered(selection) : []);
/// La selección entera si el icono está en ella; si no, solo ese icono.
const group = (id) => (selection.has(id) ? selected() : [id]);
const move = (ids, target, before = null) => change((e) => e.move(ids, target, before, openFolder));
const toNewPage = (ids) => move(ids, { type: "page", i: ed.model.pages.length });
const newPage = () => change((e) => { e.model.pages.push([]); });

function hide(ids) {
  const widgets = ids.filter((id) => ed.items[id]?.kind === "widget").length, apps = ids.length - widgets;
  if (!move(ids, { type: "library" })) return;
  ids.forEach((id) => selection.delete(id));
  render();
  // Desaparecen de la vista: hay que decir dónde están
  say(!apps ? (widgets === 1 ? "Widget quitado." : `${widgets} widgets quitados.`)
    : widgets ? `${ids.length} elementos quitados. Las apps siguen en la Biblioteca.`
      : apps === 1 ? `«${ed.items[ids[0]].name}» ya no está en la pantalla. Sigue en la Biblioteca.` : `${apps} apps fuera de la pantalla. Siguen en la Biblioteca.`, "success", UNDO);
}

/// Vuelve a lo que tiene el aparato. Es un cambio más, así que también se puede deshacer.
function discard() {
  openFolder = null; selection.clear();
  if (change((e) => { e.model = structuredClone(base.model); })) say("Cambios descartados.", "success", UNDO);
}

function makeFolder(ids) {
  let created = null;
  if (!ed?.fitInFolder(ids)) return say("En una carpeta solo caben iconos.", "error");
  if (!change((e) => { created = e.makeFolder(ids); })) return;
  selection.clear();
  showFolder(created, true);
}

function click(id, event = {}) {
  touched = true;
  if (notice?.style === "info") say(""); else drawNotice();
  const a = event.shiftKey && lastClicked ? ed.find(lastClicked) : null, b = ed.find(id);
  if (a && b && a.list === b.list) a.list.slice(Math.min(a.index, b.index), Math.max(a.index, b.index) + 1).forEach((e) => selection.add(idOf(e)));
  else if (!selection.delete(id)) selection.add(id);
  lastClicked = id; cursor = null;
  render();
}

function clearSelection() { selection.clear(); cursor = null; render(); }

function arrange(pages, key, grouping = false) {
  const done = change((e) => e.arrange(pages, key, {
    grouping, category: (item) => Model.category(item, genres), color: (item) => icons.get(item.bundle)?.color ?? null,
  }));
  if (done) say(`Ordenado por ${{ name: "nombre", category: "categoría", color: "color" }[key]}.`, "success", UNDO);
}
