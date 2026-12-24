//
//  ATADrive.swift
//  TiMac
//
//  An ATA (IDE) hard disk on the Nouspikel IDE card, after MAME's machine/atahle.cpp and
//  atastorage.cpp (BSD-3-Clause): the task file, PIO data, and the commands the TI's IDE DSR,
//  Du2k, IDETEST and IDEDRIVE use. Commands finish at once (no busy time): the TI polls BSY/DRQ
//  and sees them done. The image is a MAME CHD (GDDD geometry, 512-byte sectors) or a raw dump.
//

import Foundation

/// A drive image: 512-byte sectors by LBA.
protocol ATAImage: AnyObject {
    var sectorCount: Int { get }
    var cylinders: Int { get }
    var heads: Int { get }
    var sectorsPerTrack: Int { get }
    var isWritable: Bool { get }
    func read(_ lba: Int) -> [UInt8]?
    @discardableResult func write(_ lba: Int, _ data: [UInt8]) -> Bool
    func close()
}

enum ATAImageError: LocalizedError {
    case sectorSize(Int)
    case tooSmall

    var errorDescription: String? {
        switch self {
        case .sectorSize(let n): return "The CHD has \(n)-byte sectors; an IDE or SCSI drive needs 512."
        case .tooSmall: return "The image is smaller than one 512-byte sector."
        }
    }
}

/// A raw image: the sectors back to back. Its geometry is made up (16 heads, 63 sectors).
final class RawATAImage: ATAImage {
    private let handle: FileHandle
    let sectorCount: Int
    let isWritable: Bool
    var heads: Int { 16 }
    var sectorsPerTrack: Int { 63 }
    var cylinders: Int { min(65535, max(1, sectorCount / (16 * 63))) }

    init(url: URL) throws {
        if let h = try? FileHandle(forUpdating: url) {
            handle = h
            isWritable = true
        } else {
            handle = try FileHandle(forReadingFrom: url)
            isWritable = false
        }
        let size = try handle.seekToEnd()
        sectorCount = Int(size / 512)
        if (sectorCount == 0) { throw ATAImageError.tooSmall }
    }

    func read(_ lba: Int) -> [UInt8]? {
        guard lba >= 0 && lba < sectorCount else { return nil }
        do {
            try handle.seek(toOffset: UInt64(lba) * 512)
            guard let data = try handle.read(upToCount: 512), data.count == 512 else { return nil }
            return [UInt8](data)
        } catch {
            return nil
        }
    }

    func write(_ lba: Int, _ data: [UInt8]) -> Bool {
        guard isWritable, lba >= 0 && lba < sectorCount else { return false }
        do {
            try handle.seek(toOffset: UInt64(lba) * 512)
            try handle.write(contentsOf: Data(data.prefix(512)))
            return true
        } catch {
            return false
        }
    }

    func close() { try? handle.close() }

    /// A new image of `sectors` 512-byte sectors, all zero.
    static func create(url: URL, sectors: Int) throws {
        FileManager.default.createFile(atPath: url.path, contents: nil)
        let h = try FileHandle(forWritingTo: url)
        try h.truncate(atOffset: UInt64(sectors) * 512)
        try h.close()
    }
}

/// A MAME hard disk CHD with 512-byte sectors.
final class CHDATAImage: ATAImage {
    private let chd: CHDFile
    let cylinders: Int
    let heads: Int
    let sectorsPerTrack: Int
    var sectorCount: Int { cylinders * heads * sectorsPerTrack }
    var isWritable: Bool { chd.isWritable }

    init(url: URL) throws {
        chd = try CHDFile(url: url, writable: true)
        let g = try chd.readGeometry()
        guard g.sectorBytes == 512 else {
            chd.close()
            throw ATAImageError.sectorSize(g.sectorBytes)
        }
        cylinders = g.cylinders
        heads = g.heads
        sectorsPerTrack = g.sectors
    }

