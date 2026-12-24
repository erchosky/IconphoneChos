//  Iconos — Copyright © 2026. Todos los derechos reservados.

import CoreGraphics
import XCTest
@testable import IconosCore

private func app(_ id: String) -> PList { ["bundleIdentifier": id, "displayIdentifier": id, "displayName": id] }
private let widget: PList = ["displayIdentifier": "W", "iconType": "custom", "gridSize": "medium"]
private let web: PList = ["displayIdentifier": "C", "displayName": "web", "webClipURL": "https://x"]
private let folder: PList = ["displayName": "Juegos", "listType": "folder", "iconLists": [[app("g1"), app("g2")]], "campoNuevo": 1]

final class ArrangeTests: XCTestCase {
    private func load(_ screens: Screens, extra: [String] = []) -> (Snapshot, Editor) {
        let ids = Layout.shownBundles(screens).union(extra)
        let snapshot = Layout.snapshot(screens, installed: Dictionary(uniqueKeysWithValues: ids.map { ($0, AppInfo(name: $0)) }))
        return (snapshot, Editor(board: snapshot.board, items: snapshot.items, metrics: Metrics()))
    }

    private func names(_ page: [Entry], _ editor: Editor) -> [String] {
        page.map { entry in
            if case .folder(let folder) = entry { return folder.name }
            return editor.items[entry.id]!.name
        }
    }

    // MARK: disposiciones

