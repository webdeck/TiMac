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
