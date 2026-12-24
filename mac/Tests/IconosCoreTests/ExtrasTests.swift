//  Iconos — Copyright © 2026. Todos los derechos reservados.

import XCTest
@testable import IconosCore

private func app(_ id: String) -> PList { ["bundleIdentifier": id, "displayIdentifier": id, "displayName": id] }
private func widget(_ id: String) -> PList { ["displayIdentifier": id, "iconType": "custom", "gridSize": "medium"] }
private func folder(_ name: String, _ ids: [String]) -> PList { ["displayName": name, "listType": "folder", "iconLists": [ids.map(app)]] }

final class ExtrasTests: XCTestCase {
    private func load(_ screens: Screens, extra: [String] = [], metrics: Metrics = Metrics()) -> (Snapshot, Editor) {
        let ids = Layout.shownBundles(screens).union(extra)
        let snapshot = Layout.snapshot(screens, installed: Dictionary(uniqueKeysWithValues: ids.map { ($0, AppInfo(name: $0)) }))
        return (snapshot, Editor(board: snapshot.board, items: snapshot.items, metrics: metrics))
    }

    private func names(_ page: [Entry], _ editor: Editor) -> [String] {
        page.map { entry in
            if case .folder(let folder) = entry { return folder.name }
            return editor.items[entry.id]!.name
        }
    }

