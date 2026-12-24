//
//  DebugOpcodes.swift
//  TiMac
//

import AppKit

/// Classic99's debug opcodes (its manual, 7.9), which do nothing on a real TMS9900:
///
///     0110 c99_norm  normal speed          0113 c99_brk   breakpoint
///     0111 c99_ovrd  maximum speed         0114 c99_quit  quit the emulator
///     0112 c99_smax  maximum speed         012r c99_dbg   print register r
///
/// c99_dbg is followed by a JMP over its last word, the address of a printf format. Only the
/// opcode itself runs here: the JMP then skips the address, as on real hardware.
///
/// Off by default, when they're the invalid instructions they always were.
final class DebugOpcodes {
    static let shared = DebugOpcodes()
    static let enabledKey = "DebugOpcodes"
    static let capacity = 1000
    static let maxFormatLength = 127

    /// Read on the CPU thread for each invalid instruction.
    var isOn = UserDefaults.standard.bool(forKey: enabledKey)

    private let lock = NSLock()
    private var messages: [String] = []

    var log: [String] { lock.withLock { messages } }

    func clear() { lock.withLock { messages = [] } }

    private func add(_ message: String) {
        lock.withLock {
            messages.append(message)
            if (messages.count > Self.capacity) { messages.removeFirst(messages.count - Self.capacity) }
        }
    }

    static func name(_ opcode: UInt16) -> String? {
        switch opcode {
        case 0x0110: "c99_norm"
        case 0x0111: "c99_ovrd"
        case 0x0112: "c99_smax"
        case 0x0113: "c99_brk"
        case 0x0114: "c99_quit"
        case 0x0120...0x012f: "c99_dbg R\(opcode & 0x0f)"
        default: nil
        }
    }

    /// CPU thread, with its lock held.
    func execute(_ opcode: UInt16, at address: UInt16, cpu: TMS9900CPU) {
        switch opcode {
        case 0x0110: setSpeed(.normal)
        case 0x0111, 0x0112: setSpeed(.maximum)
        case 0x0113: Breakpoints.shared.debugOpcode()
        case 0x0114: DispatchQueue.main.async { NSApp.terminate(nil) }
        default:
            let read = { cpu.memory.readByte($0, ignoreSideEffects: true) }
            let format = UInt16(read(address &+ 4)) << 8 | UInt16(read(address &+ 5))
            var bytes: [UInt8] = []
            while bytes.count < Self.maxFormatLength, case let byte = read(format &+ UInt16(bytes.count)), byte != 0 {
                bytes.append(byte)
            }
            add(Self.format(bytes, cpu.readRegister(UInt(opcode & 0x0f), instruction: nil, ignoreSideEffects: true)))
        }
    }

    private func setSpeed(_ speed: CPUSpeed) {
        SettingsModel.setCPUSpeed(speed)
        DispatchQueue.main.async { UserDefaults.standard.set(speed.rawValue, forKey: SettingsModel.cpuSpeed) }
    }

    /// printf with one 16-bit argument: %d, %u, %x, %X and %c, with flags and a width; %% is a
    /// percent sign, and anything else prints as it is. The format is the program's, so it never
    /// reaches a real printf.
    static func format(_ format: [UInt8], _ value: UInt16) -> String {
        let text = String(decoding: format.map { $0 < 0x80 ? $0 : 0x3f }, as: UTF8.self)
        var result = ""
        var rest = text[...]
        while let percent = rest.firstIndex(of: "%") {
            result += rest[..<percent]
            rest = rest[percent...]
            guard let match = rest.prefixMatch(of: /%([-+ 0#]*)([0-9]{0,2})(?:\.[0-9]+)?[hl]*([%duxXc])/) else {
                result += "%"
                rest = rest.dropFirst()
                continue
            }
            let flags = match.1, width = Int(match.2) ?? 0
            var digits: String
            switch match.3 {
            case "%": digits = "%"
            case "d":
                digits = String(Int16(bitPattern: value).magnitude)
                let sign = Int16(bitPattern: value) < 0 ? "-" : flags.contains("+") ? "+" : flags.contains(" ") ? " " : ""
                if (flags.contains("0") && !flags.contains("-")) {
                    digits = String(repeating: "0", count: max(0, width - sign.count - digits.count)) + digits
                }
                digits = sign + digits
            case "u": digits = String(value)
            case "c": digits = String(UnicodeScalar(UInt8(value & 0x7f)))
            default: digits = (flags.contains("#") ? "0" + match.3 : "") + String(value, radix: 16, uppercase: match.3 == "X")
            }
            let isZeroFilled = flags.contains("0") && !flags.contains("-") && match.3 != "c" && match.3 != "%"
            let fill = String(repeating: isZeroFilled ? "0" : " ", count: max(0, width - digits.count))
            result += flags.contains("-") ? digits + fill : fill + digits
            rest = rest[match.range.upperBound...]
        }
        return result + rest
    }
}
