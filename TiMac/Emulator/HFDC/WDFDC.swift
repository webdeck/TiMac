//
//  WDFDC.swift
//  TiMac
//
//  The Western Digital floppy disk controllers of the TI-99 disk cards: the FD1771 (TI Disk
//  Controller), WD2793 (CorComp DCC), WD1773 (CorComp FDC Rev A) and WD1770/WD1772 (Myarc DDCC-1).
//  Ported from MAME's devices/machine/wd_fdc.cpp (BSD-3-Clause, Olivier Galibert): the
//  wd_fdc_device_base state machines and live (bit-level) processing, with the analog PLL
//  (FD1771, WD2793) or the digital one (WD177x). Each chip's constructor flags are `Variant`'s.
//  MAME's structure and state names are kept so the two can be compared.
//

import Foundation


final class WDFDC {

    // MARK: States (MAME's enum, same order)

    enum State: Int, Codable {
        case idle
        case restore, seek, step, readSector, readTrack, readID, writeTrack, writeSector
        case spinup, spinupWait, spinupDone
        case settleWait, settleDone
        case writeProtectWait, writeProtectDone
        case dataLoadWait, dataLoadWaitDone
        case seekMove, seekWaitStepTime, seekWaitStepTimeDone
        case seekWaitStabilizationTime, seekWaitStabilizationTimeDone, seekDone
        case waitIndex, waitIndexDone
        case scanID, scanIDFailed
        case sectorRead, sectorWrite, trackDone
        case initialRestore, dummy
        // Live states
        case searchAddressMarkHeader, readHeaderBlockHeader, readDataBlockHeader
        case readIDBlockToLocal, readIDBlockToDMA, readIDBlockToDMAByte
        case searchAddressMarkData, searchAddressMarkDataFailed
        case readSectorData, readSectorDataByte
        case readTrackData, readTrackDataByte
        case writeTrackData, writeByte, writeByteDone
        case writeSectorPre, writeSectorPreByte
    }

    fileprivate enum PreviousType: Int, Codable { case none, crc1, crc2 }

    fileprivate struct LiveInfo {
        var tm: EmuTime = .never
        var state: State = .idle
        var nextState: State? = nil
        var shiftReg: UInt32 = 0
        var crc: UInt16 = 0
        var bitCounter = 0
        var byteCounter = 0
        var previousType: PreviousType = .none
        var dataSeparatorPhase = false
        var dataBitContext = false
        var dataReg: UInt8 = 0
        var idbuf: (UInt8, UInt8, UInt8, UInt8, UInt8, UInt8) = (0, 0, 0, 0, 0, 0)

        func shiftRegLow(_ bits: Int) -> UInt32 {
            return shiftReg & ((UInt32(1) << UInt32(bits)) - 1)
        }

        /// The data bits of the last 16 cells (MAME's bitswap<8>(shift_reg, 14, 12, ..., 0))
        var shiftRegData: UInt8 {
            var value: UInt8 = 0
            for bit in stride(from: 14, through: 0, by: -2) {
                value = (value << 1) | UInt8((shiftReg >> UInt32(bit)) & 1)
            }
            return value
        }

        func id(_ index: Int) -> UInt8 {
            switch (index) {
            case 0: return idbuf.0
            case 1: return idbuf.1
            case 2: return idbuf.2
            case 3: return idbuf.3
            case 4: return idbuf.4
            default: return idbuf.5
            }
        }

        mutating func setID(_ index: Int, _ value: UInt8) {
            switch (index) {
            case 0: idbuf.0 = value
            case 1: idbuf.1 = value
            case 2: idbuf.2 = value
            case 3: idbuf.3 = value
            case 4: idbuf.4 = value
            default: idbuf.5 = value
            }
        }
    }

    // Status bits
    static let sBusy: UInt8 = 0x01
    static let sDRQ: UInt8 = 0x02
    static let sIP: UInt8 = 0x02
    static let sTR00: UInt8 = 0x04
    static let sLost: UInt8 = 0x04
    static let sCRC: UInt8 = 0x08
    static let sRNF: UInt8 = 0x10
    static let sHLD: UInt8 = 0x20
    static let sDDM: UInt8 = 0x20
    static let sWP: UInt8 = 0x40
    static let sNRDY: UInt8 = 0x80

    // Interrupt conditions
    private static let iRDY = 0x01
    private static let iNRDY = 0x02
    private static let iIDX = 0x04
    private static let iIMM = 0x08

    static let sMON: UInt8 = 0x80       // WD1770, WD1772
    static let sSPIN: UInt8 = 0x20      // WD1770, WD1772

    // MARK: Chip configuration (MAME's device constructors)

    enum Variant: String, Codable {
        case fd1771, wd2793, wd1773, wd1770, wd1772

        var name: String { return rawValue.uppercased() }
    }

    let variant: Variant
    private let stepTimes: [Int]
    private let delayRegisterCommit: Int    // doubled in FM
    private let delayCommandCommit: Int
    private let disableMFM: Bool
    private let busInvertValue: UInt8
    private let sideCompare: Bool
    private let headControl: Bool
    private let hldTimeout: Int
    private let motorControl: Bool
    private let readyHooked: Bool
    private let spinupOnInterrupt: Bool
    private let extendedDDAM: Bool
    /// The WD177x's digital PLL and 4× slower command clock (MAME's wd_fdc_digital_device_base)
    private let isDigital: Bool
    /// Nanoseconds per input clock: 1000 for the 1 MHz FD1771 and WD2793, 125 for the 8 MHz WD177x
    private let clockPeriod: EmuTime
    private var clockRatio: Int { return isDigital ? 4 : 1 }
    private var settleTime: Int { return (variant == .wd1772) ? 30000 : 60000 }

    private static let fd179xStepTimes = [6000, 12000, 20000, 30000]
    private static let digitalStepTimes = [12000, 24000, 40000, 60000]

    // MARK: Lines out

    var intrqCallback: ((Bool) -> Void)? = nil
    var drqCallback: ((Bool) -> Void)? = nil
    var hldCallback: ((Bool) -> Void)? = nil
    /// The MON line (WD177x), active low: false turns the motors on
    var monCallback: ((Bool) -> Void)? = nil
    /// A data byte reached or left the drive (true for a read), for the activity lights
    var transferCallback: ((Bool) -> Void)? = nil

    // MARK: State

    private let scheduler: EmulatedScheduler
    private(set) var floppy: FloppyDrive? = nil

    /// Forced ready: the TI and CorComp cards tie READY to the motor monoflop
    var forceReady = false
    /// The card drives the motors from the MON line itself (Myarc DDCC-1)
    var disableMotorControl = false
    private var hlt = true      // assume tied to VCC
    /// Single density (FM) when true; the FD1771 has only FM
    private(set) var dden = true

    private var mainState: State = .idle
    private var subState: State = .idle
    private(set) var command: UInt8 = 0
    private(set) var status: UInt8 = 0
    /// Told each command as it starts and its status as it ends (text, is an error), for the Disk Explorer's log
    var commandLogger: ((String, Bool) -> Void)? = nil
    private(set) var track: UInt8 = 0
    private(set) var sector: UInt8 = 0
    private(set) var data: UInt8 = 0
    private var intrqCond = 0
    private var cmdBuffer = -1
    private var trackBuffer = -1
    private var sectorBuffer = -1
    private var counter = 0
    private var motorTimeout = 0
    private var sectorSize = 0
    private var statusType1 = true
    private var lastDir = 1
    private var mr = true
    private var delayInt = false
    private(set) var intrq = false
    private(set) var drq = false
    private(set) var hld = false

    private var curLive = LiveInfo()
    private var checkpointLive = LiveInfo()
    private var curPLL = FDCPLL()
    private var checkpointPLL = FDCPLL()
    private var curDPLL = WDDigitalPLL()
    private var checkpointDPLL = WDDigitalPLL()

    private var tGen: EmulatedTimer! = nil
    private var tCmd: EmulatedTimer! = nil
    private var tTrack: EmulatedTimer! = nil
    private var tSector: EmulatedTimer! = nil

    /// The ID field of the last sector header read, for the Disk Explorer
    var lastID: (cylinder: Int, head: Int, sector: Int) {
        return (Int(curLive.idbuf.0), Int(curLive.idbuf.1), Int(curLive.idbuf.2))
    }


