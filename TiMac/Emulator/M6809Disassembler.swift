//
//  M6809Disassembler.swift
//  TiMac
//
//  6809 disassembler for the MBX's firmware, in TI-style hex (>E1F0). Undocumented opcodes are
//  bytes, as long as `M6809CPU` takes them to be.
//

import Foundation

enum M6809Disassembler {
    struct Line: Equatable {
        let address: UInt16
        let bytes: [UInt8]
        let text: String
    }

    private enum Operand { case immediate8, immediate16, direct, indexed, extended }

    private static let modify = ["NEG", nil, nil, "COM", "LSR", nil, "ROR", "ASR", "ASL", "ROL", "DEC", nil, "INC", "TST", "JMP", "CLR"]
    private static let branches = ["RA", "RN", "HI", "LS", "CC", "CS", "NE", "EQ", "VC", "VS", "PL", "MI", "GE", "LT", "GT", "LE"]
    private static let accumulatorA = ["SUBA", "CMPA", "SBCA", "SUBD", "ANDA", "BITA", "LDA", "STA",
                                       "EORA", "ADCA", "ORA", "ADDA", "CMPX", "JSR", "LDX", "STX"]
    private static let accumulatorB = ["SUBB", "CMPB", "SBCB", "ADDD", "ANDB", "BITB", "LDB", "STB",
                                       "EORB", "ADCB", "ORB", "ADDB", "LDD", "STD", "LDU", "STU"]
    private static let registers = ["D", "X", "Y", "U", "S", "PC", "?", "?", "A", "B", "CC", "DP", "?", "?", "?", "?"]

    /// BSR, LBSR, JSR, SWI, SWI2 and SWI3
    static func isCall(at address: UInt16, read: (UInt16) -> UInt8) -> Bool {
        switch read(address) {
        case 0x17, 0x3f, 0x8d, 0x9d, 0xad, 0xbd: return true
        case 0x10, 0x11: return read(address &+ 1) == 0x3f
        default: return false
        }
    }

    static func disassemble(from start: UInt16, count: Int, read: (UInt16) -> UInt8) -> [Line] {
        var address = start
        return (0..<count).map { _ in
            let line = line(at: address, read: read)
            address &+= UInt16(line.bytes.count)
            return line
        }
    }

