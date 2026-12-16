//
//  TISectorDecoder.swift
//  TiMac
//
//  Splits a logical sector into the fields of the TI-99 file system structure it holds: volume
//  information blocks, file descriptor indexes and records, HFDC directory descriptor records,
//  allocation maps, and file data split into records. Used by the Disk Explorer's Sectors tab.
//  The HFDC layouts follow TIImageTool (Michael Zapf), checked against real hard disk images.
//

import Foundation


/// What a field is, which picks its color.
enum TISectorFieldKind: Int {
    case name, signature, number, flags, date, pointer, bitmap, record, length, unused
}


/// A run of bytes in a sector, and what it means.
struct TISectorField: Identifiable, Equatable {
    let id: Int
    let offset: Int
    let length: Int
    let name: String
    let value: String
    let kind: TISectorFieldKind
    /// The sector this field points at
    let link: Int?
    /// Show the field's bytes as hex and ASCII under its value
    let showsRaw: Bool
    let hex: String
    let ascii: String

    var range: Range<Int> { return offset..<(offset + length) }

    /// ">1C" or ">1C->1F"
    var offsetText: String {
        return (length == 1) ? String(format: ">%02X", offset) : String(format: ">%02X->%02X", offset, offset + length - 1)
    }
}


/// A sector's role and its fields.
struct TISectorDescription: Equatable {
    var title = ""
    var fields: [TISectorField] = []

    /// The field each byte belongs to (-1 for none)
    var fieldOfByte: [Int] {
        var result = [Int](repeating: -1, count: 256)
        for (i, field) in fields.enumerated() {
            for offset in field.range where offset < 256 {
                result[offset] = i
            }
        }
        return result
    }
}


enum TISectorDecoder {

    /// Describes a 256-byte sector from the role the disk map gives it. Always decodes `bytes`,
    /// so unsaved edits show at once.
    static func describe(sector: Int, bytes: [UInt8], map: TIDiskMap?) -> TISectorDescription {
        guard bytes.count == 256 else {
            return TISectorDescription(title: bytes.isEmpty ? "" : "Not a 256-byte sector")
        }
        guard let map = map else {
            return TISectorDescription(title: "No TI-99 file system found")
        }
        var builder = Builder(bytes: bytes)
        let title: String
        switch (map.role(of: sector)) {
        case .vib?:
            if (map.isHardDisk) {
                title = "Volume information block and root directory"
                hardDiskVolume(&builder, map: map)
            } else {
                title = "Volume information block"
                floppyVolume(&builder, map: map)
            }
        case .fdir(let directory)?:
            let path = map.directories[directory].path
            title = "File descriptor index" + (path.isEmpty ? " of the root directory" : " of \(path)")
            fileDirectory(&builder, map: map)
        case .ddr(let directory)?:
            title = "Directory descriptor record of \(map.directories[directory].path)"
            hardDiskDirectory(&builder, map: map)
        case .fdr(let file, let part)?:
            let name = "\(map.fullName(file)) (\(map.files[file].type))"
            title = (part == 0) ? "File descriptor record of \(name)"
                : "Continuation FDR \(part) of \(map.files[file].continuationFDRs.count) of \(name)"
            descriptorRecord(&builder, map: map, file: file, part: part)
        case .allocationMap(let first, let last)?:
            title = "Allocation map: AUs \(first)-\(last)"
            allocationMap(&builder, firstAU: first, lastAU: last, map: map)
        case .data(let file, let index)?:
            let info = map.files[file]
            title = "Data sector \(index + 1) of \(info.dataSectors.count) of \(map.fullName(file)) (\(info.type))"
            fileData(&builder, file: info, index: index)
        case .pSystem(let name)?:
            title = name
            builder.add(0, 256, "Contents", allZero(bytes) ? "zeros" : "", .unused, raw: true)
        case .free?:
            title = "Free: not allocated in the allocation map"
            builder.add(0, 256, "Unallocated", allZero(bytes) ? "zeros" : "leftover bytes", .unused)
        case nil:
            if (map.isHardDisk && sector % map.auSize != 0), let role = map.roles[sector - sector % map.auSize],
               case .fdr = role {
                title = "Unused rest of an FDR's allocation unit"
            } else if (map.isHardDisk && sector % map.auSize != 0), let role = map.roles[sector - sector % map.auSize],
                      case .ddr = role {
                title = "Unused rest of a DDR's allocation unit"
            } else if (map.isHardDisk && sector % map.auSize != 0), let role = map.roles[sector - sector % map.auSize],
                      case .fdir = role {
                title = "Unused rest of an FDIR's allocation unit"
            } else {
                title = "Allocated, but not part of any file found"
            }
            builder.add(0, 256, "Contents", allZero(bytes) ? "zeros" : "", .unused, raw: false)
        }
        return TISectorDescription(title: title, fields: builder.finish())
    }

