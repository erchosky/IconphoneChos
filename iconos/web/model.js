// IconphoneChos — Copyright © 2026. Todos los derechos reservados.
// Lógica pura del editor: ni pantalla, ni red. Se prueba con `node --test tests/`.
// Es la misma que en mac/Sources/IconosCore (Editor, Arrange, Cleanup, Backdrop): un cambio va en las dos.
//
// Un "entry" es una clave (texto) o una carpeta {uid, folder, name, pages}.
"use strict";

const Model = (() => {
  const idOf = (e) => (typeof e === "string" ? e : e.uid);
  const isFolder = (e) => typeof e !== "string";
  const compare = (a, b) => a.localeCompare(b, "es", { numeric: true, sensitivity: "base" });
  const plain = (t) => t.normalize("NFD").replace(/\p{Diacritic}/gu, "").toLowerCase();
  let counter = 0;
  const newId = () => "f" + ++counter;

  class Editor {
    constructor(model, items, metrics) {
      Object.assign(this, { items, metrics });
      this.model = structuredClone(model);
    }

    copy() { return new Editor(this.model, this.items, this.metrics); }
    get capacity() { return this.metrics.homeScreenIconColumns * this.metrics.homeScreenIconRows; }
    get folderCapacity() { return this.metrics.homeScreenIconFolderColumns * this.metrics.homeScreenIconFolderRows; }
    get dockMax() { return this.metrics.homeScreenIconDockMaxCount; }
    kind(e) { return isFolder(e) ? "folder" : this.items[e].kind; }
    name(e) { return isFolder(e) ? e.name : this.items[e].name; }
    size(e) { return isFolder(e) ? { w: 1, h: 1 } : this.items[e]; }
    used(list) { return list.reduce((n, e) => n + this.size(e).w * this.size(e).h, 0); }

    containers() {
      const { dock, pages, library } = this.model;
      const all = [{ type: "dock", list: dock }, ...pages.map((list, i) => ({ type: "page", list, i })), { type: "library", list: library }];
      for (const f of this.folders()) f.pages.forEach((list, i) => all.push({ type: "folder", list, i, folder: f }));
      return all;
    }

    folders() { return [...this.model.dock, ...this.model.pages.flat()].filter(isFolder); }
    folder(id) { return this.folders().find((f) => f.uid === id); }

    find(id) {
      for (const c of this.containers()) {
        const index = c.list.findIndex((e) => idOf(e) === id);
        if (index >= 0) return { ...c, index, entry: c.list[index] };
      }
      return null;
    }

    /// Los elegidos en el orden en que se ven, no en el que se hizo clic.
    ordered(ids) { return this.containers().flatMap((c) => c.list).map(idOf).filter((id) => ids.has(id)); }

    fitInFolder(ids) {
      return ids.length > 0 && ids.every((id) => { const f = this.find(id); return f && !["folder", "widget"].includes(this.kind(f.entry)); });
    }

    refusal(entries, target) {
      const kinds = entries.map((e) => this.kind(e));
      if (target.type === "dock") {
        if (kinds.includes("widget")) return "Los widgets no caben en el Dock.";
        const staying = this.model.dock.filter((e) => !entries.includes(e)).length;
        if (staying + entries.length > this.dockMax) return `En el Dock solo caben ${this.dockMax}.`;
      }
      if (target.type === "folder" && kinds.some((k) => k === "folder" || k === "widget")) return "En una carpeta solo caben iconos.";
      if (target.type === "library" && kinds.some((k) => !["app", "extra", "widget"].includes(k))) return "Solo se pueden quitar apps y widgets.";
      return null;
    }

    remove(entries) {
      const gone = new Set(entries);
      for (const c of this.containers()) for (let i = c.list.length - 1; i >= 0; i--) if (gone.has(c.list[i])) c.list.splice(i, 1);
    }

    /// Lo que identifica una página (una carpeta vale por la clave que tenía en el aparato).
    signature(page) { return page.map((e) => (isFolder(e) ? e.folder || "" : e)).join("|"); }

    /// Las páginas tal como las dio el aparato caben seguro, aunque nuestro reparto diga otra cosa.
    rememberPages() {
      this.metrics = { ...this.metrics, asRead: new Set(this.model.pages.map((p) => this.signature(p))) };
    }

    /// El primero que se sale de la página, o -1 si caben todos. Contar casillas no basta: un widget
    /// puede no encajar en los huecos que quedan.
    spill(page) {
      if (this.metrics.asRead?.has(this.signature(page))) return -1;
      const rows = this.metrics.homeScreenIconRows;
      return this.pack(page, this.metrics.homeScreenIconColumns).findIndex((c) => c.y + c.h > rows);
    }

    /// Lo que no cabe pasa a la página siguiente, como hace iOS. `spill` dice cuál es el primero que sobra.
    overflow(pages, from, spill = (page) => this.spill(page)) {
      for (let i = from; i < pages.length; i++) {
        const extra = [];
        for (let at; pages[i].length > 1 && (at = spill(pages[i])) > 0; ) extra.push(...pages[i].splice(at, 1));
        if (!extra.length) continue;
        if (!pages[i + 1]) pages.push([]);
        pages[i + 1].unshift(...extra);
      }
    }

    /// Las carpetas vacías desaparecen; las páginas vacías se quitan al aplicar.
    prune(keep = null) {
      const clean = (list) => {
        for (let i = list.length - 1; i >= 0; i--) {
          const e = list[i];
          if (!isFolder(e) || e.uid === keep) continue;
          e.pages = e.pages.filter((p) => p.length);
          if (!e.pages.length) list.splice(i, 1);
        }
      };
      clean(this.model.dock);
      this.model.pages.forEach(clean);
    }

    /// target: {type: "dock" | "library"} · {type: "page", i} · {type: "folder", id, i}. Devuelve el motivo si no se puede.
    move(ids, target, before = null, open = null) {
      const entries = ids.map((id) => this.find(id)?.entry).filter(Boolean);
      if (!entries.length || ids.includes(before)) return null;
      const why = this.refusal(entries, target);
      if (why) return why;
      this.remove(entries);
      const { dock, pages, library } = this.model;
      const folder = target.type === "folder" ? this.folder(target.id) : null;
      if (target.type === "page") while (pages.length <= target.i) pages.push([]);
      const list = { dock, library, page: pages[target.i], folder: folder?.pages[target.i] }[target.type];
      const at = before === null ? -1 : list.findIndex((e) => idOf(e) === before);
      list.splice(at < 0 ? list.length : at, 0, ...entries);
      if (folder) this.overflow(folder.pages, target.i, (p) => (p.length > this.folderCapacity ? this.folderCapacity : -1));
      // También la página de origen: al sacar un icono, un widget puede dejar de encajar
      this.overflow(pages, 0);
      this.prune(open);
      return null;
    }

    chunks(ids) {
      const out = [];
      for (let i = 0; i < ids.length; i += this.folderCapacity) out.push(ids.slice(i, i + this.folderCapacity));
      return out;
    }

    /// Agrupa en una carpeta nueva donde estaba el primero. Devuelve su identificador, o nada si no se puede.
    makeFolder(ids) {
      if (!this.fitInFolder(ids)) return null;
      const first = this.find(ids[0]), { pages } = this.model;
      const home = first.type === "page" ? first.i : Math.max(pages.length - 1, 0);
      const anchor = first.type === "page" ? first.index : Infinity;
      this.remove(ids);
      const folder = { uid: newId(), folder: null, name: "Nueva carpeta", pages: this.chunks(ids) };
      while (pages.length <= home) pages.push([]);
      pages[home].splice(Math.min(anchor, pages[home].length), 0, folder);
      this.overflow(pages, 0);
      this.prune();
      return folder.uid;
    }

    movePage(i, step) {
      const { pages } = this.model, j = i + step;
      if (pages[i] && pages[j]) [pages[i], pages[j]] = [pages[j], pages[i]];
    }

    /// Ordena de seguido el contenido de esas páginas. Los widgets se quedan en su página, arriba; el
    /// Dock no se toca. Las carpetas se conservan y van primero (por nombre, mezcladas).
    /// Devuelve el motivo si no se puede.
    arrange(which, key, { grouping = false, category = () => "Otras", color = () => null } = {}) {
      const { pages } = this.model;
      which = which.filter((i) => pages[i]);
      if (!which.length) return null;
      const byName = (a, b) => compare(this.name(a), this.name(b));
      const widget = (e) => this.kind(e) === "widget";
      const all = which.flatMap((i) => pages[i]).filter((e) => !widget(e));
      let flow;
      if (key === "name") flow = [...all].sort(byName);
      else {
        const folders = all.filter(isFolder);
        let loose = all.filter((e) => !isFolder(e)).sort(byName);
        if (key === "color") {
          const order = new Map(loose.map((e) => [e, colorOrder(color(this.items[e]))]));
          loose.sort((a, b) => { const x = order.get(a), y = order.get(b); return x[0] - y[0] || x[1] - y[1]; });
        } else {
          const groups = new Map();
          const add = (title, e) => groups.set(title, [...(groups.get(title) || []), e]);
          for (const e of loose) add(category(this.items[e]), e);
          if (grouping) {
            // Una carpeta para una sola app estorba más que ayuda
            for (const [title, apps] of [...groups])
              if (apps.length === 1 && title !== "Otras" && !folders.some((f) => f.name === title)) { groups.delete(title); add("Otras", apps[0]); }
            for (const [title, apps] of groups) {
              const ids = apps.sort(byName), old = folders.find((f) => f.name === title);
              if (old) old.pages = this.chunks([...old.pages.flat(), ...ids]);
              else folders.push({ uid: newId(), folder: null, name: title, pages: this.chunks(ids) });
            }
            loose = [];
          } else loose = [...groups.keys()].sort(compare).flatMap((title) => groups.get(title));
        }
        flow = [...folders.sort(byName), ...loose];
      }
      // Repartir: cada página conserva sus widgets y se llena con lo siguiente
      const result = pages.map((p) => p);
      for (const i of which) {
        const widgets = result[i].filter(widget);
        result[i] = [...widgets, ...flow.splice(0, Math.max(0, this.capacity - this.used(widgets)))];
      }
      const extra = [];
      while (flow.length) extra.push(flow.splice(0, this.capacity));
      result.splice(which.at(-1) + 1, 0, ...extra);
      const full = result.filter((p, i) => p.length || !which.includes(i));
      if (full.length > this.metrics.homeScreenIconMaxPages) return "Así harían falta más páginas de las que admite el aparato.";
      this.overflow(full, 0);  // los widgets suben arriba: por si así no encajan
      this.model.pages = full;
      return null;
    }

    // ---------------------------------------------------------- revisar

    /// Cosas que sobran: carpetas de una app, carpetas con el mismo nombre, páginas casi vacías y segundos iconos.
    issues() {
      const { dock, pages } = this.model, folders = this.folders(), found = [];
      for (const f of folders) {
        const apps = f.pages.flat();
        if (apps.length === 1) found.push({ id: "lonely-" + f.uid, type: "lonely", folder: f.uid, name: f.name, app: this.name(apps[0]) });
      }
      const groups = new Map();
      for (const f of folders) { const name = plain(f.name.trim()); groups.set(name, [...(groups.get(name) || []), f]); }
      for (const same of groups.values()) {
        if (same.length < 2 || same.flatMap((f) => f.pages.flat()).length > this.folderCapacity * this.metrics.homeScreenIconFolderMaxPages) continue;
        const ids = same.map((f) => f.uid);
        found.push({ id: "twins-" + ids.join("-"), type: "twins", name: same[0].name, ids });
      }
      // La primera página no cuenta: mucha gente la deja despejada a propósito
      let free = 0;
      pages.forEach((page, i) => {
        const used = this.used(page);
        if (i > 0 && page.length && !page.some((e) => this.kind(e) === "widget") && used <= Math.floor(this.capacity / 4) && used <= free)
          found.push({ id: "sparse-" + idOf(page[0]), type: "sparse", index: i, icons: page.length });
        free += Math.max(0, this.capacity - used);
      });
      const shown = [...dock, ...pages.flat()].flatMap((e) => (isFolder(e) ? e.pages.flat() : [e])).map((key) => ({ key, ...this.items[key] }));
      const apps = new Set(shown.filter((i) => i.kind === "app").map((i) => i.bundle));
      const second = shown.filter((i) => i.kind === "extra" && apps.has(i.bundle));
      if (second.length) found.push({ id: "second", type: "second", ids: second.map((i) => i.key), names: second.map((i) => i.name) });
      return found;
    }

    replaceFolder(id, entry) {
      for (const list of [this.model.dock, ...this.model.pages]) {
        const at = list.findIndex((e) => idOf(e) === id);
        if (at >= 0) list.splice(at, 1, ...(entry ? [entry] : []));
      }
    }

    fix(issue) {
      const { pages } = this.model;
      if (issue.type === "lonely") {
        const only = this.folder(issue.folder)?.pages.flat()[0];
        if (only) this.replaceFolder(issue.folder, only);
      } else if (issue.type === "twins") {
        const same = issue.ids.map((id) => this.folder(id)).filter(Boolean), [kept, ...rest] = same;
        if (!kept) return;
        kept.pages = this.chunks(same.flatMap((f) => f.pages.flat()));
        rest.forEach((f) => this.replaceFolder(f.uid));
      } else if (issue.type === "sparse") {
        const waiting = pages[issue.index];
        if (!waiting) return;
        for (let i = 0; i < issue.index; i++) while (waiting.length && this.used([...pages[i], waiting[0]]) <= this.capacity) pages[i].push(waiting.shift());
        if (!waiting.length) pages.splice(issue.index, 1);
      } else if (issue.type === "second") {
        this.move(issue.ids, { type: "library" });
        this.model.pages = pages.filter((p) => p.length);
      }
    }

    /// Lo arregla todo, volviendo a mirar después de cada cambio porque las páginas se corren.
    fixAll() {
      const tried = new Set();
      for (let next; (next = this.issues().find((i) => !tried.has(i.id))); ) { tried.add(next.id); this.fix(next); }
    }

    /// Dónde encaja una app: en la carpeta de los suyos, en la página donde están o al final.
    /// Devuelve {target, label, there}; `there` dice si ya está ahí.
    suggestion(key, category) {
      const { pages } = this.model, wanted = category(this.items[key]), at = this.find(key);
      const alike = (keys) => keys.filter((k) => k !== key && this.items[k] && category(this.items[k]) === wanted).length;
      const best = (list) => list.reduce((a, b) => (b.same > (a?.same ?? 0) ? b : a), null);
      const toFolder = (f, i) => ({ target: { type: "folder", id: f.uid, i }, label: `la carpeta «${f.name}»`, there: at?.type === "folder" && at.folder.uid === f.uid });
      const toPage = (i) => ({ target: { type: "page", i }, label: `la página ${i + 1}`, there: at?.type === "page" && at.i === i });
      if (wanted !== "Otras") {
        const home = best(this.folders().map((f) => {
          const inside = f.pages.flat().filter((k) => k !== key), same = alike(inside);
          const fits = inside.length < this.folderCapacity * this.metrics.homeScreenIconFolderMaxPages && (f.name === wanted || same * 2 >= inside.length);
          return { f, same: fits ? same : 0 };
        }));
        if (home) return toFolder(home.f, Math.max(home.f.pages.length - 1, 0));
        const page = best(pages.map((p, i) => ({ i, same: this.used(p) < this.capacity ? alike(p.map(idOf)) : 0 })).filter((p) => p.same > 1));
        if (page) return toPage(page.i);
      }
      // Si no hay un sitio mejor, se queda donde iOS la puso
      if (at?.type === "page") return toPage(at.i);
      if (at?.type === "dock") return { target: { type: "dock" }, label: "el Dock", there: true };
      if (at?.type === "folder") return toFolder(at.folder, at.i);
      const last = pages.length - 1;
      if (last >= 0 && this.used(pages[last]) < this.capacity) return toPage(last);
      return { target: { type: "page", i: pages.length }, label: "una página nueva", there: false };
    }

    search(query) {
      const wanted = plain(query.trim()), found = [];
      if (!wanted) return found;
      const check = (entry, name, place) => {
        const text = plain(name), at = text.indexOf(wanted);
        // Primero los que empiezan así, luego los que tienen una palabra que empieza así
        if (at >= 0) found.push({ id: idOf(entry), entry, name, place, rank: at === 0 ? 0 : /[\p{L}]/u.test(text[at - 1]) ? 2 : 1 });
      };
      const walk = (list, place) => {
        for (const e of list) {
          check(e, this.name(e), isFolder(e) ? `Carpeta · ${place}` : place);
          if (isFolder(e)) for (const key of e.pages.flat()) check(key, this.name(key), `${e.name} · ${place}`);
        }
      };
      walk(this.model.dock, "Dock");
      this.model.pages.forEach((list, i) => walk(list, `Página ${i + 1}`));
      walk(this.model.library, "Biblioteca");
      return found.map((f, i) => ({ ...f, i })).sort((a, b) => a.rank - b.rank || a.i - b.i).slice(0, 8);
    }

    /// Reparte iconos y widgets en una rejilla llenando huecos, como iOS. Devuelve [{entry, x, y, w, h}] en huecos.
    pack(list, columns) {
      const taken = new Set();
      let free = 0;
      return list.map((entry) => {
        const s = this.size(entry), w = Math.min(s.w, columns), h = s.h;
        for (let index = free; ; index++) {
          const x = index % columns, y = Math.floor(index / columns);
          if (x + w > columns) continue;
          const cells = [];
          for (let dy = 0; dy < h; dy++) for (let dx = 0; dx < w; dx++) cells.push((y + dy) * columns + x + dx);
          if (cells.some((c) => taken.has(c))) continue;
          cells.forEach((c) => taken.add(c));
          while (taken.has(free)) free++;
          return { entry, x, y, w, h };
        }
      });
    }
  }

  // ------------------------------------------------------------ resumen de cambios

  /// Cuántos hay que mover para pasar de un orden al otro: todos menos la serie más larga que ya está en
  /// orden. Así no cuentan los que solo se corren para llenar un hueco.
  function reordered(before, after) {
    const position = new Map(before.map((id, i) => [id, i])), tails = [];
    const sequence = after.filter((id) => position.has(id)).map((id) => position.get(id));
    for (const value of sequence) {
      const i = tails.findIndex((t) => t >= value);
      if (i < 0) tails.push(value); else tails[i] = value;
    }
    return sequence.length - tails.length;
  }

  function changes(before, after) {
    const places = (ed) => new Map(ed.containers().filter((c) => c.type !== "folder").map((c) => [c.type === "page" ? "p" + c.i : c.type, c.list.map(idOf)])
      .concat(ed.folders().map((f) => [f.uid, f.pages.flat()])));
    const home = (p) => new Map([...p].flatMap(([place, ids]) => ids.map((id) => [id, place])));
    const names = (ed) => new Map(ed.folders().map((f) => [f.uid, f.name]));
    const a = places(before), b = places(after), from = home(a), to = home(b), old = names(before), now = names(after);
    const n = { moved: 0, created: 0, renamed: 0, removed: 0, added: 0, hidden: 0, widgets: 0 };
    for (const [id, place] of to) {
      if (place === from.get(id) || (now.has(id) && !old.has(id))) continue;
      if (place === "library") n[after.items[id].kind === "widget" ? "widgets" : "hidden"]++;
      else if (from.get(id) === "library") n.added++;
      else n.moved++;
    }
    for (const [place, ids] of b) if (place !== "library") n.moved += reordered(a.get(place) || [], ids);
    for (const [id, name] of now) if (!old.has(id)) n.created++; else if (old.get(id) !== name) n.renamed++;
    for (const id of old.keys()) if (!now.has(id)) n.removed++;
    return n;
  }

  // ------------------------------------------------------------ categoría y color

  const GENRES = {
    6000: "Empresa", 6001: "Tiempo", 6002: "Utilidades", 6003: "Viajes", 6004: "Deportes", 6005: "Redes", 6006: "Referencia",
    6007: "Productividad", 6008: "Foto y vídeo", 6009: "Noticias", 6010: "Navegación", 6011: "Música", 6012: "Estilo de vida",
    6013: "Salud", 6014: "Juegos", 6015: "Finanzas", 6016: "Ocio", 6017: "Educación", 6018: "Libros", 6020: "Medicina",
    6021: "Revistas", 6023: "Comida", 6024: "Compras", 6026: "Desarrollo", 6027: "Diseño",
  };
  // Las apps que vienen con iOS no traen categoría
  const APPLE = Object.fromEntries(Object.entries({
    6005: "mobilephone MobileSMS facetime mobilemail MobileAddressBook", 6007: "mobilenotes reminders mobilecal DocumentsApp freeform journal",
    6008: "camera mobileslideshow", 6009: "news", 6010: "Maps findmy", 6011: "Music", 6012: "Home", 6013: "Health Fitness", 6014: "games",
    6015: "stocks Passbook", 6016: "tv podcasts", 6018: "iBooks", 6024: "store.Jolly",
  }).flatMap(([id, apps]) => apps.split(" ").map((a) => ["com.apple." + a, Number(id)])));

  function category(item, genres) {
    if (item.kind === "webclip") return "Webs";
    if (!item.bundle) return "Otras";
    const id = genres[item.bundle] ?? APPLE[item.bundle];
    if (id) return GENRES[id] || "Otras";
    return item.bundle.startsWith("com.apple.") ? "Utilidades" : "Otras";
  }

  /// El color que más se ve en un icono (píxeles RGBA). `hue` es nulo si es blanco, gris o negro.
  function iconColor(p) {
    const bins = 24, weight = new Array(bins).fill(0);
    let light = 0, opaque = 0;
    for (let i = 0; i < p.length; i += 4) {
      if (p[i + 3] < 128) continue;
      const r = p[i] / 255, g = p[i + 1] / 255, b = p[i + 2] / 255, high = Math.max(r, g, b), chroma = high - Math.min(r, g, b);
      opaque++; light += high;
      if (chroma < 0.12) continue;
      const hue = ((high === r ? (g - b) / chroma : high === g ? 2 + (b - r) / chroma : 4 + (r - g) / chroma) + 6) % 6;
      weight[Math.floor((hue / 6) * bins) % bins] += chroma;
    }
    if (!opaque) return null;
    const brightness = light / opaque, at = (i) => weight[(i + bins) % bins];
    if (weight.reduce((a, b) => a + b) / opaque < 0.08) return { hue: null, brightness };
    // Sumar los vecinos evita que un color repartido entre dos cajas pierda contra otro menor
    const smooth = weight.map((w, i) => w * 2 + at(i + 1) + at(i - 1)), top = smooth.indexOf(Math.max(...smooth));
    const shift = (at(top + 1) - at(top - 1)) / Math.max(at(top - 1) + at(top) + at(top + 1), 1e-4);
    return { hue: ((top + 0.5 + shift) / bins + 1) % 1, brightness };
  }

  /// Orden de arcoíris empezando en rojo; al final los que no tienen color, de claro a oscuro.
  function colorOrder(c) {
    if (!c) return [2, 0];
    return c.hue === null ? [1, 1 - c.brightness] : [0, (c.hue + 0.04) % 1];
  }

  // ------------------------------------------------------------ fondo de pantalla

  /// iOS da una foto de una página con sus iconos puestos. Aquí se borran y se rellena cada hueco con el
  /// fondo de alrededor. `px` son píxeles RGBA de w×h; se cambian en el sitio. Falso si no se puede limpiar.
  function cleanBackdrop(px, w, h) {
    let p = new Float32Array(w * h * 3);
    for (let i = 0; i < w * h; i++) for (let c = 0; c < 3; c++) p[i * 3 + c] = px[i * 4 + c];
    // Primero bordes muy sutiles; si el fondo tiene mucho detalle, se exige un borde más marcado
    let seen = null;
    for (const contrast of [8, 12, 18, 26]) {
      const s = background(p, w, h, contrast);
      if (s.reduce((a, b) => a + b, 0) > (w * h) / 6) { seen = s; break; }
    }
    if (!seen) return false;
    p = blur(blur(fill(p, Float32Array.from(seen), w, h), w, h, 3), w, h, 3);
    for (let i = 0; i < w * h; i++) { for (let c = 0; c < 3; c++) px[i * 4 + c] = p[i * 3 + c]; px[i * 4 + 3] = 255; }
    return true;
  }

  /// Es fondo lo que se alcanza desde los laterales sin cruzar un borde marcado.
  function background(p, w, h, contrast) {
    const step = (a, b) => Math.abs(p[a * 3] - p[b * 3]) + Math.abs(p[a * 3 + 1] - p[b * 3 + 1]) + Math.abs(p[a * 3 + 2] - p[b * 3 + 2]) > contrast;
    let edge = new Uint8Array(w * h);
    for (let y = 0; y < h - 1; y++) for (let x = 0; x < w - 1; x++) {
      const i = y * w + x;
      if (step(i, i + 1) || step(i, i + w)) edge[i] = 1;
    }
    edge = grow(edge, w, h, 2);
    const hidden = new Uint8Array(w * h).fill(1), queue = [];
    const visit = (i) => { if (hidden[i] && !edge[i]) { hidden[i] = 0; queue.push(i); } };
    for (let y = 0; y < h; y++) { visit(y * w); visit(y * w + w - 1); }
    while (queue.length) {
      const i = queue.pop(), x = i % w;
      if (x > 0) visit(i - 1);
      if (x < w - 1) visit(i + 1);
      if (i >= w) visit(i - w);
      if (i < w * (h - 1)) visit(i + w);
    }
    return grow(hidden, w, h, 2).map((v) => 1 - v); // un margen más: el borde de un icono siempre mancha
  }

  function grow(mask, w, h, r) {
    const wide = mask.slice(), out = new Uint8Array(w * h);
    for (let y = 0; y < h; y++) for (let x = 0; x < w; x++) if (mask[y * w + x]) for (let n = Math.max(0, x - r); n <= Math.min(w - 1, x + r); n++) wide[y * w + n] = 1;
    for (let y = 0; y < h; y++) for (let x = 0; x < w; x++) if (wide[y * w + x]) for (let n = Math.max(0, y - r); n <= Math.min(h - 1, y + r); n++) out[n * w + x] = 1;
    return out;
  }

  /// Rellena lo desconocido con una versión cada vez más pequeña de lo conocido.
  function fill(p, weight, w, h) {
    if (w === 1 && h === 1) return p;
    const sw = (w + 1) >> 1, sh = (h + 1) >> 1, sum = new Float32Array(sw * sh * 3), total = new Float32Array(sw * sh);
    for (let y = 0; y < h; y++) for (let x = 0; x < w; x++) {
      const i = y * w + x, s = (y >> 1) * sw + (x >> 1);
      for (let c = 0; c < 3; c++) sum[s * 3 + c] += p[i * 3 + c] * weight[i];
      total[s] += weight[i];
    }
    for (let s = 0; s < sw * sh; s++) if (total[s] > 0) for (let c = 0; c < 3; c++) sum[s * 3 + c] /= total[s];
    const small = fill(sum, total.map((t) => Math.min(1, t)), sw, sh), out = p.slice();
    for (let y = 0; y < h; y++) for (let x = 0; x < w; x++) {
      const i = y * w + x, k = weight[i];
      if (k >= 1) continue;
      const fx = Math.max(0, (x - 0.5) / 2), fy = Math.max(0, (y - 0.5) / 2); // interpolar: que no se noten los cuadros
      const x0 = Math.min(fx | 0, sw - 1), y0 = Math.min(fy | 0, sh - 1), x1 = Math.min(x0 + 1, sw - 1), y1 = Math.min(y0 + 1, sh - 1);
      const tx = fx - x0, ty = fy - y0;
      for (let c = 0; c < 3; c++) {
        const top = small[(y0 * sw + x0) * 3 + c] * (1 - tx) + small[(y0 * sw + x1) * 3 + c] * tx;
        const low = small[(y1 * sw + x0) * 3 + c] * (1 - tx) + small[(y1 * sw + x1) * 3 + c] * tx;
        out[i * 3 + c] = p[i * 3 + c] * k + (top * (1 - ty) + low * ty) * (1 - k);
      }
    }
    return out;
  }

  function blur(p, w, h, r) {
    const pass = (p, dx, dy) => {
      const out = new Float32Array(p.length);
      for (let y = 0; y < h; y++) for (let x = 0; x < w; x++) for (let k = -r; k <= r; k++) {
        const s = Math.min(Math.max(y + k * dy, 0), h - 1) * w + Math.min(Math.max(x + k * dx, 0), w - 1);
        for (let c = 0; c < 3; c++) out[(y * w + x) * 3 + c] += p[s * 3 + c] / (2 * r + 1);
      }
      return out;
    };
    return pass(pass(p, 1, 0), 0, 1);
  }

  return { Editor, idOf, isFolder, newId, compare, plain, changes, category, iconColor, cleanBackdrop };
})();

if (typeof module !== "undefined") module.exports = Model;