    func read(_ lba: Int) -> [UInt8]? {
        guard lba >= 0 && lba < sectorCount else { return nil }
        var buffer = [UInt8](repeating: 0, count: 512)
        do {
            try chd.readUnits(lba, bytes: 512, into: &buffer)
            return buffer
        } catch {
            return nil
        }
    }

    func write(_ lba: Int, _ data: [UInt8]) -> Bool {
        guard isWritable, lba >= 0 && lba < sectorCount else { return false }
        return (try? chd.writeUnits(lba, bytes: 512, from: data)) != nil
    }

    func close() { chd.close() }
}

/// Opens a CHD (by its "MComprHD" tag) or a raw image.
func openATAImage(url: URL) throws -> ATAImage {
    let head = (try? FileHandle(forReadingFrom: url)).flatMap { h -> Data? in
        defer { try? h.close() }
        return try? h.read(upToCount: 8)
    }
    if let head, head == Data("MComprHD".utf8) {
        return try CHDATAImage(url: url)
    }
    return try RawATAImage(url: url)
}


/// One drive: its task file registers, buffer and command state. Both drives see every register
/// write (they share the cable); only the one DEV selects answers reads and runs commands.
final class ATADrive {
    static let statusERR: UInt8 = 0x01
    static let statusDRQ: UInt8 = 0x08
    static let statusDSC: UInt8 = 0x10
    static let statusDRDY: UInt8 = 0x40
    static let statusBSY: UInt8 = 0x80
    static let errorABRT: UInt8 = 0x04
    static let errorIDNF: UInt8 = 0x10

    let index: Int
    private(set) var image: ATAImage? = nil
    private(set) var url: URL? = nil

    // Task file
    private(set) var error: UInt8 = 0
    private(set) var feature: UInt8 = 0
    private(set) var sectorCount: UInt8 = 0
    private(set) var sectorNumber: UInt8 = 0
    private(set) var cylinderLow: UInt8 = 0
    private(set) var cylinderHigh: UInt8 = 0
    private(set) var deviceHead: UInt8 = 0xa0
    private(set) var status: UInt8 = 0
    private(set) var command: UInt8 = 0
    private(set) var deviceControl: UInt8 = 0
    /// INTRQ, before the card's enable and nIEN
    private(set) var irq = false

    /// Logical geometry (INITIALIZE DEVICE PARAMETERS changes it)
    private var logicalHeads = 16
    private var logicalSectors = 63

    private var buffer = [UInt8](repeating: 0, count: 512)
    private var bufferOffset = 0
    private var remaining = 0
    private var lba = 0
    private enum Transfer { case none, read, write, identify }
    private var transfer = Transfer.none

    /// Reads and writes since the last look, for the activity lights; the last command for the log.
    var activity: (read: Bool, write: Bool) = (false, false)
    var onCommand: ((ATADrive, UInt8, Int, Int, Bool) -> Void)? = nil

    /// Identifies itself as a CompactFlash card
    private let isCompactFlash: Bool

    init(index: Int, isCompactFlash: Bool = false) {
        self.index = index
        self.isCompactFlash = isCompactFlash
    }

    var isPresent: Bool { image != nil }

    func attach(_ image: ATAImage?, url: URL?) {
        self.image?.close()
        self.image = image
        self.url = url
        if let image {
            logicalHeads = image.heads
            logicalSectors = image.sectorsPerTrack
        }
        reset()
    }

    /// Power-on and SRST: the diagnostic signature, ready.
    func reset() {
        transfer = .none
        bufferOffset = 0
        remaining = 0
        irq = false
        error = 0x01
        sectorCount = 1
        sectorNumber = 1
        cylinderLow = 0
        cylinderHigh = 0
        deviceHead = 0xa0
        status = isPresent ? (Self.statusDRDY | Self.statusDSC) : 0
    }

    private var selected: Bool { Int(deviceHead >> 4) & 1 == index }

    // MARK: Registers (cs0 = command block >1F0, cs1 = control block >3F6)

