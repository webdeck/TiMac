//
//  FloppyImage.swift
//  TI994A
//
//  The in-memory flux representation of a floppy disk and the shared helpers of the image formats.
//  Ported from MAME's lib/formats/flopimg.cpp (BSD-3-Clause, Olivier Galibert); full tracks only.
//

import Foundation


/// One track side: a sorted list of cell entries, each an MG_ type in the top 4 bits and an angular
/// position (0..<200,000,000, one revolution) in the low 28 bits.
final class FloppyTrack: @unchecked Sendable {
    var cells: [UInt32] = []
    var writeSplice: UInt32 = 0

    init() {}
    init(copying other: FloppyTrack) {
        // Arrays are copy-on-write, so a snapshot shares storage until one side changes
        cells = other.cells
        writeSplice = other.writeSplice
    }
}


/// MAME's floppy_image: the magnetic contents of a disk, independent of the file format.
final class FloppyImage: @unchecked Sendable {
    static let timeMask: UInt32 = 0x0fff_ffff
    static let mgMask: UInt32 = 0xf000_0000
    static let mgShift: UInt32 = 28
    static let mgF: UInt32 = 0 << 28    // Flux orientation change
    static let mgN: UInt32 = 1 << 28    // Start of a non-magnetized zone (neutral)
    static let mgD: UInt32 = 2 << 28    // Start of a damaged zone
    static let mgE: UInt32 = 3 << 28    // End of one of the previous zones, inclusive

    // Form factors
    static let ff525: UInt32 = 0x2035_3235
    static let ff35: UInt32 = 0x2020_3533

    // Variants
    static let sssd: UInt32 = 0x4453_5353
    static let ssdd: UInt32 = 0x4444_5353
    static let ssqd: UInt32 = 0x4451_5353
    static let dssd: UInt32 = 0x4453_5344
    static let dsdd: UInt32 = 0x4444_5344
    static let dsqd: UInt32 = 0x4451_5344
    static let dshd: UInt32 = 0x4448_5344
    static let dsed: UInt32 = 0x4445_5344

    // Encodings
    static let fm = 0
    static let mfm = 1

    let tracks: Int
    let heads: Int
    let formFactor: UInt32
    var variant: UInt32 = 0
    private let trackArray: [[FloppyTrack]]

    init(tracks: Int, heads: Int, formFactor: UInt32) {
        self.tracks = tracks
        self.heads = heads
        self.formFactor = formFactor
        trackArray = (0..<tracks).map { _ in (0..<heads).map { _ in FloppyTrack() } }
    }

    /// A copy that shares the cell buffers (copy-on-write), so it can be saved on another thread
    /// while the drive keeps writing to this image.
    init(snapshotOf other: FloppyImage) {
        tracks = other.tracks
        heads = other.heads
        formFactor = other.formFactor
        variant = other.variant
        trackArray = other.trackArray.map { $0.map { FloppyTrack(copying: $0) } }
    }

    func track(_ track: Int, _ head: Int) -> FloppyTrack {
        return trackArray[track][head]
    }

    func getMaximalGeometry() -> (tracks: Int, heads: Int) {
        return (tracks, heads)
    }

    /// The tracks and heads actually holding data (MAME's get_actual_geometry).
    func getActualGeometry() -> (tracks: Int, heads: Int) {
        var maxt = tracks - 1
        var maxh = heads - 1
        while (maxt >= 0) {
            var found = false
            for head in 0...maxh where !trackArray[maxt][head].cells.isEmpty {
                found = true
            }
            if (found) { break }
            maxt -= 1
        }
        if (maxt < 0) {
            return (0, 0)
        }
        do {
            while (maxh >= 0) {
                var found = false
                for track in 0...maxt where !trackArray[track][maxh].cells.isEmpty {
                    found = true
                }
                if (found) { break }
                maxh -= 1
            }
        }
        return (maxt + 1, maxh + 1)
    }

    func trackIsFormatted(_ track: Int, _ head: Int) -> Bool {
        guard track < tracks, head < heads else {
            return false
        }
        return trackArray[track][head].cells.contains { ($0 & Self.mgMask) == Self.mgF }
    }
}


/// Random access to an image file's bytes, like MAME's util::random_read_write with a 0xff fill:
/// reads past the end return 0xff, and writes past the end extend the file with 0xff.
struct ImageBytes {
    var bytes: [UInt8]

    init(_ bytes: [UInt8] = []) {
        self.bytes = bytes
    }

    var length: Int { return bytes.count }

    func read(at offset: Int, count: Int) -> [UInt8] {
        var result = [UInt8](repeating: 0xff, count: count)
        if (offset < bytes.count) {
            let available = min(count, bytes.count - offset)
            for i in 0..<available {
                result[i] = bytes[offset + i]
            }
        }
        return result
    }

