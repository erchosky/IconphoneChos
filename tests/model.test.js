// IconphoneChos — Copyright © 2026. Todos los derechos reservados.
// Pruebas de la lógica web: node --test tests/
const test = require("node:test"), assert = require("node:assert/strict");
const { Editor, changes, category, iconColor, cleanBackdrop } = require("../iconos/web/model.js");

const METRICS = {
  homeScreenIconColumns: 4, homeScreenIconRows: 6, homeScreenIconDockMaxCount: 4, homeScreenIconMaxPages: 15,
  homeScreenIconFolderColumns: 3, homeScreenIconFolderRows: 3, homeScreenIconFolderMaxPages: 15,
};
const folder = (name, ...ids) => ({ uid: "u-" + name, folder: "k-" + name, name, pages: [ids] });
const KINDS = { W: { kind: "widget", w: 4, h: 2 }, web: { kind: "webclip" } };
function editor(dock, pages, library = [], metrics = {}) {
  const items = {};
  for (const id of [...dock, ...pages.flat(), ...library].flatMap((e) => (typeof e === "string" ? [e] : e.pages.flat())))
    items[id] = { name: id, kind: "app", bundle: id, w: 1, h: 1, ...KINDS[id] };
  return new Editor({ dock, pages, library }, items, { ...METRICS, ...metrics });
}
const names = (ed, i) => ed.model.pages[i].map((e) => ed.name(e));
const everything = (ed) => ed.containers().flatMap((c) => c.list).filter((e) => typeof e === "string").sort();

test("mover en bloque desborda a la página siguiente y no pierde nada", () => {
  const ed = editor(["d"], [["W", "a", "b", "c", "e"], ["z"]], ["l"], { homeScreenIconRows: 3 }), before = everything(ed);
  assert.equal(ed.move(["d", "l"], { type: "page", i: 0 }, "a"), null);
  assert.deepEqual([names(ed, 0), names(ed, 1)], [["W", "d", "l", "a", "b"], ["c", "e", "z"]]);
  assert.deepEqual(everything(ed), before);
});

test("lo que no se puede, se rechaza sin cambiar nada", () => {
  const ed = editor(["1", "2", "3", "4"], [["W", "a", folder("F", "x"), "web"]]), before = JSON.stringify(ed.model);
  assert.match(ed.move(["W"], { type: "dock" }), /widgets/);
  assert.match(ed.move(["a"], { type: "dock" }), /solo caben 4/);
  assert.match(ed.move(["W"], { type: "folder", id: "u-F", i: 0 }), /carpeta/);
  assert.match(ed.move(["web"], { type: "library" }), /apps y widgets/);
  assert.equal(ed.makeFolder(["a", "u-F"]), null);
  assert.equal(JSON.stringify(ed.model), before);
});

test("carpetas: crear, vaciar y desaparecer", () => {
  const ed = editor([], [["a", "b", "c"]]), id = ed.makeFolder(["b", "a"]);
  assert.deepEqual(names(ed, 0), ["c", "Nueva carpeta"]);
  assert.deepEqual(ed.folder(id).pages, [["b", "a"]]);
  ed.move(["a", "b"], { type: "page", i: 0 });
  assert.deepEqual(names(ed, 0), ["c", "a", "b"]);
});

test("ordenar respeta Dock, widgets, carpetas y páginas que no se tocan", () => {
  const make = () => editor(["d"], [["z", "y"], ["c", "W"], [folder("Juegos", "g1"), "b", "a"]]);
  const options = { category: (i) => ({ a: "Ocio", b: "Compras", c: "Ocio" })[i.name] || "Otras",
    color: (i) => ({ a: { hue: 0.6, brightness: 1 }, b: { hue: null, brightness: 1 }, c: { hue: 0.98, brightness: 1 } })[i.name] };
  const sorted = (key) => { const ed = make(); assert.equal(ed.arrange([1, 2], key, options), null); assert.deepEqual(names(ed, 0), ["z", "y"]);
    assert.equal(ed.model.pages.length, 2); assert.deepEqual(everything(ed), everything(make())); return names(ed, 1); };
  assert.deepEqual(sorted("name"), ["W", "a", "b", "c", "Juegos"]);
  assert.deepEqual(sorted("color"), ["W", "Juegos", "c", "a", "b"]);
  assert.deepEqual(sorted("category"), ["W", "Juegos", "b", "a", "c"]);
});

