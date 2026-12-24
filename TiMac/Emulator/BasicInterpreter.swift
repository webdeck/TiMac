//
//  BasicInterpreter.swift
//  TiMac
//
//  Reads a running BASIC program out of memory: the line table, the symbol table, the value
//  stack and the PAB list, through the scratchpad pointers (manuals/tiintern.pdf p.132-135).
//  Pure: everything comes through a `BasicMemory`, so it reads live memory or a test image.
//  Used by the TI BASIC Explorer and the BASIC breakpoints. See docs/basic-explorer.md.
//

import Foundation


/// One BASIC interpreter: where its pointers are, and the console ROM instruction it runs at the start
/// of every program line. Only TI BASIC so far; Extended BASIC adds its own instance.
struct BasicDialect {
    let name: String

    // Scratchpad pointers, each a word holding a VRAM address
    let stringSpaceStart: UInt16 = 0x8318
    let stringSpaceEnd: UInt16 = 0x831a
    let valueStackBase: UInt16 = 0x8324
    /// Points at the line table entry's pointer word (entry + 2) of the line being run
    let currentLine: UInt16 = 0x832e
    let lineTableStart: UInt16 = 0x8330
    /// The table's last byte
    let lineTableEnd: UInt16 = 0x8332
    let pabList: UInt16 = 0x833c
    let symbolTable: UInt16 = 0x833e
    let freeSpace: UInt16 = 0x8340
    /// Byte
    let optionBase: UInt16 = 0x8343
    /// Non-zero while a program runs, but at the prompt the ROM keeps the line number being entered
    /// or listed there too: see `BasicReader.isProgramRunning`
    let runFlag: UInt16 = 0x8344
    /// GPL subroutine stack: its pointer's low byte, and its first word (it grows up)
    let gplSubstackPointer: UInt16 = 0x8373
    let gplSubstackBase: UInt16 = 0x8380
    /// R14 of the console ISR's workspace (>83C0): the PC an interrupt returns to
    let interruptReturnPC: UInt16 = 0x83dc
    let valueStackTop: UInt16 = 0x836e
    let memoryTop: UInt16 = 0x8370

    /// Extended BASIC: the same pointers, its line loop in the cartridge ROM, values behind pointers,
    /// and with 32K the line table, program text and numbers in CPU RAM (see `programInCPU`)
    var isExtended = false

    static let tiBasic = BasicDialect(name: "TI BASIC")
    static let extendedBasic = BasicDialect(name: "Extended BASIC", isExtended: true)

    /// XB 1.1's line loop (>6000->6FFF, the same in both ROM banks): `lineStartInstruction` at
    /// >6516; the return after each statement (>65A8, pushed as >65A6) checks for `::` and falls
    /// into the line done at >65AE, `MOVB @>8344,R0`.
    static let xbLineStartPC: UInt16 = 0x6516
    static let xbLineDonePC: UInt16 = 0x65ae
    static let xbReturnMarker: UInt16 = 0x65a6

    /// XB 1.1 is in the cartridge port: its ROM holds the line loop where `xbLineStartPC` expects it.
    static func isExtendedBasicMapped(_ cpuByte: (UInt16) -> UInt8) -> Bool {
        let done: [UInt8] = [0xd0, 0x20, 0x83, 0x44]
        return lineStartInstruction.indices.allSatisfy { cpuByte(xbLineStartPC &+ UInt16($0)) == lineStartInstruction[$0] }
            && done.indices.allSatisfy { cpuByte(xbLineDonePC &+ UInt16($0)) == done[$0] }
    }

    var lineStart: UInt16? { isExtended ? Self.xbLineStartPC : Self.lineStartPC }
    var lineDone: UInt16? { isExtended ? Self.xbLineDonePC : Self.lineDonePC }
    /// The word the line loop pushes on the GPL subroutine stack while a statement runs
    var returnMarker: UInt16? { isExtended ? Self.xbReturnMarker : Self.lineDonePC.map { $0 &- 2 } }

    /// The line table, program text, numbers and array elements are in CPU RAM, not VRAM
    func programInCPU(_ mem: BasicMemory) -> Bool {
        // VRAM is 16K, so a line table at >A000 up is in the 32K's high memory. (>8389, XB's own
        // flag, is set only while a program runs, not at the prompt.)
        return isExtended && mem.cpuWord(lineTableStart) >= 0xa000
    }

    /// The dialect whose line start (or line done) `pc` is, if any.
    static func atHook(_ pc: UInt16, _ cpuByte: (UInt16) -> UInt8) -> BasicDialect? {
        if (pc == lineStartPC || pc == lineDonePC) {
            return .tiBasic
        }
        if ((pc == xbLineStartPC || pc == xbLineDonePC) && isExtendedBasicMapped(cpuByte)) {
            return .extendedBasic
        }
        return nil
    }

    nonisolated(unsafe) private static var lastActive = BasicDialect.tiBasic

    /// The BASIC the console is in. Extended BASIC needs its cartridge, then its ROM running or
    /// its GPL (cartridge GROMs, >6000 up) being read; console ROM and GROM keep the last answer,
    /// since XB calls console routines too. Live only (reads the bus); call with the CPU lock held.
    static func active(pc: UInt16) -> BasicDialect {
        let bus = MemoryBus.shared
        guard isExtendedBasicMapped({ bus.readByte($0, ignoreSideEffects: true) }) else {
            lastActive = .tiBasic
            return .tiBasic
        }
        let grom = bus.gromCurrentByteAddress
        if ((0x6000..<0x8000).contains(pc) || grom >= 0x6000) {
            lastActive = .extendedBasic
        } else if (grom >= 0x2000 && !(0x6000..<0x8000).contains(pc)) {
            lastActive = .tiBasic
        }
        return lastActive
    }

