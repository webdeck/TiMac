//
//  HDC9234.swift
//  TiMac
//
//  The SMC HDC9234 Universal Disk Controller of the Myarc HFDC, with its floppy PLL.
//  Ported from MAME's devices/machine/hdc92x4.cpp (BSD-3-Clause, Michael Zapf) and
//  devices/machine/fdc_pll.cpp (BSD-3-Clause, Olivier Galibert). MAME's structure, state names,
//  and live (bit-level) processing are kept so the two can be compared.
//

import Foundation


/// The lines and buses the controller drives on its board.
protocol HDC9234Host: AnyObject {
    func hdcInterrupt(_ asserted: Bool)
    func hdcDMARequest(_ asserted: Bool)
    func hdcDMAInProgress(_ asserted: Bool)
    func hdcAuxBusOut(_ offset: Int, _ data: UInt8)
    func hdcDMARead() -> UInt8
    func hdcDMAWrite(_ data: UInt8)
}


/// MAME's fdc_pll_t: the analog PLL of a floppy data separator.
struct FDCPLL: Codable {
    var ctime: EmuTime = 0
    var period: EmuTime = 0
    var minPeriod: EmuTime = 0
    var maxPeriod: EmuTime = 0
    var periodAdjustBase: EmuTime = 0
    var phaseAdjust: EmuTime = 0
    var writeStartTime: EmuTime = .never
    var writeBuffer = [EmuTime](repeating: 0, count: 32)
    var writePosition = 0
    var freqHist = 0

    mutating func setClock(_ period: EmuTime) {
        self.period = period
        periodAdjustBase = period * 0.05
        minPeriod = period * 0.75
        maxPeriod = period * 1.25
    }

    mutating func reset(_ when: EmuTime) {
        readReset(when)
        writePosition = 0
        writeStartTime = .never
    }

    mutating func readReset(_ when: EmuTime) {
        ctime = when
        phaseAdjust = 0
        freqHist = 0
    }

    mutating func startWriting(_ tm: EmuTime) {
        writeStartTime = tm
        writePosition = 0
    }

    mutating func stopWriting(_ floppy: FloppyDrive?, _ tm: EmuTime) {
        commit(floppy, tm)
        writeStartTime = .never
    }

    mutating func commit(_ floppy: FloppyDrive?, _ tm: EmuTime) {
        if (writeStartTime.isNever || tm == writeStartTime) {
            return
        }
        floppy?.writeFlux(start: writeStartTime, end: tm, transitions: writeBuffer[0..<writePosition])
        writeStartTime = tm
        writePosition = 0
    }

    mutating func getNextBit(_ tm: inout EmuTime, _ floppy: FloppyDrive?, _ limit: EmuTime) -> Int {
        let edge = floppy?.getNextTransition(ctime) ?? .never
        return feedReadData(&tm, edge, limit)
    }

    mutating func feedReadData(_ tm: inout EmuTime, _ edge: EmuTime, _ limit: EmuTime) -> Int {
        let next = ctime + period + phaseAdjust
        if (next > limit) {
            return -1
        }
        ctime = next
        tm = next

        if (edge.isNever || edge > next) {
            // No transition in the window means 0 and pll in free run mode
            phaseAdjust = 0
            return 0
        }

        // Transition in the window means 1, and the pll is adjusted
        let delta = edge - (next - period / 2)
        phaseAdjust = delta * 65 / 100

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
                let aper = periodAdjustBase * delta / period
                period += aper
                if (period < minPeriod) {
                    period = minPeriod
                } else if (period > maxPeriod) {
                    period = maxPeriod
                }
            }
        }
        return 1
    }

    mutating func writeNextBit(_ bit: Bool, _ tm: inout EmuTime, _ floppy: FloppyDrive?, _ limit: EmuTime) -> Bool {
        if (writeStartTime.isNever) {
            writeStartTime = ctime
            writePosition = 0
        }

        let etime = ctime + period
        if (etime > limit) {
            return true
        }

        if (bit && writePosition < writeBuffer.count) {
            writeBuffer[writePosition] = ctime + period / 2
            writePosition += 1
        }

        tm = etime
        ctime = etime
        return false
    }
}


final class HDC9234 {
    // Latches outside of the controller
    static let inputStatus = 0x00
    static let outputDMAAddr = 0x01
    static let output1 = 0x02
    static let output2 = 0x03

    // Disk-Status register bits
    static let dsECCErr: UInt8 = 0x80      // ECC error
    static let dsIndex: UInt8 = 0x40       // index hole
    static let dsSkcom: UInt8 = 0x20       // seek complete
    static let dsTrk00: UInt8 = 0x10       // track 0
    static let dsUdef: UInt8 = 0x08        // user-defined
    static let dsWrprot: UInt8 = 0x04      // write-protected
    static let dsReady: UInt8 = 0x02       // drive ready bit
    static let dsWrfault: UInt8 = 0x01     // write fault

    // Register numbers
    private static let DMA7_0 = 0, DMA15_8 = 1, DMA23_16 = 2
    private static let DESIRED_SECTOR = 3, CURRENT_SECTOR = 3
    private static let DESIRED_HEAD = 4, CURRENT_HEAD = 4
    private static let DESIRED_CYLINDER = 5, CURRENT_CYLINDER = 5
    private static let SECTOR_COUNT = 6, CURRENT_IDENT = 6
    private static let RETRY_COUNT = 7, TEMP_STORAGE2 = 7
    private static let MODE = 8, CHIP_STATUS = 8
    private static let INT_COMM_TERM = 9, DRIVE_STATUS = 9
    private static let DATA_DELAY = 10, DATA = 10
    private static let COMMAND = 11, INT_STATUS = 11
    private static let CURRENT_SIZE = 12
    private static let CURRENT_CRC1 = 13
    private static let CURRENT_CRC2 = 14

    // Interrupt status register bits
    private static let ST_INTPEND: UInt8 = 0x80
    private static let ST_DMAREQ: UInt8 = 0x40
    private static let ST_DONE: UInt8 = 0x20
    private static let ST_TERMCOD: UInt8 = 0x18
    private static let TC_SUCCESS: UInt8 = 0x00
    private static let TC_RDIDERR: UInt8 = 0x08
    private static let TC_VRFYERR: UInt8 = 0x10
    private static let TC_DATAERR: UInt8 = 0x18
    private static let ST_RDYCHNG: UInt8 = 0x04
    private static let ST_OVRUN: UInt8 = 0x02
    private static let ST_BADSECT: UInt8 = 0x01

    // Interrupt/Command/Termination register bits
    private static let TC_CRCPRE: UInt8 = 0x80
    private static let TC_INTDONE: UInt8 = 0x20
    private static let TC_INTRDCH: UInt8 = 0x02

    // Chip status register bits
    private static let CS_RETREQ: UInt8 = 0x80
    private static let CS_CRCERR: UInt8 = 0x20
    private static let CS_DELDATA: UInt8 = 0x10
    private static let CS_SYNCERR: UInt8 = 0x08
    private static let CS_COMPERR: UInt8 = 0x04

    // Output bits
    private static let OUT1_DRVSEL3: UInt8 = 0x80
    private static let OUT2_DRVSEL3I: UInt8 = 0x80
    private static let OUT2_REDWRT: UInt8 = 0x40
    private static let OUT2_STEPDIR: UInt8 = 0x20
    private static let OUT2_STEPPULSE: UInt8 = 0x10

    private static let NODRIVE = -1

    // Drive types
    private static let TYPE_AT = 0x00
    private static let TYPE_HD = 0x01
    private static let TYPE_FLOPPY8 = 0x02
    private static let TYPE_FLOPPY5 = 0x03
    private static let TYPE_ST = 0x04

    // Mode register bits
    private static let MO_DENSITY: UInt8 = 0x10
    private static let MO_STEPRATE: UInt8 = 0x07

    // Head load timer increments in usec
    private static let headLoadTimerIncrement = [200, 200, 2000, 4000]

    // Step pulse widths in usec
    private static let pulseHD = 11
    private static let pulseFlop8 = 112
    private static let pulseFlop5 = 224

    // Times for the chip to commit a register or command, in nsec
    private static let REGISTER_COMMIT: EmuTime = 1000
    private static let COMMAND_COMMIT: EmuTime = 1000

    // States
    private static let UNDEF = 0x00
    private static let IDLE = 0x01
    private static let DONE = 0x02
    private static let COMMAND_INIT = 0x03
    private static let REGISTER_ACCESS = 0x04
    private static let STEP_ON = 0x05
    private static let STEP_OFF = 0x06
    private static let RESTORE_CHECK = 0x07
    private static let WAIT_SEEK_COMPLETE = 0x08
    private static let SEEK_COMPLETE = 0x09
    private static let HEAD_DELAY = 0x0a
    private static let WAITINDEX0 = 0x0b
    private static let WAITINDEX1 = 0x0c
    private static let TRACKSTART = 0x0d
    private static let TRACKDONE = 0x0e
    private static let POLL1 = 0x0f
    private static let POLL2 = 0x10
    private static let POLL3 = 0x11

    private static let READ_ID = 0x40
    private static let READ_ID1 = 0x41
    private static let READ_ID_STEPON = 0x42
    private static let READ_ID_STEPOFF = 0x43
    private static let READ_ID_SEEK_COMPLETE = 0x44

    private static let VERIFY = 0x50
    private static let VERIFY1 = 0x51
    private static let VERIFY2 = 0x52
    private static let VERIFY3 = 0x53

    private static let DATA_TRANSFER = 0x60
    private static let DATA_TRANSFER_READ = 0x61
    private static let DATA_TRANSFER_WRITE = 0x62

    // Live states
    private static let LIVE_STATES = 0x80
    private static let SEARCH_IDAM = 0x81
    private static let SEARCH_IDAM_FAILED = 0x82
    private static let VERIFY_FAILED = 0x83
    private static let READ_TWO_MORE_A1_IDAM = 0x84
    private static let READ_IDENT = 0x85
    private static let READ_ID_FIELDS_INTO_REGS = 0x86
    private static let SEARCH_DAM = 0x87
    private static let READ_TWO_MORE_A1_DAM = 0x88
    private static let READ_DATADEL_FLAG = 0x89
    private static let SEARCH_DAM_FAILED = 0x8a
    private static let READ_SECTOR_DATA = 0x8b
    private static let READ_SECTOR_DATA_CONT = 0x8c
    private static let WRITE_DAM_AND_SECTOR = 0x8d
    private static let WRITE_SEC_SKIP_GAP2 = 0x8e
    private static let WRITE_SEC_SKIP_GAP2_LOOP = 0x8f
    private static let WRITE_SEC_BYTE = 0x90
    private static let WRITE_SEC_NEXT_BYTE = 0x91
    private static let WRITE_TRACK_BYTE = 0x92
    private static let WRITE_TRACK_NEXT_BYTE = 0x93
    private static let READ_TRACK_BYTE = 0x94
    private static let READ_TRACK_NEXT_BYTE = 0x95
    private static let FORMAT_TRACK = 0x96
    private static let WRITE_GAP0 = 0x97
    private static let WRITE_GAP1 = 0x98
    private static let WRITE_GAP2 = 0x99
    private static let WRITE_GAP3 = 0x9a
    private static let WRITE_GAP4 = 0x9b
    private static let WRITE_IXAM_SYNC = 0x9c
    private static let WRITE_IXAM = 0x9d
    private static let WRITE_FC = 0x9e
    private static let WRITE_IDAM_SYNC = 0x9f
    private static let WRITE_IDAM = 0xa0
    private static let WRITE_HEADER = 0xa1
    private static let WRITE_IDENT = 0xa2
    private static let WRITE_DAM_SYNC = 0xa3
    private static let WRITE_A1 = 0xa4
    private static let WRITE_DATAMARK = 0xa5
    private static let WRITE_SECDATA = 0xa6
    private static let WRITE_DATA_CRC = 0xa7
    private static let WRITE_DONE = 0xa8
    private static let WRITE_HEADER_CRC = 0xa9
    private static let READ_TRACK = 0xaa
    private static let READ_TRACK_ID = 0xab
    private static let READ_TRACK_ID_DONE = 0xac
    private static let NO_DMA_ACK = 0xad

    // Lines
    private static let INDEX_LINE = 1
    private static let READY_LINE = 2
    private static let SEEKCOMP_LINE = 3

    // Continuation codes
    private static let CONTINUE = 0
    private static let WAIT = 1
    private static let NEXT = 2
    private static let ERROR = 3
    private static let SUCCESS = 4

    fileprivate struct LiveInfo: Codable {
        var time: EmuTime = .never
        var shiftReg: UInt16 = 0
        var shiftRegSave: UInt16 = 0
        var crc: UInt16 = 0
        var bitCounter = 0
        var bitCountTotal = 0     // used for timeout handling
        var byteCounter = 0
        var dataSeparatorPhase = false
        var lastDataBit = false
        var clockReg: UInt8 = 0
        var dataReg: UInt8 = 0
        var state = 0
        var nextState = -1
        var repeatCount = 0       // for formatting
        var returnState = 0       // for formatting
    }

    fileprivate enum Command: Int, Codable {
        case resetController, driveDeselect, restoreDrive, stepDrive, tapeBackup, pollDrives, driveSelect
        case setRegisterPointer, seekReadID, readSectors, readTrack, formatTrack, writeSectors
    }

    private static let commandTable: [(baseval: UInt8, mask: UInt8, command: Command)] = [
        (0x00, 0xff, .resetController),
        (0x01, 0xff, .driveDeselect),
        (0x02, 0xfe, .restoreDrive),
        (0x04, 0xfc, .stepDrive),
        (0x08, 0xf8, .tapeBackup),
        (0x10, 0xf0, .pollDrives),
        (0x20, 0xe0, .driveSelect),
        (0x40, 0xf0, .setRegisterPointer),
        (0x50, 0xf8, .seekReadID),
        (0x58, 0xfe, .readSectors),
        (0x5a, 0xfe, .readTrack),
        (0x5c, 0xfc, .readSectors),
        (0x60, 0xe0, .formatTrack),
        (0x80, 0x80, .writeSectors),
    ]

    private unowned let host: HDC9234Host
    private let scheduler: EmulatedScheduler
    private let isHDC9234 = true

    private var registerPointer = 0
    private var registerW = [UInt8](repeating: 0, count: 12)
    private var registerR = [UInt8](repeating: 0, count: 15)

