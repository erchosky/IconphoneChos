// IconphoneChos — Copyright © 2026. Todos los derechos reservados.
// Menús, hojas de confirmación, buscar, ordenar, guardadas y revisar. Como Tools y ContentView en la app de Mac.
"use strict";

// ---------------------------------------------------------------- menús

function openMenu(anchor, items) {
  const menu = $("menu");
  if (menu.matches(":popover-open")) menu.hidePopover();
  menu.replaceChildren(...items.map((item) => {
    if (!item) return make("hr");
    if (item.title) return make("p", {}, item.title);
    const b = make("button", { html: item.icon ? icon(item.icon) : "", disabled: !!item.off, role: "menuitem" }, item.text);
    if (item.danger) b.classList.add("danger");
    b.onclick = () => { menu.hidePopover(); item.run(); };
    return b;
  }));
  const at = anchor instanceof Element ? anchor.getBoundingClientRect() : { left: anchor.x, right: anchor.x, top: anchor.y, bottom: anchor.y };
  popAt(menu, at, 6);
}

function popAt(node, at, gap = 10) {
  node.showPopover();
  const w = node.offsetWidth, h = node.offsetHeight, below = at.bottom + gap + h < innerHeight - 8;
  node.style.left = clamp(at.left + (node.id === "panel" ? (at.right - at.left - w) / 2 : 0), 8, innerWidth - w - 8) + "px";
  node.style.top = (below ? at.bottom + gap : Math.max(8, at.top - gap - h)) + "px";
}

const moveItems = (ids) => [
  { text: "Dock", run: () => move(ids, { type: "dock" }) }, null,
  ...ed.model.pages.map((_, i) => ({ text: `Página ${i + 1}`, run: () => move(ids, { type: "page", i }) })),
  { text: "Página nueva", icon: "plus", run: () => toNewPage(ids) },
];

$("stage").addEventListener("contextmenu", (e) => {
  if (e.target.closest("input")) return;
  e.preventDefault();
  const id = e.target.closest(".tile")?.dataset.id;
  if (!id || !ed || busy) return;
  const ids = group(id), at = { x: e.clientX, y: e.clientY };
  openMenu(at, [
    ...(ids.length > 1 ? [{ title: `${ids.length} seleccionados` }] : []),
    ...(ids.length === 1 && ed.folder(id) ? [{ text: "Abrir carpeta", icon: "folder", run: () => showFolder(id) }] : []),
    ...(ed.fitInFolder(ids) ? [{ text: "Crear carpeta", icon: "folder", run: () => makeFolder(ids) }] : []),
    { text: "Mover a…", icon: "move", run: () => openMenu(at, moveItems(ids)) }, null,
    { text: "Quitar de la pantalla", icon: "remove", run: () => hide(ids) },
  ]);
});

$("device").onclick = () => openMenu($("device"), [
  ...devices.map((d) => ({ text: d.name, icon: d.udid === serial ? "check" : /ipad/i.test(`${d.name} ${d.model}`) ? "ipad" : "iphone", run: () => { if (d.udid !== serial) leaving(() => load(d.udid)); } })),
  ...(devices.length ? [null] : []),
  { text: "Buscar aparatos", icon: "search", run: () => leaving(refresh) },
  ...(device()?.connection === "cable" ? [{ text: "Activar Wi-Fi", run: () => run("Activando Wi-Fi…", async () => { await api("wifi", { serial }); say("Wi-Fi activado. Ya puedes quitar el cable.", "success"); }) }] : []),
]);

$("more").onclick = () => openMenu($("more"), [
  { text: "Descartar cambios", icon: "undo", off: !dirty(), run: discard },
  { text: "Volver a leer el aparato", icon: "redo", run: () => leaving(() => load(serial)) },
  { text: "Copias de seguridad…", icon: "layouts", run: showBackups }, null,
  { text: "Compartir…", icon: "share", run: showShare },
  { text: "Espacio que ocupan las apps…", icon: "drive", run: showSpace }, null,
  { text: "Acercar", run: () => setZoom(zoom * 1.2) }, { text: "Alejar", run: () => setZoom(zoom / 1.2) }, { text: "Ajustar a la ventana", run: () => setZoom(1) },
]);

function setZoom(value, still = false) { zoom = clamp(value, 0.5, 2); render(still); }

