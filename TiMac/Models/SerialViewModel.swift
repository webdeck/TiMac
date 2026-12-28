//
//  SerialViewModel.swift
//  TiMac
//
//  The Serial Explorer: one RS232/PIO port at a time, its Mac connection, its traffic as hex
//  and as a terminal, its TMS9902 or PIO latch, and the printer's pages.
//

import AppKit

enum SerialTab: String, CaseIterable, Identifiable {
    case log = "Log"
    case terminal = "Terminal"
    case registers = "Registers"
    case printer = "Printer"

    var id: String { rawValue }
}

@MainActor
@Observable
final class SerialViewModel: RefreshableViewModel {
    var selectedPort = 0 {
        didSet {
            loaded = nil
            logTotal = -1
            connectionGeneration = -1
            printerMessage = nil
            refresh()
        }
    }
    var selectedTab: SerialTab = .log {
        didSet {
            // Each tab builds its own text from the log
            logTotal = -1
            refresh()
        }
    }

    /// The connection being edited; Connect applies it.
    var draft = SerialConnection()
    /// The saved connection `draft` started from; nil loads it again
    @ObservationIgnored private var loaded: SerialConnection?

    /// Why each port is missing from the TI; "" for a fitted one
    private(set) var portNotes = [String](repeating: "", count: SerialPorts.all.count)
    private(set) var connectionSummary = ""
    private(set) var status = ""
    private(set) var error: String? = nil
    private(set) var lineSettings = ""
    private(set) var pendingInput = 0
    private(set) var isLogPaused = false
    private(set) var logLines: [String] = []
    private(set) var terminalText = ""
    private(set) var registerRows: [SerialRegisterRow] = []
    private(set) var pages: [CGImage] = []
    private(set) var printerMessage: String? = nil
    private(set) var devices: [String] = []
    private var logTotal = -1
    private var connectionGeneration = -1

    /// Bytes shown in the log and terminal (the port keeps more)
    static let shownBytes = 4096

    var port: SerialPort { SerialPorts.all[selectedPort] }
    var isPrinter: Bool { port.currentEndpoint is PrinterEndpoint }

    init() {
        refresh()
    }

    func refresh() {
        update(\.portNotes, to: SerialPorts.all.map(SerialPorts.missingNote))
        if (connectionGeneration != SerialConnections.generation) {
            connectionGeneration = SerialConnections.generation
            let connection = SerialConnections.saved(selectedPort)
            update(\.connectionSummary, to: connection.summary)
            // Changed elsewhere (the MCP server, a null modem's other end): the form follows. Another
            // port's change leaves edits here alone.
            if (connection != loaded) {
                loaded = connection
                draft = connection
                if (connection.kind == .device) { refreshDevices() }
            }
            update(\.error, to: SerialConnections.errors[selectedPort])
        }
        update(\.status, to: port.endpointStatus ?? "")
        update(\.lineSettings, to: port.isParallel ? "" : port.lineSettings.summary)
        update(\.pendingInput, to: port.pendingInputCount)
        switch selectedTab {
        case .log, .terminal: refreshLog()
        case .registers: refreshRegisters()
        case .printer: refreshPages()
        }
    }

    private func refreshLog() {
        guard !isLogPaused else { return }
        let (entries, total) = port.logSnapshot()
        guard total != logTotal else { return }
        logTotal = total
        let shown = entries.suffix(Self.shownBytes)
        if (selectedTab == .log) {
            logLines = Self.hexLines(Array(shown))
        } else {
            terminalText = Self.terminal(shown.filter(\.isOutput).map(\.byte))
        }
    }

    /// Runs of one direction, 16 bytes a line: "TX  48 45 4C …  |HEL…|"
    static func hexLines(_ entries: [SerialLogEntry]) -> [String] {
        var lines: [String] = []
        var run: [UInt8] = []
        var isOutput = entries.first?.isOutput ?? true
        func flush() {
            guard !run.isEmpty else { return }
            let hex = run.map { String(format: "%02X", $0) }.joined(separator: " ")
            let text = String(run.map { (0x20...0x7e).contains($0) ? Character(UnicodeScalar($0)) : "." })
            lines.append("\(isOutput ? "TX" : "RX")  \(hex.padding(toLength: 47, withPad: " ", startingAt: 0))  |\(text)|")
            run.removeAll()
        }
        for entry in entries {
            if (entry.isOutput != isOutput || run.count == 16) {
                flush()
                isOutput = entry.isOutput
            }
            run.append(entry.byte)
        }
        flush()
        return lines
    }