    func readCS0(_ reg: Int) -> UInt16 {
        switch reg {
        case 0: return readData()
        case 1: return UInt16(error)
        case 2: return UInt16(sectorCount)
        case 3: return UInt16(sectorNumber)
        case 4: return UInt16(cylinderLow)
        case 5: return UInt16(cylinderHigh)
        case 6: return UInt16(deviceHead)
        default:
            irq = false
            return UInt16(status)
        }
    }

    func writeCS0(_ reg: Int, _ value: UInt16) {
        let byte = UInt8(value & 0xff)
        switch reg {
        case 0: if selected { writeData(value) }
        case 1: feature = byte
        case 2: sectorCount = byte
        case 3: sectorNumber = byte
        case 4: cylinderLow = byte
        case 5: cylinderHigh = byte
        case 6: deviceHead = byte
        default:
            if selected && isPresent { execute(byte) }
        }
    }

    func readCS1(_ reg: Int) -> UInt16 {
        // Alternate status, which leaves INTRQ alone
        return (reg == 6) ? UInt16(status) : 0
    }

    func writeCS1(_ reg: Int, _ value: UInt16) {
        guard reg == 6 else { return }
        let byte = UInt8(value & 0xff)
        // SRST going 1 -> 0 ends the reset
        if (deviceControl & 0x04) != 0 && (byte & 0x04) == 0 {
            reset()
        }
        deviceControl = byte
    }

    /// INTRQ as the drive drives it: masked by nIEN.
    var interruptLine: Bool { selected && irq && (deviceControl & 0x02) == 0 }

    // MARK: Data

    private func readData() -> UInt16 {
        guard selected, (status & Self.statusDRQ) != 0, transfer == .read || transfer == .identify else { return 0 }
        let value = UInt16(buffer[bufferOffset]) | UInt16(buffer[bufferOffset + 1]) << 8
        bufferOffset += 2
        if (bufferOffset >= 512) {
            status &= ~Self.statusDRQ
            if (transfer == .read && remaining > 0) {
                lba += 1
                nextReadSector()
            } else {
                transfer = .none
            }
        }
        return value
    }

    private func writeData(_ value: UInt16) {
        guard (status & Self.statusDRQ) != 0, transfer == .write else { return }
        buffer[bufferOffset] = UInt8(value & 0xff)
        buffer[bufferOffset + 1] = UInt8(value >> 8)
        bufferOffset += 2
        guard bufferOffset >= 512 else { return }
        status &= ~Self.statusDRQ
        if (image?.write(lba, buffer) != true) {
            fail(Self.errorIDNF)
            return
        }
        activity.write = true
        remaining -= 1
        setAddress(lba)
        irq = true
        if (remaining > 0) {
            lba += 1
            bufferOffset = 0
            status |= Self.statusDRQ
        } else {
            transfer = .none
        }
    }

    // MARK: Commands

    private var currentLBA: Int {
        if (deviceHead & 0x40) != 0 {
            return Int(deviceHead & 0x0f) << 24 | Int(cylinderHigh) << 16 | Int(cylinderLow) << 8 | Int(sectorNumber)
        }
        let cylinder = Int(cylinderHigh) << 8 | Int(cylinderLow)
        return (cylinder * logicalHeads + Int(deviceHead & 0x0f)) * logicalSectors + Int(sectorNumber) - 1
    }

    /// Leaves the task file at the last sector done, as a drive does.
    private func setAddress(_ lba: Int) {
        if (deviceHead & 0x40) != 0 {
            sectorNumber = UInt8(lba & 0xff)
            cylinderLow = UInt8((lba >> 8) & 0xff)
            cylinderHigh = UInt8((lba >> 16) & 0xff)
            deviceHead = (deviceHead & 0xf0) | UInt8((lba >> 24) & 0x0f)
        } else if (logicalHeads > 0 && logicalSectors > 0) {
            let cylinder = lba / (logicalHeads * logicalSectors)
            let head = (lba / logicalSectors) % logicalHeads
            sectorNumber = UInt8(lba % logicalSectors + 1)
            cylinderLow = UInt8(cylinder & 0xff)
            cylinderHigh = UInt8((cylinder >> 8) & 0xff)
            deviceHead = (deviceHead & 0xf0) | UInt8(head)
        }
        sectorCount = UInt8(truncatingIfNeeded: remaining)
    }

