//
//  PCodeDisassembler.swift
//  TiMac
//
//  UCSD p-System IV.0 p-code. Opcodes, operand formats and TI's mnemonics from "UCSD p-System
//  Internal Architecture" (TI 2232400-0001, April 1983), checked against Wladimir J. van der
//  Laan's sundog interpreter (github.com/laanwj/sundog, MIT).
//

import Foundation

enum PCodeDisassembler {
    struct Line: Equatable {
        let address: Int
        let bytes: [UInt8]
        let text: String
    }

    static let rpu: UInt8 = 0x96
    /// CPL, CPG, CPI, CXL, CXG, CXI, CPF, SCXG1-8, SCPI1-2
    static func isCall(_ op: UInt8) -> Bool {
        (0x70...0x77).contains(op) || (0x90...0x95).contains(op) || op == 0x97 || op == 0xef || op == 0xf0
    }
    static let native: UInt8 = 0xa8

    /// Operand formats, as the manual names them: UB (and DB) an unsigned byte, SB a jump in a signed
    /// byte, B one byte, or two with the first's top bit set (high byte first), W low byte first.
    private enum Operand { case ub, b, w, jumpSB, jumpW }

    private static let operands: [UInt8: [Operand]] = [
        0x80: [.ub], 0x81: [.w], 0x82: [.b], 0x83: [.ub, .b, .ub], 0x84: [.b], 0x85: [.b], 0x86: [.b], 0x87: [.b],
        0x88: [.ub, .b], 0x89: [.ub, .b], 0x8a: [.jumpSB], 0x8b: [.jumpW], 0x8e: [.ub],
        0x90: [.ub], 0x91: [.ub], 0x92: [.ub, .ub], 0x93: [.ub, .ub], 0x94: [.ub, .ub], 0x95: [.ub, .ub, .ub],
        0x96: [.b], 0x99: [.ub], 0x9a: [.ub, .b], 0x9b: [.ub, .b],
        0xa4: [.b], 0xa5: [.b], 0xa6: [.ub, .b], 0xa9: [.b], 0xab: [.b], 0xac: [.ub], 0xad: [.b], 0xae: [.b],
        0xb9: [.ub, .ub, .b], 0xba: [.ub, .ub, .b], 0xbb: [.ub, .ub, .b],
        0xc5: [.ub, .b], 0xc7: [.ub], 0xd0: [.ub], 0xd2: [.jumpSB], 0xd3: [.jumpSB], 0xd4: [.jumpSB], 0xd5: [.jumpW],
        0xd6: [.b], 0xd7: [.b], 0xd8: [.ub, .ub], 0xd9: [.ub, .b], 0xe6: [.b], 0xe7: [.b],
        0xe8: [.ub, .ub], 0xe9: [.ub, .ub], 0xea: [.ub, .ub], 0xeb: [.ub, .ub],
        0xef: [.ub], 0xf0: [.ub], 0xf1: [.jumpSB], 0xf2: [.b],
    ]

    /// >80->F4; "" is unused or reserved
    private static let names: [String] = [
        "LDCB", "LDCI", "LCO", "LDC", "LLA", "LDO", "LAO", "LDL", "LDA", "LOD", "UJP", "JPL", "MPI", "DVI", "STM", "MODI",
        "CPL", "CPG", "CPI", "CXL", "CXG", "CXI", "RPU", "CPF", "LDCN", "LSL", "LDE", "LAE", "NOP", "LPR", "BPT", "BNOT",
        "LOR", "LAND", "ADI", "SBI", "STL", "SRO", "STR", "LDB", "NAT", "NAT-INFO", "", "CAP", "CSP", "SLOD1", "SLOD2", "",
        "EQUI", "NEQI", "LEQI", "GEQI", "LEUSW", "GEUSW", "EQPWR", "LEPWR", "GEPWR", "EQBYT", "LEBYT", "GEBYT", "SRS", "SWAP", "TNC", "RND",
        "ADR", "SBR", "MPR", "DVR", "STO", "MOV", "DUPR", "ADJ", "STB", "LDP", "STP", "CHK", "FLT", "EQREAL", "LEREAL", "GEREAL",
        "LDM", "SPR", "EFJ", "NFJ", "FJP", "FJPL", "XJP", "IXA", "IXP", "STE", "INN", "UNI", "INT", "DIF", "SIGNAL", "WAIT",
        "ABI", "NGI", "DUP1", "ABR", "NGR", "LNOT", "IND", "INC", "EQSTR", "LESTR", "GESTR", "ASTR", "CSTR", "INCI", "DECI", "SCPI1",
        "SCPI2", "TJP", "LDCRL", "LDRL", "STRL",
    ]

    static func name(_ op: UInt8) -> String? {
        switch op {
        case 0x00...0x1f: return "SLDC\(op)"
        case 0x20...0x2f: return "SLDL\(op - 0x1f)"
        case 0x30...0x3f: return "SLDO\(op - 0x2f)"
        case 0x60...0x67: return "SLLA\(op - 0x5f)"
        case 0x68...0x6f: return "SSTL\(op - 0x67)"
        case 0x70...0x77: return "SCXG\(op - 0x6f)"
        case 0x78...0x7f: return "SIND\(op - 0x78)"
        case 0x80...0xf4:
            let name = names[Int(op) - 0x80]
            return name.isEmpty ? nil : name
        default: return nil
        }
    }

