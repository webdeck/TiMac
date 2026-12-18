//
//  PSystemVolume.swift
//  TiMac
//
//  UCSD p-System volumes: the directory in blocks 2-5, and its files' contents. A block is 512
//  bytes, sectors 2n and 2n+1. A TI p-System disk also has a TI volume block, whose one file
//  (PASCAL) covers the volume. Layouts from "UCSD p-System Internal Architecture" (TI, April 1983).
//

import Foundation

/// What a p-System directory says about a file, which has no file descriptor record.
struct PSystemFile: Hashable {
    /// The directory entry's type
    let kind: Int
    /// Bytes used in the last block
    let lastBytes: Int
    let blocks: Int
    /// "13-Mar-81", or "" when unset
    let date: String

    static let kinds = ["Untyped", "Bad blocks", "Code", "Text", "Info", "Data", "Graf", "Foto", "Directory"]
    var typeName: String { kind < Self.kinds.count ? Self.kinds[kind] : "Type \(kind)" }
}

enum PSystemVolume {
    static let blockSize = 512
    private static let entrySize = 26
    private static let maxFiles = 77

    private static let months = ["", "Jan", "Feb", "Mar", "Apr", "May", "Jun", "Jul", "Aug", "Sep", "Oct", "Nov", "Dec"]

    /// A date word: year (7 bits), day (5), month (4).
    static func date(_ word: Int) -> String {
        let month = word & 0x0f, day = (word >> 4) & 0x1f, year = word >> 9
        guard (1...12).contains(month), day > 0 else { return "" }
        return String(format: "%d-%@-%02d", day, months[month], year % 100)
    }

    /// The volume's catalog, or nil when blocks 2-5 don't hold a p-System directory.
    static func read(_ disk: TISectorReader) -> TIDiskCatalog? {
        guard let first = disk.readSector(4) else { return nil }
        func name(_ bytes: [UInt8], _ offset: Int, max: Int) -> String? {
            let length = Int(bytes[offset])
            guard (1...max).contains(length) else { return nil }
            let characters = bytes[(offset + 1)...(offset + length)]
            guard characters.allSatisfy({ $0 > 0x20 && $0 < 0x7f }) else { return nil }
            return String(decoding: characters, as: UTF8.self)
        }
        let u16 = TIDiskCatalog.u16
        // Blocks 0-5, or 0-9 with a duplicate directory
        let directoryEnd = u16(first, 2)
        let totalBlocks = u16(first, 14), count = u16(first, 16)
        guard u16(first, 0) == 0, directoryEnd == 6 || directoryEnd == 10, (first[5] & 0x0f) == 0,
              let volume = name(first, 6, max: 7), totalBlocks > directoryEnd, count <= maxFiles else { return nil }
        var directory: [UInt8] = []
        for sector in 4..<12 {
            guard let bytes = disk.readSector(sector) else { return nil }
            directory += bytes
        }
        var files: [TIDiskFile] = []
        var previousEnd = directoryEnd
        for i in 0..<count {
            let at = (i + 1) * entrySize
            let start = u16(directory, at), end = u16(directory, at + 2)
            // Files are in disk order and don't overlap
            guard start >= previousEnd, end > start, end <= totalBlocks, let fileName = name(directory, at + 6, max: 15) else { return nil }
            previousEnd = end
            let info = PSystemFile(kind: Int(directory[at + 5] & 0x0f), lastBytes: min(u16(directory, at + 22), blockSize),
                                   blocks: end - start, date: date(u16(directory, at + 24)))
            files.append(TIDiskFile(name: fileName, sectors: info.blocks * 2, type: info.typeName, isProtected: false,
                                    fdrSector: 4 + at / 256, dataSectors: Array((start * 2)..<(end * 2)), pSystem: info))
        }
        let usedBlocks = directoryEnd + files.reduce(0) { $0 + $1.pSystem!.blocks }
        let root = TIDiskDirectory(name: volume, files: files, subdirectories: [])
        var catalog = TIDiskCatalog(volumeName: volume, isHardDisk: false, totalSectors: totalBlocks * 2, usedSectors: usedBlocks * 2,
                                    geometry: "UCSD p-System volume, \(totalBlocks) blocks of 512 bytes", root: root)
        catalog.isPSystem = true
        catalog.map = TIDiskMap(pSystemFiles: files, directoryEnd: directoryEnd * 2, total: totalBlocks * 2,
                                hasTIVolume: disk.readSector(0).map { Array($0[13..<16]) == Array("DSK".utf8) } ?? false)
        return catalog
    }

