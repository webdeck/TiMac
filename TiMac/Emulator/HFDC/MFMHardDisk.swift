//
//  MFMHardDisk.swift
//  TiMac
//
//  A generic MFM hard disk that adapts to its CHD image: track images encoded on the fly from the
//  image's sectors, the head stepper, and index pulses. Ported from MAME's devices/imagedev/mfmhd.cpp
//  and lib/formats/mfm_hd.cpp (LGPL-2.1+, Michael Zapf).
//

import Foundation


/// How the encoded track words look (MAME's mfmhd_enc_t). The HFDC uses MFM_BYTE.
enum MFMHDEncoding: Int, Codable {
    case mfmBits
    case mfmByte
    case separated
    case separatedSimple
}


/// Layout parameters of a hard disk track, stored in the CHD's GDDI metadata.
struct MFMHDLayoutParams: Equatable {
    var cylinders = 0
    var heads = 0
    var sectorsPerTrack = 0
    var sectorSize = 0
    var encoding: MFMHDEncoding = .mfmByte

    var interleave = 0
    var cylskew = 0
    var headskew = 0
    var writePrecompCylinder = 0
    var reducedWcurrCylinder = 0

    var gap1 = 0
    var gap2 = 0
    var gap3 = 0
    var sync = 0
    var headerlen = 0
    var ecctype = 0

    func saneRec() -> Bool {
        return ((interleave > 0 && interleave < 32) && (cylskew >= 0 && cylskew < 32) && (headskew >= 0 && headskew < 32)
                && (writePrecompCylinder >= -1 && writePrecompCylinder < 100000)
                && (reducedWcurrCylinder >= -1 && reducedWcurrCylinder < 100000))
    }

    mutating func resetRec() {
        interleave = 0
        cylskew = 0
        headskew = 0
        writePrecompCylinder = -1
        reducedWcurrCylinder = -1
    }

    func saneGap() -> Bool {
        return ((gap1 >= 1 && gap1 < 1000) && (gap2 >= 1 && gap2 < 20) && (gap3 >= 1 && gap3 < 1000)
                && (sync >= 10 && sync < 20)
                && (headerlen >= 4 && headerlen <= 5) && (ecctype >= -1 && ecctype < 10))
    }

    mutating func resetGap() {
        gap1 = 0
        gap2 = 0
        gap3 = 0
        sync = 0
        headerlen = 0
        ecctype = 0
    }

    func equalsRec(_ other: MFMHDLayoutParams) -> Bool {
        return interleave == other.interleave && cylskew == other.cylskew && headskew == other.headskew
            && writePrecompCylinder == other.writePrecompCylinder && reducedWcurrCylinder == other.reducedWcurrCylinder
    }

    func equalsGap(_ other: MFMHDLayoutParams) -> Bool {
        return gap1 == other.gap1 && gap2 == other.gap2 && gap3 == other.gap3 && sync == other.sync
            && headerlen == other.headerlen && ecctype == other.ecctype
    }
}


/// MAME's mfmhd_generic_format: builds track images from CHD sectors and writes them back.
final class MFMHDGenericFormat {
    private var lastbit = false
    private var currentCRC: UInt16 = 0
    private var secnumber = [-1, -1, -1, -1]
    private var trackCapacity = 0
    var param = MFMHDLayoutParams()
    var paramOld = MFMHDLayoutParams()

    func setLayoutParams(_ param: MFMHDLayoutParams) {
        self.param = param
        paramOld = param
        secnumber = [-1, -1, -1, -1]
    }

    private enum Param {
        case il, hskew, cskew, wpcom, rwc, gap1, gap2, gap3, sync, hlen, ecc
    }

    private func getDefault(_ type: Param) -> Int {
        switch (type) {
        case .il: return 4
        case .hskew, .cskew: return 0
        case .wpcom, .rwc: return -1
        case .gap1: return 16
        case .gap2: return 3
        case .gap3: return 18
        case .sync: return 13
        case .hlen: return 5
        case .ecc: return -1
        }
    }

    private func mfmEncode(_ trackimage: UnsafeMutablePointer<UInt16>, _ position: inout Int, _ byte: UInt8, count: Int = 1) {
        mfmEncodeMask(trackimage, &position, byte, count: count, mask: 0x00)
    }

    private func mfmEncodeA1(_ trackimage: UnsafeMutablePointer<UInt16>, _ position: inout Int) {
        currentCRC = 0xffff
        mfmEncodeMask(trackimage, &position, 0xa1, count: 1, mask: 0x04)
    }

