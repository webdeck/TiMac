//
//  I8272A.swift
//  TiMac
//
//  Intel's 8272A floppy controller (NEC's uPD765), of the Hexbus drive HX5102. See docs/hx5102.md.
//
//  From MAME devices/machine/upd765.cpp (BSD-3-Clause, Olivier Galibert). READY is tied to ready and TC to 0, as on
//  the HX5102's board, so a read or write always ends with "end of cylinder".
//
//  shortcut: no Read Track, and one Seek at a time; the HX5102 uses neither. Port MAME's for another card.
//

import Foundation


final class I8272A {
    fileprivate enum Phase: String, Codable { case command, execution, result }

    fileprivate enum Operation: String, Codable { case none, readData, writeData, scan, readID, format, recalibrate, seek }

    fileprivate enum Step: String, Codable {
        case idle, start, scanID, scanIDFailed, sectorDone, waitIndex, trackDone, commandDone, stepWait, seekDone
    }

    fileprivate enum LiveState: String, Codable {
        case idle, searchID, idMark, readID, searchData, dataMark, searchDataFailed, readSector, readSectorByte
        case skipGap, skipGapByte, writeSector, writeSectorByte
        case preSectors, preSectorsByte, trackSector, trackSectorByte, postSectors, postSectorsByte
    }

    /// The bit-level position on the track, which runs ahead of the emulated time and rolls back
    fileprivate struct Live: Codable {
        var time: EmuTime = .never
        var state = LiveState.idle
        var next: LiveState?
        var shift: UInt16 = 0, crc: UInt16 = 0xffff, data: UInt8 = 0
        var bits = 0, bytes = 0
        var isDataCell = false, lastBit = false
        var id = [UInt8](repeating: 0, count: 6)
        var pll = FDCPLL()
    }

    fileprivate struct ST0 {
        static let equipmentCheck: UInt8 = 0x10, seekEnd: UInt8 = 0x20, failed: UInt8 = 0x40, invalid: UInt8 = 0x80
        static let readyChanged: UInt8 = 0xc0
    }
    fileprivate struct ST1 {
        static let missingMark: UInt8 = 0x01, notWritable: UInt8 = 0x02, noData: UInt8 = 0x04, overrun: UInt8 = 0x10
        static let dataError: UInt8 = 0x20, endOfCylinder: UInt8 = 0x80
    }
    fileprivate struct ST2 {
        static let missingDataMark: UInt8 = 0x01, badCylinder: UInt8 = 0x02, wrongCylinder: UInt8 = 0x10
        static let dataErrorInData: UInt8 = 0x20, deletedMark: UInt8 = 0x40
        static let scanNotSatisfied: UInt8 = 0x04, scanEqual: UInt8 = 0x08
    }

    /// Bits a second in FM, at the board's 4 MHz; MFM has twice the cells
    private static let rate: Double = 250_000
    private static let recalibrateSteps = 77

    fileprivate struct Registers: Codable {
        var phase = Phase.command
        var operation = Operation.none, step = Step.idle
        var command: [UInt8] = [], result: [UInt8] = []
        var specify: (UInt8, UInt8) { (specify1, specify2) }
        var specify1: UInt8 = 0, specify2: UInt8 = 0
        var isMFM = false
        var st0: UInt8 = 0, st1: UInt8 = 0, st2: UInt8 = 0
        /// Per drive: the cylinder the chip thinks it's at, and the ST0 that Sense Interrupt Status will give
        var cylinders = [UInt8](repeating: 0, count: 4)
        var senseStatus = [UInt8?](repeating: nil, count: 4)
        var seekBusy: UInt8 = 0
        var indexCount = 0, stepsLeft = 0
        var sectorSize = 0
        var fifo: [UInt8] = [], expected = 0, isFIFOWrite = false
        var isDone = false, isDRQ = false, isIRQ = false
        var isInReset = false, sectorsLeft: UInt8 = 0
    }

    var irqCallback: ((Bool) -> Void)?
    var drqCallback: ((Bool) -> Void)?
    /// A sector was read (true) or written
    var transferCallback: ((Bool) -> Void)?
    var commandLogger: ((String, Bool) -> Void)?