const when = (date, options) => date.toLocaleString("es", options);
function backupDate(name) {
  const d = name.match(/^(\d{4})(\d\d)(\d\d)-(\d\d)(\d\d)(\d\d)/);
  return d ? when(new Date(d[1], d[2] - 1, d[3], d[4], d[5], d[6]), { day: "numeric", month: "long", hour: "2-digit", minute: "2-digit", second: "2-digit" }) : name;
}

async function showBackups() {
  const list = await api("backups", { serial }).catch((e) => { say(e.message, "error"); });
  if (!list) return;
  const items = list.slice(0, 15).map((name) => ({ text: backupDate(name), run: () => confirmWrite("restore", { name }, backupDate(name)) }));
  openMenu($("more"), [{ title: items.length ? "Copias de seguridad" : "Aún no hay copias. Se crean solas al aplicar." }, ...items]);
}

// ---------------------------------------------------------------- hojas de confirmación

function sheet(mark, title, ...content) {
  const d = $("dialog");
  d.className = "";
  d.replaceChildren(mark, make("h2", {}, title), ...content.filter(Boolean));
  if (!d.open) d.showModal();
  return d;
}
const big = (name, kind = "") => make("div.big" + kind, { html: icon(name) });
const buttons = (...all) => make("footer", {}, ...all);

/// Lo hace ya si no hay cambios pendientes; si los hay, pregunta antes.
function leaving(action) {
  if (!dirty()) return action();
  const d = sheet(big("warn"), "¿Descartar los cambios?", make("p", {}, "Lo que has movido aún no está en el aparato y se perderá."),
    buttons(make("button", { onclick: () => d.close() }, "Cancelar"), make("button.danger", { onclick: () => { d.close(); action(); } }, "Descartar")));
  d.locked = false;
}

/// Desde iOS 18 se pueden dejar huecos entre iconos, y al escribir se pierden.
const mayHaveGaps = () => !(parseInt(device()?.ios, 10) < 18);

function confirmWrite(kind, extra = {}, date = "") {
  const name = `«${device()?.name}»`, apply = kind === "apply", picture = $("device").innerHTML.includes("ipad") ? "ipad" : "iphone";
  const rows = [], n = Model.changes(base, ed);
  const row = (count, mark, one, many) => { if (count) rows.push(make("li", { html: icon(mark) }, count === 1 ? one : `${count} ${many}`)); };
  if (apply) {
    row(n.moved, "move", "1 icono cambia de sitio", "iconos cambian de sitio");
    row(n.created, "folder", "1 carpeta nueva", "carpetas nuevas");
    row(n.renamed, "folder", "1 carpeta cambia de nombre", "carpetas cambian de nombre");
    row(n.removed, "folder", "1 carpeta desaparece", "carpetas desaparecen");
    row(n.added, "plus", "1 app vuelve a la pantalla", "apps vuelven a la pantalla");
    row(n.hidden, "library", "1 app pasa a la Biblioteca", "apps pasan a la Biblioteca");
    row(n.widgets, "remove", "1 widget se quita", "widgets se quitan");
  }
  const text = apply ? `Cambia la pantalla de ${name}. Antes se guarda una copia, así que podrás volver atrás.`
    : `${name} volverá a estar como el ${date}. Lo que tiene ahora también se guarda.${dirty() ? " Los cambios que no has aplicado se perderán." : ""}`;
  const widgets = apply && ed.model.library.some((e) => ed.items[e].kind === "widget");
  const d = sheet(big(picture), apply ? `¿Aplicar ${pending() > 1 ? pending() + " cambios" : "el cambio"}?` : "¿Volver a esta pantalla?", make("p", {}, text), rows.length ? make("ul", {}, ...rows) : null,
    widgets ? make("p.warn", {}, "Los widgets quitados no se pueden volver a añadir desde el ordenador; tendrías que hacerlo en el aparato.") : null,
    make("p.tip", {}, "Déjalo desbloqueado y con la pantalla encendida." + (mayHaveGaps() ? " Si tenías huecos libres entre iconos, se cerrarán." : "")),
    buttons(make("button", { onclick: () => d.close() }, "Cancelar"), make("button.primary", { onclick: () => write(kind, extra, picture) }, apply ? "Aplicar" : "Volver a esta")));
  d.locked = false;
}

