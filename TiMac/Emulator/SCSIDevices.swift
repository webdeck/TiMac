//
//  SCSIDevices.swift
//  TiMac
//
//  The SCSI bus's targets: a hard disk and a CD-ROM, from MAME's src/devices/bus/nscsi/hd.cpp and
//  cd.cpp (BSD-3-Clause, copyright Olivier Galibert). Commands finish at once (no seek time).
//

import Foundation

/// What a target does after its command block: data in or out, then a status byte.
struct SCSITransfer: Codable {
    enum Direction: String, Codable { case none, dataIn, dataOut }
    var direction = Direction.none
    /// The bytes of this phase, or of its current block
    var buffer: [UInt8] = []
    var position = 0
    /// Blocks still to read or write after the buffer
    var lba = 0
    var blocksLeft = 0
    var isBlocks = false
    var status: UInt8 = 0
}

struct SCSISense: Codable, Equatable {
    var key: UInt8 = 0
    var asc: UInt8 = 0
    var ascq: UInt8 = 0

    static let none = SCSISense()
    static let mediumError = SCSISense(key: 3, asc: 0x11)
    static let writeError = SCSISense(key: 3, asc: 0x0c)
    static let badCommand = SCSISense(key: 5, asc: 0x20)
    static let badLBA = SCSISense(key: 5, asc: 0x21)
    static let badField = SCSISense(key: 5, asc: 0x24)
    static let badLUN = SCSISense(key: 5, asc: 0x25)
    static let wrongTrack = SCSISense(key: 5, asc: 0x64)
    static let writeProtected = SCSISense(key: 7, asc: 0x27)
}

class SCSIDevice {
    static let good: UInt8 = 0x00
    static let checkCondition: UInt8 = 0x02

    let id: Int
    let url: URL
    fileprivate(set) var sense = SCSISense.none
    fileprivate(set) var lastCommand: [UInt8] = []
    /// Set by a transfer, taken by the card for its lights and the Disk Explorer
    var activity = (read: false, write: false)
    /// Command, LBA and block count, for the log
    var onCommand: ((SCSIDevice, [UInt8], (lba: Int, count: Int)?) -> Void)?

    init(id: Int, url: URL) {
        self.id = id
        self.url = url
    }

    var typeName: String { "" }
    var blockSize: Int { 512 }
    var blockCount: Int { 0 }
    fileprivate var typeByte: UInt8 { 0 }
    fileprivate var isRemovable: Bool { false }
    fileprivate var product: String { "" }

    func close() {}
    /// A bus reset, BUS DEVICE RESET or the console's RESET line
    func reset() { sense = .none }

    // Overridden by each kind of device
    fileprivate func readBlock(_ lba: Int) -> Result<[UInt8], SCSIFailure> { .failure(.init(.mediumError)) }
    fileprivate func writeBlock(_ lba: Int, _ data: [UInt8]) -> SCSISense? { .writeProtected }
    fileprivate func modePages(_ page: UInt8) -> [UInt8]? { nil }
    fileprivate func special(_ cdb: [UInt8]) -> SCSITransfer { fail(.badCommand) }
    fileprivate func modeSelect(_ data: [UInt8]) -> SCSISense? { nil }
    fileprivate var isWriteProtected: Bool { false }
    fileprivate func stopUnit() {}

    struct SCSIFailure: Error {
        let sense: SCSISense
        init(_ sense: SCSISense) { self.sense = sense }
    }

    // MARK: Commands

    static func commandLength(_ opcode: UInt8) -> Int {
        switch opcode >> 5 {
        case 1, 2: return 10
        case 5: return 12
        default: return 6
        }
    }

    fileprivate func fail(_ sense: SCSISense) -> SCSITransfer {
        self.sense = sense
        return SCSITransfer(status: Self.checkCondition)
    }

    fileprivate func reply(_ bytes: [UInt8], limit: Int) -> SCSITransfer {
        let data = Array(bytes.prefix(limit))
        return SCSITransfer(direction: data.isEmpty ? .none : .dataIn, buffer: data)
    }

