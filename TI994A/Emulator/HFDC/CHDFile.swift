//
//  CHDFile.swift
//  TI994A
//
//  MAME's Compressed Hunks of Data hard disk images, uncompressed only (versions 3, 4, and 5).
//  Follows the layout in MAME's lib/util/chd.h and chd.cpp (BSD-3-Clause, Aaron Giles). Unlike
//  MAME, which only writes version 5, writes go to version 3 and 4 files too.
//

import Foundation


enum CHDError: LocalizedError {
    case notCHD
    case unsupportedVersion(Int)
    case compressed
    case hasParent
    case missingGeometry
    case io(String)

    var errorDescription: String? {
        switch (self) {
        case .notCHD: return "The file is not a CHD image."
        case .unsupportedVersion(let version): return "CHD version \(version) is not supported (only versions 3 to 5)."
        case .compressed: return "Compressed CHD images are not supported. Convert it with \"chdman copy -c none\"."
        case .hasParent: return "CHD images that depend on a parent image are not supported."
        case .missingGeometry: return "The CHD image has no hard disk geometry (GDDD metadata)."
        case .io(let message): return message
        }
    }
}


final class CHDFile {
    static let hardDiskMetadataTag = CHDFile.makeTag("GDDD")
    static let mfmHardDiskMetadataTag = CHDFile.makeTag("GDDI")
    static let hardDiskMetadataFormat = "CYLS:%d,HEADS:%d,SECS:%d,BPS:%d"
    private static let metadataHeaderSize = 16
    private static let metadataFlagChecksum: UInt8 = 0x01
    private static let v5HeaderSize = 124

    // V3/V4 map entry types
    private static let v34TypeMask: UInt8 = 0x0f
    private static let v34FlagNoCRC: UInt8 = 0x10
    private static let v34TypeUncompressed: UInt8 = 2
    private static let v34TypeMini: UInt8 = 3
    private static let v34TypeSelfHunk: UInt8 = 4

    private let handle: FileHandle
    let isWritable: Bool
    let version: Int
    let hunkBytes: Int
    let unitBytes: Int
    let hunkCount: Int
    let logicalBytes: UInt64
    private let mapOffset: UInt64
    private var metaOffset: UInt64
    private let metaOffsetFieldOffset: UInt64
    private var rawMap: [UInt8]
    private let mapEntrySize: Int

    // One cached hunk, as in MAME
    private var cacheHunk = -1
    private var cache: [UInt8]

    static func makeTag(_ string: String) -> UInt32 {
        return string.utf8.reduce(UInt32(0)) { ($0 << 8) | UInt32($1) }
    }

    /// Opens an image, read-write when possible.
    init(url: URL, writable: Bool) throws {
        let handle: FileHandle
        var canWrite = writable
        if (writable), let h = try? FileHandle(forUpdating: url) {
            handle = h
        } else {
            guard let h = try? FileHandle(forReadingFrom: url) else {
                throw CHDError.io("Unable to open \(url.lastPathComponent).")
            }
            handle = h
            canWrite = false
        }
        self.handle = handle
        isWritable = canWrite

        let header = try Self.read(handle, at: 0, count: Self.v5HeaderSize)
        guard header.count >= 16, Array(header[0..<8]) == Array("MComprHD".utf8) else {
            throw CHDError.notCHD
        }
        version = Int(Self.u32(header, 12))
        switch (version) {
        case 3, 4:
            guard Self.u32(header, 20) == 0 else {
                throw CHDError.compressed
            }
            let flags = Self.u32(header, 16)
            if ((flags & 0x01) != 0) {
                // Has a parent
                throw CHDError.hasParent
            }
            hunkCount = Int(Self.u32(header, 24))
            logicalBytes = Self.u64(header, 28)
            metaOffset = Self.u64(header, 36)
            metaOffsetFieldOffset = 36
            hunkBytes = Int(Self.u32(header, (version == 3) ? 76 : 44))
            mapOffset = UInt64((version == 3) ? 120 : 108)
            mapEntrySize = 16
            unitBytes = hunkBytes   // refined from the geometry below
        case 5:
            for i in 0..<4 where Self.u32(header, 16 + i * 4) != 0 {
                throw CHDError.compressed
            }
            if (header[104..<124].contains { $0 != 0 }) {
                throw CHDError.hasParent
            }
            logicalBytes = Self.u64(header, 32)
            mapOffset = Self.u64(header, 40)
            metaOffset = Self.u64(header, 48)
            metaOffsetFieldOffset = 48
            hunkBytes = Int(Self.u32(header, 56))
            unitBytes = Int(Self.u32(header, 60))
            guard hunkBytes > 0 else {
                throw CHDError.notCHD
            }
            hunkCount = Int((logicalBytes + UInt64(hunkBytes) - 1) / UInt64(hunkBytes))
            mapEntrySize = 4
        default:
            throw CHDError.unsupportedVersion(version)
        }
        guard hunkBytes > 0, hunkCount > 0 else {
            throw CHDError.notCHD
        }
        rawMap = try Self.read(handle, at: mapOffset, count: hunkCount * mapEntrySize)
        guard rawMap.count == hunkCount * mapEntrySize else {
            throw CHDError.io("The CHD image's map is truncated.")
        }
        cache = [UInt8](repeating: 0, count: hunkBytes)
    }

