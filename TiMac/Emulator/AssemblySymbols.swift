//
//  AssemblySymbols.swift
//  TiMac
//
//  Labels for the debugger: reads xas99's listing (-L, with or without -S) and symbol file (-E), and
//  the TI assembler's listing (such as the console ROM's source), the console GROMs' GPL listing and xga99's,
//  finds which module of a loaded program each belongs to, and relocates it. No emulator state,
//  so tools/object-loader-check compiles it alone. See docs/object-files.md.
//

import Foundation


/// One listing or -E file, not yet relocated
struct SymbolFile {
    struct Symbol: Equatable {
        let name: String
        let value: Int
        var isRelocatable: Bool
        /// An EQU's number, which may be no address at all; in an -E file, any absolute name
        var isEquate = false
    }

    /// Without its extension, as `ObjectLoader.File.name`
    let name: String
    private(set) var symbols: [Symbol] = []
    /// The bytes a listing shows that linking doesn't change: address, then byte
    private(set) var relocatableBytes: [Int: UInt8] = [:]
    private(set) var absoluteBytes: [Int: UInt8] = [:]

    /// A source line of a GPL listing, and the names its operands use
    struct GPLLine {
        struct Name {
            /// As written: `FAC+2`
            let text: String
            /// As in the code: CPU RAM counts from >8300
            let value: UInt16
            /// `@NAME`, `*NAME`, or inside `RAM(…)` or an index
            let isRAM: Bool
        }
        let address: UInt16
        var length: Int
        let names: [Name]
    }
    private(set) var gplLines: [GPLLine] = []

    /// A statement as the listing has it, comment and all
    struct SourceLine: Equatable {
        var address: Int
        /// Its bytes; 0 at first for a BSS, which lists none
        var length: Int
        var isRelocatable = false
        /// DATA, BYTE, TEXT or BSS of 9900 code, which the program may change
        var isData = false
        let text: String
        /// The lines before it that make no code: comments, EQUs, labels on lines of their own
        var above: [String]
    }
    private(set) var source: [SourceLine] = []
    var isGPL: Bool { !gplLines.isEmpty }

    /// nil if it's neither kind
    init?(name: String, bytes: [UInt8]) {
        self.name = name
        if (bytes.starts(with: "XGA99 CROSS-ASSEMBLER".utf8)) {
            readXGA99Listing(bytes)
            guard isGPL else { return nil }
            return
        }
        if (bytes.prefix(4096).firstRange(of: Array("GPL ASSEMBLER ".utf8)) != nil) {
            readGPLListing(bytes)
            guard isGPL else { return nil }
            return
        }
        let text = String(decoding: bytes, as: UTF8.self)
        let lines = text.split(omittingEmptySubsequences: false) { $0.isNewline }.map { Array($0) }
        if (text.hasPrefix("XAS99 CROSS-ASSEMBLER")) {
            readListing(lines.dropFirst(), isTI: false)
            placeCartridge()
        } else if (lines.prefix(4).contains { String($0).contains("99/4 ASSEMBLER") }) {
            readListing(lines[...], isTI: true)
            placeCartridge()
        } else if !readEquates(lines) {
            return nil
        }
    }

    /// A line's source column, as shown
    private static func shown(_ text: String) -> String {
        var text = text.replacingOccurrences(of: "\t", with: "        ")
        while (text.last?.isWhitespace == true) {
            text.removeLast()
        }
        return text
    }

    private mutating func addSource(_ line: SourceLine) {
        var line = line
        if let last = source.last, last.length == 0, last.isRelocatable == line.isRelocatable {
            if (last.address == line.address) {
                line.above = last.above + [last.text] + line.above
                source.removeLast()
            } else if (last.address < line.address) {
                source[source.count - 1].length = line.address - last.address
            }
        }
        // A file's worth of EQUs would fill the view
        line.above = line.above.filter { !$0.isEmpty }.suffix(40)
        source.append(line)
    }

