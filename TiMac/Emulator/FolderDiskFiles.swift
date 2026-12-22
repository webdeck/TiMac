//
//  FolderDiskFiles.swift
//  TiMac
//
//  Folder disks (docs/folder-disks.md): Mac files as TI files and back, their names, and the empty
//  disks they go on. Names and text conversion follow the TIPI, as tools/tipi-to-chd.py does.
//

import Foundation


/// How a Mac file holds a TI file.
enum FolderFileFormat: Equatable {
    case tifiles
    case v9t9
    /// BASIC source, a program on the TI
    case basic
    /// Lines of text, DIS/VAR 80 on the TI
    case text
    /// Anything else, DIS/FIX 128 on the TI
    case raw
}


enum FolderDiskFiles {
    static let textExtensions: Set<String> = ["txt", "cmd", "a99", "b99", "bas", "xb", "tb"]
    static let basicExtensions: Set<String> = ["bas", "xb", "b99"]
    /// The most data sectors a descriptor record's 16-bit count holds
    static let largestFile = 0xffff


    // MARK: Names

    /// A Mac file's TI name, as the TIPI names it: "/" for each period, and for long or non-ASCII
    /// names the first six characters, a backtick and a checksum of the whole name.
    static func tiName(_ macName: String) -> String {
        let name = macName.precomposedStringWithCanonicalMapping.replacingOccurrences(of: ".", with: "/")
        var short = name
        if (!name.utf8.allSatisfy { $0 < 0x80 } || name.utf8.count > 10) {
            short = String(asciiFolded(name).prefix(6)) + "`" + String(crc15(Array(name.utf8)), radix: 36, uppercase: true)
        }
        return String(String.UnicodeScalarView(short.unicodeScalars.map { ($0.value >= 0x21 && $0.value <= 0x7e) ? $0 : "_" }.prefix(10)))
    }

    /// CRC-15/CAN, which the TIPI uses: polynomial >4599, initially 0
    private static func crc15(_ bytes: [UInt8]) -> Int {
        var crc = 0
        for byte in bytes {
            crc ^= Int(byte) << 7
            for _ in 0..<8 {
                crc = ((crc & 0x4000) != 0 ? (crc << 1) ^ 0x4599 : crc << 1) & 0x7fff
            }
        }
        return crc
    }

    private static func asciiFolded(_ text: String) -> String {
        let special: [Character: String] = ["¯": "-", "ª": "a", "º": "o", "ß": "ss"]
        return text.map { c in
            c.isASCII ? String(c) : special[c]
                ?? String(String.UnicodeScalarView(String(c).decomposedStringWithCompatibilityMapping.unicodeScalars.filter(\.isASCII)))
        }.joined()
    }

    /// `name`, or `name` cut short with the first number that isn't taken
    static func uniqueTIName(_ name: String, taken: Set<String>) -> String {
        guard taken.contains(name) else { return name }
        return (1...).lazy.map { n in String(name.prefix(10 - String(n).count)) + String(n) }.first { !taken.contains($0) }!
    }

    /// The Mac name for a file the TI named: the reverse of `tiName`, never hidden.
    static func macName(_ tiName: String) -> String {
        let name = tiName.replacingOccurrences(of: "/", with: ".")
        return name.hasPrefix(".") ? "_" + name : name
    }

    /// `name`, or `name` with the first number that isn't in `folder` ("notes 2.txt")
    static func uniqueMacName(_ name: String, in folder: URL) -> String {
        func isTaken(_ name: String) -> Bool {
            // Also true for a broken symbolic link
            return (try? FileManager.default.attributesOfItem(atPath: folder.appendingPathComponent(name).path)) != nil
        }
        guard isTaken(name) else { return name }
        let ext = (name as NSString).pathExtension, base = (name as NSString).deletingPathExtension
        return (2...).lazy.map { "\(base) \($0)" + (ext.isEmpty ? "" : ".\(ext)") }.first { !isTaken($0) }!
    }


    // MARK: Mac to TI

