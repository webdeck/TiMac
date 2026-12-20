//
//  IDEVolume.swift
//  TiMac
//
//  The IDE DSR's volume layout (Du2k's appendices D-H): the HFDC/SCSI hard disk layout in 256-byte
//  TI sectors, two to each 512-byte drive sector, bytes in order.
//

import Foundation

enum IDEVolumeFormat {
    /// The most AUs a volume's bitmap (sectors 1-31) can hold
    static let maxAUs = 0xf800

    /// Sectors per AU: the fewest (1, 2, 4, 8 or 16) that keep the count within `maxAUs`.
    static func sectorsPerAU(tiSectors: Int) -> Int {
        var spa = 1
        while (tiSectors / spa > maxAUs && spa < 16) { spa *= 2 }
        return spa
    }

    /// Writes an empty volume of `tiSectors` 256-byte sectors through `write(sector, bytes)`, as
    /// Du2k v3.1's Initialize does: the VIB in sector 0, the AU bitmap in sectors 1-31 (AUs past
    /// the end marked used), both mirrored at 32-63, and the root's file descriptor index at AU
    /// >40 / sectors per AU (left empty), with every AU up to it in use.
    static func format(name: String, tiSectors: Int, write: (Int, [UInt8]) -> Void) {
        let spa = sectorsPerAU(tiSectors: tiSectors)
        let totalAUs = min(maxAUs, tiSectors / spa)
        let fdrAU = 0x40 / spa

        var vib = [UInt8](repeating: 0, count: 256)
        let label = Array(name.uppercased().filter { $0 != " " && $0 != "." }.utf8.prefix(10))
        for i in 0..<10 { vib[i] = i < label.count ? label[i] : 0x20 }
        vib[10] = UInt8(totalAUs >> 8)
        vib[11] = UInt8(totalAUs & 0xff)
        vib[13] = 0x64                      // as Du2k writes it ("W": header AUs, WDS only)
        vib[16] = UInt8((spa - 1) << 4)
        vib[24] = UInt8(fdrAU >> 8)
        vib[25] = UInt8(fdrAU & 0xff)

        var bitmap = [UInt8](repeating: 0, count: 31 * 256)
        for au in Array(0...fdrAU) + Array(totalAUs..<(31 * 256 * 8)) {
            bitmap[au >> 3] |= 0x80 >> UInt8(au & 7)
        }

        let empty = [UInt8](repeating: 0, count: 256)
        for mirror in [0, 32] {
            write(mirror, vib)
            for i in 0..<31 {
                write(mirror + 1 + i, Array(bitmap[i * 256..<(i + 1) * 256]))
            }
        }
        // The root's file descriptor index: no files
        for s in 0..<spa { write(fdrAU * spa + s, empty) }
    }
}

extension IDEVolumeFormat {
    /// Whether `vib` (TI sector 0) starts a volume the DSR accepts: sectors per AU (1-16, a power of
    /// two) and the root's file descriptor index at AU >40 / sectors per AU, as the DSR's power-up checks.
    /// A FAT drive (CopyFat), an uninitialized partition or a partition table fails it.
    static func isVolume(vib: [UInt8]) -> Bool {
        guard vib.count >= 26 else { return false }
        let spa = Int(vib[16] >> 4) + 1
        let fdrAU = Int(vib[24]) << 8 | Int(vib[25])
        let totalAUs = Int(vib[10]) << 8 | Int(vib[11])
        return [1, 2, 4, 8, 16].contains(spa) && fdrAU == 0x40 / spa && totalAUs > 0
    }

    /// A drive's volumes in drive sectors: each partition of a Du2k partition table in sector 0
    /// ("*TI99FSPT*", >FFFF at 10, "PT" at 14, eight 32-bit start/count pairs at 24), else the
    /// whole drive as partition 0.
    static func partitions(sector0 s0: [UInt8], driveSectors: Int) -> [(partition: Int, start: Int, count: Int)] {
        guard s0.count >= 88, s0[10] == 0xff, s0[11] == 0xff, s0[14] == 0x50, s0[15] == 0x54 else {
            return [(0, 0, driveSectors)]
        }
        var list: [(partition: Int, start: Int, count: Int)] = []
        for p in 0..<8 {
            let o = 24 + 8 * p
            let start = Int(s0[o]) << 24 | Int(s0[o + 1]) << 16 | Int(s0[o + 2]) << 8 | Int(s0[o + 3])
            let count = Int(s0[o + 4]) << 24 | Int(s0[o + 5]) << 16 | Int(s0[o + 6]) << 8 | Int(s0[o + 7])
            guard count > 0 else { break }
            list.append((p + 1, start, count))
        }
        return list
    }
}

/// An IDE volume's 256-byte TI sectors, two to each 512-byte drive sector.
struct IDEVolumeSectors: TISectorReader {
    /// In drive sectors
    let start: Int
    let count: Int
    let readDriveSector: (Int) -> [UInt8]?

    var sectorCount: Int { return count * 2 }

    func readSector(_ sector: Int) -> [UInt8]? {
        guard sector >= 0, sector / 2 < count, let data = readDriveSector(start + sector / 2), data.count >= 512 else { return nil }
        let half = (sector & 1) * 256
        return Array(data[half..<half + 256])
    }
}

extension TIDiskCatalog {
    /// An IDE card drive's volumes (a CHD with 512-byte sectors, or a raw .hda), each with its
    /// partition number (0 for a drive without a partition table) and catalog, nil if it has none.
    static func readIDE(url: URL) -> [(partition: Int, catalog: TIDiskCatalog?)]? {
        let readDrive: (Int) -> [UInt8]?
        let driveSectors: Int
        if (url.pathExtension.lowercased() == "chd") {
            guard let chd = try? CHDFile(url: url, writable: false), let g = try? chd.readGeometry(), g.sectorBytes == 512 else {
                return nil
            }
            driveSectors = g.cylinders * g.heads * g.sectors
            readDrive = { n in
                var buffer = [UInt8](repeating: 0, count: 512)
                return (try? chd.readUnits(n, bytes: 512, into: &buffer)) == nil ? nil : buffer
            }
        } else {
            guard let handle = try? FileHandle(forReadingFrom: url), let size = try? handle.seekToEnd() else { return nil }
            driveSectors = Int(size / 512)
            readDrive = { n in
                guard (try? handle.seek(toOffset: UInt64(n) * 512)) != nil, let data = try? handle.read(upToCount: 512) else { return nil }
                return [UInt8](data)
            }
        }
        guard driveSectors > 0, let s0 = readDrive(0) else { return nil }
        return IDEVolumeFormat.partitions(sector0: s0, driveSectors: driveSectors).map {
            let volume = IDEVolumeSectors(start: $0.start, count: $0.count, readDriveSector: readDrive)
            return ($0.partition, IDEVolumeFormat.isVolume(vib: volume.readSector(0) ?? []) ? read(volume) : nil)
        }
    }
}
