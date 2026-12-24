//  Iconos — Copyright © 2026. Todos los derechos reservados.
//  Los tres paneles de ayuda: buscar, ordenar solo y disposiciones guardadas.

import IconosCore
import SwiftUI

// MARK: - buscar

struct Finding: Identifiable, Equatable {
    let id: String
    let name: String
    let place: String
    let entry: Entry
}

/// Como Spotlight: escribes, eliges con las flechas y te lleva al icono.
struct SearchPanel: View {
    @Environment(Store.self) private var store
    @State private var query = ""
    @State private var chosen = 0
    @State private var keys: Any?
    @FocusState private var focused: Bool

    var body: some View {
        let found = store.search(query)
        ZStack(alignment: .top) {
            Color.black.opacity(0.12).ignoresSafeArea().onTapGesture { close() }
            VStack(spacing: 0) {
                HStack(spacing: 12) {
                    Image(systemName: "magnifyingglass").font(.system(size: 19, weight: .medium)).foregroundStyle(.secondary)
                    TextField("Buscar una app o carpeta", text: $query)
                        .textFieldStyle(.plain).font(.system(size: 20))
                        .focused($focused)
                        .onSubmit { go(found) }
                }
                .padding(.horizontal, 18).frame(height: 54)
                if !query.isEmpty {
                    Divider().padding(.horizontal, 14)
                    if found.isEmpty {
                        Text("No hay nada que se llame así.").font(Typo.body).foregroundStyle(.secondary).padding(22)
                    } else {
                        VStack(spacing: 2) {
                            ForEach(Array(found.enumerated()), id: \.element.id) { i, item in row(item, active: i == chosen) }
                        }
                        .padding(8)
                    }
                }
            }
            .frame(width: 480)
            .glass(RoundedRectangle(cornerRadius: 27, style: .continuous))
            .padding(.top, 36)
        }
        .onAppear { focused = true; listen() }
        .onDisappear { if let keys { NSEvent.removeMonitor(keys) } }
        .onChange(of: query) { chosen = 0 }
        .onExitCommand { close() }
        .transition(.opacity.combined(with: .scale(scale: 0.97, anchor: .top)))
    }

    private func row(_ item: Finding, active: Bool) -> some View {
        Button { store.reveal(item.id) } label: {
            HStack(spacing: 12) {
                if let editor = store.editor {
                    ArtView(art: Art.of(item.entry, in: editor, icons: store.icons), size: CGSize(width: 32, height: 32))
                        .background { if case .folder = item.entry { Wallpaper().rounded(ArtView.radius(32)) } }
                }
                Text(item.name).font(Typo.label).lineLimit(1)
                Spacer(minLength: 12)
                Text(item.place).font(Typo.small).foregroundStyle(active ? AnyShapeStyle(.white.opacity(0.85)) : AnyShapeStyle(.secondary)).lineLimit(1)
            }
            .foregroundStyle(active ? AnyShapeStyle(.white) : AnyShapeStyle(.primary))
            .padding(.horizontal, 10).frame(height: 44)
            .background(active ? Color.accentColor : .clear, in: .rect(cornerRadius: 14, style: .continuous))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel("\(item.name), \(item.place)")
    }

    /// Un campo de texto se queda las flechas para mover el cursor; aquí tienen que recorrer la lista.
    private func listen() {
        keys = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { event in
            let count = store.search(query).count
            switch event.keyCode {
            case 125: chosen = min(chosen + 1, max(count - 1, 0))
            case 126: chosen = max(chosen - 1, 0)
            case 53: close()
            default: return event
            }
            return nil
        }
    }

    private func go(_ found: [Finding]) { if found.indices.contains(chosen) { store.reveal(found[chosen].id) } }
    private func close() { withAnimation(Motion.spring) { store.searching = false } }
}

// MARK: - ordenar

extension SortKey {
    var title: String {
        switch self {
        case .name: return "Nombre"
        case .category: return "Categoría"
        case .color: return "Color"
        }
    }