async function write(kind, extra, picture) {
  const d = sheet(big(picture, ".busy"), "Escribiendo y comprobando…", make("p", {}, `No bloquees «${device()?.name}» hasta que termine.`));
  d.locked = true;
  const { dock, pages, library } = ed.model;
  let result = null, problem = "Ya hay otra operación en marcha. Espera a que termine.";
  await run("Escribiendo y comprobando…", async () => {
    try { result = await api(kind, { serial, layout: { dock, pages, library }, ...extra }); } catch (e) { problem = e.message; }
  });
  // Si no se pudo escribir, se conservan los cambios para reintentar
  if (result) { const keep = result.ok ? null : ed.model; await load(serial); if (keep && ed) problem = result.message; }
  const ok = !!result?.ok;
  d.locked = false;
  sheet(big(ok ? "check" : "warn", ok ? ".ok" : ".bad"), ok ? "Listo" : "No se ha podido",
    make("p", {}, ok ? result.note || `«${device()?.name}» ya tiene la pantalla nueva. Míralo.` : problem),
    // Quien se arrepiente lo hace ahora, al mirar el móvil: que no tenga que buscar la copia
    buttons(ok && kind === "apply" ? make("button", { onclick: () => confirmWrite("restore", { name: result.backup }, backupDate(result.backup)) }, "Volver a la anterior") : "",
      make("button.primary", { onclick: () => d.close(), autofocus: true }, ok ? "Hecho" : "Cerrar")));
}
$("dialog").oncancel = (e) => { if ($("dialog").locked) e.preventDefault(); };
$("dialog").onclose = () => { drawNotice(); $("stage").focus(); };
$("apply").onclick = () => confirmWrite("apply");

// ---------------------------------------------------------------- buscar

let found = [], chosen = 0;
const query = $("search").querySelector("input");

function openSearch() {
  if (!ed || busy) return;
  $("search").hidden = false;
  query.value = ""; drawResults(); query.focus();
}
function closeSearch() { $("search").hidden = true; $("stage").focus(); }

function drawResults() {
  found = ed.search(query.value);
  chosen = clamp(chosen, 0, Math.max(found.length - 1, 0));
  $("results").replaceChildren(...(query.value.trim() && !found.length ? [make("p", {}, "No hay nada que se llame así.")] : found.map((f, i) => {
    const b = make("button.result", { role: "option", tabIndex: -1 }, make("i", {}, art(ed, f.entry)), make("span", {}, f.name), make("em", {}, f.place));
    b.ariaSelected = String(i === chosen);
    b.onclick = () => reveal(f.id);
    return b;
  })));
}

query.oninput = () => { chosen = 0; drawResults(); };
query.onkeydown = (e) => {
  if (e.key === "ArrowDown" || e.key === "ArrowUp") { chosen += e.key === "ArrowDown" ? 1 : -1; drawResults(); }
  else if (e.key === "Enter") { if (found[chosen]) reveal(found[chosen].id); }
  else if (e.key === "Escape") closeSearch();
  else return;
  e.preventDefault(); e.stopPropagation();
};
$("search").onpointerdown = (e) => { if (e.target === $("search")) closeSearch(); };

/// Lleva la vista al icono y le hace dar un saltito.
function reveal(id) {
  closeSearch();
  if (openFolder) closeFolder();
  const at = ed.find(id);
  selection.clear(); bouncing = null; render();
  const finish = () => { cursor = bouncing = id; render(); setTimeout(() => { if (bouncing === id) { bouncing = null; render(); } }, 900); };
  if (at.type === "folder") {
    centre(at.folder.uid);
    return setTimeout(() => { showFolder(at.folder.uid); finish(); }, reduced ? 30 : 380);
  }
  if (at.type === "library") {
    $("showlib").ariaPressed = "true"; $("libsearch").value = ""; render();
    const spot = map.library.spots.find((s) => s.id === id);
    $("libscroll").scrollTo({ top: Math.max(0, spot.y - 60), behavior: "smooth" });
  } else centre(id);
  finish();
}

function centre(id) {
  const spot = map.board.spots.find((s) => s.id === id);
  if (spot) $("board").scrollTo({ top: spot.y + spot.h / 2 - (map.h + TOP - BOTTOM) / 2, behavior: reduced ? "auto" : "smooth" });
}

// ---------------------------------------------------------------- panel: ordenar y disposiciones

function openPanel(button, draw) {
  const panel = $("panel");
  if (panel.matches(":popover-open")) panel.hidePopover();
  // El aviso de cierre llega tarde: al pasar de un panel a otro hay que apagar aquí el botón anterior
  if (panel.button) panel.button.ariaExpanded = "false";
  panel.button = button;
  panel.ontoggle = (e) => { if (e.newState === "closed") button.ariaExpanded = "false"; };
  Promise.resolve(draw(panel)).then(() => { popAt(panel, button.getBoundingClientRect()); button.ariaExpanded = "true"; panel.querySelector("[data-first]")?.focus(); });
}

