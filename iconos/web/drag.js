// IconphoneChos — Copyright © 2026. Todos los derechos reservados.
// Un único gesto para todo: clic, arrastrar y recuadro. Como Drag.swift en la app de Mac.
"use strict";

// ================================================================ ratón: clic, arrastrar y recuadro

const inside = (r, x, y) => x >= r.x && x < r.x + r.w && y >= r.y && y < r.y + r.h;
const libraryBox = () => ({ x: map.w - LIBRARY - 12, y: 62, w: LIBRARY, h: map.h - 74 });

/// Los huecos de un sitio, en coordenadas de la ventana.
function spotsIn(target) {
  const same = (s) => s.target.i === target.i;
  if (target.type === "page") return map.board.spots.filter(same).map((s) => ({ ...s, y: s.y - $("board").scrollTop }));
  if (target.type === "folder") return map.folder?.spots.filter(same) || [];
  if (target.type === "dock") return map.dock.spots;
  const box = libraryBox();
  return map.library?.spots.map((s) => ({ ...s, x: s.x + box.x, y: s.y + box.y + 112 - $("libscroll").scrollTop })) || [];
}

/// Qué hay debajo del ratón.
function hit(x, y) {
  if (map.folder) {
    const spot = map.folder.spots.find((s) => inside(s, x, y));
    if (spot) return { spot };
    const i = map.folder.panels.findIndex((p) => inside(p, x, y));
    if (i >= 0) return { surface: { type: "folder", id: openFolder, i } };
    const m = map.folder;
    return inside({ x: m.x - 24, y: m.y - 24, w: m.w + 48, h: m.h + 48 }, x, y) ? { caption: true } : { outside: true };
  }
  if (map.library && inside(libraryBox(), x, y)) {
    const spot = y > 174 && spotsIn({ type: "library" }).find((s) => inside(s, x, y));
    return spot ? { spot } : { library: true };
  }
  const d = map.dock;
  if (inside({ x: d.x - 8, y: d.y - 8, w: d.w + 16, h: d.h + 16 }, x, y)) {
    const spot = d.spots.find((s) => inside(s, x, y));
    return spot ? { spot } : { surface: { type: "dock" } };
  }
  const scroll = $("board").scrollTop, spot = map.board.spots.find((s) => inside(s, x, y + scroll));
  if (spot) return { spot: { ...spot, y: spot.y - scroll } };
  const i = map.board.pages.findIndex((p) => inside(p, x, y + scroll));
  if (i >= 0) return { surface: { type: "page", i } };
  if (inside(map.board.newPage, x, y + scroll)) return { newPage: true };
  return map.board.pages.some((p) => inside({ x: p.x, y: p.y - CAPTION, w: p.w, h: CAPTION }, x, y + scroll)) ? { caption: true } : {};
}

/// Dónde caería: {insert, before} · {into} · {merge} · {newPage} · {library} · {refused}
const drag = { active: false, start: null, ids: [], target: null, placed: null, pending: null, timer: 0, edge: 0, marquee: null, x: 0, y: 0 };
const same = (a, b) => JSON.stringify(a) === JSON.stringify(b);

$("stage").addEventListener("pointerdown", (e) => {
  if (e.button !== 0 || !ed || busy || e.target.closest("button, input, label")) return;
  if (document.activeElement === $("foldername")) $("foldername").blur();
  // Sin esto el navegador empezaría a seleccionar texto; la rueda sigue moviendo la página
  e.preventDefault();
  $("stage").focus();
  drag.start = { x: e.clientX, y: e.clientY, keep: e.shiftKey || e.ctrlKey || e.metaKey ? new Set(selection) : new Set() };
  $("stage").setPointerCapture(e.pointerId);
});

