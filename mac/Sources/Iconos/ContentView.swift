//  Iconos — Copyright © 2026. Todos los derechos reservados.
//  La ventana: barra de herramientas nativa y hoja de confirmación.

import IconosCore
import SwiftUI

struct ContentView: View {
    @Environment(Store.self) private var store
    @State private var sorting = false
    @State private var arranging = false

    var body: some View {
        @Bindable var store = store
        StageView()
            .background { Ambience() }
            .environment(\.wallpaper, store.wallpaper)
            .navigationTitle(store.device?.name ?? "IconphoneChos")
            .navigationSubtitle(store.device?.detail ?? "")
            .toolbar { toolbar }
            .toolbarBackgroundVisibility(.hidden, for: .windowToolbar)
            // Con identidad propia: al pasar de «Listo» a «Volver a la anterior» tiene que empezar de cero
            .sheet(item: $store.request) { WriteSheet(request: $0).id($0.id) }
            .sheet(item: $store.sheet) { sheet in
                switch sheet {
                case .space: SpaceSheet()
                case .share: ShareSheet()
                }
            }
            .alert("¿Descartar los cambios?", isPresented: Binding(get: { store.discarding != nil }, set: { if !$0 { store.discarding = nil } }),
                   presenting: store.discarding) { action in
                Button("Descartar", role: .destructive) { Task { await action() } }
                Button("Cancelar", role: .cancel) {}
            } message: { _ in
                Text("Lo que has movido aún no está en el aparato y se perderá.")
            }
    }

    @ToolbarContentBuilder private var toolbar: some ToolbarContent {
        ToolbarItem(placement: .navigation) {
            Menu {
                Picker("Aparato", selection: Binding(get: { store.serial }, set: { id in if id != store.serial { store.leavingChanges { await store.select(id) } } })) {
                    ForEach(store.choices) { Label($0.name, systemImage: $0.symbol).tag($0.id) }
                }
                .pickerStyle(.inline).labelsHidden()
                Divider()
                Button("Buscar aparatos", systemImage: "magnifyingglass") { store.leavingChanges { await store.refresh() } }
                if store.wired {
                    Button("Activar Wi-Fi", systemImage: "wifi") { Task { await store.enableWiFi() } }
                }
            } label: {
                Label("Aparato", systemImage: store.device?.symbol ?? "iphone")
            }
            .help("Elegir aparato")
            .disabled(store.busy)
        }
        // Sin aparato no hay nada que hacer con lo demás: mejor no enseñarlo
        if store.editor != nil || store.busy { tools }
    }

    @ToolbarContentBuilder private var tools: some ToolbarContent {
        ToolbarItemGroup {
            Button("Deshacer", systemImage: "arrow.uturn.backward") { store.undo() }
                .disabled(!store.canUndo).help("Deshacer (⌘Z)")
            Button("Rehacer", systemImage: "arrow.uturn.forward") { store.redo() }
                .disabled(!store.canRedo).help("Rehacer (⇧⌘Z)")
        }
        gap
        ToolbarItemGroup {
            // Con palabras: un dibujo solo obliga a adivinar qué hace cada herramienta
            Group {
                Button("Ordenar", systemImage: "wand.and.stars") { sorting = true }
                    .help("Ordenar por nombre, categoría o color")
                    .popover(isPresented: $sorting, arrowEdge: .bottom) { SortPanel().environment(store) }
                Button("Revisar", systemImage: store.newApps.isEmpty ? "checklist" : "app.badge") { store.reviewing = true }
                    .help("Apps nuevas y cosas que se pueden limpiar")
                    .popover(isPresented: Bindable(store).reviewing, arrowEdge: .bottom) { ReviewPanel().environment(store) }
                Button("Guardadas", systemImage: "rectangle.stack") { arranging = true }
                    .help("Guardar esta pantalla con nombre y cambiar entre varias")
                    .popover(isPresented: $arranging, arrowEdge: .bottom) {
                        LayoutsPanel().environment(store).environment(\.wallpaper, store.wallpaper)
                    }
            }
            .labelStyle(.titleAndIcon)
            .disabled(store.editor == nil || store.busy)
        }
        gap
        ToolbarItemGroup {
            Button("Buscar", systemImage: "magnifyingglass") { withAnimation(Motion.spring) { store.searching.toggle() } }
                .help("Buscar una app (⌘F)").disabled(store.editor == nil || store.busy)
            Toggle("Biblioteca", systemImage: "square.grid.3x3.square", isOn: Binding(
                get: { store.showLibrary },
                set: { on in withAnimation(Motion.spring) { store.showLibrary = on } }))
                .help("Biblioteca: apps instaladas que no están en la pantalla (⌥⌘B)").disabled(store.editor == nil)
            Menu("Más", systemImage: "ellipsis") {
                Button("Descartar cambios", systemImage: "arrow.uturn.backward") { store.discard() }.disabled(!store.dirty)
                Button("Volver a leer el aparato", systemImage: "arrow.clockwise") { store.leavingChanges { await store.select(store.serial) } }
                BackupMenu()
                Divider()
                Button("Compartir…", systemImage: "square.and.arrow.up") { store.sheet = .share }
                Button("Espacio que ocupan las apps…", systemImage: "internaldrive") { store.sheet = .space }
                Divider()
                ZoomButtons()
            }
            .menuIndicator(.hidden).disabled(store.busy || store.editor == nil)
        }
        ToolbarItem(placement: .confirmationAction) {
            let n = store.pending
            Button { store.request = .apply } label: {
                Text(!store.dirty ? "Sin cambios" : n == 0 ? "Aplicar" : "Aplicar \(n) \(n == 1 ? "cambio" : "cambios")")
                    .monospacedDigit().contentTransition(.numericText()).frame(minWidth: 118)
            }
            .buttonStyle(.borderedProminent)
            .disabled(!store.dirty || store.busy)
            .help(store.dirty ? "Escribir los cambios en el aparato (⌘↩)" : "Lo que ves es lo que tiene el aparato")
        }
    }

