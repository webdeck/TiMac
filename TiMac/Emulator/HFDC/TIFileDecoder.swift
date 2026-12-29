//
//  TIFileDecoder.swift
//  TiMac
//
//  Decodes a whole TI-99 file from its data sectors: DIS records as text, INT records as their
//  items, TI BASIC and Extended BASIC programs (PROGRAM images, and Extended BASIC's INT/VAR 254
//  long format) as a listing, Editor/Assembler option 5 memory images (following the chain of
//  files) as an address dump, and option 3 tagged object files (uncompressed or compressed) as
//  their tags, symbols and the memory they load. Machine code isn't disassembled. Used by the
//  Disk Explorer's catalog, which also shows each file's kind (`identify`).
//

import Foundation


/// A decoded file: what it was read as, and its lines.
struct TIFileContents: Equatable {
    var description: String
    let lines: [String]
    /// The file's kind for the catalog ("TI BASIC", "E/A 5", "E/A 3 object"…), or ""
    var kind: String = ""
    /// A GIF image's bytes, up to its trailer, for the contents sheet to draw
    var image: [UInt8]? = nil
    /// An archive's files, which the contents sheet lists and opens
    var members: [TIArchive.Member]? = nil
    /// An option 3 object file's contents, for ObjectLoader to link
    var object: TIObjectFile? = nil
}


/// What an option 3 object file loads, before its modules have addresses
struct TIObjectFile: Equatable {
    /// An absolute address or value, or one relative to a module's start (`module` indexes `modules`)
    struct Value: Equatable {
        let value: Int
        let module: Int?
    }
    struct Module: Equatable {
        let name: String
        let length: Int
    }
    struct Word: Equatable {
        let at: Value
        let word: Value
    }
    struct Symbol: Equatable {
        let name: String
        let address: Value
    }
    var modules: [Module] = []
    var words: [Word] = []
    var definitions: [Symbol] = []
    /// Each one's address is its last use; each use holds the address of the one before, ending at 0
    var references: [Symbol] = []
    var entry: Value? = nil
    /// The first thing TI's loader would stop at
    var problem: String? = nil
}


enum TIFileDecoder {

    /// Another file in the same directory, by name, with its data sectors' bytes
    typealias Sibling = (String) -> (file: TIDiskFile, data: [UInt8])?

    /// Decodes a file from the bytes of its data sectors, in file order. `sibling` finds the
    /// other files of an Editor/Assembler option 5 chain.
    static func decode(_ file: TIDiskFile, data: [UInt8], sibling: Sibling? = nil) -> TIFileContents {
        if let pSystem = file.pSystem {
            return PSystemVolume.decode(pSystem, data: data)
        }
        let fdr = file.fdr
        guard fdr.count == 256 else {
            return TIFileContents(description: "No descriptor record", lines: [])
        }
        let flags = fdr[0x0c]
        if ((flags & 0x01) != 0) {
            let image = programImage(file, data: data)
            if let chain = optionFiveChain(file, image: image, sibling: sibling) {
                return chain
            }
            return program(image)
        }
        let records = self.records(file, data: data)
        let isInternal = (flags & 0x02) != 0
        if ((flags & 0x80) == 0), let archive = TIArchive.read(Array(records.joined())) {
            return self.archive(archive)
        }
        if (isInternal && (flags & 0x80) != 0 && fdr[0x11] == 254), let listing = longProgram(file, data: data) {
            return listing
        }
        if (!isInternal && (flags & 0x80) == 0), let object = TIObjectDecoder.decode(records) {
            return object
        }
        if (!isInternal && (flags & 0x80) == 0), let gif = TIGIFDecoder.decode(Array(records.joined())) {
            return gif
        }
        if (isInternal) {
            let lines = records.enumerated().map { i, record in
                String(format: "%5d: ", i) + TISectorDecoder.decodeRecord(record, 0, record.count, isInternal: true)
            }
            return TIFileContents(description: "\(file.type): \(records.count) records, numbered from 0, as items", lines: lines)
        }
        var lines = records.map { record -> String in
            let text = TISectorDecoder.ascii(record)
            return String(text.reversed().drop(while: { $0 == " " }).reversed())
        }
        if (lines.last == "") {
            lines.removeLast()
        }
        return TIFileContents(description: "\(file.type): \(records.count) records as text", lines: lines)
    }

    /// The file's records: FIX records fill each sector up to the record count, VAR records run
    /// to >FF, and the last sector ends at the EOF offset.
    static func records(_ file: TIDiskFile, data: [UInt8]) -> [[UInt8]] {
        let fdr = file.fdr
        let recordLength = Int(fdr[0x11])
        let eof = Int(fdr[0x10])
        let sectors = data.count / 256
        var result: [[UInt8]] = []
        if ((fdr[0x0c] & 0x80) != 0) {
            for sector in 0..<sectors {
                let base = sector * 256
                let limit = (sector == sectors - 1 && eof != 0) ? eof : 256
                var offset = 0
                while (offset < limit) {
                    let length = Int(data[base + offset])
                    if (length == 0xff || offset + 1 + length > 256) {
                        break
                    }
                    result.append(Array(data[(base + offset + 1)..<(base + offset + 1 + length)]))
                    offset += 1 + length
                }
            }
        } else if (recordLength > 0) {
            let perSector = (fdr[0x0d] != 0) ? Int(fdr[0x0d]) : max(1, 256 / recordLength)
            let total = Int(fdr[0x12]) | (Int(fdr[0x13]) << 8)
            outer: for sector in 0..<sectors {
                for i in 0..<perSector {
                    if ((total > 0 && result.count >= total) || i * recordLength + recordLength > 256) {
                        continue outer
                    }
                    let start = sector * 256 + i * recordLength
                    result.append(Array(data[start..<(start + recordLength)]))
                }
            }
        }
        return result
    }

