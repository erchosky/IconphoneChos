//  Iconos — Copyright © 2026. Todos los derechos reservados.
//  Un solo gesto para todo el lienzo: clic, arrastrar iconos y seleccionar con recuadro.
//  No depende de la vista del icono, así que se puede cruzar páginas, Dock y carpetas.

import AppKit
import IconosCore
import SwiftUI

/// Lo que hay dibujado ahora mismo, en coordenadas del lienzo.
@MainActor
final class StageMap {
    var board = BoardMap()
    var boardScroll: CGFloat = 0
    var dock = DockMap()
    var folder: FolderMap?
    var library: LibraryMap?
    var libraryFrame = CGRect.zero   // zona de iconos
    var libraryPanel = CGRect.zero   // panel entero
    var libraryScroll: CGFloat = 0
    var size = CGSize.zero

    enum Hit {
        case tile(Spot)       // rect ya en coordenadas del lienzo
        case surface(Place)
        case newPage
        case library
        case caption
        case outsideFolder
        case empty
    }

    func onStage(_ spot: Spot) -> Spot {
        var copy = spot
        switch spot.place {
        case .page: copy.rect.origin.y -= boardScroll
        case .library: copy.rect = copy.rect.offsetBy(dx: libraryFrame.minX, dy: libraryFrame.minY - libraryScroll)
        default: break
        }
        return copy
    }

    func spots(in place: Place) -> [Spot] {
        switch place {
        case .page: return board.spots.filter { $0.place == place }.map(onStage)
        case .dock: return dock.spots
        case .folder: return folder?.spots.filter { $0.place == place } ?? []
        case .library: return library?.spots.map(onStage) ?? []
        }
    }

    func hit(_ point: CGPoint) -> Hit {
        if let folder {
            if let spot = folder.spots.first(where: { $0.rect.contains(point) }) { return .tile(spot) }
            if let i = folder.panels.firstIndex(where: { $0.contains(point) }), let id = folder.spots.first?.place.folderID ?? openID {
                return .surface(.folder(id, i))
            }
            return folder.bounds.insetBy(dx: -24, dy: -24).contains(point) ? .caption : .outsideFolder
        }
        if library != nil, libraryPanel.contains(point) {
            if libraryFrame.contains(point),
               let spot = library?.spots.map(onStage).first(where: { $0.rect.contains(point) }) { return .tile(spot) }
            return .library
        }
        if dock.frame.insetBy(dx: -8, dy: -8).contains(point) {
            if let spot = dock.spots.first(where: { $0.rect.contains(point) }) { return .tile(spot) }
            return .surface(.dock)
        }
        let inside = CGPoint(x: point.x, y: point.y + boardScroll)
        if let spot = board.spots.first(where: { $0.rect.contains(inside) }) { return .tile(onStage(spot)) }
        if let i = board.pages.firstIndex(where: { $0.contains(inside) }) { return .surface(.page(i)) }
        if board.newPage.contains(inside) { return .newPage }
        let captions = board.pages.map { CGRect(x: $0.minX, y: $0.minY - BoardMap.caption, width: $0.width, height: BoardMap.caption) }
        return captions.contains { $0.contains(inside) } ? .caption : .empty
    }

    var openID: String?
}

private extension Place {
    var folderID: String? {
        if case .folder(let id, _) = self { return id }
        return nil
    }
}

@MainActor @Observable
final class Drag {
    enum Target: Equatable {
        case none
        case insert(Place, String?)
        case into(String)     // soltar dentro de una carpeta
        case merge(String)    // crear carpeta con ese icono
        case newPage
        case library
        case refused(String)
    }

    private(set) var active = false
    private(set) var location = CGPoint.zero
    private(set) var ids: [String] = []
    private(set) var target = Target.none
    private(set) var marquee: CGRect?
    /// Velocidad de desplazamiento al acercarse a un borde
    private(set) var edge: CGFloat = 0
    /// Carpeta de la que se ha salido arrastrando: su vista sigue viva para no cortar el gesto
    private(set) var heldFolder: String?

    @ObservationIgnored let map = StageMap()
    @ObservationIgnored private unowned let store: Store
    @ObservationIgnored private var placed = Target.none
    @ObservationIgnored private var pending: Target?
    @ObservationIgnored private var timer: Task<Void, Never>?
    @ObservationIgnored private var cancelled = false
    @ObservationIgnored private var baseSelection = Set<String>()

