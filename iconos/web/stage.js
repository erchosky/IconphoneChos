// IconphoneChos — Copyright © 2026. Todos los derechos reservados.
// El lienzo: dónde va cada cosa y cómo se dibuja. Como BoardMap, StageView y Panels en la app de Mac.
"use strict";

// ================================================================ medidas (las de BoardMap.swift)

const TOP = 58, CAPTION = 34, BOTTOM = 138, LIBRARY = 316;
const map = { board: null, dock: null, folder: null, library: null, w: 0, h: 0 };
const units = (u) => ({ u, icon: 60 * u, w: 78 * u, h: 92 * u, top: 7 * u });

function spotsOf(e, list, columns, unit, x, y, target) {
  return e.pack(list, columns).map((c) => ({
    id: idOf(c.entry), entry: c.entry, target, x: x + c.x * unit.w, y: y + c.y * unit.h, w: c.w * unit.w, h: c.h * unit.h,
  }));
}

/// Por defecto una página entera cabe en la ventana; el zoom multiplica a partir de ahí.
function boardMap(e, width, height) {
  const columns = e.metrics.homeScreenIconColumns, rows = e.metrics.homeScreenIconRows, tall = height - TOP;
  const natural = { w: columns * 78 + 26, h: rows * 92 + 40 };
  const fit = Math.min((tall - BOTTOM - CAPTION - 24) / natural.h, (width - 48) / natural.w);
  const u = clamp(clamp(fit, 0.6, 1.1) * zoom, 0.35, 1.8), unit = units(u);
  const w = natural.w * u, h = natural.h * u, gap = 26, count = e.model.pages.length + 1;
  const row = Math.min(count, Math.max(1, Math.floor((width - 40 + gap) / (w + gap)))), left = (width - row * (w + gap) + gap) / 2;
  const frame = (i) => ({ x: left + (i % row) * (w + gap), y: TOP + 8 + CAPTION + Math.floor(i / row) * (h + CAPTION + 18), w, h });
  const pages = e.model.pages.map((_, i) => frame(i)), extra = frame(count - 1);
  return {
    unit, pages, newPage: extra, corner: 38 * u, height: extra.y + h + BOTTOM,
    spots: e.model.pages.flatMap((list, i) => spotsOf(e, list, columns, unit, pages[i].x + 13 * u, pages[i].y + 20 * u, { type: "page", i })),
  };
}

function dockMap(e, width, height) {
  const count = Math.max(e.model.dock.length, 2), unit = units(Math.min(0.9, (width - 60) / (count * 78 + 20))), { u } = unit;
  const w = count * unit.w + 20 * u, h = unit.icon + 26 * u, x = (width - w) / 2, y = height - h - 14;
  const start = width / 2 - (e.model.dock.length * unit.w) / 2;
  return { unit, x, y, w, h, spots: e.model.dock.map((entry, i) => ({ id: idOf(entry), entry, target: { type: "dock" }, x: start + i * unit.w, y: y + 13 * u - unit.top, w: unit.w, h: unit.icon + unit.top * 2 })) };
}

function folderMap(e, folder, width, height) {
  const columns = e.metrics.homeScreenIconFolderColumns, rows = e.metrics.homeScreenIconFolderRows, count = Math.max(folder.pages.length, 1), pad = 20, gap = 18;
  // Se encoge hasta que caben todas las páginas de la carpeta
  for (let u = 1.15; ; u -= 0.05) {
    const w = columns * 78 * u + pad * 2, h = rows * 92 * u + pad * 2, row = Math.min(count, Math.max(1, Math.floor((width * 0.9 + gap) / (w + gap))));
    const lines = Math.ceil(count / row), total = { w: row * (w + gap) - gap, h: lines * (h + gap) - gap };
    if (total.h > height - 230 && u >= 0.4) continue;
    const x = (width - total.w) / 2, y = Math.max(120, (height - total.h) / 2), unit = units(u);
    const panels = Array.from({ length: count }, (_, i) => ({ x: x + (i % row) * (w + gap), y: y + Math.floor(i / row) * (h + gap), w, h }));
    return { unit, panels, x, y, w: total.w, h: total.h, spots: folder.pages.flatMap((list, i) => spotsOf(e, list, columns, unit, panels[i].x + pad, panels[i].y + pad, { type: "folder", id: folder.uid, i })) };
  }
}