    private let scheduler: EmulatedScheduler
    private var timer: EmulatedTimer! = nil
    private var pollTimer: EmulatedTimer! = nil
    private var floppy: FloppyDrive?
    private var r = Registers()
    private var live = Live(), checkpointLive = Live()
    private var irqLine = false

    /// The last ID read, for the activity lights
    var lastID: (cylinder: Int, head: Int, sector: Int) { (Int(live.id[0]), Int(live.id[1]), Int(live.id[2])) }

    init(scheduler: EmulatedScheduler) {
        self.scheduler = scheduler
        timer = scheduler.makeTimer { [unowned self] in self.timerFired() }
        pollTimer = scheduler.makeTimer { [unowned self] in self.pollReady() }
    }

    private var now: EmuTime { scheduler.now }
    private var isNonDMA: Bool { (r.specify2 & 1) != 0 }
    private var unit: Int { Int(r.command.count > 1 ? r.command[1] & 3 : 0) }


    // MARK: Pins

    func setReset(_ isAsserted: Bool) {
        guard isAsserted != r.isInReset else { return }
        if (isAsserted) {
            liveAbort()
            let specify = r.specify, cylinders = r.cylinders
            r = Registers()
            (r.specify1, r.specify2) = specify
            r.cylinders = cylinders
            r.isInReset = true
            timer.reset()
            pollTimer.reset()
            setDRQ(false)
            updateIRQ()
        } else {
            r.isInReset = false
            // The drives' ready lines are polled, and count as having changed after a reset
            pollTimer.adjust(.usec(100))
        }
    }

    func setFloppy(_ drive: FloppyDrive?) {
        guard drive !== floppy else { return }
        if (!live.time.isNever) { liveAbort() }
        floppy?.indexPulseCallback = nil
        floppy = drive
        drive?.indexPulseCallback = { [unowned self] _, state in self.indexChanged(state) }
    }

    private func pollReady() {
        guard r.phase == .command, r.command.isEmpty else {
            pollTimer.adjust(.usec(1024))
            return
        }
        for drive in 0..<4 where r.senseStatus[drive] == nil { r.senseStatus[drive] = ST0.readyChanged | UInt8(drive) }
        r.isIRQ = true
        updateIRQ()
    }

    private func updateIRQ() {
        let state = !r.isInReset && (r.isIRQ || (isNonDMA && r.isDRQ))
        guard state != irqLine else { return }
        irqLine = state
        irqCallback?(state)
    }

    private func setDRQ(_ state: Bool) {
        let changed = state != r.isDRQ
        r.isDRQ = state
        if (isNonDMA) { updateIRQ() }
        if (changed) { drqCallback?(state) }
    }


    // MARK: Registers

    func status() -> UInt8 {
        var value = r.seekBusy
        switch r.phase {
        case .command: value |= r.command.isEmpty ? 0x80 : 0x90
        case .execution:
            value |= 0x10
            if (isNonDMA) {
                value |= 0x20
                if (r.isDRQ) { value |= r.isFIFOWrite ? 0x80 : 0xc0 }
            }
        case .result: value |= 0xd0
        }
        return value
    }

    func readData() -> UInt8 {
        r.isIRQ = false
        updateIRQ()
        switch r.phase {
        case .command: return 0xff
        case .execution: return isNonDMA && r.isDRQ ? popFIFO(byHost: true) : 0xff
        case .result:
            let value = r.result.removeFirst()
            if (r.result.isEmpty) { r.phase = .command }
            if (r.result.count == 1) { r.seekBusy = 0 }
            return value
        }
    }

    func peekData() -> UInt8 { r.phase == .result ? r.result.first ?? 0xff : r.fifo.first ?? 0xff }

    func writeData(_ value: UInt8) {
        guard !r.isInReset else { return }
        r.isIRQ = false
        updateIRQ()
        switch r.phase {
        case .command:
            r.command.append(value)
            guard r.command.count >= Self.length(of: r.command[0]) else { return }
            // The bytes stay for the command to use, and the next one starts afresh
            execute()
        case .execution: if (isNonDMA && r.isDRQ) { pushFIFO(value, byHost: true) }
        case .result: break
        }
    }

