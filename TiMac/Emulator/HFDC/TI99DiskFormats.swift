//
//  TI99DiskFormats.swift
//  TiMac
//
//  TI-99 floppy images: the sector dump format (V9T9, .dsk) and the track dump format (PC99, .tdf).
//  Ported from MAME's lib/formats/ti99_dsk.cpp (LGPL-2.1+, Michael Zapf).
//

import Foundation


/// Shared code of the two TI-99 formats (MAME's ti99_floppy_format).
class TI99FloppyFormat: FloppyImageFormat, @unchecked Sendable {
    static let sectorSize = 256

    var name: String { return "" }
    var supportsSave: Bool { return true }

    func identify(_ io: ImageBytes, formFactor: UInt32, variants: [UInt32]) -> Int { return 0 }

    // Per-format parts
    func minHeads() -> Int { return 1 }
    func determineSizes(_ io: ImageBytes) -> (cellSize: Int, sectorCount: Int, heads: Int, tracks: Int) { return (0, 0, 0, 0) }
    func getTrackSize(_ sectorCount: Int) -> Int { return 0 }
    func loadTrack(_ io: ImageBytes, _ sectordata: inout [UInt8], _ sector: inout [Int], _ secoffset: inout [Int],
                   head: Int, track: Int, sectorCount: Int, trackCount: Int) {}
    func writeTrack(_ io: inout ImageBytes, _ sectordata: [UInt8], _ sector: [Int], track: Int, head: Int,
                    sectorCount: Int, trackCount: Int) {}

    static func getEncoding(_ cellSize: Int) -> Int {
        return (cellSize == 4000) ? FloppyImage.fm : FloppyImage.mfm
    }

    /// Load the image from disk and convert it into a sequence of flux levels.
    func load(_ io: ImageBytes, formFactor: UInt32, variants: [UInt32], image: FloppyImage) -> Bool {
        var fileSize = io.length
        var (_, sectorCount, heads, logTrackCount) = determineSizes(io)
        guard sectorCount > 0 else {
            return false
        }

        let (trackCount, _) = image.getMaximalGeometry()
        let driveHighTPI = (trackCount > 44)
        let trackSize = getTrackSize(sectorCount)

        if (((fileSize - 768) % (Self.sectorSize * 360)) == 0) {
            fileSize -= 768
        }

        if ((heads == 1) && (fileSize > trackSize * 40)) {
            heads = 2
        }

        let imgTrackCount = fileSize / (trackSize * heads)
        var imgHighTPI = (imgTrackCount > 44)
        var skipTrack = false
        if (logTrackCount == 0) {
            logTrackCount = imgTrackCount
        }

        if (imgHighTPI && !driveHighTPI) {
            imgHighTPI = false
            skipTrack = true     // only read the even numbered tracks
        }

        let doubleStep = (driveHighTPI && logTrackCount <= 44)
        let firstTimeDouble = (driveHighTPI && !imgHighTPI)

        var sectordata = [UInt8](repeating: 0, count: 36 * Self.sectorSize)
        var sectornmb = [Int](repeating: 0, count: 36)
        var sectoroff = [Int](repeating: 0, count: 36)

        for head in 0..<heads {
            var track = 0
            while (track < imgTrackCount) {
                let trackid = (doubleStep && !firstTimeDouble) ? track / 2 : track
                loadTrack(io, &sectordata, &sectornmb, &sectoroff, head: head, track: track,
                          sectorCount: sectorCount, trackCount: imgTrackCount)

                if (doubleStep) {
                    if (firstTimeDouble) {
                        generateTrackFromSectors(image, sectordata, sectorCount, sectornmb, sectoroff, track * 2, trackid, head)
                        generateTrackFromSectors(image, sectordata, sectorCount, sectornmb, sectoroff, track * 2 + 1, trackid, head)
                    } else {
                        generateTrackFromSectors(image, sectordata, sectorCount, sectornmb, sectoroff, track, trackid, head)
                    }
                } else {
                    let drivetrack = skipTrack ? track / 2 : track
                    generateTrackFromSectors(image, sectordata, sectorCount, sectornmb, sectoroff, drivetrack, drivetrack, head)
                }
                if (skipTrack) {
                    track += 1
                }
                track += 1
            }
        }
        return true
    }