    /// Columns: line number, address, word (5, with r or e after one the linker changes), cycles (3), source
    private mutating func readListing(_ lines: ArraySlice<[Character]>, isTI: Bool) {
        enum Section { case relocatable, absolute, dummy, displaced, banked }
        var section = Section.relocatable
        /// Labels on lines of their own, which get the next line's address
        var pending: [String] = []
        var table: [Symbol] = []
        var sourceNames: [String: String] = [:]
        var equates = Set<String>()
        // Several sources assembled at once are linked one after another, each listed from >0000
        var unitBase = 0, unitEnd = 0, hasEnded = false
        /// Source lines without code, and whether the last with code can go on
        var above: [String] = [], isOpen = false

        func add(_ name: String, _ address: Int) {
            if (section == .relocatable) {
                symbols.append(Symbol(name: name, value: unitBase + address, isRelocatable: true))
            } else if (section == .absolute || section == .dummy) {
                symbols.append(Symbol(name: name, value: address, isRelocatable: false))
            }
        }

        for listed in lines {
            let entries = isTI ? (hasEnded ? Self.tiTableEntries(listed) : []) : Self.tableEntry(listed).map { [$0] } ?? []
            if (!entries.isEmpty) {
                table += entries
                continue
            }
            guard let line = isTI ? Self.xas99Columns(listed) : listed else { continue }
            // Line numbers over 9999 push the other columns along
            let shift = max(0, line.prefix { $0.isASCII && $0.isNumber }.count - 4)
            let columns = line.dropFirst(shift) + Array(repeating: " ", count: max(0, 19 + shift - line.count))
            func column(_ range: Range<Int>) -> String {
                String(columns[(columns.startIndex + range.lowerBound)..<(columns.startIndex + range.upperBound)])
            }
            let source = Array(columns.dropFirst(19))
            if (column(5..<9) == "****") {
                if (hasEnded && !String(source).contains("auto-generated constants")) {
                    unitBase += (unitEnd + 1) & ~1
                    unitEnd = 0
                    hasEnded = false
                    section = .relocatable
                }
                continue
            }

            let address = Int(column(5..<9), radix: 16)
            let word = column(10..<14), mark = column(14..<15)
            if let address = address {
                addBytes(word, mark, at: address, section == .relocatable || section == .displaced ? unitBase : nil,
                         isLoaded: section != .dummy && section != .banked)
                if (section == .relocatable || section == .displaced) {
                    unitEnd = max(unitEnd, address + (word == "    " ? 0 : 2))
                }
            }

            // Words after a line's first have no line number, and no source
            let end = address.map { unitBase * (section == .absolute ? 0 : 1) + $0 + (word == "    " ? 0 : word.contains(" ") ? 1 : 2) }
            if let end = end, isOpen, line.first?.isNumber != true {
                self.source[self.source.count - 1].length = end - self.source[self.source.count - 1].address
            }
            guard line.first?.isNumber == true, let first = source.first else { continue }
            above.append(Self.shown(String(source)))
            isOpen = false
            let hasLabel = !first.isWhitespace && !"*;.".contains(first)
            var fields = source.split(maxSplits: 2, omittingEmptySubsequences: true) { $0.isWhitespace }.map { String($0) }
            var label: String? = nil
            if (hasLabel) {
                label = fields.removeFirst()
                if (label!.count > 1 && label!.hasSuffix(":")) {
                    label!.removeLast()
                }
                sourceNames[label!.uppercased()] = label
            } else if (first == "*") {
                continue
            }

            let directive = fields.first.map { $0.hasPrefix(";") ? "" : $0.uppercased() } ?? ""
            switch directive {
            case "EQU", "WEQU":
                if let label = label, let value = Int(word, radix: 16) {
                    let isAddress = mark != " "
                    symbols.append(Symbol(name: label, value: value + (isAddress ? unitBase : 0),
                                          isRelocatable: isAddress, isEquate: !isAddress))
                    if (!isAddress) {
                        equates.insert(label.uppercased())
                    }
                }
                continue
            case "REQU":
                continue
            case "AORG", "DORG", "XORG", "RORG", "PSEG", "CSEG", "DSEG", "BANK":
                switch directive {
                case "AORG": section = .absolute
                case "DORG": section = .dummy
                // Listed where it's loaded, not where it runs: only the symbol table has its labels
                case "XORG": section = .displaced
                case "BANK": section = fields.dropFirst().first?.uppercased().hasPrefix("ALL") == true ? .absolute : .banked
                default: section = .relocatable
                }
                pending = []
                continue
            case "END":
                hasEnded = true
            default:
                break
            }
            if let label = label {
                pending.append(label)
            }
            if let address = address, let end = end {
                pending.forEach { add($0, address) }
                pending = []
                let text = above.removeLast()
                if (section != .dummy && section != .banked) {
                    let start = section == .absolute ? address : unitBase + address
                    // One at the end has no next statement to tell its size
                    let size = directive == "BSS" ? fields.dropFirst().first?.split(separator: " ").first.flatMap { $0.hasPrefix(">") ? Int($0.dropFirst(), radix: 16) : Int($0) } ?? 0 : 0
                    addSource(SourceLine(address: start, length: max(size, end - start), isRelocatable: section != .absolute,
                                         isData: ["DATA", "BYTE", "TEXT", "BSS", "BES"].contains(directive), text: text, above: above))
                    isOpen = true
                }
                above = []
            }
        }

        // The table is exact, but it has lower-case names, no local labels, and only the last source's symbols
        var indexes = Dictionary(symbols.enumerated().map { ($1.name.uppercased(), $0) }, uniquingKeysWith: { _, last in last })
        for entry in table {
            let key = entry.name.uppercased()
            let symbol = Symbol(name: sourceNames[key] ?? key, value: entry.value + (entry.isRelocatable ? unitBase : 0),
                                isRelocatable: entry.isRelocatable, isEquate: equates.contains(key) && !entry.isRelocatable)
            if let index = indexes[key] {
                symbols[index] = symbol
            } else {
                indexes[key] = symbols.count
                symbols.append(symbol)
            }
        }
    }

    // MARK: GPL

