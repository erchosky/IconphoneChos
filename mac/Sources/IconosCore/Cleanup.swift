//  Iconos — Copyright © 2026. Todos los derechos reservados.
//  Revisar la pantalla: cosas que sobran y dónde poner las apps recién instaladas.

import Foundation

public enum Issue: Equatable, Identifiable {
    case lonelyFolder(id: String, name: String, app: String)
    case twinFolders(name: String, ids: [String])
    case sparsePage(index: Int, icons: Int, first: String)
    case secondIcons(ids: [String], names: [String])
    /// Solo aviso: los enlaces web no se pueden borrar desde el ordenador.
    case repeatedWeb(name: String, times: Int)

    public var id: String {
        switch self {
        case .lonelyFolder(let id, _, _): return "lonely-\(id)"
        case .twinFolders(_, let ids): return "twins-\(ids.joined(separator: "-"))"
        case .sparsePage(_, _, let first): return "sparse-\(first)"
        case .secondIcons: return "second"
        case .repeatedWeb(let name, _): return "web-\(name)"
        }
    }

    public var fixable: Bool {
        if case .repeatedWeb = self { return false }
        return true
    }
}

public extension Snapshot {
    func repeatedWebs() -> [Issue] {
        let webs = originals.values.filter { Layout.kind($0) == .webclip && $0["webClipURL"] != nil }
        return Dictionary(grouping: webs) { "\($0["webClipURL"]!)" }.values.filter { $0.count > 1 }
            .map { .repeatedWeb(name: $0[0]["displayName"] as? String ?? "Web", times: $0.count) }
            .sorted { $0.id < $1.id }
    }
}

public extension Editor {
    func issues() -> [Issue] {
        var found: [Issue] = []
        let folders = self.folders
        for folder in folders where folder.pages.joined().count == 1 {
            let app = folder.pages.joined().first.flatMap { items[$0]?.name } ?? ""
            found.append(.lonelyFolder(id: folder.id, name: folder.name, app: app))
        }
        func plain(_ name: String) -> String {
            name.trimmingCharacters(in: .whitespaces).folding(options: [.caseInsensitive, .diacriticInsensitive], locale: nil)
        }
        let twins = Dictionary(grouping: folders) { plain($0.name) }.values.filter { group in
            group.count > 1 && group.reduce(0) { $0 + $1.pages.joined().count } <= metrics.folderCapacity * metrics.folderMaxPages
        }
        found += twins.map { .twinFolders(name: $0[0].name, ids: $0.map(\.id)) }.sorted { $0.id < $1.id }

        // La primera página no cuenta: mucha gente la deja despejada a propósito
        var free = 0
        for (i, page) in board.pages.enumerated() {
            let hasWidget = page.contains { items[$0.id]?.kind == .widget }
            if i > 0, !page.isEmpty, !hasWidget, used(page) <= metrics.pageCapacity / 4, used(page) <= free {
                found.append(.sparsePage(index: i, icons: page.count, first: page[0].id))
            }
            free += max(0, metrics.pageCapacity - used(page))
        }

        let shown = (board.dock + board.pages.joined()).flatMap { entry -> [String] in
            if case .folder(let folder) = entry { return Array(folder.pages.joined()) }
            return [entry.id]
        }
        let apps = Set(shown.compactMap { items[$0]?.kind == .app ? items[$0]?.bundle : nil })
        let second = shown.filter { items[$0]?.kind == .extra && items[$0]?.bundle.map(apps.contains) == true }
        if !second.isEmpty { found.append(.secondIcons(ids: second, names: second.map { items[$0]!.name })) }
        return found
    }

    mutating func fix(_ issue: Issue) {
        switch issue {
        case .lonelyFolder(let id, _, _):
            guard let only = folder(id)?.pages.joined().first else { return }
            replaceFolder(id, with: .item(only))
        case .twinFolders(_, let ids):
            guard let first = ids.first, var kept = folder(first) else { return }
            let keys = ids.compactMap(folder).flatMap { $0.pages.joined() }
            kept.pages = stride(from: 0, to: keys.count, by: metrics.folderCapacity).map {
                Array(keys[$0..<min($0 + metrics.folderCapacity, keys.count)])
            }
            for id in ids.dropFirst() { replaceFolder(id, with: nil) }
            replaceFolder(first, with: .folder(kept))
        case .sparsePage(let index, _, _):
            guard board.pages.indices.contains(index) else { return }
            var waiting = board.pages[index]
            for i in 0..<index {
                while let next = waiting.first, used(board.pages[i]) + cells(next) <= metrics.pageCapacity {
                    board.pages[i].append(waiting.removeFirst())
                }
            }
            if waiting.isEmpty { board.pages.remove(at: index) } else { board.pages[index] = waiting }
        case .secondIcons(let ids, _):
            move(ids, to: .library)
            board.pages.removeAll { $0.isEmpty }
        case .repeatedWeb:
            break
        }
    }