    // MARK: Building fields

    struct Builder {
        let bytes: [UInt8]
        var fields: [TISectorField] = []

        func u16(_ offset: Int) -> Int {
            return (Int(bytes[offset]) << 8) | Int(bytes[offset + 1])
        }

        mutating func add(_ offset: Int, _ length: Int, _ name: String, _ value: String, _ kind: TISectorFieldKind,
                          link: Int? = nil, raw: Bool = false) {
            let end = min(256, offset + length)
            guard offset >= 0, offset < end else { return }
            let slice = bytes[offset..<end]
            fields.append(TISectorField(id: fields.count, offset: offset, length: end - offset, name: name, value: value,
                                        kind: kind, link: link, showsRaw: raw,
                                        hex: slice.map { String(format: "%02X", $0) }.joined(separator: " "),
                                        ascii: TISectorDecoder.ascii(slice)))
        }

        mutating func number(_ offset: Int, _ name: String, word: Bool = true, suffix: String = "") {
            let value = word ? u16(offset) : Int(bytes[offset])
            add(offset, word ? 2 : 1, name, "\(value)" + (word ? String(format: " (>%04X)", value) : "") + suffix, .number)
        }

        mutating func text(_ offset: Int, _ length: Int, _ name: String, kind: TISectorFieldKind = .name) {
            add(offset, length, name, "\"\(TISectorDecoder.ascii(bytes[offset..<(offset + length)]))\"", kind)
        }

        /// Fills the gaps between fields with unused fields, and sorts them by offset.
        mutating func finish() -> [TISectorField] {
            var covered = [Bool](repeating: false, count: 256)
            for field in fields {
                for offset in field.range {
                    covered[offset] = true
                }
            }
            var offset = 0
            while (offset < 256) {
                guard !covered[offset] else {
                    offset += 1
                    continue
                }
                var end = offset
                while (end < 256 && !covered[end]) {
                    end += 1
                }
                let zero = bytes[offset..<end].allSatisfy { $0 == 0 }
                add(offset, end - offset, zero ? "Unused" : "Reserved", zero ? "zeros" : "", .unused, raw: !zero && end - offset <= 32)
                offset = end
            }
            let sorted = fields.sorted { $0.offset < $1.offset }
            return sorted.enumerated().map { i, field in
                TISectorField(id: i, offset: field.offset, length: field.length, name: field.name, value: field.value,
                              kind: field.kind, link: field.link, showsRaw: field.showsRaw, hex: field.hex, ascii: field.ascii)
            }
        }
    }

    static func ascii<S: Sequence>(_ bytes: S) -> String where S.Element == UInt8 {
        return String(bytes.map { ($0 >= 0x20 && $0 < 0x7f) ? Character(UnicodeScalar($0)) : "." })
    }

    private static func allZero(_ bytes: [UInt8]) -> Bool {
        return bytes.allSatisfy { $0 == 0 }
    }

    /// HFDC time and date words: hhhhhmmm mmmsssss (seconds / 2), yyyyyyym mmmddddd.
    private static func date(_ b: Builder, _ offset: Int) -> String {
        let time = b.u16(offset), day = b.u16(offset + 2)
        if (time == 0 && day == 0) {
            return "none"
        }
        let year = day >> 9
        return String(format: "%04d-%02d-%02d %02d:%02d:%02d", year + (year < 50 ? 2000 : 1900), (day >> 5) & 0x0f, day & 0x1f,
                      time >> 11, (time >> 5) & 0x3f, (time & 0x1f) * 2)
    }

    private static func fileName(_ map: TIDiskMap, fdr sector: Int) -> String {
        return map.file(atFDR: sector).map { map.fullName($0) } ?? "not a file found in the catalog"
    }

    private static func directoryName(_ map: TIDiskMap, ddr sector: Int) -> String {
        return map.directory(atDDR: sector).map { map.directories[$0].path } ?? "not a directory found in the catalog"
    }

