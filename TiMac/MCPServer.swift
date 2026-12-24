//
//  MCPServer.swift
//  TiMac
//
//  Launched with `--args -MCPServer YES`, the app serves MCP (Streamable HTTP, JSON responses only)
//  at http://127.0.0.1:9950/mcp, so a client such as Claude Code can type into the TI and read its
//  screen and state. See docs/mcp.md.
//

import AppKit
import Network

/// The network side runs on its own queue; tools run on the main thread through `onMain`, which
/// is also served inside modal loops, so a tool can read and answer an alert while it's up.
final class MCPServer {
    static let shared = MCPServer()

    static let isEnabled = UserDefaults.standard.bool(forKey: "MCPServer")
    static let port: UInt16 = {
        let port = UserDefaults.standard.integer(forKey: "MCPPort")
        return (1...65535).contains(port) ? UInt16(port) : 9950
    }()
    static let maxBody = 1 << 20

    private var listener: NWListener?
    private let queue = DispatchQueue(label: "com.webdeck.TiMac.mcp")

    /// The main run loop's modes a tool runs in: the default, modal panels (NSAlert's runModal,
    /// which the main dispatch queue isn't served in) and menu tracking
    static let mainModes = [CFRunLoopMode.defaultMode.rawValue, "NSModalPanelRunLoopMode" as CFString, "NSEventTrackingRunLoopMode" as CFString] as CFArray

    /// Runs `block` on the main thread, after `delay` seconds, in `mainModes`
    static func onMain(after delay: TimeInterval = 0, _ block: @escaping () -> Void) {
        let main = CFRunLoopGetMain()
        if delay <= 0 {
            CFRunLoopPerformBlock(main, mainModes, block)
            CFRunLoopWakeUp(main)
            return
        }
        let timer = CFRunLoopTimerCreateWithHandler(nil, CFAbsoluteTimeGetCurrent() + delay, 0, 0, 0) { _ in block() }
        for mode in mainModes as! [CFString] {
            CFRunLoopAddTimer(main, timer, CFRunLoopMode(mode))
        }
    }

    func start() {
        guard Self.isEnabled, listener == nil else { return }
        let parameters = NWParameters.tcp
        parameters.requiredLocalEndpoint = .hostPort(host: .ipv4(.loopback), port: NWEndpoint.Port(rawValue: Self.port)!)
        parameters.allowLocalEndpointReuse = true
        do {
            let listener = try NWListener(using: parameters)
            listener.newConnectionHandler = { [weak self] connection in self?.accept(connection) }
            listener.stateUpdateHandler = { state in
                switch state {
                case .ready: Self.log("listening on http://127.0.0.1:\(Self.port)/mcp")
                case .failed(let error): Self.log("failed: \(error)")
                default: break
                }
            }
            listener.start(queue: queue)
            self.listener = listener
        } catch {
            Self.log("can't listen on port \(Self.port): \(error)")
        }
    }

    private static func log(_ message: String) {
        FileHandle.standardError.write(Data("MCP: \(message)\n".utf8))
    }

    // MARK: HTTP (one request per connection; the reply closes it)

    private func accept(_ connection: NWConnection) {
        connection.start(queue: queue)
        receive(connection, buffer: Data())
    }

    private func receive(_ connection: NWConnection, buffer: Data) {
        connection.receive(minimumIncompleteLength: 1, maximumLength: 65536) { [weak self] data, _, isComplete, error in
            guard let self else { return }
            var buffer = buffer
            if let data { buffer.append(data) }
            switch Self.parseRequest(buffer) {
            case .incomplete where (error == nil) && !isComplete:
                self.receive(connection, buffer: buffer)
            case .incomplete, .invalid:
                self.send(connection, status: "400 Bad Request", body: nil)
            case .request(let method, let body):
                guard method == "POST" else {
                    // No server-to-client stream (GET) and no sessions (DELETE)
                    self.send(connection, status: "405 Method Not Allowed", body: nil)
                    return
                }
                self.handle(body) { reply in
                    self.send(connection, status: reply == nil ? "202 Accepted" : "200 OK", body: reply)
                }
            }
        }
    }

    private enum Parsed {
        case incomplete
        case invalid
        case request(method: String, body: Data)
    }

    private static func parseRequest(_ buffer: Data) -> Parsed {
        guard let headerEnd = buffer.range(of: Data("\r\n\r\n".utf8)) else {
            return buffer.count > 16384 ? .invalid : .incomplete
        }
        guard let header = String(data: buffer[..<headerEnd.lowerBound], encoding: .utf8) else { return .invalid }
        let lines = header.components(separatedBy: "\r\n")
        let method = lines.first?.split(separator: " ").first.map(String.init) ?? ""
        var length = 0
        for line in lines.dropFirst() {
            let parts = line.split(separator: ":", maxSplits: 1)
            if parts.count == 2, parts[0].trimmingCharacters(in: .whitespaces).lowercased() == "content-length" {
                length = Int(parts[1].trimmingCharacters(in: .whitespaces)) ?? -1
            }
        }
        guard (0...maxBody).contains(length) else { return .invalid }
        let body = buffer[headerEnd.upperBound...]
        return body.count < length ? .incomplete : .request(method: method, body: Data(body.prefix(length)))
    }

    private func send(_ connection: NWConnection, status: String, body: Data?) {
        var header = "HTTP/1.1 \(status)\r\nContent-Length: \(body?.count ?? 0)\r\nConnection: close\r\n"
        if body != nil { header += "Content-Type: application/json\r\n" }
        var data = Data((header + "\r\n").utf8)
        if let body { data.append(body) }
        connection.send(content: data, completion: .contentProcessed { _ in connection.cancel() })
    }

    // MARK: JSON-RPC

    /// Replies with the response's JSON, or nil for a notification
    private func handle(_ body: Data, reply: @escaping (Data?) -> Void) {
        guard let message = try? JSONSerialization.jsonObject(with: body) as? [String: Any],
              let method = message["method"] as? String else {
            reply(Self.json(["jsonrpc": "2.0", "id": NSNull(), "error": ["code": -32700, "message": "Parse error"]]))
            return
        }
        guard let id = message["id"] else {
            reply(nil)  // notifications/initialized and the like
            return
        }
        let params = message["params"] as? [String: Any] ?? [:]
        func result(_ result: [String: Any]) {
            reply(Self.json(["jsonrpc": "2.0", "id": id, "result": result]))
        }
        switch method {
        case "initialize":
            result([
                "protocolVersion": params["protocolVersion"] as? String ?? "2025-06-18",
                "capabilities": ["tools": [:] as [String: Any]],
                "serverInfo": ["name": "timac", "version": Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String ?? "1"],
            ])
        case "ping":
            result([:])
        case "tools/list":
            result(["tools": MCPTools.all.map { ["name": $0.name, "description": $0.description, "inputSchema": $0.inputSchema] }])
        case "tools/call":
            let name = params["name"] as? String ?? ""
            guard let tool = MCPTools.all.first(where: { $0.name == name }) else {
                reply(Self.json(["jsonrpc": "2.0", "id": id, "error": ["code": -32602, "message": "Unknown tool \(name)"]]))
                return
            }
            Self.onMain {
                tool.run(params["arguments"] as? [String: Any] ?? [:]) { content, isError in
                    result(["content": [content], "isError": isError])
                }
            }
        default:
            reply(Self.json(["jsonrpc": "2.0", "id": id, "error": ["code": -32601, "message": "Method not found: \(method)"]]))
        }
    }

    private static func json(_ object: [String: Any]) -> Data {
        (try? JSONSerialization.data(withJSONObject: object)) ?? Data()
    }
}

// MARK: Tools

struct MCPTools {
    let name: String
    let description: String
    let inputSchema: [String: Any]
    /// Replies with a content block (`text(_:)`, or an image) and whether it's an error
    let run: (_ arguments: [String: Any], _ reply: @escaping ([String: Any], Bool) -> Void) -> Void

    static let all: [MCPTools] = [typeText, readScreen, state, peek, poke, open, loadObject, saveState, loadState, openWindow, closeWindow, cru, sound, heatMap, speech, grommy2, gramKracker, expander, gromCards, handsets, pcode, mdos, serial, thermal, ide, scsi, cf7, ramDisk, strangeCart, removeCartridge, reset, pause, resume, step, stepBack, loadInterrupt, cycles, debugLog, screenshot, quit, waitForText, breakpoints, joystick, mouse, mbx, menu, pasteboard, alert, ui, speakScreen, favorites]

    static func text(_ text: String) -> [String: Any] { ["type": "text", "text": text] }

    static let typeText = MCPTools(
        name: "type",
        description: """
            Types text on the TI keyboard, as the emulator's Paste to TI Keyboard does, with escapes: \
            {ENTER}, {SPACE}, {FCTN+X}, {CTRL+M}, {SHIFT+E}, {WAIT 500} (ms), {READY} (waits until the TI \
            scans the keyboard steadily, as at a prompt), {ALPHA ON}/{ALPHA OFF}, {HOLD X}/{RELEASE X}, \
            {{ for a literal {, and on a Geneve {ALT+X}, {F1}-{F12}, {ESC}, {TAB}, {BACKSPACE}, {UP}, {PGUP} and so on. \
            A newline is ENTER. Each key waits for the TI's keyboard scan to see it, \
            in turbo, so no waits are needed between lines. With wait (the default), returns once the \
            last key has been seen. Pass turbo false for software that doesn't scan the keyboard again \
            after the last key, which would otherwise stay in turbo. Pass key_ms for software that reads \
            the keyboard itself rather than through KSCAN (a loader's "press space bar", name entry that \
            polls keys, fire timing): each key is then held that long and released as long, by time \
            alone, with no turbo. stop true stops typing (Edit > Stop Pasting) and releases held keys.
            """,
        inputSchema: [
            "type": "object",
            "properties": [
                "text": ["type": "string", "description": "What to type"],
                "wait": ["type": "boolean", "description": "Return only when typing finishes (default true)"],
                "turbo": ["type": "boolean", "description": "Run the CPU in turbo while typing (default true)"],
                "key_ms": ["type": "integer", "description": "Hold each key this many ms, then release it as long, by time alone (10-5000)"],
                "stop": ["type": "boolean", "description": "Stop typing and release held keys (text is then ignored)"],
            ],
        ],
        run: { arguments, reply in
            if arguments["stop"] as? Bool == true {
                MainActor.assumeIsolated { TextPaster.shared.stop() }
                reply(text("Stopped typing"), false)
                return
            }
            guard let typed = arguments["text"] as? String else {
                reply(text("text is required"), true)
                return
            }
            MainActor.assumeIsolated {
                let paster = TextPaster.shared
                if let milliseconds = arguments["key_ms"] as? Int {
                    paster.typeKeys(typed, milliseconds: milliseconds)
                } else {
                    paster.typeText(typed, turbo: arguments["turbo"] as? Bool ?? true)
                }
                guard arguments["wait"] as? Bool ?? true else {
                    reply(text("Typing"), false)
                    return
                }
                paster.whenFinished { reply(text("Typed"), false) }
            }
        })

    static let readScreen = MCPTools(
        name: "read_screen",
        description: """
            Returns the TI screen as text, one line per row (24 rows of 32 columns, or 40 or 80 in the text modes; 30 rows on an F18A set to them), \
            from the VDP name table. The >60 character offset TI BASIC and Extended BASIC use is detected. Characters outside \
            printable ASCII show as ·. Bitmap and multicolor screens show their name table, which may \
            not be text. rows limits the reply to some rows, such as "20-24" or "1" (counted from 1).
            """,
        inputSchema: [
            "type": "object",
            "properties": ["rows": ["type": "string", "description": "Rows to return, counted from 1: \"20-24\" or \"3\" (default all)"]],
        ],
        run: { arguments, reply in
            let lines = screenText().components(separatedBy: "\n")
            guard let rows = arguments["rows"] as? String else {
                reply(text(lines.joined(separator: "\n")), false)
                return
            }
            let bounds = rows.split(separator: "-").compactMap { Int($0.trimmingCharacters(in: .whitespaces)) }
            guard let first = bounds.first, (1...lines.count).contains(first), bounds.count <= 2,
                  let last = Optional(min(bounds.last ?? first, lines.count)), last >= first else {
                reply(text("rows must be like \"20-24\" or \"3\", within 1-\(lines.count)"), true)
                return
            }
            reply(text(lines[(first - 1)..<last].joined(separator: "\n")), false)
        })

    static let state = MCPTools(
        name: "state",
        description: """
            Returns the emulator state the Automation State panel shows: running/idle/turbo/pasting, \
            keyboard scans per second since the last call (steady at a prompt, 0 while busy), \
            PC/WP/ST, R0-R15, the VDP interrupt counter at >8379, VDP chip, status and registers, \
            32 bytes at the watch address, held joystick directions, cassette decks, and the last \
            automation message. lines keeps only the lines containing one of its words (case ignored), \
            such as ["Keyboard", ">8379"].
            """,
        inputSchema: [
            "type": "object",
            "properties": [
                "watch": ["type": "string", "description": "Hex CPU address to dump 32 bytes from (default 8300)"],
                "lines": ["type": "array", "items": ["type": "string"], "description": "Keep only lines containing one of these (case ignored)"],
            ],
        ],
        run: { arguments, reply in
            let watch = UInt16((arguments["watch"] as? String ?? "8300").trimmingCharacters(in: CharacterSet(charactersIn: " >")), radix: 16)
            var state = MainActor.assumeIsolated { AutomationStateView.stateText(watch: watch) }
            if let words = arguments["lines"] as? [String], !words.isEmpty {
                state = state.components(separatedBy: "\n")
                    .filter { line in words.contains { line.range(of: $0, options: .caseInsensitive) != nil } }
                    .joined(separator: "\n")
            }
            reply(text(state), false)
        })

    // MARK: Phase 2: memory, files, control

    static let spaceSchema: [String: Any] = ["type": "string", "enum": ["cpu", "vram", "grom", "physical"], "description": "Address space (default cpu); physical is the Geneve's 2 MB, page * >2000 + offset, or the TI-99/8's 64K"]

    /// Reads `space` without side effects; nil past its end
    static func readByte(_ space: String, _ address: Int) -> UInt8? {
        switch space {
        case "vram":
            let vram = VDP.current.v9938State != nil ? PICO9918VDP.shared.v9938VRAM.bytes : VDP.current.vram.bytes
            return address < vram.count ? vram[address] : nil
        case "physical":
            return MemoryBus.shared.board.flatMap { address < $0.physicalSize ? $0.physicalByte(address) : nil }
        case "grom":
            return address <= 0xFFFF ? MemoryBus.shared.gromMemory.getByte(UInt16(address)) : nil
        default:
            return address <= 0xFFFF ? MemoryBus.shared.readByte(UInt16(address), ignoreSideEffects: true) : nil
        }
    }

    static func hexArgument(_ value: Any?) -> Int? {
        guard let string = value as? String else { return value as? Int }
        return Int(string.trimmingCharacters(in: CharacterSet(charactersIn: " >$")), radix: 16)
    }

    /// An address: a label its kind can have (`LOOP`, `LOOP+4`; a GROM listing's for GROM
    /// addresses), or hex. >BEEF is always hex.
    static func labelArgument(_ value: Any?, _ kind: BreakpointKind?) -> Int? {
        if let string = value as? String, let label = kind?.address(of: string) {
            return Int(label.address)
        }
        return hexArgument(value)
    }

    /// Why a label can't be read or written now: its cartridge ROM bank isn't selected
    static func bankError(_ value: Any?, _ space: String) -> String? {
        guard space == "cpu", let string = value as? String, let bank = BreakpointKind.memoryRead.address(of: string)?.bank,
              let selected = MemoryBus.shared.module?.currentRomBank, bank != selected else { return nil }
        return "\(string) is in cartridge ROM bank \(bank), and bank \(selected) is selected"
    }

    static let peek = MCPTools(
        name: "peek",
        description: """
            Hex dump of memory, 16 bytes a line with ASCII: cpu (the TMS9900's address space as it \
            reads it, without side effects: memory-mapped ports show what a read would return, \
            cartridge and SuperAMS pages as mapped), vram, or grom (console and cartridge GROMs).
            """,
        inputSchema: [
            "type": "object",
            "properties": [
                "space": spaceSchema,
                "address": ["type": "string", "description": "Hex start address, or in cpu a label of the program loaded (LOOP, LOOP+4), in grom one of a GROM listing"],
                "length": ["type": "integer", "description": "Bytes, 1-4096 (default 256)"],
            ],
            "required": ["address"],
        ],
        run: { arguments, reply in
            let space = arguments["space"] as? String ?? "cpu"
            let length = arguments["length"] as? Int ?? 256
            if let error = bankError(arguments["address"], space) {
                reply(text(error), true)
                return
            }
            guard let start = labelArgument(arguments["address"], space == "cpu" ? .memoryRead : space == "grom" ? .gromRead : nil), (1...4096).contains(length) else {
                reply(text("address must be hex and length 1-4096"), true)
                return
            }
            let bytes = (start..<(start + length)).compactMap { readByte(space, $0) }
            guard !bytes.isEmpty else {
                reply(text("\(String(format: ">%04X", start)) is past the end of \(space)"), true)
                return
            }
            let lines = stride(from: 0, to: bytes.count, by: 16).map { offset -> String in
                let row = bytes[offset..<min(offset + 16, bytes.count)]
                let hex = row.map { String(format: "%02X", $0) }.joined(separator: " ")
                let ascii = String(row.map { (0x20...0x7E).contains($0) ? Character(UnicodeScalar($0)) : "." })
                return String(format: ">%04X: ", start + offset) + hex.padding(toLength: 47, withPad: " ", startingAt: 0) + "  " + ascii
            }
            reply(text(lines.joined(separator: "\n")), false)
        })

    static let poke = MCPTools(
        name: "poke",
        description: """
            Writes bytes, only while paused, as the memory views' edits do (no bus side effects): \
            cpu (console ROM, scratchpad >8300->83FF, 32K expansion or SuperAMS RAM), grom (console \
            GROMs >0000->5FFF), or vram (shown on the screen from the next step or resume). ROM and \
            GROM edits last until the BIOS is next loaded.
            """,
        inputSchema: [
            "type": "object",
            "properties": [
                "space": spaceSchema,
                "address": ["type": "string", "description": "Hex start address, or in cpu a label of the program loaded (LOOP, LOOP+4), in grom one of a GROM listing"],
                "bytes": ["type": "string", "description": "Hex bytes, spaces allowed, e.g. \"48 49\""],
            ],
            "required": ["address", "bytes"],
        ],
        run: { arguments, reply in
            MainActor.assumeIsolated {
                guard !TMS9900CPU.shared.isRunning else {
                    reply(text("Pause first"), true)
                    return
                }
                let space = arguments["space"] as? String ?? "cpu"
                let digits = (arguments["bytes"] as? String ?? "").filter { !$0.isWhitespace }
                let bytes = stride(from: 0, to: digits.count, by: 2).compactMap { offset -> UInt8? in
                    let start = digits.index(digits.startIndex, offsetBy: offset)
                    return UInt8(digits[start..<(digits.index(start, offsetBy: 2, limitedBy: digits.endIndex) ?? digits.endIndex)], radix: 16)
                }
                if let error = bankError(arguments["address"], space) {
                    reply(text(error), true)
                    return
                }
                guard let start = labelArgument(arguments["address"], space == "cpu" ? .memoryRead : space == "grom" ? .gromRead : nil),
                      !digits.isEmpty, digits.count % 2 == 0,
                      bytes.count == digits.count / 2 else {
                    reply(text("address and bytes must be hex, two digits a byte"), true)
                    return
                }
                if (space == "physical") {
                    guard let board = MemoryBus.shared.board, start + bytes.count <= board.physicalSize else {
                        reply(text("physical needs the Geneve (it ends at >1FFFFF) or the TI-99/8 (>FFFF)"), true)
                        return
                    }
                    for (offset, byte) in bytes.enumerated() { board.setPhysicalByte(start + offset, byte) }
                    AppModel.shared.refreshAllModels(force: true)
                    reply(text("Wrote \(bytes.count) bytes"), false)
                    return
                }
                let editor: MemoryEditor = space == "vram" ? .vram : space == "grom" ? .grom : .cpu
                let vram = VDP.current.v9938State == nil ? VDP.current.vram : PICO9918VDP.shared.v9938VRAM
                let limit = space == "vram" ? vram.bytes.count : 0x10000
                let addresses = start..<(start + bytes.count)
                if let bad = addresses.first(where: { ($0 >= limit) || ((space != "vram") && !editor.canEdit(UInt16($0))) }) {
                    reply(text("\(space) \(String(format: ">%04X", bad)) can't be edited; nothing written"), true)
                    return
                }
                for (address, byte) in zip(addresses, bytes) {
                    // The editor's addresses are 16 bits, and a V9938 has 192K
                    if (space == "vram") {
                        VDP.current.pokeVRAM(address, byte)
                        Breakpoints.shared.markVRAMEdited(address)
                    } else {
                        editor.write(UInt16(address), byte)
                    }
                }
                AppModel.shared.refreshAllModels(force: true)
                reply(text("Wrote \(bytes.count) bytes"), false)
            }
        })

