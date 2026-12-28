//
//  MCPSerialTool.swift
//  TiMac
//
//  The MCP server's `serial` tool: the RS232/PIO cards, the Miniwriter III+, their ports' Mac connections, traffic
//  and the emulated printer.
//

import AppKit

extension MCPTools {
    /// One port's lines for `state`
    static func serialPortText(_ port: SerialPort) -> String {
        var lines = ["\(port.name): \(SerialConnections.saved(port.index).summary)"]
        if let status = port.endpointStatus { lines.append("  status: \(status)") }
        if let error = SerialConnections.errors[port.index] { lines.append("  error: \(error)") }
        lines.append("  bytes logged \(port.logSnapshot().total), waiting for the TI \(port.pendingInputCount)")
        guard let cardIndex = port.card else {
            let rows = TMS9900CPU.shared.synchronized { (MemoryBus.shared.module?.board as? MiniwriterBoard)?.portRows ?? [] }
            return (lines + rows.map { "  \($0.label): \($0.value)" }).joined(separator: "\n")
        }
        let card = MemoryBus.shared.rs232Cards[cardIndex]
        guard card.isEnabled else { return lines.joined(separator: "\n") }
        let detail: String = TMS9900CPU.shared.synchronized {
            if (port.isParallel) {
                return "  PIO: direction \(card.pioDirectionIn ? "in" : "out"), out >\(card.pioOutBuffer.hex()), in >\(card.pioInBuffer.hex()), "
                    + "handshake out \(card.pioHandshakeOut ? 1 : 0) in \(card.pioHandshakeIn ? 1 : 0)"
            }
            let u = card.uarts[port.index % 3]
            func b(_ v: Bool) -> String { v ? "1" : "0" }
            return "  9902: \(port.lineSettings.summary), receive >\(String(format: "%03X", u.RDR))\(u.RDV8 ? "/8" : ""), "
                + "transmit >\(String(format: "%03X", u.XDR))\(u.XDV8 ? "/8" : ""), interval >\(u.TMR.hex())\n"
                + "  RBR >\(u.RBR.hex()) XBR >\(u.XBR.hex()) RBRL \(b(u.RBRL)) XBRE \(b(u.XBRE)) XSRE \(b(u.XSRE)) ROVER \(b(u.ROVER)) "
                + "RTS \(b(u.RTSout)) CTS \(b(u.CTSin)) DSR \(b(u.DSRin)) INT \(b(u.INT)) "
                + "enables RIENB \(b(u.RIENB)) XBIENB \(b(u.XBIENB)) TIMENB \(b(u.TIMENB)) DSCENB \(b(u.DSCENB)) "
                + "loading \(u.LDCTRL ? "CTRL " : "")\(u.LDIR ? "IR " : "")\(u.LRDR ? "RDR " : "")\(u.LXDR ? "XDR" : "")"
        }
        lines.append(detail)
        return lines.joined(separator: "\n")
    }

    static func serialStateText() -> String {
        var text: [String] = []
        for card in MemoryBus.shared.rs232Cards {
            let base = String(format: ">%04X", RS232Card.cruBases[card.cardIndex])
            text.append((card.isNanoPEB ? "nanoPEB serial port" : card.title) + " at \(base): " + (card.isEnabled ? "fitted" + (card.isLEDOn ? ", LED on" : "") : "not fitted"))
            for port in card.ports where !(card.isNanoPEB && port.index > 0) { text.append(serialPortText(port)) }
        }
        let miniwriter = SerialPorts.miniwriter
        text.append("Miniwriter III+ cartridge: " + (SerialPorts.missingNote(miniwriter).isEmpty ? "inserted" : "not inserted"))
        text.append(serialPortText(miniwriter))
        if !RS232Card.hasROM { text.append("\(BIOSStore.ROMSet.rs232.zipName) is not in the ROMs folder") }
        return text.joined(separator: "\n")
    }

    /// A file named over MCP: absolute or in the automation folder.
    static func serialURL(_ value: Any?) -> URL? {
        guard let path = value as? String, !path.isEmpty else { return nil }
        return path.hasPrefix("/") ? URL(fileURLWithPath: path)
            : Automation.folder.map { $0.appendingPathComponent(path) } ?? URL(fileURLWithPath: path)
    }

    /// "HELLO{CR}{LF}", "\r" and "\n" escapes, or hex "48 45 0D"
    private static func serialBytes(_ arguments: [String: Any]) -> Data? {
        if let hex = arguments["hex"] as? String {
            let digits = hex.filter(\.isHexDigit)
            guard digits.count % 2 == 0 else { return nil }
            var data = Data()
            var i = digits.startIndex
            while i < digits.endIndex {
                let j = digits.index(i, offsetBy: 2)
                data.append(UInt8(digits[i..<j], radix: 16)!)
                i = j
            }
            return data
        }
        guard let text = arguments["text"] as? String else { return nil }
        let expanded = text.replacingOccurrences(of: "{CR}", with: "\r").replacingOccurrences(of: "{LF}", with: "\n")
            .replacingOccurrences(of: "{ESC}", with: "\u{1b}").replacingOccurrences(of: "{FF}", with: "\u{0c}")
            .replacingOccurrences(of: "\\r", with: "\r").replacingOccurrences(of: "\\n", with: "\n")
        return expanded.data(using: .isoLatin1)
    }