    /// Told each command as it starts and its result as it ends (text, is an error), for the Disk Explorer's log
    var commandLogger: ((String, Bool) -> Void)? = nil

    private(set) var floppy: FloppyDrive? = nil
    private(set) var harddisk: MFMHardDisk? = nil

    private var output1: UInt8 = 0, output1Old: UInt8 = 0
    private var output2: UInt8 = 0, output2Old: UInt8 = 0
    private var regvalue: UInt8 = 0

    private var selectedDriveType = 0
    private var selectedDriveNumber = -1
    private var initialized = false

    private var timer: EmulatedTimer! = nil
    private var cmdTimer: EmulatedTimer! = nil

    private var lineLevelAsserted = false
    private var eventLine = 0
    private var stateAfterLine = 0
    private var timedWait = false

    private var liveState = LiveInfo()
    private var checkpointState = LiveInfo()
    private var lastLiveState = 0

    private var pll = FDCPLL()
    private var checkpointPLL = FDCPLL()
    private var clockDivider: UInt8 = 0
    private var hdEncoding: MFMHDEncoding = .mfmByte

    private var substate = 0
    private var executing = false
    private var command: Command? = nil

    private var trackDelta = 0
    private var retrySave: UInt8 = 0
    private var precompensation = 0
    private var multiSector = false
    private var waitForIndex = false
    private var stopAfterIndex = false
    private var transferEnabled = false
    private var write = false
    private var deleted = false
    private var reducedWriteCurrent = false
    private var seekCount = 0
    private var logical = false
    private var bypass = false
    private var stopwrite = false
    private var firstSectorFound = false

    private var sectorCount = 0
    private var sectorSize = 0
    private var gap0Size = 0
    private var gap1Size = 0
    private var gap2Size = 0
    private var gap3Size = 0
    private var syncSize = 0

    init(host: HDC9234Host, scheduler: EmulatedScheduler) {
        self.host = host
        self.scheduler = scheduler
        // device_start
        timer = scheduler.makeTimer { [unowned self] in self.genTimerExpired() }
        cmdTimer = scheduler.makeTimer { [unowned self] in self.comTimerExpired() }
        liveState.state = Self.IDLE
        deviceReset()
    }


    // MARK: Register helpers

    @inline(__always)
    private func setBits(_ byte: inout UInt8, _ mask: UInt8, _ set: Bool) {
        if (set) {
            byte |= mask
        } else {
            byte &= ~mask
        }
    }

    private func fmMode() -> Bool { return (registerW[Self.MODE] & Self.MO_DENSITY) != 0 }
    private func timedSteps() -> Bool { return (registerW[Self.MODE] & Self.MO_STEPRATE) != 0 }
    private func onTrack00() -> Bool { return (registerR[Self.DRIVE_STATUS] & Self.dsTrk00) != 0 }
    private func seekComplete() -> Bool { return (registerR[Self.DRIVE_STATUS] & Self.dsSkcom) != 0 }
    private func indexHole() -> Bool { return (registerR[Self.DRIVE_STATUS] & Self.dsIndex) != 0 }
    private func driveReady() -> Bool { return (registerR[Self.DRIVE_STATUS] & Self.dsReady) != 0 }
    private func readingTrack() -> Bool { return (currentCommand() & 0xfe) == 0x5a }
    private func desiredHead() -> Int { return Int(registerW[Self.DESIRED_HEAD] & 0x0f) }

    private func desiredCylinder() -> Int {
        if (selectedDriveType == Self.TYPE_AT) {
            return Int(registerW[Self.DESIRED_CYLINDER]) | (Int(registerW[Self.DATA] & 0x03) << 8)
        }
        return Int(registerW[Self.DESIRED_CYLINDER]) | (Int(registerW[Self.DESIRED_HEAD] & 0x70) << 4)
    }

    private func desiredSector() -> Int { return Int(registerW[Self.DESIRED_SECTOR]) }
    private func currentHead() -> Int { return Int(registerR[Self.CURRENT_HEAD] & 0x0f) }

    private func currentCylinder() -> Int {
        if (selectedDriveType == Self.TYPE_AT) {
            return Int(registerR[Self.CURRENT_CYLINDER]) | ((Int(registerR[Self.CURRENT_IDENT] &+ 2) & 0x03) << 8)
        }
        return Int(registerR[Self.CURRENT_CYLINDER]) | (Int(registerR[Self.CURRENT_HEAD] & 0x70) << 4)
    }

    private func currentSector() -> Int { return Int(registerR[Self.CURRENT_SECTOR]) }
    /// The last ID field read (cylinder, head, sector), for the Disk Explorer.
    var currentID: (cylinder: Int, head: Int, sector: Int) { return (currentCylinder(), currentHead(), currentSector()) }

    private func badSector() -> Bool {
        return (selectedDriveType != Self.TYPE_AT) && ((registerR[Self.CURRENT_HEAD] & 0x80) != 0)
    }

    private func currentCommand() -> UInt8 { return registerW[Self.COMMAND] }

    /// The selected drive type is a floppy (for the command log)
    var isUsingFloppy: Bool { return usingFloppy() }

    private func usingFloppy() -> Bool {
        return selectedDriveType == Self.TYPE_FLOPPY5 || selectedDriveType == Self.TYPE_FLOPPY8
    }

    private func headerLength() -> Int {
        return (selectedDriveType == Self.TYPE_AT) ? 4 : 5
    }

    private func registerNumber(_ slot: Int) -> Int {
        let idField = [Self.CURRENT_CYLINDER, Self.CURRENT_HEAD, Self.CURRENT_SECTOR, Self.CURRENT_SIZE, Self.CURRENT_CRC1, Self.CURRENT_CRC2]
        var index = slot
        // Skip the size field for 4-byte headers
        if ((headerLength() == 4) && (slot > 2)) {
            index += 1
        }
        if (index > 5) {
            index = 5
        }
        return idField[max(index, 0)]
    }

    /// Step time in usec (HDC9234 table)
    private func stepTime() -> Int {
        let stepHD = [22, 50, 100, 200, 400, 800, 1600, 3200]
        let stepFlop8 = [218, 500, 1000, 2000, 4000, 8000, 16000, 32000]
        let stepFlop5 = [436, 1000, 2000, 4000, 8000, 16000, 32000, 64000]
        let index = Int(registerW[Self.MODE] & Self.MO_STEPRATE)
        var time: Int
        if (selectedDriveType == Self.TYPE_FLOPPY8) {
            time = stepFlop8[index] - Self.pulseFlop8
        } else if (selectedDriveType == Self.TYPE_FLOPPY5) {
            time = stepFlop5[index] - Self.pulseFlop5
        } else {
            time = stepHD[index] - Self.pulseHD
        }
        if (fmMode()) {
            time = time * 2
        }
        return time
    }

    private func pulseWidth() -> Int {
        var time: Int
        if (selectedDriveType == Self.TYPE_FLOPPY8) {
            time = Self.pulseFlop8
        } else if (selectedDriveType == Self.TYPE_FLOPPY5) {
            time = Self.pulseFlop5
        } else {
            time = Self.pulseHD
        }
        if (fmMode()) {
            time = time * 2
        }
        return time
    }

    private func sectorSizeOfCurrent() -> Int {
        if (selectedDriveType == Self.TYPE_AT) {
            return 128 << ((Int(registerR[Self.CURRENT_HEAD] >> 5) + 1) & 0x03)
        }
        if (selectedDriveType == Self.TYPE_ST) {
            return 512
        }
        return 128 << Int(registerR[Self.CURRENT_SIZE] & 7)
    }


    // MARK: Waiting

    private func waitTime(_ tm: EmulatedTimer, usec: Int, _ nextSubstate: Int) {
        waitTime(tm, Double(usec) * 1000, nextSubstate)
    }

    private func waitTime(_ tm: EmulatedTimer, _ delay: EmuTime, _ param: Int) {
        tm.adjust(delay)
        substate = param
        stateAfterLine = Self.UNDEF
        timedWait = true
    }

    private func waitLine(_ line: Int, asserted level: Bool, _ substate: Int, _ stopwrite: Bool) {
        var lineAtLevel = true
        timedWait = false

        if (line == Self.SEEKCOMP_LINE && (seekComplete() == level)) {
            // Seek complete line already at level
        } else if (line == Self.INDEX_LINE && (indexHole() == level)) {
            // Index line already at level
        } else if (line == Self.READY_LINE && (driveReady() == level)) {
            // Ready line already at level
        } else {
            eventLine = line
            lineLevelAsserted = level
            stateAfterLine = substate
            self.stopwrite = stopwrite
            lineAtLevel = false
        }

        // Proceed if the line is already at the desired level
        if (lineAtLevel) {
            self.substate = substate
            eventLine = Self.UNDEF
            stateAfterLine = Self.UNDEF
            reenterCommandProcessing()
        }
    }


    // MARK: Command steps

    private func readID(_ cont: inout Int, impliedSeek: Bool, waitSeekComplete: Bool) {
        cont = Self.CONTINUE
        while (cont == Self.CONTINUE) {
            switch (substate) {
            case Self.READ_ID:
                // Implied seek: Enter the READ_ID subprogram.
                // Not in MAME: a compare error left by an earlier command would fail every verify from here on
                setBits(&registerR[Self.CHIP_STATUS], Self.CS_COMPERR, false)
                substate = Self.READ_ID1
                liveState.bitCountTotal = 0
                liveStart(Self.SEARCH_IDAM)
                cont = Self.WAIT

            case Self.READ_ID1:
                // If an error occurred (no IDAM found), terminate the command
                if ((registerR[Self.CHIP_STATUS] & Self.CS_SYNCERR) != 0) {
                    cont = Self.ERROR
                    break
                }
                if (liveState.crc != 0) {
                    setBits(&registerR[Self.CHIP_STATUS], Self.CS_CRCERR, true)
                    cont = Self.ERROR
                    break
                }
                substate = (impliedSeek || !isHDC9234) ? Self.READ_ID_STEPON : Self.VERIFY
                if (substate == Self.VERIFY) {
                    cont = Self.NEXT
                } else {
                    trackDelta = desiredCylinder() - currentCylinder()
                }

            case Self.READ_ID_STEPON:
                // Any more steps left?
                if (trackDelta == 0) {
                    if (waitSeekComplete) {
                        // We have to wait for SEEK COMPLETE
                        waitLine(Self.SEEKCOMP_LINE, asserted: true, Self.READ_ID_SEEK_COMPLETE, false)
                        cont = Self.WAIT
                    } else {
                        // We do not wait for SEEK COMPLETE
                        substate = Self.VERIFY
                        cont = Self.NEXT
                    }
                    break
                }
                setBits(&output2, Self.OUT2_STEPDIR, trackDelta > 0)
                setBits(&output2, Self.OUT2_STEPPULSE, true)
                waitTime(timer, usec: pulseWidth(), Self.READ_ID_STEPOFF)
                cont = Self.WAIT

            case Self.READ_ID_STEPOFF:
                setBits(&output2, Self.OUT2_STEPPULSE, false)
                trackDelta += (trackDelta < 0) ? 1 : -1
                // Return to STEPON, continue until done
                waitTime(timer, usec: stepTime(), Self.READ_ID_STEPON)
                cont = Self.WAIT

            case Self.READ_ID_SEEK_COMPLETE:
                substate = Self.VERIFY
                cont = Self.NEXT

            default:
                cont = Self.ERROR
            }
        }

        if (cont == Self.ERROR) {
            liveAbort()
            setCommandDone(Self.TC_RDIDERR)
        }
    }

    private func verify(_ cont: inout Int) {
        cont = Self.CONTINUE
        while (cont == Self.CONTINUE) {
            switch (substate) {
            case Self.VERIFY:
                // After seeking (or immediately when not seeking), check whether we're on the right track
                if ((registerR[Self.CHIP_STATUS] & Self.CS_SYNCERR) != 0) {
                    cont = Self.ERROR
                    break
                }
                liveState.bitCountTotal = 0
                substate = Self.VERIFY1

            case Self.VERIFY1:
                // Check whether we are on the right track and sector
                if (desiredCylinder() == currentCylinder() && desiredHead() == currentHead() && desiredSector() == currentSector()) {
                    if (badSector()) {
                        if (bypass) {
                            substate = Self.VERIFY2
                        } else {
                            setBits(&registerR[Self.INT_STATUS], Self.ST_BADSECT, true)
                            cont = Self.ERROR
                        }
                    } else {
                        substate = Self.DATA_TRANSFER
                        cont = Self.NEXT
                        firstSectorFound = true
                    }
                } else {
                    substate = Self.VERIFY2
                }

            case Self.VERIFY2:
                // Search for the next ID; the live state machine tells us when it found it
                substate = Self.VERIFY3
                liveStart(Self.SEARCH_IDAM)
                cont = Self.WAIT

            case Self.VERIFY3:
                if ((registerR[Self.CHIP_STATUS] & Self.CS_COMPERR) != 0) {
                    cont = Self.ERROR
                    break
                }
                // Continue with the loop
                if (logical || !firstSectorFound) {
                    substate = Self.VERIFY1
                } else {
                    // Physical: The next sector is the next one on the track
                    if (badSector()) {
                        setBits(&registerR[Self.INT_STATUS], Self.ST_BADSECT, true)
                        cont = Self.ERROR
                    } else {
                        substate = Self.DATA_TRANSFER
                        waitForIndex = true
                        cont = Self.NEXT
                    }
                }

            default:
                cont = Self.ERROR
            }
        }

        if (cont == Self.ERROR) {
            liveAbort()
            setCommandDone(Self.TC_VRFYERR)
        }
    }

    private func advanceDMAAddress() {
        var dmaAddress = (Int(registerW[Self.DMA23_16]) << 16) | (Int(registerW[Self.DMA15_8]) << 8) | Int(registerW[Self.DMA7_0])
        dmaAddress = (dmaAddress + sectorSizeOfCurrent()) & 0xffffff
        registerW[Self.DMA23_16] = UInt8((dmaAddress & 0xff0000) >> 16)
        registerR[Self.DMA23_16] = registerW[Self.DMA23_16]
        registerW[Self.DMA15_8] = UInt8((dmaAddress & 0x00ff00) >> 8)
        registerR[Self.DMA15_8] = registerW[Self.DMA15_8]
        registerW[Self.DMA7_0] = UInt8(dmaAddress & 0x0000ff)
        registerR[Self.DMA7_0] = registerW[Self.DMA7_0]
    }

