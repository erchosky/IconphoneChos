//  Iconos — Copyright © 2026. Todos los derechos reservados.
//  Dónde va cada cosa. Las columnas y filas las dice el aparato; aquí solo se reparten.

import CoreGraphics
import IconosCore

/// Medidas de un icono a una escala dada.
struct Unit: Equatable {
    let scale: CGFloat
    var icon: CGFloat { 60 * scale }
    var cell: CGSize { CGSize(width: 78 * scale, height: 92 * scale) }
    var top: CGFloat { 7 * scale }
    var side: CGFloat { (cell.width - icon) / 2 }
    var label: CGFloat { max(9, min(12.5, 12 * scale)) }
}

struct Spot: Identifiable, Equatable {
    let entry: Entry
    let place: Place
    var rect: CGRect
    var id: String { entry.id }
}

/// Reparte iconos y widgets en una rejilla llenando huecos, como iOS.
func pack(_ entries: [Entry], place: Place, columns: Int, editor: Editor, unit: Unit, origin: CGPoint) -> [Spot] {
    var taken = Set<Int>()
    var firstFree = 0
    return entries.map { entry in
        var w = 1, h = 1
        if case .item(let key) = entry, let item = editor.items[key] { (w, h) = (min(item.width, columns), item.height) }
        var index = firstFree
        while true {
            let x = index % columns, y = index / columns
            if x + w <= columns {
                let wanted = (0..<h).flatMap { dy in (0..<w).map { (y + dy) * columns + x + $0 } }
                if wanted.allSatisfy({ !taken.contains($0) }) {
                    taken.formUnion(wanted)
                    while taken.contains(firstFree) { firstFree += 1 }
                    let rect = CGRect(x: origin.x + CGFloat(x) * unit.cell.width, y: origin.y + CGFloat(y) * unit.cell.height,
                                      width: CGFloat(w) * unit.cell.width, height: CGFloat(h) * unit.cell.height)
                    return Spot(entry: entry, place: place, rect: rect)
                }
            }
            index += 1
        }
    }
}

struct BoardMap {
    var unit = Unit(scale: 1)
    var pages: [CGRect] = []
    var newPage = CGRect.zero
    var spots: [Spot] = []
    var height: CGFloat = 0
    var corner: CGFloat { 38 * unit.scale }
    static let caption: CGFloat = 34

    init() {}

    /// Por defecto una página entera cabe en la ventana; el zoom multiplica a partir de ahí.
    init(editor: Editor, area: CGSize, bottom: CGFloat, zoom: Double) {
        let columns = CGFloat(editor.metrics.columns), rows = CGFloat(editor.metrics.rows)
        let pad = CGSize(width: 13, height: 20)
        let natural = CGSize(width: columns * 78 + pad.width * 2, height: rows * 92 + pad.height * 2)
        let fit = min((area.height - bottom - Self.caption - 24) / natural.height, (area.width - 48) / natural.width)
        let scale = min(max(min(max(fit, 0.6), 1.1) * zoom, 0.35), 1.8)
        unit = Unit(scale: scale)
        let page = CGSize(width: natural.width * scale, height: natural.height * scale)
        let gap: CGFloat = 26
        let count = editor.board.pages.count + 1
        let perRow = min(count, max(1, Int((area.width - 40 + gap) / (page.width + gap))))
        let left = (area.width - CGFloat(perRow) * (page.width + gap) + gap) / 2
        func frame(_ i: Int) -> CGRect {
            CGRect(x: left + CGFloat(i % perRow) * (page.width + gap),
                   y: 8 + Self.caption + CGFloat(i / perRow) * (page.height + Self.caption + 18),
                   width: page.width, height: page.height)
        }
        pages = editor.board.pages.indices.map(frame)
        newPage = frame(count - 1)
        height = newPage.maxY + bottom
        spots = editor.board.pages.enumerated().flatMap { i, entries in
            pack(entries, place: .page(i), columns: editor.metrics.columns, editor: editor, unit: unit,
                 origin: CGPoint(x: pages[i].minX + pad.width * scale, y: pages[i].minY + pad.height * scale))
        }
    }
}