    private func generateTrackFromSectors(_ image: FloppyImage, _ sectordata: [UInt8], _ sectorCount: Int,
                                          _ sectornmb: [Int], _ secoffset: [Int], _ track: Int, _ trackid: Int, _ head: Int) {
        // A 40-track image in a 40-track drive can't double-step past the drive's last track
        guard track < image.tracks, head < image.heads else {
            return
        }
        if (sectorCount < 10) {
            Self.generateFMTrackFromSectors(image, sectordata, sectorCount, sectornmb, secoffset, track, trackid, head)
        } else {
            Self.generateMFMTrackFromSectors(image, sectordata, sectorCount, sectornmb, secoffset, track, trackid, head)
        }
    }

    /// Save all tracks to the image file.
    func save(_ io: inout ImageBytes, variants: [UInt32], image: FloppyImage) -> Bool {
        var sectordata = [UInt8](repeating: 0, count: 9216)   // max size (36*256)
        let cellsizes = [2000, 4000, 1000, 2000]

        // Do we use double-stepping?
        // If our image was loaded into a 80-track drive, we will always write 80 tracks.
        var (trackCount, _) = image.getMaximalGeometry()
        if (trackCount > 80) {
            trackCount = 80
        } else if (trackCount > 35 && trackCount < 80) {
            trackCount = 40
        } else {
            trackCount = 35
        }

        var attempt = 0
        var sector = [Int](repeating: 0, count: 36)
        var seccount = 0
        var head = 0
        var cellSize = cellsizes[0]
        var encoding = Self.getEncoding(cellSize)
        var expectedSectors = Self.expectedSectors(cellSize)

        while (head < 2) {
            for track in 0..<trackCount {
                // Retrieve the cells from the flux sequence. This also delivers the actual track size.
                let bitstream = FloppyFormatHelpers.generateBitstreamFromTrack(track: track, head: head, cellSize: cellSize, image: image)
                seccount = Self.getSectors(bitstream, encoding, cellSize, track, head, expectedSectors, &sectordata, &sector)

                // We may have more sectors in MFM (18). This is OK in track 0; otherwise we need to restart the process.
                if (track == 0 && head == 0) {
                    if (seccount == 18 && expectedSectors == 16) {
                        expectedSectors = 18
                    }
                } else {
                    if (seccount == 18 && expectedSectors == 16) {
                        // Start over, assuming 18 sectors/track. (MAME restarts without changing the
                        // expectation, which never ends.)
                        expectedSectors = 18
                        head = -1
                        break
                    }
                }

                if (seccount < 3 && track == 0) {
                    if (head == 0) {
                        // Bad cell size.
                        attempt += 1
                        if (attempt == 4) {
                            // Unsupported cell size or unformatted medium.
                            return false
                        }
                        // Pick a new cell size
                        cellSize = cellsizes[attempt]
                        encoding = Self.getEncoding(cellSize)
                        expectedSectors = Self.expectedSectors(cellSize)
                        head = -1
                        break
                    } else {
                        // head 0 already done, but head 1 failing
                        if (minHeads() == 1) {
                            // Saving as single-sided
                            break
                        }
                        // Saving empty tracks on second side
                    }
                }

                // Save to the file
                writeTrack(&io, sectordata, sector, track: track, head: head, sectorCount: seccount, trackCount: trackCount)
            }
            head += 1
        }
        return true
    }

    /// MAME expects 16 (MFM) or 9 (FM) sectors. High density (1000 ns cells) holds 36, which MAME's
    /// save doesn't handle; this expects 36 there so HD disks save completely.
    private static func expectedSectors(_ cellSize: Int) -> Int {
        if (cellSize == 1000) {
            return 36
        }
        return (getEncoding(cellSize) == FloppyImage.mfm) ? 16 : 9
    }

    // Gap parameter indices
    private static let gap0 = 0, gap1 = 1, gap2 = 2, gap3 = 3, gapByte = 4, sync = 5

