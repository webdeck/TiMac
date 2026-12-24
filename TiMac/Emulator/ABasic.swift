//
//  ABasic.swift
//  TiMac
//
//  Reads the Geneve's ABASIC (Advanced BASIC) from physical memory for the BASIC Explorer: its
//  listing, variables, stack, files and links. Names in comments are the labels of ABASIC's own
//  source (github.com/BeeryMiller/ABasic). See docs/basic-explorer.md.
//

import Foundation


/// Where a version of ABASIC keeps its line loop, found by the code itself.
struct ABasicLoop: Equatable {
    /// EXEC10: about to read and run the line at CLINE
    let lineStart: UInt16
    /// EXEC16: about to run a statement, R12 at its first token
    let statement: UInt16
    /// EXRTN4: a line has ended and CLINE is still at it
    let lineDone: UInt16
    /// MEMTBL: the task's physical pages, by the number ABASIC uses for them
    let pageTable: UInt16

    enum Hook { case lineStart, statement, lineDone }

    /// The hook at `pc`, from the code there: the loop in every version of ABASIC seen. `word` reads the task's own memory.
    static func hook(at pc: UInt16, _ word: (UInt16) -> UInt16) -> Hook? {
        switch word(pc) {
        case 0xc80c:    // MOV R12,@SMTSRT after MOV @XFLAG,R0 and JNE
            return word(pc &+ 2) == 0xf212 && word(pc &- 2) >> 8 == 0x16 && word(pc &- 4) == 0xf224 ? .statement : nil
        case 0x06a0:    // BL @GETPGM, then the above
            return word(pc &+ 4) == 0xc020 && word(pc &+ 6) == 0xf224 && word(pc &+ 8) >> 8 == 0x16
                && word(pc &+ 10) == 0xc80c && word(pc &+ 12) == 0xf212 ? .lineStart : nil
        case 0x6820:    // S @CW04,@CLINE; C @CLINE,@ELINE; JHE EXEC10. Three other places lack the JHE
            return word(pc &+ 4) == 0xf20a && word(pc &+ 6) == 0x8820 && word(pc &+ 8) == 0xf20a
                && word(pc &+ 10) == 0xf206 && word(pc &+ 12) >> 8 == 0x14 ? .lineDone : nil
        default:
            return nil
        }
    }

    static func word(_ a: UInt16, headerPage page: Int, _ byte: (Int) -> UInt8) -> UInt16 {
        let offset = page * 0x2000 + Int(a & 0x1fff)
        return UInt16(byte(offset)) << 8 | UInt16(byte(offset + 1))
    }

    /// Looks through a task's header page, where ABASIC has the loop. Nil if it isn't ABASIC.
    init?(headerPage page: Int, _ byte: (Int) -> UInt8) {
        func word(_ a: UInt16) -> UInt16 { Self.word(a, headerPage: page, byte) }
        for pc in stride(from: UInt16(0x0400), to: 0x1ff0, by: 2) where byte(page * 0x2000 + Int(pc)) == 0x68 && Self.hook(at: pc, word) == .lineDone {
            let start = pc &+ 14 &+ UInt16(bitPattern: Int16(Int8(truncatingIfNeeded: word(pc &+ 12)))) &* 2
            let getLine = word(start &+ 2)
            // GETPGM maps the line's page: MOVB @PGMMAP(R2),@>F113
            guard start < 0x2000, Self.hook(at: start, word) == .lineStart, getLine < 0x1ff0,
                  word(getLine &+ 8) == 0xd822, word(getLine &+ 12) == 0xf113 else { continue }
            let table = word(getLine &+ 10) &- 8
            guard (0xf800..<0xff00).contains(table) else { continue }
            (lineStart, statement, lineDone, pageTable) = (start, start &+ 10, pc, table)
            return
        }
        return nil
    }
}


/// A place in ABASIC's data space: a page number of its own and an offset into the 8K page.
struct ABasicAddress: Equatable, Hashable {
    let page: Int
    let offset: Int

    var linear: Int { page * 0x2000 + offset }
    var isNull: Bool { page == 0 && offset == 0 }

    static func + (a: ABasicAddress, n: Int) -> ABasicAddress { ABasicAddress(page: a.page, offset: a.offset + n) }
}


struct ABasicReader {
    /// A byte of the Geneve's physical memory
    let byte: (Int) -> UInt8
    /// The task's header page, which holds the loop
    let task: Int
    /// The page at >E000, with the variables and the value stack
    let top: Int
    let loop: ABasicLoop
    /// ABASIC's R9, the value stack's top entry
    let stackTop: UInt16
    /// ABASIC's R12, the next token in the line buffer
    let programPointer: UInt16
    /// Nil when another task is the current one
    let pc: UInt16?

