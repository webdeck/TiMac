//
//  TIArchive.swift
//  TiMac
//
//  Barry Boone's Archiver archives (usually named …ARC, …ARK or ending in @): a directory of
//  the archived files and their sectors, LZW-compressed (Archiver III's packed archives) or
//  stored as is. Read as TIImageTool's Archive.java and LZW.java do (Michael Zapf, GPL v3.0):
//
//  - The directory is whole sectors of 18-byte entries, 14 to a sector: name (10), flags,
//    records per sector, sectors (2, big-endian), EOF offset, record length, level 3 records
//    (2, little-endian). The sector ending in "END!" at >FC is the last; the others end in
//    4 zero bytes.
//  - Each file's sectors follow the directory, in directory order.
//  - Compressed archives are LZW with codes of 9 to 12 bits, most significant bit first:
//    256 clears the table, 257 ends the data, and new entries start at 258.
//

import Foundation


/// An archive's directory and the files in it, each with an FDR made from its entry.
struct TIArchive {
    struct Member: Hashable {
        /// The file, with an FDR built from its directory entry; its `dataSectors` are the
        /// indexes of its sectors in `data`
        let file: TIDiskFile
        /// The file's sectors
        let data: [UInt8]
        /// What the file holds, as the catalog says (`TIFileDecoder.identify`)
        var kind = ""

        /// The first `count` sectors of the file's data
        func sectors(_ count: Int) -> [UInt8] {
            return Array(data.prefix(count >= data.count / 256 ? data.count : count * 256))
        }
    }

    let isCompressed: Bool
    let directorySectors: Int
    let members: [Member]
    /// The archive's whole contents, after decompressing
    let size: Int
    /// What's wrong, when the archive ends before its files do
    let problem: String?
    /// The archive file's own data size, as stored (compressed or not)
    var packedSize = 0

    /// Reads an archive from a file's data (its records joined); nil when it isn't one.
    static func read(_ data: [UInt8]) -> TIArchive? {
        if (hasDirectory(data)) {
            var archive = read(contents: data, isCompressed: false, complete: true)
            archive.packedSize = data.count
            return archive
        }
        // A compressed archive starts with the 9-bit clear code
        guard data.count >= 2, data[0] == 0x80, (data[1] & 0x80) == 0 else {
            return nil
        }
        let (contents, complete) = decompress(data)
        guard hasDirectory(contents) else {
            return nil
        }
        var archive = read(contents: contents, isCompressed: true, complete: complete)
        archive.packedSize = data.count
        return archive
    }

    /// Whether the start of a file's data is an archive, from a sector or two: the directory's
    /// first sector, or for a compressed archive, the clear code and a first entry that
    /// decompresses to a plausible name.
    static func looksLikeArchive(_ data: [UInt8]) -> (isArchive: Bool, isCompressed: Bool) {
        if (hasDirectory(data)) {
            return (true, false)
        }
        guard data.count >= 2, data[0] == 0x80, (data[1] & 0x80) == 0 else {
            return (false, false)
        }
        let (contents, _) = decompress(data)
        if (hasDirectory(contents)) {
            return (true, true)
        }
        // Too little data for a whole directory sector: check the first entry's name
        guard contents.count >= 18 else {
            return (false, false)
        }
        let name = contents[0..<10]
        return (name.allSatisfy { $0 > 0x20 && $0 < 0x7f || $0 == 0x20 } && name.first != 0x20, true)
    }

    /// A directory of up to 10 sectors, the last ending in "END!" and the others in zeros.
    private static func hasDirectory(_ contents: [UInt8]) -> Bool {
        for sector in 0..<10 {
            let end = sector * 256 + 0xfc
            guard end + 4 <= contents.count else {
                return false
            }
            if (contents[end..<(end + 4)].elementsEqual(Array("END!".utf8))) {
                // The first entry's name must be text
                return contents[0..<10].allSatisfy { $0 >= 0x20 && $0 < 0x7f }
            }
            if (contents[end..<(end + 4)].contains(where: { $0 != 0 })) {
                return false
            }
        }
        return false
    }