    /// The file's kind for the catalog, from as few data sectors as tell it: `read(n)` returns
    /// the bytes of the first n data sectors (all of them for `Int.max`). BASIC programs are read
    /// whole, since only their keywords tell Extended BASIC from TI BASIC.
    static func identify(_ file: TIDiskFile, read: (Int) -> [UInt8]) -> String {
        if let pSystem = file.pSystem { return PSystemVolume.summary(pSystem) }
        let fdr = file.fdr
        guard fdr.count == 256, !file.dataSectors.isEmpty else {
            return ""
        }
        let flags = fdr[0x0c]
        if ((flags & 0x01) != 0) {
            let first = programImage(file, data: read(1), partial: file.dataSectors.count > 1)
            if (basicHeader(first) != nil) {
                return program(programImage(file, data: read(Int.max))).kind
            }
            let eof = Int(fdr[0x10])
            let size = (file.dataSectors.count - (eof == 0 ? 0 : 1)) * 256 + eof
            if let header = mdosHeader(first, size: size) {
                return mdosKind(header)
            }
            if let header = memoryImageHeader(first, size: size) {
                return optionFiveKind(header)
            }
            return ""
        }
        let isInternal = (flags & 0x02) != 0, isVariable = (flags & 0x80) != 0
        if (!isVariable) {
            // A compressed archive's first sector holds only part of its directory
            let archive = TIArchive.looksLikeArchive(Array(records(file, data: read(2)).joined()))
            if (archive.isArchive) {
                return archive.isCompressed ? "Archive, compressed" : "Archive"
            }
        }
        if (isInternal && isVariable && fdr[0x11] == 254) {
            let records = self.records(file, data: read(1))
            if let header = records.first, header.count >= 2, u16(header, 0) == 0xabcd {
                return header.count >= 10 && u16(header, 8) == 0xffff ? "ABASIC" : "Extended BASIC"
            }
        }
        if (!isInternal && !isVariable) {
            let records = self.records(file, data: read(1))
            if let first = records.first, let kind = TIObjectDecoder.kind(first) {
                return kind
            }
            if let kind = TIGIFDecoder.kind(Array(records.joined())) {
                return kind
            }
        }
        return ""
    }

    /// An archive's directory, as a catalog of its files.
    private static func archive(_ archive: TIArchive) -> TIFileContents {
        let sectors = archive.members.reduce(0) { $0 + $1.file.sectors - 1 }
        var description = "Barry Boone's Archiver archive" + (archive.isCompressed ? ", compressed" : "")
            + ": \(archive.members.count) file\(archive.members.count == 1 ? "" : "s"), \(sectors) sectors"
            + ", \(archive.directorySectors) directory sector\(archive.directorySectors == 1 ? "" : "s")"
        if (archive.isCompressed) {
            description += ", \(archive.packedSize) bytes packed from \(archive.size)"
            if (archive.size > 0) {
                let ratio = Double(archive.packedSize) * 100 / Double(archive.size)
                description += String(format: " (packed to %.0f%%, %.0f%% saved)", ratio, 100 - ratio)
            }
        }
        if let problem = archive.problem {
            description += "; " + problem
        }
        var lines = archive.members.map { member in
            member.file.name.padding(toLength: 11, withPad: " ", startingAt: 0)
                + String(format: "%5d  ", member.file.sectors - 1)
                + member.file.type.padding(toLength: 14, withPad: " ", startingAt: 0)
                + (member.file.isProtected ? "P " : "  ") + member.kind
        }
        lines.insert("Name       Sectors  Type             Contents", at: 0)
        return TIFileContents(description: description, lines: lines,
                              kind: archive.isCompressed ? "Archive, compressed" : "Archive", members: archive.members)
    }

    // MARK: Programs

    static func u16(_ bytes: [UInt8], _ offset: Int) -> Int {
        return (Int(bytes[offset]) << 8) | Int(bytes[offset + 1])
    }

    /// A PROGRAM file's image: it ends EOF-offset bytes into its last sector. `partial` data
    /// (not the last sector) is kept whole.
    static func programImage(_ file: TIDiskFile, data: [UInt8], partial: Bool = false) -> [UInt8] {
        let eof = Int(file.fdr[0x10])
        let length = (partial || eof == 0 || data.isEmpty) ? data.count : max(0, data.count - 256 + eof)
        return Array(data.prefix(length))
    }

    /// A BASIC program's header: check word, line table end and start, top of memory.
    static func basicHeader(_ image: [UInt8]) -> (end: Int, start: Int, top: Int, isProtected: Bool)? {
        guard image.count >= 8 else {
            return nil
        }
        let check = u16(image, 0), end = u16(image, 2), start = u16(image, 4), top = u16(image, 6)
        let xor = end ^ start
        let isProtected = (check == ((0x10000 - xor) & 0xffff)) && check != xor
        guard (check == xor || isProtected) && start != 0 && end >= start else {
            return nil
        }
        return (end, start, top, isProtected)
    }

    /// An Editor/Assembler option 5 memory image's header: >FFFF when another file follows
    /// (>0000 for the last), the length, and the load address. Assemblers count the 6-byte header in the length;
    /// many files don't (see `MemoryImage.bytes`).
    /// `size` is the whole image's size when `image` is only its start. The length must fit the
    /// file's last sector, and the load address can't be in the console ROM.
    static func memoryImageHeader(_ image: [UInt8], size: Int? = nil) -> (more: Bool, length: Int, load: Int)? {
        guard image.count >= 8 else {
            return nil
        }
        let flag = u16(image, 0), length = u16(image, 2), load = u16(image, 4)
        let size = size ?? image.count
        guard mdosHeader(image, size: size) == nil
                && (flag == 0 || flag >> 8 == 0xff)     // SNUG's HSGPL program has >FF00
                && length > 6 && length <= size && length + 256 > size
                && load >= 0x2000 else {
            return nil
        }
        return (flag != 0, length, load)
    }

    /// A Geneve MDOS program file's header, by the checks of MDOS's loader (L9/LOADFS): a byte that isn't 0
    /// when another file follows, "G" or "F" (for fast memory), the length without the header, and the
    /// load address, >0400 or above. `size` is as for `memoryImageHeader`.
    static func mdosHeader(_ image: [UInt8], size: Int? = nil) -> (more: Bool, length: Int, load: Int)? {
        guard image.count >= 8, image[1] == 0x47 || image[1] == 0x46 else {
            return nil
        }
        let length = u16(image, 2), load = u16(image, 4)
        let size = size ?? image.count
        guard length > 0 && length + 6 <= size && length + 6 + 256 > size && load >= 0x0400 && load + length <= 0xffff else {
            return nil
        }
        return (image[0] != 0, length, load)
    }

    private static func mdosKind(_ header: (more: Bool, length: Int, load: Int)) -> String {
        return String(format: "MDOS at >%04X%@", header.load, header.more ? ", more" : "")
    }