    /// The console's or a cartridge's GPL source as one text file. Columns: GROM address, up to 3 code bytes (or an EQU's
    /// value, without an address), line number (13), source (19). Its sections were assembled one by
    /// one, so each has its own names, of which 6 characters count.
    private mutating func readGPLListing(_ bytes: [UInt8]) {
        typealias Text = ArraySlice<UInt8>
        var section = Text(), inTable = false
        var names: [Text: (name: String, value: Int)] = [:]
        var pending: [Text] = []
        var statements: [(address: Int, length: Int, source: Text)] = []
        /// The statements' lines, and lines without code since the last
        var listed: [(text: String, above: [String])] = [], above: [String] = []

        func finishSection() {
            for (statement, line) in zip(statements, listed) {
                addSource(SourceLine(address: statement.address, length: statement.length, text: line.text, above: line.above))
                gplLines.append(GPLLine(address: UInt16(statement.address), length: statement.length,
                                        names: Self.gplNames(statement.source, names)))
            }
            names = [:]
            pending = []
            statements = []
            listed = []
            above = []
        }

        for line in bytes.split(whereSeparator: { $0 == 10 || $0 == 13 }) {
            func column(_ range: Range<Int>) -> Text {
                let text: [UInt8] = line.dropFirst(range.lowerBound).prefix(range.count).filter { $0 != 32 }
                return text[...]
            }
            if (line.starts(with: "GPL ASSEMBLER".utf8)) {
                let heading = line.split(separator: 32)
                inTable = false
                // `GPL ASSEMBLER 79.150        EXEC  …`, or without the assembler's version
                let name = heading.dropFirst(2).first { !(48...57).contains($0.first!) } ?? []
                if (!name.isEmpty && name != section) {
                    finishSection()
                    section = name
                }
                continue
            }
            inTable = inTable || line.starts(with: "GPL CROSS".utf8)
            guard !inTable, !section.isEmpty, line.first != UInt8(ascii: ";") else { continue }

            let address = Self.hex(column(0..<4)), code = column(5..<11)
            if let address = address, address + code.count / 2 <= 0x10000 {
                for offset in 0..<(code.count / 2) {
                    absoluteBytes[address + offset] = Self.hex(code.dropFirst(offset * 2).prefix(2)).map { UInt8($0) }
                }
            }
            // More code of the line above
            guard !column(13..<17).isEmpty else {
                if let address = address, let last = statements.last {
                    statements[statements.count - 1].length = address + code.count / 2 - last.address
                }
                continue
            }
            var source = line.dropFirst(19)
            above.append(Self.shown(String(decoding: source, as: UTF8.self)))
            if let first = source.first, first != 32, first != UInt8(ascii: "*") {
                let label = source.prefix { $0 != 32 }
                source = source.dropFirst(label.count).drop(while: { $0 == 32 })
                if (source.starts(with: "EQU ".utf8)) {
                    if let value = Self.hex(code) {
                        let name = String(decoding: label, as: UTF8.self)
                        names[label.prefix(6)] = (name, value)
                        symbols.append(Symbol(name: name, value: value, isRelocatable: false, isEquate: true))
                    }
                    continue
                }
                pending.append(label)
            }
            guard let address = address else { continue }
            for label in pending {
                let name = String(decoding: label, as: UTF8.self)
                names[label.prefix(6)] = (name, address)
                symbols.append(Symbol(name: name, value: address, isRelocatable: false))
            }
            pending = []
            statements.append((address, code.count / 2, source))
            listed.append((above.removeLast(), above))
            above = []
        }
        finishSection()
        gplLines.sort { $0.address < $1.address }
    }