    // MARK: Contents

    /// The contents sheet's kind column: "34 blocks, 13-Mar-81".
    static func summary(_ file: PSystemFile) -> String {
        "\(file.blocks) block\(file.blocks == 1 ? "" : "s")" + (file.date.isEmpty ? "" : ", \(file.date)")
    }

    static func decode(_ file: PSystemFile, data sectors: [UInt8]) -> TIFileContents {
        let data = Array(sectors.prefix(max(0, (file.blocks - 1) * blockSize + file.lastBytes)))
        let kind = summary(file)
        if file.kind == 3 {
            let lines = text(data)
            return TIFileContents(description: "p-System text file: \(lines.count) lines", lines: lines, kind: kind)
        }
        if file.kind == 2, let lines = code(data) {
            return TIFileContents(description: "p-System code file: p-code by segment and procedure", lines: lines, kind: kind)
        }
        let lines = stride(from: 0, to: data.count, by: 16).map { offset -> String in
            let row = data[offset..<min(offset + 16, data.count)]
            return String(format: "%05X: ", offset) + row.map { String(format: "%02X", $0) }.joined(separator: " ")
                .padding(toLength: 49, withPad: " ", startingAt: 0) + TISectorDecoder.ascii(row)
        }
        return TIFileContents(description: "p-System \(file.typeName.lowercased()) file: \(data.count) bytes", lines: lines, kind: kind)
    }

    /// Text after the Editor's two-block header, in 1K pages that end in NULs; >10 and a byte is
    /// an indent of that byte less 32.
    static func text(_ data: [UInt8]) -> [String] {
        var lines: [String] = []
        var line = ""
        var i = 2 * blockSize
        while (i < data.count) {
            switch data[i] {
            case 0x00: break
            case 0x0d:
                lines.append(line)
                line = ""
            case 0x10 where i + 1 < data.count:
                i += 1
                line += String(repeating: " ", count: max(0, Int(data[i]) - 32))
            case 0x20..<0x7f: line.append(Character(UnicodeScalar(data[i])))
            default: line.append("·")
            }
            i += 1
        }
        if !line.isEmpty { lines.append(line) }
        return lines
    }

    /// The segments of a code file, from its linked dictionary blocks (16 to a block), disassembled.
    /// Nil when there are none.
    static func code(_ data: [UInt8]) -> [String]? {
        var lines: [String] = []
        var block = 0
        var seen: Set<Int> = []
        repeat {
            let base = block * blockSize
            // The Sex word, last in the block, is 1 in the file's own byte order. Some tools left
            // filler there (XDISK.CODE), so anything else reads as the TI's own order.
            guard seen.insert(block).inserted, base + blockSize <= data.count else { break }
            let isBig = !(data[base + 510] == 1 && data[base + 511] == 0)
            func word(_ offset: Int) -> Int {
                let a = Int(data[base + offset]), b = Int(data[base + offset + 1])
                return isBig ? a << 8 | b : b << 8 | a
            }
            for i in 0..<16 {
                let start = word(i * 4) * blockSize
                let size = word(i * 4 + 2) * 2
                guard size > 0, start > 0, start < data.count else { continue }
                if !lines.isEmpty { lines.append("") }
                let name = TISectorDecoder.ascii(data[(base + 64 + i * 8)..<(base + 72 + i * 8)]).trimmingCharacters(in: .whitespaces)
                lines.append("Segment \(name), block \(start / blockSize), \(size) bytes")
                guard start + size <= data.count, let segment = PCodeSegment(size: size, read: { data[start + $0] }) else {
                    lines.append("  Not a code segment")
                    continue
                }
                lines += listing(segment) { start + $0 < data.count ? data[start + $0] : 0 }
            }
            block = word(416)
        } while (block != 0)
        return lines.isEmpty ? nil : lines
    }

