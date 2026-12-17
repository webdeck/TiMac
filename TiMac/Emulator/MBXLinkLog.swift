//
//  MBXLinkLog.swift
//  TiMac
//
//  The MBX Explorer's log: the commands the TI sends and the MBX's answers, recorded only between
//  Record and Stop. They are taken from the firmware's own link routines, by the 6809's PC, as only
//  the firmware knows where a variable-length command ends. See "Link protocol" in docs/mbx.md.
//

import Foundation

final class MBXLinkLog {
    static let shared = MBXLinkLog()
    static let capacity = 10_000

    enum Direction: String {
        case toMBX = "TI → MBX"
        case toTI = "MBX → TI"
        case event = "MBX"
    }

    struct Entry: Identifiable, Equatable {
        var sequence: Int
        /// Milliseconds since Record
        var time: Double
        var direction: Direction
        /// A joystick report: sent on every poll, so they can be left out
        var isJoystick = false
        var text: String
        /// A command's code in binary and its fields in hex; an answer's bytes
        var raw: String
        var id: Int { sequence }
    }

    /// From Barry Boone's library; 14 to 20, 26 and 27 from the firmware's handlers
    static let commandNames = [
        "End", "Set Up Keypad", "Set Up Joysticks", "Set Game", "Set Talker", "Allocate Templates",
        "Clear Templates", "Define Word Group", "Listen", "Stop Listening", "Train", "Match",
        "Clear Word", "Start Speech Decode", "Speak From MBX Memory", "Stop Speech", "Speech Data",
        "Start Speech Data", "Read Memory", "Write Memory", "Call Routine", "Identify", "Initialize",
        "Command 23", "Command 24", "Set Cluster Count", "Match (Variant)", "Report Match", "Toggle Microphone"
    ]

    private static let answerNames = [
        "End", "Keypad", "Joysticks", "Game", "Talker", "Templates", "Listen", "Stop Listening", "Train",
        "Match", "Speech", "Speech Buffer", "Microphone", "Memory", "Identity", "Match Details"
    ]

    /// Places in the firmware
    private enum Firmware {
        static let restart: UInt16 = 0xe079
        static let firstCommand: UInt16 = 0xe10c, nextCommand: UInt16 = 0xe15e, commandsDone: UInt16 = 0xe13c
        /// JSR to the handler in Y
        static let dispatch: UInt16 = 0xe168, firstDispatch: UInt16 = 0xe11c
        /// B = the bits in the field about to be read
        static let field: UInt16 = 0xe28f
        /// A's low bit = the bit received
        static let bit: UInt16 = 0xe369
        /// Y = the byte about to be sent
        static let send: UInt16 = 0xe299
        /// A = a joystick input's value, X = its ADC channel, about to be stored at the address in >3809
        static let queueJoystick: UInt16 = 0xe52d
        static let handlers: [UInt16: Int] = [
            0xe16c: 0, 0xe1ec: 1, 0xe254: 2, 0xe71c: 3, 0xe75f: 4, 0xe738: 5, 0xe78d: 6, 0xe7a7: 7, 0xe800: 8,
            0xe815: 9, 0xe7c1: 10, 0xe831: 11, 0xe791: 12, 0xf66f: 13, 0xf5fa: 14, 0xf67d: 15, 0xf614: 16,
            0xf659: 17, 0xe218: 18, 0xe239: 19, 0xe20a: 20, 0xe1ff: 21, 0xe998: 22, 0xe789: 23, 0xe79a: 24,
            0xe7a1: 25, 0xe82c: 26, 0xe7dc: 27, 0xe6cc: 28
        ]
    }

    /// The command whose handler the 6809 is about to call, its fields still to be read
    static func command(at r: M6809CPU.State) -> Int? {
        (r.pc == Firmware.dispatch || r.pc == Firmware.firstDispatch) ? Firmware.handlers[r.y] : nil
    }

    /// Read on the CPU thread without the lock: a stale value only records or skips one more entry.
    private(set) var isRecording = false
    /// Skips keypad and joystick reports with nothing pressed or moved.
    var ignoresIdle = true

    private let lock = NSLock()
    private var entries: [Entry] = []
    private var next = 0        // where the next entry goes once the buffer is full
    private var sequence = 0    // entries recorded since the last Clear, including any overwritten
    private var startTime: UInt64 = 0