function libraryMap(e) {
  const wanted = plain($("libsearch").value.trim()), unit = units(0.88);
  const list = e.model.library.filter((x) => plain(e.name(x)).includes(wanted)), spots = spotsOf(e, list, 4, unit, (LIBRARY - 4 * unit.w) / 2, 4, { type: "library" });
  return { unit, spots, height: Math.max(0, ...spots.map((s) => s.y + s.h)) + 16, wanted };
}

// ================================================================ dibujar

const place = (node, r) => { node.style.translate = `${r.x}px ${r.y}px`; node.style.width = r.w + "px"; node.style.height = r.h + "px"; };

/// Misma luz para todos los que no tienen imagen: solo cambia el tono.
function letterColors(text) {
  let h = 7;
  for (const c of text) h = (h * 131 + c.codePointAt(0)) % 9973;
  const hue = (h % 12) * 30;
  return [`oklch(.72 .13 ${hue})`, `oklch(.6 .14 ${hue})`];
}
const letterColor = (text) => `linear-gradient(${letterColors(text)})`;

function paintIcon(node, entry) {
  if (entry?.state !== "ok" || node.classList.contains("loaded")) return;
  node.prepend(make("img", { src: entry.url, alt: "", draggable: false }));
  node.classList.add("loaded");
}

function appArt(item) {
  const node = make("div.art", {}, item.name.slice(0, 1).toUpperCase());
  node.style.background = letterColor(item.name);
  if (item.bundle) { node.dataset.bundle = item.bundle; paintIcon(node, icons.get(item.bundle)); }
  return node;
}

const widgetText = (item) => (item.stack > 1 ? `Pila de ${item.stack} widgets` : item.name === "Widget" ? item.name : `Widget de ${item.name}`);

function art(e, entry) {
  if (isFolder(entry)) return make("div.art.folder", {}, ...entry.pages.flat().slice(0, 9).map((id) => appArt(e.items[id])));
  const item = e.items[entry];
  if (item.kind !== "widget") return appArt(item);
  const text = widgetText(item);
  const picture = item.bundle && icons.get(item.bundle)?.state !== "none" ? appArt(item) : make("span", { html: icon(item.stack > 1 ? "stack" : "widget") });
  return make("div.art.card", {}, picture, text);
}

/// Una capa de iconos. Los elementos se reutilizan por clave: así, al cambiar de sitio, se animan solos.
class Layer {
  constructor(host) { this.host = host; this.nodes = new Map(); }

  draw(e, spots, unit) {
    this.host.style.setProperty("--u", unit.u);
    const alive = new Set();
    for (const spot of spots) {
      const { id, entry } = spot, item = e.items[id], name = e.name(entry);
      alive.add(id);
      let node = this.nodes.get(id);
      const face = isFolder(entry) ? name + entry.pages.flat().slice(0, 9) : `${name}|${item.kind === "widget" && icons.get(item.bundle)?.state === "none"}`;
      if (!node) {
        node = make("div.tile", { role: "option", id: `t-${this.host.id}-${id}` }, make("div.box"), make("span.name"));
        node.dataset.id = id;
        this.nodes.set(id, node);
        this.host.append(node);
      }
      if (node.face !== face) {
        node.face = face;
        const badge = { extra: "2º", webclip: "web" }[item?.kind];
        node.firstChild.replaceChildren(art(e, entry), ...(badge ? [make("span.badge", {}, badge)] : []), make("i.check", { html: icon("check") }));
        node.lastChild.textContent = name;
        node.title = name;
        node.setAttribute("aria-label", name);
      }
      const state = { widget: item?.kind === "widget", selected: selection.has(id), slot: lifted.has(id), cursor: cursor === id, bounce: bouncing === id,
        into: drag.target?.into === id, merge: drag.target?.merge === id };
      for (const [key, on] of Object.entries(state)) node.classList.toggle(key, on);
      node.ariaSelected = String(state.selected);
      place(node, spot);
    }
    for (const [id, node] of this.nodes) if (!alive.has(id)) {
      this.nodes.delete(id);
      node.removeAttribute("id");
      node.classList.add("gone");
      setTimeout(() => node.remove(), 200);
    }
  }
}

const layers = { board: new Layer($("canvas")), dock: new Layer($("docktiles")), folder: new Layer($("foldertiles")), library: new Layer($("libtiles")) };
const pageNodes = [], panelNodes = [];
const newPageNode = make("button", { id: "newpage", tabIndex: -1 });
$("canvas").append(newPageNode);

