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

    static let tiBasic = BasicDialect(name: "TI BASIC")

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
    /// Has a GOSUB token (`GOSUB` or `ON … GOSUB`), where Step Over applies
    let hasGosub: Bool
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
    /// A string's characters (after its length byte); nil when empty or not a string
    let stringAddress: UInt16?
    let stringLength: Int
    /// For display: the number, the quoted string, or a summary
    let valueText: String
    let value: BasicValue?
    /// An array's elements
    var elements: [BasicVariable]?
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


struct BasicSnapshot: Equatable {
    var lines: [BasicLine] = []
    /// The line being run (or last run); nil when no program runs
    var currentLine: Int?
    var isRunning = false
    var optionBase = 0
    var variables: [BasicVariable] = []
    var stack: [BasicStackEntry] = []
    var pointers: [BasicPointer] = []
    var pabs: [BasicPAB] = []
}


enum BasicReader {
    // Walk limits, so corrupt memory can't loop forever
    static let maxSymbols = 1000
    static let maxPABs = 16
    static let maxStackEntries = 512
    // shortcut: an array shows at most this many elements; a bigger one would need paging
    static let maxElements = 1000

    /// The pointers are sane: the line table and every structure lie in VRAM, below the top of memory.
    static func isActive(_ d: BasicDialect, _ mem: BasicMemory) -> Bool {
        let start = mem.cpuWord(d.lineTableStart), end = mem.cpuWord(d.lineTableEnd), top = mem.cpuWord(d.memoryTop)
        let base = mem.cpuWord(d.valueStackBase), stackTop = mem.cpuWord(d.valueStackTop)
        return top > 0 && top <= 0x4000 && start <= top && end <= top && start <= end &+ 1
            && base <= stackTop && stackTop < start
    }

    /// The line number of the line being run, from `currentLine`.
    static func currentLineNumber(_ d: BasicDialect, _ mem: BasicMemory) -> Int? {
        guard mem.cpuWord(d.runFlag) != 0 else { return nil }
        let pointer = mem.cpuWord(d.currentLine)
        let start = mem.cpuWord(d.lineTableStart), end = mem.cpuWord(d.lineTableEnd)
        guard pointer >= start &+ 2 && pointer <= end else { return nil }
        return Int(mem.word(pointer &- 2))
    }

