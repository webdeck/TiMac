//
//  CF7Volume.swift
//  TiMac
//
//  The CF7+ and nanoPEB's CompactFlash layout, from the nanoPEB DSR's source: 400K volumes back to
//  back from the card's first sector, 1600 TI sectors each. A TI sector fills a 512-byte card
//  sector, a byte in the low half of each word (the even offsets).
//

import Foundation

enum CF7VolumeFormat {
    static let sectorsPerVolume = 1600
    static let volumeBytes = sectorsPerVolume * 512
    /// CALL MOUNT takes four digits
    static let maxVolumes = 9999
    /// Volume 1's VIB holds the volumes mounted in DSK1-DSK3 here: >AA03, then a word per drive
    static let mountRange = 0x14..<0x1c

    static func volumeCount(cardSectors: Int) -> Int { min(maxVolumes, cardSectors / sectorsPerVolume) }

    /// The card sector of a volume's (from 1) TI sector
    static func cardSector(volume: Int, sector: Int) -> Int { (volume - 1) * sectorsPerVolume + sector }

    static func unpack(_ card: [UInt8]) -> [UInt8] { (0..<256).map { card[2 * $0] } }

    /// Puts a TI sector in a card sector, keeping the odd bytes.
    static func pack(_ sector: [UInt8], into card: inout [UInt8]) {
        for i in 0..<256 { card[2 * i] = sector[i] }
    }

    static func isVolume(vib: [UInt8]) -> Bool { vib.count >= 16 && Array(vib[13..<16]) == Array("DSK".utf8) }

    /// The VIB `CALL FORMAT` writes (it calls the volume VOLn); sector 1, the file index, is zero.
    static func emptyVIB(name: String) -> [UInt8] {
        var vib = [UInt8](repeating: 0, count: 256)
        vib.replaceSubrange(0..<10, with: Array(name.uppercased().padding(toLength: 10, withPad: " ", startingAt: 0).utf8.prefix(10)))
        vib.replaceSubrange(10..<20, with: [0x06, 0x40, 0x20, 0x44, 0x53, 0x4b, 0x20, 0x28, 1, 1])
        vib[0x38] = 0x03    // the bitmap's 200 bytes end the VIB
        return vib
    }

    /// The volumes in DSK1-DSK3, from volume 1's VIB; 1, 2, 3 without the DSR's marker.
    static func mounts(vib: [UInt8]) -> [Int] {
        guard vib.count >= 0x1c, vib[0x14] == 0xaa, vib[0x15] == 0x03 else { return [1, 2, 3] }
        return (0..<3).map { Int(vib[0x16 + 2 * $0]) << 8 | Int(vib[0x17 + 2 * $0]) }
    }

    /// A floppy's sectors as a whole volume: the VIB says 1600 sectors and frees the added ones.
    /// `oldVIB` is what the volume holds now: volume 1 keeps its mounts. nil, and why, if it can't be.
    static func volume(from disk: TISectorReader, number: Int, oldVIB: [UInt8]?) -> (sectors: [[UInt8]]?, problem: String?) {
        guard var vib = disk.readSector(0), isVolume(vib: vib) else { return (nil, "It has no TI disk directory.") }
        let total = Int(vib[10]) << 8 | Int(vib[11])
        guard total > 1, total <= sectorsPerVolume else {
            return (nil, "It has \(total) sectors; a volume holds \(sectorsPerVolume).")
        }
        // Floppy directories (Myarc) use the bytes the DSR keeps the mounts in
        guard !(0..<3).contains(where: { vib[0x14 + 12 * $0] > 0x20 && (vib[0x1e + 12 * $0] > 0 || vib[0x1f + 12 * $0] > 1) }) else {
            return (nil, "It has subdirectories, which the CF7+ doesn't support.")
        }
        for sector in total..<sectorsPerVolume { vib[0x38 + sector / 8] &= ~(1 << UInt8(sector % 8)) }
        vib.replaceSubrange(10..<13, with: [0x06, 0x40, 0x20])
        vib.replaceSubrange(17..<20, with: [0x28, 1, 1])
        let clear = [UInt8](repeating: 0, count: mountRange.count)
        vib.replaceSubrange(mountRange, with: number == 1 ? Array(oldVIB?[mountRange] ?? clear[...]) : clear)
        var sectors = [vib]
        for sector in 1..<sectorsPerVolume {
            guard sector < total else { sectors.append([UInt8](repeating: 0, count: 256)); continue }
            guard let data = disk.readSector(sector), data.count == 256 else { return (nil, "Sector \(sector) can't be read.") }
            sectors.append(data)
        }
        return (sectors, nil)
    }
}

/// A volume's TI sectors on a card.
struct CF7VolumeSectors: TISectorReader {
    /// From 1
    let volume: Int
    let readCardSector: (Int) -> [UInt8]?

    var sectorCount: Int { CF7VolumeFormat.sectorsPerVolume }

    func readSector(_ sector: Int) -> [UInt8]? {
        guard sector >= 0, sector < sectorCount,
              let data = readCardSector(CF7VolumeFormat.cardSector(volume: volume, sector: sector)), data.count >= 512 else { return nil }
        return CF7VolumeFormat.unpack(data)
    }
}

extension TIDiskCatalog {
    /// A card image's formatted volumes (the first `limit`), with how many volumes it has room for.
    static func readCF7(url: URL, limit: Int = 100) -> (volumes: [(number: Int, catalog: TIDiskCatalog)], count: Int)? {
        guard let handle = try? FileHandle(forReadingFrom: url), let size = try? handle.seekToEnd() else { return nil }
        defer { try? handle.close() }
        let count = CF7VolumeFormat.volumeCount(cardSectors: Int(size / 512))
        guard count > 0 else { return nil }
        let read: (Int) -> [UInt8]? = { n in
            guard (try? handle.seek(toOffset: UInt64(n) * 512)) != nil, let data = try? handle.read(upToCount: 512) else { return nil }
            return [UInt8](data)
        }
        var list: [(number: Int, catalog: TIDiskCatalog)] = []
        for number in 1...count where list.count < limit {
            let sectors = CF7VolumeSectors(volume: number, readCardSector: read)
            if let vib = sectors.readSector(0), CF7VolumeFormat.isVolume(vib: vib), let catalog = TIDiskCatalog.read(sectors) {
                list.append((number, catalog))
            }
        }
        return (list, count)
    }
}
