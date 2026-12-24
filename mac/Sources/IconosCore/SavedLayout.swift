//  Iconos — Copyright © 2026. Todos los derechos reservados.
//  Pantallas guardadas con nombre («Trabajo», «Vacaciones») y cómo volver a ellas.

import Foundation

public struct SavedLayout: Identifiable, Equatable {
    public let id: String
    public var name: String
    public var date: Date
    public let screens: Screens
    /// Apps que al guardar estaban solo en la Biblioteca. Las que no salgan ni aquí ni en
    /// pantalla se instalaron después.
    public let library: Set<String>
    /// El aparato del que salió; sirve para reconocerla desde otro.
    public var device: String

    public static func == (a: SavedLayout, b: SavedLayout) -> Bool { a.id == b.id && a.name == b.name && a.date == b.date }

    public init(id: String = UUID().uuidString, name: String, date: Date = Date(), screens: Screens, library: Set<String>,
                device: String = "") {
        (self.id, self.name, self.date, self.screens, self.library, self.device) = (id, name, date, screens, library, device)
    }
}

/// Los archivos de un aparato. Contienen la lista de apps de una persona: no salen de este ordenador.
public struct LayoutShelf {
    private let folder: URL

    public init(root: URL, serial: String) {
        folder = root.appendingPathComponent("layouts")
            .appendingPathComponent(String(serial.map { $0.isASCII && ($0.isLetter || $0.isNumber) || $0 == "-" ? $0 : "_" }))
    }

    /// Las guardadas desde **otros** aparatos, para pasar su orden a este.
    public static func elsewhere(root: URL, serial: String) -> [SavedLayout] {
        let own = LayoutShelf(root: root, serial: serial).folder.lastPathComponent
        let base = root.appendingPathComponent("layouts")
        let folders = (try? FileManager.default.contentsOfDirectory(atPath: base.path)) ?? []
        return folders.filter { $0 != own }.flatMap { LayoutShelf(root: root, serial: $0).all() }
            .sorted { $0.date > $1.date }
    }

    private func file(_ id: String) -> URL { folder.appendingPathComponent(id + ".plist") }

    /// Por nombre. Un archivo estropeado se salta, no impide ver los demás.
    public func all() -> [SavedLayout] {
        let names = (try? FileManager.default.contentsOfDirectory(atPath: folder.path)) ?? []
        return names.filter { $0.hasSuffix(".plist") }.compactMap { read(String($0.dropLast(6))) }
            .sorted { $0.name.localizedStandardCompare($1.name) == .orderedAscending }
    }

    private func read(_ id: String) -> SavedLayout? {
        guard let data = try? Data(contentsOf: file(id)), let content = try? Plist.decode(data) as? PList,
              let name = content["name"] as? String, let state = content["state"] as? [Any],
              let screens = try? Screens(state: state) else { return nil }
        return SavedLayout(id: id, name: name, date: content["date"] as? Date ?? .distantPast, screens: screens,
                           library: Set(content["library"] as? [String] ?? []), device: content["device"] as? String ?? "")
    }

    public func save(_ layout: SavedLayout) throws {
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let content: PList = ["name": layout.name, "date": layout.date, "state": layout.screens.state,
                              "library": layout.library.sorted(), "device": layout.device]
        try PropertyListSerialization.data(fromPropertyList: content, format: .binary, options: 0)
            .write(to: file(layout.id), options: .atomic)
    }

    public func delete(_ id: String) throws { try FileManager.default.removeItem(at: file(id)) }
}

public extension SavedLayout {
    /// Nombres de las apps que salían en ella y que este aparato no tiene.
    func absent(from snapshot: Snapshot) -> [String] {
        let have = Set(snapshot.items.values.compactMap { $0.kind == .app ? $0.bundle : nil })
        var missing: [String: String] = [:]
        func walk(_ items: [PList]) {
            for item in items {
                if Layout.kind(item) == .folder { Layout.folderPages(item).forEach(walk) }
                else if Layout.kind(item) == .app, let id = Layout.bundle(item), !have.contains(id) {
                    missing[id] = item["displayName"] as? String ?? id
                }
            }
        }
        walk(screens.dock)
        screens.pages.forEach(walk)
        return missing.values.sorted { $0.localizedStandardCompare($1) == .orderedAscending }
    }
}

/// Lo que no ha podido quedar igual que cuando se guardó.
public struct Adoption: Equatable {
    public var missing = 0  // apps o webs que ya no están
    public var widgets = 0  // widgets que se quitaron: no se pueden crear desde aquí
    public var extra = 0    // cosas nuevas desde entonces: van al final

    public init(missing: Int = 0, widgets: Int = 0, extra: Int = 0) {
        (self.missing, self.widgets, self.extra) = (missing, widgets, extra)
    }
}