    static let open = MCPTools(
        name: "open",
        description: """
            Opens a cartridge (.rpk or .bin, resets the console), disk image (first empty drive, else DSK1), \
            tape (.wav, CS1 or CS2), saved state (.tistate, paused only) or E/A program (see load_object), as opening it from Finder does. Needs the app launched with \
            -AutomationMenu YES too, and the file inside the automation folder (a folder opened with \
            `open -a TiMac <folder>`, which grants the sandbox access); a relative path is taken from \
            that folder. With drive, path is a folder in it, inserted as a disk.
            """,
        inputSchema: [
            "type": "object",
            "properties": [
                "path": ["type": "string", "description": "File path, absolute or relative to the automation folder"],
                "drive": ["type": "string", "enum": ["DSK1", "DSK2", "DSK3", "DSK4", "WDS1", "WDS2", "WDS3", "free"],
                          "description": "Inserts a folder as this drive's disk; free picks one, as dropping it on the window does"],
            ],
            "required": ["path"],
        ],
        run: { arguments, reply in
            guard Automation.isEnabled else {
                reply(text("Launch with -AutomationMenu YES as well: it skips the confirmation alerts and provides the folder the sandbox can read"), true)
                return
            }
            guard let path = arguments["path"] as? String, !path.isEmpty else {
                reply(text("path is required"), true)
                return
            }
            let url = path.hasPrefix("/") ? URL(fileURLWithPath: path)
                : Automation.folder.map { $0.appendingPathComponent(path) } ?? URL(fileURLWithPath: path)
            if let drive = arguments["drive"] as? String {
                openFolder(url, drive: drive, reply)
                return
            }
            guard FileManager.default.isReadableFile(atPath: url.path), !url.isFolder else {
                let folder = Automation.folder?.path ?? "none; open one with open -a TiMac <folder>"
                reply(text("Can't read \(url.path). The sandbox allows files in the automation folder (\(folder))"), true)
                return
            }
            let isKnown = MainActor.assumeIsolated {
                AppDelegate.isKnownType(url) || ObjectFileModel.isObjectFile(url)
            }
            guard isKnown else {
                reply(text("\(url.lastPathComponent) isn't a cartridge (.rpk or .bin), disk image, tape (.wav), saved state (.tistate) or E/A program"), true)
                return
            }
            let message = Automation.lastMessage
            MainActor.assumeIsolated { AppDelegate.open(url) }
            // Loading runs once no alert is up; a failure (or an E/A program's addresses) lands in Automation.lastMessage
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.5) {
                let hasMessage = Automation.lastMessage != message
                reply(text(hasMessage ? Automation.lastMessage : "Opened \(url.lastPathComponent)"),
                      hasMessage && !["Loaded", "Restored", "Switched"].contains { Automation.lastMessage.hasPrefix($0) })
            }
        })

    static let loadObject = MCPTools(
        name: "load_object",
        description: "Loads Editor/Assembler option 3 object files (linked together) or an option 5 program straight into memory "
            + "and starts it, without asking. Without `start` it starts at the file's own entry; a file with none is loaded "
            + "but not started. While paused it stops at the entry. Lists the modules, DEFs and addresses. Relative paths are "
            + "in the granted folder. xas99 listings (-L) and symbol files (-E) in files, or beside the program with its name "
            + "(.lst, .sym, .equ), give the debugger labels: in state, breakpoint hits and disassemblies, and as addresses in peek, "
            + "poke and breakpoints. Symbol files alone are added to the program already loaded; a listing of the ROM or GROMs (GPL, xga99's too) "
            + "of the console, or of the cartridge inserted, labels those. Labels in one ROM bank (xas99's BANK) show while it's selected, and a breakpoint on one gets its bank.",
        inputSchema: ["type": "object", "properties": [
            "files": ["type": "array", "items": ["type": "string"], "description": "Paths; for an option 5 program, its first file is enough"],
            "start": ["type": "string", "description": "A DEF's name, or a hex address with >"],
            "run": ["type": "boolean", "description": "false loads without starting"],
        ] as [String: Any], "required": ["files"]],
        run: { arguments, reply in
            let paths = arguments["files"] as? [String] ?? []
            let start = arguments["start"] as? String
            var how = ObjectFileModel.Start.automatic
            if (arguments["run"] as? Bool == false) {
                how = .none
            } else if let start = start, start.hasPrefix(">") {
                guard let address = Int(start.dropFirst(), radix: 16), ObjectLoader.isLoadable(address), address % 2 == 0 else {
                    return reply(text("start: \(start) isn't an even address in RAM"), true)
                }
                how = .address(address)
            }
            guard !paths.isEmpty else {
                return reply(text("files is empty"), true)
            }
            MainActor.assumeIsolated {
                var urls: [URL] = []
                for path in paths {
                    if (path.hasPrefix("/")) {
                        urls.append(URL(fileURLWithPath: path))
                    } else if let folder = Automation.folder {
                        urls.append(folder.appendingPathComponent(path))
                    } else {
                        return reply(text("Open a folder first, with open -a TiMac <folder>, or give a full path"), true)
                    }
                }
                do {
                    let symbol = (start?.hasPrefix(">") ?? true) ? nil : start
                    reply(text(try ObjectFileModel.shared.load(urls, start: how, confirm: false, startSymbol: symbol) ?? ""), false)
                } catch {
                    reply(text(error.localizedDescription), true)
                }
            }
        })

    /// `open` with a drive: a folder as its disk. A failure or a warning lands in Automation.lastMessage.
    private static func openFolder(_ url: URL, drive: String, _ reply: @escaping ([String: Any], Bool) -> Void) {
        guard url.isFolder else {
            reply(text("\(url.path) isn't a folder the sandbox can read"), true)
            return
        }
        let number = (drive.last?.wholeNumberValue ?? 1) - 1
        let isInserted = MainActor.assumeIsolated { () -> Bool in
            Automation.lastMessage = ""
            let disks = DiskDrivesModel.shared
            if (drive == "free") {
                disks.openFolderURL(url)
            } else if (drive.hasPrefix("WDS") ? DiskController.saved.hasHardDisks : number < DiskController.saved.floppyDriveCount) {
                disks.insertFolder(url, in: drive.hasPrefix("WDS") ? .hardDisk(number) : .floppy(number), showErrors: true)
            } else {
                Automation.report("The disk controller has no \(drive)")
            }
            let urls = drive == "free" ? disks.floppyURLs + disks.hardDiskURLs : [(drive.hasPrefix("WDS") ? disks.hardDiskURLs : disks.floppyURLs)[number]]
            return urls.contains { $0?.standardizedFileURL.path == url.standardizedFileURL.path } && !Automation.lastMessage.hasPrefix("Unable")
        }
        reply(text(isInserted ? "Inserted \(url.lastPathComponent). \(Automation.lastMessage)" : Automation.lastMessage), !isInserted)
    }

    /// A file in the automation folder, for save_state, load_state and gramkracker's save and restore
    private static func stateURL(_ arguments: [String: Any], defaultExtension: String = EmulatorSnapshot.fileExtension) -> URL? {
        guard let path = arguments["path"] as? String, !path.isEmpty else { return nil }
        var url = path.hasPrefix("/") ? URL(fileURLWithPath: path)
            : Automation.folder.map { $0.appendingPathComponent(path) } ?? URL(fileURLWithPath: path)
        if (url.pathExtension.isEmpty) {
            url.appendPathExtension(defaultExtension)
        }
        return url
    }

    static let saveState = MCPTools(
        name: "save_state",
        description: """
            Saves the emulator's state (settings, memory, registers, every chip, the F18A unlock) to a \
            .tistate file, only while paused. Media is referenced, not copied. Needs -AutomationMenu YES \
            and the file in the automation folder; a relative path is taken from that folder, and \
            .tistate is added when there's no extension.
            """,
        inputSchema: [
            "type": "object",
            "properties": ["path": ["type": "string", "description": "File path, absolute or relative to the automation folder"]],
            "required": ["path"],
        ],
        run: { arguments, reply in
            MainActor.assumeIsolated {
                guard Automation.isEnabled else {
                    reply(text("Launch with -AutomationMenu YES as well: it provides the folder the sandbox can write"), true)
                    return
                }
                guard !TMS9900CPU.shared.isRunning else {
                    reply(text("Pause first"), true)
                    return
                }
                guard let url = stateURL(arguments) else {
                    reply(text("path is required"), true)
                    return
                }
                do {
                    try EmulatorStateModel.shared.save(to: url)
                    reply(text("Saved \(url.path)"), false)
                } catch {
                    reply(text("Unable to save \(url.path): \(error.localizedDescription)"), true)
                }
            }
        })

    static let loadState = MCPTools(
        name: "load_state",
        description: """
            Restores a .tistate file saved by save_state or Save State…, only while paused, without \
            asking: settings, cartridge, disks and tapes, memory and every chip. Stays paused. Lists any \
            media that is missing or changed since. Same path rules as save_state.
            """,
        inputSchema: [
            "type": "object",
            "properties": ["path": ["type": "string", "description": "File path, absolute or relative to the automation folder"]],
            "required": ["path"],
        ],
        run: { arguments, reply in
            MainActor.assumeIsolated {
                guard Automation.isEnabled else {
                    reply(text("Launch with -AutomationMenu YES as well: it provides the folder the sandbox can read"), true)
                    return
                }
                guard !TMS9900CPU.shared.isRunning else {
                    reply(text("Pause first"), true)
                    return
                }
                guard let url = stateURL(arguments) else {
                    reply(text("path is required"), true)
                    return
                }
                do {
                    let warnings = try EmulatorStateModel.shared.restore(from: url) { true } ?? []
                    reply(text((["Restored \(url.lastPathComponent), paused at \(pcText())"] + warnings).joined(separator: "\n")), false)
                } catch {
                    reply(text("Unable to restore \(url.path): \(error.localizedDescription)"), true)
                }
            }
        })

    static let reset = MCPTools(
        name: "reset",
        description: "System reset (the Reset button): CPU, 9901, VDP and sound chip, as inserting a cartridge does.",
        inputSchema: ["type": "object", "properties": [:] as [String: Any]],
        run: { _, reply in
            TMS9900CPU.shared.reset()
            reply(text("Reset"), false)
        })

    static let windowNames = AppWindowId.allCases.map(\.rawValue) + ["settings"]

    /// The open Settings window: SwiftUI's Settings scene has no id for dismissWindow
    @MainActor static var settingsWindow: NSWindow? {
        NSApp.windows.first { $0.identifier?.rawValue == "com_apple_SwiftUI_Settings_window" && $0.isVisible }
    }

    /// The settings window, opened on a tab (any case) of SettingsView's, or an error
    @MainActor static func openSettings(tab: String?) -> String? {
        guard let open = AppModel.shared.openSettingsAction else { return "The emulator window hasn't appeared yet" }
        if let tab {
            guard let match = SettingsView.tabs.first(where: { $0.caseInsensitiveCompare(tab) == .orderedSame }) else {
                return "tab must be one of \(SettingsView.tabs.joined(separator: ", "))"
            }
            UserDefaults.standard.set(match, forKey: SettingsView.tabKey)
        }
        open()
        return nil
    }

    static let openWindow = MCPTools(
        name: "open_window",
        description: """
            Opens (or brings forward) an app window, as the Window menu does: main (the emulator), \
            cpuExplorer, cruExplorer, gplExplorer, pcodeExplorer, mdosExplorer, mbxExplorer, basicExplorer, vdpExplorer, memoryExplorer, gromExplorer, diskExplorer, moduleExplorer, soundExplorer, speechExplorer, heatMap, \
            breakpoints, mbxKeypad, about, settings; timingStats and slowOpcodeStats only with -Debug YES (else they close again). \
            tab picks a tab: Settings' (Emulator, Keyboard, Joysticks, Video, Memory, Disks, TIPI, Cartridges, Updates, ROMs; Debugging with -Debug YES), the VDP Explorer's (Registers, Command, Enhanced, Palette, Status, GPU, Tables, Sprites, \
            VRAM, Memory, Config; F18A tabs only while unlocked, Config only on a PICO9918, Command only on a V9938), the Disk \
            Explorer's (Catalog, Sectors, Track, Log; IDE and Clock while the IDE card is on), the CRU Explorer's (9901, Bits, Log) or the \
            Sound Explorer's (soundExplorer: Scope, SID, FORTi, Log; SID and FORTi only while that card is on), the Speech Explorer's (speechExplorer: Scope, Log, Vocabulary), the Serial Explorer's (serialExplorer: Log, Terminal, Registers, Printer), the MBX Explorer's (mbxExplorer: CPU, Speech, I/O, Memory, Log), the MDOS Explorer's (mdosExplorer: Tasks, Memory, Calls, Files) \
            or the Heat Map's (heatMap: CPU, VRAM, GROM, Banked).
            """,
        inputSchema: [
            "type": "object",
            "properties": [
                "window": ["type": "string", "enum": windowNames],
                "tab": ["type": "string", "description": "Tab name (settings, vdpExplorer, diskExplorer, cruExplorer, soundExplorer, speechExplorer, serialExplorer, mbxExplorer, heatMap only)"],
            ],
            "required": ["window"],
        ],
        run: { arguments, reply in
            let tab = arguments["tab"] as? String
            if arguments["window"] as? String == "settings" {
                let error = MainActor.assumeIsolated { openSettings(tab: tab) }
                reply(text(error ?? "Opened settings\(tab.map { " on \($0)" } ?? "")"), error != nil)
                return
            }
            guard let id = (arguments["window"] as? String).flatMap(AppWindowId.init(rawValue:)) else {
                reply(text("window must be one of \(windowNames.joined(separator: ", "))"), true)
                return
            }
            let error: String? = MainActor.assumeIsolated {
                let app = AppModel.shared
                guard let open = app.openWindowAction else { return "The emulator window hasn't appeared yet" }
                func find<Tab: RawRepresentable<String> & CaseIterable>(_ tabs: [Tab]) -> Tab? {
                    tabs.first { $0.rawValue.caseInsensitiveCompare(tab ?? "") == .orderedSame }
                }
                if let tab {
                    switch id {
                    case .vdpExplorer:
                        // Its tabs follow the unlock, and the model refreshes only while its window is open
                        app.vdpViewModel.refresh()
                        let tabs = app.vdpViewModel.tabs
                        guard let match = find(tabs) else {
                            return "\(tab) isn't a tab of this VDP: \(tabs.map(\.rawValue).joined(separator: ", "))"
                        }
                        app.vdpViewModel.selectedTab = match
                    case .diskExplorer:
                        guard let match = find(DiskExplorerTab.allCases) else {
                            return "tab must be one of \(DiskExplorerTab.allCases.map(\.rawValue).joined(separator: ", "))"
                        }
                        app.diskExplorerViewModel.tab = match
                    case .cruExplorer:
                        guard let match = find(CRUTab.allCases) else {
                            return "tab must be one of \(CRUTab.allCases.map(\.rawValue).joined(separator: ", "))"
                        }
                        app.cruViewModel.selectedTab = match
                    case .soundExplorer:
                        guard let match = find(SoundTab.allCases) else {
                            return "tab must be one of \(SoundTab.allCases.map(\.rawValue).joined(separator: ", "))"
                        }
                        app.soundViewModel.selectedTab = match
                    case .speechExplorer:
                        guard let match = find(SpeechTab.allCases) else {
                            return "tab must be one of \(SpeechTab.allCases.map(\.rawValue).joined(separator: ", "))"
                        }
                        app.speechViewModel.selectedTab = match
                    case .mbxExplorer:
                        guard let match = find(MBXTab.allCases) else {
                            return "tab must be one of \(MBXTab.allCases.map(\.rawValue).joined(separator: ", "))"
                        }
                        app.mbxViewModel.selectedTab = match
                    case .serialExplorer:
                        guard let match = find(SerialTab.allCases) else {
                            return "tab must be one of \(SerialTab.allCases.map(\.rawValue).joined(separator: ", "))"
                        }
                        app.serialViewModel.selectedTab = match
                    case .mdosExplorer:
                        guard let match = find(MDOSTab.allCases) else {
                            return "tab must be one of \(MDOSTab.allCases.map(\.rawValue).joined(separator: ", "))"
                        }
                        app.mdosViewModel.selectedTab = match
                    case .heatMap:
                        guard let match = find(HeatTab.allCases) else {
                            return "tab must be one of \(HeatTab.allCases.map(\.rawValue).joined(separator: ", "))"
                        }
                        app.heatMapViewModel.selectedTab = match
                    default:
                        return "Only settings, vdpExplorer, diskExplorer, cruExplorer, soundExplorer, speechExplorer, serialExplorer, mbxExplorer, mdosExplorer and heatMap have tabs"
                    }
                }
                open(id)
                app.refreshAllModels(force: true)
                return nil
            }
            reply(text(error ?? "Opened \(id.rawValue)\(tab.map { " on \($0)" } ?? "")"), error != nil)
        })

    static let closeWindow = MCPTools(
        name: "close_window",
        description: "Closes an app window (same names as open_window, except main: the emulator window can't be closed).",
        inputSchema: [
            "type": "object",
            "properties": ["window": ["type": "string", "enum": windowNames]],
            "required": ["window"],
        ],
        run: { arguments, reply in
            if arguments["window"] as? String == "settings" {
                let closed = MainActor.assumeIsolated { settingsWindow.map { $0.close(); return true } ?? false }
                reply(text(closed ? "Closed settings" : "Settings isn't open"), false)
                return
            }
            guard let id = (arguments["window"] as? String).flatMap(AppWindowId.init(rawValue:)) else {
                reply(text("window must be one of \(windowNames.joined(separator: ", "))"), true)
                return
            }
            guard id != .emulator else {
                reply(text("The emulator window can't be closed"), true)
                return
            }
            let closed = MainActor.assumeIsolated {
                guard let close = AppModel.shared.closeWindowAction else { return false }
                close(id)
                return true
            }
            reply(text(closed ? "Closed \(id.rawValue)" : "The emulator window hasn't appeared yet"), !closed)
        })

    static func cruStateText(names: Bool = false) -> String {
        let s = CRUSnapshot.take()
        func bits(_ value: UInt16) -> String { (1..<16).map { (value >> $0) & 1 != 0 ? "1" : "0" }.joined() }
        func flag(_ value: Bool?) -> String { value.map { $0 ? "1" : "0" } ?? "." }
        let mode = s.isTimerMode ? "clock" : "interrupt"
        let timer = s.isTimerInterruptPending ? "pending" : "no"
        let intreq = s.isInterruptRequested ? "asserted" : "no"
        let cards: [String] = s.devices.map { device in
            let mapped = (device.isROMMapped == true) ? " (ROM mapped)" : ""
            return "\(device.name) R12 >\((device.cruBase << 1).hex())\(mapped)"
        }
        var lines: [String] = []
        lines.append("9901: \(mode) mode, clock register >\(s.clockRegister.hex()), decrementer >\(s.decrementer.hex()), " +
                     "read register >\(s.clockReadRegister.hex()), timer interrupt \(timer), INTREQ \(intreq)")
        lines.append("INT1-15 lines: \(bits(s.interruptLines))  mask: \(bits(s.interruptMask))")
        if let joystick = s.geneveJoystick, let chip = s.tms9995 {
            lines.append("Joystick select: \(joystick)")
            lines.append("TMS9995: " + chip.rows.map { "\($0.name) \($0.value)" }.joined(separator: "; "))
        } else {
            lines.append("Keyboard column: \(s.keyboardColumn)")
            if let chip = s.tms9995 { lines.append("TMS9995: " + chip.rows.map { "\($0.name) \($0.value)" }.joined(separator: "; ")) }
        }
        lines.append("Cards: " + (cards.isEmpty ? "none" : cards.joined(separator: "; ")))
        lines.append("Bits (bit 0 first; R = read, W = written, . = not yet):")
        for row in s.rows {
            let read = row.cells.map { flag($0.read) }.joined()
            let written = row.cells.map { $0.wasWritten ? flag($0.written) : "." }.joined()
            lines.append(">\(row.r12.hex()) R \(read)  W \(written)  \(row.label)")
        }
        if names {
            lines.append("Bit names:")
            for row in s.rows {
                for cell in row.cells where !cell.name.isEmpty {
                    lines.append(">\(cell.r12.hex()) \(cell.name)")
                }
            }
        }
        let log = CRULog.shared
        lines.append("Log: \(log.isRecording ? "recording" : "stopped"), \(log.total) recorded")
        return lines.joined(separator: "\n")
    }

    static let cru = MCPTools(
        name: "cru",
        description: """
            The CRU, as the CRU Explorer shows it. action state (default): the 9901 (mode, clock, \
            interrupt lines and mask), the cards that answer CRU bits, and each bit of the console \
            and those cards, 16 to a row by R12: R what the CPU reads (live for the console, without \
            side effects; the last read for cards), W the last write. record starts the log (hideConsole, \
            from, to as hex R12), stop, clear; log returns its last entries (limit, default 100), one per \
            SBO, SBZ, TB, LDCR or STCR. names (with state) lists each bit's name. set writes value (0 or 1) to the bit at r12, only while paused.
            """,
        inputSchema: [
            "type": "object",
            "properties": [
                "action": ["type": "string", "enum": ["state", "record", "stop", "clear", "log", "set"]],
                "hideConsole": ["type": "boolean", "description": "record: skip the 9901's bits (R12 below >0800)"],
                "from": ["type": "string", "description": "record: hex R12 to start at (default 0000)"],
                "to": ["type": "string", "description": "record: hex R12 to end at (default 1FFE)"],
                "limit": ["type": "integer", "description": "log: entries to return (default 100)"],
                "names": ["type": "boolean", "description": "state: also list each bit's name, as the explorer's tooltips show it"],
                "r12": ["type": "string", "description": "set: hex R12 of the bit"],
                "value": ["type": "integer", "description": "set: 0 or 1"],
            ],
        ],
        run: { arguments, reply in
            let log = CRULog.shared
            switch arguments["action"] as? String ?? "state" {
            case "record":
                let hide = arguments["hideConsole"] as? Bool ?? false
                let from = UInt16(hexArgument(arguments["from"]) ?? 0) & 0x1ffe
                let to = UInt16(hexArgument(arguments["to"]) ?? 0x1ffe) & 0x1ffe
                log.start(hideConsole: hide, fromR12: from, toR12: to)
                reply(text("Recording R12 >\(from.hex())->\(to.hex())\(hide ? " without console bits" : "")"), false)
            case "stop":
                log.stop()
                reply(text("Stopped, \(log.total) recorded"), false)
            case "clear":
                log.clear()
                reply(text("Cleared"), false)
            case "log":
                let limit = max(1, arguments["limit"] as? Int ?? 100)
                let (entries, total) = log.snapshot()
                let lines = entries.suffix(limit).map {
                    "#\($0.sequence) PC >\($0.pc.hex()) \($0.opcode) R12 >\($0.r12.hex()) " +
                    "\($0.count) bit\($0.count == 1 ? "" : "s") >\($0.bits.hex()) \($0.isWrite ? "write" : "read")"
                }
                reply(text(([ "\(total) recorded, \(entries.count) kept\(log.isRecording ? ", recording" : "")" ] + lines).joined(separator: "\n")), false)
            case "set":
                guard let r12 = hexArgument(arguments["r12"]), r12 <= 0x1fff,
                      let value = arguments["value"] as? Int, value == 0 || value == 1 else {
                    reply(text("set needs r12 (hex, 0000-1FFE) and value 0 or 1"), true)
                    return
                }
                let written = TMS9900CPU.shared.writeCRUBitIfPaused(UInt16(r12 >> 1), value == 1)
                MainActor.assumeIsolated { AppModel.shared.refreshAllModels(force: true) }
                reply(text(written ? "Wrote \(value) to R12 >\(UInt16(r12 & 0x1ffe).hex())" : "Pause first: bits can only be set while paused"), !written)
            case "state":
                reply(text(cruStateText(names: arguments["names"] as? Bool ?? false)), false)
            default:
                reply(text("action must be state, record, stop, clear, log or set"), true)
            }
        })

    static let sound = MCPTools(
        name: "sound",
        description: """
            The TMS9919 sound chip, as the Sound Explorer shows it. action state (default): each channel's \
            register values as the CPU last wrote them (the chip plays them 40 ms later), frequency, note, \
            attenuation, mute/solo, and its peak level in the scope buffer (the last 37 ms of output while \
            running); the latched register. record starts the write log, stop, clear; log returns its last \
            entries (limit, default 100), one per byte written to >8400 or edited in the explorer. set \
            writes value (hex) to register 0-7 through the chip (0/2/4 tone periods, 1/3/5/7 attenuations, \
            6 noise control), as the explorer's fields do. With the SID Master 99 on (Settings > Emulator), \
            state also shows the SID: chip, whether the card is selected, each voice's frequency, note, pulse \
            width, waveform and ADSR, the filter, volume and voice 3's oscillator and envelope; the log holds \
            its writes (>5800->5FFF) too; set with chip "sid" writes SID register 0-24 (>00->18). sid fits \
            or removes the card (enabled) and picks its chip (sid_chip 6581 or 8580), as Settings does. \
            forti fits or removes the FORTi card (enabled), as Settings does; while it's on, state also \
            shows its four chips, the log holds their writes (>8402, >8404, >8408, >8410 and sums), and set \
            with chip "forti" and forti_chip 1-4 writes that chip's register 0-7.
            """,
        inputSchema: [
            "type": "object",
            "properties": [
                "action": ["type": "string", "enum": ["state", "record", "stop", "clear", "log", "set", "sid", "forti"]],
                "limit": ["type": "integer", "description": "log: entries to return (default 100)"],
                "register": ["type": "integer", "description": "set: register 0-7, or 0-24 with chip sid"],
                "enabled": ["type": "boolean", "description": "sid, forti: fit (true) or remove (false) the card"],
                "sid_chip": ["type": "string", "enum": ["6581", "8580"], "description": "sid: the SID chip"],
                "chip": ["type": "string", "enum": ["tms9919", "sid", "forti"], "description": "set: the chip (default tms9919)"],
                "forti_chip": ["type": "integer", "description": "set with chip forti: the FORTi chip, 1-4"],
                "value": ["type": "string", "description": "set: hex value"],
            ],
        ],
        run: { arguments, reply in
            let log = SoundLog.shared
            switch arguments["action"] as? String ?? "state" {
            case "record":
                log.start()
                reply(text("Recording"), false)
            case "stop":
                log.stop()
                reply(text("Stopped, \(log.total) recorded"), false)
            case "clear":
                log.clear()
                reply(text("Cleared"), false)
            case "log":
                let limit = max(1, arguments["limit"] as? Int ?? 100)
                let (entries, total) = log.snapshot()
                let lines = entries.suffix(limit).map {
                    "#\($0.sequence) \(String(format: "%.1f", $0.time)) ms \($0.pc.map { "PC >\($0.hex())" } ?? "edit") " +
                    ">\($0.byte.hex()) \($0.writeText)"
                }
                reply(text(([ "\(total) recorded, \(entries.count) kept\(log.isRecording ? ", recording" : "")" ] + lines).joined(separator: "\n")), false)
            case "sid":
                if let enabled = arguments["enabled"] as? Bool {
                    UserDefaults.standard.set(enabled, forKey: SIDMaster99.enabledKey)
                }
                if let name = arguments["sid_chip"] as? String {
                    guard let chip = SIDMaster99.Chip.allCases.first(where: { $0.title == name }) else {
                        reply(text("sid_chip must be 6581 or 8580"), true)
                        return
                    }
                    UserDefaults.standard.set(chip.rawValue, forKey: SIDMaster99.chipKey)
                }
                SIDMaster99.shared.reloadSettings()
                reply(text(MainActor.assumeIsolated { sidStateText() }), false)
            case "forti":
                if let enabled = arguments["enabled"] as? Bool {
                    UserDefaults.standard.set(enabled, forKey: FORTi.enabledKey)
                }
                FORTi.shared.reloadSettings()
                reply(text(MainActor.assumeIsolated { fortiStateText() }), false)
            case "set" where arguments["chip"] as? String == "forti":
                guard FORTi.shared.isEnabled else {
                    reply(text("The FORTi card is off (Settings > Emulator)"), true)
                    return
                }
                guard let chip = arguments["forti_chip"] as? Int, (1...4).contains(chip),
                      let register = arguments["register"] as? Int, (0...7).contains(register),
                      let value = hexArgument(arguments["value"]) else {
                    reply(text("set with chip forti needs forti_chip 1-4, register 0-7 and value (hex)"), true)
                    return
                }
                TMS9919Sound.shared.writeRegister(register, UInt16(truncatingIfNeeded: value), chip: chip)
                let written = TMS9919Sound.shared.shadowSnapshot(chip: chip).registers[register]
                MainActor.assumeIsolated { AppModel.shared.refreshAllModels(force: true) }
                reply(text("Set FORTi \(chip) \(SoundRegisters.describe(register: register, value: written))"), false)
            case "set" where arguments["chip"] as? String == "sid":
                guard SIDMaster99.shared.isEnabled else {
                    reply(text("The SID Master 99 is off (Settings > Emulator)"), true)
                    return
                }
                guard let register = arguments["register"] as? Int, (0...0x18).contains(register),
                      let value = hexArgument(arguments["value"]), value <= 0xff else {
                    reply(text("set with chip sid needs register 0-24 and value (hex, 00-FF)"), true)
                    return
                }
                SIDMaster99.shared.writeRegister(register, UInt8(value))
                MainActor.assumeIsolated { AppModel.shared.refreshAllModels(force: true) }
                reply(text("Set SID \(SIDRegisters.describe(register: register, value: UInt8(value), registers: SIDMaster99.shared.shadowSnapshot()))"), false)
            case "set":
                guard let register = arguments["register"] as? Int, (0...7).contains(register),
                      let value = hexArgument(arguments["value"]) else {
                    reply(text("set needs register 0-7 and value (hex)"), true)
                    return
                }
                TMS9919Sound.shared.writeRegister(register, UInt16(truncatingIfNeeded: value))
                let written = TMS9919Sound.shared.shadowSnapshot().registers[register]
                MainActor.assumeIsolated { AppModel.shared.refreshAllModels(force: true) }
                reply(text("Set \(SoundRegisters.describe(register: register, value: written))"), false)
            case "state":
                reply(text(MainActor.assumeIsolated { soundStateText() }), false)
            default:
                reply(text("action must be state, record, stop, clear, log, set, sid or forti"), true)
            }
        })

    @MainActor static func soundStateText() -> String {
        let model = AppModel.shared.soundViewModel
        let (registers, latch) = TMS9919Sound.shared.shadowSnapshot()
        let (scope, fullScale) = TMS9919Sound.shared.scopeSnapshot()
        let lines = (0..<4).map { channel in
            let peak = Double(scope[channel].max() ?? 0) / Double(max(fullScale, 1))
            let output = model.solo.map { $0 == channel ? ", solo" : ", silenced by solo" } ?? (model.muted[channel] ? ", muted" : "")
            return "\(SoundRegisters.describe(register: channel * 2, value: registers[channel * 2])); " +
                "attenuation >\(String(registers[channel * 2 + 1], radix: 16, uppercase: true)) " +
                "(\(SoundRegisters.attenuationText(registers[channel * 2 + 1])))\(output); scope peak \(String(format: "%.2f", peak))"
        }
        return (lines + ["Latched register \(latch) (\(SoundRegisters.registerNames[latch]))", sidStateText(), fortiStateText()]).joined(separator: "\n")
    }

    @MainActor static func fortiStateText() -> String {
        guard FORTi.shared.isEnabled else { return "FORTi: off" }
        let model = AppModel.shared.soundViewModel
        var lines = ["FORTi: on (chips 1 and 3 left, 2 and 4 right)"]
        for chip in 1...4 {
            let (registers, latch) = TMS9919Sound.shared.shadowSnapshot(chip: chip)
            let (scope, fullScale) = TMS9919Sound.shared.scopeSnapshot(chip: chip)
            lines.append("Chip \(chip) (>84\(String(format: "%02X", 1 << chip))), latched register \(latch):")
            for channel in 0..<4 {
                let voice = (chip - 1) * 4 + channel
                let peak = Double(scope[channel].max() ?? 0) / Double(max(fullScale, 1))
                let output = model.fortiSolo.map { $0 == voice ? ", solo" : ", silenced by solo" } ?? (model.fortiMuted[voice] ? ", muted" : "")
                lines.append("  \(SoundRegisters.describe(register: channel * 2, value: registers[channel * 2])); " +
                    "attenuation >\(String(registers[channel * 2 + 1], radix: 16, uppercase: true)) " +
                    "(\(SoundRegisters.attenuationText(registers[channel * 2 + 1])))\(output); scope peak \(String(format: "%.2f", peak))")
            }
        }
        return lines.joined(separator: "\n")
    }

    @MainActor static func sidStateText() -> String {
        let sid = SIDMaster99.shared
        guard sid.isEnabled else { return "SID Master 99: off" }
        let model = AppModel.shared.soundViewModel
        let registers = sid.shadowSnapshot()
        let (oscillator, envelope) = sid.voice3Readback()
        var lines = ["SID Master 99: \(sid.chip.title), \(sid.isSelected ? "selected" : "deselected (CRU >1000 or above)")"]
        for voice in 0..<3 {
            let hz = SIDRegisters.frequency(registers, voice: voice)
            let output = model.sidSolo.map { $0 == voice ? ", solo" : ", silenced by solo" } ?? (model.sidMuted[voice] ? ", muted" : "")
            lines.append("SID voice \(voice + 1): " + String(format: "%.1f Hz", hz) +
                         (SoundRegisters.note(hz).map { " (\($0))" } ?? "") +
                         String(format: ", pulse width %.1f%%", SIDRegisters.pulseWidth(registers, voice: voice)) +
                         "; \(SIDRegisters.controlText(registers[voice * 7 + 4])); " +
                         "\(SIDRegisters.attackDecayText(registers[voice * 7 + 5])), \(SIDRegisters.sustainReleaseText(registers[voice * 7 + 6]))\(output)")
        }
        lines.append("SID filter: cutoff \(SIDRegisters.cutoff(registers)), \(SIDRegisters.routingText(registers[0x17])); " +
                     SIDRegisters.modeVolumeText(registers[0x18]))
        lines.append("SID voice 3 readback: oscillator >\(String(format: "%02X", oscillator)), envelope >\(String(format: "%02X", envelope))")
        return lines.joined(separator: "\n")
    }

    static let heatMap = MCPTools(
        name: "heatmap",
        description: """
            The memory heat map (the Heat Map window): CPU reads, writes and instruction fetches per byte, \
            in emulated seconds. Spaces: CPU, VRAM, GROM, and banked ones once touched (SAMS RAM, Myarc RAM, \
            CorComp RAM, Horizon RAM, Cartridge ROM, GROM bases, DSR >xxxx <card>). Ports (>8400->9FFF), the \
            SAMS mapper and card registers aren't counted. Records while the window is open or after record. \
            action state (default): recording, range, elapsed seconds, spaces. record, stop, reset (all spaces). \
            set: range (1-60 seconds, or 0 for since reset). top: the limit (default 20) hottest bytes of space \
            (default CPU) for layers (any of read, write, execute; default all), with counts, last PC.
            """,
        inputSchema: [
            "type": "object",
            "properties": [
                "action": ["type": "string", "enum": ["state", "record", "stop", "reset", "set", "top"]],
                "range": ["type": "integer", "description": "set: seconds 1-60, or 0 for since reset"],
                "space": ["type": "string", "description": "top: a space name (default CPU)"],
                "layers": ["type": "array", "items": ["type": "string", "enum": ["read", "write", "execute"]]],
                "limit": ["type": "integer", "description": "top: bytes to return (default 20)"],
            ],
        ],
        run: { arguments, reply in
            let map = HeatMap.shared
            func spaces() -> [HeatSpace] { [map.cpu, map.vram, map.grom] + map.bankedSpaces }
            func rangeText() -> String { map.rangeSeconds == 0 ? "since reset" : "\(map.rangeSeconds) s" }
            switch arguments["action"] as? String ?? "state" {
            case "record":
                map.isRecordRequested = true
                reply(text("Recording"), false)
            case "stop":
                map.isRecordRequested = false
                reply(text(map.isRecording ? "Still recording: the Heat Map window is open" : "Stopped"), false)
            case "reset":
                map.reset()
                MainActor.assumeIsolated { AppModel.shared.refreshAllModels(force: true) }
                reply(text("Reset"), false)
            case "set":
                guard let range = arguments["range"] as? Int, (0...60).contains(range) else {
                    reply(text("set needs range 1-60, or 0 for since reset"), true)
                    return
                }
                MainActor.assumeIsolated {
                    let model = AppModel.shared.heatMapViewModel
                    if (range > 0) { model.rangeSeconds = Double(range) }
                    model.isSinceReset = (range == 0)
                }
                reply(text("Range \(rangeText())"), false)
            case "top":
                let name = arguments["space"] as? String ?? "CPU"
                guard let space = spaces().first(where: { $0.name.caseInsensitiveCompare(name) == .orderedSame }) else {
                    reply(text("space must be one of \(spaces().map(\.name).joined(separator: ", "))"), true)
                    return
                }
                let names = arguments["layers"] as? [String] ?? ["read", "write", "execute"]
                let layers = names.compactMap { ["read": HeatLayer.read, "write": .write, "execute": .execute][$0] }
                guard !layers.isEmpty, layers.count == names.count else {
                    reply(text("layers must be read, write or execute"), true)
                    return
                }
                let limit = max(1, arguments["limit"] as? Int ?? 20)
                let width = space.size > 0x10000 ? 6 : 4
                let lines = map.top(space, layers: layers, limit: limit).map { entry -> String in
                    let d = map.detail(space, entry.offset)
                    let counts = HeatLayer.allCases.map { "\(["R", "W", "X"][$0.rawValue]) \(d.windowCounts[$0.rawValue])" }
                    return ">\(String(format: "%0\(width)X", entry.offset)) \(entry.count): \(counts.joined(separator: " "))" +
                        (d.lastPC.map { String(format: " PC >%04X", $0) } ?? "")
                }
                reply(text((["\(space.name), \(rangeText()), \(names.joined(separator: "+"))"] + (lines.isEmpty ? ["(none)"] : lines)).joined(separator: "\n")), false)
            case "state":
                let status = map.isRecording ? "recording" : "not recording"
                let list = spaces().map { "\($0.name) (\($0.size) bytes)" }.joined(separator: ", ")
                reply(text("\(status), range \(rangeText()), \(String(format: "%.1f", map.elapsedSeconds)) s since reset\nSpaces: \(list)"), false)
            default:
                reply(text("action must be state, record, stop, reset, set or top"), true)
            }
        })

    static let grommy2 = MCPTools(
        name: "grommy2",
        description: """
            The Grommy2 board that replaces the system GROMs (Settings > Emulator). action state (default): \
            whether it's fitted, firmware version, A12/A13 wires and switches, banking mode, bank, the page in \
            each 8K frame, shadow mode, GROM base. record starts the command log, stop, clear; log returns its \
            last entries (limit, default 100), one per 16-byte command written to GROM >5FF0. power_cycle \
            returns the board to its power-up state (resets the console).
            """,
        inputSchema: [
            "type": "object",
            "properties": [
                "action": ["type": "string", "enum": ["state", "record", "stop", "clear", "log", "power_cycle"]],
                "limit": ["type": "integer", "description": "log: entries to return (default 100)"],
            ],
        ],
        run: { arguments, reply in
            let board = Grommy2.shared
            switch arguments["action"] as? String ?? "state" {
            case "record":
                board.startRecording()
                reply(text("Recording"), false)
            case "stop":
                board.stopRecording()
                reply(text("Stopped, \(board.logSnapshot().total) recorded"), false)
            case "clear":
                board.clearLog()
                reply(text("Cleared"), false)
            case "log":
                let limit = max(1, arguments["limit"] as? Int ?? 100)
                let (entries, total) = board.logSnapshot()
                let lines = entries.suffix(limit).map { Grommy2.describe($0) }
                reply(text((["\(total) recorded, \(entries.count) kept\(board.isRecording ? ", recording" : "")"] + lines).joined(separator: "\n")), false)
            case "power_cycle":
                guard board.isEnabled else {
                    reply(text("The Grommy2 isn't fitted"), true)
                    return
                }
                TMS9900CPU.shared.resetSystem { board.powerUp() }
                reply(text("Power cycled"), false)
            case "state":
                let defaults = UserDefaults.standard
                let text1 = TMS9900CPU.shared.synchronized { () -> String in
                    guard board.isEnabled else { return "Not fitted" }
                    return "Fitted, firmware \(board.version.rawValue); A12/A13 wires \(board.hasAddressWires ? "on" : "off"), " +
                        "/BANK1 \(defaults.bool(forKey: Grommy2.bank1SwitchKey) ? "low" : "high"), " +
                        "/FAILSAFE \(defaults.bool(forKey: Grommy2.failsafeSwitchKey) ? "low" : "high")\n" +
                        board.statusText + "\nGROM base \(board.gromBase)"
                }
                reply(text(text1), false)
            default:
                reply(text("action must be state, record, stop, clear, log or power_cycle"), true)
            }
        })

    static let handsets = MCPTools(
        name: "handsets",
        description: """
            The TI-99/4's infrared handsets (Settings > Joysticks). action state (default): what each last sent. set connects \
            them to the joystick port or not (connected). hold presses keys (CLR, GO, SET, NEXT, 0-9, STOP, E=, /, *, NO, YES) on a \
            handset until changed, releasing its others, and moves its joystick to x, y (-7 to 7, right and up positive).
            """,
        inputSchema: [
            "type": "object",
            "properties": [
                "action": ["type": "string", "enum": ["state", "set", "hold"]],
                "connected": ["type": "boolean"],
                "handset": ["type": "integer", "description": "1 (default) to 4"],
                "keys": ["type": "array", "items": ["type": "string", "enum": IRHandsets.keyNames]],
                "x": ["type": "integer"], "y": ["type": "integer"],
            ],
        ],
        run: { arguments, reply in
            switch arguments["action"] as? String ?? "state" {
            case "state": break
            case "set":
                JoystickPortDevice.select(arguments["connected"] as? Bool ?? true ? .irHandsets : .joysticks)
            case "hold":
                let handset = (arguments["handset"] as? Int ?? 1) - 1
                let names = arguments["keys"] as? [String] ?? [], keys = names.compactMap(IRHandsets.keyNames.firstIndex)
                let x = arguments["x"] as? Int, y = arguments["y"] as? Int, range = -IRHandsets.center...IRHandsets.center
                guard (0..<IRHandsets.handsetCount).contains(handset), keys.count == names.count, range.contains(x ?? 0), range.contains(y ?? 0) else {
                    reply(text("handset must be 1 to 4, x and y -7 to 7, and keys from \(IRHandsets.keyNames.joined(separator: " "))"), true)
                    return
                }
                for key in IRHandsets.keyNames.indices { IRHandsets.shared.setKey(handset: handset, key: key, keys.contains(key)) }
                IRHandsets.shared.setStick(handset: handset, x == nil && y == nil ? nil : (IRHandsets.center + (x ?? 0), IRHandsets.center + (y ?? 0)))
            default:
                reply(text("action must be state, set or hold"), true)
                return
            }
            // Two frames, so what was held has been sent
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.1) {
                reply(text(TMS9900CPU.shared.synchronized { IRHandsets.shared.statusText }), false)
            }
        })

    static let expander = MCPTools(
        name: "expander",
        description: """
            The multi-cartridge expander (Settings > Cartridges): slot 1 is the cartridge port's, slots 2 to 4 its own. \
            action state (default): on or off, its switch, the cartridges and the slot selected. set changes enabled (resets the \
            console) and switch (0 for Auto, or a slot). insert puts path (.rpk or .bin, as in open) in slot; remove empties it.
            """,
        inputSchema: [
            "type": "object",
            "properties": [
                "action": ["type": "string", "enum": ["state", "set", "insert", "remove"]],
                "enabled": ["type": "boolean"],
                "switch": ["type": "integer", "description": "0 (Auto) to 4"],
                "slot": ["type": "integer", "description": "2 to 4"],
                "path": ["type": "string"],
            ],
        ],
        run: { arguments, reply in
            let slot = arguments["slot"] as? Int ?? 0
            let error: String? = MainActor.assumeIsolated {
                let model = CartridgeModel.shared
                switch arguments["action"] as? String ?? "state" {
                case "state":
                    return nil
                case "set":
                    if let position = arguments["switch"] as? Int {
                        guard (0...MultiCartridge.slotCount).contains(position) else { return "switch must be 0 to 4" }
                        model.setExpanderSwitch(position)
                    }
                    if let enable = arguments["enabled"] as? Bool { model.setExpanderEnabled(enable) }
                    return nil
                case "insert", "remove":
                    guard (2...MultiCartridge.slotCount).contains(slot) else { return "slot must be 2 to 4" }
                    let path = arguments["path"] as? String ?? ""
                    guard arguments["action"] as? String == "remove" || !path.isEmpty else { return "insert needs path" }
                    let url = path.isEmpty ? nil : path.hasPrefix("/") ? URL(fileURLWithPath: path)
                        : Automation.folder.map { $0.appendingPathComponent(path) } ?? URL(fileURLWithPath: path)
                    do { try model.setExpanderCartridge(url, slot: slot) } catch { return error.localizedDescription }
                    return nil
                default:
                    return "action must be state, set, insert or remove"
                }
            }
            if let error = error {
                reply(text(error), true)
                return
            }
            // A cartridge goes in at the next instruction boundary
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.05) {
                reply(text(TMS9900CPU.shared.synchronized { MultiCartridge.shared.statusText }), false)
            }
        })

    static let gromCards = MCPTools(
        name: "gromcards",
        description: """
            The PGRAM and HSGPL cards (Settings > Cartridges). action state (default) reads both. set changes the given \
            settings and resets the console: pgram (0, 72 or 192 KB), pgram_cru, pgram_active, hsgpl, flash_mode (the HSGPL's \
            switch: true Flash, false Normal, where it replaces the console's GROMs). clear erases the PGRAM's RAM (resets). \
            load puts the file path in the HSGPL's flash chip (512K, or MAME's nvram file; resets). peek reads count bytes of \
            chip at address.
            """,
        inputSchema: [
            "type": "object",
            "properties": [
                "action": ["type": "string", "enum": ["state", "set", "clear", "load", "peek"]],
                "pgram": ["type": "integer", "enum": [0, 72, 192]],
                "pgram_cru": ["type": "string", "description": "hex, >1000 or >1200 to >1700"],
                "pgram_active": ["type": "boolean"],
                "hsgpl": ["type": "boolean"],
                "flash_mode": ["type": "boolean"],
                "chip": ["type": "string", "enum": HSGPLCard.chipNames],
                "path": ["type": "string"],
                "address": ["type": "string", "description": "hex"],
                "count": ["type": "integer", "description": "up to 256"],
            ],
        ],
        run: { arguments, reply in
            let bus = MemoryBus.shared, chip = arguments["chip"] as? String ?? ""
            let hex = { (key: String) in (arguments[key] as? String).flatMap { Int($0.replacingOccurrences(of: ">", with: ""), radix: 16) } }
            switch arguments["action"] as? String ?? "state" {
            case "state":
                let status = TMS9900CPU.shared.synchronized {
                    (bus.pgram.isEnabled ? bus.pgram.statusText : "No PGRAM") + "\n" + (bus.hsgpl.isEnabled ? bus.hsgpl.statusText : "No HSGPL")
                }
                reply(text(status), false)
            case "set":
                if let size = arguments["pgram"] as? Int, size != 0, !PGRAMCard.sizesInKB.contains(size) {
                    reply(text("pgram must be 0, 72 or 192"), true)
                    return
                }
                let cru = hex("pgram_cru").map { UInt16(truncatingIfNeeded: $0) }
                if arguments["pgram_cru"] != nil, !PGRAMCard.cruChoices.contains(cru ?? 0) {
                    reply(text("pgram_cru must be >1000 or >1200 to >1700"), true)
                    return
                }
                let error = MainActor.assumeIsolated {
                    SettingsModel.setGROMCards(pgramSize: arguments["pgram"] as? Int, pgramCRU: cru, pgramActive: arguments["pgram_active"] as? Bool,
                                               hsgpl: arguments["hsgpl"] as? Bool, flashMode: arguments["flash_mode"] as? Bool)
                }
                reply(text(error ?? "Set; the console was reset"), error != nil)
            case "clear":
                TMS9900CPU.shared.resetSystem { bus.pgram.clear() }
                reply(text("Cleared; the console was reset"), false)
            case "load":
                let path = arguments["path"] as? String ?? ""
                let url = path.hasPrefix("/") ? URL(fileURLWithPath: path)
                    : Automation.folder.map { $0.appendingPathComponent(path) } ?? URL(fileURLWithPath: path)
                guard let data = try? Data(contentsOf: url),
                      TMS9900CPU.shared.synchronized({ bus.hsgpl.load(chip: chip, data) }) else {
                    reply(text("load needs chip and the path of a readable 512K image"), true)
                    return
                }
                TMS9900CPU.shared.resetSystem {}
                reply(text("Loaded; the console was reset"), false)
            case "peek":
                let address = hex("address") ?? 0, count = min(max(arguments["count"] as? Int ?? 16, 1), 256)
                guard let bytes = TMS9900CPU.shared.synchronized({ bus.hsgpl.peek(chip: chip, address, count) }) else {
                    reply(text("peek needs chip"), true)
                    return
                }
                reply(text(bytes.map { String(format: "%02X", $0) }.joined(separator: " ")), false)
            default:
                reply(text("action must be state, set, clear, load or peek"), true)
            }
        })

    static let gramKracker = MCPTools(
        name: "gramkracker",
        description: """
            The GRAM Kracker in the cartridge port (Settings > Cartridges); an inserted cartridge sits in its slot. \
            action state (default): whether it's fitted, its five switches, the W/P page, whether the loader ROM was \
            found. fit with enabled true or false plugs it in or removes it (resets the console). set changes switch \
            (1-5) to value (1: 0 GK Off, 1 Normal; 2: 0 GRAM 0, 1 Op Sys; 3: 0 GRAM 1-2, 1 TI BASIC; 4: 0 Bank 1, \
            1 W/P, 2 Bank 2; 5: 0 Loader On, 1 Loader Off) at once, without a reset. clear erases GRAM to the \
            self-test menu (resets the console). save writes the GRAM and both RAM banks to path (MAME's 80K \
            nvram format, as Settings' Save GRAM…); restore loads such a file without asking and resets the console. \
            Both need -AutomationMenu YES; a relative path is taken from the automation folder, and .nvram is added \
            when there's no extension.
            """,
        inputSchema: [
            "type": "object",
            "properties": [
                "action": ["type": "string", "enum": ["state", "fit", "set", "clear", "save", "restore"]],
                "enabled": ["type": "boolean", "description": "fit: plug in (true) or remove (false)"],
                "switch": ["type": "integer", "description": "set: switch 1-5"],
                "value": ["type": "integer", "description": "set: the switch's new value"],
                "path": ["type": "string", "description": "save, restore: file path, absolute or relative to the automation folder"],
            ],
        ],
        run: { arguments, reply in
            let gk = GRAMKracker.shared
            switch arguments["action"] as? String ?? "state" {
            case "fit":
                guard let enable = arguments["enabled"] as? Bool else {
                    reply(text("fit needs enabled"), true)
                    return
                }
                if enable, let message = Console.current.noCartridgeMessage {
                    reply(text(message), true)
                    return
                }
                UserDefaults.standard.set(enable, forKey: GRAMKracker.enabledKey)
                TMS9900CPU.shared.resetSystem { gk.setEnabled(enable) }
                reply(text(enable ? "Fitted" : "Removed"), false)
            case "set":
                guard let number = arguments["switch"] as? Int, let sw = GRAMKracker.Switch(rawValue: number),
                      let value = arguments["value"] as? Int, sw.options.contains(where: { $0.0 == value }) else {
                    reply(text("set needs switch 1-5 and one of its values"), true)
                    return
                }
                UserDefaults.standard.set(value, forKey: sw.key)
                TMS9900CPU.shared.synchronized { gk.reloadSwitches() }
                reply(text("Switch \(number): \(sw.label(value))"), false)
            case "clear":
                TMS9900CPU.shared.resetSystem { gk.clear() }
                reply(text("Cleared"), false)
            case "save", "restore":
                let saving = arguments["action"] as? String == "save"
                MainActor.assumeIsolated {
                    guard Automation.isEnabled else {
                        reply(text("Launch with -AutomationMenu YES as well: it provides the folder the sandbox can use"), true)
                        return
                    }
                    guard let url = stateURL(arguments, defaultExtension: "nvram") else {
                        reply(text("\(saving ? "save" : "restore") needs path"), true)
                        return
                    }
                    do {
                        if saving {
                            try TMS9900CPU.shared.synchronized { gk.ramData }.write(to: url, options: .atomic)
                        } else {
                            let data = try GRAMKracker.readFile(url)
                            TMS9900CPU.shared.resetSystem { gk.load(data) }
                        }
                        reply(text("\(saving ? "Saved" : "Restored") \(url.path)"), false)
                    } catch {
                        reply(text("Unable to \(saving ? "save" : "restore") \(url.path): \(error.localizedDescription)"), true)
                    }
                }
            case "state":
                let status = TMS9900CPU.shared.synchronized { (gk.isEnabled ? "Fitted\n" : "Not fitted\n") + gk.statusText }
                reply(text(status), false)
            default:
                reply(text("action must be state, fit, set, clear, save or restore"), true)
            }
        })

    /// A CRU base given as >1200, 0x1200 or the number 4608.
    static func cruBase(_ value: Any?) -> UInt16? {
        if let n = value as? Int { return UInt16(truncatingIfNeeded: n) }
        guard var text = value as? String else { return nil }
        if text.hasPrefix(">") { text.removeFirst() } else if text.lowercased().hasPrefix("0x") { text.removeFirst(2) }
        return UInt16(text, radix: 16)
    }

    private static func pcodeStateText() -> String {
        let status = TMS9900CPU.shared.synchronized { MemoryBus.shared.pcodeCard.statusText }
        return "P-Code card: " + status + (PCodeCard.hasROMs ? "" : "; ti99_pcode.zip not found") + MainActor.assumeIsolated {
            let model = AppModel.shared.pcodeViewModel
            model.refresh()
            guard let line = model.currentInstruction else { return "" }
            return "\n\(model.memoryName): \(model.procedure)\n\(line.address)  \(line.bytes)  \(line.text)\(model.isAtFetch ? "  (at fetch)" : "")"
                + "\nR8 >\(model.registers[8].hex())  R9 >\(model.registers[9].hex())  SP (R10) >\(model.registers[10].hex())  stack "
                + model.stack.prefix(8).map { ">" + $0.hex() }.joined(separator: " ")
        }
    }

    static let pcode = MCPTools(
        name: "pcode",
        description: """
            The TI P-Code card (Settings > Emulator), the UCSD p-System at CRU >1F00. action state (default): whether \
            it's on, selected, its ROM bank, its own GROM address, and the p-code instruction in progress with its segment, \
            procedure, stack pointer and top of stack. step (paused) runs to the next p-code instruction; step_over, at the fetch of a call, runs until it returns, else it is a step. set with enabled true or false switches it and \
            resets the console without asking; on, the p-System starts in place of the TI title screen. It needs \
            ti99_pcode.zip in the ROMs folder, 32K and a disk controller.
            """,
        inputSchema: [
            "type": "object",
            "properties": [
                "action": ["type": "string", "enum": ["state", "step", "step_over", "set"]],
                "enabled": ["type": "boolean", "description": "set: on (true) or off (false)"],
            ],
        ],
        run: { arguments, reply in
            switch arguments["action"] as? String ?? "state" {
            case "set":
                guard let enable = arguments["enabled"] as? Bool else {
                    reply(text("set needs enabled"), true)
                    return
                }
                guard !enable || PCodeCard.hasROMs else {
                    reply(text("ti99_pcode.zip isn't in the ROMs folder"), true)
                    return
                }
                if enable, let conflict = SettingsModel.cruConflict(pcodeCard: true) {
                    reply(text(conflict), true)
                    return
                }
                SettingsModel.setPCodeCardEnabled(enable)
                reply(text(enable ? "On" : "Off"), false)
            case "step", "step_over":
                guard !TMS9900CPU.shared.isRunning, MemoryBus.shared.pcodeCard.isEnabled else {
                    reply(text("The card must be on and the CPU paused"), true)
                    return
                }
                let isOver = arguments["action"] as? String == "step_over"
                MainActor.assumeIsolated {
                    let model = AppModel.shared.pcodeViewModel
                    if (isOver) { model.stepOver() } else { model.step() }
                }
                let deadline = Date().addingTimeInterval(5)
                func finish() {
                    if TMS9900CPU.shared.isRunning, Date() < deadline {
                        DispatchQueue.main.asyncAfter(deadline: .now() + 0.01) { finish() }
                        return
                    }
                    // Still running: no fetch came (a read from disk, or a prompt that doesn't poll)
                    reply(text((TMS9900CPU.shared.isRunning ? "Still running, no fetch in 5 s\n" : "") + pcodeStateText()), false)
                }
                finish()
            case "state":
                reply(text(pcodeStateText()), false)
            default:
                reply(text("action must be state or set"), true)
            }
        })

    /// `body` with a reader of the Geneve's memory, under the CPU's lock; why not, without MDOS.
    private static func withMDOS(_ body: (MDOSReader, GeneveBoard) -> String) -> (String, Bool) {
        TMS9900CPU.shared.synchronized {
            guard let board = MemoryBus.shared.geneve else { return ("The console isn't a Geneve", true) }
            guard let reader = TMS9900CPU.shared.mdosReader else { return ("MDOS isn't running", true) }
            return (body(reader, board), false)
        }
    }

    private static func mdosStateText() -> (String, Bool) {
        withMDOS { reader, _ in
            let counts = reader.pageCounts
            var lines = ["MDOS \(reader.version ?? "(unknown version)"), \(reader.tasks.count) tasks, \(counts.free) of \(counts.total) pages free, \(counts.fastFree) fast"]
            let cpu = TMS9900CPU.shared
            if (!cpu.isRunning && cpu.isAtMDOSCall) {
                let (call, _, name, pc) = cpu.mdosCallAtEntry
                lines.append("At call \(call.name) from \(name) >\(pc.hex())  \(call.arguments)")
            }
            lines.append("Log: \(MDOSLog.shared.isRecording ? "recording" : "stopped"), \(MDOSLog.shared.snapshot().total) calls")
            return lines.joined(separator: "\n")
        }
    }

    static let mdos = MCPTools(
        name: "mdos",
        description: """
            The Geneve's operating system, MDOS, as the MDOS Explorer shows it. action state (default): version, free pages, \
            and the system call the CPU is paused at. tasks: each task's header page, state, slices, saved WP/PC/ST, memory map, \
            drive, strings and handles. pages: who has each physical page. files: open files, drives, floppy drives, RAM disk, \
            spoolers. record starts logging system calls (hide_keyboard, default true, skips the keyboard library), stop, clear; \
            log returns the last entries (limit, default 100; task, a header page in hex, and library, a number, filter). step (paused) runs to \
            the next system call of any task; step_over, at a call, runs until it returns to its task, else it is a step. \
            Breakpoints on calls and task switches: breakpoints kinds 28 and 29.
            """,
        inputSchema: [
            "type": "object",
            "properties": [
                "action": ["type": "string", "enum": ["state", "tasks", "pages", "files", "record", "stop", "clear", "log", "step", "step_over"]],
                "hide_keyboard": ["type": "boolean", "description": "record: skip keyboard calls (default true)"],
                "limit": ["type": "integer", "description": "log: entries to return (default 100)"],
                "task": ["type": "string", "description": "log: only this task's, its header page in hex"],
                "library": ["type": "integer", "description": "log: only this library's calls, such as 8 for I/O"],
            ],
        ],
        run: { arguments, reply in
            func send(_ result: (String, Bool)) { reply(text(result.0), result.1) }
            switch arguments["action"] as? String ?? "state" {
            case "state":
                send(mdosStateText())
            case "tasks":
                send(withMDOS { reader, _ in
                    reader.tasks.map { task in
                        let environment = reader.environment(of: task.page)
                        var lines = ["\(task.isCurrent ? "* " : "  ")>\(UInt8(task.page).hex()) \(task.displayName): \(task.stateName) (>\(task.state.hex())), "
                                     + "slices \(task.slices), parent >\(UInt8(task.parent).hex()), WP >\(task.wp.hex()) PC >\(task.pc.hex()) ST >\(task.st.hex())"]
                        lines.append("    map " + task.map.map { $0.hex() }.joined(separator: " ") + "  handles " + environment.handles.map { $0.hex() }.joined(separator: " "))
                        lines.append("    drive \(environment.currentDrive), prompt \"\(environment.prompt?.text ?? "")\", path \"\(environment.path?.text ?? "")\", "
                                     + "command \"\(environment.commandLine?.text ?? "")\"")
                        lines += environment.aliases.map { "    \($0.letter): \($0.device.text)  \($0.directory?.text ?? "")" }
                        return lines.joined(separator: "\n")
                    }.joined(separator: "\n")
                })
            case "pages", "files":
                let isPages = arguments["action"] as? String == "pages"
                let checked = withMDOS { _, _ in "" }
                guard !checked.1 else { return send(checked) }
                reply(text(MainActor.assumeIsolated {
                    let model = AppModel.shared.mdosViewModel
                    let tab = model.selectedTab
                    model.selectedTab = isPages ? .memory : .files
                    defer { model.selectedTab = tab }
                    if (isPages) {
                        // Runs of pages with the same owner on one line
                        var lines: [String] = [model.pageCounts]
                        var start = 0
                        for page in 1...256 where page == 256 || model.pages[page].text != model.pages[start].text {
                            let first = UInt8(start).hex(), last = UInt8(page - 1).hex()
                            lines.append(">\(first)" + (start == page - 1 ? "" : "->\(last)") + " \(model.pages[start].text)")
                            start = page
                        }
                        return lines.joined(separator: "\n")
                    }
                    var lines = ["Open files: " + (model.openFiles.isEmpty ? "none" : "")]
                    lines += model.openFiles.map {
                        "  \($0.taskName) (>\(UInt8($0.task).hex())) \($0.name)  \($0.mode) \($0.format)  record \($0.record)  reads \($0.reads)  writes \($0.writes)  error >\($0.error.hex())"
                    }
                    lines.append("Drives: " + model.drives.map { "\($0.name) \($0.deviceName)" }.joined(separator: "; "))
                    lines.append("Hard disks and TIPI: " + model.hardDisks.map { "\($0.name) \($0.deviceName)" }.joined(separator: "; "))
                    lines.append("Floppies: " + model.floppies.map { "\($0.number) track >\($0.track.hex()) of \($0.tracks) step rate \($0.stepRate)" }.joined(separator: "; "))
                    lines.append("RAM disk: " + (model.ramDisk.map { "\($0.name) \($0.sectors) sectors, \($0.pages.count) pages" } ?? "none"))
                    lines.append("Spoolers: " + model.spoolers.map { "\($0.name) \($0.queued)/\($0.size)" }.joined(separator: "; "))
                    return lines.joined(separator: "\n")
                }), false)
            case "record":
                MDOSLog.shared.start(hideKeyboard: arguments["hide_keyboard"] as? Bool ?? true)
                reply(text("Recording"), false)
            case "stop":
                MDOSLog.shared.stop()
                reply(text("Stopped"), false)
            case "clear":
                MDOSLog.shared.clear()
                reply(text("Cleared"), false)
            case "log":
                let (entries, total) = MDOSLog.shared.snapshot()
                let task = hexArgument(arguments["task"]), library = arguments["library"] as? Int
                let lines = entries.filter { (task ?? $0.task) == $0.task && (library ?? Int($0.call.library)) == Int($0.call.library) }
                    .suffix(max(1, arguments["limit"] as? Int ?? 100)).map {
                        "#\($0.sequence) \($0.taskName) (>\(UInt8($0.task).hex())) >\($0.pc.hex()) \($0.call.name)  \($0.call.arguments)  -> \($0.result ?? "...")"
                    }
                reply(text((["\(total) calls recorded"] + lines).joined(separator: "\n")), false)
            case "step", "step_over":
                let checked = withMDOS { _, _ in "" }
                guard !checked.1 else { return send(checked) }
                guard !TMS9900CPU.shared.isRunning else { return reply(text("Pause first"), true) }
                if (arguments["action"] as? String == "step_over") { TMS9900CPU.shared.stepOverMDOSCall() } else { TMS9900CPU.shared.stepMDOSCall() }
                let deadline = Date().addingTimeInterval(5)
                func finish() {
                    if TMS9900CPU.shared.isRunning, Date() < deadline {
                        DispatchQueue.main.asyncAfter(deadline: .now() + 0.01) { finish() }
                        return
                    }
                    let (state, isError) = mdosStateText()
                    let cpu = TMS9900CPU.shared
                    reply(text((cpu.isRunning ? "Still running after 5 s\n" : "PC >\(cpu.pc.hex()) WP >\(cpu.wp.hex())\n") + state), isError)
                }
                finish()
            default:
                reply(text("Unknown action"), true)
            }
        })

    static let ramDisk = MCPTools(
        name: "ramdisk",
        description: """
            The memory expansion and the RAM disk cards (Settings > Memory). action state (default): the memory \
            expansion (none, 32k, a SuperAMS, the Myarc or CorComp card with its CRU base and page) and the Horizon 4000B \
            (fitted or not, CRU base, size, bank and page, ROS on, RAMBO). set changes any of: memory (none, 32k, \
            sams1, sams2, sams4, sams8, sams16, sams32, myarc128, myarc512, corcomp256, corcomp512), myarc_cru (>1000 or >1900), myarc_keep (keep its RAM in a file), \
            corcomp_cru (>1000 or >1400), corcomp_version (3.1 or 2.42), corcomp_keep, horizon (true/false), horizon_cru, \
            chip_size (128 or 512, K per chip), chip_count (0-32 in fours), ros_32k, card_32k, rambo, split (single, dual, phoenix), phoenix_cru (>1400 or >1600), \
            hide (its hide switch: on its own it works at once, without a reset); CRU bases as \
            ">1900". It refuses a CRU conflict, and resets the console without asking. clear erases the Horizon's RAM and ROS, \
            or with card myarc or corcomp that card's RAM (resets the console). save writes them to path (MAME's horizon nvram format: the RAM, then \
            the ROS), restore loads such a file and resets the console; both need -AutomationMenu YES, a relative \
            path is taken from the automation folder, and .nvram is added when there's no extension.
            """,
        inputSchema: [
            "type": "object",
            "properties": [
                "action": ["type": "string", "enum": ["state", "set", "clear", "save", "restore"]],
                "memory": ["type": "string", "enum": ["none", "32k", "sams1", "sams2", "sams4", "sams8", "sams16", "sams32", "myarc128", "myarc512", "corcomp256", "corcomp512"]],
                "myarc_cru": ["type": "string", "description": "set: the Myarc card's CRU base, >1000 or >1900"],
                "myarc_keep": ["type": "boolean", "description": "set: keep the Myarc card's RAM in a file (the later card powered by its own external supply)"],
                "corcomp_cru": ["type": "string", "description": "set: the CorComp card's CRU base, >1000 or >1400 (the second card, DSK6)"],
                "corcomp_version": ["type": "string", "enum": ["3.1", "2.42"], "description": "set: the CorComp DSR version to load"],
                "corcomp_keep": ["type": "boolean", "description": "set: keep the CorComp card's RAM in a file (its power pack)"],
                "card": ["type": "string", "enum": ["horizon", "myarc", "corcomp"], "description": "clear: which card's RAM (default horizon)"],
                "horizon": ["type": "boolean", "description": "set: fit (true) or remove (false) the Horizon"],
                "horizon_cru": ["type": "string", "description": "set: the Horizon's CRU base, >1000->1F00"],
                "chip_size": ["type": "integer", "description": "set: 128 or 512 (K per chip)"],
                "chip_count": ["type": "integer", "description": "set: 0-32 chips, in fours"],
                "ros_32k": ["type": "boolean", "description": "set: a 32K ROS instead of 8K"],
                "card_32k": ["type": "boolean", "description": "set: the Horizon's own 32K expansion (only with memory none)"],
                "rambo": ["type": "boolean", "description": "set: RAMBO mode (CRU bit 15 maps four pages at >6000)"],
                "split": ["type": "string", "enum": ["single", "dual", "phoenix"], "description": "set: the Horizon as one card, two RAMdisks (horizon_cru and phoenix_cru), or the Geneve's Phoenix mode (only phoenix_cru)"],
                "phoenix_cru": ["type": "string", "description": "set: the Phoenix half's CRU base, >1400 or >1600"],
                "hide": ["type": "boolean", "description": "set: the Horizon's hide switch"],
                "path": ["type": "string", "description": "save, restore: file path, absolute or relative to the automation folder"],
            ],
        ],
        run: { arguments, reply in
            let bus = MemoryBus.shared
            switch arguments["action"] as? String ?? "state" {
            case "set":
                if let hide = arguments["hide"] as? Bool, arguments.count == 2 {
                    UserDefaults.standard.set(hide, forKey: HorizonRAMDisk.hiddenKey)
                    TMS9900CPU.shared.synchronized { bus.hideHorizon(hide) }
                    reply(text(hide ? "Hidden" : "No longer hidden"), false)
                    return
                }
                var has32k = SettingsModel.getMemory32kEnabled(), sams = SettingsModel.getSAMSEnabled()
                var samsSize = SettingsModel.getSAMSSize(), myarcSize = SettingsModel.getMyarcMemSize()
                var myarcBase = SettingsModel.getMyarcMemCRUBase()
                var corcompSize = SettingsModel.getCorCompMemSize(), corcompBase = SettingsModel.getCorCompMemCRUBase()
                var config = HorizonRAMDisk.Configuration.saved
                if let memory = arguments["memory"] as? String {
                    has32k = (memory != "none")
                    sams = memory.hasPrefix("sams")
                    myarcSize = nil
                    corcompSize = nil
                    if sams, let size = Int(memory.dropFirst(4)), SAMSMemory.sizesInMB.contains(size) {
                        samsSize = size
                    } else if memory.hasPrefix("myarc"), let size = Int(memory.dropFirst(5)), MyarcMemory.sizesInKB.contains(size) {
                        myarcSize = size
                    } else if memory.hasPrefix("corcomp"), let size = Int(memory.dropFirst(7)), CorCompMemory.sizesInKB.contains(size) {
                        corcompSize = size
                    } else if (memory != "none" && memory != "32k") {
                        reply(text("memory must be none, 32k, sams1, sams2, sams4, sams8, sams16, sams32, myarc128, myarc512, corcomp256 or corcomp512"), true)
                        return
                    }
                }
                if let value = arguments["myarc_cru"] {
                    guard let base = cruBase(value), MyarcMemory.cruChoices.contains(base) else {
                        reply(text("myarc_cru must be >1000 or >1900"), true)
                        return
                    }
                    myarcBase = base
                }
                if let value = arguments["corcomp_cru"] {
                    guard let base = cruBase(value), CorCompMemory.cruChoices.contains(base) else {
                        reply(text("corcomp_cru must be >1000 or >1400"), true)
                        return
                    }
                    corcompBase = base
                }
                if let version = arguments["corcomp_version"] as? String,
                   !CorCompMemory.versions.contains(where: { $0.name == version }) {
                    reply(text("corcomp_version must be 3.1 or 2.42"), true)
                    return
                }
                if let value = arguments["horizon_cru"] {
                    guard let base = cruBase(value), SettingsModel.tipiCRUChoices.contains(base) else {
                        reply(text("horizon_cru must be >1000->1F00"), true)
                        return
                    }
                    config.cruBase = base
                }
                if let enable = arguments["horizon"] as? Bool { config.isEnabled = enable }
                if let size = arguments["chip_size"] as? Int {
                    guard HorizonRAMDisk.chipSizesInKB.contains(size) else { reply(text("chip_size must be 128 or 512"), true); return }
                    config.chipSizeInKB = size
                }
                if let count = arguments["chip_count"] as? Int {
                    guard HorizonRAMDisk.chipCounts.contains(count) else { reply(text("chip_count must be 0-32, in fours"), true); return }
                    config.chipCount = count
                }
                if let value = arguments["ros_32k"] as? Bool { config.dsr32K = value }
                if let value = arguments["card_32k"] as? Bool { config.opt32K = value }
                if let value = arguments["rambo"] as? Bool { config.rambo = value }
                if let value = arguments["split"] as? String {
                    guard let split = HorizonRAMDisk.Split(rawValue: value) else { reply(text("split must be single, dual or phoenix"), true); return }
                    config.split = split
                }
                if let value = arguments["phoenix_cru"] {
                    guard let base = cruBase(value), HorizonRAMDisk.phoenixCRUChoices.contains(base) else {
                        reply(text("phoenix_cru must be >1400 or >1600"), true)
                        return
                    }
                    config.phoenixCRUBase = base
                }
                if let value = arguments["hide"] as? Bool { config.isHidden = value }
                if (config.opt32K && has32k) {
                    reply(text("card_32k needs memory none: two 32K expansions would both answer"), true)
                    return
                }
                if myarcSize != nil && arguments["myarc_cru"] == nil { myarcBase = SettingsModel.freeMyarcCRU(preferred: myarcBase) }
                if corcompSize != nil && arguments["corcomp_cru"] == nil { corcompBase = SettingsModel.freeCorCompCRU(preferred: corcompBase) }
                if let conflict = SettingsModel.cruConflict(samsEnabled: sams, myarcCRU: myarcSize != nil ? myarcBase : nil,
                                                            corcompCRU: corcompSize != nil ? corcompBase : nil,
                                                            horizon: config) {
                    reply(text(conflict), true)
                    return
                }
                let defaults = UserDefaults.standard
                defaults.set(has32k, forKey: SettingsModel.memory32kEnabled)
                defaults.set(sams, forKey: SettingsModel.samsEnabled)
                defaults.set(samsSize, forKey: SettingsModel.samsSize)
                SettingsModel.setMyarcMemSize(myarcSize)
                SettingsModel.setMyarcMemCRUBase(myarcBase)
                if let keep = arguments["myarc_keep"] as? Bool { defaults.set(keep, forKey: SettingsModel.myarcMemKeepRAM) }
                defaults.set(corcompSize ?? 0, forKey: SettingsModel.corcompMemSize)
                defaults.set(Int(corcompBase), forKey: SettingsModel.corcompMemCRUBase)
                if let version = arguments["corcomp_version"] as? String { defaults.set(version, forKey: SettingsModel.corcompMemVersion) }
                if let keep = arguments["corcomp_keep"] as? Bool { defaults.set(keep, forKey: SettingsModel.corcompMemKeepRAM) }
                config.save()
                TMS9900CPU.shared.resetSystem {
                    SettingsModel.setMemory32kEnabled(has32k)
                    SettingsModel.setSAMSSize(samsSize)
                    SettingsModel.setSAMSEnabled(sams)
                    bus.fitMemoryCards()
                }
                reply(text("Set; the console was reset"), false)
            case "clear":
                let card = arguments["card"] as? String ?? "horizon"
                TMS9900CPU.shared.resetSystem {
                    switch card {
                    case "myarc": bus.myarcMemory.clear()
                    case "corcomp": bus.corcompMemory.clear()
                    default: bus.horizon.clear()
                    }
                }
                reply(text("Cleared"), false)
            case "save", "restore":
                let saving = arguments["action"] as? String == "save"
                MainActor.assumeIsolated {
                    guard Automation.isEnabled else {
                        reply(text("Launch with -AutomationMenu YES as well: it provides the folder the sandbox can use"), true)
                        return
                    }
                    guard let url = stateURL(arguments, defaultExtension: "nvram") else {
                        reply(text("\(saving ? "save" : "restore") needs path"), true)
                        return
                    }
                    do {
                        if saving {
                            try TMS9900CPU.shared.synchronized { bus.horizon.nvramData }.write(to: url, options: .atomic)
                        } else {
                            let data = try Data(contentsOf: url)
                            guard data.count >= bus.horizon.dsrSize else {
                                reply(text("\(url.path) is shorter than the ROS (\(bus.horizon.dsrSize) bytes)"), true)
                                return
                            }
                            TMS9900CPU.shared.resetSystem { bus.horizon.load(data) }
                        }
                        reply(text("\(saving ? "Saved" : "Restored") \(url.path)"), false)
                    } catch {
                        reply(text("Unable to \(saving ? "save" : "restore") \(url.path): \(error.localizedDescription)"), true)
                    }
                }
            case "state":
                let status: String = TMS9900CPU.shared.synchronized {
                    var lines: [String] = []
                    if (bus.sams.isEnabled) {
                        lines.append("Memory expansion: \(bus.sams.sizeInMB) MB SuperAMS")
                    } else if (bus.myarcMemory.isEnabled) {
                        let m = bus.myarcMemory
                        lines.append("Memory expansion: Myarc \(m.sizeInKB)K at CRU >\(String(format: "%04X", m.cruAddress * 2)), bank \(m.currentBank)"
                                     + (m.keepsRAM ? ", RAM kept in a file" : "") + (m.hasROM ? "" : " (no DSR ROM)"))
                    } else if (bus.corcompMemory.isEnabled) {
                        let m = bus.corcompMemory
                        lines.append("Memory expansion: CorComp \(m.sizeInKB)K at CRU >\(String(format: "%04X", m.cruAddress * 2)), page "
                                     + (m.currentPage.map { String($0) } ?? (m.ramOn ? "none (empty row)" : "none (RAM off)")) + ", ROM bank \(m.romBank + 1)"
                                     + (m.keepsRAM ? ", RAM kept in a file" : "") + (m.version.map { ", DSR v\($0)" } ?? " (no DSR ROM)"))
                    } else {
                        lines.append("Memory expansion: " + (bus.horizon.isEnabled && bus.horizon.has32K ? "the Horizon's 32K"
                                                              : (bus.has32kExpansion ? "32k" : "none")))
                    }
                    lines.append(bus.horizon.isEnabled ? "Horizon 4000B: \(bus.horizon.statusText)" : "Horizon: not fitted")
                    return lines.joined(separator: "\n")
                }
                reply(text(status), false)
            default:
                reply(text("action must be state, set, clear, save or restore"), true)
            }
        })

    static let strangeCart = MCPTools(
        name: "strangecart",
        description: """
            The StrangeCart cartridge (Cartridges > Insert StrangeCart, or Settings > Cartridges). action state (default): whether it's \
            inserted, its images (firmware ones first, then the flash image's) and the selected one, the ROM bank, \
            the SCD1 folder. insert puts it in the cartridge port without asking (resets the console). select \
            picks image index, as CALL CARTS(n) does (resets the console).
            """,
        inputSchema: [
            "type": "object",
            "properties": [
                "action": ["type": "string", "enum": ["state", "insert", "select"]],
                "index": ["type": "integer", "description": "select: the image number"],
            ],
        ],
        run: { arguments, reply in
            switch arguments["action"] as? String ?? "state" {
            case "insert":
                let error = MainActor.assumeIsolated { CartridgeModel.shared.insertStrangeCart(confirm: false) }
                reply(text(error ?? "Inserted"), error != nil)
            case "select":
                let index = arguments["index"] as? Int ?? -1
                let ok = MainActor.assumeIsolated { () -> Bool in
                    guard let board = CartridgeModel.shared.strangeCartBoard, board.images.indices.contains(index) else { return false }
                    CartridgeModel.shared.selectStrangeCartImage(index)
                    return true
                }
                reply(text(ok ? "Selected \(index)" : "No StrangeCart inserted, or no image \(index)"), !ok)
            case "state":
                guard let board = MainActor.assumeIsolated({ CartridgeModel.shared.strangeCartBoard }) else {
                    reply(text("Not inserted"), false)
                    return
                }
                let lines = TMS9900CPU.shared.synchronized { () -> [String] in
                    board.images.enumerated().map { index, image in
                        "\(index == board.selected ? "*" : " ")\(index) \(image.name): GROM \(image.grom.count), ROM \(image.rom.count)" +
                            (image.sysgrom.isEmpty ? "" : ", system GROM \(image.sysgrom.count)") +
                            ", flags >\(String(image.flags, radix: 16, uppercase: true))" +
                            (image.isBuiltIn ? " (firmware)" : "") + (image.armSize > 0 ? " (ARM code \(image.armSize), not run)" : "")
                    } + ["ROM bank \(board.currentRomBank)", "SCD1 \(board.scd1Folder?.path ?? "none")"]
                }
                reply(text(lines.joined(separator: "\n")), false)
            default:
                reply(text("action must be state, insert or select"), true)
            }
        })

    static let speech = MCPTools(
        name: "speech",
        description: """
            The speech synthesizer (TMS5200 and its speech ROM), as the Speech Explorer shows it. action state \
            (default): Talk Status, Buffer Low/Empty, mode, VSM address, the phrase of the last Speak (from the \
            ROM's word index), the FIFO, a pending command, and the frame being applied (E, P, K1-K10 indices). \
            record starts the log, stop, clear; log returns its last entries (limit, default 100): each command \
            written to >9400, Speak External bytes grouped, and each frame parsed. words lists the ROM's words \
            with their addresses (filter: substring). speak says a word (word, by name) or the phrase at address \
            (hex), with Load Address and Speak as the TI does; only while running and the chip is idle.
            """,
        inputSchema: [
            "type": "object",
            "properties": [
                "action": ["type": "string", "enum": ["state", "record", "stop", "clear", "log", "words", "speak"]],
                "limit": ["type": "integer", "description": "log: entries to return (default 100)"],
                "filter": ["type": "string", "description": "words: only words containing this"],
                "word": ["type": "string", "description": "speak: a word from the ROM (any case)"],
                "address": ["type": "string", "description": "speak: hex VSM address instead of a word"],
            ],
        ],
        run: { arguments, reply in
            let speech = TMS5220Speech.shared
            let log = SpeechLog.shared
            switch arguments["action"] as? String ?? "state" {
            case "record":
                log.start()
                reply(text("Recording"), false)
            case "stop":
                log.stop()
                reply(text("Stopped, \(log.total) recorded"), false)
            case "clear":
                log.clear()
                reply(text("Cleared"), false)
            case "log":
                let limit = max(1, arguments["limit"] as? Int ?? 100)
                let (entries, total) = log.snapshot()
                let lines = entries.suffix(limit).map {
                    "#\($0.sequence) \(String(format: "%.1f", $0.time)) ms " +
                    ($0.pc.map { "PC >\($0.hex()) " } ?? ($0.isExplorer ? "explorer " : "")) + $0.text
                }
                reply(text(([ "\(total) recorded, \(entries.count) kept\(log.isRecording ? ", recording" : "")" ] + lines).joined(separator: "\n")), false)
            case "words":
                let filter = (arguments["filter"] as? String ?? "").trimmingCharacters(in: .whitespaces)
                let words = speech.vocabulary.filter { filter.isEmpty || $0.word.localizedCaseInsensitiveContains(filter) }
                reply(text((["\(words.count) of \(speech.vocabulary.count) words"] + words.map {
                    String(format: ">%04X %3d ", $0.address, $0.length) + $0.word
                }).joined(separator: "\n")), false)
            case "speak":
                var target: (address: Int, name: String)? = nil
                if let word = arguments["word"] as? String {
                    target = speech.vocabulary.first { $0.word.caseInsensitiveCompare(word) == .orderedSame }.map { ($0.address, $0.word) }
                    if target == nil {
                        reply(text("\(word) isn't in the speech ROM's word list (see action words)"), true)
                        return
                    }
                } else if let address = hexArgument(arguments["address"]) {
                    target = (address & 0x7fff, speech.words(at: address & 0x7fff) ?? "phrase")
                }
                guard let target else {
                    reply(text("speak needs word or address"), true)
                    return
                }
                let message = MainActor.assumeIsolated { SpeechViewModel.speak(address: target.address, name: target.name) }
                reply(text(message), !message.hasPrefix("Speaking"))
            case "state":
                reply(text(MainActor.assumeIsolated { speechStateText() }), false)
            default:
                reply(text("action must be state, record, stop, clear, log, words or speak"), true)
            }
        })

    @MainActor static func speechStateText() -> String {
        let speech = TMS5220Speech.shared
        let s = speech.snapshot()
        guard s.isROMLoaded && s.isEnabled else {
            return "No speech synthesizer" + (s.isEnabled ? "" : ": disabled in Settings") + (s.isROMLoaded ? "" : ": no ti99_speech ROM")
        }
        let mode = s.speakExternal ? "Speak External" : s.talkStatus ? "Speak" : "Idle"
        let phrase = s.speakStartAddress.map { String(format: ">%04X", $0) + (speech.words(at: $0).map { " (\($0))" } ?? "") } ?? "none"
        let labels = ["E", "P"] + (1...10).map { "K\($0)" }
        return [
            "Talk Status \(s.talkStatus ? 1 : 0), Buffer Low \(s.bufferLow ? 1 : 0), Buffer Empty \(s.bufferEmpty ? 1 : 0); \(mode)\(AppModel.shared.speechViewModel.isMuted ? ", muted" : "")",
            String(format: "VSM address >%04X; last Speak at ", s.vsmAddress) + phrase,
            "FIFO \(s.fifo.count)/16: " + s.fifo.map { String(format: "%02X", $0) }.joined(separator: " "),
            "Pending command: " + (s.pendingCommand.map { TMS5220Speech.commandNames[Int(($0 & 0x70) >> 4)] ?? "?" } ?? "none"),
            "Frame: " + (0..<12).map { "\(labels[$0]) \(s.frameIndices[$0])" }.joined(separator: " "),
            String(format: "Scope peak %.2f (last 0.5 s while running)",
                   Double(speech.scopeSnapshot().map { abs(Int($0)) }.max() ?? 0) / 32768),
        ].joined(separator: "\n")
    }

    static let removeCartridge = MCPTools(
        name: "remove_cartridge",
        description: "Removes the inserted cartridge (resets the console), as Cartridges > Remove Cartridge does, without asking.",
        inputSchema: ["type": "object", "properties": [:] as [String: Any]],
        run: { _, reply in
            let name = MainActor.assumeIsolated {
                let name = CartridgeModel.shared.loadedModuleName
                CartridgeModel.shared.removeCartridge()
                return name
            }
            reply(text(name.map { "Removed \($0)" } ?? "No cartridge was inserted"), false)
        })

    static func pcText() -> String {
        String(format: "PC >%04X", TMS9900CPU.shared.synchronized { TMS9900CPU.shared.instrPC })
    }

    static let pause = MCPTools(
        name: "pause",
        description: "Pauses the CPU (and the VDP and sound) and replies once it has stopped, with the PC of the next instruction.",
        inputSchema: ["type": "object", "properties": [:] as [String: Any]],
        run: { _, reply in
            MainActor.assumeIsolated { AppModel.shared.cpuViewModel.pause() }
            // isRunning clears on the main queue once the run thread exits
            func whenStopped(_ tries: Int) {
                guard TMS9900CPU.shared.isRunning, tries > 0 else {
                    reply(text(TMS9900CPU.shared.isRunning ? "Still stopping" : "Paused at \(pcText())"), TMS9900CPU.shared.isRunning)
                    return
                }
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.01) { whenStopped(tries - 1) }
            }
            whenStopped(200)
        })

    static let resume = MCPTools(
        name: "resume",
        description: "Resumes the CPU.",
        inputSchema: ["type": "object", "properties": [:] as [String: Any]],
        run: { _, reply in
            MainActor.assumeIsolated { AppModel.shared.cpuViewModel.resume() }
            reply(text("Running"), false)
        })

    static let step = MCPTools(
        name: "step",
        description: "While paused, executes count instructions (default 1, up to 1000), each as a Step (one frame rendered per instruction), refreshing the UI once at the end. Replies with the next PC.",
        inputSchema: [
            "type": "object",
            "properties": ["count": ["type": "integer", "description": "Instructions, 1-1000 (default 1)"]],
        ],
        run: { arguments, reply in
            let count = arguments["count"] as? Int ?? 1
            guard (1...1000).contains(count) else {
                reply(text("count must be 1-1000"), true)
                return
            }
            guard !TMS9900CPU.shared.isRunning else {
                reply(text("Pause first"), true)
                return
            }
            TMS9900CPU.shared.step(count: count)
            reply(text(pcText()), false)
        })

    static let stepBack = MCPTools(
        name: "step_back",
        description: """
            Undoes instructions while paused. First turn recording on with enabled (it takes 48 MB, and starts empty), \
            then run; the last million instructions or so are kept until a reset, a state or a program is loaded. count (default 1) \
            undoes that many, stopping early after an instruction that used the sound chip, speech or the cassette port \
            (the CPU's side is undone, the chip keeps what it was sent), and before one that used an expansion card, \
            a cartridge with more than banks and RAM, GRAM or the F18A registers. Memory, VRAM, the VDP and GROM \
            addresses, the 9901, SuperAMS and cartridge banks are put back; the timer's count and the screen's timing aren't. \
            Replies with how many were undone, the next PC and why it stopped. With neither argument: whether it's on, and how many are kept.
            """,
        inputSchema: [
            "type": "object",
            "properties": [
                "enabled": ["type": "boolean"],
                "count": ["type": "integer", "description": "Instructions to undo, 1-1000000"],
            ],
        ],
        run: { arguments, reply in
            let cpu = TMS9900CPU.shared
            if let isOn = arguments["enabled"] as? Bool {
                cpu.lock.withLock { UndoLog.shared.set(isOn: isOn) }
                MainActor.assumeIsolated { AppModel.shared.refreshAllModels(force: true) }
            }
            guard let count = arguments["count"] as? Int else {
                let (isOn, kept) = cpu.lock.withLock { (UndoLog.shared.isOn, UndoLog.shared.count) }
                reply(text(isOn ? "On, \(kept) instructions kept" : "Off"), false)
                return
            }
            guard (1...1_000_000).contains(count), !cpu.isRunning else {
                reply(text(cpu.isRunning ? "Pause first" : "count must be 1-1000000"), true)
                return
            }
            let result = cpu.stepBack(count: count)
            reply(text("Undid \(result.undone)\n\(pcText())" + (result.note.map { "\n\($0)" } ?? "")), result.undone == 0)
        })

    static let debugLog = MCPTools(
        name: "debug_log",
        description: """
            Classic99's debug opcodes (Settings > Emulator): >0110 normal speed, >0111 and >0112 maximum, \
            >0113 breakpoint, >0114 quit TiMac, >012r printf of register r (then JMP $+4 and the address of a \
            zero-terminated format with %d, %u, %x, %X or %c). Returns what programs printed, after \
            turning the opcodes on or off with enabled; clear empties it.
            """,
        inputSchema: [
            "type": "object",
            "properties": ["enabled": ["type": "boolean"], "clear": ["type": "boolean"]],
        ],
        run: { arguments, reply in
            let opcodes = DebugOpcodes.shared
            if let on = arguments["enabled"] as? Bool {
                UserDefaults.standard.set(on, forKey: DebugOpcodes.enabledKey)
                opcodes.isOn = on
            }
            if (arguments["clear"] as? Bool == true) { opcodes.clear() }
            reply(text((["Debug opcodes \(opcodes.isOn ? "on" : "off")"] + opcodes.log).joined(separator: "\n")), false)
        })

    static let cycles = MCPTools(
        name: "cycles",
        description: """
            Counts CPU cycles from one address until another is reached, as the CPU Explorer's Count \
            Cycles does: the start instruction counts, the end one doesn't, and the same address for \
            both times a loop. Interrupts on the way count, so the minimum is the time without one. \
            action state (default): last, minimum, maximum, average and count. start (from, to) clears \
            the results and counts from then on, clear, stop.
            """,
        inputSchema: [
            "type": "object",
            "properties": [
                "action": ["type": "string", "enum": ["state", "start", "clear", "stop"]],
                "from": ["type": "string", "description": "start: hex address, or a label of the program loaded"],
                "to": ["type": "string", "description": "start: hex address, or a label of the program loaded"],
            ],
        ],
        run: { arguments, reply in
            let cpu = TMS9900CPU.shared, counter = CycleCounter.shared
            switch arguments["action"] as? String ?? "state" {
            case "start":
                guard let from = labelArgument(arguments["from"], .pc), let to = labelArgument(arguments["to"], .pc),
                      from <= 0xffff, to <= 0xffff else {
                    reply(text("from and to must be hex addresses or labels"), true)
                    return
                }
                cpu.lock.withLock { counter.set(isOn: true, start: UInt16(from), end: UInt16(to)) }
            case "clear": cpu.lock.withLock { counter.clear() }
            case "stop": cpu.lock.withLock { counter.set(isOn: false, start: counter.start, end: counter.end) }
            default: break
            }
            reply(text(cpu.lock.withLock { counter.statusText }), false)
        })

    static let loadInterrupt = MCPTools(
        name: "load_interrupt",
        description: """
            Pulls the console's LOAD line: BLWP through >FFFC at the next instruction boundary (at once \
            while paused). With single_step_board, turns the single-step debugger board (Settings > \
            Emulator) on or off instead: while on, an SBO to CRU >13C0 (E/A DEBUG's S command) \
            makes the next RTWP run one instruction, then pulls LOAD again.
            """,
        inputSchema: [
            "type": "object",
            "properties": ["single_step_board": ["type": "boolean", "description": "Turn the single-step debugger board on or off instead of pulling LOAD"]],
        ],
        run: { arguments, reply in
            MainActor.assumeIsolated {
                if let on = arguments["single_step_board"] as? Bool {
                    // The setting's @AppStorage sees the change; the CPU is set here in case Settings isn't open
                    UserDefaults.standard.set(on, forKey: TMS9900CPU.singleStepBoardKey)
                    TMS9900CPU.shared.singleStepBoard = on
                } else {
                    AppModel.shared.cpuViewModel.loadInterrupt()
                }
            }
            reply(text("Single-step debugger board \(TMS9900CPU.shared.singleStepBoard)  " + pcText()), false)
        })

    static let screenshot = MCPTools(
        name: "screenshot",
        description: "The latest finished frame as a PNG, at the VDP's own resolution (for bitmap screens, sprites and colors read_screen can't show). region crops it to [x, y, width, height] in the frame's pixels.",
        inputSchema: [
            "type": "object",
            "properties": ["region": ["type": "array", "items": ["type": "integer"], "description": "[x, y, width, height] to crop to, in frame pixels"]],
        ],
        run: { arguments, reply in
            guard var image = VDP.current.latestFrame(ifNewerThan: -1)?.image else {
                reply(text("No frame (the screen is blanked)"), true)
                return
            }
            if let region = arguments["region"] as? [Int] {
                guard region.count == 4, let cropped = image.cropping(to: CGRect(x: region[0], y: region[1], width: region[2], height: region[3])) else {
                    reply(text("region must be [x, y, width, height] inside the \(image.width)x\(image.height) frame"), true)
                    return
                }
                image = cropped
            }
            guard let png = NSBitmapImageRep(cgImage: image).representation(using: .png, properties: [:]) else {
                reply(text("No frame (the screen is blanked)"), true)
                return
            }
            reply(["type": "image", "data": png.base64EncodedString(), "mimeType": "image/png"], false)
        })

    static let quit = MCPTools(
        name: "quit",
        description: "Quits TiMac, as Quit in the menu does. Replies first; the server stops with the app.",
        inputSchema: ["type": "object", "properties": [:] as [String: Any]],
        run: { _, reply in
            reply(text("Quitting"), false)
            // After the reply has gone out
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.3) { NSApp.terminate(nil) }
        })

    // MARK: Phase 3: waiting, breakpoints, joysticks

    static let waitForText = MCPTools(
        name: "wait_for_text",
        description: """
            Waits until read_screen's text contains text (checked every 100 ms), then replies with \
            the screen. On timeout it replies with the screen as an error. Use after RUN instead \
            of guessing a {WAIT}. Text already on screen matches at once, so wait for output \
            that the program listing or the typed line doesn't contain.
            """,
        inputSchema: [
            "type": "object",
            "properties": [
                "text": ["type": "string", "description": "Text to wait for, as read_screen shows it (within one row)"],
                "timeout": ["type": "number", "description": "Seconds, up to 300 (default 10)"],
            ],
            "required": ["text"],
        ],
        run: { arguments, reply in
            guard let wanted = arguments["text"] as? String, !wanted.isEmpty else {
                reply(text("text is required"), true)
                return
            }
            let timeout = min(arguments["timeout"] as? Double ?? 10, 300)
            let deadline = Date(timeIntervalSinceNow: timeout)
            func check() {
                let screen = screenText()
                if screen.contains(wanted) {
                    reply(text(screen), false)
                } else if Date() >= deadline {
                    reply(text("Timed out after \(timeout) s waiting for \"\(wanted)\". Screen:\n\(screen)"), true)
                } else {
                    DispatchQueue.main.asyncAfter(deadline: .now() + 0.1, execute: check)
                }
            }
            check()
        })

    static let breakpoints = MCPTools(
        name: "breakpoints",
        description: """
            Lists or replaces the Breakpoints window's breakpoints and "Break on" checks, as the \
            JSON its Export writes, plus hit counts and the last hit. A hit pauses the CPU. With set, \
            replaces them all (no question asked); set {} clears them. A breakpoint is {"kind", \
            "address", "endAddress", "value", "mask", "bank", "isEnabled", "id"}: numbers are decimal \
            in JSON, but address and endAddress can be strings: ">A000", or for the CPU's kinds a label of the program loaded, "LOOP" or \
            "LOOP+4", and for GROM and GPL kinds one of a GROM listing; only kind and address are needed (isEnabled defaults to true, address to 0). kind: 0 PC, 1 \
            memory read byte, 2 RAM write byte, 3 VRAM read, 4 VRAM write, 5 GROM read, 6 GRAM \
            write, 7 CRU read, 8 CRU write (address = R12 value), 9 VDP register write (address = \
            register), 10 memory read word, 11 RAM write word, 12 interrupt mask change, 13 GPL PC (address = GROM address of a \
            GPL instruction), 14 sound register write (address = register 0-7, value = its new value: \
            10-bit tone period, 4-bit attenuation, 3-bit noise control), 15 speech command (address = command: 1 Read \
            Byte, 3 Read and Branch, 4 Load Address, 5 Speak, 6 Speak External, 7 Reset; value = the VSM address for \
            Speak, the byte read for Read Byte, else the low nibble), 16 BASIC line, TI BASIC or Extended BASIC (address = line number, \
            decimal; stops as the line is about to run), 17 BASIC variable write ("variable": X, A$, \
            A for any element of array A, or B(1,2); stops at the start of the line after the write; \
            "condition": any (default, even the same value), eq, ne, lt, le, gt, ge with "number" (or "text" \
            for eq/ne on a string), or range with "low", "high", "lowInclusive", "highInclusive"), 18 p-code PC (address of a p-code instruction; bank = the memory it is in: 0 CPU RAM, 1 VDP \
            RAM, 2 P-Code GROM, 3 console GROM, none = any), 19 P-Code GROM read, 24 SID register write (the SID Master 99; address = register 0-31, value = the byte), 25 FORTi register write (any of its chips; address = register 0-7, value as kind 14), 26 V9938 palette write (address = entry 0-15, value = >RGB, 0-7 each), 27 V9938 command (address = R#46's high nibble: 0 STOP, 4 POINT, 5 PSET, 6 SRCH, 7 LINE, 8 LMMV, 9 LMMM, 10 LMCM, 11 LMMC, 12 HMMV, 13 HMMM, 14 YMMM, 15 HMMC), 28 MDOS call (address = library and opcode: >0701 is Memory: Get pages, >0700->07FF all of the library's), 29 MDOS task switch (address = the header page of the task switched to). VRAM addresses go to >2FFFF on a V9938, in peek's order. checks: \
            numbers, as listed with their labels in the reply.
            """,
        inputSchema: [
            "type": "object",
            "properties": [
                "set": ["type": "object", "description": "{\"breakpoints\": [...], \"checks\": [...]} to replace everything"],
            ],
        ],
        run: { arguments, reply in
            MainActor.assumeIsolated {
                let model = AppModel.shared.breakpointsViewModel
                if let set = arguments["set"] as? [String: Any] {
                    var set = set
                    var unknown: String?
                    set["breakpoints"] = (set["breakpoints"] as? [[String: Any]] ?? []).map { breakpoint in
                        var breakpoint = breakpoint.merging(["id": UUID().uuidString, "isEnabled": true, "address": 0]) { given, _ in given }
                        for key in ["address", "endAddress"] {
                            if let name = breakpoint[key] as? String {
                                let kind = (breakpoint["kind"] as? Int).flatMap(BreakpointKind.init(rawValue:))
                                let label = kind?.address(of: name, bank: breakpoint["bank"] as? Int)
                                let address = label.map { Int($0.address) } ?? hexArgument(name)
                                unknown = address == nil ? name : unknown
                                breakpoint[key] = address
                                if (key == "address" && breakpoint["bank"] == nil) {
                                    breakpoint["bank"] = label?.bank
                                }
                            }
                        }
                        return breakpoint
                    }
                    if let unknown = unknown {
                        reply(text("\(unknown) isn't a label or a hex address; nothing changed"), true)
                        return
                    }
                    do {
                        let data = try JSONSerialization.data(withJSONObject: set)
                        let settings = try JSONDecoder().decode(BreakpointSettings.self, from: data)
                        model.breakpoints = settings.breakpoints
                        model.checks = Set(settings.checks)
                    } catch {
                        reply(text("Unable to read set: \(error)"), true)
                        return
                    }
                }
                model.refresh()
                let encoder = JSONEncoder()
                encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
                let json = (try? encoder.encode(model.settings)).flatMap { String(data: $0, encoding: .utf8) } ?? "{}"
                let hits = model.breakpoints.map { breakpoint in
                    let target = switch breakpoint.kind {
                    case .basicLine:     "\(breakpoint.address)"
                    case .basicVariable: "\(breakpoint.variable ?? "?") \(breakpoint.basicConditionText)"
                    default:             String(format: ">%04X", breakpoint.address)
                        + (breakpoint.kind.location(breakpoint.address, bank: breakpoint.bank).map { " (\($0))" } ?? "")
                    }
                    return "\(breakpoint.kind.label) \(target): \(model.hits(.breakpoint(breakpoint.id)))"
                } + model.checks.sorted { $0.rawValue < $1.rawValue }.map { "Check \($0.rawValue) \($0.label): \(model.hits(.check($0)))" }
                let checkList = BreakpointCheck.allCases.map { "\($0.rawValue) \($0.label)" }.joined(separator: "\n")
                reply(text("""
                    \(json)
                    Hits:
                    \(hits.isEmpty ? "none set" : hits.joined(separator: "\n"))
                    Last hit: \(model.lastHit?.description ?? "none")
                    Checks available:
                    \(checkList)
                    """), false)
            }
        })

    static let joystick = MCPTools(
        name: "joystick",
        description: """
            Holds joystick directions and fire, as a game controller would, until changed: held \
            lists what stays down (Fire, Left, Right, Down, Up); everything else on that joystick \
            is released, so [] releases it.
            """,
        inputSchema: [
            "type": "object",
            "properties": [
                "number": ["type": "integer", "description": "Joystick 1 or 2 (default 1)"],
                "held": ["type": "array", "items": ["type": "string", "enum": GameControllerJoysticks.rowNames], "description": "What to hold"],
            ],
            "required": ["held"],
        ],
        run: { arguments, reply in
            let number = arguments["number"] as? Int ?? 1
            let held = (arguments["held"] as? [String] ?? []).map { $0.capitalized }
            let names = GameControllerJoysticks.rowNames
            guard (1...GameControllerJoysticks.joystickCount).contains(number),
                  held.allSatisfy(names.contains) else {
                reply(text("number must be 1 or 2, and held a list of \(names.joined(separator: ", "))"), true)
                return
            }
            for (row, name) in names.enumerated() {
                GameControllerJoysticks.shared.setHeld(joystick: number - 1, row: row, held.contains(name))
            }
            reply(text("Joystick \(number): \(held.isEmpty ? "released" : held.joined(separator: "+"))"), false)
        })

    static let mouse = MCPTools(
        name: "mouse",
        description: """
            Moves the mice that are plugged in (the Geneve's, the Mechatronics mouse, the TIPI's) and holds their \
            buttons until the next call, as captured Mac mouse input would. A Geneve program sees motion only while \
            it has the V9938 in mouse mode.
            """,
        inputSchema: [
            "type": "object",
            "properties": [
                "dx": ["type": "number", "description": "Points to the right (negative: left)"],
                "dy": ["type": "number", "description": "Points down (negative: up)"],
                "buttons": ["type": "array", "items": ["type": "string", "enum": ["Left", "Right", "Middle"]], "description": "What to hold; without it nothing is held"],
            ],
        ],
        run: { arguments, reply in
            let number = { (key: String) in (arguments[key] as? NSNumber)?.doubleValue ?? 0 }
            let held = arguments["buttons"] as? [String] ?? []
            MainActor.assumeIsolated {
                MouseCapture.shared.move(dx: number("dx"), dy: number("dy"))
                for (button, name) in ["Left", "Right", "Middle"].enumerated() {
                    MouseCapture.shared.setButton(button, pressed: held.contains(name))
                }
            }
            reply(text("Moved \(number("dx")), \(number("dy")); held: \(held.isEmpty ? "none" : held.joined(separator: "+"))"), false)
        })

    static func mbxStateText() -> String {
        guard MBX.hasROM else { return "MBX: its ROM isn't in the ROMs folder" }
        return TMS9900CPU.shared.synchronized {
            guard MBX.shared.isAttached, let board = MBX.shared.board else { return "MBX: not plugged in" }
            let speech = board.speech
            let volume = Int(Int8(bitPattern: board.peek(0x4661)))
            let peak = MBX.shared.speechPeak
            MBX.shared.speechPeak = 0
            let mode = speech.isSynthesizing ? "synthesizing" : "listening"
            return """
                MBX: plugged in, self-test errors >\(String(format: "%02X", board.selfTestErrors)), 6809 PC >\(String(format: "%04X", board.cpu.r.pc))
                SP1000: \(mode) at \(Int(speech.sampleRate)) Hz, speech volume \(volume), loudest output since the last state \(peak) of 128, microphone energy \(speech.s.energyLevel)
                Microphone: \(UserDefaults.standard.bool(forKey: MBX.microphoneKey) ? "on" : "off")
                """
        }
    }

    static func mbxRegistersText() -> String {
        TMS9900CPU.shared.synchronized {
            guard let board = MBX.shared.board else { return "MBX: not plugged in" }
            let r = board.cpu.r
            return "A >\(r.a.hex()) B >\(r.b.hex()) DP >\(r.dp.hex()) CC >\(r.cc.hex()) X >\(r.x.hex()) Y >\(r.y.hex()) U >\(r.u.hex()) S >\(r.s.hex()) PC >\(r.pc.hex())"
                + (r.isWaiting || r.isSyncing ? " (waiting for an interrupt)" : "")
                + "\nNext: >" + M6809InstructionDisplay(M6809Disassembler.line(at: r.pc, read: board.peek)).text
        }
    }

    /// Steps one at a time: a step may have to run the TI, which stops a little later.
    private static func mbxStep(over: Bool, count: Int, trace: [UInt16], _ reply: @escaping ([String: Any], Bool) -> Void) {
        TMS9900CPU.shared.stepMBX(over: over)
        func wait(_ tries: Int) {
            guard TMS9900CPU.shared.isRunning else {
                let trace = trace + [TMS9900CPU.shared.synchronized { MBX.shared.board?.cpu.r.pc ?? 0 }]
                if (count > 1) {
                    mbxStep(over: over, count: count - 1, trace: trace, reply)
                } else {
                    reply(text("PCs: " + trace.map { ">" + $0.hex() }.joined(separator: " ") + "\n" + mbxRegistersText()), false)
                }
                return
            }
            guard tries > 0 else {
                reply(text("Still running: the MBX hasn't got there in 5 seconds. Pause to stop"), true)
                return
            }
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.005) { wait(tries - 1) }
        }
        wait(1000)
    }

    @MainActor
    private static func setMBXRegister(_ name: String, _ value: Int) -> Bool {
        let bytes: [String: WritableKeyPath<M6809CPU.State, UInt8>] = ["A": \.a, "B": \.b, "DP": \.dp, "CC": \.cc]
        let words: [String: WritableKeyPath<M6809CPU.State, UInt16>] = ["X": \.x, "Y": \.y, "U": \.u, "S": \.s, "PC": \.pc]
        if let path = bytes[name], let value = UInt8(exactly: value) {
            AppModel.shared.mbxViewModel.set(path, to: value)
        } else if let path = words[name], let value = UInt16(exactly: value) {
            AppModel.shared.mbxViewModel.set(path, to: value)
        } else {
            return false
        }
        return true
    }

    static let mbx = MCPTools(
        name: "mbx",
        description: """
            The Milton Bradley MBX on the joystick port (Settings > Joysticks). action state (default): whether it's plugged \
            in, its self-test result, and what its speech chip is doing. set with enabled plugs it in or takes it out. press \
            clicks a keypad key, or holds it for seconds (it stays down until the game's next keypad report, up to about a second): key is a top row name (\(MBX.topRow.joined(separator: ", "))) or its code, row * 8 + \
            column from the top left (0-63). stick sets joystick number's knob (0 to 1) and buttons (held: trigger, 1, 2, 3); \
            the joystick tool moves the stick itself. say speaks text into its microphone. power_cycle turns it off and on. \
            peek reads its 6809's RAM (>3800->47FF) or ROM (>E000->FFFF): address (hex) and length (default 64). \
            registers shows the 6809's registers and next instruction; disassemble lists count instructions (default 16) from \
            address (default the PC). While paused: step and step_over run count 6809 instructions (the TI runs along), poke \
            writes bytes (hex) to RAM at address, and set_register sets register (A, B, DP, CC, X, Y, U, S, PC) to value (hex). \
            record (enabled) starts or stops the log of commands from the TI and answers to it; log returns the last count \
            entries (default 50; joystick reports only with joysticks true).
            """,
        inputSchema: [
            "type": "object",
            "properties": [
                "action": ["type": "string", "enum": ["state", "set", "press", "stick", "say", "power_cycle", "peek", "registers", "disassemble", "step", "step_over", "poke", "set_register", "record", "log"]],
                "enabled": ["type": "boolean", "description": "set: in (true) or out (false); record: start (true, default) or stop"],
                "microphone": ["type": "boolean", "description": "set: use the Mac's microphone as the headset. Turn it off before say: live sound pushes out the spoken words"],
                "key": ["type": "string", "description": "press: a key's name or code"],
                "number": ["type": "integer", "description": "stick: 1 (left, default) or 2 (right)"],
                "seconds": ["type": "number", "description": "press: 0.05 to 5 (default 0.1)"],
                "knob": ["type": "number", "description": "stick: 0 to 1"],
                "held": ["type": "array", "items": ["type": "string"], "description": "stick: trigger, 1, 2, 3; the rest are released"],
                "text": ["type": "string", "description": "say: the words"],
                "address": ["type": "string", "description": "peek, poke, disassemble: hex address"],
                "length": ["type": "integer", "description": "peek: bytes, up to 4096"],
                "count": ["type": "integer", "description": "disassemble: instructions; step: 1 (default) to 1000; log: entries"],
                "bytes": ["type": "string", "description": "poke: hex bytes"],
                "register": ["type": "string", "enum": ["A", "B", "DP", "CC", "X", "Y", "U", "S", "PC"]],
                "value": ["type": "string", "description": "set_register: hex"],
                "joysticks": ["type": "boolean", "description": "log: include joystick reports"],
            ],
        ],
        run: { arguments, reply in
            let action = arguments["action"] as? String ?? "state"
            if (action == "state") {
                reply(text(mbxStateText()), false)
                return
            }
            if (action == "set") {
                let enable = arguments["enabled"] as? Bool
                let microphone = arguments["microphone"] as? Bool
                guard (enable != nil || microphone != nil) && (enable != true || MBX.isAvailable) else {
                    reply(text("set needs enabled (with the MBX's ROM in the ROMs folder, and not on a Geneve) or microphone"), true)
                    return
                }
                var done: [String] = []
                if let microphone {
                    UserDefaults.standard.set(microphone, forKey: MBX.microphoneKey)
                    MBXMicrophone.shared.settingChanged()
                    done.append("Microphone \(microphone ? "on" : "off")")
                }
                if let enable {
                    JoystickPortDevice.select(enable ? .mbx : .joysticks)
                    done.append(enable ? "Plugged in" : "Removed")
                }
                reply(text(done.joined(separator: ", ")), false)
                return
            }
            guard MBX.shared.isAttached else {
                reply(text("The MBX isn't plugged in"), true)
                return
            }
            switch action {
            case "press":
                let key = arguments["key"] as? String ?? (arguments["key"] as? Int).map(String.init) ?? ""
                guard let code = MBX.topRow.firstIndex(where: { $0.lowercased() == key.lowercased() }) ?? Int(key),
                      (0..<64).contains(code) else {
                    reply(text("key must be 0-63 or one of \(MBX.topRow.joined(separator: ", "))"), true)
                    return
                }
                MBX.shared.pressKey(code, true)
                let seconds = min(max(arguments["seconds"] as? Double ?? 0.1, 0.05), 5)
                DispatchQueue.main.asyncAfter(deadline: .now() + seconds) {
                    MBX.shared.pressKey(code, false)
                    reply(text("Pressed key \(code)"), false)
                }
            case "stick":
                let number = arguments["number"] as? Int ?? 1
                let names = ["trigger", "1", "2", "3"]
                let held = arguments["held"] as? [String]
                guard (1...2).contains(number), (held ?? []).allSatisfy(names.contains) else {
                    reply(text("number must be 1 or 2, and held a list of \(names.joined(separator: ", "))"), true)
                    return
                }
                MBX.shared.setStick(number - 1) { stick in
                    if let knob = arguments["knob"] as? Double {
                        stick.knob = Float(min(max(knob, 0), 1))
                    }
                    if let held {
                        stick.buttons = held.reduce(0) { $0 | 1 << UInt8(names.firstIndex(of: $1)!) }
                    }
                }
                reply(text("Joystick \(number): \(MBX.shared.stick(number - 1))"), false)
            case "say":
                MainActor.assumeIsolated { MBXMicrophone.shared.say(arguments["text"] as? String ?? "") }
                reply(text("Saying it"), false)
            case "peek":
                guard let address = hexArgument(arguments["address"]) else {
                    reply(text("peek needs address (hex)"), true)
                    return
                }
                let count = min(max(arguments["length"] as? Int ?? 64, 1), 4096)
                let bytes = TMS9900CPU.shared.synchronized {
                    (0..<count).map { MBX.shared.board?.peek(UInt16(truncatingIfNeeded: Int(address) + $0)) ?? 0 }
                }
                let lines = stride(from: 0, to: count, by: 16).map { row in
                    ">\(UInt16(truncatingIfNeeded: Int(address) + row).hex()): " +
                    bytes[row..<min(row + 16, count)].map { $0.hex() }.joined(separator: " ")
                }
                reply(text(lines.joined(separator: "\n")), false)
            case "power_cycle":
                MBX.shared.powerCycle()
                reply(text("Power cycled"), false)
            case "registers":
                reply(text(mbxRegistersText()), false)
            case "disassemble":
                let count = min(max(arguments["count"] as? Int ?? 16, 1), 1000)
                let lines = TMS9900CPU.shared.synchronized {
                    MBX.shared.board.map { board in
                        M6809Disassembler.disassemble(from: hexArgument(arguments["address"]).map { UInt16(truncatingIfNeeded: $0) } ?? board.cpu.r.pc,
                                                      count: count, read: board.peek)
                    } ?? []
                }
                reply(text(lines.map { ">" + M6809InstructionDisplay($0).text }.joined(separator: "\n")), false)
            case "step", "step_over":
                guard !TMS9900CPU.shared.isRunning else {
                    reply(text("Pause first"), true)
                    return
                }
                mbxStep(over: action == "step_over", count: min(max(arguments["count"] as? Int ?? 1, 1), 1000), trace: [], reply)
            case "poke":
                let digits = (arguments["bytes"] as? String ?? "").filter(\.isHexDigit)
                guard let address = hexArgument(arguments["address"]), !digits.isEmpty, digits.count.isMultiple(of: 2) else {
                    reply(text("poke needs address and bytes (hex)"), true)
                    return
                }
                let bytes = stride(from: 0, to: digits.count, by: 2).compactMap { UInt8(digits.dropFirst($0).prefix(2), radix: 16) }
                guard !TMS9900CPU.shared.isRunning, MBXConsole.isRAM(UInt16(truncatingIfNeeded: address)),
                      address + bytes.count <= 0x4800 else {
                    reply(text("Only RAM (>3800->47FF) can be written, while paused"), true)
                    return
                }
                TMS9900CPU.shared.synchronized {
                    for (i, byte) in bytes.enumerated() { MBX.shared.board?.poke(UInt16(address + i), byte) }
                }
                MainActor.assumeIsolated { AppModel.shared.refreshAllModels(force: true) }
                reply(text("Wrote \(bytes.count) bytes"), false)
            case "set_register":
                guard !TMS9900CPU.shared.isRunning, let value = hexArgument(arguments["value"]),
                      let name = arguments["register"] as? String,
                      MainActor.assumeIsolated({ setMBXRegister(name.uppercased(), value) }) else {
                    reply(text("set_register needs register and value (hex, 2 digits for A, B, DP and CC), while paused"), true)
                    return
                }
                reply(text(mbxRegistersText()), false)
            case "record":
                let isOn = arguments["enabled"] as? Bool ?? true
                if (isOn) { MBXLinkLog.shared.start() } else { MBXLinkLog.shared.stop() }
                reply(text(isOn ? "Recording" : "Stopped"), false)
            case "log":
                let (entries, total) = MBXLinkLog.shared.snapshot()
                let shown = entries.filter { !$0.isJoystick || arguments["joysticks"] as? Bool == true }
                    .suffix(min(max(arguments["count"] as? Int ?? 50, 1), MBXLinkLog.capacity))
                let lines = shown.map { String(format: "%d  %.1f ms  ", $0.sequence, $0.time) + "\($0.direction.rawValue)  \($0.text)  [\($0.raw)]" }
                reply(text("\(MBXLinkLog.shared.isRecording ? "Recording" : "Stopped"), \(total) entries since Clear\n" + lines.joined(separator: "\n")), false)
            default:
                reply(text("Unknown action \(action)"), true)
            }
        })

    static func screenText() -> String {
        VDP.current.screenText()
    }
}