    /// xga99's listing (-L, best with -S). Columns: line number (4, or 5 from line 10000), GROM address (5), one code
    /// byte (10), source (14). The statement's other bytes follow on lines of their own.
    private mutating func readXGA99Listing(_ bytes: [UInt8]) {
        typealias Text = ArraySlice<UInt8>
        let space = UInt8(ascii: " "), quote = UInt8(ascii: "'")
        var found: [(name: String, value: Int?, isEquate: Bool)] = []
        var pending: [Int] = []
        var table: [String: Int] = [:]
        var statements: [(address: Int, length: Int, source: Text)] = []
        var listed: [(text: String, above: [String])] = [], above: [String] = []

        for line in bytes.split(whereSeparator: { $0 == 10 || $0 == 13 }) {
            // The -S table: `    LOOP................ >6002`, xas99's without its flags
            if line.starts(with: "    ".utf8), let entry = Self.tableEntry(Array(String(decoding: line, as: UTF8.self) + " :")) {
                table[entry.name] = entry.value
                continue
            }
            let digits = line.prefix { (48...57).contains($0) }.count
            let shift = max(0, digits - 4)
            let address = Self.hex(line.dropFirst(5 + shift).prefix(4).filter { $0 != space })
            // xga99 puts a BR or BS one column early from line 10000
            let isEarly = shift > 0 && line.dropFirst(10).first != space
            let code = Self.hex(line.dropFirst(10 + (isEarly ? 0 : shift)).prefix(2).filter { $0 != space })
            if let address = address, let code = code {
                absoluteBytes[address] = UInt8(code)
            }
            guard digits > 0 else {
                if let address = address, let last = statements.last {
                    statements[statements.count - 1].length = address + 1 - last.address
                }
                continue
            }

            above.append(Self.shown(String(decoding: line.dropFirst(14 + shift), as: UTF8.self)))
            // Upper case, without the comment and what's in quotes, which could look like names or a comment
            var source: [UInt8] = [], isText = false
            for byte in line.dropFirst(14 + shift) {
                if (byte == quote) {
                    isText.toggle()
                } else if (isText) {
                    continue
                } else if (byte == UInt8(ascii: ";")) {
                    break
                }
                source += byte == 9 ? [space, space] : [(97...122).contains(byte) ? byte - 32 : byte]
            }
            guard source.first != UInt8(ascii: "*") else { continue }
            var label = source.prefix { $0 != space }
            let statement = source[label.endIndex...].drop { $0 == space }
            let mnemonic = String(decoding: statement.prefix { $0 != space }, as: UTF8.self)
            if (label.last == UInt8(ascii: ":")) {
                label.removeLast()
            }
            if (!label.isEmpty) {
                pending.append(found.count)
                found.append((String(decoding: label, as: UTF8.self), nil, false))
            }
            if (mnemonic == "EQU") {
                if let index = pending.popLast() {
                    let operand = String(decoding: statement.dropFirst(3).drop { $0 == space }.prefix { $0 != space }, as: UTF8.self)
                    found[index].isEquate = true
                    found[index].value = operand.hasPrefix(">") ? Int(operand.dropFirst(), radix: 16) : Int(operand)
                }
                continue
            }
            if (["GROM", "AORG", "ORG"].contains(mnemonic)) {
                // A label on a line before is where the code was, which only the table tells
                pending = label.isEmpty ? [] : pending.suffix(1)
            }
            guard let address = address, code != nil else { continue }
            pending.forEach { found[$0].value = address }
            pending = []
            statements.append((address, 1, statement))
            listed.append((above.removeLast(), above))
            above = []
        }
        for (statement, line) in zip(statements, listed) {
            addSource(SourceLine(address: statement.address, length: statement.length, text: line.text, above: line.above))
        }

        var names: [Text: (name: String, value: Int)] = [:]
        // The table has no local labels. A name only there may be a number.
        for (name, value, isEquate) in found + Set(table.keys).subtracting(found.map(\.name)).sorted().map({ ($0, nil, true) }) {
            guard let value = table[name] ?? value else { continue }
            symbols.append(Symbol(name: name, value: value, isRelocatable: false, isEquate: isEquate))
            names[Array(name.utf8)[...]] = (name, value)
        }
        gplLines = statements.map {
            GPLLine(address: UInt16($0.address), length: $0.length, names: Self.gplNames($0.source, names, isXGA99: true))
        }.sorted { $0.address < $1.address }
    }

    private static func hex<T: Collection>(_ digits: T) -> Int? where T.Element == UInt8 {
        digits.isEmpty ? nil : Int(String(decoding: digits, as: UTF8.self), radix: 16)
    }

    /// The names, and names with offsets, in a statement's operands, up to its comment. xga99's names count in
    /// full, and its CPU RAM addresses are the CPU's: `@>8310`, beside `V@` and `G@` for VDP RAM and GROM.
    private static func gplNames(_ source: ArraySlice<UInt8>, _ names: [ArraySlice<UInt8>: (name: String, value: Int)],
                                 isXGA99: Bool = false) -> [GPLLine.Name] {
        let nameMarks = Array((isXGA99 ? "$?%_." : "$?%").utf8)
        func isNameByte(_ byte: UInt8) -> Bool { (65...90).contains(byte) || (48...57).contains(byte) || nameMarks.contains(byte) }
        var text = source.drop(while: { $0 == 32 })
        let operands = text.drop(while: { $0 != 32 }).drop(while: { $0 == 32 })
        if let comment = operands.firstRange(of: [32, 32]) {
            text = text[..<comment.lowerBound]
        }
        var found: [GPLLine.Name] = []
        var previous: UInt8 = 32

        func term() -> (name: String, value: Int)? {
            let isHex = text.first == UInt8(ascii: ">")
            let digits = text.dropFirst(isHex ? 1 : 0).prefix(while: isNameByte)
            let word = String(decoding: digits, as: UTF8.self)
            text = text[digits.endIndex...]
            if let value = Int(word, radix: isHex ? 16 : 10) {
                return (name: (isHex ? ">" : "") + word, value: value)
            }
            return isHex ? nil : names[isXGA99 ? digits : digits.prefix(6)]
        }

        while let byte = text.first {
            guard isNameByte(byte) || byte == UInt8(ascii: ">") else {
                previous = byte
                text = text.dropFirst()
                continue
            }
            let start = text.startIndex
            let isName = !(48...57).contains(byte) && byte != UInt8(ascii: ">")
            guard var (name, value) = term(), isName else { continue }
            while let sign = text.first, sign == UInt8(ascii: "+") || sign == UInt8(ascii: "-") {
                text = text.dropFirst()
                guard let next = term() else { break }
                name += (sign == UInt8(ascii: "+") ? "+" : "-") + next.name
                value += sign == UInt8(ascii: "+") ? next.value : -next.value
            }
            var isRAM = "@*(".utf8.contains(previous)
            if (isXGA99 && isRAM) {
                let marks = String(decoding: source[..<start].suffix(2), as: UTF8.self)
                if (marks == "G@") {
                    isRAM = false
                } else if (marks.hasSuffix("(") || marks == "(@") {
                    value &= 0xff
                } else if (marks != "V@") {
                    value -= 0x8300
                }
            }
            found.append(.init(text: name, value: UInt16(truncatingIfNeeded: value), isRAM: isRAM))
        }
        return found
    }

