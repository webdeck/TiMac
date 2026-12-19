//
//  SerialEndpoints.swift
//  TiMac
//
//  The Mac ends of the RS232/PIO ports: files, named pipes, serial devices, TCP, a null modem
//  to another port and a loopback plug. (The printer is in SerialPrinter.swift.)
//

import Foundation
import Network

// MARK: - File

/// Output appends to (or replaces) a file; an input file is read once, on connect, and fed to
/// the TI at the port's pace.
final class FileEndpoint: SerialEndpoint {
    private let outputURL: URL?
    private let append: Bool
    private let inputURL: URL?
    private var handle: FileHandle?
    private var written = 0
    private var inputCount = 0

    init(output: URL?, append: Bool, input: URL?) throws {
        guard output != nil || input != nil else { throw SerialConnectionError.message("Choose an output or input file.") }
        self.outputURL = output
        self.append = append
        self.inputURL = input
    }

    func open(port: SerialPort) throws {
        if let outputURL {
            if !FileManager.default.fileExists(atPath: outputURL.path) || !append {
                guard FileManager.default.createFile(atPath: outputURL.path, contents: nil) else {
                    throw SerialConnectionError.message("Can't write \(outputURL.lastPathComponent).")
                }
            }
            handle = try FileHandle(forWritingTo: outputURL)
            try handle?.seekToEnd()
        }
        if let inputURL {
            let data = try Data(contentsOf: inputURL)
            inputCount = data.count
            port.receive(data)
        }
    }

    func write(_ data: Data) {
        try? handle?.write(contentsOf: data)
        written += data.count
    }

    func close() {
        try? handle?.close()
        handle = nil
    }

    var status: String {
        var parts: [String] = []
        if let outputURL { parts.append("\(written) bytes to \(outputURL.lastPathComponent)") }
        if let inputURL { parts.append("\(inputCount) bytes from \(inputURL.lastPathComponent)") }
        return parts.joined(separator: "; ")
    }
}

// MARK: - Named pipe

/// FIFOs on the Mac (`mkfifo`). The output pipe opens when a reader appears and reopens after it
/// leaves; bytes wait (up to 1 MB) until then. The input pipe holds a writer of its own open, so
/// it never sees end of file between the Mac programs that write to it.
final class PipeEndpoint: SerialEndpoint {
    private let outputURL: URL?
    private let inputURL: URL?
    private let ioQueue = DispatchQueue(label: "TiMac.serial.pipe")
    private var outFD: Int32 = -1
    private var pending = Data()
    private var retryTimer: DispatchSourceTimer?
    private var inFD: Int32 = -1
    private var inKeepAliveFD: Int32 = -1
    private var readSource: DispatchSourceRead?
    private var closed = false
    private var written = 0
    private var read = 0

    init(output: URL?, input: URL?) throws {
        guard output != nil || input != nil else { throw SerialConnectionError.message("Choose an output or input pipe.") }
        self.outputURL = output
        self.inputURL = input
    }

    /// Makes a FIFO at `url` unless one is there; refuses other files.
    static func makeFIFO(_ url: URL) throws {
        var info = stat()
        if (lstat(url.path, &info) == 0) {
            guard (info.st_mode & S_IFMT) == S_IFIFO else {
                throw SerialConnectionError.message("\(url.lastPathComponent) is a file, not a pipe.")
            }
            return
        }
        guard mkfifo(url.path, 0o644) == 0 else {
            throw SerialConnectionError.message("Can't make the pipe \(url.lastPathComponent): \(String(cString: strerror(errno))).")
        }
    }