// MARK: Phase 4: menus, the pasteboard, alerts and window controls (in place of computer use)

extension MCPTools {
    /// A title as typed: case ignored, and "..." matches "…"
    private static func matches(_ title: String, _ wanted: String) -> Bool {
        func plain(_ s: String) -> String {
            s.replacingOccurrences(of: "…", with: "").replacingOccurrences(of: "...", with: "")
                .trimmingCharacters(in: .whitespaces).lowercased()
        }
        return plain(title) == plain(wanted)
    }

    /// Brings a menu up to date as opening it would: SwiftUI rebuilds its command menus only then
    /// (or when the app is active), so a background app's menus can be stale
    @MainActor private static func refresh(_ menu: NSMenu) {
        menu.delegate?.menuNeedsUpdate?(menu)
        menu.delegate?.menuWillOpen?(menu)
        menu.update()
        menu.delegate?.menuDidClose?(menu)
    }

    /// Runs `action` on the next main-queue turn and replies a moment later, so an action that
    /// starts a modal loop (an alert, a sheet) doesn't hold the reply: `MCPServer.onMain` is served
    /// inside modal loops, and so is the alert tool.
    @MainActor private static func performSoon(closing: NSWindow? = nil, _ action: @escaping @MainActor () -> Void, reply: @escaping ([String: Any], Bool) -> Void, _ message: @escaping @MainActor () -> String) {
        // Then the windows show what the action did (paused, nothing else refreshes them)
        MCPServer.onMain { MainActor.assumeIsolated { action(); AppModel.shared.refreshAllModels(force: true) } }
        MCPServer.onMain(after: 0.3) {
            MainActor.assumeIsolated {
                // The alert just answered can still be fading out
                let open = alertWindow()
                let modal = (open != nil) && (open != closing) ? "\nAn alert is open: read it with the alert tool." : ""
                reply(text(message() + modal), false)
            }
        }
    }

