//  Iconos — Copyright © 2026. Todos los derechos reservados.
//  Lógica pura de la disposición. Regla: los elementos de iOS se mueven tal cual vienen.

import Foundation

public enum Kind: String { case app, extra, webclip, widget, folder }

public struct AppInfo: Equatable {
    public let name: String
    public let hidden: Bool
    /// Instalada por la persona: solo estas se pueden desinstalar.
    public let removable: Bool
    public init(name: String, hidden: Bool = false, removable: Bool = true) {
        (self.name, self.hidden, self.removable) = (name, hidden, removable)
    }
}

public struct Metrics: Equatable {
    public var columns = 4, rows = 6, dockMax = 4, maxPages = 15
    public var folderColumns = 3, folderRows = 3, folderMaxPages = 15
    public var pageCapacity: Int { columns * rows }
    public var folderCapacity: Int { folderColumns * folderRows }
    /// Las páginas tal como las dio el aparato: caben seguro, aunque nuestro reparto diga otra cosa.
    public var asRead: Set<[String]> = []

    public init() {}

    /// El primero que se sale de la página, o nada si caben todos. Contar casillas no basta: un widget
    /// puede no encajar en los huecos que quedan.
    public func spill(_ ids: [String], _ sizes: [(Int, Int)]) -> Int? {
        if asRead.contains(ids) { return nil }
        return zip(Layout.positions(sizes, columns: columns), sizes).enumerated()
            .first { $0.element.0.y + $0.element.1.1 > rows }?.offset
    }

    public init(_ raw: PList) {
        func value(_ key: String, _ fallback: Int) -> Int {
            let n = (raw[key] as? NSNumber)?.intValue ?? 0
            return n > 0 ? n : fallback
        }
        columns = value("homeScreenIconColumns", 4)
        rows = value("homeScreenIconRows", 6)
        dockMax = value("homeScreenIconDockMaxCount", 4)
        maxPages = value("homeScreenIconMaxPages", 15)
        folderColumns = value("homeScreenIconFolderColumns", 3)
        folderRows = value("homeScreenIconFolderRows", 3)
        folderMaxPages = value("homeScreenIconFolderMaxPages", 15)
    }
}

public struct ItemInfo: Equatable {
    public let name: String
    public let kind: Kind
    public let bundle: String?
    public let width: Int
    public let height: Int
    public let stack: Int
}

public struct Folder: Equatable {
    public let id: String
    public var key: String?
    public var name: String
    public var pages: [[String]]
}

public enum Entry: Equatable {
    case item(String)
    case folder(Folder)

    public var id: String {
        switch self {
        case .item(let key): return key
        case .folder(let folder): return folder.id
        }
    }
}

public struct Board: Equatable {
    public var dock: [Entry] = []
    public var pages: [[Entry]] = []
    public var library: [Entry] = []
    public init() {}
}

/// Lo leído de un aparato, listo para editar.
public struct Snapshot {
    public var board: Board
    public let originals: [String: PList]
    public let items: [String: ItemInfo]
}

public struct Screens {
    public var dock: [PList]
    public var pages: [[PList]]

    public init(dock: [PList], pages: [[PList]]) { self.dock = dock; self.pages = pages }

    /// iOS devuelve [dock, página 1, página 2, …]
    public init(state: [Any]) throws {
        var lists: [[PList]] = []
        for page in state {
            guard let items = page as? [PList] else { throw IconosError("Formato de pantalla desconocido.") }
            lists.append(items)
        }
        dock = lists.first ?? []
        pages = Array(lists.dropFirst())
    }

    public var state: [Any] { [dock] + pages.map { $0 as Any } }
}

public enum Layout {
    static let safari = "com.apple.mobilesafari"
    static let widgetSizes = ["small": (2, 2), "medium": (4, 2), "large": (4, 4), "extralarge": (8, 4)]

    public static func kind(_ item: PList) -> Kind {
        if item["listType"] as? String == "folder" || item["iconType"] as? String == "folder" { return .folder }
        if item["iconType"] as? String == "custom" || item["gridSize"] != nil { return .widget }
        if item["webClipURL"] != nil { return .webclip }
        if let bundle = item["bundleIdentifier"] as? String,
           let display = item["displayIdentifier"] as? String, bundle != display {
            // Un segundo icono de una app, o una web app de Safari
            return bundle == safari ? .webclip : .extra
        }
        return .app
    }

    static func identifier(_ item: PList) -> String {
        item["displayIdentifier"] as? String ?? item["bundleIdentifier"] as? String ?? ""
    }

    static func bundle(_ item: PList) -> String? {
        let kind = kind(item)
        guard kind == .app || kind == .extra else { return nil }
        return item["bundleIdentifier"] as? String ?? item["displayIdentifier"] as? String
    }

    static func folderPages(_ item: PList) -> [[PList]] { item["iconLists"] as? [[PList]] ?? [] }

    static func size(_ item: PList) -> (Int, Int) {
        guard kind(item) == .widget else { return (1, 1) }
        return widgetSizes[(item["gridSize"] as? String ?? "small").lowercased()] ?? (2, 2)
    }

