//  Iconos — Copyright © 2026. Todos los derechos reservados.
//  Ordenar solo: por nombre, por categoría de la App Store o por color del icono.

import CoreGraphics
import Foundation

public enum SortKey: CaseIterable { case name, category, color }

public enum Category {
    /// Los números son los géneros de la App Store; el nombre es corto para que quepa bajo una carpeta.
    static let names: [Int: String] = [
        6000: "Empresa", 6001: "Tiempo", 6002: "Utilidades", 6003: "Viajes", 6004: "Deportes", 6005: "Redes",
        6006: "Referencia", 6007: "Productividad", 6008: "Foto y vídeo", 6009: "Noticias", 6010: "Navegación",
        6011: "Música", 6012: "Estilo de vida", 6013: "Salud", 6014: "Juegos", 6015: "Finanzas", 6016: "Ocio",
        6017: "Educación", 6018: "Libros", 6020: "Medicina", 6021: "Revistas", 6023: "Comida", 6024: "Compras",
        6026: "Desarrollo", 6027: "Diseño",
    ]
    /// Las apps que vienen con iOS no traen categoría.
    static let apple: [String: Int] = {
        let groups: [Int: String] = [
            6005: "mobilephone MobileSMS facetime mobilemail MobileAddressBook",
            6007: "mobilenotes reminders mobilecal DocumentsApp freeform journal",
            6008: "camera mobileslideshow", 6010: "Maps findmy", 6011: "Music", 6012: "Home",
            6013: "Health Fitness", 6014: "games", 6015: "stocks Passbook", 6016: "tv podcasts",
            6018: "iBooks", 6009: "news", 6024: "store.Jolly",
        ]
        var found: [String: Int] = [:]
        for (id, apps) in groups { for app in apps.split(separator: " ") { found["com.apple.\(app)"] = id } }
        return found
    }()

    public static func name(of item: ItemInfo, genres: [String: Int]) -> String {
        if item.kind == .webclip { return "Webs" }
        guard let bundle = item.bundle else { return "Otras" }
        if let id = genres[bundle] ?? apple[bundle] { return names[id] ?? "Otras" }
        return bundle.hasPrefix("com.apple.") ? "Utilidades" : "Otras"
    }
}

/// El color que más se ve en un icono. Los que casi no tienen color van aparte, de claro a oscuro.
public struct IconColor: Equatable {
    public let hue: Double?  // 0..<1; nada si es blanco, gris o negro
    public let brightness: Double

    public init(hue: Double?, brightness: Double) { (self.hue, self.brightness) = (hue, brightness) }

    public init?(_ image: CGImage) {
        let side = 24
        guard let context = CGContext(data: nil, width: side, height: side, bitsPerComponent: 8, bytesPerRow: side * 4,
                                      space: CGColorSpace(name: CGColorSpace.sRGB)!,
                                      bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return nil }
        context.interpolationQuality = .medium
        context.draw(image, in: CGRect(x: 0, y: 0, width: side, height: side))
        guard let p = context.data?.bindMemory(to: UInt8.self, capacity: side * side * 4) else { return nil }
        let bins = 24
        var weight = [Double](repeating: 0, count: bins), light = 0.0, opaque = 0.0
        for i in 0..<side * side where p[i * 4 + 3] > 127 {
            let r = Double(p[i * 4]) / 255, g = Double(p[i * 4 + 1]) / 255, b = Double(p[i * 4 + 2]) / 255
            let high = max(r, g, b), chroma = high - min(r, g, b)
            opaque += 1
            light += high
            if chroma < 0.12 { continue }
            var hue = high == r ? (g - b) / chroma : high == g ? 2 + (b - r) / chroma : 4 + (r - g) / chroma
            if hue < 0 { hue += 6 }
            weight[Int(hue / 6 * Double(bins)) % bins] += chroma
        }
        if opaque == 0 { return nil }
        brightness = light / opaque
        // Sumar los vecinos evita que un color repartido entre dos cajas pierda contra otro menor
        let smooth = (0..<bins).map { weight[$0] * 2 + weight[($0 + 1) % bins] + weight[($0 + bins - 1) % bins] }
        let top = smooth.indices.max { smooth[$0] < smooth[$1] }!
        if weight.reduce(0, +) / opaque < 0.08 { hue = nil; return }
        let near = [(-1.0, weight[(top + bins - 1) % bins]), (0, weight[top]), (1, weight[(top + 1) % bins])]
        let shift = near.reduce(0) { $0 + $1.0 * $1.1 } / max(near.reduce(0) { $0 + $1.1 }, 0.0001)
        hue = ((Double(top) + 0.5 + shift) / Double(bins) + 1).truncatingRemainder(dividingBy: 1)
    }

