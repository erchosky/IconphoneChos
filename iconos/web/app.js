// IconphoneChos — Copyright © 2026. Todos los derechos reservados.
// Botones, teclado, ventana y arranque. Se carga el último: aquí ya existe todo lo demás.
"use strict";

// ================================================================ botones, teclado y ventana

$("undo").onclick = undo;
$("redo").onclick = redo;
$("find").onclick = openSearch;
$("showlib").onclick = () => { $("showlib").ariaPressed = String($("showlib").ariaPressed !== "true"); render(); };
$("libsearch").oninput = () => render();
$("foldername").onkeydown = (e) => { if (e.key === "Enter") $("foldername").blur(); };
$("foldername").onblur = renameFolder;
newPageNode.onclick = newPage;

/// Salta al icono más cercano en esa dirección.
function step(dx, dy) {
  const spots = openFolder ? map.folder.spots : map.board.spots, here = spots.find((s) => s.id === cursor);
  if (!here) { cursor = (spots.find((s) => selection.has(s.id)) || spots[0])?.id ?? null; return render(); }
  let best = null, least = Infinity;
  for (const s of spots) {
    const x = s.x + s.w / 2 - here.x - here.w / 2, y = s.y + s.h / 2 - here.y - here.h / 2, ahead = x * dx + y * dy, aside = Math.abs(x * dy) + Math.abs(y * dx);
    if (ahead > 4 && ahead > aside * 0.4 && ahead + aside * 2.5 < least) [best, least] = [s, ahead + aside * 2.5];
  }
  if (!best) return;
  cursor = best.id;
  render();
  const top = $("board").scrollTop;
  if (!openFolder && (best.y - 40 < top + TOP || best.y + best.h > top + map.h - BOTTOM)) centre(best.id);
}

document.addEventListener("keydown", (e) => {
  const typing = e.target.matches?.("input"), command = e.ctrlKey || e.metaKey, key = e.key.toLowerCase();
  if ($("dialog").open || !$("search").hidden) return;
  if (e.key === "Escape") {
    if (drag.start && (drag.active || drag.marquee)) endDrag();
    else if (openFolder) closeFolder();
    else if (typing) $("stage").focus();
    else clearSelection();
    return;
  }
  if (!ed || busy || document.querySelector("[popover]:popover-open")) return;
  if (command && key === "f") openSearch();
  else if (command && key === "b") $("showlib").click();
  else if (command && (key === "+" || key === "=")) setZoom(zoom * 1.2);
  else if (command && key === "-") setZoom(zoom / 1.2);
  else if (command && key === "0") setZoom(1);
  else if (typing) return;
  else if (command && key === "z") e.shiftKey ? redo() : undo();
  else if (command && key === "y") redo();
  else if (command && key === "r") leaving(() => load(serial));
  else if (command && key === "a") { selection = new Set(openFolder ? ed.folder(openFolder).pages.flat() : ed.model.pages.flat().map(idOf)); render(); }
  else if (command && e.key === "Enter") { if (dirty()) confirmWrite("apply"); }
  else if (command || e.target.matches("button")) return;
  else if (e.key === "ArrowLeft") step(-1, 0);
  else if (e.key === "ArrowRight") step(1, 0);
  else if (e.key === "ArrowUp") step(0, -1);
  else if (e.key === "ArrowDown") step(0, 1);
  else if (e.key === " " && cursor) { const id = cursor; click(id); cursor = id; render(); }
  else if (e.key === "Enter") showFolder(cursor ?? selected()[0]);
  else if (e.key === "Delete" || e.key === "Backspace") { if (selection.size) hide(selected()); }
  else return;
  e.preventDefault();
});

$("board").addEventListener("wheel", (e) => { if (e.ctrlKey && ed) { e.preventDefault(); setZoom(zoom * Math.exp(-e.deltaY / 300), true); } }, { passive: false });
addEventListener("resize", () => render(true));
addEventListener("beforeunload", (e) => { if (dirty()) e.preventDefault(); });

render(true);
refresh();