test("una carpeta por categoría aprovecha las que ya hay", () => {
  const ed = editor([], [["a", "g3", folder("Juegos", "g1", "g2"), "c", "g4", "b", "suelta"]]);
  ed.arrange([0], "category", { grouping: true, category: (i) => ({ a: "Ocio", c: "Ocio", b: "Compras", g3: "Juegos", g4: "Juegos" })[i.name] || "Otras" });
  assert.deepEqual(names(ed, 0), ["Juegos", "Ocio", "Otras"]);
  assert.deepEqual(ed.model.pages[0][0].pages, [["g1", "g2", "g3", "g4"]]);
  assert.equal(ed.model.pages[0][0].folder, "k-Juegos");
});

test("muchas apps llenan páginas completas; si no caben, se dice", () => {
  const apps = Array.from({ length: 60 }, (_, i) => "x" + String(i).padStart(2, "0"));
  const ed = editor([], [apps.slice(40).reverse(), ["W", ...apps.slice(0, 16)], apps.slice(16, 40)]);
  ed.arrange([0, 1, 2], "name");
  assert.deepEqual(ed.model.pages.map((p) => ed.used(p)), [24, 24, 20]);
  assert.deepEqual(ed.model.pages.flat().filter((e) => e !== "W"), apps);
  const tight = editor([], [apps], [], { homeScreenIconMaxPages: 2 }), before = JSON.stringify(tight.model);
  assert.match(tight.arrange([0], "name"), /más páginas/);
  assert.equal(JSON.stringify(tight.model), before);
});

test("el resumen no cuenta los que solo se corren", () => {
  const before = editor([], [["W", "a", "b", "c", "e"], ["f"]], ["l"]), after = before.copy();
  after.move(["W"], { type: "library" });
  assert.deepEqual(changes(before, after), { moved: 0, created: 0, renamed: 0, removed: 0, added: 0, hidden: 0, widgets: 1 });
  after.move(["e"], { type: "page", i: 0 }, "a");
  after.move(["l"], { type: "page", i: 1 });
  after.makeFolder(["b", "c"]);
  assert.deepEqual(changes(before, after), { moved: 3, created: 1, renamed: 0, removed: 0, added: 1, hidden: 0, widgets: 1 });
});

test("buscar sin tildes, y primero los que empiezan así", () => {
  const ed = editor(["Teléfono"], [["Mi tele", "Hotel", folder("Telas", "Televisión")]]);
  assert.deepEqual(ed.search("TELE").map((f) => [f.name, f.place]), [["Teléfono", "Dock"], ["Televisión", "Telas · Página 1"], ["Mi tele", "Página 1"]]);
  assert.deepEqual(ed.search("  "), []);
});

test("los widgets ocupan sus huecos y los iconos rellenan", () => {
  const ed = editor([], [["a", "W", "b"]]);
  assert.deepEqual(ed.pack(ed.model.pages[0], 4).map(({ x, y }) => [x, y]), [[0, 0], [0, 1], [1, 0]]);
});