    public static func shownBundles(_ screens: Screens) -> Set<String> {
        var found = Set<String>()
        func walk(_ items: [PList]) {
            for item in items {
                if kind(item) == .folder {
                    folderPages(item).forEach(walk)
                } else if let id = bundle(item) {
                    found.insert(id)
                }
            }
        }
        walk(screens.dock)
        screens.pages.forEach(walk)
        return found
    }

    // MARK: rejilla

    /// Casilla de cada elemento, en orden y rellenando huecos. Es lo que se dibuja y lo que se comprueba.
    public static func positions(_ sizes: [(Int, Int)], columns: Int) -> [(x: Int, y: Int)] {
        var taken = Set<Int>()
        var firstFree = 0
        return sizes.map { size in
            let w = min(size.0, columns), h = size.1
            var index = firstFree
            while true {
                let x = index % columns, y = index / columns
                if x + w <= columns {
                    let wanted = (0..<h).flatMap { dy in (0..<w).map { (y + dy) * columns + x + $0 } }
                    if wanted.allSatisfy({ !taken.contains($0) }) {
                        taken.formUnion(wanted)
                        while taken.contains(firstFree) { firstFree += 1 }
                        return (x, y)
                    }
                }
                index += 1
            }
        }
    }

    // MARK: del aparato al editor

    public static func snapshot(_ screens: Screens, installed: [String: AppInfo]) -> Snapshot {
        var originals: [String: PList] = [:]
        var items: [String: ItemInfo] = [:]
        var counter = 0

        func add(_ item: PList, key: String) {
            originals[key] = item
            let kind = kind(item)
            var name = item["displayName"] as? String ?? ""
            var owner = bundle(item)
            var stack = 0
            if kind == .widget {
                let elements = item["elements"] as? [PList] ?? []
                stack = elements.count
                owner = item["containerBundleIdentifier"] as? String
                    ?? elements.first?["containerBundleIdentifier"] as? String
                if name.isEmpty { name = owner.flatMap { installed[$0]?.name } ?? "Widget" }
            } else if name.isEmpty, let owner {
                name = installed[owner]?.name ?? owner
            }
            let (w, h) = size(item)
            items[key] = ItemInfo(name: name, kind: kind, bundle: owner, width: w, height: h, stack: stack)
        }

        func entry(_ item: PList) -> Entry {
            counter += 1
            let key = "i\(counter)"
            add(item, key: key)
            guard kind(item) == .folder else { return .item(key) }
            let pages = folderPages(item).map { page in
                page.map { child -> String in
                    counter += 1
                    add(child, key: "i\(counter)")
                    return "i\(counter)"
                }
            }
            return .folder(Folder(id: "f\(key)", key: key,
                                  name: item["displayName"] as? String ?? "Carpeta", pages: pages))
        }

        var board = Board()
        board.dock = screens.dock.map(entry)
        board.pages = screens.pages.map { $0.map(entry) }
        let shown = shownBundles(screens)
        let rest = installed.filter { !shown.contains($0.key) && !$0.value.hidden }
            .sorted { $0.value.name.localizedCaseInsensitiveCompare($1.value.name) == .orderedAscending }
        for (id, app) in rest {
            add(["bundleIdentifier": id, "displayIdentifier": id, "displayName": app.name], key: "lib:\(id)")
            board.library.append(.item("lib:\(id)"))
        }
        return Snapshot(board: board, originals: originals, items: items)
    }

    // MARK: del editor al aparato

    /// Reconstruye las pantallas comprobando que nada desaparezca ni se duplique.
    public static func build(_ board: Board, _ originals: [String: PList], _ metrics: Metrics) throws -> Screens {
        var used = Set<String>()

        func take(_ key: String) throws -> PList {
            guard let item = originals[key] else { throw IconosError("Elemento desconocido; recarga el aparato.") }
            guard used.insert(key).inserted else { throw IconosError("Un mismo icono aparece dos veces.") }
            return item
        }

        func plain(_ key: String) throws -> PList {
            let item = try take(key)
            if kind(item) == .folder { throw IconosError("Una carpeta no puede ir dentro de otra.") }
            return item
        }

        func folder(_ spec: Folder) throws -> PList {
            let name = spec.name.trimmingCharacters(in: .whitespaces)
            if name.isEmpty { throw IconosError("Todas las carpetas necesitan nombre.") }
            var item: PList = try spec.key.map(take) ?? [:]
            let pages = try spec.pages.filter { !$0.isEmpty }.map { try $0.map(plain) }
            if pages.isEmpty { throw IconosError("La carpeta «\(name)» está vacía.") }
            if pages.joined().contains(where: { kind($0) == .widget }) {
                throw IconosError("Los widgets no pueden ir en carpetas.")
            }
            if pages.contains(where: { $0.count > metrics.folderCapacity }) || pages.count > metrics.folderMaxPages {
                throw IconosError("La carpeta «\(name)» tiene demasiados iconos.")
            }
            item["iconType"] = nil
            item["displayName"] = name
            item["listType"] = "folder"
            item["iconLists"] = pages
            return item
        }

        func convert(_ entry: Entry) throws -> PList {
            switch entry {
            case .item(let key): return try plain(key)
            case .folder(let spec): return try folder(spec)
            }
        }

        let dock = try board.dock.map(convert)
        if dock.count > metrics.dockMax { throw IconosError("El Dock tiene demasiados iconos.") }
        if dock.contains(where: { kind($0) == .widget }) { throw IconosError("Los widgets no pueden ir en el Dock.") }

        let wanted = board.pages.filter { !$0.isEmpty }
        let pages = try wanted.map { try $0.map(convert) }
        for (index, page) in pages.enumerated() where metrics.spill(wanted[index].map(\.id), page.map(size)) != nil {
            throw IconosError("La página \(index + 1) está demasiado llena.")
        }
        if pages.count > metrics.maxPages { throw IconosError("Hay \(pages.count) páginas y el aparato admite \(metrics.maxPages). Junta algunas y vuelve a aplicar.") }

        for entry in board.library {
            guard case .item(let key) = entry else { throw IconosError("Las carpetas no van a la Biblioteca.") }
            let kind = kind(try take(key))
            if kind != .app && kind != .extra && kind != .widget {
                throw IconosError("Solo se pueden quitar apps y widgets.")
            }
        }

        let missing = originals.filter { !used.contains($0.key) && !$0.key.hasPrefix("lib:") && kind($0.value) != .folder }
        if !missing.isEmpty { throw IconosError("Faltan \(missing.count) elementos; no se escribe nada.") }
        return Screens(dock: dock, pages: pages)
    }

