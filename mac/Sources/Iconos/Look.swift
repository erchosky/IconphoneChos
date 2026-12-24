//  Iconos — Copyright © 2026. Todos los derechos reservados.
//  El aspecto: fondo de pantalla, cristal y dibujo de cada icono.

import AppKit
import IconosCore
import SwiftUI

/// La única escala de letra de la app. Es la misma que `--t-…` en `iconos/web/style.css`.
enum Typo {
    static let display = Font.system(size: 26, weight: .bold)
    static let title = Font.system(size: 20, weight: .bold)
    static let heading = Font.system(size: 15, weight: .semibold)
    static let strong = Font.system(size: 13, weight: .semibold)
    static let label = Font.system(size: 13, weight: .medium)
    static let body = Font.system(size: 13)
    static let small = Font.system(size: 12)
}

/// Esquinas: las superficies que flotan y lo que va dentro de ellas (`--r-…` en la web).
enum Radius {
    static let sheet: CGFloat = 26
    static let card: CGFloat = 14
}

extension View {
    /// Cristal de macOS 26 en adelante; en versiones anteriores, el material translúcido clásico.
    @ViewBuilder func glass<S: InsettableShape>(_ shape: S) -> some View {
        if #available(macOS 26, *) {
            glassEffect(.regular, in: shape)
        } else {
            background(.regularMaterial, in: shape)
                .overlay(shape.strokeBorder(.white.opacity(0.18)))
                .shadow(color: .black.opacity(0.18), radius: 14, y: 6)
        }
    }

    func rounded(_ radius: CGFloat) -> some View { clipShape(.rect(cornerRadius: radius, style: .continuous)) }
}

extension EnvironmentValues {
    /// El fondo leído del aparato; sin él se pinta uno propio.
    @Entry var wallpaper: CGImage?
}

/// Fondo de las pantallas: el del aparato o, si no se puede leer, uno nuestro.
struct Wallpaper: View {
    @Environment(\.colorScheme) private var scheme
    @Environment(\.wallpaper) private var image

    private func color(_ hex: UInt32) -> Color {
        Color(red: Double(hex >> 16 & 255) / 255, green: Double(hex >> 8 & 255) / 255, blue: Double(hex & 255) / 255)
    }

    var body: some View {
        if let image {
            Color.clear.overlay(alignment: .top) {
                Image(decorative: image, scale: 1).resizable().interpolation(.high).scaledToFill()
            }
            // Sobre un fondo claro los nombres, que son blancos, no se leerían
            .overlay(Color.black.opacity(max(0, Backdrop.brightness(image) - 0.5) * 0.6))
            .clipped()
        } else {
            ours
        }
    }

    @ViewBuilder private var ours: some View {
        let day: [UInt32] = [0x1B4DB1, 0x2B72D9, 0x3B97E3,
                             0x2F6FD0, 0x4F9BE6, 0x5CC0D8,
                             0x3A5FC0, 0x8A84C9, 0xF2A48C]
        let night: [UInt32] = [0x0B1D47, 0x123A7A, 0x1A5A93,
                               0x14357A, 0x235FA8, 0x24809A,
                               0x1B2C6B, 0x5A4A8C, 0xC96F63]
        MeshGradient(width: 3, height: 3,
                     points: [[0, 0], [0.55, 0], [1, 0], [0, 0.42], [0.62, 0.5], [1, 0.36], [0, 1], [0.42, 1], [1, 1]],
                     colors: (scheme == .dark ? night : day).map(color))
    }
}

/// Un reflejo muy tenue del fondo detrás de todo: une la ventana con las pantallas y da vida al cristal.
struct Ambience: View {
    @Environment(\.colorScheme) private var scheme

    var body: some View {
        ZStack {
            Color(nsColor: .windowBackgroundColor)
            Wallpaper().blur(radius: 90, opaque: true).opacity(scheme == .dark ? 0.3 : 0.2)
        }
        .ignoresSafeArea()
    }
}

