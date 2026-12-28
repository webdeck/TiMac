//
//  SerialPort.swift
//  TiMac
//
//  One of the six ports of the two RS232/PIO cards (RS232/1-4, PIO/1-2), or the Miniwriter III+
//  cartridge's, and what it's connected to on the Mac. The card calls it on the CPU thread; endpoints call it on their own queues.
//

import Foundation

/// The line format the TI programmed into a port's TMS9902, passed to endpoints that care
/// (a real serial device).
struct SerialLineSettings: Equatable {
    var baud: Double = 0
    var dataBits = 8
    /// "N", "E" or "O"
    var parity = "N"
    /// "1", "1.5" or "2"
    var stopBits = "1"
    var rts = false
    var isBreak = false
    /// The card's CRU CTS bit (pin 5), which software uses as its DTR-like handshake out.
    var ctsOut = false

    var summary: String {
        baud > 0 ? String(format: "%.0f %d%@%@", baud, dataBits, parity, stopBits) : "not set"
    }
}

/// A byte that crossed the port, for the Serial Explorer and the MCP log.
struct SerialLogEntry {
    var time: TimeInterval
    /// true: from the TI (TX); false: to the TI (RX)
    var isOutput: Bool
    var byte: UInt8
}

/// Where a port's bytes go on the Mac.
protocol SerialEndpoint: AnyObject {
    /// Starts I/O. Input goes to `port.receive(_:)`.
    func open(port: SerialPort) throws
    /// Bytes from the TI, on the port's queue.
    func write(_ data: Data)
    /// The TI changed baud, format or RTS (serial devices mirror it).
    func lineSettingsChanged(_ settings: SerialLineSettings)
    func close()
    /// Shown in the explorer: "Writing to log.txt", "Listening on 2323 (1 client)"
    var status: String { get }
}

extension SerialEndpoint {
    func lineSettingsChanged(_ settings: SerialLineSettings) {}
}

final class SerialPort {
    /// 0-5: card 1's RS232/1, RS232/2, PIO/1, then card 2's RS232/3, RS232/4, PIO/2; 6: the Miniwriter III+'s
    let index: Int
    /// What the TI calls it. The DSR numbers ports by the order it finds the cards, so with card 1
    /// not fitted, card 2's ports are RS232/1, RS232/2 and PIO/1 (docs/rs232.md)
    var name: String {
        guard let card else { return "Miniwriter PIO" }
        let n = (card == 1 && !SerialPorts.cardFitted[0]) ? index - 3 : index
        return n % 3 == 2 ? "PIO/\(n / 3 + 1)" : "RS232/\(n / 3 * 2 + n % 3 + 1)"
    }
    var isParallel: Bool { card == nil || index % 3 == 2 }
    /// 0 or 1: the card at >1300 or >1500; nil for the Miniwriter III+, whose port only sends
    var card: Int? { index < 6 ? index / 3 : nil }

    static let logCapacity = 65536

    private let lock = NSLock()
    private var input: [UInt8] = []
    private var inputHead = 0
    private var pendingOutput = Data()
    private var isFlushScheduled = false
    private var log: [SerialLogEntry] = []
    private var logStart = 0
    /// Bytes logged since launch (TX, RX), so viewers can tell what's new
    private(set) var totalLogged = 0
    private var endpoint: SerialEndpoint?
    private var remoteReadyValue = true
    private var lineSettingsValue = SerialLineSettings()

    let queue: DispatchQueue

    init(index: Int) {
        self.index = index
        self.queue = DispatchQueue(label: "TiMac.serial.\(index)")
        log.reserveCapacity(Self.logCapacity)
    }

    // MARK: Card side (CPU thread)

    /// A byte from the TI.
    func transmit(_ byte: UInt8) {
        lock.lock()
        appendLog(SerialLogEntry(time: Date.timeIntervalSinceReferenceDate, isOutput: true, byte: byte))
        guard endpoint != nil else {
            lock.unlock()
            return
        }
        pendingOutput.append(byte)
        let schedule = !isFlushScheduled
        isFlushScheduled = true
        lock.unlock()
        if (schedule) {
            queue.async { [self] in flushOutput() }
        }
    }

    /// The next byte for the TI, if any. Logged as it's taken.
    func takeInputByte() -> UInt8? {
        lock.lock()
        defer { lock.unlock() }
        guard inputHead < input.count else { return nil }
        let byte = input[inputHead]
        inputHead += 1
        if (inputHead == input.count) {
            input.removeAll(keepingCapacity: true)
            inputHead = 0
        } else if (inputHead > 4096) {
            input.removeFirst(inputHead)
            inputHead = 0
        }
        appendLog(SerialLogEntry(time: Date.timeIntervalSinceReferenceDate, isOutput: false, byte: byte))
        return byte
    }

    /// Puts a byte the TI never read back in front of the input (its 9902 was reset holding it).
    func unreadInputByte(_ byte: UInt8) {
        lock.withLock { input.insert(byte, at: inputHead) }
    }