    func readDMA() -> UInt8 { popFIFO(byHost: true) }
    func writeDMA(_ value: UInt8) { pushFIFO(value, byHost: true) }

    private static func length(of command: UInt8) -> Int {
        switch command {
        case 0x03, 0x0f: return 3
        case 0x04, 0x07: return 2
        default: break
        }
        switch command & 0x1f {
        case 0x05, 0x09, 0x06, 0x0c, 0x11, 0x19, 0x1d: return 9
        case 0x0a: return 2
        case 0x0d: return 6
        default: return 1
        }
    }


    // MARK: FIFO (one byte ahead, as the 8272A has)

    private func pushFIFO(_ value: UInt8, byHost: Bool) {
        // MAME: a write that fails to find its sector still gets bytes from the host
        guard r.expected > 0 else { return }
        guard r.fifo.count < 16 else {
            if (!byHost) { r.st1 |= ST1.overrun }
            return
        }
        r.fifo.append(value)
        r.expected -= 1
        if (!r.isFIFOWrite) {
            setDRQ(true)
        } else if (r.fifo.count == 16 || r.expected == 0) {
            setDRQ(false)
        }
    }

    private func popFIFO(byHost: Bool) -> UInt8 {
        guard !r.fifo.isEmpty else {
            if (!byHost) { r.st1 |= ST1.overrun }
            return 0
        }
        let value = r.fifo.removeFirst()
        if (!r.isFIFOWrite && r.fifo.isEmpty) { setDRQ(false) }
        if (r.isFIFOWrite && r.expected > 0) { setDRQ(true) }
        return value
    }

    private func expect(_ count: Int, isWrite: Bool) {
        r.expected = count
        r.isFIFOWrite = isWrite
        if (isWrite) { setDRQ(true) }
    }


    // MARK: Commands

    private func execute() {
        let command = r.command
        r.phase = .execution
        r.isDone = false
        r.isMFM = command[0] & 0x40 != 0
        r.fifo = []
        r.expected = 0
        switch command[0] {
        case 0x03:
            (r.specify1, r.specify2) = (command[1], command[2])
            return endWithoutResult()
        case 0x04:
            var st3 = command[1] & 7 | 0x20
            if let floppy {
                if (floppy.wptR()) { st3 |= 0x40 }
                if (!floppy.trk00R()) { st3 |= 0x10 }
                st3 |= 0x08
            }
            return finish([st3])
        case 0x07:
            r.stepsLeft = Self.recalibrateSteps
            return startSeek(.recalibrate)
        case 0x08:
            guard let drive = r.senseStatus.firstIndex(where: { $0 != nil }) else { return finish([ST0.invalid]) }
            let status = r.senseStatus[drive]!
            r.senseStatus[drive] = nil
            return finish([status, r.cylinders[drive]])
        case 0x0f: return startSeek(.seek)
        default: break
        }

        switch command[0] & 0x1f {
        case 0x06, 0x0c: start(.readData)
        case 0x05, 0x09: start(.writeData)
        case 0x11, 0x19, 0x1d: start(.scan)
        case 0x0a: start(.readID)
        case 0x0d: start(.format)
        default:
            commandLogger?("Invalid command >\(command[0].hex())", true)
            finish([ST0.invalid])
        }
    }

    private func start(_ operation: Operation) {
        r.operation = operation
        r.step = .start
        r.st0 = r.command[1] & 7
        r.st1 = isReading || operation == .writeData ? ST1.missingMark : 0
        r.st2 = 0
        if (operation == .readID) { live.id = [0, 0, 0, 0, 0, 0] }
        if (operation == .format) {
            r.sectorSize = Self.sectorSize(r.command[2])
            r.sectorsLeft = r.command[3]
        }
        floppy?.ssW(r.command[1] & 4 != 0 ? 1 : 0)
        if let floppy, (operation == .writeData && floppy.wptR()) || (operation == .format && (floppy.wptR() || floppy.refusesFormat)) {
            r.st0 |= ST0.failed
            r.st1 = ST1.notWritable
            r.step = .commandDone
        }
        proceed()
    }