    /// Build a new track from sector contents.
    static func generateFMTrackFromSectors(_ image: FloppyImage, _ sectordata: [UInt8], _ sectorCount: Int,
                                           _ sectornmb: [Int], _ secoffset: [Int], _ track: Int, _ trackid: Int, _ head: Int) {
        var buffer: [UInt32] = []
        let param = [10, 26, 11, 28, 0xff, 6]
        let cellSize: UInt32 = 4000
        let cellCount = 200_000_000 / Int(cellSize)
        buffer.reserveCapacity(cellCount)

        let sectorpartlen = 2 * param[sync] + 10 + param[gap2] + sectorSize + param[gap3]
        var tracklen = param[gap1] + sectorCount * sectorpartlen
        if (param[gap0] != 0) {
            tracklen += param[gap0] + param[sync] + 1
        }
        let gap4 = cellCount / 16 - tracklen

        var crc: UInt16 = 0
        let gb = UInt32(param[gapByte])
        for _ in 0..<param[gap0] { FloppyFormatHelpers.fmW(&buffer, 8, gb, cellSize) }
        for _ in 0..<param[sync] { FloppyFormatHelpers.fmW(&buffer, 8, 0x00, cellSize) }
        FloppyFormatHelpers.rawW(&buffer, 16, 0xf77a, cellSize)  // IXAM
        for _ in 0..<param[gap1] { FloppyFormatHelpers.fmW(&buffer, 8, gb, cellSize) }

        for j in 0..<sectorCount {
            if (sectornmb[j] == -1) {
                // Missing sector
                for _ in 0..<sectorpartlen { FloppyFormatHelpers.rawW(&buffer, 16, 0x0000, cellSize) }
            } else {
                for _ in 0..<param[sync] { FloppyFormatHelpers.fmW(&buffer, 8, 0x00, cellSize) }
                FloppyFormatHelpers.rawW(&buffer, 16, 0xf57e, cellSize)  // IDAM
                crc = ccittCRC16One(0xffff, 0xfe)
                for value in [trackid, head, sectornmb[j], 0x01] {
                    FloppyFormatHelpers.fmW(&buffer, 8, UInt32(value & 0xff), cellSize)
                    crc = ccittCRC16One(crc, UInt8(value & 0xff))
                }
                FloppyFormatHelpers.fmW(&buffer, 8, UInt32(crc >> 8), cellSize)
                FloppyFormatHelpers.fmW(&buffer, 8, UInt32(crc & 0xff), cellSize)
                for _ in 0..<param[gap2] { FloppyFormatHelpers.fmW(&buffer, 8, gb, cellSize) }
                for _ in 0..<param[sync] { FloppyFormatHelpers.fmW(&buffer, 8, 0x00, cellSize) }
                FloppyFormatHelpers.rawW(&buffer, 16, 0xf56f, cellSize)  // DAM
                crc = ccittCRC16One(0xffff, 0xfb)
                for k in 0..<sectorSize {
                    let byte = sectordata[secoffset[j] + k]
                    FloppyFormatHelpers.fmW(&buffer, 8, UInt32(byte), cellSize)
                    crc = ccittCRC16One(crc, byte)
                }
                FloppyFormatHelpers.fmW(&buffer, 8, UInt32(crc >> 8), cellSize)
                FloppyFormatHelpers.fmW(&buffer, 8, UInt32(crc & 0xff), cellSize)
                for _ in 0..<param[gap3] { FloppyFormatHelpers.fmW(&buffer, 8, gb, cellSize) }
            }
        }

        for _ in 0..<max(gap4, 0) { FloppyFormatHelpers.fmW(&buffer, 8, gb, cellSize) }
        FloppyFormatHelpers.generateTrackFromLevels(track: track, head: head, trackbuf: buffer, splicePos: 0, image: image)
    }