    func open(port: SerialPort) throws {
        if let outputURL { try Self.makeFIFO(outputURL) }
        if let inputURL {
            try Self.makeFIFO(inputURL)
            inFD = Darwin.open(inputURL.path, O_RDONLY | O_NONBLOCK)
            guard inFD >= 0 else { throw SerialConnectionError.message("Can't open \(inputURL.lastPathComponent).") }
            inKeepAliveFD = Darwin.open(inputURL.path, O_WRONLY | O_NONBLOCK)
            let source = DispatchSource.makeReadSource(fileDescriptor: inFD, queue: ioQueue)
            source.setEventHandler { [weak self, weak port] in
                guard let self, let port else { return }
                var buffer = [UInt8](repeating: 0, count: 4096)
                let n = Darwin.read(self.inFD, &buffer, buffer.count)
                if (n > 0) {
                    self.read += n
                    port.receive(Data(buffer[0..<n]))
                }
            }
            source.resume()
            readSource = source
        }
        if (outputURL != nil) {
            ioQueue.async { [self] in tryOpenOutput() }
        }
    }

    /// On `ioQueue`: opens the output pipe once a reader has it open, else tries again shortly.
    private func tryOpenOutput() {
        guard !closed, outFD < 0, let outputURL else { return }
        let fd = Darwin.open(outputURL.path, O_WRONLY | O_NONBLOCK)
        if (fd >= 0) {
            _ = fcntl(fd, F_SETFL, 0)   // blocking writes from here: this queue waits for the reader
            _ = fcntl(fd, F_SETNOSIGPIPE, 1)
            outFD = fd
            drain()
        } else if (retryTimer == nil) {
            let timer = DispatchSource.makeTimerSource(queue: ioQueue)
            timer.schedule(deadline: .now() + 0.5, repeating: 0.5)
            timer.setEventHandler { [weak self] in
                guard let self else { return }
                self.tryOpenOutput()
                if (self.outFD >= 0) {
                    self.retryTimer?.cancel()
                    self.retryTimer = nil
                }
            }
            timer.resume()
            retryTimer = timer
        }
    }

    private func drain() {
        while !pending.isEmpty, outFD >= 0 {
            let n = pending.withUnsafeBytes { Darwin.write(outFD, $0.baseAddress, $0.count) }
            if (n > 0) {
                written += n
                pending.removeFirst(n)
            } else {
                // The reader left: wait for the next one
                Darwin.close(outFD)
                outFD = -1
                tryOpenOutput()
                return
            }
        }
    }

    func write(_ data: Data) {
        ioQueue.async { [self] in
            guard !closed, outputURL != nil else { return }
            pending.append(data)
            if (pending.count > 1 << 20) { pending.removeFirst(pending.count - (1 << 20)) }
            if (outFD >= 0) { drain() } else { tryOpenOutput() }
        }
    }

    func close() {
        ioQueue.sync {
            closed = true
            retryTimer?.cancel()
            retryTimer = nil
            readSource?.cancel()
            readSource = nil
            for fd in [outFD, inFD, inKeepAliveFD] where fd >= 0 { Darwin.close(fd) }
            outFD = -1
            inFD = -1
            inKeepAliveFD = -1
        }
    }

    var status: String {
        var parts: [String] = []
        if let outputURL {
            parts.append("\(written) bytes to \(outputURL.lastPathComponent)" + (outFD < 0 ? " (waiting for a reader)" : ""))
        }
        if let inputURL { parts.append("\(read) bytes from \(inputURL.lastPathComponent)") }
        return parts.joined(separator: "; ")
    }
}

// MARK: - Serial device

/// A Mac serial port (/dev/cu.*), set to the baud rate and format the TI programs. The TI's RTS
/// drives RTS and DTR is held on. With `handshake`, the device's CTS is the TI's CTS and DSR
/// (polled every 5 ms), so a far end that drops RTS stops the 9902 sending; without it the TI
/// always sees the far end ready (3-wire cables leave CTS low).
final class SerialDeviceEndpoint: SerialEndpoint {
    let path: String
    let handshake: Bool
    private var fd: Int32 = -1
    private var readSource: DispatchSourceRead?
    private var lineTimer: DispatchSourceTimer?
    private let ioQueue = DispatchQueue(label: "TiMac.serial.device")
    private var settings = SerialLineSettings()
    private var written = 0
    private var read = 0

    init(path: String, handshake: Bool = false) {
        self.path = path
        self.handshake = handshake
    }