    /// A Mac file as a TI file. `note` says why BASIC source is shown as text.
    static func decode(_ bytes: [UInt8], fileName: String) -> (file: TIFilesImage, format: FolderFileFormat, note: String?) {
        if (bytes.count >= 128 && bytes[0] == 0x07 && bytes[1..<8].elementsEqual("TIFILES".utf8)) {
            // One that's shorter than its header says is filled up
            let missing = max(0, 128 + word(bytes, 8) * 256 - bytes.count)
            if let image = TIFilesImage.parse(bytes + [UInt8](repeating: 0, count: missing)).image {
                return (image, .tifiles, nil)
            }
        }
        if let image = v9t9(bytes) {
            return (image, .v9t9, nil)
        }
        let ext = (fileName as NSString).pathExtension.lowercased()
        var note: String? = nil
        if (basicExtensions.contains(ext)) {
            do {
                return (try BasicTokenizer.file(try BasicTokenizer.parse(textLines(bytes))), .basic, nil)
            } catch {
                note = (error as? BasicTokenizer.SourceError)?.message
            }
        }
        if (textExtensions.contains(ext)) {
            return (displayVariable80(textLines(bytes)), .text, note)
        }
        let records = (bytes.count + 127) / 128
        let sectors = (records + 1) / 2
        return (TIFilesImage(name: nil, flags: 0, recordsPerSector: 2, sectors: sectors, eofOffset: 0, recordLength: 128,
                             level3: (UInt8(records & 0xff), UInt8((records >> 8) & 0xff)),
                             data: bytes + [UInt8](repeating: 0, count: sectors * 256 - bytes.count)), .raw, nil)
    }

    private static func word(_ bytes: [UInt8], _ i: Int) -> Int { return Int(bytes[i]) << 8 | Int(bytes[i + 1]) }

    /// A V9T9 file: 128 bytes that start like a file descriptor record, then the sectors.
    private static func v9t9(_ bytes: [UInt8]) -> TIFilesImage? {
        guard bytes.count >= 128, (bytes.count - 128) % 256 == 0, word(bytes, 14) == (bytes.count - 128) / 256,
              bytes[10] == 0, bytes[11] == 0, [0x00, 0x01, 0x02, 0x80, 0x82].contains(bytes[12] & 0xe7) else {
            return nil
        }
        let name = bytes[0..<10].prefix { $0 != 0x20 }
        guard TIDiskWriter.isValidName(String(decoding: name, as: UTF8.self)), bytes[name.count..<10].allSatisfy({ $0 == 0x20 }) else {
            return nil
        }
        return TIFilesImage(name: nil, flags: bytes[12], recordsPerSector: bytes[13], sectors: word(bytes, 14), eofOffset: bytes[16],
                            recordLength: bytes[17], level3: (bytes[18], bytes[19]), data: Array(bytes[128...]))
    }

    /// The lines of a text file, ended by LF, CR or both. A line end at the end doesn't start another.
    static func textLines(_ bytes: [UInt8]) -> [[UInt8]] {
        var lines: [[UInt8]] = []
        var start = 0
        var i = 0
        while (i < bytes.count) {
            if (bytes[i] == 0x0a || bytes[i] == 0x0d) {
                lines.append(Array(bytes[start..<i]))
                if (bytes[i] == 0x0d && i + 1 < bytes.count && bytes[i + 1] == 0x0a) {
                    i += 1
                }
                start = i + 1
            }
            i += 1
        }
        if (start < bytes.count) {
            lines.append(Array(bytes[start...]))
        }
        return lines
    }

    /// Lines as DIS/VAR 80 records, without trailing spaces; longer lines are split.
    private static func displayVariable80(_ lines: [[UInt8]]) -> TIFilesImage {
        var sectors: [[UInt8]] = []
        var current: [UInt8] = []
        for line in lines {
            let end = (line.lastIndex { $0 != 0x20 && $0 != 0x09 } ?? -1) + 1
            for start in stride(from: 0, to: max(end, 1), by: 80) {
                let record = line[start..<min(end, start + 80)]
                if (current.count + 1 + record.count + 1 > 256) {
                    sectors.append(current)
                    current = []
                }
                current += [UInt8(record.count)] + record
            }
        }
        let eof = current.count
        if (!current.isEmpty) {
            sectors.append(current)
        }
        let data = sectors.flatMap { $0 + [0xff] + [UInt8](repeating: 0, count: 255 - $0.count) }
        return TIFilesImage(name: nil, flags: 0x80, recordsPerSector: 3, sectors: sectors.count, eofOffset: UInt8(eof), recordLength: 80,
                            level3: (UInt8(sectors.count & 0xff), UInt8((sectors.count >> 8) & 0xff)), data: data)
    }


