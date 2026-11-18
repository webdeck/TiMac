//
//  HFEFormat.swift
//  TI994A
//
//  HxC Floppy Emulator images (.hfe), the raw flux format of the Lotharek floppy emulator.
//  Loading is ported from MAME's lib/formats/hxchfe_dsk.cpp (BSD-3-Clause, Michael Zapf).
//  MAME doesn't save HFE images; saving here resamples each track at the file's own bit rate.
//

import Foundation


final class HFEFormat: FloppyImageFormat, @unchecked Sendable {
    private static let signature: [UInt8] = Array("HXCPICFE".utf8)
    private static let headerLength = 512
    private static let trackTableLength = 1024
    private static let dumpThreshold = 4

    // Track encodings
    private static let isoibmMFMEncoding = 0x00
    private static let amigaMFMEncoding = 0x01
    private static let isoibmFMEncoding = 0x02
    private static let emuFMEncoding = 0x03
    private static let s950HDFloppyMode = 0x0d

    var name: String { return "hfe" }
    var supportsSave: Bool { return true }

    func identify(_ io: ImageBytes, formFactor: UInt32, variants: [UInt32]) -> Int {
        guard io.length >= 8 else {
            return 0
        }
        return (io.read(at: 0, count: 8) == Self.signature) ? FloppyIdentify.sign : 0
    }

    /// The header fields used here, read from the file.
    struct Header {
        var cylinders: Int
        var heads: Int
        var trackEncoding: Int
        var bitRate: Int
        var cylOffset: [Int]
        var cylLength: [Int]
    }

    static func readHeader(_ io: ImageBytes) -> Header? {
        let header = io.read(at: 0, count: headerLength)
        // Format revision must be 0
        guard Array(header[0..<8]) == signature, header[8] == 0 else {
            return nil
        }
        let cylinders = Int(header[9])
        let heads = Int(header[10])
        let encoding = Int(header[11])
        let bitRate = Int(header[12]) | (Int(header[13]) << 8)
        let tableOffset = Int(header[18]) | (Int(header[19]) << 8)
        let table = io.read(at: tableOffset << 9, count: trackTableLength)
        var offsets: [Int] = []
        var lengths: [Int] = []
        for i in 0..<min(cylinders, trackTableLength / 4) {
            offsets.append(Int(table[4 * i]) | (Int(table[4 * i + 1]) << 8))
            lengths.append(Int(table[4 * i + 2]) | (Int(table[4 * i + 3]) << 8))
        }
        return Header(cylinders: cylinders, heads: heads, trackEncoding: encoding, bitRate: bitRate,
                      cylOffset: offsets, cylLength: lengths)
    }

    func load(_ io: ImageBytes, formFactor: UInt32, variants: [UInt32], image: FloppyImage) -> Bool {
        let (drivecyl, _) = image.getMaximalGeometry()
        guard var info = Self.readHeader(io) else {
            return false
        }
        let header = io.read(at: 0, count: Self.headerLength)

        if (drivecyl < info.cylinders) {
            if (info.cylinders - drivecyl > Self.dumpThreshold) {
                // Cannot load an image with more cylinders than the drive
                return false
            }
            // Some dumps have a few excess tracks to be safe; skip those tracks
            info.cylinders = drivecyl
        }
        if (info.cylinders <= drivecyl / 2) {
            // Use double stepping (not supported, as in MAME)
            return false
        }
        if (info.trackEncoding > Self.emuFMEncoding) {
            return false
        }
        if (info.bitRate > 500 || info.bitRate == 0) {
            return false
        }
        let samplelength = 500000 / info.bitRate
        if (Int(header[16]) > Self.s950HDFloppyMode) {
            return false
        }

        // Load the tracks
        for cyl in 0..<info.cylinders {
            guard cyl < info.cylLength.count else {
                break
            }
            // The HFE format interleaves the two sides per cylinder at every 256 bytes
            let buffer = io.read(at: info.cylOffset[cyl] << 9, count: info.cylLength[cyl])
            Self.generateTrackFromHFEBitstream(cyl: cyl, head: 0, samplelength: samplelength, trackbuf: buffer,
                                               trackEnd: info.cylLength[cyl], image: image)
            if (info.heads == 2 && image.heads > 1) {
                Self.generateTrackFromHFEBitstream(cyl: cyl, head: 1, samplelength: samplelength, trackbuf: buffer,
                                                   trackEnd: info.cylLength[cyl], image: image)
            }
        }

        // Find variant
        if (info.trackEncoding == Self.isoibmFMEncoding || info.trackEncoding == Self.emuFMEncoding) {
            // FM is for single density
            image.variant = (info.heads == 1) ? FloppyImage.sssd : FloppyImage.dssd
        } else if (info.trackEncoding == Self.isoibmMFMEncoding || info.trackEncoding == Self.amigaMFMEncoding) {
            // Use cylinder 1 (cyl 0 may have special encodings)
            let lengthIndex = info.cylLength.count > 1 ? 1 : 0
            let cellcount = (info.cylLength[lengthIndex] * 8 / 2) * 250 / info.bitRate
            if (cellcount > 300000) {
                image.variant = FloppyImage.dsed
            } else if (cellcount > 150000) {
                image.variant = FloppyImage.dshd
            } else if (cellcount > 90000) {
                // We cannot distinguish DSDD from DSQD without knowing the size of the floppy disk
                image.variant = (info.heads == 1) ? FloppyImage.ssdd : FloppyImage.dsdd
            }
        } else {
            return false
        }
        return true
    }

