//  Iconos — Copyright © 2026. Todos los derechos reservados.
//  El lienzo: páginas, Dock, Biblioteca, carpeta abierta y lo que se está arrastrando.

import IconosCore
import SwiftUI

struct StageView: View {
    @Environment(Store.self) private var store
    @Environment(Drag.self) private var drag
    @State private var position = ScrollPosition(edge: .top)
    @State private var search = ""
    @FocusState private var focused: Bool

    private static let bottom: CGFloat = 138

    var body: some View {
        GeometryReader { proxy in
            if let editor = store.shown {
                stage(editor, size: proxy.size)
            } else {
                EmptyStage().frame(maxWidth: .infinity, maxHeight: .infinity)
            }
        }
    }

    private func stage(_ editor: Editor, size: CGSize) -> some View {
        let area = CGSize(width: size.width - (store.showLibrary ? LibraryMap.width + 12 : 0), height: size.height)
        let board = BoardMap(editor: editor, area: area, bottom: Self.bottom, zoom: store.zoom)
        let dock = DockMap(editor: editor, area: area)
        let library = store.showLibrary ? LibraryMap(editor: editor, search: search) : nil
        let folderID = store.openFolder ?? drag.heldFolder
        let folder = folderID.flatMap { editor.folder($0) }
        let folderMap = folder.map { FolderMap(editor: editor, folder: $0, area: size) }

        // El gesto pregunta aquí qué hay debajo del ratón
        let map = drag.map
        map.size = size
        map.board = board
        map.dock = dock
        map.library = library
        map.folder = store.openFolder == nil ? nil : folderMap
        map.openID = store.openFolder
        map.libraryPanel = library == nil ? .zero
            : CGRect(x: size.width - LibraryMap.width - 12, y: 0, width: LibraryMap.width, height: size.height - 12)
        map.libraryFrame = CGRect(x: map.libraryPanel.minX, y: LibraryMap.header, width: LibraryMap.width,
                                  height: max(0, map.libraryPanel.height - LibraryMap.header))

        return ZStack(alignment: .topLeading) {
            boardLayer(editor, board, size: size).accessibilityHidden(store.openFolder != nil)

            DockView(editor: editor, map: dock, tile: { tile($0, editor, dock.unit, showName: false) })
                .gesture(drag.gesture)
                .accessibilityHidden(store.openFolder != nil)

            bars(editor).frame(width: area.width, height: size.height - (size.height - dock.frame.minY) - 14, alignment: .bottom)

            if let library {
                LibraryPanel(map: library, empty: editor.board.library.isEmpty, targeted: drag.target == .library, search: $search) {
                    tile($0, editor, LibraryMap.unit, onWallpaper: false)
                }
                .frame(width: LibraryMap.width, height: map.libraryPanel.height)
                .offset(x: map.libraryPanel.minX)
                .transition(.move(edge: .trailing).combined(with: .opacity))
            }

            if let folder, let folderMap {
                FolderLayer(folder: folder, map: folderMap, visible: store.openFolder != nil,
                            origin: origin(of: folder.id, board, dock, size)) { tile($0, editor, folderMap.unit) }
                    .id(folder.id)
            }

            if let rect = drag.marquee {
                RoundedRectangle(cornerRadius: 6, style: .continuous).fill(Color.accentColor.opacity(0.16))
                    .overlay(RoundedRectangle(cornerRadius: 6, style: .continuous).strokeBorder(Color.accentColor.opacity(0.7)))
                    .frame(width: rect.width, height: rect.height).offset(x: rect.minX, y: rect.minY)
                    .allowsHitTesting(false)
            }
            LiftedLayer(unit: board.unit)
            if store.searching { SearchPanel() }
        }
        .coordinateSpace(.named("stage"))
        .focusable()
        .focusEffectDisabled()
        .focused($focused)
        .onKeyPress(phases: [.down, .repeat]) { key(press: $0, board, folderMap) }
        .onAppear { focused = true }
        .onChange(of: store.selection) { if store.openFolder == nil { focused = true } }
        .onChange(of: store.openFolder) { if $1 == nil { focused = true } }
        .onChange(of: store.searching) { if !$1 { focused = true } }
        .onChange(of: store.revealed) { _, id in
            guard let id else { return }
            if let rect = board.spots.first(where: { $0.id == id })?.rect { center(rect) }
            store.revealed = nil
        }
        .gesture(MagnifyGesture().onChanged { zoom(by: $0.magnification) }.onEnded { _ in pinch = nil })
        .task(id: drag.edge != 0) { await scrollWhileDragging() }
    }