    /// Its variables, at the same addresses in every version (`160/VARY1`, `VARY2`)
    enum Address {
        static let lineTableStart: UInt16 = 0xf206, lineTableEnd: UInt16 = 0xf208, currentLine: UInt16 = 0xf20a, firstLine: UInt16 = 0xf20c, programEnd: UInt16 = 0xf20e
        static let statementStart: UInt16 = 0xf212, stringStart: UInt16 = 0xf21a, stringEnd: UInt16 = 0xf21e
        static let programFlags: UInt16 = 0xf222, eventFlags: UInt16 = 0xf224, pabs: UInt16 = 0xf228, lineNumber: UInt16 = 0xf246
        static let optionBase: UInt16 = 0xf25a
        static let callDepth: UInt16 = 0xf2b8, symbolCount: UInt16 = 0xf2ba, subCount: UInt16 = 0xf2bc
        static let symbolTable: UInt16 = 0xf2be, subTable: UInt16 = 0xf2c2, symbolEnd: UInt16 = 0xf2c6
        static let dataLine: UInt16 = 0xf2ca, errorLine: UInt16 = 0xf2cc, dataPointer: UInt16 = 0xf2ce
        static let error: UInt16 = 0xf2d4, assembly: UInt16 = 0xf2fa
        static let subFrame: UInt16 = 0xf402, functionKeys: UInt16 = 0xf480, lineBuffer: UInt16 = 0xf604
        static let keyEvents: UInt16 = 0xfc9a, mouseEvents: UInt16 = 0xfcda
        static let stack: UInt16 = 0xe000, stackLimit: UInt16 = 0xef80
    }

    static let entrySize: UInt16 = 16
    private static let maxSymbols = 1000, maxLines = 0x4000

    /// Nil when the page table doesn't start with the task's own pages: another program, or ABASIC still loading.
    init?(task: Int, top: Int, loop: ABasicLoop, stackTop: UInt16, programPointer: UInt16, pc: UInt16?, byte: @escaping (Int) -> UInt8) {
        (self.task, self.top, self.loop, self.stackTop, self.programPointer, self.pc, self.byte) = (task, top, loop, stackTop, programPointer, pc, byte)
        guard ownPage(0) == task, ownPage(7) == top else { return nil }
    }


    // MARK: Memory

    /// Where the >E000->FFFF block's address is in physical memory
    func physical(_ address: UInt16) -> Int { top * 0x2000 + Int(address & 0x1fff) }
    func own(_ address: UInt16) -> UInt8 { byte(physical(address)) }
    func ownWord(_ address: UInt16) -> UInt16 { UInt16(own(address)) << 8 | UInt16(own(address &+ 1)) }
    /// The physical page MEMTBL has for ABASIC's page `n`, 0 for none
    private func ownPage(_ n: Int) -> Int { (0..<256).contains(n) ? Int(own(loop.pageTable &+ UInt16(n))) : 0 }

    /// Program space: 64K in the eight pages from PGMMAP (MEMTBL + 8), at its high end
    func programCell(_ address: UInt16) -> Int { ownPage(8 + Int(address >> 13)) * 0x2000 + Int(address & 0x1fff) }
    private func programByte(_ address: UInt16) -> UInt8 { byte(programCell(address)) }
    private func programWord(_ address: UInt16) -> UInt16 { UInt16(programByte(address)) << 8 | UInt16(programByte(address &+ 1)) }

    /// Data space, from DATBUF (MEMTBL + 16): symbol tables and values from the bottom, strings from the top
    func dataCell(_ a: ABasicAddress) -> Int { ownPage(16 + a.linear >> 13) * 0x2000 + (a.linear & 0x1fff) }
    func dataCells(_ a: ABasicAddress, _ count: Int) -> [Int] { (0..<count).map { dataCell(a + $0) } }
    private func dataByte(_ a: ABasicAddress) -> UInt8 { byte(dataCell(a)) }
    private func dataWord(_ a: ABasicAddress) -> UInt16 { UInt16(dataByte(a)) << 8 | UInt16(dataByte(a + 1)) }
    private func dataAddress(_ a: ABasicAddress) -> ABasicAddress { ABasicAddress(page: Int(dataWord(a) & 0xff), offset: Int(dataWord(a + 2) & 0x3fff)) }
    private func ownAddress(_ a: UInt16) -> ABasicAddress { ABasicAddress(page: Int(ownWord(a) & 0xff), offset: Int(ownWord(a &+ 2) & 0x3fff)) }