/// `still`: sin animar (cambio de tamaño de la ventana, primera vez).
function render(still = false) {
  const e = shown(), stage = $("stage");
  if (still) { stage.classList.add("still"); requestAnimationFrame(() => requestAnimationFrame(() => stage.classList.remove("still"))); }
  document.body.classList.toggle("empty", !e);
  drawTop();
  if (!e) { $("library").hidden = true; $("folder").hidden = true; return drawEmpty(); }

  const library = $("showlib").ariaPressed === "true";
  map.w = stage.clientWidth; map.h = stage.clientHeight;
  const width = map.w - (library ? LIBRARY + 12 : 0);
  map.board = boardMap(e, width, map.h);
  map.dock = dockMap(e, width, map.h);
  map.library = library ? libraryMap(e) : null;

  // páginas
  const { board, dock } = map;
  $("canvas").style.height = Math.max(board.height, map.h) + "px";
  $("canvas").style.setProperty("--corner", board.corner + "px");
  board.pages.forEach((frame, i) => {
    const node = (pageNodes[i] ??= makePage(i)), free = e.capacity - e.used(e.model.pages[i]);
    if (!node.isConnected) $("canvas").prepend(node);
    node.querySelector("small").textContent = free > 0 ? `${free} ${free === 1 ? "hueco" : "huecos"}` : "Llena";
    place(node, { x: frame.x, y: frame.y - CAPTION, w: frame.w, h: frame.h + CAPTION });
  });
  pageNodes.splice(board.pages.length).forEach((n) => n.remove());
  place(newPageNode, board.newPage);
  const target = !!drag.target?.newPage;
  newPageNode.classList.toggle("target", target);
  if (newPageNode.state !== target) { newPageNode.state = target; newPageNode.innerHTML = icon("plus") + (target ? "Suelta para crearla" : "Nueva página"); }
  layers.board.draw(e, board.spots, board.unit);

  // Dock
  place($("dock"), dock);
  $("dock").style.borderRadius = 30 * dock.unit.u + "px";
  layers.dock.draw(e, dock.spots, dock.unit);

  // Biblioteca
  $("library").hidden = !library;
  if (library) {
    $("libtiles").style.height = map.library.height + "px";
    layers.library.draw(e, map.library.spots, map.library.unit);
    $("libcount").textContent = map.library.spots.length;
    $("libempty").textContent = map.library.spots.length ? "" : map.library.wanted ? "Ninguna app coincide." : "Todas las apps están en la pantalla. Arrastra aquí las que quieras quitar.";
    $("library").classList.toggle("target", !!drag.target?.library);
  }

  drawFolder(e);
  drawFloat(width);
  stage.setAttribute("aria-activedescendant", cursor ? `t-${openFolder ? "foldertiles" : "canvas"}-${cursor}` : "");
}

function makePage(i) {
  const options = make("button", { html: icon("more"), title: "Opciones de la página", "aria-label": `Opciones de la página ${i + 1}`, tabIndex: -1 });
  options.onclick = () => {
    const last = ed.model.pages.length - 1, sort = (key, text) => ({ text, run: () => arrange([i], key) });
    openMenu(options, [
      { text: "Seleccionar todo", icon: "check", run: () => { ed.model.pages[i].forEach((e) => selection.add(idOf(e))); render(); } },
      null, { title: "Ordenar esta página" }, sort("name", "Por nombre"), sort("category", "Por categoría"), sort("color", "Por color"),
      null, { text: "Mover página antes", off: i === 0, run: () => change((e) => { e.movePage(i, -1); }) },
      { text: "Mover página después", off: i === last, run: () => change((e) => { e.movePage(i, 1); }) },
    ]);
  };
  return make("div.page", {}, make("div.screen"), make("div.caption", {}, make("h3", {}, `Página ${i + 1}`), make("small"), options));
}