    private func dataTransfer(_ cont: inout Int) {
        cont = Self.CONTINUE
        while (cont == Self.CONTINUE) {
            switch (substate) {
            case Self.DATA_TRANSFER:
                liveState.bitCountTotal = 0
                // We're on the desired sector; set the DMA address
                if (transferEnabled) {
                    dmaAddressOut(registerW[Self.DMA23_16], registerW[Self.DMA15_8], registerW[Self.DMA7_0])
                }
                if (write) {
                    substate = Self.DATA_TRANSFER_WRITE
                    liveStart(Self.WRITE_DAM_AND_SECTOR)
                } else {
                    substate = Self.DATA_TRANSFER_READ
                    liveStart(Self.SEARCH_DAM)
                }
                cont = Self.WAIT

            case Self.DATA_TRANSFER_READ:
                // OK, sector has been read.
                // Check CRC
                if (liveState.crc != 0) {
                    // Set Retry Required flag
                    setBits(&registerR[Self.CHIP_STATUS], Self.CS_RETREQ, true)
                    // Decrement the retry register (one's complemented value; 0000 = 15)
                    let retry = 15 - Int((registerW[Self.RETRY_COUNT] >> 4) & 0x0f)
                    registerW[Self.RETRY_COUNT] = (registerW[Self.RETRY_COUNT] & 0x0f) | UInt8(((15 - (retry - 1)) << 4) & 0xf0)
                    if (retry == 0) {
                        // Error
                        setBits(&registerR[Self.CHIP_STATUS], Self.CS_CRCERR, true)
                        cont = Self.ERROR
                    } else {
                        // Repeat the read operation, starting with the ID search
                        liveState.bitCountTotal = 0
                        substate = Self.VERIFY2
                        cont = Self.NEXT
                    }
                } else {
                    if (multiSector) {
                        // Next sector; update the DMA address
                        advanceDMAAddress()
                    }
                    registerW[Self.SECTOR_COUNT] = registerW[Self.SECTOR_COUNT] &- 1
                    if (registerW[Self.SECTOR_COUNT] != 0 && !stopAfterIndex) {
                        if (logical) {
                            registerW[Self.DESIRED_SECTOR] = UInt8((desiredSector() + 1) & 0xff)
                        }
                        substate = Self.VERIFY2
                        cont = Self.NEXT
                        liveState.bitCountTotal = 0
                    } else {
                        cont = Self.SUCCESS
                    }
                }

            case Self.DATA_TRANSFER_WRITE:
                if (multiSector) {
                    advanceDMAAddress()
                }
                registerW[Self.SECTOR_COUNT] = registerW[Self.SECTOR_COUNT] &- 1
                if (registerW[Self.SECTOR_COUNT] != 0 && !stopAfterIndex) {
                    if (logical) {
                        registerW[Self.DESIRED_SECTOR] = UInt8((desiredSector() + 1) & 0xff)
                    }
                    substate = Self.VERIFY2
                    cont = Self.NEXT
                    liveState.bitCountTotal = 0
                } else {
                    cont = Self.SUCCESS
                }

            default:
                cont = Self.ERROR
            }
        }

        if (cont == Self.SUCCESS) {
            setCommandDone(Self.TC_SUCCESS)
        }
        if (cont == Self.ERROR) {
            liveAbort()
            setCommandDone(Self.TC_DATAERR)
        }
    }

    /// The CRC preset for a mark, with and without the CRC preset flag
    private func presetCRC(_ live: inout LiveInfo, _ value: Int) {
        if ((registerW[Self.INT_COMM_TERM] & Self.TC_CRCPRE) != 0) {
            switch (value) {
            case 0xa1: live.crc = 0x443b
            case 0xfe: live.crc = 0xef21
            case 0xf56a: live.crc = 0x8fe7
            case 0xf56b: live.crc = 0x9fc6
            case 0xf56e: live.crc = 0xafa5
            case 0xf56f: live.crc = 0xbf84
            case 0xa1a1a1: live.crc = 0xcdb4
            default: live.crc = 0xffff
            }
        } else {
            switch (value) {
            case 0xa1: live.crc = 0xc1a9
            case 0xfe: live.crc = 0x736d
            case 0xf56a: live.crc = 0x6e17
            case 0xf56b: live.crc = 0x7e36
            case 0xf56e: live.crc = 0x4e55
            case 0xf56f: live.crc = 0x5e74
            case 0xa1a1a1: live.crc = 0x0128
            default: live.crc = 0x0000
            }
        }
    }


    // MARK: Commands

    private func resetController() {
        deviceReset()
    }

    private func driveDeselect() {
        selectedDriveNumber = Self.NODRIVE
        output1 = 0x00
        setCommandDone(Self.TC_SUCCESS)
    }

    private func restoreDrive() {
        var cont = Self.CONTINUE
        // The HDC9234 checks the seek complete line (buffered step)
        let bufferedStep = (currentCommand() & 1) != 0

        if (substate == Self.UNDEF) {
            seekCount = 0
            substate = Self.RESTORE_CHECK
        }

        while (cont == Self.CONTINUE) {
            switch (substate) {
            case Self.RESTORE_CHECK:
                // If the drive is not ready, we stop here
                if (!driveReady()) {
                    cont = Self.SUCCESS
                    break
                }
                if (seekCount >= 4096 || onTrack00()) {
                    if (bufferedStep) {
                        waitLine(Self.SEEKCOMP_LINE, asserted: true, Self.SEEK_COMPLETE, false)
                        cont = Self.WAIT
                    } else {
                        substate = Self.SEEK_COMPLETE
                    }
                } else {
                    substate = Self.STEP_ON
                }

            case Self.STEP_ON:
                seekCount += 1
                setBits(&output2, Self.OUT2_STEPDIR, false)
                setBits(&output2, Self.OUT2_STEPPULSE, true)
                waitTime(timer, usec: pulseWidth(), Self.STEP_OFF)
                cont = Self.WAIT

            case Self.STEP_OFF:
                setBits(&output2, Self.OUT2_STEPPULSE, false)
                waitTime(timer, usec: stepTime(), Self.RESTORE_CHECK)
                cont = Self.WAIT

            case Self.SEEK_COMPLETE:
                // If we have done all steps but are not on track 0 we have an error
                if (!onTrack00()) {
                    setCommandDone(Self.TC_VRFYERR)
                    cont = Self.ERROR
                } else {
                    cont = Self.SUCCESS
                }

            default:
                cont = Self.ERROR
            }
        }

        if (cont == Self.SUCCESS) {
            setCommandDone(Self.TC_SUCCESS)
        }
    }

    private func stepDrive() {
        var cont = Self.CONTINUE

        if (substate == Self.UNDEF) {
            substate = Self.STEP_ON
        }

        while (cont == Self.CONTINUE) {
            switch (substate) {
            case Self.STEP_ON:
                setBits(&output2, Self.OUT2_STEPDIR, (currentCommand() & 0x02) == 0)
                setBits(&output2, Self.OUT2_STEPPULSE, true)
                waitTime(timer, usec: pulseWidth(), Self.STEP_OFF)
                cont = Self.WAIT
            case Self.STEP_OFF:
                setBits(&output2, Self.OUT2_STEPPULSE, false)
                waitTime(timer, usec: stepTime(), ((currentCommand() & 0x01) != 0) ? Self.WAIT_SEEK_COMPLETE : Self.DONE)
                cont = Self.WAIT
            case Self.WAIT_SEEK_COMPLETE:
                // We have to wait for SEEK COMPLETE
                waitLine(Self.SEEKCOMP_LINE, asserted: true, Self.DONE, false)
                cont = Self.WAIT
            case Self.DONE:
                cont = Self.SUCCESS
            default:
                cont = Self.ERROR
            }
        }

        if (cont == Self.SUCCESS) {
            setCommandDone(Self.TC_SUCCESS)
        }
    }

    private func tapeBackup() {
        setCommandDone(Self.TC_SUCCESS)
    }

    private func pollDrives() {
        if (substate == Self.UNDEF) {
            substate = Self.POLL1
            selectedDriveNumber = 0
            // If there is no selection, do nothing
            if ((currentCommand() & 0x0f) == 0) {
                substate = Self.DONE
            }
        }

        var cont = Self.CONTINUE
        while (cont == Self.CONTINUE) {
            switch (substate) {
            case Self.POLL1:
                let drivebit = UInt8((1 << selectedDriveNumber) & 0x0f)
                if ((currentCommand() & drivebit) != 0) {
                    // Test this drive
                    registerR[Self.CHIP_STATUS] = (registerR[Self.CHIP_STATUS] & 0xfc) | UInt8(selectedDriveNumber)
                    output1 = (drivebit << 4) | (registerW[Self.RETRY_COUNT] & 0x0f)
                    waitTime(timer, usec: 1, Self.POLL2)  // Wait for 1 sec
                    cont = Self.WAIT
                } else {
                    substate = Self.POLL3
                }
            case Self.POLL2:
                if (seekComplete()) {
                    // Seek complete has been set
                    substate = Self.DONE
                } else {
                    substate = Self.POLL3
                }
            case Self.POLL3:
                selectedDriveNumber = (selectedDriveNumber + 1) & 0x03
                substate = Self.POLL1
            case Self.DONE:
                cont = Self.SUCCESS
            default:
                cont = Self.ERROR
            }
        }

        if (cont == Self.SUCCESS) {
            setCommandDone(Self.TC_SUCCESS)
        }
    }

    private func driveSelect() {
        var cont = Self.CONTINUE
        var headLoadDelay = 0

        if (substate == Self.UNDEF) {
            let driveparm = Int(currentCommand() & 0x1f)
            let headLoadDelayEnable = (driveparm & 0x10) != 0

            // The drive type is used to configure DMA burst mode, ECC, and to select the timing
            selectedDriveType = (driveparm >> 2) & 0x03
            selectedDriveNumber = driveparm & 0x03

            // Calculate the head load delays
            headLoadDelay = headLoadDelayEnable ? Int(registerW[Self.DATA]) * Self.headLoadTimerIncrement[selectedDriveType] : 0

            // Copy the DMA registers to registers CURRENT_HEAD, CURRENT_CYLINDER, and CURRENT_IDENT
            registerR[Self.CURRENT_HEAD] = registerR[Self.DMA7_0]
            registerR[Self.CURRENT_CYLINDER] = registerR[Self.DMA15_8]
            registerR[Self.CURRENT_IDENT] = registerR[Self.DMA23_16]

            // Copy the selected drive number to the chip status register
            registerR[Self.CHIP_STATUS] = (registerR[Self.CHIP_STATUS] & 0xfc) | UInt8(selectedDriveNumber)

            output1 = (selectedDriveNumber != Self.NODRIVE) ? UInt8(0x10 << selectedDriveNumber) : 0
            output1 |= (registerW[Self.RETRY_COUNT] & 0x0f)

            // Floppy drives need a minimum head load delay of 4 ms
            if ((selectedDriveType == Self.TYPE_FLOPPY5 || selectedDriveType == Self.TYPE_FLOPPY8) && (headLoadDelay < 4000)) {
                headLoadDelay = 4000
            }
            if (fmMode()) {
                headLoadDelay <<= 1
            }
            substate = (headLoadDelay > 0) ? Self.HEAD_DELAY : Self.DONE
        }

        switch (substate) {
        case Self.HEAD_DELAY:
            waitTime(timer, usec: headLoadDelay, Self.DONE)
            cont = Self.WAIT
        case Self.DONE:
            cont = Self.SUCCESS
        default:
            break
        }

        if (cont == Self.SUCCESS) {
            setCommandDone(Self.TC_SUCCESS)
        }
    }

    private func setRegisterPointer() {
        registerPointer = Int(currentCommand() & 0xf)
        // The specification does not say anything about the effect of setting an invalid value
        if (registerPointer > 10) {
            registerPointer = 10
        }
        setCommandDone(Self.TC_SUCCESS)
    }

    private func seekReadID() {
        if (substate == Self.UNDEF) {
            substate = Self.READ_ID
        }

        var cont = Self.NEXT
        let stepEnable = (currentCommand() & 0x04) != 0
        let waitSeekComp = (currentCommand() & 0x02) != 0
        let doVerify = (currentCommand() & 0x01) != 0
        logical = true

        while (cont == Self.NEXT) {
            switch (substate & 0xf0) {
            case Self.READ_ID:
                readID(&cont, impliedSeek: stepEnable, waitSeekComplete: waitSeekComp)
            case Self.VERIFY:
                if (!doVerify) {
                    cont = Self.SUCCESS
                } else {
                    verify(&cont)
                }
            case Self.DATA_TRANSFER:
                cont = Self.SUCCESS
            default:
                setCommandDone(Self.TC_DATAERR)
                cont = Self.ERROR
            }
        }

        if (cont == Self.SUCCESS) {
            setCommandDone(Self.TC_SUCCESS)
        }
    }

    private func readSectors() {
        var cont = Self.NEXT
        let impliedSeek = (currentCommand() & 0x02) == 0

        if (substate == Self.UNDEF) {
            logical = (currentCommand() & 0x04) != 0
            bypass = !isHDC9234 && (currentCommand() & 0x02) != 0
            transferEnabled = (currentCommand() & 0x01) != 0
            retrySave = registerW[Self.RETRY_COUNT]
            multiSector = (registerW[Self.SECTOR_COUNT] != 1)
            write = false
            substate = Self.READ_ID
            firstSectorFound = false
        }

        while (cont == Self.NEXT) {
            switch (substate & 0xf0) {
            case Self.READ_ID:
                readID(&cont, impliedSeek: impliedSeek, waitSeekComplete: !timedSteps())
            case Self.VERIFY:
                verify(&cont)
            case Self.DATA_TRANSFER:
                dataTransfer(&cont)
            default:
                setCommandDone(Self.TC_DATAERR)
                cont = Self.ERROR
            }
        }
    }

