//
//  TIDiskWriter.swift
//  TiMac
//
//  Imports a TIFILES file into a TI floppy or an HFDC hard disk file system: a new FDR, data
//  sectors from the free space, the allocation bitmap, and the name in the directory's sorted
//  file index. Every change is staged in memory and returned as sector writes, so nothing is
//  written unless the whole import fits.
//
//  Floppy (TI DSR layout): the VIB's bitmap at >38 (one bit per allocation unit, least
//  significant bit first), the FDIR in sector 1, FDRs from sector 2 and data from sector 34,
//  and up to 76 three-byte clusters of sector numbers in the FDR from >1C.
//  HFDC hard disk (as the Myarc DSR writes it, checked on geneve.chd): the allocation map in
//  sectors 1-31 (one bit per AU, most significant bit first), a directory's FDIR at its DDR's
//  >18 with the DDR's AU in its last word, the file count at the DDR's >16, and FDRs with "FI"
//  at >1C, the FDIR's AU at >24, the AU count at >22, dates at >14->1B and up to 54 four-byte
//  clusters of AUs from >28; a more fragmented file continues in further FDRs.
//
//  Files can also be deleted and renamed, and directories created, deleted (with everything in
//  them) and renamed: on a hard disk, a DDR and its file index in two AUs (consecutive when
//  possible, as the DSR writes them) listed by name in the parent's DDR from >1C; on a floppy,
//  one of the Myarc HFDC's three name and index slots in the VIB (root only).
//

import Foundation


/// A TIFILES file: its 128-byte header's descriptor fields and the data sectors after it.
struct TIFilesImage {
    /// The name stored in the header (bytes 16-25), when it has one
    let name: String?
    let flags: UInt8
    let recordsPerSector: UInt8
    let sectors: Int
    let eofOffset: UInt8
    let recordLength: UInt8
    /// The level 3 record count, as stored (FDR byte order)
    let level3: (UInt8, UInt8)
    let data: [UInt8]

    /// Reads a TIFILES file; nil with a reason when it isn't one.
    static func parse(_ bytes: [UInt8]) -> (image: TIFilesImage?, problem: String?) {
        guard bytes.count >= 128, bytes[0] == 0x07, bytes[1..<8].elementsEqual(Array("TIFILES".utf8)) else {
            return (nil, "It isn't a TIFILES file (no TIFILES header).")
        }
        let sectors = (Int(bytes[8]) << 8) | Int(bytes[9])
        guard bytes.count >= 128 + sectors * 256 else {
            return (nil, "It's shorter than its header says (\(sectors) sectors).")
        }
        let nameBytes = bytes[16..<26]
        var name: String? = nil
        if (nameBytes.allSatisfy({ $0 >= 0x20 && $0 < 0x7f }) && nameBytes.first != 0x20) {
            let text = String(decoding: nameBytes, as: UTF8.self).trimmingCharacters(in: .whitespaces)
            if (TIDiskWriter.isValidName(text)) {
                name = text
            }
        }
        let image = TIFilesImage(name: name, flags: bytes[10], recordsPerSector: bytes[11], sectors: sectors,
                                 eofOffset: bytes[12], recordLength: bytes[13], level3: (bytes[14], bytes[15]),
                                 data: Array(bytes[128..<(128 + sectors * 256)]))
        return (image, nil)
    }

    /// A TI file name from a Mac file name: upper case, up to the first period, without
    /// characters a TI name can't hold, at most 10 characters.
    static func nameFromFileName(_ fileName: String) -> String {
        let base = fileName.split(separator: ".", omittingEmptySubsequences: false).first.map(String.init) ?? fileName
        let cleaned = base.uppercased().unicodeScalars.filter { $0.value > 0x20 && $0.value < 0x7f && $0 != "." }
        let name = String(String.UnicodeScalarView(cleaned).prefix(10))
        return name.isEmpty ? "IMPORT" : name
    }
}


/// Why an import failed
struct TIDiskWriteError: Error {
    let message: String
}


enum TIDiskWriter {

    /// What an import changes: the sectors to write, in order
    typealias Changes = [(sector: Int, data: [UInt8])]

    /// A TI file name: 1 to 10 printable characters, no spaces or periods.
    static func isValidName(_ name: String) -> Bool {
        let scalars = Array(name.unicodeScalars)
        return !scalars.isEmpty && scalars.count <= 10
            && scalars.allSatisfy { $0.value > 0x20 && $0.value < 0x7f && $0 != "." }
    }

    /// The names already in a directory (floppy root or a hard disk directory)
    static func names(in directory: TIDiskDirectory) -> Set<String> {
        return Set(directory.files.map { $0.name })
    }

    /// Imports `file` as `name` into the disk's root (floppy) or `directory` (hard disk). With
    /// `replacing`, a file of that name is deleted first; without it, a clash is an error.
    static func importFile(_ file: TIFilesImage, name: String, disk: TISectorReader, catalog: TIDiskCatalog,
                           directory: TIDiskDirectory, replacing: Bool, date: Date = Date()) throws -> Changes {
        guard isValidName(name) else {
            throw TIDiskWriteError(message: "\"\(name)\" isn't a valid TI file name (1 to 10 characters, no spaces or periods).")
        }
        let staged = StagedDisk(disk: disk)
        if (catalog.isHardDisk) {
            try importHardDisk(file, name: name, disk: staged, directory: directory, replacing: replacing, date: date)
        } else {
            try importFloppy(file, name: name, disk: staged, directory: directory, replacing: replacing)
        }
        return staged.changes
    }