test("categorías y color de un icono", () => {
  const cat = (bundle, kind = "app") => category({ bundle, kind }, { "x.y": 6014, "x.z": 99999 });
  assert.deepEqual([cat("x.y"), cat("x.z"), cat("no"), cat("com.apple.camera"), cat("com.apple.Preferences"), cat(null, "webclip")],
    ["Juegos", "Otras", "Otras", "Foto y vídeo", "Utilidades", "Webs"]);
  const icon = (r, g, b) => iconColor(Array.from({ length: 100 }, (_, i) => (i < 60 ? [r, g, b, 255] : [255, 255, 255, 255])).flat());
  assert.ok(Math.abs(icon(0, 0, 255).hue - 2 / 3) < 0.03 && Math.abs(icon(0, 255, 0).hue - 1 / 3) < 0.03);
  assert.equal(icon(0, 0, 0).hue, null);
});

test("del fondo se borran los iconos y queda el degradado", () => {
  const w = 108, h = 234, make = (paint) => { const px = new Uint8ClampedArray(w * h * 4);
    for (let y = 0; y < h; y++) for (let x = 0; x < w; x++) px.set([...paint(x, y), 255], (y * w + x) * 4); return px; };
  const icon = (x, y) => x % 26 >= 8 && x % 26 < 24 && y > 30 && y < 200 && y % 28 < 17;
  const px = make((x, y) => (icon(x, y) ? [255, 0, 0] : [0, 25, 80 + (y / h) * 80]));
  assert.equal(cleanBackdrop(px, w, h), true);
  let red = 0;
  for (let i = 0; i < px.length; i += 4) red = Math.max(red, px[i]);
  assert.ok(red < 12, "queda rastro de algún icono: " + red);
  assert.ok(px[px.length - 2] > px[2] + 50);
  assert.equal(cleanBackdrop(make((x, y) => (y % 4 < 2 ? [255, 255, 255] : [0, 0, 0])), w, h), false);
});

test("revisar encuentra lo que sobra y lo arregla sin perder nada", () => {
  const ed = editor([], [["a", folder("Sola", "s"), folder("Juegos", "g1", "g2")], [{ ...folder("juegos ", "g3", "g4"), uid: "u-2" }, "a2"], ["z"]]);
  Object.assign(ed.items.a2, { kind: "extra", bundle: "a" });
  const before = everything(ed);
  assert.deepEqual(ed.issues().map((i) => i.type).sort(), ["lonely", "second", "sparse", "sparse", "twins"]);
  ed.fixAll();
  assert.deepEqual(ed.issues(), []);
  assert.deepEqual(ed.model.pages.map((_, i) => names(ed, i)), [["a", "s", "Juegos", "z"]]);
  assert.deepEqual(ed.folders()[0].pages, [["g1", "g2", "g3", "g4"]]);
  assert.deepEqual(ed.model.library, ["a2"]);
  assert.deepEqual(everything(ed), before);
});

test("no toca la página 1, las que tienen widgets ni las que no caben antes", () => {
  const full = Array.from({ length: 24 }, (_, i) => "x" + i);
  assert.deepEqual(editor([], [["a"], ["W"]]).issues(), []);
  assert.deepEqual(editor([], [full, ["a"]]).issues(), []);
});

test("las apps nuevas van con las de su clase", () => {
  const ed = editor([], [[folder("Ocio", "o1", "o2"), "m1", "m2"], ["nueva-o", "nueva-m", "rara"]], ["suelta"]);
  const kinds = { o1: "Ocio", o2: "Ocio", "nueva-o": "Ocio", m1: "Música", m2: "Música", "nueva-m": "Música" };
  const suggest = (key) => ed.suggestion(key, (i) => kinds[i.name] || "Otras");
  assert.deepEqual(["nueva-o", "nueva-m", "rara", "suelta"].map((k) => suggest(k).label), ["la carpeta «Ocio»", "la página 1", "la página 2", "la página 2"]);
  assert.deepEqual([suggest("rara").there, suggest("nueva-o").there, suggest("o1").there], [true, false, true]);
  assert.equal(ed.move(["nueva-o"], suggest("nueva-o").target), null);
  assert.deepEqual(ed.folder("u-Ocio").pages, [["o1", "o2", "nueva-o"]]);
});

