//
//  ZipArchive.swift
//  TiMac
//
//  A minimal read-only ZIP reader, enough for .rpk cartridge files, ROM sets and zipped tapes.
//  Supports stored and deflated entries; ZIP64 and encryption are not supported.
//

import Foundation
import Compression


enum ZipArchiveError: LocalizedError {
    case notAZipFile
    case corrupt(String)
    case unsupported(String)

    var errorDescription: String? {
        switch self {
        case .notAZipFile:
            return "The file is not a ZIP archive."
        case .corrupt(let detail):
            return "The ZIP archive is damaged (\(detail))."
        case .unsupported(let detail):
            return "The ZIP archive uses an unsupported feature (\(detail))."
        }
    }
}


struct ZipArchive {
    struct Entry {
        let name: String
        let method: UInt16
        let flags: UInt16
        let compressedSize: Int
        let uncompressedSize: Int
        let localHeaderOffset: Int
    }

    private static let endOfCentralDirectorySignature: UInt32 = 0x06054b50
    private static let centralDirectorySignature: UInt32 = 0x02014b50
    private static let localHeaderSignature: UInt32 = 0x04034b50

    private let data: Data
    private(set) var entries: [Entry] = []

    init(data: Data) throws {
        // Work with zero-based indices regardless of how the Data was created
        self.data = Data(data)
        try readCentralDirectory()
    }

    /// Finds an entry by name: exact match first, then case-insensitive, then by last path component.
    func entry(named name: String) -> Entry? {
        if let entry = entries.first(where: { $0.name == name }) {
            return entry
        }
        let lowered = name.lowercased()
        if let entry = entries.first(where: { $0.name.lowercased() == lowered }) {
            return entry
        }
        return entries.first(where: { ($0.name as NSString).lastPathComponent.lowercased() == lowered })
    }

    func contents(of entry: Entry) throws -> Data {
        if (entry.flags & 0x0001 != 0) {
            throw ZipArchiveError.unsupported("encrypted entry \(entry.name)")
        }

        let offset = entry.localHeaderOffset
        guard (offset + 30 <= data.count), (try readUInt32(offset) == Self.localHeaderSignature) else {
            throw ZipArchiveError.corrupt("bad local header for \(entry.name)")
        }
        let nameLength = Int(try readUInt16(offset + 26))
        let extraLength = Int(try readUInt16(offset + 28))
        let start = offset + 30 + nameLength + extraLength
        guard (start + entry.compressedSize <= data.count) else {
            throw ZipArchiveError.corrupt("truncated entry \(entry.name)")
        }
        let compressed = data.subdata(in: start..<(start + entry.compressedSize))

        switch entry.method {
        case 0:
            return compressed
        case 8:
            return try inflate(compressed, expectedSize: entry.uncompressedSize, name: entry.name)
        default:
            throw ZipArchiveError.unsupported("compression method \(entry.method) for \(entry.name)")
        }
    }

    private func inflate(_ compressed: Data, expectedSize: Int, name: String) throws -> Data {
        if (expectedSize == 0) {
            return Data()
        }
        // COMPRESSION_ZLIB is raw DEFLATE (no zlib header), which is what ZIP stores
        var output = Data(count: expectedSize)
        let decodedCount = output.withUnsafeMutableBytes { (outBuffer: UnsafeMutableRawBufferPointer) -> Int in
            compressed.withUnsafeBytes { (inBuffer: UnsafeRawBufferPointer) -> Int in
                guard let outBase = outBuffer.bindMemory(to: UInt8.self).baseAddress,
                      let inBase = inBuffer.bindMemory(to: UInt8.self).baseAddress else {
                    return 0
                }
                return compression_decode_buffer(outBase, expectedSize, inBase, compressed.count, nil, COMPRESSION_ZLIB)
            }
        }
        guard (decodedCount == expectedSize) else {
            throw ZipArchiveError.corrupt("unable to decompress \(name)")
        }
        return output
    }

    private mutating func readCentralDirectory() throws {
        // The end-of-central-directory record is 22 bytes plus a comment of up to 65535 bytes
        guard (data.count >= 22) else {
            throw ZipArchiveError.notAZipFile
        }
        var eocd = -1
        let lowestStart = max(0, data.count - 22 - 0xffff)
        var position = data.count - 22
        while (position >= lowestStart) {
            if (try readUInt32(position) == Self.endOfCentralDirectorySignature) {
                eocd = position
                break
            }
            position -= 1
        }
        guard (eocd >= 0) else {
            throw ZipArchiveError.notAZipFile
        }

        let entryCount = Int(try readUInt16(eocd + 10))
        let directoryOffset = Int(try readUInt32(eocd + 16))
        if (entryCount == 0xffff || directoryOffset == 0xffffffff) {
            throw ZipArchiveError.unsupported("ZIP64")
        }

        var offset = directoryOffset
        for _ in 0..<entryCount {
            guard (try readUInt32(offset) == Self.centralDirectorySignature) else {
                throw ZipArchiveError.corrupt("bad central directory")
            }
            let flags = try readUInt16(offset + 8)
            let method = try readUInt16(offset + 10)
            let compressedSize = Int(try readUInt32(offset + 20))
            let uncompressedSize = Int(try readUInt32(offset + 24))
            let nameLength = Int(try readUInt16(offset + 28))
            let extraLength = Int(try readUInt16(offset + 30))
            let commentLength = Int(try readUInt16(offset + 32))
            let localHeaderOffset = Int(try readUInt32(offset + 42))
            let nameStart = offset + 46
            guard (nameStart + nameLength <= data.count) else {
                throw ZipArchiveError.corrupt("truncated central directory")
            }
            let nameData = data.subdata(in: nameStart..<(nameStart + nameLength))
            let name = String(data: nameData, encoding: .utf8) ?? String(decoding: nameData, as: UTF8.self)

            if (!name.hasSuffix("/")) {
                entries.append(Entry(name: name, method: method, flags: flags,
                                     compressedSize: compressedSize, uncompressedSize: uncompressedSize,
                                     localHeaderOffset: localHeaderOffset))
            }
            offset = nameStart + nameLength + extraLength + commentLength
        }
    }

    private func readUInt16(_ offset: Int) throws -> UInt16 {
        guard (offset >= 0 && offset + 2 <= data.count) else {
            throw ZipArchiveError.corrupt("unexpected end of file")
        }
        return UInt16(data[offset]) | (UInt16(data[offset + 1]) << 8)
    }

    private func readUInt32(_ offset: Int) throws -> UInt32 {
        guard (offset >= 0 && offset + 4 <= data.count) else {
            throw ZipArchiveError.corrupt("unexpected end of file")
        }
        return UInt32(data[offset]) | (UInt32(data[offset + 1]) << 8) |
               (UInt32(data[offset + 2]) << 16) | (UInt32(data[offset + 3]) << 24)
    }
}