    // MARK: Staging

    /// The disk with the import's writes laid over it
    private final class StagedDisk: TISectorReader {
        let disk: TISectorReader
        private var written: [Int: [UInt8]] = [:]
        /// Sectors already read (a live floppy read decodes a whole track)
        private var cache: [Int: [UInt8]] = [:]
        private var order: [Int] = []

        init(disk: TISectorReader) {
            self.disk = disk
        }

        var sectorCount: Int { return disk.sectorCount }
        var floppyBitmapSector: Int { return disk.floppyBitmapSector }

        func readSector(_ sector: Int) -> [UInt8]? {
            if let data = written[sector] ?? cache[sector] {
                return data
            }
            let data = disk.readSector(sector)
            cache[sector] = data
            return data
        }

        func read(_ sector: Int) throws -> [UInt8] {
            guard let data = readSector(sector), data.count == 256 else {
                throw TIDiskWriteError(message: "Sector \(sector) can't be read.")
            }
            return data
        }

        func write(_ sector: Int, _ data: [UInt8]) {
            if (written[sector] == nil) {
                order.append(sector)
            }
            written[sector] = data
        }

        var changes: Changes {
            return order.map { ($0, written[$0]!) }
        }
    }

    private static func u16(_ bytes: [UInt8], _ offset: Int) -> Int {
        return (Int(bytes[offset]) << 8) | Int(bytes[offset + 1])
    }

    private static func put16(_ bytes: inout [UInt8], _ offset: Int, _ value: Int) {
        bytes[offset] = UInt8((value >> 8) & 0xff)
        bytes[offset + 1] = UInt8(value & 0xff)
    }

    private static func paddedName(_ name: String) -> [UInt8] {
        var bytes = Array(name.utf8.prefix(10))
        bytes += [UInt8](repeating: 0x20, count: 10 - bytes.count)
        return bytes
    }

    /// The descriptor fields every FDR shares (>00->13)
    static func baseFDR(_ file: TIFilesImage, name: String) -> [UInt8] {
        var fdr = [UInt8](repeating: 0, count: 256)
        fdr.replaceSubrange(0..<10, with: paddedName(name))
        fdr[0x0c] = file.flags
        fdr[0x0d] = file.recordsPerSector
        put16(&fdr, 0x0e, file.sectors)
        fdr[0x10] = file.eofOffset
        fdr[0x11] = file.recordLength
        fdr[0x12] = file.level3.0
        fdr[0x13] = file.level3.1
        return fdr
    }

    /// Runs of consecutive units from a sorted list
    private static func runs(_ units: [Int]) -> [(start: Int, count: Int)] {
        var result: [(start: Int, count: Int)] = []
        for unit in units {
            if let last = result.last, last.start + last.count == unit {
                result[result.count - 1].count += 1
            } else {
                result.append((unit, 1))
            }
        }
        return result
    }

    /// `count` free units: the first run long enough, else the first free ones in order.
    private static func allocate(_ count: Int, from start: Int, to end: Int, isFree: (Int) -> Bool) -> [Int]? {
        guard count > 0 else {
            return []
        }
        var run: [Int] = []
        var unit = start
        while (unit < end) {
            if (isFree(unit)) {
                run.append(unit)
                if (run.count == count) {
                    return run
                }
            } else {
                run.removeAll()
            }
            unit += 1
        }
        let free = (start..<end).filter(isFree)
        return (free.count >= count) ? Array(free.prefix(count)) : nil
    }

    // MARK: Floppy