const sorting = { key: "category", keepFirst: true, folders: true };
function drawSort(panel) {
  const pages = ed.model.pages.length, waiting = (sorting.key === "color" && loadingIcons()) || (sorting.key === "category" && loadingGenres);
  const pick = (key, mark, text) => make("button", { html: mark, "aria-pressed": sorting.key === key, onclick: () => { sorting.key = key; drawSort(panel); } }, text);
  const option = (key, text) => make("label.option", {}, make("input", { type: "checkbox", checked: sorting[key], onchange: (e) => { sorting[key] = e.target.checked; } }), text);
  panel.replaceChildren(
    make("h2", {}, "Ordenar las páginas"),
    make("div.choices", {}, pick("name", "<b>Aa</b>", "Nombre"), pick("category", icon("library"), "Categoría"), pick("color", '<i class="dot"></i>', "Color")),
    ...(pages > 1 ? [option("keepFirst", "Dejar la página 1 como está")] : []),
    ...(sorting.key === "category" ? [option("folders", "Una carpeta por categoría")] : []),
    make("p", {}, waiting ? "Un momento: aún estoy leyendo los datos del aparato…" : "El Dock y los widgets no se mueven de su página, y tus carpetas se conservan. Se puede deshacer."),
    make("button.primary.wide", { disabled: waiting || !pages, onclick: () => {
      panel.hidePopover();
      const first = sorting.keepFirst && pages > 1 ? 1 : 0;
      arrange(Array.from({ length: pages - first }, (_, i) => i + first), sorting.key, sorting.folders);
    } }, "Ordenar"),
  );
  if (waiting) setTimeout(() => { if (panel.matches(":popover-open") && panel.querySelector(".choices")) drawSort(panel); }, 500);
}
$("sort").onclick = () => openPanel($("sort"), drawSort);

const layoutNow = () => { const { dock, pages, library } = ed.model; return { dock, pages, library }; };

async function drawLayouts(panel, renaming = null) {
  const [list, foreign] = await Promise.all([
    api("layouts", { serial, layout: layoutNow() }).catch((e) => { say(e.message, "error"); return []; }),
    api("layouts-foreign", { serial }).catch(() => []),
  ]);
  const again = () => drawLayouts(panel), act = (path, body) => api(path, { serial, ...body }).then(again, (e) => say(e.message, "error"));
  const input = make("input", { placeholder: "Nombre para la de ahora", "aria-label": "Nombre para la de ahora", maxLength: 60, "data-first": "" });
  const save = async (name, id = "") => {
    try {
      const { updated } = await api("layout-save", { serial, name, id, layout: layoutNow() });
      say(updated ? `«${name.trim()}» actualizada.` : `Guardada como «${name.trim()}».`, "success");
      again();
    } catch (e) { say(e.message, "error"); }
  };
  input.onkeydown = (e) => { if (e.key === "Enter" && input.value.trim()) save(input.value); };
  const row = (l) => {
    let title = make("strong", {}, l.name);
    if (renaming === l.id) {
      title = make("input", { value: l.name, "aria-label": "Nombre", maxLength: 60 });
      title.onkeydown = (e) => { if (e.key === "Enter") act("layout-rename", { id: l.id, name: title.value }); };
      setTimeout(() => title.select());
    }
    const more = make("button", { html: icon("more"), "aria-label": `Opciones de ${l.name}` });
    more.onclick = () => {
      const at = more.getBoundingClientRect();
      panel.hidePopover();
      const reopen = (x) => openPanel($("layouts"), (p) => drawLayouts(p, x));
      openMenu({ x: at.left, y: at.bottom }, [
        { text: "Actualizar con lo de ahora", icon: "redo", run: () => save(l.name, l.id).then(() => reopen()) },
        { text: "Cambiar nombre", run: () => reopen(l.id) }, null,
        { text: "Eliminar…", icon: "remove", danger: true, run: () => {
          const d = sheet(big("warn"), `¿Eliminar «${l.name}»?`, make("p", {}, "Solo se borra lo guardado aquí. El aparato no cambia."),
            buttons(make("button", { onclick: () => d.close() }, "Cancelar"), make("button.danger", { onclick: async () => { d.close(); await act("layout-delete", { id: l.id }); reopen(); } }, "Eliminar")));
          d.locked = false;
        } },
      ]);
    };
    const day = when(new Date(l.date * 1000), { day: "numeric", month: "short" });
    return make("div.saved", {}, thumb(l.thumb), make("div", {}, title, make("small", {}, `${l.pages} ${l.pages === 1 ? "página" : "páginas"} · ${day}`)),
      l.current ? make("span", { html: icon("check"), title: "Es la que ves ahora", style: "color:var(--accent)" }) : make("button.use", { onclick: () => { panel.hidePopover(); bring("layout-use", { id: l.id }); } }, "Usar"), more);
  };
  const other = (mark, name, detail, go) => line(make("span", { html: icon(mark) }), name, detail, make("button.use", { onclick: () => { panel.hidePopover(); go(); } }, "Usar"));
  const others = [
    ...devices.filter((d) => d.udid !== serial && !d.error).map((d) => other(/ipad/i.test(`${d.name} ${d.model}`) ? "ipad" : "iphone", d.name, "Conectado ahora", () => bring("copy-from", { other: d.udid }, `Leyendo «${d.name}»…`))),
    ...foreign.map((l) => other("layouts", l.name, l.device ? `Guardada en ${l.device}` : "Guardada en otro aparato", () => bring("layout-use", { id: l.id }))),
  ];
  panel.replaceChildren(make("h2", {}, "Pantallas guardadas"),
    list.length ? make("div", { id: "savedlist" }, ...list.map(row)) : make("p", {}, "Guarda cómo tienes la pantalla ahora («Trabajo», «Vacaciones»…) y vuelve a ella cuando quieras."),
    make("div.line", {}, make("div.field", {}, input), make("button.primary", { onclick: () => input.value.trim() && save(input.value) }, "Guardar")),
    ...(others.length ? [make("h3", {}, "De otro aparato"), make("div.scroll", {}, ...others)] : []),
    make("button.link", { onclick: () => { panel.hidePopover(); openTemplate(); } }, "Abrir una plantilla…"));
}
$("layouts").onclick = () => openPanel($("layouts"), drawLayouts);