    private func temp() -> URL { FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString) }

    // MARK: otro aparato

    func testLayoutFromABiggerDeviceFitsASmallerOne() throws {
        var big = Metrics()
        (big.columns, big.rows, big.dockMax, big.folderColumns, big.folderRows) = (6, 5, 10, 4, 4)
        let many = (0..<28).map { "a\($0)" }, inside = (0..<12).map { "f\($0)" }
        let (ipad, source) = load(Screens(dock: ["d0", "d1", "d2", "d3", "d4", "d5"].map(app),
                                          pages: [[widget("del-ipad")] + [folder("Juegos", inside)] + many.prefix(20).map(app),
                                                  many.suffix(8).map(app) + [app("solo-ipad")]]), metrics: big)
        let saved = try ipad.saving(source.board, name: "iPad", metrics: big)
        let (phone, _) = load(Screens(dock: [app("d5")], pages: [[widget("del-movil")] + (many + inside + ["d0", "d1", "d2", "d3", "d4"]).map(app).prefix(16),
                                                               (many + inside + ["d0", "d1", "d2", "d3", "d4"]).dropFirst(16).map(app)]))
        let (board, notes) = try phone.adopting(saved, metrics: Metrics())
        let result = Editor(board: board, items: phone.items, metrics: Metrics())
        XCTAssertEqual(names(board.dock, result), ["d0", "d1", "d2", "d3"])
        XCTAssertEqual(Array(names(board.pages[0], result).prefix(4)), ["Widget", "d4", "d5", "Juegos"], "lo que no cabe en el Dock va delante")
        XCTAssertEqual(result.folders[0].pages.map(\.count), [9, 3])
        XCTAssertTrue(board.pages.allSatisfy { result.used($0) <= 24 })
        XCTAssertEqual(notes, Adoption(missing: 1, widgets: 1, extra: 0))
        XCTAssertEqual(saved.absent(from: phone), ["solo-ipad"])
    }

    func testSecondIconsPreferTheSameOne() throws {
        func second(_ id: String) -> PList { ["bundleIdentifier": "a", "displayIdentifier": id, "displayName": "a"] }
        let screens = Screens(dock: [], pages: [[app("a"), second("UUID-1"), app("b"), second("UUID-2")]])
        let (snapshot, editor) = load(screens)
        let saved = try snapshot.saving(editor.board, name: "Igual", metrics: Metrics())
        let (board, _) = try snapshot.adopting(saved, metrics: Metrics())
        XCTAssertEqual(Layout.fingerprint(try Layout.build(board, snapshot.originals, Metrics())), Layout.fingerprint(screens))
    }

    func testSavedFromOtherDevicesAreListedAndKeepTheirName() throws {
        let root = temp()
        defer { try? FileManager.default.removeItem(at: root) }
        let (snapshot, editor) = load(Screens(dock: [], pages: [[app("a")]]))
        try LayoutShelf(root: root, serial: "viejo").save(snapshot.saving(editor.board, name: "Mío", device: "iPhone viejo", metrics: Metrics()))
        XCTAssertEqual(LayoutShelf.elsewhere(root: root, serial: "nuevo").map(\.device), ["iPhone viejo"])
        XCTAssertTrue(LayoutShelf.elsewhere(root: root, serial: "viejo").isEmpty)
    }

    // MARK: resumen de cambios

    func testSummaryIgnoresIconsThatOnlyShift() throws {
        let (_, before) = load(Screens(dock: [], pages: [[widget("W")] + ["a", "b", "c", "e"].map(app), [app("f")]]), extra: ["l"])
        func key(_ name: String) -> String { before.items.first { $0.value.name == name }!.key }
        func changes(_ after: Editor) -> [Change] { Change.between(before.board, after.board) { before.items[$0]?.kind == .widget } }
        var after = before
        after.move([key("Widget")], to: .library)
        XCTAssertEqual(changes(after), [Change(kind: .widgets, count: 1)])
        after.move([key("e")], to: .page(0), before: key("a"))
        after.move([key("l")], to: .page(1))
        _ = try after.makeFolder([key("b"), key("c")])
        XCTAssertEqual(changes(after), [Change(kind: .moved, count: 3), Change(kind: .created, count: 1),
                                        Change(kind: .added, count: 1), Change(kind: .widgets, count: 1)])
    }

    // MARK: plantillas

    func testTemplatesCarryOnlyAppsAndFolders() throws {
        let web: PList = ["displayIdentifier": "C", "displayName": "privada", "webClipURL": "https://x/?clave=secreta"]
        let screens = Screens(dock: [app("d")], pages: [[widget("W"), web, folder("Juegos", ["g"]), app("a")]])
        let data = try LayoutTemplate.encode(screens, name: "Para compartir")
        XCTAssertFalse(String(decoding: data, as: UTF8.self).contains("secreta"))
        let template = try LayoutTemplate.decode(data)
        XCTAssertEqual(template.name, "Para compartir")
        XCTAssertEqual(template.screens.pages[0].map(Layout.kind), [.folder, .app])
        for bad in [Data("no".utf8), try PropertyListSerialization.data(fromPropertyList: ["format": "iconos-plantilla", "version": 1,
                    "dock": [["folder": "x", "pages": [[["folder": "y", "pages": [[PList]]()]]]]], "pages": [[PList]]()] as PList, format: .xml, options: 0)] {
            XCTAssertThrowsError(try LayoutTemplate.decode(bad))
        }
    }

    // MARK: revisar

    func testFindsAndFixesClutter() throws {
        let second: PList = ["bundleIdentifier": "a", "displayIdentifier": "UUID-2", "displayName": "a"]
        var (snapshot, editor) = load(Screens(dock: [], pages: [[app("a"), folder("Sola", ["s"]), folder("Juegos", ["g1", "g2"])],
                                                               [folder("juegos", ["g3", "g4"]), second], [app("z")]]))
        XCTAssertEqual(Set(editor.issues().map { $0.id.prefix { $0 != "-" } }), ["lonely", "twins", "second", "sparse"])
        editor.fixAll()
        XCTAssertTrue(editor.issues().isEmpty, "\(editor.issues())")
        XCTAssertEqual(editor.board.pages.count, 1)
        XCTAssertEqual(names(editor.board.pages[0], editor).sorted(), ["Juegos", "a", "s", "z"])
        XCTAssertEqual(editor.folders[0].pages.joined().count, 4)
        XCTAssertNoThrow(try Layout.build(editor.board, snapshot.originals, Metrics()))
    }

    func testNewAppsGoWhereTheirKindIs() throws {
        let (_, editor) = load(Screens(dock: [], pages: [[folder("Ocio", ["o1", "o2"]), app("m1"), app("m2")], [app("nueva-o"), app("nueva-m"), app("rara")]]))
        let kinds = ["o1": "Ocio", "o2": "Ocio", "nueva-o": "Ocio", "m1": "Música", "m2": "Música", "nueva-m": "Música"]
        func suggest(_ name: String) -> String {
            let key = editor.items.first { $0.value.name == name }!.key
            return editor.suggestion(for: key) { kinds[$0.name] ?? "Otras" }.label
        }
        XCTAssertEqual([suggest("nueva-o"), suggest("nueva-m"), suggest("rara")], ["la carpeta «Ocio»", "la página 1", "la página 2"])
    }

    func testKnownAppsAreRemembered() throws {
        let root = temp()
        defer { try? FileManager.default.removeItem(at: root) }
        let known = KnownApps(root: root, serial: "x/y")
        XCTAssertNil(known.read())
        try known.write(["a", "b"])
        XCTAssertEqual(known.read(), ["a", "b"])
    }

    // MARK: desinstalar

    func testUninstallingOnDemoDevice() throws {
        let root = temp()
        defer { try? FileManager.default.removeItem(at: root) }
        let service = Service(folder: root, pause: 0)
        let device = DemoDevice.all()[0]
        let loaded = try service.load(device)
        XCTAssertTrue(try service.apply(loaded.snapshot.board, loaded: loaded, to: device).ok)
        XCTAssertTrue(try service.uninstall("demo.safari", on: device).ok)
        XCTAssertNil(try device.installedApps()["demo.safari"])
        XCTAssertThrowsError(try service.uninstall("demo.safari", on: device))
        // Restaurar una copia anterior funciona aunque la app ya no esté
        let restored = try service.restore(service.backups(device.serial).last!, on: device)
        XCTAssertTrue(restored.ok, restored.message)
        XCTAssertFalse(Layout.shownBundles(try Screens(state: device.readState())).contains("demo.safari"))
    }
}
