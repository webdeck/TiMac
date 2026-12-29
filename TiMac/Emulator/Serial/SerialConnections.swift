//
//  SerialConnections.swift
//  TiMac
//
//  What each RS232/PIO port is connected to on the Mac, remembered across launches (not in
//  saved states). Files and pipes are kept as security-scoped bookmarks.
//

import Foundation

enum SerialConnectionKind: String, Codable, CaseIterable, Identifiable {
    case none, file, pipe, device, tcpConnect, tcpListen, nullModem, loopback, printer
    var id: String { rawValue }

    var title: String {
        switch self {
        case .none: return "Not connected"
        case .file: return "File"
        case .pipe: return "Named pipe"
        case .device: return "Serial device"
        case .tcpConnect: return "TCP connect"
        case .tcpListen: return "TCP listen"
        case .nullModem: return "Null modem to port"
        case .loopback: return "Loopback plug"
        case .printer: return "Printer (Epson FX-80)"
        }
    }
}

/// A port's connection, as saved.
struct SerialConnection: Codable, Equatable {
    var kind: SerialConnectionKind = .none
    /// File or pipe the TI writes to
    var outputBookmark: Data? = nil
    var outputPath: String? = nil
    /// File: append to it instead of replacing it on connect
    var append = true
    /// File or pipe the TI reads from
    var inputBookmark: Data? = nil
    var inputPath: String? = nil
    /// Serial device path, e.g. /dev/cu.usbserial-1410
    var devicePath: String? = nil
    /// Serial device: the device's CTS gates the TI's sending (optional, so older saved connections decode)
    var handshake: Bool? = nil
    var host: String? = nil
    var port: Int? = nil
    /// Null modem: the other port's index (0-6)
    var peer: Int? = nil
    /// Printer: a Mac printer's name, or nil to save PDFs
    var printerName: String? = nil
    /// Printer: where PDFs go when `printerName` is nil
    var pdfFolderBookmark: Data? = nil
    var pdfFolderPath: String? = nil
    /// Printer: seconds without data that end a job
    var idleSeconds: Double = 5

    var summary: String {
        func file(_ path: String?) -> String { path.map { ($0 as NSString).lastPathComponent } ?? "—" }
        switch kind {
        case .none: return "Not connected"
        case .file:
            return "File: out \(file(outputPath))\(outputPath != nil && append ? " (append)" : ""), in \(file(inputPath))"
        case .pipe: return "Pipe: out \(file(outputPath)), in \(file(inputPath))"
        case .device: return "Serial device \(devicePath ?? "—")" + (handshake == true ? ", hardware handshake" : "")
        case .tcpConnect: return "TCP to \(host ?? "—"):\(port.map(String.init) ?? "—")"
        case .tcpListen: return "TCP listening on \(port.map(String.init) ?? "—")"
        case .nullModem: return "Null modem to \(peer.map { SerialPorts.all[$0].name } ?? "—")"
        case .loopback: return "Loopback plug"
        case .printer:
            return "Printer: " + (printerName ?? "PDF to \(file(pdfFolderPath))") + String(format: ", job ends after %.0f s idle", idleSeconds)
        }
    }
}

enum SerialConnectionError: LocalizedError {
    case message(String)
    var errorDescription: String? {
        switch self { case .message(let text): return text }
    }
}

/// Opens, remembers and reopens the ports' connections. Main thread.
enum SerialConnections {
    static let defaultsPrefix = "SerialPortConnection"
    private static func key(_ index: Int) -> String { "\(defaultsPrefix)\(index)" }

    /// The last error per port, for the explorer
    private(set) static var errors: [String?] = Array(repeating: nil, count: SerialPorts.all.count)
    /// Bumped on every change, so views refresh
    private(set) static var generation = 0

    static func saved(_ index: Int) -> SerialConnection {
        guard let data = UserDefaults.standard.data(forKey: key(index)),
              let connection = try? JSONDecoder().decode(SerialConnection.self, from: data) else { return SerialConnection() }
        return connection
    }

    private static func save(_ connection: SerialConnection, _ index: Int) {
        if (connection.kind == .none) {
            UserDefaults.standard.removeObject(forKey: key(index))
        } else if let data = try? JSONEncoder().encode(connection) {
            UserDefaults.standard.set(data, forKey: key(index))
        }
    }

    /// At launch: reopens every saved connection; failures are shown in the explorer.
    static func restoreAll() {
        for index in SerialPorts.all.indices where saved(index).kind != .none {
            // A null modem's other end opens with it
            if (saved(index).kind == .nullModem), let peer = saved(index).peer, peer < index { continue }
            _ = try? connect(index, saved(index))
        }
    }