    var symbol: String {
        switch self {
        case .name: return "textformat"
        case .category: return "square.grid.2x2"
        case .color: return "paintpalette"
        }
    }
}

struct SortPanel: View {
    @Environment(Store.self) private var store
    @Environment(\.dismiss) private var dismiss
    @State private var key = SortKey.category
    @State private var keepFirst = true
    @State private var folders = true

    private var pages: Int { store.editor?.board.pages.count ?? 0 }
    private var waiting: Bool { key == .color && store.loadingIcons || key == .category && store.loadingGenres }

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            Text("Ordenar las páginas").font(Typo.heading)
            HStack(spacing: 8) {
                ForEach(SortKey.allCases, id: \.self) { option in
                    Button { withAnimation(Motion.soft) { key = option } } label: {
                        VStack(spacing: 7) {
                            Image(systemName: option.symbol).font(.system(size: 20)).frame(height: 24)
                                .symbolRenderingMode(option == .color ? .multicolor : .monochrome)
                            Text(option.title).font(Typo.small.weight(.medium))
                        }
                        .frame(maxWidth: .infinity).frame(height: 68)
                        .foregroundStyle(key == option ? AnyShapeStyle(Color.accentColor) : AnyShapeStyle(.primary))
                        .background(key == option ? Color.accentColor.opacity(0.16) : Color.primary.opacity(0.05),
                                    in: .rect(cornerRadius: 14, style: .continuous))
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .accessibilityAddTraits(key == option ? .isSelected : [])
                }
            }
            VStack(alignment: .leading, spacing: 9) {
                if pages > 1 { Toggle("Dejar la página 1 como está", isOn: $keepFirst) }
                if key == .category { Toggle("Una carpeta por categoría", isOn: $folders) }
            }
            .toggleStyle(.checkbox).font(Typo.body)
            Text(waiting ? "Un momento: aún estoy leyendo los datos del aparato…"
                : "El Dock y los widgets no se mueven de su página, y tus carpetas se conservan. Se puede deshacer.")
                .font(Typo.small).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            Button {
                store.arrange(Array((keepFirst && pages > 1 ? 1 : 0)..<pages), by: key, grouping: folders)
                dismiss()
            } label: { Text("Ordenar").frame(maxWidth: .infinity) }
                .buttonStyle(.borderedProminent).controlSize(.large).buttonBorderShape(.capsule)
                .keyboardShortcut(.defaultAction).disabled(waiting || pages == 0)
        }
        .padding(20).frame(width: 312)
    }
}

// MARK: - disposiciones