    private func shelf() -> LayoutShelf {
        LayoutShelf(root: FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString), serial: "../raro")
    }

    func testSavingAndComingBackGivesTheSameScreens() throws {
        let screens = Screens(dock: [app("d")], pages: [[widget, app("a"), folder], [web, app("b")]])
        var (snapshot, editor) = load(screens, extra: ["l"])
        let shelf = shelf()
        try shelf.save(snapshot.saving(editor.board, name: "Trabajo", metrics: Metrics()))
        XCTAssertNil(editor.move(editor.board.pages[1].map(\.id), to: .page(0)))
        let changed = try Layout.build(editor.board, snapshot.originals, Metrics())
        (snapshot, editor) = load(changed, extra: ["l"])

        let saved = try XCTUnwrap(shelf.all().first)
        let (board, notes) = try snapshot.adopting(saved, metrics: Metrics())
        XCTAssertEqual(try Layout.build(board, snapshot.originals, Metrics()).state as NSArray, screens.state as NSArray)
        XCTAssertEqual(notes, Adoption())
        try shelf.delete(saved.id)
        XCTAssertTrue(shelf.all().isEmpty)
    }

    func testOldLayoutNeverLosesNewThingsNorInventsOldOnes() throws {
        let (before, old) = load(Screens(dock: [app("d")], pages: [[widget, app("a"), app("borrada")]]), extra: ["l"])
        let saved = try before.saving(old.board, name: "Antes", metrics: Metrics())
        // Hoy: sin el widget ni «borrada»; «l» está en pantalla y hay una app y una web nuevas
        let (now, _) = load(Screens(dock: [app("a")], pages: [[app("d"), app("l"), app("nueva"), web]]))
        let (board, notes) = try now.adopting(saved, metrics: Metrics())
        let editor = Editor(board: board, items: now.items, metrics: Metrics())
        XCTAssertEqual(names(board.dock, editor), ["d"])
        XCTAssertEqual(names(board.pages[0], editor), ["a", "nueva", "web"])
        XCTAssertEqual(names(board.library, editor), ["l"])
        XCTAssertEqual(notes, Adoption(missing: 1, widgets: 1, extra: 2))
    }

    // MARK: ordenar

    private func sorted(_ editor: Editor, _ pages: [Int], _ key: SortKey, grouping: Bool = false) throws -> Editor {
        var editor = editor
        try editor.arrange(pages, by: key, grouping: grouping, category: { ["a": "Ocio", "b": "Compras", "c": "Ocio", "g3": "Juegos", "g4": "Juegos"][$0.name] ?? "Otras" },
                           color: { ["a": IconColor(hue: 0.6, brightness: 1), "b": IconColor(hue: nil, brightness: 1), "c": IconColor(hue: 0.98, brightness: 1)][$0.name] })
        return editor
    }

    func testSortingKeepsWidgetsDockAndUntouchedPages() throws {
        let (snapshot, editor) = load(Screens(dock: [app("d")], pages: [[app("z"), app("y")], [app("c"), widget], [folder, app("b"), app("a")]]))
        let byName = try sorted(editor, [1, 2], .name)
        XCTAssertEqual(byName.board.dock, editor.board.dock)
        XCTAssertEqual(byName.board.pages[0], editor.board.pages[0])
        XCTAssertEqual(names(byName.board.pages[1], byName), ["Widget", "a", "b", "c", "Juegos"])
        XCTAssertEqual(byName.board.pages.count, 2, "la página que se vacía desaparece")
        let byColor = try sorted(editor, [1, 2], .color)
        XCTAssertEqual(names(byColor.board.pages[1], byColor), ["Widget", "Juegos", "c", "a", "b"], "rojo, azul y al final sin color")
        let byCategory = try sorted(editor, [1, 2], .category)
        XCTAssertEqual(names(byCategory.board.pages[1], byCategory), ["Widget", "Juegos", "b", "a", "c"])
        for result in [byName, byColor, byCategory] { XCTAssertNoThrow(try Layout.build(result.board, snapshot.originals, Metrics())) }
    }

    func testCategoryFoldersReuseTheOnesYouHave() throws {
        let (snapshot, editor) = load(Screens(dock: [], pages: [[app("a"), app("g3"), folder, app("c"), app("g4"), app("b"), app("suelta")]]))
        let result = try sorted(editor, [0], .category, grouping: true)
        XCTAssertEqual(names(result.board.pages[0], result), ["Juegos", "Ocio", "Otras"])
        XCTAssertEqual(result.folders[0].pages.joined().compactMap { result.items[$0]?.name }, ["g1", "g2", "g3", "g4"])
        let built = try Layout.build(result.board, snapshot.originals, Metrics())
        XCTAssertEqual(built.pages[0][0]["campoNuevo"] as? Int, 1, "la carpeta de iOS conserva sus datos")
    }

    func testManyAppsFlowIntoFullPages() throws {
        let apps = (0..<60).map { app(String(format: "x%02d", $0)) }
        let (snapshot, editor) = load(Screens(dock: [], pages: [Array(apps[40...]).reversed(), [widget] + Array(apps[..<16]), Array(apps[16..<40])]))
        let result = try sorted(editor, [0, 1, 2], .name)
        XCTAssertEqual(result.board.pages.map { result.used($0) }, [24, 24, 20])
        XCTAssertEqual(result.board.pages.flatMap { names($0, result) }.filter { $0 != "Widget" }, (0..<60).map { String(format: "x%02d", $0) })
        XCTAssertNoThrow(try Layout.build(result.board, snapshot.originals, Metrics()))
    }

    func testMainColorOfAnIcon() throws {
        func icon(_ r: CGFloat, _ g: CGFloat, _ b: CGFloat) -> IconColor? {
            let context = CGContext(data: nil, width: 60, height: 60, bitsPerComponent: 8, bytesPerRow: 0,
                                    space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
            context.setFillColor(red: 1, green: 1, blue: 1, alpha: 1)
            context.fill(CGRect(x: 0, y: 0, width: 60, height: 60))
            context.setFillColor(red: r, green: g, blue: b, alpha: 1)
            context.fill(CGRect(x: 10, y: 10, width: 40, height: 40))
            return IconColor(context.makeImage()!)
        }
        XCTAssertEqual(try XCTUnwrap(icon(0, 0, 1)?.hue), 2.0 / 3, accuracy: 0.03)
        XCTAssertEqual(try XCTUnwrap(icon(0, 1, 0)?.hue), 1.0 / 3, accuracy: 0.03)
        let red = try XCTUnwrap(icon(1, 0, 0)), orange = try XCTUnwrap(icon(1, 0.5, 0)), black = try XCTUnwrap(icon(0, 0, 0))
        XCTAssertNil(black.hue)
        XCTAssertTrue(red.order < orange.order && orange.order < black.order)
    }

    func testCategoriesOfAppleAppsAndUnknownOnes() {
        func name(_ bundle: String?, _ kind: Kind = .app) -> String {
            Category.name(of: ItemInfo(name: "", kind: kind, bundle: bundle, width: 1, height: 1, stack: 0), genres: ["x.y": 6014, "x.z": 99999])
        }
        XCTAssertEqual([name("x.y"), name("x.z"), name("no.se"), name("com.apple.camera"), name("com.apple.Preferences"), name(nil, .webclip)],
                       ["Juegos", "Otras", "Otras", "Foto y vídeo", "Utilidades", "Webs"])
    }
}