    static func generateMFMTrackFromSectors(_ image: FloppyImage, _ sectordata: [UInt8], _ sectorCount: Int,
                                            _ sectornmb: [Int], _ secoffset: [Int], _ track: Int, _ trackid: Int, _ head: Int) {
        var buffer: [UInt32] = []
        let mfm16param = [80, 50, 22, 50, 0x4e, 12]
        let mfm18param = [10, 30, 22, 21, 0x4e, 12]
        var param = mfm18param
        var cellSize: UInt32 = 2000
        if (sectorCount < 30) {
            cellSize = 2000
            if (sectorCount == 16) {
                param = mfm16param
            }
        } else {
            cellSize = 1000
        }

        let cellCount = 200_000_000 / Int(cellSize)
        buffer.reserveCapacity(cellCount)
        let sectorpartlen = 2 * param[sync] + 16 + param[gap2] + sectorSize + param[gap3]
        var tracklen = param[gap1] + sectorCount * sectorpartlen
        if (param[gap0] != 0) {
            tracklen += param[gap0] + param[sync] + 4
        }
        let gap4 = cellCount / 16 - tracklen

        var crc: UInt16 = 0
        let gb = UInt32(param[gapByte])
        for _ in 0..<param[gap0] { FloppyFormatHelpers.mfmW(&buffer, 8, gb, cellSize) }
        for _ in 0..<param[sync] { FloppyFormatHelpers.mfmW(&buffer, 8, 0x00, cellSize) }
        for _ in 0..<3 { FloppyFormatHelpers.rawW(&buffer, 16, 0x5224, cellSize) }
        FloppyFormatHelpers.mfmW(&buffer, 8, 0xfc, cellSize)
        for _ in 0..<param[gap1] { FloppyFormatHelpers.mfmW(&buffer, 8, gb, cellSize) }

        for j in 0..<sectorCount {
            if (sectornmb[j] == -1) {
                // Missing sector
                for _ in 0..<sectorpartlen { FloppyFormatHelpers.rawW(&buffer, 16, 0x0000, cellSize) }
            } else {
                for _ in 0..<param[sync] { FloppyFormatHelpers.mfmW(&buffer, 8, 0x00, cellSize) }
                for _ in 0..<3 { FloppyFormatHelpers.rawW(&buffer, 16, 0x4489, cellSize) }
                FloppyFormatHelpers.mfmW(&buffer, 8, 0xfe, cellSize)
                crc = 0xb230   // pre-init including IDAM
                for value in [trackid, head, sectornmb[j], 0x01] {
                    FloppyFormatHelpers.mfmW(&buffer, 8, UInt32(value & 0xff), cellSize)
                    crc = ccittCRC16One(crc, UInt8(value & 0xff))
                }
                FloppyFormatHelpers.mfmW(&buffer, 8, UInt32(crc >> 8), cellSize)
                FloppyFormatHelpers.mfmW(&buffer, 8, UInt32(crc & 0xff), cellSize)
                for _ in 0..<param[gap2] { FloppyFormatHelpers.mfmW(&buffer, 8, gb, cellSize) }
                for _ in 0..<param[sync] { FloppyFormatHelpers.mfmW(&buffer, 8, 0x00, cellSize) }
                for _ in 0..<3 { FloppyFormatHelpers.rawW(&buffer, 16, 0x4489, cellSize) }
                FloppyFormatHelpers.mfmW(&buffer, 8, 0xfb, cellSize)
                crc = 0xe295   // pre-init including DAM
                for k in 0..<sectorSize {
                    let byte = sectordata[secoffset[j] + k]
                    FloppyFormatHelpers.mfmW(&buffer, 8, UInt32(byte), cellSize)
                    crc = ccittCRC16One(crc, byte)
                }
                FloppyFormatHelpers.mfmW(&buffer, 8, UInt32(crc >> 8), cellSize)
                FloppyFormatHelpers.mfmW(&buffer, 8, UInt32(crc & 0xff), cellSize)
                for _ in 0..<param[gap3] { FloppyFormatHelpers.mfmW(&buffer, 8, gb, cellSize) }
            }
        }

        for _ in 0..<max(gap4, 0) { FloppyFormatHelpers.mfmW(&buffer, 8, gb, cellSize) }
        FloppyFormatHelpers.generateTrackFromLevels(track: track, head: head, trackbuf: buffer, splicePos: 0, image: image)
    }

    private enum SectorState {
        case fmIDAM, a1IDAM1, a1IDAM2, a1IDAM3, mfmIDAM, mfmIdent, header, fmDAM, a1DAM1, a1DAM2, a1DAM3, mfmDAM, data
    }

