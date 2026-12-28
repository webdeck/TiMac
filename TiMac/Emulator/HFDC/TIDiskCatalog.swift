//
//  TIDiskCatalog.swift
//  TiMac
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
    /// The sector with a floppy's allocation bitmap: 0, the VIB's from >38 (an AU per bit); other
    /// sectors from byte 0, a sector per bit (the CorComp RAM disk's in sector 2)
    var floppyBitmapSector: Int { get }
}

extension TISectorReader {
    var floppyBitmapSector: Int { return 0 }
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

    /// Any floppy image file (V9T9, PC99, HFE) or CF7+ volume (400K), decoded into logical sectors.
    static func load(floppyFile bytes: [UInt8], fileExtension: String) -> TISectorDump? {
        // A CF7+ volume: more sectors than any floppy of its size, so no drive takes it
        if (bytes.count == CF7VolumeFormat.sectorsPerVolume * 256 && CF7VolumeFormat.isVolume(vib: Array(bytes[0..<256]))) {
            return TISectorDump(bytes: bytes)
        }
        let io = ImageBytes(bytes)
        guard let format = DiskImageFormats.identify(io, fileExtension: fileExtension) else {
            return nil
        }
        if (format is TI99SectorDumpFormat) {
            return TISectorDump(bytes: bytes)
        }
        if let sectors = (format as? TI99TrackDumpFormat)?.sectors(io) {
            return TISectorDump(bytes: sectors)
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
    /// The file descriptor record's sector, and its bytes
    var fdrSector: Int = 0
    var fdr: [UInt8] = []
    /// The data sectors in file order, from the FDR's data chain
    var dataSectors: [Int] = []
    /// HFDC hard disks: further FDRs that continue the data chain, in order
    var continuationFDRs: [Int] = []
    /// A p-System volume's file: its directory entry (it has no FDR)
    var pSystem: PSystemFile? = nil

    /// How many data sectors the descriptor says there are
    var expectedDataSectors: Int { pSystem != nil ? sectors : sectors - 1 }
}

struct TIDiskDirectory: Hashable {
    let name: String
    let files: [TIDiskFile]
    let subdirectories: [TIDiskDirectory]
    /// The directory's descriptor sector (the VIB for the root) and its file directory index
    var ddrSector: Int = 0
    var fdirSector: Int = 1
}


/// What a logical sector holds in the file system.
enum TISectorRole: Hashable {
    /// Volume information block (on a hard disk, also the root directory)
    case vib
    /// File descriptor index of `TIDiskMap.directories[directory]`
    case fdir(directory: Int)
    /// Directory descriptor record of a hard disk subdirectory
    case ddr(directory: Int)
    /// File descriptor record of `TIDiskMap.files[file]`; part > 0 is a continuation FDR
    case fdr(file: Int, part: Int)
    /// A hard disk allocation map sector, covering these AUs
    case allocationMap(firstAU: Int, lastAU: Int)
    /// Data sector `index` (0-based) of `TIDiskMap.files[file]`
    case data(file: Int, index: Int)
    /// Marked free in the allocation map
    case free
    /// Part of a p-System volume outside its files, and what it is
    case pSystem(String)
}


/// Where the file system's structures are, sector by sector.
struct TIDiskMap {
    struct Directory {
        let path: String
        let ddrSector: Int
        let fdirSector: Int
    }

    var isHardDisk = false
    /// Sectors per allocation unit (1 on floppies)
    var auSize = 1
    /// Sectors on a floppy, AUs on a hard disk
    var totalUnits = 0
    var files: [TIDiskFile] = []
    /// Each file's directory path ("" for the root)
    var filePaths: [String] = []
    var directories: [Directory] = []
    var roles: [Int: TISectorRole] = [:]
    /// Allocation map bits, one per sector (floppy) or AU (hard disk)
    var used: [Bool] = []

    func role(of sector: Int) -> TISectorRole? {
        if let role = roles[sector] {
            return role
        }
        let unit = sector / auSize
        if (unit < used.count && !used[unit]) {
            return .free
        }
        return nil
    }

    /// "DIR.NAME" for a file
    func fullName(_ file: Int) -> String {
        let path = filePaths[file]
        return path.isEmpty ? files[file].name : "\(path).\(files[file].name)"
    }

    func file(atFDR sector: Int) -> Int? {
        if case .fdr(let file, 0)? = roles[sector] {
            return file
        }
        return nil
    }

    func directory(atDDR sector: Int) -> Int? {
        return directories.firstIndex(where: { $0.ddrSector == sector })
    }

    init() {}

    /// A p-System volume: its first blocks, then files in whole blocks.
    init(pSystemFiles: [TIDiskFile], directoryEnd: Int, total: Int, hasTIVolume: Bool) {
        totalUnits = total
        used = (0..<total).map { $0 < directoryEnd }
        for sector in 0..<directoryEnd {
            roles[sector] = .pSystem(sector < 4 ? "p-System boot blocks" : "p-System directory")
        }
        if (hasTIVolume) {
            roles[0] = .vib
            roles[1] = .pSystem("TI file descriptor index, for the one file that covers the p-System volume")
            roles[2] = .pSystem("TI file descriptor record of PASCAL, which covers the p-System volume")
        }
        files = pSystemFiles
        filePaths = pSystemFiles.map { _ in "" }
        for (number, file) in pSystemFiles.enumerated() {
            for (i, sector) in file.dataSectors.enumerated() where sector < total {
                roles[sector] = .data(file: number, index: i)
                used[sector] = true
            }
        }
    }

    init(root: TIDiskDirectory, isHardDisk: Bool, auSize: Int, totalUnits: Int, used: [Bool]) {
        self.isHardDisk = isHardDisk
        self.auSize = auSize
        self.totalUnits = totalUnits
        self.used = used
        if (isHardDisk) {
            let mapSectors = min(31, (totalUnits + 2047) / 2048)
            for sector in stride(from: mapSectors, through: 1, by: -1) {
                roles[sector] = .allocationMap(firstAU: (sector - 1) * 2048, lastAU: min(sector * 2048, totalUnits) - 1)
            }
        }
        add(root, path: "")
        roles[0] = .vib
    }

    private mutating func add(_ directory: TIDiskDirectory, path: String) {
        let index = directories.count
        directories.append(Directory(path: path, ddrSector: directory.ddrSector, fdirSector: directory.fdirSector))
        if (directory.ddrSector != 0) {
            roles[directory.ddrSector] = .ddr(directory: index)
        }
        roles[directory.fdirSector] = .fdir(directory: index)
        for file in directory.files {
            let number = files.count
            files.append(file)
            filePaths.append(path)
            for (i, sector) in file.dataSectors.enumerated() {
                roles[sector] = .data(file: number, index: i)
            }
            for (i, sector) in file.continuationFDRs.enumerated() {
                roles[sector] = .fdr(file: number, part: i + 1)
            }
            roles[file.fdrSector] = .fdr(file: number, part: 0)
        }
        for sub in directory.subdirectories {
            add(sub, path: path.isEmpty ? sub.name : "\(path).\(sub.name)")
        }
    }
}


struct TIDiskCatalog {
    let volumeName: String
    let isHardDisk: Bool
    let totalSectors: Int
    let usedSectors: Int
    let geometry: String
    let root: TIDiskDirectory
    /// Each sector's role
    var map = TIDiskMap()
    /// A UCSD p-System volume, which is read-only here
    var isPSystem = false

    var freeSectors: Int { return max(0, totalSectors - usedSectors) }

    static func name(_ bytes: [UInt8], _ offset: Int) -> String {
        let raw = bytes[offset..<(offset + 10)].map { ($0 >= 0x20 && $0 < 0x7f) ? Character(UnicodeScalar($0)) : "?" }
        return String(raw).trimmingCharacters(in: .whitespaces)
    }

    static func u16(_ bytes: [UInt8], _ offset: Int) -> Int {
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

    private static func file(_ fdr: [UInt8], sector: Int, auSize: Int? = nil, disk: TISectorReader? = nil) -> TIDiskFile {
        var chain: [Int]
        var continuations: [Int] = []
        if let auSize = auSize {
            (chain, continuations) = hardDiskDataSectors(fdr, sector: sector, auSize: auSize, disk: disk)
        } else {
            chain = floppyDataSectors(fdr)
        }
        return TIDiskFile(name: name(fdr, 0), sectors: u16(fdr, 14) + 1, type: fileType(fdr),
                          isProtected: (fdr[12] & 0x08) != 0, fdrSector: sector, fdr: fdr, dataSectors: chain,
                          continuationFDRs: continuations)
    }

    /// A file in TIFILES format: a 128-byte header made from its FDR, then its data sectors. Nil
    /// when the data chain doesn't cover the file or a sector can't be read.
    static func tifiles(_ file: TIDiskFile, _ disk: TISectorReader) -> [UInt8]? {
        let fdr = file.fdr
        guard fdr.count == 256, file.dataSectors.count == u16(fdr, 14) else {
            return nil
        }
        var bytes = tifilesHeader(fdr)
        for sector in file.dataSectors {
            guard let data = disk.readSector(sector), data.count == 256 else {
                return nil
            }
            bytes += data
        }
        return bytes
    }

    /// The 128-byte TIFILES header for a file with this FDR.
    static func tifilesHeader(_ fdr: [UInt8]) -> [UInt8] {
        var bytes = [UInt8](repeating: 0, count: 128)
        bytes[0] = 0x07
        for (i, c) in "TIFILES".utf8.enumerated() {
            bytes[1 + i] = c
        }
        bytes[8] = fdr[14]      // sectors
        bytes[9] = fdr[15]
        bytes[10] = fdr[12]     // flags
        bytes[11] = fdr[13]     // records per sector
        bytes[12] = fdr[16]     // EOF offset
        bytes[13] = fdr[17]     // record length
        bytes[14] = fdr[18]     // level 3 records, as stored in the FDR
        bytes[15] = fdr[19]
        for i in 0..<10 {
            bytes[16 + i] = fdr[i]
        }
        return bytes
    }

    /// A floppy FDR's data chain: 3-byte clusters from >1C, each a 12-bit start sector and the
    /// 12-bit file offset of its last sector.
    static func floppyDataSectors(_ fdr: [UInt8]) -> [Int] {
        let count = u16(fdr, 14)
        var sectors: [Int] = []
        var offset = 0x1c
        while (sectors.count < count && offset + 2 < 256) {
            let start = Int(fdr[offset]) | (Int(fdr[offset + 1] & 0x0f) << 8)
            let last = (Int(fdr[offset + 1]) >> 4) | (Int(fdr[offset + 2]) << 4)
            offset += 3
            guard (start != 0 || last != 0), last >= sectors.count else {
                break
            }
            for i in 0...(last - sectors.count) {
                sectors.append(start + i)
            }
        }
        return Array(sectors.prefix(count))
    }

    /// An HFDC hard disk FDR's data chain: after the "FI" signature at >1C and the links at
    /// >1E->27 (previous and next FDR AUs, this FDR's AU count, the FDIR, and the extended word:
    /// nibbles for the sector count's and VAR level 3 count's bits 16-19, and the sector within
    /// the previous and the next FDR's AU), 4-byte clusters from >28, each a start and end
    /// allocation unit. A file longer than one FDR's 54 clusters continues in further FDRs.
    static func hardDiskDataSectors(_ fdr: [UInt8], sector: Int, auSize: Int,
                                    disk: TISectorReader?) -> (sectors: [Int], continuations: [Int]) {
        guard isHardDiskFDR(fdr) else {
            return ([], [])
        }
        let count = u16(fdr, 14) | (Int(fdr[0x26] >> 4) << 16)
        var sectors: [Int] = []
        var continuations: [Int] = []
        var current = fdr
        var currentSector = sector
        var visited: Set<Int> = [sector]
        while (true) {
            var offset = 0x28
            while (sectors.count < count && offset + 3 < 256) {
                let start = u16(current, offset)
                let end = u16(current, offset + 2)
                offset += 4
                guard start != 0, end >= start else {
                    break
                }
                for sector in (start * auSize)..<((end + 1) * auSize) {
                    sectors.append(sector)
                }
            }
            let nextAU = u16(current, 0x20)
            guard sectors.count < count, nextAU != 0, visited.count < 64, let disk = disk,
                  let (next, nextFDR) = continuationFDR(after: currentSector, inAU: nextAU,
                                                        offset: Int(current[0x27] & 0x0f), of: fdr, auSize: auSize,
                                                        disk: disk, visited: visited) else {
                break
            }
            visited.insert(next)
            continuations.append(next)
            current = nextFDR
            currentSector = next
        }
        return (Array(sectors.prefix(count)), continuations)
    }

    /// The FDR that continues a file in allocation unit `au` (the previous FDR's >20), at sector
    /// `offset` of that AU (the low nibble of the previous FDR's >27; its high nibble is the
    /// offset back). The HFDC DSR puts a continuation in the next free sector of the FDR's own AU
    /// when there is one (FRAGA on fragtest.chd: FDR at 2608 in AU 1304, >20 = 1304, >27 = 1,
    /// continuation at 2609). If that sector doesn't hold one, the rest of the AU is tried. A
    /// continuation has "FI", the file's name, the same FDIR (>24), and >1E naming the previous
    /// FDR's AU.
    private static func continuationFDR(after current: Int, inAU au: Int, offset: Int, of first: [UInt8], auSize: Int,
                                        disk: TISectorReader, visited: Set<Int>) -> (Int, [UInt8])? {
        let start = au * auSize
        let named = offset < auSize ? [start + offset] : []
        for sector in named + Array(start..<(start + auSize)) where sector > current || au != current / auSize {
            guard !visited.contains(sector), let candidate = disk.readSector(sector), isHardDiskFDR(candidate),
                  candidate[0..<10] == first[0..<10], u16(candidate, 0x24) == u16(first, 0x24),
                  u16(candidate, 0x1e) == current / auSize else {
                continue
            }
            return (sector, candidate)
        }
        return nil
    }

    /// An HFDC hard disk FDR has "FI" at >1C.
    static func isHardDiskFDR(_ fdr: [UInt8]) -> Bool {
        return fdr.count == 256 && fdr[0x1c] == 0x46 && fdr[0x1d] == 0x49
    }

    /// Reads the catalog of a floppy (a VIB with "DSK"), a p-System volume or an HFDC hard disk.
    static func read(_ disk: TISectorReader) -> TIDiskCatalog? {
        if let volume = PSystemVolume.read(disk) {
            return volume
        }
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
        let bitmapSector = disk.floppyBitmapSector
        guard let bitmap = bitmapSector == 0 ? vib : disk.readSector(bitmapSector) else {
            return nil
        }
        let bitmapStart = bitmapSector == 0 ? 0x38 : 0
        var used = 0
        var usedBits: [Bool] = []
        for sector in 0..<min(total, (256 - bitmapStart) * 8) {
            let isUsed = (bitmap[bitmapStart + sector / 8] >> UInt8(sector % 8)) & 1 != 0
            usedBits.append(isUsed)
            if (isUsed) {
                used += 1
            }
        }

        func files(inFDIR fdirSector: Int) -> [TIDiskFile] {
            var files: [TIDiskFile] = []
            if let fdir = disk.readSector(fdirSector) {
                for i in 0..<127 {
                    let pointer = u16(fdir, i * 2)
                    if (pointer == 0) {
                        break
                    }
                    if let fdr = disk.readSector(pointer) {
                        files.append(file(fdr, sector: pointer))
                    }
                }
            }
            return files
        }
        // The Myarc HFDC's floppy directories (TIImageTool's Directory.java): three slots in the
        // VIB, each a 10-byte name at >14 + 12n and its file index sector at >1E + 12n (0 when
        // unused); the index holds FDR sector numbers, like sector 1. They don't nest.
        var subdirectories: [TIDiskDirectory] = []
        for slot in 0..<3 {
            let fdirSector = u16(vib, 0x1e + slot * 12)
            guard fdirSector > 1, fdirSector < total, vib[0x14 + slot * 12] > 0x20 else {
                continue
            }
            subdirectories.append(TIDiskDirectory(name: name(vib, 0x14 + slot * 12), files: files(inFDIR: fdirSector),
                                                  subdirectories: [], ddrSector: 0, fdirSector: fdirSector))
        }

        let density = (vib[19] < 2) ? "single" : ((vib[19] < 4) ? "double" : "high")
        let geometry = "\(vib[18]) side\(vib[18] == 1 ? "" : "s"), \(vib[17]) tracks, \(vib[12]) sectors/track, \(density) density"
        let root = TIDiskDirectory(name: name(vib, 0), files: files(inFDIR: 1), subdirectories: subdirectories)
        var catalog = TIDiskCatalog(volumeName: name(vib, 0), isHardDisk: false, totalSectors: total, usedSectors: used,
                                    geometry: geometry, root: root)
        catalog.map = TIDiskMap(root: root, isHardDisk: false, auSize: 1, totalUnits: total, used: usedBits)
        if (bitmapSector != 0) {
            catalog.map.roles[bitmapSector] = .allocationMap(firstAU: 0, lastAU: min(total, 2048) - 1)
        }
        return catalog
    }

    private static func readHardDisk(_ disk: TISectorReader, _ vib: [UInt8]) -> TIDiskCatalog? {
        let totalAUs = min(u16(vib, 0x0a), 0xf800)
        let auSize = Int((vib[0x10] >> 4) & 0x0f) + 1
        guard totalAUs > 0, totalAUs * auSize <= disk.sectorCount + auSize else {
            return nil
        }

        // Allocation map, one bit per AU from sector 1, most significant bit first
        var usedAUs = 0
        var usedBits: [Bool] = []
        var au = 0
        var mapSector = 1
        while (au < totalAUs && mapSector < 32), let map = disk.readSector(mapSector) {
            for byte in map {
                for bit in 0..<8 where au < totalAUs {
                    let isUsed = ((byte << UInt8(bit)) & 0x80) != 0
                    usedBits.append(isUsed)
                    if (isUsed) {
                        usedAUs += 1
                    }
                    au += 1
                }
            }
            mapSector += 1
        }

        var visited = Set<Int>()
        func directory(_ ddr: [UInt8], sector ddrSector: Int, depth: Int) -> TIDiskDirectory {
            var files: [TIDiskFile] = []
            let fdirSector = u16(ddr, 0x18) * auSize
            if let fdir = disk.readSector(fdirSector) {
                for i in 0..<127 {
                    let pointer = u16(fdir, i * 2) * auSize
                    if (pointer == 0) {
                        break
                    }
                    if let fdr = disk.readSector(pointer) {
                        files.append(file(fdr, sector: pointer, auSize: auSize, disk: disk))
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
                        subdirectories.append(directory(sub, sector: pointer, depth: depth + 1))
                    }
                }
            }
            return TIDiskDirectory(name: name(ddr, 0), files: files, subdirectories: subdirectories,
                                   ddrSector: ddrSector, fdirSector: fdirSector)
        }

        let geometry = "\(totalAUs) allocation units of \(auSize) sector\(auSize == 1 ? "" : "s")"
        let root = directory(vib, sector: 0, depth: 0)
        var catalog = TIDiskCatalog(volumeName: name(vib, 0), isHardDisk: true, totalSectors: totalAUs * auSize,
                                    usedSectors: usedAUs * auSize, geometry: geometry, root: root)
        catalog.map = TIDiskMap(root: root, isHardDisk: true, auSize: auSize, totalUnits: totalAUs, used: usedBits)
        return catalog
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
        if (isPSystem) {
            lines.append("Name             Blocks  Type        Date")
            lines.append("---------------  ------  ----------  ---------")
            for file in root.files {
                guard let info = file.pSystem else { continue }
                lines.append(file.name.padding(toLength: 15, withPad: " ", startingAt: 0) + "  " + String(info.blocks).leftPadded(6)
                             + "  " + file.type.padding(toLength: 10, withPad: " ", startingAt: 0) + "  " + info.date)
            }
            return lines.joined(separator: "\n")
        }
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
