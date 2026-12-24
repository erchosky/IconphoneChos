//  Iconos — Copyright © 2026. Todos los derechos reservados.
//  Socket Unix bloqueante con límite de tiempo, y cifrado TLS por encima.

import Foundation
import Security

/// Conexión con usbmuxd (y, a través de él, con un puerto del aparato).
final class Connection {
    private let descriptor: UnsafeMutablePointer<Int32>
    private var tls: SSLContext?

    init(unixPath: String, timeout: Int = 15) throws {
        let fd = socket(AF_UNIX, SOCK_STREAM, 0)
        var address = sockaddr_un()
        address.sun_family = sa_family_t(AF_UNIX)
        withUnsafeMutableBytes(of: &address.sun_path) { raw in
            raw.copyBytes(from: unixPath.utf8.prefix(raw.count - 1))
        }
        let result = withUnsafePointer(to: &address) {
            $0.withMemoryRebound(to: sockaddr.self, capacity: 1) {
                Darwin.connect(fd, $0, socklen_t(MemoryLayout<sockaddr_un>.size))
            }
        }
        guard fd >= 0, result == 0 else {
            if fd >= 0 { Darwin.close(fd) }
            throw IconosError("No encuentro el servicio de Apple (usbmuxd).")
        }
        descriptor = .allocate(capacity: 1)
        descriptor.initialize(to: fd)
        setTimeout(timeout)
        var on: Int32 = 1
        setsockopt(fd, SOL_SOCKET, SO_NOSIGPIPE, &on, socklen_t(MemoryLayout<Int32>.size))
    }

    deinit {
        close()
        descriptor.deallocate()
    }

    func setTimeout(_ seconds: Int) {
        var value = timeval(tv_sec: seconds, tv_usec: 0)
        let size = socklen_t(MemoryLayout<timeval>.size)
        setsockopt(descriptor.pointee, SOL_SOCKET, SO_RCVTIMEO, &value, size)
        setsockopt(descriptor.pointee, SOL_SOCKET, SO_SNDTIMEO, &value, size)
    }

    func close() {
        if let tls {
            SSLClose(tls)
            self.tls = nil
        }
        if descriptor.pointee >= 0 {
            Darwin.close(descriptor.pointee)
            descriptor.pointee = -1
        }
    }

    func write(_ data: Data) throws {
        var offset = 0
        while offset < data.count {
            var written = 0
            let status: OSStatus = data.withUnsafeBytes { raw in
                let start = raw.baseAddress! + offset
                if let tls {
                    return SSLWrite(tls, start, data.count - offset, &written)
                }
                written = max(0, send(descriptor.pointee, start, data.count - offset, 0))
                return written > 0 ? errSecSuccess : errSSLClosedAbort
            }
            offset += written
            if status != errSecSuccess && !(status == errSSLWouldBlock && written > 0) {
                throw IconosError("Se ha cortado la conexión con el aparato.")
            }
        }
    }

    func read(_ count: Int) throws -> Data {
        var data = Data(count: count)
        var offset = 0
        while offset < count {
            var got = 0
            let status: OSStatus = data.withUnsafeMutableBytes { raw in
                let start = raw.baseAddress! + offset
                if let tls {
                    return SSLRead(tls, start, count - offset, &got)
                }
                got = max(0, recv(descriptor.pointee, start, count - offset, 0))
                return got > 0 ? errSecSuccess : errSSLClosedAbort
            }
            offset += got
            if got == 0 && status != errSecSuccess {
                throw IconosError("El aparato no responde. Desbloquéalo y prueba de nuevo.")
            }
        }
        return data
    }

    /// Cifra la conexión presentando nuestra identidad y exigiendo el certificado del aparato
    /// que se guardó al autorizar el ordenador.
    ///
    /// SecureTransport está marcado como antiguo, pero es la única forma con marcos de Apple de
    /// cifrar una conexión ya abierta a través de usbmuxd.
    func startTLS(identity: SecIdentity, expecting deviceCertificate: Data) throws {
        guard let context = SSLCreateContext(nil, .clientSide, .streamType) else {
            throw IconosError("No se pudo iniciar el cifrado.")
        }
        SSLSetIOFuncs(context, tlsRead, tlsWrite)
        SSLSetConnection(context, descriptor)
        SSLSetProtocolVersionMin(context, .tlsProtocol1)
        SSLSetSessionOption(context, .breakOnServerAuth, true)
        SSLSetCertificate(context, [identity] as CFArray)

        var verified = false
        while true {
            let status = SSLHandshake(context)
            switch status {
            case errSecSuccess:
                guard verified else { throw IconosError("El aparato no se ha identificado.") }
                tls = context
                return
            case errSSLPeerAuthCompleted:
                var trust: SecTrust?
                SSLCopyPeerTrust(context, &trust)
                let chain = trust.flatMap { SecTrustCopyCertificateChain($0) as? [SecCertificate] }
                guard let leaf = chain?.first, SecCertificateCopyData(leaf) as Data == deviceCertificate else {
                    throw IconosError("El aparato no es el que se autorizó; conexión cancelada.")
                }
                verified = true
            case errSSLWouldBlock, errSSLClientCertRequested:
                continue
            default:
                throw IconosError("Falló el cifrado con el aparato (código \(status)).")
            }
        }
    }
}

private func tlsRead(_ connection: SSLConnectionRef, _ data: UnsafeMutableRawPointer,
                     _ length: UnsafeMutablePointer<Int>) -> OSStatus {
    let fd = connection.assumingMemoryBound(to: Int32.self).pointee
    let wanted = length.pointee
    var done = 0
    while done < wanted {
        let got = recv(fd, data + done, wanted - done, 0)
        if got <= 0 {
            length.pointee = done
            return got == 0 ? errSSLClosedGraceful : errSSLClosedAbort
        }
        done += got
    }
    length.pointee = done
    return errSecSuccess
}

private func tlsWrite(_ connection: SSLConnectionRef, _ data: UnsafeRawPointer,
                      _ length: UnsafeMutablePointer<Int>) -> OSStatus {
    let fd = connection.assumingMemoryBound(to: Int32.self).pointee
    let wanted = length.pointee
    var done = 0
    while done < wanted {
        let sent = send(fd, data + done, wanted - done, 0)
        if sent <= 0 {
            length.pointee = done
            return errSSLClosedAbort
        }
        done += sent
    }
    length.pointee = done
    return errSecSuccess
}