    /// Retrieve all sectors from the track, given as a bitstream. The sectors are assumed to have a
    /// length of 256 bytes, and their sequence is stored in the secnumber array.
    static func getSectors(_ bitstream: [Bool], _ encoding: Int, _ cellSize: Int, _ track: Int, _ head: Int, _ sectors: Int,
                           _ sectordata: inout [UInt8], _ secnumber: inout [Int]) -> Int {
        var bitpos = 0
        var lastpos = 0
        var spos = 0
        var seccount = 0
        var shiftReg: UInt16 = 0
        var databyte: UInt8 = 0
        var rep = 0
        var cursect = 0
        var foundsectors: UInt64 = 0

        // MAME allows 18 MFM sectors; high density tracks hold 36
        let maxsect = (encoding == FloppyImage.mfm) ? ((cellSize == 1000) ? 36 : 18) : 9
        let first: SectorState = (encoding == FloppyImage.mfm) ? .a1IDAM1 : .fmIDAM
        var state = first
        let isMFM = (encoding == FloppyImage.mfm)

        while (bitpos < bitstream.count) {
            shiftReg = (shiftReg << 1) | (bitstream[bitpos] ? 1 : 0)
            if (((bitpos - lastpos) & 1) == 0) {
                databyte = (databyte << 1) | UInt8(shiftReg & 1)
            }

            switch (state) {
            case .fmIDAM:
                if (shiftReg == 0xf57e) {
                    state = .header
                    lastpos = bitpos
                    rep = 0
                }
            case .a1IDAM1:
                if (shiftReg == 0x4489) {
                    state = .a1IDAM2
                    lastpos = bitpos
                }
            case .a1IDAM2, .a1IDAM3:
                if (bitpos - lastpos == 16) {
                    if (shiftReg == 0x4489) {
                        state = (state == .a1IDAM2) ? .a1IDAM3 : .mfmIdent
                    } else {
                        state = .a1IDAM1
                    }
                    lastpos = bitpos
                }
            case .mfmIdent:
                if (bitpos - lastpos == 16) {
                    if (databyte != 0xfe) {
                        state = .a1IDAM1
                    } else {
                        rep = 0
                        state = .header
                    }
                    lastpos = bitpos
                }
            case .header:
                if (bitpos - lastpos == 16) {
                    switch (rep) {
                    case 0:
                        // Illegal track number (MAME only warns about a mismatch)
                        if (databyte > 79) {
                            state = isMFM ? .a1IDAM1 : .fmIDAM
                        }
                    case 1:
                        // Illegal head
                        if (databyte > 2) {
                            state = isMFM ? .a1IDAM1 : .fmIDAM
                        }
                    case 2:
                        if (Int(databyte) >= maxsect) {
                            state = isMFM ? .a1IDAM1 : .fmIDAM
                        } else {
                            cursect = Int(databyte)
                        }
                        // Sector already found
                        if ((foundsectors & (UInt64(1) << UInt64(cursect))) != 0) {
                            state = isMFM ? .a1IDAM1 : .fmIDAM
                        }
                    case 3:
                        if (databyte != 1) {
                            state = isMFM ? .a1IDAM1 : .fmIDAM
                        } else {
                            state = isMFM ? .a1DAM1 : .fmDAM
                        }
                        rep = -1
                    default:
                        break
                    }
                    rep += 1
                    lastpos = bitpos
                }
            case .fmDAM:
                if (bitpos - lastpos > 500) {
                    state = .fmIDAM
                    break
                }
                if (shiftReg == 0xf57e) {
                    state = .header  // continue with reading the header
                    lastpos = bitpos
                    break
                }
                if (shiftReg == 0xf56a || shiftReg == 0xf56f) {
                    state = .data
                    rep = 0
                    lastpos = bitpos
                    secnumber[seccount] = cursect
                    seccount += 1
                    foundsectors |= (UInt64(1) << UInt64(cursect))
                }
            case .a1DAM1:
                if (bitpos - lastpos > 1000) {
                    state = .a1IDAM1
                    break
                }
                if (shiftReg == 0x4489) {
                    state = .a1DAM2
                    lastpos = bitpos
                }
            case .a1DAM2, .a1DAM3:
                if (bitpos - lastpos == 16) {
                    if (shiftReg == 0x4489) {
                        state = (state == .a1DAM2) ? .a1DAM3 : .mfmDAM
                    } else {
                        state = .a1IDAM1
                    }
                    lastpos = bitpos
                }
            case .mfmDAM:
                if (bitpos - lastpos == 16) {
                    if (databyte == 0xfe) {
                        state = .header  // continue with reading the header
                        lastpos = bitpos
                        break
                    }
                    if (databyte != 0xf8 && databyte != 0xfb) {
                        state = .header
                    } else {
                        state = .data
                        secnumber[seccount] = cursect
                        seccount += 1
                        foundsectors |= (UInt64(1) << UInt64(cursect))
                    }
                    rep = 0
                    lastpos = bitpos
                }
            case .data:
                if (bitpos - lastpos == 16) {
                    if (rep < 256) {
                        if (spos < sectordata.count) {
                            sectordata[spos] = databyte
                        }
                        spos += 1
                    } else {
                        state = first
                    }
                    rep += 1
                    lastpos = bitpos
                }
            case .mfmIDAM:
                break
            }
            bitpos += 1
        }

        // Did we find any sectors at all? If not, return. (Bad cell size or unformatted.)
        let actualSectors = seccount
        if (track == 0 && head == 0 && seccount < 3) {
            return seccount
        }

        // Fill the missing sectors with 0xe5
        var j = 0
        for _ in seccount..<max(sectors, seccount) {
            while ((foundsectors & 1) != 0 && j < sectors) {
                foundsectors >>= 1
                j += 1
            }
            secnumber[seccount] = j
            seccount += 1
            foundsectors >>= 1
            j += 1
            for _ in 0..<256 {
                if (spos < sectordata.count) {
                    sectordata[spos] = 0xe5
                }
                spos += 1
            }
        }
        return actualSectors
    }
}


