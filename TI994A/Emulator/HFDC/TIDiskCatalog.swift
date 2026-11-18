//
//  TIDiskCatalog.swift
//  TI994A
//
//  The TI-99 disk file system: the volume information block, the file directory, and the file
//  descriptor records of floppies and of HFDC hard disks. Used by the Quick Look preview and the
//  Disk Explorer. The hard disk layout follows TIImageTool (Michael Zapf).
//

import Foundation


/// Reads 256-byte logical sectors of a disk.
protocol TISectorReader {
    var sectorCount: Int { get }
    func readSector(_ sector: Int) -> [UInt8]?
}


/// A sector dump in memory (V9T9 layout, or any image converted to it).
struct TISectorDump: TISectorReader {
    let bytes: [UInt8]

    var sectorCount: Int { return bytes.count / 256 }

    func readSector(_ sector: Int) -> [UInt8]? {
        let start = sector * 256
        guard sector >= 0, start + 256 <= bytes.count else {
            return nil
        }
        return Array(bytes[start..<(start + 256)])
    }

    /// Any floppy image file (V9T9, PC99, HFE), decoded into logical sectors.
    static func load(floppyFile bytes: [UInt8], fileExtension: String) -> TISectorDump? {
        let io = ImageBytes(bytes)
        guard let format = DiskImageFormats.identify(io, fileExtension: fileExtension) else {
            return nil
        }
        if (format is TI99SectorDumpFormat) {
            return TISectorDump(bytes: bytes)
        }
        let driveType = DiskImageFormats.driveType(for: io, format: format)
        guard let image = FloppyDrive.loadImage(io, format: format, driveType: driveType) else {
            return nil
        }
        var dump = ImageBytes()
        guard DiskImageFormats.sectorDump.save(&dump, variants: [], image: image) else {
            return nil
        }
        return TISectorDump(bytes: dump.bytes)
    }
}


/// A CHD hard disk image read as logical sectors.
struct TICHDSectors: TISectorReader {
    let chd: CHDFile
    let geometry: CHDFile.Geometry

    var sectorCount: Int { return geometry.cylinders * geometry.heads * geometry.sectors }

    func readSector(_ sector: Int) -> [UInt8]? {
        guard sector >= 0, sector < sectorCount, geometry.sectorBytes == 256 else {
            return nil
        }
        var buffer = [UInt8](repeating: 0, count: 256)
        do {
            try chd.readUnits(sector, bytes: 256, into: &buffer)
        } catch {
            return nil
        }
        return buffer
    }
}


struct TIDiskFile: Hashable {
    let name: String
    let sectors: Int          // including the descriptor record
    let type: String
    let isProtected: Bool
}

struct TIDiskDirectory: Hashable {
    let name: String
    let files: [TIDiskFile]
    let subdirectories: [TIDiskDirectory]
}

struct TIDiskCatalog {
    let volumeName: String
    let isHardDisk: Bool
    let totalSectors: Int
    let usedSectors: Int
    let geometry: String
    let root: TIDiskDirectory

    var freeSectors: Int { return max(0, totalSectors - usedSectors) }

    private static func name(_ bytes: [UInt8], _ offset: Int) -> String {
        let raw = bytes[offset..<(offset + 10)].map { ($0 >= 0x20 && $0 < 0x7f) ? Character(UnicodeScalar($0)) : "?" }
        return String(raw).trimmingCharacters(in: .whitespaces)
    }

    private static func u16(_ bytes: [UInt8], _ offset: Int) -> Int {
        return (Int(bytes[offset]) << 8) | Int(bytes[offset + 1])
    }

    /// The type column of a catalog: PROGRAM, or DIS/INT, FIX/VAR, and the record length.
    static func fileType(_ fdr: [UInt8]) -> String {
        let flags = fdr[12]
        if ((flags & 0x01) != 0) {
            return "PROGRAM"
        }
        let format = ((flags & 0x02) != 0) ? "INT" : "DIS"
        let length = ((flags & 0x80) != 0) ? "VAR" : "FIX"
        return "\(format)/\(length) \(fdr[17])"
    }

    private static func file(_ fdr: [UInt8]) -> TIDiskFile {
        return TIDiskFile(name: name(fdr, 0), sectors: u16(fdr, 14) + 1, type: fileType(fdr),
                          isProtected: (fdr[12] & 0x08) != 0)
    }

    /// Reads the catalog of a floppy (a VIB with "DSK") or an HFDC hard disk.
    static func read(_ disk: TISectorReader) -> TIDiskCatalog? {
        guard let vib = disk.readSector(0) else {
            return nil
        }
        if (vib[13] == 0x44 && vib[14] == 0x53 && vib[15] == 0x4b) {
            return readFloppy(disk, vib)
        }
        return readHardDisk(disk, vib)
    }