    /// Floppy import into the root (file index in sector 1) or one of the Myarc HFDC's three floppy
    /// directories (its index sector named in the VIB).
    private static func importFloppy(_ file: TIFilesImage, name: String, disk: StagedDisk, directory: TIDiskDirectory,
                                     replacing: Bool) throws {
        var vib = try disk.read(0)
        guard vib[13...15].elementsEqual(Array("DSK".utf8)) else {
            throw TIDiskWriteError(message: "The disk has no TI file system.")
        }
        let total = min(u16(vib, 0x0a), disk.sectorCount)
        // The bitmap in the VIB (an AU per bit), or in its own sector (a sector per bit)
        let bitmapSector = disk.floppyBitmapSector
        var bitmap = bitmapSector == 0 ? [] : try disk.read(bitmapSector)
        let auSize = bitmapSector == 0 ? max(1, (total + 1599) / 1600) : 1
        let totalAUs = min((total + auSize - 1) / auSize, bitmapSector == 0 ? 1600 : 2048)
        func isUsed(_ au: Int) -> Bool {
            if (bitmapSector != 0) {
                return (bitmap[au / 8] >> UInt8(au % 8)) & 1 != 0
            }
            return (vib[0x38 + au / 8] >> UInt8(au % 8)) & 1 != 0
        }
        func setUsed(_ au: Int, _ used: Bool) {
            let mask = UInt8(1) << UInt8(au % 8)
            if (bitmapSector != 0) {
                bitmap[au / 8] = used ? (bitmap[au / 8] | mask) : (bitmap[au / 8] & ~mask)
                return
            }
            vib[0x38 + au / 8] = used ? (vib[0x38 + au / 8] | mask) : (vib[0x38 + au / 8] & ~mask)
        }

        let fdirSector = max(1, directory.fdirSector)
        var fdir = try disk.read(fdirSector)
        var entries: [Int] = []
        for i in 0..<127 {
            let pointer = u16(fdir, i * 2)
            if (pointer == 0) {
                break
            }
            entries.append(pointer)
        }
        let padded = paddedName(name)
        var fdrNames: [Int: [UInt8]] = [:]
        for pointer in entries {
            fdrNames[pointer] = Array(try disk.read(pointer)[0..<10])
        }
        if let existing = entries.first(where: { fdrNames[$0] == padded }) {
            guard replacing else {
                throw TIDiskWriteError(message: "\(directory.name) already has a file named \(name).")
            }
            let old = try disk.read(existing)
            setUsed(existing / auSize, false)
            for sector in TIDiskCatalog.floppyDataSectors(old) where sector < total {
                setUsed(sector / auSize, false)
            }
            entries.removeAll { $0 == existing }
        }
        guard entries.count < 127 else {
            throw TIDiskWriteError(message: "\(directory.name) is full (127 files).")
        }

        // The FDR goes in the first free unit from sector 2, the data from sector 34
        guard let fdrAU = allocate(1, from: max(1, 2 / auSize), to: totalAUs, isFree: { !isUsed($0) })?.first else {
            throw TIDiskWriteError(message: "The disk is full.")
        }
        setUsed(fdrAU, true)
        let fdrSector = fdrAU * auSize
        let neededAUs = (file.sectors + auSize - 1) / auSize
        let dataStart = (34 + auSize - 1) / auSize
        guard let dataAUs = allocate(neededAUs, from: dataStart, to: totalAUs, isFree: { !isUsed($0) })
                ?? allocate(neededAUs, from: 1, to: totalAUs, isFree: { !isUsed($0) }) else {
            throw TIDiskWriteError(message: "The disk doesn't have room: the file needs \(file.sectors + 1) sectors.")
        }
        let dataSectors = Array(dataAUs.sorted().flatMap { ($0 * auSize)..<($0 * auSize + auSize) }.prefix(file.sectors))
        let clusters = runs(dataSectors)
        guard clusters.count <= 76 else {
            throw TIDiskWriteError(message: "The disk's free space is too fragmented for one FDR (\(clusters.count) pieces, 76 at most).")
        }
        for au in dataAUs {
            setUsed(au, true)
        }

        var fdr = baseFDR(file, name: name)
        var offset = 0x1c
        var last = -1
        for cluster in clusters {
            last += cluster.count
            fdr[offset] = UInt8(cluster.start & 0xff)
            fdr[offset + 1] = UInt8((cluster.start >> 8) & 0x0f) | UInt8((last & 0x0f) << 4)
            fdr[offset + 2] = UInt8((last >> 4) & 0xff)
            offset += 3
        }

        entries.append(fdrSector)
        fdrNames[fdrSector] = padded
        entries.sort { fdrNames[$0]!.lexicographicallyPrecedes(fdrNames[$1]!) }
        fdir = [UInt8](repeating: 0, count: 256)
        for (i, pointer) in entries.enumerated() {
            put16(&fdir, i * 2, pointer)
        }

        for (i, sector) in dataSectors.enumerated() {
            disk.write(sector, Array(file.data[(i * 256)..<(i * 256 + 256)]))
        }
        disk.write(fdrSector, fdr)
        disk.write(fdirSector, fdir)
        disk.write(0, vib)
        if (bitmapSector != 0) {
            disk.write(bitmapSector, bitmap)
        }
    }

    // MARK: Hard disk