    func open(port: SerialPort) throws {
        fd = Darwin.open(path, O_RDWR | O_NOCTTY | O_NONBLOCK)
        guard fd >= 0 else {
            throw SerialConnectionError.message("Can't open \(path): \(String(cString: strerror(errno))).")
        }
        var t = termios()
        tcgetattr(fd, &t)
        cfmakeraw(&t)
        t.c_cflag |= tcflag_t(CLOCAL | CREAD)
        tcsetattr(fd, TCSANOW, &t)
        var dtr = Int32(TIOCM_DTR)
        _ = ioctl(fd, TIOCMBIS, &dtr)
        let source = DispatchSource.makeReadSource(fileDescriptor: fd, queue: ioQueue)
        source.setEventHandler { [weak self, weak port] in
            guard let self, let port else { return }
            var buffer = [UInt8](repeating: 0, count: 4096)
            let n = Darwin.read(self.fd, &buffer, buffer.count)
            if (n > 0) {
                self.read += n
                port.receive(Data(buffer[0..<n]))
            }
        }
        source.resume()
        readSource = source
        if (handshake) {
            let timer = DispatchSource.makeTimerSource(queue: ioQueue)
            timer.schedule(deadline: .now(), repeating: .milliseconds(5))
            timer.setEventHandler { [weak self, weak port] in
                guard let self, let port, self.fd >= 0 else { return }
                var bits: Int32 = 0
                if (ioctl(self.fd, TIOCMGET, &bits) == 0) {
                    port.remoteReady = bits & TIOCM_CTS != 0
                }
            }
            timer.resume()
            lineTimer = timer
        }
    }

    func lineSettingsChanged(_ s: SerialLineSettings) {
        ioQueue.async { [self] in
            guard fd >= 0 else { return }
            let old = settings
            settings = s
            if (s.baud != old.baud || s.dataBits != old.dataBits || s.parity != old.parity || s.stopBits != old.stopBits) {
                var t = termios()
                tcgetattr(fd, &t)
                t.c_cflag &= ~tcflag_t(CSIZE | PARENB | PARODD | CSTOPB)
                t.c_cflag |= tcflag_t([5: CS5, 6: CS6, 7: CS7][s.dataBits] ?? CS8)
                if (s.parity != "N") { t.c_cflag |= tcflag_t(PARENB) }
                if (s.parity == "O") { t.c_cflag |= tcflag_t(PARODD) }
                if (s.stopBits != "1") { t.c_cflag |= tcflag_t(CSTOPB) }
                // After IOSSIOSPEED the speed reads back as e.g. 9615, which tcsetattr rejects
                // (EINVAL), dropping the format change; the real rate is set again below
                cfsetspeed(&t, speed_t(B9600))
                tcsetattr(fd, TCSANOW, &t)
                if (s.baud > 0) {
                    // IOSSIOSPEED takes any rate (the 9902's 9615 for "9600" too)
                    var speed = speed_t(s.baud.rounded())
                    _ = ioctl(fd, 0x8008_5402 /* IOSSIOSPEED */, &speed)
                }
            }
            if (s.rts != old.rts) {
                var bit = Int32(TIOCM_RTS)
                _ = ioctl(fd, s.rts ? TIOCMBIS : TIOCMBIC, &bit)
            }
            if (s.isBreak != old.isBreak) {
                _ = ioctl(fd, s.isBreak ? TIOCSBRK : TIOCCBRK)
            }
        }
    }

    func write(_ data: Data) {
        ioQueue.async { [self] in
            guard fd >= 0 else { return }
            var offset = 0
            while offset < data.count {
                let n = data.withUnsafeBytes { Darwin.write(fd, $0.baseAddress! + offset, $0.count - offset) }
                if (n > 0) {
                    offset += n
                    written += n
                } else if (errno == EAGAIN) {
                    usleep(1000)
                } else {
                    return
                }
            }
        }
    }

    func close() {
        ioQueue.sync {
            readSource?.cancel()
            readSource = nil
            lineTimer?.cancel()
            lineTimer = nil
            if (fd >= 0) { Darwin.close(fd) }
            fd = -1
        }
    }

