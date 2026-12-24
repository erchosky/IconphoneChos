//  Iconos — Copyright © 2026. Todos los derechos reservados.

import Foundation

public struct DeviceInfo: Equatable {
    public let name: String
    public let model: String
    public let system: String
    public let wifi: Bool
}

/// Lo que ocupa una app instalada por la persona.
public struct AppSize: Equatable {
    public let name: String
    public let app: Int64
    public let data: Int64
    public var total: Int64 { app + data }
    public init(name: String, app: Int64, data: Int64) { (self.name, self.app, self.data) = (name, app, data) }
}

public protocol Device: AnyObject {
    var serial: String { get }
    func info() throws -> DeviceInfo
    func readState() throws -> [Any]
    func metrics() throws -> Metrics
    func installedApps() throws -> [String: AppInfo]
    func icon(_ bundle: String) -> Data?
    /// Foto PNG de la primera página, tal como la dibuja iOS (con iconos). Ver `Backdrop`.
    func homePreview() -> Data?
    /// Género de la App Store de cada app (bundle → número). Ver `Category`.
    func genres() -> [String: Int]
    /// Tarda: el aparato tiene que medir cada app.
    func sizes() throws -> [String: AppSize]
    func uninstall(_ bundle: String) throws
    func write(_ payload: PList) throws
    func enableWiFi() throws
    func reset()
}

public extension Device {
    func homePreview() -> Data? { nil }
    func genres() -> [String: Int] { [:] }
}

public final class IOSDevice: Device {
    public let found: FoundDevice
    public var serial: String { found.serial }
    private let lock = NSLock()
    private var lockdown: Lockdown?
    private var idleIconChannels: [Channel] = []
    private var iconCache: [String: Data] = [:]
    private var versions: [String: String] = [:]
    private lazy var disk = IconCache.standard(serial: serial)
    /// Servicios del sistema que iOS nunca muestra como icono
    private static let hidden: Set = ["com.apple.NanoUniverse.AegirProxyApp", "com.apple.sidecar"]
    private static let springboard = "com.apple.springboardservices"

    public init(_ found: FoundDevice) { self.found = found }

    private func session() throws -> Lockdown {
        lock.lock()
        defer { lock.unlock() }
        if let lockdown { return lockdown }
        let new = try Lockdown(device: found)
        lockdown = new
        return new
    }

    public func reset() {
        lock.lock()
        defer { lock.unlock() }
        lockdown = nil
        idleIconChannels = []
    }

    private func service(_ name: String, _ message: PList) throws -> Any {
        do {
            return try session().service(name).request(message)
        } catch {
            // Una escritura puede tirar la conexión Wi-Fi: reconectar una vez
            reset()
            return try session().service(name).request(message)
        }
    }

    public func info() throws -> DeviceInfo {
        let values = try session().values
        return DeviceInfo(name: values["DeviceName"] as? String ?? "Aparato",
                          model: Models.name(values["ProductType"] as? String),
                          system: values["ProductVersion"] as? String ?? "?",
                          wifi: found.wifi)
    }

    public func readState() throws -> [Any] {
        let reply = try service(Self.springboard, ["command": "getIconState", "formatVersion": "2"])
        guard let state = reply as? [Any] else { throw IconosError("Pantalla en un formato desconocido.") }
        return state
    }

    public func metrics() throws -> Metrics {
        Metrics(try service(Self.springboard, ["command": "getHomeScreenIconMetrics"]) as? PList ?? [:])
    }

    public func installedApps() throws -> [String: AppInfo] {
        let reply = try service("com.apple.mobile.installation_proxy", [
            "Command": "Lookup",
            "ClientOptions": [
                "ApplicationType": "Any",
                // Sin esto no salen las apps desinstaladas temporalmente
                "ShowPlaceholders": true,
                "ReturnAttributes": ["CFBundleIdentifier", "CFBundleDisplayName", "CFBundleName",
                                     "ApplicationType", "SBAppTags", "CFBundleVersion"],
            ] as PList,
        ])
        var apps: [String: AppInfo] = [:]
        var found: [String: String] = [:]
        for (id, value) in (reply as? PList)?["LookupResult"] as? PList ?? [:] {
            guard let meta = value as? PList, ["User", "System"].contains(meta["ApplicationType"] as? String ?? "")
            else { continue }
            let tags = meta["SBAppTags"] as? [String] ?? []
            found[id] = meta["CFBundleVersion"] as? String
            apps[id] = AppInfo(name: meta["CFBundleDisplayName"] as? String ?? meta["CFBundleName"] as? String ?? id,
                               hidden: Self.hidden.contains(id) || tags.contains("hidden"),
                               removable: meta["ApplicationType"] as? String == "User")
        }
        if apps.isEmpty { throw IconosError("No se pudo leer la lista de apps; no es seguro continuar.") }
        lock.lock()
        versions = found
        lock.unlock()
        return apps
    }