function drawTop() {
  const d = device(), kind = `${d?.name} ${d?.model} ${d?.type}`.toLowerCase().includes("ipad") ? "ipad" : "iphone", edits = !!ed && !busy;
  $("device").innerHTML = icon(kind) + icon("down");
  $("title").firstChild.textContent = d?.name || "IconphoneChos";
  $("title").lastChild.textContent = d && !d.error ? `${d.model} · ${d.connection}` : "";
  $("undo").disabled = !undoStack.length || busy;
  $("redo").disabled = !redoStack.length || busy;
  for (const id of ["find", "sort", "review", "layouts", "showlib", "more"]) $(id).disabled = !edits;
  $("review").classList.toggle("news", !!ed && news.size > 0);
  $("device").disabled = busy;
  const n = pending(), some = dirty(), text = !some ? "Sin cambios" : n ? `Aplicar ${n} ${n === 1 ? "cambio" : "cambios"}` : "Aplicar", apply = $("apply");
  apply.disabled = !edits || !some;
  apply.title = some ? "Escribir los cambios en el aparato (Ctrl+Intro)" : "Lo que ves es lo que tiene el aparato";
  if (apply.textContent !== text) {
    apply.textContent = text;
    if (some) apply.animate?.([{ scale: 1.06 }, { scale: 1 }], { duration: reduced ? 0 : 260, easing: "ease-out" });
  }
  document.body.classList.toggle("connect", !ed && !busy);
}

function drawEmpty() {
  const working = busy || (!notice && !connecting && !noApple), d = device();
  $("empty").className = working ? "busy" : "";
  $("empty").innerHTML = icon(working ? "iphone" : "connect");
  if (working) return $("empty").append(make("p", {}, notice?.text || ""));
  if (noApple) {
    return $("empty").append(make("h1", {}, "Falta «Dispositivos Apple»"),
      make("p", {}, "Es el programa gratuito de Apple con el que Windows habla con tu iPhone o iPad. Solo se instala una vez."),
      make("button.primary", { onclick: installApple }, storeOpened ? "Abrir la Tienda otra vez" : "Instalar Dispositivos Apple"),
      storeOpened ? make("p.wait", {}, make("i.spin"), "En la Tienda, pulsa «Obtener». Cuando termine, esto sigue solo.") : "",
      appleProblem ? make("p", {}, appleProblem) : "",
      make("p.small", {}, "¿Ya lo tienes? Ábrelo una vez desde el menú Inicio. ¿No se abre la Tienda? ", make("a", { href: "https://apps.microsoft.com/detail/9NP83LWLPZ9K", target: "_blank", rel: "noreferrer" }, "Usa la página web"), "."));
  }
  if (connecting) {
    const step = (title, detail) => make("li", {}, make("div", {}, make("strong", {}, title), make("small", {}, detail)));
    return $("empty").append(make("h1", {}, devices.length ? "Falta autorizar este ordenador" : "Conecta tu iPhone o iPad"),
      make("ol", {}, step("Enchúfalo con el cable", "Solo la primera vez; después vale el Wi-Fi"), step("Desbloquéalo", "Con tu código, Face ID o Touch ID"), step("Pulsa «Confiar»", "El aviso sale en la pantalla del aparato")),
      make("p.wait", {}, make("i.spin"), "En cuanto lo detecte, seguirá solo."));
  }
  $("empty").append(make("h1", {}, d?.name ? `No se pudo leer «${d.name}»` : "Algo no ha ido bien"), make("p", {}, notice?.text || ""), make("button.primary", { onclick: refresh }, "Reintentar"));
}

const current = () => notice || (ed && !busy && !touched ? HINT : null);

function drawNotice() {
  const node = $("notice"), old = node.dataset.text, notice = current();
  node.dataset.text = notice?.text || "";
  if (!shown()) return drawEmpty();
  node.hidden = !notice || (busy && $("dialog").open);
  if (!notice || old === notice.text) return;
  node.className = "glass " + notice.style;
  const mark = { working: '<i class="spin"></i>', info: icon(notice === HINT ? "pointer" : "review"), success: icon("check"), error: icon("warn") }[notice.style];
  node.innerHTML = mark;
  node.append(make("span", {}, notice.text));
  if (notice.action) node.append(make("button.do", { onclick: () => { say(""); notice.action.run(); } }, notice.action.text));
  if (notice.style === "error") node.append(make("button", { html: icon("close"), "aria-label": "Cerrar aviso", onclick: () => say("") }));
}

