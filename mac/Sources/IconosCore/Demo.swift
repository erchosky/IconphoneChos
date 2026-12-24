//  Iconos — Copyright © 2026. Todos los derechos reservados.
//  Aparatos de mentira para probar sin conectar nada.

import Foundation

public final class DemoDevice: Device {
    public let serial: String
    private let name: String
    private let size: Metrics
    private var state: [Any]
    private var removed = Set<String>()
    private let extra: [String]

    static let names = """
    Ajustes Safari Mensajes Teléfono Fotos Cámara Mapas Reloj Calendario Notas Correo Música Podcasts Tiempo \
    Cartera Salud Libros Archivos Traductor Brújula Calculadora Bolsa Recordatorios Freeform Banco Compras \
    Recetas Series Cine Radio Viajes Trenes Vuelos Hotel Pizza Súper Gimnasio Correr Meditar Idiomas Ajedrez \
    Sudoku Carreras Fútbol Granja Puzzle Chat Vídeos Directos Diseño Editor Escáner
    """.split(separator: " ").map(String.init)

    static func app(_ name: String) -> PList {
        let id = "demo." + name.lowercased()
        return ["bundleIdentifier": id, "displayIdentifier": id, "displayName": name]
    }

    public init(serial: String, name: String, columns: Int, rows: Int, dock: Int, extra count: Int = 0) {
        extra = (0..<count).map { "App \($0 + 1)" }
        self.serial = serial
        self.name = name
        var metrics = Metrics()
        (metrics.columns, metrics.rows, metrics.dockMax) = (columns, rows, dock)
        if count > 0 { metrics.maxPages = 30 }
        size = metrics
        let apps = Self.names.map(Self.app)
        let widget: PList = ["displayIdentifier": "w-1", "iconType": "custom", "gridSize": "medium",
                             "displayName": "Tiempo"]
        let folder: PList = ["displayName": "Juegos", "listType": "folder", "iconLists": [Array(apps[41..<45])]]
        let first = columns * rows - 8
        // Una página casi vacía con una carpeta de una sola app, para probar «Revisar»
        let lonely: PList = ["displayName": "Cosas", "listType": "folder", "iconLists": [[apps[45]]]]
        state = [Array(apps[0..<dock]), [widget] + Array(apps[dock..<dock + first]),
                 [folder] + Array(apps[(dock + first)..<41]), [lonely, apps[46]]]
        let more = extra.map(Self.app), size = columns * rows
        state += stride(from: 0, to: more.count, by: size).map { Array(more[$0..<min($0 + size, more.count)]) }
    }

    /// `big`: con tantas apps como un móvil muy lleno, para medir la fluidez.
    public static func all(big: Bool = false) -> [Device] {
        [DemoDevice(serial: "demo-iphone", name: "iPhone de prueba", columns: 4, rows: 6, dock: 4, extra: big ? 330 : 0),
         DemoDevice(serial: "demo-ipad", name: "iPad de prueba", columns: 6, rows: 5, dock: 10)]
    }

    public func info() -> DeviceInfo { DeviceInfo(name: name, model: "demo", system: "demo", wifi: true) }
    public func readState() -> [Any] { state }
    public func metrics() -> Metrics { size }
    public func installedApps() -> [String: AppInfo] {
        Dictionary(uniqueKeysWithValues: (Self.names + extra).map { ("demo." + $0.lowercased(), AppInfo(name: $0)) })
            .filter { !removed.contains($0.key) }
    }
    public func sizes() -> [String: AppSize] {
        var found: [String: AppSize] = [:]
        for (i, name) in Self.names.enumerated() where !removed.contains("demo." + name.lowercased()) {
            found["demo." + name.lowercased()] = AppSize(name: name, app: Int64(40 + (i * 137) % 900) * 1_000_000,
                                                        data: Int64((i * i * 53) % 2400) * 1_000_000)
        }
        return found
    }
    public func uninstall(_ bundle: String) throws {
        removed.insert(bundle)
        let screens = try Screens(state: state)
        state = Layout.recoverable(screens, current: screens, installed: Set(installedApps().keys)).state
    }
    public func icon(_ bundle: String) -> Data? { nil }
    public func genres() -> [String: Int] {
        let groups: [Int: String] = [
            6002: "Ajustes Safari Reloj Tiempo Traductor Brújula Calculadora Escáner", 6005: "Mensajes Teléfono Correo Chat",
            6007: "Calendario Notas Archivos Recordatorios Freeform", 6008: "Fotos Cámara Editor", 6010: "Mapas",
            6011: "Música Radio", 6016: "Podcasts Series Cine Vídeos Directos", 6015: "Cartera Bolsa Banco",
            6013: "Salud Gimnasio Correr Meditar", 6018: "Libros", 6024: "Compras Súper", 6023: "Recetas Pizza",
            6003: "Viajes Trenes Vuelos Hotel", 6017: "Idiomas", 6014: "Ajedrez Sudoku Carreras Fútbol Granja Puzzle", 6027: "Diseño",
        ]
        var found: [String: Int] = [:]
        for (id, apps) in groups { for app in apps.split(separator: " ") { found["demo." + app.lowercased()] = id } }
        return found
    }
    public func write(_ payload: PList) throws {
        let dock = payload["buttonBar"] as? [PList] ?? []
        let pages = payload["iconLists"] as? [[PList]] ?? []
        state = Screens(dock: dock, pages: pages).state
    }
    public func enableWiFi() {}
    public func reset() {}
}