    /// The bytes of a listing's word: `0201`, or one byte in its place, `35  ` or `  36`
    private mutating func addBytes(_ word: String, _ mark: String, at address: Int, _ base: Int?, isLoaded: Bool) {
        guard isLoaded else { return }
        let digits = Array(word)
        let isWord = !digits.contains(" ")
        for (index, text) in [String(digits[0..<2]), String(digits[2..<4])].enumerated() {
            let at = isWord ? (address & ~1) + index : address
            if let base = base {
                relocatableBytes[base + at] = mark == " " ? UInt8(text, radix: 16) ?? relocatableBytes[base + at] : nil
            } else {
                absoluteBytes[at] = mark == " " ? UInt8(text, radix: 16) ?? absoluteBytes[at] : nil
            }
        }
    }

    /// A line of the -S table: `    sub1................ >0012 : rel `, or with -s `    SUB1.. 18 : REL `
    private static func tableEntry(_ line: [Character]) -> Symbol? {
        guard line.starts(with: "    "), line.count > 4, !line[4].isWhitespace else { return nil }
        let fields = String(line).split(separator: " ")
        guard fields.count >= 3, fields[2] == ":" else { return nil }
        let value = fields[1].hasPrefix(">") ? Int(fields[1].dropFirst(), radix: 16) : Int(fields[1])
        let flags = fields.dropFirst(3).map { $0.uppercased() }
        var name = String(fields[0])
        while (name.hasSuffix(".")) {
            name.removeLast()
        }
        guard let value = value, !name.isEmpty, !flags.contains(where: { $0.hasPrefix("B>") }) else { return nil }
        return Symbol(name: name, value: value, isRelocatable: flags.contains("REL"))
    }

    /// A line of the TI assembler's listing in xas99's columns: it's two to the right, without the
    /// cycles. nil for page headings.
    private static func xas99Columns(_ line: [Character]) -> [Character]? {
        guard line.count > 6, line[0..<2].allSatisfy({ $0 == " " }),
              line[2..<6].allSatisfy({ $0.isNumber }) || line[2..<6].allSatisfy({ $0 == " " }) else { return nil }
        return Array(line[2...].prefix(15)) + Array("   ") + line.dropFirst(17)
    }

    /// A line of the TI assembler's symbol table, after END: `    A2      0100      ABOPA   00BC`
    private static func tiTableEntries(_ line: [Character]) -> [Symbol] {
        guard line.starts(with: "    "), line.count > 4, !line[4].isWhitespace else { return [] }
        let fields = String(line).split { $0.isWhitespace }
        return stride(from: 0, to: fields.count - 1, by: 2).compactMap { index in
            let value = fields[index + 1]
            guard let number = Int(value.prefix(4), radix: 16) else { return nil }
            return Symbol(name: String(fields[index]), value: number, isRelocatable: value.count > 4)
        }
    }

    /// `SUB1   EQU  >0012    * REL`, or the label on a line before, and `; rel`. False if anything else is in it.
    /// Not xga99's -E file, which has GROM addresses and no code to check them by: `SUB1:`, and `EQU >6012` without flags.
    private mutating func readEquates(_ lines: [[Character]]) -> Bool {
        let words = lines.lazy.map { String($0).split { $0.isWhitespace } }.filter { !$0.isEmpty }.prefix(2)
        if words.count == 2, let first = words.first, first.count == 1, first[0].hasSuffix(":"), first[0] == first[0].uppercased(),
           words.last!.count == 2, words.last![0] == "EQU" {
            return false
        }
        var label: String? = nil
        for line in lines {
            var fields = String(line).split { $0.isWhitespace }.map { $0.uppercased() }
            guard let first = line.first, let word = fields.first, !"*;".contains(word.first!) else { continue }
            if (word == "REF" && first.isWhitespace) {
                continue
            }
            if (!first.isWhitespace) {
                label = word.hasSuffix(":") ? String(word.dropLast()) : word
                fields.removeFirst()
                if (fields.isEmpty) {
                    continue
                }
            }
            guard let name = label, fields.count >= 2, fields[0] == "EQU", fields[1].hasPrefix(">"),
                  let value = Int(fields[1].dropFirst(), radix: 16), value <= 0xffff else { return false }
            label = nil
            let flags = fields.dropFirst(2)
            // In one of several banks at the same address
            if (!flags.contains { $0.hasPrefix("B>") }) {
                let isRelocatable = flags.contains("REL")
                symbols.append(Symbol(name: name, value: value, isRelocatable: isRelocatable, isEquate: !isRelocatable))
            }
        }
        return label == nil && !symbols.isEmpty
    }