    /// A program is running: the run flag is set and the ROM's line loop is under way. The CPU is in
    /// the loop between lines (where it takes interrupts), or a statement is running with the loop's
    /// return (line done - 2) on the GPL subroutine stack. Without the line loop's addresses, the run
    /// flag alone.
    static func isProgramRunning(_ d: BasicDialect, _ mem: BasicMemory, pc: UInt16) -> Bool {
        guard mem.cpuWord(d.runFlag) != 0 else { return false }
        guard let start = BasicDialect.lineStartPC, let done = BasicDialect.lineDonePC else { return true }
        // From the key scan's LIMI 3 (>1976) to the jump back after the line done (>19E0) on the 4A
        let loop = (start &- 0x1a)...(done &+ 0x14)
        if (loop.contains(pc) || loop.contains(mem.cpuWord(d.interruptReturnPC))) {
            return true
        }
        let top = 0x8300 | UInt16(mem.cpuByte(d.gplSubstackPointer))
        var address = d.gplSubstackBase
        while (address <= top) {
            if (mem.cpuWord(address) == done &- 2) {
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
        return Int(mem.word(pointer &- 2))
    }

    /// The listing, in line number order (the table runs from the highest number down).
    static func lines(_ d: BasicDialect, _ mem: BasicMemory) -> [BasicLine] {
        let start = Int(mem.cpuWord(d.lineTableStart)), end = Int(mem.cpuWord(d.lineTableEnd))
        guard end >= start + 3 else { return [] }
        var lines: [BasicLine] = []
        for entry in stride(from: start, through: end - 3, by: 4) {
            let number = Int(mem.word(UInt16(entry)))
            let pointer = mem.word(UInt16(entry + 2))
            guard number > 0, number <= 32767, pointer > 0, pointer < 0x4000 else { continue }
            var tokens = mem.bytes(pointer, Int(mem.byte(pointer &- 1)))
            if (tokens.last == 0) {
                tokens.removeLast()
            }
            lines.append(BasicLine(number: number, entry: UInt16(entry), text: TIFileDecoder.detokenize(tokens).0,
                                   hasGosub: hasGosub(tokens)))
        }
        return lines.sorted { $0.number < $1.number }
    }

    /// A GOSUB token outside strings, line numbers and REM text.
    static func hasGosub(_ tokens: [UInt8]) -> Bool {
        var i = 0
        while (i < tokens.count) {
            switch (tokens[i]) {
            case 0x87:       return true
            case 0x9a:       return false                                    // REM: the rest is text
            case 0xc7, 0xc8: i += 2 + (i + 1 < tokens.count ? Int(tokens[i + 1]) : 0)  // a string: length, characters
            case 0xc9:       i += 3                                          // a line number
            default:         i += 1
            }
        }
        return false
    }

    static func snapshot(_ d: BasicDialect, _ mem: BasicMemory, lines: [BasicLine], pc: UInt16) -> BasicSnapshot {
        var s = BasicSnapshot()
        s.lines = lines
        s.isRunning = isProgramRunning(d, mem, pc: pc)
        s.currentLine = s.isRunning ? currentLineNumber(d, mem) : nil
        s.optionBase = Int(mem.cpuByte(d.optionBase))
        s.variables = variables(d, mem)
        s.stack = stack(d, mem, variables: s.variables)
        s.pabs = pabs(d, mem)
        s.pointers = pointers(d, mem)
        return s
    }

    // MARK: Symbol table

    /// Entry layout: flags (>80 string, >40 function, low 3 bits dimensions), name length, next
    /// entry, name pointer, then the value: 8 bytes, a string pointer, or a limit word per
    /// dimension followed by every element (limit + 1 per dimension, whatever OPTION BASE says).
    static func variables(_ d: BasicDialect, _ mem: BasicMemory) -> [BasicVariable] {
        let base = Int(mem.cpuByte(d.optionBase)) == 1 ? 1 : 0
        var result: [BasicVariable] = []
        var entry = mem.cpuWord(d.symbolTable)
        var seen = Set<UInt16>()
        while (entry != 0 && entry < 0x4000 && result.count < maxSymbols && seen.insert(entry).inserted) {
            let flags = mem.byte(entry)
            let name = TISectorDecoder.ascii(mem.bytes(mem.word(entry &+ 4), Int(mem.byte(entry &+ 1) & 0x0f)))
            let isString = flags & 0x80 != 0
            let isFunction = flags & 0x40 != 0
            let dimensions = Int(flags & 0x07)
            let valueStart = entry &+ 6
            if (isFunction) {
                result.append(BasicVariable(name: name, isString: isString, isFunction: true, limits: [], entry: entry,
                                            valueAddress: nil, stringAddress: nil, stringLength: 0,
                                            valueText: "DEF function", value: nil))
            } else if (dimensions == 0) {
                result.append(element(mem, name: name, isString: isString, entry: entry, at: valueStart))
            } else {
                let limits = (0..<dimensions).map { Int(mem.word(valueStart &+ UInt16($0 * 2))) }
                let first = valueStart &+ UInt16(dimensions * 2)
                let size = isString ? 2 : 8
                var elements: [BasicVariable] = []
                // Row-major over every allocated index, shown from OPTION BASE
                let counts = limits.map { $0 + 1 }
                let total = counts.reduce(1, *)
                for index in 0..<total where elements.count < maxElements {
                    var rest = index
                    var subscripts = [Int](repeating: 0, count: dimensions)
                    for dim in (0..<dimensions).reversed() {
                        subscripts[dim] = rest % counts[dim]
                        rest /= counts[dim]
                    }
                    guard subscripts.allSatisfy({ $0 >= base }) else { continue }
                    let elementName = name + "(" + subscripts.map(String.init).joined(separator: ",") + ")"
                    elements.append(element(mem, name: elementName, isString: isString, entry: entry,
                                            at: first &+ UInt16(index * size)))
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

    private static func element(_ mem: BasicMemory, name: String, isString: Bool, entry: UInt16, at address: UInt16) -> BasicVariable {
        if (isString) {
            // The slot points at the characters: a back pointer word and a length byte before them, the length again after
            let pointer = mem.word(address)
            let length = pointer == 0 ? 0 : Int(mem.byte(pointer &- 1))
            let text = TISectorDecoder.ascii(mem.bytes(pointer, length))
            return BasicVariable(name: name, isString: true, isFunction: false, limits: [], entry: entry,
                                 valueAddress: address, stringAddress: pointer == 0 ? nil : pointer, stringLength: length,
                                 valueText: "\"" + text + "\"", value: .string(text))
        }
        let text = TISectorDecoder.radix100(mem.bytes(address, 8))
        return BasicVariable(name: name, isString: false, isFunction: false, limits: [], entry: entry,
                             valueAddress: address, stringAddress: nil, stringLength: 0,
                             valueText: text ?? "not a number", value: text.flatMap(Double.init).map { .number($0) })
    }

    /// The variable or element `target` names (`X`, `A$`, `B(1,2)`), with every VRAM byte a write to it
    /// changes: a number's 8 bytes, a string's pointer slot, every element of a whole array.
    static func resolve(_ target: String, _ d: BasicDialect, _ mem: BasicMemory) -> (variable: BasicVariable, ranges: [ClosedRange<UInt16>])? {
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

    static func ranges(of variable: BasicVariable) -> [ClosedRange<UInt16>] {
        if let elements = variable.elements {
            return elements.flatMap { ranges(of: $0) }
        }
        guard let address = variable.valueAddress else { return [] }
        // A string assignment, even of the same text, writes a new string and then its pointer slot;
        // the characters themselves aren't watched, since garbage collection moves them
        return [address...(address &+ (variable.isString ? 1 : 7))]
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
        ("PAB free space", 0x833a, "Free space for PABs"),
        ("PAB list", 0x833c, "The first open file's entry"),
        ("Symbol table", 0x833e, "The first variable's entry"),
        ("Symbol free space", 0x8340, "Free space for the symbol table"),
        ("Run flag", 0x8344, "Non-zero while a program runs"),
        ("Top of memory", 0x8370, "The end of usable VRAM"),
    ]

    static func pointers(_ d: BasicDialect, _ mem: BasicMemory) -> [BasicPointer] {
        return pointerNames.map { BasicPointer(name: $0.name, address: $0.address, value: mem.cpuWord($0.address), help: $0.help) }
    }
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