    deinit {
        try? handle.close()
    }

    func close() {
        try? handle.synchronize()
        try? handle.close()
    }


    // MARK: Geometry

    struct Geometry {
        var cylinders: Int
        var heads: Int
        var sectors: Int
        var sectorBytes: Int
    }

    func readGeometry() throws -> Geometry {
        guard let text = readMetadataString(tag: Self.hardDiskMetadataTag, index: 0),
              let geometry = Self.parseGeometry(text) else {
            throw CHDError.missingGeometry
        }
        return geometry
    }

    static func parseGeometry(_ text: String) -> Geometry? {
        var values: [String: Int] = [:]
        for field in text.split(separator: ",") {
            let parts = field.split(separator: ":")
            if (parts.count == 2), let value = Int(parts[1].trimmingCharacters(in: .whitespaces)) {
                values[String(parts[0])] = value
            }
        }
        guard let c = values["CYLS"], let h = values["HEADS"], let s = values["SECS"], let b = values["BPS"], b > 0 else {
            return nil
        }
        return Geometry(cylinders: c, heads: h, sectors: s, sectorBytes: b)
    }


    // MARK: Units (sectors)

    /// Reads one unit (sector) of `bytes` bytes, as MAME's read_units.
    func readUnits(_ unit: Int, bytes: Int, into buffer: inout [UInt8]) throws {
        try readBytes(at: UInt64(unit) * UInt64(bytes), count: bytes, into: &buffer)
    }

    func writeUnits(_ unit: Int, bytes: Int, from buffer: [UInt8]) throws {
        try writeBytes(at: UInt64(unit) * UInt64(bytes), buffer[0..<bytes])
    }

    private func readBytes(at offset: UInt64, count: Int, into buffer: inout [UInt8]) throws {
        var position = offset
        var done = 0
        while (done < count) {
            let hunk = Int(position / UInt64(hunkBytes))
            let inHunk = Int(position % UInt64(hunkBytes))
            let chunk = min(count - done, hunkBytes - inHunk)
            try loadHunk(hunk)
            for i in 0..<chunk {
                buffer[done + i] = cache[inHunk + i]
            }
            done += chunk
            position += UInt64(chunk)
        }
    }

    private func writeBytes(at offset: UInt64, _ data: ArraySlice<UInt8>) throws {
        guard isWritable else {
            throw CHDError.io("The CHD image is read-only.")
        }
        var position = offset
        var done = 0
        let base = data.startIndex
        while (done < data.count) {
            let hunk = Int(position / UInt64(hunkBytes))
            let inHunk = Int(position % UInt64(hunkBytes))
            let chunk = min(data.count - done, hunkBytes - inHunk)
            try loadHunk(hunk)
            for i in 0..<chunk {
                cache[inHunk + i] = data[base + done + i]
            }
            try writeHunk(hunk)
            done += chunk
            position += UInt64(chunk)
        }
    }


