//
//  FloppyTrackDecoder.swift
//  TI994A
//
//  Lists every address mark on a track as recorded, for the Disk Explorer's Track tab: each ID
//  field (cylinder, head, sector, size code, CRC) and the data field that follows it, whatever
//  their sizes, order or CRCs, plus the track's bytes as the FD1771's Read Track would see them.
//  Copy protection lives here (bad CRCs, duplicate or out-of-range IDs, odd sizes), which the
//  logical sector reader skips over. Hard disk tracks are decoded the same way, from their cells.
//

import Foundation


struct FloppyTrackField: Identifiable, Equatable, Sendable {
    let id: Int
    /// Byte offset of the ID mark from the index pulse (16 cells per byte)
    let offset: Int
    let cylinder: Int
    let head: Int
    let sector: UInt8
    let sizeCode: UInt8
    /// Bytes in the data field the ID announces
    let size: Int
    let idCRCOK: Bool
    /// Byte offset of the data mark
    let dataOffset: Int?
    /// The data address mark (>FB normal, >F8 deleted, >F9/>FA FD1771 user marks); nil when no data field followed
    let dataMark: UInt8?
    /// Bytes read for the data field
    let data: [UInt8]
    let dataCRCOK: Bool
    /// Another ID earlier on this track had the same cylinder, head and sector
    let isDuplicate: Bool
}


struct FloppyTrackDump: Equatable, Sendable {
    let isMFM: Bool
    let isHardDisk: Bool
    let cellSize: Int
    /// Track length in bytes (cells / 16)
    let length: Int
    let fields: [FloppyTrackField]
    /// Data address marks with no ID field in front of them
    let orphanDataMarks: Int
    let isUnformatted: Bool
    /// The track's bytes from the index, realigned at each address mark as Read Track does
    let raw: [UInt8]
    /// Which bytes of `raw` are address marks (and MFM sync bytes)
    let rawMarks: [Bool]

    var encodingName: String {
        if (isHardDisk) { return "MFM hard disk" }
        return isMFM ? (cellSize == 1000 ? "MFM HD" : "MFM") : "FM"
    }
}


enum FloppyTrackDecoder {

    /// Decodes a floppy track, trying the given cell size first, then the others, and keeping the
    /// one that finds the most ID fields.
    static func decode(_ image: FloppyImage, cylinder: Int, head: Int, preferredCellSize: Int?) -> FloppyTrackDump? {
        guard cylinder >= 0, cylinder < image.tracks, head >= 0, head < image.heads else {
            return nil
        }
        var sizes = [4000, 2000, 1000]
        if let preferred = preferredCellSize, let i = sizes.firstIndex(of: preferred) {
            sizes.remove(at: i)
            sizes.insert(preferred, at: 0)
        }
        var best: FloppyTrackDump? = nil
        for cellSize in sizes {
            let cells = FloppyFormatHelpers.generateBitstreamFromTrack(track: cylinder, head: head, cellSize: cellSize, image: image)
            let dump = decode(cells, isMFM: cellSize != 4000, cellSize: cellSize)
            if (best == nil || dump.fields.count > best!.fields.count) {
                best = dump
            }
            // The preferred recording found something: done
            if (cellSize == sizes[0] && dump.fields.count > 0) {
                break
            }
        }
        return best
    }

    /// Reads the data bits of the byte in the 16 cells after `position` (clock cell first).
    private static func byte(_ cells: [Bool], _ position: Int) -> UInt8? {
        guard position >= 0, position + 16 <= cells.count else {
            return nil
        }
        var value: UInt8 = 0
        for i in 0..<8 {
            value = (value << 1) | (cells[position + 2 * i + 1] ? 1 : 0)
        }
        return value
    }

    private static func bytes(_ cells: [Bool], _ position: Int, _ count: Int) -> [UInt8]? {
        var result: [UInt8] = []
        result.reserveCapacity(count)
        for i in 0..<count {
            guard let b = byte(cells, position + 16 * i) else {
                return nil
            }
            result.append(b)
        }
        return result
    }

    private enum Mark {
        case id(UInt8)
        case data(UInt8)
    }