    /// `MOV @>832E,@>832C`: the console ROM's line loop runs it once per program line, only while
    /// a program runs. >1990 in the 99/4A and 4QI ROM, >19BA in the 99/4's.
    static let lineStartInstruction: [UInt8] = [0xc8, 0x20, 0x83, 0x2e, 0x83, 0x2c]

    /// Where the console ROM holds `lineStartInstruction`; nil if it doesn't. Set when the ROM loads
    /// (before the CPU runs it), read on the CPU thread.
    nonisolated(unsafe) static var lineStartPC: UInt16?

    /// The first even address of `lineStartInstruction` in a console ROM image.
    static func findLineStart(in rom: UnsafeMutableBufferPointer<UInt8>, count: Int) -> UInt16? {
        let pattern = lineStartInstruction
        var address = 0
        while (address + pattern.count <= count) {
            if (pattern.indices.allSatisfy { rom[address + $0] == pattern[$0] }) {
                return UInt16(address)
            }
            address += 2
        }
        return nil
    }

    /// Where the console ROM's line loop returns once a line's statement is done (>19CC in the 99/4A
    /// and 4QI ROM, >19F6 in the 99/4's): every line that ends normally, the last one included, before
    /// >832E moves on and the key scan can BREAK. Set with `lineStartPC`.
    nonisolated(unsafe) static var lineDonePC: UInt16?

    /// After the line start, the loop pushes its return with `MOV @x,*9`; the word at x is the
    /// return - 2 (the GPL return branches to it + 2), where `MOV @>8344,R0` must follow.
    static func findLineDone(in rom: UnsafeMutableBufferPointer<UInt8>, count: Int, lineStart: UInt16) -> UInt16? {
        func word(_ a: Int) -> Int { Int(rom[a]) << 8 | Int(rom[a + 1]) }
        var address = Int(lineStart)
        while (address + 4 <= min(count, Int(lineStart) + 0x40)) {
            if (word(address) == 0xc660) {
                let pointer = word(address + 2)
                guard pointer + 2 <= count else { return nil }
                let done = word(pointer) + 2
                guard done + 4 <= count, word(done) == 0xc020, word(done + 2) == 0x8344 else { return nil }
                return UInt16(done)
            }
            address += 2
        }
        return nil
    }
}


/// Reads for the parser: CPU memory (the scratchpad pointers) and where the program lives (VRAM for TI BASIC).
struct BasicMemory {
    let cpuByte: (UInt16) -> UInt8
    let byte: (UInt16) -> UInt8

    func cpuWord(_ address: UInt16) -> UInt16 {
        return UInt16(cpuByte(address)) << 8 | UInt16(cpuByte(address &+ 1))
    }

    func word(_ address: UInt16) -> UInt16 {
        return UInt16(byte(address)) << 8 | UInt16(byte(address &+ 1))
    }

    func bytes(_ address: UInt16, _ count: Int) -> [UInt8] {
        return (0..<count).map { byte(address &+ UInt16($0)) }
    }

    // CPU memory when `inCPU` (Extended BASIC's program with 32K), else VRAM
    func byte(_ address: UInt16, cpu inCPU: Bool) -> UInt8 {
        return inCPU ? cpuByte(address) : byte(address)
    }

    func word(_ address: UInt16, cpu inCPU: Bool) -> UInt16 {
        return inCPU ? cpuWord(address) : word(address)
    }

    func bytes(_ address: UInt16, _ count: Int, cpu inCPU: Bool) -> [UInt8] {
        return (0..<count).map { byte(address &+ UInt16($0), cpu: inCPU) }
    }

    /// The emulator's memory, without side effects: the scratchpad live, VRAM as just written (a
    /// 16K copy, so take one per use). Call with the CPU lock held.
    static var live: BasicMemory {
        let bus = MemoryBus.shared
        let vram = VDP.current.liveVRAM()
        return BasicMemory(cpuByte: { bus.readByte($0, ignoreSideEffects: true) },
                           byte: { vram[Int($0 & 0x3fff)] })
    }
}


/// A variable's value, for breakpoint conditions.
enum BasicValue: Equatable {
    case number(Double)
    case string(String)
}


struct BasicLine: Equatable, Identifiable {
    let number: Int
    /// The line table entry
    let entry: UInt16
    let text: String
    /// Has a GOSUB token (`GOSUB` or `ON … GOSUB`), or an XB CALL to one of the program's SUBs,
    /// where Step Over applies
    let hasGosub: Bool
    /// The XB SUB this line is in (from its SUB line through SUBEND)
    var subprogram: String? = nil
    var id: Int { number }
}


struct BasicVariable: Equatable, Identifiable {
    /// As written in the program: `X`, `A$`, `A` (an array), `A(3)`, `C$(2,1)`
    let name: String
    let isString: Bool
    let isFunction: Bool
    /// Each dimension's upper limit; empty for a simple variable
    let limits: [Int]
    /// The symbol table entry
    let entry: UInt16
    /// A number's 8 bytes, or a string's pointer slot; nil for an array or a function
    let valueAddress: UInt16?
    /// `valueAddress` is in CPU memory (Extended BASIC with 32K), not VRAM
    var inCPU = false
    /// A string's characters (after its length byte); nil when empty or not a string
    let stringAddress: UInt16?
    let stringLength: Int
    /// For display: the number, the quoted string, or a summary
    let valueText: String
    let value: BasicValue?
    /// An array's elements
    var elements: [BasicVariable]?
    /// ABASIC: where each byte of the value and of a string's characters is in physical memory, as they can go
    /// over a page's end. An integer has two bytes, the other numbers eight
    var cells: [Int] = []
    var stringCells: [Int] = []
    var id: String { name }
}