    // MARK: Hunks

    private func loadHunk(_ hunk: Int) throws {
        if (hunk == cacheHunk) {
            return
        }
        guard hunk < hunkCount else {
            throw CHDError.io("Hunk \(hunk) is out of range.")
        }
        cacheHunk = -1
        if (version == 5) {
            let entry = Self.u32(rawMap, hunk * 4)
            if (entry == 0) {
                // Never written: all zeros
                cache.withUnsafeMutableBufferPointer { $0.update(repeating: 0) }
            } else {
                try readInto(&cache, at: UInt64(entry) * UInt64(hunkBytes))
            }
        } else {
            let entryOffset = hunk * 16
            let offset = Self.u64(rawMap, entryOffset)
            let type = rawMap[entryOffset + 15] & Self.v34TypeMask
            switch (type) {
            case Self.v34TypeUncompressed:
                try readInto(&cache, at: offset)
            case Self.v34TypeMini:
                // The offset field holds an 8-byte pattern
                for i in 0..<hunkBytes {
                    cache[i] = rawMap[entryOffset + (i & 7)]
                }
            case Self.v34TypeSelfHunk:
                guard Int(offset) != hunk else {
                    throw CHDError.io("Invalid self reference in hunk \(hunk).")
                }
                try loadHunk(Int(offset))
                cacheHunk = -1
            default:
                throw CHDError.compressed
            }
        }
        cacheHunk = hunk
    }

    private func readInto(_ buffer: inout [UInt8], at offset: UInt64) throws {
        let data = try Self.read(handle, at: offset, count: hunkBytes)
        buffer.withUnsafeMutableBufferPointer { dest in
            dest.update(repeating: 0)
            for i in 0..<data.count {
                dest[i] = data[i]
            }
        }
    }

    /// Writes the cached hunk back, allocating space at the end of the file on first write.
    private func writeHunk(_ hunk: Int) throws {
        if (version == 5) {
            var entry = Self.u32(rawMap, hunk * 4)
            if (entry == 0) {
                // If it's all zeros, there's nothing to store
                if (!cache.contains { $0 != 0 }) {
                    return
                }
                entry = UInt32(try appendAligned(cache) / UInt64(hunkBytes))
                Self.putU32(&rawMap, hunk * 4, entry)
                try Self.write(handle, at: mapOffset + UInt64(hunk * 4), Array(rawMap[(hunk * 4)..<(hunk * 4 + 4)]))
            } else {
                try Self.write(handle, at: UInt64(entry) * UInt64(hunkBytes), cache)
            }
        } else {
            let entryOffset = hunk * 16
            let type = rawMap[entryOffset + 15] & Self.v34TypeMask
            if (type == Self.v34TypeUncompressed) {
                try Self.write(handle, at: Self.u64(rawMap, entryOffset), cache)
            } else {
                // Mini and self-referencing hunks get their own uncompressed copy
                let offset = try appendAligned(cache)
                Self.putU64(&rawMap, entryOffset, offset)
                Self.putU32(&rawMap, entryOffset + 8, 0)
                rawMap[entryOffset + 12] = UInt8(hunkBytes & 0xff)
                rawMap[entryOffset + 13] = UInt8((hunkBytes >> 8) & 0xff)
                rawMap[entryOffset + 14] = UInt8((hunkBytes >> 16) & 0xff)
                rawMap[entryOffset + 15] = Self.v34TypeUncompressed | Self.v34FlagNoCRC
                try Self.write(handle, at: mapOffset + UInt64(entryOffset), Array(rawMap[entryOffset..<(entryOffset + 16)]))
            }
        }
    }