    /// The name of the file before or after `name` in an option 5 chain: its last character
    /// one lower or higher.
    static func chainName(_ name: String, step: Int) -> String? {
        guard let last = name.unicodeScalars.last, let next = Unicode.Scalar(Int(last.value) + step),
              next.value > 0x20, next.value < 0x7f else {
            return nil
        }
        return String(name.unicodeScalars.dropLast()) + String(next)
    }

    /// One file of an option 5 program: its image, header included, and what the header says
    struct MemoryImage {
        let name: String
        let image: [UInt8]
        let header: (more: Bool, length: Int, load: Int)
        /// The bytes it loads at `header.load`. TI's loader copies the header's length from after the
        /// header, whether or not the length counts it: chains made by tools that don't count it
        /// (Cosmic Cretins) have code in the last 6 bytes.
        var bytes: [UInt8] { Array(image[6..<min(image.count, header.length + 6)]) }
    }

    /// The option 5 files from `name` on, while the flag says another follows. `next` gets a
    /// PROGRAM file's image by name. `problem` says why the chain stops early.
    static func memoryImages(_ name: String, _ image: [UInt8], next: (String) -> [UInt8]?) -> (files: [MemoryImage], problem: String?) {
        guard let header = memoryImageHeader(image), basicHeader(image) == nil else {
            return ([], "\(name) isn't an option 5 memory image")
        }
        var files = [MemoryImage(name: name, image: image, header: header)]
        while let last = files.last, last.header.more {
            guard files.count < 32 else {
                return (files, "it has more than 32 files")
            }
            guard let nextName = chainName(last.name, step: 1), let nextImage = next(nextName) else {
                return (files, "\(chainName(last.name, step: 1) ?? "?") isn't in this directory")
            }
            guard let nextHeader = memoryImageHeader(nextImage) else {
                return (files, "\(nextName) isn't an option 5 memory image")
            }
            files.append(MemoryImage(name: nextName, image: nextImage, header: nextHeader))
        }
        return (files, nil)
    }

    /// An option 5 program from this file on: each file's header and dump, following the
    /// files whose last character is one higher while the flag says another follows.
    private static func optionFiveChain(_ file: TIDiskFile, image: [UInt8], sibling: Sibling?) -> TIFileContents? {
        guard let sibling = sibling else {
            return nil
        }
        let (images, problem) = memoryImages(file.name, image) { name in
            guard let next = sibling(name), next.file.fdr.count == 256, (next.file.fdr[0x0c] & 0x01) != 0 else { return nil }
            return programImage(next.file, data: next.data)
        }
        guard let header = images.first?.header else {
            return nil
        }
        var lines: [String] = []
        for file in images {
            if (!lines.isEmpty) {
                lines.append("")
            }
            let bytes = file.bytes, end = file.header.load + bytes.count - 1
            lines.append(String(format: "%@: %d bytes at >%04X->%04X%@", file.name, bytes.count,
                                file.header.load, end & 0xffff,
                                file.header.more ? ", another file follows" : ", the last file"))
            lines += dump(bytes, address: file.header.load)
        }
        if let problem = problem {
            lines += ["", problem]
        }
        let files = images.count
        let bytes = images.reduce(0) { $0 + $1.bytes.count }
        // The first file's load address is the entry point
        var start = "; the first file, entry >" + String(format: "%04X", header.load)
        if let previousName = chainName(file.name, step: -1), let previous = sibling(previousName),
           let previousHeader = memoryImageHeader(programImage(previous.file, data: previous.data)), previousHeader.more {
            start = "; continues \(previousName), so the entry point is in an earlier file"
        }
        let description = "Editor/Assembler option 5 program: \(files) file\(files == 1 ? "" : "s"), \(bytes) bytes\(start)"
            + (problem != nil ? "; the chain is incomplete" : "")
        return TIFileContents(description: description, lines: lines, kind: optionFiveKind(header))
    }

    private static func optionFiveKind(_ header: (more: Bool, length: Int, load: Int)) -> String {
        return String(format: "E/A 5 at >%04X%@", header.load, header.more ? ", more" : "")
    }

    /// A PROGRAM image: a BASIC program, an Editor/Assembler memory image, or other bytes.
    private static func program(_ image: [UInt8]) -> TIFileContents {
        if let header = basicHeader(image) {
            let body = Array(image[8...])
            if let listing = basicListing(body, base: header.start, tableStart: header.start, tableEnd: header.end,
                                          note: header.isProtected ? ", protected" : "", top: header.top,
                                          isExtended: header.isProtected) {
                return listing
            }
        }
        if let header = mdosHeader(image) {
            let more = header.more ? "; another file follows (its name ends in the next character)" : ""
            return TIFileContents(description: String(format: "Geneve MDOS program: %d bytes at >%04X%@", header.length, header.load, more),
                                  lines: dump(Array(image[6..<(6 + header.length)]), address: header.load),
                                  kind: mdosKind(header))
        }
        if let header = memoryImageHeader(image) {
            let bytes = MemoryImage(name: "", image: image, header: header).bytes
            let more = header.more ? "; another file follows (its name ends in the next character)" : ""
            return TIFileContents(description: String(format: "Editor/Assembler option 5 memory image: %d bytes at >%04X%@",
                                                      bytes.count, header.load, more),
                                  lines: dump(bytes, address: header.load),
                                  kind: optionFiveKind(header))
        }
        return TIFileContents(description: "Program image: \(image.count) bytes, not BASIC or an Editor/Assembler image",
                              lines: dump(image, address: 0))
    }

    /// Extended BASIC's long program format (INT/VAR 254): a first record with >ABCD, the line
    /// table's bounds and the top of memory, then the program's memory in 254-byte records, one
    /// per sector. Records are taken by position, so a damaged sector (a length byte other than
    /// >FE before the last record) costs only its own bytes, which are flagged in the listing.
    private static func longProgram(_ file: TIDiskFile, data: [UInt8]) -> TIFileContents? {
        let sectors = data.count / 256
        guard sectors >= 2, data[0] >= 10, u16(data, 1) == 0xabcd else {
            return nil
        }
        let header = Array(data[1...10])
        let a = u16(header, 2), b = u16(header, 4), top = u16(header, 8)
        let tableStart = min(a, b), tableEnd = max(a, b)
        let size = max(0, top - tableStart + 1)
        var body: [UInt8] = []
        var damaged: [(range: Range<Int>, sector: Int)] = []
        for i in 1..<sectors {
            let base = i * 256
            let wanted = min(254, max(0, size - body.count))
            let length = Int(data[base])
            let isLast = (i == sectors - 1)
            if (length == wanted || (isLast && length > 0 && length <= 254)) {
                body += data[(base + 1)..<(base + 1 + length)]
            } else {
                let sector = (i < file.dataSectors.count) ? file.dataSectors[i] : i
                damaged.append((body.count..<(body.count + 254), sector))
                body += data[(base + 1)..<(base + 255)]
            }
        }
        var note = ", long format (INT/VAR 254)"
        if (!damaged.isEmpty) {
            note += "; damaged sectors (record length not >FE): " + damaged.map { String($0.sector) }.joined(separator: ", ")
        }
        return basicListing(body, base: tableStart, tableStart: tableStart, tableEnd: tableEnd,
                            note: note, top: top, isExtended: true, damaged: damaged)
    }