    static func line(at address: UInt16, read: (UInt16) -> UInt8) -> Line {
        var bytes: [UInt8] = []
        func next() -> UInt8 {
            let value = read(address &+ UInt16(bytes.count))
            bytes.append(value)
            return value
        }
        func next16() -> UInt16 {
            let high = next()
            return UInt16(high) << 8 | UInt16(next())
        }
        func target(_ offset: UInt16) -> String { hex(address &+ UInt16(bytes.count) &+ offset) }
        func operand(_ kind: Operand) -> String {
            switch kind {
            case .immediate8: return "#" + hex(next())
            case .immediate16: return "#" + hex(next16())
            case .direct: return "<" + hex(next())
            case .extended: return hex(next16())
            case .indexed: return indexed()
            }
        }
        func indexed() -> String {
            let post = next()
            let base = ["X", "Y", "U", "S"][Int(post >> 5) & 3]
            if ((post & 0x80) == 0) {
                let offset = Int(post & 0x1f)
                return signedHex(offset >= 16 ? offset - 32 : offset, digits: 2) + "," + base
            }
            let text: String
            switch post & 0x0f {
            case 0x0: text = ",\(base)+"
            case 0x1: text = ",\(base)++"
            case 0x2: text = ",-\(base)"
            case 0x3: text = ",--\(base)"
            case 0x4: text = ",\(base)"
            case 0x5: text = "B,\(base)"
            case 0x6: text = "A,\(base)"
            case 0x8: text = signedHex(Int(Int8(bitPattern: next())), digits: 2) + "," + base
            case 0x9: text = signedHex(Int(Int16(bitPattern: next16())), digits: 4) + "," + base
            case 0xb: text = "D,\(base)"
            case 0xc:
                let offset = signed(next())
                text = target(offset) + ",PCR"
            case 0xd:
                let offset = next16()
                text = target(offset) + ",PCR"
            case 0xf: text = hex(next16())
            default: text = "?"
            }
            return (post & 0x10) != 0 ? "[\(text)]" : text
        }
        func stackList(_ other: String) -> String {
            let mask = next()
            return zip(["CC", "A", "B", "DP", "X", "Y", other, "PC"], 0..<8)
                .filter { (mask & (1 << $0.1)) != 0 }.map(\.0).joined(separator: ",")
        }
        func registerPair() -> String {
            let post = next()
            return registers[Int(post >> 4)] + "," + registers[Int(post & 0x0f)]
        }
        func mode(_ opcode: UInt8, is16: Bool) -> Operand {
            switch (opcode >> 4) & 3 {
            case 0: return is16 ? .immediate16 : .immediate8
            case 1: return .direct
            case 2: return .indexed
            default: return .extended
            }
        }
        /// nil: undocumented
        func decode() -> (String, String)? {
            let opcode = next()
            let low = Int(opcode & 0x0f)
            switch opcode {
            case 0x10, 0x11:
                return decodePrefixed(opcode)
            case 0x12: return ("NOP", "")
            case 0x13: return ("SYNC", "")
            case 0x16, 0x17:
                let offset = next16()
                return (opcode == 0x16 ? "LBRA" : "LBSR", target(offset))
            case 0x19: return ("DAA", "")
            case 0x1a: return ("ORCC", operand(.immediate8))
            case 0x1c: return ("ANDCC", operand(.immediate8))
            case 0x1d: return ("SEX", "")
            case 0x1e: return ("EXG", registerPair())
            case 0x1f: return ("TFR", registerPair())
            case 0x20...0x2f:
                let offset = signed(next())
                return ("B" + branches[low], target(offset))
            case 0x30...0x33: return (["LEAX", "LEAY", "LEAS", "LEAU"][low], indexed())
            case 0x34: return ("PSHS", stackList("U"))
            case 0x35: return ("PULS", stackList("U"))
            case 0x36: return ("PSHU", stackList("S"))
            case 0x37: return ("PULU", stackList("S"))
            case 0x39: return ("RTS", "")
            case 0x3a: return ("ABX", "")
            case 0x3b: return ("RTI", "")
            case 0x3c: return ("CWAI", operand(.immediate8))
            case 0x3d: return ("MUL", "")
            case 0x3f: return ("SWI", "")
            case 0x00...0x0f, 0x60...0x7f:
                guard let name = modify[low] else { return nil }
                return (name, operand(opcode < 0x10 ? .direct : (opcode < 0x70 ? .indexed : .extended)))
            case 0x40...0x5f:
                guard low != 0x0e, let name = modify[low] else { return nil }
                return (name + (opcode < 0x50 ? "A" : "B"), "")
            case 0x8d:
                let offset = signed(next())
                return ("BSR", target(offset))
            case 0x87, 0x8f, 0xc7, 0xcd, 0xcf: return nil       // store immediate
            case 0x80...0xff:
                let usesB = (opcode & 0x40) != 0
                return ((usesB ? accumulatorB : accumulatorA)[low], operand(mode(opcode, is16: low == 3 || low >= 0x0c)))
            default: return nil
            }
        }
        func decodePrefixed(_ prefix: UInt8) -> (String, String)? {
            let opcode = next()
            if (prefix == 0x10 && (opcode >> 4) == 2) {
                let offset = next16()
                return ("LB" + branches[Int(opcode & 0x0f)], target(offset))
            }
            if (opcode == 0x3f) { return (prefix == 0x10 ? "SWI2" : "SWI3", "") }
            guard (opcode >= 0x80) else { return nil }
            let isImmediate = (opcode & 0x30) == 0
            let name: String
            switch (prefix, opcode & 0xcf) {
            case (0x10, 0x83): name = "CMPD"
            case (0x10, 0x8c): name = "CMPY"
            case (0x11, 0x83): name = "CMPU"
            case (0x11, 0x8c): name = "CMPS"
            case (0x10, 0x8e): name = "LDY"
            case (0x10, 0xce): name = "LDS"
            case (0x10, 0x8f) where !isImmediate: name = "STY"
            case (0x10, 0xcf) where !isImmediate: name = "STS"
            default: return nil
            }
            return (name, operand(mode(opcode, is16: true)))
        }

        guard let (name, operands) = decode() else {
            return Line(address: address, bytes: bytes, text: "BYTE  " + bytes.map { hex($0) }.joined(separator: ","))
        }
        let text = operands.isEmpty ? name : name.padding(toLength: 6, withPad: " ", startingAt: 0) + operands
        return Line(address: address, bytes: bytes, text: text)
    }

    private static func signed(_ value: UInt8) -> UInt16 { UInt16(bitPattern: Int16(Int8(bitPattern: value))) }
    private static func hex(_ value: UInt8) -> String { String(format: ">%02X", value) }
    private static func hex(_ value: UInt16) -> String { String(format: ">%04X", value) }
    private static func signedHex(_ value: Int, digits: Int) -> String {
        (value < 0 ? "-" : "") + String(format: ">%0\(digits)X", abs(value))
    }
}