/// Lo que se pinta en un hueco. Es un valor comparable: así solo se redibuja lo que cambia.
enum Art: Equatable {
    case image(NSImage)
    case symbol(String, Color)
    case letter(String)
    indirect case folder([Art])
    case widget(String, stack: Int, icon: NSImage?)

    @MainActor static func of(_ entry: Entry, in editor: Editor, icons: [String: NSImage]) -> Art {
        switch entry {
        case .folder(let folder):
            return .folder(folder.pages.joined().prefix(9).map { of(.item($0), in: editor, icons: icons) })
        case .item(let key):
            guard let item = editor.items[key] else { return .letter("?") }
            if item.kind == .widget { return .widget(item.name, stack: item.stack, icon: item.bundle.flatMap { icons[$0] }) }
            if let bundle = item.bundle, let image = icons[bundle] { return .image(image) }
            if item.bundle?.hasPrefix("demo.") == true, let (symbol, color) = DemoArt.all[item.name] {
                return .symbol(symbol, color)
            }
            return .letter(item.name)
        }
    }
}

struct ArtView: View {
    let art: Art
    let size: CGSize

    /// Proporción de las esquinas de los iconos de iOS
    static func radius(_ side: CGFloat) -> CGFloat { side * 0.2257 }

    var body: some View {
        let side = min(size.width, size.height)
        switch art {
        case .image(let image):
            Image(nsImage: image).resizable().interpolation(.high)
                .frame(width: size.width, height: size.height)
                .rounded(Self.radius(side))
        case .symbol(let name, let color):
            plate(color, side: side).overlay {
                Image(systemName: name).font(.system(size: side * 0.46, weight: .semibold))
                    .foregroundStyle(.white).symbolRenderingMode(.hierarchical)
            }
        case .letter(let name):
            // Misma luz para todos: solo cambia el tono
            let tone = name.unicodeScalars.reduce(7) { ($0 * 131 + Int($1.value)) % 9973 } % 12
            plate(Color(hue: Double(tone) / 12, saturation: 0.5, brightness: 0.72), side: side).overlay {
                Text(name.prefix(1).uppercased()).font(.system(size: side * 0.46, weight: .semibold, design: .rounded))
                    .foregroundStyle(.white)
            }
        case .folder(let inside):
            let small = side * 0.215, gap = side * 0.06
            VStack(alignment: .leading, spacing: gap) {
                ForEach(0..<3, id: \.self) { row in
                    HStack(spacing: gap) {
                        ForEach(0..<3, id: \.self) { column in
                            let i = row * 3 + column
                            if i < inside.count {
                                ArtView(art: inside[i], size: CGSize(width: small, height: small))
                            } else {
                                Color.clear.frame(width: small, height: small)
                            }
                        }
                    }
                }
            }
            .frame(width: side, height: side)
            .background(.white.opacity(0.28), in: .rect(cornerRadius: Self.radius(side), style: .continuous))
        case .widget(let name, let stack, let icon):
            VStack(spacing: 6) {
                if let icon {
                    let edge = min(40, side * 0.32)
                    Image(nsImage: icon).resizable().interpolation(.high).frame(width: edge, height: edge)
                        .rounded(Self.radius(edge))
                } else {
                    Image(systemName: stack > 1 ? "square.stack.fill" : "widget.small")
                        .font(.system(size: min(26, side * 0.2))).symbolRenderingMode(.hierarchical)
                }
                Text(stack > 1 ? "Pila de \(stack) widgets" : name == "Widget" ? name : "Widget de \(name)")
                    .font(.system(size: max(9, min(13, side * 0.1)), weight: .medium))
                    .multilineTextAlignment(.center).lineLimit(2)
            }
            .foregroundStyle(.white.opacity(0.92))
            .padding(8)
            .frame(width: size.width, height: size.height)
            .background(.white.opacity(0.18), in: .rect(cornerRadius: min(24, side * 0.17), style: .continuous))
            .overlay(RoundedRectangle(cornerRadius: min(24, side * 0.17), style: .continuous)
                .strokeBorder(.white.opacity(0.22), lineWidth: 0.5))
        }
    }