    static func serialLogText(_ port: SerialPort, count: Int, since: Int?) -> String {
        let (entries, total) = port.logSnapshot()
        var shown = entries
        if let since {
            let new = max(0, min(entries.count, total - since))
            shown = Array(entries.suffix(new))
        }
        shown = Array(shown.suffix(count))
        guard let first = shown.first else { return "\(port.name): no bytes (total \(total))" }
        var lines = ["\(port.name): \(shown.count) bytes, total \(total) (pass since \(total) for newer ones)"]
        // Runs of one direction as hex + text
        var run: [UInt8] = []
        var isOutput = first.isOutput
        func flush() {
            guard !run.isEmpty else { return }
            let hex = run.map { String(format: "%02X", $0) }.joined(separator: " ")
            let text = String(run.map { (0x20...0x7e).contains($0) ? Character(UnicodeScalar($0)) : "." })
            lines.append("\(isOutput ? "TX" : "RX") \(hex)  |\(text)|")
            run.removeAll()
        }
        for entry in shown {
            if (entry.isOutput != isOutput || run.count == 16) {
                flush()
                isOutput = entry.isOutput
            }
            run.append(entry.byte)
        }
        flush()
        return lines.joined(separator: "\n")
    }

    static let serial = MCPTools(
        name: "serial",
        description: """
            The RS232/PIO cards: card 1 at CRU >1300 (ports RS232/1, RS232/2, PIO/1), card 2 at >1500 (RS232/3, RS232/4, \
            PIO/2), and the Miniwriter III+ cartridge's output-only port (Miniwriter PIO). action state (default): which cards are fitted, each port's connection and status, its TMS9902 \
            (baud and format, registers, flags) or PIO latch. set card (1 or 2) enabled, and/or type ti, corcomp or myarc for both cards (resets the console without asking). \
            connect port kind: file (output and/or input; append, default true), pipe (output and/or input FIFO, made if \
            missing), device (path /dev/cu.*; handshake true passes its CTS to the TI), tcp_connect (host, tcp_port), tcp_listen (tcp_port), null_modem (peer port), \
            loopback, printer (printer = a Mac printer name, else pdf_folder; idle_seconds ends a job, default 5). \
            Paths are absolute or in the automation folder. disconnect port. send port text (escapes {CR} {LF} {ESC} {FF}) \
            or hex: bytes for the TI to receive, at the 9902's rate. log port (count, default 64; since = a total from \
            an earlier log): TX/RX bytes as hex and text. clear_log port. printer port print (end the job now) | discard \
            | pages (count; pdf = a path to save them). Connections persist across launches, not in saved states.
            """,
        inputSchema: [
            "type": "object",
            "properties": [
                "action": ["type": "string", "enum": ["state", "set", "connect", "disconnect", "send", "log", "clear_log", "printer"]],
                "card": ["type": "integer", "description": "set: 1 (>1300) or 2 (>1500)"],
                "enabled": ["type": "boolean"],
                "type": ["type": "string", "enum": RS232Card.Make.allCases.map(\.rawValue), "description": "set: both cards' make"],
                "port": ["type": "string", "description": "RS232/1-4, PIO/1-2 (or PIO, RS232), Miniwriter PIO"],
                "kind": ["type": "string", "enum": ["none", "file", "pipe", "device", "tcp_connect", "tcp_listen", "null_modem", "loopback", "printer"]],
                "output": ["type": "string"], "input": ["type": "string"], "append": ["type": "boolean"],
                "path": ["type": "string", "description": "device path"],
                "handshake": ["type": "boolean", "description": "device: the device's CTS gates the TI's sending (default false)"],
                "host": ["type": "string"], "tcp_port": ["type": "integer"],
                "peer": ["type": "string"], "printer": ["type": "string"], "pdf_folder": ["type": "string"],
                "idle_seconds": ["type": "number"],
                "text": ["type": "string"], "hex": ["type": "string"],
                "count": ["type": "integer"], "since": ["type": "integer"],
                "printer_action": ["type": "string", "enum": ["print", "discard", "pages"]],
                "pdf": ["type": "string"],
            ],
        ],
        run: { arguments, reply in
            let action = arguments["action"] as? String ?? "state"
            if (action == "state") {
                reply(text(serialStateText()), false)
                return
            }
            if (action == "set") {
                if let type = arguments["type"] as? String {
                    guard let make = RS232Card.Make(rawValue: type) else {
                        reply(text("type must be ti, corcomp or myarc"), true)
                        return
                    }
                    guard make == .ti || make.dsr != nil else {
                        reply(text("The \(make.name) RS232 card's DSR isn't in the ROMs folder"), true)
                        return
                    }
                    SettingsModel.setRS232Make(make)
                    if arguments["card"] == nil {
                        reply(text("The cards are \(make.name)'s; the console was reset"), false)
                        return
                    }
                }
                guard let card = arguments["card"] as? Int, (1...2).contains(card), let enabled = arguments["enabled"] as? Bool else {
                    reply(text("set needs card (1 or 2) and enabled"), true)
                    return
                }
                guard !enabled || RS232Card.hasROM else {
                    reply(text("\(BIOSStore.ROMSet.rs232.zipName) isn't in the ROMs folder"), true)
                    return
                }
                var cards = [SettingsModel.getRS232CardEnabled(0), SettingsModel.getRS232CardEnabled(1)]
                cards[card - 1] = enabled
                if enabled, let conflict = SettingsModel.cruConflict(rs232Cards: cards) {
                    reply(text(conflict), true)
                    return
                }
                SettingsModel.setRS232CardEnabled(card - 1, enabled)
                reply(text("Card \(card) \(enabled ? "fitted" : "removed"); the console was reset"), false)
                return
            }
            guard let portName = arguments["port"] as? String, let port = SerialPorts.named(portName) else {
                reply(text("port must be RS232/1-4, PIO/1-2 or Miniwriter PIO"), true)
                return
            }
            let index = port.index
            switch action {
            case "connect":
                let kinds: [String: SerialConnectionKind] = ["none": .none, "file": .file, "pipe": .pipe, "device": .device,
                    "tcp_connect": .tcpConnect, "tcp_listen": .tcpListen, "null_modem": .nullModem, "loopback": .loopback, "printer": .printer]
                guard let kind = kinds[arguments["kind"] as? String ?? ""] else {
                    reply(text("connect needs kind"), true)
                    return
                }
                var c = SerialConnection(kind: kind)
                do {
                    let fifo = (kind == .pipe)
                    if let url = serialURL(arguments["output"]) {
                        c.outputBookmark = try SerialConnections.makeBookmark(url, fifo: fifo)
                        c.outputPath = url.path
                    }
                    if let url = serialURL(arguments["input"]) {
                        c.inputBookmark = fifo ? try SerialConnections.makeBookmark(url, fifo: true) : SerialConnections.bookmark(url)
                        guard c.inputBookmark != nil else { throw SerialConnectionError.message("Can't read \(url.path): missing, or the sandbox has no access (open its folder with open -a TiMac <folder>)") }
                        c.inputPath = url.path
                    }
                    c.append = arguments["append"] as? Bool ?? true
                    c.devicePath = arguments["path"] as? String
                    c.handshake = arguments["handshake"] as? Bool
                    c.host = arguments["host"] as? String
                    c.port = arguments["tcp_port"] as? Int
                    c.peer = (arguments["peer"] as? String).flatMap(SerialPorts.named)?.index
                    c.printerName = arguments["printer"] as? String
                    if let url = serialURL(arguments["pdf_folder"]) {
                        c.pdfFolderBookmark = SerialConnections.bookmark(url)
                        guard c.pdfFolderBookmark != nil else {
                            throw SerialConnectionError.message("Can't use \(url.path): the sandbox has no access; open it first with open -a TiMac <folder>")
                        }
                        c.pdfFolderPath = url.path
                    }
                    c.idleSeconds = arguments["idle_seconds"] as? Double ?? (arguments["idle_seconds"] as? Int).map(Double.init) ?? 5
                    let status = try MainActor.assumeIsolated { try SerialConnections.connect(index, c) }
                    reply(text("\(port.name): \(c.summary)\n\(status)"), false)
                } catch {
                    reply(text("\(port.name): \(error.localizedDescription)"), true)
                }
            case "disconnect":
                MainActor.assumeIsolated { SerialConnections.disconnect(index) }
                reply(text("\(port.name) disconnected"), false)
            case "send":
                guard port.card != nil else {
                    reply(text("\(port.name) only sends"), true)
                    return
                }
                guard let data = serialBytes(arguments) else {
                    reply(text("send needs text or hex"), true)
                    return
                }
                port.receive(data)
                reply(text("\(data.count) bytes queued for \(port.name) (\(port.pendingInputCount) waiting)"), false)
            case "log":
                let count = arguments["count"] as? Int ?? 64
                reply(text(serialLogText(port, count: max(1, count), since: arguments["since"] as? Int)), false)
            case "clear_log":
                port.clearLog()
                reply(text("\(port.name) log cleared"), false)
            case "printer":
                guard let printer = port.currentEndpoint as? PrinterEndpoint else {
                    reply(text("\(port.name) isn't connected to the printer"), true)
                    return
                }
                switch arguments["printer_action"] as? String ?? "pages" {
                case "print":
                    reply(text(printer.printNow() ?? "No job to print"), false)
                case "discard":
                    printer.discard()
                    reply(text("Job discarded"), false)
                default:
                    let pages = printer.pages
                    var message = "\(pages.count) page\(pages.count == 1 ? "" : "s") in the current job"
                    if let url = serialURL(arguments["pdf"]) {
                        message += PrinterEndpoint.writePDF(pages, to: url) ? "; saved \(url.path)" : "; can't write \(url.path)"
                    }
                    reply(text(message), false)
                }
            default:
                reply(text("Unknown action \(action)"), true)
            }
        })
}