    /// Lists a BASIC program held in memory from `base`: line table entries (line number,
    /// pointer) from `tableStart` to `tableEnd`, each pointer at a line's first token, after its
    /// length byte. Nil when the table doesn't fit the bytes.
    private static func basicListing(_ body: [UInt8], base: Int, tableStart: Int, tableEnd: Int,
                                     note: String, top: Int, isExtended knownExtended: Bool,
                                     damaged: [(range: Range<Int>, sector: Int)] = []) -> TIFileContents? {
        func damagedSector(_ range: Range<Int>) -> Int? {
            return damaged.first { $0.range.overlaps(range) }?.sector
        }
        let count = (tableEnd - tableStart + 1) / 4
        guard count > 0, tableStart - base + count * 4 <= body.count else {
            return nil
        }
        var entries: [(line: Int, offset: Int)] = []
        var skippedEntries = Set<Int>()
        for i in 0..<count {
            let entry = tableStart - base + i * 4
            let line = u16(body, entry)
            let offset = u16(body, entry + 2) - base
            if let sector = damagedSector(entry..<(entry + 4)) {
                skippedEntries.insert(sector)
                continue
            }
            guard line > 0, line <= 32767, offset >= 1, offset < body.count else {
                return nil
            }
            entries.append((line, offset))
        }
        // Only ABASIC's memory goes up to >FFFF: Extended BASIC's 32K ends at >FFE7
        let isABASIC = top == 0xffff
        var isExtended = knownExtended
        var lines: [String] = []
        for entry in entries.sorted(by: { $0.line < $1.line }) {
            let length = Int(body[entry.offset - 1])
            let end = min(body.count, entry.offset + length)
            var tokens = Array(body[entry.offset..<end])
            if (tokens.last == 0) {
                tokens.removeLast()
            }
            let (text, usesExtended) = detokenize(tokens, isABASIC: isABASIC)
            isExtended = isExtended || usesExtended
            if let sector = damagedSector((entry.offset - 1)..<max(entry.offset, end)) {
                lines.append("\(entry.line) \(text)    ‹damaged: sector \(sector)›")
            } else {
                lines.append("\(entry.line) \(text)")
            }
        }
        for sector in skippedEntries.sorted() {
            lines.append("‹line table entries lost in damaged sector \(sector)›")
        }
        let language = isABASIC ? "Geneve ABASIC" : isExtended ? "Extended BASIC" : "TI BASIC (or Extended BASIC using no XB-only keywords)"
        return TIFileContents(description: String(format: "%@ program: %d lines%@, line table >%04X->%04X, top of memory >%04X",
                                                  language, lines.count, note, tableStart, tableEnd, top),
                              lines: lines, kind: isABASIC ? "ABASIC" : isExtended ? "Extended BASIC" : "TI BASIC")
    }

    /// Keyword tokens of TI BASIC and Extended BASIC. Statement words take a space after them;
    /// function names don't.
    static let keywords: [UInt8: String] = [
        0x81: "ELSE", 0x84: "IF", 0x85: "GO", 0x86: "GOTO", 0x87: "GOSUB", 0x88: "RETURN",
        0x89: "DEF", 0x8a: "DIM", 0x8b: "END", 0x8c: "FOR", 0x8d: "LET", 0x8e: "BREAK", 0x8f: "UNBREAK",
        0x90: "TRACE", 0x91: "UNTRACE", 0x92: "INPUT", 0x93: "DATA", 0x94: "RESTORE", 0x95: "RANDOMIZE",
        0x96: "NEXT", 0x97: "READ", 0x98: "STOP", 0x99: "DELETE", 0x9a: "REM", 0x9b: "ON", 0x9c: "PRINT",
        0x9d: "CALL", 0x9e: "OPTION", 0x9f: "OPEN", 0xa0: "CLOSE", 0xa1: "SUB", 0xa2: "DISPLAY",
        0xa3: "IMAGE", 0xa4: "ACCEPT", 0xa5: "ERROR", 0xa6: "WARNING", 0xa7: "SUBEXIT", 0xa8: "SUBEND",
        0xa9: "RUN", 0xaa: "LINPUT", 0xb0: "THEN", 0xb1: "TO", 0xb2: "STEP",
        0xba: "OR", 0xbb: "AND", 0xbc: "XOR", 0xbd: "NOT",
        0xca: "EOF", 0xcb: "ABS", 0xcc: "ATN", 0xcd: "COS", 0xce: "EXP", 0xcf: "INT", 0xd0: "LOG", 0xd1: "SGN",
        0xd2: "SIN", 0xd3: "SQR", 0xd4: "TAN", 0xd5: "LEN", 0xd6: "CHR$", 0xd7: "RND", 0xd8: "SEG$",
        0xd9: "POS", 0xda: "VAL", 0xdb: "STR$", 0xdc: "ASC", 0xdd: "PI", 0xde: "REC", 0xdf: "MAX",
        0xe0: "MIN", 0xe1: "RPT$", 0xe8: "NUMERIC", 0xe9: "DIGIT", 0xea: "UALPHA", 0xeb: "SIZE",
        0xec: "ALL", 0xed: "USING", 0xee: "BEEP", 0xef: "ERASE", 0xf0: "AT", 0xf1: "BASE", 0xf2: "TEMPORARY",
        0xf3: "VARIABLE", 0xf4: "RELATIVE", 0xf5: "INTERNAL", 0xf6: "SEQUENTIAL", 0xf7: "OUTPUT",
        0xf8: "UPDATE", 0xf9: "APPEND", 0xfa: "FIXED", 0xfb: "PERMANENT", 0xfc: "TAB", 0xfe: "VALIDATE",
    ]

