//  Iconos — Copyright © 2026. Todos los derechos reservados.
//  iOS no entrega el fondo solo: da una foto de la primera página ya montada, con sus iconos.
//  Aquí se borran los iconos y se rellena cada hueco con el fondo que se ve alrededor.

import CoreGraphics
import Foundation
import ImageIO

public enum Backdrop {
    private static let width = 216  // de sobra: iOS casi siempre desenfoca el fondo de inicio

    /// Nada si la foto no se entiende o apenas deja ver fondo (por ejemplo, con una imagen muy detallada).
    public static func clean(_ png: Data) -> CGImage? {
        guard let source = CGImageSourceCreateWithData(png as CFData, nil),
              let image = CGImageSourceCreateImageAtIndex(source, 0, nil), image.width > width else { return nil }
        let w = width, h = image.height * w / image.width
        guard h > 1, let context = canvas(w, h) else { return nil }
        context.interpolationQuality = .high
        context.draw(image, in: CGRect(x: 0, y: 0, width: w, height: h))
        guard let raw = context.data else { return nil }
        let bytes = raw.bindMemory(to: UInt8.self, capacity: w * h * 4)
        var pixels = (0..<w * h).map { SIMD3<Float>(Float(bytes[$0 * 4]), Float(bytes[$0 * 4 + 1]), Float(bytes[$0 * 4 + 2])) }

        // Primero bordes muy sutiles (un widget oscuro sobre fondo oscuro). Si el fondo tiene
        // mucho detalle eso lo taparía casi todo, y entonces se exige un borde más marcado.
        let tries = [8, 12, 18, 26].lazy.map { background(pixels, w, h, contrast: $0) }
        guard let seen = tries.first(where: { $0.lazy.filter { $0 }.count > w * h / 6 }) else { return nil }
        pixels = fill(pixels, seen.map { $0 ? 1 : 0 }, w, h)
        for _ in 0..<2 { pixels = blur(pixels, w, h, radius: 3) }

        for i in 0..<w * h {
            for c in 0..<3 { bytes[i * 4 + c] = UInt8(max(0, min(255, pixels[i][c]))) }
            bytes[i * 4 + 3] = 255
        }
        return context.makeImage()
    }

    /// De 0 (negro) a 1 (blanco).
    public static func brightness(_ image: CGImage) -> Double {
        guard let dot = canvas(1, 1) else { return 0 }
        dot.interpolationQuality = .high
        dot.draw(image, in: CGRect(x: 0, y: 0, width: 1, height: 1))
        guard let p = dot.data?.bindMemory(to: UInt8.self, capacity: 4) else { return 0 }
        return (0.299 * Double(p[0]) + 0.587 * Double(p[1]) + 0.114 * Double(p[2])) / 255
    }

    private static func canvas(_ w: Int, _ h: Int) -> CGContext? {
        CGContext(data: nil, width: w, height: h, bitsPerComponent: 8, bytesPerRow: w * 4,
                  space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)
    }

    /// Es fondo lo que se alcanza desde los laterales sin cruzar un borde marcado. Lo que queda
    /// encerrado es un icono, un widget o un texto. No depende del modelo ni de su rejilla.
    private static func background(_ p: [SIMD3<Float>], _ w: Int, _ h: Int, contrast: Float) -> [Bool] {
        var edge = [Bool](repeating: false, count: w * h)
        func step(_ a: Int, _ b: Int) -> Bool {
            let d = p[a] - p[b]
            return abs(d.x) + abs(d.y) + abs(d.z) > contrast
        }
        for y in 0..<h - 1 {
            for x in 0..<w - 1 where step(y * w + x, y * w + x + 1) || step(y * w + x, (y + 1) * w + x) { edge[y * w + x] = true }
        }
        edge = grow(edge, w, h, by: 2)
        var seen = [Bool](repeating: false, count: w * h)
        var queue = (0..<h).flatMap { [$0 * w, $0 * w + w - 1] }.filter { !edge[$0] }
        queue.forEach { seen[$0] = true }
        while let i = queue.popLast() {
            let x = i % w, y = i / w
            for (nx, ny) in [(x - 1, y), (x + 1, y), (x, y - 1), (x, y + 1)] where nx >= 0 && ny >= 0 && nx < w && ny < h {
                let n = ny * w + nx
                if !seen[n] && !edge[n] {
                    seen[n] = true
                    queue.append(n)
                }
            }
        }
        // Un margen más: el borde de un icono siempre mancha un poco
        return grow(seen.map { !$0 }, w, h, by: 2).map { !$0 }
    }