    public func icon(_ bundle: String) -> Data? {
        lock.lock()
        if let cached = iconCache[bundle] {
            lock.unlock()
            return cached
        }
        let version = versions[bundle]
        let cache = disk
        lock.unlock()
        if let saved = cache.read(bundle, version: version) {
            lock.lock()
            iconCache[bundle] = saved
            lock.unlock()
            return saved
        }
        lock.lock()
        var channel = idleIconChannels.popLast()
        lock.unlock()
        do {
            if channel == nil { channel = try session().service(Self.springboard) }
            let reply = try channel!.request(["command": "getIconPNGData", "bundleId": bundle]) as? PList
            let data = reply?["pngData"] as? Data
            lock.lock()
            idleIconChannels.append(channel!)
            iconCache[bundle] = data
            lock.unlock()
            if let data { cache.write(data, bundle, version: version) }
            return data
        } catch {
            return nil  // conexión rota: se descarta
        }
    }

    /// Con su propia conexión y sin reintentos: si un iOS no conoce la orden, no contesta,
    /// y no debe estorbar a la carga de iconos.
    public func homePreview() -> Data? {
        guard let channel = try? session().service(Self.springboard) else { return nil }
        channel.connection.setTimeout(12)
        let reply = try? channel.request(["command": "getWallpaperPreviewImage", "wallpaperName": "homescreen"]) as? PList
        return reply?["pngData"] as? Data
    }

    /// iOS lo da dentro de la ficha de compra, que también trae datos de la cuenta de Apple:
    /// aquí se saca solo el género y lo demás se descarta sin guardarlo ni mostrarlo.
    public func genres() -> [String: Int] {
        guard let channel = try? session().service("com.apple.mobile.installation_proxy") else { return [:] }
        channel.connection.setTimeout(25)
        let question: PList = ["Command": "Lookup", "ClientOptions": [
            "ApplicationType": "User", "ReturnAttributes": ["CFBundleIdentifier", "iTunesMetadata"]] as PList]
        let reply = try? channel.request(question) as? PList
        var found: [String: Int] = [:]
        for (id, value) in reply?["LookupResult"] as? PList ?? [:] {
            guard let raw = (value as? PList)?["iTunesMetadata"] else { continue }
            let card = raw as? PList ?? (raw as? Data).flatMap { try? Plist.decode($0) as? PList }
            found[id] = (card?["genreId"] as? NSNumber)?.intValue
        }
        return found
    }

    public func sizes() throws -> [String: AppSize] {
        let channel = try session().service("com.apple.mobile.installation_proxy")
        channel.connection.setTimeout(180)  // con 200 apps son unos 30 s
        let reply = try channel.request(["Command": "Lookup", "ClientOptions": [
            "ApplicationType": "User",
            "ReturnAttributes": ["CFBundleIdentifier", "CFBundleDisplayName", "CFBundleName",
                                 "StaticDiskUsage", "DynamicDiskUsage"]] as PList] as PList) as? PList
        var found: [String: AppSize] = [:]
        for (id, value) in reply?["LookupResult"] as? PList ?? [:] {
            guard let meta = value as? PList else { continue }
            found[id] = AppSize(name: meta["CFBundleDisplayName"] as? String ?? meta["CFBundleName"] as? String ?? id,
                                app: (meta["StaticDiskUsage"] as? NSNumber)?.int64Value ?? 0,
                                data: (meta["DynamicDiskUsage"] as? NSNumber)?.int64Value ?? 0)
        }
        return found
    }

    public func uninstall(_ bundle: String) throws {
        let channel = try session().service("com.apple.mobile.installation_proxy")
        channel.connection.setTimeout(60)
        try channel.send(["Command": "Uninstall", "ApplicationIdentifier": bundle] as PList)
        // Manda avisos de progreso hasta «Complete» o un error
        for _ in 0..<500 {
            let reply = try channel.receive() as? PList ?? [:]
            if let error = reply["Error"] as? String { throw IconosError("El aparato no pudo desinstalarla: \(error)") }
            if reply["Status"] as? String == "Complete" { return }
        }
        throw IconosError("El aparato no terminó de desinstalar.")
    }

    public func write(_ payload: PList) throws {
        let channel = try session().service(Self.springboard)
        try channel.send(["command": "setIconState", "iconState": payload] as PList)
        // iOS muchas veces no contesta: quien llama tiene que releer
        channel.connection.setTimeout(3)
        _ = try? channel.receive()
    }

    public func enableWiFi() throws {
        try session().setValue(true, key: "EnableWifiConnections", domain: "com.apple.mobile.wireless_lockdown")
    }
}