    /// The Geneve's ABASIC: its tokens that Extended BASIC lacks or uses for something else.
    static let abasicKeywords: [UInt8: String] = [
        0x91: "LTRACE", 0x99: "KILL", 0xab: "WHILE", 0xac: "WEND", 0xae: "DEFINT", 0xaf: "DEFREAL",
        0xe2: "VALHEX", 0xe4: "TERMCHAR", 0xe6: "ALPHA", 0xe7: "LALPHA", 0xf2: "CONTINUE",
    ]
    /// The same for the TI-99/8's Extended BASIC II (from its ROM's table)
    static let basicIIKeywords: [UInt8: String] = [
        0xae: "INTEGER", 0xaf: "REAL", 0xe2: "VALHEX", 0xe3: "FREESPACE", 0xe4: "TERMCHAR", 0xe6: "ALPHA", 0xe7: "LALPHA",
    ]
    /// The second byte of ABASIC's two-byte tokens: statements after >AD, functions and words after >E3
    static let abasicStatements: [UInt8: String] = [0x87: "SWAP", 0x8c: "DEFSTR", 0x8d: "KEY", 0x8e: "MOUSE", 0x8f: "CLS"]
    static let abasicFunctions: [UInt8: String] = [
        0x81: "RIGHT$", 0x82: "LEFT$", 0x83: "HEX$", 0x84: "TIME$", 0x85: "DATE$", 0x86: "MOD", 0x88: "CINT", 0x8b: "CREAL",
        0x90: "FREESPACE", 0x91: "OFF", 0x93: "LIST", 0x94: "BLINK", 0x95: "CLIP", 0x96: "INVERT",
    ]

    static let symbols: [UInt8: String] = [
        0xb3: ",", 0xb4: ";", 0xb5: ":", 0xb6: ")", 0xb7: "(", 0xb8: "&", 0xbe: "=", 0xbf: "<",
        0xc0: ">", 0xc1: "+", 0xc2: "-", 0xc3: "*", 0xc4: "/", 0xc5: "^", 0xfd: "#",
    ]

    /// Tokens only Extended BASIC has.
    private static let extendedOnly: Set<UInt8> = [0x82, 0x83, 0xa1, 0xa2, 0xa3, 0xa4, 0xa5, 0xa6, 0xa7, 0xa8, 0xa9, 0xaa,
                                                   0xb8, 0xba, 0xbb, 0xbc, 0xbd, 0xdf, 0xe0, 0xe1, 0xe8, 0xe9, 0xea, 0xeb,
                                                   0xec, 0xed, 0xee, 0xef, 0xf0, 0xfe]

    /// One line's tokens as LIST shows them, and whether it uses Extended BASIC-only tokens.
    static func detokenize(_ tokens: [UInt8], isABASIC: Bool = false, isBasicII: Bool = false) -> (String, Bool) {
        var out = ""
        var spaceAfterWord = false
        var usesExtended = false

        func append(_ text: String, isWord: Bool = false) {
            guard let first = text.first else { return }
            if (spaceAfterWord && !",;)(".contains(first)) {
                out += " "
            } else if (isWord), let last = out.last, last.isLetter || last.isNumber || last == "\"" || last == ")" || last == "$" {
                out += " "
            }
            out += text
            spaceAfterWord = false
        }

        var i = 0
        while (i < tokens.count) {
            let token = tokens[i]
            i += 1
            if (extendedOnly.contains(token)) {
                usesExtended = true
            }
            switch (token) {
            case 0x82:
                out = out.trimmingTrailingSpaces() + " :: "
                spaceAfterWord = false
            case 0x83, 0x9a:
                // ! and REM: the rest of the line is text
                let rest = String(decoding: tokens[i...].map { ($0 >= 0x20 && $0 < 0x7f) ? $0 : 0x2e }, as: UTF8.self)
                append(token == 0x83 ? "!" : "REM", isWord: true)
                // Exactly as stored, unless the text would run into the word REM
                let runsOn = token == 0x9a && (rest.first?.isLetter == true || rest.first?.isNumber == true)
                out += (runsOn ? " " : "") + rest
                i = tokens.count
            case 0xc7, 0xc8:
                // Quoted and unquoted strings: a length byte, then the characters
                guard i < tokens.count else { break }
                let length = Int(tokens[i])
                let end = min(tokens.count, i + 1 + length)
                let text = TISectorDecoder.ascii(tokens[(i + 1)..<end])
                i = end
                append(token == 0xc7 ? "\"" + text.replacingOccurrences(of: "\"", with: "\"\"") + "\"" : text)
            case 0xc9:
                // Line number
                guard i + 1 < tokens.count else { i = tokens.count; break }
                append(String(u16(tokens, i)))
                i += 2
            case 0xad where isABASIC && i < tokens.count, 0xe3 where isABASIC && i < tokens.count:
                let isStatement = token == 0xad
                append((isStatement ? abasicStatements : abasicFunctions)[tokens[i]] ?? String(format: "<%02X%02X>", token, tokens[i]), isWord: true)
                // MOD, OFF, LIST, BLINK, CLIP and INVERT are words, not functions
                spaceAfterWord = isStatement || tokens[i] == 0x86 || tokens[i] > 0x90
                i += 1
            default:
                if let word = (isABASIC ? abasicKeywords : isBasicII ? basicIIKeywords : [:])[token] ?? keywords[token] {
                    append(word, isWord: true)
                    // Function names run into their parentheses; statement words are followed by a space
                    spaceAfterWord = !(0xca...0xe2).contains(token) && token != 0xfc
                } else if let symbol = symbols[token] {
                    // Two print separators, as Extended BASIC lists them: "::" would end the statement
                    append(token == 0xb5 && out.hasSuffix(":") ? " :" : symbol)
                } else if (token >= 0x20 && token < 0x7f) {
                    append(String(UnicodeScalar(token)))
                } else {
                    append(String(format: "<>%02X>", token))
                }
            }
        }
        return (out.trimmingTrailingSpaces(), usesExtended)
    }