    static let menu = MCPTools(
        name: "menu",
        description: """
            The menu bar. list (the default) shows the items of path's menu (the top-level menus when \
            path is empty), each with [disabled], [checked] and > for a submenu. choose runs the item at \
            path, such as "Edit > Stop Pasting" or "Cartridges > Remove Cartridge" (case ignored, "..." \
            matches "…"), as clicking it does; the reply notes an alert it opened. Context menus aren't \
            reachable.
            """,
        inputSchema: [
            "type": "object",
            "properties": [
                "action": ["type": "string", "enum": ["list", "choose"]],
                "path": ["type": "string", "description": "Menu titles separated by >, such as \"Edit > Stop Pasting\""],
            ],
        ],
        run: { arguments, reply in
            MainActor.assumeIsolated {
                guard let mainMenu = NSApp.mainMenu else {
                    reply(text("No menu bar"), true)
                    return
                }
                let path = (arguments["path"] as? String ?? "").split(separator: ">").map { $0.trimmingCharacters(in: .whitespaces) }.filter { !$0.isEmpty }
                var menu = mainMenu
                var item: NSMenuItem?
                for (index, title) in path.enumerated() {
                    refresh(menu)
                    guard let found = menu.items.first(where: { matches($0.title, title) }) else {
                        reply(text("No \"\(title)\" in \(index == 0 ? "the menu bar" : path[index - 1]): " + menu.items.filter { !$0.isSeparatorItem && !$0.isHidden }.map(\.title).joined(separator: ", ")), true)
                        return
                    }
                    item = found
                    if index < path.count - 1 {
                        guard let submenu = found.submenu else {
                            reply(text("\"\(title)\" has no submenu"), true)
                            return
                        }
                        menu = submenu
                    }
                }
                if (arguments["action"] as? String ?? "list") == "choose" {
                    guard let item, let parent = item.menu else {
                        reply(text("path names no item"), true)
                        return
                    }
                    refresh(parent)
                    guard item.submenu == nil else {
                        reply(text("\"\(item.title)\" is a submenu: list it"), true)
                        return
                    }
                    guard item.isEnabled else {
                        reply(text("\"\(item.title)\" is disabled"), true)
                        return
                    }
                    let index = parent.index(of: item)
                    performSoon({ parent.performActionForItem(at: index) }, reply: reply) { "Chose \(path.joined(separator: " > "))" }
                    return
                }
                let listed = item?.submenu ?? (path.isEmpty ? mainMenu : nil)
                guard let listed else {
                    reply(text("\"\(item?.title ?? "")\" isn't a menu"), true)
                    return
                }
                refresh(listed)
                let lines = listed.items.filter { !$0.isHidden }.map { entry -> String in
                    if entry.isSeparatorItem { return "—" }
                    var line = entry.title
                    if entry.submenu != nil { line += " >" }
                    if !entry.isEnabled && entry.submenu == nil { line += " [disabled]" }
                    if entry.state == .on { line += " [checked]" }
                    if !entry.keyEquivalent.isEmpty {
                        let mask = entry.keyEquivalentModifierMask
                        let isUpper = entry.keyEquivalent != entry.keyEquivalent.lowercased()
                        line += "  " + (mask.contains(.control) ? "⌃" : "") + (mask.contains(.option) ? "⌥" : "")
                            + (mask.contains(.shift) || isUpper ? "⇧" : "") + (mask.contains(.command) ? "⌘" : "") + entry.keyEquivalent.uppercased()
                    }
                    return line
                }
                reply(text(lines.joined(separator: "\n")), false)
            }
        })