    private func mfmEncodeMask(_ trackimage: UnsafeMutablePointer<UInt16>, _ position: inout Int, _ byte: UInt8, count: Int, mask: Int) {
        var encclock: UInt16 = 0
        var encdata: UInt16 = 0
        var thisbyte = byte
        var mask = mask
        let mark = (mask != 0x00)
        let mfm = (param.encoding == .mfmBits || param.encoding == .mfmByte)

        currentCRC = ccittCRC16One(currentCRC, byte)

        for _ in 0..<8 {
            encdata <<= 1
            encclock <<= 1
            if (mfm) {
                // skip one position for the clock bit
                encdata <<= 1
                encclock <<= 1
            }
            if ((thisbyte & 0x80) != 0) {
                // Encoding 1 => 01
                encdata |= 1
                lastbit = true
            } else {
                // Encoding 0 => x0
                // If the bit in the mask is set, suppress the clock bit
                if (lastbit == false && param.encoding != .separatedSimple && (mask & 0x80) == 0) {
                    encclock |= 1
                }
                lastbit = false
            }
            mask <<= 1
            // For simplified encoding, set all clock bits to indicate a mark
            if (param.encoding == .separatedSimple && mark) {
                encclock |= 1
            }
            thisbyte <<= 1
        }

        if (mfm) {
            encclock <<= 1
        } else {
            encclock <<= 8
        }

        if (position < trackCapacity) {
            trackimage[position] = (encclock | encdata)
        }
        position += 1

        // When we write the byte multiple times, check whether the next encoding needs a clock bit
        if (mfm) {
            encclock &= 0x7fff
            if ((byte & 0x80) == 0 && lastbit == false) {
                encclock |= 0x8000
            }
        }

        if (count > 1) {
            for _ in 1..<count {
                if (position < trackCapacity) {
                    trackimage[position] = (encclock | encdata)
                }
                position += 1
                currentCRC = ccittCRC16One(currentCRC, byte)
            }
        }
    }

    private func mfmDecode(_ raw: UInt16) -> UInt8 {
        var value: UInt32 = 0
        var raw = UInt32(raw)
        for _ in 0..<8 {
            value <<= 1
            value |= (raw & 0x4000)
            raw <<= 2
        }
        return UInt8((value >> 14) & 0xff)
    }

    private func cylinderToIdent(_ cylinder: Int) -> UInt8 {
        if (cylinder < 256) { return 0xfe }
        if (cylinder < 512) { return 0xff }
        if (cylinder < 768) { return 0xfc }
        return 0xfd
    }

    private func chsToLBA(_ cylinder: Int, _ head: Int, _ sector: Int) -> Int {
        if ((cylinder < param.cylinders) && (head < param.heads) && (sector < param.sectorsPerTrack)) {
            return (cylinder * param.heads + head) * param.sectorsPerTrack + sector
        }
        return -1
    }

    /// Builds the encoded track image of a cylinder and head from the CHD's sectors.
    func load(_ chd: CHDFile, _ trackimage: UnsafeMutablePointer<UInt16>, _ tracksize: Int, _ cylinder: Int, _ head: Int) -> Bool {
        var ok = true
        trackCapacity = tracksize
        var sectorContent = [UInt8](repeating: 0, count: 16384)
        let sectorcount = param.sectorsPerTrack
        let size = param.sectorSize
        var position = 0
        let sizefield = UInt8(((size >> 7) - 1) & 0xff)

        // If we don't have interleave data in the CHD, take a default
        if (param.interleave == 0) {
            param.interleave = getDefault(.il)
            param.cylskew = getDefault(.cskew)
            param.headskew = getDefault(.hskew)
        }

        guard sectorcount > 0, size > 0 else {
            for i in 0..<tracksize { trackimage[i] = 0 }
            return true
        }

        var secIlStart = (param.cylskew * cylinder + param.headskew * head) % sectorcount
        let delta = (sectorcount + param.interleave - 1) / param.interleave

        lastbit = false

        if (param.sync == 0) {
            param.gap1 = getDefault(.gap1)
            param.gap2 = getDefault(.gap2)
            param.gap3 = getDefault(.gap3)
            param.sync = getDefault(.sync)
            param.headerlen = getDefault(.hlen)
            param.ecctype = getDefault(.ecc)
        }

        // Gap 1
        mfmEncode(trackimage, &position, 0x4e, count: param.gap1)

        var secNumber = secIlStart
        for _ in 0..<sectorcount {
            // Sync gap
            mfmEncode(trackimage, &position, 0x00, count: param.sync)

            // Write IDAM
            mfmEncodeA1(trackimage, &position)

            // Write header
            let identfield = cylinderToIdent(cylinder)
            let cylfield = UInt8(cylinder & 0xff)
            var headfield = UInt8(head & 0x0f)
            if (param.headerlen == 5) {
                headfield |= UInt8(((cylinder & 0x700) >> 4) & 0xff)
            }

            mfmEncode(trackimage, &position, identfield)
            mfmEncode(trackimage, &position, cylfield)
            mfmEncode(trackimage, &position, headfield)
            mfmEncode(trackimage, &position, UInt8(secNumber & 0xff))
            if (param.headerlen == 5) {
                mfmEncode(trackimage, &position, sizefield)
            }

            // Write CRC for header.
            var crc = currentCRC
            mfmEncode(trackimage, &position, UInt8(crc >> 8))
            mfmEncode(trackimage, &position, UInt8(crc & 0xff))

            // Gap 2
            mfmEncode(trackimage, &position, 0x4e, count: param.gap2)

            // Sync
            mfmEncode(trackimage, &position, 0x00, count: param.sync)

            // Write DAM
            mfmEncodeA1(trackimage, &position)
            mfmEncode(trackimage, &position, 0xfb)

            // Get sector content from CHD
            let lbaposition = chsToLBA(cylinder, head, secNumber)
            if (lbaposition >= 0) {
                do {
                    try chd.readUnits(lbaposition, bytes: size, into: &sectorContent)
                } catch {
                    ok = false
                    break
                }
            }

            for i in 0..<size {
                mfmEncode(trackimage, &position, sectorContent[i])
            }

            // Write CRC for content.
            crc = currentCRC
            mfmEncode(trackimage, &position, UInt8(crc >> 8))
            mfmEncode(trackimage, &position, UInt8(crc & 0xff))

            // Write filler 0x00
            mfmEncode(trackimage, &position, 0x00, count: 3)

            // Gap 3
            mfmEncode(trackimage, &position, 0x4e, count: param.gap3 - 3)

            // Calculate next sector number
            secNumber += delta
            if (secNumber >= sectorcount) {
                secIlStart = (secIlStart + 1) % delta
                secNumber = secIlStart
            }
        }

        // Gap 4
        if (ok && position < tracksize) {
            mfmEncode(trackimage, &position, 0x4e, count: tracksize - position)
        }
        return ok
    }