struct BasicStackEntry: Equatable, Identifiable {
    let address: UInt16
    let kind: String
    let detail: String
    var id: UInt16 { address }
}


struct BasicPointer: Equatable, Identifiable {
    let name: String
    let address: UInt16
    let value: UInt16
    let help: String
    /// Shown instead of `value`: ABASIC's data space addresses have a page and an offset
    var valueText: String?
    var id: UInt16 { address }
}


struct BasicPAB: Equatable, Identifiable {
    let address: UInt16
    let fileNumber: Int
    let opcode: UInt8
    let flags: UInt8
    let buffer: UInt16
    let recordLength: Int
    let characterCount: Int
    let record: Int
    let fileName: String
    var id: UInt16 { address }
}


/// An Extended BASIC sprite, in CALL SPRITE's terms: character code, color 1-16, dot row and
/// column from 1, velocities -128 to 127.
struct BasicSprite: Equatable, Identifiable {
    let number: Int
    let character: Int
    let color: Int
    let row: Int
    let column: Int
    let rowVelocity: Int
    let columnVelocity: Int
    /// Its sprite attribute table entry and motion table entry, in VRAM
    let attributes: UInt16
    let motion: UInt16
    /// ABASIC: where its bytes are instead
    var geneve: GeneveSprite?
    var id: Int { number }
}


/// Where the Geneve keeps a sprite of ABASIC's: the V9938's tables, and MDOS's table of velocities.
struct GeneveSprite: Equatable {
    /// V9938 addresses: row, column and pattern, and the color bytes, one or a row's each
    let attributes: [Int]
    let colors: [Int]
    /// The row's velocity in the Geneve's physical memory, nil if this MDOS's table wasn't found
    let motion: Int?
    /// The word with how many sprites MDOS moves
    let moving: Int?
    /// Pixels to a sprite's step: 2 in the 512 pixel modes
    let columnScale: Int
}


extension BasicSprite {
    /// The editable values, and the VRAM bytes they make (nil when one is out of range)
    struct Fields {
        var character, color, row, column, rowVelocity, columnVelocity: Int

        init(_ s: BasicSprite) {
            (character, color, row, column, rowVelocity, columnVelocity) = (s.character, s.color, s.row, s.column, s.rowVelocity, s.columnVelocity)
        }

        var bytes: (attributes: [UInt8], motion: [UInt8])? {
            // Rows 193 (>C0 + 1) and 209 (>D0 + 1) would read as a deleted sprite or the list's end;
            // a moving sprite passes through the rest of 193-256 off screen
            guard (32...143).contains(character), (1...16).contains(color), (1...256).contains(row), row != 193, row != 209,
                  (1...256).contains(column),
                  (-128...127).contains(rowVelocity), (-128...127).contains(columnVelocity) else { return nil }
            return ([UInt8(row - 1), UInt8(column - 1), UInt8(character + 0x60), UInt8(color - 1)],
                    [UInt8(bitPattern: Int8(rowVelocity)), UInt8(bitPattern: Int8(columnVelocity))])
        }
    }
}


/// A CALL LINK name in Extended BASIC's DEF table, loaded by CALL LOAD.
struct BasicLink: Equatable, Identifiable {
    let name: String
    let address: UInt16
    /// Its table entry
    let entry: UInt16
    var id: UInt16 { entry }
}


/// The variables of the main program (`name` nil) or of one Extended BASIC SUB.
struct BasicScope: Equatable, Identifiable {
    let name: String?
    let variables: [BasicVariable]
    var id: String { name ?? "" }
}


/// Rows of the Status tab (ABASIC only).
struct BasicStatusGroup: Equatable, Identifiable {
    struct Row: Equatable, Identifiable {
        let name: String
        let value: String
        var id: String { name }
    }

    let name: String
    let rows: [Row]
    var id: String { name }

    init(name: String, rows: [(String, String)]) {
        self.name = name
        self.rows = rows.map { Row(name: $0, value: $1) }
    }
}


struct BasicSnapshot: Equatable {
    var dialect = BasicDialect.tiBasic.name
    /// Extended BASIC keeps the program in the 32K expansion
    var programInCPU = false
    var lines: [BasicLine] = []
    /// The line being run (or last run); nil when no program runs
    var currentLine: Int?
    var isRunning = false
    var optionBase = 0
    /// The scope being run (inside a SUB, the SUB's)
    var variables: [BasicVariable] = []
    /// Main program, then each SUB (TI BASIC: the main program only)
    var scopes: [BasicScope] = []
    var stack: [BasicStackEntry] = []
    var pointers: [BasicPointer] = []
    var pabs: [BasicPAB] = []
    var sprites: [BasicSprite] = []
    var links: [BasicLink] = []
    /// ABASIC: the characters of the current line's text that are the statement being run
    var statement: Range<Int>?
    var status: [BasicStatusGroup] = []
}


