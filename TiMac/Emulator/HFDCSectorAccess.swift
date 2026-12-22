//
//  HFDCSectorAccess.swift
//  TiMac
//
//  Logical sector access to the disks in the HFDC's drives, for the Disk Explorer. Call these
//  while the CPU is between instructions (TMS9900CPU.synchronized).
//

import Foundation


/// How a floppy's logical sectors map onto its tracks.
struct FloppySectorLayout {
    let sectorsPerTrack: Int
    let tracksPerSide: Int
    let sides: Int
    let cellSize: Int
    let doubleStep: Bool

    var encoding: Int { return TI99FloppyFormat.getEncoding(cellSize) }
    var sectorCount: Int { return sectorsPerTrack * tracksPerSide * sides }

    /// Side 0 tracks run inwards, then side 1 tracks run outwards.
    func location(_ sector: Int) -> (cylinder: Int, head: Int, logicalTrack: Int, id: Int) {
        var track = sector / sectorsPerTrack
        var head = 0
        if (track >= tracksPerSide) {
            head = 1
            track = 2 * tracksPerSide - 1 - track
        }
        return (doubleStep ? track * 2 : track, head, track, sector % sectorsPerTrack)
    }

    /// The logical sector of an ID field (logical track, head, sector ID); the inverse of `location`.
    func logicalSector(track: Int, head: Int, id: Int) -> Int? {
        guard track >= 0, track < tracksPerSide, head >= 0, head < sides, id >= 0, id < sectorsPerTrack else {
            return nil
        }
        let logicalTrack = (head == 0) ? track : 2 * tracksPerSide - 1 - track
        return logicalTrack * sectorsPerTrack + id
    }
}


extension MyarcHFDC {

    // MARK: Floppies

    /// Finds the recording of the disk in a drive from its first track and its VIB.
    func floppyLayout(_ index: Int) -> FloppySectorLayout? {
        return floppies[index].image.flatMap(Self.layout)
    }

    private static func layout(_ image: FloppyImage) -> FloppySectorLayout? {
        var best: (cellSize: Int, count: Int)? = nil
        for cellSize in [2000, 4000, 1000] {
            let count = Self.decodeTrack(image, cylinder: 0, head: 0, cellSize: cellSize, sectors: 36).found
            if (count >= 3 && count > (best?.count ?? 0)) {
                best = (cellSize, count)
            }
        }
        guard let (cellSize, count) = best else {
            return nil
        }
        let sectorsPerTrack = (cellSize == 4000) ? 9 : ((cellSize == 1000) ? 36 : (count > 16 ? 18 : 16))

        // Tracks and sides from the VIB, else from the image
        var tracksPerSide = min(image.tracks, 40)
        var sides = image.heads
        let track0 = Self.decodeTrack(image, cylinder: 0, head: 0, cellSize: cellSize, sectors: sectorsPerTrack)
        if let index = track0.ids.firstIndex(of: 0) {
            let vib = Array(track0.data[(index * 256)..<(index * 256 + 256)])
            if (vib[13] == 0x44 && vib[14] == 0x53 && vib[15] == 0x4b && vib[17] > 0 && vib[18] > 0) {
                tracksPerSide = Int(vib[17])
                sides = min(Int(vib[18]), image.heads)
            }
        }
        let doubleStep = image.tracks > 44 && tracksPerSide <= 44
        return FloppySectorLayout(sectorsPerTrack: sectorsPerTrack, tracksPerSide: tracksPerSide, sides: sides,
                                  cellSize: cellSize, doubleStep: doubleStep)
    }