    /// Decodes a track image and writes its sectors back to the CHD, learning the layout as it goes.
    func save(_ chd: CHDFile, _ trackimage: UnsafeMutablePointer<UInt16>, _ tracksize: Int, _ currentCylinder: Int, _ currentHead: Int) -> Bool {
        var buffer = [UInt8](repeating: 0, count: 16384)
        var bytepos = 0
        var searchingA1 = true
        var count = 0
        var pos = 0
        var crc: UInt16 = 0
        var searchHeader = true

        var ident = 0
        var cylinder = 0
        var head = 0
        var sector = 0
        var size = 0
        var headerpos = 0

        var interleave = 0
        var interleavePrec = -1
        var checkInterleave = true
        var checkSkew = true

        var gap1 = 0
        var ecctype = 0
        var ok = true

        // If we want to detect gaps, we only do it on cylinder 0, head 0
        // This can be safely assumed to be defined after formatting
        if (currentCylinder == 0 && currentHead == 0) {
            param.gap1 = 0
            param.gap2 = 0
            param.gap3 = 0
            param.sync = 0
            // 4-byte header is the default
            param.headerlen = 4
            param.ecctype = 0
        }

        // AT format implied 512 bytes per sector
        var sectorLength = 512

        // Only check for these values when not already set
        var countgap1 = (param.gap1 == 0)
        var countgap2 = false
        var countgap3 = false
        var countsync = false

        let mfm = (param.encoding == .mfmBits || param.encoding == .mfmByte)

        while (bytepos < tracksize) {
            let byte = mfm ? mfmDecode(trackimage[bytepos]) : UInt8(trackimage[bytepos] & 0xff)

            if (searchingA1) {
                if (countgap2) {
                    if (byte == 0x4e) {
                        param.gap2 += 1
                    } else if (byte == 0) {
                        countsync = true
                        countgap2 = false
                    }
                }
                if (countsync) {
                    if (byte == 0) {
                        param.sync += 1
                    } else {
                        countsync = false
                    }
                }
                if (countgap3) {
                    if (byte != 0x00 || param.gap3 < 4) {
                        param.gap3 += 1
                    } else {
                        countgap3 = false
                    }
                }

                let word = trackimage[bytepos]
                if ((mfm && word == 0x4489) || (param.encoding == .separated && word == 0x0aa1)
                    || (param.encoding == .separatedSimple && word == 0xffa1)) {
                    searchingA1 = false
                    count = (searchHeader ? param.headerlen : (sectorLength + 1)) + 2
                    crc = 0x443b   // init value with a1
                    pos = 0
                }
                bytepos += 1
            } else {
                crc = ccittCRC16One(crc, byte)
                // Put byte into buffer, but don't store the CRC or the 0xfb
                if (searchHeader || (count > 2 && count < sectorLength + 3)) {
                    buffer[pos] = byte
                    pos += 1
                }

                if (searchHeader && countgap1) {
                    // Get the gap 1 length
                    gap1 = bytepos - 1
                    countgap1 = false
                }

                count -= 1
                if (count == 0) {
                    if (crc == 0) {
                        if (searchHeader) {
                            // Found a header
                            ident = Int(buffer[0])
                            cylinder = Int(buffer[1])
                            if (param.headerlen == 5) {
                                cylinder |= (Int(buffer[2] & 0x70) << 4)
                            }
                            head = Int(buffer[2] & 0x0f)
                            sector = Int(buffer[3])
                            _ = ident

                            if (checkSkew && cylinder < 2 && head < 2) {
                                secnumber[cylinder * 2 + head] = sector
                                checkSkew = false
                            }

                            if (checkInterleave) {
                                if (interleavePrec == -1) {
                                    interleavePrec = sector
                                } else {
                                    if (sector == interleavePrec + 1) {
                                        checkInterleave = false
                                    }
                                    interleave += 1
                                }
                            }

                            if (interleave == 0) {
                                interleave = sector - Int(buffer[3])
                            }

                            if (param.headerlen == 5) {
                                size = Int(buffer[4])
                                sectorLength = 128 << (size & 0x07)
                                ecctype = (size & 0xf0) >> 4
                            }

                            searchHeader = false
                            headerpos = pos
                            if (param.gap2 == 0) {
                                countgap2 = true
                            }
                        } else {
                            // Sector contents
                            let lbaposition = chsToLBA(cylinder, head, sector)
                            if (lbaposition >= 0) {
                                let target = chsToLBA(currentCylinder, currentHead, sector)
                                if (target >= 0) {
                                    do {
                                        try chd.writeUnits(target, bytes: param.sectorSize, from: buffer)
                                    } catch {
                                        ok = false
                                    }
                                }
                            }
                            if (param.gap3 == 0) {
                                countgap3 = true
                            }
                            searchHeader = true
                        }
                    } else {
                        // Let's test for a 5-byte header
                        if (searchHeader && param.headerlen == 4 && currentCylinder == 0 && currentHead == 0) {
                            param.headerlen = 5
                            count = 1
                            bytepos += 1
                            continue
                        }
                        searchHeader = true
                    }

                    // search next A1
                    searchingA1 = true

                    if (!searchHeader && (pos - headerpos) > 30) {
                        // Error; missing DAM; searching next header
                        searchHeader = true
                    }
                }
                bytepos += 1
            }
        }

        if (checkInterleave == false) {
            param.interleave = interleave
        }

        if (checkSkew == false) {
            if (secnumber[0] != -1) {
                if (secnumber[1] != -1) {
                    param.headskew = secnumber[1] - secnumber[0]
                }
                if (secnumber[2] != -1) {
                    param.cylskew = secnumber[2] - secnumber[0]
                }
            }
        }

        gap1 -= param.sync
        ecctype = -1   // lacking a better way to detect it

        if (currentCylinder == 0 && currentHead == 0) {
            param.gap1 = gap1
            param.ecctype = ecctype
        }
        _ = size
        return ok
    }
}