$("stage").addEventListener("pointermove", (e) => {
  if (!drag.start) return;
  [drag.x, drag.y] = [e.clientX, e.clientY];
  if (!drag.active && !drag.marquee) {
    if (Math.hypot(drag.x - drag.start.x, drag.y - drag.start.y) < 5) return;
    const at = hit(drag.start.x, drag.start.y);
    if (at.spot) lift(at.spot.id);
    else if (at.library || at.outside || at.caption || at.surface?.type === "dock" || at.surface?.type === "folder") return;
  }
  if (drag.active) { $("lifted").style.translate = `${drag.x}px ${drag.y}px`; track(); } else lasso();
});

$("stage").addEventListener("pointerup", (e) => {
  if (!drag.start) return;
  if (drag.active) { [drag.x, drag.y] = [e.clientX, e.clientY]; track(); drop(); }
  else if (!drag.marquee) tap(e);
  endDrag();
});
$("stage").addEventListener("pointercancel", endDrag);

function endDrag() {
  clearTimeout(drag.timer);
  Object.assign(drag, { active: false, start: null, ids: [], target: null, placed: null, pending: null, edge: 0, marquee: null });
  lifted = new Set(); preview = null; heldFolder = null;
  $("lifted").hidden = $("marquee").hidden = true;
  document.body.classList.remove("dragging");
  $("selection").key = null;
  render();
}

function tap(e) {
  const at = hit(e.clientX, e.clientY), more = e.shiftKey || e.ctrlKey || e.metaKey;
  if (at.spot) {
    const { id } = at.spot, twice = drag.last?.id === id && e.timeStamp - drag.last.time < 420;
    drag.last = { id, time: twice ? 0 : e.timeStamp };
    if (twice && ed.folder(id)) return showFolder(id);
    click(id, e);
  } else if (at.newPage) newPage();
  else if (at.outside) closeFolder();
  else if (!at.caption && !more) clearSelection();
}

function lasso() {
  const { start } = drag, x = Math.min(start.x, drag.x), y = Math.min(start.y, drag.y), r = { x, y, w: Math.abs(start.x - drag.x), h: Math.abs(start.y - drag.y) };
  drag.marquee = r;
  $("marquee").hidden = false;
  place($("marquee"), r);
  const top = y + $("board").scrollTop;
  selection = new Set(start.keep);
  for (const s of map.board.spots) if (s.x + 12 < x + r.w && s.x + s.w - 12 > x && s.y + 12 < top + r.h && s.y + s.h - 12 > top) selection.add(s.id);
  render();
}

function lift(id) {
  drag.active = true;
  drag.ids = group(id);
  heldFolder = openFolder;
  touched = true;
  lifted = new Set(drag.ids);
  if (notice?.style !== "working") say("");
  document.body.classList.add("dragging");
  const node = $("lifted");
  node.style.setProperty("--u", Math.max(map.board.unit.u, 0.75));
  node.replaceChildren(...drag.ids.slice(0, 3).map((x) => art(ed, ed.find(x).entry)));
  node.append(make("b", { hidden: drag.ids.length < 2 }, String(drag.ids.length)));
  node.hidden = false;
  requestAnimationFrame(scrollNearEdges);
}

function track() {
  const { x, y } = drag, at = hit(x, y), free = map.dock.y - y;
  const over = inside({ x: map.dock.x - 20, y: map.dock.y - 20, w: map.dock.w + 40, h: map.dock.h + 40 }, x, y) || (map.library && x > map.w - LIBRARY - 12);
  drag.edge = openFolder || over ? 0 : y < TOP + 50 ? -Math.min(14, (TOP + 50 - y) / 4) : free < 40 ? Math.min(14, (40 - free) / 4) : 0;
  if (at.spot) {
    const { id, target } = at.spot, s = at.spot;
    if (lifted.has(id)) return schedule(drag.placed);
    if (target.type === "library") return schedule({ library: true });
    const centre = inside({ x: s.x + s.w * 0.27, y: s.y + s.h * 0.2, w: s.w * 0.46, h: s.h * 0.6 }, x, y);
    if (centre && ed.fitInFolder(drag.ids)) {
      if (ed.folder(id)) return schedule({ into: id });
      // Hay que pararse encima: así pasar por encima solo recoloca
      if (target.type === "page" && ed.fitInFolder([id])) return schedule({ merge: id }, 450);
    }
    return schedule({ insert: target, before: before(target) }, 70);
  }
  if (at.surface) return schedule({ insert: at.surface, before: before(at.surface) }, 70);
  if (at.newPage) return schedule({ newPage: true });
  if (at.library) return schedule({ library: true });
  if (at.outside) { openFolder = null; render(); return track(); } // salir de la carpeta arrastrando, como en iOS
  schedule(drag.placed);
}