struct DockMap {
    var unit = Unit(scale: 0.86)
    var frame = CGRect.zero
    var spots: [Spot] = []

    init() {}

    init(editor: Editor, area: CGSize) {
        let count = CGFloat(max(editor.board.dock.count, 2))
        unit = Unit(scale: min(0.9, (area.width - 60) / (count * 78 + 20)))
        let width = count * unit.cell.width + 20 * unit.scale, height = unit.icon + 26 * unit.scale
        frame = CGRect(x: (area.width - width) / 2, y: area.height - height - 14, width: width, height: height)
        let used = CGFloat(editor.board.dock.count) * unit.cell.width
        spots = editor.board.dock.enumerated().map { i, entry in
            Spot(entry: entry, place: .dock,
                 rect: CGRect(x: frame.midX - used / 2 + CGFloat(i) * unit.cell.width,
                              y: frame.minY + 13 * unit.scale - unit.top, width: unit.cell.width, height: unit.icon + unit.top * 2))
        }
    }
}

struct FolderMap {
    var unit = Unit(scale: 1)
    var panels: [CGRect] = []
    var spots: [Spot] = []
    var bounds: CGRect { panels.dropFirst().reduce(panels.first ?? .zero) { $0.union($1) } }

    init(editor: Editor, folder: Folder, area: CGSize) {
        let columns = CGFloat(editor.metrics.folderColumns), rows = CGFloat(editor.metrics.folderRows)
        let count = max(folder.pages.count, 1), pad: CGFloat = 20, gap: CGFloat = 18
        var scale: CGFloat = 1.15
        // Se encoge hasta que caben todas las páginas de la carpeta
        while true {
            let size = CGSize(width: columns * 78 * scale + pad * 2, height: rows * 92 * scale + pad * 2)
            let perRow = min(count, max(1, Int((area.width * 0.9 + gap) / (size.width + gap))))
            let lines = (count + perRow - 1) / perRow
            let total = CGSize(width: CGFloat(perRow) * (size.width + gap) - gap, height: CGFloat(lines) * (size.height + gap) - gap)
            if total.height <= area.height - 210 || scale < 0.4 {
                let origin = CGPoint(x: (area.width - total.width) / 2, y: max(90, (area.height - total.height) / 2))
                panels = (0..<count).map {
                    CGRect(x: origin.x + CGFloat($0 % perRow) * (size.width + gap),
                           y: origin.y + CGFloat($0 / perRow) * (size.height + gap), width: size.width, height: size.height)
                }
                break
            }
            scale -= 0.05
        }
        unit = Unit(scale: scale)
        spots = folder.pages.enumerated().flatMap { i, keys in
            pack(keys.map { .item($0) }, place: .folder(folder.id, i), columns: editor.metrics.folderColumns, editor: editor,
                 unit: unit, origin: CGPoint(x: panels[i].minX + pad, y: panels[i].minY + pad))
        }
    }
}

struct LibraryMap {
    static let width: CGFloat = 316
    static let unit = Unit(scale: 0.88)
    static let columns = 4
    static let header: CGFloat = 112
    var spots: [Spot] = []
    var height: CGFloat = 0

    init() {}

    init(editor: Editor, search: String) {
        let entries = editor.board.library.filter { entry in
            search.isEmpty || (editor.items[entry.id]?.name.localizedStandardContains(search) ?? false)
        }
        spots = pack(entries, place: .library, columns: Self.columns, editor: editor, unit: Self.unit,
                     origin: CGPoint(x: (Self.width - CGFloat(Self.columns) * Self.unit.cell.width) / 2, y: 4))
        height = (spots.map(\.rect.maxY).max() ?? 0) + 16
    }
}