    private func fail(_ code: UInt8) {
        transfer = .none
        error = code
        status = (status & ~(Self.statusDRQ | Self.statusBSY)) | Self.statusERR
        irq = true
    }

    private func done() {
        status = (status & ~(Self.statusDRQ | Self.statusBSY | Self.statusERR)) | Self.statusDRDY | Self.statusDSC
        irq = true
    }

    private func execute(_ command: UInt8) {
        self.command = command
        error = 0
        status &= ~Self.statusERR
        irq = false
        let count = sectorCount == 0 ? 256 : Int(sectorCount)
        onCommand?(self, command, currentLBA, count, (deviceHead & 0x40) != 0)
        switch command {
        case 0x20, 0x21, 0xc4:          // READ SECTORS (with/without retry), READ MULTIPLE
            lba = currentLBA
            remaining = count
            nextReadSector()
        case 0x30, 0x31, 0xc5:          // WRITE SECTORS, WRITE MULTIPLE
            lba = currentLBA
            remaining = count
            guard lba >= 0, lba + count <= (image?.sectorCount ?? 0) else { fail(Self.errorIDNF); return }
            transfer = .write
            bufferOffset = 0
            status = (status & ~Self.statusBSY) | Self.statusDRQ | Self.statusDRDY
        case 0x40, 0x41:                // VERIFY
            let first = currentLBA
            guard first >= 0, first + count <= (image?.sectorCount ?? 0) else { fail(Self.errorIDNF); return }
            remaining = 0
            setAddress(first + count - 1)
            done()
        case 0xec:                      // IDENTIFY DEVICE
            buildIdentify()
            transfer = .identify
            bufferOffset = 0
            status = (status & ~Self.statusBSY) | Self.statusDRQ | Self.statusDRDY
            irq = true
        case 0x91:                      // INITIALIZE DEVICE PARAMETERS
            logicalHeads = Int(deviceHead & 0x0f) + 1
            logicalSectors = Int(sectorCount)
            done()
        case 0x90:                      // EXECUTE DEVICE DIAGNOSTIC: drive 0 passed
            reset()
            error = 0x01
            irq = true
        case 0x10...0x1f, 0x70...0x7f,  // RECALIBRATE, SEEK
             0xe0...0xe3, 0xe5, 0xe7,   // power modes, CHECK POWER MODE, FLUSH CACHE
             0xef, 0xc6:                // SET FEATURES, SET MULTIPLE MODE
            if (command == 0xe5) { sectorCount = 0xff }
            done()
        default:
            fail(Self.errorABRT)
        }
    }

    private func nextReadSector() {
        guard let data = image?.read(lba) else {
            fail(Self.errorIDNF)
            return
        }
        buffer = data
        bufferOffset = 0
        remaining -= 1
        activity.read = true
        setAddress(lba)
        transfer = .read
        status = (status & ~Self.statusBSY) | Self.statusDRQ | Self.statusDRDY | Self.statusDSC
        irq = true
    }