    /// A segment's procedures. Addresses are bytes from the segment's start.
    private static func listing(_ segment: PCodeSegment, read: (Int) -> UInt8) -> [String] {
        var lines: [String] = []
        func add(_ address: Int, _ bytes: [UInt8], _ text: String) {
            lines.append(String(format: "  %04X  ", address) + bytes.map { String(format: "%02X", $0) }.joined()
                .padding(toLength: 14, withPad: " ", startingAt: 0) + text)
        }
        func native(from start: Int, to end: Int) {
            var address = (start + 1) & ~1
            while (address < end) {
                let line = TMS9900Disassembler.decode(at: UInt16(truncatingIfNeeded: address), f18a: false) {
                    UInt16(read(Int($0))) << 8 | UInt16(read(Int($0) + 1))
                }
                add(address, line.words.flatMap { [UInt8($0 >> 8), UInt8($0 & 0xff)] }, line.text)
                address += line.words.count * 2
            }
        }
        for procedure in segment.procedures {
            lines.append("")
            lines.append("Procedure \(procedure.number): \(procedure.dataSize) words of local data"
                         + (procedure.isNative ? ", TMS9900 code" : String(format: ", exit code at %04X", procedure.exitIC)))
            if (procedure.isNative) {
                native(from: procedure.start, to: procedure.end)
                continue
            }
            var address = procedure.start
            var last: UInt8 = 0
            while (address < procedure.end) {
                // Any byte pads the code to a word boundary
                if last == PCodeDisassembler.rpu, address == procedure.end - 1 { break }
                let line = PCodeDisassembler.line(at: address, read: read)
                last = line.bytes[0]
                add(address, line.bytes, line.text)
                address += line.bytes.count
                if (line.bytes[0] == PCodeDisassembler.native) {
                    native(from: address, to: procedure.end)
                    break
                }
            }
        }
        if !segment.missing.isEmpty {
            lines.append("")
            lines.append("Not in this file (external): procedures " + segment.missing.map(String.init).joined(separator: ", "))
        }
        return lines
    }
}


// MARK: - Writing: import, rename, delete

extension PSystemVolume {

    /// A p-System file name: 1 to 15 printable characters, without spaces or the Filer's $ = ? , :
    static func isValidName(_ name: String) -> Bool {
        let scalars = Array(name.unicodeScalars)
        return (1...15).contains(scalars.count)
            && scalars.allSatisfy { $0.value > 0x20 && $0.value < 0x7f && !"$=?,:".unicodeScalars.contains($0) }
    }

    /// A Mac file name as a p-System one: upper case, invalid characters dropped, the suffix kept
    /// when it's cut to 15 characters ("my program.text" is MYPROGRAM.TEXT).
    static func nameFromFileName(_ fileName: String) -> String {
        let cleaned = String(String.UnicodeScalarView(fileName.uppercased().unicodeScalars.filter {
            $0.value > 0x20 && $0.value < 0x7f && !"$=?,:".unicodeScalars.contains($0) }))
        guard cleaned.count > 15 else { return cleaned.isEmpty ? "IMPORT" : cleaned }
        let dot = cleaned.lastIndex(of: ".")
        let suffix = dot.map { String(cleaned[$0...]) } ?? ""
        let keep = suffix.count <= 6 ? suffix : ""
        return String(cleaned.prefix(15 - keep.count)) + keep
    }

    /// What a Mac file imports as: plain text (a .txt, .pas or .text file with no NUL bytes) becomes
    /// a text file named NAME.TEXT; anything else is copied as it is, Code or Text by its suffix, else Data.
    static func importable(fileName: String, bytes: [UInt8]) -> (name: String, kind: Int, data: [UInt8]) {
        let url = URL(fileURLWithPath: fileName)
        if (["txt", "pas", "text"].contains(url.pathExtension.lowercased()) && !bytes.contains(0)) {
            let base = nameFromFileName(url.deletingPathExtension().lastPathComponent)
            return (String(base.prefix(10)) + ".TEXT", 3, textFile(String(decoding: bytes, as: UTF8.self)))
        }
        let name = nameFromFileName(fileName)
        return (name, name.hasSuffix(".CODE") ? 2 : (name.hasSuffix(".TEXT") ? 3 : 5), bytes)
    }