enum BasicReader {
    // Walk limits, so corrupt memory can't loop forever
    static let maxSymbols = 1000
    static let maxPABs = 16
    static let maxStackEntries = 512
    // shortcut: an array shows at most this many elements; a bigger one would need paging
    static let maxElements = 1000

    /// The pointers are sane: the line table and every structure lie in VRAM, below the top of
    /// memory (Extended BASIC's line table may be in the 32K's high memory instead).
    static func isActive(_ d: BasicDialect, _ mem: BasicMemory) -> Bool {
        let start = mem.cpuWord(d.lineTableStart), end = mem.cpuWord(d.lineTableEnd), top = mem.cpuWord(d.memoryTop)
        let base = mem.cpuWord(d.valueStackBase), stackTop = mem.cpuWord(d.valueStackTop)
        guard top > 0 && top <= 0x4000 && start <= end &+ 1 && base <= stackTop else { return false }
        if (d.programInCPU(mem)) {
            return start >= 0xa000 && stackTop < top
        }
        return start <= top && end <= top && stackTop < start
    }

    /// The line number of the line being run, from `currentLine`.
    static func currentLineNumber(_ d: BasicDialect, _ mem: BasicMemory) -> Int? {
        guard mem.cpuWord(d.runFlag) != 0 else { return nil }
        let pointer = mem.cpuWord(d.currentLine)
        let start = mem.cpuWord(d.lineTableStart), end = mem.cpuWord(d.lineTableEnd)
        guard pointer >= start &+ 2 && pointer <= end else { return nil }
        return Int(mem.word(pointer &- 2, cpu: d.programInCPU(mem)))
    }

    /// A program is running: the run flag is set and the ROM's line loop is under way. The CPU is in
    /// the loop between lines (where it takes interrupts), or a statement is running with the loop's
    /// return (line done - 2) on the GPL subroutine stack. Without the line loop's addresses, the run
    /// flag alone.
    static func isProgramRunning(_ d: BasicDialect, _ mem: BasicMemory, pc: UInt16) -> Bool {
        guard mem.cpuWord(d.runFlag) != 0 else { return false }
        guard let start = d.lineStart, let done = d.lineDone, let marker = d.returnMarker else { return true }
        // From the key scan's LIMI 3 (>1976) to the jump back after the line done (>19E0) on the 4A;
        // >64FC->65C2 in XB, its key scan included
        let loop = (start &- 0x1a)...(done &+ 0x14)
        if (loop.contains(pc) || loop.contains(mem.cpuWord(d.interruptReturnPC))) {
            return true
        }
        let top = 0x8300 | UInt16(mem.cpuByte(d.gplSubstackPointer))
        var address = d.gplSubstackBase
        while (address <= top) {
            if (mem.cpuWord(address) == marker) {
                return true
            }
            address += 2
        }
        return false
    }

    /// At the line done return: the line that runs next, the entry below >832E's (after NEXT or
    /// GOTO, >832E holds the target's entry), or nil when the program ends there.
    static func nextLineNumber(_ d: BasicDialect, _ mem: BasicMemory) -> Int? {
        guard currentLineNumber(d, mem) != nil else { return nil }
        let pointer = mem.cpuWord(d.currentLine) &- 4
        guard pointer >= mem.cpuWord(d.lineTableStart) &+ 2 else { return nil }
        return Int(mem.word(pointer &- 2, cpu: d.programInCPU(mem)))
    }

    /// The listing, in line number order (the table runs from the highest number down).
    static func lines(_ d: BasicDialect, _ mem: BasicMemory) -> [BasicLine] {
        let start = Int(mem.cpuWord(d.lineTableStart)), end = Int(mem.cpuWord(d.lineTableEnd))
        guard end >= start + 3 else { return [] }
        let inCPU = d.programInCPU(mem)
        var parsed: [(number: Int, entry: UInt16, tokens: [UInt8])] = []
        for entry in stride(from: start, through: end - 3, by: 4) {
            let number = Int(mem.word(UInt16(entry), cpu: inCPU))
            let pointer = mem.word(UInt16(entry + 2), cpu: inCPU)
            guard number > 0, number <= 32767, pointer > 0, inCPU || pointer < 0x4000 else { continue }
            var tokens = mem.bytes(pointer, Int(mem.byte(pointer &- 1, cpu: inCPU)), cpu: inCPU)
            if (tokens.last == 0) {
                tokens.removeLast()
            }
            parsed.append((number, UInt16(entry), tokens))
        }
        parsed.sort { $0.number < $1.number }
        // XB SUB blocks: from a line starting with SUB (>A1) through one starting with SUBEND (>A8)
        let subs = Set(parsed.compactMap { $0.tokens.first == 0xa1 ? subprogramName($0.tokens) : nil })
        var sub: String?
        return parsed.map { line in
            if (line.tokens.first == 0xa1) {
                sub = subprogramName(line.tokens)
            }
            var result = BasicLine(number: line.number, entry: line.entry, text: TIFileDecoder.detokenize(line.tokens).0,
                                   hasGosub: hasGosub(line.tokens, subprograms: subs))
            result.subprogram = sub
            if (line.tokens.first == 0xa8) {
                sub = nil
            }
            return result
        }
    }

    /// The name after a SUB or CALL token: an unquoted string (>C8, length, characters).
    private static func subprogramName(_ tokens: [UInt8], at i: Int = 0) -> String? {
        guard i + 2 < tokens.count, tokens[i + 1] == 0xc8 else { return nil }
        let length = Int(tokens[i + 2])
        guard i + 3 + length <= tokens.count else { return nil }
        return TISectorDecoder.ascii(Array(tokens[(i + 3)..<(i + 3 + length)]))
    }