    // MARK: Volume and directories

    private static func floppyVolume(_ b: inout Builder, map: TIDiskMap) {
        b.text(0, 10, "Volume name")
        let total = b.u16(0x0a)
        b.number(0x0a, "Total sectors")
        b.number(0x0c, "Sectors per track", word: false)
        b.text(0x0d, 3, "Signature", kind: .signature)
        let protection = b.bytes[0x10]
        b.add(0x10, 1, "Protection", protection == 0x50 ? "\"P\": protected (copy protection flag)" : String(format: ">%02X: not protected", protection), .flags)
        b.number(0x11, "Tracks per side", word: false)
        b.number(0x12, "Sides", word: false)
        let density = b.bytes[0x13]
        let densityText = [0: "single (old DSR)", 1: "single", 2: "double", 3: "double, 18 sectors", 4: "high"][Int(density)] ?? "unknown"
        b.add(0x13, 1, "Density", "\(density): \(densityText)", .number)
        // Subdirectories (CorComp/Myarc floppy DSRs): three entries of a name and an FDIR sector
        for i in 0..<3 {
            let offset = 0x14 + i * 12
            if (b.bytes[offset..<(offset + 12)].contains { $0 != 0 }) {
                b.text(offset, 10, "Subdirectory \(i + 1) name")
                let pointer = b.u16(offset + 10)
                b.add(offset + 10, 2, "Subdirectory \(i + 1) FDIR", "sector \(pointer)", .pointer, link: pointer)
            }
        }
        // Allocation bitmap from >38: one bit per sector, least significant bit first
        let bitmapBytes = min(200, (max(total, 1) + 7) / 8)
        var offset = 0
        while (offset < bitmapBytes) {
            let length = min(8, bitmapBytes - offset)
            let first = offset * 8, last = min(total, (offset + length) * 8) - 1
            var used = 0
            for byte in b.bytes[(0x38 + offset)..<(0x38 + offset + length)] {
                used += byte.nonzeroBitCount
            }
            b.add(0x38 + offset, length, "Bitmap: sectors \(first)-\(last)", "\(used) of \(last - first + 1) used", .bitmap)
            offset += length
        }
    }

    private static func hardDiskVolume(_ b: inout Builder, map: TIDiskMap) {
        b.text(0, 10, "Volume name")
        b.number(0x0a, "Total AUs")
        b.number(0x0c, "Sectors per track", word: false)
        b.number(0x0d, "Reserved AUs", word: false)
        b.number(0x0e, "Step speed", word: false)
        b.add(0x0f, 1, "Reduced write current", "cylinder \(Int(b.bytes[0x0f]) * 8)", .number)
        let geometry = b.bytes[0x10]
        b.add(0x10, 1, "AU size and heads", "\(Int(geometry >> 4) + 1) sectors per AU, \(Int(geometry & 0x0f) + 1) heads", .flags)
        let precomp = b.bytes[0x11]
        b.add(0x11, 1, "Buffered step and precompensation",
              "\((precomp & 0x80) != 0 ? "buffered step, " : "")write precompensation from cylinder \(Int(precomp & 0x7f) * 16)", .flags)
        b.add(0x12, 4, "Created", date(b, 0x12), .date)
        directoryTail(&b, map: map, isVolume: true)
    }

    private static func hardDiskDirectory(_ b: inout Builder, map: TIDiskMap) {
        b.text(0, 10, "Directory name")
        b.number(0x0a, "Total AUs")
        b.text(0x0d, 3, "Signature", kind: .signature)
        b.add(0x12, 4, "Created", date(b, 0x12), .date)
        directoryTail(&b, map: map, isVolume: false)
    }