    // The command being received
    private var command: Int?
    private var code = ""
    private var fields: [(width: Int, value: Int)] = []
    private var bitsLeft = 0
    // The answer being sent
    private var answer: [UInt8] = []
    private var answerLength = 0
    private var memoryCount = 1
    /// The ADC channel of each joystick byte waiting to be sent, by address
    private var joystickChannels: [UInt16: Int] = [:]
    private var isIdle = true           // the joystick answer being sent, so far
    private var lastKnobs: [Int: UInt8] = [:]

    func start() {
        lock.withLock {
            startTime = DispatchTime.now().uptimeNanoseconds
            startCommand()
            answer = []
            joystickChannels = [:]
            lastKnobs = [:]
            isRecording = true
        }
    }

    func stop() {
        lock.withLock { isRecording = false }
    }

    func clear() {
        lock.withLock {
            entries.removeAll(keepingCapacity: true)
            next = 0
            sequence = 0
            startTime = DispatchTime.now().uptimeNanoseconds
        }
    }

    /// The entries, oldest first, and how many were recorded since Clear (more than the entries once it wraps).
    func snapshot() -> (entries: [Entry], total: Int) {
        lock.withLock {
            let ordered = (entries.count < Self.capacity) ? entries : Array(entries[next...] + entries[..<next])
            return (ordered, sequence)
        }
    }

    var total: Int { lock.withLock { sequence } }

    /// Before each 6809 instruction, on the CPU thread.
    func trace(_ r: M6809CPU.State, board: MBXConsole) {
        switch r.pc {
        case Firmware.firstCommand, Firmware.nextCommand, Firmware.commandsDone, Firmware.dispatch, Firmware.firstDispatch,
             Firmware.field, Firmware.bit, Firmware.queueJoystick, Firmware.send, Firmware.restart:
            lock.withLock {
                if (isRecording) { record(r, board) }
            }
        default:
            break
        }
    }

    private func record(_ r: M6809CPU.State, _ board: MBXConsole) {
        switch r.pc {
        case Firmware.firstCommand, Firmware.nextCommand, Firmware.commandsDone:
            finishCommand()
        case Firmware.dispatch, Firmware.firstDispatch:
            command = Self.command(at: r)
        case Firmware.field:
            fields.append((Int(r.b), 0))
            bitsLeft = Int(r.b)
        case Firmware.bit:
            let bit = Int(r.a & 1)
            if (command == nil) {
                code += "\(bit)"
            }
            else if (bitsLeft > 0) {
                fields[fields.count - 1].value = fields[fields.count - 1].value << 1 | bit
                bitsLeft -= 1
            }
        case Firmware.send:
            send(board.peek(r.y), at: r.y, board)
        case Firmware.queueJoystick:
            joystickChannels[UInt16(board.peek(0x3809)) << 8 | UInt16(board.peek(0x380a))] = Int(r.x)
        default:
            startCommand()
            answer = []
            joystickChannels = [:]
            append(.event, "Firmware started over", "")
        }
    }

    private func startCommand() {
        command = nil
        code = ""
        fields = []
        bitsLeft = 0
    }

    private func finishCommand() {
        // Every poll ends with End, so it isn't logged
        if let command, command != 0 {
            let detail = detail(of: command)
            let data = fields.map { $0.width > 4 ? String(format: ">%02X", $0.value) : String(format: ">%X", $0.value) }
            append(.toMBX, Self.commandNames[command] + (detail.isEmpty ? "" : ": " + detail), ([code] + data).joined(separator: " "))
        }
        startCommand()
    }

    private func detail(of command: Int) -> String {
        let v = fields.map(\.value)
        func address() -> String { v.count >= 2 ? String(format: ">%04X", v[0] << 8 | v[1]) : "" }
        switch command {
        case 1 where v.count == 1: return "every \(v[0] & 0x7f) polls" + ((v[0] & 0x80) != 0 ? ", two keys" : "")
        case 2 where v.count == 2: return String(format: "channels >%02X, %d a poll", v[0], v[1] & 0x0f)
        case 3, 4, 5, 10, 12, 24, 25: return v.first.map(String.init) ?? ""
        case 7 where v.count >= 2: return "group \(v[0]), words " + v[2...].map(String.init).joined(separator: " ")
        case 11, 26: return v.first.map { "group \($0)" } ?? ""
        case 14, 20: return address()
        case 16: return "\(v.count) bytes"
        case 17 where v.count == 1: return "buffer \(v[0] >> 6), \(v[0] & 0x3f) bytes"
        case 18 where v.count == 3:
            memoryCount = v[2]
            return "\(v[2]) bytes at \(address())"
        case 19 where v.count >= 3: return "\(v[2]) bytes at \(address())"
        default: return ""
        }
    }

