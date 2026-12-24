//  Iconos — Copyright © 2026. Todos los derechos reservados.

import CoreGraphics
import ImageIO
import XCTest
@testable import IconosCore

final class BackdropTests: XCTestCase {
    /// Una pantalla de mentira: fondo azul que se aclara hacia abajo, con iconos rojos encima.
    private func preview(icons: Bool = true, stripes: Bool = false) -> Data {
        let w = 430, h = 932
        let context = CGContext(data: nil, width: w, height: h, bitsPerComponent: 8, bytesPerRow: 0,
                                space: CGColorSpace(name: CGColorSpace.sRGB)!,
                                bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
        for y in 0..<h {
            context.setFillColor(red: 0, green: 0.1, blue: 0.3 + 0.3 * Double(y) / Double(h), alpha: 1)
            if stripes && y / 4 % 2 == 0 { context.setFillColor(red: 1, green: 1, blue: 1, alpha: 1) }
            context.fill(CGRect(x: 0, y: y, width: w, height: 1))
        }
        context.setFillColor(red: 1, green: 0, blue: 0, alpha: 1)
        for row in 0..<6 where icons {
            for column in 0..<4 { context.fill(CGRect(x: 33 + column * 98, y: 150 + row * 106, width: 68, height: 68)) }
        }
        let data = NSMutableData()
        let file = CGImageDestinationCreateWithData(data, "public.png" as CFString, 1, nil)!
        CGImageDestinationAddImage(file, context.makeImage()!, nil)
        CGImageDestinationFinalize(file)
        return data as Data
    }

    func testIconsAreErasedAndTheWallpaperStays() throws {
        let clean = try XCTUnwrap(Backdrop.clean(preview()))
        let data = try XCTUnwrap(clean.dataProvider?.data as Data?)
        let reds = stride(from: 0, to: data.count, by: 4).map { data[$0] }
        XCTAssertLessThan(reds.max()!, 12, "queda rastro de algún icono")
        let blueTop = data[2], blueBottom = data[data.count - 2]
        XCTAssertGreaterThan(Int(blueTop), Int(blueBottom) + 40, "se ha perdido el degradado")
    }

    func testWhatCannotBeCleanedIsRefused() {
        XCTAssertNil(Backdrop.clean(Data([1, 2, 3])))
        XCTAssertNil(Backdrop.clean(preview(stripes: true)))
    }
}