    private static func sectorSize(_ code: UInt8) -> Int { code > 7 ? 16384 : 128 << Int(code) }

    /// Ends a command. The result's first byte is read next.
    private func finish(_ result: [UInt8]) {
        r.command = []
        r.phase = .result
        r.result = result
    }

    private func endWithoutResult() {
        r.command = []
        r.phase = .command
    }

    /// A data command's seven result bytes, and its interrupt
    private func finishData() {
        let command = r.command, id: [UInt8]
        switch r.operation {
        case .readID: id = Array(live.id[0..<4])
        case .format: id = [0, 0, 0, command[2]]
        default: id = Array(command[2..<6])
        }
        if let commandLogger {
            let names: [Operation: String] = [.readData: "Read Data", .writeData: "Write Data", .scan: "Scan", .readID: "Read ID", .format: "Format Track"]
            // Without TC, "end of cylinder" is how a good read ends
            let isError = r.st0 & ST0.failed != 0 && r.st1 & ~ST1.endOfCylinder != 0
            let place = r.operation == .format ? "" : " C\(id[0]) H\(id[1]) S\(id[2])"
            commandLogger("\(names[r.operation] ?? "")\(r.isMFM ? " MFM" : " FM")\(place): ST0 >\(r.st0.hex()) ST1 >\(r.st1.hex()) ST2 >\(r.st2.hex())", isError)
        }
        r.operation = .none
        r.step = .idle
        finish([r.st0, r.st1, r.st2] + id)
        r.isIRQ = true
        updateIRQ()
    }

    private func proceed() {
        if (!live.time.isNever && live.state != .idle) {
            runLive()
            if (live.state != .idle) { return }
        }
        switch r.operation {
        case .none: break
        case .recalibrate, .seek: continueSeek()
        case .readData, .writeData, .scan, .readID, .format: continueData()
        }
    }

    /// Read Data, or Scan, which compares the sector with the host's bytes
    private var isReading: Bool { r.operation == .readData || r.operation == .scan }

    private var matchesID: Bool { Array(live.id[0..<4]) == Array(r.command[2..<6]) }

    private func continueData() {
        while (true) {
            switch r.step {
            case .start:
                r.indexCount = 0
                if (r.operation == .format) {
                    r.step = .waitIndex
                    return
                }
                r.step = .scanID
                startLive(.searchID)
                return

            case .scanID:
                if (r.operation == .readID) {
                    if (live.crc != 0) {
                        r.st0 |= ST0.failed
                        r.st1 |= ST1.missingMark | ST1.dataError | ST1.noData
                    }
                    r.step = .commandDone
                    continue
                }
                if (isReading) {
                    // MAME: the HX5102 needs "no data" clear when the track has no address marks at all (another density)
                    r.st1 = (r.st1 & ~ST1.missingMark) | ST1.noData
                }
                guard matchesID else {
                    if (isReading && live.id[0] != r.command[2]) {
                        r.st2 |= ST2.wrongCylinder | (live.id[0] == 0xff ? ST2.badCylinder : 0)
                    }
                    startLive(.searchID)
                    return
                }
                if (live.crc != 0) {
                    r.st0 |= ST0.failed
                    r.st1 |= ST1.dataError
                    if (isReading) { r.st1 &= ~ST1.noData } else { r.st1 |= ST1.noData }
                    r.step = .commandDone
                    continue
                }
                r.st1 &= ~(ST1.noData | ST1.missingMark)
                r.st2 &= ~ST2.wrongCylinder
                r.sectorSize = Self.sectorSize(live.id[3])
                r.step = .sectorDone
                expect(r.sectorSize, isWrite: r.operation != .readData)
                startLive(r.operation == .writeData ? .skipGap : .searchData)
                return

            case .scanIDFailed:
                r.st0 |= ST0.failed
                if (r.operation == .readID) { r.st1 |= ST1.noData | ST1.missingMark }
                r.step = .commandDone

            case .sectorDone:
                if (isReading) {
                    if (r.st2 & ST2.missingDataMark != 0 || live.crc != 0) {
                        r.st0 |= ST0.failed
                        if (r.st2 & ST2.missingDataMark == 0) {
                            r.st1 |= ST1.dataError
                            r.st2 |= ST2.dataErrorInData
                        }
                        r.step = .commandDone
                        continue
                    }
                }
                transferCallback?(isReading)
                if (isReading && r.st2 & ST2.deletedMark != 0 && r.command[0] & 0x20 == 0) {
                    r.step = .commandDone
                    continue
                }
                r.step = nextSector() ? .start : .commandDone

            case .commandDone, .trackDone:
                finishData()
                return

            case .waitIndex, .idle, .stepWait, .seekDone:
                return
            }
        }
    }

