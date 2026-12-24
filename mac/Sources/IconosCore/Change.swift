//  IconphoneChos — Copyright © 2026. Todos los derechos reservados.
//  Resumen de lo que va a cambiar. Es la misma cuenta que `changes` en iconos/web/model.js.

import Foundation

public struct Change: Equatable {
    public enum Kind { case moved, created, renamed, removed, added, hidden, widgets }
    public let kind: Kind
    public let count: Int

    public static func between(_ old: Board, _ new: Board, isWidget: (String) -> Bool) -> [Change] {
        /// Los iconos de cada sitio, en orden
        func places(_ board: Board) -> [String: [String]] {
            var found = ["dock": board.dock.map(\.id), "library": board.library.map(\.id)]
            for (i, page) in board.pages.enumerated() { found["p\(i)"] = page.map(\.id) }
            for case .folder(let folder) in board.dock + board.pages.joined() { found[folder.id] = Array(folder.pages.joined()) }
            return found
        }
        /// Cuántos hay que mover para pasar de un orden al otro: todos menos la serie más larga que ya está en orden.
        /// Así no cuentan los que solo se corren para llenar un hueco.
        func reordered(_ old: [String], _ new: [String]) -> Int {
            let position = Dictionary(uniqueKeysWithValues: old.enumerated().map { ($1, $0) })
            let sequence = new.compactMap { position[$0] }
            var tails: [Int] = []
            for value in sequence {
                if let i = tails.firstIndex(where: { $0 >= value }) { tails[i] = value } else { tails.append(value) }
            }
            return sequence.count - tails.count
        }
        func folders(_ board: Board) -> [String: String] {
            Dictionary(uniqueKeysWithValues: (board.dock + board.pages.joined()).compactMap {
                if case .folder(let folder) = $0 { return (folder.id, folder.name) }
                return nil
            })
        }
        let oldPlaces = places(old), newPlaces = places(new)
        func home(_ places: [String: [String]]) -> [String: String] {
            Dictionary(uniqueKeysWithValues: places.flatMap { place, ids in ids.map { ($0, place) } })
        }
        let before = home(oldPlaces), after = home(newPlaces)
        let foldersBefore = folders(old), foldersAfter = folders(new)
        var moved = 0, hidden = 0, added = 0, widgets = 0
        for (id, place) in after where place != before[id] {
            if foldersAfter[id] != nil && foldersBefore[id] == nil { continue }
            if place == "library" { if isWidget(id) { widgets += 1 } else { hidden += 1 } } else if before[id] == "library" { added += 1 } else { moved += 1 }
        }
        for (place, ids) in newPlaces where place != "library" { moved += reordered(oldPlaces[place] ?? [], ids) }
        let created = foldersAfter.keys.filter { foldersBefore[$0] == nil }.count
        let removed = foldersBefore.keys.filter { foldersAfter[$0] == nil }.count
        let renamed = foldersAfter.filter { foldersBefore[$0.key] != nil && foldersBefore[$0.key] != $0.value }.count
        let all: [(Kind, Int)] = [(.moved, moved), (.created, created), (.renamed, renamed), (.removed, removed),
                                  (.added, added), (.hidden, hidden), (.widgets, widgets)]
        return all.filter { $0.1 > 0 }.map { Change(kind: $0.0, count: $0.1) }
    }
}