    fileprivate static func be16(_ b: [UInt8], _ i: Int) -> Int { Int(b[i]) << 8 | Int(b[i + 1]) }
    fileprivate static func be24(_ b: [UInt8], _ i: Int) -> Int { Int(b[i]) << 16 | be16(b, i + 1) }
    fileprivate static func be32(_ b: [UInt8], _ i: Int) -> Int { be16(b, i) << 16 | be16(b, i + 2) }
    fileprivate static func put32(_ v: Int) -> [UInt8] { [UInt8(v >> 24 & 0xff), UInt8(v >> 16 & 0xff), UInt8(v >> 8 & 0xff), UInt8(v & 0xff)] }

    func execute(_ cdb: [UInt8], lun: Int) -> SCSITransfer {
        lastCommand = cdb
        let opcode = cdb[0]
        var range: (lba: Int, count: Int)?
        switch opcode {
        case 0x08, 0x0a: range = (Self.be24(cdb, 1) & 0x1fffff, cdb[4] == 0 ? 256 : Int(cdb[4]))
        case 0x28, 0x2a, 0x2e: range = (Self.be32(cdb, 2), Self.be16(cdb, 7))
        case 0xa8, 0xaa: range = (Self.be32(cdb, 2), Self.be32(cdb, 6))
        default: break
        }
        onCommand?(self, cdb, range)

        if opcode == 0x03 {     // REQUEST SENSE: what the last command left
            let s = lun == 0 ? sense : .badLUN
            sense = .none
            var data = [UInt8](repeating: 0, count: 18)
            data[0] = 0x70
            data[2] = s.key
            data[7] = 10
            data[12] = s.asc
            data[13] = s.ascq
            return reply(data, limit: cdb[4] == 0 ? 4 : Int(cdb[4]))
        }
        sense = .none
        if opcode == 0x12 {     // INQUIRY
            guard cdb[1] & 1 == 0, cdb[2] == 0 else { return fail(.badField) }
            func pad(_ s: String, _ n: Int) -> [UInt8] { Array((s + String(repeating: " ", count: n)).utf8.prefix(n)) }
            var data: [UInt8] = [lun == 0 ? typeByte : 0x7f, isRemovable ? 0x80 : 0, 0x02, 0x02, 31, 0, 0, 0]
            data += pad("TIMAC", 8) + pad(product, 16) + pad("1.0", 4)
            return reply(data, limit: Int(cdb[4]))
        }
        guard lun == 0 else { return fail(.badLUN) }

        switch opcode {
        case 0x00, 0x01, 0x16, 0x17, 0x1d, 0x1e, 0x35:
            // TEST UNIT READY, REZERO, RESERVE, RELEASE, SEND DIAGNOSTIC (self test), PREVENT REMOVAL, SYNCHRONIZE
            if opcode == 0x1d, Self.be16(cdb, 3) > 0 { return SCSITransfer(direction: .dataOut, buffer: .init(repeating: 0, count: Self.be16(cdb, 3))) }
            return SCSITransfer()
        case 0x0b, 0x2b:        // SEEK
            let lba = opcode == 0x0b ? Self.be24(cdb, 1) & 0x1fffff : Self.be32(cdb, 2)
            return lba < blockCount ? SCSITransfer() : fail(.badLBA)
        case 0x2f:              // VERIFY
            return Self.be32(cdb, 2) + Self.be16(cdb, 7) <= blockCount ? SCSITransfer() : fail(.badLBA)
        case 0x08, 0x28, 0xa8:
            guard let range, range.lba + range.count <= blockCount else { return fail(.badLBA) }
            guard range.count > 0 else { return SCSITransfer() }
            activity.read = true
            switch readBlock(range.lba) {
            case .success(let data):
                return SCSITransfer(direction: .dataIn, buffer: data, lba: range.lba + 1, blocksLeft: range.count - 1, isBlocks: true)
            case .failure(let failure):
                return fail(failure.sense)
            }
        case 0x0a, 0x2a, 0x2e, 0xaa:
            guard !isWriteProtected else { return fail(.writeProtected) }
            guard let range, range.lba + range.count <= blockCount else { return fail(.badLBA) }
            guard range.count > 0 else { return SCSITransfer() }
            return SCSITransfer(direction: .dataOut, buffer: .init(repeating: 0, count: blockSize), lba: range.lba,
                                blocksLeft: range.count - 1, isBlocks: true)
        case 0x15:              // MODE SELECT
            return cdb[4] == 0 ? SCSITransfer() : SCSITransfer(direction: .dataOut, buffer: .init(repeating: 0, count: Int(cdb[4])))
        case 0x1a:              // MODE SENSE
            guard let pages = modePages(cdb[2] & 0x3f) else { return fail(.badField) }
            var data: [UInt8] = [0, 0, isWriteProtected ? 0x80 : 0, 0]
            if cdb[1] & 0x08 == 0 {
                data[3] = 8
                data += [0] + Self.put32(min(blockCount, 0xffffff)).dropFirst() + [0] + Self.put32(blockSize).dropFirst()
            }
            data += pages
            data[0] = UInt8(clamping: data.count - 1)
            return reply(data, limit: Int(cdb[4]))
        case 0x1b:              // START STOP UNIT
            if cdb[4] & 1 == 0 { stopUnit() }
            return SCSITransfer()
        case 0x25:              // READ CAPACITY
            return reply(Self.put32(blockCount - 1) + Self.put32(blockSize), limit: 8)
        default:
            return special(cdb)
        }
    }