    // MARK: Program

    /// A program is running, or stopped in the middle of a line, rather than a typed command
    var isProgramRunning: Bool { ownWord(Address.programFlags) & 0xc000 == 0xc000 }

    private var lineTable: ClosedRange<UInt16>? {
        let start = ownWord(Address.lineTableStart), end = ownWord(Address.lineTableEnd)
        return start != 0 && end >= start && (end - start) % 4 == 0 && Int(end) + 3 <= 0xffff ? start...end : nil
    }

    private func number(at entry: UInt16) -> Int? {
        guard let table = lineTable, table.contains(entry) else { return nil }
        return Int(programWord(entry) & 0x7fff)
    }

    /// The current line is the one RUN started at (`BLINE`)
    var isAtFirstLine: Bool { ownWord(Address.currentLine) == ownWord(Address.firstLine) }
    var currentLine: Int? { isProgramRunning ? number(at: ownWord(Address.currentLine)) : nil }
    /// At `lineDone`: the line that runs next, nil when the program ends
    var nextLine: Int? { isProgramRunning ? number(at: ownWord(Address.currentLine) &- 4) : nil }
    /// Changes when a name can be another variable, or a variable can have moved: SUBs, their
    /// arguments, the symbol tables and OPTION BASE
    var symbolStamp: [UInt8] {
        (Array(Address.callDepth..<Address.symbolEnd &+ 4) + Array(Address.subFrame..<Address.subFrame &+ 4) + [Address.optionBase, Address.optionBase &+ 1]).map(own)
    }

    /// GOSUBs and CALLs not returned from
    var callDepth: Int { stackEntries().filter { own($0) == 0 && [0x17, 0x1c].contains(own($0 &+ 1)) }.count }
    var hook: ABasicLoop.Hook? { pc == loop.lineStart ? .lineStart : pc == loop.statement ? .statement : pc == loop.lineDone ? .lineDone : nil }

    /// The bytes the listing is made from, to tell when it has changed
    var programBytes: [UInt8] {
        guard let table = lineTable else { return [] }
        let pages = (0..<8).map { ownPage(8 + $0) * 0x2000 }
        return (Int(table.lowerBound)...0xffff).map { byte(pages[$0 >> 13] + $0 & 0x1fff) }
    }

    /// Tokens without the closing >00. A length of 0 stands for one too long for its byte: then up to the >00.
    private func tokens(at pointer: UInt16) -> [UInt8] {
        let length = Int(programByte(pointer &- 1))
        let bytes = (0..<(length == 0 ? 256 : length)).map { programByte(pointer &+ UInt16($0)) }
        var i = 0
        while (i < bytes.count && bytes[i] != 0) {
            i += Self.tokenLength(bytes, i)
        }
        return Array(bytes.prefix(i))
    }

    private static func tokenLength(_ t: [UInt8], _ i: Int) -> Int {
        switch t[i] {
        case 0x83, 0x9a: return max(1, (t[i...].firstIndex(of: 0) ?? t.count) - i)    // ! and REM: the rest is text
        case 0xad, 0xe3: return 2
        case 0xc7, 0xc8: return 2 + (i + 1 < t.count ? Int(t[i + 1]) : 0)
        case 0xc9:       return 3
        default:         return 1
        }
    }

    private static func name(_ t: [UInt8], at i: Int) -> String? {
        guard i + 1 < t.count, t[i] == 0xc8, i + 2 + Int(t[i + 1]) <= t.count else { return nil }
        return TISectorDecoder.ascii(Array(t[(i + 2)..<(i + 2 + Int(t[i + 1]))]))
    }

    private struct ProgramLine {
        let number: Int, entry: UInt16, tokens: [UInt8]
        /// Where each token starts
        var starts: [Int] {
            var result: [Int] = [], i = 0
            while (i < tokens.count) {
                result.append(i)
                i += ABasicReader.tokenLength(tokens, i)
            }
            return result
        }
    }

    private func programLines() -> [ProgramLine] {
        guard let table = lineTable, table.count / 4 < Self.maxLines else { return [] }
        return stride(from: Int(table.upperBound), through: Int(table.lowerBound), by: -4).map {
            let entry = UInt16($0)
            return ProgramLine(number: Int(programWord(entry) & 0x7fff), entry: entry, tokens: tokens(at: programWord(entry &+ 2)))
        }
    }