    // MARK: Relocation

    /// A cartridge assembled with `RORG >6000` runs only there, though its listing marks its labels relocatable
    private mutating func placeCartridge() {
        guard absoluteBytes.isEmpty, !relocatableBytes.isEmpty,
              relocatableBytes.keys.allSatisfy({ (0x6000..<0x8000).contains($0) }) else { return }
        (absoluteBytes, relocatableBytes) = (relocatableBytes, [:])
        symbols = symbols.map { Symbol(name: $0.name, value: $0.value, isRelocatable: false, isEquate: $0.isEquate) }
        source.indices.forEach { source[$0].isRelocatable = false }
    }

    /// Whether anything in it moves with the program
    var needsModule: Bool { !relocatableBytes.isEmpty || symbols.contains { $0.isRelocatable } }

    /// The console ROM's or GROMs' own listing: its names stay when a program is loaded
    var isConsole: Bool {
        !isCartridge && (isGPL || !needsModule && !absoluteBytes.isEmpty && absoluteBytes.keys.allSatisfy { $0 < 0x2000 })
    }

    /// A cartridge's ROM or GROMs' listing, whose names stay as well
    var isCartridge: Bool {
        !needsModule && !absoluteBytes.isEmpty && absoluteBytes.keys.allSatisfy { (0x6000..<(isGPL ? 0x10000 : 0x8000)).contains($0) }
    }

    /// Whether it describes the ROM, or for a GPL listing the GROMs, in `areas`. TI's source differs from
    /// the 99/4A's ROM in 8 bytes, patches that move nothing, and from the 99/4's in thousands. Of the
    /// GROMs it describes at least half: a fifth of the 4QI's differ, whose labels `SymbolTable.isListed`
    /// leaves out. `read` takes an area's index and an offset in it.
    func matches(_ areas: [(address: Int, size: Int)], read: (Int, Int) -> UInt8) -> Bool {
        let allowed = absoluteBytes.count / (isGPL ? 2 : 256)
        var differing = absoluteBytes.keys.filter { key in !areas.contains { $0.address <= key && key < $0.address + $0.size } }.count
        for (index, area) in areas.enumerated() {
            let count = absoluteBytes.filter {
                area.address <= $0.key && $0.key < area.address + area.size && read(index, $0.key - area.address) != $0.value
            }.count
            guard differing + count <= allowed else { return false }
            // GROMs are side by side. ROM banks share their addresses, so each has to match by itself.
            differing += isGPL ? count : 0
        }
        return differing <= allowed
    }

    /// Whether a module at `base` is the one this file describes: the listing's bytes and the DEFs agree
    private func matches(_ program: ObjectLoader.Program, base: Int) -> Bool {
        let definitions = Dictionary(program.symbols.map { ($0.name, $0.address) }, uniquingKeysWith: { first, _ in first })
        return relocatableBytes.allSatisfy { program.memory[base + $0.key] == $0.value }
            && absoluteBytes.allSatisfy { (program.memory[$0.key] ?? $0.value) == $0.value }
            && symbols.allSatisfy { symbol in
                guard symbol.isRelocatable, let address = definitions[symbol.name.uppercased()] else { return true }
                return address == base + symbol.value
            }
    }

    /// The address of >0000 in this file. The module of the same name comes first; else the only one that matches.
    func base(in program: ObjectLoader.Program?, fileName: String) throws -> Int {
        guard let program = program else {
            guard !needsModule else {
                throw ObjectLoaderError("\(fileName) has relocatable labels. Load its program first, with Load E/A Program….")
            }
            return 0
        }
        if (!needsModule) {
            guard matches(program, base: 0) else { throw mismatch(fileName) }
            return 0
        }
        let named = program.modules.filter { $0.file.caseInsensitiveCompare(name) == .orderedSame }
        if let module = named.first(where: { matches(program, base: $0.address) }) {
            return module.address
        }
        let matching = named.isEmpty ? program.modules.filter { matches(program, base: $0.address) } : []
        guard let module = matching.first else { throw mismatch(fileName) }
        guard matching.count == 1 else {
            throw ObjectLoaderError("\(fileName) could belong to any of \(matching.map(\.file).joined(separator: ", ")). "
                + "Give it the name of its object file.")
        }
        return module.address
    }

    private func mismatch(_ fileName: String) -> ObjectLoaderError {
        ObjectLoaderError("\(fileName) doesn't match the program in memory. Assemble both again, and load the new program.")
    }
}


/// What an operand of a GPL instruction is: a CPU or VDP RAM address, a number, or a GROM address
enum GPLOperandUse {
    case ram, number, grom
}