/// La primera página en miniatura: se reconoce antes por la imagen que por el nombre.
function thumb(items) {
  const columns = ed.metrics.homeScreenIconColumns, unit = units(0.13), side = (unit.w - unit.icon) / 2, small = new Editor({ dock: [], pages: [], library: [] }, items, ed.metrics);
  const node = make("div.thumb", {}, ...small.pack(items.map((_, i) => String(i)), columns).map((c) => {
    const item = items[c.entry], spot = make("i"), picture = icons.get(item.bundle);
    Object.assign(spot.style, { left: 2 + c.x * unit.w + side + "px", top: 3 + c.y * unit.h + "px", width: c.w * unit.w - side * 2 + "px", height: c.h * unit.h - (unit.h - unit.icon) + "px" });
    if (picture?.state === "ok") spot.style.backgroundImage = `url("${picture.url}")`;
    else if (item.bundle) spot.style.background = letterColor(item.bundle.split(".").pop());
    return spot;
  }));
  node.style.setProperty("--tw", columns * unit.w + 4 + "px");
  return node;
}

function openTemplate() {
  const input = make("input", { type: "file", accept: ".iconos" });
  input.onchange = async () => {
    const [file] = input.files;
    if (!file) return;
    if (file.size > 2e6) return say("Ese archivo es demasiado grande para ser una plantilla.", "error");
    bring("template-use", { file: await file.text() });
  };
  input.click();
}

