//  Iconos — Copyright © 2026. Todos los derechos reservados.
//  Plantillas para pasar un orden a otra persona. Solo llevan apps y carpetas: ni widgets ni
//  enlaces web, que pueden contener datos privados.

import Foundation

public enum LayoutTemplate {
    static let format = "iconos-plantilla"
    static let maxBytes = 2_000_000, maxItems = 3000, maxText = 200

    public static func encode(_ screens: Screens, name: String) throws -> Data {
        func item(_ raw: PList) -> PList? {
            switch Layout.kind(raw) {
            case .app:
                return Layout.bundle(raw).map { ["app": $0, "name": raw["displayName"] as? String ?? $0] }
            case .folder:
                let pages = Layout.folderPages(raw).map { $0.compactMap(item) }.filter { !$0.isEmpty }
                return pages.isEmpty ? nil : ["folder": raw["displayName"] as? String ?? "Carpeta", "pages": pages]
            default:
                return nil
            }
        }
        let content: PList = ["format": format, "version": 1, "name": name,
                              "dock": screens.dock.compactMap(item),
                              "pages": screens.pages.map { $0.compactMap(item) }.filter { !$0.isEmpty }]
        return try PropertyListSerialization.data(fromPropertyList: content, format: .xml, options: 0)
    }

    /// El archivo viene de fuera: se comprueba todo y solo se usan nombres e identificadores.
    public static func decode(_ data: Data) throws -> SavedLayout {
        let wrong = IconosError("Ese archivo no es una plantilla de IconphoneChos válida.")
        guard data.count <= maxBytes, let content = try? Plist.decode(data) as? PList,
              content["format"] as? String == format, content["version"] as? Int == 1,
              let dock = content["dock"] as? [PList], let pages = content["pages"] as? [[PList]] else { throw wrong }
        var count = 0

        func text(_ value: Any?) throws -> String {
            guard let value = value as? String, !value.isEmpty, value.count <= maxText else { throw wrong }
            return value
        }
        func item(_ raw: PList, inFolder: Bool) throws -> PList {
            count += 1
            if count > maxItems { throw wrong }
            if let id = raw["app"] as? String {
                let id = try text(id)
                return ["bundleIdentifier": id, "displayIdentifier": id, "displayName": try text(raw["name"])]
            }
            guard !inFolder, let inside = raw["pages"] as? [[PList]] else { throw wrong }
            return ["listType": "folder", "displayName": try text(raw["folder"]),
                    "iconLists": try inside.map { try $0.map { try item($0, inFolder: true) } }]
        }
        let screens = Screens(dock: try dock.map { try item($0, inFolder: false) },
                              pages: try pages.map { try $0.map { try item($0, inFolder: false) } })
        let name = (content["name"] as? String).map { String($0.prefix(maxText)) } ?? ""
        return SavedLayout(name: name.isEmpty ? "Plantilla" : name, screens: screens, library: [])
    }
}