    init(variant: Variant, clockPeriod: EmuTime, scheduler: EmulatedScheduler) {
        self.variant = variant
        self.clockPeriod = clockPeriod
        self.scheduler = scheduler
        switch (variant) {
        case .fd1771:
            stepTimes = [12000, 12000, 20000, 40000]
            delayRegisterCommit = 16 / 2
            delayCommandCommit = 20 / 2
            disableMFM = true
            busInvertValue = 0xff
            sideCompare = false
            headControl = true
            hldTimeout = 3
            motorControl = false
            readyHooked = true
            spinupOnInterrupt = true
            extendedDDAM = true
            isDigital = false
        case .wd2793:
            stepTimes = Self.fd179xStepTimes
            delayRegisterCommit = 16
            delayCommandCommit = 12
            disableMFM = false
            busInvertValue = 0x00
            sideCompare = true
            headControl = true
            hldTimeout = 15
            motorControl = false
            readyHooked = true
            spinupOnInterrupt = false
            extendedDDAM = false
            isDigital = false
        case .wd1773:
            stepTimes = Self.digitalStepTimes
            delayRegisterCommit = 16
            delayCommandCommit = 48
            disableMFM = false
            busInvertValue = 0x00
            sideCompare = true
            headControl = false
            hldTimeout = 0
            motorControl = false
            readyHooked = true
            spinupOnInterrupt = false
            extendedDDAM = false
            isDigital = true
        case .wd1770, .wd1772:
            stepTimes = (variant == .wd1772) ? [12000, 24000, 4000, 6000] : Self.digitalStepTimes
            delayRegisterCommit = 16
            delayCommandCommit = (variant == .wd1772) ? 48 : 36
            disableMFM = false
            busInvertValue = 0x00
            sideCompare = false
            headControl = false
            hldTimeout = 0
            motorControl = true
            readyHooked = false
            spinupOnInterrupt = (variant == .wd1772)
            extendedDDAM = false
            isDigital = true
        }
        dden = disableMFM
        tGen = scheduler.makeTimer { [unowned self] in self.genericTick() }
        tCmd = scheduler.makeTimer { [unowned self] in self.cmdWTick() }
        tTrack = scheduler.makeTimer { [unowned self] in self.trackWTick() }
        tSector = scheduler.makeTimer { [unowned self] in self.sectorWTick() }
    }

    private var now: EmuTime { return scheduler.now }


    // MARK: Reset

    func deviceReset() {
        softReset()
    }

    private func softReset() {
        if (mr) {
            mrW(false)
            mrW(true)
        }
    }

    /// Master reset, active low
    func mrW(_ state: Bool) {
        if (mr && !state) {
            command = 0x03
            mainState = .idle
            subState = .idle
            curLive.state = .idle
            sector = 0x01
            status = 0x00
            cmdBuffer = -1
            trackBuffer = -1
            sectorBuffer = -1
            counter = 0
            statusType1 = true
            lastDir = 1
            mr = false

            intrq = false
            intrqCallback?(intrq)
            drq = false
            drqCallback?(drq)
            if (headControl) {
                hld = false
                hldCallback?(hld)
            }

            monCallback?(true)  // clear the MON* line

            intrqCond = 0
            liveAbort()
        } else if (state && !mr) {
            // The WD1770/72 (supposedly) don't restore after a reset. The others restore once
            // everything else, the floppy included, is reset too.
            if (!motorControl) {
                status |= Self.sBusy
                subState = .initialRestore
                tGen.adjust(0)
            }
            mr = true
        }
    }

    func setFloppy(_ newFloppy: FloppyDrive?) {
        if (floppy === newFloppy) {
            return
        }
        // Deselecting a drive does not stop its motor
        floppy?.indexPulseCallback = nil
        floppy = newFloppy
        if (motorControl) {
            monCallback?((status & Self.sMON) == 0)
        }
        if let floppy = floppy {
            if (motorControl && !disableMotorControl) {
                floppy.monW((status & Self.sMON) != 0 ? 0 : 1)
            }
            floppy.indexPulseCallback = { [unowned self] drive, state in self.indexCallback(drive, state) }
        }
        // shortcut: no ready_callback, so no Force Interrupt on a ready change (I_RDY/I_NRDY); the
        // cards' DSRs don't use it. Port MAME's ready_callback if software needs it.
    }

    /// Density select: true for FM (single density). Chips without MFM ignore it.
    func ddenW(_ state: Bool) {
        if (!disableMFM) {
            dden = state
        }
    }

    func hltW(_ state: Bool) {
        hlt = state
    }


    // MARK: Timers

    private func genericTick() {
        liveSync()
        doGeneric()
        generalContinue()
    }

    private func cmdWTick() {
        liveSync()
        doCmdW()
        generalContinue()
    }

    private func trackWTick() {
        liveSync()
        doTrackW()
        generalContinue()
    }

    private func sectorWTick() {
        liveSync()
        doSectorW()
        generalContinue()
    }

    private func delayCycles(_ timer: EmulatedTimer, _ cycles: Int) {
        timer.adjust(EmuTime(cycles * clockRatio) * clockPeriod)
    }

    private func spinup() {
        if ((command & 0x08) != 0) {
            subState = .spinupDone
        } else {
            subState = .spinupWait
            counter = 0
        }

        status |= Self.sMON | Self.sSPIN

        monCallback?(false)
        if let floppy = floppy, !disableMotorControl {
            floppy.monW(0)
        }
    }


    // MARK: Commands

    private func commandEnd() {
        mainState = .idle
        subState = .idle
        motorTimeout = 0

        if ((status & Self.sBusy) != 0) {
            if (!tCmd.isEnabled) {
                status &= ~Self.sBusy
            }
            intrq = true
            intrqCallback?(intrq)
            if let logger = commandLogger {
                let (text, isError) = describeStatus()
                logger(text, isError)
            }
        }
    }

    /// The command register's command, with the registers it uses.
    private func describeCommand() -> String {
        let flags = String(format: ">%02X", command)
        switch (command & 0xf0) {
        case 0x00: return "Restore (\(flags))"
        case 0x10: return "Seek from track \(track) to \(data) (\(flags))"
        case 0x20, 0x30: return "Step (\(flags)), track \(track)"
        case 0x40, 0x50: return "Step In (\(flags)), track \(track)"
        case 0x60, 0x70: return "Step Out (\(flags)), track \(track)"
        case 0x80, 0x90:
            return "Read Sector\((command & 0x10) != 0 ? "s" : "") track \(track) sector \(sector) (\(flags))"
        case 0xa0, 0xb0:
            let mark = [0xfb, 0xfa, 0xf9, 0xf8][Int(command & 0x03)]
            return "Write Sector\((command & 0x10) != 0 ? "s" : "") track \(track) sector \(sector), mark >\(String(format: "%02X", mark)) (\(flags))"
        case 0xc0: return "Read Address (\(flags))"
        case 0xd0: return "Force Interrupt (\(flags))"
        case 0xe0: return "Read Track (\(flags))"
        default: return "Write Track \(track) (\(flags))"
        }
    }

    /// The status at the end of a command, decoded for its command type.
    private func describeStatus() -> (String, Bool) {
        var parts: [String] = []
        var isError = false
        if ((status & Self.sNRDY) != 0) {
            // Bit 7 is Motor On on the WD177x
            if (motorControl) { parts.append("motor on") } else { parts.append("not ready"); isError = true }
        }
        if (statusType1) {
            if ((status & Self.sWP) != 0) { parts.append("write protected") }
            if ((status & Self.sRNF) != 0) { parts.append("seek error"); isError = true }
            if ((status & Self.sCRC) != 0) { parts.append("ID CRC error"); isError = true }
            if ((status & Self.sTR00) != 0) { parts.append("track 0") }
        } else {
            let kind = command & 0xf0
            if ((kind == 0xa0 || kind == 0xb0 || kind == 0xf0) && (status & Self.sWP) != 0) {
                parts.append("write protected"); isError = true
            }
            if ((kind == 0x80 || kind == 0x90) && !extendedDDAM) {
                if ((status & Self.sDDM) != 0) { parts.append("deleted data mark") }
            } else if (kind == 0x80 || kind == 0x90) {
                // FD1771 record type bits 6-5: the data mark read
                let mark = [0xfb, 0xfa, 0xf9, 0xf8][Int((status >> 5) & 0x03)]
                parts.append(String(format: "mark >%02X", mark))
            }
            if ((status & Self.sRNF) != 0) { parts.append("record not found"); isError = true }
            if ((status & Self.sCRC) != 0) { parts.append("CRC error"); isError = true }
            if ((status & Self.sLost) != 0) { parts.append("lost data"); isError = true }
        }
        let text = String(format: "  done, status >%02X", status) + (parts.isEmpty ? "" : ": " + parts.joined(separator: ", ")) +
            ", track \(track) sector \(sector)"
        return (text, isError)
    }

    private func seekStart(_ state: State) {
        mainState = state
        status &= ~(Self.sCRC | Self.sRNF | Self.sSPIN)
        subState = motorControl ? .spinup : .spinupDone
        statusType1 = true
        if (headControl) {
            if ((command & 0x08) != 0) {
                setHLD()
            } else {
                dropHLD()
            }
        }
        seekContinue()
    }