    func lines() -> [BasicLine] {
        let program = programLines()
        func subName(_ line: ProgramLine) -> String? { line.tokens.first == 0xa1 ? Self.name(line.tokens, at: 1) : nil }
        let subs = Set(program.compactMap(subName))
        var sub: String?
        return program.map { line in
            let starts = line.starts
            sub = subName(line) ?? sub
            let calls = starts.contains { line.tokens[$0] == 0x87 || (line.tokens[$0] == 0x9d && Self.name(line.tokens, at: $0 + 1).map(subs.contains) == true) }
            var result = BasicLine(number: line.number, entry: line.entry, text: TIFileDecoder.detokenize(line.tokens, isABASIC: true).0, hasGosub: calls)
            result.subprogram = sub
            if (starts.contains { line.tokens[$0] == 0xa8 }) {
                sub = nil
            }
            return result
        }
    }

    /// Which characters of the current line's text are the statement about to run (or running)
    func statementRange(in text: String) -> Range<Int>? {
        let entry = ownWord(Address.currentLine)
        guard isProgramRunning, pc != loop.lineDone, number(at: entry) != nil else { return nil }
        let pointer = programWord(entry &+ 2), tokens = tokens(at: pointer)
        // GETPGM copies whole words, so the line starts at an odd address in the buffer if it does in the program
        let buffer = Address.lineBuffer | (pointer & 1)
        let at = pc == loop.lineStart ? buffer : pc == loop.statement ? programPointer : ownWord(Address.statementStart)
        guard at >= buffer, Int(at - buffer) < tokens.count else { return nil }
        // It can be at the :: before the statement
        let start = Int(at - buffer) + (tokens[Int(at - buffer)] == 0x82 ? 1 : 0)
        guard start < tokens.count else { return nil }
        var end = start
        // In THEN's part it also ends at the ELSE
        while (end < tokens.count && tokens[end] != 0x82 && !(tokens[end] == 0x81 && tokens[start] != 0x84)) {
            end += Self.tokenLength(tokens, end)
        }
        let before = TIFileDecoder.detokenize(Array(tokens[..<start]), isABASIC: true).0
        let statement = TIFileDecoder.detokenize(Array(tokens[start..<min(end, tokens.count)]), isABASIC: true).0.trimmingCharacters(in: .whitespaces)
        let from = text.index(text.startIndex, offsetBy: before.count, limitedBy: text.endIndex) ?? text.endIndex
        guard !statement.isEmpty, let range = text.range(of: statement, range: from..<text.endIndex) else { return nil }
        let first = text.distance(from: text.startIndex, to: range.lowerBound)
        return first..<(first + statement.count)
    }


    // MARK: Variables

    /// A symbol table: a list of (header, next, name, value). The header has the type, the dimensions and where the value is.
    private struct Table {
        let first: ABasicAddress, count: Int
    }

    private struct Symbol {
        let at: ABasicAddress, header: UInt16, name: String
        var value: ABasicAddress { at + Int(header & 0x0f) * 2 }
        var type: Int { Int(header >> 8 & 7) }
        var isFunction: Bool { header & 0x8000 != 0 }
        var dimensions: Int { header & 0x80 != 0 ? Int(header >> 4 & 7) : 0 }
        /// An array parameter of a SUB: its value is the address of the caller's array
        var isShared: Bool { header & 0x1000 != 0 }
    }

    private func symbols(_ table: Table) -> [Symbol] {
        var result: [Symbol] = [], at = table.first, seen = Set<Int>()
        while (result.count < min(table.count, Self.maxSymbols) && seen.insert(at.linear).inserted) {
            let length = Int(dataByte(at + 6)), next = dataWord(at + 2)
            guard (1...32).contains(length) else { break }
            result.append(Symbol(at: at, header: dataWord(at), name: TISectorDecoder.ascii((0..<length).map { dataByte(at + 7 + $0) })))
            guard next & 0x8000 == 0 else { break }
            at = dataAddress(at + 2)
        }
        return result
    }

    private var currentTable: Table { Table(first: ownAddress(Address.symbolTable), count: Int(ownWord(Address.symbolCount))) }

    /// The program's SUBs, and each one's symbol table. Built-in CALLs share the list, with a routine's number in the value.
    private func subs() -> [(name: String, record: ABasicAddress, table: Table)] {
        symbols(Table(first: ownAddress(Address.subTable), count: Int(ownWord(Address.subCount)))).compactMap {
            let record = dataAddress($0.value + 2)
            guard dataWord($0.value) == 0, !record.isNull else { return nil }
            return ($0.name, record, Table(first: dataAddress(record + 10), count: Int(dataWord(record + 14))))
        }
    }