    init(store: Store) { self.store = store }

    var gesture: some Gesture {
        DragGesture(minimumDistance: 0, coordinateSpace: .named("stage"))
            .onChanged { self.changed($0) }
            .onEnded { self.ended($0) }
    }

    private func changed(_ value: DragGesture.Value) {
        if cancelled || store.busy || store.editor == nil { return }
        if !active && marquee == nil {
            guard hypot(value.translation.width, value.translation.height) >= 5 else { return }
            switch map.hit(value.startLocation) {
            case .tile(let spot): lift(spot.id)
            case .empty, .surface(.page), .newPage:
                let keep = !NSEvent.modifierFlags.isDisjoint(with: [.shift, .command])
                baseSelection = keep ? store.selection : []
            default: return
            }
        }
        if active {
            location = value.location
            track()
        } else {
            select(from: value.startLocation, to: value.location)
        }
    }

    private func ended(_ value: DragGesture.Value) {
        defer { reset() }
        if cancelled { return }
        if active {
            location = value.location
            track()
            return drop()
        }
        if marquee == nil { click(value.location) }
    }

    /// Esc: todo vuelve a su sitio aunque el botón del ratón siga pulsado.
    func cancel() {
        guard active || marquee != nil else { return }
        reset()
        cancelled = true
    }

    private func reset() {
        timer?.cancel()
        pending = nil
        placed = .none
        cancelled = false
        edge = 0
        marquee = nil
        heldFolder = nil
        withAnimation(Motion.spring) {
            active = false
            target = .none
            ids = []
            store.lifted = []
            store.preview = nil
        }
    }

    // MARK: clic y recuadro

    private func click(_ point: CGPoint) {
        guard store.editor != nil, !store.busy else { return }
        switch map.hit(point) {
        case .tile(let spot):
            withAnimation(Motion.spring) { store.click(spot.id) }
            if NSApp.currentEvent?.clickCount == 2 { store.open(folder: spot.id) }
        case .newPage: store.newPage()
        case .outsideFolder: store.closeFolder()
        case .caption: break
        case .empty, .surface, .library:
            if NSEvent.modifierFlags.isDisjoint(with: [.shift, .command]) {
                withAnimation(Motion.spring) { store.selection = [] }
            }
        }
    }

    private func select(from start: CGPoint, to end: CGPoint) {
        let rect = CGRect(x: min(start.x, end.x), y: min(start.y, end.y), width: abs(start.x - end.x), height: abs(start.y - end.y))
        marquee = rect
        let inside = rect.offsetBy(dx: 0, dy: map.boardScroll)
        let touched = map.board.spots.filter { $0.rect.insetBy(dx: 12, dy: 12).intersects(inside) }.map(\.id)
        let new = baseSelection.union(touched)
        if new != store.selection { store.selection = new }
    }

    // MARK: arrastrar

    private func lift(_ id: String) {
        store.touched = true
        ids = store.group(with: id)
        if store.notice?.style != .working { store.say("") }
        heldFolder = store.openFolder
        NSHapticFeedbackManager.defaultPerformer.perform(.alignment, performanceTime: .now)
        withAnimation(Motion.spring) {
            active = true
            store.lifted = Set(ids)
        }
    }

    /// El lienzo se ha desplazado bajo el ratón: recalcular dónde caería.
    func refresh() { if active { track() } }

    private func track() {
        scrollNearEdges()
        switch map.hit(location) {
        case .tile(let spot) where store.lifted.contains(spot.id):
            schedule(placed)
        case .tile(let spot):
            if spot.place == .library { return schedule(.library) }
            let icon = spot.rect.insetBy(dx: spot.rect.width * 0.27, dy: spot.rect.height * 0.2)
            if icon.contains(location), store.fitInFolder(ids), case .page = spot.place {
                if store.isFolder(spot.id) { return schedule(.into(spot.id)) }
                // Hay que pararse encima: así pasar por encima solo recoloca
                if store.fitInFolder([spot.id]) { return schedule(.merge(spot.id), after: 0.45) }
            } else if icon.contains(location), store.fitInFolder(ids), store.isFolder(spot.id) {
                return schedule(.into(spot.id))
            }
            schedule(.insert(spot.place, before(in: spot.place)), after: 0.07)
        case .surface(let place): schedule(.insert(place, before(in: place)), after: 0.07)
        case .newPage: schedule(.newPage)
        case .library: schedule(.library)
        case .outsideFolder:
            // Salir de la carpeta arrastrando, como en iOS
            withAnimation(Motion.spring) { store.openFolder = nil }
            // Sin esperar a que se redibuje: el ratón puede haber llegado ya a otra página
            map.folder = nil
            map.openID = nil
            track()
        case .caption, .empty: schedule(placed)
        }
    }