    /// The fields the VIB and a DDR share from >16.
    private static func directoryTail(_ b: inout Builder, map: TIDiskMap, isVolume: Bool) {
        let auSize = map.auSize
        b.number(0x16, "Files", word: false)
        let count = Int(b.bytes[0x17])
        b.number(0x17, "Subdirectories", word: false)
        let fdir = b.u16(0x18)
        b.add(0x18, 2, "File descriptor index", "AU \(fdir), sector \(fdir * auSize)", .pointer, link: fdir * auSize)
        let other = b.u16(0x1a)
        if (isVolume) {
            b.add(0x1a, 2, "DSK1 emulation file", other == 0 ? "none" : "AU \(other), sector \(other * auSize)", .pointer,
                  link: other == 0 ? nil : other * auSize)
        } else {
            b.add(0x1a, 2, "Parent directory", other == 0 ? "the root (sector 0)" : "AU \(other), sector \(other * auSize): \(directoryName(map, ddr: other * auSize))",
                  .pointer, link: other * auSize)
        }
        for i in 0..<min(count, 114) {
            let pointer = b.u16(0x1c + i * 2)
            b.add(0x1c + i * 2, 2, "Subdirectory \(i + 1)", "AU \(pointer), sector \(pointer * auSize): \(directoryName(map, ddr: pointer * auSize))",
                  .pointer, link: pointer * auSize)
        }
    }

    /// A file descriptor index: FDR pointers (sectors on a floppy, AUs on a hard disk).
    private static func fileDirectory(_ b: inout Builder, map: TIDiskMap) {
        for i in 0..<127 {
            let pointer = b.u16(i * 2)
            if (pointer == 0) {
                break
            }
            let sector = pointer * map.auSize
            let location = map.isHardDisk ? "AU \(pointer), sector \(sector)" : "sector \(sector)"
            b.add(i * 2, 2, "File \(i + 1)", "\(location): \(fileName(map, fdr: sector))", .pointer, link: sector)
        }
    }

    private static func allocationMap(_ b: inout Builder, firstAU: Int, lastAU: Int, map: TIDiskMap) {
        let count = lastAU - firstAU + 1
        let bytes = (count + 7) / 8
        var offset = 0
        while (offset < bytes) {
            let length = min(8, bytes - offset)
            let first = firstAU + offset * 8, last = min(lastAU, firstAU + (offset + length) * 8 - 1)
            var used = 0
            for byte in b.bytes[offset..<(offset + length)] {
                used += byte.nonzeroBitCount
            }
            b.add(offset, length, "AUs \(first)-\(last)", "\(used) of \(last - first + 1) used (sectors \(first * map.auSize)-\((last + 1) * map.auSize - 1))", .bitmap)
            offset += length
        }
    }

    // MARK: File descriptor records

    static func flagsText(_ flags: UInt8) -> String {
        var parts: [String] = []
        if ((flags & 0x01) != 0) {
            parts.append("PROGRAM")
        } else {
            parts.append((flags & 0x02) != 0 ? "INT" : "DIS")
            parts.append((flags & 0x80) != 0 ? "VAR" : "FIX")
        }
        if ((flags & 0x08) != 0) {
            parts.append("protected")
        }
        if ((flags & 0x10) != 0) {
            parts.append("modified")
        }
        if ((flags & 0x20) != 0) {
            parts.append("emulated")
        }
        return String(format: ">%02X: ", flags) + parts.joined(separator: ", ")
    }

    private static func descriptorRecord(_ b: inout Builder, map: TIDiskMap, file: Int, part: Int) {
        let flags = b.bytes[0x0c]
        let isHardDisk = TIDiskCatalog.isHardDiskFDR(b.bytes)
        b.text(0, 10, "File name")
        if (isHardDisk || b.u16(0x0a) != 0) {
            b.number(0x0a, "Extended record length")
        }
        b.add(0x0c, 1, "Status flags", flagsText(flags), .flags)
        b.number(0x0d, "Records per sector", word: false)
        if (part > 0) {
            // A continuation FDR holds the file AU its clusters start at, where the first holds the size
            let offset = b.u16(0x0e)
            b.add(0x0e, 2, "First file AU in this FDR", "\(offset) (file sectors from \(offset * map.auSize + 1))", .number)
        } else {
            b.number(0x0e, "Sectors allocated")
        }
        let eof = b.bytes[0x10]
        b.add(0x10, 1, "End of file offset", eof == 0 ? "0 (last sector is full)" : "\(eof) bytes in the last sector", .number)
        b.number(0x11, "Record length", word: false)
        let level3 = Int(b.bytes[0x12]) | (Int(b.bytes[0x13]) << 8)
        let isVariable = (flags & 0x81) == 0x80
        b.add(0x12, 2, isVariable ? "Sectors used (level 3)" : "Records (level 3)", "\(level3) (little-endian)", .number)
        if (isHardDisk || b.bytes[0x14..<0x1c].contains { $0 != 0 }) {
            b.add(0x14, 4, "Created", date(b, 0x14), .date)
            b.add(0x18, 4, "Updated", date(b, 0x18), .date)
        }
        if (isHardDisk) {
            hardDiskChain(&b, map: map, file: file, part: part)
        } else {
            floppyChain(&b)
        }
    }