    /// An answer is a byte with its number in bits 0 to 3 and a flag in bit 4, then its data.
    private func send(_ byte: UInt8, at address: UInt16, _ board: MBXConsole) {
        answer.append(byte)
        if (answer.count == 1) {
            let hasFlag = (byte & 0x10) != 0
            switch byte & 0x0f {
            case 0x1: answerLength = board.peek(0x3833) != 0 ? 3 : 2
            case 0x2: answerLength = 1 + Int(board.peek(0x3873))
            case 0x3: answerLength = 2
            case 0x4: answerLength = hasFlag ? 1 : 2
            case 0x9: answerLength = hasFlag ? 1 : 3
            case 0xd: answerLength = 1 + memoryCount
            case 0xf: answerLength = 6
            default: answerLength = 1
            }
            isIdle = true
        }
        else if (answer[0] & 0x0f == 2) {
            isIdle = isIdleJoystick(byte, channel: joystickChannels.removeValue(forKey: address)) && isIdle
        }
        else if (byte != 0) {
            isIdle = false
        }
        guard (answer.count >= answerLength) else {
            return
        }
        let number = Int(answer[0] & 0x0f)
        if (number != 0 && !(ignoresIdle && isIdle && (number == 1 || number == 2))) {
            let detail = answerDetail(number, hasFlag: (answer[0] & 0x10) != 0, Array(answer.dropFirst()))
            append(.toTI, Self.answerNames[number] + (detail.isEmpty ? "" : ": " + detail),
                   answer.map { ">" + $0.hex() }.joined(separator: " "), isJoystick: number == 2)
        }
        answer = []
    }

    /// Centered sticks (within the firmware's own tolerance) and no buttons. A knob stays where it's
    /// turned, so it's idle when it hasn't moved. An unknown channel isn't idle.
    private func isIdleJoystick(_ value: UInt8, channel: Int?) -> Bool {
        guard let channel else {
            return false
        }
        switch channel & 3 {
        case 2:
            defer { lastKnobs[channel] = value }
            return lastKnobs[channel] == value
        case 3: return value == 0
        default: return (0x7e...0x82).contains(value)
        }
    }

    private func answerDetail(_ number: Int, hasFlag: Bool, _ data: [UInt8]) -> String {
        switch number {
        case 1: return data.map { $0 == 0 ? "none" : Self.keyName(Int($0 & 0x3f)) }.joined(separator: ", ")
        case 2: return data.map { ">" + $0.hex() }.joined(separator: " ")
        case 3: return "\(data[0])"
        case 4: return hasFlag ? "failed" : "\(data[0])"
        case 5, 6, 8: return hasFlag ? "failed" : "done"
        case 7: return hasFlag ? "wasn't listening" : "done"
        case 9: return hasFlag ? "no word" : "word \(data[0]), certainty \(data[1])"
        case 10: return hasFlag ? "started" : "ended"
        case 11: return hasFlag ? "full" : "has room"
        case 12: return hasFlag ? "on" : "off"
        case 14: return hasFlag ? "here" : "not here"
        default: return ""
        }
    }

    static func keyName(_ code: Int) -> String { code < MBX.topRow.count ? MBX.topRow[code] : "key \(code)" }

    private func append(_ direction: Direction, _ text: String, _ raw: String, isJoystick: Bool = false) {
        sequence += 1
        let time = Double(DispatchTime.now().uptimeNanoseconds &- startTime) / 1e6
        let entry = Entry(sequence: sequence, time: time, direction: direction, isJoystick: isJoystick, text: text, raw: raw)
        if (entries.count < Self.capacity) {
            entries.append(entry)
        }
        else {
            entries[next] = entry
            next = (next + 1) % Self.capacity
        }
    }
}
