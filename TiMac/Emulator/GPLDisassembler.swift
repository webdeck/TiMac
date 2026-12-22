//
//  GPLDisassembler.swift
//  TiMac
//
//  Decode-only disassembler for GPL, the console's GROM bytecode, for the GROM Explorer and the
//  Module Explorer's GROM banks. Output follows TI's own GPL assembler: CPU operands are offsets
//  from >8300 (`@>CE`, `*>72`, `@>02(>06)`), VDP operands are `RAM(...)`, and MOVE reads
//  `MOVE n FROM src TO dst`. Two-operand instructions print source first, as written in source,
//  though the destination comes first in the bytes.
//
//  MOVE's opcode bits 001RVCIN: N count is a 2-byte immediate (else an operand); R=0 destination
//  is a 2-byte GROM address; V destination is a VDP register; C source is an operand; I source is
//  a 2-byte GROM address indexed by a CPU RAM byte; neither C nor I: a 2-byte GROM address.
//
//  Operand bytes: `0aaaaaaa` is CPU >8300+a. Otherwise `1XVIhhhh` + a low byte: X indexed (an
//  index byte follows), V VDP RAM, I indirect through CPU RAM, hhhh the high bits of the address,
//  or >F for a full 2-byte address after it.
//
//  FMT's operands are a small language of their own. Each one gets its own line, indented, up
//  to the >FB that ends the FMT; an >FB inside a repeat closes the repeat and is followed by
//  the GROM address of the repeat's body.
//

import Foundation


enum GPLDisassembler {
    struct Line: Equatable, Identifiable {
        let address: UInt16
        let bytes: [UInt8]
        let text: String
        var id: UInt16 { address }
    }

    /// Disassembles `count` lines from `start`. `read` returns the GROM byte at an address,
    /// `symbol` the name to show for an operand of the instruction at an address.
    static func disassemble(from start: UInt16, count: Int, symbol: (UInt16, GPLOperandUse, UInt16) -> String? = { _, _, _ in nil },
                            read: (UInt16) -> UInt8) -> [Line] {
        var lines: [Line] = []
        var address = start
        // Open FMT repeats plus one while inside an FMT, else nil
        var fmtDepth: Int? = nil
        for _ in 0..<count {
            let line = decode(at: address, fmtDepth: &fmtDepth, symbol: symbol, read: read)
            lines.append(line)
            address = address &+ UInt16(line.bytes.count)
        }
        return lines
    }

    private static let format1 = ["ADD", "SUB", "MUL", "DIV", "AND", "OR", "XOR", "ST",
                                  "EX", "CH", "CHE", "CGT", "CGE", "CEQ", "CLOG", "SRA",
                                  "SLL", "SRL", "SRC", "COINC", "", "I/O", "SWGR", ""]
    private static let format6 = ["ABS", "NEG", "INV", "CLR", "FETCH", "CASE", "PUSH", "CZ",
                                  "INC", "DEC", "INCT", "DECT"]
    private static let group0: [Int: String] = [0x00: "RTN", 0x01: "RTNC", 0x03: "SCAN", 0x09: "H", 0x0a: "GT",
                                                0x0b: "EXIT", 0x0c: "CARRY", 0x0d: "OVF", 0x10: "CONT",
                                                0x11: "EXEC", 0x12: "RTNB", 0x13: "RTGR"]
    private static let group0Immediate: [Int: String] = [0x02: "RAND", 0x04: "BACK", 0x07: "ALL", 0x0e: "PARSE", 0x0f: "XML"]