    private static func importHardDisk(_ file: TIFilesImage, name: String, disk: StagedDisk, directory: TIDiskDirectory,
                                       replacing: Bool, date: Date) throws {
        let vib = try disk.read(0)
        let totalAUs = min(u16(vib, 0x0a), 0xf800)
        let auSize = Int((vib[0x10] >> 4) & 0x0f) + 1
        guard totalAUs > 0 else {
            throw TIDiskWriteError(message: "The disk has no HFDC file system.")
        }

        // Allocation map: sectors 1-31, one bit per AU, most significant bit first
        var map: [Int: [UInt8]] = [:]
        func mapSector(_ au: Int) throws -> Int {
            let sector = 1 + au / 2048
            if (map[sector] == nil) {
                map[sector] = try disk.read(sector)
            }
            return sector
        }
        func isUsed(_ au: Int) -> Bool {
            guard let sector = try? mapSector(au) else { return true }
            return (map[sector]![(au % 2048) / 8] << UInt8(au % 8)) & 0x80 != 0
        }
        func setUsed(_ au: Int, _ used: Bool) throws {
            let sector = try mapSector(au)
            let mask = UInt8(0x80) >> UInt8(au % 8)
            let byte = (au % 2048) / 8
            map[sector]![byte] = used ? (map[sector]![byte] | mask) : (map[sector]![byte] & ~mask)
        }

        let ddrSector = directory.ddrSector
        var ddr = try disk.read(ddrSector)
        let fdirAU = u16(ddr, 0x18)
        let fdirSector = fdirAU * auSize
        var fdir = try disk.read(fdirSector)
        var entries: [Int] = []
        for i in 0..<127 {
            let pointer = u16(fdir, i * 2)
            if (pointer == 0) {
                break
            }
            entries.append(pointer)
        }
        let padded = paddedName(name)
        var fdrNames: [Int: [UInt8]] = [:]
        for au in entries {
            fdrNames[au] = Array(try disk.read(au * auSize)[0..<10])
        }
        var fileCount = Int(ddr[0x16])
        if let existing = entries.first(where: { fdrNames[$0] == padded }) {
            guard replacing else {
                throw TIDiskWriteError(message: "\(directory.name) already has a file named \(name).")
            }
            let sector = existing * auSize
            let old = try disk.read(sector)
            let chain = TIDiskCatalog.hardDiskDataSectors(old, sector: sector, auSize: auSize, disk: disk)
            var freed = Set([existing])
            freed.formUnion(chain.continuations.map { $0 / auSize })
            freed.formUnion(chain.sectors.map { $0 / auSize })
            for au in freed where au < totalAUs {
                try setUsed(au, false)
            }
            entries.removeAll { $0 == existing }
            fileCount = max(0, fileCount - 1)
        }
        guard entries.count < 127 else {
            throw TIDiskWriteError(message: "\(directory.name) is full (127 files).")
        }

        guard let fdrAU = allocate(1, from: 1, to: totalAUs, isFree: { !isUsed($0) })?.first else {
            throw TIDiskWriteError(message: "The disk is full.")
        }
        try setUsed(fdrAU, true)
        let neededAUs = (file.sectors + auSize - 1) / auSize
        guard let dataAUs = allocate(neededAUs, from: 1, to: totalAUs, isFree: { !isUsed($0) }) else {
            throw TIDiskWriteError(message: "The disk doesn't have room: the file needs \(neededAUs + 1) allocation units.")
        }
        for au in dataAUs {
            try setUsed(au, true)
        }
        // An FDR holds 54 clusters; a fragmented file continues in further FDRs. As the HFDC DSR
        // does, each goes in the next sector of the FDR's AU, then of a newly allocated AU.
        let clusters = runs(dataAUs.sorted())
        let groups = stride(from: 0, to: max(clusters.count, 1), by: 54).map {
            Array(clusters[$0..<min($0 + 54, clusters.count)])
        }
        guard groups.count <= 60 else {
            throw TIDiskWriteError(message: "The disk's free space is too fragmented (\(clusters.count) pieces).")
        }
        var fdrAUs = [fdrAU]
        while (fdrAUs.count * auSize < groups.count) {
            guard let au = allocate(1, from: 1, to: totalAUs, isFree: { !isUsed($0) })?.first else {
                throw TIDiskWriteError(message: "The disk doesn't have room for the file's descriptor records.")
            }
            try setUsed(au, true)
            fdrAUs.append(au)
        }
        let fdrPlaces = groups.indices.map { (au: fdrAUs[$0 / auSize], offset: $0 % auSize) }

        let (time, day) = hfdcTimestamp(date)
        var fileAU = 0
        for (k, group) in groups.enumerated() {
            var fdr = baseFDR(file, name: name)
            let ownAUs = group.reduce(0) { $0 + $1.count }
            put16(&fdr, 0x14, time)
            put16(&fdr, 0x16, day)
            put16(&fdr, 0x18, time)
            put16(&fdr, 0x1a, day)
            if (k > 0) {
                // A continuation (as the DSR writes one, seen on fragtest.chd): no flags, EOF
                // offset or level 3 count, and >0E is the file AU its clusters start at
                fdr[0x0c] = 0
                put16(&fdr, 0x0e, fileAU)
                fdr[0x10] = 0
                fdr[0x12] = 0
                fdr[0x13] = 0
            }
            fdr[0x1c] = 0x46    // "FI"
            fdr[0x1d] = 0x49
            var links = 0
            if (k > 0) {
                put16(&fdr, 0x1e, fdrPlaces[k - 1].au)
                links |= fdrPlaces[k - 1].offset << 4
            }
            if (k + 1 < groups.count) {
                put16(&fdr, 0x20, fdrPlaces[k + 1].au)
                links |= fdrPlaces[k + 1].offset
            }
            put16(&fdr, 0x22, ownAUs)
            put16(&fdr, 0x24, fdirAU)
            put16(&fdr, 0x26, links)
            var offset = 0x28
            for cluster in group {
                put16(&fdr, offset, cluster.start)
                put16(&fdr, offset + 2, cluster.start + cluster.count - 1)
                offset += 4
            }
            disk.write(fdrPlaces[k].au * auSize + fdrPlaces[k].offset, fdr)
            fileAU += ownAUs
        }
        // The rest of the FDRs' AUs is cleared, so no stale FDR there looks like a continuation
        for (i, au) in fdrAUs.enumerated() {
            for offset in 0..<auSize where i * auSize + offset >= groups.count {
                disk.write(au * auSize + offset, [UInt8](repeating: 0, count: 256))
            }
        }

        entries.append(fdrAU)
        fdrNames[fdrAU] = padded
        entries.sort { fdrNames[$0]!.lexicographicallyPrecedes(fdrNames[$1]!) }
        let parent = (fdir[254], fdir[255])
        fdir = [UInt8](repeating: 0, count: 256)
        for (i, au) in entries.enumerated() {
            put16(&fdir, i * 2, au)
        }
        fdir[254] = parent.0
        fdir[255] = parent.1
        ddr[0x16] = UInt8(min(fileCount + 1, 127))

        let dataSectors = Array(dataAUs.sorted().flatMap { ($0 * auSize)..<($0 * auSize + auSize) }.prefix(file.sectors))
        for (i, sector) in dataSectors.enumerated() {
            disk.write(sector, Array(file.data[(i * 256)..<(i * 256 + 256)]))
        }
        disk.write(fdirSector, fdir)
        disk.write(ddrSector, ddr)
        for sector in map.keys.sorted() {
            disk.write(sector, map[sector]!)
        }
    }

