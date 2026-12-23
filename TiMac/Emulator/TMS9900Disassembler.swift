//
//  TMS9900Disassembler.swift
//  TiMac
//
//  Decode-only TMS9900 disassembler over any word source, for the F18A GPU in the VDP
//  Explorer. `TMS9900Instruction` can't do this: it decodes through a live TMS9900CPU.
//  The Memory Explorer uses it with `f18a: false`, so the GPU opcodes show as DATA there.
//  With `f18a` it also knows the GPU's own opcodes (pico9918-core gpu/tms9900.c):
//  RET >0C00, CALL >0C80, PUSH >0D00, SLC >0E00, POP >0F00, and PIX in XOP's place (>2C00).
//

import Foundation


enum TMS9900Disassembler {
    /// The CPU is a TMS9995 (`Console.select`), so LST, LWP, DIVS and MPYS are instructions too
    static var hasTMS9995 = false

    struct Line: Equatable, Identifiable {
        let address: UInt16
        let words: [UInt16]
        let text: String
        var id: UInt16 { address }
    }

    /// What an operand's word is: surely an address (@>8C02, a jump), or maybe a number (an immediate, @>0002(R1))
    enum OperandUse {
        case address, number
    }

    /// Disassembles `count` instructions from `start`. `read` returns the word at an even address,
    /// `symbol` the name to show for an operand of the instruction at an address.
    static func disassemble(from start: UInt16, count: Int, f18a: Bool = true,
                            symbol: (UInt16, OperandUse, UInt16) -> String? = { _, _, _ in nil }, read: (UInt16) -> UInt16) -> [Line] {
        var lines: [Line] = []
        var address = start & 0xfffe
        for _ in 0..<count {
            let line = decode(at: address, f18a: f18a, symbol: symbol, read: read)
            lines.append(line)
            address = address &+ UInt16(line.words.count * 2)
        }
        return lines
    }

    static func decode(at address: UInt16, f18a: Bool = true,
                       symbol: (UInt16, OperandUse, UInt16) -> String? = { _, _, _ in nil }, read: (UInt16) -> UInt16) -> Line {
        var words = [read(address)]
        let op = words[0]
        // Next word of the instruction (immediate or symbolic address)
        func next() -> UInt16 {
            let word = read(address &+ UInt16(words.count * 2))
            words.append(word)
            return word
        }
        func name(_ value: UInt16, _ use: OperandUse) -> String { symbol(value, use, address) ?? ">" + hex(value) }
        func operand(_ t: UInt16, _ r: UInt16) -> String {
            switch t {
            case 0: return "R\(r)"
            case 1: return "*R\(r)"
            case 2:
                let a = name(next(), r == 0 ? .address : .number)
                return r == 0 ? "@" + a : "@\(a)(R\(r))"
            default: return "*R\(r)+"
            }
        }
        func src() -> String { operand((op >> 4) & 3, op & 15) }
        func dst() -> String { operand((op >> 10) & 3, (op >> 6) & 15) }
        func fmt(_ name: String, _ args: String = "") -> String {
            args.isEmpty ? name : name.padding(toLength: 5, withPad: " ", startingAt: 0) + args
        }

        var text: String
        switch op {
        case 0x4000...0xffff:
            let names = ["SZC", "SZCB", "S", "SB", "C", "CB", "A", "AB", "MOV", "MOVB", "SOC", "SOCB"]
            let s = src()
            text = fmt(names[Int(op >> 12) - 4], s + "," + dst())
        case 0x2000...0x3fff:
            let group = Int((op >> 10) & 7)
            let reg = (op >> 6) & 15
            let s = src()
            switch group {
            case 3 where f18a: text = fmt("PIX", s + ",R\(reg)")
            case 3: text = fmt("XOP", s + ",\(reg)")
            case 4, 5: text = fmt(group == 4 ? "LDCR" : "STCR", s + ",\(reg == 0 ? 16 : reg)")
            default: text = fmt(["COC", "CZC", "XOR", "", "", "", "MPY", "DIV"][group], s + ",R\(reg)")
            }
        case 0x1000...0x1fff:
            let names = ["JMP", "JLT", "JLE", "JEQ", "JHE", "JGT", "JNE", "JNC", "JOC", "JNO", "JL", "JH", "JOP", "SBO", "SBZ", "TB"]
            let sub = Int((op >> 8) & 15)
            let disp = Int(Int8(bitPattern: UInt8(op & 0xff)))
            if (sub >= 13) {
                text = fmt(names[sub], "\(disp)")
            } else {
                text = fmt(names[sub], name(address &+ 2 &+ UInt16(bitPattern: Int16(disp * 2)), .address))
            }
        case 0x0800...0x0bff,
             0x0e00...0x0eff where f18a:
            let sub = Int((op >> 8) & 15)
            let name = sub == 0xe ? "SLC" : ["SRA", "SRL", "SLA", "SRC"][sub - 8]
            let count = (op >> 4) & 15
            text = fmt(name, "R\(op & 15),\(count == 0 ? "R0" : "\(count)")")
        case 0x0c00...0x0c7f where f18a:
            text = "RET"
        case 0x0c80...0x0cff where f18a:
            text = fmt("CALL", src())
        case 0x0d00...0x0dff where f18a:
            text = fmt("PUSH", src())
        case 0x0f00...0x0fff where f18a:
            text = fmt("POP", src())
        case 0x0400...0x07ff:
            let names = ["BLWP", "B", "X", "CLR", "NEG", "INV", "INC", "INCT", "DEC", "DECT", "BL", "SWPB", "SETO", "ABS"]
            let sub = Int((op - 0x0400) >> 6)
            text = sub < names.count ? fmt(names[sub], src()) : data(op)
        case 0x0080...0x009f where hasTMS9995 && !f18a:
            text = fmt(op < 0x0090 ? "LST" : "LWP", "R\(op & 15)")
        case 0x0180...0x01ff where hasTMS9995 && !f18a:
            text = fmt(op < 0x01c0 ? "DIVS" : "MPYS", src())
        case 0x0200...0x02ff:
            let names = ["LI", "AI", "ANDI", "ORI", "CI", "STWP", "STST", "LWPI"]
            let sub = Int((op >> 5) & 7)
            let reg = op & 15
            switch sub {
            // ANDI and ORI take masks
            case 2, 3: text = fmt(names[sub], "R\(reg),>" + hex(next()))
            case 0...4: text = fmt(names[sub], "R\(reg)," + name(next(), .number))
            case 5, 6: text = fmt(names[sub], "R\(reg)")
            default: text = fmt("LWPI", name(next(), .number))
            }
        case 0x0300...0x03ff:
            switch op & 0xffe0 {
            case 0x0300: text = fmt("LIMI", ">" + hex(next()))
            case 0x0340: text = "IDLE"
            case 0x0360: text = "RSET"
            case 0x0380: text = "RTWP"
            case 0x03a0: text = "CKON"
            case 0x03c0: text = "CKOF"
            case 0x03e0: text = "LREX"
            default: text = data(op)
            }
        default:
            text = data(op)
        }
        return Line(address: address, words: words, text: text)
    }

    private static func data(_ word: UInt16) -> String {
        "DATA >" + hex(word)
    }

    private static func hex(_ value: UInt16) -> String {
        String(format: "%04X", value)
    }
}