    private static func decodeTrack(_ image: FloppyImage, cylinder: Int, head: Int, cellSize: Int,
                                    sectors: Int) -> (found: Int, data: [UInt8], ids: [Int]) {
        guard cylinder < image.tracks, head < image.heads else {
            return (0, [], [])
        }
        let bitstream = FloppyFormatHelpers.generateBitstreamFromTrack(track: cylinder, head: head, cellSize: cellSize, image: image)
        var data = [UInt8](repeating: 0, count: 36 * 256 + 256)
        var ids = [Int](repeating: -1, count: 40)
        // Track 1 keeps getSectors from stopping early at track 0, head 0
        let found = TI99FloppyFormat.getSectors(bitstream, TI99FloppyFormat.getEncoding(cellSize), cellSize, 1, head,
                                                sectors, &data, &ids)
        return (found, data, Array(ids.prefix(sectors)))
    }

    func readFloppySector(_ index: Int, _ sector: Int, layout: FloppySectorLayout) -> [UInt8]? {
        guard let image = floppies[index].image, sector >= 0, sector < layout.sectorCount else {
            return nil
        }
        let place = layout.location(sector)
        let track = Self.decodeTrack(image, cylinder: place.cylinder, head: place.head, cellSize: layout.cellSize,
                                     sectors: layout.sectorsPerTrack)
        guard let position = track.ids.firstIndex(of: place.id), position < track.found else {
            return nil
        }
        return Array(track.data[(position * 256)..<(position * 256 + 256)])
    }

    /// All logical sectors in order, decoding each track once (missing sectors read as zeros).
    func readFloppyDump(_ index: Int, layout: FloppySectorLayout) -> [UInt8] {
        guard let image = floppies[index].image else {
            return [UInt8](repeating: 0, count: layout.sectorCount * 256)
        }
        return Self.dump(image, layout: layout).bytes
    }

    /// All logical sectors of an image; nil when any can't be found.
    static func completeDump(_ image: FloppyImage) -> [UInt8]? {
        guard let layout = layout(image) else { return nil }
        let dump = dump(image, layout: layout)
        return dump.found == layout.sectorCount ? dump.bytes : nil
    }

    private static func dump(_ image: FloppyImage, layout: FloppySectorLayout) -> (bytes: [UInt8], found: Int) {
        var dump = [UInt8](repeating: 0, count: layout.sectorCount * 256)
        var found = 0
        let tracks = layout.tracksPerSide * layout.sides
        for logical in 0..<tracks {
            let place = layout.location(logical * layout.sectorsPerTrack)
            let track = Self.decodeTrack(image, cylinder: place.cylinder, head: place.head, cellSize: layout.cellSize,
                                         sectors: layout.sectorsPerTrack)
            for (position, id) in track.ids.enumerated() where position < track.found && id >= 0 && id < layout.sectorsPerTrack {
                found += 1
                let target = (logical * layout.sectorsPerTrack + id) * 256
                for i in 0..<256 {
                    dump[target + i] = track.data[position * 256 + i]
                }
            }
        }
        return (dump, found)
    }

    /// The sectors found on one logical track (logical sector / sectors per track), by sector ID.
    func readFloppyTrack(_ index: Int, logicalTrack logical: Int, layout: FloppySectorLayout) -> [Int: [UInt8]] {
        guard let image = floppies[index].image, logical >= 0, logical < layout.tracksPerSide * layout.sides else {
            return [:]
        }
        let place = layout.location(logical * layout.sectorsPerTrack)
        let track = Self.decodeTrack(image, cylinder: place.cylinder, head: place.head, cellSize: layout.cellSize,
                                     sectors: layout.sectorsPerTrack)
        var sectors: [Int: [UInt8]] = [:]
        for (position, id) in track.ids.enumerated() where position < track.found && id >= 0 && id < layout.sectorsPerTrack {
            sectors[id] = Array(track.data[(position * 256)..<(position * 256 + 256)])
        }
        return sectors
    }

    /// Rewrites the sector's track with the standard layout, keeping the other sectors.
    func writeFloppySector(_ index: Int, _ sector: Int, layout: FloppySectorLayout, data newData: [UInt8]) -> Bool {
        return writeFloppySectors(index, [(sector, newData)], layout: layout)
    }