/// The labels the debugger shows, by address and by name
struct SymbolTable {
    /// One name an address: the first added
    private var labels: [UInt16: String] = [:]
    /// Named numbers, shown only where an instruction uses one as an address: VDPWA, but not COUNT for 5
    private var equates: [UInt16: String] = [:]
    /// Upper-case names. A local label's may be at several addresses.
    private var addresses: [String: Set<UInt16>] = [:]
    /// Where a label with an offset makes sense: the program's code and buffers
    private var ranges: [Range<Int>] = []
    private var sortedLabels: [UInt16] = []
    /// The console's and the cartridge's EQUs, by the 8K block (`address >> 13`) of their own
    /// instructions: a program may use >8340 for something else
    private var firmwareEquates: [UInt16: [UInt16: String]] = [:]
    /// The cartridge's names, then the console's, for those a program doesn't have
    private var firmwareAddresses: [String: Set<UInt16>] = [:]
    /// The console and cartridge GROMs' source lines and code, in a table of GROM addresses
    private var gplLines: [SymbolFile.GPLLine] = []
    private var listedBytes: [Int: UInt8] = [:]
    /// The listings' statements, by address
    private var source: [UInt16: SymbolFile.SourceLine] = [:]
    var hasSource: Bool { !source.isEmpty }

    var isEmpty: Bool { addresses.isEmpty && firmwareAddresses.isEmpty }

    init() {}

    /// The files' symbols, then the program's DEFs, and the utilities and ports it REFs; and the ROMs' listings, whose first
    /// has the say on names in several
    init(program: ObjectLoader.Program?, files: [(file: SymbolFile, base: Int)], firmware: [SymbolFile] = []) {
        files.forEach { add($0.file, base: $0.base, program: program) }
        if let program = program {
            ranges += program.modules.map { $0.address..<($0.address + $0.length) } + Self.runs(program.memory.keys)
            program.symbols.forEach { add($0.name, $0.address, isLabel: true) }
            program.externals.forEach { add($0.name, $0.address, isLabel: false) }
        }
        for file in firmware {
            addSource(file, base: 0)
            let block: UInt16 = file.isCartridge ? 3 : 0
            for symbol in file.symbols {
                let at = UInt16(symbol.value & 0xffff)
                if (symbol.isEquate) {
                    firmwareEquates[block, default: [:]][at] = firmwareEquates[block]?[at] ?? symbol.name
                } else {
                    labels[at] = labels[at] ?? symbol.name
                }
            }
            firmwareAddresses.merge(Self.addresses(file.symbols)) { first, _ in first }
            // A listing leaves out the words the linker changes, so a cartridge's runs have gaps
            if file.isCartridge, let first = file.absoluteBytes.keys.min(), let last = file.absoluteBytes.keys.max() {
                ranges.append(first..<(last + 1))
            } else {
                ranges += Self.runs(file.absoluteBytes.keys)
            }
        }
        sortedLabels = labels.keys.sorted()
    }

    /// The console and cartridge GROMs' labels, by GROM address. What's in the GROMs can change at any time (Grommy2,
    /// GRAM Kracker, StrangeCart), so its functions, `gpl…`, take what `read`s them.
    init(gpl files: [SymbolFile]) {
        for file in files {
            let symbols = file.symbols.filter { !$0.isEquate }
            for symbol in symbols {
                let at = UInt16(symbol.value & 0xffff)
                labels[at] = labels[at] ?? symbol.name
            }
            addresses.merge(Self.addresses(symbols)) { first, _ in first }
            gplLines += file.gplLines
            addSource(file, base: 0)
        }
        gplLines.sort { $0.address < $1.address }
        ranges = Self.runs(listedBytes.keys)
        sortedLabels = labels.keys.sorted()
    }

    private mutating func add(_ file: SymbolFile, base: Int, program: ObjectLoader.Program?) {
        for symbol in file.symbols {
            let address = (symbol.value + (symbol.isRelocatable ? base : 0)) & 0xffff
            // An -E file doesn't tell an AORG label from a number: one where the program loaded is a label
            let isLabel = !symbol.isEquate || (file.absoluteBytes.isEmpty && file.relocatableBytes.isEmpty
                                               && program?.memory[address] != nil)
            add(symbol.name, address, isLabel: isLabel)
        }
        ranges += Self.runs(file.absoluteBytes.keys)
        addSource(file, base: base)
    }

    private mutating func addSource(_ file: SymbolFile, base: Int) {
        listedBytes.merge(file.absoluteBytes) { first, _ in first }
        listedBytes.merge(file.relocatableBytes.map { (($0.key + base) & 0xffff, $0.value) }) { first, _ in first }
        for var line in file.source {
            line.address = (line.address + (line.isRelocatable ? base : 0)) & 0xffff
            let at = UInt16(line.address)
            source[at] = source[at] ?? line
        }
    }

    /// The listing's statement at an address, while memory holds its code
    func sourceLine(at address: UInt16, read: (UInt16) -> UInt8) -> SymbolFile.SourceLine? {
        guard let line = source[address], line.isData || (0..<line.length).allSatisfy({ offset in
            listedBytes[Int(address) + offset].map { $0 == read(address &+ UInt16(offset)) } ?? true
        }) else { return nil }
        return line
    }

    private mutating func add(_ name: String, _ address: Int, isLabel: Bool) {
        let at = UInt16(address & 0xffff)
        if (isLabel) {
            labels[at] = labels[at] ?? name
        } else {
            equates[at] = equates[at] ?? name
        }
        addresses[name.uppercased(), default: []].insert(at)
    }