    /// Hard disk ID marks carry the cylinder's top bits (MFMHDGenericFormat.cylinderToIdent)
    private static func hardDiskIdentCylinder(_ mark: UInt8) -> Int? {
        switch (mark) {
        case 0xfe: return 0
        case 0xff: return 256
        case 0xfc: return 512
        case 0xfd: return 768
        default: return nil
        }
    }

    /// Finds the next address mark at or after `start`: the mark, the cell just past it, and its first cell.
    private static func nextMark(_ cells: [Bool], from start: Int, isMFM: Bool, isHardDisk: Bool) -> (mark: Mark, end: Int, position: Int)? {
        var shift: UInt16 = 0
        var i = start
        while (i < cells.count) {
            shift = (shift << 1) | (cells[i] ? 1 : 0)
            i += 1
            guard i - start >= 16 else {
                continue
            }
            if (!isMFM) {
                // FM marks: data byte with clock >C7
                switch (shift) {
                case 0xf57e: return (.id(0xfe), i, i - 16)
                case 0xf56f: return (.data(0xfb), i, i - 16)
                case 0xf56a: return (.data(0xf8), i, i - 16)
                case 0xf56b: return (.data(0xf9), i, i - 16)
                case 0xf56e: return (.data(0xfa), i, i - 16)
                default: break
                }
            } else if (shift == 0x4489) {
                // Floppies: three >A1 sync bytes (missing clock), then the mark byte. The HFDC's
                // hard disks write one >A1.
                let position = i - 16
                var markAt = i
                if (!isHardDisk) {
                    guard sync(cells, i), sync(cells, i + 16) else {
                        continue
                    }
                    markAt = i + 32
                }
                guard let mark = byte(cells, markAt) else {
                    continue
                }
                let end = markAt + 16
                if (isHardDisk ? hardDiskIdentCylinder(mark) != nil : mark == 0xfe) {
                    return (.id(mark), end, position)
                }
                switch (mark) {
                case 0xfb, 0xf8, 0xf9, 0xfa: return (.data(mark), end, position)
                default: break
                }
            }
        }
        return nil
    }

    private static func sync(_ cells: [Bool], _ position: Int) -> Bool {
        guard position + 16 <= cells.count else {
            return false
        }
        var value: UInt16 = 0
        for i in 0..<16 {
            value = (value << 1) | (cells[position + i] ? 1 : 0)
        }
        return value == 0x4489
    }

    private static func crc(_ prefix: [UInt8], _ data: [UInt8]) -> UInt16 {
        var crc: UInt16 = 0xffff
        for b in prefix {
            crc = ccittCRC16One(crc, b)
        }
        for b in data {
            crc = ccittCRC16One(crc, b)
        }
        return crc
    }

    /// The track's bytes from the index, as Read Track returns them: 16 cells a byte, realigned
    /// at each address mark or MFM sync.
    private static func rawBytes(_ cells: [Bool], isMFM: Bool) -> (bytes: [UInt8], marks: [Bool]) {
        var bytes: [UInt8] = []
        var marks: [Bool] = []
        bytes.reserveCapacity(cells.count / 16 + 1)
        marks.reserveCapacity(cells.count / 16 + 1)
        var shift: UInt16 = 0
        var byteEnd = 16
        func dataBits(_ value: UInt16) -> UInt8 {
            var result: UInt8 = 0
            for bit in stride(from: 14, through: 0, by: -2) {
                result = (result << 1) | UInt8((value >> UInt16(bit)) & 1)
            }
            return result
        }
        for i in 0..<cells.count {
            shift = (shift << 1) | (cells[i] ? 1 : 0)
            let end = i + 1
            var isMark = false
            if (end >= 16) {
                if (isMFM) {
                    isMark = (shift == 0x4489)
                } else {
                    isMark = (shift == 0xf57e || shift == 0xf56f || shift == 0xf56a || shift == 0xf56b || shift == 0xf56e || shift == 0xf77a)
                }
            }
            if (isMark && end != byteEnd) {
                // Resynchronize on the mark
                byteEnd = end
            }
            if (end == byteEnd) {
                bytes.append(dataBits(shift))
                marks.append(isMark)
                byteEnd += 16
            }
        }
        // An MFM mark byte follows its last >A1
        if (isMFM) {
            for i in 1..<max(1, marks.count) where marks[i - 1] && !marks[i] {
                if ([0xfe, 0xff, 0xfc, 0xfd, 0xfb, 0xf8, 0xf9, 0xfa] as [UInt8]).contains(bytes[i]) {
                    marks[i] = true
                }
            }
        }
        return (bytes, marks)
    }

