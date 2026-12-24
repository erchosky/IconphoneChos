//  Iconos — Copyright © 2026. Todos los derechos reservados.
//  Todo lo que flota sobre las páginas: Dock, selección, avisos, Biblioteca y carpeta.

import IconosCore
import SwiftUI

struct DockView<Tile: View>: View {
    let editor: Editor
    let map: DockMap
    @ViewBuilder let tile: (Spot) -> Tile

    var body: some View {
        ZStack(alignment: .topLeading) {
            Color.clear
                .frame(width: map.frame.width, height: map.frame.height)
                .glass(RoundedRectangle(cornerRadius: 30 * map.unit.scale, style: .continuous))
                .contentShape(Rectangle())
                .offset(x: map.frame.minX, y: map.frame.minY)
            ForEach(map.spots) { spot in
                tile(spot).position(x: spot.rect.midX, y: spot.rect.midY)
            }
        }
        .accessibilityElement(children: .contain)
        .accessibilityLabel("Dock, \(editor.board.dock.count) de \(editor.metrics.dockMax)")
    }
}

/// Botón sin caja: solo se ilumina al pasar por encima.
struct BarButton: ButtonStyle {
    @State private var hovering = false
    @Environment(\.isEnabled) private var enabled

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(Typo.label)
            .padding(.horizontal, 12).frame(height: 32)
            .background(.primary.opacity(configuration.isPressed ? 0.16 : hovering && enabled ? 0.09 : 0), in: Capsule())
            .contentShape(Capsule())
            .opacity(enabled ? 1 : 0.4)
            .onHover { hovering = $0 }
    }
}

/// Destinos posibles; los usan la barra y el menú del botón derecho.
struct MoveMenu: View {
    @Environment(Store.self) private var store
    let ids: [String]

    var body: some View {
        Button("Dock", systemImage: "dock.rectangle") { store.move(ids, to: .dock) }
        Divider()
        ForEach(0..<(store.editor?.board.pages.count ?? 0), id: \.self) { i in
            Button("Página \(i + 1)") { store.move(ids, to: .page(i)) }
        }
        Button("Página nueva", systemImage: "plus") { store.moveToNewPage(ids) }
    }
}

struct SelectionBar: View {
    @Environment(Store.self) private var store

    var body: some View {
        let ids = store.selected
        HStack(spacing: 0) {
            Text(ids.count == 1 ? "1 seleccionado" : "\(ids.count) seleccionados")
                .font(Typo.strong).monospacedDigit()
                .contentTransition(.numericText()).padding(.leading, 14).padding(.trailing, 8)
            if ids.count == 1, store.isFolder(ids[0]) {
                Button("Abrir", systemImage: "folder") { store.open(folder: ids[0]) }
            } else {
                Button("Crear carpeta", systemImage: "folder.badge.plus") { store.makeFolder(ids) }
                    .disabled(!store.fitInFolder(ids))
            }
            Menu { MoveMenu(ids: ids) } label: { Label("Mover a", systemImage: "arrow.right.square") }
                .menuStyle(.button).menuIndicator(.hidden).fixedSize()
            Button("Quitar", systemImage: "minus.circle") { store.hide(ids) }
                .help("Quitar de la pantalla: siguen instaladas, en la Biblioteca de apps")
            Button { withAnimation(Motion.spring) { store.selection = [] } } label: {
                Image(systemName: "xmark").font(.system(size: 11, weight: .bold)).foregroundStyle(.secondary)
            }
            .help("Quitar selección (Esc)").accessibilityLabel("Quitar selección")
        }
        .buttonStyle(BarButton())
        .labelStyle(.titleAndIcon)
        .padding(5)
        .glass(Capsule())
        .fixedSize()
        .disabled(store.busy)
        .transition(.scale(scale: 0.9, anchor: .bottom).combined(with: .opacity))
    }
}