    private func seekContinue() {
        while (true) {
            switch (subState) {
            case .spinup:
                if ((status & Self.sMON) == 0) {
                    spinup()
                    return
                }
                if ((command & 0x08) == 0) {
                    status |= Self.sSPIN
                }
                subState = .spinupDone

            case .spinupWait:
                return

            case .spinupDone:
                if (mainState == .restore), let floppy = floppy, !floppy.trk00R() {
                    // Already at track 0: one step time, then done
                    subState = .seekWaitStepTime
                    delayCycles(tGen, stepTimes[Int(command & 3)])
                }

                if (mainState == .seek && track == data) {
                    if ((command & 0x04) != 0) {
                        setHLD()
                        subState = .seekWaitStabilizationTime
                        delayCycles(tGen, 30000)
                        return
                    } else {
                        subState = .seekDone
                    }
                }

                if (subState == .spinupDone) {
                    counter = 0
                    subState = .seekMove
                }

            case .seekMove:
                if let floppy = floppy {
                    floppy.dirW(lastDir)
                    floppy.stpW(0)
                    floppy.stpW(1)
                }
                // When stepping with update, the track register is updated before seeking
                if (mainState == .step && (command & 0x10) != 0) {
                    track = (lastDir != 0) ? track &- 1 : track &+ 1
                }
                counter += 1
                subState = .seekWaitStepTime
                delayCycles(tGen, stepTimes[Int(command & 3)])
                return

            case .seekWaitStepTime:
                return

            case .seekWaitStepTimeDone:
                var done = false
                switch (mainState) {
                case .restore:
                    done = (floppy != nil) && !floppy!.trk00R()
                case .seek:
                    track = (lastDir != 0) ? track &- 1 : track &+ 1
                    done = track == data
                case .step:
                    done = true
                default:
                    break
                }

                if (done || counter == 255) {
                    if (mainState == .restore) {
                        track = 0
                    }
                    if ((command & 0x04) != 0) {
                        setHLD()
                        subState = .seekWaitStabilizationTime
                        delayCycles(tGen, 30000)
                        return
                    } else {
                        subState = .seekDone
                    }
                } else {
                    subState = .seekMove
                }

            case .seekWaitStabilizationTime:
                return

            case .seekWaitStabilizationTimeDone:
                subState = .seekDone

            case .seekDone:
                if ((command & 0x04) != 0) {
                    if (!isReady()) {
                        status |= Self.sRNF
                        commandEnd()
                        return
                    }
                    subState = .scanID
                    counter = 0
                    liveStart(.searchAddressMarkHeader)
                    return
                }
                commandEnd()
                return

            case .scanID:
                if (curLive.idbuf.0 != track) {
                    liveStart(.searchAddressMarkHeader)
                    return
                }
                if (curLive.crc != 0) {
                    status |= Self.sCRC
                    liveStart(.searchAddressMarkHeader)
                    return
                }
                commandEnd()
                return

            case .scanIDFailed:
                status |= Self.sRNF
                commandEnd()
                return

            default:
                return
            }
        }
    }

    /// The 279x and WD1773 compare the side in the ID with command bit 3 when bit 1 is set
    private func sectorMatches() -> Bool {
        if (curLive.idbuf.0 != track || curLive.idbuf.2 != sector) {
            return false
        }
        if (!sideCompare || (command & 2) == 0) {
            return true
        }
        return ((command & 8) != 0) == ((curLive.idbuf.1 & 1) != 0)
    }

    private func isReady() -> Bool {
        return !readyHooked || forceReady || (floppy != nil && !floppy!.readyR())
    }

    /// FD1771: bit 3 of the command picks IBM sizes (128 << n); otherwise n × 16, 0 = 4096.
    /// The others always use IBM sizes.
    private func calcSectorSize(_ size: UInt8, _ command: UInt8) -> Int {
        if (variant != .fd1771 || (command & 0x08) != 0) {
            return 128 << Int(size & 3)
        }
        return (size != 0) ? Int(size) << 4 : 4096
    }

    private func readSectorStart() {
        if (!isReady()) {
            commandEnd()
            return
        }
        mainState = .readSector
        status &= ~(Self.sCRC | Self.sLost | Self.sRNF | Self.sWP | Self.sDDM)
        setHLD()
        subState = motorControl ? .spinup : .spinupDone
        statusType1 = false
        readSectorContinue()
    }

    private func readSectorContinue() {
        while (true) {
            switch (subState) {
            case .spinup:
                if ((status & Self.sMON) == 0) {
                    spinup()
                    return
                }
                subState = .spinupDone

            case .spinupWait:
                return

            case .spinupDone:
                if ((command & 4) != 0) {
                    subState = .settleWait
                    delayCycles(tGen, settleTime)
                    return
                }
                subState = .settleDone

            case .settleWait:
                return

            case .settleDone:
                subState = .scanID
                counter = 0
                liveStart(.searchAddressMarkHeader)
                return

            case .scanID:
                if (!sectorMatches()) {
                    liveStart(.searchAddressMarkHeader)
                    return
                }
                if (curLive.crc != 0) {
                    status |= Self.sCRC
                    liveStart(.searchAddressMarkHeader)
                    return
                }
                sectorSize = calcSectorSize(curLive.idbuf.3, command)
                subState = .sectorRead
                liveStart(.searchAddressMarkData)
                return

            case .scanIDFailed:
                status |= Self.sRNF
                commandEnd()
                return

            case .sectorRead:
                if (curLive.crc != 0) {
                    status |= Self.sCRC
                }
                if ((command & 0x10) != 0 && (status & Self.sRNF) == 0) {
                    sector &+= 1
                    subState = .settleDone
                } else {
                    commandEnd()
                    return
                }

            default:
                return
            }
        }
    }

    private func readTrackStart() {
        if (!isReady()) {
            commandEnd()
            return
        }
        mainState = .readTrack
        status &= ~(Self.sLost | Self.sRNF)
        setHLD()
        subState = motorControl ? .spinup : .spinupDone
        statusType1 = false
        readTrackContinue()
    }

    private func readTrackContinue() {
        while (true) {
            switch (subState) {
            case .spinup:
                if ((status & Self.sMON) == 0) {
                    spinup()
                    return
                }
                subState = .spinupDone

            case .spinupWait:
                return

            case .spinupDone:
                if ((command & 4) != 0) {
                    subState = .settleWait
                    delayCycles(tGen, settleTime)
                    return
                }
                subState = .settleDone

            case .settleWait:
                return

            case .settleDone:
                subState = .waitIndex
                return

            case .waitIndex:
                return

            case .waitIndexDone:
                subState = .trackDone
                liveStart(.readTrackData)
                return

            case .trackDone:
                commandEnd()
                return

            default:
                return
            }
        }
    }

    private func readIDStart() {
        if (!isReady()) {
            commandEnd()
            return
        }
        mainState = .readID
        status &= ~(Self.sWP | Self.sDDM | Self.sLost | Self.sRNF)
        setHLD()
        subState = motorControl ? .spinup : .spinupDone
        statusType1 = false
        readIDContinue()
    }

    private func readIDContinue() {
        while (true) {
            switch (subState) {
            case .spinup:
                if ((status & Self.sMON) == 0) {
                    spinup()
                    return
                }
                subState = .spinupDone

            case .spinupWait:
                return

            case .spinupDone:
                if ((command & 4) != 0) {
                    subState = .settleWait
                    delayCycles(tGen, settleTime)
                    return
                }
                subState = .settleDone

            case .settleWait:
                return

            case .settleDone:
                subState = .scanID
                counter = 0
                liveStart(.searchAddressMarkHeader)
                return

            case .scanID:
                commandEnd()
                return

            case .scanIDFailed:
                status |= Self.sRNF
                commandEnd()
                return

            default:
                return
            }
        }
    }

    private func writeTrackStart() {
        if (!isReady()) {
            commandEnd()
            return
        }
        mainState = .writeTrack
        status &= ~(Self.sWP | Self.sDDM | Self.sLost | Self.sRNF)
        setHLD()
        subState = motorControl ? .spinup : .spinupDone
        statusType1 = false
        writeTrackContinue()
    }

    private func writeTrackContinue() {
        while (true) {
            switch (subState) {
            case .spinup:
                if ((status & Self.sMON) == 0) {
                    spinup()
                    return
                }
                subState = .spinupDone

            case .spinupWait:
                return

            case .spinupDone:
                if ((command & 4) != 0) {
                    subState = .settleWait
                    delayCycles(tGen, settleTime)
                    return
                }
                subState = .settleDone

            case .settleWait:
                return

            case .settleDone:
                if let floppy = floppy, floppy.wptR() || floppy.refusesFormat {
                    subState = .writeProtectWait
                    delayCycles(tGen, 145)
                    return
                }
                setDRQ()
                subState = .dataLoadWait
                delayCycles(tGen, 192)
                return

            case .writeProtectWait:
                return

            case .writeProtectDone:
                status |= Self.sWP
                commandEnd()
                return

            case .dataLoadWait:
                return

            case .dataLoadWaitDone:
                if (drq) {
                    status |= Self.sLost
                    dropDRQ()
                    commandEnd()
                    return
                }
                subState = .waitIndex

            case .waitIndex:
                return

            case .waitIndexDone:
                subState = .trackDone
                liveStart(.writeTrackData)
                pllStartWriting(now)
                return

            case .trackDone:
                dropDRQ()
                commandEnd()
                return

            default:
                return
            }
        }
    }