    private func readTrack() {
        if (substate == Self.UNDEF) {
            dmaAddressOut(registerW[Self.DMA23_16], registerW[Self.DMA15_8], registerW[Self.DMA7_0])
            transferEnabled = (currentCommand() & 1) != 0
        }

        var cont = Self.NEXT
        while (cont == Self.NEXT) {
            switch (substate) {
            case Self.WAITINDEX0:
                // Make sure that the index hole is not under the sensor
                if (!indexHole()) {
                    substate = Self.WAITINDEX1
                    cont = Self.NEXT
                } else {
                    waitLine(Self.INDEX_LINE, asserted: true, Self.WAITINDEX1, false)
                    cont = Self.WAIT
                }
            case Self.WAITINDEX1:
                // Waiting for the next index hole
                waitLine(Self.INDEX_LINE, asserted: true, Self.TRACKSTART, false)
                cont = Self.WAIT
            case Self.TRACKSTART:
                liveStart(Self.READ_TRACK)
                cont = Self.WAIT
            case Self.TRACKDONE:
                cont = Self.SUCCESS
                host.hdcDMARequest(false)
                host.hdcDMAInProgress(false)
            default:
                // MAME's read_track never initializes its substate, so it ends here without
                // completing; this keeps that behavior instead of spinning
                cont = Self.WAIT
            }
        }

        if (cont == Self.SUCCESS) {
            setCommandDone(Self.TC_SUCCESS)
        }
    }

    private func formatTrack() {
        if (substate == Self.UNDEF) {
            substate = Self.WAITINDEX0
            deleted = (currentCommand() & 0x10) != 0
            reducedWriteCurrent = (currentCommand() & 0x08) != 0
            precompensation = Int(currentCommand() & 0x07)
            write = true
            if (usingFloppy() ? floppy?.refusesFormat ?? false : harddisk?.refusesFormat ?? false) {
                if (!usingFloppy()) { harddisk?.hasRefusedFormat = true }
                setCommandDone(Self.TC_DATAERR)
                return
            }

            gap0Size = Int((0 &- registerW[Self.DMA7_0]) & 0xff)
            gap1Size = Int((0 &- registerW[Self.DMA15_8]) & 0xff)
            gap2Size = Int((0 &- registerW[Self.DMA23_16]) & 0xff)
            gap3Size = Int((0 &- registerW[Self.DESIRED_SECTOR]) & 0xff)
            syncSize = Int(~registerW[Self.DESIRED_CYLINDER] & 0xff)
            sectorCount = Int(~registerW[Self.SECTOR_COUNT] & 0xff)
            sectorSize = Int(~registerW[Self.RETRY_COUNT] & 0xff) * 128

            // Set the DMA address for the header buffer
            dmaAddressOut(registerR[Self.CURRENT_IDENT], registerR[Self.CURRENT_CYLINDER], registerR[Self.CURRENT_HEAD])
        }

        var cont = Self.NEXT
        while (cont == Self.NEXT) {
            switch (substate) {
            case Self.WAITINDEX0:
                // Make sure that the index hole is not under the sensor
                if (!indexHole()) {
                    substate = Self.WAITINDEX1
                    cont = Self.NEXT
                } else {
                    waitLine(Self.INDEX_LINE, asserted: false, Self.WAITINDEX1, false)
                    cont = Self.WAIT
                }
            case Self.WAITINDEX1:
                // Waiting for the next index hole
                waitLine(Self.INDEX_LINE, asserted: true, Self.TRACKSTART, false)
                cont = Self.WAIT
            case Self.TRACKSTART:
                liveStart(Self.FORMAT_TRACK)
                cont = Self.WAIT
            case Self.TRACKDONE:
                cont = Self.SUCCESS
            default:
                cont = Self.WAIT
            }
        }

        if (cont == Self.SUCCESS) {
            setCommandDone(Self.TC_SUCCESS)
        }
    }

    private func writeSectors() {
        var cont = Self.NEXT
        let impliedSeek = (currentCommand() & 0x40) == 0

        if (substate == Self.UNDEF) {
            logical = (currentCommand() & 0x20) != 0
            multiSector = (registerW[Self.SECTOR_COUNT] != 1)
            substate = Self.READ_ID
            bypass = !isHDC9234 && (currentCommand() & 0x40) != 0
            deleted = (currentCommand() & 0x10) != 0
            reducedWriteCurrent = (currentCommand() & 0x08) != 0
            precompensation = Int(currentCommand() & 0x07)
            // The HDC9234 writes the gap and the sync bytes itself
            transferEnabled = true

            if (usingFloppy()) {
                syncSize = fmMode() ? 6 : 12
                gap2Size = fmMode() ? 11 : 22
            } else {
                syncSize = 13
                gap2Size = 3
            }

            write = false
            firstSectorFound = false
        }

        while (cont == Self.NEXT) {
            switch (substate & 0xf0) {
            case Self.READ_ID:
                readID(&cont, impliedSeek: impliedSeek, waitSeekComplete: !timedSteps())
            case Self.VERIFY:
                verify(&cont)
            case Self.DATA_TRANSFER:
                write = true
                dataTransfer(&cont)
            default:
                setCommandDone(Self.TC_DATAERR)
                cont = Self.ERROR
            }
        }
    }

    private func runCommand(_ command: Command) {
        switch (command) {
        case .resetController: resetController()
        case .driveDeselect: driveDeselect()
        case .restoreDrive: restoreDrive()
        case .stepDrive: stepDrive()
        case .tapeBackup: tapeBackup()
        case .pollDrives: pollDrives()
        case .driveSelect: driveSelect()
        case .setRegisterPointer: setRegisterPointer()
        case .seekReadID: seekReadID()
        case .readSectors: readSectors()
        case .readTrack: readTrack()
        case .formatTrack: formatTrack()
        case .writeSectors: writeSectors()
        }
    }


    // MARK: Live processing

    private func foundMark(_ state: Int) -> Bool {
        if (usingFloppy()) {
            if (state == Self.SEARCH_IDAM) {
                return liveState.shiftReg == (fmMode() ? 0xf57e : 0x4489)
            }
            return fmMode() ? ((liveState.shiftReg & 0xfffa) == 0xf56a) : (liveState.shiftReg == 0x4489)
        }
        switch (hdEncoding) {
        case .mfmBits, .mfmByte:
            return liveState.shiftReg == 0x4489
        case .separated:
            return liveState.dataReg == 0xa1 && liveState.clockReg == 0x0a
        case .separatedSimple:
            return liveState.dataReg == 0xa1 && liveState.clockReg == 0xff
        }
    }

    private func liveStart(_ state: Int) {
        liveState.time = scheduler.now
        liveState.state = state
        liveState.nextState = -1
        liveState.shiftReg = 0
        presetCRC(&liveState, 0)
        liveState.bitCounter = 0
        liveState.byteCounter = 0
        liveState.dataSeparatorPhase = false
        liveState.dataReg = 0
        liveState.lastDataBit = false

        if (usingFloppy()) {
            pllReset(liveState.time, write)
        }
        checkpointState = liveState
        checkpointPLL = pll

        liveRun()
        lastLiveState = Self.UNDEF
    }

    private func liveRun() {
        if (usingFloppy()) {
            liveRunUntil(.never)
        } else {
            liveRunHDUntil(.never)
        }
    }

