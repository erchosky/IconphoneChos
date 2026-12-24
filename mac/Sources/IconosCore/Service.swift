//  Iconos — Copyright © 2026. Todos los derechos reservados.
//  Aplicar cambios de forma segura: copia → escribir → releer → deshacer si no coincide.

import Foundation

public struct Loaded {
    public let info: DeviceInfo
    public let metrics: Metrics
    public let snapshot: Snapshot
    public let fingerprint: String
}

public struct Outcome {
    public let ok: Bool
    public let message: String
}

public final class Service {
    private let folder: URL
    private let pause: TimeInterval

    public init(folder: URL? = nil, pause: TimeInterval = 3) {
        self.folder = folder ?? OwnFolder.inside(FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0])
        self.pause = pause
    }

    public func load(_ device: Device) throws -> Loaded {
        // Las tres preguntas van a la vez: cada una usa su propia conexión
        let group = DispatchGroup()
        var measured: Result<Metrics, Error>?
        var installed: Result<[String: AppInfo], Error>?
        DispatchQueue.global().async(group: group) { measured = Result { try device.metrics() } }
        DispatchQueue.global().async(group: group) { installed = Result { try device.installedApps() } }
        let state = Result { try Screens(state: device.readState()) }
        group.wait()
        let screens = try state.get()
        let snapshot = Layout.snapshot(screens, installed: try installed!.get())
        var metrics = try measured!.get()
        metrics.asRead = Set(snapshot.board.pages.map { $0.map(\.id) })
        return Loaded(info: try device.info(), metrics: metrics, snapshot: snapshot,
                      fingerprint: Layout.fingerprint(screens))
    }

    // MARK: copias

    private func backupFolder(_ serial: String) -> URL {
        let safe = serial.map { $0.isLetter || $0.isNumber || $0 == "-" ? $0 : "_" }
        return folder.appendingPathComponent("backups").appendingPathComponent(String(safe))
    }

    func saveBackup(_ serial: String, _ state: [Any]) throws -> String {
        let target = backupFolder(serial)
        try FileManager.default.createDirectory(at: target, withIntermediateDirectories: true)
        let format = DateFormatter()
        format.locale = Locale(identifier: "en_US_POSIX")
        format.dateFormat = "yyyyMMdd-HHmmss-SSS"
        let name = format.string(from: Date()) + ".plist"
        let content: PList = ["udid": serial, "state": state]
        try PropertyListSerialization.data(fromPropertyList: content, format: .binary, options: 0)
            .write(to: target.appendingPathComponent(name), options: .atomic)
        return name
    }

    public func backups(_ serial: String) -> [String] {
        let files = (try? FileManager.default.contentsOfDirectory(atPath: backupFolder(serial).path)) ?? []
        return files.filter { $0.hasSuffix(".plist") }.sorted(by: >)
    }

    // MARK: escribir

    public func apply(_ board: Board, loaded: Loaded, to device: Device) throws -> Outcome {
        try write(to: device) { current, installed in
            if Layout.fingerprint(current) != loaded.fingerprint {
                throw IconosError("La pantalla del aparato ha cambiado desde que la cargaste. Recarga.")
            }
            return try Layout.build(board, loaded.snapshot.originals, loaded.metrics)
        }
    }

    public func restore(_ name: String, on device: Device) throws -> Outcome {
        guard backups(device.serial).contains(name) else { throw IconosError("Esa copia no existe.") }
        let data = try Data(contentsOf: backupFolder(device.serial).appendingPathComponent(name))
        guard let content = try Plist.decode(data) as? PList, let state = content["state"] as? [Any] else {
            throw IconosError("Copia ilegible.")
        }
        let saved = try Screens(state: state)
        let installed = Set(try device.installedApps().keys)
        let possible = Layout.recoverable(saved, current: saved, installed: installed)
        let gone = Layout.shownBundles(saved).subtracting(installed).count
        let note = gone == 0 ? "" : " \(gone) apps de la copia ya no están instaladas."
        let first = try write(to: device) { _, _ in possible }
        if first.ok { return gone == 0 ? first : Outcome(ok: true, message: "Restaurado." + note) }
        // Si la copia tiene widgets ya quitados, se restaura todo lo demás
        // Si no se puede leer, vale lo ya averiguado: el aviso no se puede perder
        guard let current = try? Screens(state: device.readState()) else { return first }
        let lost = Layout.widgetIDs(saved).subtracting(Layout.widgetIDs(current)).count
        if lost == 0 { return first }
        let second = try write(to: device) { current, _ in Layout.recoverable(saved, current: current, installed: installed) }
        if !second.ok { return second }
        return Outcome(ok: true, message: "Restaurado, salvo \(lost) widgets: añádelos de nuevo en el aparato." + note)
    }

    // MARK: desinstalar

    /// Borra una app y sus datos. No se puede deshacer: se comprueba antes, se guarda dónde
    /// estaba cada cosa y se vuelve a leer para confirmar que ya no está.
    public func uninstall(_ bundle: String, on device: Device) throws -> Outcome {
        guard let app = try device.installedApps()[bundle] else { throw IconosError("Esa app ya no está instalada.") }
        if !app.removable { throw IconosError("Las apps del sistema no se pueden desinstalar desde aquí.") }
        _ = try saveBackup(device.serial, device.readState())
        var failure: Error?
        do { try device.uninstall(bundle) } catch { failure = error }
        for attempt in 0..<6 {
            if attempt > 0 { Thread.sleep(forTimeInterval: pause) }
            if let apps = try? device.installedApps(), apps[bundle] == nil {
                return Outcome(ok: true, message: "«\(app.name)» desinstalada.")
            }
        }
        return Outcome(ok: false, message: failure?.localizedDescription ?? "El aparato no ha desinstalado «\(app.name)».")
    }

    private func write(to device: Device,
                       _ target: (Screens, [String: AppInfo]) throws -> Screens) throws -> Outcome {
        let state = try device.readState()
        let before = try Screens(state: state)
        let installed = try device.installedApps()
        let wanted = try target(before, installed)  // si falla, no se ha escrito nada
        let backup = try saveBackup(device.serial, state)
        if sendAndCheck(device, wanted, before: before, installed: installed) {
            return Outcome(ok: true, message: "Listo. Copia de lo anterior: \(backup)")
        }
        let now = (try? Screens(state: device.readState())) ?? before
        let undo = Layout.recoverable(before, current: now)
        let undone = sendAndCheck(device, undo, before: before, installed: installed)
        return Outcome(ok: false, message: undone
            ? "El aparato no aceptó el cambio y se ha dejado como estaba. ¿Estaba desbloqueado?"
            : "ATENCIÓN: no se pudo confirmar la vuelta atrás. Restaura la copia \(backup).")
    }

    private func sendAndCheck(_ device: Device, _ wanted: Screens, before: Screens,
                              installed: [String: AppInfo]) -> Bool {
        // Aunque falle el envío, lo que manda es releer
        try? device.write(Layout.payload(wanted, installed: installed))
        for attempt in 0..<6 {
            if attempt > 0 { Thread.sleep(forTimeInterval: pause) }
            if let state = try? device.readState(), let read = try? Screens(state: state),
               Layout.matches(read, target: wanted, before: before) {
                return true
            }
        }
        return false
    }
}