    private func writeSectorStart() {
        if (!isReady()) {
            commandEnd()
            return
        }
        mainState = .writeSector
        status &= ~(Self.sCRC | Self.sLost | Self.sRNF | Self.sWP | Self.sDDM)
        setHLD()
        subState = motorControl ? .spinup : .spinupDone
        statusType1 = false
        writeSectorContinue()
    }

    private func writeSectorContinue() {
        while (true) {
            switch (subState) {
            case .spinup:
                if ((status & Self.sMON) == 0) {
                    spinup()
                    return
                }
                subState = .spinupDone

            case .spinupWait:
                return

            case .spinupDone:
                if ((command & 4) != 0) {
                    subState = .settleWait
                    delayCycles(tGen, settleTime)
                    return
                }
                subState = .settleDone

            case .settleWait:
                return

            case .settleDone:
                if let floppy = floppy, floppy.wptR() {
                    subState = .writeProtectWait
                    delayCycles(tGen, 145)
                    return
                }
                subState = .scanID
                counter = 0
                liveStart(.searchAddressMarkHeader)
                return

            case .writeProtectWait:
                return

            case .writeProtectDone:
                status |= Self.sWP
                commandEnd()
                return

            case .scanID:
                if (!sectorMatches()) {
                    liveStart(.searchAddressMarkHeader)
                    return
                }
                if (curLive.crc != 0) {
                    status |= Self.sCRC
                    liveStart(.searchAddressMarkHeader)
                    return
                }
                sectorSize = calcSectorSize(curLive.idbuf.3, command)
                subState = .sectorWrite
                liveStart(.writeSectorPre)
                return

            case .scanIDFailed:
                status |= Self.sRNF
                commandEnd()
                return

            case .sectorWrite:
                if ((command & 0x10) != 0) {
                    sector &+= 1
                    subState = .spinupDone
                } else {
                    commandEnd()
                    return
                }

            default:
                return
            }
        }
    }

    private func interruptStart() {
        // If writing a byte to a sector, wait until it's written before terminating
        if (mainState == .writeSector && curLive.state == .writeByte) {
            delayInt = true
            return
        } else {
            delayInt = false
        }

        if ((status & Self.sBusy) != 0) {
            mainState = .idle
            subState = .idle
            curLive.state = .idle
            curLive.tm = .never
            status &= ~Self.sBusy
            motorTimeout = 0
        } else {
            // With no command running, return the type 1 status bits
            statusType1 = true
            dropDRQ()
        }

        intrqCond = Int(command & 0x0f)

        if (!intrq && (Int(command) & Self.iIMM) != 0) {
            intrq = true
            intrqCallback?(intrq)
        }

        if (spinupOnInterrupt) {   // FD1771, WD1772
            motorTimeout = 0

            if (headControl) {
                setHLD()
            }

            if (motorControl) {
                status |= Self.sMON | Self.sSPIN

                monCallback?(false)
                if let floppy = floppy, !disableMotorControl {
                    floppy.monW(0)
                }
            }
        }
    }

    private func generalContinue() {
        if (curLive.state != .idle) {
            liveRun()
            if (curLive.state != .idle) {
                return
            }
        }

        switch (mainState) {
        case .idle:
            break
        case .restore, .seek, .step:
            seekContinue()
        case .readSector:
            readSectorContinue()
        case .readTrack:
            readTrackContinue()
        case .readID:
            readIDContinue()
        case .writeTrack:
            writeTrackContinue()
        case .writeSector:
            writeSectorContinue()
        default:
            break
        }
    }

    private func doGeneric() {
        switch (subState) {
        case .idle, .scanID, .sectorRead:
            break
        case .settleWait:
            subState = .settleDone
        case .writeProtectWait:
            subState = .writeProtectDone
        case .seekWaitStepTime:
            subState = .seekWaitStepTimeDone
        case .seekWaitStabilizationTime:
            subState = .seekWaitStabilizationTimeDone
        case .dataLoadWait:
            subState = .dataLoadWaitDone
        case .initialRestore:
            lastDir = 1
            seekStart(.restore)
        default:
            break
        }
    }

    private func doCmdW() {
        guard cmdBuffer >= 0 else {
            return
        }
        command = UInt8(cmdBuffer)
        cmdBuffer = -1
        commandLogger?(describeCommand(), false)

        switch (command & 0xf0) {
        case 0x00:
            lastDir = 1
            seekStart(.restore)
        case 0x10:
            lastDir = (data > track) ? 0 : 1
            seekStart(.seek)
        case 0x20, 0x30:
            seekStart(.step)
        case 0x40, 0x50:
            lastDir = 0
            seekStart(.step)
        case 0x60, 0x70:
            lastDir = 1
            seekStart(.step)
        case 0x80, 0x90:
            readSectorStart()
        case 0xa0, 0xb0:
            writeSectorStart()
        case 0xc0:
            readIDStart()
        case 0xd0:
            interruptStart()
        case 0xe0:
            readTrackStart()
        default:
            writeTrackStart()
        }
    }


    // MARK: Registers

    private func cmdW(_ value: UInt8) {
        let val = value ^ busInvertValue
        if (!mr) {
            return
        }

        // The INTRQ flip-flop resets on a command register write and a status read
        if (intrq) {
            intrq = false
            intrqCallback?(intrq)
        }

        // No more than one write in flight, but interrupts take priority
        if (cmdBuffer != -1 && (val & 0xf0) != 0xd0) {
            return
        }

        cmdBuffer = Int(val)

        if ((val & 0xf0) == 0xd0) {
            delayCycles(tCmd, (dden ? delayRegisterCommit * 2 : delayRegisterCommit))
        } else {
            intrqCond = 0
            dropDRQ()
            // Set busy, then a timer to process the command
            status |= Self.sBusy
            delayCycles(tCmd, (dden ? delayCommandCommit * 2 : delayCommandCommit))
        }
    }

    /// `sideEffects` false reads the register for the debugger, without clearing INTRQ
    private func statusR(sideEffects: Bool) -> UInt8 {
        if (sideEffects && intrq && (intrqCond & Self.iIMM) == 0) {
            intrq = false
            intrqCallback?(intrq)
        }

        if (statusType1) {
            if let floppy = floppy, floppy.idxR() != 0 {
                status |= Self.sIP
            } else {
                status &= ~Self.sIP
            }
        } else {
            if (drq) {
                status |= Self.sDRQ
            } else {
                status &= ~Self.sDRQ
            }
        }

        if (statusType1 && headControl) {
            // HLD latch AND the HLT input
            if (hld && hlt) {
                status |= Self.sHLD
            } else {
                status &= ~Self.sHLD
            }
        }

        if (statusType1) {
            status &= ~(Self.sTR00 | Self.sWP)
            if let floppy = floppy {
                if (floppy.wptR()) {
                    status |= Self.sWP
                }
                if (!floppy.trk00R()) {
                    status |= Self.sTR00
                }
            }
        }

        if (readyHooked) {
            if (!isReady()) {
                status |= Self.sNRDY
            } else {
                status &= ~Self.sNRDY
            }
        }

        return status ^ busInvertValue
    }

    private func doTrackW() {
        guard trackBuffer >= 0 else {
            return
        }
        track = UInt8(trackBuffer)
        trackBuffer = -1
    }

    private func trackW(_ value: UInt8) {
        // No more than one write in flight
        if (trackBuffer != -1 || !mr) {
            return
        }
        trackBuffer = Int(value ^ busInvertValue)
        delayCycles(tTrack, (dden ? delayRegisterCommit * 2 : delayRegisterCommit))
    }

    private func doSectorW() {
        guard sectorBuffer >= 0 else {
            return
        }
        sector = UInt8(sectorBuffer)
        sectorBuffer = -1
    }

    private func sectorW(_ value: UInt8) {
        if (!mr) {
            return
        }
        sectorBuffer = Int(value ^ busInvertValue)
        // Only if an update isn't already under way
        if (!tSector.isEnabled) {
            delayCycles(tSector, (dden ? delayRegisterCommit * 2 : delayRegisterCommit))
        }
    }

    private func dataW(_ value: UInt8) {
        if (!mr) {
            return
        }
        data = value ^ busInvertValue
        dropDRQ()
    }

    private func dataR(sideEffects: Bool) -> UInt8 {
        if (sideEffects) {
            dropDRQ()
        }
        return data ^ busInvertValue
    }

    func write(_ reg: Int, _ value: UInt8) {
        switch (reg) {
        case 0: cmdW(value)
        case 1: trackW(value)
        case 2: sectorW(value)
        default: dataW(value)
        }
    }