    /// The buffer has been sent: the next block, or false when the phase is over.
    func nextIn(_ t: inout SCSITransfer) -> Bool {
        guard t.isBlocks, t.blocksLeft > 0 else { return false }
        switch readBlock(t.lba) {
        case .success(let data):
            activity.read = true
            t.buffer = data
            t.position = 0
            t.lba += 1
            t.blocksLeft -= 1
            return true
        case .failure(let failure):
            sense = failure.sense
            t.status = Self.checkCondition
            return false
        }
    }

    /// The buffer has been filled: takes it, and returns whether more data is wanted.
    func nextOut(_ t: inout SCSITransfer) -> Bool {
        guard t.isBlocks else {
            var problem: SCSISense?
            switch lastCommand.first {
            case 0x15: problem = modeSelect(t.buffer)
            case 0x04 where t.buffer.count == 4 && Self.be16(t.buffer, 2) > 0:
                // FORMAT UNIT's header gives the length of the defect list that follows it
                t.buffer = .init(repeating: 0, count: Self.be16(t.buffer, 2))
                t.position = 0
                return true
            default: break
            }
            if let problem {
                sense = problem
                t.status = Self.checkCondition
            }
            return false
        }
        activity.write = true
        if let problem = writeBlock(t.lba, t.buffer) {
            sense = problem
            t.status = Self.checkCondition
            return false
        }
        guard t.blocksLeft > 0 else { return false }
        t.lba += 1
        t.blocksLeft -= 1
        t.position = 0
        return true
    }

    static func commandName(_ opcode: UInt8) -> String {
        let names: [UInt8: String] = [
            0x00: "TEST UNIT READY", 0x01: "REZERO UNIT", 0x03: "REQUEST SENSE", 0x04: "FORMAT UNIT", 0x08: "READ(6)",
            0x0a: "WRITE(6)", 0x0b: "SEEK(6)", 0x12: "INQUIRY", 0x15: "MODE SELECT", 0x16: "RESERVE", 0x17: "RELEASE",
            0x1a: "MODE SENSE", 0x1b: "START STOP UNIT", 0x1d: "SEND DIAGNOSTIC", 0x1e: "PREVENT REMOVAL",
            0x25: "READ CAPACITY", 0x28: "READ(10)", 0x2a: "WRITE(10)", 0x2b: "SEEK(10)", 0x2e: "WRITE AND VERIFY",
            0x2f: "VERIFY", 0x35: "SYNCHRONIZE CACHE", 0x42: "READ SUB-CHANNEL", 0x43: "READ TOC", 0x45: "PLAY AUDIO(10)",
            0x47: "PLAY AUDIO MSF", 0x48: "PLAY AUDIO TRACK", 0x4b: "PAUSE RESUME", 0x4e: "STOP PLAY",
            0xa5: "PLAY AUDIO(12)", 0xa8: "READ(12)", 0xaa: "WRITE(12)"]
        return names[opcode] ?? String(format: "command >%02X", opcode)
    }

    // MARK: Saved state

    struct SavedState: Codable {
        var id: Int
        var sense: SCSISense
        var lastCommand: [UInt8]
        var blockSize: Int
        var audio: SCSICDROM.Audio?
    }