    /// Separa los grupos en cápsulas distintas donde macOS lo permite.
    @ToolbarContentBuilder private var gap: some ToolbarContent {
        if #available(macOS 26, *) { ToolbarSpacer(.fixed) }
    }
}

struct ZoomButtons: View {
    @Environment(Store.self) private var store

    private func zoom(_ value: Double) { withAnimation(Motion.spring) { store.zoom = min(max(value, 0.5), 2) } }

    var body: some View {
        Button("Acercar", systemImage: "plus.magnifyingglass") { zoom(store.zoom * 1.2) }.keyboardShortcut("+")
        Button("Alejar", systemImage: "minus.magnifyingglass") { zoom(store.zoom / 1.2) }.keyboardShortcut("-")
        Button("Ajustar a la ventana", systemImage: "1.magnifyingglass") { zoom(1) }.keyboardShortcut("0")
    }
}

struct BackupMenu: View {
    @Environment(Store.self) private var store

    var body: some View {
        Menu("Copias de seguridad", systemImage: "clock.arrow.circlepath") {
            let names = store.backups
            if names.isEmpty { Text("Aún no hay copias. Se crean solas al aplicar.") }
            ForEach(names.prefix(15), id: \.self) { name in
                Button(Self.readable(name)) { store.request = .restore(name) }
            }
        }
    }

    static func readable(_ name: String) -> String {
        let parse = DateFormatter()
        parse.locale = Locale(identifier: "en_US_POSIX")
        parse.dateFormat = "yyyyMMdd-HHmmss-SSS"
        guard let date = parse.date(from: String(name.dropLast(6))) else { return name }
        return date.formatted(.dateTime.day().month(.wide).year().hour().minute().second().locale(Locale(identifier: "es")))
    }
}

/// Confirmar, esperar y ver el resultado, todo en la misma hoja.
struct WriteSheet: View {
    enum Phase: Equatable { case confirm, working, done(WriteResult) }

    @Environment(Store.self) private var store
    @Environment(\.dismiss) private var dismiss
    @State private var phase = Phase.confirm
    let request: WriteRequest

    private var device: String { store.device?.name ?? "el aparato" }

    var body: some View {
        VStack(spacing: 0) {
            header.frame(height: 84)
            switch phase {
            case .confirm: confirm
            case .working: working
            case .done(let result): done(result)
            }
        }
        .padding(28)
        .frame(width: 400)
        .animation(Motion.spring, value: phase)
        .interactiveDismissDisabled(phase == .working)
    }

    @ViewBuilder private var header: some View {
        let symbol = store.device?.symbol ?? "iphone"
        switch phase {
        case .confirm:
            Image(systemName: symbol).font(.system(size: 60, weight: .ultraLight)).foregroundStyle(Color.accentColor)
        case .working:
            Image(systemName: symbol).font(.system(size: 60, weight: .ultraLight)).foregroundStyle(Color.accentColor)
                .symbolEffect(.pulse, options: .repeating)
        case .done(let result):
            Image(systemName: result.ok ? "checkmark.circle.fill" : "exclamationmark.triangle.fill")
                .font(.system(size: 60)).foregroundStyle(result.ok ? Color.green : .orange)
                .transition(.scale(scale: 0.4).combined(with: .opacity))
        }
    }