    /// Moves to the sector after this one, on the other side after the last with multitrack. False at the end.
    private func nextSector() -> Bool {
        guard r.command[4] == r.command[6] else {
            r.command[4] += 1
            return true
        }
        if (r.command[0] & 0x80 != 0) {
            r.command[3] ^= 1
            r.command[4] = 1
            floppy?.ssW(Int(r.command[3] & 1))
            if (r.command[3] & 1 != 0) { return true }
        }
        r.st0 |= ST0.failed
        r.st1 |= ST1.endOfCylinder
        return false
    }

    private func startSeek(_ operation: Operation) {
        r.operation = operation
        r.st0 = r.command[1] & 7
        r.seekBusy |= 1 << unit
        r.phase = .command
        r.step = .stepWait
        // The command's bytes are needed until it's done, while the chip takes the next command
        seekUnit = unit
        seekTarget = r.command.count > 2 ? r.command[2] : 0
        r.command = []
        continueSeek()
    }
    private var seekUnit = 0, seekTarget: UInt8 = 0

    private func continueSeek() {
        if (r.step == .seekDone) {
            r.senseStatus[seekUnit] = r.st0 | ST0.seekEnd
            r.operation = .none
            r.step = .idle
            r.isIRQ = true
            updateIRQ()
            return
        }
        let isAtTarget: Bool
        if (r.operation == .recalibrate) {
            isAtTarget = floppy.map { !$0.trk00R() } ?? false
            if (isAtTarget) { r.cylinders[seekUnit] = 0 }
            if (!isAtTarget && r.stepsLeft == 0) {
                r.st0 |= ST0.failed | ST0.equipmentCheck
                r.step = .seekDone
                return continueSeek()
            }
        } else {
            isAtTarget = r.cylinders[seekUnit] == seekTarget
        }
        guard !isAtTarget else {
            r.step = .seekDone
            timer.adjust(.usec(20))
            return
        }
        let isOutward = r.operation == .recalibrate || r.cylinders[seekUnit] > seekTarget
        floppy?.dirW(isOutward ? 1 : 0)
        floppy?.stpW(0)
        floppy?.stpW(1)
        if (r.operation == .recalibrate) { r.stepsLeft -= 1 } else { r.cylinders[seekUnit] = r.cylinders[seekUnit] &+ (isOutward ? 0xff : 1) }
        timer.adjust(.msec(2 * Double(16 - (r.specify1 >> 4))))
    }

    private func timerFired() {
        liveSync()
        proceed()
    }

    private func indexChanged(_ state: Int) {
        if (!live.time.isNever) { liveSync() }
        // A head step waits for its timer, not the index
        guard r.operation != .seek, r.operation != .recalibrate else { return }
        if (state != 0) {
            switch r.step {
            case .waitIndex where r.operation == .format:
                r.step = .trackDone
                startLive(.preSectors)
                return
            case .scanID:
                r.indexCount += 1
                if (r.indexCount == 2) {
                    r.step = .scanIDFailed
                    liveAbort()
                }
            case .trackDone: liveAbort()
            default: break
            }
        }
        proceed()
    }


    // MARK: Bits

    private func startLive(_ state: LiveState) {
        let id = live.id
        live = Live(time: now, state: state)
        live.id = id
        live.pll.reset(now)
        live.pll.setClock(1e9 / (Self.rate * (r.isMFM ? 2 : 1)))
        checkpointLive = live
        runLive()
    }

    private func checkpoint() {
        live.pll.commit(floppy, live.time)
        checkpointLive = live
    }

    private func liveDelay(_ state: LiveState) {
        live.next = state
        timer.adjust(live.time - now)
    }

