//
//  SpeechLog.swift
//  TiMac
//
//  The Speech Explorer's log: each command written to the speech synthesizer (>9400), the
//  Speak External bytes (consecutive ones grouped into one entry), and each frame the chip
//  parses. Recorded only between Record and Stop, so the CPU and audio threads pay one Bool
//  test otherwise.
//

import Foundation

final class SpeechLog {
    static let shared = SpeechLog()
    static let capacity = 10_000
    /// External bytes shown in one entry before it's closed
    static let maxGroupedBytes = 16

    enum Kind: Equatable {
        case command
        case externalBytes
        case frame
    }

    struct Entry: Equatable, Identifiable {
        var sequence: Int
        /// Milliseconds since Record
        var time: Double
        var kind: Kind
        /// nil: a frame, or a Speech Explorer action
        var pc: UInt16?
        var isExplorer = false
        var text: String
        /// Speak External: the bytes so far
        var bytes: [UInt8] = []

        var id: Int { sequence }
    }

    /// Read without the lock: a stale value only records or skips one more entry.
    private(set) var isRecording = false

    private let lock = NSLock()
    private var entries: [Entry] = []
    private var next = 0
    private var sequence = 0
    /// Entries changed since Clear, including grouped bytes added to the last one: the explorer
    /// copies the entries only when this moves
    private var changes = 0
    private var startTime: UInt64 = 0

    func start() {
        lock.withLock {
            startTime = DispatchTime.now().uptimeNanoseconds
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
            changes = 0
            startTime = DispatchTime.now().uptimeNanoseconds
        }
    }

    func snapshot() -> (entries: [Entry], total: Int) {
        lock.withLock {
            let ordered = (entries.count < Self.capacity) ? entries : Array(entries[next...] + entries[..<next])
            return (ordered, sequence)
        }
    }

    var total: Int {
        lock.withLock { sequence }
    }

    var changeCount: Int {
        lock.withLock { changes }
    }

    /// A write to >9400 (or the explorer's Speak, with `pc` nil and `isExplorer`).
    func recordWrite(pc: UInt16?, isExplorer: Bool = false, byte: UInt8, result: SpeechWrite) {
        // Outside `lock`: the word lookup takes the speech chip's lock, which holds this one
        // while it records frames
        var commandText = ""
        if case .command(let code, let value, let readByte) = result {
            commandText = Self.commandText(byte: byte, code: code, value: value, readByte: readByte)
        }
        lock.withLock {
            guard isRecording else { return }
            switch result {
            case .externalByte(let data):
                // Grouped with the previous entry while it's external bytes and not full
                let last = (entries.count < Self.capacity) ? entries.count - 1 : (next + Self.capacity - 1) % Self.capacity
                if last >= 0, last < entries.count, entries[last].kind == .externalBytes,
                   entries[last].bytes.count < Self.maxGroupedBytes {
                    entries[last].bytes.append(data)
                    entries[last].text = Self.bytesText(entries[last].bytes)
                    changes += 1
                    return
                }
                append(Entry(sequence: 0, time: 0, kind: .externalBytes, pc: pc, isExplorer: isExplorer,
                             text: Self.bytesText([data]), bytes: [data]))
            case .command:
                append(Entry(sequence: 0, time: 0, kind: .command, pc: pc, isExplorer: isExplorer, text: commandText))
            }
        }
    }

    /// A frame parsed, on the audio thread.
    func recordFrame(type: SpeechFrameType, energy: Int, pitch: Int, k: [Int]) {
        lock.withLock {
            guard isRecording else { return }
            var text = "Frame \(type.rawValue)"
            if type != .stop && type != .fifoEmpty {
                text += ": E \(energy)"
                if type != .silence {
                    text += " P \(pitch)"
                }
                if !k.isEmpty {
                    text += " K " + k.map(String.init).joined(separator: " ")
                }
            }
            append(Entry(sequence: 0, time: 0, kind: .frame, pc: nil, text: text))
        }
    }

    /// Under `lock`.
    private func append(_ entry: Entry) {
        var entry = entry
        sequence += 1
        changes += 1
        entry.sequence = sequence
        entry.time = Double(DispatchTime.now().uptimeNanoseconds &- startTime) / 1e6
        if (entries.count < Self.capacity) {
            entries.append(entry)
        } else {
            entries[next] = entry
            next = (next + 1) % Self.capacity
        }
    }

    static func bytesText(_ bytes: [UInt8]) -> String {
        "Speak External data, \(bytes.count) byte\(bytes.count == 1 ? "" : "s"): " +
            bytes.map { String(format: "%02X", $0) }.joined(separator: " ")
    }

    /// "Speak at VSM >351A (HELLO)", "Load Address nibble >A", "Read Byte -> >AA"
    static func commandText(byte: UInt8, code: Int, value: Int, readByte: UInt8?) -> String {
        let name = TMS5220Speech.commandNames[code] ?? "?"
        switch code {
        case 4:
            return "Load Address nibble >\(String(value, radix: 16, uppercase: true))"
        case 5:
            let word = TMS5220Speech.shared.words(at: value).map { " (\($0))" } ?? ""
            return String(format: "Speak at VSM >%04X", value) + word
        case 1:
            return readByte.map { "Read Byte -> >" + String(format: "%02X", $0) } ?? "Read Byte (waits for speech to end)"
        default:
            return name + String(format: " (>%02X)", byte)
        }
    }
}