    static let speakScreen = MCPTools(
        name: "speak_screen",
        description: """
            Edit > Speak Screen: the TI screen in the Mac's voice (heard on the Mac's speaker). changes turns \
            Speak Screen Changes on or off; speak says the whole screen; stop silences it. Always \
            returns what was said, oldest first; clear empties that afterwards. state only reads it.
            """,
        inputSchema: [
            "type": "object",
            "properties": [
                "action": ["type": "string", "enum": ["state", "speak", "stop", "clear"]],
                "changes": ["type": "boolean"],
            ],
        ],
        run: { arguments, reply in
            DispatchQueue.main.async {
                let speaker = ScreenSpeaker.shared
                if let on = arguments["changes"] as? Bool {
                    UserDefaults.standard.set(on, forKey: ScreenSpeaker.speaksChangesKey)
                    speaker.update()
                }
                switch arguments["action"] as? String ?? "state" {
                case "speak": speaker.speakScreen()
                case "stop": speaker.stop()
                default: break
                }
                let changes = UserDefaults.standard.bool(forKey: ScreenSpeaker.speaksChangesKey)
                let lines = ["Speak Screen Changes \(changes ? "on" : "off"), \(speaker.isSpeaking ? "speaking" : "silent")"]
                reply(text((lines + speaker.log.map { "- " + $0.replacingOccurrences(of: "\n", with: " / ") }).joined(separator: "\n")), false)
                if (arguments["action"] as? String == "clear") { speaker.clearLog() }
            }
        })