    func read(_ reg: Int) -> UInt8 {
        switch (reg) {
        case 0: return statusR(sideEffects: true)
        case 1: return track ^ busInvertValue
        case 2: return sector ^ busInvertValue
        default: return dataR(sideEffects: true)
        }
    }

    /// A register read without side effects, for the debugger and Memory Explorer
    func peek(_ reg: Int) -> UInt8 {
        switch (reg) {
        case 0:
            // The status register's live bits are computed on reading; leave INTRQ alone
            return statusR(sideEffects: false)
        case 1: return track ^ busInvertValue
        case 2: return sector ^ busInvertValue
        default: return dataR(sideEffects: false)
        }
    }


    // MARK: Index pulses

    private func indexCallback(_ drive: FloppyDrive, _ state: Int) {
        liveSync()

        if (state == 0) {
            return
        }

        switch (subState) {
        case .idle:
            if (motorControl || headControl) {
                motorTimeout += 1
                // Spindown delay is 9 revs according to spec
                if (motorControl && motorTimeout >= 8) {
                    status &= ~Self.sMON
                    monCallback?(true)
                    if let floppy = floppy, !disableMotorControl {
                        floppy.monW(1)
                    }
                }
                // Unload the head after a few revolutions
                if (headControl && motorTimeout >= hldTimeout) {
                    dropHLD()
                }
            }
            if (!intrq && (intrqCond & Self.iIDX) != 0) {
                intrq = true
                intrqCallback?(intrq)
            }

        case .spinupWait:
            counter += 1
            if (counter == 6) {
                subState = .spinupDone
                if (statusType1) {
                    status |= Self.sSPIN
                }
            }

        case .scanID:
            counter += 1
            if (counter == 5) {
                subState = .scanIDFailed
                liveAbort()
            }

        case .waitIndex:
            subState = .waitIndexDone

        case .trackDone:
            liveAbort()

        case .dummy:
            return

        default:
            break
        }

        generalContinue()
    }


    // MARK: Live processing

    private func liveStart(_ state: State) {
        curLive.tm = now
        curLive.state = state
        curLive.nextState = nil
        curLive.shiftReg = 0
        curLive.crc = 0xffff
        curLive.bitCounter = 0
        curLive.dataSeparatorPhase = false
        curLive.dataReg = 0
        curLive.previousType = .none
        curLive.dataBitContext = false
        curLive.byteCounter = 0

        pllReset(dden, curLive.tm)
        checkpointLive = curLive
        pllSaveCheckpoint()

        liveRun()
    }

    private func checkpoint() {
        pllCommit(floppy, curLive.tm)
        checkpointLive = curLive
        pllSaveCheckpoint()
    }

    private func rollback() {
        curLive = checkpointLive
        pllRetrieveCheckpoint()
    }

    // MARK: PLL (MAME's analog and digital device bases)

    /// Clocks per cell: FM doubles them (no ENMF on these cards)
    private func pllReset(_ fm: Bool, _ when: EmuTime) {
        let clocks = (isDigital ? 1 : 2) * (fm ? 2 : 1)
        if (isDigital) {
            curDPLL.reset(when)
            curDPLL.setClock(EmuTime(clocks) * clockPeriod)
        } else {
            curPLL.reset(when)
            curPLL.setClock(EmuTime(clocks) * clockPeriod)
        }
    }

    private func pllStartWriting(_ tm: EmuTime) {
        if (isDigital) { curDPLL.startWriting(tm) } else { curPLL.startWriting(tm) }
    }

    private func pllCommit(_ floppy: FloppyDrive?, _ tm: EmuTime) {
        if (isDigital) { curDPLL.commit(floppy, tm) } else { curPLL.commit(floppy, tm) }
    }

    private func pllStopWriting(_ floppy: FloppyDrive?, _ tm: EmuTime) {
        if (isDigital) { curDPLL.stopWriting(floppy, tm) } else { curPLL.stopWriting(floppy, tm) }
    }

    private func pllSaveCheckpoint() {
        if (isDigital) { checkpointDPLL = curDPLL } else { checkpointPLL = curPLL }
    }

    private func pllRetrieveCheckpoint() {
        if (isDigital) { curDPLL = checkpointDPLL } else { curPLL = checkpointPLL }
    }

    private func pllGetNextBit(_ tm: inout EmuTime, _ floppy: FloppyDrive?, _ limit: EmuTime) -> Int {
        return isDigital ? curDPLL.getNextBit(&tm, floppy, limit) : curPLL.getNextBit(&tm, floppy, limit)
    }

    private func pllWriteNextBit(_ bit: Bool, _ tm: inout EmuTime, _ floppy: FloppyDrive?, _ limit: EmuTime) -> Bool {
        return isDigital ? curDPLL.writeNextBit(bit, &tm, floppy, limit) : curPLL.writeNextBit(bit, &tm, floppy, limit)
    }

    private func liveDelay(_ state: State) {
        curLive.nextState = state
        tGen.adjust(curLive.tm - now)
    }

    private func liveSync() {
        if (!curLive.tm.isNever) {
            if (curLive.tm > now) {
                rollback()
                liveRun(now)
                pllCommit(floppy, curLive.tm)
            } else {
                pllCommit(floppy, curLive.tm)
                if let next = curLive.nextState {
                    curLive.state = next
                    curLive.nextState = nil
                }
                if (curLive.state == .idle) {
                    pllStopWriting(floppy, curLive.tm)
                    curLive.tm = .never
                }
            }
            curLive.nextState = nil
            checkpoint()
        }
    }

    private func liveAbort() {
        if (!curLive.tm.isNever && curLive.tm > now) {
            rollback()
            liveRun(now)
        }

        pllStopWriting(floppy, curLive.tm)
        curLive.tm = .never
        curLive.state = .idle
        curLive.nextState = nil
    }

    private func readOneBit(_ limit: EmuTime) -> Bool {
        let bit = pllGetNextBit(&curLive.tm, floppy, limit)
        if (bit < 0) {
            return true
        }
        curLive.shiftReg = (curLive.shiftReg << 1) | UInt32(bit)
        curLive.bitCounter += 1
        if (curLive.dataSeparatorPhase) {
            curLive.dataReg = (curLive.dataReg &<< 1) | UInt8(bit)
            if (((curLive.crc ^ (bit != 0 ? 0x8000 : 0x0000)) & 0x8000) != 0) {
                curLive.crc = (curLive.crc &<< 1) ^ 0x1021
            } else {
                curLive.crc = curLive.crc &<< 1
            }
        }
        curLive.dataSeparatorPhase = !curLive.dataSeparatorPhase
        return false
    }

    private func resetDataSync() {
        curLive.dataSeparatorPhase = false
        curLive.bitCounter = 0
        curLive.dataReg = curLive.shiftRegData
    }

    private func writeOneBit(_ limit: EmuTime) -> Bool {
        let bit = (curLive.shiftReg & 0x8000) != 0
        if (pllWriteNextBit(bit, &curLive.tm, floppy, limit)) {
            return true
        }
        if ((curLive.bitCounter & 1) != 0) {
            if (((curLive.crc ^ (bit ? 0x8000 : 0x0000)) & 0x8000) != 0) {
                curLive.crc = (curLive.crc &<< 1) ^ 0x1021
            } else {
                curLive.crc = curLive.crc &<< 1
            }
        }
        curLive.shiftReg = (curLive.shiftReg << 1) & 0xffff
        curLive.bitCounter -= 1
        return false
    }

    private func liveWriteRaw(_ raw: UInt16) {
        curLive.shiftReg = UInt32(raw)
        curLive.dataBitContext = (raw & 1) != 0
    }

    private func liveWriteMFM(_ mfm: UInt8) {
        var context = curLive.dataBitContext
        var raw: UInt16 = 0
        for i in 0..<8 {
            let bit = (mfm & (0x80 >> UInt8(i))) != 0
            if (!(bit || context)) {
                raw |= 0x8000 >> UInt16(2 * i)
            }
            if (bit) {
                raw |= 0x4000 >> UInt16(2 * i)
            }
            context = bit
        }
        curLive.shiftReg = UInt32(raw)
        curLive.dataBitContext = context
    }

    private func liveWriteFM(_ fm: UInt8) {
        var raw: UInt16 = 0xaaaa
        for i in 0..<8 where (fm & (0x80 >> UInt8(i))) != 0 {
            raw |= 0x4000 >> UInt16(2 * i)
        }
        curLive.dataReg = fm
        curLive.shiftReg = UInt32(raw)
        curLive.dataBitContext = (fm & 1) != 0
    }