    static func decode(_ cells: [Bool], isMFM: Bool, cellSize: Int, isHardDisk: Bool = false) -> FloppyTrackDump {
        let isUnformatted = !cells.contains(true)
        var fields: [FloppyTrackField] = []
        var orphans = 0
        var seen = Set<Int>()
        // Gap allowed between an ID's CRC and its data mark (MAME's FDC gives up after 30 or 43 bytes)
        let dataWindow = (isMFM ? 43 : 30) * 16 + 32
        var position = 0
        var pending: (mark: Mark, end: Int, position: Int)? = nil
        while (!isUnformatted) {
            guard let found = pending ?? nextMark(cells, from: position, isMFM: isMFM, isHardDisk: isHardDisk) else {
                break
            }
            pending = nil
            position = found.end
            let syncPrefix: [UInt8] = isMFM ? (isHardDisk ? [0xa1] : [0xa1, 0xa1, 0xa1]) : []
            switch (found.mark) {
            case .data:
                orphans += 1
            case .id(let idMark):
                guard let header = bytes(cells, found.end, 6) else {
                    position = cells.count
                    break
                }
                let idCRCOK = crc(syncPrefix + [idMark], Array(header[0..<4])) == (UInt16(header[4]) << 8 | UInt16(header[5]))
                var cylinder = Int(header[0])
                var head = Int(header[1])
                let size: Int
                if (isHardDisk) {
                    cylinder |= hardDiskIdentCylinder(idMark) ?? 0
                    cylinder |= (head & 0x70) << 4
                    head &= 0x0f
                    size = (Int(header[3]) + 1) * 128
                } else {
                    size = 128 << Int(header[3] & 3)
                }
                let idEnd = found.end + 6 * 16
                position = idEnd
                var dataMark: UInt8? = nil
                var dataOffset: Int? = nil
                var data: [UInt8] = []
                var dataCRCOK = false
                if let next = nextMark(cells, from: idEnd, isMFM: isMFM, isHardDisk: isHardDisk) {
                    if case .data(let m) = next.mark, next.position - idEnd <= dataWindow {
                        dataMark = m
                        dataOffset = next.position / 16
                        let raw = bytes(cells, next.end, size + 2) ?? []
                        if (raw.count == size + 2) {
                            data = Array(raw[0..<size])
                            dataCRCOK = crc(syncPrefix + [m], data) == (UInt16(raw[size]) << 8 | UInt16(raw[size + 1]))
                            position = next.end + (size + 2) * 16
                        } else {
                            // Runs past the index: keep what's there
                            var partial: [UInt8] = []
                            var p = next.end
                            while let b = byte(cells, p), partial.count < size {
                                partial.append(b)
                                p += 16
                            }
                            data = partial
                            position = cells.count
                        }
                    } else {
                        // Not this ID's data: look at that mark next
                        pending = next
                    }
                }
                let key = (cylinder << 16) | (head << 8) | Int(header[2])
                let isDuplicate = !seen.insert(key).inserted
                fields.append(FloppyTrackField(id: fields.count, offset: found.position / 16,
                                               cylinder: cylinder, head: head, sector: header[2], sizeCode: header[3], size: size,
                                               idCRCOK: idCRCOK, dataOffset: dataOffset, dataMark: dataMark, data: data,
                                               dataCRCOK: dataCRCOK, isDuplicate: isDuplicate))
            }
            if (position >= cells.count) {
                break
            }
        }
        let raw = isUnformatted ? (bytes: [UInt8](), marks: [Bool]()) : rawBytes(cells, isMFM: isMFM)
        return FloppyTrackDump(isMFM: isMFM, isHardDisk: isHardDisk, cellSize: cellSize, length: cells.count / 16,
                               fields: fields, orphanDataMarks: orphans, isUnformatted: isUnformatted,
                               raw: raw.bytes, rawMarks: raw.marks)
    }
}