    /// A GOSUB token, or a CALL of one of `subprograms`, outside strings, line numbers and REM text.
    static func hasGosub(_ tokens: [UInt8], subprograms: Set<String> = []) -> Bool {
        var i = 0
        while (i < tokens.count) {
            switch (tokens[i]) {
            case 0x87:       return true
            case 0x9d where subprogramName(tokens, at: i).map(subprograms.contains) == true:
                return true
            case 0x9a, 0x83: return false                                    // REM, XB's !: the rest is text
            case 0xc7, 0xc8: i += 2 + (i + 1 < tokens.count ? Int(tokens[i + 1]) : 0)  // a string: length, characters
            case 0xc9:       i += 3                                          // a line number
            default:         i += 1
            }
        }
        return false
    }

    static func snapshot(_ d: BasicDialect, _ mem: BasicMemory, lines: [BasicLine], pc: UInt16) -> BasicSnapshot {
        var s = BasicSnapshot()
        s.dialect = d.name
        s.programInCPU = d.programInCPU(mem)
        s.lines = lines
        s.isRunning = isProgramRunning(d, mem, pc: pc)
        s.currentLine = s.isRunning ? currentLineNumber(d, mem) : nil
        s.optionBase = Int(mem.cpuByte(d.optionBase))
        s.variables = variables(d, mem)
        // SUBs in program order, as the listing shows them
        let order = Dictionary(lines.compactMap { line in line.subprogram.map { ($0, line.number) } }, uniquingKeysWith: min)
        s.scopes = scopes(d, mem, current: s.variables).enumerated()
            .sorted { ($0.element.name.map { order[$0] ?? Int.max } ?? -1, $0.offset) < ($1.element.name.map { order[$0] ?? Int.max } ?? -1, $1.offset) }
            .map { $0.element }
        s.stack = stack(d, mem, variables: s.scopes.flatMap { $0.variables })
        s.pabs = pabs(d, mem)
        s.pointers = pointers(d, mem)
        if (d.isExtended) {
            s.sprites = sprites(mem)
            s.links = s.programInCPU ? links(mem) : []
        }
        return s
    }

    // MARK: Symbol table

    /// Entry layout: flags (>80 string, >40 function, low 3 bits dimensions), name length, next
    /// entry, name pointer, then the value: 8 bytes, a string pointer, or a limit word per
    /// dimension followed by every element (limit + 1 per dimension, whatever OPTION BASE says).
    /// Extended BASIC without 32K has the same layout, except that a SUB parameter passed by
    /// reference (flag >20) holds the address of the caller's value (or string slot). With 32K it
    /// keeps the symbol table and strings in VRAM but numbers and array elements in CPU memory: a
    /// number's slot points at its 8 bytes, an array's limits are followed by a pointer to its
    /// elements, and a by-reference parameter points at a word holding the caller's value address.
    static func variables(_ d: BasicDialect, _ mem: BasicMemory, table: UInt16? = nil) -> [BasicVariable] {
        let base = Int(mem.cpuByte(d.optionBase)) == 1 ? 1 : 0
        let inCPU = d.programInCPU(mem)
        var result: [BasicVariable] = []
        var entry = table ?? mem.cpuWord(d.symbolTable)
        var seen = Set<UInt16>()
        while (entry != 0 && entry < 0x4000 && result.count < maxSymbols && seen.insert(entry).inserted) {
            let flags = mem.byte(entry)
            let name = TISectorDecoder.ascii(mem.bytes(mem.word(entry &+ 4), Int(mem.byte(entry &+ 1) & 0x0f)))
            let isString = flags & 0x80 != 0
            let isFunction = flags & 0x40 != 0
            let dimensions = Int(flags & 0x07)
            var valueStart = entry &+ 6
            if (d.isExtended && flags & 0x20 != 0 && dimensions == 0) {
                // By reference: the caller's string slot (VRAM) or number (program memory); with 32K
                // through a word in CPU memory, without it directly
                valueStart = inCPU ? mem.cpuWord(mem.word(valueStart)) : mem.word(valueStart)
            }
            if (isFunction) {
                result.append(BasicVariable(name: name, isString: isString, isFunction: true, limits: [], entry: entry,
                                            valueAddress: nil, stringAddress: nil, stringLength: 0,
                                            valueText: "DEF function", value: nil))
            } else if (dimensions == 0) {
                if (inCPU && !isString) {
                    let at = flags & 0x20 != 0 ? valueStart : mem.word(valueStart)
                    result.append(element(mem, name: name, isString: false, entry: entry, at: at, cpu: inCPU))
                } else {
                    result.append(element(mem, name: name, isString: isString, entry: entry, at: valueStart))
                }
            } else {
                let limits = (0..<dimensions).map { Int(mem.word(valueStart &+ UInt16($0 * 2))) }
                // XB without 32K keeps the elements inline, as TI BASIC does
                let elementsInCPU = inCPU
                let first = inCPU ? mem.word(valueStart &+ UInt16(dimensions * 2))
                                  : valueStart &+ UInt16(dimensions * 2)
                let size = isString ? 2 : 8
                var elements: [BasicVariable] = []
                // Row-major over every allocated index, shown from OPTION BASE
                let counts = limits.map { $0 + 1 }
                // Memory read mid-change (RUN's set-up) can hold any limits: no overflow, and stop at the cap
                let total = counts.reduce(1) { $0.multipliedReportingOverflow(by: $1).overflow ? Int.max : $0 * $1 }
                var index = -1
                while (index + 1 < total && elements.count < maxElements) {
                    index += 1
                    var rest = index
                    var subscripts = [Int](repeating: 0, count: dimensions)
                    for dim in (0..<dimensions).reversed() {
                        subscripts[dim] = rest % counts[dim]
                        rest /= counts[dim]
                    }
                    guard subscripts.allSatisfy({ $0 >= base }) else { continue }
                    let elementName = name + "(" + subscripts.map(String.init).joined(separator: ",") + ")"
                    elements.append(element(mem, name: elementName, isString: isString, entry: entry,
                                            at: first &+ UInt16(index * size), cpu: elementsInCPU))
                }
                let shape = limits.map { "\(base) TO \($0)" }.joined(separator: ", ")
                var array = BasicVariable(name: name, isString: isString, isFunction: false, limits: limits, entry: entry,
                                          valueAddress: nil, stringAddress: nil, stringLength: 0,
                                          valueText: "array (\(shape))" + (total > maxElements ? ", first \(maxElements) shown" : ""),
                                          value: nil)
                array.elements = elements
                result.append(array)
            }
            entry = mem.word(entry &+ 2)
        }
        return result
    }

