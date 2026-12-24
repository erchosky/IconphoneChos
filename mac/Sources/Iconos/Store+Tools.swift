//  IconphoneChos — Copyright © 2026. Todos los derechos reservados.
//  Las herramientas: guardadas, de otro aparato, revisar, espacio y buscar.

import AppKit
import IconosCore
import SwiftUI

extension Store {
    // MARK: disposiciones guardadas

    private var shelf: LayoutShelf { LayoutShelf(root: root, serial: serial) }

    func readLayouts() {
        layouts = serial.isEmpty ? [] : shelf.all()
        foreign = serial.isEmpty ? [] : LayoutShelf.elsewhere(root: root, serial: serial)
    }

    /// La guardada que coincide con lo que se ve, si hay alguna.
    var currentLayout: String? {
        guard let loaded, let editor,
              let now = try? Layout.build(editor.board, loaded.snapshot.originals, editor.metrics) else { return nil }
        let mark = Layout.fingerprint(now)
        return layouts.first { Layout.fingerprint($0.screens) == mark }?.id
    }

    @discardableResult
    func saveLayout(_ name: String, over old: SavedLayout? = nil) -> Bool {
        let clean = name.trimmingCharacters(in: .whitespaces)
        guard let loaded, let editor, !clean.isEmpty else { return false }
        do {
            // El mismo nombre actualiza la que ya había, en vez de dejar dos iguales
            let same = old ?? layouts.first { $0.name.localizedCaseInsensitiveCompare(clean) == .orderedSame }
            try shelf.save(loaded.snapshot.saving(editor.board, name: clean, id: same?.id ?? UUID().uuidString,
                                                  device: device?.name ?? "", metrics: editor.metrics))
            readLayouts()
            say(same == nil ? "Guardada como «\(clean)»." : "«\(clean)» actualizada.", .success)
            return true
        } catch {
            say(error.localizedDescription, .error)
            return false
        }
    }

    func update(_ layout: SavedLayout) { saveLayout(layout.name, over: layout) }

    func rename(_ layout: SavedLayout, to name: String) {
        let clean = name.trimmingCharacters(in: .whitespaces)
        if clean.isEmpty || clean == layout.name { return }
        var copy = layout
        copy.name = clean
        do { try shelf.save(copy) } catch { say(error.localizedDescription, .error) }
        readLayouts()
    }

    func delete(_ layout: SavedLayout) {
        do { try shelf.delete(layout.id) } catch { say(error.localizedDescription, .error) }
        readLayouts()
    }

    /// La pone en el lienzo, sin escribir: se revisa y se aplica como cualquier otro cambio.
    func use(_ layout: SavedLayout) {
        guard let loaded, let editor else { return }
        var notes = Adoption()
        openFolder = nil
        selection = []
        let done = change { copy in
            let result = try loaded.snapshot.adopting(layout, metrics: editor.metrics)
            notes = result.notes
            copy.board = result.board
            return nil
        }
        if !done {
            if notice?.style != .error { say("«\(layout.name)» ya es lo que ves.") }
            return
        }
        func some(_ n: Int, _ one: String, _ many: String) -> String? { n == 0 ? nil : n == 1 ? one : "\(n) \(many)" }
        let absent = layout.absent(from: loaded.snapshot)
        let names = absent.prefix(5).joined(separator: ", ") + (absent.count > 5 ? "…" : "")
        let details = [some(notes.missing, "1 app no está aquí", "apps no están aquí"),
                       some(notes.widgets, "1 widget no se puede crear aquí", "widgets no se pueden crear aquí"),
                       some(notes.extra, "1 icono que no salía va al final", "iconos que no salían van al final")].compactMap { $0 }
        say("«\(layout.name)» en pantalla, sin aplicar todavía."
            + (details.isEmpty ? "" : " " + details.joined(separator: ", ") + ".")
            + (absent.isEmpty ? "" : " Faltan: \(names)."), .success, action: .undo)
    }

    // MARK: de otro aparato y plantillas

    var otherDevices: [DeviceChoice] { choices.filter { $0.id != serial } }