/// The Sector Dump Format, also known as V9T9: the sectors in logical order, without track data.
/// Side 0 tracks go inwards, then side 1 tracks go outwards.
final class TI99SectorDumpFormat: TI99FloppyFormat, @unchecked Sendable {
    override var name: String { return "ti99" }

    override func identify(_ io: ImageBytes, formFactor: UInt32, variants: [UInt32]) -> Int {
        var fileSize = io.length
        if (((fileSize - 768) % (Self.sectorSize * 360)) == 0) {
            fileSize -= 768
        }
        var vote = 0
        switch (fileSize) {
        case 92160,     // SSSD
             163840,    // SSDD16
             184320,    // DSSD
             327680,    // DSDD16
             368640,    // DSDD
             737280,    // DSDD80
             1474560:   // DSQD
            vote = FloppyIdentify.size
        default:
            vote = 0
        }

        if (vote > 0) {
            let vib = io.read(at: 0, count: 256)
            if (vib[13] == 0x44 && vib[14] == 0x53 && vib[15] == 0x4b) {   // "DSK"
                vote |= FloppyIdentify.sign
            }
        }
        return vote
    }

    override func determineSizes(_ io: ImageBytes) -> (cellSize: Int, sectorCount: Int, heads: Int, tracks: Int) {
        var fileSize = io.length
        var cellSize = 0
        var sectorCount = 0
        var heads = 2
        var tracks = 0
        var haveVIB = false

        if (((fileSize - 768) % (Self.sectorSize * 360)) == 0) {
            fileSize -= 768
        }

        // VIB fields: secspertrack at 12, "DSK" at 13, tracksperside at 17, sides at 18, density at 19
        let vib = io.read(at: 0, count: 256)
        if (vib[13] == 0x44 && vib[14] == 0x53 && vib[15] == 0x4b) {
            sectorCount = Int(vib[12])
            heads = Int(vib[18])
            if (vib[19] < 2) {
                cellSize = 4000
            } else if (vib[19] < 4) {
                cellSize = 2000
            } else {
                cellSize = 1000
            }
            haveVIB = true
            tracks = Int(vib[17])
        }

        // Over 36 sectors: Disk Manager 3 writes the track count there when the Hexbus Interface formats
        if (tracks == 0 || heads == 0 || sectorCount == 0 || sectorCount > 36) {
            haveVIB = false
        }

        // Do we have a broken VIB? The Pascal disks are known to have such incomplete VIBs
        var cellSize1 = 0
        var sectorCount1 = 0
        if ((fileSize == 163840) || (fileSize == 327680)) {
            cellSize1 = 2000
            sectorCount1 = 16
        } else {
            if (fileSize < 300000) {
                cellSize1 = 4000
            } else if (fileSize < 1000000) {
                cellSize1 = 2000
            } else {
                cellSize1 = 1000
            }
            sectorCount1 = 36000 / cellSize1
        }

        if (haveVIB) {
            if (sectorCount == 16 && sectorCount1 == 18) {
                sectorCount = 18
            }
        } else {
            heads = (fileSize < 180000) ? 1 : 2    // for SSSD, SSDD16
            cellSize = cellSize1
            sectorCount = sectorCount1
            tracks = 0
        }
        return (cellSize, sectorCount, heads, tracks)
    }

    override func getTrackSize(_ sectorCount: Int) -> Int {
        return sectorCount * Self.sectorSize
    }

    override func loadTrack(_ io: ImageBytes, _ sectordata: inout [UInt8], _ sector: inout [Int], _ secoffset: inout [Int],
                            head: Int, track: Int, sectorCount: Int, trackCount: Int) {
        // Calculate the track offset from the beginning of the image file
        let logicaltrack = (head == 0) ? track : (2 * trackCount - track - 1)
        let position = logicaltrack * getTrackSize(sectorCount)

        let data = io.read(at: position, count: sectorCount * Self.sectorSize)
        for i in 0..<data.count {
            sectordata[i] = data[i]
        }

        // Interleave and skew
        var interleave = 7
        if (sectorCount == 18) {
            interleave = 11
        } else if (sectorCount == 16) {
            interleave = 9
        }
        let skew = (sectorCount < 10) ? 6 : 0
        var secno = (track * skew) % sectorCount

        // Gives us the sector number for each position in the track
        for i in 0..<sectorCount {
            sector[i] = secno
            secoffset[i] = secno * Self.sectorSize
            secno = (secno + interleave) % sectorCount
        }
    }