    /// The main program's symbols, also in a SUB: the outermost CALL saved them in its stack mark.
    private var mainTable: Table {
        guard ownWord(Address.callDepth) != 0, let mark = stackEntries().last(where: { own($0 &+ 1) == 0x1c && own($0) == 0 }) else { return currentTable }
        return Table(first: ownAddress(mark &+ 4), count: Int(ownWord(mark &+ 8)))
    }

    /// The main program, then each SUB
    func scopes() -> [BasicScope] {
        [BasicScope(name: nil, variables: symbols(mainTable).map { variable($0) })]
            + subs().map { BasicScope(name: $0.name, variables: symbols($0.table).map { variable($0) }) }
    }

    /// The variable or element `target` names where the program is now: in a SUB, the SUB's own
    func resolve(_ target: String) -> BasicVariable? {
        let wanted = target.replacingOccurrences(of: " ", with: "").uppercased()
        let name = wanted.split(separator: "(").first.map(String.init) ?? wanted
        guard let symbol = symbols(currentTable).first(where: { $0.name == name }) else { return nil }
        let found = variable(symbol)
        return wanted == name ? found : found.elements?.first { $0.name == wanted }
    }

    private func variable(_ symbol: Symbol) -> BasicVariable {
        let isString = symbol.type == 5
        func plain(_ text: String, isFunction: Bool = false, limits: [Int] = []) -> BasicVariable {
            BasicVariable(name: symbol.name, isString: isString, isFunction: isFunction, limits: limits, entry: UInt16(truncatingIfNeeded: symbol.at.linear),
                          valueAddress: nil, stringAddress: nil, stringLength: 0, valueText: text, value: nil)
        }
        if (symbol.isFunction) {
            return plain("DEF function", isFunction: true)
        }
        guard symbol.dimensions > 0 else { return element(symbol, name: symbol.name, at: symbol.value) }
        let array = symbol.isShared ? dataAddress(symbol.value) : symbol.value
        guard !array.isNull else { return plain("array parameter, not in a CALL") }

        // Each dimension's size with an index 0, which OPTION BASE 1 leaves out; the elements are after room for eight
        let base = Int(ownWord(Address.optionBase)) == 0 ? 0 : 1
        let limits = (0..<symbol.dimensions).map { Int(dataWord(array + $0 * 2)) - 1 }
        guard limits.allSatisfy({ $0 >= base }) else { return plain("array") }
        let counts = limits.map { $0 + 1 - base }
        let total = counts.reduce(1) { $0.multipliedReportingOverflow(by: $1).overflow ? Int.max : $0 * $1 }
        let size = symbol.type == 1 ? 2 : isString ? 4 : 8
        let elements = (0..<min(total, BasicReader.maxElements)).map { index -> BasicVariable in
            var rest = index, subscripts = counts
            for d in counts.indices.reversed() {
                subscripts[d] = rest % counts[d] + base
                rest /= counts[d]
            }
            return element(symbol, name: symbol.name + "(" + subscripts.map(String.init).joined(separator: ",") + ")", at: array + 16 + index * size)
        }
        var result = plain("array (" + limits.map { "\(base) TO \($0)" }.joined(separator: ", ") + ")"
                           + (total > elements.count ? ", first \(elements.count) shown" : ""), limits: limits)
        result.elements = elements
        return result
    }

    private func element(_ symbol: Symbol, name: String, at address: ABasicAddress) -> BasicVariable {
        let entry = UInt16(truncatingIfNeeded: symbol.at.linear), shown = UInt16(truncatingIfNeeded: address.linear)
        if (symbol.type == 5) {
            let string = dataAddress(address)
            // At most MAXSTR characters; the length is before them and after them
            let length = string.isNull ? 0 : min(1024, Int(dataWord(string + -2)))
            let text = TISectorDecoder.ascii((0..<length).map { dataByte(string + $0) })
            var result = BasicVariable(name: name, isString: true, isFunction: false, limits: [], entry: entry, valueAddress: shown,
                                       stringAddress: length == 0 ? nil : UInt16(truncatingIfNeeded: string.linear), stringLength: length,
                                       valueText: "\"" + text + "\"", value: .string(text))
            result.cells = dataCells(address, 4)
            result.stringCells = dataCells(string, length)
            return result
        }
        let isInteger = symbol.type == 1
        let cells = dataCells(address, isInteger ? 2 : 8)
        let text = numberText(cells.map(byte), isInteger: isInteger)
        var result = BasicVariable(name: name, isString: false, isFunction: false, limits: [], entry: entry, valueAddress: shown,
                                   stringAddress: nil, stringLength: 0, valueText: text ?? "not a number", value: text.flatMap(Double.init).map { .number($0) })
        result.cells = cells
        return result
    }