    /// What the TI sent, as a terminal would show it: CR and LF end lines, BS erases.
    static func terminal(_ bytes: [UInt8]) -> String {
        var text = ""
        var lastWasCR = false
        for byte in bytes {
            switch byte {
            case 0x0d:
                text.append("\n")
                lastWasCR = true
                continue
            case 0x0a:
                if (!lastWasCR) { text.append("\n") }
            case 0x08:
                if let last = text.last, last != "\n" { text.removeLast() }
            case 0x0c:
                text.append("\n— form feed —\n")
            case 0x20...0x7e:
                text.append(Character(UnicodeScalar(byte)))
            default:
                break
            }
            lastWasCR = false
        }
        return text
    }

    private func refreshRegisters() {
        guard let cardIndex = port.card else {
            let rows = TMS9900CPU.shared.synchronized { (MemoryBus.shared.module?.board as? MiniwriterBoard)?.portRows ?? [] }
            update(\.registerRows, to: rows.map { SerialRegisterRow(name: $0.label, value: $0.value) })
            return
        }
        let card = MemoryBus.shared.rs232Cards[cardIndex]
        guard card.isEnabled else {
            update(\.registerRows, to: [])
            return
        }
        let index = port.index % 3
        let rows: [SerialRegisterRow] = TMS9900CPU.shared.synchronized {
            func b(_ v: Bool) -> String { v ? "1" : "0" }
            var rows = [SerialRegisterRow(name: "Card", value: "CRU >\(String(format: "%04X", RS232Card.cruBases[card.cardIndex])), LED \(card.isLEDOn ? "on" : "off"), latch >\(card.latch.hex())")]
            if (index == 2) {
                rows += [
                    SerialRegisterRow(name: "Direction", value: card.pioDirectionIn ? "in" : "out"),
                    SerialRegisterRow(name: "Output latch", value: ">\(card.pioOutBuffer.hex())"),
                    SerialRegisterRow(name: "Input latch", value: ">\(card.pioInBuffer.hex())"),
                    SerialRegisterRow(name: "Handshake", value: "out \(b(card.pioHandshakeOut)), in \(b(card.pioHandshakeIn))"),
                ]
                return rows
            }
            let u = card.uarts[index]
            rows += [
                SerialRegisterRow(name: "Format", value: port.lineSettings.summary),
                SerialRegisterRow(name: "Control", value: "RCL \(u.RCL) (\(u.dataBits) bits), CLK4M \(b(u.CLK4M)), parity \(u.parity), STOPB \(u.STOPB) (\(u.stopBits))"),
                SerialRegisterRow(name: "Receive rate", value: String(format: ">%03X%@ = %.0f bps", u.RDR, u.RDV8 ? " /8" : "", u.receiveBaud)),
                SerialRegisterRow(name: "Transmit rate", value: String(format: ">%03X%@ = %.0f bps", u.XDR, u.XDV8 ? " /8" : "", u.transmitBaud)),
                SerialRegisterRow(name: "Interval", value: String(format: ">%02X = %.0f µs", u.TMR, Double(u.TMR) * 64 / (u.clockRate / (u.CLK4M ? 4 : 3)) * 1e6)),
                SerialRegisterRow(name: "Buffers", value: "RBR >\(u.RBR.hex()) (RBRL \(b(u.RBRL))), XBR >\(u.XBR.hex()) (XBRE \(b(u.XBRE))), XSR >\(u.XSR.hex()) (XSRE \(b(u.XSRE)))"),
                SerialRegisterRow(name: "Errors", value: "RPER \(b(u.RPER)), ROVER \(b(u.ROVER)), RFER \(b(u.RFER))"),
                SerialRegisterRow(name: "Lines", value: "RTS \(b(u.RTSout)) (RTSON \(b(u.RTSON))), CTS \(b(u.CTSin)), DSR \(b(u.DSRin)), BRK \(b(u.BRKout)), CRU CTS out \(port.lineSettings.ctsOut ? "asserted" : "cleared")"),
                SerialRegisterRow(name: "Interrupts", value: "INT \(b(u.INT)); enabled: RIENB \(b(u.RIENB)), XBIENB \(b(u.XBIENB)), TIMENB \(b(u.TIMENB)), DSCENB \(b(u.DSCENB)); TIMELP \(b(u.TIMELP)), TIMERR \(b(u.TIMERR)), DSCH \(b(u.DSCH))"),
                SerialRegisterRow(name: "Loading", value: [u.LDCTRL ? "control" : nil, u.LDIR ? "interval" : nil, u.LRDR ? "receive rate" : nil, u.LXDR ? "transmit rate" : nil].compactMap { $0 }.joined(separator: ", ").ifEmpty("transmit buffer")),
            ]
            return rows
        }
        update(\.registerRows, to: rows)
    }

    private func refreshPages() {
        guard let printer = port.currentEndpoint as? PrinterEndpoint else {
            if (!pages.isEmpty) { pages = [] }
            return
        }
        // Rendering pages is costly: only when the log moved
        let total = port.logSnapshot().total
        guard total != logTotal else { return }
        logTotal = total
        pages = printer.pages
    }

