//  IconphoneChos — Copyright © 2026. Todos los derechos reservados.

import XCTest
@testable import IconosCore

final class FoldersTests: XCTestCase {
    func testDataFromTheOldNameIsKept() throws {
        let files = FileManager.default, base = files.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        let copy = base.appendingPathComponent("Iconos/backups/x/copia.plist")
        try files.createDirectory(at: copy.deletingLastPathComponent(), withIntermediateDirectories: true)
        try Data("copia".utf8).write(to: copy)
        for _ in 0..<2 {  // la segunda vez ya no hay nada que mover
            let folder = OwnFolder.inside(base)
            XCTAssertEqual(folder.lastPathComponent, "IconphoneChos")
            XCTAssertEqual(try Data(contentsOf: folder.appendingPathComponent("backups/x/copia.plist")), Data("copia".utf8))
        }
        try files.removeItem(at: base)
    }
}
