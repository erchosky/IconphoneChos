//  IconphoneChos — Copyright © 2026. Todos los derechos reservados.

import Foundation

/// La carpeta de la app dentro de «Application Support» o «Caches».
public enum OwnFolder {
    static let name = "IconphoneChos", oldName = "Iconos"

    /// La app se llamó «Iconos»: si hay datos de entonces (copias, disposiciones), se traen con su nombre nuevo.
    public static func inside(_ base: URL) -> URL {
        let new = base.appendingPathComponent(name), old = base.appendingPathComponent(oldName), files = FileManager.default
        if !files.fileExists(atPath: new.path), files.fileExists(atPath: old.path) {
            do { try files.moveItem(at: old, to: new) } catch { return old }  // mejor el sitio antiguo que perderlos de vista
        }
        return new
    }
}