    private func numberText(_ bytes: [UInt8], isInteger: Bool) -> String? {
        isInteger ? String(Int16(bitPattern: UInt16(bytes[0]) << 8 | UInt16(bytes[1]))) : TISectorDecoder.radix100(bytes)
    }


    // MARK: Value stack

    /// The entries' addresses, the top first
    private func stackEntries() -> [UInt16] {
        guard stackTop % Self.entrySize == 0, stackTop > Address.stack, stackTop <= Address.stackLimit else { return [] }
        return stride(from: stackTop, to: Address.stack, by: -Int(Self.entrySize)).map { $0 }
    }

    /// 16-byte entries: a scope and a type, then a number at 4, an address at 4, a string at 8, or for control a line at 2
    func stack(scopes: [BasicScope]) -> [BasicStackEntry] {
        var names: [Int: String] = [:]
        for scope in scopes {
            for variable in scope.variables {
                for v in [variable] + (variable.elements ?? []) {
                    if let cell = v.cells.first {
                        names[cell] = v.name
                    }
                }
            }
        }
        let subs = self.subs()
        func word(_ entry: UInt16, _ offset: UInt16) -> UInt16 { ownWord(entry &+ offset) }
        func operand(_ entry: UInt16) -> String {
            let type = own(entry &+ 1), bytes = (4..<12).map { own(entry &+ $0) }
            if (own(entry) == 0x20 || own(entry) == 0x40) {
                let name = names[dataCell(ownAddress(entry &+ 4))]
                return name ?? ">\(word(entry, 4).hex()):\(word(entry, 6).hex())"
            }
            if (type == 5) {
                let string = ownAddress(entry &+ 8), length = min(1024, Int(word(entry, 12)))
                return "\"" + TISectorDecoder.ascii((0..<length).map { dataByte(string + $0) }) + "\""
            }
            return numberText(bytes, isInteger: type == 1) ?? "?"
        }

        var result: [BasicStackEntry] = []
        let entries = stackEntries()
        var i = 0
        while (i < entries.count) {
            let entry = entries[i], line = "line \(word(entry, 2) & 0x7fff)"
            var detail = operand(entry), kind = "Value"
            i += 1
            if (own(entry) == 0) {
                switch own(entry &+ 1) {
                case 0x17:
                    (kind, detail) = ("GOSUB", word(entry, 10) == 0xffff ? "key or mouse, from \(line)" : "from \(line)")
                case 0x18 where i + 2 < entries.count:
                    // Under it the step, the limit and the variable
                    (kind, detail) = ("FOR", "\(operand(entries[i + 2])) TO \(operand(entries[i + 1])) STEP \(operand(entries[i])), \(line)")
                    i += 3
                case 0x19: (kind, detail) = ("WHILE", line)
                case 0x1a: (kind, detail) = ("WEND", line)
                case 0x1b:
                    let record = ownAddress(entry &+ 8)
                    (kind, detail) = ("SUB", (subs.first { $0.record == record }?.name ?? "?") + ", \(word(entry, 2)) argument\(word(entry, 2) == 1 ? "" : "s")")
                case 0x1c: (kind, detail) = ("CALL", "from \(line)")
                case 0x1d: (kind, detail) = ("DEF", "")
                case 0x1e: (kind, detail) = ("DEF call", "from \(line)")
                case 0x1f: (kind, detail) = ("Error", line)
                default:   (kind, detail) = ("?", (0..<16).map { own(entry &+ $0).hex() }.joined(separator: " "))
                }
            } else if (own(entry) == 0x20 || own(entry) == 0x40) {
                kind = "Variable"
            }
            result.append(BasicStackEntry(address: entry, kind: kind, detail: detail))
        }
        return result
    }


    // MARK: Files and links

    /// Sixteen PABs of 64 bytes, in MDOS's layout; file number 0 is a free one
    func files() -> [BasicPAB] {
        let first = ownAddress(Address.pabs)
        return (0..<16).compactMap { i in
            let pab = first + i * 64
            let number = Int(dataByte(pab + 57))
            guard number != 0 else { return nil }
            let length = min(40, Int(dataByte(pab + 15)))
            return BasicPAB(address: UInt16(truncatingIfNeeded: pab.linear), fileNumber: number, opcode: dataByte(pab), flags: dataByte(pab + 1),
                            buffer: dataWord(pab + 4), recordLength: Int(dataWord(pab + 8)), characterCount: Int(dataWord(pab + 12)),
                            record: Int(dataWord(pab + 6)), fileName: TISectorDecoder.ascii((0..<length).map { dataByte(pab + 16 + $0) }))
        }
    }