struct NoticeView: View {
    @Environment(Store.self) private var store
    let notice: Notice

    var body: some View {
        HStack(spacing: 9) {
            switch notice.style {
            case .working: ProgressView().controlSize(.small)
            case .info: Image(systemName: notice == .hint ? "cursorarrow.click" : "checklist").foregroundStyle(.secondary)
            case .success: Image(systemName: "checkmark.circle.fill").foregroundStyle(.green)
            case .error: Image(systemName: "exclamationmark.triangle.fill").foregroundStyle(.orange)
            }
            Text(notice.text).font(Typo.label).fixedSize(horizontal: false, vertical: true)
            if let action = notice.action {
                Button(action.rawValue) { store.perform(action) }
                    .buttonStyle(.plain).font(Typo.small.weight(.semibold))
                    .padding(.horizontal, 11).frame(height: 26)
                    .background(.primary.opacity(0.12), in: Capsule()).contentShape(Capsule())
                    .padding(.vertical, -3).padding(.trailing, -8)
            }
            if notice.style == .error {
                Button { store.say("") } label: {
                    Image(systemName: "xmark").font(.system(size: 10, weight: .bold)).foregroundStyle(.secondary)
                        .frame(width: 20, height: 20).contentShape(Rectangle())
                }
                .buttonStyle(.plain).accessibilityLabel("Cerrar aviso")
            }
        }
        .padding(.horizontal, 16).padding(.vertical, 10)
        .glass(RoundedRectangle(cornerRadius: 21, style: .continuous))
        .frame(maxWidth: 560)
        .transition(.scale(scale: 0.9, anchor: .bottom).combined(with: .opacity))
    }
}

struct LibraryPanel<Tile: View>: View {
    @Environment(Drag.self) private var drag
    let map: LibraryMap
    let empty: Bool
    let targeted: Bool
    @Binding var search: String
    @ViewBuilder let tile: (Spot) -> Tile
    @Environment(Store.self) private var store
    @State private var position = ScrollPosition(edge: .top)

    var body: some View {
        VStack(spacing: 0) {
            VStack(alignment: .leading, spacing: 10) {
                HStack {
                    VStack(alignment: .leading, spacing: 1) {
                        Text("Biblioteca").font(Typo.heading)
                        Text("Instaladas, pero fuera de la pantalla").font(Typo.small).foregroundStyle(.secondary)
                    }
                    Spacer()
                    Text("\(map.spots.count)").font(Typo.body).foregroundStyle(.secondary).monospacedDigit()
                }
                HStack(spacing: 7) {
                    Image(systemName: "magnifyingglass").foregroundStyle(.secondary)
                    TextField("Buscar", text: $search).textFieldStyle(.plain)
                    if !search.isEmpty {
                        Button { search = "" } label: { Image(systemName: "xmark.circle.fill").foregroundStyle(.secondary) }
                            .buttonStyle(.plain).accessibilityLabel("Borrar búsqueda")
                    }
                }
                .font(Typo.body)
                .padding(.horizontal, 11).frame(height: 32)
                .background(.primary.opacity(0.07), in: Capsule())
            }
            .padding(.horizontal, 18).padding(.top, 16)
            .frame(height: LibraryMap.header, alignment: .top)

            if map.spots.isEmpty {
                Text(empty ? "Todas las apps están en la pantalla. Arrastra aquí las que quieras quitar." : "Ninguna app coincide.")
                    .font(Typo.body).foregroundStyle(.secondary).multilineTextAlignment(.center)
                    .padding(28).frame(maxWidth: .infinity, maxHeight: .infinity)
            } else {
                ScrollView {
                    ZStack(alignment: .topLeading) {
                        Color.clear
                        ForEach(map.spots) { spot in tile(spot).position(x: spot.rect.midX, y: spot.rect.midY) }
                    }
                    .frame(width: LibraryMap.width, height: map.height)
                    .contentShape(Rectangle())
                    .gesture(drag.gesture)
                }
                .scrollPosition($position)
                .onScrollGeometryChange(for: CGFloat.self) { $0.contentOffset.y + $0.contentInsets.top } action: { _, y in
                    drag.map.libraryScroll = y
                }
                .onChange(of: store.cursor, initial: true) { _, id in
                    guard let spot = map.spots.first(where: { $0.id == id }) else { return }
                    position.scrollTo(y: max(0, spot.rect.minY - 60))
                }
            }
        }
        .rounded(Radius.sheet)
        .glass(RoundedRectangle(cornerRadius: Radius.sheet, style: .continuous))
        .overlay {
            if targeted {
                RoundedRectangle(cornerRadius: Radius.sheet, style: .continuous).strokeBorder(Color.accentColor, lineWidth: 3)
            }
        }
    }
}