/// The hard disk drive itself (MAME's mfm_harddisk_device, generic variant).
final class MFMHardDisk {
    private static let stepCollect = 0
    private static let stepMoving = 1
    private static let stepSettle = 2

    static let recMetadataFormat = "IL:%d,CSKEW:%d,HSKEW:%d,WPCOM:%d,RWC:%d"
    static let gapMetadataFormat = "GAP1:%d,GAP2:%d,GAP3:%d,SYNC:%d,HLEN:%d,ECC:%d"

    private let scheduler: EmulatedScheduler
    let encoding: MFMHDEncoding
    private let spinupms: Int
    private let cachelines: Int

    private(set) var chd: CHDFile
    private let format = MFMHDGenericFormat()

    var indexPulseCallback: ((MFMHardDisk, Bool) -> Void)? = nil
    /// Called with the logical sectors written to the CHD
    var writeCallback: ((Range<Int>) -> Void)? = nil
    /// Formatting a track fails (a folder's disk)
    var refusesFormat = false
    var hasRefusedFormat = false
    var readyCallback: ((MFMHardDisk, Bool) -> Void)? = nil
    var seekCompleteCallback: ((MFMHardDisk, Bool) -> Void)? = nil

    private var indexTimer: EmulatedTimer! = nil
    private var spinupTimer: EmulatedTimer! = nil
    private var seekTimer: EmulatedTimer! = nil
    private var cacheTimer: EmulatedTimer! = nil

    // The generic drive has no fixed geometry; it adapts to the image
    private var physCylinders = 0
    private var actualCylinders = 0
    private var landingZone = 0
    private let seeknextTime = 0
    private let maxseekTime = 0

    private let cellSize = 100
    private let rpm = 3600
    let trackimageSize: Int

    private var ready = false
    private var currentCylinder = 0
    private var currentHead = 0
    /// The head position, for the Disk Explorer
    var cylinder: Int { return currentCylinder }
    var head: Int { return currentHead }
    private var trackDelta = 0
    private var stepPhase = 0
    private var seekComplete = false
    private var seekInward = false
    private var autotruncation = false
    private var recalibrated = false
    private var stepLineAsserted = false