    override func writeTrack(_ io: inout ImageBytes, _ sectordata: [UInt8], _ sector: [Int], track: Int, head: Int,
                             sectorCount: Int, trackCount: Int) {
        var logicaltrack = head * trackCount
        logicaltrack += ((head & 1) == 0) ? track : (trackCount - 1 - track)
        let trackoffset = logicaltrack * sectorCount * Self.sectorSize

        for i in 0..<sectorCount {
            let start = i * Self.sectorSize
            io.write(at: trackoffset + sector[i] * Self.sectorSize, sectordata[start..<(start + Self.sectorSize)])
        }
    }
}


/// The Track Dump Format, also known as PC99: each track with its gaps, marks, and CRCs, but no
/// clock patterns. Tracks are stored from outside to inside of head 0, then head 1.
final class TI99TrackDumpFormat: TI99FloppyFormat, @unchecked Sendable {
    override var name: String { return "tdf" }

    /// Every sector in V9T9's order, or nil unless each track has all of its sectors once. It gives what
    /// writing the tracks to a drive and reading them back does, about 100 times as fast.
    func sectors(_ io: ImageBytes) -> [UInt8]? {
        let (_, sectorCount, heads, tracks) = determineSizes(io)
        guard (1...18).contains(sectorCount) else { return nil }
        var data = [UInt8](repeating: 0, count: 36 * Self.sectorSize)
        var numbers = [Int](repeating: 0, count: 36), offsets = numbers
        var result = [UInt8](repeating: 0, count: heads * tracks * sectorCount * Self.sectorSize)
        for head in 0..<heads {
            for track in 0..<tracks {
                loadTrack(io, &data, &numbers, &offsets, head: head, track: track, sectorCount: sectorCount, trackCount: tracks)
                guard Set(numbers.prefix(sectorCount)) == Set(0..<sectorCount) else { return nil }
                let start = (head == 0 ? track : 2 * tracks - 1 - track) * sectorCount * Self.sectorSize
                for i in 0..<sectorCount {
                    let to = start + numbers[i] * Self.sectorSize
                    result.replaceSubrange(to..<(to + Self.sectorSize), with: data[(i * Self.sectorSize)..<((i + 1) * Self.sectorSize)])
                }
            }
        }
        return result
    }

    // This format only supports double-sided images
    override func minHeads() -> Int { return 2 }

    override func identify(_ io: ImageBytes, formFactor: UInt32, variants: [UInt32]) -> Int {
        var vote = 0
        let (_, sectorCount, _, _) = determineSizes(io)
        if (sectorCount != 0) {
            vote = FloppyIdentify.size
        }

        if (vote > 0) {
            // Fine-tune: Check for the first IDAM and DAMs
            let fulltrack = io.read(at: 0, count: getTrackSize(sectorCount))
            let headsectoff: Int
            let sectorinterval: Int
            if (sectorCount == 9) {
                headsectoff = 24
                sectorinterval = 334
            } else {
                headsectoff = 44
                sectorinterval = (sectorCount == 16) ? 368 : 340
            }

            var pos = 0
            while (pos < 70 && fulltrack[pos] != 0xfe) {
                pos += 1
            }

            var failed = false
            for i in 0..<sectorCount {
                let idamPos = pos + i * sectorinterval
                let damPos = pos + headsectoff + i * sectorinterval
                guard damPos < fulltrack.count else {
                    failed = true
                    break
                }
                let idam = fulltrack[idamPos]
                let dam = fulltrack[damPos]
                if ((idam != 0xfe) || ((dam != 0xfb) && (dam != 0xf8))) {
                    failed = true
                    break
                }
            }
            if (!failed) {
                vote |= FloppyIdentify.structure
            }
        }
        return vote
    }

    override func determineSizes(_ io: ImageBytes) -> (cellSize: Int, sectorCount: Int, heads: Int, tracks: Int) {
        let sectorCount: Int
        let tracks: Int
        switch (io.length) {
        case 260240:  sectorCount = 9;  tracks = 40     // used in PC99
        case 491520:  sectorCount = 16; tracks = 40     // 320K HX5102
        case 549760:  sectorCount = 18; tracks = 40     // used in PC99
        case 1003520: sectorCount = 36; tracks = 40
        case 520480:  sectorCount = 9;  tracks = 80
        case 983040:  sectorCount = 16; tracks = 80
        case 1099520: sectorCount = 18; tracks = 80
        case 2007040: sectorCount = 36; tracks = 80
        default:
            return (0, 0, 0, 0)
        }
        let cellSize = (sectorCount <= 9) ? 4000 : ((sectorCount <= 18) ? 2000 : 1000)
        return (cellSize, sectorCount, 2, tracks)
    }