    /// Lo arregla todo, volviendo a mirar después de cada cambio porque las páginas se corren.
    mutating func fixAll() {
        var tried = Set<String>()
        while let issue = issues().first(where: { $0.fixable && !tried.contains($0.id) }) {
            tried.insert(issue.id)
            fix(issue)
        }
    }

    private mutating func replaceFolder(_ id: String, with entry: Entry?) {
        func apply(_ list: inout [Entry]) {
            guard let i = list.firstIndex(where: { $0.id == id }) else { return }
            if let entry { list[i] = entry } else { list.remove(at: i) }
        }
        apply(&board.dock)
        for i in board.pages.indices { apply(&board.pages[i]) }
    }
}

// MARK: - apps nuevas

public struct Suggestion: Equatable {
    public let place: Place
    public let label: String
}

public extension Editor {
    /// Dónde encaja una app: en la carpeta de los suyos, en la página donde están o al final.
    func suggestion(for key: String, category: (ItemInfo) -> String) -> Suggestion {
        func matches(_ keys: [String], _ wanted: String) -> Int {
            keys.filter { $0 != key && items[$0].map(category) == wanted }.count
        }
        if let item = items[key], case let wanted = category(item), wanted != "Otras" {
            let full = metrics.folderCapacity * metrics.folderMaxPages
            let homes = folders.map { folder -> (Folder, Int) in
                let inside = folder.pages.joined().filter { $0 != key }
                let same = matches(Array(inside), wanted)
                return (folder, inside.count < full && (folder.name == wanted || same * 2 >= inside.count) ? same : 0)
            }
            if let best = homes.filter({ $0.1 > 0 }).max(by: { $0.1 < $1.1 }) {
                return Suggestion(place: .folder(best.0.id, max(best.0.pages.count - 1, 0)), label: "la carpeta «\(best.0.name)»")
            }
            let pages = board.pages.indices.filter { used(board.pages[$0]) < metrics.pageCapacity }
                .map { ($0, matches(board.pages[$0].map(\.id), wanted)) }
            if let best = pages.filter({ $0.1 > 1 }).max(by: { $0.1 < $1.1 }) {
                return Suggestion(place: .page(best.0), label: "la página \(best.0 + 1)")
            }
        }
        // Si no hay un sitio mejor, se queda donde iOS la puso
        switch place(of: key) {
        case .page(let i): return Suggestion(place: .page(i), label: "la página \(i + 1)")
        case .dock: return Suggestion(place: .dock, label: "el Dock")
        case .folder(let id, let i):
            return Suggestion(place: .folder(id, i), label: "la carpeta «\(folder(id)?.name ?? "")»")
        default: break
        }
        if let last = board.pages.indices.last, used(board.pages[last]) < metrics.pageCapacity {
            return Suggestion(place: .page(last), label: "la página \(last + 1)")
        }
        return Suggestion(place: .page(board.pages.count), label: "una página nueva")
    }
}

/// Las apps que ya se han visto en un aparato. Las demás son nuevas.
public struct KnownApps {
    private let file: URL

    public init(root: URL, serial: String) {
        let safe = String(serial.map { $0.isASCII && ($0.isLetter || $0.isNumber) || $0 == "-" ? $0 : "_" })
        file = root.appendingPathComponent("known").appendingPathComponent(safe + ".plist")
    }

    public func read() -> Set<String>? {
        guard let data = try? Data(contentsOf: file), let list = try? Plist.decode(data) as? [String] else { return nil }
        return Set(list)
    }

    public func write(_ apps: Set<String>) throws {
        try FileManager.default.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
        try PropertyListSerialization.data(fromPropertyList: apps.sorted(), format: .binary, options: 0)
            .write(to: file, options: .atomic)
    }
}