public enum Models {
    static let iphones = [
        "12,1": "11", "12,3": "11 Pro", "12,5": "11 Pro Max", "12,8": "SE (2.ª gen.)",
        "13,1": "12 mini", "13,2": "12", "13,3": "12 Pro", "13,4": "12 Pro Max",
        "14,2": "13 Pro", "14,3": "13 Pro Max", "14,4": "13 mini", "14,5": "13",
        "14,6": "SE (3.ª gen.)", "14,7": "14", "14,8": "14 Plus",
        "15,2": "14 Pro", "15,3": "14 Pro Max", "15,4": "15", "15,5": "15 Plus",
        "16,1": "15 Pro", "16,2": "15 Pro Max",
        "17,1": "16 Pro", "17,2": "16 Pro Max", "17,3": "16", "17,4": "16 Plus", "17,5": "16e",
        "18,1": "17 Pro", "18,2": "17 Pro Max", "18,3": "17", "18,4": "Air",
        "18,5": "17e", "19,2": "18 Pro", "19,3": "18 Pro Max", "19,4": "Duo", "19,7": "18 Pro Max",
    ]

    /// Sacados de la lista de aparatos que trae Xcode.
    static let ipads = [
        "6,3": "Pro 9,7″", "6,4": "Pro 9,7″", "6,7": "Pro 12,9″", "6,8": "Pro 12,9″", "6,11": "(5.ª gen.)",
        "6,12": "(5.ª gen.)", "7,1": "Pro 12,9″ (2.ª gen.)", "7,2": "Pro 12,9″ (2.ª gen.)",
        "7,3": "Pro 10,5″", "7,4": "Pro 10,5″", "7,5": "(6.ª gen.)", "7,6": "(6.ª gen.)",
        "7,11": "(7.ª gen.)", "7,12": "(7.ª gen.)", "8,1": "Pro 11″", "8,2": "Pro 11″", "8,3": "Pro 11″",
        "8,4": "Pro 11″", "8,5": "Pro 12,9″ (3.ª gen.)", "8,6": "Pro 12,9″ (3.ª gen.)",
        "8,7": "Pro 12,9″ (3.ª gen.)", "8,8": "Pro 12,9″ (3.ª gen.)", "8,9": "Pro 11″ (2.ª gen.)",
        "8,10": "Pro 11″ (2.ª gen.)", "8,11": "Pro 12,9″ (4.ª gen.)", "8,12": "Pro 12,9″ (4.ª gen.)",
        "11,1": "mini (5.ª gen.)", "11,2": "mini (5.ª gen.)", "11,3": "Air (3.ª gen.)",
        "11,4": "Air (3.ª gen.)", "11,6": "(8.ª gen.)", "11,7": "(8.ª gen.)", "12,1": "(9.ª gen.)",
        "12,2": "(9.ª gen.)", "13,1": "Air (4.ª gen.)", "13,2": "Air (4.ª gen.)",
        "13,4": "Pro 11″ (3.ª gen.)", "13,5": "Pro 11″ (3.ª gen.)", "13,6": "Pro 11″ (3.ª gen.)",
        "13,7": "Pro 11″ (3.ª gen.)", "13,8": "Pro 12,9″ (5.ª gen.)", "13,9": "Pro 12,9″ (5.ª gen.)",
        "13,10": "Pro 12,9″ (5.ª gen.)", "13,11": "Pro 12,9″ (5.ª gen.)", "13,16": "Air (5.ª gen.)",
        "13,17": "Air (5.ª gen.)", "13,18": "(10.ª gen.)", "13,19": "(10.ª gen.)", "14,1": "mini (6.ª gen.)",
        "14,2": "mini (6.ª gen.)", "14,3": "Pro 11″ (4.ª gen.)", "14,4": "Pro 11″ (4.ª gen.)",
        "14,5": "Pro 12,9″ (6.ª gen.)", "14,6": "Pro 12,9″ (6.ª gen.)", "14,8": "Air 11″ (M2)",
        "14,9": "Air 11″ (M2)", "14,10": "Air 13″ (M2)", "14,11": "Air 13″ (M2)", "15,3": "Air 11″ (M3)",
        "15,4": "Air 11″ (M3)", "15,5": "Air 13″ (M3)", "15,6": "Air 13″ (M3)", "15,7": "(A16)",
        "15,8": "(A16)", "16,1": "mini (A17 Pro)", "16,2": "mini (A17 Pro)", "16,3": "Pro 11″ (M4)",
        "16,4": "Pro 11″ (M4)", "16,5": "Pro 13″ (M4)", "16,6": "Pro 13″ (M4)", "16,8": "Air 11″ (M4)",
        "16,9": "Air 11″ (M4)", "16,10": "Air 13″ (M4)", "16,11": "Air 13″ (M4)", "17,1": "Pro 11″ (M5)",
        "17,2": "Pro 11″ (M5)", "17,3": "Pro 13″ (M5)", "17,4": "Pro 13″ (M5)", "19,1": "mini (A20 Pro)",
        "19,2": "mini (A20 Pro)",
    ]

    public static func name(_ product: String?) -> String {
        guard let product else { return "Aparato" }
        for (family, names) in [("iPhone", iphones), ("iPad", ipads)] where product.hasPrefix(family) {
            if let name = names[String(product.dropFirst(family.count))] { return "\(family) \(name)" }
        }
        return product
    }
}