    /// Connects a port (and a null modem's other end), saves it, and returns a status line.
    @discardableResult
    static func connect(_ index: Int, _ connection: SerialConnection) throws -> String {
        defer { generation += 1 }
        let port = SerialPorts.all[index]
        // Leaving a null modem frees the other end too
        let old = saved(index)
        if (old.kind == .nullModem), let peer = old.peer, peer != connection.peer || connection.kind != .nullModem {
            try? SerialPorts.all[peer].attach(nil)
            save(SerialConnection(), peer)
        }
        do {
            let endpoint = try makeEndpoint(port, connection)
            try port.attach(endpoint)
            if (connection.kind == .nullModem), let peer = connection.peer {
                let peerPort = SerialPorts.all[peer]
                let peerOld = saved(peer)
                if (peerOld.kind == .nullModem), let theirPeer = peerOld.peer, theirPeer != index {
                    try? SerialPorts.all[theirPeer].attach(nil)
                    save(SerialConnection(), theirPeer)
                }
                try peerPort.attach(NullModemEndpoint(peer: port))
                var back = SerialConnection(kind: .nullModem)
                back.peer = index
                save(back, peer)
                errors[peer] = nil
            }
            save(connection, index)
            errors[index] = nil
            return port.endpointStatus ?? connection.summary
        } catch {
            try? port.attach(nil)
            // Keep the choice, so it's retried at the next launch and shown in the explorer
            save(connection, index)
            errors[index] = error.localizedDescription
            throw error
        }
    }

    static func disconnect(_ index: Int) {
        _ = try? connect(index, SerialConnection())
    }

    static func resolve(_ bookmark: Data?, _ path: String?) throws -> URL? {
        guard let bookmark else { return nil }
        var stale = false
        do {
            let url = try URL(resolvingBookmarkData: bookmark, options: .withSecurityScope, bookmarkDataIsStale: &stale)
            _ = url.startAccessingSecurityScopedResource()
            return url
        } catch {
            throw SerialConnectionError.message("Can't open \(path ?? "the file") again: choose it again.")
        }
    }

    /// A security-scoped bookmark for a file the user chose in a panel.
    static func bookmark(_ url: URL) -> Data? {
        try? url.bookmarkData(options: .withSecurityScope, includingResourceValuesForKeys: nil, relativeTo: nil)
    }

    private static func makeEndpoint(_ port: SerialPort, _ c: SerialConnection) throws -> SerialEndpoint? {
        switch c.kind {
        case .none:
            return nil
        case .file:
            return try FileEndpoint(output: resolve(c.outputBookmark, c.outputPath), append: c.append,
                                    input: resolve(c.inputBookmark, c.inputPath))
        case .pipe:
            // The bookmarks are the pipes' folders
            func pipe(_ bookmark: Data?, _ path: String?) throws -> URL? {
                guard let folder = try resolve(bookmark, path), let path else { return nil }
                return folder.appendingPathComponent((path as NSString).lastPathComponent)
            }
            return try PipeEndpoint(output: pipe(c.outputBookmark, c.outputPath), input: pipe(c.inputBookmark, c.inputPath))
        case .device:
            guard let path = c.devicePath else { throw SerialConnectionError.message("Choose a serial device.") }
            return SerialDeviceEndpoint(path: path, handshake: c.handshake == true)
        case .tcpConnect:
            guard let host = c.host, !host.isEmpty, let p = c.port else { throw SerialConnectionError.message("Enter a host and port.") }
            return TCPEndpoint(host: host, port: p)
        case .tcpListen:
            guard let p = c.port else { throw SerialConnectionError.message("Enter a port to listen on.") }
            return TCPEndpoint(listenPort: p)
        case .nullModem:
            guard let peer = c.peer, peer != port.index, SerialPorts.all.indices.contains(peer) else {
                throw SerialConnectionError.message("Choose another port.")
            }
            guard SerialPorts.all[peer].isParallel == port.isParallel else {
                throw SerialConnectionError.message("A null modem joins two RS232 ports or two PIO ports.")
            }
            return NullModemEndpoint(peer: SerialPorts.all[peer])
        case .loopback:
            return LoopbackEndpoint()
        case .printer:
            return try PrinterEndpoint(printerName: c.printerName, pdfFolder: resolve(c.pdfFolderBookmark, c.pdfFolderPath),
                                       idleSeconds: c.idleSeconds)
        }
    }

    /// Makes the file (empty) or FIFO at `url` if it's missing, then bookmarks it: an output
    /// file chosen in a Save panel, or named over MCP. A FIFO can't be bookmarked, so a pipe keeps
    /// its folder's bookmark (and its path for the name).
    static func makeBookmark(_ url: URL, fifo: Bool) throws -> Data {
        if (fifo) {
            let folder = url.deletingLastPathComponent()
            guard let data = bookmark(folder) else {
                throw SerialConnectionError.message("Can't keep access to the folder \(folder.path): choose the folder.")
            }
            try PipeEndpoint.makeFIFO(url)
            return data
        } else if !FileManager.default.fileExists(atPath: url.path) {
            guard FileManager.default.createFile(atPath: url.path, contents: nil) else {
                throw SerialConnectionError.message("Can't create \(url.path).")
            }
        }
        guard let data = bookmark(url) else { throw SerialConnectionError.message("Can't keep access to \(url.path).") }
        return data
    }

    /// The Mac's serial devices (/dev/cu.*).
    static func deviceList() -> [String] {
        let names = (try? FileManager.default.contentsOfDirectory(atPath: "/dev")) ?? []
        return names.filter { $0.hasPrefix("cu.") }.sorted().map { "/dev/" + $0 }
    }
}