    /// Plain text as a p-System text file: a two-block header for the Editor (zeros), then 1K
    /// pages of whole lines, each ending in >0D, leading spaces as >10 and 32 + their count, the
    /// rest of each page NULs.
    static func textFile(_ text: String) -> [UInt8] {
        var file = [UInt8](repeating: 0, count: 1024)
        var page: [UInt8] = []
        func endPage() {
            file += page + [UInt8](repeating: 0, count: 1024 - page.count)
            page = []
        }
        var lines = text.replacingOccurrences(of: "\r\n", with: "\n").replacingOccurrences(of: "\r", with: "\n")
            .split(separator: "\n", omittingEmptySubsequences: false)
        if (lines.last?.isEmpty == true) {
            lines.removeLast()
        }
        for line in lines {
            var characters: [UInt8] = []
            for scalar in line.unicodeScalars {
                if (scalar == "\t") {
                    characters += [UInt8](repeating: 0x20, count: 8 - characters.count % 8)
                } else {
                    characters.append(scalar.value >= 0x20 && scalar.value < 0x7f ? UInt8(scalar.value) : 0x3f)
                }
            }
            let indent = min(characters.prefix { $0 == 0x20 }.count, 0xff - 32)
            var bytes: [UInt8] = indent > 0 ? [0x10, UInt8(32 + indent)] : []
            bytes += characters.dropFirst(indent).prefix(1020)
            bytes.append(0x0d)
            // A page keeps at least one NUL after its last line
            if (page.count + bytes.count > 1023) {
                endPage()
            }
            page += bytes
        }
        endPage()
        return file
    }

    /// A date word for `date`: year (7 bits), day (5), month (4)
    static func dateWord(_ date: Date) -> Int {
        let parts = Calendar(identifier: .gregorian).dateComponents([.year, .month, .day], from: date)
        return (((parts.year ?? 2000) % 100) << 9) | ((parts.day ?? 1) << 4) | (parts.month ?? 1)
    }

    /// Imports `data` as `name` (upper case) of directory type `kind`, in the first free run of
    /// blocks that holds it. With `replacing`, a file of that name is deleted first.
    static func importFile(_ data: [UInt8], name: String, kind: Int, disk: TISectorReader, replacing: Bool,
                           date: Date = Date()) throws -> TIDiskWriter.Changes {
        let name = name.uppercased()
        guard isValidName(name) else {
            throw TIDiskWriteError(message: "\"\(name)\" isn't a valid p-System file name (1 to 15 characters, without spaces or $ = ? , :).")
        }
        var directory = try readDirectory(disk)
        if let existing = index(named: name, in: directory) {
            guard replacing else { throw TIDiskWriteError(message: "The volume already has a file named \(name).") }
            removeEntry(existing, from: &directory)
        }
        let count = u16(directory, 16)
        guard count < maxFiles else { throw TIDiskWriteError(message: "The directory is full (\(maxFiles) files).") }
        let blocks = max(1, (data.count + blockSize - 1) / blockSize)
        let totalBlocks = min(u16(directory, 14), disk.sectorCount / 2)
        // The entries are in disk order: take the first gap that's big enough
        var previousEnd = u16(directory, 2)
        var slot: Int? = nil
        for i in 1...(count + 1) {
            let next = i <= count ? u16(directory, i * entrySize) : totalBlocks
            if (next - previousEnd >= blocks) {
                slot = i
                break
            }
            if (i <= count) {
                previousEnd = u16(directory, i * entrySize + 2)
            }
        }
        guard let slot = slot else {
            throw TIDiskWriteError(message: "The volume has no run of \(blocks) free block\(blocks == 1 ? "" : "s") (the Filer's K(runch joins free space).")
        }
        let start = previousEnd
        let at = slot * entrySize
        let end = (count + 1) * entrySize
        directory.replaceSubrange(at..<(end + entrySize), with: [UInt8](repeating: 0, count: entrySize) + directory[at..<end])
        put16(&directory, at, start)
        put16(&directory, at + 2, start + blocks)
        put16(&directory, at + 4, kind)
        let nameBytes = Array(name.utf8)
        directory.replaceSubrange((at + 6)..<(at + 22), with: [UInt8(nameBytes.count)] + nameBytes
                                  + [UInt8](repeating: 0, count: 15 - nameBytes.count))
        put16(&directory, at + 22, data.count - (blocks - 1) * blockSize)
        put16(&directory, at + 24, dateWord(date))
        put16(&directory, 16, count + 1)
        let padded = data + [UInt8](repeating: 0, count: blocks * blockSize - data.count)
        let dataChanges: TIDiskWriter.Changes = (0..<(blocks * 2)).map { (start * 2 + $0, Array(padded[($0 * 256)..<(($0 + 1) * 256)])) }
        return dataChanges + directoryChanges(directory)
    }