struct LayoutsPanel: View {
    @Environment(Store.self) private var store
    @Environment(\.dismiss) private var dismiss
    @State private var name = ""
    @State private var renaming: String?
    @State private var newName = ""
    @State private var deleting: SavedLayout?

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            Text("Pantallas guardadas").font(Typo.heading)
            if store.layouts.isEmpty {
                Text("Guarda cómo tienes la pantalla ahora («Trabajo», «Vacaciones»…) y vuelve a ella cuando quieras.")
                    .font(Typo.body).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            } else {
                ScrollView {
                    // Una vez para todas las filas: hay que reconstruir la pantalla entera para saberlo
                    let current = store.currentLayout
                    VStack(spacing: 4) { ForEach(store.layouts) { row($0, current: current) } }
                }
                .frame(height: min(CGFloat(store.layouts.count) * 96 - 4, 380))
                .padding(.horizontal, -8)
            }
            HStack(spacing: 8) {
                TextField("Nombre para la de ahora", text: $name).textFieldStyle(.plain).font(Typo.body)
                    .padding(.horizontal, 12).frame(height: 32).background(.primary.opacity(0.07), in: Capsule())
                    .onSubmit(save)
                Button("Guardar", action: save).buttonStyle(.borderedProminent).buttonBorderShape(.capsule)
                    .disabled(name.trimmingCharacters(in: .whitespaces).isEmpty)
            }
            OtherDevices()
        }
        .padding(20).frame(width: 340)
        .onAppear { store.readLayouts() }
        .alert("¿Eliminar «\(deleting?.name ?? "")»?", isPresented: Binding(get: { deleting != nil }, set: { if !$0 { deleting = nil } }),
               presenting: deleting) { layout in
            Button("Eliminar", role: .destructive) { store.delete(layout) }
            Button("Cancelar", role: .cancel) {}
        } message: { _ in Text("Solo se borra lo guardado aquí. El aparato no cambia.") }
    }

    private func save() {
        if store.saveLayout(name) { name = "" }
    }

    private func row(_ layout: SavedLayout, current: String?) -> some View {
        HStack(spacing: 12) {
            LayoutThumb(layout: layout)
            VStack(alignment: .leading, spacing: 3) {
                if renaming == layout.id {
                    TextField("Nombre", text: $newName).textFieldStyle(.plain).font(Typo.strong)
                        .onSubmit { store.rename(layout, to: newName); renaming = nil }
                } else {
                    Text(layout.name).font(Typo.strong).lineLimit(1)
                }
                Text("\(layout.screens.pages.count) \(layout.screens.pages.count == 1 ? "página" : "páginas") · \(layout.date.formatted(.dateTime.day().month().locale(Locale(identifier: "es"))))")
                    .font(Typo.small).foregroundStyle(.secondary)
            }
            Spacer(minLength: 4)
            if current == layout.id {
                Image(systemName: "checkmark").font(.system(size: 12, weight: .bold)).foregroundStyle(Color.accentColor)
                    .help("Es la que ves ahora")
            } else {
                Button("Usar") { store.use(layout); dismiss() }.buttonBorderShape(.capsule).controlSize(.small)
            }
            Menu {
                Button("Actualizar con lo de ahora", systemImage: "arrow.triangle.2.circlepath") { store.update(layout) }
                Button("Cambiar nombre", systemImage: "pencil") { (renaming, newName) = (layout.id, layout.name) }
                Divider()
                Button("Eliminar…", systemImage: "trash", role: .destructive) { deleting = layout }
            } label: {
                Image(systemName: "ellipsis").foregroundStyle(.secondary).frame(width: 22, height: 22).contentShape(Rectangle())
            }
            .menuStyle(.button).buttonStyle(.plain).menuIndicator(.hidden).fixedSize()
            .accessibilityLabel("Opciones de \(layout.name)")
        }
        .padding(8)
    }
}

/// La primera página en miniatura: se reconoce antes por la imagen que por el nombre.
private struct LayoutThumb: View {
    @Environment(Store.self) private var store
    let layout: SavedLayout

    var body: some View {
        let first = Layout.snapshot(Screens(dock: [], pages: Array(layout.screens.pages.prefix(1))), installed: [:])
        let editor = Editor(board: first.board, items: first.items, metrics: store.editor?.metrics ?? Metrics())
        let unit = Unit(scale: 0.13)
        let columns = editor.metrics.columns, rows = editor.metrics.rows
        ZStack(alignment: .topLeading) {
            Wallpaper()
            ForEach(pack(first.board.pages.first ?? [], place: .page(0), columns: columns, editor: editor, unit: unit,
                         origin: CGPoint(x: 2, y: 3))) { spot in
                RoundedRectangle(cornerRadius: 2, style: .continuous).fill(.white.opacity(0.22))
                    .overlay {
                        if case .image(let image) = Art.of(spot.entry, in: editor, icons: store.icons) {
                            Image(nsImage: image).resizable()
                        } else if case .symbol(_, let color) = Art.of(spot.entry, in: editor, icons: store.icons) {
                            RoundedRectangle(cornerRadius: 2, style: .continuous).fill(color.gradient)
                        }
                    }
                    .frame(width: spot.rect.width - unit.side * 2, height: spot.rect.height - (unit.cell.height - unit.icon))
                    .offset(x: spot.rect.minX + unit.side, y: spot.rect.minY)
            }
        }
        .frame(width: CGFloat(columns) * unit.cell.width + 4, height: min(CGFloat(rows) * unit.cell.height + 4, 76), alignment: .topLeading)
        .rounded(6)
        .accessibilityHidden(true)
    }
}
