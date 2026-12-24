//  Iconos — Copyright © 2026. Todos los derechos reservados.
//  Revisar (apps nuevas y limpieza), pasar el orden de otro aparato, espacio y compartir.

import AppKit
import IconosCore
import SwiftUI
import UniformTypeIdentifiers

// MARK: - revisar

extension Issue {
    var symbol: String {
        switch self {
        case .lonelyFolder: return "folder.badge.minus"
        case .twinFolders: return "folder.badge.plus"
        case .sparsePage: return "rectangle.on.rectangle"
        case .secondIcons: return "square.on.square"
        case .repeatedWeb: return "link"
        }
    }

    var title: String {
        switch self {
        case .lonelyFolder(_, let name, _): return "«\(name)» solo tiene una app"
        case .twinFolders(let name, let ids): return "\(ids.count) carpetas se llaman «\(name)»"
        case .sparsePage(let index, let icons, _): return "La página \(index + 1) solo tiene \(icons) \(icons == 1 ? "icono" : "iconos")"
        case .secondIcons(let ids, _): return ids.count == 1 ? "1 icono repetido" : "\(ids.count) iconos repetidos"
        case .repeatedWeb(let name, let times): return "La web «\(name)» está \(times) veces"
        }
    }

    var detail: String {
        switch self {
        case .lonelyFolder(_, _, let app): return "Sacar «\(app)» y quitar la carpeta"
        case .twinFolders: return "Juntarlas en una"
        case .sparsePage: return "Subirlos a las páginas anteriores"
        case .secondIcons(_, let names): return "Quitar el segundo icono de " + names.joined(separator: ", ")
        case .repeatedWeb: return "Desde el ordenador no se pueden borrar: hazlo en el aparato"
        }
    }
}

struct ReviewPanel: View {
    @Environment(Store.self) private var store

    var body: some View {
        let arrivals = store.arrivals, issues = store.issues
        VStack(alignment: .leading, spacing: 14) {
            if arrivals.isEmpty && issues.isEmpty {
                Label("Todo en orden: no hay apps nuevas ni nada que limpiar.", systemImage: "checkmark.circle.fill")
                    .font(Typo.body).foregroundStyle(.secondary).symbolRenderingMode(.multicolor)
            }
            if !arrivals.isEmpty {
                header("Apps nuevas", button: "Ya las he visto") { store.seen() }
                list(arrivals.count) {
                    ForEach(arrivals, id: \.key) { arrival in
                        let there = store.editor?.place(of: arrival.key) == arrival.suggestion.place
                        row(art: arrival.key, title: arrival.item.name,
                            detail: there ? "Ya está en \(arrival.suggestion.label)" : "Iría bien en \(arrival.suggestion.label)") {
                            Button(there ? "Vale" : "Poner ahí") { store.place(arrival.key, arrival.suggestion) }
                        }
                    }
                }
            }
            if !issues.isEmpty {
                header("Limpieza", button: issues.contains(where: \.fixable) ? "Arreglar todo" : nil) { store.fixAll() }
                list(issues.count) {
                    ForEach(issues) { issue in
                        row(symbol: issue.symbol, title: issue.title, detail: issue.detail) {
                            if issue.fixable { Button("Arreglar") { store.fix(issue) } }
                        }
                    }
                }
            }
        }
        .padding(20).frame(width: 380)
    }

    private func header(_ title: String, button: String?, action: @escaping () -> Void) -> some View {
        HStack {
            Text(title).font(Typo.heading)
            Spacer()
            if let button { Button(button, action: action).buttonStyle(.plain).font(Typo.small).foregroundStyle(Color.accentColor) }
        }
    }

    private func list<Rows: View>(_ count: Int, @ViewBuilder rows: () -> Rows) -> some View {
        ScrollView { LazyVStack(spacing: 10) { rows() } }
            .frame(height: min(CGFloat(count) * 46, 230))
    }

    private func row<Action: View>(art: String? = nil, symbol: String = "", title: String, detail: String,
                                   @ViewBuilder action: () -> Action) -> some View {
        HStack(spacing: 12) {
            if let art, let editor = store.editor {
                ArtView(art: Art.of(.item(art), in: editor, icons: store.icons), size: CGSize(width: 32, height: 32))
            } else {
                Image(systemName: symbol).font(.system(size: 17)).foregroundStyle(.secondary).frame(width: 32)
            }
            VStack(alignment: .leading, spacing: 2) {
                Text(title).font(Typo.label).lineLimit(1)
                Text(detail).font(Typo.small).foregroundStyle(.secondary).lineLimit(2)
            }
            Spacer(minLength: 4)
            action().controlSize(.small).buttonBorderShape(.capsule)
        }
        .frame(minHeight: 36)
    }
}

// MARK: - de otro aparato