    // MARK: Actions

    func setLogPaused(_ paused: Bool) {
        isLogPaused = paused
        logTotal = -1
        refresh()
    }

    func clearLog() {
        port.clearLog()
        logTotal = -1
        refresh()
    }

    /// Saves the whole log (up to 64K bytes) as hex lines.
    func exportLog() {
        let panel = NSSavePanel()
        panel.nameFieldStringValue = "\(port.name.replacingOccurrences(of: "/", with: "-")) log.txt"
        guard let url = Automation.run(panel).first else { return }
        let text = Self.hexLines(port.logSnapshot().entries).joined(separator: "\n") + "\n"
        try? text.write(to: url, atomically: true, encoding: .utf8)
    }

    /// Typed in the terminal: bytes for the TI.
    func send(_ text: String) {
        let data = text.replacingOccurrences(of: "\n", with: "\r").data(using: .isoLatin1, allowLossyConversion: true) ?? Data()
        port.receive(data)
        refresh()
    }

    func connect() {
        do {
            printerMessage = nil
            try SerialConnections.connect(selectedPort, draft)
        } catch {}
        connectionGeneration = -1
        logTotal = -1
        refresh()
    }

    func disconnect() {
        SerialConnections.disconnect(selectedPort)
        loaded = nil
        connectionGeneration = -1
        refresh()
    }

    func refreshDevices() {
        devices = SerialConnections.deviceList()
    }

    var printerNames: [String] { NSPrinter.printerNames }

    func printNow() {
        printerMessage = (port.currentEndpoint as? PrinterEndpoint)?.printNow() ?? "Nothing to print"
        logTotal = -1
        refresh()
    }

    func discardJob() {
        (port.currentEndpoint as? PrinterEndpoint)?.discard()
        printerMessage = "Job discarded"
        logTotal = -1
        refresh()
    }

    // MARK: Choosing files

    func chooseOutputFile() {
        let panel = NSSavePanel()
        panel.title = "File for \(port.name) output"
        panel.nameFieldStringValue = "\(port.name.replacingOccurrences(of: "/", with: "-")).txt"
        panel.canCreateDirectories = true
        guard let url = Automation.run(panel).first else { return }
        do {
            draft.outputBookmark = try SerialConnections.makeBookmark(url, fifo: false)
            draft.outputPath = url.path
        } catch { self.error = error.localizedDescription }
    }

    func chooseInputFile() {
        let panel = NSOpenPanel()
        panel.title = "File for \(port.name) to read"
        guard let url = Automation.run(panel).first else { return }
        draft.inputBookmark = SerialConnections.bookmark(url)
        draft.inputPath = url.path
    }

    /// A pipe is named in a folder (a FIFO can't be bookmarked; its folder can).
    func choosePipe(output: Bool) {
        let panel = NSSavePanel()
        panel.title = output ? "Pipe for \(port.name) output" : "Pipe for \(port.name) input"
        panel.message = "A named pipe (FIFO) is made here unless one exists."
        panel.nameFieldStringValue = "\(port.name.replacingOccurrences(of: "/", with: "-")).\(output ? "out" : "in")"
        panel.canCreateDirectories = true
        guard let url = Automation.run(panel).first else { return }
        // The Save panel grants only the file: ask for its folder too, so the pipe reopens at launch
        let folderPanel = NSOpenPanel()
        folderPanel.canChooseDirectories = true
        folderPanel.canChooseFiles = false
        folderPanel.directoryURL = url.deletingLastPathComponent()
        folderPanel.message = "Allow TiMac to open pipes in this folder."
        folderPanel.prompt = "Allow"
        guard let folder = Automation.run(folderPanel).first else { return }
        let pipeURL = folder.appendingPathComponent(url.lastPathComponent)
        do {
            let bookmark = try SerialConnections.makeBookmark(pipeURL, fifo: true)
            if (output) {
                draft.outputBookmark = bookmark
                draft.outputPath = pipeURL.path
            } else {
                draft.inputBookmark = bookmark
                draft.inputPath = pipeURL.path
            }
        } catch { self.error = error.localizedDescription }
    }

    func choosePDFFolder() {
        let panel = NSOpenPanel()
        panel.canChooseDirectories = true
        panel.canChooseFiles = false
        panel.canCreateDirectories = true
        panel.prompt = "Choose"
        guard let url = Automation.run(panel).first else { return }
        draft.pdfFolderBookmark = SerialConnections.bookmark(url)
        draft.pdfFolderPath = url.path
    }
}

struct SerialRegisterRow: Equatable, Identifiable {
    var name: String
    var value: String
    var id: String { name }
}

private extension String {
    func ifEmpty(_ other: String) -> String { isEmpty ? other : self }
}