    private func liveRun(_ limitIn: EmuTime = .never) {
        if (curLive.state == .idle || curLive.nextState != nil) {
            return
        }

        var limit = limitIn
        if (limit.isNever) {
            if let floppy = floppy {
                limit = floppy.timeNextIndex()
            }
            if (limit.isNever) {
                // No disk, or no drive: no index pulse. Force a sync from time to time, so the
                // command doesn't search forever.
                limit = now + .msec(1)
                tGen.adjust(.msec(1))
            }
        }

        while (true) {
            switch (curLive.state) {
            case .searchAddressMarkHeader:
                if (readOneBit(limit)) {
                    return
                }
                // MFM: A1 with a missing clock
                if (!dden && curLive.shiftRegLow(16) == 0x4489) {
                    curLive.crc = 0x443b
                    resetDataSync()
                    curLive.state = .readHeaderBlockHeader
                }

                // FM ID address mark: clock C7, data FE
                if (dden && curLive.shiftRegLow(23) == 0x2af57e) {
                    curLive.crc = 0xef21
                    resetDataSync()
                    if (mainState == .readID) {
                        curLive.state = .readIDBlockToDMA
                    } else {
                        curLive.state = .readIDBlockToLocal
                    }
                }

            case .readHeaderBlockHeader:
                if (readOneBit(limit)) {
                    return
                }
                if ((curLive.bitCounter & 15) != 0) {
                    break
                }
                let slot = curLive.bitCounter >> 4
                if (slot < 3) {
                    if (curLive.shiftRegLow(16) != 0x4489) {
                        curLive.state = .searchAddressMarkHeader
                    }
                    break
                }
                if (curLive.dataReg != 0xfe && curLive.dataReg != 0xff) {
                    curLive.state = .searchAddressMarkHeader
                    break
                }
                curLive.bitCounter = 0
                curLive.state = (mainState == .readID) ? .readIDBlockToDMA : .readIDBlockToLocal

            case .readIDBlockToLocal:
                if (readOneBit(limit)) {
                    return
                }
                if ((curLive.bitCounter & 15) != 0) {
                    break
                }
                let slot = (curLive.bitCounter >> 4) - 1
                curLive.setID(slot, curLive.dataReg)
                if (slot == 5) {
                    liveDelay(.idle)
                    return
                }

            case .readIDBlockToDMA:
                if (readOneBit(limit)) {
                    return
                }
                if ((curLive.bitCounter & 15) != 0) {
                    break
                }
                liveDelay(.readIDBlockToDMAByte)
                return

            case .readIDBlockToDMAByte:
                data = curLive.dataReg
                curLive.setID((curLive.bitCounter >> 4) - 1, data)
                if (curLive.bitCounter == 16) {
                    sector = data
                }
                setDRQ()

                if (curLive.bitCounter == 16 * 6) {
                    if (curLive.crc != 0) {
                        status |= Self.sCRC
                    }
                    // Already synchronous
                    curLive.state = .idle
                    return
                }

                curLive.state = .readIDBlockToDMA
                checkpoint()

            case .searchAddressMarkData:
                if (readOneBit(limit)) {
                    return
                }
                if (!dden) {
                    if (curLive.bitCounter > 43 * 16) {
                        liveDelay(.searchAddressMarkDataFailed)
                        return
                    }
                    if (curLive.bitCounter >= 28 * 16 && curLive.shiftRegLow(16) == 0x4489) {
                        curLive.crc = 0x443b
                        resetDataSync()
                        curLive.state = .readDataBlockHeader
                    }
                } else {
                    if (curLive.bitCounter > 23 * 16) {
                        liveDelay(.searchAddressMarkDataFailed)
                        return
                    }
                    let low = curLive.shiftRegLow(16)
                    if (curLive.bitCounter >= 11 * 16 && (low == 0xf56a || low == 0xf56b || low == 0xf56e || low == 0xf56f)) {
                        curLive.crc =
                            low == 0xf56a ? 0x8fe7 :
                            low == 0xf56b ? 0x9fc6 :
                            low == 0xf56e ? 0xafa5 :
                            0xbf84

                        resetDataSync()

                        if (extendedDDAM) {
                            // FD1771: F8-FB report their two low bits in status bits 5 and 6
                            if ((curLive.dataReg & 1) == 0) {
                                status |= Self.sDDM
                            }
                            if ((curLive.dataReg & 2) == 0) {
                                status |= Self.sDDM << 1
                            }
                        } else if ((curLive.dataReg & 0xfe) == 0xf8) {
                            status |= Self.sDDM
                        }

                        curLive.state = .readSectorData
                    }
                }

            case .readDataBlockHeader:
                if (readOneBit(limit)) {
                    return
                }
                if ((curLive.bitCounter & 15) != 0) {
                    break
                }
                let slot = curLive.bitCounter >> 4
                if (slot < 3) {
                    if (curLive.shiftRegLow(16) != 0x4489) {
                        liveDelay(.searchAddressMarkDataFailed)
                        return
                    }
                    break
                }
                if ((curLive.dataReg & 0xfe) != 0xfa && (curLive.dataReg & 0xfe) != 0xf8) {
                    liveDelay(.searchAddressMarkDataFailed)
                    return
                }
                curLive.bitCounter = 0
                if ((curLive.dataReg & 0xfe) == 0xf8) {
                    status |= Self.sDDM
                }
                liveDelay(.readSectorData)
                return

            case .searchAddressMarkDataFailed:
                status |= Self.sRNF
                curLive.state = .idle
                return

            case .readSectorData:
                if (readOneBit(limit)) {
                    return
                }
                if ((curLive.bitCounter & 15) != 0) {
                    break
                }
                let slot = (curLive.bitCounter >> 4) - 1
                if (slot < sectorSize) {
                    // Sector data
                    liveDelay(.readSectorDataByte)
                    return
                } else if (slot < sectorSize + 2) {
                    // CRC
                    if (slot == sectorSize + 1) {
                        liveDelay(.idle)
                        return
                    }
                }

            case .readSectorDataByte:
                data = curLive.dataReg
                setDRQ()
                transferCallback?(true)
                curLive.state = .readSectorData
                checkpoint()

            case .readTrackData:
                if (readOneBit(limit)) {
                    return
                }
                if (dden) {
                    // FM prefix match (17 bits)
                    if (curLive.shiftRegLow(17) == 0xabd5) {
                        curLive.dataSeparatorPhase = false
                        curLive.bitCounter = 5 * 2      // prefix is 5 of 8 bits
                        curLive.dataReg = 0xff
                        break
                    } else if (curLive.bitCounter == 16) {
                        curLive.dataSeparatorPhase = false
                        curLive.bitCounter = 0
                        liveDelay(.readTrackDataByte)
                        return
                    }
                    break
                }
                // MFM resyncs on A1 and C2
                let low16 = curLive.shiftRegLow(16)
                if (curLive.bitCounter != 16 && !(low16 == 0x4489 || low16 == 0x5224)) {
                    break
                }
                // MZ: TI99 "DISkASSEMBLER" copy protection requires a threshold of 8
                let outputByte = curLive.bitCounter > 8
                resetDataSync()
                if (outputByte) {
                    liveDelay(.readTrackDataByte)
                    return
                }

            case .readTrackDataByte:
                data = curLive.dataReg
                setDRQ()
                transferCallback?(true)
                curLive.state = .readTrackData
                checkpoint()

            case .writeTrackData:
                if (drq) {
                    status |= Self.sLost
                    data = 0
                }
                if (!dden) {
                    switch (data) {
                    case 0xf5:
                        liveWriteRaw(0x4489)
                        curLive.crc = 0x968b    // the CRC is CDB4 after writing the byte
                        curLive.previousType = .none
                    case 0xf6:
                        curLive.previousType = .none
                        liveWriteRaw(0x5224)
                    case 0xf7:
                        if (curLive.previousType == .crc2) {
                            curLive.previousType = .none
                            liveWriteMFM(0xf7)
                        } else {
                            curLive.previousType = .crc1
                            liveWriteMFM(UInt8(curLive.crc >> 8))
                        }
                    default:
                        curLive.previousType = .none
                        liveWriteMFM(data)
                    }
                } else {
                    switch (data) {
                    case 0xf7:
                        if (curLive.previousType == .crc2) {
                            curLive.previousType = .none
                            liveWriteFM(0xf7)
                        } else {
                            curLive.previousType = .crc1
                            liveWriteFM(UInt8(curLive.crc >> 8))
                        }
                    case 0xf8:
                        liveWriteRaw(0xf56a)
                        curLive.crc = 0xffff
                        curLive.previousType = .none
                    case 0xf9:
                        liveWriteRaw(0xf56b)
                        curLive.crc = 0xffff
                        curLive.previousType = .none
                    case 0xfa:
                        liveWriteRaw(0xf56e)
                        curLive.crc = 0xffff
                        curLive.previousType = .none
                    case 0xfb:
                        liveWriteRaw(0xf56f)
                        curLive.crc = 0xffff
                        curLive.previousType = .none
                    case 0xfc:
                        liveWriteRaw(0xf77a)
                        curLive.previousType = .none
                    case 0xfe:
                        liveWriteRaw(0xf57e)
                        curLive.crc = 0xffff
                        curLive.previousType = .none
                    default:
                        curLive.previousType = .none
                        liveWriteFM(data)
                    }
                }
                setDRQ()
                transferCallback?(false)
                curLive.state = .writeByte
                curLive.bitCounter = 16
                checkpoint()

            case .writeByte:
                if (writeOneBit(limit)) {
                    return
                }
                if (curLive.bitCounter == 0) {
                    liveDelay(.writeByteDone)
                    return
                }

            case .writeByteDone:
                switch (subState) {
                case .trackDone:
                    if (curLive.previousType == .crc1) {
                        curLive.previousType = .crc2
                        if (dden) {
                            liveWriteFM(UInt8(curLive.crc >> 8))
                        } else {
                            liveWriteMFM(UInt8(curLive.crc >> 8))
                        }
                        curLive.state = .writeByte
                        curLive.bitCounter = 16
                        checkpoint()
                    } else {
                        curLive.state = .writeTrackData
                    }

                case .sectorWrite:
                    curLive.state = .writeByte
                    curLive.bitCounter = 16
                    curLive.byteCounter += 1

                    if (dden) {
                        if (curLive.byteCounter < 6) {
                            liveWriteFM(0x00)
                        } else if (curLive.byteCounter < 7) {
                            curLive.crc = 0xffff
                            if (extendedDDAM) {
                                // FD1771: the command's two low bits pick FB, FA, F9 or F8
                                let dam: [UInt16] = [0xf56f, 0xf56e, 0xf56b, 0xf56a]
                                liveWriteRaw(dam[Int(command & 3)])
                            } else {
                                liveWriteRaw((command & 1) != 0 ? 0xf56a : 0xf56f)
                            }
                        } else if (curLive.byteCounter < sectorSize + 7 - 1) {
                            if (drq) {
                                status |= Self.sLost
                                data = 0
                            }
                            liveWriteFM(data)
                            setDRQ()
                            transferCallback?(false)
                        } else if (curLive.byteCounter < sectorSize + 7) {
                            if (drq) {
                                status |= Self.sLost
                                data = 0
                            }
                            liveWriteFM(data)
                            transferCallback?(false)
                        } else if (curLive.byteCounter < sectorSize + 7 + 2) {
                            liveWriteFM(UInt8(curLive.crc >> 8))
                        } else if (curLive.byteCounter < sectorSize + 7 + 3) {
                            liveWriteFM(0xff)
                        } else {
                            pllStopWriting(floppy, curLive.tm)
                            curLive.state = .idle

                            // Act on a delayed interrupt
                            if (delayInt) {
                                interruptStart()
                            }
                            return
                        }
                    } else {
                        if (curLive.byteCounter < 12) {
                            liveWriteMFM(0x00)
                        } else if (curLive.byteCounter < 15) {
                            liveWriteRaw(0x4489)
                        } else if (curLive.byteCounter < 16) {
                            curLive.crc = 0xcdb4
                            liveWriteMFM((command & 1) != 0 ? 0xf8 : 0xfb)
                        } else if (curLive.byteCounter < sectorSize + 16 - 1) {
                            if (drq) {
                                status |= Self.sLost
                                data = 0
                            }
                            liveWriteMFM(data)
                            setDRQ()
                            transferCallback?(false)
                        } else if (curLive.byteCounter < sectorSize + 16) {
                            if (drq) {
                                status |= Self.sLost
                                data = 0
                            }
                            liveWriteMFM(data)
                            transferCallback?(false)
                        } else if (curLive.byteCounter < sectorSize + 16 + 2) {
                            liveWriteMFM(UInt8(curLive.crc >> 8))
                        } else if (curLive.byteCounter < sectorSize + 16 + 3) {
                            liveWriteMFM(0xff)
                        } else {
                            pllStopWriting(floppy, curLive.tm)
                            curLive.state = .idle

                            // Act on a delayed interrupt
                            if (delayInt) {
                                interruptStart()
                            }
                            return
                        }
                    }
                    checkpoint()

                default:
                    liveAbort()
                    return
                }

            case .writeSectorPre:
                if (readOneBit(limit)) {
                    return
                }
                if (curLive.bitCounter != 16) {
                    break
                }
                liveDelay(.writeSectorPreByte)
                return

            case .writeSectorPreByte:
                curLive.state = .writeSectorPre
                curLive.byteCounter += 1
                curLive.bitCounter = 0
                switch (curLive.byteCounter) {
                case 2:
                    setDRQ()
                    checkpoint()
                case 10:
                    if (drq) {
                        status |= Self.sLost
                        curLive.state = .idle
                        return
                    }
                case 11:
                    if (dden) {
                        curLive.state = .writeByte
                        curLive.bitCounter = 16
                        curLive.byteCounter = 0
                        curLive.dataBitContext = (curLive.dataReg & 1) != 0
                        pllStartWriting(curLive.tm)
                        liveWriteFM(0x00)
                    }
                case 22:
                    curLive.state = .writeByte
                    curLive.bitCounter = 16
                    curLive.byteCounter = 0
                    curLive.dataBitContext = (curLive.dataReg & 1) != 0
                    pllStartWriting(curLive.tm)
                    liveWriteMFM(0x00)
                default:
                    break
                }

            default:
                return
            }
        }
    }