/// Delante de qué icono caería, en orden de lectura.
function before(target) {
  const { x, y } = drag;
  return spotsIn(target).find((s) => !lifted.has(s.id) && (target.type === "dock" ? x < s.x + s.w / 2 : y < s.y || (y <= s.y + s.h && x < s.x + s.w / 2)))?.id ?? null;
}

function schedule(wanted, delay = 0) {
  if (same(wanted, drag.target)) {
    if (drag.pending) { clearTimeout(drag.timer); drag.pending = null; }
    return;
  }
  if (drag.pending && same(wanted, drag.pending)) return;
  clearTimeout(drag.timer);
  drag.pending = wanted;
  if (!delay) return settle(wanted);
  drag.timer = setTimeout(() => settle(wanted), delay);
}

function settle(wanted) {
  drag.pending = null;
  if (!drag.active) return;
  drag.target = wanted;
  if (wanted?.insert) {
    // Se usa la lógica de verdad sobre una copia: lo que se ve es lo que quedará
    const copy = ed.copy(), why = copy.move(drag.ids, wanted.insert, wanted.before, openFolder);
    if (why) { drag.target = { refused: why }; preview = null; } else { drag.placed = wanted; preview = copy; }
  } else if (wanted?.library) {
    const why = ed.copy().move(drag.ids, { type: "library" });
    if (why) drag.target = { refused: why };
  } else if (wanted?.into) {
    // Quieto sobre una carpeta un rato: se abre para soltar dentro
    drag.timer = setTimeout(() => { if (drag.active && drag.target?.into === wanted.into) { openFolder = wanted.into; $("folder").classList.remove("closed"); $("folder").hidden = false; render(); } }, 900);
  }
  const count = $("lifted").lastChild, refused = !!drag.target?.refused;
  count.hidden = !refused && drag.ids.length < 2;
  count.textContent = refused ? "✕" : drag.ids.length;
  render();
}

function drop() {
  // Si se suelta antes de que termine la espera, cuenta donde está el ratón.
  // Pasar deprisa por encima de un icono coloca delante o detrás; no crea una carpeta.
  clearTimeout(drag.timer);
  const { pending } = drag;
  if (pending?.insert) settle(pending);
  else if (pending?.merge) { const at = shown().find(pending.merge); settle({ insert: { type: at.type, i: at.i }, before: before({ type: at.type, i: at.i }) }); }
  const { ids, target } = drag, left = heldFolder && !openFolder;
  lifted = new Set(); preview = null; drag.active = false;
  if (target?.insert) move(ids, target.insert, target.before);
  else if (target?.into) { if (move(ids, { type: "folder", id: target.into, i: Math.max(ed.folder(target.into).pages.length - 1, 0) })) selection.clear(); }
  else if (target?.merge) makeFolder([target.merge, ...ids]);
  else if (target?.newPage) toNewPage(ids);
  else if (target?.library) hide(ids);
  else if (target?.refused) say(target.refused, "error");
  if (left) selection.clear();
}

function scrollNearEdges() {
  if (!drag.active) return;
  if (drag.edge) { $("board").scrollTop += drag.edge; track(); }
  requestAnimationFrame(scrollNearEdges);
}