    private var revolutionStartTime: EmuTime = .never
    private let revTime: EmuTime
    private var settleTime: EmuTime = 0
    private var stepTime: EmuTime = 0

    private var cache: TrackImageCache! = nil

    /// Starts the drive with a loaded image: device_start, device_reset, and call_load in MAME.
    init(scheduler: EmulatedScheduler, chd: CHDFile, encoding: MFMHDEncoding, spinupms: Int, cachelines: Int) throws {
        self.scheduler = scheduler
        self.chd = chd
        self.encoding = encoding
        self.spinupms = spinupms
        self.cachelines = cachelines
        trackimageSize = (60_000_000_000 / (rpm * cellSize)) / 16 + 1
        // Whole nanoseconds keep the cell positions exact
        revTime = (EmuTime.seconds(1) / Double(rpm / 60)).rounded()

        // call_load
        let geometry = try chd.readGeometry()
        var param = MFMHDLayoutParams()
        param.encoding = encoding
        param.cylinders = geometry.cylinders
        param.heads = geometry.heads
        param.sectorsPerTrack = geometry.sectors
        param.sectorSize = geometry.sectorBytes

        // Interleave, skew, and gap parameters, if the CHD has them
        param.interleave = 0
        param.cylskew = 0
        param.headskew = 0
        param.writePrecompCylinder = -1
        param.reducedWcurrCylinder = -1
        if let text = chd.readMetadataString(tag: CHDFile.mfmHardDiskMetadataTag, index: 0) {
            let values = Self.parseFields(text, ["IL", "CSKEW", "HSKEW", "WPCOM", "RWC"])
            if (values.count == 5) {
                param.interleave = values[0]
                param.cylskew = values[1]
                param.headskew = values[2]
                param.writePrecompCylinder = values[3]
                param.reducedWcurrCylinder = values[4]
            }
        }
        if (!param.saneRec()) {
            param.resetRec()
        }
        if let text = chd.readMetadataString(tag: CHDFile.mfmHardDiskMetadataTag, index: 1) {
            let values = Self.parseFields(text, ["GAP1", "GAP2", "GAP3", "SYNC", "HLEN", "ECC"])
            if (values.count == 6) {
                param.gap1 = values[0]
                param.gap2 = values[1]
                param.gap3 = values[2]
                param.sync = values[3]
                param.headerlen = values[4]
                param.ecctype = values[5]
            }
        }
        if (!param.saneGap()) {
            param.resetGap()
        }
        format.setLayoutParams(param)

        actualCylinders = param.cylinders
        if (physCylinders == 0) {
            physCylinders = actualCylinders + 1
        }
        if (landingZone == 0) {
            landingZone = physCylinders - 1
        }

        let realnext: Double = (seeknextTime == 0) ? 10 : (Double(seeknextTime) * 0.8)
        let realmax: Double = (maxseekTime == 0) ? (Double(actualCylinders) * 0.2) : (Double(maxseekTime) * 0.8)
        let settleUs = ((Double(actualCylinders) - 1.0) * realnext - realmax) / (Double(actualCylinders) - 2.0) * 1000
        let stepUs = realnext * 1000 - settleUs
        settleTime = .usec(Double(Int(settleUs)))
        stepTime = .usec(Double(Int(stepUs)))

        cache = TrackImageCache(disk: self, tracksize: trackimageSize, trackslots: cachelines)
        if (!cache.loadInitial()) {
            throw CHDError.io("Unable to read the first tracks of the hard disk image.")
        }

        // device_start
        indexTimer = scheduler.makeTimer { [unowned self] in self.indexTimerExpired() }
        spinupTimer = scheduler.makeTimer { [unowned self] in self.recalibrate() }
        seekTimer = scheduler.makeTimer { [unowned self] in self.seekUpdate() }
        cacheTimer = scheduler.makeTimer { [unowned self] in self.cache.writeBackOne() }

        indexTimer.adjust(revTime, period: revTime)
        currentCylinder = landingZone
        spinupTimer.adjust(.msec(Double(spinupms)))
        cacheTimer.adjust(.msec(5000), period: .msec(5000))

        // MAME's revolution start is zero until the first index pulse; a drive inserted later
        // starts its revolution now
        revolutionStartTime = scheduler.now

        // device_reset
        autotruncation = false
        ready = false
        seekComplete = true
        seekInward = false
        trackDelta = 0
        stepLineAsserted = false
        recalibrated = false
    }

    private static func parseFields(_ text: String, _ names: [String]) -> [Int] {
        var result: [Int] = []
        let fields = text.split(separator: ",")
        for (i, name) in names.enumerated() {
            guard i < fields.count else {
                return []
            }
            let parts = fields[i].split(separator: ":")
            guard parts.count == 2, parts[0] == name, let value = Int(parts[1]) else {
                return []
            }
            result.append(value)
        }
        return result
    }