    override func getTrackSize(_ sectorCount: Int) -> Int {
        switch (sectorCount) {
        case 9: return 3253
        case 16: return 6144
        case 18: return 6872
        case 36: return 12544
        default: return 0
        }
    }

    override func loadTrack(_ io: ImageBytes, _ sectordata: inout [UInt8], _ sector: inout [Int], _ secoffset: inout [Int],
                            head: Int, track: Int, sectorCount: Int, trackCount: Int) {
        let tracksize = getTrackSize(sectorCount)
        let headsectoff: Int
        let sectorinterval: Int
        if (sectorCount == 9) {
            headsectoff = 25
            sectorinterval = 334
        } else {
            headsectoff = 45
            sectorinterval = (sectorCount == 16) ? 368 : 340
        }

        for i in 0..<sectorCount {
            sector[i] = -1
        }
        secoffset[0] = 0

        // Find the first IDAM in the first track
        let start = io.read(at: 0, count: 100)
        var pos = 0
        while (pos < 100 && pos < tracksize && start[pos] != 0xfe) {
            pos += 1
        }
        if (pos == 100 || pos == tracksize) {
            // No sector header found
            return
        }
        let offset = pos

        let base = (head * trackCount + track) * tracksize
        let fulltrack = io.read(at: base, count: tracksize)

        for i in 0..<sectorCount {
            var position = i * sectorinterval + offset
            if (position >= 6872 || position + headsectoff + Self.sectorSize > fulltrack.count) {
                break    // no more sectors
            }
            if (fulltrack[position] != 0xfe) {
                continue  // no valid header
            }
            let imgSect = Int(fulltrack[position + 3])
            if (imgSect >= 18) {
                continue  // invalid sector number
            }
            sector[i] = imgSect
            secoffset[i] = i * Self.sectorSize
            position += headsectoff
            for k in 0..<Self.sectorSize {
                sectordata[i * Self.sectorSize + k] = fulltrack[position + k]
            }
        }
    }

    override func writeTrack(_ io: inout ImageBytes, _ sectordata: [UInt8], _ sector: [Int], track: Int, head: Int,
                             sectorCount: Int, trackCount: Int) {
        let tracksize = getTrackSize(sectorCount)
        guard tracksize > 0 else {
            return
        }
        var trackdata = [UInt8](repeating: 0, count: 12544)
        let offset = ((trackCount * head) + track) * tracksize

        let fm9param    = [16, 11, 45, 231, 0x00, 0xff,  6,  6]
        let mfm16param  = [50, 22, 50, 206, 0x4e, 0x4e, 12, 12]
        let mfm18param  = [40, 22, 24, 712, 0x4e, 0x4e, 10, 12]
        let mfm36param  = [40, 22, 24, 264, 0x4e, 0x4e, 10, 12]
        let wgap1 = 0, wgap2 = 1, wgap3 = 2, wgap4 = 3, wgap1byte = 4, wgapbyte = 5, wsync1 = 6, wsync2 = 7

        var param = fm9param
        if (sectorCount == 16) {
            param = mfm16param
        } else if (sectorCount == 18) {
            param = mfm18param
        } else if (sectorCount == 36) {
            param = mfm36param
        }
        let a1 = (sectorCount >= 16) ? 3 : 0

        var pos = 0
        func put(_ value: Int) {
            if (pos < trackdata.count) {
                trackdata[pos] = UInt8(value & 0xff)
            }
            pos += 1
        }

        for _ in 0..<param[wgap1] { put(param[wgap1byte]) }
        for j in 0..<sectorCount {
            for _ in 0..<param[wsync1] { put(0x00) }
            for _ in 0..<a1 { put(0xa1) }
            put(0xfe)
            put(track)
            put(head)
            put(sector[j])
            put(0x01)
            put(0xf7)    // PC99 does not accept real CRC values
            put(0xf7)
            for _ in 0..<param[wgap2] { put(param[wgapbyte]) }
            for _ in 0..<param[wsync2] { put(0x00) }
            for _ in 0..<a1 { put(0xa1) }
            put(0xfb)
            for k in 0..<Self.sectorSize {
                put(Int(sectordata[j * Self.sectorSize + k]))
            }
            put(0xf7)
            put(0xf7)
            for _ in 0..<param[wgap3] { put(param[wgapbyte]) }
        }
        for _ in 0..<param[wgap4] { put(param[wgapbyte]) }

        io.write(at: offset, trackdata[0..<tracksize])
    }
}
