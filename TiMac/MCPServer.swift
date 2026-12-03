//
//  MCPServer.swift
//  TiMac
//
//  Launched with `--args -MCPServer YES`, the app serves MCP (Streamable HTTP, JSON responses only)
//  at http://127.0.0.1:9950/mcp, so a client such as Claude Code can type into the TI and read its
//  screen and state. See docs/mcp.md.
//

import Foundation
import Network

final class MCPServer {     // everything runs on the main queue
    static let shared = MCPServer()

    static let isEnabled = UserDefaults.standard.bool(forKey: "MCPServer")
    static let port: UInt16 = {
        let port = UserDefaults.standard.integer(forKey: "MCPPort")
        return (1...65535).contains(port) ? UInt16(port) : 9950
    }()
    static let maxBody = 1 << 20

    private var listener: NWListener?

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
            listener.start(queue: .main)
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
        connection.start(queue: .main)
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
            tool.run(params["arguments"] as? [String: Any] ?? [:]) { text, isError in
                result(["content": [["type": "text", "text": text]], "isError": isError])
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
    /// Replies with the text and whether it's an error
    let run: (_ arguments: [String: Any], _ reply: @escaping (String, Bool) -> Void) -> Void

    static let all: [MCPTools] = [typeText, readScreen, state]

    static let typeText = MCPTools(
        name: "type",
        description: """
            Types text on the TI keyboard, as the emulator's Paste to TI Keyboard does, with escapes: \
            {ENTER}, {SPACE}, {FCTN+X}, {CTRL+M}, {SHIFT+E}, {WAIT 500} (ms), {READY} (waits until the TI \
            scans the keyboard steadily, as at a prompt), {ALPHA ON}/{ALPHA OFF}, {HOLD X}/{RELEASE X}, \
            {{ for a literal {. A newline is ENTER. Each key waits for the TI's keyboard scan to see it, \
            in turbo, so no waits are needed between lines. With wait (the default), returns once the \
            last key has been seen.
            """,
        inputSchema: [
            "type": "object",
            "properties": [
                "text": ["type": "string", "description": "What to type"],
                "wait": ["type": "boolean", "description": "Return only when typing finishes (default true)"],
            ],
            "required": ["text"],
        ],
        run: { arguments, reply in
            guard let text = arguments["text"] as? String else {
                reply("text is required", true)
                return
            }
            MainActor.assumeIsolated {
                let paster = TextPaster.shared
                paster.typeText(text)
                guard arguments["wait"] as? Bool ?? true else {
                    reply("Typing", false)
                    return
                }
                paster.whenFinished { reply("Typed", false) }
            }
        })

    static let readScreen = MCPTools(
        name: "read_screen",
        description: """
            Returns the TI screen as text, one line per row (24 rows of 32 columns, or 40 in Text mode), \
            from the VDP name table. The >60 character offset TI BASIC and Extended BASIC use is detected. Characters outside \
            printable ASCII show as ·. Bitmap and multicolor screens show their name table, which may \
            not be text.
            """,
        inputSchema: ["type": "object", "properties": [:] as [String: Any]],
        run: { _, reply in
            reply(screenText(), false)
        })

    static let state = MCPTools(
        name: "state",
        description: """
            Returns the emulator state the Automation State panel shows: running/idle/turbo/pasting, \
            keyboard scans per second since the last call (steady at a prompt, 0 while busy), \
            PC/WP/ST, R0-R15, the VDP interrupt counter at >8379, VDP chip, status and registers, \
            32 bytes at the watch address, held joystick directions, cassette decks, and the last \
            automation message.
            """,
        inputSchema: [
            "type": "object",
            "properties": ["watch": ["type": "string", "description": "Hex CPU address to dump 32 bytes from (default 8300)"]],
        ],
        run: { arguments, reply in
            let watch = UInt16((arguments["watch"] as? String ?? "8300").trimmingCharacters(in: CharacterSet(charactersIn: " >")), radix: 16)
            reply(MainActor.assumeIsolated { AutomationStateView.stateText(watch: watch) }, false)
        })

    /// The name table as text. TI BASIC and Extended BASIC store characters >60 higher; the offset
    /// that leaves more printable characters wins (BASIC's blank is >80, which only the offset makes
    /// a space). Their edge character (31) fills the margins and shows as a space, the cursor (30) as _.
    static func screenText() -> String {
        let vdp = VDP.current
        let registers = vdp.registers
        let vram = Array(vdp.vram.bytes)
        let isTextMode = (registers[1] & 0x10) != 0
        let columns = isTextMode ? 40 : 32
        let base = Int(registers[2] & 0x0F) * 0x400
        let names = (0..<(columns * 24)).map { vram[(base + $0) & (vram.count - 1)] }
        func isPrintable(_ byte: UInt8) -> Bool { (0x20...0x7E).contains(byte) }
        let offset: UInt8 = names.filter { isPrintable($0 &- 0x60) }.count > names.filter(isPrintable).count ? 0x60 : 0
        let rows = (0..<24).map { row -> String in
            let line = String(names[(row * columns)..<((row + 1) * columns)].map { byte -> Character in
                let character = byte &- offset
                if (offset != 0) && (character == 31) { return " " }
                if (offset != 0) && (character == 30) { return "_" }
                return isPrintable(character) ? Character(UnicodeScalar(character)) : "·"
            })
            return line.replacingOccurrences(of: "\\s+$", with: "", options: .regularExpression)
        }
        return rows.joined(separator: "\n")
    }
}