    /// The main live state machine for floppies: reads or writes bits until the limit, a wait for
    /// real time, or the end of the state machine.
    private func liveRunUntil(_ limitIn: EmuTime) {
        var limit = limitIn
        var slot = 0

        if (liveState.state == Self.IDLE || liveState.nextState != -1) {
            return
        }

        if (limit.isNever) {
            if let floppy = floppy {
                limit = floppy.timeNextIndex()
            }
            if (limit.isNever) {
                // We should not come here
                limit = scheduler.now + .msec(1)
                timer.adjust(.msec(1))
            }
        }

        while (true) {
            switch (liveState.state) {
            case Self.SEARCH_IDAM:
                if (lastLiveState != Self.SEARCH_IDAM) {
                    lastLiveState = liveState.state
                }
                // This bit will be set when the IDAM cannot be found
                setBits(&registerR[Self.CHIP_STATUS], Self.CS_SYNCERR, false)

                if (readOneBit(limit)) {
                    return
                }

                // [1] p. 9: The ID field sync mark must be found within 33,792 byte times
                if (liveState.bitCountTotal > 33792 * 16) {
                    if (substate == Self.VERIFY3) {
                        waitForRealtime(Self.VERIFY_FAILED)
                    } else {
                        waitForRealtime(Self.SEARCH_IDAM_FAILED)
                    }
                    return
                }

                if (!fmMode()) {
                    // MFM
                    if (liveState.shiftReg == 0x4489) {
                        presetCRC(&liveState, 0xa1)
                        liveState.dataSeparatorPhase = false
                        liveState.bitCounter = 0
                        liveState.state = Self.READ_TWO_MORE_A1_IDAM
                    }
                } else {
                    // FM
                    if (liveState.shiftReg == 0xf57e) {
                        presetCRC(&liveState, 0xfe)
                        liveState.dataSeparatorPhase = false
                        liveState.bitCounter = 0
                        liveState.state = Self.READ_ID_FIELDS_INTO_REGS
                    }
                }

            case Self.SEARCH_IDAM_FAILED:
                setBits(&registerR[Self.CHIP_STATUS], Self.CS_SYNCERR, true)
                liveState.state = Self.IDLE
                return

            case Self.VERIFY_FAILED:
                setBits(&registerR[Self.CHIP_STATUS], Self.CS_COMPERR, true)
                liveState.state = Self.IDLE
                return

            case Self.READ_TWO_MORE_A1_IDAM:
                if (lastLiveState != Self.READ_TWO_MORE_A1_IDAM) {
                    lastLiveState = liveState.state
                }
                if (readOneBit(limit)) {
                    return
                }
                if (liveState.bitCountTotal > 33792 * 16) {
                    waitForRealtime(Self.SEARCH_IDAM_FAILED)
                    return
                }

                // Repeat until we have collected 16 bits
                if ((liveState.bitCounter & 15) != 0) {
                    break
                }

                // So we now have got 16 bits. Check this value.
                slot = liveState.bitCounter >> 4
                if (slot < 3) {
                    if (liveState.shiftReg != 0x4489) {
                        // This ain't no A1. Go back to search IDAM.
                        liveState.state = Self.SEARCH_IDAM
                    }
                    break
                }

                // Check for ident field (fe, ff, fd, fc)
                if ((liveState.dataReg & 0xfc) != 0xfc) {
                    liveState.state = Self.SEARCH_IDAM
                    break
                }

                registerR[Self.CURRENT_IDENT] = liveState.dataReg

                // We're here after we got the three A1 and the ident field; read the rest
                liveState.bitCounter = 0
                liveState.state = Self.READ_ID_FIELDS_INTO_REGS

            case Self.READ_ID_FIELDS_INTO_REGS:
                if (lastLiveState != Self.READ_ID_FIELDS_INTO_REGS) {
                    lastLiveState = liveState.state
                }
                if (readOneBit(limit)) {
                    return
                }
                if ((liveState.bitCounter & 15) != 0) {
                    break
                }

                slot = (liveState.bitCounter >> 4) - 1
                registerR[registerNumber(slot)] = liveState.dataReg

                if (slot > 4) {
                    // We successfully read the ID fields; let's wait for the machine time to catch up.
                    if (readingTrack()) {
                        // Continue if we're reading a complete track
                        waitForRealtime(Self.READ_TRACK_ID_DONE)
                    } else {
                        // Live run is done here; it is the main state machine's turn
                        waitForRealtime(Self.IDLE)
                    }
                    return
                }

            case Self.SEARCH_DAM:
                if (lastLiveState != Self.SEARCH_DAM) {
                    lastLiveState = liveState.state
                }
                setBits(&registerR[Self.CHIP_STATUS], Self.CS_DELDATA, false)

                if (readOneBit(limit)) {
                    return
                }

                if (!fmMode()) {
                    // MFM
                    if (liveState.bitCounter > 43 * 16) {
                        waitForRealtime(Self.SEARCH_DAM_FAILED)
                        return
                    }
                    if (liveState.bitCounter >= 28 * 16 && liveState.shiftReg == 0x4489) {
                        presetCRC(&liveState, 0xa1)
                        liveState.dataSeparatorPhase = false
                        liveState.bitCounter = 0
                        liveState.state = Self.READ_TWO_MORE_A1_DAM
                    }
                } else {
                    // FM
                    if (liveState.bitCounter > 23 * 16) {
                        waitForRealtime(Self.SEARCH_DAM_FAILED)
                        return
                    }
                    if (liveState.bitCounter >= 11 * 16) {
                        // Data Address Mark or Deleted Data Address Mark
                        if ((liveState.shiftReg & 0xfffe) == 0xf56a) {
                            // Deleted Data Address Mark
                            presetCRC(&liveState, Int(liveState.shiftReg))
                            liveState.dataSeparatorPhase = false
                            liveState.bitCounter = 0
                            liveState.state = Self.READ_SECTOR_DATA
                            setBits(&registerR[Self.CHIP_STATUS], Self.CS_DELDATA, true)
                        } else if ((liveState.shiftReg & 0xfffe) == 0xf56e) {
                            // Data Address Mark
                            presetCRC(&liveState, Int(liveState.shiftReg))
                            liveState.dataSeparatorPhase = false
                            liveState.bitCounter = 0
                            liveState.state = Self.READ_SECTOR_DATA
                        }
                    }
                }

            case Self.READ_TWO_MORE_A1_DAM:
                if (lastLiveState != Self.READ_TWO_MORE_A1_DAM) {
                    lastLiveState = liveState.state
                }
                if (readOneBit(limit)) {
                    return
                }

                // Repeat until we have collected 16 bits
                if ((liveState.bitCounter & 15) != 0) {
                    break
                }

                // So we now have got 16 bits. Check this value.
                slot = liveState.bitCounter >> 4
                if (slot < 3) {
                    if (liveState.shiftReg != 0x4489) {
                        waitForRealtime(Self.SEARCH_DAM_FAILED)
                        return
                    }
                    break
                }

                if (liveState.dataReg == 0xf8) {
                    setBits(&registerR[Self.CHIP_STATUS], Self.CS_DELDATA, true)
                } else if (liveState.dataReg != 0xfb) {
                    waitForRealtime(Self.SEARCH_DAM_FAILED)
                    return
                }

                // Clock bits of the DAM are not checked
                liveState.bitCounter = 0
                liveState.state = Self.READ_SECTOR_DATA

            case Self.SEARCH_DAM_FAILED:
                liveState.state = Self.IDLE
                return

            case Self.READ_SECTOR_DATA:
                if (lastLiveState != Self.READ_SECTOR_DATA) {
                    lastLiveState = liveState.state
                }
                if (readOneBit(limit)) {
                    return
                }

                // Request bus release at the first bit of each byte (floppy; [1] fig 5 and 6)
                if (transferEnabled) {
                    if ((liveState.bitCounter & 15) == 1) {
                        if (usingFloppy() || liveState.bitCounter < 16) {
                            setBits(&registerR[Self.INT_STATUS], Self.ST_OVRUN, true)
                            host.hdcDMARequest(true)
                        }
                    }
                }

                // Repeat until we have collected 16 bits
                if ((liveState.bitCounter & 15) != 0) {
                    break
                }

                slot = (liveState.bitCounter >> 4) - 1
                if (slot < sectorSizeOfCurrent()) {
                    // Sector data
                    waitForRealtime(Self.READ_SECTOR_DATA_CONT)
                    return
                } else if (slot < sectorSizeOfCurrent() + 2) {
                    // CRC
                    if (slot == sectorSizeOfCurrent() + 1) {
                        if (readingTrack()) {
                            waitForRealtime(Self.READ_TRACK_ID)
                        } else {
                            waitForRealtime(Self.IDLE)
                        }
                        return
                    }
                }

            case Self.READ_SECTOR_DATA_CONT:
                if (lastLiveState != Self.READ_SECTOR_DATA_CONT) {
                    lastLiveState = liveState.state
                }

                // Did the system CPU acknowledge the DMA request?
                if ((registerR[Self.INT_STATUS] & Self.ST_OVRUN) != 0) {
                    // No; overrun
                    setBits(&registerR[Self.INT_STATUS], Self.TC_DATAERR, true)
                    liveState.state = Self.IDLE
                    return
                }

                if (transferEnabled) {
                    registerR[Self.DATA] = liveState.dataReg
                    registerW[Self.DATA] = liveState.dataReg
                    if (usingFloppy() || liveState.bitCounter == 16) {
                        host.hdcDMAInProgress(true)
                    }
                    host.hdcDMAWrite(registerR[Self.DATA])
                    if (usingFloppy() || (liveState.bitCounter >> 4) == sectorSizeOfCurrent() - 1) {
                        host.hdcDMAInProgress(false)
                        host.hdcDMARequest(false)
                    }
                }

                liveState.state = Self.READ_SECTOR_DATA
                checkpoint()

            case Self.WRITE_DAM_AND_SECTOR:
                // 1. Skip GAP2
                skipOnTrack(gap2Size, Self.WRITE_DAM_SYNC)

            case Self.WRITE_DAM_SYNC:
                // Reset the overrun flag
                setBits(&registerR[Self.INT_STATUS], Self.ST_OVRUN, false)
                // 2. Write the sync bytes
                writeOnTrack(encode(0x00), syncSize, fmMode() ? Self.WRITE_DATAMARK : Self.WRITE_A1)

            case Self.WRITE_A1:
                // 3. Write the A1 marks (MFM only)
                writeOnTrack(0x4489, 3, Self.WRITE_DATAMARK)

            case Self.WRITE_DATAMARK:
                if (fmMode()) {
                    presetCRC(&liveState, 0)
                    writeOnTrack(deleted ? 0xf56a : 0xf56f, 1, Self.WRITE_SECDATA)
                } else {
                    presetCRC(&liveState, 0xa1a1a1)
                    writeOnTrack(encode(deleted ? 0xf8 : 0xfb), 1, Self.WRITE_SECDATA)
                }
                liveState.byteCounter = sectorSizeOfCurrent()
                if (substate == Self.DATA_TRANSFER_WRITE) {
                    // Set the overrun flag; it is reset by dmaack
                    setBits(&registerR[Self.INT_STATUS], Self.ST_OVRUN, true)
                    host.hdcDMARequest(true)
                }

            case Self.WRITE_SECDATA:
                if (substate == Self.DATA_TRANSFER_WRITE) {
                    if ((registerR[Self.INT_STATUS] & Self.ST_OVRUN) != 0) {
                        liveState.state = Self.NO_DMA_ACK
                    } else {
                        if (usingFloppy() || liveState.byteCounter == sectorSizeOfCurrent()) {
                            host.hdcDMAInProgress(true)
                        }
                        registerR[Self.DATA] = host.hdcDMARead()
                        registerW[Self.DATA] = registerR[Self.DATA]
                        if (usingFloppy() || liveState.byteCounter == 0) {
                            host.hdcDMAInProgress(false)
                            host.hdcDMARequest(false)
                        }

                        if (liveState.byteCounter > 0) {
                            liveState.byteCounter -= 1
                            writeOnTrack(encode(registerR[Self.DATA]), 1, Self.WRITE_SECDATA)
                            if (usingFloppy()) {
                                host.hdcDMARequest(true)
                            }
                        } else {
                            liveState.state = Self.WRITE_DATA_CRC
                            liveState.byteCounter = 2
                        }
                    }
                } else {
                    // Formatting: fill the sector with 0xe5
                    writeOnTrack(encode(0xe5), sectorSize, Self.WRITE_DATA_CRC)
                    liveState.byteCounter = 2
                }

            case Self.WRITE_DATA_CRC:
                if (liveState.byteCounter > 0) {
                    // Write the CRC
                    liveState.byteCounter -= 1
                    writeOnTrack(encode(UInt8(liveState.crc >> 8)), 1, Self.WRITE_DATA_CRC)
                } else {
                    // Write a filler byte so that the last CRC bit is saved correctly
                    writeOnTrack(encode(fmMode() ? 0xff : 0x4e), 1, Self.WRITE_DONE)
                }

            case Self.WRITE_DONE:
                if (substate == Self.DATA_TRANSFER_WRITE) {
                    pll.stopWriting(floppy, liveState.time)
                    liveState.state = Self.IDLE
                    return
                }
                liveState.state = Self.WRITE_GAP3

            case Self.FORMAT_TRACK:
                liveState.state = Self.WRITE_GAP0
                pll.startWriting(liveState.time)

            case Self.WRITE_GAP0:
                writeOnTrack(encode(fmMode() ? 0xff : 0x4e), gap0Size, Self.WRITE_IXAM_SYNC)

            case Self.WRITE_IXAM_SYNC:
                writeOnTrack(encode(0x00), syncSize, Self.WRITE_IXAM)

            case Self.WRITE_IXAM:
                if (fmMode()) {
                    writeOnTrack(0xf77a, 1, Self.WRITE_GAP1)
                } else {
                    writeOnTrack(0x5224, 3, Self.WRITE_FC)
                }

            case Self.WRITE_FC:
                writeOnTrack(encode(0xfc), 1, Self.WRITE_GAP1)

            case Self.WRITE_GAP1:
                writeOnTrack(encode(fmMode() ? 0xff : 0x4e), gap1Size, Self.WRITE_IDAM_SYNC)

            case Self.WRITE_IDAM_SYNC:
                writeOnTrack(encode(0x00), syncSize, Self.WRITE_IDAM)

            case Self.WRITE_IDAM:
                // Set the overrun flag; it is reset by dmaack
                setBits(&registerR[Self.INT_STATUS], Self.ST_OVRUN, true)
                host.hdcDMARequest(true)
                presetCRC(&liveState, 0)
                if (fmMode()) {
                    writeOnTrack(0xf57e, 1, Self.WRITE_HEADER)
                    liveState.byteCounter = 4
                } else {
                    writeOnTrack(0x4489, 3, isHDC9234 ? Self.WRITE_HEADER : Self.WRITE_IDENT)
                    liveState.byteCounter = 5
                }

            case Self.WRITE_IDENT:
                writeOnTrack(encode(0xfe), 1, Self.WRITE_HEADER)
                liveState.byteCounter -= 1

            case Self.WRITE_HEADER:
                if ((registerR[Self.INT_STATUS] & Self.ST_OVRUN) != 0) {
                    liveState.state = Self.NO_DMA_ACK
                } else {
                    host.hdcDMAInProgress(true)
                    liveState.byteCounter -= 1
                    let headbyte = host.hdcDMARead()
                    writeOnTrack(encode(headbyte), 1, (liveState.byteCounter > 0) ? Self.WRITE_HEADER : Self.WRITE_HEADER_CRC)
                    if (usingFloppy() || liveState.byteCounter == 0) {
                        host.hdcDMAInProgress(false)
                        host.hdcDMARequest(false)
                    }
                    if (liveState.byteCounter > 0) {
                        host.hdcDMARequest(true)
                    } else {
                        liveState.byteCounter = 2
                    }
                }

            case Self.WRITE_HEADER_CRC:
                if (liveState.byteCounter > 0) {
                    let crct = UInt8(liveState.crc >> 8)
                    liveState.byteCounter -= 1
                    writeOnTrack(encode(crct), 1, Self.WRITE_HEADER_CRC)
                } else {
                    liveState.state = Self.WRITE_GAP2
                }

            case Self.WRITE_GAP2:
                writeOnTrack(encode(fmMode() ? 0xff : 0x4e), gap2Size, Self.WRITE_DAM_SYNC)

            case Self.WRITE_GAP3:
                sectorCount -= 1
                writeOnTrack(encode(fmMode() ? 0xff : 0x4e), gap3Size, (sectorCount > 0) ? Self.WRITE_IDAM_SYNC : Self.WRITE_GAP4)

            case Self.WRITE_GAP4:
                // Write bytes up to the end of the track
                waitLine(Self.INDEX_LINE, asserted: true, Self.TRACKDONE, true)
                if (lastLiveState != Self.WRITE_GAP4) {
                    lastLiveState = Self.WRITE_GAP4
                }
                writeOnTrack(encode(fmMode() ? 0xff : 0x4e), 1, Self.WRITE_GAP4)

            case Self.READ_TRACK:
                liveState.state = Self.READ_TRACK_ID

            case Self.READ_TRACK_ID:
                // Search for the next ID
                liveState.state = Self.SEARCH_IDAM
                setBits(&registerR[Self.INT_STATUS], Self.ST_OVRUN, true)
                host.hdcDMARequest(true)

            case Self.READ_TRACK_ID_DONE:
                if ((registerR[Self.INT_STATUS] & Self.ST_OVRUN) != 0) {
                    setBits(&registerR[Self.INT_STATUS], Self.TC_DATAERR, true)
                    liveState.state = Self.IDLE
                    return
                }
                host.hdcDMAInProgress(true)
                // Write the header via DMA
                if (!fmMode() && isHDC9234) {
                    host.hdcDMAWrite(registerR[Self.CURRENT_IDENT])
                }
                for i in 0...(headerLength() - 2) {
                    host.hdcDMAWrite(registerR[registerNumber(i)])
                }
                host.hdcDMAInProgress(false)
                host.hdcDMARequest(false)
                // Continue with reading the sector data
                liveState.state = Self.SEARCH_DAM

            case Self.READ_TRACK_BYTE:
                if (readOneBit(limit)) {
                    return
                }
                if ((liveState.bitCounter & 15) == 0) {
                    waitForRealtime(Self.READ_TRACK_NEXT_BYTE)
                    return
                }

            case Self.READ_TRACK_NEXT_BYTE:
                liveState.state = Self.READ_TRACK_BYTE
                liveState.repeatCount -= 1
                if (liveState.repeatCount == 0) {
                    liveState.state = liveState.returnState
                    checkpoint()
                }

            case Self.WRITE_TRACK_BYTE:
                if (writeOneBit(limit)) {
                    return
                }
                if (liveState.bitCounter == 0) {
                    // All bits written; get the next byte into the shift register
                    waitForRealtime(Self.WRITE_TRACK_NEXT_BYTE)
                    return
                }

            case Self.WRITE_TRACK_NEXT_BYTE:
                liveState.state = Self.WRITE_TRACK_BYTE
                liveState.repeatCount -= 1
                if (liveState.repeatCount == 0) {
                    liveState.state = liveState.returnState
                    checkpoint()
                } else {
                    encodeAgain()
                }

            case Self.NO_DMA_ACK:
                setBits(&registerR[Self.INT_STATUS], Self.TC_DATAERR, true)
                pll.stopWriting(floppy, liveState.time)
                liveState.state = Self.IDLE
                return

            default:
                lastLiveState = liveState.state
                return
            }
        }
    }