    /// ASMPTR points into MEMTBL, at the page an assembly program sees at >2000
    private func assemblyByte(_ address: UInt16) -> UInt8 {
        byte(Int(own(ownWord(Address.assembly) &+ (address >> 13) &- 1)) * 0x2000 + Int(address & 0x1fff))
    }
    private func assemblyWord(_ address: UInt16) -> UInt16 { UInt16(assemblyByte(address)) << 8 | UInt16(assemblyByte(address &+ 1)) }

    /// After CALL INIT, the names CALL LINK finds: from LFA (>2004) up to >E000, ABASIC's own routines last
    func links() -> [BasicLink] {
        let pointer = ownWord(Address.assembly)
        guard pointer > loop.pageTable, pointer < loop.pageTable &+ 250, assemblyWord(0x2006) == 0xaa55 else { return [] }
        let start = assemblyWord(0x2004)
        guard (0xc000..<0xe000).contains(start), (0xe000 - start) % 8 == 0 else { return [] }
        return stride(from: start, to: 0xe000, by: 8).map { entry in
            BasicLink(name: TISectorDecoder.ascii((0..<6).map { assemblyByte(entry &+ $0) }).trimmingCharacters(in: .whitespaces),
                      address: assemblyWord(entry &+ 6), entry: entry)
        }
    }


    // MARK: Pointers and status

    func pointers() -> [BasicPointer] {
        // Name, address, whether it's a data space address (page and offset), help
        let list: [(String, UInt16, Bool, String)] = [
            ("Line table start", Address.lineTableStart, false, "ELINE: the entry of the highest line number, in the 64K of program space"),
            ("Line table end", Address.lineTableEnd, false, "SLINE: the entry of the lowest line number"),
            ("Current line", Address.currentLine, false, "CLINE: the line table entry of the line being run"),
            ("Program end", Address.programEnd, false, "PGMEND: the end of program space"),
            ("Statement start", Address.statementStart, false, "SMTSRT: the statement being run, in the line buffer at >F604"),
            ("Symbol table", Address.symbolTable, true, "SYMTAB: the first variable of the main program, or of the SUB being run. A page of data space, then an offset"),
            ("SUB table", Address.subTable, true, "SUBTAB: the first subprogram the program CALLs or defines"),
            ("Symbols end", Address.symbolEnd, true, "SYMEND: the end of the symbol tables and values"),
            ("String space start", Address.stringEnd, true, "STREND: the string made last, as strings grow down"),
            ("String space end", Address.stringStart, true, "STRSTR: the top of string space"),
            ("PAB list", Address.pabs, true, "PABLST: sixteen PABs of 64 bytes"),
            ("DATA line", Address.dataLine, false, "DLINE: the line table entry of the DATA line READ uses next"),
            ("Program flags", Address.programFlags, false, "PFLAG: >8000 a program, >4000 it runs, >2000 it's protected, >0080 ON BREAK NEXT"),
            ("Event flags", Address.eventFlags, false, "XFLAG: checked before every statement. >8000 and >4000 trace, >0800 a function key armed, >0400 the mouse, >0080 the break key was pressed"),
        ]
        return list.map { name, address, isData, help in
            var pointer = BasicPointer(name: name, address: address, value: ownWord(address), help: help)
            pointer.valueText = isData ? ">\(ownWord(address).hex()):\(ownWord(address &+ 2).hex())" : nil
            return pointer
        } + [BasicPointer(name: "Value stack top", address: 0xf012, value: stackTop, help: "R9: the top entry; the stack goes from >E000 up to >EF80")]
    }