    private func title(_ text: String, _ detail: String) -> some View {
        VStack(spacing: 6) {
            Text(text).font(Typo.title).multilineTextAlignment(.center)
            Text(detail).font(Typo.body).foregroundStyle(.secondary).multilineTextAlignment(.center)
        }
        .fixedSize(horizontal: false, vertical: true)
        .padding(.top, 14)
    }

    @ViewBuilder private var confirm: some View {
        switch request {
        case .apply:
            title(store.pending > 1 ? "¿Aplicar \(store.pending) cambios?" : "¿Aplicar el cambio?",
                  "Cambia la pantalla de «\(device)». Antes se guarda una copia, así que podrás volver atrás.")
            let changes = store.changes
            if !changes.isEmpty {
                VStack(alignment: .leading, spacing: 11) {
                    ForEach(changes) { change in
                        HStack(spacing: 12) {
                            Image(systemName: change.symbol).foregroundStyle(Color.accentColor).frame(width: 22)
                            Text(change.text)
                        }
                    }
                }
                .font(Typo.body).frame(maxWidth: .infinity, alignment: .leading)
                .padding(.horizontal, 20).padding(.top, 20)
            }
            if store.removedWidgets > 0 {
                // El naranja se reserva para lo que no tiene vuelta atrás
                Text("Los widgets quitados no se pueden volver a añadir desde el ordenador; tendrías que hacerlo en el aparato.")
                    .font(Typo.small).fixedSize(horizontal: false, vertical: true)
                    .padding(.horizontal, 12).padding(.vertical, 10).frame(maxWidth: .infinity, alignment: .leading)
                    .background(.orange.opacity(0.16), in: .rect(cornerRadius: Radius.card, style: .continuous))
                    .padding(.top, 16)
            }
        case .restore(let name):
            title("¿Volver a esta pantalla?", "«\(device)» volverá a estar como el \(BackupMenu.readable(name)). Lo que tiene ahora también se guarda."
                + (store.dirty ? " Los cambios que no has aplicado se perderán." : ""))
        }
        Text("Déjalo desbloqueado y con la pantalla encendida."
            + (store.mayHaveGaps ? " Si tenías huecos libres entre iconos, se cerrarán." : ""))
            .font(Typo.small).foregroundStyle(.secondary).multilineTextAlignment(.center)
            .fixedSize(horizontal: false, vertical: true).padding(.top, 18)
        HStack(spacing: 10) {
            Button { dismiss() } label: { Text("Cancelar").frame(maxWidth: .infinity) }.keyboardShortcut(.cancelAction)
            Button { start() } label: { Text(request == .apply ? "Aplicar" : "Volver a esta").frame(maxWidth: .infinity) }
                .buttonStyle(.borderedProminent).keyboardShortcut(.defaultAction)
        }
        .controlSize(.extraLarge).buttonBorderShape(.capsule).padding(.top, 22)
    }

    private var working: some View {
        VStack(spacing: 22) {
            title("Escribiendo y comprobando…", "No bloquees «\(device)» hasta que termine.")
            ProgressView().progressViewStyle(.linear).padding(.horizontal, 30)
        }
        .padding(.bottom, 10)
    }

    @ViewBuilder private func done(_ result: WriteResult) -> some View {
        title(result.ok ? "Listo" : "No se ha podido",
              result.ok ? result.message.hasPrefix("Restaurado")
                  ? result.message : "«\(device)» ya tiene la pantalla nueva. Míralo." : result.message)
        HStack(spacing: 10) {
            // Quien se arrepiente lo hace ahora, al mirar el móvil: que no tenga que buscar la copia
            if result.ok, request == .apply, let last = store.backups.first {
                Button { store.request = .restore(last) } label: { Text("Volver a la anterior").frame(maxWidth: .infinity) }
            }
            Button { dismiss() } label: { Text(result.ok ? "Hecho" : "Cerrar").frame(maxWidth: .infinity) }
                .buttonStyle(.borderedProminent).keyboardShortcut(.defaultAction)
        }
        .controlSize(.extraLarge).buttonBorderShape(.capsule).padding(.top, 24)
    }

    private func start() {
        phase = .working
        Task { phase = .done(await store.perform(request)) }
    }
}