    private static func decode(at address: UInt16, fmtDepth: inout Int?, symbol: (UInt16, GPLOperandUse, UInt16) -> String?,
                               read: (UInt16) -> UInt8) -> Line {
        var bytes: [UInt8] = []
        func next() -> UInt8 {
            let byte = read(address &+ UInt16(bytes.count))
            bytes.append(byte)
            return byte
        }
        func next16() -> UInt16 { UInt16(next()) << 8 | UInt16(next()) }
        func ram(_ value: UInt16) -> String { symbol(value, .ram, address) ?? ">" + hex(value) }
        func grom(_ value: UInt16) -> String { symbol(value, .grom, address) ?? ">" + hex4(value) }
        func immediate(double: Bool) -> String {
            let value = double ? next16() : UInt16(next())
            return symbol(value, .number, address) ?? ">" + (double ? hex4(value) : hex(value))
        }
        /// CPU RAM as an offset from >8300; the screen pointers by their names.
        func cpuName(_ offset: UInt16) -> String {
            switch offset {
            case 0x7d: return "CB"
            case 0x7e: return "YPT"
            case 0x7f: return "XPT"
            default: return "@" + ram(offset)
            }
        }

        /// A GS or GD operand.
        func operand() -> String {
            let first = next()
            guard first & 0x80 != 0 else {
                return cpuName(UInt16(first))
            }
            let nibble = UInt16(first & 0x0f)
            let target = (nibble == 0x0f) ? next16() : (nibble << 8 | UInt16(next()))
            let index = (first & 0x40 != 0) ? "(" + ram(UInt16(next())) + ")" : ""
            let indirect = (first & 0x10 != 0)
            if (first & 0x20 != 0) {
                return "RAM(" + (indirect ? "@" : "") + ram(target) + index + ")"
            }
            return (indirect ? "*" : "@") + ram(target) + index
        }

        let op = Int(next())

        if var depth = fmtDepth {
            let outerDepth = depth
            let n = (op & 0x1f) + 1
            let count = n == 1 ? "" : "\(n)"
            let text: String
            switch op {
            case 0x00...0x3f:
                let data = (0..<n).map { _ in next() }
                let quote = op < 0x20 ? "'" : "\""
                text = quote + fmtData(data) + quote
            case 0x40...0x7f:
                let quote = op < 0x60 ? "'" : "\""
                text = count + quote + ">" + hex2(next()) + quote
            case 0x80...0x9f: text = "\(n)<"
            case 0xa0...0xbf: text = "\(n)^"
            case 0xc0...0xdf:
                text = "\(n)("
                depth += 1
            case 0xe0...0xfa: text = count + "'" + operand() + "'"
            case 0xfb:
                if (depth > 0) {
                    text = ")"
                    _ = next16()  // the repeat body's address
                    depth -= 1
                } else {
                    text = "FEND"
                    fmtDepth = nil
                    return Line(address: address, bytes: bytes, text: "  " + text)
                }
            case 0xfc: text = "BIAS=>" + hex2(next())
            case 0xfd: text = "BIAS=" + operand()
            case 0xfe: text = "YPT=>" + hex2(next())
            default: text = "XPT=>" + hex2(next())
            }
            fmtDepth = depth
            // A repeat's own lines sit at the outer level, its body one deeper
            return Line(address: address, bytes: bytes, text: "  " + String(repeating: "  ", count: min(depth, outerDepth, 6)) + text)
        }

        var text: String
        switch op {
        case 0xa0...0xff:
            let group = (op - 0xa0) >> 2
            let name = format1[group]
            if (name.isEmpty) {
                text = data(op)
                break
            }
            let isDouble = (op & 1 != 0)
            // COINC, I/O and SWGR have no single-byte form to tell apart
            let mnemonic = (isDouble && group < 19) ? "D" + name : name
            let destination = operand()
            let source = (op & 2 != 0) ? immediate(double: isDouble) : operand()
            text = fmt(mnemonic, source + "," + destination)
        case 0x80...0x9f:
            let group = (op - 0x80) >> 1
            guard group < format6.count else {
                text = data(op)
                break
            }
            text = fmt((op & 1 != 0 ? "D" : "") + format6[group], operand())
        case 0x40...0x7f:
            let target = (address & 0xe000) | UInt16(op & 0x1f) << 8 | UInt16(next())
            text = fmt(op < 0x60 ? "BR" : "BS", grom(target))
        case 0x20...0x3f:
            let countText = (op & 0x01 != 0) ? immediate(double: true) : operand()
            let destination: String
            if (op & 0x10 == 0) {
                destination = "ROM(" + grom(next16()) + ")"
            } else if (op & 0x08 != 0) {
                destination = "VDP(\(next()))"
            } else {
                destination = operand()
            }
            let source: String
            if (op & 0x04 != 0) {
                source = operand()
            } else if (op & 0x02 != 0) {
                // A GROM address indexed by a CPU RAM byte; the source writes base 0 as ROM(@>xx)
                let base = next16()
                let index = ram(UInt16(next()))
                source = base == 0 ? "ROM(@" + index + ")" : "ROM(" + grom(base) + "(" + index + "))"
            } else {
                source = "ROM(" + grom(next16()) + ")"
            }
            text = fmt("MOVE", countText + " FROM " + source + " TO " + destination)
        case 0x05, 0x06:
            text = fmt(op == 0x05 ? "B" : "CALL", grom(next16()))
        case 0x08:
            text = "FMT"
            fmtDepth = 0
        default:
            if let name = group0[op] {
                text = name
            } else if let name = group0Immediate[op] {
                text = fmt(name, immediate(double: false))
            } else {
                text = data(op)
            }
        }
        return Line(address: address, bytes: bytes, text: text)
    }

    /// FMT text: `:TEXT:` when every byte is a printable character, else hex bytes.
    private static func fmtData(_ data: [UInt8]) -> String {
        if data.allSatisfy({ (0x20...0x7e).contains($0) && $0 != 0x3a && $0 != 0x27 && $0 != 0x22 }) {
            return ":" + String(decoding: data, as: UTF8.self) + ":"
        }
        return data.map { ">" + hex2($0) }.joined(separator: ",")
    }

    private static func fmt(_ name: String, _ args: String) -> String {
        name + String(repeating: " ", count: max(1, 5 - name.count)) + args
    }

    private static func data(_ op: Int) -> String { "DATA >" + hex2(UInt8(op)) }
    private static func hex2(_ value: UInt8) -> String { String(format: "%02X", value) }
    private static func hex4(_ value: UInt16) -> String { String(format: "%04X", value) }
    /// At least two digits, as many as the value needs.
    private static func hex(_ value: UInt16) -> String { String(format: "%02X", value) }
}