    private static func readFloppy(_ disk: TISectorReader, _ vib: [UInt8]) -> TIDiskCatalog? {
        let total = u16(vib, 10)
        var used = 0
        for sector in 0..<min(total, 1600) where (vib[0x38 + sector / 8] >> UInt8(sector % 8)) & 1 != 0 {
            used += 1
        }

        var files: [TIDiskFile] = []
        if let fdir = disk.readSector(1) {
            for i in 0..<127 {
                let pointer = u16(fdir, i * 2)
                if (pointer == 0) {
                    break
                }
                if let fdr = disk.readSector(pointer) {
                    files.append(file(fdr))
                }
            }
        }

        let density = (vib[19] < 2) ? "single" : ((vib[19] < 4) ? "double" : "high")
        let geometry = "\(vib[18]) side\(vib[18] == 1 ? "" : "s"), \(vib[17]) tracks, \(vib[12]) sectors/track, \(density) density"
        return TIDiskCatalog(volumeName: name(vib, 0), isHardDisk: false, totalSectors: total, usedSectors: used,
                             geometry: geometry, root: TIDiskDirectory(name: name(vib, 0), files: files, subdirectories: []))
    }

    private static func readHardDisk(_ disk: TISectorReader, _ vib: [UInt8]) -> TIDiskCatalog? {
        let totalAUs = min(u16(vib, 0x0a), 0xf800)
        let auSize = Int((vib[0x10] >> 4) & 0x0f) + 1
        guard totalAUs > 0, totalAUs * auSize <= disk.sectorCount + auSize else {
            return nil
        }

        // Allocation map, one bit per AU from sector 1, most significant bit first
        var usedAUs = 0
        var au = 0
        var mapSector = 1
        while (au < totalAUs && mapSector < 32), let map = disk.readSector(mapSector) {
            for byte in map {
                for bit in 0..<8 where au < totalAUs {
                    if ((byte << UInt8(bit)) & 0x80) != 0 {
                        usedAUs += 1
                    }
                    au += 1
                }
            }
            mapSector += 1
        }

        var visited = Set<Int>()
        func directory(_ ddr: [UInt8], depth: Int) -> TIDiskDirectory {
            var files: [TIDiskFile] = []
            if let fdir = disk.readSector(u16(ddr, 0x18) * auSize) {
                for i in 0..<127 {
                    let pointer = u16(fdir, i * 2) * auSize
                    if (pointer == 0) {
                        break
                    }
                    if let fdr = disk.readSector(pointer) {
                        files.append(file(fdr))
                    }
                }
            }
            var subdirectories: [TIDiskDirectory] = []
            if (depth < 8) {
                for i in 0..<min(Int(ddr[0x17]), 114) {
                    let pointer = u16(ddr, 0x1c + i * 2) * auSize
                    if (pointer == 0 || visited.contains(pointer)) {
                        break
                    }
                    visited.insert(pointer)
                    if let sub = disk.readSector(pointer) {
                        subdirectories.append(directory(sub, depth: depth + 1))
                    }
                }
            }
            return TIDiskDirectory(name: name(ddr, 0), files: files, subdirectories: subdirectories)
        }

        let geometry = "\(totalAUs) allocation units of \(auSize) sector\(auSize == 1 ? "" : "s")"
        return TIDiskCatalog(volumeName: name(vib, 0), isHardDisk: true, totalSectors: totalAUs * auSize,
                             usedSectors: usedAUs * auSize, geometry: geometry, root: directory(vib, depth: 0))
    }

    /// Reads the catalog of an image file: a floppy (V9T9, PC99, HFE) or a CHD hard disk.
    static func read(url: URL) -> TIDiskCatalog? {
        if (url.pathExtension.lowercased() == "chd") {
            guard let chd = try? CHDFile(url: url, writable: false), let geometry = try? chd.readGeometry() else {
                return nil
            }
            return read(TICHDSectors(chd: chd, geometry: geometry))
        }
        guard let data = try? Data(contentsOf: url),
              let dump = TISectorDump.load(floppyFile: [UInt8](data), fileExtension: url.pathExtension) else {
            return nil
        }
        return read(dump)
    }

    /// A catalog listing in the style of the TI Disk Manager.
    func listing() -> String {
        var lines: [String] = []
        lines.append("Volume: \(volumeName)   Free: \(freeSectors)   Used: \(usedSectors)")
        lines.append(geometry)
        lines.append("")
        func list(_ directory: TIDiskDirectory, path: String) {
            if (!path.isEmpty) {
                lines.append("")
                lines.append("Directory \(path)")
            }
            lines.append("Name        Size  Type          P")
            lines.append("----------  ----  ------------  -")
            for file in directory.files {
                let name = file.name.padding(toLength: 10, withPad: " ", startingAt: 0)
                let size = String(file.sectors).leftPadded(4)
                let type = file.type.padding(toLength: 12, withPad: " ", startingAt: 0)
                lines.append("\(name)  \(size)  \(type)  \(file.isProtected ? "P" : "")")
            }
            if (directory.files.isEmpty) {
                lines.append("(no files)")
            }
            for sub in directory.subdirectories {
                list(sub, path: path.isEmpty ? sub.name : "\(path).\(sub.name)")
            }
        }
        list(root, path: "")
        return lines.joined(separator: "\n")
    }
}

private extension String {
    func leftPadded(_ width: Int) -> String {
        return count >= width ? self : String(repeating: " ", count: width - count) + self
    }
}