    /// Hex and ASCII lines of 16 bytes, from an address.
    static func dump(_ bytes: [UInt8], address: Int) -> [String] {
        var lines: [String] = []
        var offset = 0
        while (offset < bytes.count) {
            let row = bytes[offset..<min(bytes.count, offset + 16)]
            let hex = row.map { String(format: "%02X", $0) }.joined(separator: " ")
            lines.append(String(format: ">%04X  ", (address + offset) & 0xffff)
                         + hex.padding(toLength: 48, withPad: " ", startingAt: 0) + " " + TISectorDecoder.ascii(row))
            offset += 16
        }
        return lines
    }
}


private extension String {
    func trimmingTrailingSpaces() -> String {
        return String(reversed().drop(while: { $0 == " " }).reversed())
    }
}


/// Editor/Assembler option 3 tagged object code (DIS/FIX 80), as the assembler writes it:
/// uncompressed (each value 4 hex digits) or compressed (a >01 tag starts the file, and values
/// are 2 binary bytes). Each record is a run of tags ended by F; a ':' record ends the file.
enum TIObjectDecoder {

    /// "E/A 3 object" or "E/A 3 compressed object" when the first record starts like one
    static func kind(_ first: [UInt8]) -> String? {
        if (first.count >= 3 && first[0] == 0x01) {
            return "E/A 3 compressed object"
        }
        if (first.count >= 13 && first[0] == 0x30 && first[1...4].allSatisfy(isHex)) {
            return "E/A 3 object"
        }
        return nil
    }

    private static func isHex(_ byte: UInt8) -> Bool {
        return (byte >= 0x30 && byte <= 0x39) || (byte >= 0x41 && byte <= 0x46)
    }

    /// Bytes as text, nonprinting ones as "."
    private static func text(_ bytes: ArraySlice<UInt8>) -> String {
        return String(bytes.map { ($0 >= 0x20 && $0 < 0x7f) ? Character(Unicode.Scalar($0)) : "." })
    }

    private struct Symbol {
        let name: String
        let address: Int
        let isRelocatable: Bool
    }