    // MARK: páginas

    /// En qué tramo del lienzo se está, en cuartos de pantalla.
    @State private var stretch = 0

    /// Solo se dibuja lo que está a la vista y un poco más: mantener vivos los iconos de todas las páginas es
    /// lo que más tarda en cada cambio. Con VoiceOver se dibuja todo, para que pueda recorrerlo.
    private func visible(_ size: CGSize) -> (CGRect) -> Bool {
        if NSWorkspace.shared.isVoiceOverEnabled { return { _ in true } }
        let quarter = size.height / 4, top = CGFloat(stretch - 1) * quarter, bottom = CGFloat(stretch + 6) * quarter
        return { $0.maxY > top && $0.minY < bottom }
    }

    private func boardLayer(_ editor: Editor, _ map: BoardMap, size: CGSize) -> some View {
        let visible = visible(size)
        return ScrollView {
            ZStack(alignment: .topLeading) {
                Color.clear
                ForEach(Array(map.pages.enumerated()).filter { visible($0.element) }, id: \.offset) { i, frame in
                    PageView(index: i, count: map.pages.count, free: editor.metrics.pageCapacity - editor.used(editor.board.pages[i]),
                             corner: map.corner)
                        .equatable()
                        .frame(width: frame.width, height: frame.height + BoardMap.caption)
                        .offset(x: frame.minX, y: frame.minY - BoardMap.caption)
                }
                NewPageView(corner: map.corner, targeted: drag.target == .newPage)
                    .frame(width: map.newPage.width, height: map.newPage.height)
                    .offset(x: map.newPage.minX, y: map.newPage.minY)
                ForEach(map.spots.filter { visible($0.rect) }) { spot in
                    tile(spot, editor, map.unit)
                        .position(x: spot.rect.midX, y: spot.rect.midY)
                }
            }
            .frame(width: size.width, height: max(map.height, size.height), alignment: .topLeading)
            .contentShape(Rectangle())
            .gesture(drag.gesture)
        }
        .scrollPosition($position)
        .onScrollGeometryChange(for: CGFloat.self) { $0.contentOffset.y + $0.contentInsets.top } action: { _, y in
            drag.map.boardScroll = y
            let now = Int(max(0, y) / max(1, size.height / 4))
            if now != stretch { stretch = now }
        }
    }

    private func tile(_ spot: Spot, _ editor: Editor, _ unit: Unit, showName: Bool = true, onWallpaper: Bool = true) -> some View {
        let id = spot.id
        var name = editor.items[id]?.name ?? "", badge: String?
        if case .folder(let folder) = spot.entry { name = folder.name }
        switch editor.items[id]?.kind {
        case .extra: badge = "2º"
        case .webclip: badge = "web"
        default: break
        }
        let mark: TileView.Mark = drag.target == .into(id) ? .folder : drag.target == .merge(id) ? .merge : .none
        return TileCell(id: id, tile: TileView(
            name: name, art: Art.of(spot.entry, in: editor, icons: store.icons), unit: unit, size: spot.rect.size,
            badge: badge, selected: store.selection.contains(id), lifted: store.lifted.contains(id),
            focused: store.cursor == id, bouncing: store.bouncing == id, mark: mark, showName: showName, onWallpaper: onWallpaper))
            .equatable()
            .transition(.scale(scale: 0.6).combined(with: .opacity))
    }

    private func bars(_ editor: Editor) -> some View {
        VStack(spacing: 10) {
            Spacer(minLength: 0)
            if let notice = store.visibleNotice, store.request == nil { NoticeView(notice: notice) }
            if !store.selection.isEmpty, store.openFolder == nil, !drag.active, drag.marquee == nil { SelectionBar() }
        }
        .frame(maxWidth: .infinity)
    }

    /// De dónde sale la carpeta al abrirse: su propio icono.
    private func origin(of id: String, _ board: BoardMap, _ dock: DockMap, _ size: CGSize) -> UnitPoint {
        var rect = dock.spots.first { $0.id == id }?.rect
        if rect == nil { rect = board.spots.first { $0.id == id }?.rect.offsetBy(dx: 0, dy: -drag.map.boardScroll) }
        guard let rect, size.width > 0, size.height > 0 else { return .center }
        return UnitPoint(x: rect.midX / size.width, y: rect.midY / size.height)
    }