    /// The live state machine for hard disks, working on whole encoded words.
    private func liveRunHDUntil(_ limitIn: EmuTime) {
        var limit = limitIn
        var slot = 0

        if (liveState.state == Self.IDLE || liveState.nextState != -1) {
            return
        }

        if (limit.isNever), let harddisk = harddisk {
            limit = harddisk.trackEndTime()
        }

        while (true) {
            switch (liveState.state) {
            case Self.SEARCH_IDAM:
                if (lastLiveState != Self.SEARCH_IDAM) {
                    lastLiveState = liveState.state
                }
                setBits(&registerR[Self.CHIP_STATUS], Self.CS_SYNCERR, false)

                if (readFromMFMHD(limit)) {
                    return
                }

                if (liveState.bitCountTotal > 33792 * 16) {
                    if (substate == Self.VERIFY3) {
                        waitForRealtime(Self.VERIFY_FAILED)
                    } else {
                        waitForRealtime(Self.SEARCH_IDAM_FAILED)
                    }
                    return
                }

                if (foundMark(Self.SEARCH_IDAM)) {
                    presetCRC(&liveState, 0xa1)
                    liveState.dataSeparatorPhase = false
                    liveState.bitCounter = 0
                    liveState.state = Self.READ_IDENT
                }

            case Self.SEARCH_IDAM_FAILED:
                setBits(&registerR[Self.CHIP_STATUS], Self.CS_SYNCERR, true)
                liveState.state = Self.IDLE
                return

            case Self.VERIFY_FAILED:
                setBits(&registerR[Self.CHIP_STATUS], Self.CS_COMPERR, true)
                liveState.state = Self.IDLE
                return

            case Self.READ_IDENT:
                if (readFromMFMHD(limit)) {
                    return
                }
                // Repeat until we have collected 16 bits
                if ((liveState.bitCounter & 15) != 0) {
                    break
                }

                // Ident bytes are 111111xx
                if ((liveState.dataReg & 0xfc) != 0xfc) {
                    liveState.state = Self.SEARCH_IDAM
                } else {
                    registerR[Self.CURRENT_IDENT] = liveState.dataReg
                    liveState.state = Self.READ_ID_FIELDS_INTO_REGS
                    slot = 0
                }

            case Self.READ_ID_FIELDS_INTO_REGS:
                if (lastLiveState != Self.READ_ID_FIELDS_INTO_REGS) {
                    lastLiveState = liveState.state
                }
                if (readFromMFMHD(limit)) {
                    return
                }
                if ((liveState.bitCounter & 15) != 0) {
                    break
                }

                registerR[registerNumber(slot)] = liveState.dataReg
                slot += 1
                if (slot > headerLength()) {
                    // We successfully read the ID fields; let's wait for the machine time to catch up.
                    if (readingTrack()) {
                        waitForRealtime(Self.READ_TRACK_ID_DONE)
                    } else {
                        waitForRealtime(Self.IDLE)
                    }
                    return
                }

            case Self.SEARCH_DAM:
                if (lastLiveState != Self.SEARCH_DAM) {
                    lastLiveState = liveState.state
                }
                setBits(&registerR[Self.CHIP_STATUS], Self.CS_DELDATA, false)

                if (readFromMFMHD(limit)) {
                    return
                }

                if (liveState.bitCounter > 30 * 16) {
                    waitForRealtime(Self.SEARCH_DAM_FAILED)
                    return
                }

                if (foundMark(Self.SEARCH_DAM)) {
                    presetCRC(&liveState, 0xa1)
                    liveState.dataSeparatorPhase = false
                    liveState.bitCounter = 0
                    liveState.state = Self.READ_DATADEL_FLAG
                }

            case Self.READ_DATADEL_FLAG:
                if (readFromMFMHD(limit)) {
                    return
                }
                if ((liveState.bitCounter & 15) != 0) {
                    break
                }

                if (liveState.dataReg == 0xf8) {
                    setBits(&registerR[Self.CHIP_STATUS], Self.CS_DELDATA, true)
                } else if (liveState.dataReg != 0xfb) {
                    waitForRealtime(Self.SEARCH_DAM_FAILED)
                    return
                }
                liveState.bitCounter = 0
                liveState.state = Self.READ_SECTOR_DATA

            case Self.SEARCH_DAM_FAILED:
                liveState.state = Self.IDLE
                return

            case Self.READ_SECTOR_DATA:
                if (lastLiveState != Self.READ_SECTOR_DATA) {
                    lastLiveState = liveState.state
                }
                if (readFromMFMHD(limit)) {
                    return
                }

                // Request bus release at the first bit of each byte (floppy) or the first byte (HD)
                if (!readingTrack() && transferEnabled && (liveState.bitCounter == 1 || liveState.bitCounter == 16)) {
                    setBits(&registerR[Self.INT_STATUS], Self.ST_OVRUN, true)
                    host.hdcDMARequest(true)
                }

                // Repeat until we have collected 16 bits
                if ((liveState.bitCounter & 15) != 0) {
                    break
                }

                slot = (liveState.bitCounter >> 4) - 1
                if (slot < sectorSizeOfCurrent()) {
                    // For the first byte, allow for the DMA acknowledge to be set.
                    if (slot == 0) {
                        waitForRealtime(Self.READ_SECTOR_DATA_CONT)
                        return
                    }
                    liveState.state = Self.READ_SECTOR_DATA_CONT
                } else if (slot < sectorSizeOfCurrent() + 2) {
                    // CRC
                    if (slot == sectorSizeOfCurrent() + 1) {
                        host.hdcDMAInProgress(false)
                        host.hdcDMARequest(false)
                        checkpoint()
                        if (readingTrack()) {
                            waitForRealtime(Self.READ_TRACK_ID)
                        } else {
                            waitForRealtime(Self.IDLE)
                        }
                        return
                    }
                }

            case Self.READ_SECTOR_DATA_CONT:
                // Did the system CPU acknowledge the DMA request?
                if ((registerR[Self.INT_STATUS] & Self.ST_OVRUN) != 0) {
                    // No; overrun
                    setBits(&registerR[Self.INT_STATUS], Self.TC_DATAERR, true)
                    liveState.state = Self.IDLE
                    return
                }

                if (transferEnabled) {
                    registerR[Self.DATA] = liveState.dataReg
                    registerW[Self.DATA] = liveState.dataReg
                    if (liveState.bitCounter == 1 || liveState.bitCounter == 16) {
                        host.hdcDMAInProgress(true)
                    }
                    host.hdcDMAWrite(registerR[Self.DATA])
                }
                liveState.state = Self.READ_SECTOR_DATA

            case Self.READ_TRACK_BYTE:
                if (readFromMFMHD(limit)) {
                    return
                }
                if ((liveState.bitCounter & 15) == 0) {
                    waitForRealtime(Self.READ_TRACK_NEXT_BYTE)
                    return
                }

            case Self.READ_TRACK_NEXT_BYTE:
                liveState.state = Self.READ_TRACK_BYTE
                liveState.repeatCount -= 1
                if (liveState.repeatCount == 0) {
                    liveState.state = liveState.returnState
                    checkpoint()
                }

            case Self.WRITE_TRACK_BYTE:
                if (writeToMFMHD(limit)) {
                    return
                }
                if (liveState.bitCounter == 0) {
                    // All bits written; get the next byte into the shift register
                    waitForRealtime(Self.WRITE_TRACK_NEXT_BYTE)
                    return
                }

            case Self.WRITE_TRACK_NEXT_BYTE:
                liveState.state = Self.WRITE_TRACK_BYTE
                liveState.repeatCount -= 1
                if (liveState.repeatCount == 0) {
                    liveState.state = liveState.returnState
                    checkpoint()
                } else {
                    encodeAgain()
                }

            case Self.WRITE_DAM_AND_SECTOR:
                // 1. Skip GAP2
                skipOnTrack(gap2Size, Self.WRITE_DAM_SYNC)

            case Self.WRITE_DAM_SYNC:
                // Reset the overrun flag
                setBits(&registerR[Self.INT_STATUS], Self.ST_OVRUN, false)
                // 2. Write the sync bytes
                writeOnTrack(encodeHD(0x00), syncSize, Self.WRITE_A1)

            case Self.WRITE_A1:
                // 3. Write the A1 mark
                writeOnTrack(encodeA1HD(), 1, Self.WRITE_DATAMARK)

            case Self.WRITE_DATAMARK:
                presetCRC(&liveState, 0xa1)
                writeOnTrack(encodeHD(deleted ? 0xf8 : 0xfb), 1, Self.WRITE_SECDATA)
                liveState.byteCounter = sectorSizeOfCurrent()
                if (substate == Self.DATA_TRANSFER_WRITE) {
                    // Set the overrun flag; it is reset by dmaack
                    setBits(&registerR[Self.INT_STATUS], Self.ST_OVRUN, true)
                    host.hdcDMARequest(true)
                }

            case Self.WRITE_SECDATA:
                if (substate == Self.DATA_TRANSFER_WRITE) {
                    if ((registerR[Self.INT_STATUS] & Self.ST_OVRUN) != 0) {
                        liveState.state = Self.NO_DMA_ACK
                    } else {
                        if (liveState.byteCounter == sectorSizeOfCurrent()) {
                            host.hdcDMAInProgress(true)
                        }
                        registerR[Self.DATA] = host.hdcDMARead()
                        registerW[Self.DATA] = registerR[Self.DATA]
                        if (liveState.byteCounter == 0) {
                            host.hdcDMAInProgress(false)
                            host.hdcDMARequest(false)
                        }

                        if (liveState.byteCounter > 0) {
                            liveState.byteCounter -= 1
                            writeOnTrack(encodeHD(registerR[Self.DATA]), 1, Self.WRITE_SECDATA)
                        } else {
                            liveState.state = Self.WRITE_DATA_CRC
                            liveState.byteCounter = 2
                        }
                    }
                } else {
                    // Formatting: fill the sector with 0xe5
                    writeOnTrack(encodeHD(0xe5), sectorSize, Self.WRITE_DATA_CRC)
                    liveState.byteCounter = 2
                }

            case Self.WRITE_DATA_CRC:
                if (liveState.byteCounter > 0) {
                    // Write the CRC
                    liveState.byteCounter -= 1
                    writeOnTrack(encodeHD(UInt8(liveState.crc >> 8)), 1, Self.WRITE_DATA_CRC)
                } else {
                    // Write a filler byte so that the last CRC bit is saved correctly
                    writeOnTrack(encodeHD(0x4e), 1, Self.WRITE_DONE)
                }

            case Self.WRITE_DONE:
                if (substate == Self.DATA_TRANSFER_WRITE) {
                    liveState.state = Self.IDLE
                    return
                }
                liveState.state = Self.WRITE_GAP3

            case Self.READ_TRACK:
                liveState.state = Self.READ_TRACK_ID

            case Self.READ_TRACK_ID:
                // Search for the next ID
                liveState.state = Self.SEARCH_IDAM
                setBits(&registerR[Self.INT_STATUS], Self.ST_OVRUN, true)
                host.hdcDMARequest(true)

            case Self.READ_TRACK_ID_DONE:
                if ((registerR[Self.INT_STATUS] & Self.ST_OVRUN) != 0) {
                    setBits(&registerR[Self.INT_STATUS], Self.TC_DATAERR, true)
                    liveState.state = Self.IDLE
                    return
                }
                host.hdcDMAInProgress(true)
                // Write the header via DMA
                if (isHDC9234) {
                    host.hdcDMAWrite(registerR[Self.CURRENT_IDENT])
                }
                for i in 0...(headerLength() - 2) {
                    host.hdcDMAWrite(registerR[registerNumber(i)])
                }
                // Continue with reading the sector data
                liveState.state = Self.SEARCH_DAM
                waitLine(Self.INDEX_LINE, asserted: true, Self.TRACKDONE, true)

            case Self.FORMAT_TRACK:
                // Hard disks have no gap 0 or index address mark
                liveState.state = Self.WRITE_GAP1

            case Self.WRITE_GAP1:
                writeOnTrack(encodeHD(0x4e), gap1Size, Self.WRITE_IDAM_SYNC)

            case Self.WRITE_IDAM_SYNC:
                writeOnTrack(encodeHD(0x00), syncSize, Self.WRITE_IDAM)

            case Self.WRITE_IDAM:
                // Set the overrun flag; it is reset by dmaack
                setBits(&registerR[Self.INT_STATUS], Self.ST_OVRUN, true)
                host.hdcDMARequest(true)
                presetCRC(&liveState, 0)
                writeOnTrack(encodeA1HD(), 1, isHDC9234 ? Self.WRITE_HEADER : Self.WRITE_IDENT)
                liveState.byteCounter = 5
                if (selectedDriveType == Self.TYPE_AT) {
                    liveState.byteCounter -= 1
                }

            case Self.WRITE_IDENT:
                writeOnTrack(encodeHD(0xfe), 1, Self.WRITE_HEADER)
                if (selectedDriveType == Self.TYPE_ST) {
                    liveState.byteCounter -= 1
                }

            case Self.WRITE_HEADER:
                if ((registerR[Self.INT_STATUS] & Self.ST_OVRUN) != 0) {
                    liveState.state = Self.NO_DMA_ACK
                } else {
                    host.hdcDMAInProgress(true)
                    liveState.byteCounter -= 1
                    let headbyte = host.hdcDMARead()
                    writeOnTrack(encodeHD(headbyte), 1, (liveState.byteCounter > 0) ? Self.WRITE_HEADER : Self.WRITE_HEADER_CRC)
                    if (liveState.byteCounter == 0) {
                        host.hdcDMAInProgress(false)
                        host.hdcDMARequest(false)
                        liveState.byteCounter = 2
                    }
                }

            case Self.WRITE_HEADER_CRC:
                if (liveState.byteCounter > 0) {
                    let crct = UInt8(liveState.crc >> 8)
                    liveState.byteCounter -= 1
                    writeOnTrack(encodeHD(crct), 1, Self.WRITE_HEADER_CRC)
                } else {
                    liveState.state = Self.WRITE_GAP2
                }

            case Self.WRITE_GAP2:
                writeOnTrack(encodeHD(0x4e), gap2Size, Self.WRITE_DAM_SYNC)

            case Self.WRITE_GAP3:
                sectorCount -= 1
                writeOnTrack(encodeHD(0x4e), gap3Size, (sectorCount > 0) ? Self.WRITE_IDAM_SYNC : Self.WRITE_GAP4)

            case Self.WRITE_GAP4:
                // Write bytes up to the end of the track
                waitLine(Self.INDEX_LINE, asserted: true, Self.TRACKDONE, true)
                if (lastLiveState != Self.WRITE_GAP4) {
                    lastLiveState = Self.WRITE_GAP4
                }
                writeOnTrack(encodeHD(0x4e), 1, Self.WRITE_GAP4)

            default:
                // MAME breaks out of the switch and loops here forever; stop the live run instead
                liveState.state = Self.IDLE
                return
            }
        }
    }

    /// Synchronize the live position on the track with the real time.
    private func liveSync() {
        if (!liveState.time.isNever) {
            if (liveState.time > scheduler.now) {
                // We are ahead; roll back to the last checkpoint and replay up to now
                rollback()
                if (usingFloppy()) {
                    liveRunUntil(scheduler.now)
                    pll.commit(floppy, liveState.time)
                } else {
                    liveRunHDUntil(scheduler.now)
                }
            } else {
                if (usingFloppy()) {
                    pll.commit(floppy, liveState.time)
                }
                if (liveState.nextState != -1) {
                    liveState.state = liveState.nextState
                }
                if (liveState.state == Self.IDLE) {
                    if (usingFloppy()) {
                        pll.stopWriting(floppy, liveState.time)
                    }
                    liveState.time = .never
                }
            }
            liveState.nextState = -1
            checkpoint()
        }
    }

    private func liveAbort() {
        if (!liveState.time.isNever && liveState.time > scheduler.now) {
            rollback()
            liveRunUntil(scheduler.now)
        }
        if (usingFloppy()) {
            pll.stopWriting(floppy, liveState.time)
        }
        liveState.time = .never
        liveState.state = Self.IDLE
        liveState.nextState = -1
    }

    private func writeOnTrack(_ encoded: UInt16, _ repeatCount: Int, _ nextState: Int) {
        liveState.repeatCount = repeatCount
        liveState.state = Self.WRITE_TRACK_BYTE
        liveState.returnState = nextState
        encodeRaw(encoded)
    }