    /// The tags of each record, the module's symbols, and the memory it loads; nil when the
    /// file doesn't start with a program ID tag.
    static func decode(_ records: [[UInt8]]) -> TIFileContents? {
        guard let first = records.first, let kind = kind(first) else {
            return nil
        }
        let isCompressed = first[0] == 0x01
        var lines: [String] = []
        var modules: [String] = []
        var definitions: [Symbol] = [], references: [Symbol] = [], symbols: [Symbol] = []
        var entries: [String] = []
        var relocatable: [Int: UInt8] = [:], absolute: [Int: UInt8] = [:]
        var base = 0, nextBase = 0
        var location = 0, locationIsRelocatable = true
        var badChecksums = 0, checksums = 0
        var ended = false
        var object = TIObjectFile()

        /// The value as the object file has it, relative to the module being read
        func raw(_ value: Int, _ isRelocatable: Bool) -> TIObjectFile.Value {
            return .init(value: value & 0xffff, module: isRelocatable ? max(0, object.modules.count - 1) : nil)
        }
        func address(_ value: Int, _ isRelocatable: Bool) -> String {
            return String(format: isRelocatable ? "R>%04X" : ">%04X", value & 0xffff)
        }
        func store(_ value: Int, isRelocatable: Bool) {
            object.words.append(.init(at: raw(locationIsRelocatable ? location - base : location, locationIsRelocatable),
                                      word: raw(value, isRelocatable)))
            let word = (isRelocatable ? value + base : value) & 0xffff
            if (locationIsRelocatable) {
                relocatable[location & 0xffff] = UInt8(word >> 8)
                relocatable[(location + 1) & 0xffff] = UInt8(word & 0xff)
            } else {
                absolute[location & 0xffff] = UInt8(word >> 8)
                absolute[(location + 1) & 0xffff] = UInt8(word & 0xff)
            }
            location += 2
        }

        recordLoop: for (index, record) in records.enumerated() {
            var parts: [String] = []
            var data: [String] = []
            var i = 0
            var sum = 0
            func flushData() {
                if (!data.isEmpty) {
                    parts.append("data " + data.joined(separator: " "))
                    data = []
                }
            }
            // A value: 4 hex digits, or 2 binary bytes when compressed; nil if it doesn't fit
            func value() -> Int? {
                if (isCompressed) {
                    guard i + 2 <= record.count else { return nil }
                    let v = (Int(record[i]) << 8) | Int(record[i + 1])
                    sum += Int(record[i]) + Int(record[i + 1])
                    i += 2
                    return v
                }
                guard i + 4 <= record.count, record[i..<(i + 4)].allSatisfy(isHex),
                      let v = Int(String(decoding: record[i..<(i + 4)], as: UTF8.self), radix: 16) else {
                    return nil
                }
                sum += record[i..<(i + 4)].reduce(0) { $0 + Int($1) }
                i += 4
                return v
            }
            func name(_ length: Int) -> String? {
                guard i + length <= record.count else { return nil }
                let n = text(record[i..<(i + length)])
                sum += record[i..<(i + length)].reduce(0) { $0 + Int($1) }
                i += length
                return n.trimmingCharacters(in: .whitespaces)
            }
            tagLoop: while (i < record.count) {
                let tag = record[i]
                let tagText = (tag == 0x01) ? "0" : text(record[i...i])
                sum += Int(tag)
                i += 1
                var problem: String? = nil
                switch (tag) {
                case 0x30, 0x01:
                    // Program ID: relocatable length and name. Each module's relocatable code
                    // follows the one before.
                    guard let length = value(), let n = name(8) else { problem = "short"; break }
                    flushData()
                    base = nextBase
                    nextBase = base + ((length + 1) & ~1)
                    location = base
                    locationIsRelocatable = true
                    object.modules.append(.init(name: n, length: length))
                    modules.append(n.isEmpty ? "(no name)" : n)
                    parts.append(String(format: "0 program ID %@, relocatable length >%04X", n, length)
                                 + (base != 0 ? String(format: ", placed at R>%04X", base) : ""))
                case 0x31, 0x32:
                    guard let v = value() else { problem = "short"; break }
                    flushData()
                    let isRelocatable = tag == 0x32
                    let where_ = address(isRelocatable ? v + base : v, isRelocatable)
                    entries.append(where_)
                    object.entry = object.entry ?? raw(v, isRelocatable)
                    parts.append("\(tagText) entry \(where_)")
                case 0x33, 0x34, 0x35, 0x36, 0x47, 0x48:
                    guard let v = value(), let n = name(6) else { problem = "short"; break }
                    flushData()
                    let isRelocatable = (tag == 0x33 || tag == 0x35 || tag == 0x47)
                    let symbol = Symbol(name: n, address: isRelocatable ? v + base : v, isRelocatable: isRelocatable)
                    let where_ = address(symbol.address, isRelocatable)
                    switch (tag) {
                    case 0x33, 0x34:
                        references.append(symbol)
                        object.references.append(.init(name: n, address: raw(v, isRelocatable)))
                        parts.append("\(tagText) REF \(n) last use \(where_)")
                    case 0x35, 0x36:
                        definitions.append(symbol)
                        object.definitions.append(.init(name: n, address: raw(v, isRelocatable)))
                        parts.append("\(tagText) DEF \(n) = \(where_)")
                    default:
                        symbols.append(symbol)
                        parts.append("\(tagText) symbol \(n) = \(where_)")
                    }
                case 0x37:
                    let expected = (0x10000 - (sum & 0xffff)) & 0xffff
                    guard let v = value() else { problem = "short"; break }
                    flushData()
                    checksums += 1
                    if (v == expected) {
                        parts.append(String(format: "7 checksum >%04X OK", v))
                    } else {
                        badChecksums += 1
                        object.problem = object.problem ?? "record \(index + 1) has a bad checksum"
                        parts.append(String(format: "7 checksum >%04X BAD (sum says >%04X)", v, expected))
                    }
                case 0x38:
                    guard value() != nil else { problem = "short"; break }
                    flushData()
                    parts.append("8 checksum ignored")
                case 0x39, 0x41:
                    guard let v = value() else { problem = "short"; break }
                    flushData()
                    locationIsRelocatable = tag == 0x41
                    location = locationIsRelocatable ? v + base : v
                    parts.append("\(tagText) load at \(address(location, locationIsRelocatable))")
                case 0x42:
                    guard let v = value() else { problem = "short"; break }
                    data.append(String(format: "%04X", v))
                    store(v, isRelocatable: false)
                case 0x43:
                    guard let v = value() else { problem = "short"; break }
                    data.append(String(format: "R%04X", (v + base) & 0xffff))
                    store(v, isRelocatable: true)
                case 0x44:
                    guard let v = value() else { problem = "short"; break }
                    flushData()
                    parts.append(String(format: "D load bias >%04X", v))
                    object.problem = object.problem ?? "record \(index + 1) has a load bias tag (D), which the loader doesn't allow"
                case 0x46:
                    flushData()
                    parts.append("F end of record")
                    break tagLoop
                case 0x3a:
                    flushData()
                    let rest = text(record[i...]).trimmingCharacters(in: .whitespaces)
                    parts.append(": end of file" + (rest.isEmpty ? "" : " \"\(rest)\""))
                    ended = true
                    break tagLoop
                case 0x20:
                    // Padding without an F tag
                    flushData()
                    break tagLoop
                default:
                    problem = String(format: "unknown tag >%02X", tag)
                }
                if let problem = problem {
                    flushData()
                    object.problem = object.problem ?? "record \(index + 1) " + (problem == "short" ? "is cut short" : "has an \(problem)")
                    parts.append(problem == "short" ? "\(tagText) cut short" : problem)
                    break tagLoop
                }
            }
            flushData()
            // The assembler's sequence number sits in the last 4 columns
            var sequence = ""
            if (!isCompressed && record.count >= 80) {
                let tail = text(record[(record.count - 4)...])
                if (tail.allSatisfy({ $0.isNumber })) {
                    sequence = " [\(tail)]"
                }
            }
            lines.append(String(format: "%4d", index + 1) + sequence + ": " + parts.joined(separator: " · "))
            if (ended && index < records.count - 1) {
                let rest = records.count - index - 1
                lines.append("     (\(rest) more record\(rest == 1 ? "" : "s") after the end of file)")
                break recordLoop
            }
        }

        lines.append("")
        lines.append("Program ID\(modules.count == 1 ? "" : "s"): " + (modules.isEmpty ? "none" : modules.joined(separator: ", "))
                     + String(format: "; relocatable code >%04X bytes", nextBase))
        lines.append("Entry point: " + (entries.isEmpty ? "none (the loader runs the program named by the user)" : entries.joined(separator: ", ")))
        func table(_ title: String, _ list: [Symbol], uses: Bool) {
            guard !list.isEmpty else { return }
            lines.append("")
            lines.append("\(title) (\(list.count)):")
            for symbol in list.sorted(by: { $0.name < $1.name }) {
                var line = "  " + symbol.name.padding(toLength: 8, withPad: " ", startingAt: 0)
                    + address(symbol.address, symbol.isRelocatable)
                if (uses) {
                    // A REF's uses are a chain through the loaded words, ending at 0
                    var chain: [String] = []
                    var at = symbol.address
                    var isRelocatable = symbol.isRelocatable
                    var seen = Set<Int>()
                    while (at != 0 && chain.count < 64 && !seen.contains(at)) {
                        seen.insert(at)
                        let memory = isRelocatable ? relocatable : absolute
                        guard let hi = memory[at & 0xffff], let lo = memory[(at + 1) & 0xffff] else { break }
                        chain.append(address(at, isRelocatable))
                        let next = (Int(hi) << 8) | Int(lo)
                        // Chained words in relocatable code are relocatable addresses
                        at = next
                        isRelocatable = isRelocatable && next != 0
                    }
                    if (!chain.isEmpty) {
                        line += "  used at " + chain.joined(separator: ", ")
                    }
                }
                lines.append(line)
            }
        }
        table("Definitions", definitions, uses: false)
        table("References", references, uses: true)
        table("Symbols", symbols, uses: false)

        if (!relocatable.isEmpty) {
            lines.append("")
            lines.append("Relocatable code, as loaded from R>0000 (relocated words shown relative to it):")
            lines += sparseDump(relocatable, prefix: "R>")
        }
        if (!absolute.isEmpty) {
            lines.append("")
            lines.append("Absolute code:")
            lines += sparseDump(absolute, prefix: ">")
        }

        var description = (isCompressed ? "Editor/Assembler option 3 compressed object" : "Editor/Assembler option 3 object")
            + ": \(records.count) records"
        if (checksums > 0) {
            description += badChecksums == 0 ? ", checksums OK" : ", \(badChecksums) of \(checksums) checksums bad"
        }
        if (!ended) {
            object.problem = object.problem ?? "it has no end-of-file record, so part of it may be missing"
            description += ", no end-of-file record"
        }
        return TIFileContents(description: description, lines: lines, kind: kind, object: object)
    }