    var status: String {
        var s = "\(path): \(written) bytes out, \(read) in"
        if (handshake), fd >= 0 {
            var bits: Int32 = 0
            if (ioctl(fd, TIOCMGET, &bits) == 0) { s += bits & TIOCM_CTS != 0 ? "; CTS on" : "; CTS off" }
        }
        return s
    }
}

// MARK: - TCP

/// Connects to host:port, or listens on a port for one client at a time (a newer client
/// replaces the older).
final class TCPEndpoint: SerialEndpoint {
    private let host: String?
    private let port: Int
    private let netQueue = DispatchQueue(label: "TiMac.serial.tcp")
    private var listener: NWListener?
    private var connection: NWConnection?
    private weak var serialPort: SerialPort?
    private var state = "starting"
    private var written = 0
    private var read = 0

    init(host: String, port: Int) {
        self.host = host
        self.port = port
    }

    init(listenPort: Int) {
        self.host = nil
        self.port = listenPort
    }

    func open(port serialPort: SerialPort) throws {
        self.serialPort = serialPort
        guard let nwPort = NWEndpoint.Port(rawValue: UInt16(clamping: port)), port > 0 else {
            throw SerialConnectionError.message("\(port) isn't a TCP port.")
        }
        if let host {
            start(NWConnection(host: NWEndpoint.Host(host), port: nwPort, using: .tcp))
        } else {
            let listener = try NWListener(using: .tcp, on: nwPort)
            listener.newConnectionHandler = { [weak self] connection in
                guard let self else { return }
                self.connection?.cancel()
                self.start(connection)
            }
            listener.stateUpdateHandler = { [weak self] newState in
                guard let self else { return }
                if case .failed(let error) = newState { self.state = "listen failed: \(error)" }
                if case .ready = newState, self.connection == nil { self.state = "listening on \(self.port)" }
            }
            listener.start(queue: netQueue)
            self.listener = listener
        }
    }

    private func start(_ connection: NWConnection) {
        self.connection = connection
        connection.stateUpdateHandler = { [weak self, weak connection] newState in
            guard let self, let connection, connection === self.connection else { return }
            switch newState {
            case .ready: self.state = "connected to \(connection.endpoint)"
            case .waiting(let error): self.state = "waiting: \(error)"
            case .failed(let error): self.state = "failed: \(error)"
            case .cancelled: self.state = self.host == nil ? "listening on \(self.port)" : "closed"
            default: break
            }
        }
        connection.start(queue: netQueue)
        receive(connection)
    }

    private func receive(_ connection: NWConnection) {
        connection.receive(minimumIncompleteLength: 1, maximumLength: 4096) { [weak self, weak connection] data, _, isComplete, error in
            guard let self, let connection else { return }
            if let data, !data.isEmpty {
                self.read += data.count
                self.serialPort?.receive(data)
            }
            if (isComplete || error != nil) {
                connection.cancel()
                if (connection === self.connection) {
                    self.connection = nil
                    self.state = self.host == nil ? "listening on \(self.port)" : "closed by the other end"
                }
                return
            }
            self.receive(connection)
        }
    }

    func write(_ data: Data) {
        netQueue.async { [self] in
            guard let connection else { return }
            written += data.count
            connection.send(content: data, completion: .idempotent)
        }
    }

    func close() {
        netQueue.sync {
            connection?.cancel()
            connection = nil
            listener?.cancel()
            listener = nil
        }
    }

    var status: String { "\(state); \(written) bytes out, \(read) in" }
}

// MARK: - Null modem and loopback

/// Crosses this port's output to another port's input (the other port has one back to here).
final class NullModemEndpoint: SerialEndpoint {
    private weak var peer: SerialPort?

    init(peer: SerialPort) {
        self.peer = peer
    }

    func open(port: SerialPort) throws {}
    func write(_ data: Data) { peer?.receive(data) }
    func close() {}
    var status: String { "Null modem to \(peer?.name ?? "—")" }
}

/// TX wired back to RX.
final class LoopbackEndpoint: SerialEndpoint {
    private weak var port: SerialPort?
    func open(port: SerialPort) throws { self.port = port }
    func write(_ data: Data) { port?.receive(data) }
    func close() {}
    var status: String { "Loopback plug" }
}