test("una página con widgets se mide por cómo encajan, no por casillas", () => {
  const sizes = { m1: { w: 4, h: 2 }, m2: { w: 4, h: 2 }, s: { w: 2, h: 2 } };
  const build = (pages) => {
    const ed = editor([], pages);
    for (const [id, size] of Object.entries(sizes)) Object.assign(ed.items[id], { kind: "widget", ...size });
    return ed;
  };
  // 21 casillas de 24, pero el pequeño ocuparía una séptima fila
  const ed = build([["a", "m1", "m2"], ["s"]]);
  assert.equal(ed.move(["s"], { type: "page", i: 0 }), null);
  assert.deepEqual(ed.model.pages, [["a", "m1", "m2"], ["s"]]);
  // lo que el aparato ya enseñaba así se respeta, y deja de valer en cuanto se toca
  const odd = build([["a", "m1", "m2", "s"], ["b"]]);
  odd.rememberPages();
  assert.equal(odd.move(["b"], { type: "library" }), null);
  assert.deepEqual(odd.model.pages[0], ["a", "m1", "m2", "s"]);
  assert.equal(odd.move(["m1"], { type: "page", i: 0 }), null);
  assert.deepEqual(odd.model.pages.filter((p) => p.length), [["a", "m2", "s"], ["m1"]]);
});

test("miles de cambios al azar no pierden, repiten ni desbordan nada", () => {
  let seed = 7;
  const random = (n) => { seed = (seed * 48271) % 2147483647; return seed % n; }, pick = (list) => list[random(list.length)];
  for (let round = 0; round < 150; round++) {
    const apps = Array.from({ length: 60 }, (_, i) => "a" + i);
    const ed = editor(apps.slice(0, 3), [["W", ...apps.slice(3, 19)], apps.slice(19, 43), [folder("F", ...apps.slice(43, 48)), "web"]], apps.slice(48), { homeScreenIconMaxPages: 40 });
    Object.assign(ed.items.a50, { kind: "extra", bundle: "a5" });
    Object.assign(ed.items.a20, { kind: "widget", w: 2, h: 2 });
    Object.assign(ed.items.a30, { kind: "widget", w: 4, h: 4 });
    ed.overflow(ed.model.pages, 0);
    const before = everything(ed);
    let last = "";
    for (let step = 0; step < 40; step++) {
      const all = ed.containers().flatMap((c) => c.list).map((e) => (typeof e === "string" ? e : e.uid));
      const ids = [...new Set(Array.from({ length: 1 + random(5) }, () => pick(all)))], f = pick(ed.folders());
      const targets = [{ type: "dock" }, { type: "library" }, { type: "page", i: random(ed.model.pages.length + 1) }, ...(f ? [{ type: "folder", id: f.uid, i: random(f.pages.length) }] : [])];
      const issue = pick(ed.issues());
      const acts = [() => ed.move(ids, pick(targets), random(2) ? pick(all) : null), () => ed.makeFolder(ids), () => ed.arrange([0, 1, 2], pick(["name", "category", "color"]), { grouping: !!random(2), category: (i) => "C" + (i.name.length % 3) }),
        () => ed.movePage(random(ed.model.pages.length), 1), () => issue && ed.fix(issue), () => ed.fixAll()];
      const at = random(20), act = at < 12 ? 0 : at < 15 ? 1 : at - 13;
      acts[Math.min(act, 5)]();
      last = `vuelta ${round}, paso ${step}, acción ${act}, ${JSON.stringify(ids)}`;
      assert.deepEqual(everything(ed), before, last);
      assert.ok(ed.model.dock.length <= ed.dockMax, "Dock: " + last);
      for (const p of ed.model.pages) assert.ok(ed.spill(p) === -1, "página: " + last);
      for (const x of ed.folders()) { assert.ok(x.pages.length && x.pages.every((p) => p.length && p.length <= ed.folderCapacity), "carpeta: " + last); }
    }
  }
});