function drawFloat(width) {
  const node = $("float"), bar = $("selection"), ids = selected();
  node.style.width = width + "px";
  node.style.bottom = map.h - map.dock.y + 12 + "px";
  bar.hidden = !ids.length || !!openFolder || drag.active || !!drag.marquee;
  if (bar.hidden || bar.key === ids.join()) return;
  bar.key = ids.join();
  const alone = ids.length === 1 && ed.folder(ids[0]);
  bar.replaceChildren(
    make("span", {}, ids.length === 1 ? "1 seleccionado" : `${ids.length} seleccionados`),
    alone ? make("button", { html: icon("folder") + "Abrir", onclick: () => showFolder(ids[0]) })
      : make("button", { html: icon("folder") + "Crear carpeta", disabled: !ed.fitInFolder(ids), onclick: () => makeFolder(ids) }),
    make("button", { html: icon("move") + "Mover a", onclick: (e) => openMenu(e.currentTarget, moveItems(ids)) }),
    make("button", { html: icon("remove") + "Quitar", title: "Quitar de la pantalla: las apps siguen instaladas, en la Biblioteca", onclick: () => hide(ids) }),
    make("button", { html: icon("close"), "aria-label": "Quitar selección", title: "Quitar selección (Esc)", onclick: clearSelection }),
  );
}

// ---------------------------------------------------------------- carpeta

function drawFolder(e) {
  const node = $("folder"), id = openFolder || heldFolder, folder = id && e.folder(id);
  if (!folder) { map.folder = null; node.hidden = true; return; }
  const m = folderMap(e, folder, map.w, map.h), from = [...map.dock.spots, ...map.board.spots].find((s) => s.id === id);
  map.folder = openFolder ? m : null;
  node.classList.toggle("held", !openFolder);
  if (from) {
    const lift = from.target.type === "page" ? $("board").scrollTop : 0;
    node.style.setProperty("--ox", from.x + from.w / 2 + "px");
    node.style.setProperty("--oy", from.y + from.h / 2 - lift + "px");
  }
  $("foldertiles").style.setProperty("--corner", "38px");
  m.panels.forEach((r, i) => { const p = (panelNodes[i] ??= make("div.panel")); if (!p.isConnected) $("foldertiles").prepend(p); place(p, r); });
  panelNodes.splice(m.panels.length).forEach((p) => p.remove());
  layers.folder.draw(e, m.spots, m.unit);
  const name = $("foldername");
  if (document.activeElement !== name) name.value = folder.name;
  name.style.translate = `${m.x + m.w / 2 - 210}px ${m.y - 62}px`;
  const bar = $("folderbar"), ids = selected();
  bar.replaceChildren(
    ...(ids.length ? [make("button", { html: icon("move") + "Sacar de la carpeta", onclick: () => takeOut(ids) })] : []),
    make("button", { html: icon("plus") + "Añadir página", disabled: folder.pages.some((p) => !p.length), onclick: () => change((x) => { x.folder(id).pages.push([]); }) }),
    make("button", { onclick: closeFolder }, "Listo"),
  );
  bar.hidden = drag.active;
  bar.style.translate = `calc(${m.x + m.w / 2}px - 50%) ${m.y + m.h + 22}px`;
}

function showFolder(id, naming = false) {
  if (!ed?.folder(id)) return;
  selection.clear();
  openFolder = id;
  const node = $("folder");
  node.hidden = false;
  node.classList.add("closed"); // nace pequeña, desde su icono
  render(true);
  requestAnimationFrame(() => requestAnimationFrame(() => {
    $("stage").classList.remove("still");
    node.classList.remove("closed");
    if (naming) $("foldername").select();
  }));
}

function closeFolder() {
  if (!openFolder) return;
  renameFolder();
  $("foldername").blur();
  $("folder").classList.add("closed");
  selection.clear();
  openFolder = null; heldFolder = null;
  counted.model = null;
  ed.prune(); // las que se han quedado vacías desaparecen, sin otro paso de «Deshacer»
  setTimeout(() => { if (!openFolder) { $("folder").hidden = true; } }, reduced ? 0 : 260);
  const node = $("folder"), keep = node.hidden;
  render();
  node.hidden = keep;
  $("stage").focus();
}

function renameFolder() {
  const id = openFolder, name = $("foldername").value.trim();
  if (id && name && ed.folder(id) && ed.folder(id).name !== name) change((e) => { e.folder(id).name = name; });
}

function takeOut(ids) {
  const where = ed.find(openFolder);
  if (move(ids, { type: "page", i: where.type === "page" ? where.i : 0 })) clearSelection();
}