    /// Ensancha la mancha `r` píxeles: primero a lo ancho y luego a lo alto.
    private static func grow(_ mask: [Bool], _ w: Int, _ h: Int, by r: Int) -> [Bool] {
        var wide = mask, out = mask
        mask.withUnsafeBufferPointer { mask in
            for y in 0..<h {
                for x in 0..<w where mask[y * w + x] {
                    for nx in max(0, x - r)...min(w - 1, x + r) { wide[y * w + nx] = true }
                }
            }
        }
        wide.withUnsafeBufferPointer { wide in
            for y in 0..<h {
                for x in 0..<w where wide[y * w + x] {
                    for ny in max(0, y - r)...min(h - 1, y + r) { out[ny * w + x] = true }
                }
            }
        }
        return out
    }

    /// Rellena lo desconocido con una versión cada vez más pequeña de lo conocido.
    private static func fill(_ p: [SIMD3<Float>], _ weight: [Float], _ w: Int, _ h: Int) -> [SIMD3<Float>] {
        if w == 1 && h == 1 { return p }
        let sw = (w + 1) / 2, sh = (h + 1) / 2
        var sum = [SIMD3<Float>](repeating: .zero, count: sw * sh), total = [Float](repeating: 0, count: sw * sh)
        for y in 0..<h {
            for x in 0..<w {
                let i = y * w + x, s = y / 2 * sw + x / 2
                sum[s] += p[i] * weight[i]
                total[s] += weight[i]
            }
        }
        for i in sum.indices where total[i] > 0 { sum[i] /= total[i] }
        let small = fill(sum, total.map { min(1, $0) }, sw, sh)
        var out = p
        for y in 0..<h {
            for x in 0..<w where weight[y * w + x] < 1 {
                // interpolar para que no se noten los cuadros
                let fx = max(0, (Float(x) - 0.5) / 2), fy = max(0, (Float(y) - 0.5) / 2)
                let x0 = min(Int(fx), sw - 1), y0 = min(Int(fy), sh - 1), x1 = min(x0 + 1, sw - 1), y1 = min(y0 + 1, sh - 1)
                let tx = fx - Float(x0), ty = fy - Float(y0)
                let top = small[y0 * sw + x0] * (1 - tx) + small[y0 * sw + x1] * tx
                let low = small[y1 * sw + x0] * (1 - tx) + small[y1 * sw + x1] * tx
                let i = y * w + x
                out[i] = p[i] * weight[i] + (top * (1 - ty) + low * ty) * (1 - weight[i])
            }
        }
        return out
    }

    private static func blur(_ p: [SIMD3<Float>], _ w: Int, _ h: Int, radius r: Int) -> [SIMD3<Float>] {
        func pass(_ p: [SIMD3<Float>], _ dx: Int, _ dy: Int) -> [SIMD3<Float>] {
            var out = p
            for y in 0..<h {
                for x in 0..<w {
                    var sum = SIMD3<Float>.zero
                    for k in -r...r { sum += p[min(max(y + k * dy, 0), h - 1) * w + min(max(x + k * dx, 0), w - 1)] }
                    out[y * w + x] = sum / Float(2 * r + 1)
                }
            }
            return out
        }
        return pass(pass(p, 1, 0), 0, 1)
    }
}