    /// As MAME's ide_build_identify_device (ATA words, strings byte-swapped).
    private func buildIdentify() {
        var words = [UInt16](repeating: 0, count: 256)
        let c = image?.cylinders ?? 0, h = image?.heads ?? 0, s = image?.sectorsPerTrack ?? 0
        let total = image?.sectorCount ?? 0
        func put(_ start: Int, _ text: String, _ count: Int) {
            let bytes = Array((text + String(repeating: " ", count: count * 2)).utf8.prefix(count * 2))
            for i in 0..<count { words[start + i] = UInt16(bytes[2 * i]) << 8 | UInt16(bytes[2 * i + 1]) }
        }
        words[0] = 0x045a
        words[1] = UInt16(truncatingIfNeeded: c)
        words[3] = UInt16(truncatingIfNeeded: h)
        words[6] = UInt16(truncatingIfNeeded: s)
        put(10, "00000000000000000000", 10)
        words[22] = 4
        put(23, "1.0", 4)
        put(27, isCompactFlash ? "TiMac CF Card" : "TiMac IDE Disk", 20)
        words[47] = 0x8010
        words[49] = 0x0f03
        words[51] = 2
        words[52] = 2
        words[53] = 3
        words[54] = UInt16(truncatingIfNeeded: c)
        words[55] = UInt16(truncatingIfNeeded: h)
        words[56] = UInt16(truncatingIfNeeded: s)
        words[57] = UInt16(total & 0xffff)
        words[58] = UInt16((total >> 16) & 0xffff)
        words[60] = UInt16(total & 0xffff)
        words[61] = UInt16((total >> 16) & 0xffff)
        if (isCompactFlash) {
            words[0] = 0x848a
            // Sectors per card, high word first: CFMGR's volume count
            words[7] = UInt16((total >> 16) & 0xffff)
            words[8] = UInt16(total & 0xffff)
        }
        for (i, w) in words.enumerated() {
            buffer[2 * i] = UInt8(w & 0xff)
            buffer[2 * i + 1] = UInt8(w >> 8)
        }
    }

    // MARK: State for the explorer and saved states

    var commandName: String { Self.commandName(command) }

    static func commandName(_ command: UInt8) -> String {
        switch command {
        case 0x10...0x1f: return "RECALIBRATE"
        case 0x20, 0x21: return "READ SECTORS"
        case 0x30, 0x31: return "WRITE SECTORS"
        case 0x40, 0x41: return "VERIFY"
        case 0x70...0x7f: return "SEEK"
        case 0x90: return "DIAGNOSTIC"
        case 0x91: return "INIT PARAMETERS"
        case 0xc4: return "READ MULTIPLE"
        case 0xc5: return "WRITE MULTIPLE"
        case 0xc6: return "SET MULTIPLE"
        case 0xe5: return "CHECK POWER"
        case 0xe7: return "FLUSH CACHE"
        case 0xec: return "IDENTIFY"
        case 0xef: return "SET FEATURES"
        default: return String(format: "CMD >%02X", Int(command))
        }
    }

    struct SavedState: Codable {
        var registers: [UInt8]
        var buffer: [UInt8]
        var bufferOffset: Int
        var remaining: Int
        var lba: Int
        var transfer: Int
        var irq: Bool
        var logicalHeads: Int
        var logicalSectors: Int
    }

    var savedState: SavedState {
        let t: Int
        switch transfer { case .none: t = 0; case .read: t = 1; case .write: t = 2; case .identify: t = 3 }
        return SavedState(registers: [error, feature, sectorCount, sectorNumber, cylinderLow, cylinderHigh,
                                      deviceHead, status, command, deviceControl],
                          buffer: buffer, bufferOffset: bufferOffset, remaining: remaining, lba: lba,
                          transfer: t, irq: irq, logicalHeads: logicalHeads, logicalSectors: logicalSectors)
    }

    func restore(_ s: SavedState) {
        guard s.registers.count == 10, s.buffer.count == 512 else { return }
        error = s.registers[0]; feature = s.registers[1]; sectorCount = s.registers[2]
        sectorNumber = s.registers[3]; cylinderLow = s.registers[4]; cylinderHigh = s.registers[5]
        deviceHead = s.registers[6]; status = s.registers[7]; command = s.registers[8]; deviceControl = s.registers[9]
        buffer = s.buffer
        bufferOffset = s.bufferOffset
        remaining = s.remaining
        lba = s.lba
        transfer = [.none, .read, .write, .identify][max(0, min(3, s.transfer))]
        irq = s.irq
        logicalHeads = s.logicalHeads
        logicalSectors = s.logicalSectors
    }
}