    /// The Status tab: what only ABASIC has
    func status() -> [BasicStatusGroup] {
        func lineText(_ entry: UInt16) -> String { number(at: entry).map { "line \($0)" } ?? "none" }

        var events = [("ON ERROR", ownWord(Address.errorLine) == 0 ? "off: an error stops the program" : lineText(ownWord(Address.errorLine))),
                      ("ON BREAK", ownWord(Address.programFlags) & 0x80 != 0 ? "NEXT" : "STOP")]
        for key in 1...16 {
            let at = Address.keyEvents &+ UInt16(key - 1) * 4, flags = ownWord(at), line = ownWord(at &+ 2)
            guard flags != 0 || line != 0 else { continue }
            events.append(("ON KEY(\(key))", (line == 0 ? "no line" : "line \(line)") + (flags == 0 ? ", off" : flags & 1 != 0 ? ", stopped" : ", on")))
        }
        for button in 1...3 {
            let line = ownWord(Address.mouseEvents &+ UInt16(button - 1) * 2)
            guard line != 0 else { continue }
            events.append(("ON MOUSE(\(button))", "line \(line)"))
        }

        let symbolEnd = ownAddress(Address.symbolEnd).linear, stringEnd = ownAddress(Address.stringEnd).linear, stringStart = ownAddress(Address.stringStart).linear
        let table = lineTable
        let stackUsed = stackTop >= Address.stack ? Int(stackTop - Address.stack) : 0
        func size(_ n: Int) -> String { "\(max(0, n).formatted(.number.grouping(.never))) bytes" }
        let memory = [
            ("Program", table.map { size(0x10000 - Int($0.lowerBound)) + ", \(size(Int($0.lowerBound))) free" } ?? "none"),
            ("Variables", size(symbolEnd)),
            ("Strings", size(stringStart - stringEnd)),
            ("Variables and strings free", size(stringEnd - symbolEnd)),
            ("Value stack", "\(size(stackUsed)), \(size(Int(Address.stackLimit - Address.stack) - stackUsed)) free"),
        ]

        let code = Int(own(Address.error &+ 8))
        var errors = [("Last error", code == 0 ? "none" : "\(code): \(errorMessage(code) ?? "?")")]
        if (own(Address.error &+ 1) == 0x1f) {
            errors.append(("In its handler, from", "line \(ownWord(Address.error &+ 2) & 0x7fff)"))
        }
        errors.append(("DATA for READ", lineText(ownWord(Address.dataLine))))

        // Ten keys, then the default folder and printer in the next two places
        let keys = (0..<12).map { i -> (String, String) in
            let string = ownAddress(Address.functionKeys &+ UInt16(i) * 4)
            let length = string.isNull ? 0 : min(80, Int(dataWord(string)))
            return (i < 10 ? "F\(i + 1)" : i == 10 ? "Default folder" : "Printer",
                    TISectorDecoder.ascii((0..<length).map { dataByte(string + 2 + $0) }))
        }
        return [BasicStatusGroup(name: "Events", rows: events), BasicStatusGroup(name: "Memory", rows: memory),
                BasicStatusGroup(name: "Error and DATA", rows: errors), BasicStatusGroup(name: "Function keys", rows: keys)]
    }

    /// The text for a BASIC error number, from LOOKUP's table in ABASIC's page 4 at >4000, found by its code:
    /// MOV @ERRTAB(R1),R1; MOVB *R1+,@EENTRY+8. ABASIC's own number for the error is gone once ON ERROR took it.
    private func errorMessage(_ code: Int) -> String? {
        func word(_ a: Int) -> Int { Int(byte(task * 0x2000 + a)) << 8 | Int(byte(task * 0x2000 + a + 1)) }
        guard let at = stride(from: 0x400, to: 0x1ff0, by: 2).first(where: { word($0) == 0xc061 && word($0 + 4) == 0xd831 && word($0 + 6) == 0xf2dc }) else { return nil }
        func message(_ a: Int) -> Int { (0x4000..<0x6000).contains(a) ? Int(byte(ownPage(4) * 0x2000 + a & 0x1fff)) : 0 }
        for i in 0...66 {
            let entry = word(at + 2) + i * 2, text = message(entry) << 8 | message(entry + 1)
            if (message(text) == code) {
                return TISectorDecoder.ascii((0..<message(text + 1)).map { UInt8(message(text + 2 + $0)) }).trimmingCharacters(in: .whitespaces)
            }
        }
        return nil
    }


    // MARK: Snapshot

    func snapshot(lines: [BasicLine]) -> BasicSnapshot {
        var s = BasicSnapshot()
        s.dialect = Self.dialectName
        s.lines = lines
        s.isRunning = isProgramRunning
        s.currentLine = hook == .lineDone ? nextLine : currentLine
        s.optionBase = ownWord(Address.optionBase) == 0 ? 0 : 1
        if let line = lines.first(where: { $0.number == s.currentLine }) {
            s.statement = statementRange(in: line.text)
        }
        s.scopes = scopes()
        s.variables = s.scopes.first?.variables ?? []
        s.stack = stack(scopes: s.scopes)
        s.pointers = pointers()
        s.pabs = files()
        s.links = links()
        s.status = status()
        return s
    }

    static let dialectName = "ABASIC"
}