    var savedState: SavedState { SavedState(id: id, sense: sense, lastCommand: lastCommand, blockSize: blockSize, audio: nil) }

    func restore(_ state: SavedState) {
        sense = state.sense
        lastCommand = state.lastCommand
    }
}

// MARK: - Hard disk

final class SCSIDisk: SCSIDevice {
    let image: ATAImage

    init(id: Int, url: URL, image: ATAImage) {
        self.image = image
        super.init(id: id, url: url)
    }

    override var typeName: String { "Hard disk" }
    override var blockCount: Int { image.sectorCount }
    override fileprivate var product: String { "SCSI DISK" }
    override fileprivate var isWriteProtected: Bool { !image.isWritable }
    override func close() { image.close() }

    override fileprivate func readBlock(_ lba: Int) -> Result<[UInt8], SCSIFailure> {
        image.read(lba).map { .success($0) } ?? .failure(.init(.mediumError))
    }

    override fileprivate func writeBlock(_ lba: Int, _ data: [UInt8]) -> SCSISense? {
        image.write(lba, data) ? nil : .writeError
    }

    override fileprivate func special(_ cdb: [UInt8]) -> SCSITransfer {
        guard cdb[0] == 0x04 else { return fail(.badCommand) }
        // FORMAT UNIT keeps the data: what formats the volume writes its own sectors next
        guard !isWriteProtected else { return fail(.writeProtected) }
        return cdb[1] & 0x10 == 0 ? SCSITransfer() : SCSITransfer(direction: .dataOut, buffer: .init(repeating: 0, count: 4))
    }

    override fileprivate func modePages(_ page: UInt8) -> [UInt8]? {
        let cylinders = Self.put32(image.cylinders), heads = UInt8(clamping: image.heads)
        var format = [UInt8](repeating: 0, count: 24)       // 3: format parameters
        format[0] = 0x03
        format[1] = 22
        format[3] = 1
        format[11] = UInt8(clamping: image.sectorsPerTrack)
        format[12] = 2
        format[15] = 1
        format[20] = 0x40
        var geometry = [UInt8](repeating: 0, count: 24)     // 4: rigid disk geometry
        geometry[0] = 0x04
        geometry[1] = 22
        geometry.replaceSubrange(2..<5, with: cylinders.dropFirst())
        geometry[5] = heads
        geometry[20] = 0x0e     // 3600 rpm
        geometry[21] = 0x10
        let pages: [UInt8: [UInt8]] = [
            0x01: [0x01, 0x0a, 0, 1, 0, 0, 0, 0, 1, 0, 0, 0],
            0x02: [0x02, 0x0e] + [UInt8](repeating: 0, count: 14),
            0x03: format, 0x04: geometry,
            0x08: [0x08, 0x0a] + [UInt8](repeating: 0, count: 10)]
        if page == 0x3f { return pages.keys.sorted().flatMap { pages[$0]! } }
        return page == 0 ? [] : pages[page]
    }
}

// MARK: - CD-ROM

final class SCSICDROM: SCSIDevice {
    let image: CDImage
    /// 2048 bytes, or a fraction of it by MODE SELECT
    private var logicalBlockSize = CDImage.dataBytes

    /// The audio playing, shared with the audio callback
    struct Audio: Codable, Equatable {
        enum State: String, Codable { case none, playing, paused, completed }
        var state = State.none
        var lba = 0
        var end = 0
        /// Sample within the sector, at 44.1 kHz
        var sample = 0.0
    }
    private var audioState = Audio()
    private let audioLock = NSLock()
    private var frame = [Int16](repeating: 0, count: CDImage.audioFrameBytes / 2)
    private var frameLBA = -1

    var audio: Audio {
        get { audioLock.withLock { audioState } }
        set { audioLock.withLock { audioState = newValue; frameLBA = -1 } }
    }

    init(id: Int, url: URL, image: CDImage) {
        self.image = image
        super.init(id: id, url: url)
    }

    override var typeName: String { "CD-ROM" }
    override var blockSize: Int { logicalBlockSize }
    override var blockCount: Int { image.sectorCount * (CDImage.dataBytes / logicalBlockSize) }
    override fileprivate var typeByte: UInt8 { 5 }
    override fileprivate var isRemovable: Bool { true }
    override fileprivate var product: String { "CD-ROM" }
    override fileprivate var isWriteProtected: Bool { true }
    override fileprivate func stopUnit() { audio = Audio() }

