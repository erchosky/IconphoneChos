//  Iconos — Copyright © 2026. Todos los derechos reservados.
//  Motor: usbmuxd → lockdownd → servicios del aparato. Ver docs/PROTOCOL.md.

import Foundation
import Security

private let label = "iconos"
private let maxFrame = 64 * 1024 * 1024

// MARK: - usbmuxd

enum Mux {
    static var path = "/var/run/usbmuxd"

    static func call(_ connection: Connection, _ type: String, _ fields: PList = [:]) throws -> PList {
        var message: PList = ["MessageType": type, "ClientVersionString": label, "ProgName": label]
        message.merge(fields) { _, new in new }
        let body = try Plist.encode(message)
        var packet = Data()
        // Cabecera: longitud total, versión 1, tipo 8 (plist), etiqueta
        for word in [UInt32(16 + body.count), 1, 8, 1] {
            withUnsafeBytes(of: word.littleEndian) { packet.append(contentsOf: $0) }
        }
        try connection.write(packet + body)
        let header = try connection.read(16)
        let length = Int(header.prefix(4).reversed().reduce(0) { $0 << 8 | UInt32($1) })
        guard length >= 16, length <= maxFrame,
              let reply = try Plist.decode(connection.read(length - 16)) as? PList
        else { throw IconosError("Respuesta no válida del servicio de Apple.") }
        return reply
    }

    static func once(_ type: String, _ fields: PList = [:]) throws -> PList {
        try call(Connection(unixPath: path), type, fields)
    }

    static func open(deviceID: Int, port: UInt16) throws -> Connection {
        let connection = try Connection(unixPath: path)
        let reply = try call(connection, "Connect", ["DeviceID": deviceID, "PortNumber": Int(port.bigEndian)])
        guard reply["Number"] as? Int == 0 else { throw IconosError("No se pudo conectar con el aparato.") }
        return connection
    }
}

public struct FoundDevice: Equatable {
    public let id: Int
    public let serial: String
    public let wifi: Bool
}

public func findDevices() throws -> [FoundDevice] {
    let list = try Mux.once("ListDevices")["DeviceList"] as? [PList] ?? []
    var best: [String: FoundDevice] = [:]
    for entry in list {
        guard let id = entry["DeviceID"] as? Int,
              let properties = entry["Properties"] as? PList,
              let serial = properties["SerialNumber"] as? String
        else { continue }
        let device = FoundDevice(id: id, serial: serial, wifi: properties["ConnectionType"] as? String == "Network")
        // Si está por cable y por Wi-Fi, gana el cable
        if best[serial] == nil || !device.wifi { best[serial] = device }
    }
    return best.values.sorted { $0.serial < $1.serial }
}

// MARK: - Identidad del ordenador (la que creó Finder al pulsar «Confiar»)

struct PairRecord {
    let hostID: String
    let systemBUID: String
    let identity: SecIdentity
    let deviceCertificate: Data

    static func load(serial: String) throws -> PairRecord {
        let reply = try Mux.once("ReadPairRecord", ["PairRecordID": serial])
        guard let data = reply["PairRecordData"] as? Data,
              let record = try Plist.decode(data) as? PList,
              let hostID = record["HostID"] as? String,
              let buid = record["SystemBUID"] as? String,
              let certificate = record["HostCertificate"] as? Data,
              let key = record["HostPrivateKey"] as? Data,
              let device = record["DeviceCertificate"] as? Data
        else {
            throw IconosError("Este Mac aún no está autorizado. Conecta el cable, desbloquea el aparato, "
                + "pulsa «Confiar» y busca de nuevo.")
        }
        return PairRecord(hostID: hostID, systemBUID: buid,
                          identity: try makeIdentity(certificate: certificate, key: key),
                          deviceCertificate: try derFromPEM(device))
    }

    static func derFromPEM(_ pem: Data) throws -> Data {
        let base64 = String(decoding: pem, as: UTF8.self).split(separator: "\n")
            .filter { !$0.hasPrefix("-----") }.joined()
        guard let der = Data(base64Encoded: base64, options: .ignoreUnknownCharacters) else {
            throw IconosError("Certificado del aparato ilegible.")
        }
        return der
    }

