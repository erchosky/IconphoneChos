//  Iconos — Copyright © 2026. Todos los derechos reservados.
//  Iconos guardados en este ordenador para no volver a bajarlos (unos 20 MB en un iPhone lleno).

import Foundation

struct IconCache {
    let folder: URL
    /// Pasado este tiempo se vuelve a pedir: por si se cambió el icono desde la propia app.
    static let lifetime: TimeInterval = 7 * 24 * 3600
    /// Su dibujo cambia solo (la fecha, la hora): nunca se guardan.
    static let changing: Set = ["com.apple.mobilecal", "com.apple.mobiletimer"]

    static func standard(serial: String) -> IconCache {
        let caches = FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask)[0]
        return IconCache(folder: OwnFolder.inside(caches).appendingPathComponent(clean(serial)))
    }

    private static func clean(_ text: String) -> String {
        String(text.map { $0.isASCII && ($0.isLetter || $0.isNumber || $0 == "." || $0 == "-") ? $0 : "_" })
    }

    /// Sin versión conocida no se guarda, porque no sabríamos cuándo ha cambiado.
    private func file(_ bundle: String, _ version: String?) -> URL? {
        guard let version, !Self.changing.contains(bundle), bundle == Self.clean(bundle) else { return nil }
        return folder.appendingPathComponent("\(bundle)~\(Self.clean(version)).png")
    }

    func read(_ bundle: String, version: String?, now: Date = Date()) -> Data? {
        guard let file = file(bundle, version),
              let saved = try? file.resourceValues(forKeys: [.contentModificationDateKey]).contentModificationDate,
              now.timeIntervalSince(saved) < Self.lifetime
        else { return nil }
        return try? Data(contentsOf: file)
    }

    func write(_ data: Data, _ bundle: String, version: String?) {
        guard let file = file(bundle, version) else { return }
        let files = FileManager.default
        try? files.createDirectory(at: folder, withIntermediateDirectories: true)
        for old in (try? files.contentsOfDirectory(atPath: folder.path)) ?? []
        where old.hasPrefix(bundle + "~") && old != file.lastPathComponent {
            try? files.removeItem(at: folder.appendingPathComponent(old))
        }
        try? data.write(to: file, options: .atomic)  // si falla, solo se vuelve a bajar
    }
}