    override func reset() {
        super.reset()
        logicalBlockSize = CDImage.dataBytes
        audio = Audio()
    }

    override fileprivate func readBlock(_ lba: Int) -> Result<[UInt8], SCSIFailure> {
        let perSector = CDImage.dataBytes / logicalBlockSize
        guard let data = image.readData(lba / perSector) else { return .failure(.init(.wrongTrack)) }
        // A data read stops the music
        if audio.state == .playing { audio = Audio() }
        let start = (lba % perSector) * logicalBlockSize
        return .success(Array(data[start..<start + logicalBlockSize]))
    }

    override fileprivate func modeSelect(_ data: [UInt8]) -> SCSISense? {
        guard data.count >= 12, data[3] >= 8 else { return nil }
        let size = Self.be24(data, 9)
        guard size > 0, [512, 1024, 2048].contains(size) else { return size == 0 ? nil : .badField }
        logicalBlockSize = size
        return nil
    }

    override fileprivate func modePages(_ page: UInt8) -> [UInt8]? {
        let pages: [UInt8: [UInt8]] = [
            0x01: [0x01, 0x06, 0, 3, 0, 0, 0, 0],
            0x0d: [0x0d, 0x06, 0, 0, 0, 60, 0, 75],
            // Audio control: full volume, left to left and right to right
            0x0e: [0x0e, 0x0e, 0x04, 0, 0, 0, 0, 75, 1, 0xff, 2, 0xff, 0, 0, 0, 0]]
        if page == 0x3f { return pages.keys.sorted().flatMap { pages[$0]! } }
        return page == 0 ? [] : pages[page]
    }

    private static func msf(_ frames: Int) -> [UInt8] {
        [0, UInt8(clamping: frames / 4500), UInt8(frames / 75 % 60), UInt8(frames % 75)]
    }

    private func control(_ track: CDImage.Track) -> UInt8 { track.isAudio ? 0x10 : 0x14 }

    override fileprivate func special(_ cdb: [UInt8]) -> SCSITransfer {
        switch cdb[0] {
        case 0x42: return readSubChannel(cdb)
        case 0x43: return readTOC(cdb)
        case 0x45: return play(from: Self.be32(cdb, 2), count: Self.be16(cdb, 7))
        case 0xa5: return play(from: Self.be32(cdb, 2), count: Self.be32(cdb, 6))
        case 0x47:              // PLAY AUDIO MSF
            func lba(_ i: Int) -> Int { (Int(cdb[i]) * 60 + Int(cdb[i + 1])) * 75 + Int(cdb[i + 2]) - 150 }
            let start = cdb[3] == 0xff ? audio.lba : lba(3)
            guard start >= 0, lba(6) >= start else { return fail(.badField) }
            return play(from: start, count: lba(6) - start)
        case 0x48:              // PLAY AUDIO TRACK/INDEX (indexes other than 1 aren't told apart)
            guard let first = image.tracks.first(where: { $0.number == Int(cdb[4]) }), cdb[7] >= cdb[4] else { return fail(.badField) }
            let last = image.tracks.last { $0.number <= Int(cdb[7]) } ?? first
            return play(from: first.start, count: image.end(of: last) - first.start)
        case 0x4b:              // PAUSE RESUME
            audioLock.withLock {
                if cdb[8] & 1 == 0, audioState.state == .playing { audioState.state = .paused }
                if cdb[8] & 1 != 0, audioState.state == .paused { audioState.state = .playing }
            }
            return SCSITransfer()
        case 0x4e:              // STOP PLAY/SCAN
            stopUnit()
            return SCSITransfer()
        default:
            return fail(.badCommand)
        }
    }

    private func play(from lba: Int, count: Int) -> SCSITransfer {
        guard count > 0 else { return SCSITransfer() }
        guard lba + count <= image.sectorCount else { return fail(.badLBA) }
        guard image.track(at: lba).isAudio else { return fail(.wrongTrack) }
        audio = Audio(state: .playing, lba: lba, end: lba + count)
        return SCSITransfer()
    }