    // MARK: TI to Mac

    /// A TI file as a Mac file named `fileName`, in `preferred` when that format can hold it and
    /// the name would bring it back as the same type, else as TIFILES. `old` is the Mac file it replaces.
    static func encode(_ file: TIFilesImage, tiName: String, fileName: String, preferred: FolderFileFormat,
                       replacing old: [UInt8]?) -> (bytes: [UInt8], format: FolderFileFormat) {
        let ext = (fileName as NSString).pathExtension.lowercased()
        let type = file.flags & 0x83
        switch (preferred) {
        case .text where type == 0x80 && file.recordLength == 80 && textExtensions.contains(ext):
            if let lines = variableRecords(file) {
                return (joined(lines, like: old), .text)
            }
        case .basic where basicExtensions.contains(ext):
            if let lines = BasicTokenizer.source(file) {
                return (joined(lines.map { Array($0.utf8) }, like: old), .basic)
            }
        case .raw where type == 0 && file.recordLength == 128 && !textExtensions.contains(ext):
            let records = min(Int(file.level3.0) | Int(file.level3.1) << 8, file.data.count / 128)
            // The TI only sees whole records: a file that still has as many keeps its length
            let length = old.map { ($0.count + 127) / 128 == records ? $0.count : records * 128 } ?? records * 128
            let bytes = Array(file.data.prefix(length))
            // Not if it now looks like a file with a header
            if (decode(bytes, fileName: fileName).format == .raw) {
                return (bytes, .raw)
            }
        case .v9t9:
            return (header(file, tiName: tiName, isV9T9: true) + file.data, .v9t9)
        default:
            break
        }
        return (header(file, tiName: tiName, isV9T9: false) + file.data, .tifiles)
    }

    private static func header(_ file: TIFilesImage, tiName: String, isV9T9: Bool) -> [UInt8] {
        let name = Array(tiName.utf8.prefix(10)) + [UInt8](repeating: 0x20, count: max(0, 10 - tiName.utf8.count))
        let sectors = [UInt8((file.sectors >> 8) & 0xff), UInt8(file.sectors & 0xff)]
        let type = [file.flags, file.recordsPerSector], end = [file.eofOffset, file.recordLength, file.level3.0, file.level3.1]
        let bytes = isV9T9 ? name + [0, 0] + type + sectors + end : [0x07] + Array("TIFILES".utf8) + sectors + type + end + name
        return bytes + [UInt8](repeating: 0, count: 128 - bytes.count)
    }

    /// A variable-length record file's records; nil when they're damaged, or hold line ends
    private static func variableRecords(_ file: TIFilesImage) -> [[UInt8]]? {
        var records: [[UInt8]] = []
        for sector in 0..<file.sectors {
            var i = sector * 256
            let end = i + 256
            while (i < end && file.data[i] != 0xff) {
                let next = i + 1 + Int(file.data[i])
                guard next <= end else { return nil }
                let record = Array(file.data[(i + 1)..<next])
                guard !record.contains(where: { $0 == 0x0a || $0 == 0x0d }) else { return nil }
                records.append(record)
                i = next
            }
        }
        return records
    }

    /// Text with the line ends the old file has
    private static func joined(_ lines: [[UInt8]], like old: [UInt8]?) -> [UInt8] {
        var ending: [UInt8] = [0x0a]
        if let old = old, let first = old.firstIndex(where: { $0 == 0x0a || $0 == 0x0d }), old[first] == 0x0d {
            ending = (first + 1 < old.count && old[first + 1] == 0x0a) ? [0x0d, 0x0a] : [0x0d]
        }
        return Array(lines.map { $0 + ending }.joined())
    }


    // MARK: Empty disks

    private static func put16(_ bytes: inout [UInt8], _ i: Int, _ value: Int) {
        bytes[i] = UInt8((value >> 8) & 0xff)
        bytes[i + 1] = UInt8(value & 0xff)
    }