    /// `cpu`: the slot or number is in CPU memory; strings themselves are always in VRAM.
    private static func element(_ mem: BasicMemory, name: String, isString: Bool, entry: UInt16, at address: UInt16,
                                cpu inCPU: Bool = false) -> BasicVariable {
        if (isString) {
            // The slot points at the characters: a back pointer word and a length byte before them, the length again after
            let pointer = mem.word(address, cpu: inCPU)
            let length = pointer == 0 ? 0 : Int(mem.byte(pointer &- 1))
            let text = TISectorDecoder.ascii(mem.bytes(pointer, length))
            return BasicVariable(name: name, isString: true, isFunction: false, limits: [], entry: entry,
                                 valueAddress: address, inCPU: inCPU, stringAddress: pointer == 0 ? nil : pointer, stringLength: length,
                                 valueText: "\"" + text + "\"", value: .string(text))
        }
        let text = TISectorDecoder.radix100(mem.bytes(address, 8, cpu: inCPU))
        return BasicVariable(name: name, isString: false, isFunction: false, limits: [], entry: entry,
                             valueAddress: address, inCPU: inCPU, stringAddress: nil, stringLength: 0,
                             valueText: text ?? "not a number", value: text.flatMap(Double.init).map { .number($0) })
    }

    /// The variable or element `target` names (`X`, `A$`, `B(1,2)`), with every VRAM byte a write to it
    /// changes: a number's 8 bytes, a string's pointer slot, every element of a whole array.
    static func resolve(_ target: String, _ d: BasicDialect, _ mem: BasicMemory) -> (variable: BasicVariable, ranges: [BasicRange])? {
        let wanted = target.replacingOccurrences(of: " ", with: "").uppercased()
        let arrayName = wanted.split(separator: "(").first.map(String.init) ?? wanted
        guard let variable = variables(d, mem).first(where: { $0.name == arrayName }) else { return nil }
        let found: BasicVariable?
        if (wanted == arrayName) {
            found = variable
        } else {
            found = variable.elements?.first { $0.name == wanted }
        }
        guard let found = found else { return nil }
        return (found, ranges(of: found))
    }

    static func ranges(of variable: BasicVariable) -> [BasicRange] {
        if let elements = variable.elements {
            return elements.flatMap { ranges(of: $0) }
        }
        guard let address = variable.valueAddress else { return [] }
        // A string assignment, even of the same text, writes a new string and then its pointer slot;
        // the characters themselves aren't watched, since garbage collection moves them
        return [BasicRange(inCPU: variable.inCPU, range: address...(address &+ (variable.isString ? 1 : 7)))]
    }

    // MARK: Value stack

    /// 8-byte entries from base + 8 up to the top, latest last. A FOR is three: the limit, the
    /// step, then (symbol, >6700, value pointer, line). GOSUB is (line, >6600). Listed top first.
    static func stack(_ d: BasicDialect, _ mem: BasicMemory, variables: [BasicVariable]) -> [BasicStackEntry] {
        let base = mem.cpuWord(d.valueStackBase), top = mem.cpuWord(d.valueStackTop)
        guard top >= base, Int(top - base) / 8 <= maxStackEntries else { return [] }
        let names = Dictionary(variables.map { ($0.entry, $0.name) }, uniquingKeysWith: { first, _ in first })
        func symbol(_ entry: UInt16) -> String { names[entry] ?? ">\(entry.hex())" }
        func line(_ pointer: UInt16) -> String { pointer < 2 ? "?" : "\(mem.word(pointer &- 2))" }
        func number(_ address: UInt16) -> String { TISectorDecoder.radix100(mem.bytes(address, 8)) ?? "?" }

        var result: [BasicStackEntry] = []
        var address = top
        while (address > base && address &- base >= 8) {
            let w0 = mem.word(address), w1 = mem.word(address &+ 2), w2 = mem.word(address &+ 4), w3 = mem.word(address &+ 6)
            if (w1 == 0x6700 && address &- base >= 24) {
                result.append(BasicStackEntry(address: address, kind: "FOR",
                                              detail: "\(symbol(w0)) TO \(number(address &- 16)) STEP \(number(address &- 8)), line \(line(w3))"))
                address = address &- 24
                continue
            }
            if (w1 == 0x6a00 && address &- base >= 16) {
                // Extended BASIC's CALL of a SUB: this entry and the one below, which starts with the caller's text pointer
                let sub = subprograms(mem).first { $0.entry == w0 }?.name ?? ">\(w0.hex())"
                result.append(BasicStackEntry(address: address, kind: "SUB",
                                              detail: "CALL \(sub), returns to the caller's text at >\(mem.word(address &- 8).hex())"))
                address = address &- 16
                continue
            }
            switch (w1 >> 8) {
            case 0x66:
                result.append(BasicStackEntry(address: address, kind: "GOSUB", detail: "return to line \(line(w0))"))
            case 0x65:
                let what = w0 == 0x001c ? "string" : "string variable \(symbol(w0))"
                result.append(BasicStackEntry(address: address, kind: "String", detail: "\(what), >\(w2.hex()), length \(w3)"))
            case 0x68:
                result.append(BasicStackEntry(address: address, kind: "DEF", detail: "line \(line(w0))"))
            case 0x00 where names[w0] != nil:
                result.append(BasicStackEntry(address: address, kind: "Variable", detail: "\(symbol(w0)), value at >\(w2.hex())"))
            default:
                result.append(BasicStackEntry(address: address, kind: "Number", detail: number(address)))
            }
            address = address &- 8
        }
        return result
    }