    /// Lee (solo lee) la pantalla de otro aparato conectado y la coloca en este.
    func copy(from id: String) async {
        guard let other = devices[id], let source = choices.first(where: { $0.id == id }) else { return }
        var found: SavedLayout?
        await run("Leyendo «\(source.name)»…") {
            found = try await background {
                let screens = try Screens(state: other.readState())
                let library = Set(try other.installedApps().keys).subtracting(Layout.shownBundles(screens))
                return SavedLayout(name: source.name, screens: screens, library: library, device: source.name)
            }
        }
        if let found { use(found) }
    }

    func openTemplate(_ url: URL) {
        do {
            let size = (try url.resourceValues(forKeys: [.fileSizeKey])).fileSize ?? .max
            if size > 2_000_000 { throw IconosError("Ese archivo es demasiado grande para ser una plantilla.") }
            use(try LayoutTemplate.decode(Data(contentsOf: url)))
        } catch {
            say(error.localizedDescription, .error)
        }
    }

    func template(named name: String) throws -> Data {
        guard let loaded, let editor else { throw IconosError("Primero hay que leer el aparato.") }
        return try LayoutTemplate.encode(Layout.build(editor.board, loaded.snapshot.originals, editor.metrics), name: name)
    }

    // MARK: revisar

    var issues: [Issue] {
        guard let editor, let loaded else { return [] }
        return editor.issues() + loaded.snapshot.repeatedWebs()
    }

    func fix(_ issue: Issue) {
        change { $0.fix(issue); return nil }
    }

    func fixAll() {
        if change({ $0.fixAll(); return nil }) { say("Limpieza hecha.", .success, action: .undo) }
    }

    private var known: KnownApps { KnownApps(root: root, serial: serial) }

    private var installed: Set<String> {
        Set(loaded?.snapshot.items.values.compactMap { $0.kind == .app ? $0.bundle : nil } ?? [])
    }

    func findNewApps() {
        newApps = []
        let now = installed
        if now.isEmpty { return }
        if let seen = known.read() {
            newApps = now.subtracting(seen)
        } else {
            // La primera vez todo cuenta como visto; en la prueba se fingen tres nuevas
            let pretend: Set<String> = demo ? ["demo.chat", "demo.escáner", "demo.sudoku"].filter(now.contains).reduce(into: []) { $0.insert($1) } : []
            try? known.write(now.subtracting(pretend))
            newApps = pretend
        }
        if !newApps.isEmpty {
            say(newApps.count == 1 ? "Hay 1 app nueva desde la última vez."
                : "Hay \(newApps.count) apps nuevas desde la última vez.", action: .review)
        }
    }

    /// Las nuevas con su sitio propuesto, por nombre.
    var arrivals: [(key: String, item: ItemInfo, suggestion: Suggestion)] {
        guard let editor, !newApps.isEmpty else { return [] }
        let genres = self.genres
        return editor.items.filter { $0.value.kind == .app && $0.value.bundle.map(newApps.contains) == true }
            .sorted { $0.value.name.localizedStandardCompare($1.value.name) == .orderedAscending }
            .map { key, item in (key, item, editor.suggestion(for: key) { Category.name(of: $0, genres: genres) }) }
    }

    /// Da por vistas unas apps (o todas).
    func seen(_ bundles: Set<String>? = nil) {
        let done = bundles ?? newApps
        withAnimation(Motion.spring) { newApps.subtract(done) }
        do { try known.write(installed.subtracting(newApps)) } catch { say(error.localizedDescription, .error) }
    }

    func place(_ key: String, _ suggestion: Suggestion) {
        let bundle = editor?.items[key]?.bundle
        if editor?.place(of: key) != suggestion.place { move([key], to: suggestion.place) }
        if let bundle { seen([bundle]) }
    }

    // MARK: espacio y desinstalar

    /// Tarda (unos 30 s con 200 apps): se pide solo al abrir la hoja y no bloquea la app.
    func loadSizes() {
        guard let device = devices[serial], sizes == nil, !loadingSizes else { return }
        loadingSizes = true
        Task {
            do {
                let found = try await background { try device.sizes() }
                if device.serial == serial { sizes = found }
            } catch {
                say(error.localizedDescription, .error)
            }
            loadingSizes = false
        }
    }