    /// Brings the bit position to the emulated time.
    private func liveSync() {
        guard !live.time.isNever else { return }
        if (live.time > now) {
            live = checkpointLive
            runLive(until: now)
            live.pll.commit(floppy, live.time)
        } else {
            live.pll.commit(floppy, live.time)
            if let next = live.next { live.state = next }
            live.next = nil
            if (live.state == .idle) {
                live.pll.stopWriting(floppy, live.time)
                live.time = .never
            }
        }
        live.next = nil
        checkpointLive = live
    }

    private func liveAbort() {
        if (!live.time.isNever && live.time > now) {
            live = checkpointLive
            runLive(until: now)
        }
        if (!live.time.isNever) { live.pll.stopWriting(floppy, live.time) }
        live.time = .never
        live.state = .idle
        live.next = nil
    }

    private func shiftCRC(_ bit: Bool) {
        let isSet = (live.crc & 0x8000 != 0) != bit
        live.crc = (live.crc << 1) ^ (isSet ? 0x1021 : 0)
    }

    /// False at the time limit
    private func readBit(_ limit: EmuTime) -> Bool {
        var time = live.time
        let bit = live.pll.getNextBit(&time, floppy, limit)
        live.time = time
        guard bit >= 0 else { return false }
        live.shift = live.shift << 1 | UInt16(bit)
        live.bits += 1
        if (live.isDataCell) {
            live.data = live.data << 1 | UInt8(bit)
            shiftCRC(bit != 0)
        }
        live.isDataCell.toggle()
        return true
    }

    private func writeBit(_ limit: EmuTime) -> Bool {
        let bit = live.shift & 0x8000 != 0
        var time = live.time
        let isAtLimit = live.pll.writeNextBit(bit, &time, floppy, limit)
        live.time = time
        if (isAtLimit) { return false }
        if (live.bits & 1 != 0) { shiftCRC(bit) }
        live.shift <<= 1
        live.bits -= 1
        return true
    }

    private func load(raw: UInt16) {
        live.shift = raw
        live.lastBit = raw & 1 != 0
    }

    private func load(_ byte: UInt8) {
        var raw: UInt16 = 0
        for i in 0..<8 {
            let bit = byte & (0x80 >> UInt8(i)) != 0
            if (!r.isMFM || !(bit || live.lastBit)) { raw |= 0x8000 >> UInt16(2 * i) }
            if (bit) { raw |= 0x4000 >> UInt16(2 * i) }
            live.lastBit = bit
        }
        live.shift = raw
    }

    private func found(crc: UInt16, _ state: LiveState) {
        live.crc = crc
        live.isDataCell = false
        live.bits = 0
        live.state = state
    }

    /// Writes the 16 cells just loaded, then goes on with `state`
    private func writeLoaded(_ state: LiveState) {
        live.state = state
        live.bits = 16
        checkpoint()
    }

