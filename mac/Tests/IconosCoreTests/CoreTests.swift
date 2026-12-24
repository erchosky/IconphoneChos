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
}