    private static func floppyChain(_ b: inout Builder) {
        let count = b.u16(0x0e)
        var offset = 0x1c
        var next = 0
        var cluster = 1
        while (offset + 2 < 256) {
            let start = Int(b.bytes[offset]) | (Int(b.bytes[offset + 1] & 0x0f) << 8)
            let last = (Int(b.bytes[offset + 1]) >> 4) | (Int(b.bytes[offset + 2]) << 4)
            if (start == 0 && last == 0) {
                break
            }
            let length = last - next + 1
            let value = (length > 0)
                ? "sectors \(start)-\(start + length - 1) (file sectors \(next + 1)-\(last + 1))"
                : "start \(start), last file offset \(last): out of order"
            b.add(offset, 3, "Cluster \(cluster)", value, .pointer, link: start)
            next = last + 1
            offset += 3
            cluster += 1
            if (next >= count) {
                break
            }
        }
    }

    private static func hardDiskChain(_ b: inout Builder, map: TIDiskMap, file: Int, part: Int) {
        let auSize = map.auSize
        b.text(0x1c, 2, "Signature", kind: .signature)
        // The FDRs' sectors come from the catalog's chain: an AU can hold several of a file's FDRs
        let info = map.files[file]
        let fdrs = [info.fdrSector] + info.continuationFDRs
        let previous = b.u16(0x1e), next = b.u16(0x20)
        let previousSector = (part > 0 && part - 1 < fdrs.count) ? fdrs[part - 1] : previous * auSize
        let nextSector = (part + 1 < fdrs.count) ? fdrs[part + 1] : next * auSize
        b.add(0x1e, 2, "Previous FDR", previous == 0 ? "none" : "AU \(previous), sector \(previousSector)", .pointer,
              link: previous == 0 ? nil : previousSector)
        b.add(0x20, 2, "Next FDR", next == 0 ? "none" : "AU \(next), sector \(nextSector)"
                + ((part + 1 < fdrs.count) ? "" : " (not found)"), .pointer,
              link: next == 0 ? nil : nextSector)
        b.number(0x22, "AUs in this FDR")
        let fdir = b.u16(0x24)
        b.add(0x24, 2, "File descriptor index", "AU \(fdir), sector \(fdir * auSize)", .pointer, link: fdir * auSize)
        let extended = b.u16(0x26)
        b.add(0x26, 2, "Extended information", String(format: ">%04X: ", extended)
                + "sectors +\(extended >> 12) × 65536, VAR sectors +\((extended >> 8) & 0x0f) × 65536, "
                + "previous FDR at sector \((extended >> 4) & 0x0f) of its AU, next at \(extended & 0x0f)", .number)

        // Where each cluster falls in the file, found in the file's data chain (which spans all its FDRs)
        let chain = map.files[file].dataSectors
        var offset = 0x28
        var cluster = 1
        while (offset + 3 < 256) {
            let start = b.u16(offset), end = b.u16(offset + 2)
            if (start == 0) {
                break
            }
            let sectors = (end >= start) ? (end - start + 1) * auSize : 0
            var value = "AUs \(start)-\(end), sectors \(start * auSize)-\((end + 1) * auSize - 1)"
            if (sectors > 0), let first = chain.firstIndex(of: start * auSize) {
                value += " (file sectors \(first + 1)-\(min(chain.count, first + sectors)))"
            }
            b.add(offset, 4, "Cluster \(cluster)", value, .pointer, link: start * auSize)
            offset += 4
            cluster += 1
        }
    }

    // MARK: File data