    /// The HFDC's packed time (hhhhhmmm mmmsssss, seconds / 2) and date (yyyyyyym mmmddddd,
    /// years from 1900 modulo 100)
    static func hfdcTimestamp(_ date: Date) -> (time: Int, date: Int) {
        let parts = Calendar(identifier: .gregorian).dateComponents([.year, .month, .day, .hour, .minute, .second], from: date)
        let time = ((parts.hour ?? 0) << 11) | ((parts.minute ?? 0) << 5) | ((parts.second ?? 0) / 2)
        let day = (((parts.year ?? 2000) % 100) << 9) | ((parts.month ?? 1) << 5) | (parts.day ?? 1)
        return (time, day)
    }
}


// MARK: - Deleting and renaming files, creating, deleting and renaming directories

extension TIDiskWriter {

    /// Deletes `file` from `directory`: its descriptor records and data are freed, and it leaves
    /// the directory's file index.
    static func deleteFile(_ file: TIDiskFile, in directory: TIDiskDirectory, disk: TISectorReader,
                           catalog: TIDiskCatalog) throws -> Changes {
        let volume = try Volume(disk: StagedDisk(disk: disk), isHardDisk: catalog.isHardDisk)
        let index = try volume.fileIndex(of: directory)
        let entry = try volume.entry(of: file, in: index, directory: directory)
        try volume.free(entry: entry)
        try volume.writeFileIndex(index.sector, index.entries.filter { $0 != entry })
        if (catalog.isHardDisk) {
            try volume.changeCount(at: directory.ddrSector, offset: 0x16, by: -1)
        }
        return volume.disk.changes
    }

    /// Renames `file` in `directory` (every descriptor record of a hard disk file) and re-sorts
    /// the file index.
    static func renameFile(_ file: TIDiskFile, to name: String, in directory: TIDiskDirectory, disk: TISectorReader,
                           catalog: TIDiskCatalog) throws -> Changes {
        try checkNewName(name, in: directory, replacing: file.name)
        let volume = try Volume(disk: StagedDisk(disk: disk), isHardDisk: catalog.isHardDisk)
        let index = try volume.fileIndex(of: directory)
        let entry = try volume.entry(of: file, in: index, directory: directory)
        let first = volume.fdrSector(of: entry)
        var sectors = [first]
        if (catalog.isHardDisk) {
            // Found before the rename, since continuations are matched by the first FDR's name
            sectors += TIDiskCatalog.hardDiskDataSectors(try volume.disk.read(first), sector: first,
                                                         auSize: volume.auSize, disk: volume.disk).continuations
        }
        for sector in sectors {
            var fdr = try volume.disk.read(sector)
            fdr.replaceSubrange(0..<10, with: paddedName(name))
            volume.disk.write(sector, fdr)
        }
        try volume.writeFileIndex(index.sector, index.entries)
        return volume.disk.changes
    }

    /// Sets or clears `file`'s protect flag (bit >08 of its first descriptor record's byte >0C).
    static func setProtected(_ file: TIDiskFile, _ protected: Bool, in directory: TIDiskDirectory, disk: TISectorReader,
                             catalog: TIDiskCatalog) throws -> Changes {
        let volume = try Volume(disk: StagedDisk(disk: disk), isHardDisk: catalog.isHardDisk)
        let entry = try volume.entry(of: file, in: try volume.fileIndex(of: directory), directory: directory)
        let sector = volume.fdrSector(of: entry)
        var fdr = try volume.disk.read(sector)
        fdr[0x0c] = protected ? (fdr[0x0c] | 0x08) : (fdr[0x0c] & ~0x08)
        volume.disk.write(sector, fdr)
        return volume.disk.changes
    }