    // MARK: zoom, desplazamiento y teclado

    @State private var pinch: Double?

    private func zoom(by magnification: CGFloat) {
        let base = pinch ?? store.zoom
        pinch = base
        store.zoom = min(max(base * magnification, 0.5), 2)
    }

    private func scrollWhileDragging() async {
        while drag.edge != 0, !Task.isCancelled {
            let map = drag.map
            let y = min(max(map.boardScroll + drag.edge, 0), max(0, map.board.height - map.size.height))
            position.scrollTo(y: y)
            drag.refresh()
            try? await Task.sleep(for: .milliseconds(16))
        }
    }

    private func key(press: KeyPress, _ board: BoardMap, _ folder: FolderMap?) -> KeyPress.Result {
        let spots = store.openFolder == nil ? board.spots : folder?.spots ?? []
        switch press.key {
        case .escape:
            if drag.active || drag.marquee != nil { drag.cancel() }
            else if store.openFolder != nil { store.closeFolder() }
            else { withAnimation(Motion.spring) { store.selection = []; store.cursor = nil } }
        case .leftArrow: step(-1, 0, spots)
        case .rightArrow: step(1, 0, spots)
        case .upArrow: step(0, -1, spots)
        case .downArrow: step(0, 1, spots)
        case .space:
            guard let id = store.cursor else { return .ignored }
            withAnimation(Motion.spring) { store.click(id) }
            store.cursor = id
        case .return:
            guard let id = store.cursor ?? (store.selection.count == 1 ? store.selection.first : nil), store.isFolder(id)
            else { return .ignored }
            store.open(folder: id)
        case .delete, .deleteForward:
            let ids = store.selected
            if ids.isEmpty { return .ignored }
            store.hide(ids)
        default:
            guard press.characters == "a", press.modifiers == .command else { return .ignored }
            withAnimation(Motion.spring) { store.selectAll() }
        }
        return .handled
    }

    /// Salta al icono más cercano en esa dirección.
    private func step(_ dx: CGFloat, _ dy: CGFloat, _ spots: [Spot]) {
        guard let here = spots.first(where: { $0.id == store.cursor })?.rect else {
            store.cursor = (spots.first { store.selection.contains($0.id) } ?? spots.first)?.id
            return
        }
        func cost(_ rect: CGRect) -> CGFloat? {
            let x = rect.midX - here.midX, y = rect.midY - here.midY
            let ahead = x * dx + y * dy, aside = abs(x * dy) + abs(y * dx)
            return ahead > 4 && ahead > aside * 0.4 ? ahead + aside * 2.5 : nil
        }
        let next = spots.compactMap { spot in cost(spot.rect).map { (spot, $0) } }.min { $0.1 < $1.1 }?.0
        guard let next else { return }
        store.cursor = next.id
        if store.openFolder != nil { return }
        let map = drag.map, visible = map.boardScroll...(map.boardScroll + map.size.height - Self.bottom)
        if !visible.contains(next.rect.minY - 40) || !visible.contains(next.rect.maxY) {
            center(next.rect)
        }
    }

    private func center(_ rect: CGRect) {
        let map = drag.map, room = map.size.height - Self.bottom
        withAnimation(Motion.spring) {
            position.scrollTo(y: min(max(rect.midY - room / 2, 0), max(0, map.board.height - map.size.height)))
        }
    }
}

/// Aparte para que mover el ratón no obligue a recalcular todo el lienzo.
private struct LiftedLayer: View {
    @Environment(Store.self) private var store
    @Environment(Drag.self) private var drag
    let unit: Unit

    var body: some View {
        if drag.active, let editor = store.editor {
            let entries = drag.ids.prefix(3).map { id in editor.folder(id).map { Entry.folder($0) } ?? .item(id) }
            let refused = { if case .refused = drag.target { return true } else { return false } }()
            LiftedStack(arts: entries.map { Art.of($0, in: editor, icons: store.icons) }, count: drag.ids.count,
                        unit: Unit(scale: max(unit.scale, 0.75)), refused: refused)
                .position(drag.location)
                .allowsHitTesting(false)
                .transition(.scale(scale: 0.85).combined(with: .opacity))
        }
    }
}

/// Un icono con su menú y su accesibilidad. Todo va dentro de la comparación: si por fuera cambia otra cosa
/// (un aviso, la selección de otro icono), este no se rehace. Con 385 iconos es la diferencia entre ir fluido o no.
private struct TileCell: View, Equatable {
    @Environment(Store.self) private var store
    let id: String
    let tile: TileView