    private func skipOnTrack(_ repeatCount: Int, _ nextState: Int) {
        liveState.bitCounter = 0
        liveState.repeatCount = repeatCount
        liveState.state = Self.READ_TRACK_BYTE
        liveState.returnState = nextState
    }

    private func rollback() {
        liveState = checkpointState
        pll = checkpointPLL
    }

    /// Wait for real time to catch up. This way we pretend that the last operation actually
    /// needed the real time.
    private func waitForRealtime(_ state: Int) {
        liveState.nextState = state
        timer.adjust(liveState.time - scheduler.now)
    }

    /// Read the next bit from the disk. Return true: the bit lies after the limit.
    @inline(__always)
    private func readOneBit(_ limit: EmuTime) -> Bool {
        let bit = pll.getNextBit(&liveState.time, floppy, limit)
        if (bit < 0) {
            return true
        }

        liveState.shiftReg = (liveState.shiftReg << 1) | UInt16(bit)
        liveState.bitCounter += 1
        liveState.bitCountTotal += 1

        if (liveState.dataSeparatorPhase) {
            liveState.dataReg = (liveState.dataReg << 1) | UInt8(bit)
            if (((liveState.crc ^ (bit != 0 ? 0x8000 : 0x0000)) & 0x8000) != 0) {
                liveState.crc = (liveState.crc << 1) ^ 0x1021
            } else {
                liveState.crc = liveState.crc << 1
            }
        }
        liveState.dataSeparatorPhase = !liveState.dataSeparatorPhase
        return false
    }

    private func writeOneBit(_ limit: EmuTime) -> Bool {
        let bit = (liveState.shiftReg & 0x8000) != 0
        let overLimit = pll.writeNextBit(bit, &liveState.time, floppy, limit)
        if (overLimit) {
            return true
        }

        // We are writing the data bits (odd positions) into the CRC
        if ((liveState.bitCounter & 1) != 0) {
            if (((liveState.crc ^ (bit ? 0x8000 : 0x0000)) & 0x8000) != 0) {
                liveState.crc = (liveState.crc << 1) ^ 0x1021
            } else {
                liveState.crc = liveState.crc << 1
            }
        }
        liveState.shiftReg = liveState.shiftReg << 1
        liveState.bitCounter -= 1
        return false
    }

    /// Encode the given byte for floppy recording (FM or MFM).
    private func encode(_ byte: UInt8) -> UInt16 {
        var raw: UInt16 = 0
        var checkPos: UInt8 = 0x80
        liveState.dataReg = byte

        if (fmMode()) {
            for _ in 0..<8 {
                raw = (raw << 2) | (((byte & checkPos) != 0) ? 0x03 : 0x02)
                checkPos >>= 1
            }
        } else {
            var lastBitSet = liveState.lastDataBit
            for _ in 0..<8 {
                let bitSet = (byte & checkPos) != 0
                raw <<= 2
                if (bitSet) {
                    raw |= 1
                } else if (!lastBitSet) {
                    raw |= 2
                }
                lastBitSet = bitSet
                checkPos >>= 1
            }
        }
        return raw
    }

    private func encodeAgain() {
        encodeRaw(liveState.shiftRegSave)
    }

    private func encodeRaw(_ raw: UInt16) {
        liveState.bitCounter = 16
        liveState.shiftReg = raw
        liveState.shiftRegSave = raw
        liveState.lastDataBit = (raw & 1) != 0
        checkpoint()
    }

    private func pllReset(_ when: EmuTime, _ output: Bool) {
        pll.reset(when)
        if (output) {
            if (fmMode()) {
                pll.setClock(4000)
            } else {
                pll.setClock((selectedDriveType == Self.TYPE_FLOPPY5) ? 2000 : 1000)
            }
        } else {
            pll.setClock(EmuTime(8000 >> Int(~clockDivider & 0x03)))
        }
    }

    private func checkpoint() {
        if (usingFloppy()) {
            pll.commit(floppy, liveState.time)
            checkpointPLL = pll
        }
        checkpointState = liveState
    }

    /// Read the next word (or bit) from the hard disk. Return true: the data lies after the limit.
    private func readFromMFMHD(_ limit: EmuTime) -> Bool {
        var data: UInt16 = 0
        var offlimit = false

        if let harddisk = harddisk {
            offlimit = harddisk.read(&liveState.time, limit, &data)
        }
        if (offlimit) {
            return true
        }

        if (hdEncoding == .mfmBits) {
            // We get 1 bit
            liveState.shiftReg = (liveState.shiftReg << 1) | data
            liveState.bitCounter += 1
            liveState.bitCountTotal += 1
            if (liveState.dataSeparatorPhase) {
                liveState.dataReg = (liveState.dataReg << 1) | UInt8(data & 1)
                if (((liveState.crc ^ (data != 0 ? 0x8000 : 0x0000)) & 0x8000) != 0) {
                    liveState.crc = (liveState.crc << 1) ^ 0x1021
                } else {
                    liveState.crc = liveState.crc << 1
                }
            }
            liveState.dataSeparatorPhase = !liveState.dataSeparatorPhase
        } else {
            // We get a whole word
            var separated = data
            liveState.shiftReg = data
            if (hdEncoding == .mfmByte) {
                // Separate clock and data bits
                separated = 0
                var d = data
                for _ in 0..<8 {
                    separated <<= 1
                    if ((d & 0x8000) != 0) { separated |= 0x0100 }
                    d <<= 1
                    if ((d & 0x8000) != 0) { separated |= 0x0001 }
                    d <<= 1
                }
            }
            liveState.clockReg = UInt8((separated >> 8) & 0xff)
            liveState.dataReg = UInt8(separated & 0xff)
            liveState.bitCounter += 16
            liveState.bitCountTotal += 16
            liveState.crc = ccittCRC16One(liveState.crc, liveState.dataReg)
            liveState.dataSeparatorPhase = false
        }
        return false
    }

    private func writeToMFMHD(_ limit: EmuTime) -> Bool {
        let data: UInt16
        let count: Int
        var offlimit = false

        if (hdEncoding == .mfmBits) {
            data = ((liveState.shiftReg & 0x8000) == 0) ? 0 : 1
            count = 1
        } else {
            data = liveState.shiftReg
            count = 16
        }

        if let harddisk = harddisk {
            offlimit = harddisk.write(&liveState.time, limit, data, wpcom: precompensation != 0, reducedWC: reducedWriteCurrent)
        }
        if (offlimit) {
            return true
        }

        liveState.bitCounter -= count

        if ((liveState.bitCounter & 1) == 0) {
            if (hdEncoding == .mfmBits) {
                if (((liveState.crc ^ ((data == 0) ? 0x8000 : 0x0000)) & 0x8000) != 0) {
                    liveState.crc = (liveState.crc << 1) ^ 0x1021
                } else {
                    liveState.crc = liveState.crc << 1
                }
            } else {
                liveState.crc = ccittCRC16One(liveState.crc, liveState.dataReg)
            }
        }
        liveState.shiftReg = count >= 16 ? 0 : (liveState.shiftReg << UInt16(count))
        return false
    }

    /// Encode the given byte for hard disk recording.
    private func encodeHD(_ byte: UInt8) -> UInt16 {
        var cells: UInt16 = 0
        var checkPos: UInt8 = 0x80
        var lastBitSet = liveState.lastDataBit

        var databit: UInt16 = (hdEncoding == .separated) ? 0x0080 : 0x4000
        let shift: UInt16 = (hdEncoding == .separated) ? 1 : 2
        var clockbit: UInt16 = 0x8000

        if (hdEncoding != .separatedSimple) {
            for _ in 0..<8 {
                let bitSet = (byte & checkPos) != 0
                if (bitSet) {
                    cells |= databit
                } else {
                    cells |= (lastBitSet ? 0x0000 : clockbit)
                }
                databit >>= shift
                clockbit >>= shift
                lastBitSet = bitSet
                checkPos >>= 1
            }
        } else {
            cells = UInt16(byte)
        }
        liveState.dataReg = byte
        return cells
    }

    private func encodeA1HD() -> UInt16 {
        var cells: UInt16 = 0
        switch (hdEncoding) {
        case .mfmBits, .mfmByte:
            cells = 0x4489
        case .separated:
            cells = 0x0aa1
        case .separatedSimple:
            cells = 0xffa1
        }
        liveState.lastDataBit = true
        liveState.dataReg = 0xa1
        liveState.bitCounter = 16
        return cells
    }


    // MARK: Register access

    /// Read a byte of data from the controller. The address (offset) encodes the C/D* line.
    func read(_ offset: Int) -> UInt8 {
        let reply: UInt8
        if ((offset & 1) == 0) {
            // Data register
            reply = registerR[registerPointer]
            // Autoincrement until DATA is reached.
            if (registerPointer < Self.DATA) {
                registerPointer += 1
            }
        } else {
            // Status register
            reply = registerR[Self.INT_STATUS]
            // "The interrupt pin is reset to its inactive state when the UDC interrupt status
            // register is read." [1] (p.3)
            setInterrupt(false)
            // Clear the bits due to interrupt status register read.
            registerR[Self.INT_STATUS] &= ~(Self.ST_INTPEND | Self.ST_RDYCHNG)
        }
        return reply
    }

    /// Reads a register without side effects, for the debugger.
    func peek(_ offset: Int) -> UInt8 {
        return ((offset & 1) == 0) ? registerR[registerPointer] : registerR[Self.INT_STATUS]
    }

    /// Write a byte to the controller. The address (offset) encodes the C/D* line.
    func write(_ offset: Int, _ data: UInt8) {
        if ((offset & 1) == 0) {
            // Writing data to registers; commit after REGISTER_COMMIT ns
            if (executing) {
                // Error - previous command not completed; register access ignored
            } else {
                regvalue = data
                waitTime(cmdTimer, Self.REGISTER_COMMIT, Self.REGISTER_ACCESS)
            }
        } else {
            if (executing) {
                // Error - previous command not completed; new command ignored
            } else {
                registerW[Self.COMMAND] = data
                waitTime(cmdTimer, Self.COMMAND_COMMIT, Self.COMMAND_INIT)
            }
        }
    }

    /// When the commit period has passed, process the command or register access
    private func processCommand() {
        if (substate == Self.REGISTER_ACCESS) {
            // Writing data to registers
            registerW[registerPointer] = regvalue

            // The DMA registers and the sector register for read and write are identical, so in
            // that case we copy the contents
            if (registerPointer < Self.DESIRED_HEAD) {
                registerR[registerPointer] = regvalue
            }

            // Autoincrement until DATA is reached.
            if (registerPointer < Self.DATA) {
                registerPointer += 1
            }
        } else {
            // Reset DONE and BAD_SECTOR [1], p.7
            setBits(&registerR[Self.INT_STATUS], Self.ST_DONE | Self.ST_BADSECT, false)

            // Reset interrupt line (not explicitly mentioned in spec, but seems reasonable
            setInterrupt(false)

            // Clear Interrupt Pending and Ready Change
            setBits(&registerR[Self.INT_STATUS], Self.ST_INTPEND | Self.ST_RDYCHNG, false)

            for entry in Self.commandTable where (registerW[Self.COMMAND] & entry.mask) == entry.baseval {
                stopAfterIndex = false
                waitForIndex = false
                substate = Self.UNDEF
                executing = true
                command = entry.command
                if let logger = commandLogger, entry.command != .setRegisterPointer {
                    logger(describeCommand(entry.command), false)
                }
                runCommand(entry.command)
                break
            }
        }
        auxbusOut()
    }

    private func reenterCommandProcessing() {
        // Do we have a live run on the track?
        if (liveState.state != Self.IDLE) {
            // Continue with it
            liveRun()
            if (liveState.state != Self.IDLE) {
                return
            }
        }

        // We're here when there is no live_run anymore
        // Where were we last time?
        // Take care not to restart commands because of the index callback
        if (executing && substate != Self.UNDEF), let command = command {
            runCommand(command)
        }
        auxbusOut()
    }

    /// Set the command done flag, and the interrupt line if enabled.
    private func setCommandDone(_ flags: UInt8?) {
        // Do another output, then set the flag
        auxbusOut()
        setBits(&registerR[Self.INT_STATUS], Self.ST_DONE, true)

        if let flags = flags {
            setBits(&registerR[Self.INT_STATUS], Self.ST_TERMCOD, false)    // clear the previously set flags
            registerR[Self.INT_STATUS] |= flags
        }

        // [1], p. 6
        setInterrupt(true)

        if let logger = commandLogger, command != .setRegisterPointer {
            let (text, isError) = describeResult()
            logger(text, isError)
        }

        substate = Self.UNDEF
        executing = false
    }

    /// The command register's command, with the registers it uses.
    private func describeCommand(_ command: Command) -> String {
        let value = registerW[Self.COMMAND]
        let flags = String(format: ">%02X", value)
        let head = Int(registerW[Self.DESIRED_HEAD] & 0x0f)
        let cylinder = Int(registerW[Self.DESIRED_CYLINDER]) | (Int(registerW[Self.DESIRED_HEAD] & 0x70) << 4)
        let place = "cylinder \(cylinder) head \(head) sector \(registerW[Self.DESIRED_SECTOR])"
        let count = Int(registerW[Self.SECTOR_COUNT])
        switch (command) {
        case .resetController: return "Reset (\(flags))"
        case .driveDeselect: return "Drive Deselect (\(flags))"
        case .restoreDrive: return "Restore (\(flags))"
        case .stepDrive: return "Step (\(flags))"
        case .tapeBackup: return "Tape Backup (\(flags))"
        case .pollDrives: return "Poll Drives (\(flags))"
        case .driveSelect:
            let types = ["AT", "hard disk", "8\" floppy", "5.25\" floppy"]
            return "Drive Select \(value & 0x03), \(types[Int((value >> 2) & 0x03)]) (\(flags))"
        case .setRegisterPointer: return "Set Register Pointer \(value & 0x0f) (\(flags))"
        case .seekReadID: return "Seek/Read ID (\(flags))"
        case .readSectors:
            let kind = ((value & 0xfe) == 0x58) ? "Read Physical" : "Read Logical"
            return "\(kind) \(place), \(count) sector\(count == 1 ? "" : "s") (\(flags))"
        case .readTrack: return "Read Track \(head) (\(flags))"
        case .formatTrack: return "Format Track cylinder \(cylinder) head \(head), \(count) sectors (\(flags))"
        case .writeSectors:
            return "Write \(place), \(count) sector\(count == 1 ? "" : "s") (\(flags))"
        }
    }

