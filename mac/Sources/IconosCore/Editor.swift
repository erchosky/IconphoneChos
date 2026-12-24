//  Iconos — Copyright © 2026. Todos los derechos reservados.
//  Operaciones del editor (mover en bloque, carpetas, desbordar páginas).

import Foundation

public enum Place: Hashable {
    case dock
    case page(Int)
    case library
    case folder(String, Int)
}

public struct Editor {
    public var board: Board
    public let items: [String: ItemInfo]
    public var metrics: Metrics
    private var folderCounter = 0

    public init(board: Board, items: [String: ItemInfo], metrics: Metrics) {
        self.board = board
        self.items = items
        self.metrics = metrics
    }

    public func cells(_ entry: Entry) -> Int {
        guard case .item(let key) = entry, let item = items[key] else { return 1 }
        return item.width * item.height
    }

    public func used(_ page: [Entry]) -> Int { page.reduce(0) { $0 + cells($1) } }

    public var folders: [Folder] {
        (board.dock + board.pages.joined()).compactMap {
            if case .folder(let folder) = $0 { return folder }
            return nil
        }
    }

    public func folder(_ id: String) -> Folder? { folders.first { $0.id == id } }

    public func entries(at place: Place) -> [Entry] {
        switch place {
        case .dock: return board.dock
        case .library: return board.library
        case .page(let i): return board.pages.indices.contains(i) ? board.pages[i] : []
        case .folder(let id, let i):
            guard let folder = folder(id), folder.pages.indices.contains(i) else { return [] }
            return folder.pages[i].map { .item($0) }
        }
    }

    /// Los seleccionados en el orden en que se ven, no en el que se hizo clic.
    public func ordered(_ ids: Set<String>) -> [String] {
        var places: [Place] = [.dock] + board.pages.indices.map { .page($0) } + [.library]
        for folder in folders { places += folder.pages.indices.map { .folder(folder.id, $0) } }
        return places.flatMap { entries(at: $0).map(\.id) }.filter(ids.contains)
    }

    public func place(of id: String) -> Place? {
        var places: [Place] = [.dock] + board.pages.indices.map { .page($0) } + [.library]
        for folder in folders { places += folder.pages.indices.map { .folder(folder.id, $0) } }
        return places.first { entries(at: $0).contains { $0.id == id } }
    }

    private func lookup(_ ids: [String]) -> [Entry] {
        // Un índice de una vez: buscar cada icono por separado se nota al mover cien
        var index: [String: Entry] = [:]
        for entry in board.dock + board.pages.joined() + board.library {
            index[entry.id] = entry
            if case .folder(let folder) = entry {
                for key in folder.pages.joined() { index[key] = .item(key) }
            }
        }
        return ids.compactMap { index[$0] }
    }

    private func refusal(_ moving: [Entry], to place: Place) -> String? {
        func kind(_ entry: Entry) -> Kind {
            if case .item(let key) = entry { return items[key]?.kind ?? .app }
            return .folder
        }
        switch place {
        case .dock:
            if moving.contains(where: { kind($0) == .widget }) { return "Los widgets no caben en el Dock." }
            let staying = board.dock.filter { entry in !moving.contains { $0.id == entry.id } }.count
            if staying + moving.count > metrics.dockMax { return "En el Dock solo caben \(metrics.dockMax)." }
        case .folder:
            if moving.contains(where: { [.widget, .folder].contains(kind($0)) }) { return "En una carpeta solo caben iconos." }
        case .library:
            if moving.contains(where: { ![.app, .extra, .widget].contains(kind($0)) }) {
                return "Solo se pueden quitar apps y widgets."
            }
        case .page:
            break
        }
        return nil
    }

    private mutating func remove(_ ids: Set<String>) {
        func strip(_ list: inout [Entry]) {
            list.removeAll { ids.contains($0.id) }
            for i in list.indices {
                if case .folder(var folder) = list[i] {
                    folder.pages = folder.pages.map { $0.filter { !ids.contains($0) } }
                    list[i] = .folder(folder)
                }
            }
        }
        strip(&board.dock)
        for i in board.pages.indices { strip(&board.pages[i]) }
        strip(&board.library)
    }

    private mutating func update(folder id: String, _ change: (inout Folder) -> Void) {
        func apply(_ list: inout [Entry]) {
            for i in list.indices {
                if case .folder(var folder) = list[i], folder.id == id {
                    change(&folder)
                    list[i] = .folder(folder)
                }
            }
        }
        apply(&board.dock)
        for i in board.pages.indices { apply(&board.pages[i]) }
    }

    /// Quita las carpetas vacías. Las páginas vacías se quitan al aplicar.
    public mutating func prune(keeping open: String? = nil) {
        func clean(_ list: inout [Entry]) {
            list = list.compactMap { entry in
                guard case .folder(var folder) = entry, folder.id != open else { return entry }
                folder.pages.removeAll { $0.isEmpty }
                return folder.pages.isEmpty ? nil : .folder(folder)
            }
        }
        clean(&board.dock)
        for i in board.pages.indices { clean(&board.pages[i]) }
    }