    private static func putName(_ bytes: inout [UInt8], _ name: String) {
        bytes.replaceSubrange(0..<10, with: Array(name.utf8.prefix(10)) + [UInt8](repeating: 0x20, count: max(0, 10 - name.utf8.count)))
    }

    /// A formatted, empty two-sided floppy as a sector dump.
    static func blankFloppy(name: String, tracks: Int, sectorsPerTrack: Int) -> [UInt8] {
        let total = tracks * 2 * sectorsPerTrack
        // The bitmap has 1600 bits, so bigger disks allocate two sectors at a time
        let auSize = max(1, (total + 1599) / 1600)
        var disk = [UInt8](repeating: 0, count: total * 256)
        putName(&disk, name)
        put16(&disk, 0x0a, total)
        disk[0x0c] = UInt8(sectorsPerTrack)
        disk.replaceSubrange(0x0d..<0x10, with: "DSK".utf8)
        disk[0x10] = 0x20
        disk[0x11] = UInt8(tracks)
        disk[0x12] = 2
        // Density: 1 single, 2 double, 3 double on 80 tracks, 4 high
        disk[0x13] = sectorsPerTrack == 9 ? 1 : sectorsPerTrack == 36 ? 4 : tracks == 80 ? 3 : 2
        for au in 0..<1600 where au >= total / auSize || au * auSize < 2 {
            disk[0x38 + au / 8] |= 1 << UInt8(au % 8)
        }
        return disk
    }

    struct HardDiskLayout {
        let cylinders: Int
        let auSize: Int
        static let heads = 16, sectorsPerTrack = 32
        var sectorCount: Int { return cylinders * Self.heads * Self.sectorsPerTrack }

        /// The smallest disk with room for `sectors(auSize)` and `free` more; nil when none has room
        /// even without the free space.
        static func fitting(free: Int, _ sectors: (_ auSize: Int) -> Int) -> HardDiskLayout? {
            let cylinderSize = heads * sectorsPerTrack
            for spare in [free, 0] {
                for auSize in [1, 2, 4, 8, 16] {
                    let cylinders = (sectors(auSize) + spare + cylinderSize - 1) / cylinderSize
                    if (cylinders <= 2048 && cylinders * cylinderSize / auSize <= 0xf800) {
                        return HardDiskLayout(cylinders: cylinders, auSize: auSize)
                    }
                }
            }
            return nil
        }
    }

    /// A formatted, empty HFDC hard disk as a sector dump (as build_image in tools/tipi-to-chd.py).
    static func blankHardDisk(name: String, layout: HardDiskLayout, date: Date = Date()) -> [UInt8] {
        let auSize = layout.auSize
        let totalAUs = layout.sectorCount / auSize
        let rootIndex = 64 / auSize
        var disk = [UInt8](repeating: 0, count: layout.sectorCount * 256)
        let (time, day) = TIDiskWriter.hfdcTimestamp(date)
        putName(&disk, name)
        put16(&disk, 0x0a, totalAUs)
        disk[0x0c] = UInt8(HardDiskLayout.sectorsPerTrack)
        disk[0x0d] = UInt8((rootIndex + 64) / 64)                                      // AUs kept for descriptors / 64
        disk[0x0e] = 1                                                                 // step rate
        disk[0x0f] = UInt8(min(255, layout.cylinders >> 3))                            // reduced write current
        disk[0x10] = UInt8((auSize - 1) << 4 | (HardDiskLayout.heads - 1))
        disk[0x11] = 0x80 | UInt8(min(0x7f, layout.cylinders >> 4))                    // buffered step, precompensation
        put16(&disk, 0x12, time)
        put16(&disk, 0x14, day)
        put16(&disk, 0x18, rootIndex)
        // Sectors 0-63 (the VIB, the map and their copy) and the root's file index
        for au in 0...rootIndex {
            disk[256 + au / 8] |= 0x80 >> UInt8(au % 8)
        }
        disk.replaceSubrange((32 * 256)..<(64 * 256), with: Array(disk[0..<(32 * 256)]))
        return disk
    }
}