public extension Snapshot {
    /// Coloca lo que hay **ahora** en el aparato como estaba en `saved`, venga de este aparato o de
    /// otro con otra rejilla. Nunca pierde nada: lo que no salía al guardar se añade al final, los
    /// widgets propios se quedan en su página y los datos de cada icono son los actuales.
    func adopting(_ saved: SavedLayout, metrics: Metrics) throws -> (board: Board, notes: Adoption) {
        // Los segundos iconos y las webs tienen identificadores distintos en cada aparato
        func token(_ item: PList) -> String {
            let kind = Layout.kind(item)
            if kind == .extra, let bundle = item["bundleIdentifier"] as? String { return "extra|\(bundle)" }
            if kind == .webclip, let url = item["webClipURL"] { return "webclip|\(url)" }
            return "\(kind)|\(Layout.identifier(item))"
        }
        var notes = Adoption()
        var free: [String: [String]] = [:]
        for key in originals.keys.sorted() where Layout.kind(originals[key]!) != .folder { free[token(originals[key]!), default: []].append(key) }
        var folders = originals.filter { Layout.kind($0.value) == .folder }

        func take(_ item: PList) -> String? {
            let token = token(item)
            if let keys = free[token], !keys.isEmpty {
                // Si hay varios que valen (dos segundos iconos de una app), mejor el mismo que se guardó
                let same = keys.lastIndex { Layout.identifier(originals[$0]!) == Layout.identifier(item) }
                return free[token]!.remove(at: same ?? keys.count - 1)
            }
            if Layout.kind(item) == .widget { notes.widgets += 1 } else { notes.missing += 1 }
            return nil
        }

        func convert(_ item: PList) -> Entry? {
            guard Layout.kind(item) == .folder else { return take(item).map { .item($0) } }
            var pages = Layout.folderPages(item).map { $0.compactMap(take) }.filter { !$0.isEmpty }
            if pages.isEmpty { return nil }
            // En este aparato las carpetas pueden ser más pequeñas
            if pages.contains(where: { $0.count > metrics.folderCapacity }) {
                let all = Array(pages.joined()), size = metrics.folderCapacity
                pages = stride(from: 0, to: all.count, by: size).map { Array(all[$0..<min($0 + size, all.count)]) }
            }
            let name = item["displayName"] as? String ?? "Carpeta"
            // Reutilizar la carpeta de iOS conserva los datos que no entendemos
            let wanted = Set(Layout.folderPages(item).joined().map(token))
            let match = folders.filter { $0.value["displayName"] as? String == name }
                .max { a, b in
                    func shared(_ folder: PList) -> Int { wanted.intersection(Layout.folderPages(folder).joined().map(token)).count }
                    return (shared(a.value), b.key) < (shared(b.value), a.key)
                }?.key
            if let match { folders[match] = nil }
            return .folder(Folder(id: match.map { "f\($0)" } ?? "new-\(UUID().uuidString)", key: match, name: name, pages: pages))
        }

        var result = Board()
        result.dock = saved.screens.dock.compactMap(convert)
        result.pages = saved.screens.pages.map { $0.compactMap(convert) }.filter { !$0.isEmpty }


        // Un Dock más pequeño: lo que sobra pasa al principio de la primera página
        if result.dock.count > metrics.dockMax {
            let extra = result.dock.dropFirst(metrics.dockMax)
            result.dock = Array(result.dock.prefix(metrics.dockMax))
            if result.pages.isEmpty { result.pages = [[]] }
            result.pages[0].insert(contentsOf: extra, at: 0)
        }
        // Los widgets de este aparato que no salían en la guardada no se mueven de página
        for (index, page) in board.pages.enumerated() {
            let widgets = page.filter { entry in
                guard let item = originals[entry.id], Layout.kind(item) == .widget else { return false }
                return free[token(item)]?.contains(entry.id) == true
            }
            if widgets.isEmpty { continue }
            for entry in widgets { free[token(originals[entry.id]!)]?.removeAll { $0 == entry.id } }
            if index >= result.pages.count { result.pages.append(widgets) }
            else { result.pages[index].insert(contentsOf: widgets, at: 0) }
        }

        var late: [String] = []
        for key in free.values.joined().sorted(by: { (items[$0]!.name.lowercased(), $0) < (items[$1]!.name.lowercased(), $1) }) {
            let kind = Layout.kind(originals[key]!)
            if key.hasPrefix("lib:") || kind == .app && saved.library.contains(Layout.identifier(originals[key]!)) {
                result.library.append(.item(key))
            } else {
                late.append(key)
            }
        }
        notes.extra = late.count

        var editor = Editor(board: result, items: items, metrics: metrics)
        editor.overflow(from: 0)
        result = editor.board

        for key in late {
            let entry = Entry.item(key)
            let used = result.pages.last.map(editor.used) ?? metrics.pageCapacity
            if used + editor.cells(entry) > metrics.pageCapacity { result.pages.append([]) }
            result.pages[result.pages.count - 1].append(entry)
        }
        _ = try Layout.build(result, originals, metrics)  // si algo no cuadra, se sabe ahora y no al aplicar
        return (result, notes)
    }

    /// Guarda cómo está el editor, aunque no se haya aplicado.
    func saving(_ board: Board, name: String, id: String = UUID().uuidString, device: String = "",
                metrics: Metrics) throws -> SavedLayout {
        let library = board.library.compactMap { entry in originals[entry.id].map(Layout.identifier) }
        return SavedLayout(id: id, name: name, screens: try Layout.build(board, originals, metrics), library: Set(library), device: device)
    }
}