    private static func fileData(_ b: inout Builder, file: TIDiskFile, index: Int) {
        if let pSystem = file.pSystem {
            b.add(0, 256, "\(pSystem.typeName), block \(index / 2 + 1) of \(pSystem.blocks)", "", .record, raw: true)
        }
        let fdr = file.fdr
        guard fdr.count == 256 else { return }
        let flags = fdr[0x0c]
        let isLast = (index == file.dataSectors.count - 1)
        if ((flags & 0x01) != 0) {
            programData(&b, file: file, index: index, isLast: isLast)
            return
        }
        let isInternal = (flags & 0x02) != 0
        let recordLength = Int(fdr[0x11])
        if ((flags & 0x80) != 0) {
            // Variable: a length byte, then the record, until >FF; the EOF offset bounds the last sector
            let eof = Int(fdr[0x10])
            let limit = (isLast && eof != 0) ? eof : 256
            var offset = 0
            var record = 1
            while (offset < limit) {
                let length = Int(b.bytes[offset])
                if (length == 0xff) {
                    b.add(offset, 1, "End of sector", ">FF", .length)
                    break
                }
                guard offset + 1 + length <= 256 else {
                    b.add(offset, 256 - offset, "Record \(record)", "length \(length) runs past the sector", .record, raw: true)
                    break
                }
                b.add(offset, 1 + length, "Record \(record) (\(length) bytes)",
                      decodeRecord(b.bytes, offset + 1, length, isInternal: isInternal), .record, raw: true)
                offset += 1 + length
                record += 1
            }
            if (limit < 256 && offset >= limit) {
                b.add(limit, 256 - limit, "Past the end of file", "", .unused)
            }
        } else {
            // Fixed: records per sector × record length
            guard recordLength > 0 else { return }
            let perSector = (fdr[0x0d] != 0) ? Int(fdr[0x0d]) : max(1, 256 / recordLength)
            let totalRecords = Int(fdr[0x12]) | (Int(fdr[0x13]) << 8)
            for i in 0..<perSector {
                let number = index * perSector + i
                let offset = i * recordLength
                if (offset + recordLength > 256 || (totalRecords > 0 && number >= totalRecords)) {
                    break
                }
                b.add(offset, recordLength, "Record \(number)",
                      decodeRecord(b.bytes, offset, recordLength, isInternal: isInternal), .record, raw: true)
            }
        }
    }

    /// A DIS record as text; an INT record as its items: numbers (8 bytes, radix 100) and strings.
    static func decodeRecord(_ bytes: [UInt8], _ offset: Int, _ length: Int, isInternal: Bool) -> String {
        let slice = Array(bytes[offset..<min(256, offset + length)])
        guard isInternal else {
            return "\"\(ascii(slice))\""
        }
        var items: [String] = []
        var i = 0
        while (i < slice.count) {
            let itemLength = Int(slice[i])
            if (i + 1 + itemLength > slice.count) {
                if (slice[i...].allSatisfy { $0 == 0 }) {
                    break
                }
                items.append("(\(slice.count - i) stray bytes)")
                break
            }
            let item = Array(slice[(i + 1)..<(i + 1 + itemLength)])
            // 8 bytes may be a number or an 8-character string; a number almost always has a byte
            // below >20 (its exponent or a small digit), so all-printable items are taken as text
            if (itemLength == 8), !item.allSatisfy({ $0 >= 0x20 && $0 < 0x7f }), let number = radix100(item) {
                items.append(number)
            } else {
                items.append("\"\(ascii(item))\"")
            }
            i += 1 + itemLength
        }
        return items.isEmpty ? "(empty)" : items.joined(separator: ", ")
    }

    /// A TI radix-100 floating point number, or nil if the bytes aren't one.
    static func radix100(_ item: [UInt8]) -> String? {
        guard item.count == 8 else { return nil }
        var b = item
        if (b[0] == 0 && b[1] == 0) {
            return "0"
        }
        var negative = false
        if ((b[0] & 0x80) != 0) {
            // Negative: the first word is negated
            let word = (~((UInt16(b[0]) << 8) | UInt16(b[1])) &+ 1)
            b[0] = UInt8(word >> 8)
            b[1] = UInt8(word & 0xff)
            negative = true
        }
        guard b[1] >= 1, b[1...].allSatisfy({ $0 < 100 }) else {
            return nil
        }
        let exponent = Int(b[0]) - 0x40
        var value = 0.0
        for i in 1..<8 {
            value += Double(b[i]) * pow(100.0, Double(exponent - (i - 1)))
        }
        return String(format: "%.14g", negative ? -value : value).uppercased()
    }