    /// Writes back all cached tracks and the learned layout, then stops the drive (call_unload).
    func unload() {
        flush()
        for timer in [indexTimer, spinupTimer, seekTimer, cacheTimer] {
            if let timer = timer {
                timer.reset()
                scheduler.removeTimer(timer)
            }
        }
        chd.close()
    }

    /// Writes back the dirty tracks and the layout metadata, as MAME does when the image unloads.
    func flush() {
        cache.cleanup()
        let params = format.param
        let oldparams = format.paramOld
        if (chd.isWritable) {
            if (!params.equalsRec(oldparams)) {
                let text = String(format: Self.recMetadataFormat, params.interleave, params.cylskew, params.headskew,
                                  params.writePrecompCylinder, params.reducedWcurrCylinder)
                try? chd.writeMetadataString(tag: CHDFile.mfmHardDiskMetadataTag, index: 0, text)
            }
            if (!params.equalsGap(oldparams)) {
                let text = String(format: Self.gapMetadataFormat, params.gap1, params.gap2, params.gap3, params.sync,
                                  params.headerlen, params.ecctype)
                try? chd.writeMetadataString(tag: CHDFile.mfmHardDiskMetadataTag, index: 1, text)
            }
            format.paramOld = params
        }
    }

    /// The encoded words of a track, for the Disk Explorer: the cached copy if there is one (it may
    /// hold changes not yet written back), else one built from the CHD. Leaves the cache as it was.
    func inspectTrack(_ cylinder: Int, _ head: Int) -> [UInt16]? {
        if let cached = cache.peekTrackImage(cylinder, head) {
            return Array(UnsafeBufferPointer(start: cached, count: trackimageSize))
        }
        let buffer = UnsafeMutablePointer<UInt16>.allocate(capacity: trackimageSize)
        defer { buffer.deallocate() }
        buffer.initialize(repeating: 0, count: trackimageSize)
        guard loadTrack(buffer, cylinder, head) else {
            return nil
        }
        return Array(UnsafeBufferPointer(start: buffer, count: trackimageSize))
    }

    /// Reloads the cached tracks from the image, after sectors were written to it directly.
    func reloadCache() {
        cache.cleanup()
        cache.reload()
    }

    func readyR() -> Bool { return ready }
    func seekCompleteR() -> Bool { return seekComplete }
    func trk00R() -> Bool { return currentCylinder == 0 }
    func headselW(_ head: Int) { currentHead = head & 0x0f }

    func trackEndTime() -> EmuTime {
        var nexttime = revTime - 2000
        var endtime = EmuTime.never
        if (!ready) {
            nexttime = nexttime * 2
        }
        if (!revolutionStartTime.isNever) {
            endtime = revolutionStartTime + nexttime
        }
        return endtime
    }

    private func indexTimerExpired() {
        revolutionStartTime = scheduler.now
        indexPulseCallback?(self, true)
        indexPulseCallback?(self, false)
    }

    private func recalibrate() {
        // Start recalibrating
        directionInW(false)
        while (-trackDelta < physCylinders) {
            stepW(true)
            stepW(false)
        }
    }

    private func seekUpdate() {
        switch (stepPhase) {
        case Self.stepCollect:
            // Collect timer has expired; start moving head
            headMove()
        case Self.stepMoving:
            // Head has reached final position; check whether more steps came in while moving
            if (trackDelta == 0) {
                // Start the settle timer
                stepPhase = Self.stepSettle
                seekTimer.adjust(settleTime)
            } else {
                headMove()
            }
        case Self.stepSettle:
            // Do we have new step pulses?
            if (trackDelta != 0) {
                headMove()
            } else {
                // Seek completed
                if (!recalibrated) {
                    ready = true
                    recalibrated = true
                    readyCallback?(self, true)
                }
                seekComplete = true
                seekCompleteCallback?(self, true)
                stepPhase = Self.stepCollect
            }
        default:
            break
        }
    }

    private func headMove() {
        let steps = abs(trackDelta)
        stepPhase = Self.stepMoving
        seekTimer.adjust(stepTime * Double(steps))

        currentCylinder += trackDelta
        if (currentCylinder < 0) {
            currentCylinder = 0
        }
        if (currentCylinder >= actualCylinders) {
            currentCylinder = actualCylinders - 1
        }
        trackDelta = 0
    }

    func directionInW(_ asserted: Bool) {
        seekInward = asserted
    }

    func stepW(_ asserted: Bool) {
        if (asserted && !stepLineAsserted) {
            if (seekComplete) {
                stepPhase = Self.stepCollect
                seekComplete = false
                seekCompleteCallback?(self, false)
            }

            // Counting the pulses
            trackDelta += seekInward ? 1 : -1
            if (trackDelta < -physCylinders || trackDelta > physCylinders) {
                autotruncation = true
            }
            seekTimer.adjust(.usec(250))   // Start the collect timer
        }
        stepLineAsserted = asserted
    }