    private func plate(_ color: Color, side: CGFloat) -> some View {
        RoundedRectangle(cornerRadius: Self.radius(side), style: .continuous)
            .fill(color.gradient)
            .frame(width: size.width, height: size.height)
    }
}

/// Iconos de los aparatos de mentira, para que el modo de prueba se parezca a un móvil de verdad.
enum DemoArt {
    /// Para poder probar «Ordenar por color» sin iconos de verdad.
    @MainActor static func color(of item: ItemInfo) -> IconColor? {
        guard item.bundle?.hasPrefix("demo.") == true, let color = all[item.name]?.1,
              let c = NSColor(color).usingColorSpace(.sRGB) else { return nil }
        return IconColor(hue: c.saturationComponent < 0.15 ? nil : c.hueComponent, brightness: c.brightnessComponent)
    }

    static let all: [String: (String, Color)] = [
        "Ajustes": ("gearshape.fill", .gray), "Safari": ("safari.fill", .blue), "Mensajes": ("message.fill", .green),
        "Teléfono": ("phone.fill", .green), "Fotos": ("photo.on.rectangle.angled", .pink), "Cámara": ("camera.fill", .gray),
        "Mapas": ("map.fill", .mint), "Reloj": ("clock.fill", .black), "Calendario": ("calendar", .red),
        "Notas": ("note.text", .yellow), "Correo": ("envelope.fill", .blue), "Música": ("music.note", .red),
        "Podcasts": ("mic.fill", .purple), "Tiempo": ("cloud.sun.fill", .cyan), "Cartera": ("creditcard.fill", .black),
        "Salud": ("heart.fill", .pink), "Libros": ("book.fill", .orange), "Archivos": ("folder.fill", .blue),
        "Traductor": ("character.bubble.fill", .indigo), "Brújula": ("location.north.fill", .black),
        "Calculadora": ("plus.forwardslash.minus", .orange), "Bolsa": ("chart.line.uptrend.xyaxis", .black),
        "Recordatorios": ("checklist", .orange), "Freeform": ("scribble.variable", .teal),
        "Banco": ("building.columns.fill", .indigo), "Compras": ("bag.fill", .orange), "Recetas": ("fork.knife", .brown),
        "Series": ("tv.fill", .red), "Cine": ("popcorn.fill", .purple), "Radio": ("radio.fill", .teal),
        "Viajes": ("suitcase.fill", .cyan), "Trenes": ("tram.fill", .indigo), "Vuelos": ("airplane", .blue),
        "Hotel": ("bed.double.fill", .brown), "Pizza": ("flame.fill", .red), "Súper": ("cart.fill", .green),
        "Gimnasio": ("dumbbell.fill", .black), "Correr": ("figure.run", .green), "Meditar": ("leaf.fill", .mint),
        "Idiomas": ("globe.europe.africa.fill", .blue), "Ajedrez": ("checkerboard.rectangle", .brown),
        "Sudoku": ("squareshape.split.3x3", .indigo), "Carreras": ("flag.checkered", .red),
        "Fútbol": ("soccerball", .green), "Granja": ("carrot.fill", .orange), "Puzzle": ("puzzlepiece.fill", .purple),
        "Chat": ("bubble.left.and.bubble.right.fill", .teal), "Vídeos": ("play.rectangle.fill", .red),
        "Directos": ("dot.radiowaves.left.and.right", .purple), "Diseño": ("paintbrush.pointed.fill", .pink),
        "Editor": ("slider.horizontal.3", .gray), "Escáner": ("doc.viewfinder.fill", .blue),
    ]
}