    mutating func write(at offset: Int, _ data: ArraySlice<UInt8>) {
        let end = offset + data.count
        if (end > bytes.count) {
            bytes.append(contentsOf: [UInt8](repeating: 0xff, count: end - bytes.count))
        }
        var position = offset
        for byte in data {
            bytes[position] = byte
            position += 1
        }
    }

    mutating func write(at offset: Int, _ data: [UInt8]) {
        write(at: offset, data[...])
    }
}


/// MAME's floppy_image_format_t: identifies, loads, and saves one kind of image file.
protocol FloppyImageFormat: Sendable {
    var name: String { get }
    var supportsSave: Bool { get }
    func identify(_ io: ImageBytes, formFactor: UInt32, variants: [UInt32]) -> Int
    func load(_ io: ImageBytes, formFactor: UInt32, variants: [UInt32], image: FloppyImage) -> Bool
    func save(_ io: inout ImageBytes, variants: [UInt32], image: FloppyImage) -> Bool
}

/// identify() scores, combined with |
enum FloppyIdentify {
    static let hint = 0x01
    static let ext = 0x02
    static let size = 0x04
    static let sign = 0x08
    static let structure = 0x10
}


/// The cell-level writers and the bitstream reader shared by the formats (flopimg.cpp).
enum FloppyFormatHelpers {
    static let mg0: UInt32 = 4 << 28
    static let mg1: UInt32 = 5 << 28

    @inline(__always)
    static func bitW(_ buffer: inout [UInt32], _ value: Bool, _ size: UInt32) {
        buffer.append((value ? mg1 : mg0) | size)
    }

    @inline(__always)
    static func bitR(_ buffer: [UInt32], _ offset: Int) -> Bool {
        return (buffer[offset] & FloppyImage.mgMask) == mg1
    }

    static func rawW(_ buffer: inout [UInt32], _ n: Int, _ value: UInt32, _ size: UInt32) {
        for i in stride(from: n - 1, through: 0, by: -1) {
            bitW(&buffer, ((value >> UInt32(i)) & 1) != 0, size)
        }
    }

    static func mfmW(_ buffer: inout [UInt32], _ n: Int, _ value: UInt32, _ size: UInt32) {
        var prec = buffer.isEmpty ? false : bitR(buffer, buffer.count - 1)
        for i in stride(from: n - 1, through: 0, by: -1) {
            let bit = ((value >> UInt32(i)) & 1) != 0
            bitW(&buffer, !(prec || bit), size)
            bitW(&buffer, bit, size)
            prec = bit
        }
    }

    static func fmW(_ buffer: inout [UInt32], _ n: Int, _ value: UInt32, _ size: UInt32) {
        for i in stride(from: n - 1, through: 0, by: -1) {
            let bit = ((value >> UInt32(i)) & 1) != 0
            bitW(&buffer, true, size)
            bitW(&buffer, bit, size)
        }
    }

    static func normalizeTimes(_ buffer: inout [UInt32], lastPosition: UInt32) {
        for i in 0..<buffer.count {
            let time = UInt64(buffer[i] & FloppyImage.timeMask)
            buffer[i] = (buffer[i] & FloppyImage.mgMask) | UInt32(200_000_000 * time / UInt64(lastPosition))
        }
    }

    /// Converts a list of cell levels (MG_0/MG_1 with cell sizes) into flux positions.
    static func generateTrackFromLevels(track: Int, head: Int, trackbuf: [UInt32], splicePos: Int, image: FloppyImage) {
        let splice = splicePos % trackbuf.count
        let spliceAngularPos = trackbuf[splice] & FloppyImage.timeMask

        var dest: [UInt32] = []
        dest.reserveCapacity(trackbuf.count / 2)
        var totalTime: UInt32 = 0
        for elem in trackbuf {
            let bit = elem & FloppyImage.mgMask
            let time = elem & FloppyImage.timeMask
            if (bit == mg1) {
                dest.append(FloppyImage.mgF | (totalTime + (time >> 1)))
            } else if (bit != mg0) {
                dest.append(bit | totalTime)
            }
            totalTime += time
        }

        normalizeTimes(&dest, lastPosition: totalTime)
        let t = image.track(track, head)
        t.cells = dest
        t.writeSplice = spliceAngularPos
    }

