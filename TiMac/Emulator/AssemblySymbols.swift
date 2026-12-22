//
//  AssemblySymbols.swift
//  TiMac
//
//  Labels for the debugger: reads xas99's listing (-L, with or without -S) and symbol file (-E), and
//  the TI assembler's listing (such as the console ROM's source),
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

    /// nil if it's neither kind
    init?(name: String, bytes: [UInt8]) {
        self.name = name
        let text = String(decoding: bytes, as: UTF8.self)
        let lines = text.split(omittingEmptySubsequences: false) { $0.isNewline }.map { Array($0) }
        if (text.hasPrefix("XAS99 CROSS-ASSEMBLER")) {
            readListing(lines.dropFirst(), isTI: false)
        } else if (lines.prefix(4).contains { String($0).contains("99/4 ASSEMBLER") }) {
            readListing(lines[...], isTI: true)
        } else if !readEquates(lines) {
            return nil
        }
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
            guard line.first?.isNumber == true, let first = source.first else { continue }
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
            if let address = address {
                pending.forEach { add($0, address) }
                pending = []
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
    private mutating func readEquates(_ lines: [[Character]]) -> Bool {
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

    /// Whether anything in it moves with the program
    var needsModule: Bool { !relocatableBytes.isEmpty || symbols.contains { $0.isRelocatable } }

    /// The console ROM's own listing: its names stay when a program is loaded
    var isConsole: Bool { !needsModule && !absoluteBytes.isEmpty && absoluteBytes.keys.allSatisfy { $0 < 0x2000 } }

    /// Whether it describes the console ROM fitted. TI's source differs from the 99/4A's ROM in 8
    /// bytes, patches that move nothing, and from the 99/4's in thousands.
    func matches(consoleROM rom: [UInt8]) -> Bool {
        return absoluteBytes.filter { rom[$0.key] != $0.value }.count <= absoluteBytes.count / 256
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
    /// The console source's EQUs, for its own instructions: a program may use >8340 for something else
    private var consoleEquates: [UInt16: String] = [:]
    /// The console's names, for those a program doesn't have
    private var consoleAddresses: [String: Set<UInt16>] = [:]

    var isEmpty: Bool { addresses.isEmpty && consoleAddresses.isEmpty }

    init() {}

    /// The files' symbols, then the program's DEFs, and the utilities and ports it REFs; and the console's
    init(program: ObjectLoader.Program?, files: [(file: SymbolFile, base: Int)], console: [SymbolFile] = []) {
        files.forEach { add($0.file, base: $0.base, program: program) }
        if let program = program {
            ranges += program.modules.map { $0.address..<($0.address + $0.length) } + Self.runs(program.memory.keys)
            program.symbols.forEach { add($0.name, $0.address, isLabel: true) }
            program.externals.forEach { add($0.name, $0.address, isLabel: false) }
        }
        for file in console {
            for symbol in file.symbols {
                let at = UInt16(symbol.value & 0xffff)
                if (symbol.isEquate) {
                    consoleEquates[at] = consoleEquates[at] ?? symbol.name
                } else {
                    labels[at] = labels[at] ?? symbol.name
                }
                consoleAddresses[symbol.name.uppercased(), default: []].insert(at)
            }
            ranges += Self.runs(file.absoluteBytes.keys)
        }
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
        guard use == .address else {
            // Small numbers are far more often numbers than console ROM addresses
            return value < 0x2000 ? nil : labels[value]
        }
        let consoleEquate = address < 0x2000 ? consoleEquates[value] : nil
        // In the console ROM the label is meant: >0086 is ABOPS, not GOTO's token. In RAM, its own names.
        return value < 0x2000 ? labels[value] ?? consoleEquate ?? equates[value] : consoleEquate ?? labels[value] ?? equates[value]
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
        guard let name = parts.first, let found = addresses[String(name)] ?? consoleAddresses[String(name)], found.count == 1, let address = found.first else { return nil }
        guard parts.count == 2 else { return address }
        let offset = parts[1].hasPrefix(">") ? UInt16(parts[1].dropFirst(), radix: 16) : UInt16(parts[1])
        return offset.map { address &+ $0 }
    }

    // MARK: The one in use

    private static let lock = NSLock()
    private static var shown = SymbolTable()

    /// Set by ObjectFileModel; read from the UI and the CPU thread
    static var current: SymbolTable {
        get { lock.withLock { shown } }
        set { lock.withLock { shown = newValue } }
    }
}