    /// 16-byte rows of the loaded bytes; "--" for bytes nothing loads, "…" between gaps.
    private static func sparseDump(_ memory: [Int: UInt8], prefix: String) -> [String] {
        var lines: [String] = []
        var previous = -16
        for row in Set(memory.keys.map { $0 & ~15 }).sorted() {
            if (row != previous + 16 && !lines.isEmpty) {
                lines.append("…")
            }
            previous = row
            var hex: [String] = []
            var ascii = ""
            for i in 0..<16 {
                if let byte = memory[row + i] {
                    hex.append(String(format: "%02X", byte))
                    ascii.append((byte >= 0x20 && byte < 0x7f) ? Character(Unicode.Scalar(byte)) : ".")
                } else {
                    hex.append("--")
                    ascii.append(" ")
                }
            }
            lines.append(prefix + String(format: "%04X  ", row) + hex.joined(separator: " ") + "  " + ascii)
        }
        return lines
    }
}


/// GIF images stored in DIS/FIX records (as Geneve and TI GIF viewers keep them, usually
/// DIS/FIX 128): the records joined are the GIF's bytes, padded to the last record.
enum TIGIFDecoder {

    private static func u16le(_ bytes: [UInt8], _ offset: Int) -> Int {
        return Int(bytes[offset]) | (Int(bytes[offset + 1]) << 8)
    }

    private static func isGIF(_ bytes: [UInt8]) -> Bool {
        guard bytes.count >= 13 else {
            return false
        }
        let signature = String(decoding: bytes[0..<6], as: UTF8.self)
        return signature == "GIF87a" || signature == "GIF89a"
    }

    /// "GIF image 320×200" from the start of the data
    static func kind(_ bytes: [UInt8]) -> String? {
        guard isGIF(bytes) else {
            return nil
        }
        return "GIF image \(u16le(bytes, 6))×\(u16le(bytes, 8))"
    }

    /// The image's header and blocks as lines, and its bytes up to the trailer.
    static func decode(_ bytes: [UInt8]) -> TIFileContents? {
        guard isGIF(bytes), let kind = kind(bytes) else {
            return nil
        }
        var lines: [String] = []
        let version = String(decoding: bytes[0..<6], as: UTF8.self)
        let width = u16le(bytes, 6), height = u16le(bytes, 8)
        let packed = bytes[10]
        var offset = 13
        var screen = "Logical screen \(width)×\(height), \(((packed >> 4) & 7) + 1) bits of color resolution"
        if ((packed & 0x80) != 0) {
            let colors = 1 << (Int(packed & 7) + 1)
            screen += ", global color table of \(colors) colors, background color \(bytes[11])"
            offset += colors * 3
        }
        if (bytes[12] != 0) {
            screen += String(format: ", pixel aspect ratio %.2f", (Double(bytes[12]) + 15) / 64)
        }
        lines.append(version + ": " + screen)

        // Skips data sub-blocks (a length byte, then that many bytes, until a length of 0)
        func skipSubBlocks() -> Bool {
            while (offset < bytes.count) {
                let length = Int(bytes[offset])
                offset += 1 + length
                if (length == 0) {
                    return offset <= bytes.count
                }
            }
            return false
        }
        var images = 0
        var end: Int? = nil
        var problem: String? = nil
        blocks: while (offset < bytes.count) {
            let start = offset
            switch (bytes[offset]) {
            case 0x2c:
                guard offset + 10 <= bytes.count else { problem = "an image descriptor is cut short"; break blocks }
                let x = u16le(bytes, offset + 1), y = u16le(bytes, offset + 3)
                let w = u16le(bytes, offset + 5), h = u16le(bytes, offset + 7)
                let flags = bytes[offset + 9]
                offset += 10
                var line = String(format: ">%05X  Image %d: %d×%d at (%d, %d)", start, images + 1, w, h, x, y)
                if ((flags & 0x80) != 0) {
                    let colors = 1 << (Int(flags & 7) + 1)
                    line += ", local color table of \(colors) colors"
                    offset += colors * 3
                }
                if ((flags & 0x40) != 0) {
                    line += ", interlaced"
                }
                guard offset < bytes.count else { problem = "an image is cut short"; break blocks }
                line += ", LZW minimum code size \(bytes[offset])"
                offset += 1
                let dataStart = offset
                guard skipSubBlocks() else { problem = "image \(images + 1)'s data is cut short"; break blocks }
                line += ", \(offset - dataStart) bytes of data"
                lines.append(line)
                images += 1
            case 0x21:
                guard offset + 2 <= bytes.count else { problem = "an extension is cut short"; break blocks }
                let label = bytes[offset + 1]
                offset += 2
                let dataStart = offset
                guard skipSubBlocks() else { problem = "an extension is cut short"; break blocks }
                var name: String
                switch (label) {
                case 0xf9: name = "graphic control extension"
                case 0xfe: name = "comment"
                case 0x01: name = "plain text extension"
                case 0xff: name = "application extension"
                default: name = String(format: "extension >%02X", label)
                }
                if (label == 0xfe) {
                    // The comment's text, without its sub-block lengths
                    var text: [UInt8] = []
                    var i = dataStart
                    while (i < offset - 1) {
                        let length = Int(bytes[i])
                        text += bytes[(i + 1)..<min(offset - 1, i + 1 + length)]
                        i += 1 + length
                    }
                    name += " \"" + TISectorDecoder.ascii(text) + "\""
                }
                lines.append(String(format: ">%05X  ", start) + name.prefix(1).uppercased() + name.dropFirst())
            case 0x3b:
                end = offset + 1
                lines.append(String(format: ">%05X  Trailer", start))
                break blocks
            default:
                problem = String(format: "unknown block >%02X at >%05X", bytes[offset], offset)
                break blocks
            }
        }
        var description = "\(version) image, \(width)×\(height), \(images) image\(images == 1 ? "" : "s")"
        if let end = end {
            lines.append("\(end) bytes of GIF, then \(bytes.count - end) bytes of record padding")
        } else {
            description += "; " + (problem ?? "no trailer")
            lines.append("No trailer: " + (problem ?? "the data ends first"))
        }
        return TIFileContents(description: description, lines: lines, kind: kind,
                              image: Array(bytes.prefix(end ?? bytes.count)))
    }
}