    static let pasteboard = MCPTools(
        name: "pasteboard",
        description: """
            The Mac clipboard (general pasteboard), for testing copy and paste without full-screen \
            control. get (the default) returns its types and text; set puts text on it; clear empties it.
            """,
        inputSchema: [
            "type": "object",
            "properties": [
                "action": ["type": "string", "enum": ["get", "set", "clear"]],
                "text": ["type": "string", "description": "Text for set"],
            ],
        ],
        run: { arguments, reply in
            MainActor.assumeIsolated {
                let board = NSPasteboard.general
                switch arguments["action"] as? String ?? "get" {
                case "set":
                    guard let value = arguments["text"] as? String else {
                        reply(text("text is required"), true)
                        return
                    }
                    board.clearContents()
                    board.setString(value, forType: .string)
                    reply(text("Set the clipboard (\(value.count) characters)"), false)
                case "clear":
                    board.clearContents()
                    reply(text("Cleared the clipboard"), false)
                default:
                    let types = (board.types ?? []).map(\.rawValue)
                    let value = board.string(forType: .string).map { "\n" + $0 } ?? "\n(no text)"
                    reply(text("Types: " + (types.isEmpty ? "none" : types.joined(separator: ", ")) + value), false)
                }
            }
        })

    // MARK: Alerts