    // MARK: Extended BASIC

    /// XB's subprogram table (from >833A): flags (>40 a built-in CALL), name length, next entry,
    /// name pointer; a SUB then lists its parameters' symbol entries up to a zero word, then its
    /// text pointer, its line table entry + 2 and its own symbol table.
    static func subprograms(_ mem: BasicMemory) -> [(name: String, entry: UInt16, table: UInt16)] {
        var result: [(name: String, entry: UInt16, table: UInt16)] = []
        var entry = mem.cpuWord(0x833a)
        var seen = Set<UInt16>()
        while (entry != 0 && entry < 0x4000 && result.count < maxSymbols && seen.insert(entry).inserted) {
            if (mem.byte(entry) & 0x40 == 0) {
                var a = entry &+ 6
                while (mem.word(a) != 0 && a &- entry < 0x40) {
                    a = a &+ 2
                }
                result.append((TISectorDecoder.ascii(mem.bytes(mem.word(entry &+ 4), Int(mem.byte(entry &+ 1)))), entry,
                               mem.word(a &+ 6)))
            }
            entry = mem.word(entry &+ 2)
        }
        return result
    }

    /// The main program's variables, then each SUB's. A CALL saves the caller's symbol table in its
    /// value stack frame (`stack`), so inside a SUB the lowest frame's is the main program's.
    static func scopes(_ d: BasicDialect, _ mem: BasicMemory, current: [BasicVariable]) -> [BasicScope] {
        guard d.isExtended else { return [BasicScope(name: nil, variables: current)] }
        let base = mem.cpuWord(d.valueStackBase), top = mem.cpuWord(d.valueStackTop)
        var mainTable: UInt16?
        if (top >= base && Int(top - base) / 8 <= maxStackEntries) {
            mainTable = stride(from: base &+ 8, through: top, by: 8).first { mem.word($0 &+ 2) == 0x6a00 }.map { mem.word($0 &+ 4) }
        }
        var result = [BasicScope(name: nil, variables: mainTable.map { variables(d, mem, table: $0) } ?? current)]
        for sub in subprograms(mem) {
            result.append(BasicScope(name: sub.name, variables: variables(d, mem, table: sub.table)))
        }
        return result
    }

    /// XB's sprite attribute table (>0300) and motion table (>0780, row and column velocity then
    /// two fraction bytes), up to the >D0 that ends the list; a deleted sprite (row >C0) is left out.
    static let xbSpriteAttributes: UInt16 = 0x0300
    static let xbSpriteMotion: UInt16 = 0x0780

    static func sprites(_ mem: BasicMemory) -> [BasicSprite] {
        var result: [BasicSprite] = []
        for i in 0..<28 {
            let a = xbSpriteAttributes &+ UInt16(i * 4), m = xbSpriteMotion &+ UInt16(i * 4)
            let y = mem.byte(a)
            if (y == 0xd0) {
                break
            }
            guard y != 0xc0 else { continue }
            result.append(BasicSprite(number: i + 1, character: Int(mem.byte(a &+ 2)) - 0x60, color: Int(mem.byte(a &+ 3) & 0x0f) + 1,
                                      row: Int(y &+ 1), column: Int(mem.byte(a &+ 1)) + 1,
                                      rowVelocity: Int(Int8(bitPattern: mem.byte(m))),
                                      columnVelocity: Int(Int8(bitPattern: mem.byte(m &+ 1))),
                                      attributes: a, motion: m))
        }
        return result
    }

    /// The DEF table CALL LOAD fills, after CALL INIT (>AA55 at >2006): 8-byte entries (a name of 6
    /// characters, then its address) from the word at >2004 up to >4000.
    static func links(_ mem: BasicMemory) -> [BasicLink] {
        guard mem.cpuWord(0x2006) == 0xaa55 else { return [] }
        let start = mem.cpuWord(0x2004)
        guard start >= 0x2008, start <= 0x4000 else { return [] }
        return stride(from: start, to: 0x4000, by: 8).prefix(maxSymbols).map { entry in
            let name = TISectorDecoder.ascii(mem.bytes(entry, 6, cpu: true)).trimmingCharacters(in: .whitespaces)
            return BasicLink(name: name, address: mem.cpuWord(entry &+ 6), entry: entry)
        }
    }

