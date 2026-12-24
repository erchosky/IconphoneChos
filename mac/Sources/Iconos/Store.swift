//  Iconos — Copyright © 2026. Todos los derechos reservados.
//  Estado de la app: aparatos, edición con deshacer y escritura. No dibuja nada.
//  Lo que no lleva `private` lo usa también Store+Tools.swift; las vistas solo deben leerlo.

import AppKit
import IconosCore
import SwiftUI

struct DeviceChoice: Identifiable, Equatable {
    let id: String
    let name: String
    let detail: String
    /// Falso si aún no se ha pulsado «Confiar» en él (o está bloqueado).
    var authorized = true

    var symbol: String {
        "\(name) \(detail)".localizedCaseInsensitiveContains("ipad") ? "ipad" : "iphone"
    }
}

struct Notice: Equatable {
    enum Style { case info, working, success, error }
    /// Lo que más probablemente se quiera hacer después.
    enum Action: String { case undo = "Deshacer", review = "Revisar" }
    let text: String
    let style: Style
    var action: Action?

    /// Lo primero que ve quien no conoce la app; se va para siempre con el primer clic o arrastre.
    static let hint = Notice(text: "Haz clic para elegir iconos y arrástralos a donde quieras.", style: .info)
}

/// Lo que se le pide al aparato y está pendiente de confirmar en la hoja.
enum WriteRequest: Identifiable, Equatable {
    case apply
    case restore(String)

    var id: String {
        switch self {
        case .apply: return "apply"
        case .restore(let name): return name
        }
    }
}

/// Hojas de herramientas que no escriben la pantalla.
enum ToolSheet: String, Identifiable {
    case space, share
    var id: String { rawValue }
}

struct WriteResult: Equatable {
    let ok: Bool
    let message: String
}

enum Motion {
    static var reduced: Bool { NSWorkspace.shared.accessibilityDisplayShouldReduceMotion }
    static var spring: Animation? { reduced ? nil : .spring(response: 0.36, dampingFraction: 0.82) }
    static var soft: Animation { .easeOut(duration: reduced ? 0.12 : 0.22) }
}

@MainActor @Observable
final class Store {
    private(set) var choices: [DeviceChoice] = []
    private(set) var serial = ""
    private(set) var editor: Editor?
    private(set) var icons: [String: NSImage] = [:]
    /// El fondo del aparato, si se deja leer. Solo en memoria: puede ser una foto personal.
    private(set) var wallpaper: CGImage?
    private(set) var loadingIcons = false
    private(set) var loadingGenres = false
    var layouts: [SavedLayout] = []
    /// Guardadas desde otros aparatos, para pasar su orden a este.
    var foreign: [SavedLayout] = []
    /// Apps instaladas desde la última vez que se dieron por vistas.
    var newApps: Set<String> = []
    var sizes: [String: AppSize]?
    var loadingSizes = false
    private(set) var busy = false
    private(set) var dirty = false
    private(set) var wired = false
    private(set) var notice: Notice?
    /// Aún no hay ningún aparato autorizado: se enseñan los pasos y se sigue buscando.
    private(set) var connecting = false
    /// Ya se ha tocado algo: la pista del principio sobra.
    var touched = false
    var reviewing = false
    private var undoStack: [Board] = []
    private var redoStack: [Board] = []

    var selection = Set<String>()
    var openFolder: String?
    var renaming = false
    var showLibrary = false
    var zoom = 1.0
    var cursor: String?
    var searching = false
    /// Icono al que hay que llevar la vista; el lienzo lo pone en su sitio y lo hace destacar.
    var revealed: String?
    /// El último encontrado con el buscador: da un saltito para que se vea.
    var bouncing: String?
    var request: WriteRequest?
    var sheet: ToolSheet?
    /// Lo que se quiere hacer y que tiraría los cambios sin aplicar: espera a que se confirme.
    var discarding: (@MainActor () async -> Void)?

    /// Mientras se arrastra: cómo quedaría si se soltara ahora, y qué iconos van en el aire.
    var preview: Editor?
    var lifted = Set<String>()