struct OtherDevices: View {
    @Environment(Store.self) private var store
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            if !store.otherDevices.isEmpty || !store.foreign.isEmpty {
                Text("De otro aparato").font(Typo.strong)
                ScrollView {
                    VStack(spacing: 8) {
                        ForEach(store.otherDevices) { other in
                            row(other.symbol, other.name, "Conectado ahora") {
                                dismiss()
                                Task { await store.copy(from: other.id) }
                            }
                        }
                        ForEach(store.foreign) { layout in
                            row("rectangle.stack", layout.name, layout.device.isEmpty ? "Guardada en otro aparato" : "Guardada en \(layout.device)") {
                                dismiss()
                                store.use(layout)
                            }
                        }
                    }
                }
                .frame(height: min(CGFloat(store.otherDevices.count + store.foreign.count) * 40, 160))
            }
            Button("Abrir una plantilla…", systemImage: "doc") { open() }
                .buttonStyle(.plain).font(Typo.small).foregroundStyle(Color.accentColor)
        }
    }

    private func row(_ symbol: String, _ name: String, _ detail: String, use: @escaping () -> Void) -> some View {
        HStack(spacing: 10) {
            Image(systemName: symbol).foregroundStyle(.secondary).frame(width: 22)
            VStack(alignment: .leading, spacing: 1) {
                Text(name).font(Typo.label).lineLimit(1)
                Text(detail).font(Typo.small).foregroundStyle(.secondary).lineLimit(1)
            }
            Spacer(minLength: 4)
            Button("Usar", action: use).controlSize(.small).buttonBorderShape(.capsule)
        }
    }

    private func open() {
        let panel = NSOpenPanel()
        panel.allowedContentTypes = [.template]
        panel.message = "Elige una plantilla de IconphoneChos"
        guard panel.runModal() == .OK, let url = panel.url else { return }
        dismiss()
        store.openTemplate(url)
    }
}

extension UTType {
    static let template = UTType(filenameExtension: "iconos", conformingTo: .data) ?? .data
}

// MARK: - espacio

struct SpaceSheet: View {
    @Environment(Store.self) private var store
    @Environment(\.dismiss) private var dismiss
    @State private var doomed: (bundle: String, size: AppSize)?

    private static func bytes(_ n: Int64) -> String { n.formatted(.byteCount(style: .file)) }

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack(alignment: .firstTextBaseline) {
                Text("Espacio que ocupan las apps").font(Typo.title)
                Spacer()
                if let sizes = store.sizes {
                    Text(Self.bytes(sizes.values.reduce(0) { $0 + $1.total })).font(Typo.body).foregroundStyle(.secondary)
                }
            }
            if let sizes = store.sizes {
                List {
                    ForEach(sizes.sorted { ($0.value.total, $1.key) > ($1.value.total, $0.key) }, id: \.key) { bundle, size in
                        HStack(spacing: 12) {
                            icon(bundle, size.name)
                            VStack(alignment: .leading, spacing: 2) {
                                Text(size.name).font(Typo.label).lineLimit(1)
                                Text("App \(Self.bytes(size.app)) · Datos \(Self.bytes(size.data))")
                                    .font(Typo.small).foregroundStyle(.secondary)
                            }
                            Spacer()
                            Text(Self.bytes(size.total)).font(Typo.body).monospacedDigit()
                            Button("Desinstalar…") { doomed = (bundle, size) }
                                .controlSize(.small).disabled(store.dirty || store.busy)
                        }
                        .padding(.vertical, 2)
                    }
                }
                .listStyle(.inset)
                if store.dirty {
                    Label("Aplica o deshaz tus cambios antes de desinstalar.", systemImage: "info.circle")
                        .font(Typo.small).foregroundStyle(.secondary)
                }
            } else {
                VStack(spacing: 12) {
                    ProgressView()
                    Text(store.loadingSizes ? "El aparato está midiendo cada app. Suele tardar medio minuto."
                        : "No se han podido leer los tamaños.")
                        .font(Typo.body).foregroundStyle(.secondary)
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            }
            HStack {
                Spacer()
                Button("Cerrar") { dismiss() }.keyboardShortcut(.cancelAction)
            }
        }
        .padding(22).frame(width: 520, height: 520)
        .onAppear { store.loadSizes() }
        .alert("¿Desinstalar «\(doomed?.size.name ?? "")»?",
               isPresented: Binding(get: { doomed != nil }, set: { if !$0 { doomed = nil } }), presenting: doomed) { app in
            Button("Desinstalar", role: .destructive) { Task { await store.uninstall(app.bundle) } }
            Button("Cancelar", role: .cancel) {}
        } message: { app in
            Text("Se borrará del aparato con sus datos (\(Self.bytes(app.size.data))). No se puede deshacer: tendrías que volver a bajarla y sus datos pueden perderse.")
        }
    }

    @ViewBuilder private func icon(_ bundle: String, _ name: String) -> some View {
        if let image = store.icons[bundle] {
            ArtView(art: .image(image), size: CGSize(width: 30, height: 30))
        } else if bundle.hasPrefix("demo."), let (symbol, color) = DemoArt.all[name] {
            ArtView(art: .symbol(symbol, color), size: CGSize(width: 30, height: 30))
        } else {
            ArtView(art: .letter(name), size: CGSize(width: 30, height: 30))
        }
    }
}

// MARK: - compartir

