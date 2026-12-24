//  Iconos — Copyright © 2026. Todos los derechos reservados.
//  Dibuja el icono de la app. Uso: swift Tools/AppIcon.swift carpeta.iconset && iconutil -c icns …

import AppKit
import SwiftUI

struct AppIcon: View {
    var body: some View {
        let tile = 176.0, gap = 44.0
        ZStack {
            MeshGradient(width: 3, height: 3,
                         points: [[0, 0], [0.55, 0], [1, 0], [0, 0.42], [0.62, 0.5], [1, 0.36], [0, 1], [0.42, 1], [1, 1]],
                         colors: [0x1D4FA8, 0x2A6CC9, 0x2F86D6, 0x3A7FD0, 0x5FA9E0, 0x58B7CF, 0x2C62B4, 0x4C8FC4, 0xE0906B]
                             .map { (hex: Int) in
                                 Color(red: Double(hex >> 16 & 255) / 255, green: Double(hex >> 8 & 255) / 255, blue: Double(hex & 255) / 255)
                             })
            VStack(spacing: gap) {
                ForEach(0..<3, id: \.self) { row in
                    HStack(spacing: gap) {
                        ForEach(0..<3, id: \.self) { column in
                            RoundedRectangle(cornerRadius: tile * 0.24, style: .continuous)
                                .fill(.white.opacity(row == 1 && column == 1 ? 0.22 : 0.9))
                                .frame(width: tile, height: tile)
                        }
                    }
                }
            }
            // La pieza que se está moviendo
            RoundedRectangle(cornerRadius: tile * 0.27, style: .continuous)
                .fill(LinearGradient(colors: [Color(red: 1, green: 0.72, blue: 0.36), Color(red: 0.97, green: 0.47, blue: 0.3)],
                                     startPoint: .top, endPoint: .bottom))
                .frame(width: tile * 1.2, height: tile * 1.2)
                .rotationEffect(.degrees(-9))
                .shadow(color: .black.opacity(0.35), radius: 34, y: 26)
                .offset(x: 46, y: -40)
        }
        .frame(width: 824, height: 824)
        .clipShape(.rect(cornerRadius: 185, style: .continuous))
        .shadow(color: .black.opacity(0.28), radius: 14, y: 10)
        .frame(width: 1024, height: 1024)
    }
}

@MainActor func main() throws {
    let folder = URL(fileURLWithPath: CommandLine.arguments[1])
    try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
    for points in [16, 32, 128, 256, 512] {
        for scale in [1, 2] {
            let renderer = ImageRenderer(content: AppIcon())
            renderer.scale = Double(points * scale) / 1024
            guard let image = renderer.cgImage,
                  let data = NSBitmapImageRep(cgImage: image).representation(using: .png, properties: [:]) else { fatalError() }
            try data.write(to: folder.appendingPathComponent("icon_\(points)x\(points)\(scale == 2 ? "@2x" : "").png"))
        }
    }
}
try MainActor.assumeIsolated { try main() }