    /// Orden de arcoíris empezando en rojo (los rojos quedan a los dos lados del cero).
    var order: (Int, Double) {
        if let hue { return (0, (hue + 0.04).truncatingRemainder(dividingBy: 1)) }
        return (1, 1 - brightness)
    }
}

public extension Editor {
    /// Ordena de seguido el contenido de esas páginas. Los widgets se quedan en su página, arriba, y el
    /// Dock no se toca. Las carpetas que ya había se conservan y van primero (por nombre, mezcladas).
    /// - Parameter grouping: con `.category`, mete cada categoría en una carpeta.
    mutating func arrange(_ pages: [Int], by key: SortKey, grouping: Bool = false,
                          category: (ItemInfo) -> String, color: (ItemInfo) -> IconColor?) throws {
        let pages = pages.filter(board.pages.indices.contains)
        guard let last = pages.last else { return }
        func info(_ entry: Entry) -> ItemInfo? {
            if case .item(let id) = entry { return items[id] }
            return nil
        }
        func name(_ entry: Entry) -> String {
            if case .folder(let folder) = entry { return folder.name }
            return info(entry)?.name ?? ""
        }
        func byName(_ a: Entry, _ b: Entry) -> Bool { name(a).localizedStandardCompare(name(b)) == .orderedAscending }

        let all = pages.flatMap { board.pages[$0] }.filter { info($0)?.kind != .widget }
        var flow: [Entry]
        if key == .name {
            flow = all.sorted(by: byName)
        } else {
            var folders = all.filter { info($0) == nil }
            var loose = all.filter { info($0) != nil }.sorted(by: byName)
            if key == .color {
                let order = Dictionary(uniqueKeysWithValues: loose.map { ($0.id, color(info($0)!)?.order ?? (2, 0)) })
                loose = loose.enumerated().sorted { a, b in
                    let x = order[a.element.id]!, y = order[b.element.id]!
                    return x == y ? a.offset < b.offset : x < y
                }.map(\.element)
            } else {
                var groups = Dictionary(grouping: loose) { category(info($0)!) }
                if grouping {
                    // Una carpeta para una sola app estorba más que ayuda
                    for (title, apps) in groups where apps.count == 1 && title != "Otras" && !folders.contains(where: { name($0) == title }) {
                        groups[title] = nil
                        groups["Otras", default: []] += apps
                    }
                    for (title, apps) in groups {
                        let ids = apps.sorted(by: byName).map(\.id)
                        if let i = folders.firstIndex(where: { name($0) == title }), case .folder(var folder) = folders[i] {
                            folder.pages = chunks(folder.pages.joined() + ids)
                            folders[i] = .folder(folder)
                        } else {
                            folders.append(.folder(Folder(id: "new-\(UUID().uuidString)", key: nil, name: title, pages: chunks(ids))))
                        }
                    }
                    loose = []
                } else {
                    loose = groups.keys.sorted { $0.localizedStandardCompare($1) == .orderedAscending }.flatMap { groups[$0]! }
                }
            }
            flow = folders.sorted(by: byName) + loose
        }

        // Repartir: cada página conserva sus widgets y se llena con lo siguiente
        var result = board.pages
        var rest = flow[...]
        for i in pages {
            let widgets = result[i].filter { info($0)?.kind == .widget }
            let room = max(0, metrics.pageCapacity - used(widgets))
            result[i] = widgets + rest.prefix(room)
            rest = rest.dropFirst(room)
        }
        var extra: [[Entry]] = []
        while !rest.isEmpty {
            extra.append(Array(rest.prefix(metrics.pageCapacity)))
            rest = rest.dropFirst(metrics.pageCapacity)
        }
        result.insert(contentsOf: extra, at: last + 1)
        result = result.enumerated().filter { !$0.element.isEmpty || !pages.contains($0.offset) }.map(\.element)
        if result.count > metrics.maxPages { throw IconosError("Así harían falta más páginas de las que admite el aparato.") }
        board.pages = result
        overflow(from: 0)  // los widgets suben arriba: por si así no encajan
    }

    private func chunks<S: Sequence>(_ ids: S) -> [[String]] where S.Element == String {
        let ids = Array(ids), size = metrics.folderCapacity
        return stride(from: 0, to: ids.count, by: size).map { Array(ids[$0..<min($0 + size, ids.count)]) }
    }
}