struct FolderLayer<Tile: View>: View {
    @Environment(Store.self) private var store
    @Environment(Drag.self) private var drag
    let folder: Folder
    let map: FolderMap
    let visible: Bool
    let origin: UnitPoint
    @ViewBuilder let tile: (Spot) -> Tile

    @State private var name = ""
    @State private var grown = false
    @FocusState private var naming: Bool

    var body: some View {
        let open = visible && grown
        ZStack(alignment: .topLeading) {
            Rectangle().fill(.ultraThinMaterial).overlay(Color.black.opacity(0.18))
                .ignoresSafeArea()
                .opacity(open ? 1 : 0)
            ZStack(alignment: .topLeading) {
                ForEach(Array(map.panels.enumerated()), id: \.offset) { _, frame in
                    Color.clear.frame(width: frame.width, height: frame.height)
                        .background { Wallpaper().opacity(0.9) }
                        .rounded(38)
                        .overlay(RoundedRectangle(cornerRadius: 38, style: .continuous).strokeBorder(.white.opacity(0.25)))
                        .shadow(color: .black.opacity(0.25), radius: 30, y: 14)
                        .offset(x: frame.minX, y: frame.minY)
                }
                ForEach(map.spots) { spot in tile(spot).position(x: spot.rect.midX, y: spot.rect.midY) }
            }
            .contentShape(Rectangle())
            .gesture(drag.gesture)
            .scaleEffect(open ? 1 : 0.12, anchor: origin)
            .opacity(open ? 1 : 0)

            TextField("Nombre", text: $name)
                .textFieldStyle(.plain).multilineTextAlignment(.center)
                .font(Typo.display)
                .focused($naming)
                .onSubmit { naming = false; store.rename(folder: folder.id, to: name) }
                .frame(width: 420)
                .position(x: map.bounds.midX, y: map.bounds.minY - 38)
                .opacity(open ? 1 : 0)
                .accessibilityLabel("Nombre de la carpeta")

            HStack(spacing: 0) {
                if !store.selection.isEmpty {
                    Button("Sacar de la carpeta", systemImage: "arrow.up.right.square") { store.takeOutOfFolder(store.selected) }
                }
                Button("Añadir página", systemImage: "plus") { store.addFolderPage(folder.id) }
                    .disabled(folder.pages.contains { $0.isEmpty })
                Button("Listo") { store.closeFolder() }
            }
            .buttonStyle(BarButton()).labelStyle(.titleAndIcon)
            .padding(5).glass(Capsule()).fixedSize()
            .position(x: map.bounds.midX, y: map.bounds.maxY + 44)
            .opacity(open && !drag.active ? 1 : 0)
        }
        .onAppear {
            name = folder.name
            withAnimation(Motion.spring) { grown = true }
            if store.renaming {
                naming = true
                // Con el nombre provisional marcado, basta con empezar a escribir
                Task {
                    try? await Task.sleep(for: .milliseconds(60))
                    NSApp.sendAction(#selector(NSText.selectAll(_:)), to: nil, from: nil)
                }
            }
        }
        .onChange(of: folder.name) { name = $1 }
        .onChange(of: naming) { if !$1 { store.rename(folder: folder.id, to: name) } }
        .onDisappear { store.rename(folder: folder.id, to: name) }
        .onExitCommand { store.closeFolder() }
        .transition(.opacity)
    }
}

struct TileMenu: View {
    @Environment(Store.self) private var store
    let id: String