    /// One instruction. `digits` is the width of addresses in jump targets.
    static func line(at address: Int, digits: Int = 4, read: (Int) -> UInt8) -> Line {
        var bytes = [read(address)]
        func next() -> Int {
            bytes.append(read(address + bytes.count))
            return Int(bytes[bytes.count - 1])
        }
        let op = bytes[0]
        guard let name = name(op) else {
            return Line(address: address, bytes: bytes, text: String(format: "DATA >%02X", op))
        }
        let formats = (0x70...0x77).contains(op) ? [Operand.ub] : operands[op] ?? []
        var jump: Int? = nil
        var values: [String] = []
        for format in formats {
            switch format {
            case .ub: values.append("\(next())")
            case .b:
                let first = next()
                values.append("\(first < 0x80 ? first : (first & 0x7f) << 8 | next())")
            case .w:
                let low = next()
                values.append("\(Int16(truncatingIfNeeded: next() << 8 | low))")
            case .jumpSB: jump = Int(Int8(truncatingIfNeeded: next()))
            case .jumpW:
                let low = next()
                jump = Int(Int16(truncatingIfNeeded: next() << 8 | low))
            }
        }
        if let jump {
            // Relative to the next instruction
            values.append(">" + String(format: "%0\(digits)X", (address + bytes.count + jump) & 0xffff))
        }
        let text = values.isEmpty ? name : name.padding(toLength: max(8, name.count + 1), withPad: " ", startingAt: 0) + values.joined(separator: ",")
        return Line(address: address, bytes: bytes, text: text)
    }

    static func disassemble(from start: Int, count: Int, read: (Int) -> UInt8) -> [Line] {
        var address = start
        return (0..<count).map { _ in
            let line = line(at: address & 0xffff, read: { read($0 & 0xffff) })
            address += line.bytes.count
            return line
        }
    }
}


/// A code segment: its name and where each procedure's code is. Offsets are bytes from the segment's start.
struct PCodeSegment {
    struct Procedure {
        let number: Int
        /// The first instruction, after the EXITIC and DATASIZE words
        let start: Int
        /// The next procedure's header, the constant pool or the procedure dictionary
        let end: Int
        let exitIC: Int
        /// Words of local data
        let dataSize: Int
        /// Its first instruction is TMS9900 code (DATASIZE is complemented)
        let isNative: Bool
    }

    let name: String
    let procedures: [Procedure]
    /// Procedure numbers without code here (EXTERNAL or FORWARD, not linked)
    let missing: [Int]

    /// The segment and procedure holding the code at `address`, found by looking back for a segment
    /// header that has a procedure there.
    static func containing(_ address: Int, read: (Int) -> UInt8) -> (segment: PCodeSegment, base: Int, procedure: Procedure)? {
        for base in stride(from: address & ~1, through: max(0, address - 0x8000), by: -2) {
            // The byte order word
            guard read(base + 12) ^ read(base + 13) == 1,
                  // A name in capitals, or chance bytes pass for a header. Not in init: the
                  // assembler's .CODE files have other bytes here
                  (0x41...0x5a).contains(read(base + 4)),
                  (5..<12).allSatisfy({ [0x20, 0x5f].contains(read(base + $0)) || (0x30...0x39).contains(read(base + $0)) || (0x41...0x5a).contains(read(base + $0)) }),
                  let segment = PCodeSegment(size: 0x10000 - base, read: { read(base + $0) }),
                  let procedure = segment.procedures.first(where: { (base + $0.start..<base + $0.end).contains(address) }) else { continue }
            return (segment, base, procedure)
        }
        return nil
    }

    /// Nil when the bytes aren't a segment. `size` is how many bytes there are.
    init?(size: Int, read: (Int) -> UInt8) {
        guard size >= 0x18 else { return nil }
        let isBig: Bool
        switch (read(12), read(13)) {
        case (0, 1): isBig = true
        case (1, 0): isBig = false
        default: return nil
        }
        func word(_ offset: Int) -> Int {
            guard offset >= 0, offset + 1 < size else { return 0 }
            let a = Int(read(offset)), b = Int(read(offset + 1))
            return isBig ? a << 8 | b : b << 8 | a
        }
        let dictionary = word(0) * 2
        let count = word(dictionary)
        guard dictionary >= 0x16, dictionary < size, (1...255).contains(count), dictionary - count * 2 >= 0x16 else { return nil }
        name = String(decoding: (4..<12).map(read), as: UTF8.self).trimmingCharacters(in: .whitespaces)
        // The pointer is to DATASIZE; EXITIC is the word before it
        let pointers = (1...count).map { (number: $0, at: word(dictionary - $0 * 2) * 2) }
        missing = pointers.filter { $0.at == 0 }.map(\.number)
        let present = pointers.filter { $0.at >= 0x18 && $0.at < dictionary }.sorted { $0.at < $1.at }
        let pool = word(14) * 2
        // Native routines the Linker added can follow the pool
        let ends = [pool, dictionary - count * 2] + present.map { $0.at - 2 }
        procedures = present.map { pointer in
            let dataSize = word(pointer.at)
            let isNative = dataSize >= 0x8000
            let end = ends.filter { $0 > pointer.at }.min() ?? dictionary
            return Procedure(number: pointer.number, start: pointer.at + 2, end: max(end, pointer.at + 2), exitIC: word(pointer.at - 2),
                             dataSize: isNative ? ~dataSize & 0xffff : dataSize, isNative: isNative)
        }
    }
}