    private func readSubChannel(_ cdb: [UInt8]) -> SCSITransfer {
        let a = audio
        let states: [Audio.State: UInt8] = [.playing: 0x11, .paused: 0x12, .completed: 0x13, .none: 0x15]
        var data: [UInt8] = [0, states[a.state]!, 0, 0]
        // A completed status is reported once
        if a.state == .completed { audio.state = .none }
        if cdb[2] & 0x40 != 0 {
            guard cdb[3] == 1 else { return fail(.badField) }
            let isMSF = cdb[1] & 2 != 0
            let track = image.track(at: a.lba)
            let relative = max(0, a.lba - track.start)
            data[3] = 12
            data += [1, control(track), UInt8(track.number), 1]
            data += isMSF ? Self.msf(a.lba + 150) : Self.put32(a.lba)
            data += isMSF ? Self.msf(relative) : Self.put32(relative)
        }
        return reply(data, limit: Self.be16(cdb, 7))
    }

    private func readTOC(_ cdb: [UInt8]) -> SCSITransfer {
        let isMSF = cdb[1] & 2 != 0
        // The format is in byte 2, or in SFF-8020's place in byte 9
        let format = cdb[2] & 0x0f != 0 ? cdb[2] & 0x0f : cdb[9] >> 6
        func entry(_ number: UInt8, _ control: UInt8, _ start: Int) -> [UInt8] {
            [0, control, number, 0] + (isMSF ? Self.msf(start + 150) : Self.put32(start))
        }
        let first = image.tracks[0], last = image.tracks[image.tracks.count - 1]
        var body: [UInt8]
        switch format {
        case 0:
            let from = Int(cdb[6])
            guard from <= last.number || from == 0xaa else { return fail(.badField) }
            body = [UInt8(first.number), UInt8(last.number)]
            for track in image.tracks where track.number >= from { body += entry(UInt8(track.number), control(track), track.start) }
            body += entry(0xaa, control(last), image.sectorCount)
        case 1:
            body = [1, 1] + entry(UInt8(first.number), control(first), first.start)
        default:
            return fail(.badField)
        }
        return reply([UInt8(body.count >> 8), UInt8(body.count & 0xff)] + body, limit: Self.be16(cdb, 7))
    }

    /// Adds the playing track to `count` left/right pairs, and moves the position on (audio callback).
    func mixAudio(into stereo: UnsafeMutablePointer<Int16>, count: Int, outputRate: Float, gain: Float) {
        audioLock.withLock {
            guard audioState.state == .playing else { return }
            let step = 44100 / Double(outputRate)
            for i in 0..<count {
                if frameLBA != audioState.lba {
                    image.readAudio(audioState.lba, into: &frame)
                    frameLBA = audioState.lba
                }
                let s = Int(audioState.sample) * 2
                stereo[2 * i] = Int16(clamping: Int(stereo[2 * i]) + Int(Float(frame[s]) * gain))
                stereo[2 * i + 1] = Int16(clamping: Int(stereo[2 * i + 1]) + Int(Float(frame[s + 1]) * gain))
                audioState.sample += step
                if audioState.sample >= Double(CDImage.audioFrameBytes / 4) {
                    audioState.sample -= Double(CDImage.audioFrameBytes / 4)
                    audioState.lba += 1
                    if audioState.lba >= audioState.end {
                        audioState.state = .completed
                        return
                    }
                }
            }
        }
    }

    override var savedState: SavedState {
        var state = super.savedState
        state.audio = audio
        return state
    }

    override func restore(_ state: SavedState) {
        super.restore(state)
        if [512, 1024, 2048].contains(state.blockSize) { logicalBlockSize = state.blockSize }
        // The state may come from another disc
        if let saved = state.audio, saved.lba >= 0, saved.end <= image.sectorCount, (0..<588).contains(saved.sample) { audio = saved }
    }
}

/// Opens an image by its extension: .iso and .cue as a CD, anything else as a hard disk.
func openSCSIDevice(id: Int, url: URL) throws -> SCSIDevice {
    if ["iso", "cue"].contains(url.pathExtension.lowercased()) {
        return SCSICDROM(id: id, url: url, image: try CDImage.open(url: url))
    }
    return SCSIDisk(id: id, url: url, image: try openATAImage(url: url))
}