    /// Finds the word position for a point in time and moves `fromWhen` past the word.
    private func findPosition(_ fromWhen: inout EmuTime, _ limit: EmuTime, _ bytepos: inout Int, _ bit: inout Int) -> Bool {
        // As we stop some few cells early each track, we adjust our position to the track start
        if (fromWhen < revolutionStartTime) {
            fromWhen = revolutionStartTime
        }

        // Calculate the position in the track, given the from_when time and the revolution_start_time.
        // Emulated times are whole nanoseconds, so dividing by the cell size counts cells exactly.
        var cell = Int(((fromWhen - revolutionStartTime) / Double(cellSize)).rounded(.down))

        fromWhen += (encoding == .mfmBits) ? EmuTime(cellSize) : EmuTime(16 * cellSize)
        if (fromWhen > limit) {
            return true
        }

        bytepos = cell / 16

        // Reached the end
        if (bytepos >= trackimageSize) {
            revolutionStartTime += revTime
            cell = Int(((fromWhen - revolutionStartTime) / Double(cellSize)).rounded(.down))
            bytepos = cell / 16
        }

        if (bytepos < 0) {
            bytepos = 0
        }
        bit = cell % 16
        return false
    }

    func read(_ fromWhen: inout EmuTime, _ limit: EmuTime, _ cdata: inout UInt16) -> Bool {
        guard let track = cache.getTrackImage(currentCylinder, currentHead) else {
            // What shall we do in this case?
            cdata = 0
            return false
        }

        var bytepos = 0
        var bitpos = 0
        let offlimit = findPosition(&fromWhen, limit, &bytepos, &bitpos)
        if (offlimit) {
            return true
        }
        if (bytepos >= trackimageSize) {
            bytepos = trackimageSize - 1
        }

        if (encoding == .mfmBits) {
            // We will deliver a single bit
            cdata = ((track[bytepos] << UInt16(bitpos)) & 0x8000) >> 15
        } else {
            // We will deliver a whole byte
            cdata = track[bytepos]
        }
        return false
    }

    func write(_ fromWhen: inout EmuTime, _ limit: EmuTime, _ cdata: UInt16, wpcom: Bool, reducedWC: Bool) -> Bool {
        guard let track = cache.getTrackImage(currentCylinder, currentHead) else {
            // What shall we do in this case?
            return false
        }

        var bytepos = 0
        var bitpos = 0
        let offlimit = findPosition(&fromWhen, limit, &bytepos, &bitpos)
        if (offlimit) {
            return true
        }
        if (bytepos >= trackimageSize) {
            bytepos = trackimageSize - 1
        }

        cache.markCurrentAsDirty()

        if (encoding == .mfmBits) {
            if (cdata != 0) {
                track[bytepos] |= (0x8000 >> UInt16(bitpos))
            } else {
                track[bytepos] &= ~(0x8000 >> UInt16(bitpos))
            }
        } else {
            track[bytepos] = cdata
        }

        // Update write precompensation and reduced write current
        if (reducedWC && (format.param.reducedWcurrCylinder == -1 || currentCylinder < format.param.reducedWcurrCylinder)) {
            format.param.reducedWcurrCylinder = currentCylinder
        }
        if (wpcom && (format.param.writePrecompCylinder == -1 || currentCylinder < format.param.writePrecompCylinder)) {
            format.param.writePrecompCylinder = currentCylinder
        }
        return false
    }

    fileprivate func loadTrack(_ data: UnsafeMutablePointer<UInt16>, _ cylinder: Int, _ head: Int) -> Bool {
        return format.load(chd, data, trackimageSize, cylinder, head)
    }

    fileprivate func writeTrack(_ data: UnsafeMutablePointer<UInt16>, _ cylinder: Int, _ head: Int) {
        _ = format.save(chd, data, trackimageSize, cylinder, head)
        let first = (cylinder * format.param.heads + head) * format.param.sectorsPerTrack
        writeCallback?(first..<(first + format.param.sectorsPerTrack))
    }

    fileprivate var actualHeads: Int {
        return format.param.heads
    }
}


/// The cache of encoded track images (MAME's mfmhd_trackimage_cache), most recently used first.
private final class TrackImageCache {
    final class TrackImage {
        var dirty = false
        var cylinder = 0
        var head = 0
        let encdata: UnsafeMutablePointer<UInt16>

        init(size: Int) {
            encdata = UnsafeMutablePointer<UInt16>.allocate(capacity: size)
            encdata.initialize(repeating: 0, count: size)
        }

        deinit {
            encdata.deallocate()
        }
    }

    private unowned let disk: MFMHardDisk
    private let tracksize: Int
    private let trackslots: Int
    private var tracks: [TrackImage] = []

    init(disk: MFMHardDisk, tracksize: Int, trackslots: Int) {
        self.disk = disk
        self.tracksize = tracksize
        self.trackslots = trackslots
    }