    /// The interrupt and chip status at the end of a command.
    private func describeResult() -> (String, Bool) {
        let status = registerR[Self.INT_STATUS]
        let chip = registerR[Self.CHIP_STATUS]
        var parts: [String] = []
        switch (status & Self.ST_TERMCOD) {
        case Self.TC_RDIDERR: parts.append("ID not found")
        case Self.TC_VRFYERR: parts.append("verify error")
        case Self.TC_DATAERR: parts.append("data error")
        default: break
        }
        if ((status & Self.ST_OVRUN) != 0) { parts.append("overrun") }
        if ((status & Self.ST_BADSECT) != 0) { parts.append("bad sector") }
        // The chip status is left over from the last disk access; it means something only after one
        var showsChip = false
        switch (command) {
        case .seekReadID, .readSectors, .readTrack, .formatTrack, .writeSectors: showsChip = true
        default: break
        }
        // Successful reads leave chip status bits set, so they're explained only when the command failed
        if (showsChip && (status & Self.ST_TERMCOD) != 0) {
            if ((chip & Self.CS_CRCERR) != 0) { parts.append("CRC error") }
            if ((chip & Self.CS_DELDATA) != 0) { parts.append("deleted mark") }
            if ((chip & Self.CS_SYNCERR) != 0) { parts.append("sync error") }
            if ((chip & Self.CS_COMPERR) != 0) { parts.append("compare error") }
        }
        let isError = (status & (Self.ST_TERMCOD | Self.ST_OVRUN | Self.ST_BADSECT)) != 0
        let head = Int(registerR[Self.CURRENT_HEAD] & 0x0f)
        let cylinder = Int(registerR[Self.CURRENT_CYLINDER]) | (Int(registerR[Self.CURRENT_HEAD] & 0x70) << 4)
        let text = (showsChip ? String(format: "  done, status >%02X, chip >%02X", status, chip) : String(format: "  done, status >%02X", status)) + (parts.isEmpty ? "" : ": " + parts.joined(separator: ", ")) +
            ", at cylinder \(cylinder) head \(head) sector \(registerR[Self.CURRENT_SECTOR])"
        return (text, isError)
    }


    // MARK: Drive lines

    /// Auxiliary bus operation: the board latches the drive status for the controller.
    func auxbusIn(_ data: UInt8) {
        // Kill unwanted input via auxbus until we are initialized.
        if (!initialized) {
            return
        }

        let previndex = indexHole()
        let prevready = driveReady()
        let prevskcom = seekComplete()

        registerR[Self.DRIVE_STATUS] = data

        if (previndex != indexHole()) {
            indexHandler()
        }
        if (prevready != driveReady()) {
            readyHandler()
        }
        if (prevskcom != seekComplete()) {
            seekCompleteHandler()
        }
    }

    private func waitingForLine(_ line: Int, _ asserted: Bool) -> Bool {
        return eventLine == line && stateAfterLine != Self.UNDEF && lineLevelAsserted == asserted
    }

    private func waitingForOtherLine(_ line: Int) -> Bool {
        return stateAfterLine != Self.UNDEF && eventLine != line
    }

    /// Handles the transitions of the index line.
    private func indexHandler() {
        let level = indexHole()

        // Synchronize our position on the track
        liveSync()

        if (level) {
            if (waitForIndex) {
                stopAfterIndex = true
            }
        }

        // Are we waiting for the index line?
        if (waitingForLine(Self.INDEX_LINE, level)) {
            substate = stateAfterLine
            stateAfterLine = Self.UNDEF
            if (stopwrite) {
                if (usingFloppy()) {
                    pll.stopWriting(floppy, liveState.time)
                }
                liveState.state = Self.IDLE
            }
            reenterCommandProcessing()
        } else {
            // Live processing waits for INDEX
            // For harddisk we will continue processing on the falling edge
            if (!timedWait && !waitingForOtherLine(Self.INDEX_LINE) && (usingFloppy() || !level)) {
                reenterCommandProcessing()
            }
        }
    }

    private func readyHandler() {
        let level = driveReady()

        // Set the interrupt status flag
        setBits(&registerR[Self.INT_STATUS], Self.ST_RDYCHNG, true)

        // Synchronize our position on the track
        liveSync()

        // Raise an interrupt if desired
        if ((registerW[Self.INT_COMM_TERM] & Self.TC_INTRDCH) != 0) {
            setInterrupt(true)
        }

        if (waitingForLine(Self.READY_LINE, level)) {
            substate = stateAfterLine
            stateAfterLine = Self.UNDEF
            reenterCommandProcessing()
        }
    }

    private func seekCompleteHandler() {
        let level = seekComplete()

        // Synchronize our position on the track
        if (waitingForLine(Self.SEEKCOMP_LINE, level)) {
            liveSync()
            substate = stateAfterLine
            stateAfterLine = Self.UNDEF
            reenterCommandProcessing()
        }
    }

    private func auxbusOut() {
        // prepare output2
        setBits(&output2, Self.OUT2_DRVSEL3I, (output1 & Self.OUT1_DRVSEL3) == 0)

        output2 = (output2 & 0xb0) | UInt8(desiredHead())
        if (reducedWriteCurrent) {
            output2 |= Self.OUT2_REDWRT
        }

        if (output1 != output1Old || output2 != output2Old) {
            // Only propagate changes
            host.hdcAuxBusOut(Self.output1, output1)
            host.hdcAuxBusOut(Self.output2, output2)
            output1Old = output1
            output2Old = output2
        }
    }

    private func dmaAddressOut(_ addrub: UInt8, _ addrhb: UInt8, _ addrlb: UInt8) {
        host.hdcAuxBusOut(Self.outputDMAAddr, addrub)
        host.hdcAuxBusOut(Self.outputDMAAddr, addrhb)
        host.hdcAuxBusOut(Self.outputDMAAddr, addrlb)
    }

    /// Set the interrupt line. This is connected to the CPU via the board.
    private func setInterrupt(_ asserted: Bool) {
        if (asserted) {
            if ((registerR[Self.INT_STATUS] & Self.ST_INTPEND) == 0) {
                registerR[Self.INT_STATUS] |= Self.ST_INTPEND
                host.hdcInterrupt(true)
            }
        } else {
            if ((registerR[Self.INT_STATUS] & Self.ST_INTPEND) != 0) {
                host.hdcInterrupt(false)
            }
        }
    }

    /// DMA acknowledge line.
    func dmaack(_ asserted: Bool) {
        if (asserted) {
            setBits(&registerR[Self.INT_STATUS], Self.ST_OVRUN, false)
        }
    }

    func connectFloppyDrive(_ floppy: FloppyDrive?) {
        self.floppy = floppy
    }

    func connectHardDrive(_ harddisk: MFMHardDisk?) {
        self.harddisk = harddisk
        if let harddisk = harddisk {
            hdEncoding = harddisk.encoding
        }
    }

    /// Clock divider. This input line actually belongs to the data separator, which is a separate
    /// circuit on the board.
    func setClockDivider(_ line: Int, _ value: Int) {
        setBits(&clockDivider, (line == 0) ? 1 : 2, (value & 1) != 0)
    }

    /// This is reached when a timer has expired
    private func genTimerExpired() {
        liveSync()
        timedWait = false
        reenterCommandProcessing()
    }

    private func comTimerExpired() {
        liveSync()
        timedWait = false
        processCommand()
    }

    /// Reset the controller (RST* line)
    func reset(asserted: Bool) {
        if (asserted) {
            deviceReset()
        }
    }

    func deviceReset() {
        clockDivider = 0
        deleted = false
        executing = false
        eventLine = Self.UNDEF
        firstSectorFound = false
        floppy = nil
        harddisk = nil
        initialized = true
        lineLevelAsserted = false
        liveState.state = Self.IDLE
        liveState.time = .never
        logical = true
        bypass = false
        multiSector = false
        output1 = 0
        output2 = 0x80
        output1Old = 1
        output2Old = 0x81
        precompensation = 0
        reducedWriteCurrent = false
        regvalue = 0
        registerPointer = 0
        retrySave = 0
        seekCount = 0
        selectedDriveNumber = Self.NODRIVE
        selectedDriveType = 0
        stateAfterLine = Self.UNDEF
        stopAfterIndex = false
        substate = Self.UNDEF
        timedWait = false
        trackDelta = 0
        transferEnabled = true
        waitForIndex = false
        write = false

        for i in 0...11 {
            registerR[i] = 0
            registerW[i] = 0
        }

        setInterrupt(false)
        host.hdcDMAInProgress(false)
        host.hdcDMARequest(false)
    }
}


// MARK: - Saved state

extension HDC9234 {
    struct SavedState: Codable {
        fileprivate var registerPointer: Int
        fileprivate var registerW: [UInt8]
        fileprivate var registerR: [UInt8]
        fileprivate var output1: UInt8
        fileprivate var output1Old: UInt8
        fileprivate var output2: UInt8
        fileprivate var output2Old: UInt8
        fileprivate var regvalue: UInt8
        fileprivate var selectedDriveType: Int
        fileprivate var selectedDriveNumber: Int
        fileprivate var initialized: Bool
        fileprivate var lineLevelAsserted: Bool
        fileprivate var eventLine: Int
        fileprivate var stateAfterLine: Int
        fileprivate var timedWait: Bool
        fileprivate var liveState: LiveInfo
        fileprivate var checkpointState: LiveInfo
        fileprivate var lastLiveState: Int
        fileprivate var pll: FDCPLL
        fileprivate var checkpointPLL: FDCPLL
        fileprivate var clockDivider: UInt8
        fileprivate var hdEncoding: MFMHDEncoding
        fileprivate var substate: Int
        fileprivate var executing: Bool
        fileprivate var command: Command?
        fileprivate var trackDelta: Int
        fileprivate var retrySave: UInt8
        fileprivate var precompensation: Int
        fileprivate var multiSector: Bool
        fileprivate var waitForIndex: Bool
        fileprivate var stopAfterIndex: Bool
        fileprivate var transferEnabled: Bool
        fileprivate var write: Bool
        fileprivate var deleted: Bool
        fileprivate var reducedWriteCurrent: Bool
        fileprivate var seekCount: Int
        fileprivate var logical: Bool
        fileprivate var bypass: Bool
        fileprivate var stopwrite: Bool
        fileprivate var firstSectorFound: Bool
        fileprivate var sectorCount: Int
        fileprivate var sectorSize: Int
        fileprivate var gap0Size: Int
        fileprivate var gap1Size: Int
        fileprivate var gap2Size: Int
        fileprivate var gap3Size: Int
        fileprivate var syncSize: Int
        fileprivate var timer: EmulatedTimerState
        fileprivate var cmdTimer: EmulatedTimerState
    }

    var savedState: SavedState {
        SavedState(
                   registerPointer: registerPointer,
                   registerW: registerW,
                   registerR: registerR,
                   output1: output1,
                   output1Old: output1Old,
                   output2: output2,
                   output2Old: output2Old,
                   regvalue: regvalue,
                   selectedDriveType: selectedDriveType,
                   selectedDriveNumber: selectedDriveNumber,
                   initialized: initialized,
                   lineLevelAsserted: lineLevelAsserted,
                   eventLine: eventLine,
                   stateAfterLine: stateAfterLine,
                   timedWait: timedWait,
                   liveState: liveState,
                   checkpointState: checkpointState,
                   lastLiveState: lastLiveState,
                   pll: pll,
                   checkpointPLL: checkpointPLL,
                   clockDivider: clockDivider,
                   hdEncoding: hdEncoding,
                   substate: substate,
                   executing: executing,
                   command: command,
                   trackDelta: trackDelta,
                   retrySave: retrySave,
                   precompensation: precompensation,
                   multiSector: multiSector,
                   waitForIndex: waitForIndex,
                   stopAfterIndex: stopAfterIndex,
                   transferEnabled: transferEnabled,
                   write: write,
                   deleted: deleted,
                   reducedWriteCurrent: reducedWriteCurrent,
                   seekCount: seekCount,
                   logical: logical,
                   bypass: bypass,
                   stopwrite: stopwrite,
                   firstSectorFound: firstSectorFound,
                   sectorCount: sectorCount,
                   sectorSize: sectorSize,
                   gap0Size: gap0Size,
                   gap1Size: gap1Size,
                   gap2Size: gap2Size,
                   gap3Size: gap3Size,
                   syncSize: syncSize,
                   timer: timer.savedState,
                   cmdTimer: cmdTimer.savedState)
    }

    /// The card connects the selected drives again.
    func restore(_ state: SavedState) {
        registerPointer = state.registerPointer
        if (state.registerW.count == registerW.count) { registerW = state.registerW }
        if (state.registerR.count == registerR.count) { registerR = state.registerR }
        output1 = state.output1
        output1Old = state.output1Old
        output2 = state.output2
        output2Old = state.output2Old
        regvalue = state.regvalue
        selectedDriveType = state.selectedDriveType
        selectedDriveNumber = state.selectedDriveNumber
        initialized = state.initialized
        lineLevelAsserted = state.lineLevelAsserted
        eventLine = state.eventLine
        stateAfterLine = state.stateAfterLine
        timedWait = state.timedWait
        liveState = state.liveState
        checkpointState = state.checkpointState
        lastLiveState = state.lastLiveState
        pll = state.pll
        checkpointPLL = state.checkpointPLL
        clockDivider = state.clockDivider
        hdEncoding = state.hdEncoding
        substate = state.substate
        executing = state.executing
        command = state.command
        trackDelta = state.trackDelta
        retrySave = state.retrySave
        precompensation = state.precompensation
        multiSector = state.multiSector
        waitForIndex = state.waitForIndex
        stopAfterIndex = state.stopAfterIndex
        transferEnabled = state.transferEnabled
        write = state.write
        deleted = state.deleted
        reducedWriteCurrent = state.reducedWriteCurrent
        seekCount = state.seekCount
        logical = state.logical
        bypass = state.bypass
        stopwrite = state.stopwrite
        firstSectorFound = state.firstSectorFound
        sectorCount = state.sectorCount
        sectorSize = state.sectorSize
        gap0Size = state.gap0Size
        gap1Size = state.gap1Size
        gap2Size = state.gap2Size
        gap3Size = state.gap3Size
        syncSize = state.syncSize
        timer.restore(state.timer)
        cmdTimer.restore(state.cmdTimer)
    }
}