    // MARK: PABs and pointers

    /// Next entry, file number, internal offset, then the DSR's PAB: opcode, flags, buffer, record
    /// length, character count, record number, screen offset, name length, name.
    static func pabs(_ d: BasicDialect, _ mem: BasicMemory) -> [BasicPAB] {
        var result: [BasicPAB] = []
        var entry = mem.cpuWord(d.pabList)
        var seen = Set<UInt16>()
        while (entry != 0 && entry < 0x4000 && result.count < maxPABs && seen.insert(entry).inserted) {
            result.append(BasicPAB(address: entry, fileNumber: Int(mem.byte(entry &+ 2)), opcode: mem.byte(entry &+ 4),
                                   flags: mem.byte(entry &+ 5), buffer: mem.word(entry &+ 6),
                                   recordLength: Int(mem.byte(entry &+ 8)), characterCount: Int(mem.byte(entry &+ 9)),
                                   record: Int(mem.word(entry &+ 10)),
                                   fileName: TISectorDecoder.ascii(mem.bytes(entry &+ 14, Int(mem.byte(entry &+ 13))))))
            entry = mem.word(entry)
        }
        return result
    }

    static let pointerNames: [(name: String, address: UInt16, help: String)] = [
        ("String space start", 0x8318, "Strings are allocated down from here"),
        ("String space end", 0x831a, "The lowest string"),
        ("Value stack base", 0x8324, "Also the top of the character definitions"),
        ("Value stack top", 0x836e, "The latest entry"),
        ("Current line", 0x832e, "The line table entry's pointer word (entry + 2) of the line being run"),
        ("Text pointer", 0x832c, "The token being run"),
        ("Line table start", 0x8330, "The entry with the highest line number"),
        ("Line table end", 0x8332, "The table's last byte"),
        ("Next DATA", 0x8334, "The next DATA element"),
        ("DATA line", 0x8336, "The line table entry of the next DATA element"),
        ("PAB free space", 0x833a, "Free space for PABs (Extended BASIC: the subprogram table)"),
        ("PAB list", 0x833c, "The first open file's entry"),
        ("Symbol table", 0x833e, "The first variable's entry"),
        ("Symbol free space", 0x8340, "Free space for the symbol table"),
        ("Run flag", 0x8344, "Non-zero while a program runs"),
        ("Program in 32K", 0x8388, "Extended BASIC: its low byte is non-zero while a program in the 32K expansion runs (the explorer checks where the line table is)"),
        ("Top of memory", 0x8370, "The end of usable VRAM"),
    ]

    static func pointers(_ d: BasicDialect, _ mem: BasicMemory) -> [BasicPointer] {
        return pointerNames.filter { d.isExtended || $0.address != 0x8388 }.map { BasicPointer(name: $0.name, address: $0.address, value: mem.cpuWord($0.address), help: $0.help) }
    }
}


/// Bytes a variable breakpoint watches: VRAM, or CPU memory for Extended BASIC's values with 32K.
struct BasicRange: Equatable {
    let inCPU: Bool
    let range: ClosedRange<UInt16>

    func contains(_ address: UInt16, cpu: Bool) -> Bool { inCPU == cpu && range.contains(address) }
}


// MARK: Breakpoint conditions

/// How a BASIC variable breakpoint compares the value written.
enum BasicCondition: String, Codable, CaseIterable, Identifiable {
    case any, eq, ne, lt, le, gt, ge, range

    var id: String { rawValue }

    var label: String {
        switch self {
        case .any:   return "Any write"
        case .eq:    return "="
        case .ne:    return "<>"
        case .lt:    return "<"
        case .le:    return "<="
        case .gt:    return ">"
        case .ge:    return ">="
        case .range: return "Range"
        }
    }

    /// Strings take any, = and <>
    var takesString: Bool { self == .any || self == .eq || self == .ne }
}


extension Breakpoint {
    /// A BASIC variable breakpoint's condition on the value just written.
    func basicConditionMatches(_ value: BasicValue) -> Bool {
        let condition = self.condition ?? .any
        switch (condition, value) {
        case (.any, _):
            return true
        case (.eq, .string(let s)):
            return s == (text ?? "")
        case (.ne, .string(let s)):
            return s != (text ?? "")
        case (_, .string):
            return false
        case (.range, .number(let x)):
            guard let low = low, let high = high else { return false }
            return (lowInclusive == true ? x >= low : x > low) && (highInclusive == true ? x <= high : x < high)
        case (_, .number(let x)):
            guard let n = number else { return false }
            switch condition {
            case .eq: return x == n
            case .ne: return x != n
            case .lt: return x < n
            case .le: return x <= n
            case .gt: return x > n
            case .ge: return x >= n
            default:  return false
            }
        }
    }

    /// The condition as shown: "Any write", "> 3", "3 < x <= 6", "= \"AB\"".
    var basicConditionText: String {
        let condition = self.condition ?? .any
        func n(_ v: Double?) -> String { v.map { String(format: "%.14g", $0) } ?? "?" }
        switch condition {
        case .any:
            return condition.label
        case .range:
            return "\(n(low)) \(lowInclusive == true ? "<=" : "<") x \(highInclusive == true ? "<=" : "<") \(n(high))"
        default:
            if let text = text, number == nil {
                return "\(condition.label) \"\(text)\""
            }
            return "\(condition.label) \(n(number))"
        }
    }
}