    func uninstall(_ bundle: String) async {
        guard let device = devices[serial], !dirty else { return }
        let service = self.service
        var outcome: Outcome?
        await run("Desinstalando…") {
            outcome = try await background { try service.uninstall(bundle, on: device) }
        }
        guard let outcome else { return }
        if outcome.ok { sizes?[bundle] = nil }
        await select(serial)
        say(outcome.message, outcome.ok ? .success : .error)
    }

    // MARK: buscar

    func search(_ query: String) -> [Finding] {
        let options: String.CompareOptions = [.caseInsensitive, .diacriticInsensitive]
        let wanted = query.trimmingCharacters(in: .whitespaces)
        guard let editor, !wanted.isEmpty else { return [] }
        var found: [(rank: Int, item: Finding)] = []
        func check(_ entry: Entry, _ name: String, _ place: String) {
            guard let range = name.range(of: wanted, options: options) else { return }
            // Primero los que empiezan así, luego los que tienen una palabra que empieza así
            let rank = range.lowerBound == name.startIndex ? 0 : name[..<range.lowerBound].last?.isLetter == true ? 2 : 1
            found.append((rank, Finding(id: entry.id, name: name, place: place, entry: entry)))
        }
        func walk(_ entries: [Entry], _ place: String) {
            for entry in entries {
                switch entry {
                case .item(let key): check(entry, editor.items[key]?.name ?? "", place)
                case .folder(let folder):
                    check(entry, folder.name, "Carpeta · \(place)")
                    for key in folder.pages.joined() { check(.item(key), editor.items[key]?.name ?? "", "\(folder.name) · \(place)") }
                }
            }
        }
        walk(editor.board.dock, "Dock")
        for (i, page) in editor.board.pages.enumerated() { walk(page, "Página \(i + 1)") }
        walk(editor.board.library, "Biblioteca")
        return found.enumerated().sorted { ($0.element.rank, $0.offset) < ($1.element.rank, $1.offset) }.prefix(8).map(\.element.item)
    }

    func reveal(_ id: String) {
        guard let editor else { return }
        bouncing = nil  // para que vuelva a saltar si se busca dos veces lo mismo
        withAnimation(Motion.spring) {
            searching = false
            selection = []
            openFolder = nil
        }
        switch editor.place(of: id) {
        case .folder(let folder, _):
            revealed = folder  // primero la página donde está la carpeta, para que se abra desde su sitio
            Task {
                try? await Task.sleep(for: .milliseconds(Motion.reduced ? 50 : 380))
                open(folder: folder)
                (cursor, bouncing) = (id, id)
            }
        case .library:
            withAnimation(Motion.spring) { showLibrary = true }
            (revealed, cursor, bouncing) = (id, id, id)
        case nil: return
        default: (revealed, cursor, bouncing) = (id, id, id)
        }
    }
}

/// Cómo se cuenta cada cambio en la hoja de aplicar.
extension Change: Identifiable {
    public var id: Kind { kind }

    var symbol: String {
        switch kind {
        case .moved: return "arrow.up.and.down.and.arrow.left.and.right"
        case .created: return "folder.badge.plus"
        case .renamed: return "pencil"
        case .removed: return "folder.badge.minus"
        case .added: return "plus.app"
        case .hidden: return "square.stack.3d.down.right"
        case .widgets: return "trash"
        }
    }

    var text: String {
        func say(_ one: String, _ many: String) -> String { count == 1 ? one : "\(count) \(many)" }
        switch kind {
        case .moved: return say("1 icono cambia de sitio", "iconos cambian de sitio")
        case .created: return say("1 carpeta nueva", "carpetas nuevas")
        case .renamed: return say("1 carpeta cambia de nombre", "carpetas cambian de nombre")
        case .removed: return say("1 carpeta desaparece", "carpetas desaparecen")
        case .added: return say("1 app vuelve a la pantalla", "apps vuelven a la pantalla")
        case .hidden: return say("1 app pasa a la Biblioteca", "apps pasan a la Biblioteca")
        case .widgets: return say("1 widget se quita", "widgets se quitan")
        }
    }
}