    private func spill(_ page: [Entry]) -> Int? {
        metrics.spill(page.map(\.id), page.map { entry in
            guard case .item(let key) = entry, let item = items[key] else { return (1, 1) }
            return (item.width, item.height)
        })
    }

    /// Lo que no cabe pasa a la página siguiente, como hace iOS.
    mutating func overflow(from start: Int) {
        var i = start
        while i < board.pages.count {
            var extra: [Entry] = []
            while board.pages[i].count > 1, let at = spill(board.pages[i]), at > 0 {
                extra.append(board.pages[i].remove(at: at))
            }
            if !extra.isEmpty {
                if i + 1 == board.pages.count { board.pages.append([]) }
                board.pages[i + 1].insert(contentsOf: extra, at: 0)
            }
            i += 1
        }
    }

    private mutating func overflowFolder(_ id: String) {
        let capacity = metrics.folderCapacity
        update(folder: id) { folder in
            var i = 0
            while i < folder.pages.count {
                if folder.pages[i].count > capacity {
                    let extra = Array(folder.pages[i].dropFirst(capacity))
                    folder.pages[i] = Array(folder.pages[i].prefix(capacity))
                    if i + 1 == folder.pages.count { folder.pages.append([]) }
                    folder.pages[i + 1].insert(contentsOf: extra, at: 0)
                }
                i += 1
            }
        }
    }

    /// Mueve un bloque. Devuelve el motivo si no se puede.
    @discardableResult
    public mutating func move(_ ids: [String], to place: Place, before: String? = nil,
                              open: String? = nil) -> String? {
        var moving = lookup(ids)
        if moving.isEmpty || before.map(ids.contains) == true { return nil }
        if let why = refusal(moving, to: place) { return why }
        let gone = Set(ids)
        remove(gone)
        // Si va una carpeta y también algo de dentro, que no salga dos veces
        moving = moving.map { entry in
            guard case .folder(var folder) = entry else { return entry }
            folder.pages = folder.pages.map { $0.filter { !gone.contains($0) } }
            return .folder(folder)
        }
        func insert(_ list: inout [Entry]) {
            let at = before.flatMap { id in list.firstIndex { $0.id == id } } ?? list.count
            list.insert(contentsOf: moving, at: at)
        }
        switch place {
        case .dock: insert(&board.dock)
        case .library: insert(&board.library)
        case .page(let i):
            while board.pages.count <= i { board.pages.append([]) }
            insert(&board.pages[i])
        case .folder(let id, let i):
            update(folder: id) { folder in
                var list = folder.pages[i].map { Entry.item($0) }
                insert(&list)
                folder.pages[i] = list.map(\.id)
            }
            overflowFolder(id)
        }
        // También la página de origen: al sacar un icono, un widget puede dejar de encajar
        overflow(from: 0)
        prune(keeping: open)
        return nil
    }

    /// Agrupa los iconos en una carpeta nueva y devuelve su identificador.
    public mutating func makeFolder(_ ids: [String]) throws -> String {
        let moving = lookup(ids)
        if moving.isEmpty { throw IconosError("Selecciona primero los iconos.") }
        var keys: [String] = []
        for entry in moving {
            guard case .item(let key) = entry, items[key]?.kind != .widget else {
                throw IconosError("En una carpeta solo caben iconos.")
            }
            keys.append(key)
        }
        var home = max(board.pages.count - 1, 0)
        var anchor: Int?
        if case .page(let i) = place(of: moving[0].id) {
            home = i
            anchor = board.pages[i].firstIndex { $0.id == moving[0].id }
        }
        remove(Set(ids))
        folderCounter += 1
        let pages = stride(from: 0, to: keys.count, by: metrics.folderCapacity).map {
            Array(keys[$0..<min($0 + metrics.folderCapacity, keys.count)])
        }
        let folder = Folder(id: "new\(folderCounter)", key: nil, name: "Nueva carpeta", pages: pages)
        while board.pages.count <= home { board.pages.append([]) }
        board.pages[home].insert(.folder(folder), at: min(anchor ?? board.pages[home].count, board.pages[home].count))
        overflow(from: 0)
        prune()
        return folder.id
    }

    public mutating func rename(folder id: String, to name: String) {
        update(folder: id) { $0.name = name }
    }

    public mutating func addFolderPage(_ id: String) {
        update(folder: id) { $0.pages.append([]) }
    }

    /// Cambia una página entera de sitio.
    public mutating func movePage(_ i: Int, by offset: Int) {
        let target = i + offset
        guard board.pages.indices.contains(i), board.pages.indices.contains(target) else { return }
        board.pages.swapAt(i, target)
    }

    /// Ordena por nombre; los widgets se quedan arriba.
    public mutating func sort(page i: Int) {
        func name(_ entry: Entry) -> String {
            switch entry {
            case .item(let key): return items[key]?.name ?? ""
            case .folder(let folder): return folder.name
            }
        }
        func isWidget(_ entry: Entry) -> Bool {
            if case .item(let key) = entry { return items[key]?.kind == .widget }
            return false
        }
        let widgets = board.pages[i].filter(isWidget)
        let others = board.pages[i].filter { !isWidget($0) }
            .sorted { name($0).localizedCaseInsensitiveCompare(name($1)) == .orderedAscending }
        board.pages[i] = widgets + others
    }
}