    /// The 8 radix-100 bytes of a decimal number (`-1.5`, `3E-7`), rounded to the 7 mantissa bytes
    /// as TI does, or nil if it isn't one or is out of range (about 1E-128 to 9.99E127). Works on
    /// the decimal digits, not a Double, so what's typed isn't changed in the last digit.
    static func radix100Bytes(_ text: String) -> [UInt8]? {
        var s = Substring(text.trimmingCharacters(in: .whitespaces).uppercased())
        let negative = s.hasPrefix("-")
        if (negative || s.hasPrefix("+")) {
            s = s.dropFirst()
        }
        var exponent = 0
        if let e = s.firstIndex(of: "E") {
            guard let value = Int(s[s.index(after: e)...]) else { return nil }
            exponent = value
            s = s[..<e]
        }
        let parts = s.split(separator: ".", omittingEmptySubsequences: false)
        guard parts.count <= 2, !s.isEmpty, s != ".", s.allSatisfy({ $0.isNumber || $0 == "." }) else { return nil }
        var digits = (parts[0] + (parts.count == 2 ? parts[1] : "")).map { Int($0.asciiValue! - 48) }
        // Digits before the decimal point
        var integerDigits = parts[0].count + exponent
        while (digits.first == 0) {
            digits.removeFirst()
            integerDigits -= 1
        }
        if (digits.isEmpty) {
            return [UInt8](repeating: 0, count: 8)
        }
        // Radix-100 digits pair up from the decimal point: an odd count before it gets a leading 0
        if (integerDigits % 2 != 0) {
            digits.insert(0, at: 0)
            integerDigits += 1
        }
        if (digits.count > 14) {
            let roundUp = digits[14] >= 5
            digits = Array(digits[..<14])
            var i = 13
            while (roundUp && i >= 0) {
                digits[i] += 1
                if (digits[i] < 10) { break }
                digits[i] = 0
                i -= 1
            }
            if (roundUp && i < 0) {
                // 99.99... rounded up to 100: one more digit, so the leading pad changes
                digits = [0, 1] + [Int](repeating: 0, count: 12)
                integerDigits += 2
            }
        }
        digits += [Int](repeating: 0, count: 14 - digits.count)
        let radixExponent = integerDigits / 2 - 1
        guard radixExponent >= -64 && radixExponent <= 63 else { return nil }
        var bytes = [UInt8(radixExponent + 64)] + (0..<7).map { UInt8(digits[$0 * 2] * 10 + digits[$0 * 2 + 1]) }
        if (negative) {
            // Negative: the first word is negated
            let word = ~(UInt16(bytes[0]) << 8 | UInt16(bytes[1])) &+ 1
            bytes[0] = UInt8(word >> 8)
            bytes[1] = UInt8(word & 0xff)
        }
        return bytes
    }

    /// PROGRAM files: the image offset, and the first sector's header when it looks like one.
    private static func programData(_ b: inout Builder, file: TIDiskFile, index: Int, isLast: Bool) {
        let imageOffset = index * 256
        var start = 0
        if (index == 0) {
            let first = b.u16(0), second = b.u16(2), third = b.u16(4)
            let size = (file.dataSectors.count) * 256
            if ((first == 0 || first == 0xffff) && second >= 6 && second <= max(size, 0x2000)) {
                // Editor/Assembler memory image (option 5)
                b.add(0, 2, "More files flag", first == 0 ? ">0000: last file" : ">FFFF: another file follows", .flags)
                b.add(2, 2, "Image length", "\(second) bytes (>\(String(format: "%04X", second)))", .length)
                b.add(4, 2, "Load address", String(format: ">%04X", third), .pointer)
                start = 6
            } else if (first == (second ^ third) && second != 0 && third != 0) {
                // TI BASIC or Extended BASIC program
                b.add(0, 2, "Check word", String(format: ">%04X (line table end XOR start)", first), .flags)
                b.add(2, 2, "Line table end", String(format: ">%04X", second), .pointer)
                b.add(4, 2, "Line table start", String(format: ">%04X", third), .pointer)
                b.add(6, 2, "Top of memory", String(format: ">%04X", b.u16(6)), .pointer)
                start = 8
            }
        }
        let eof = Int(file.fdr[0x10])
        let end = (isLast && eof != 0) ? eof : 256
        if (end > start) {
            b.add(start, end - start, "Program image",
                  String(format: "image bytes >%04X->%04X", imageOffset + start, imageOffset + end - 1), .record)
        }
        if (end < 256) {
            b.add(end, 256 - end, "Past the end of file", "", .unused)
        }
    }
}