struct ShareSheet: View {
    @Environment(Store.self) private var store
    @Environment(\.dismiss) private var dismiss
    @State private var names = true
    /// Apagado a propósito: el fondo puede ser una foto personal.
    @State private var background = false
    /// Exactamente lo que se va a guardar.
    @State private var preview: CGImage?

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            Text("Compartir tu pantalla").font(Typo.title)
            Group {
                if let preview {
                    Image(decorative: preview, scale: 2).resizable().scaledToFit()
                } else {
                    ProgressView()
                }
            }
            .frame(maxWidth: .infinity).frame(height: 250)
            Toggle("Con los nombres de las apps", isOn: $names)
            if store.wallpaper != nil { Toggle("Con mi fondo de pantalla", isOn: $background) }
            Label("La imagen y la plantilla enseñan qué apps tienes. La plantilla no lleva widgets ni enlaces web.",
                  systemImage: "eye")
                .font(Typo.small).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            HStack {
                Button("Cerrar") { dismiss() }.keyboardShortcut(.cancelAction)
                Spacer()
                Button("Guardar plantilla…") { saveTemplate() }
                Button("Guardar imagen…") { saveImage() }.buttonStyle(.borderedProminent)
            }
            .disabled(store.editor == nil)
        }
        .padding(22).frame(width: 560)
        .task(id: [names, background]) { preview = render() }
    }

    private func render() -> CGImage? {
        guard let editor = store.editor else { return nil }
        let renderer = ImageRenderer(content: SharePicture(editor: editor, icons: store.icons, names: names)
            .environment(\.wallpaper, background ? store.wallpaper : nil)
            .environment(\.colorScheme, .light))
        renderer.scale = 2
        return renderer.cgImage
    }

    private func ask(_ name: String, _ type: UTType) -> URL? {
        let panel = NSSavePanel()
        panel.nameFieldStringValue = name
        panel.allowedContentTypes = [type]
        return panel.runModal() == .OK ? panel.url : nil
    }

    private func saveImage() {
        guard let url = ask("Mi pantalla.png", .png) else { return }
        do {
            guard let image = render(), let data = NSBitmapImageRep(cgImage: image).representation(using: .png, properties: [:])
            else { throw IconosError("No se pudo dibujar la imagen.") }
            try data.write(to: url, options: .atomic)
            done("Imagen guardada.")
        } catch { store.say(error.localizedDescription, .error) }
    }

    private func saveTemplate() {
        guard let url = ask("Mi orden.iconos", .template) else { return }
        do {
            try store.template(named: url.deletingPathExtension().lastPathComponent).write(to: url, options: .atomic)
            done("Plantilla guardada. Quien tenga IconphoneChos puede abrirla en «Guardadas».")
        } catch { store.say(error.localizedDescription, .error) }
    }

    private func done(_ message: String) {
        dismiss()
        store.say(message, .success)
    }
}

/// Todas las páginas, de cinco en cinco, con el Dock debajo.
struct SharePicture: View {
    let editor: Editor
    let icons: [String: NSImage]
    let names: Bool

    var body: some View {
        let unit = Unit(scale: 1)
        let width = CGFloat(editor.metrics.columns) * unit.cell.width
        let height = CGFloat(editor.metrics.rows) * unit.cell.height
        let pages = editor.board.pages.enumerated().filter { !$0.element.isEmpty }
        VStack(spacing: 18) {
            ForEach(Array(stride(from: 0, to: pages.count, by: 5)), id: \.self) { start in
                HStack(alignment: .top, spacing: 18) {
                    ForEach(pages[start..<min(start + 5, pages.count)], id: \.offset) { i, page in
                        sheet(pack(page, place: .page(i), columns: editor.metrics.columns, editor: editor, unit: unit,
                                   origin: CGPoint(x: 14, y: 14)), unit: unit, showName: names)
                            .frame(width: width + 28, height: height + 28)
                            .background { Wallpaper() }
                            .rounded(30)
                    }
                }
            }
            if !editor.board.dock.isEmpty {
                let dock = pack(editor.board.dock, place: .dock, columns: editor.board.dock.count, editor: editor, unit: unit,
                                origin: CGPoint(x: 14, y: 0))
                sheet(dock, unit: unit, showName: false)
                    .frame(width: CGFloat(editor.board.dock.count) * unit.cell.width + 28, height: unit.cell.height)
                    .background { Wallpaper() }
                    .rounded(30)
            }
        }
        .padding(24)
        .background(Color.white)
    }

    private func sheet(_ spots: [Spot], unit: Unit, showName: Bool) -> some View {
        ZStack(alignment: .topLeading) {
            Color.clear
            ForEach(spots) { spot in
                let folder: String? = { if case .folder(let folder) = spot.entry { return folder.name }; return nil }()
                TileView(name: folder ?? editor.items[spot.id]?.name ?? "", art: Art.of(spot.entry, in: editor, icons: icons),
                         unit: unit, size: spot.rect.size, showName: showName)
                    .position(x: spot.rect.midX, y: spot.rect.midY)
            }
        }
    }
}