    private func runLive(until end: EmuTime = .never) {
        guard live.state != .idle, live.next == nil else { return }
        var limit = end
        if (limit.isNever) {
            limit = floppy?.timeNextIndex() ?? .never
            if (limit.isNever) {
                // No disk, or it isn't turning
                limit = now + .msec(1)
                timer.adjust(.msec(1))
            }
        }

        while (true) {
            switch live.state {
            case .searchID:
                guard readBit(limit) else { return }
                if (r.isMFM && live.shift == 0x4489) { found(crc: 0x443b, .idMark) }
                if (!r.isMFM && live.shift == 0xf57e) { found(crc: 0xef21, .readID) }

            case .idMark:
                guard readBit(limit) else { return }
                if (live.bits & 15 != 0) { continue }
                if (live.bits >> 4 < 3) {
                    if (live.shift != 0x4489) { live.state = .searchID }
                } else if (live.data != 0xfe) {
                    live.state = .searchID
                } else {
                    live.bits = 0
                    live.state = .readID
                }

            case .readID:
                guard readBit(limit) else { return }
                if (live.bits & 15 != 0) { continue }
                let slot = live.bits >> 4 - 1
                live.id[slot] = live.data
                if (slot == 5) { return liveDelay(.idle) }

            case .searchData:
                guard readBit(limit) else { return }
                if (live.bits > (r.isMFM ? 62 : 23) * 16) { return liveDelay(.searchDataFailed) }
                if (r.isMFM) {
                    if (live.bits >= 28 * 16 && live.shift == 0x4489) { found(crc: 0x443b, .dataMark) }
                } else if (live.bits >= 11 * 16 && (live.shift == 0xf56a || live.shift == 0xf56f)) {
                    let isDeleted = live.shift == 0xf56a
                    if (isDeleted != (r.command[0] & 0x08 != 0)) { r.st2 |= ST2.deletedMark }
                    found(crc: isDeleted ? 0x8fe7 : 0xbf84, .readSector)
                }

            case .dataMark:
                guard readBit(limit) else { return }
                if (live.bits & 15 != 0) { continue }
                if (live.bits >> 4 < 3) {
                    if (live.shift != 0x4489) { return liveDelay(.searchDataFailed) }
                    continue
                }
                guard live.data == 0xfb || live.data == 0xf8 else { return liveDelay(.searchDataFailed) }
                if ((live.data == 0xf8) != (r.command[0] & 0x08 != 0)) { r.st2 |= ST2.deletedMark }
                live.bits = 0
                live.state = .readSector

            case .searchDataFailed:
                r.st1 |= ST1.missingMark
                r.st2 |= ST2.missingDataMark
                live.state = .idle
                return

            case .readSector:
                guard readBit(limit) else { return }
                if (live.bits & 15 != 0) { continue }
                let slot = live.bits >> 4 - 1
                if (slot < r.sectorSize) { return liveDelay(.readSectorByte) }
                if (slot == r.sectorSize + 1) { return liveDelay(.idle) }

            case .readSectorByte:
                if (r.operation == .scan) { compareScanned() } else { pushFIFO(live.data, byHost: false) }
                live.state = .readSector
                checkpoint()

            case .skipGap:
                live.bits = 0
                live.bytes = 0
                live.state = .skipGapByte
                checkpoint()

            case .skipGapByte:
                guard readBit(limit) else { return }
                guard live.bits == (r.isMFM ? 22 : 11) * 16 else { continue }
                live.bits = 0
                live.bytes = 0
                return liveDelay(.writeSector)

            case .writeSector:
                guard loadSectorByte() else {
                    live.pll.stopWriting(floppy, live.time)
                    live.state = .idle
                    return
                }
                writeLoaded(.writeSectorByte)

            case .preSectors:
                guard loadTrackStart() else {
                    live.state = .trackSector
                    live.bytes = 0
                    continue
                }
                writeLoaded(.preSectorsByte)

            case .trackSector:
                guard loadTrackSector() else {
                    live.bytes = 0
                    live.state = r.sectorsLeft > 0 ? .trackSector : .postSectors
                    continue
                }
                writeLoaded(.trackSectorByte)

            case .postSectors:
                load(r.isMFM ? 0x4e : 0xff)
                writeLoaded(.postSectorsByte)

            case .writeSectorByte, .preSectorsByte, .trackSectorByte, .postSectorsByte:
                guard writeBit(limit) else { return }
                guard live.bits == 0 else { continue }
                live.bytes += 1
                switch live.state {
                case .writeSectorByte: return liveDelay(.writeSector)
                case .preSectorsByte: return liveDelay(.preSectors)
                case .trackSectorByte: return liveDelay(.trackSector)
                default: return liveDelay(.postSectors)
                }

            case .idle: return
            }
        }
    }

    /// Scan Equal, Low or Equal, or High or Equal: a byte from the host against the disk's
    private func compareScanned() {
        let host = popFIFO(byHost: false), disk = live.data
        if (live.bits >> 4 == 1) { r.st2 = (r.st2 & ~ST2.scanNotSatisfied) | ST2.scanEqual }
        guard host != disk else { return }
        let kind = r.command[0] & 0x1f
        let isSatisfied = (host < disk && kind == 0x19) || (host > disk && kind == 0x1d)
        r.st2 = (r.st2 & ~(ST2.scanEqual | ST2.scanNotSatisfied)) | (isSatisfied ? 0 : ST2.scanNotSatisfied)
    }