    @ObservationIgnored let demo: Bool
    @ObservationIgnored let service: Service
    @ObservationIgnored var devices: [String: Device] = [:]
    @ObservationIgnored var loaded: Loaded?
    @ObservationIgnored private var lastClicked: String?
    @ObservationIgnored var genres: [String: Int] = [:]
    @ObservationIgnored private var colors: [String: IconColor] = [:]
    @ObservationIgnored let root: URL
    @ObservationIgnored private var noticeTimer: Task<Void, Never>?
    @ObservationIgnored private var watching: Task<Void, Never>?
    /// Solo en la prueba: hasta entonces no aparece ningún aparato.
    @ObservationIgnored private let demoStart: Date

    init(demo: Bool, demoDelay: TimeInterval = 0) {
        self.demo = demo
        demoStart = Date(timeIntervalSinceNow: demoDelay)
        let scratch = demo ? FileManager.default.temporaryDirectory.appendingPathComponent("iconos-demo") : nil
        service = Service(folder: scratch, pause: demo ? 0 : 3)
        root = scratch ?? OwnFolder.inside(FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0])
    }

    var shown: Editor? { preview ?? editor }
    var canUndo: Bool { !undoStack.isEmpty && !busy }
    var canRedo: Bool { !redoStack.isEmpty && !busy }
    var device: DeviceChoice? { choices.first { $0.id == serial } }
    /// Desde iOS 18 se pueden dejar huecos, y al escribir se pierden.
    var mayHaveGaps: Bool { demo || (loaded.map { (Int($0.info.system.prefix { $0 != "." }) ?? 18) >= 18 } ?? false) }

    // MARK: avisos

    func say(_ text: String, _ style: Notice.Style = .info, action: Notice.Action? = nil) {
        noticeTimer?.cancel()
        withAnimation(Motion.spring) { notice = text.isEmpty ? nil : Notice(text: text, style: style, action: action) }
        // Las pistas se van solas; los errores y lo que está en marcha se quedan
        guard !text.isEmpty, style == .info || style == .success else { return }
        noticeTimer = Task {
            try? await Task.sleep(for: .seconds(action == nil ? 5 : 8))
            if !Task.isCancelled { withAnimation(Motion.spring) { notice = nil } }
        }
    }

    /// Lo que toca enseñar ahora mismo.
    var visibleNotice: Notice? { notice ?? (editor != nil && !busy && !touched ? .hint : nil) }

    func perform(_ action: Notice.Action) {
        say("")
        switch action {
        case .undo: undo()
        case .review: reviewing = true
        }
    }

    /// Hace el trabajo lento fuera del hilo de la interfaz.
    func background<T>(_ work: @escaping () throws -> T) async throws -> T {
        try await withCheckedThrowingContinuation { continuation in
            DispatchQueue.global(qos: .userInitiated).async {
                continuation.resume(with: Result { try work() })
            }
        }
    }

    func run(_ text: String, _ work: () async throws -> Void) async {
        if busy { return }
        busy = true
        say(text, .working)
        do {
            try await work()
            if notice?.style == .working { say("") }
        } catch {
            say(error.localizedDescription, .error)
        }
        busy = false
    }

    // MARK: aparatos

    /// Lo hace ya si no hay cambios pendientes; si los hay, pregunta antes.
    func leavingChanges(_ action: @escaping @MainActor () async -> Void) {
        if dirty { discarding = action } else { Task { await action() } }
    }

    func refresh() async {
        if busy { return }
        await run("Buscando aparatos…") {
            let found = try await find()
            devices.values.forEach { $0.reset() }
            devices = found
            choices = try await describe(found)
        }
        let ready = choices.filter(\.authorized)
        connecting = notice == nil && ready.isEmpty
        guard let next = ready.first(where: { $0.id == serial }) ?? ready.first else {
            clear()
            if connecting { watch() }
            return
        }
        await select(next.id)
    }

    private func find() async throws -> [String: Device] {
        if demo {
            if Date() < demoStart { return [:] }
            if !devices.isEmpty { return devices }
            return Dictionary(uniqueKeysWithValues: DemoDevice.all(big: CommandLine.arguments.contains("--demo-big")).map { ($0.serial, $0) })
        }
        let found = try await background { try findDevices() }
        return Dictionary(uniqueKeysWithValues: found.map { ($0.serial, IOSDevice($0) as Device) })
    }

    private func describe(_ all: [String: Device]) async throws -> [DeviceChoice] {
        try await background {
            all.values.sorted { $0.serial > $1.serial }.map { device in
                guard let info = try? device.info() else {
                    return DeviceChoice(id: device.serial, name: "Aparato sin autorizar", detail: "", authorized: false)
                }
                return DeviceChoice(id: device.serial, name: info.name, detail: "\(info.model) · \(info.wifi ? "Wi-Fi" : "cable")")
            }
        }
    }

    /// Mientras no haya un aparato autorizado se mira cada poco: la app sigue sola, sin pulsar nada.
    private func watch() {
        watching?.cancel()
        watching = Task {
            while !Task.isCancelled {
                try? await Task.sleep(for: .seconds(3))
                if Task.isCancelled || busy || editor != nil { return }
                guard let found = try? await find(), let all = try? await describe(found),
                      all.contains(where: \.authorized) else { continue }
                return await refresh()
            }
        }
    }

    private func clear() {
        editor = nil
        preview = nil
        loaded = nil
        lifted = []
        selection = []
        openFolder = nil
        cursor = nil
        undoStack = []
        redoStack = []
        dirty = false
        wired = false
    }

    func select(_ id: String) async {
        if busy { return }
        if id != serial {
            (icons, wallpaper) = ([:], nil)
            (genres, colors) = ([:], [:])
            sizes = nil
        }
        serial = id
        clear()
        guard let device = devices[id] else { return }
        await run("Leyendo la pantalla de inicio…") {
            let service = self.service
            let result = try await background { try service.load(device) }
            loaded = result
            wired = !result.info.wifi
            withAnimation(Motion.soft) {
                notice = nil  // antes de que aparezca el lienzo: si no, el aviso se queda pegado
                editor = Editor(board: result.snapshot.board, items: result.snapshot.items, metrics: result.metrics)
            }
        }
        loadIcons(device)
        loadWallpaper(device)
        loadGenres(device)
        readLayouts()
        findNewApps()
    }

    private func loadGenres(_ device: Device) {
        if editor == nil || !genres.isEmpty || loadingGenres { return }
        loadingGenres = true
        Task {
            let found = try? await background { device.genres() }
            if device.serial == serial { genres = found ?? [:] }
            loadingGenres = false
        }
    }

    private func loadWallpaper(_ device: Device) {
        if editor == nil { return }
        Task {
            let image = try? await background { device.homePreview().flatMap(Backdrop.clean) }
            guard let image = image ?? nil, device.serial == serial else { return }
            withAnimation(.easeInOut(duration: 0.6)) { wallpaper = image }
        }
    }

    private func loadIcons(_ device: Device) {
        let all = Set((editor?.items.values.compactMap(\.bundle)) ?? [])  // también la app de cada widget
        let bundles = all.subtracting(icons.keys)
        if bundles.isEmpty { return }
        loadingIcons = true
        Task {
            // ocho a la vez: por Wi-Fi de uno en uno es muy lento
            await withTaskGroup(of: (String, Data?).self) { group in
                var pending = bundles.sorted()
                func next() {
                    guard let bundle = pending.popLast() else { return }
                    group.addTask {
                        await withCheckedContinuation { continuation in
                            DispatchQueue.global().async { continuation.resume(returning: (bundle, device.icon(bundle))) }
                        }
                    }
                }
                (0..<8).forEach { _ in next() }
                var batch: [String: NSImage] = [:]
                @MainActor func show() {
                    if device.serial == serial, !batch.isEmpty {
                        withAnimation(Motion.soft) { icons.merge(batch) { _, new in new } }
                    }
                    batch = [:]
                }
                for await (bundle, data) in group {
                    if let data, let image = NSImage(data: data) { batch[bundle] = image }
                    next()
                    if batch.count >= 24 { show() }
                }
                show()
            }
            loadingIcons = false
        }
    }

    // MARK: edición

    /// Aplica un cambio guardando el estado anterior para poder deshacer.
    @discardableResult
    func change(_ edit: (inout Editor) throws -> String?) -> Bool {
        guard let current = editor, !busy else { return false }
        var copy = current
        do {
            if let why = try edit(&copy) {
                say(why, .error)
                return false
            }
        } catch {
            say(error.localizedDescription, .error)
            return false
        }
        if copy.board == current.board { return false }
        undoStack.append(current.board)
        if undoStack.count > 100 { undoStack.removeFirst() }
        redoStack = []
        touched = true
        withAnimation(Motion.spring) {
            editor = copy
            dirty = copy.board != loaded?.snapshot.board
        }
        if notice?.style != .working { say("") }
        return true
    }

    func undo() {
        guard canUndo, let board = undoStack.popLast(), let current = editor?.board else { return }
        redoStack.append(current)
        travel(to: board)
    }

    func redo() {
        guard canRedo, let board = redoStack.popLast(), let current = editor?.board else { return }
        undoStack.append(current)
        travel(to: board)
    }

    private func travel(to board: Board) {
        if notice?.style != .working { say("") }
        withAnimation(Motion.spring) {
            editor?.board = board
            selection = []
            openFolder = nil
            dirty = board != loaded?.snapshot.board
        }
    }

    func click(_ id: String) {
        touched = true
        if notice?.style == .info { say("") }
        if NSEvent.modifierFlags.contains(.shift), let last = lastClicked, let editor,
           let place = editor.place(of: id), place == editor.place(of: last) {
            let list = editor.entries(at: place).map(\.id)
            if let a = list.firstIndex(of: last), let b = list.firstIndex(of: id) {
                selection.formUnion(list[min(a, b)...max(a, b)])
            }
        } else if selection.contains(id) {
            selection.remove(id)
        } else {
            selection.insert(id)
        }
        lastClicked = id
        cursor = nil
    }

    func selectAll() {
        guard let editor else { return }
        if let id = openFolder, let folder = editor.folder(id) {
            selection = Set(folder.pages.joined())
        } else {
            selection = Set(editor.board.pages.joined().map(\.id))
        }
    }

    /// La selección entera si el icono está en ella; si no, solo ese icono.
    func group(with id: String) -> [String] {
        selection.contains(id) ? (editor?.ordered(selection) ?? [id]) : [id]
    }

    var selected: [String] { editor?.ordered(selection) ?? [] }

    func isFolder(_ id: String) -> Bool { editor?.folder(id) != nil }

    /// Si todos caben dentro de una carpeta (ni carpetas ni widgets).
    func fitInFolder(_ ids: [String]) -> Bool {
        guard let editor else { return false }
        return !ids.isEmpty && ids.allSatisfy { !isFolder($0) && editor.items[$0]?.kind != .widget }
    }

    @discardableResult
    func move(_ ids: [String], to place: Place, before: String? = nil) -> Bool {
        change { $0.move(ids, to: place, before: before, open: openFolder) }
    }

    func moveToNewPage(_ ids: [String]) { move(ids, to: .page(editor?.board.pages.count ?? 0)) }

    func hide(_ ids: [String]) {
        let widgets = ids.filter { editor?.items[$0]?.kind == .widget }.count, apps = ids.count - widgets
        let name = ids.first.flatMap { editor?.items[$0]?.name } ?? ""
        if !move(ids, to: .library) { return }
        withAnimation(Motion.spring) { selection.subtract(ids) }
        // Desaparecen de la vista: hay que decir dónde están
        let text = apps == 0 ? (widgets == 1 ? "Widget quitado." : "\(widgets) widgets quitados.")
            : widgets > 0 ? "\(ids.count) elementos quitados. Las apps siguen en la Biblioteca."
            : apps == 1 ? "«\(name)» ya no está en la pantalla. Sigue en la Biblioteca."
            : "\(apps) apps fuera de la pantalla. Siguen en la Biblioteca."
        say(text, .success, action: .undo)
    }

    /// Vuelve a lo que tiene el aparato. Es un cambio más, así que también se puede deshacer.
    func discard() {
        guard let board = loaded?.snapshot.board else { return }
        selection = []
        openFolder = nil
        if change({ $0.board = board; return nil }) { say("Cambios descartados.", .success, action: .undo) }
    }

    func makeFolder(_ ids: [String]) {
        var created: String?
        change { editor in
            created = try editor.makeFolder(ids)
            return nil
        }
        guard let created else { return }
        selection = []
        renaming = true
        withAnimation(Motion.spring) { openFolder = created }
    }

    func open(folder id: String) {
        guard isFolder(id) else { return }
        selection = []
        renaming = false
        withAnimation(Motion.spring) { openFolder = id }
    }

    func closeFolder() {
        guard openFolder != nil else { return }
        renaming = false
        withAnimation(Motion.spring) {
            openFolder = nil
            selection = []
        }
        // Las carpetas que se han quedado vacías desaparecen, sin crear otro paso de «Deshacer»
        editor?.prune()
    }

    func rename(folder id: String, to name: String) {
        let clean = name.trimmingCharacters(in: .whitespaces)
        if clean.isEmpty || editor?.folder(id)?.name == clean { return }
        change { $0.rename(folder: id, to: clean); return nil }
    }

    func addFolderPage(_ id: String) { change { $0.addFolderPage(id); return nil } }
    func newPage() { change { $0.board.pages.append([]); return nil } }
    func select(page: Int) { selection.formUnion(editor?.entries(at: .page(page)).map(\.id) ?? []) }

    func shift(page: Int, by step: Int) {
        change { editor in
            editor.movePage(page, by: step)
            return nil
        }
    }

    func takeOutOfFolder(_ ids: [String]) {
        guard let id = openFolder, let editor else { return }
        var home = 0
        if case .page(let i) = editor.place(of: id) { home = i }
        if move(ids, to: .page(home)) { selection = [] }
    }

    // MARK: ordenar solo

    private func color(_ item: ItemInfo) -> IconColor? {
        guard let bundle = item.bundle else { return nil }
        if let known = colors[bundle] { return known }
        let image = icons[bundle]?.cgImage(forProposedRect: nil, context: nil, hints: nil)
        let found = image.flatMap(IconColor.init) ?? DemoArt.color(of: item)
        colors[bundle] = found
        return found
    }

    func arrange(_ pages: [Int], by key: SortKey, grouping: Bool = false) {
        let genres = self.genres
        let done = change { editor in
            try editor.arrange(pages, by: key, grouping: grouping,
                               category: { Category.name(of: $0, genres: genres) }, color: { self.color($0) })
            return nil
        }
        if done { say("Ordenado por \(key.title.lowercased()).", .success, action: .undo) }
    }

    // MARK: escribir

    var backups: [String] { service.backups(serial) }

    /// Widgets que estaban en pantalla y ahora están quitados (sin aplicar todavía).
    var removedWidgets: Int {
        editor?.board.library.filter { editor?.items[$0.id]?.kind == .widget }.count ?? 0
    }

    /// Resumen de lo que va a cambiar, para la hoja de confirmación.
    var changes: [Change] {
        guard let old = loaded?.snapshot.board, let new = editor?.board else { return [] }
        return Change.between(old, new, isWidget: { self.editor?.items[$0]?.kind == .widget })
    }

    /// Cuántos cambios hay sin aplicar.
    var pending: Int { dirty ? changes.reduce(0) { $0 + $1.count } : 0 }

    func perform(_ request: WriteRequest) async -> WriteResult {
        guard let device = devices[serial], let loaded, let board = editor?.board else {
            return WriteResult(ok: false, message: "Ese aparato ya no está disponible. Búscalo otra vez.")
        }
        let service = self.service
        var outcome = WriteResult(ok: false, message: "Ya hay otra operación en marcha. Espera a que termine.")
        await run("Escribiendo y comprobando…") {
            do {
                let answer = try await background {
                    switch request {
                    case .apply: return try service.apply(board, loaded: loaded, to: device)
                    case .restore(let name): return try service.restore(name, on: device)
                    }
                }
                outcome = WriteResult(ok: answer.ok, message: answer.message)
            } catch {
                outcome = WriteResult(ok: false, message: error.localizedDescription)
            }
        }
        // Si no se escribió nada, se conservan los cambios para poder reintentar
        if outcome.ok { await select(serial) }
        return outcome
    }

    func enableWiFi() async {
        guard let device = devices[serial] else { return }
        await run("Activando Wi-Fi…") {
            try await background { try device.enableWiFi() }
            say("Wi-Fi activado. Ya puedes quitar el cable.", .success)
        }
    }
}
