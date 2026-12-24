//  Iconos — Copyright © 2026. Todos los derechos reservados.

import XCTest
@testable import IconosCore

private func app(_ id: String, _ display: String? = nil) -> PList {
    ["bundleIdentifier": id, "displayIdentifier": display ?? id, "displayName": id]
}

private let screens = Screens(dock: [app("a.phone")], pages: [[
    app("a.mail"),
    app("a.mail", "UUID-2"),
    ["displayIdentifier": "W", "iconType": "custom", "gridSize": "medium"],
    ["displayIdentifier": "C", "displayName": "web", "webClipURL": "https://x"],
    ["displayName": "Juegos", "listType": "folder", "iconLists": [[app("a.game")]], "campoNuevo": 1],
]])
private let installed = Dictionary(uniqueKeysWithValues: ["a.phone", "a.mail", "a.game", "a.lib"]
    .map { ($0, AppInfo(name: $0)) })

final class CoreTests: XCTestCase {
    private func editor() -> (Editor, Snapshot) {
        let snapshot = Layout.snapshot(screens, installed: installed)
        return (Editor(board: snapshot.board, items: snapshot.items, metrics: Metrics()), snapshot)
    }

    func testRoundTripKeepsEverything() throws {
        let (editor, snapshot) = editor()
        let built = try Layout.build(editor.board, snapshot.originals, Metrics())
        XCTAssertEqual(built.state as NSArray, screens.state as NSArray)
        XCTAssertEqual(Layout.payload(built, installed: installed)["ignored"] as? [String], ["a.lib"])
    }

    func testNothingCanBeLostOrDuplicated() {
        var (editor, snapshot) = editor()
        editor.board.pages[0].removeFirst()
        XCTAssertThrowsError(try Layout.build(editor.board, snapshot.originals, Metrics()))
        editor.board = snapshot.board
        editor.board.dock.append(editor.board.dock[0])
        XCTAssertThrowsError(try Layout.build(editor.board, snapshot.originals, Metrics()))
    }

    func testBlockMoveOverflowAndDockRules() throws {
        var (editor, snapshot) = editor()
        editor.metrics.columns = 4
        editor.metrics.rows = 3  // 12 huecos; el widget mediano ocupa 8
        let library = editor.board.library.map(\.id)
        XCTAssertNil(editor.move(library + editor.board.dock.map(\.id), to: .page(0)))
        XCTAssertEqual(editor.board.pages.count, 2)
        XCTAssertLessThanOrEqual(editor.used(editor.board.pages[0]), 12)
        XCTAssertNotNil(editor.move(["i4"], to: .dock), "un widget no puede ir al Dock")
        XCTAssertNoThrow(try Layout.build(editor.board, snapshot.originals, editor.metrics))
    }

    func testWidgetsCanBeRemovedAndAreNotRecreated() throws {
        var (editor, snapshot) = editor()
        XCTAssertNil(editor.move(["i4"], to: .library))
        let built = try Layout.build(editor.board, snapshot.originals, Metrics())
        XCTAssertTrue(Layout.widgetIDs(built).isEmpty)
        XCTAssertEqual(Layout.recoverable(screens, current: built).state as NSArray, built.state as NSArray)
    }