    /// The alert in front: the app-modal window (NSAlert's runModal), else a sheet on a visible window
    @MainActor static func alertWindow() -> NSWindow? {
        if let modal = NSApp.modalWindow, modal.isVisible { return modal }
        return NSApp.windows.lazy.compactMap { $0.isVisible ? $0.attachedSheet : nil }.first
    }

    @MainActor private static func views(in view: NSView) -> [NSView] {
        [view] + view.subviews.flatMap { views(in: $0) }
    }

    @MainActor private static func alertText(_ window: NSWindow) -> String {
        guard let content = window.contentView else { return "(no content)" }
        var lines: [String] = []
        if !window.title.isEmpty { lines.append("Title: \(window.title)") }
        for view in views(in: content) where !view.isHiddenOrHasHiddenAncestor {
            if let button = view as? NSButton {
                guard !button.title.isEmpty else { continue }
                lines.append("Button: \(button.title)\(button.isEnabled ? "" : " [disabled]")\(button.state == .on ? " [on]" : "")\(button.keyEquivalent == "\r" ? " [default]" : "")")
            } else if let field = view as? NSTextField {
                guard !field.stringValue.isEmpty || field.isEditable else { continue }
                lines.append(field.isEditable ? "Field: \"\(field.stringValue)\"" : field.stringValue)
            }
        }
        return lines.joined(separator: "\n")
    }

    static let alert = MCPTools(
        name: "alert",
        description: """
            The alert or sheet in front (an NSAlert, including the launch "ROMs Needed" alert and Disk \
            Explorer's prompts). read (the default) returns its title, text, fields and buttons, or says \
            none is open; press clicks the button named by button (case ignored, "..." matches "…"), \
            after typing text into its first editable field when text is given. An Open or Save panel \
            can only be cancelled (press Cancel); with -AutomationMenu YES they don't open.
            """,
        inputSchema: [
            "type": "object",
            "properties": [
                "action": ["type": "string", "enum": ["read", "press"]],
                "button": ["type": "string", "description": "Button title for press"],
                "text": ["type": "string", "description": "Typed into the first editable field before pressing"],
            ],
        ],
        run: { arguments, reply in
            MainActor.assumeIsolated {
                guard let window = alertWindow(), let content = window.contentView else {
                    reply(text("No alert is open"), false)
                    return
                }
                // Open and Save panels draw their contents in another process: only Cancel works
                if let panel = window as? NSSavePanel {
                    guard (arguments["action"] as? String ?? "read") == "press" else {
                        reply(text("\(panel is NSOpenPanel ? "Open" : "Save") panel: \(panel.title ?? "")\nIts contents can't be read; press Cancel closes it (with -AutomationMenu YES panels don't open)"), false)
                        return
                    }
                    guard let title = arguments["button"] as? String, matches(title, "Cancel") else {
                        reply(text("Only Cancel can be pressed in an Open or Save panel"), true)
                        return
                    }
                    performSoon(closing: panel, { panel.cancel(nil) }, reply: reply) { "Cancelled the panel" }
                    return
                }
                guard (arguments["action"] as? String ?? "read") == "press" else {
                    reply(text(alertText(window)), false)
                    return
                }
                guard let title = arguments["button"] as? String,
                      let button = views(in: content).compactMap({ $0 as? NSButton }).first(where: { matches($0.title, title) && !$0.isHiddenOrHasHiddenAncestor }) else {
                    reply(text("button must be one of the alert's buttons:\n" + alertText(window)), true)
                    return
                }
                guard button.isEnabled else {
                    reply(text("\"\(button.title)\" is disabled"), true)
                    return
                }
                if let value = arguments["text"] as? String {
                    guard let field = views(in: content).compactMap({ $0 as? NSTextField }).first(where: { $0.isEditable && !$0.isHiddenOrHasHiddenAncestor }) else {
                        reply(text("The alert has no field to type into"), true)
                        return
                    }
                    field.stringValue = value
                }
                performSoon(closing: window, { button.performClick(nil) }, reply: reply) { "Pressed \(button.title)" }
            }
        })

    // MARK: Window controls through the accessibility tree

    /// Visible windows by open_window's names (SwiftUI names a window after its scene id), else the
    /// title, "settings", "alert", "popover" (an open popover), or "key" for the key window
    @MainActor private static func uiWindow(_ name: String) -> NSWindow? {
        let windows = NSApp.windows.filter(\.isVisible)
        switch name.lowercased() {
        case "settings": return settingsWindow
        case "alert": return alertWindow()
        case "key": return NSApp.keyWindow
        // A popover's window (NSPopover draws in an _NSPopoverWindow, untitled and without an id)
        case "popover": return windows.last { String(describing: type(of: $0)).contains("Popover") }
        case "main", "emulator":
            return windows.first { ($0.identifier?.rawValue ?? "").hasPrefix(AppWindowId.emulator.rawValue) } ?? NSApp.mainWindow
        default:
            return windows.first { id in
                let identifier = id.identifier?.rawValue ?? ""
                return identifier.caseInsensitiveCompare(name) == .orderedSame || identifier.lowercased().hasPrefix(name.lowercased() + "-")
            } ?? windows.first { $0.title.caseInsensitiveCompare(name) == .orderedSame }
        }
    }

    private struct UIElement {
        let object: NSObject
        let depth: Int
        let role: String
        let label: String
        let value: String
        let isEnabled: Bool
    }

    /// An accessibility getter called by name, when the element has it. SwiftUI's elements implement
    /// the NSAccessibility methods without declaring the protocol, so a protocol cast would miss them.
    /// Elements that only have the older attribute API (AppKit's table rows) are read through it.
    @MainActor private static func ax(_ object: NSObject, _ getter: String) -> Any? {
        if object.responds(to: Selector(getter)) {
            // KVC finds isX for the key x
            return object.value(forKey: getter.hasPrefix("isA") ? "a" + getter.dropFirst(3) : getter)
        }
        if getter == "isAccessibilityElement" {
            return object.responds(to: Selector(("accessibilityIsIgnored"))) ? !((object.value(forKey: "accessibilityIsIgnored") as? Bool) ?? true) : nil
        }
        let attributes = ["accessibilityRole": "AXRole", "accessibilitySubrole": "AXSubrole", "accessibilityLabel": "AXDescription",
                          "accessibilityTitle": "AXTitle", "accessibilityValue": "AXValue", "accessibilityChildren": "AXChildren",
                          "accessibilityRows": "AXRows", "isAccessibilityEnabled": "AXEnabled", "isAccessibilitySelected": "AXSelected"]
        let legacy = Selector(("accessibilityAttributeValue:"))
        guard let attribute = attributes[getter], object.responds(to: legacy) else { return nil }
        return object.perform(legacy, with: attribute)?.takeUnretainedValue()
    }

    @MainActor private static func describe(_ value: Any?) -> String {
        switch value {
        case let string as String: return string
        case let attributed as NSAttributedString: return attributed.string
        case let number as NSNumber: return number.stringValue
        case nil: return ""
        default: return ""  // an element (a segment) rather than a value
        }
    }