    // MARK: Lines

    private func setDRQ() {
        if (drq) {
            status |= Self.sLost
        } else if ((status & Self.sLost) == 0) {
            drq = true
            drqCallback?(true)
        }
    }

    private func dropDRQ() {
        if (drq) {
            drq = false
            drqCallback?(false)
        }
    }

    private func setHLD() {
        if (headControl && !hld) {
            hld = true
            let temp = subState
            subState = .dummy
            hldCallback?(hld)
            subState = temp
        }
    }

    private func dropHLD() {
        if (headControl && hld) {
            hld = false
            let temp = subState
            subState = .dummy
            hldCallback?(hld)
            subState = temp
        }
    }
}


// MARK: - Saved state

extension WDFDC.LiveInfo: Codable {
    private enum CodingKeys: String, CodingKey {
        case tm, state, nextState, shiftReg, crc, bitCounter, byteCounter, previousType
        case dataSeparatorPhase, dataBitContext, dataReg, idbuf
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        self.init()
        tm = try c.decode(EmuTime.self, forKey: .tm)
        state = try c.decode(WDFDC.State.self, forKey: .state)
        nextState = try c.decodeIfPresent(WDFDC.State.self, forKey: .nextState)
        shiftReg = try c.decode(UInt32.self, forKey: .shiftReg)
        crc = try c.decode(UInt16.self, forKey: .crc)
        bitCounter = try c.decode(Int.self, forKey: .bitCounter)
        byteCounter = try c.decode(Int.self, forKey: .byteCounter)
        previousType = try c.decode(WDFDC.PreviousType.self, forKey: .previousType)
        dataSeparatorPhase = try c.decode(Bool.self, forKey: .dataSeparatorPhase)
        dataBitContext = try c.decode(Bool.self, forKey: .dataBitContext)
        dataReg = try c.decode(UInt8.self, forKey: .dataReg)
        let id = try c.decode([UInt8].self, forKey: .idbuf)
        for (index, value) in id.prefix(6).enumerated() {
            setID(index, value)
        }
    }

    func encode(to encoder: Encoder) throws {
        var c = encoder.container(keyedBy: CodingKeys.self)
        try c.encode(tm, forKey: .tm)
        try c.encode(state, forKey: .state)
        try c.encodeIfPresent(nextState, forKey: .nextState)
        try c.encode(shiftReg, forKey: .shiftReg)
        try c.encode(crc, forKey: .crc)
        try c.encode(bitCounter, forKey: .bitCounter)
        try c.encode(byteCounter, forKey: .byteCounter)
        try c.encode(previousType, forKey: .previousType)
        try c.encode(dataSeparatorPhase, forKey: .dataSeparatorPhase)
        try c.encode(dataBitContext, forKey: .dataBitContext)
        try c.encode(dataReg, forKey: .dataReg)
        try c.encode((0..<6).map { id($0) }, forKey: .idbuf)
    }
}