    /// macOS no deja crear una identidad directamente desde PEM: se empaqueta con el openssl del
    /// sistema en una carpeta privada que se borra al momento, y se importa solo en memoria.
    static func makeIdentity(certificate: Data, key: Data) throws -> SecIdentity {
        let files = FileManager.default
        let folder = files.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try files.createDirectory(at: folder, withIntermediateDirectories: true,
                                  attributes: [.posixPermissions: 0o700])
        defer { try? files.removeItem(at: folder) }
        try certificate.write(to: folder.appendingPathComponent("c.pem"))
        try key.write(to: folder.appendingPathComponent("k.pem"))

        let password = UUID().uuidString
        let openssl = Process()
        openssl.executableURL = URL(fileURLWithPath: "/usr/bin/openssl")
        openssl.currentDirectoryURL = folder
        openssl.arguments = ["pkcs12", "-export", "-in", "c.pem", "-inkey", "k.pem",
                             "-out", "i.p12", "-passout", "env:ICONOS_P12"]
        openssl.environment = ["ICONOS_P12": password]
        openssl.standardError = FileHandle.nullDevice
        try openssl.run()
        openssl.waitUntilExit()

        let bundle = try Data(contentsOf: folder.appendingPathComponent("i.p12"))
        let options: [String: Any] = [kSecImportExportPassphrase as String: password,
                                      kSecImportToMemoryOnly as String: true]
        var items: CFArray?
        let status = SecPKCS12Import(bundle as CFData, options as CFDictionary, &items)
        guard status == errSecSuccess,
              let first = (items as? [PList])?.first,
              let identity = first[kSecImportItemIdentity as String]
        else { throw IconosError("No se pudo usar la autorización de este Mac (código \(status)).") }
        return identity as! SecIdentity
    }
}

// MARK: - Mensajes con longitud (lockdownd y servicios)

final class Channel {
    let connection: Connection
    init(_ connection: Connection) { self.connection = connection }

    func send(_ message: Any) throws {
        let body = try Plist.encode(message)
        var packet = Data()
        withUnsafeBytes(of: UInt32(body.count).bigEndian) { packet.append(contentsOf: $0) }
        try connection.write(packet + body)
    }

    func receive() throws -> Any {
        let length = Int(try connection.read(4).reduce(0) { $0 << 8 | UInt32($1) })
        guard length <= maxFrame else { throw IconosError("Respuesta demasiado grande.") }
        return try Plist.decode(connection.read(length))
    }

    func request(_ message: Any) throws -> Any {
        try send(message)
        return try receive()
    }
}

// MARK: - lockdownd

final class Lockdown {
    private let deviceID: Int
    private let record: PairRecord
    private let channel: Channel
    private let lock = NSLock()
    private(set) var values: PList = [:]

    init(device: FoundDevice) throws {
        deviceID = device.id
        record = try PairRecord.load(serial: device.serial)
        channel = Channel(try Mux.open(deviceID: device.id, port: 62078))
        let session = try ask(["Request": "StartSession", "HostID": record.hostID,
                               "SystemBUID": record.systemBUID])
        if session["EnableSessionSSL"] as? Bool == true {
            try channel.connection.startTLS(identity: record.identity, expecting: record.deviceCertificate)
        }
        values = try ask(["Request": "GetValue"])["Value"] as? PList ?? [:]
    }

    @discardableResult
    private func ask(_ message: PList) throws -> PList {
        lock.lock()
        defer { lock.unlock() }
        var message = message
        message["Label"] = label
        guard let reply = try channel.request(message) as? PList else {
            throw IconosError("Respuesta no válida del aparato.")
        }
        if let error = reply["Error"] as? String {
            if error == "PasswordProtected" { throw IconosError("El aparato está bloqueado. Desbloquéalo.") }
            throw IconosError("El aparato rechazó la petición: \(error)")
        }
        return reply
    }

    func setValue(_ value: Any, key: String, domain: String) throws {
        try ask(["Request": "SetValue", "Domain": domain, "Key": key, "Value": value])
    }

    func service(_ name: String) throws -> Channel {
        let reply = try ask(["Request": "StartService", "Service": name])
        guard let port = reply["Port"] as? Int else { throw IconosError("No se pudo abrir \(name).") }
        let channel = Channel(try Mux.open(deviceID: deviceID, port: UInt16(port)))
        if reply["EnableServiceSSL"] as? Bool == true {
            try channel.connection.startTLS(identity: record.identity, expecting: record.deviceCertificate)
        }
        return channel
    }
}