    private func appendAligned(_ data: [UInt8]) throws -> UInt64 {
        do {
            var end = try handle.seekToEnd()
            let delta = end % UInt64(hunkBytes)
            if (delta != 0) {
                let padding = [UInt8](repeating: 0, count: Int(UInt64(hunkBytes) - delta))
                try handle.write(contentsOf: padding)
                end += UInt64(padding.count)
            }
            try handle.write(contentsOf: data)
            return end
        } catch {
            throw CHDError.io(error.localizedDescription)
        }
    }


    // MARK: Metadata

    private struct MetadataEntry {
        var offset: UInt64
        var next: UInt64
        var prev: UInt64
        var length: Int
        var flags: UInt8
    }

    private func findMetadata(tag: UInt32, index: Int) -> MetadataEntry? {
        var offset = metaOffset
        var prev: UInt64 = 0
        var remaining = index
        while (offset != 0) {
            guard let raw = try? Self.read(handle, at: offset, count: Self.metadataHeaderSize), raw.count == Self.metadataHeaderSize else {
                return nil
            }
            let entryTag = Self.u32(raw, 0)
            let length = (Int(raw[5]) << 16) | (Int(raw[6]) << 8) | Int(raw[7])
            let next = Self.u64(raw, 8)
            if (entryTag == tag) {
                if (remaining == 0) {
                    return MetadataEntry(offset: offset, next: next, prev: prev, length: length, flags: raw[4])
                }
                remaining -= 1
            }
            prev = offset
            offset = next
        }
        return nil
    }

    func readMetadataString(tag: UInt32, index: Int) -> String? {
        guard let entry = findMetadata(tag: tag, index: index),
              let data = try? Self.read(handle, at: entry.offset + UInt64(Self.metadataHeaderSize), count: entry.length) else {
            return nil
        }
        let bytes = data.prefix { $0 != 0 }
        return String(decoding: bytes, as: UTF8.self)
    }

    /// Writes (or replaces) a NUL-terminated metadata string, as MAME's write_metadata.
    func writeMetadataString(tag: UInt32, index: Int, _ string: String) throws {
        guard isWritable else {
            throw CHDError.io("The CHD image is read-only.")
        }
        let data = Array(string.utf8) + [0]

        if let entry = findMetadata(tag: tag, index: index) {
            if (data.count <= entry.length) {
                // Fits in place: rewrite the length and the data
                var raw = try Self.read(handle, at: entry.offset, count: Self.metadataHeaderSize)
                raw[5] = UInt8((data.count >> 16) & 0xff)
                raw[6] = UInt8((data.count >> 8) & 0xff)
                raw[7] = UInt8(data.count & 0xff)
                try Self.write(handle, at: entry.offset, raw)
                try Self.write(handle, at: entry.offset + UInt64(Self.metadataHeaderSize), data)
                return
            }
            // Unlink the old entry; a new one gets appended
            try setMetadataNext(previous: entry.prev, next: entry.next)
        }

        // Append a new entry at the end of the file and link it from the last one
        var header = [UInt8](repeating: 0, count: Self.metadataHeaderSize)
        Self.putU32(&header, 0, tag)
        header[4] = Self.metadataFlagChecksum
        header[5] = UInt8((data.count >> 16) & 0xff)
        header[6] = UInt8((data.count >> 8) & 0xff)
        header[7] = UInt8(data.count & 0xff)
        let offset: UInt64
        do {
            offset = try handle.seekToEnd()
            try handle.write(contentsOf: header + data)
        } catch {
            throw CHDError.io(error.localizedDescription)
        }

        var last: UInt64 = 0
        var cursor = metaOffset
        while (cursor != 0) {
            last = cursor
            let raw = try Self.read(handle, at: cursor, count: Self.metadataHeaderSize)
            cursor = Self.u64(raw, 8)
        }
        try setMetadataNext(previous: last, next: offset)
    }

    private func setMetadataNext(previous: UInt64, next: UInt64) throws {
        if (previous == 0) {
            metaOffset = next
            var field = [UInt8](repeating: 0, count: 8)
            Self.putU64(&field, 0, next)
            try Self.write(handle, at: metaOffsetFieldOffset, field)
        } else {
            var field = [UInt8](repeating: 0, count: 8)
            Self.putU64(&field, 0, next)
            try Self.write(handle, at: previous + 8, field)
        }
    }


