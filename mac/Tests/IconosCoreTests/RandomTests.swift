//  IconphoneChos — Copyright © 2026. Todos los derechos reservados.

import XCTest
@testable import IconosCore

/// Miles de cambios al azar: nada se pierde, se repite ni desborda, y siempre se puede escribir en el aparato.
final class RandomTests: XCTestCase {
    private struct Seeded: RandomNumberGenerator {
        var state: UInt64 = 7
        mutating func next() -> UInt64 {
            state = state &* 6_364_136_223_846_793_005 &+ 1_442_695_040_888_963_407
            return state ^ (state >> 31)
        }
    }

    func testRandomEditsAreAlwaysValid() throws {
        func app(_ id: String) -> PList { ["bundleIdentifier": id, "displayIdentifier": id, "displayName": id] }
        let apps = (0..<60).map { app("a\($0)") }
        let widget: PList = ["displayIdentifier": "W", "iconType": "custom", "gridSize": "medium"]
        let web: PList = ["displayIdentifier": "C", "displayName": "web", "webClipURL": "https://x"]
        let second: PList = ["bundleIdentifier": "a5", "displayIdentifier": "UUID", "displayName": "a5"]
        let folder: PList = ["displayName": "F", "listType": "folder", "iconLists": [Array(apps[43..<48])]]
        let small: PList = ["displayIdentifier": "S", "iconType": "custom", "gridSize": "small"]
        let large: PList = ["displayIdentifier": "L", "iconType": "custom", "gridSize": "large"]
        let screens = Screens(dock: Array(apps[0..<3]), pages: [[widget] + apps[3..<19], Array(apps[19..<43]), [folder, web, second], [large, small]])
        let installed = Dictionary(uniqueKeysWithValues: (0..<60).map { ("a\($0)", AppInfo(name: "a\($0)")) })
        let snapshot = Layout.snapshot(screens, installed: installed)
        var metrics = Metrics(), dice = Seeded()
        metrics.maxPages = 40
        for round in 0..<60 {
            var editor = Editor(board: snapshot.board, items: snapshot.items, metrics: metrics)
            for step in 0..<40 {
                let folders = editor.folders
                let all = (editor.board.dock + editor.board.pages.joined() + editor.board.library).map(\.id) + folders.flatMap { $0.pages.joined() }
                let ids = Array(Set((0...Int.random(in: 0..<5, using: &dice)).map { _ in all.randomElement(using: &dice)! })).sorted()
                var places: [Place] = [.dock, .library, .page(Int.random(in: 0...editor.board.pages.count, using: &dice))]
                if let one = folders.randomElement(using: &dice) { places.append(.folder(one.id, Int.random(in: 0..<one.pages.count, using: &dice))) }
                let action = Int.random(in: 0..<20, using: &dice)
                switch action {
                case 0..<12: editor.move(ids, to: places.randomElement(using: &dice)!, before: Bool.random(using: &dice) ? all.randomElement(using: &dice) : nil)
                case 12..<15: _ = try? editor.makeFolder(ids)
                case 15: try? editor.arrange([0, 1, 2].filter(editor.board.pages.indices.contains), by: SortKey.allCases.randomElement(using: &dice)!, grouping: Bool.random(using: &dice),
                                             category: { "C\($0.name.count % 3)" }, color: { _ in nil })
                case 16: if editor.board.pages.count > 1 { editor.movePage(0, by: 1) }
                case 17, 18: if let issue = editor.issues().randomElement(using: &dice) { editor.fix(issue) }
                default: editor.fixAll()
                }
                do { _ = try Layout.build(editor.board, snapshot.originals, metrics) } catch {
                    return XCTFail("vuelta \(round), paso \(step), acción \(action), \(ids): \(error.localizedDescription)")
                }
            }
        }
    }
}