/// Pide una disposición (guardada, de otro aparato o de una plantilla) y la pone en el lienzo, sin escribir:
/// se revisa y se aplica como cualquier otro cambio.
async function bring(path, body, text = "Preparando la pantalla…") {
  let answer = null;
  await run(text, async () => { answer = await api(path, { serial, ...body }); });
  if (!answer || !ed) return;
  openFolder = null; selection.clear();
  // Conservar el identificador de las carpetas de iOS hace que se animen en vez de reaparecer
  const known = new Map(ed.folders().filter((f) => f.folder).map((f) => [f.folder, f.uid]));
  const wrap = (e) => (typeof e === "string" ? e : folderOf(e, known.get(e.folder) ?? newId()));
  const { dock, pages, library } = answer.model;
  if (!change((x) => { x.model = { dock: dock.map(wrap), pages: pages.map((p) => p.map(wrap)), library }; })) return say(`«${answer.name}» ya es lo que ves.`);
  if (!dirty()) return say(`«${answer.name}» en pantalla. Es justo lo que ya tiene el aparato.`, "success");
  const some = (n, one, many) => (n ? [n === 1 ? one : `${n} ${many}`] : []);
  const notes = [...some(answer.missing, "1 app no está aquí", "apps no están aquí"), ...some(answer.widgets, "1 widget no se puede crear aquí", "widgets no se pueden crear aquí"), ...some(answer.extra, "1 icono que no salía va al final", "iconos que no salían van al final")];
  const { absent } = answer, names = absent.slice(0, 5).join(", ") + (absent.length > 5 ? "…" : "");
  say(`«${answer.name}» en pantalla, sin aplicar todavía.${notes.length ? " " + notes.join(", ") + "." : ""}${names ? ` Faltan: ${names}.` : ""}`, "success", UNDO);
}

// ---------------------------------------------------------------- panel: revisar

/// Una fila de panel: dibujo, dos líneas de texto y lo que se pueda hacer.
const line = (picture, title, detail, ...actions) => make("div.saved", {}, make("div.pic", {}, picture), make("div", {}, make("strong", { title }, title), make("small", {}, detail)), ...actions);

const ISSUES = {
  lonely: (i) => ["folder", `«${i.name}» solo tiene una app`, `Sacar «${i.app}» y quitar la carpeta`],
  twins: (i) => ["folder", `${i.ids.length} carpetas se llaman «${i.name}»`, "Juntarlas en una"],
  sparse: (i) => ["move", `La página ${i.index + 1} solo tiene ${i.icons} ${i.icons === 1 ? "icono" : "iconos"}`, "Subirlos a las páginas anteriores"],
  second: (i) => ["layouts", i.ids.length === 1 ? "1 icono repetido" : `${i.ids.length} iconos repetidos`, `Quitar el segundo icono de ${i.names.join(", ")}`],
  web: (i) => ["link", `La web «${i.name}» está ${i.times} veces`, "Desde el ordenador no se pueden borrar: hazlo en el aparato"],
};

function drawReview(panel) {
  const again = () => { if (ed) drawReview(panel); }, act = (text, go) => make("button.use", { onclick: () => { go(); again(); } }, text);
  const kind = (item) => Model.category(item, genres);
  const arrivals = Object.entries(ed.items).filter(([, i]) => i.kind === "app" && news.has(i.bundle)).sort((a, b) => Model.compare(a[1].name, b[1].name));
  const issues = ed.issues(), all = [...issues, ...webs.map((w) => ({ ...w, type: "web" }))];
  const head = (title, text, go) => make("div.head", {}, make("h2", {}, title), text ? make("button.link", { onclick: () => { go(); again(); } }, text) : null);
  panel.replaceChildren(
    ...(arrivals.length ? [head("Apps nuevas", "Ya las he visto", () => seen()), make("div.scroll", {}, ...arrivals.map(([key, item]) => {
      const { target, label, there } = ed.suggestion(key, kind);
      return line(appArt(item), item.name, there ? `Ya está en ${label}` : `Iría bien en ${label}`, act(there ? "Vale" : "Poner ahí", () => { if (there || move([key], target)) seen([item.bundle]); }));
    }))] : []),
    ...(all.length ? [head("Limpieza", issues.length ? "Arreglar todo" : "", () => {
      if (change((e) => { e.fixAll(); })) say("Limpieza hecha.", "success", UNDO);
    }), make("div.scroll", {}, ...all.map((i) => {
      const [mark, title, detail] = ISSUES[i.type](i);
      return line(make("span", { html: icon(mark) }), title, detail, i.type === "web" ? null : act("Arreglar", () => change((e) => { e.fix(i); })));
    }))] : []),
    ...(arrivals.length || all.length ? [] : [make("h2", {}, "Todo en orden"), make("p", {}, "No hay apps nuevas ni nada que limpiar.")]),
  );
  if (arrivals.length && loadingGenres) setTimeout(() => { if ($("review").ariaExpanded === "true") again(); }, 500);
}
$("review").onclick = () => openPanel($("review"), drawReview);

/// Da por vistas unas apps (o todas).
function seen(bundles = [...news]) {
  bundles.forEach((b) => news.delete(b));
  api("seen", { serial, new: [...news] }).catch((e) => say(e.message, "error"));
  render();
}