    private static func addresses(_ symbols: [SymbolFile.Symbol]) -> [String: Set<UInt16>] {
        return Dictionary(symbols.map { ($0.name.uppercased(), [UInt16($0.value & 0xffff)]) }, uniquingKeysWith: { $0.union($1) })
    }

    /// Consecutive addresses as ranges
    private static func runs<S: Sequence>(_ addresses: S) -> [Range<Int>] where S.Element == Int {
        var runs: [Range<Int>] = []
        for address in addresses.sorted() {
            if let last = runs.last, last.upperBound == address {
                runs[runs.count - 1] = last.lowerBound..<(address + 1)
            } else {
                runs.append(address..<(address + 1))
            }
        }
        return runs
    }

    func label(at address: UInt16) -> String? {
        return labels[address]
    }

    /// The name to show for an operand of the instruction at `address`
    func operand(_ value: UInt16, _ use: TMS9900Disassembler.OperandUse, at address: UInt16) -> String? {
        let equate = firmwareEquates[address >> 13]?[value]
        guard use == .address else {
            // Small numbers are far more often numbers than console ROM addresses. One the source has an
            // EQU for may be either: a cartridge's GROM addresses are its ROM's too.
            return value < 0x2000 || equate != nil ? nil : labels[value]
        }
        // In its own ROM the label is meant: >0086 is ABOPS, not GOTO's token. In RAM, its own names.
        return address >> 13 == value >> 13 ? labels[value] ?? equate ?? equates[value] : equate ?? labels[value] ?? equates[value]
    }

    /// `LOOP`, or `LOOP+4` inside the program
    func location(_ address: UInt16) -> String? {
        if let label = labels[address] {
            return label
        }
        // The last label at or below the address
        var low = 0, high = sortedLabels.count
        while (low < high) {
            let middle = (low + high) / 2
            if (sortedLabels[middle] <= address) { low = middle + 1 } else { high = middle }
        }
        guard low > 0 else { return nil }
        let start = sortedLabels[low - 1]
        guard ranges.contains(where: { $0.contains(Int(address)) && $0.contains(Int(start)) }) else { return nil }
        return "\(labels[start]!)+\(address - start)"
    }

    /// The address of `LOOP`, `loop+4` or `LOOP+>1A`; nil for no such name, or a local label used more than once
    func address(of text: String) -> UInt16? {
        let parts = text.trimmingCharacters(in: .whitespaces).uppercased().split(separator: "+", maxSplits: 1)
        guard let name = parts.first, let found = addresses[String(name)] ?? firmwareAddresses[String(name)], found.count == 1, let address = found.first else { return nil }
        guard parts.count == 2 else { return address }
        let offset = parts[1].hasPrefix(">") ? UInt16(parts[1].dropFirst(), radix: 16) : UInt16(parts[1])
        return offset.map { address &+ $0 }
    }

    // MARK: GPL

    /// Whether the GROMs hold the listing's code at an address
    private func isListed(_ address: UInt16, _ read: (UInt16) -> UInt8) -> Bool {
        return listedBytes[Int(address)] != nil && (0..<4).allSatisfy { offset in
            listedBytes[Int(address) + offset].map { $0 == read(address &+ UInt16(offset)) } ?? true
        }
    }

    func gplLabel(at address: UInt16, read: (UInt16) -> UInt8) -> String? {
        return labels[address].flatMap { isListed(address, read) ? $0 : nil }
    }

    /// `LOOP`, or `LOOP+4`
    func gplLocation(_ address: UInt16, read: (UInt16) -> UInt8) -> String? {
        return location(address).flatMap { isListed(address, read) ? $0 : nil }
    }

    func gplAddress(of text: String, read: (UInt16) -> UInt8) -> UInt16? {
        return address(of: text).flatMap { isListed($0, read) ? $0 : nil }
    }

    /// The name to show for an operand of the GPL instruction at `address`: the one its source line uses,
    /// so never another number's. Other code's branches get the label they go to.
    func gplOperand(_ value: UInt16, _ use: GPLOperandUse, at address: UInt16, read: (UInt16) -> UInt8) -> String? {
        // The last line at or below the address
        var low = 0, high = gplLines.count
        while (low < high) {
            let middle = (low + high) / 2
            if (gplLines[middle].address <= address) { low = middle + 1 } else { high = middle }
        }
        if (low > 0 && Int(address - gplLines[low - 1].address) < gplLines[low - 1].length && isListed(address, read)),
           let name = gplLines[low - 1].names.first(where: { $0.isRAM == (use == .ram) && $0.value == value }) {
            return name.text
        }
        return use == .grom ? gplLabel(at: value, read: read) : nil
    }

    // MARK: The one in use

    private static let lock = NSLock()
    private static var shown = SymbolTable()
    private static var shownGPL = SymbolTable()

    /// Set by ObjectFileModel; read from the UI and the CPU thread
    static var current: SymbolTable {
        get { lock.withLock { shown } }
        set { lock.withLock { shown = newValue } }
    }

    static var currentGPL: SymbolTable {
        get { lock.withLock { shownGPL } }
        set { lock.withLock { shownGPL = newValue } }
    }
}