    private static func read(contents: [UInt8], isCompressed: Bool, complete: Bool) -> TIArchive {
        var directorySectors = 1
        while (!contents[(directorySectors * 256 - 4)..<(directorySectors * 256)].elementsEqual(Array("END!".utf8))) {
            directorySectors += 1
        }
        var members: [Member] = []
        var start = directorySectors * 256
        var problem: String? = complete ? nil : "the compressed data has no end code"
        for sector in 0..<directorySectors {
            for entry in 0..<14 {
                let offset = sector * 256 + entry * 18
                guard contents[offset] != 0 else {
                    continue
                }
                let sectors = TIDiskCatalog.u16(contents, offset + 12)
                // The FDR: name, flags >0C, records per sector >0D, sectors >0E, EOF >10,
                // record length >11, level 3 records >12 (little-endian)
                var fdr = [UInt8](repeating: 0, count: 256)
                fdr.replaceSubrange(0..<10, with: contents[offset..<(offset + 10)])
                fdr[0x0c] = contents[offset + 10]
                fdr[0x0d] = contents[offset + 11]
                fdr[0x0e] = contents[offset + 12]
                fdr[0x0f] = contents[offset + 13]
                fdr[0x10] = contents[offset + 14]
                fdr[0x11] = contents[offset + 15]
                fdr[0x12] = contents[offset + 16]
                fdr[0x13] = contents[offset + 17]
                let end = min(contents.count, start + sectors * 256)
                var data = (start < end) ? Array(contents[start..<end]) : []
                if (data.count < sectors * 256) {
                    if (problem == nil) {
                        problem = "the archive ends inside \(TIDiskCatalog.name(fdr, 0))"
                    }
                    data += [UInt8](repeating: 0, count: sectors * 256 - data.count)
                }
                let file = TIDiskFile(name: TIDiskCatalog.name(fdr, 0), sectors: sectors + 1,
                                      type: TIDiskCatalog.fileType(fdr), isProtected: (fdr[0x0c] & 0x08) != 0,
                                      fdrSector: 0, fdr: fdr, dataSectors: Array(0..<sectors))
                var member = Member(file: file, data: data)
                member.kind = TIFileDecoder.identify(file) { member.sectors($0) }
                members.append(member)
                start += sectors * 256
            }
        }
        return TIArchive(isCompressed: isCompressed, directorySectors: directorySectors, members: members,
                         size: contents.count, problem: problem)
    }

    /// LZW-decompresses an archive; also says whether the end code was found.
    static func decompress(_ input: [UInt8]) -> (data: [UInt8], complete: Bool) {
        var prefix = [Int](repeating: -1, count: 4096)
        var suffix = [UInt8](repeating: 0, count: 4096)
        for i in 0..<256 {
            suffix[i] = UInt8(i)
        }
        var position = 258
        var previous = -1
        var width = 9
        var bitPosition = 0
        let totalBits = input.count * 8
        var output: [UInt8] = []
        output.reserveCapacity(input.count * 3)

        func read() -> Int? {
            guard bitPosition + width <= totalBits else {
                return nil
            }
            var value = 0
            for i in 0..<3 {
                let index = bitPosition / 8 + i
                value = (value << 8) | (index < input.count ? Int(input[index]) : 0)
            }
            value = (value >> (24 - width - bitPosition % 8)) & ((1 << width) - 1)
            bitPosition += width
            return value
        }
        // The bytes of a table entry
        func sequence(_ code: Int) -> [UInt8] {
            var bytes: [UInt8] = []
            var at = code
            while (at >= 0 && bytes.count < 4096) {
                bytes.append(suffix[at])
                at = prefix[at]
            }
            return bytes.reversed()
        }

        while let code = read() {
            if (code == 256) {
                position = 258
                previous = -1
                width = 9
                continue
            }
            if (code == 257) {
                return (output, true)
            }
            var bytes: [UInt8]
            if (code < position && (code < 256 || code >= 258)) {
                bytes = sequence(code)
            } else if (code == position && previous >= 0) {
                // The entry being made: the previous string and its own first byte
                bytes = sequence(previous)
                bytes.append(bytes[0])
            } else {
                // Not in the table: the data is damaged
                return (output, false)
            }
            output += bytes
            if (previous >= 0 && position < 4096) {
                prefix[position] = previous
                suffix[position] = bytes[0]
                position += 1
            }
            previous = code
            if ((position >> width) != 0 && width < 12) {
                // An end code at the current width cancels the increase
                let save = bitPosition
                if (read() == 257) {
                    return (output, true)
                }
                bitPosition = save
                width += 1
            }
        }
        return (output, false)
    }
}