extension WDFDC {
    struct SavedState: Codable {
        fileprivate var forceReady: Bool
        fileprivate var hlt: Bool
        fileprivate var mainState: State
        fileprivate var subState: State
        fileprivate var command: UInt8
        fileprivate var status: UInt8
        fileprivate var track: UInt8
        fileprivate var sector: UInt8
        fileprivate var data: UInt8
        fileprivate var intrqCond: Int
        fileprivate var cmdBuffer: Int
        fileprivate var trackBuffer: Int
        fileprivate var sectorBuffer: Int
        fileprivate var counter: Int
        fileprivate var motorTimeout: Int
        fileprivate var sectorSize: Int
        fileprivate var statusType1: Bool
        fileprivate var lastDir: Int
        fileprivate var mr: Bool
        fileprivate var delayInt: Bool
        fileprivate var intrq: Bool
        fileprivate var drq: Bool
        fileprivate var hld: Bool
        fileprivate var curLive: LiveInfo
        fileprivate var checkpointLive: LiveInfo
        fileprivate var curPLL: FDCPLL
        fileprivate var checkpointPLL: FDCPLL
        // Added with the WD279x/177x; absent in older saved states (FD1771 only)
        fileprivate var dden: Bool?
        fileprivate var curDPLL: WDDigitalPLL?
        fileprivate var checkpointDPLL: WDDigitalPLL?
        fileprivate var tGen: EmulatedTimerState
        fileprivate var tCmd: EmulatedTimerState
        fileprivate var tTrack: EmulatedTimerState
        fileprivate var tSector: EmulatedTimerState
    }

    var savedState: SavedState {
        SavedState(
                   forceReady: forceReady,
                   hlt: hlt,
                   mainState: mainState,
                   subState: subState,
                   command: command,
                   status: status,
                   track: track,
                   sector: sector,
                   data: data,
                   intrqCond: intrqCond,
                   cmdBuffer: cmdBuffer,
                   trackBuffer: trackBuffer,
                   sectorBuffer: sectorBuffer,
                   counter: counter,
                   motorTimeout: motorTimeout,
                   sectorSize: sectorSize,
                   statusType1: statusType1,
                   lastDir: lastDir,
                   mr: mr,
                   delayInt: delayInt,
                   intrq: intrq,
                   drq: drq,
                   hld: hld,
                   curLive: curLive,
                   checkpointLive: checkpointLive,
                   curPLL: curPLL,
                   checkpointPLL: checkpointPLL,
                   dden: dden,
                   curDPLL: curDPLL,
                   checkpointDPLL: checkpointDPLL,
                   tGen: tGen.savedState,
                   tCmd: tCmd.savedState,
                   tTrack: tTrack.savedState,
                   tSector: tSector.savedState)
    }

    /// The drive is selected again by the card. The lines out aren't signalled: the card restores its own.
    func restore(_ state: SavedState) {
        forceReady = state.forceReady
        hlt = state.hlt
        mainState = state.mainState
        subState = state.subState
        command = state.command
        status = state.status
        track = state.track
        sector = state.sector
        data = state.data
        intrqCond = state.intrqCond
        cmdBuffer = state.cmdBuffer
        trackBuffer = state.trackBuffer
        sectorBuffer = state.sectorBuffer
        counter = state.counter
        motorTimeout = state.motorTimeout
        sectorSize = state.sectorSize
        statusType1 = state.statusType1
        lastDir = state.lastDir
        mr = state.mr
        delayInt = state.delayInt
        intrq = state.intrq
        drq = state.drq
        hld = state.hld
        curLive = state.curLive
        checkpointLive = state.checkpointLive
        curPLL = state.curPLL
        checkpointPLL = state.checkpointPLL
        dden = disableMFM || (state.dden ?? true)
        curDPLL = state.curDPLL ?? WDDigitalPLL()
        checkpointDPLL = state.checkpointDPLL ?? WDDigitalPLL()
        tGen.restore(state.tGen)
        tCmd.restore(state.tCmd)
        tTrack.restore(state.tTrack)
        tSector.restore(state.tSector)
    }
}


/// The WD177x's digital data separator: MAME's wd_fdc_digital_device_base::digital_pll_t.
struct WDDigitalPLL: Codable {
    var ctime: EmuTime = 0
    var delays = [EmuTime](repeating: 0, count: 42)
    var counter: UInt16 = 0
    var increment: UInt16 = 128
    var transitionTime: UInt16 = 0xffff
    var history: UInt8 = 0x80
    var slot = 0
    var phaseAdd: UInt8 = 0
    var phaseSub: UInt8 = 0
    var freqAdd: UInt8 = 0
    var freqSub: UInt8 = 0
    var writeStartTime: EmuTime = .never
    var writeBuffer = [EmuTime](repeating: 0, count: 32)
    var writePosition = 0

    private static let pha: [UInt8] = [0xf, 0x7, 0x3, 0x1, 0, 0, 0, 0]
    private static let phs: [UInt8] = [0, 0, 0, 0, 0x1, 0x3, 0x7, 0xf]
    private static let freqa: [[UInt8]] = [
        [0xf, 0x7, 0x3, 0x1, 0, 0, 0, 0],
        [0x7, 0x3, 0x1, 0, 0, 0, 0, 0],
        [0x7, 0x3, 0x1, 0, 0, 0, 0, 0],
        [0, 0, 0, 0, 0, 0, 0, 0],
    ]
    private static let freqs: [[UInt8]] = [
        [0, 0, 0, 0, 0, 0, 0, 0],
        [0, 0, 0, 0, 0, 0x1, 0x3, 0x7],
        [0, 0, 0, 0, 0, 0x1, 0x3, 0x7],
        [0, 0, 0, 0, 0x1, 0x3, 0x7, 0xf],
    ]

    mutating func setClock(_ period: EmuTime) {
        for i in 0..<42 {
            delays[i] = period * EmuTime(i + 1)
        }
    }

    mutating func reset(_ when: EmuTime) {
        counter = 0
        increment = 128
        transitionTime = 0xffff
        history = 0x80
        slot = 0
        ctime = when
        phaseAdd = 0
        phaseSub = 0
        freqAdd = 0
        freqSub = 0
        writePosition = 0
        writeStartTime = .never
    }

    mutating func getNextBit(_ tm: inout EmuTime, _ floppy: FloppyDrive?, _ limit: EmuTime) -> Int {
        let when = floppy?.getNextTransition(ctime) ?? .never

        while (true) {
            let etime = ctime + delays[slot]
            if (etime > limit) {
                return -1
            }
            if (transitionTime == 0xffff && !when.isNever && etime >= when) {
                transitionTime = counter
            }
            if (slot < 8) {
                let mask = UInt8(1) << UInt8(slot)
                if ((phaseAdd & mask) != 0) {
                    counter &+= 226
                } else if ((phaseSub & mask) != 0) {
                    counter &+= 30
                } else {
                    counter &+= increment
                }

                if ((freqAdd & mask) != 0 && increment < 140) {
                    increment += 1
                } else if ((freqSub & mask) != 0 && increment > 117) {
                    increment -= 1
                }
            } else {
                counter &+= increment
            }

            slot += 1
            tm = etime
            if ((counter & 0x800) != 0) {
                break
            }
        }
        let bit = (transitionTime != 0xffff) ? 1 : 0

        if (transitionTime != 0xffff) {
            let cslot = Int(transitionTime >> 8)
            phaseAdd = Self.pha[cslot]
            phaseSub = Self.phs[cslot]
            let way = (transitionTime & 0x400) != 0
            if ((history & 0x80) != 0) {
                history = way ? 0x80 : 0x83
            } else if ((history & 0x40) != 0) {
                history = way ? history & 2 : (history & 2) | 1
            }
            freqAdd = Self.freqa[Int(history & 3)][cslot]
            freqSub = Self.freqs[Int(history & 3)][cslot]
            history = way ? (history >> 1) | 2 : history >> 1
        } else {
            phaseAdd = 0
            phaseSub = 0
            freqAdd = 0
            freqSub = 0
        }

        counter &= 0x7ff

        ctime = tm
        transitionTime = 0xffff
        slot = 0

        return bit
    }

    mutating func startWriting(_ tm: EmuTime) {
        writeStartTime = tm
        writePosition = 0
    }

    mutating func stopWriting(_ floppy: FloppyDrive?, _ tm: EmuTime) {
        commit(floppy, tm)
        writeStartTime = .never
    }

    mutating func writeNextBit(_ bit: Bool, _ tm: inout EmuTime, _ floppy: FloppyDrive?, _ limit: EmuTime) -> Bool {
        if (writeStartTime.isNever) {
            writeStartTime = ctime
            writePosition = 0
        }

        while (true) {
            let etime = ctime + delays[slot]
            if (etime > limit) {
                return true
            }
            let preCounter = counter
            counter &+= increment
            if (bit && (preCounter & 0x400) == 0 && (counter & 0x400) != 0) {
                if (writePosition < writeBuffer.count) {
                    writeBuffer[writePosition] = etime
                    writePosition += 1
                }
            }
            slot += 1
            tm = etime
            if ((counter & 0x800) != 0) {
                break
            }
        }

        counter &= 0x7ff

        ctime = tm
        slot = 0

        return false
    }

    mutating func commit(_ floppy: FloppyDrive?, _ tm: EmuTime) {
        if (writeStartTime.isNever || tm == writeStartTime) {
            return
        }
        floppy?.writeFlux(start: writeStartTime, end: tm, transitions: writeBuffer[0..<writePosition])
        writeStartTime = tm
        writePosition = 0
    }
}