    /// Lo único que se manda a `setIconState`. Sin `ignored`, iOS vuelca todas las apps en pantalla.
    public static func payload(_ screens: Screens, installed: [String: AppInfo]) -> PList {
        let shown = shownBundles(screens)
        return ["buttonBar": screens.dock, "iconLists": screens.pages,
                "ignored": installed.keys.filter { !shown.contains($0) }.sorted()]
    }

    static func widgetIDs(_ screens: Screens) -> Set<String> {
        Set(screens.pages.joined().filter { kind($0) == .widget }.map(identifier))
    }

    /// Un widget que ya no está en el aparato no se puede crear desde el ordenador, ni se puede
    /// colocar una app desinstalada: se descartan (y las carpetas que se queden vacías).
    static func recoverable(_ saved: Screens, current: Screens, installed: Set<String>? = nil) -> Screens {
        let present = widgetIDs(current)
        func keep(_ item: PList) -> PList? {
            switch kind(item) {
            case .widget: return present.contains(identifier(item)) ? item : nil
            case .folder:
                let pages = folderPages(item).map { $0.compactMap(keep) }.filter { !$0.isEmpty }
                var folder = item
                folder["iconLists"] = pages
                return pages.isEmpty ? nil : folder
            default:
                if let installed, let id = bundle(item), !installed.contains(id) { return nil }
                return item
            }
        }
        return Screens(dock: saved.dock.compactMap(keep),
                       pages: saved.pages.map { $0.compactMap(keep) }.filter { !$0.isEmpty })
    }

    // MARK: comparar

    struct Canon: Equatable, CustomStringConvertible {
        let kind: Kind
        let value: String
        // Escrito a mano: la descripción automática de Swift es unas cien veces más lenta
        var description: String { kind.rawValue + "|" + value }
    }

    private static func canon(_ item: PList) -> Canon {
        let kind = kind(item)
        switch kind {
        case .folder:
            let inner = folderPages(item).map { $0.map { "\(canon($0))" }.joined(separator: ",") }
            return Canon(kind: kind, value: "\(item["displayName"] as? String ?? "")|\(inner.joined(separator: ";"))")
        case .widget:
            let elements = (item["elements"] as? [PList] ?? []).map { $0["uniqueIdentifier"] as? String ?? "" }
            return Canon(kind: kind, value: "\(identifier(item))|\(item["gridSize"] as? String ?? "")|\(elements)")
        default:
            return Canon(kind: kind, value: identifier(item))
        }
    }

    public static func fingerprint(_ screens: Screens) -> String {
        ([screens.dock] + screens.pages).map { $0.map { "\(canon($0))" }.joined(separator: ",") }
            .joined(separator: "\n")
    }

    /// Toleramos lo que iOS hace por su cuenta: mover un widget dentro de su página y mostrar un
    /// enlace web que antes no listaba.
    public static func matches(_ read: Screens, target: Screens, before: Screens) -> Bool {
        let known = Set(([target.dock] + target.pages + [before.dock] + before.pages).joined()
            .map(canon).filter { $0.kind == .webclip }.map(\.value))

        func clean(_ items: [PList]) -> [Canon] {
            items.map(canon).filter { !($0.kind == .webclip && !known.contains($0.value)) }
        }

        if clean(read.dock) != target.dock.map(canon) || read.pages.count != target.pages.count { return false }
        for (have, want) in zip(read.pages.map(clean), target.pages.map { $0.map(canon) }) {
            if have.filter({ $0.kind != .widget }) != want.filter({ $0.kind != .widget }) { return false }
            if have.map(\.value).sorted() != want.map(\.value).sorted() { return false }
        }
        return true
    }
}