    /// Creates an empty directory named `name` in `parent`: on a hard disk, any directory; on a
    /// floppy, the root, which holds three at most.
    static func createDirectory(named name: String, in parent: TIDiskDirectory, disk: TISectorReader,
                                catalog: TIDiskCatalog, date: Date = Date()) throws -> Changes {
        try checkNewName(name, in: parent, replacing: nil)
        let volume = try Volume(disk: StagedDisk(disk: disk), isHardDisk: catalog.isHardDisk)
        if (catalog.isHardDisk) {
            let count = Int(try volume.disk.read(parent.ddrSector)[0x17])
            guard count < 114 else {
                throw TIDiskWriteError(message: "\(parent.name) already holds 114 directories, the most a directory can.")
            }
            // The DDR, then its file index in the next AU, as the DSR places them
            guard let aus = try volume.allocate(2, from: 1)?.sorted() else {
                throw TIDiskWriteError(message: "The disk doesn't have room for a directory (two allocation units).")
            }
            let (ddrAU, fdirAU) = (aus[0], aus[1])
            let (time, day) = hfdcTimestamp(date)
            var ddr = [UInt8](repeating: 0, count: 256)
            ddr.replaceSubrange(0..<10, with: paddedName(name))
            put16(&ddr, 0x0a, u16(try volume.disk.read(0), 0x0a))
            ddr.replaceSubrange(0x0d..<0x10, with: Array("DIR".utf8))
            put16(&ddr, 0x12, time)
            put16(&ddr, 0x14, day)
            put16(&ddr, 0x18, fdirAU)
            put16(&ddr, 0x1a, parent.ddrSector / volume.auSize)
            var fdir = [UInt8](repeating: 0, count: 256)
            put16(&fdir, 254, ddrAU)
            volume.disk.write(ddrAU * volume.auSize, ddr)
            volume.disk.write(fdirAU * volume.auSize, fdir)
            var subdirectories = try volume.subdirectoryList(of: parent.ddrSector)
            subdirectories.append(ddrAU)
            try volume.writeSubdirectoryList(of: parent.ddrSector, subdirectories)
        } else {
            guard parent.fdirSector <= 1 else {
                throw TIDiskWriteError(message: "Floppy directories hold only files: the Myarc HFDC keeps up to three directories, in the root.")
            }
            let slots = try volume.floppyDirectorySlots()
            guard slots.count < 3 else {
                throw TIDiskWriteError(message: "The disk already has three directories, the most a floppy can hold.")
            }
            // The file index goes from sector 33, after the FDRs, as TIImageTool places it
            guard let au = try volume.allocate(1, from: max(1, (33 + volume.auSize - 1) / volume.auSize))?.first
                    ?? volume.allocate(1, from: 1)?.first else {
                throw TIDiskWriteError(message: "The disk is full.")
            }
            let sector = au * volume.auSize
            volume.disk.write(sector, [UInt8](repeating: 0, count: 256))
            try volume.writeFloppyDirectorySlots(slots + [(paddedName(name), sector)])
        }
        return volume.disk.changes
    }

    /// Deletes `directory` from `parent`, with every file and directory in it.
    static func deleteDirectory(_ directory: TIDiskDirectory, in parent: TIDiskDirectory, disk: TISectorReader,
                                catalog: TIDiskCatalog) throws -> Changes {
        let volume = try Volume(disk: StagedDisk(disk: disk), isHardDisk: catalog.isHardDisk)
        if (catalog.isHardDisk) {
            let ddrAU = directory.ddrSector / volume.auSize
            var subdirectories = try volume.subdirectoryList(of: parent.ddrSector)
            guard directory.ddrSector > 0, subdirectories.contains(ddrAU) else {
                throw TIDiskWriteError(message: "\(directory.name) isn't in \(parent.name) any more.")
            }
            var visited = Set<Int>()
            try volume.freeHardDiskDirectory(ddrAU, depth: 0, visited: &visited)
            subdirectories.removeAll { $0 == ddrAU }
            try volume.writeSubdirectoryList(of: parent.ddrSector, subdirectories)
        } else {
            var slots = try volume.floppyDirectorySlots()
            guard let slot = slots.firstIndex(where: { $0.fdirSector == directory.fdirSector }) else {
                throw TIDiskWriteError(message: "\(directory.name) isn't on the disk any more.")
            }
            let index = try volume.fileIndex(of: directory)
            for entry in index.entries {
                try volume.free(entry: entry)
            }
            try volume.setUsed(directory.fdirSector / volume.auSize, false)
            slots.remove(at: slot)
            try volume.writeFloppyDirectorySlots(slots)
        }
        return volume.disk.changes
    }

    /// Renames `directory` in `parent` and re-sorts the parent's list of directories.
    static func renameDirectory(_ directory: TIDiskDirectory, to name: String, in parent: TIDiskDirectory,
                                disk: TISectorReader, catalog: TIDiskCatalog) throws -> Changes {
        try checkNewName(name, in: parent, replacing: directory.name)
        let volume = try Volume(disk: StagedDisk(disk: disk), isHardDisk: catalog.isHardDisk)
        if (catalog.isHardDisk) {
            let subdirectories = try volume.subdirectoryList(of: parent.ddrSector)
            guard directory.ddrSector > 0, subdirectories.contains(directory.ddrSector / volume.auSize) else {
                throw TIDiskWriteError(message: "\(directory.name) isn't in \(parent.name) any more.")
            }
            var ddr = try volume.disk.read(directory.ddrSector)
            ddr.replaceSubrange(0..<10, with: paddedName(name))
            volume.disk.write(directory.ddrSector, ddr)
            try volume.writeSubdirectoryList(of: parent.ddrSector, subdirectories)
        } else {
            var slots = try volume.floppyDirectorySlots()
            guard let slot = slots.firstIndex(where: { $0.fdirSector == directory.fdirSector }) else {
                throw TIDiskWriteError(message: "\(directory.name) isn't on the disk any more.")
            }
            slots[slot].name = paddedName(name)
            try volume.writeFloppyDirectorySlots(slots)
        }
        return volume.disk.changes
    }