    /// The next byte of a sector being written, from its sync to the gap after it. False after the last.
    private func loadSectorByte() -> Bool {
        let n = live.bytes, isDeleted = r.command[0] & 0x08 != 0, gap = Int(r.command[7])
        let start = r.isMFM ? 16 : 7
        switch n {
        case ..<(r.isMFM ? 12 : 6): load(0)
        case ..<(start - 1): load(raw: 0x4489)
        case start - 1:
            if (r.isMFM) {
                live.crc = 0xcdb4
                load(isDeleted ? 0xf8 : 0xfb)
            } else {
                live.crc = 0xffff
                load(raw: isDeleted ? 0xf56a : 0xf56f)
            }
        case ..<(start + r.sectorSize): load(popFIFO(byHost: false))
        case ..<(start + r.sectorSize + 2): load(UInt8(live.crc >> 8))
        case ..<(start + r.sectorSize + 2 + gap): load(r.isMFM ? 0x4e : 0xff)
        default: return false
        }
        return true
    }

    /// The gap, index mark and gap before a track's first sector
    private func loadTrackStart() -> Bool {
        let n = live.bytes
        if (n == 0 && r.sectorsLeft > 0) { expect(4, isWrite: true) }
        if (r.isMFM) {
            switch n {
            case ..<80: load(0x4e)
            case ..<92: load(0)
            case ..<95: load(raw: 0x5224)
            case 95: load(0xfc)
            case ..<146: load(0x4e)
            default: return false
            }
        } else {
            switch n {
            case ..<40: load(0xff)
            case ..<46: load(0)
            case 46: load(raw: 0xf77a)
            case ..<73: load(0xff)
            default: return false
            }
        }
        return true
    }

    /// The next byte of a sector being formatted. The host gives each one's ID, a sector ahead.
    private func loadTrackSector() -> Bool {
        let n = live.bytes, size = r.sectorSize, gap = Int(r.command[4])
        if (n == 0) {
            r.sectorsLeft &-= 1
            if (r.sectorsLeft > 0) { expect(4, isWrite: true) }
        }
        if (r.isMFM) {
            switch n {
            case ..<12, 44..<56: load(0)
            case ..<15, 56..<59: load(raw: 0x4489)
            case 15, 59:
                live.crc = 0xcdb4
                load(n == 15 ? 0xfe : 0xfb)
            case ..<20: load(popFIFO(byHost: false))
            case ..<22, (60 + size)..<(62 + size): load(UInt8(live.crc >> 8))
            case ..<44: load(0x4e)
            case ..<(60 + size): load(r.command[5])
            case ..<(62 + size + gap): load(0x4e)
            default: return false
            }
        } else {
            switch n {
            case ..<6, 24..<30: load(0)
            case 6, 30:
                live.crc = 0xffff
                load(raw: n == 6 ? 0xf57e : 0xf56f)
            case ..<11: load(popFIFO(byHost: false))
            case ..<13, (31 + size)..<(33 + size): load(UInt8(live.crc >> 8))
            case ..<24: load(0xff)
            case ..<(31 + size): load(r.command[5])
            case ..<(33 + size + gap): load(0xff)
            default: return false
            }
        }
        return true
    }


    // MARK: Saved state

    struct SavedState: Codable {
        fileprivate var registers: Registers, live: Live, checkpoint: Live
        fileprivate var irqLine: Bool, seekUnit: Int, seekTarget: UInt8
        fileprivate var timer: EmulatedTimerState, pollTimer: EmulatedTimerState
    }

    var savedState: SavedState {
        SavedState(registers: r, live: live, checkpoint: checkpointLive, irqLine: irqLine, seekUnit: seekUnit, seekTarget: seekTarget,
                   timer: timer.savedState, pollTimer: pollTimer.savedState)
    }

    /// After `setFloppy`
    func restore(_ state: SavedState) {
        (r, live, checkpointLive) = (state.registers, state.live, state.checkpoint)
        (irqLine, seekUnit, seekTarget) = (state.irqLine, state.seekUnit & 3, state.seekTarget)
        timer.restore(state.timer)
        pollTimer.restore(state.pollTimer)
    }
}