    var body: some View {
        let ids = store.group(with: id)
        if ids.count > 1 { Text("\(ids.count) seleccionados") }
        if ids.count == 1, store.isFolder(id) {
            Button("Abrir carpeta", systemImage: "folder") { store.open(folder: id) }
        }
        if store.fitInFolder(ids) {
            Button("Crear carpeta", systemImage: "folder.badge.plus") { store.makeFolder(ids) }
        }
        Menu("Mover a", systemImage: "arrow.right.square") { MoveMenu(ids: ids) }
        Divider()
        Button("Quitar de la pantalla", systemImage: "minus.circle") { store.hide(ids) }
    }
}

struct EmptyStage: View {
    @Environment(Store.self) private var store

    var body: some View {
        VStack(spacing: 18) {
            if store.connecting, !store.busy {
                steps
            } else if store.busy || store.notice == nil {
                Image(systemName: store.device?.symbol ?? "iphone")
                    .font(.system(size: 64, weight: .ultraLight)).foregroundStyle(.secondary)
                    .symbolEffect(.pulse, options: .repeating)
                Text(store.notice?.text ?? " ").font(Typo.heading).foregroundStyle(.secondary)
            } else {
                Image(systemName: "iphone.and.arrow.forward")
                    .font(.system(size: 64, weight: .ultraLight)).foregroundStyle(Color.accentColor)
                VStack(spacing: 8) {
                    Text(store.device.map { "No se pudo leer «\($0.name)»" } ?? "Algo no ha ido bien")
                        .font(Typo.display)
                    Text(store.notice?.text ?? "").font(Typo.body).foregroundStyle(.secondary)
                        .multilineTextAlignment(.center).frame(maxWidth: 380)
                }
                Button("Reintentar") { Task { await store.refresh() } }
                    .buttonStyle(.borderedProminent).controlSize(.extraLarge).buttonBorderShape(.capsule)
            }
        }
        .padding(.bottom, 40)
    }

    /// Autorizar el ordenador es una secuencia de verdad: por eso va numerada.
    @ViewBuilder private var steps: some View {
        Image(systemName: "iphone.and.arrow.forward")
            .font(.system(size: 64, weight: .ultraLight)).foregroundStyle(Color.accentColor)
        Text(store.choices.isEmpty ? "Conecta tu iPhone o iPad" : "Falta autorizar este ordenador").font(Typo.display)
        VStack(alignment: .leading, spacing: 16) {
            step(1, "Enchúfalo con el cable", "Solo la primera vez; después vale el Wi-Fi")
            step(2, "Desbloquéalo", "Con tu código, Face ID o Touch ID")
            step(3, "Pulsa «Confiar»", "El aviso sale en la pantalla del aparato")
        }
        HStack(spacing: 9) {
            ProgressView().controlSize(.small)
            Text("En cuanto lo detecte, seguirá solo.").font(Typo.body)
        }
        .padding(.top, 6)
    }

    private func step(_ number: Int, _ title: String, _ detail: String) -> some View {
        HStack(spacing: 14) {
            Text("\(number)").font(Typo.strong).foregroundStyle(Color.accentColor)
                .frame(width: 30, height: 30).background(Color.accentColor.opacity(0.16), in: Circle())
            VStack(alignment: .leading, spacing: 2) {
                Text(title).font(Typo.heading)
                Text(detail).font(Typo.small).foregroundStyle(.secondary)
            }
        }
        .accessibilityElement(children: .combine)
    }
}