    /// A new name must be valid and not taken by another file or directory in `directory`.
    private static func checkNewName(_ name: String, in directory: TIDiskDirectory, replacing old: String?) throws {
        guard isValidName(name) else {
            throw TIDiskWriteError(message: "\"\(name)\" isn't a valid TI name (1 to 10 characters, no spaces or periods).")
        }
        guard name != old else {
            throw TIDiskWriteError(message: "The name is unchanged.")
        }
        if (directory.files.contains(where: { $0.name == name })) {
            throw TIDiskWriteError(message: "\(directory.name) already has a file named \(name).")
        }
        if (directory.subdirectories.contains(where: { $0.name == name })) {
            throw TIDiskWriteError(message: "\(directory.name) already has a directory named \(name).")
        }
    }

    /// A file system's allocation map and directories, read and written through staged sectors.
    private final class Volume {
        let disk: StagedDisk
        let isHardDisk: Bool
        /// Sectors per allocation unit
        let auSize: Int
        let totalAUs: Int
        let totalSectors: Int

        init(disk: StagedDisk, isHardDisk: Bool) throws {
            self.disk = disk
            self.isHardDisk = isHardDisk
            let vib = try disk.read(0)
            if (isHardDisk) {
                totalAUs = min(u16(vib, 0x0a), 0xf800)
                auSize = Int((vib[0x10] >> 4) & 0x0f) + 1
                totalSectors = totalAUs * auSize
                guard totalAUs > 0 else {
                    throw TIDiskWriteError(message: "The disk has no HFDC file system.")
                }
            } else {
                guard vib[13...15].elementsEqual(Array("DSK".utf8)) else {
                    throw TIDiskWriteError(message: "The disk has no TI file system.")
                }
                totalSectors = min(u16(vib, 0x0a), disk.sectorCount)
                auSize = disk.floppyBitmapSector == 0 ? max(1, (totalSectors + 1599) / 1600) : 1
                totalAUs = min((totalSectors + auSize - 1) / auSize, disk.floppyBitmapSector == 0 ? 1600 : 2048)
            }
        }

        // MARK: Allocation

        /// The bit for an AU: in the VIB from >38 or the floppy's bitmap sector, least significant
        /// first (floppy), or in sectors 1-31, most significant first (hard disk)
        private func bit(_ au: Int) -> (sector: Int, byte: Int, mask: UInt8) {
            if (isHardDisk) {
                return (1 + au / 2048, (au % 2048) / 8, UInt8(0x80) >> UInt8(au % 8))
            }
            let sector = disk.floppyBitmapSector
            return (sector, (sector == 0 ? 0x38 : 0) + au / 8, UInt8(1) << UInt8(au % 8))
        }

        func isUsed(_ au: Int) -> Bool {
            let place = bit(au)
            guard au < totalAUs, let sector = disk.readSector(place.sector), sector.count == 256 else {
                return true
            }
            return sector[place.byte] & place.mask != 0
        }

        /// Marks an AU used or free. AU 0 (the VIB) never changes.
        func setUsed(_ au: Int, _ used: Bool) throws {
            guard au > 0, au < totalAUs else { return }
            let place = bit(au)
            var sector = try disk.read(place.sector)
            sector[place.byte] = used ? (sector[place.byte] | place.mask) : (sector[place.byte] & ~place.mask)
            disk.write(place.sector, sector)
        }

        /// `count` free AUs from `start` (a contiguous run if there is one), marked used
        func allocate(_ count: Int, from start: Int) throws -> [Int]? {
            guard let aus = TIDiskWriter.allocate(count, from: start, to: totalAUs, isFree: { !self.isUsed($0) }) else {
                return nil
            }
            for au in aus {
                try setUsed(au, true)
            }
            return aus
        }

        // MARK: Files

        /// A directory's file index: its sector, and its entries (FDR sectors on a floppy, FDR AUs
        /// on a hard disk)
        func fileIndex(of directory: TIDiskDirectory) throws -> (sector: Int, entries: [Int]) {
            let sector = isHardDisk ? u16(try disk.read(directory.ddrSector), 0x18) * auSize : max(1, directory.fdirSector)
            let fdir = try disk.read(sector)
            var entries: [Int] = []
            for i in 0..<127 {
                let pointer = u16(fdir, i * 2)
                if (pointer == 0) {
                    break
                }
                entries.append(pointer)
            }
            return (sector, entries)
        }

        func fdrSector(of entry: Int) -> Int {
            return isHardDisk ? entry * auSize : entry
        }

        /// The index entry of a catalog file
        func entry(of file: TIDiskFile, in index: (sector: Int, entries: [Int]), directory: TIDiskDirectory) throws -> Int {
            guard let entry = index.entries.first(where: { fdrSector(of: $0) == file.fdrSector }),
                  Array(try disk.read(file.fdrSector)[0..<10]) == paddedName(file.name) else {
                throw TIDiskWriteError(message: "\(file.name) isn't in \(directory.name) any more.")
            }
            return entry
        }