    private static func generateTrackFromHFEBitstream(cyl: Int, head: Int, samplelength: Int, trackbuf: [UInt8],
                                                      trackEnd: Int, image: FloppyImage) {
        // Tracks are sampled at 250 kbit/s for both FM and MFM; when the samples run out before
        // 200 ms, the last byte repeats. Flux changes sit 500 ns before the cell end.
        var dest: [UInt32] = []
        dest.reserveCapacity(trackbuf.count * 2)
        var offset = 0x100
        var end = trackEnd
        if (head == 0) {
            offset = 0
            end -= 0x0100
        }
        guard end > 0, !trackbuf.isEmpty else {
            image.track(cyl, head).cells = []
            return
        }

        var time = -500
        while (time < 200_000_000) {   // one rotation in nanosec
            var current = (offset < trackbuf.count) ? trackbuf[offset] : 0
            for _ in 0..<8 {
                time += samplelength
                if ((current & 1) != 0) {
                    // Append another transition to the vector
                    dest.append(FloppyImage.mgF | UInt32(time))
                }
                // HFE uses little-endian bit order
                current >>= 1
            }
            offset += 1
            if ((offset & 0xff) == 0) {
                offset += 0x100
            }
            // When we have not reached the track end (after 0.2 sec) but run out of samples,
            // repeat the last value
            if (offset >= end) {
                offset = end - 1
            }
        }
        // Positions at or past one revolution belong to no cell
        while let last = dest.last, (last & FloppyImage.timeMask) >= 200_000_000 {
            dest.removeLast()
        }
        let t = image.track(cyl, head)
        t.cells = dest
        t.writeSplice = 0
    }

    /// Writes the flux back into the file's track data, keeping its header, track table, and
    /// track lengths. Each sample is a 1 when a flux change falls in it.
    func save(_ io: inout ImageBytes, variants: [UInt32], image: FloppyImage) -> Bool {
        guard let info = Self.readHeader(io), info.bitRate > 0 else {
            return false
        }
        let samplelength = 500000 / info.bitRate
        let cylinders = min(info.cylinders, image.tracks, info.cylLength.count)

        for cyl in 0..<cylinders {
            let length = info.cylLength[cyl]
            var buffer = io.read(at: info.cylOffset[cyl] << 9, count: length)
            for head in 0..<min(max(info.heads, 1), image.heads) {
                Self.writeHFEBitstream(cells: image.track(cyl, head).cells, head: head, samplelength: samplelength,
                                       buffer: &buffer, trackEnd: length)
            }
            io.write(at: info.cylOffset[cyl] << 9, buffer)
        }
        return true
    }

    private static func writeHFEBitstream(cells: [UInt32], head: Int, samplelength: Int, buffer: inout [UInt8], trackEnd: Int) {
        var offset = (head == 0) ? 0 : 0x100
        let end = (head == 0) ? trackEnd - 0x100 : trackEnd
        guard end > 0 else {
            return
        }
        var flux = cells.filter { ($0 & FloppyImage.mgMask) == FloppyImage.mgF }.map { Int($0 & FloppyImage.timeMask) }
        flux.sort()

        // The sample covering (time - samplelength, time] holds a transition when one falls in it,
        // matching the load's placement of transitions at the sample's end
        var index = 0
        var time = -500
        while (offset < end && offset < buffer.count) {
            var value: UInt8 = 0
            for bit in 0..<8 {
                time += samplelength
                while (index < flux.count && flux[index] <= time - samplelength) {
                    index += 1
                }
                if (index < flux.count && flux[index] <= time) {
                    value |= UInt8(1 << bit)
                    index += 1
                }
            }
            buffer[offset] = value
            offset += 1
            if ((offset & 0xff) == 0) {
                offset += 0x100
            }
        }
    }
}