    nonisolated static func == (a: TileCell, b: TileCell) -> Bool { a.id == b.id && a.tile == b.tile }

    var body: some View {
        tile.equatable()
            .help(tile.showName ? "" : tile.name)
            .contextMenu { TileMenu(id: id).environment(store) }
            .accessibilityElement()
            .accessibilityLabel(tile.name)
            .accessibilityAddTraits(tile.selected ? [.isButton, .isSelected] : .isButton)
            .accessibilityAction { store.click(id) }
            .accessibilityAction(named: "Abrir carpeta") { store.open(folder: id) }
    }
}

struct PageView: View, Equatable {
    @Environment(Store.self) private var store
    let index: Int
    let count: Int
    let free: Int
    let corner: CGFloat
    @State private var hovering = false

    nonisolated static func == (a: PageView, b: PageView) -> Bool {
        a.index == b.index && a.count == b.count && a.free == b.free && a.corner == b.corner
    }

    var body: some View {
        VStack(spacing: 0) {
            HStack(spacing: 6) {
                Text("Página \(index + 1)").font(Typo.strong)
                Text(free > 0 ? "\(free) \(free == 1 ? "hueco" : "huecos")" : "Llena")
                    .font(Typo.small).foregroundStyle(.secondary).monospacedDigit()
                    .contentTransition(.numericText())
                Spacer()
                Menu {
                    Button("Seleccionar todo", systemImage: "checkmark.circle") {
                        withAnimation(Motion.spring) { store.select(page: index) }
                    }
                    Menu("Ordenar esta página", systemImage: "wand.and.stars") {
                        ForEach(SortKey.allCases, id: \.self) { key in
                            Button("Por \(key.title.lowercased())", systemImage: key.symbol) { store.arrange([index], by: key) }
                        }
                    }
                    Divider()
                    Button("Mover página antes", systemImage: "arrow.left") { store.shift(page: index, by: -1) }.disabled(index == 0)
                    Button("Mover página después", systemImage: "arrow.right") { store.shift(page: index, by: 1) }
                        .disabled(index == count - 1)
                } label: {
                    Image(systemName: "ellipsis").font(Typo.strong).foregroundStyle(.secondary)
                        .frame(width: 26, height: 22).contentShape(Rectangle())
                }
                .menuStyle(.button).buttonStyle(.plain).menuIndicator(.hidden).fixedSize()
                .opacity(hovering ? 1 : 0.45)
                .help("Opciones de la página")
                .accessibilityLabel("Opciones de la página \(index + 1)")
            }
            .padding(.leading, 12).padding(.trailing, 6)
            .frame(height: BoardMap.caption)
            .contentShape(Rectangle())
            .onHover { inside in withAnimation(Motion.soft) { hovering = inside } }

            Wallpaper()
                .rounded(corner)
                .overlay(RoundedRectangle(cornerRadius: corner, style: .continuous).strokeBorder(.white.opacity(0.2), lineWidth: 1))
                .shadow(color: .black.opacity(0.2), radius: 18, y: 9)
        }
    }
}

struct NewPageView: View {
    @Environment(Store.self) private var store
    let corner: CGFloat
    let targeted: Bool
    @State private var hovering = false

    var body: some View {
        VStack(spacing: 10) {
            Image(systemName: "plus").font(.system(size: 26, weight: .medium))
            Text(targeted ? "Suelta para crearla" : "Nueva página").font(Typo.label)
        }
        .foregroundStyle(targeted ? AnyShapeStyle(Color.accentColor) : AnyShapeStyle(.secondary))
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(targeted ? Color.accentColor.opacity(0.16) : .primary.opacity(hovering ? 0.05 : 0),
                    in: .rect(cornerRadius: corner, style: .continuous))
        // Solo el contorno: que no pese como una página de verdad
        .overlay(RoundedRectangle(cornerRadius: corner, style: .continuous)
            .strokeBorder(targeted ? Color.accentColor : .primary.opacity(0.2), style: StrokeStyle(lineWidth: 1.5, dash: [5, 5])))
        .onHover { inside in withAnimation(Motion.soft) { hovering = inside } }
        .scaleEffect(targeted ? 1.015 : 1)
        .accessibilityElement(children: .combine)
        .accessibilityAddTraits(.isButton)
        .accessibilityAction { store.newPage() }
    }
}