        /// Writes a file index with its entries sorted by name. A hard disk index keeps its last
        /// word, its DDR's AU.
        func writeFileIndex(_ sector: Int, _ entries: [Int]) throws {
            let named = try entries.map { (entry: $0, name: Array(try disk.read(fdrSector(of: $0))[0..<10])) }
            var fdir = try disk.read(sector)
            let last = (fdir[254], fdir[255])
            fdir = [UInt8](repeating: 0, count: 256)
            for (i, item) in named.sorted(by: { $0.name.lexicographicallyPrecedes($1.name) }).enumerated() {
                put16(&fdir, i * 2, item.entry)
            }
            if (isHardDisk) {
                fdir[254] = last.0
                fdir[255] = last.1
            }
            disk.write(sector, fdir)
        }

        /// Frees a file's FDRs and data
        func free(entry: Int) throws {
            let sector = fdrSector(of: entry)
            let fdr = try disk.read(sector)
            var aus = Set([sector / auSize])
            if (isHardDisk) {
                let chain = TIDiskCatalog.hardDiskDataSectors(fdr, sector: sector, auSize: auSize, disk: disk)
                aus.formUnion(chain.continuations.map { $0 / auSize })
                aus.formUnion(chain.sectors.map { $0 / auSize })
            } else {
                aus.formUnion(TIDiskCatalog.floppyDataSectors(fdr).filter { $0 < totalSectors }.map { $0 / auSize })
            }
            for au in aus {
                try setUsed(au, false)
            }
        }

        /// Adds `delta` to a count byte of a hard disk DDR (>16 files, >17 directories)
        func changeCount(at ddrSector: Int, offset: Int, by delta: Int) throws {
            var ddr = try disk.read(ddrSector)
            ddr[offset] = UInt8(max(0, min(255, Int(ddr[offset]) + delta)))
            disk.write(ddrSector, ddr)
        }

        // MARK: Hard disk directories

        /// The DDR AUs of a hard disk directory's subdirectories (>1C on, count at >17)
        func subdirectoryList(of ddrSector: Int) throws -> [Int] {
            let ddr = try disk.read(ddrSector)
            var list: [Int] = []
            for i in 0..<min(Int(ddr[0x17]), 114) {
                let pointer = u16(ddr, 0x1c + i * 2)
                if (pointer == 0) {
                    break
                }
                list.append(pointer)
            }
            return list
        }

        /// Writes a directory's subdirectory list sorted by name, and its count
        func writeSubdirectoryList(of ddrSector: Int, _ list: [Int]) throws {
            let named = try list.map { (au: $0, name: Array(try disk.read($0 * auSize)[0..<10])) }
            var ddr = try disk.read(ddrSector)
            let entries = min(max(Int(ddr[0x17]), list.count), 114)
            ddr.replaceSubrange(0x1c..<(0x1c + entries * 2), with: [UInt8](repeating: 0, count: entries * 2))
            for (i, item) in named.sorted(by: { $0.name.lexicographicallyPrecedes($1.name) }).enumerated() {
                put16(&ddr, 0x1c + i * 2, item.au)
            }
            ddr[0x17] = UInt8(list.count)
            disk.write(ddrSector, ddr)
        }

        /// Frees a hard disk directory, its files and its subdirectories
        func freeHardDiskDirectory(_ ddrAU: Int, depth: Int, visited: inout Set<Int>) throws {
            guard depth < 16, ddrAU > 0, visited.insert(ddrAU).inserted else { return }
            let ddr = try disk.read(ddrAU * auSize)
            let fdirAU = u16(ddr, 0x18)
            if (fdirAU > 0) {
                let fdir = try disk.read(fdirAU * auSize)
                for i in 0..<127 {
                    let pointer = u16(fdir, i * 2)
                    if (pointer == 0) {
                        break
                    }
                    try free(entry: pointer)
                }
                try setUsed(fdirAU, false)
            }
            for sub in try subdirectoryList(of: ddrAU * auSize) {
                try freeHardDiskDirectory(sub, depth: depth + 1, visited: &visited)
            }
            try setUsed(ddrAU, false)
        }

        // MARK: Floppy directories

        /// The Myarc HFDC's floppy directories in use: a 10-byte name at >14 + 12n and the file
        /// index sector at >1E + 12n
        func floppyDirectorySlots() throws -> [(name: [UInt8], fdirSector: Int)] {
            let vib = try disk.read(0)
            var slots: [(name: [UInt8], fdirSector: Int)] = []
            for slot in 0..<3 {
                let fdirSector = u16(vib, 0x1e + slot * 12)
                if (fdirSector > 1 && fdirSector < totalSectors && vib[0x14 + slot * 12] > 0x20) {
                    slots.append((Array(vib[(0x14 + slot * 12)..<(0x1e + slot * 12)]), fdirSector))
                }
            }
            return slots
        }

        /// Writes the floppy directory slots sorted by name; unused slots are zeros.
        func writeFloppyDirectorySlots(_ slots: [(name: [UInt8], fdirSector: Int)]) throws {
            var vib = try disk.read(0)
            let sorted = slots.sorted { $0.name.lexicographicallyPrecedes($1.name) }
            for slot in 0..<3 {
                let offset = 0x14 + slot * 12
                vib.replaceSubrange(offset..<(offset + 12), with: [UInt8](repeating: 0, count: 12))
                if (slot < sorted.count) {
                    vib.replaceSubrange(offset..<(offset + 10), with: sorted[slot].name)
                    put16(&vib, offset + 10, sorted[slot].fdirSector)
                }
            }
            disk.write(0, vib)
        }
    }
}