    /// Writes several sectors, regenerating each track they're on once. Every sector's track is
    /// checked before anything is written, so a failure changes nothing.
    func writeFloppySectors(_ index: Int, _ sectors: [(sector: Int, data: [UInt8])], layout: FloppySectorLayout,
                            ignoringWriteProtect: Bool = false) -> Bool {
        let drive = floppies[index]
        guard let image = drive.image, ignoringWriteProtect || !drive.wptR(),
              sectors.allSatisfy({ $0.sector >= 0 && $0.sector < layout.sectorCount && $0.data.count == 256 }) else {
            return false
        }
        struct TrackKey: Hashable { let cylinder: Int; let head: Int }
        var tracks: [TrackKey: (logicalTrack: Int, data: [UInt8], ids: [Int])] = [:]
        var order: [TrackKey] = []
        for (sector, newData) in sectors {
            let place = layout.location(sector)
            let key = TrackKey(cylinder: place.cylinder, head: place.head)
            if (tracks[key] == nil) {
                let decoded = Self.decodeTrack(image, cylinder: place.cylinder, head: place.head, cellSize: layout.cellSize,
                                               sectors: layout.sectorsPerTrack)
                tracks[key] = (place.logicalTrack, decoded.data, decoded.ids)
                order.append(key)
            }
            guard let position = tracks[key]!.ids.firstIndex(of: place.id) else {
                return false
            }
            tracks[key]!.data.replaceSubrange((position * 256)..<(position * 256 + 256), with: newData)
        }
        let offsets = (0..<layout.sectorsPerTrack).map { $0 * 256 }
        for key in order {
            let track = tracks[key]!
            if (layout.encoding == FloppyImage.fm) {
                TI99FloppyFormat.generateFMTrackFromSectors(image, track.data, layout.sectorsPerTrack, track.ids, offsets,
                                                            key.cylinder, track.logicalTrack, key.head)
            } else {
                TI99FloppyFormat.generateMFMTrackFromSectors(image, track.data, layout.sectorsPerTrack, track.ids, offsets,
                                                             key.cylinder, track.logicalTrack, key.head)
            }
        }
        drive.trackEdited()
        return true
    }


    // MARK: Hard disks

    /// The hard disk's cylinders, heads and sectors per track.
    func hardDiskGeometry(_ index: Int) -> (cylinders: Int, heads: Int, sectors: Int)? {
        guard let disk = harddisks[index], let geometry = try? disk.chd.readGeometry() else {
            return nil
        }
        return (geometry.cylinders, geometry.heads, geometry.sectors)
    }

    func hardDiskSectorCount(_ index: Int) -> Int {
        guard let disk = harddisks[index], let geometry = try? disk.chd.readGeometry() else {
            return 0
        }
        return geometry.cylinders * geometry.heads * geometry.sectors
    }

    func readHardDiskSector(_ index: Int, _ sector: Int) -> [UInt8]? {
        guard let disk = harddisks[index] else {
            return nil
        }
        // Tracks the controller changed may still be in the drive's cache
        disk.flush()
        var buffer = [UInt8](repeating: 0, count: 256)
        do {
            try disk.chd.readUnits(sector, bytes: 256, into: &buffer)
        } catch {
            return nil
        }
        return buffer
    }

    func writeHardDiskSector(_ index: Int, _ sector: Int, data: [UInt8]) -> Bool {
        return writeHardDiskSectors(index, [(sector, data)])
    }

    /// Writes several sectors to the CHD, flushing and reloading the track cache once.
    func writeHardDiskSectors(_ index: Int, _ sectors: [(sector: Int, data: [UInt8])]) -> Bool {
        guard let disk = harddisks[index], disk.chd.isWritable else {
            return false
        }
        disk.flush()
        defer { disk.reloadCache() }
        do {
            for (sector, data) in sectors {
                try disk.chd.writeUnits(sector, bytes: 256, from: data)
                disk.writeCallback?(sector..<(sector + 1))
            }
        } catch {
            return false
        }
        return true
    }
}