    /// Initially, we read the first cylinders into the cache (MAME's init).
    func loadInitial() -> Bool {
        var head = 0
        var cylinder = 0
        for _ in 0..<trackslots {
            let track = TrackImage(size: tracksize)
            if (!disk.loadTrack(track.encdata, cylinder, head)) {
                return false
            }
            track.cylinder = cylinder
            track.head = head
            head += 1
            if (head >= disk.actualHeads) {
                head = 0
                cylinder += 1
            }
            tracks.append(track)
        }
        return true
    }

    func writeBackOne() {
        for track in tracks where track.dirty {
            disk.writeTrack(track.encdata, track.cylinder, track.head)
            track.dirty = false
            break
        }
    }

    func cleanup() {
        for track in tracks where track.dirty {
            disk.writeTrack(track.encdata, track.cylinder, track.head)
            track.dirty = false
        }
    }

    func reload() {
        for track in tracks {
            _ = disk.loadTrack(track.encdata, track.cylinder, track.head)
            track.dirty = false
        }
    }

    func markCurrentAsDirty() {
        tracks.first?.dirty = true
    }

    /// The track image for a cylinder and head, moved to the front; the least recently used
    /// line is written back and reloaded when it isn't cached.
    /// A cached track, without moving it in the cache or loading it.
    func peekTrackImage(_ cylinder: Int, _ head: Int) -> UnsafeMutablePointer<UInt16>? {
        return tracks.first(where: { $0.cylinder == cylinder && $0.head == head })?.encdata
    }

    func getTrackImage(_ cylinder: Int, _ head: Int) -> UnsafeMutablePointer<UInt16>? {
        guard !tracks.isEmpty else {
            return nil
        }
        let first = tracks[0]
        if (first.cylinder == cylinder && first.head == head) {
            return first.encdata
        }
        if let index = tracks.firstIndex(where: { $0.cylinder == cylinder && $0.head == head }) {
            let track = tracks.remove(at: index)
            tracks.insert(track, at: 0)
            return track.encdata
        }

        // Evict the last line, and reload it with the requested track
        let track = tracks.removeLast()
        if (track.dirty) {
            disk.writeTrack(track.encdata, track.cylinder, track.head)
            track.dirty = false
        }
        let loaded = disk.loadTrack(track.encdata, cylinder, head)
        track.dirty = false
        track.cylinder = cylinder
        track.head = head
        // MAME leaves the reloaded line in place; the next lookup moves it to the front
        tracks.append(track)
        if (!loaded) {
            return nil
        }
        return getTrackImage(cylinder, head)
    }
}


// MARK: - Saved state

extension MFMHardDisk {
    struct SavedState: Codable {
        fileprivate var ready: Bool
        fileprivate var currentCylinder: Int
        fileprivate var currentHead: Int
        fileprivate var trackDelta: Int
        fileprivate var stepPhase: Int
        fileprivate var seekComplete: Bool
        fileprivate var seekInward: Bool
        fileprivate var autotruncation: Bool
        fileprivate var recalibrated: Bool
        fileprivate var stepLineAsserted: Bool
        fileprivate var revolutionStartTime: EmuTime
        fileprivate var settleTime: EmuTime
        fileprivate var stepTime: EmuTime
        fileprivate var indexTimer: EmulatedTimerState
        fileprivate var spinupTimer: EmulatedTimerState
        fileprivate var seekTimer: EmulatedTimerState
        fileprivate var cacheTimer: EmulatedTimerState
    }

    var savedState: SavedState {
        SavedState(
                   ready: ready,
                   currentCylinder: currentCylinder,
                   currentHead: currentHead,
                   trackDelta: trackDelta,
                   stepPhase: stepPhase,
                   seekComplete: seekComplete,
                   seekInward: seekInward,
                   autotruncation: autotruncation,
                   recalibrated: recalibrated,
                   stepLineAsserted: stepLineAsserted,
                   revolutionStartTime: revolutionStartTime,
                   settleTime: settleTime,
                   stepTime: stepTime,
                   indexTimer: indexTimer.savedState,
                   spinupTimer: spinupTimer.savedState,
                   seekTimer: seekTimer.savedState,
                   cacheTimer: cacheTimer.savedState)
    }

    /// The mechanism, after the image was inserted again.
    func restore(_ state: SavedState) {
        ready = state.ready
        currentCylinder = state.currentCylinder
        currentHead = state.currentHead
        trackDelta = state.trackDelta
        stepPhase = state.stepPhase
        seekComplete = state.seekComplete
        seekInward = state.seekInward
        autotruncation = state.autotruncation
        recalibrated = state.recalibrated
        stepLineAsserted = state.stepLineAsserted
        revolutionStartTime = state.revolutionStartTime
        settleTime = state.settleTime
        stepTime = state.stepTime
        indexTimer.restore(state.indexTimer)
        spinupTimer.restore(state.spinupTimer)
        seekTimer.restore(state.seekTimer)
        cacheTimer.restore(state.cacheTimer)
    }
}