    func testSavedIconsExpireAndFollowTheAppVersion() {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: folder) }
        let cache = IconCache(folder: folder)
        let icon = Data([1, 2, 3])
        cache.write(icon, "com.ejemplo.app", version: "1")
        XCTAssertEqual(cache.read("com.ejemplo.app", version: "1"), icon)
        XCTAssertNil(cache.read("com.ejemplo.app", version: "2"))  // app actualizada
        XCTAssertNil(cache.read("com.ejemplo.app", version: "1", now: Date().addingTimeInterval(IconCache.lifetime + 60)))
        for bundle in ["com.apple.mobilecal", "../fuera"] {
            cache.write(icon, bundle, version: "1")
            XCTAssertNil(cache.read(bundle, version: "1"))
        }
        cache.write(icon, "com.ejemplo.app", version: "2")
        XCTAssertNil(cache.read("com.ejemplo.app", version: "1"))  // la antigua se borra
    }

    func testMovingWholePages() {
        var (editor, _) = editor()
        editor.board.pages.append([])
        let first = editor.board.pages[0]
        editor.movePage(0, by: 1)
        XCTAssertEqual(editor.board.pages[1], first)
        editor.movePage(1, by: 1)  // ya es la última: no hace nada
        XCTAssertEqual(editor.board.pages[1], first)
    }

    func testMakingFolders() throws {
        var (editor, snapshot) = editor()
        let id = try editor.makeFolder(["i2", "i3"])
        editor.rename(folder: id, to: "Correo")
        let built = try Layout.build(editor.board, snapshot.originals, Metrics())
        let folder = built.pages[0].first { $0["displayName"] as? String == "Correo" }
        XCTAssertEqual((folder?["iconLists"] as? [[PList]])?.first?.count, 2)
    }

    func testMatchingToleratesOnlyWidgetMoves() {
        var moved = screens
        moved.pages[0].insert(moved.pages[0].remove(at: 2), at: 0)
        XCTAssertTrue(Layout.matches(moved, target: screens, before: screens))
        var swapped = screens
        swapped.pages[0].swapAt(0, 1)
        XCTAssertFalse(Layout.matches(swapped, target: screens, before: screens))
    }

    func testApplyAndRestoreOnDemoDevice() throws {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: folder) }
        let service = Service(folder: folder, pause: 0)
        let device = DemoDevice.all()[0]
        let original = Layout.fingerprint(try Screens(state: device.readState()))
        let loaded = try service.load(device)
        var board = loaded.snapshot.board
        board.dock.reverse()
        XCTAssertTrue(try service.apply(board, loaded: loaded, to: device).ok)
        XCTAssertNotEqual(Layout.fingerprint(try Screens(state: device.readState())), original)
        XCTAssertThrowsError(try service.apply(board, loaded: loaded, to: device), "la pantalla ya cambió")
        XCTAssertTrue(try service.restore(service.backups(device.serial)[0], on: device).ok)
        XCTAssertEqual(Layout.fingerprint(try Screens(state: device.readState())), original)
    }

    func testWidgetsMustFitNotOnlyAddUp() throws {
        func widget(_ id: String, _ size: String) -> PList { ["displayIdentifier": id, "iconType": "custom", "gridSize": size] }
        let small = widget("s", "small")
        let page = [app("a"), widget("m1", "medium"), widget("m2", "medium")]
        let loaded = Layout.snapshot(Screens(dock: [], pages: [page, [small]]), installed: ["a": AppInfo(name: "a")])
        // 21 casillas de 24, pero el pequeño ocuparía una séptima fila: se va a la siguiente
        var editor = Editor(board: loaded.board, items: loaded.items, metrics: Metrics())
        let moved = loaded.board.pages[1][0].id
        editor.move([moved], to: .page(0))
        XCTAssertEqual(editor.board.pages.map(\.count), [3, 1])

        let odd = Layout.snapshot(Screens(dock: [], pages: [page + [small]]), installed: ["a": AppInfo(name: "a")])
        XCTAssertThrowsError(try Layout.build(odd.board, odd.originals, Metrics()))
        // tal como lo dio el aparato, se respeta
        var metrics = Metrics()
        metrics.asRead = Set(odd.board.pages.map { $0.map(\.id) })
        XCTAssertNoThrow(try Layout.build(odd.board, odd.originals, metrics))
    }

    func testModelsHaveNames() {
        XCTAssertEqual(Models.name("iPhone16,2"), "iPhone 15 Pro Max")
        XCTAssertEqual(Models.name("iPad14,1"), "iPad mini (6.ª gen.)")
        XCTAssertEqual(Models.name("iPad16,3"), "iPad Pro 11″ (M4)")
        XCTAssertEqual(Models.name("iPad99,9"), "iPad99,9")
    }

    func testADroppedConnectionIsStillRolledBack() throws {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: folder) }
        let service = Service(folder: folder, pause: 0)
        // seis intentos de comprobar y la lectura de antes de deshacer; luego vuelve
        let device = Drops(lost: 7)
        let original = Layout.fingerprint(try Screens(state: device.readState()))
        let loaded = try service.load(device)
        var board = loaded.snapshot.board
        board.dock.reverse()
        let outcome = try service.apply(board, loaded: loaded, to: device)
        XCTAssertTrue(outcome.message.contains("como estaba"), outcome.message)
        XCTAssertEqual(Layout.fingerprint(try Screens(state: device.readState())), original)
    }

    func testALostConnectionSaysWhereTheBackupIs() throws {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: folder) }
        let service = Service(folder: folder, pause: 0)
        let device = Drops(lost: .max)
        let loaded = try service.load(device)
        var board = loaded.snapshot.board
        board.dock.reverse()
        let outcome = try service.apply(board, loaded: loaded, to: device)
        XCTAssertTrue(outcome.message.contains("ATENCIÓN"), outcome.message)
        XCTAssertEqual(device.writes, 2, "se intenta deshacer")
        // restaurar con el mismo corte tampoco puede perder el aviso
        device.writes = 0
        let restored = try service.restore(service.backups(device.serial)[0], on: device)
        XCTAssertTrue(restored.message.contains("ATENCIÓN"), restored.message)
    }
}

/// Tras la primera escritura no se deja leer `lost` veces, como un Wi-Fi que se cae.
private final class Drops: Device {
    let inner = DemoDevice.all()[0]
    var lost: Int
    var writes = 0
    init(lost: Int) { self.lost = lost }
    var serial: String { inner.serial }
    func info() throws -> DeviceInfo { try inner.info() }
    func readState() throws -> [Any] {
        if writes > 0, lost > 0 {
            lost -= 1
            throw IconosError("El aparato no responde")
        }
        return try inner.readState()
    }
    func metrics() throws -> Metrics { try inner.metrics() }
    func installedApps() throws -> [String: AppInfo] { try inner.installedApps() }
    func icon(_ bundle: String) -> Data? { nil }
    func sizes() throws -> [String: AppSize] { try inner.sizes() }
    func uninstall(_ bundle: String) throws { try inner.uninstall(bundle) }
    func write(_ payload: PList) throws {
        writes += 1
        try inner.write(payload)
    }
    func enableWiFi() throws {}
    func reset() {}
}