    /// Every element under the window in tree order. Elements with no role or text are skipped,
    /// but their children are kept (at the same depth).
    @MainActor private static func uiElements(_ window: NSWindow) -> [UIElement] {
        var result: [UIElement] = []
        var seen = Set<ObjectIdentifier>()
        func walk(_ object: NSObject, depth: Int) {
            guard result.count < 3000, seen.insert(ObjectIdentifier(object)).inserted else { return }
            var role = describe(ax(object, "accessibilityRole")).replacingOccurrences(of: "AX", with: "")
            var label = describe(ax(object, "accessibilityLabel"))
            if label.isEmpty { label = describe(ax(object, "accessibilityTitle")) }
            // A table row is one line: its cells' text
            if role == "Row" {
                if label.isEmpty { label = cellText(object) }
                let isSelected = (ax(object, "isAccessibilitySelected") as? Bool) ?? false
                result.append(UIElement(object: object, depth: depth, role: isSelected ? "Row [selected]" : "Row", label: label, value: "", isEnabled: true))
                // Its controls (a checkbox, a field) go under it, so they can be pressed or set
                func controls(_ object: NSObject, level: Int) {
                    guard level < 6 else { return }
                    for child in ((ax(object, "accessibilityChildren") as? [Any]) ?? []).compactMap({ $0 as? NSObject }) {
                        let childRole = describe(ax(child, "accessibilityRole")).replacingOccurrences(of: "AX", with: "")
                        if ["CheckBox", "Button", "TextField", "PopUpButton", "RadioButton", "MenuButton", "Link"].contains(childRole) {
                            var childLabel = describe(ax(child, "accessibilityLabel"))
                            if childLabel.isEmpty { childLabel = describe(ax(child, "accessibilityTitle")) }
                            result.append(UIElement(object: child, depth: depth + 1, role: childRole, label: childLabel,
                                                    value: describe(ax(child, "accessibilityValue")),
                                                    isEnabled: (ax(child, "isAccessibilityEnabled") as? Bool) ?? true))
                        } else {
                            controls(child, level: level + 1)
                        }
                    }
                }
                controls(object, level: 0)
                return
            }
            let value = describe(ax(object, "accessibilityValue"))
            // Unlabeled title bar buttons and the like say what they are in their subrole
            if label.isEmpty, case let subrole = describe(ax(object, "accessibilitySubrole")).replacingOccurrences(of: "AX", with: ""), !subrole.isEmpty {
                role += "(\(subrole))"
            }
            let isShown = (ax(object, "isAccessibilityElement") as? Bool) ?? false
            let isUseful = isShown && !role.isEmpty && (!role.hasPrefix("Group") || !label.isEmpty) && role != "Unknown"
            if isUseful {
                // AppKit reports text views, scroll areas and the like as disabled whatever their state
                let alwaysEnabled = ["Window", "Toolbar", "TextArea", "ScrollArea", "ScrollBar", "ValueIndicator", "SplitGroup", "Splitter", "Popover"].contains { role.hasPrefix($0) }
                let isEnabled = alwaysEnabled || ((ax(object, "isAccessibilityEnabled") as? Bool) ?? true)
                result.append(UIElement(object: object, depth: depth, role: role, label: label, value: value, isEnabled: isEnabled))
            }
            var children = ((ax(object, "accessibilityChildren") as? [Any]) ?? []).compactMap { $0 as? NSObject }
            // Tables give their rows separately. SwiftUI's node for a Table has no children: the rows
            // are the AppKit table's with the same frame.
            if role.hasPrefix("Outline") || role.hasPrefix("Table"),
               !children.contains(where: { describe(ax($0, "accessibilityRole")) == "AXRow" }) {
                var rows = (ax(object, "accessibilityRows") as? [Any]) ?? []
                if rows.isEmpty {
                    rows = backingView(object, in: window, NSTableView.self)?.accessibilityRows() ?? []
                }
                children += rows.prefix(500).compactMap { $0 as? NSObject }
            }
            for child in children {
                walk(child, depth: isUseful ? depth + 1 : depth)
            }
        }
        walk(window, depth: 0)
        return result
    }

    /// The menu being tracked now (a SwiftUI pop-up's, once pressed), from AppKit's notifications
    @MainActor private static var trackedMenu: NSMenu?
    @MainActor private static let menuObservers: [NSObjectProtocol] = [
        NotificationCenter.default.addObserver(forName: NSMenu.didBeginTrackingNotification, object: nil, queue: nil) { note in
            MainActor.assumeIsolated { trackedMenu = note.object as? NSMenu }
        },
        NotificationCenter.default.addObserver(forName: NSMenu.didEndTrackingNotification, object: nil, queue: nil) { note in
            MainActor.assumeIsolated { if trackedMenu === note.object as? NSMenu { trackedMenu = nil } }
        },
    ]

    /// The AppKit view of a kind that overlaps an element most: SwiftUI's nodes for a Table or a
    /// TextField stand in for an AppKit table or text field that does the work
    @MainActor private static func backingView<View: NSView>(_ object: NSObject, in window: NSWindow, _ kind: View.Type) -> View? {
        if let view = object as? View { return view }
        guard let frame = (ax(object, "accessibilityFrame") as? NSValue)?.rectValue else { return nil }
        func overlap(_ view: NSView) -> CGFloat {
            let shared = view.accessibilityFrame().intersection(frame)
            return shared.isNull ? 0 : shared.width * shared.height
        }
        return (window.contentView.map(views(in:)) ?? []).compactMap { $0 as? View }.filter { overlap($0) > 0 }.max { overlap($0) < overlap($1) }
    }

    /// The text under an element (a table row's cells), joined
    @MainActor private static func cellText(_ object: NSObject, depth: Int = 0) -> String {
        guard depth < 6 else { return "" }
        let children = ((ax(object, "accessibilityChildren") as? [Any]) ?? []).compactMap { $0 as? NSObject }
        var own = describe(ax(object, "accessibilityValue"))
        if own.isEmpty { own = describe(ax(object, "accessibilityTitle")) }
        if own.isEmpty { own = describe(ax(object, "accessibilityLabel")) }
        let texts = (children.isEmpty ? [own] : children.map { cellText($0, depth: depth + 1) }).filter { !$0.isEmpty }
        return texts.joined(separator: " | ")
    }

    /// The element's frame in the window, in points from its top left
    @MainActor private static func uiFrame(_ element: UIElement, in window: NSWindow) -> String {
        var screen = (ax(element.object, "accessibilityFrame") as? NSValue)?.rectValue
        // AppKit's table rows answer only the older attribute API
        let legacyGet = Selector(("accessibilityAttributeValue:"))
        if screen == nil, element.object.responds(to: legacyGet),
           let position = (element.object.perform(legacyGet, with: "AXPosition")?.takeUnretainedValue() as? NSValue)?.pointValue,
           let size = (element.object.perform(legacyGet, with: "AXSize")?.takeUnretainedValue() as? NSValue)?.sizeValue {
            // In process, AXPosition is the frame's origin in AppKit's screen coordinates
            screen = NSRect(origin: position, size: size)
        }
        guard let screen else { return "" }
        let frame = window.convertFromScreen(screen)
        let top = window.frame.height - frame.maxY
        return String(format: " @%.0f,%.0f %.0fx%.0f", frame.minX, top, frame.width, frame.height)
    }

    @MainActor private static func uiLine(_ index: Int, _ element: UIElement) -> String {
        var line = String(repeating: "  ", count: element.depth) + "\(index) \(element.role)"
        if !element.label.isEmpty { line += " \"\(element.label)\"" }
        if !element.value.isEmpty && element.value != element.label {
            let value = element.value.replacingOccurrences(of: "\n", with: " ⏎ ")
            line += " =\"\(value.count > 80 ? value.prefix(80) + "…" : Substring(value))\""
        }
        if !element.isEnabled { line += " [disabled]" }
        return line
    }

    /// The element named by id (its number in the list) or label (exact, case ignored, else contained,
    /// and only one), or an error
    @MainActor private static func uiFind(_ elements: [UIElement], _ arguments: [String: Any]) -> Result<UIElement, UIError> {
        if let id = arguments["id"] as? Int {
            return elements.indices.contains(id) ? .success(elements[id]) : .failure(UIError("id must be 0-\(elements.count - 1)"))
        }
        guard let label = arguments["label"] as? String else { return .failure(UIError("id or label is required")) }
        let role = (arguments["role"] as? String)?.lowercased()
        let candidates = elements.filter { role == nil || $0.role.lowercased().hasPrefix(role!) }
        // A row also matches its first cell
        let exact = candidates.filter { matches($0.label, label) || matches(String($0.label.components(separatedBy: " | ")[0]), label) }
        let found = exact.isEmpty ? candidates.filter { $0.label.range(of: label, options: .caseInsensitive) != nil } : exact
        guard found.count == 1 else {
            let list = found.prefix(10).map { element in uiLine(elements.firstIndex { $0.object === element.object } ?? 0, element) }
            return .failure(UIError(found.isEmpty ? "Nothing labeled \"\(label)\"" : "\(found.count) match \"\(label)\"; pass id or role:\n" + list.joined(separator: "\n")))
        }
        return .success(found[0])
    }

    struct UIError: Error {
        let message: String
        init(_ message: String) { self.message = message }
    }

    /// The window's content drawn offscreen, scaled
    @MainActor private static func windowImage(_ window: NSWindow, scale: Double) -> Data? {
        guard let view = window.contentView, let rep = view.bitmapImageRepForCachingDisplay(in: view.bounds) else { return nil }
        view.cacheDisplay(in: view.bounds, to: rep)
        guard let image = rep.cgImage else { return nil }
        // scale is of the window's size in points, not its backing pixels
        let width = max(1, Int(view.bounds.width * scale)), height = max(1, Int(view.bounds.height * scale))
        guard let context = CGContext(data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: 0,
                                      space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return nil }
        context.interpolationQuality = .high
        context.draw(image, in: CGRect(x: 0, y: 0, width: width, height: height))
        return context.makeImage().flatMap { NSBitmapImageRep(cgImage: $0).representation(using: .png, properties: [:]) }
    }

    static let ui = MCPTools(
        name: "ui",
        description: """
            An app window's controls as text, from its accessibility tree, in place of screenshots and \
            clicks. windows lists the visible windows. list (the default) shows window's elements, one \
            per line: id, role, "label", ="value", [disabled], indented by nesting; filter keeps lines \
            containing it; frames adds each one's frame (@x,y wxh, points from the window's top left), to \
            compare layouts paused and running; a table row is one line of its cells' text. press presses the element \
            (button, checkbox, radio button, tab, menu item) named by id or label (role narrows a label); \
            select selects it (a table row); expand and collapse open and close an outline row's \
            children (its disclosure triangle). set types value into a text field and presses Return \
            (submit false skips it), replaces a text view's text, or picks \
            the item titled value in a pop-up button. screenshot draws the window offscreen at scale \
            of its size in points (default 0.5). focus makes the window key, for menu commands that act on the focused window, such as \
            Edit > Find; only while TiMac is the active app (a background app has no key window). \
            window is an open_window name (cpuExplorer, settings, …), "alert", "popover", "key", or \
            a window title. Ids are positions in the list: list again after the window changes.
            """,
        inputSchema: [
            "type": "object",
            "properties": [
                "action": ["type": "string", "enum": ["windows", "list", "focus", "press", "select", "expand", "collapse", "set", "screenshot"]],
                "window": ["type": "string", "description": "open_window name, \"alert\", \"key\" or a window title (default main)"],
                "filter": ["type": "string", "description": "list: keep lines containing this (case ignored)"],
                "frames": ["type": "boolean", "description": "list: add each element's frame, @x,y widthxheight in points from the window's top left"],
                "id": ["type": "integer", "description": "Element number from list"],
                "label": ["type": "string", "description": "Element label (exact, else contained; case ignored)"],
                "role": ["type": "string", "description": "Element role to narrow label, such as Button, CheckBox, RadioButton, TextField"],
                "value": ["type": "string", "description": "set: the text, or the pop-up item's title"],
                "submit": ["type": "boolean", "description": "set on a text field: press Return after typing (default true)"],
                "scale": ["type": "number", "description": "screenshot: 0.1-2 of the window's size in points (default 0.5)"],
            ],
        ],
        run: { arguments, reply in
            // Fresh models first (paused, nothing else refreshes the windows), and a moment for
            // SwiftUI to redraw them before their accessibility tree is read
            MainActor.assumeIsolated { AppModel.shared.refreshAllModels(force: true) }
            MCPServer.onMain(after: 0.05) { MainActor.assumeIsolated { uiRun(arguments, reply) } }
        })

    @MainActor private static func uiRun(_ arguments: [String: Any], _ reply: @escaping ([String: Any], Bool) -> Void) {
            do {
                let action = arguments["action"] as? String ?? "list"
                if action == "windows" {
                    let lines = NSApp.windows.filter(\.isVisible).map { window in
                        "\(window.identifier?.rawValue ?? (String(describing: type(of: window)).contains("Popover") ? "popover" : "-"))  \"\(window.title)\"\(window.isKeyWindow ? " [key]" : "")\(window == NSApp.modalWindow ? " [modal]" : "")\(window.attachedSheet != nil ? " [sheet open]" : "")"
                    }
                    reply(text(lines.joined(separator: "\n")), false)
                    return
                }
                let name = arguments["window"] as? String ?? "main"
                guard let window = uiWindow(name) else {
                    reply(text("No visible window \"\(name)\": open it with open_window, or see action windows"), true)
                    return
                }
                if action == "focus" {
                    // SwiftUI's focused-window commands (Find, the hex dumps' Undo and Copy) follow the
                    // key window, and an app in the background has none
                    window.makeKeyAndOrderFront(nil)
                    MCPServer.onMain(after: 0.3) {
                        MainActor.assumeIsolated {
                            reply(text(window.isKeyWindow ? "\(window.title) is the key window"
                                       : "\(window.title) is in front, but TiMac is in the background, so no window is key (macOS doesn't let it come forward by itself: click it, or use full-screen control)"), !window.isKeyWindow)
                        }
                    }
                    return
                }
                if action == "screenshot" {
                    let scale = min(max(arguments["scale"] as? Double ?? 0.5, 0.1), 2)
                    guard let png = windowImage(window, scale: scale) else {
                        reply(text("The window can't be drawn"), true)
                        return
                    }
                    reply(["type": "image", "data": png.base64EncodedString(), "mimeType": "image/png"], false)
                    return
                }
                let elements = uiElements(window)
                if action == "list" {
                    let showFrames = arguments["frames"] as? Bool ?? false
                    var lines = elements.enumerated().map { uiLine($0.offset, $0.element) + (showFrames ? uiFrame($0.element, in: window) : "") }
                    if let filter = arguments["filter"] as? String, !filter.isEmpty {
                        lines = lines.filter { $0.range(of: filter, options: .caseInsensitive) != nil }.map { $0.trimmingCharacters(in: .whitespaces) }
                    }
                    reply(text(lines.isEmpty ? "(no elements)" : lines.joined(separator: "\n")), false)
                    return
                }
                let element: UIElement
                switch uiFind(elements, arguments) {
                case .success(let found): element = found
                case .failure(let error):
                    reply(text(error.message), true)
                    return
                }
                guard element.isEnabled else {
                    reply(text("\(element.role) \"\(element.label)\" is disabled"), true)
                    return
                }
                let target = element.object
                switch action {
                case "press":
                    let press = #selector(NSAccessibilityProtocol.accessibilityPerformPress)
                    let legacyPress = Selector(("accessibilityPerformAction:"))
                    guard target.responds(to: press) || target.responds(to: legacyPress) else {
                        reply(text("\(element.role) \"\(element.label)\" can't be pressed"), true)
                        return
                    }
                    performSoon({ _ = target.responds(to: press) ? target.perform(press) : target.perform(legacyPress, with: "AXPress") }, reply: reply) {
                        "Pressed \(element.role) \"\(element.label)\""
                    }
                case "select":
                    let select = #selector(NSAccessibilityProtocol.setAccessibilitySelected(_:))
                    let legacySet = Selector(("accessibilitySetValue:forAttribute:"))
                    let legacyGet = Selector(("accessibilityAttributeValue:"))
                    // A table row: select it in its table, as a click does, so the selection binding hears it
                    if element.role.hasPrefix("Row"), target.responds(to: legacyGet),
                       let index = (target.perform(legacyGet, with: "AXIndex")?.takeUnretainedValue() as? NSNumber)?.intValue,
                       let table = target.perform(legacyGet, with: "AXParent")?.takeUnretainedValue() as? NSTableView {
                        table.selectRowIndexes(IndexSet(integer: index), byExtendingSelection: false)
                        table.scrollRowToVisible(index)
                    } else if target.responds(to: select) {
                        target.setValue(true, forKey: "accessibilitySelected")
                    } else if target.responds(to: legacySet) {
                        _ = target.perform(legacySet, with: NSNumber(value: true), with: "AXSelected")
                    } else {
                        reply(text("\(element.role) \"\(element.label)\" can't be selected"), true)
                        return
                    }
                    reply(text("Selected \(element.role) \"\(element.label)\""), false)
                case "expand", "collapse":
                    let legacyGet = Selector(("accessibilityAttributeValue:"))
                    guard element.role.hasPrefix("Row"), target.responds(to: legacyGet),
                          let index = (target.perform(legacyGet, with: "AXIndex")?.takeUnretainedValue() as? NSNumber)?.intValue,
                          let outline = target.perform(legacyGet, with: "AXParent")?.takeUnretainedValue() as? NSOutlineView,
                          let item = outline.item(atRow: index), outline.isExpandable(item) else {
                        reply(text("\(element.role) \"\(element.label)\" isn't an outline row with children"), true)
                        return
                    }
                    if action == "expand" { outline.animator().expandItem(item) } else { outline.animator().collapseItem(item) }
                    reply(text("\(action == "expand" ? "Expanded" : "Collapsed") \(element.role) \"\(element.label)\""), false)
                case "set":
                    guard let value = arguments["value"] as? String else {
                        reply(text("value is required"), true)
                        return
                    }
                    if element.role.hasPrefix("PopUpButton"), let popUp = backingView(element.object, in: window, NSPopUpButton.self) {
                        guard popUp.item(withTitle: value) != nil else {
                            reply(text("No item \"\(value)\": " + popUp.itemTitles.joined(separator: ", ")), true)
                            return
                        }
                        popUp.selectItem(withTitle: value)
                        popUp.sendAction(popUp.action, to: popUp.target)
                        reply(text("Picked \(value)"), false)
                    } else if element.role.hasPrefix("PopUpButton") || element.role.hasPrefix("MenuButton"),
                              target.responds(to: #selector(NSAccessibilityProtocol.accessibilityPerformPress)) {
                        // SwiftUI draws its pop-ups: open the menu as a click does, then choose the
                        // item from inside its tracking loop (MCPServer.onMain runs there too)
                        _ = menuObservers
                        MCPServer.onMain { _ = target.perform(#selector(NSAccessibilityProtocol.accessibilityPerformPress)) }
                        MCPServer.onMain(after: 0.3) {
                            MainActor.assumeIsolated {
                                guard let menu = trackedMenu else {
                                    reply(text("\(element.role) didn't open a menu"), true)
                                    return
                                }
                                guard let index = menu.items.firstIndex(where: { matches($0.title, value) }) else {
                                    menu.cancelTracking()
                                    reply(text("No item \"\(value)\": " + menu.items.filter { !$0.isSeparatorItem }.map(\.title).joined(separator: ", ")), true)
                                    return
                                }
                                menu.cancelTracking()
                                // Not in the event tracking mode, so once the menu has closed: an alert opened
                                // inside its loop kept it from ever closing, and later pop-ups got this menu
                                CFRunLoopPerformBlock(CFRunLoopGetMain(), [CFRunLoopMode.defaultMode.rawValue, "NSModalPanelRunLoopMode" as CFString] as CFArray) {
                                    reply(text("Picked \(menu.items[index].title)"), false)
                                    menu.performActionForItem(at: index)
                                }
                                CFRunLoopWakeUp(CFRunLoopGetMain())
                            }
                        }
                    } else if element.role.hasPrefix("TextArea"), let textView = backingView(element.object, in: window, NSTextView.self), textView.isEditable {
                        // A text view (SwiftUI's TextEditor): typed in, so its binding hears it; Return would add a line
                        window.makeFirstResponder(textView)
                        textView.insertText(value, replacementRange: NSRange(location: 0, length: (textView.string as NSString).length))
                        window.makeFirstResponder(nil)
                        reply(text("Set \(element.role) \"\(element.label)\" to \"\(value.count > 40 ? value.prefix(40) + "…" : Substring(value))\""), false)
                    } else if element.role.hasPrefix("TextField") || element.role.hasPrefix("ComboBox"),
                              let field = backingView(element.object, in: window, NSTextField.self), field.isEditable {
                        // Typed through the field editor, so SwiftUI's binding hears it, then Return, as
                        // a person commits (onSubmit), and editing ends
                        let submit = arguments["submit"] as? Bool ?? true
                        if field is CommitTextField.Field || field is HexRowTextField {
                            // Their own automation hook: sets and commits at once
                            field.setAccessibilityValue(value)
                        } else if window.makeFirstResponder(field), let editor = field.currentEditor() as? NSTextView {
                            editor.selectAll(nil)
                            editor.insertText(value, replacementRange: NSRange(location: 0, length: (editor.string as NSString).length))
                            if submit { editor.insertNewline(nil) }
                            window.makeFirstResponder(nil)
                        } else {
                            // TiMac in the background: no key window, so no field editor. Send what an
                            // edit ending with Return sends, which the field's delegate acts on.
                            field.stringValue = value
                            field.delegate?.controlTextDidChange?(Notification(name: NSControl.textDidChangeNotification, object: field))
                            if submit {
                                field.delegate?.controlTextDidEndEditing?(Notification(name: NSControl.textDidEndEditingNotification, object: field,
                                                                                       userInfo: ["NSTextMovement": NSTextMovement.return.rawValue]))
                            }
                        }
                        reply(text("Set \(element.role) \"\(element.label)\" to \"\(value)\""), false)
                    } else if target.responds(to: #selector(NSAccessibilityProtocol.setAccessibilityValue(_:))) {
                        _ = target.perform(#selector(NSAccessibilityProtocol.setAccessibilityValue(_:)), with: value)
                        reply(text("Set \(element.role) \"\(element.label)\" to \"\(value)\""), false)
                    } else {
                        reply(text("\(element.role) \"\(element.label)\" takes no value: press it, or its items"), true)
                    }
                default:
                    reply(text("Unknown action \(action)"), true)
                }
            }
    }
}