    /// Delante de qué icono caería, en orden de lectura.
    private func before(in place: Place) -> String? {
        map.spots(in: place).first { spot in
            if store.lifted.contains(spot.id) { return false }
            if place == .dock { return location.x < spot.rect.midX }
            return location.y < spot.rect.minY || (location.y <= spot.rect.maxY && location.x < spot.rect.midX)
        }?.id
    }

    private func schedule(_ wanted: Target, after delay: Double = 0) {
        if wanted == target {
            timer?.cancel()
            pending = nil
            // Quieto sobre una carpeta un rato: se abre para soltar dentro
            if case .into(let id) = wanted { springOpen(id) }
            return
        }
        if wanted == pending { return }
        timer?.cancel()
        pending = wanted
        if delay == 0 { return settle(wanted) }
        timer = Task {
            try? await Task.sleep(for: .seconds(delay))
            if !Task.isCancelled { settle(wanted) }
        }
    }

    private func springOpen(_ id: String) {
        timer = Task {
            try? await Task.sleep(for: .seconds(0.9))
            if Task.isCancelled || !active || target != .into(id) { return }
            withAnimation(Motion.spring) { store.openFolder = id }
        }
    }

    private func settle(_ wanted: Target) {
        pending = nil
        guard active, var copy = store.editor else { return }
        switch wanted {
        case .insert(let place, let next):
            if let why = copy.move(ids, to: place, before: next, open: store.openFolder) {
                withAnimation(Motion.spring) { store.preview = nil; target = .refused(why) }
                return
            }
            placed = wanted
            withAnimation(Motion.spring) { store.preview = copy; target = wanted }
        case .library:
            let why = copy.move(ids, to: .library)
            withAnimation(Motion.spring) { target = why.map { .refused($0) } ?? .library }
        case .into, .merge, .newPage, .none, .refused:
            if case .merge = wanted { NSHapticFeedbackManager.defaultPerformer.perform(.levelChange, performanceTime: .now) }
            withAnimation(Motion.spring) { target = wanted }
            if case .into(let id) = wanted { springOpen(id) }
        }
    }

    private func drop() {
        // Si se suelta antes de que termine la espera, cuenta donde está el ratón.
        // Pasar deprisa por encima de un icono coloca delante o detrás; no crea una carpeta.
        timer?.cancel()
        switch pending {
        case .insert?: settle(pending!)
        case .merge(let id)?:
            if let place = store.shown?.place(of: id) { settle(.insert(place, before(in: place))) }
        default: break
        }
        let ids = self.ids
        switch target {
        case .insert(let place, let next): store.move(ids, to: place, before: next)
        case .into(let id):
            let last = max((store.editor?.folder(id)?.pages.count ?? 1) - 1, 0)
            if store.move(ids, to: .folder(id, last)) { store.selection = [] }
        case .merge(let id): store.makeFolder([id] + ids)
        case .newPage: store.moveToNewPage(ids)
        case .library: store.hide(ids)
        case .refused(let why): store.say(why, .error)
        case .none: break
        }
        if store.openFolder == nil, heldFolder != nil { store.selection = [] }
    }

    private func scrollNearEdges() {
        let top = location.y, bottom = map.dock.frame.minY - location.y
        let overDock = map.dock.frame.insetBy(dx: -20, dy: -20).contains(location) || map.libraryPanel.contains(location)
        if store.openFolder != nil || overDock { edge = 0 }
        else if top < 50 { edge = -min(14, (50 - top) / 4) }
        else if bottom < 40 { edge = min(14, (40 - bottom) / 4) }
        else { edge = 0 }
    }
}