    /// Deletes `file`: its entry leaves the directory, which frees its blocks.
    static func deleteFile(_ file: TIDiskFile, disk: TISectorReader) throws -> TIDiskWriter.Changes {
        var directory = try readDirectory(disk)
        removeEntry(try index(of: file, in: directory), from: &directory)
        return directoryChanges(directory)
    }

    /// Renames `file` to `name` (upper case).
    static func renameFile(_ file: TIDiskFile, to name: String, disk: TISectorReader) throws -> TIDiskWriter.Changes {
        let name = name.uppercased()
        guard isValidName(name) else {
            throw TIDiskWriteError(message: "\"\(name)\" isn't a valid p-System file name (1 to 15 characters, without spaces or $ = ? , :).")
        }
        var directory = try readDirectory(disk)
        let i = try index(of: file, in: directory)
        if let other = index(named: name, in: directory), other != i {
            throw TIDiskWriteError(message: "The volume already has a file named \(name).")
        }
        let nameBytes = Array(name.utf8)
        directory.replaceSubrange((i * entrySize + 6)..<(i * entrySize + 22), with: [UInt8(nameBytes.count)] + nameBytes
                                  + [UInt8](repeating: 0, count: 15 - nameBytes.count))
        return directoryChanges(directory)
    }

    private static func u16(_ bytes: [UInt8], _ offset: Int) -> Int {
        return TIDiskCatalog.u16(bytes, offset)
    }

    private static func put16(_ bytes: inout [UInt8], _ offset: Int, _ value: Int) {
        bytes[offset] = UInt8((value >> 8) & 0xff)
        bytes[offset + 1] = UInt8(value & 0xff)
    }

    /// Blocks 2-5, checked as `read` checks them
    private static func readDirectory(_ disk: TISectorReader) throws -> [UInt8] {
        guard read(disk) != nil else { throw TIDiskWriteError(message: "The disk has no p-System directory.") }
        var directory: [UInt8] = []
        for sector in 4..<12 {
            guard let bytes = disk.readSector(sector), bytes.count == 256 else {
                throw TIDiskWriteError(message: "Sector \(sector) can't be read.")
            }
            directory += bytes
        }
        return directory
    }

    /// The directory's eight sectors, written to blocks 6-9 too when the volume keeps a duplicate there
    private static func directoryChanges(_ directory: [UInt8]) -> TIDiskWriter.Changes {
        let firsts = u16(directory, 2) == 10 ? [4, 12] : [4]
        return firsts.flatMap { first in (0..<8).map { (first + $0, Array(directory[($0 * 256)..<(($0 + 1) * 256)])) } }
    }

    private static func index(named name: String, in directory: [UInt8]) -> Int? {
        let count = u16(directory, 16)
        guard count > 0 else { return nil }
        return (1...count).first { i in
            let at = i * entrySize + 6
            let length = min(Int(directory[at]), 15)
            return String(decoding: directory[(at + 1)..<(at + 1 + length)], as: UTF8.self).uppercased() == name
        }
    }

    /// The entry of `file`, found by its first block (names may differ in case)
    private static func index(of file: TIDiskFile, in directory: [UInt8]) throws -> Int {
        let count = u16(directory, 16)
        guard count > 0, let start = file.dataSectors.first.map({ $0 / 2 }),
              let i = (1...count).first(where: { u16(directory, $0 * entrySize) == start }) else {
            throw TIDiskWriteError(message: "\(file.name) isn't in the directory any more.")
        }
        return i
    }

    /// Removes entry `i`, moving the later ones up
    private static func removeEntry(_ i: Int, from directory: inout [UInt8]) {
        let count = u16(directory, 16)
        let end = (count + 1) * entrySize
        directory.replaceSubrange((i * entrySize)..<end, with: directory[((i + 1) * entrySize)..<end] + [UInt8](repeating: 0, count: entrySize))
        put16(&directory, 16, count - 1)
    }
}