    /// Reads a track back into a bitstream of cells with a software PLL.
    static func generateBitstreamFromTrack(track: Int, head: Int, cellSize: Int, image: FloppyImage) -> [Bool] {
        let tbuf = image.track(track, head).cells
        var trackbuf: [Bool] = []
        let trackHasInfo = tbuf.contains { ($0 & FloppyImage.mgMask) == FloppyImage.mgF }
        if (!trackHasInfo) {
            // Unformatted track
            return [Bool](repeating: false, count: 200_000_000 / cellSize)
        }

        var pll = BitstreamPLL(tbuf: tbuf, cellSize: cellSize)
        trackbuf.reserveCapacity(200_000_000 / cellSize + 16)
        while (true) {
            let (bit, first) = pll.get()
            if (first) {
                trackbuf.append(bit)
                break
            }
        }
        while (true) {
            let (bit, first) = pll.get()
            if (first) {
                break
            }
            trackbuf.append(bit)
        }
        return trackbuf
    }

    /// The PLL class inside generate_bitstream_from_track.
    private struct BitstreamPLL {
        let tbuf: [UInt32]
        var curPos: Int
        var curEntry: Int
        var period: Int
        let periodAdjustBase: Int
        let minPeriod: Int
        let maxPeriod: Int
        var phaseAdjust = 0
        var freqHist = 0
        var nextIsFirst = false

        init(tbuf: [UInt32], cellSize: Int) {
            self.tbuf = tbuf
            period = cellSize
            periodAdjustBase = Int(Double(period) * 0.05)
            minPeriod = Int(Double(cellSize) * 0.75)
            maxPeriod = Int(Double(cellSize) * 1.25)

            // Try to go back 16 flux changes from the end of the track, or at most at the start
            var fluxToStep = 16
            curEntry = tbuf.count - 1
            while (curEntry > 0 && fluxToStep > 0) {
                if ((tbuf[curEntry] & FloppyImage.mgMask) == FloppyImage.mgF) {
                    fluxToStep -= 1
                }
                curEntry -= 1
            }

            // Go back by half-a-period
            curPos = Int(tbuf[curEntry] & FloppyImage.timeMask) - period / 2

            // Adjust the entry accordingly
            while (curEntry > 0 && (curPos > Int(tbuf[curEntry] & FloppyImage.timeMask))) {
                curEntry -= 1
            }

            // Now go to the next flux change from there
            while ((tbuf[curEntry] & FloppyImage.mgMask) != FloppyImage.mgF) {
                curEntry += 1
            }
        }

        mutating func get() -> (Bool, Bool) {
            let bit: Bool
            var first: Bool
            var edge = Int(tbuf[curEntry] & FloppyImage.timeMask)
            if (edge < curPos) {
                edge += 200_000_000
            }
            let next = curPos + period + phaseAdjust

            if (edge >= next) {
                // No transition in the window means 0 and pll in free run mode
                bit = false
                phaseAdjust = 0
            } else {
                // Transition in the window means 1, and the pll is adjusted
                bit = true
                let delta = edge - (next - period / 2)
                phaseAdjust = Int(0.65 * Double(delta))

                if (delta < 0) {
                    freqHist = (freqHist < 0) ? freqHist - 1 : -1
                } else if (delta > 0) {
                    freqHist = (freqHist > 0) ? freqHist + 1 : 1
                } else {
                    freqHist = 0
                }

                if (freqHist != 0) {
                    let afh = freqHist < 0 ? -freqHist : freqHist
                    if (afh > 1) {
                        var aper = periodAdjustBase * delta / period
                        if (aper == 0) {
                            aper = freqHist < 0 ? -1 : 1
                        }
                        period += aper
                        if (period < minPeriod) {
                            period = minPeriod
                        } else if (period > maxPeriod) {
                            period = maxPeriod
                        }
                    }
                }
            }

            first = nextIsFirst
            nextIsFirst = false

            curPos = next
            if (curPos >= 200_000_000) {
                curPos -= 200_000_000
                curEntry = 0
                if (curPos >= period / 2) {
                    first = true
                } else {
                    nextIsFirst = true
                }
            }
            while (curEntry < tbuf.count - 1 && Int(tbuf[curEntry] & FloppyImage.timeMask) < curPos) {
                curEntry += 1
            }

            // Wrap around
            if (curEntry == tbuf.count - 1 && Int(tbuf[curEntry] & FloppyImage.timeMask) < curPos) {
                curEntry = 0
            }

            return (bit, first)
        }
    }
}


/// MAME's ccitt_crc16_one: the CRC-CCITT of one byte.
@inline(__always)
func ccittCRC16One(_ crc: UInt16, _ data: UInt8) -> UInt16 {
    var crc = crc ^ (UInt16(data) << 8)
    for _ in 0..<8 {
        if ((crc & 0x8000) != 0) {
            crc = (crc << 1) ^ 0x1021
        } else {
            crc = crc << 1
        }
    }
    return crc
}