    // MARK: Creating

    /// Writes a new, blank, uncompressed version 5 hard disk image with MAME's GDDD geometry.
    static func createHardDisk(url: URL, cylinders: Int, heads: Int, sectors: Int, sectorBytes: Int = 256) throws {
        let logical = UInt64(cylinders * heads * sectors * sectorBytes)
        let hunkBytes = UInt64(max(sectorBytes, (4096 / sectorBytes) * sectorBytes))
        let hunks = Int((logical + hunkBytes - 1) / hunkBytes)
        let mapOffset = UInt64(v5HeaderSize)
        let metaOffset = mapOffset + UInt64(hunks * 4)

        var header = [UInt8](repeating: 0, count: v5HeaderSize)
        for (i, byte) in "MComprHD".utf8.enumerated() {
            header[i] = byte
        }
        putU32(&header, 8, UInt32(v5HeaderSize))
        putU32(&header, 12, 5)
        putU64(&header, 32, logical)
        putU64(&header, 40, mapOffset)
        putU64(&header, 48, metaOffset)
        putU32(&header, 56, UInt32(hunkBytes))
        putU32(&header, 60, UInt32(sectorBytes))

        let text = String(format: hardDiskMetadataFormat, cylinders, heads, sectors, sectorBytes)
        let metaData = Array(text.utf8) + [0]
        var meta = [UInt8](repeating: 0, count: metadataHeaderSize)
        putU32(&meta, 0, hardDiskMetadataTag)
        meta[4] = metadataFlagChecksum
        meta[5] = UInt8((metaData.count >> 16) & 0xff)
        meta[6] = UInt8((metaData.count >> 8) & 0xff)
        meta[7] = UInt8(metaData.count & 0xff)

        var file = header
        file.append(contentsOf: [UInt8](repeating: 0, count: hunks * 4))
        file.append(contentsOf: meta)
        file.append(contentsOf: metaData)
        do {
            try Data(file).write(to: url)
        } catch {
            throw CHDError.io(error.localizedDescription)
        }
    }


    // MARK: Helpers

    private static func read(_ handle: FileHandle, at offset: UInt64, count: Int) throws -> [UInt8] {
        do {
            try handle.seek(toOffset: offset)
            let data = try handle.read(upToCount: count) ?? Data()
            return [UInt8](data)
        } catch {
            throw CHDError.io(error.localizedDescription)
        }
    }

    private static func write(_ handle: FileHandle, at offset: UInt64, _ bytes: [UInt8]) throws {
        do {
            try handle.seek(toOffset: offset)
            try handle.write(contentsOf: bytes)
        } catch {
            throw CHDError.io(error.localizedDescription)
        }
    }

    private static func u32(_ bytes: [UInt8], _ offset: Int) -> UInt32 {
        return (UInt32(bytes[offset]) << 24) | (UInt32(bytes[offset + 1]) << 16) | (UInt32(bytes[offset + 2]) << 8) | UInt32(bytes[offset + 3])
    }

    private static func u64(_ bytes: [UInt8], _ offset: Int) -> UInt64 {
        return (UInt64(u32(bytes, offset)) << 32) | UInt64(u32(bytes, offset + 4))
    }

    private static func putU32(_ bytes: inout [UInt8], _ offset: Int, _ value: UInt32) {
        bytes[offset] = UInt8((value >> 24) & 0xff)
        bytes[offset + 1] = UInt8((value >> 16) & 0xff)
        bytes[offset + 2] = UInt8((value >> 8) & 0xff)
        bytes[offset + 3] = UInt8(value & 0xff)
    }

    private static func putU64(_ bytes: inout [UInt8], _ offset: Int, _ value: UInt64) {
        putU32(&bytes, offset, UInt32(value >> 32))
        putU32(&bytes, offset + 4, UInt32(value & 0xffff_ffff))
    }
}