    var hasInput: Bool { lock.withLock { inputHead < input.count } }
    var pendingInputCount: Int { lock.withLock { input.count - inputHead } }

    /// Whether anything is connected to take bytes (the PIO's handshake needs a receiver).
    var isConnected: Bool { lock.withLock { endpoint != nil } }

    /// DTR in (the 9902's CTS and DSR): the remote side is ready. Pulled up unless a serial
    /// device says otherwise.
    var remoteReady: Bool {
        get { lock.withLock { remoteReadyValue } }
        set { lock.withLock { remoteReadyValue = newValue } }
    }

    func setLineSettings(_ settings: SerialLineSettings) {
        lock.lock()
        guard settings != lineSettingsValue else {
            lock.unlock()
            return
        }
        lineSettingsValue = settings
        let endpoint = self.endpoint
        lock.unlock()
        if let endpoint {
            queue.async { endpoint.lineSettingsChanged(settings) }
        }
    }

    var lineSettings: SerialLineSettings { lock.withLock { lineSettingsValue } }

    // MARK: Mac side

    /// Bytes for the TI (from an endpoint, the terminal or MCP).
    func receive(_ data: Data) {
        guard !data.isEmpty, card != nil else { return }
        lock.withLock { input.append(contentsOf: data) }
    }

    func clearInput() {
        lock.withLock {
            input.removeAll()
            inputHead = 0
        }
    }

    /// Replaces the endpoint (nil disconnects) and empties the input. The old one is closed on the port's queue.
    func attach(_ newEndpoint: SerialEndpoint?) throws {
        lock.lock()
        let old = endpoint
        endpoint = nil
        pendingOutput.removeAll()
        // Bytes the old connection sent and the TI never read don't outlive it
        input.removeAll()
        inputHead = 0
        remoteReadyValue = true
        lock.unlock()
        if let old {
            queue.sync { old.close() }
        }
        guard let newEndpoint else { return }
        try newEndpoint.open(port: self)
        let settings = lineSettings
        lock.withLock { endpoint = newEndpoint }
        queue.async { newEndpoint.lineSettingsChanged(settings) }
    }

    var endpointStatus: String? { lock.withLock { endpoint?.status } }
    var currentEndpoint: SerialEndpoint? { lock.withLock { endpoint } }

    private func flushOutput() {
        lock.lock()
        let data = pendingOutput
        pendingOutput.removeAll(keepingCapacity: true)
        isFlushScheduled = false
        let endpoint = self.endpoint
        lock.unlock()
        if !data.isEmpty, let endpoint {
            endpoint.write(data)
        }
    }

    // MARK: Log

    /// Call with the lock held.
    private func appendLog(_ entry: SerialLogEntry) {
        if (log.count < Self.logCapacity) {
            log.append(entry)
        } else {
            log[logStart] = entry
            logStart = (logStart + 1) % Self.logCapacity
        }
        totalLogged += 1
    }

    /// The log in order, oldest first, and the running total (to spot new entries).
    func logSnapshot() -> (entries: [SerialLogEntry], total: Int) {
        lock.withLock {
            (Array(log[logStart...] + log[..<logStart]), totalLogged)
        }
    }

    func clearLog() {
        lock.withLock {
            log.removeAll(keepingCapacity: true)
            logStart = 0
        }
    }
}

/// The cards' six ports and the Miniwriter III+'s, whether or not they're fitted.
enum SerialPorts {
    static let all: [SerialPort] = (0..<7).map { SerialPort(index: $0) }
    static var miniwriter: SerialPort { all[6] }

    /// Which cards are fitted; set by `MemoryBus.fitMemoryCards()`, read for the ports' names
    static var cardFitted = [false, false]
    /// Card 1 is the nanoPEB's serial port: it has no RS232/2 or PIO
    static var isNanoPEB = false
    /// Why the TI has no such port now, for the port lists; "" for one it has
    static func missingNote(_ port: SerialPort) -> String {
        guard let card = port.card else {
            return MemoryBus.shared.module?.board is MiniwriterBoard ? "" : " (cartridge not inserted)"
        }
        if (isNanoPEB && (1...2).contains(port.index)) { return " (not on the nanoPEB)" }
        return cardFitted[card] ? "" : " (card \(card + 1) not fitted)"
    }

    /// "RS232/1", "rs232/3", "PIO/2", "PIO" (= PIO/1), "RS232" (= RS232/1), as the TI names them
    /// (a fitted card's port first), 1-6 for the ports in card order, or "Miniwriter PIO"
    static func named(_ name: String) -> SerialPort? {
        var key = name.uppercased().replacingOccurrences(of: " ", with: "")
        if let n = Int(key), (1...6).contains(n) { return all[n - 1] }
        if (key.hasPrefix("MINIWRITER")) { return miniwriter }
        if (key == "RS232") { key = "RS232/1" }
        if (key == "PIO") { key = "PIO/1" }
        return all.first { $0.name == key && missingNote($0).isEmpty } ?? all.first { $0.name == key }
    }
}
