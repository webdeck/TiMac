//
//  MyarcHFDC.swift
//  TiMac
//
//  The Myarc Hard and Floppy Disk Controller card at CRU >1100: four floppy drives (DSK1-DSK4)
//  and three MFM hard disks (WDS1-WDS3) on an HDC9234, with an MM58274C clock and 32 KiB of
//  buffer RAM. Ported from MAME's devices/bus/ti99/peb/hfdc.cpp (LGPL-2.1+, Michael Zapf).
//

import Foundation
import Logging


/// One drive's last activity, in emulated time.
struct DriveActivity {
    enum Kind { case seek, read, write }

    var lastAccess: EmuTime = -.infinity
    var lastRead: EmuTime = -.infinity
    var lastWrite: EmuTime = -.infinity
    /// Physical head position
    var cylinder = 0
    var head = 0
    /// ID field (cylinder, head, sector) of the last read or write; sector -1 before the first.
    /// The ID cylinder is the logical track, which differs from the head position on a
    /// double-stepped disk.
    var idCylinder = 0
    var idHead = 0
    var sector = -1
}


final class MyarcHFDC: DSRMemoryPool, HDC9234Host {
    /// Per drive, as driveActivity, for the Disk Explorer: disks inserted, and changes to a
    /// folder's disk from the Mac. In TMS9900CPU.synchronized.
    var insertCounts = [Int](repeating: 0, count: floppyCount + hardDiskCount)
    var folderChangeCounts = [Int](repeating: 0, count: floppyCount + hardDiskCount)

    static let cruAddress: UInt16 = 0x0880     // R12 >1100
    static let floppyCount = 4
    static let hardDiskCount = 3
    static var debug = SettingsModel.getDebugHFDC()
    static let logger = Logger(label: "ti-hfdc")

    // Address decoding, relative to >4000
    private static let tapeAddr: UInt16 = 0x0fc0
    private static let hdcReadAddr: UInt16 = 0x0fd0
    private static let hdcWriteAddr: UInt16 = 0x0fd2
    private static let clockAddr: UInt16 = 0x0fe0
    private static let ramAddr: UInt16 = 0x1000

    private static let romSize = 0x4000
    private static let ramSize = 0x8000

    /// Emulated time of the card and its drives
    let scheduler = EmulatedScheduler()

    private var hdc: HDC9234! = nil
    private var clock: MM58274C! = nil
    private(set) var floppies: [FloppyDrive] = []
    private(set) var harddisks: [MFMHardDisk?] = [nil, nil, nil]

    private let dsrROM: UnsafeMutablePointer<UInt8>
    private let bufferRAM: UnsafeMutablePointer<UInt8>

    private var motorOnTimer: EmulatedTimer! = nil

    private var currentFloppy: FloppyDrive? = nil
    private var currentHarddisk: MFMHardDisk? = nil
    private var currentFloppyIndex = -1
    private var currentHDIndex = -1

    private var selected = false
    private var seeSwitches = false
    private(set) var irq = false
    private var dip = false
    private let motorRunning = false     // never set in MAME; MON* reads as off
    private var motorOn = false
    private let waitForHD1 = false
    private var romPage = 0
    private var ramPage = [0x08, 0, 0, 0]
    private var statusLatch: UInt8 = 0
    private var dmaAddress = 0
    private var output1Latch: UInt8 = 0
    private var output2Latch: UInt8 = 0
    private var lastval = 0

    /// Writes a floppy image that changed back to its file. Set by DiskDrivesModel per drive.
    var floppyCommitHandlers: [((FloppyImage, FloppyImageFormat) -> Void)?] = [nil, nil, nil, nil]

    private var cyclesToNanoseconds: EmuTime = 333

    /// What each drive did last, for the Disk Explorer: floppies 0-3, then hard disks 4-6.
    /// Written on the CPU thread into fixed storage that's never reallocated; the main thread
    /// reads it without a lock (a torn read only misshows one refresh).
    let driveActivity: UnsafeMutablePointer<DriveActivity>
    var isMotorOn: Bool { return motorOn }

    /// Records activity on the selected drive: its head position, and for data transfers the
    /// sector whose ID the HDC last read.
    @inline(__always)
    private func noteActivity(_ kind: DriveActivity.Kind = .seek) {
        let entry: UnsafeMutablePointer<DriveActivity>
        if (currentFloppyIndex >= 0), let floppy = currentFloppy {
            entry = driveActivity + currentFloppyIndex
            entry.pointee.cylinder = floppy.cyl
            entry.pointee.head = floppy.side
        } else if (currentHDIndex >= 0), let harddisk = currentHarddisk {
            entry = driveActivity + Self.floppyCount + currentHDIndex
            entry.pointee.cylinder = harddisk.cylinder
            entry.pointee.head = harddisk.head
        } else {
            return
        }
        let now = scheduler.now
        entry.pointee.lastAccess = now
        switch (kind) {
        case .seek:
            break
        case .read, .write:
            if (kind == .read) {
                entry.pointee.lastRead = now
            } else {
                entry.pointee.lastWrite = now
            }
            let id = hdc.currentID
            entry.pointee.idCylinder = id.cylinder
            entry.pointee.idHead = id.head
            entry.pointee.sector = id.sector
        }
    }


    /// Records activity on a floppy drive for the TI Disk Controller, which shares the drives
    /// and their activity records.
    func noteFloppyActivity(_ index: Int, kind: DriveActivity.Kind, id: (cylinder: Int, head: Int, sector: Int)?) {
        let entry = driveActivity + index
        let floppy = floppies[index]
        entry.pointee.cylinder = floppy.cyl
        entry.pointee.head = floppy.side
        let now = scheduler.now
        entry.pointee.lastAccess = now
        switch (kind) {
        case .seek:
            break
        case .read:
            entry.pointee.lastRead = now
        case .write:
            entry.pointee.lastWrite = now
        }
        if let id = id {
            entry.pointee.idCylinder = id.cylinder
            entry.pointee.idHead = id.head
            entry.pointee.sector = id.sector
        }
    }


    init() {
        dsrROM = UnsafeMutablePointer<UInt8>.allocate(capacity: Self.romSize)
        dsrROM.initialize(repeating: 0xff, count: Self.romSize)
        bufferRAM = UnsafeMutablePointer<UInt8>.allocate(capacity: Self.ramSize)
        bufferRAM.initialize(repeating: 0, count: Self.ramSize)
        driveActivity = UnsafeMutablePointer<DriveActivity>.allocate(capacity: Self.floppyCount + Self.hardDiskCount)
        driveActivity.initialize(repeating: DriveActivity(), count: Self.floppyCount + Self.hardDiskCount)
        super.init(cruAddress: Self.cruAddress)

        loadDSR()

        hdc = HDC9234(host: self, scheduler: scheduler)
        hdc.commandLogger = { [unowned self] text, isError in
            // The controller's drive type picks the floppy or hard disk the board connected to it
            var drive = "no drive"
            if (self.hdc.isUsingFloppy) {
                if let floppy = self.hdc.floppy, let index = self.floppies.firstIndex(where: { $0 === floppy }) {
                    drive = "DSK\(index + 1)"
                }
            } else if let disk = self.hdc.harddisk, let index = self.harddisks.firstIndex(where: { $0 === disk }) {
                drive = "WDS\(index + 1)"
            }
            DiskCommandLog.shared.add(time: self.scheduler.now, source: "HDC9234 " + drive, text, isError: isError)
        }
        clock = MM58274C(scheduler: scheduler, mode24: 1, day1: 0)     // 24h, sunday
        motorOnTimer = scheduler.makeTimer { [unowned self] in self.setFloppyMotorsRunning(false) }

        // MAME connects two 5.25" DD drives by default; all four exist here, and follow the
        // type of the inserted image
        for index in 0..<Self.floppyCount {
            let drive = FloppyDrive(scheduler: scheduler, driveType: .drive525DD)
            drive.commitCallback = { [unowned self] drive in self.commitFloppy(drive) }
            floppies.append(drive)
            _ = index
        }

        deviceReset()
        isEnabled = (DiskController.saved == .hfdc)
    }

    /// Loads the DSR ROM from the BIOS folder. Without it the ROM reads >FF and the console
    /// finds no DSR on the card.
    func loadDSR() {
        dsrROM.initialize(repeating: 0xff, count: Self.romSize)
        if let data = BIOSStore.shared.data(.hfdcDSR) {
            data.copyBytes(to: dsrROM, count: min(data.count, Self.romSize))
        }
    }

    deinit {
        dsrROM.deallocate()
        bufferRAM.deallocate()
        driveActivity.deallocate()
    }


    // MARK: Emulated time

    /// Advances the card's emulated time by the CPU cycles of the last instruction.
    @inline(__always)
    func advance(cycles: Int) {
        scheduler.advance(by: EmuTime(cycles) * cyclesToNanoseconds)
    }


    // MARK: Reset

    override func resetCard() {
        deviceReset()
        // MAME resets the drives with the machine. A console reset doesn't power-cycle the PEB,
        // so the hard disks keep spinning; floppy drives only lose their motor state.
        for floppy in floppies {
            floppy.reset()
        }
        hdc.deviceReset()
        // The 9901 keeps latched lines across a reset, so drop INTA explicitly
        TMS9901CRU.shared.setPeripheralInterrupt(.hfdc, asserted: false)
    }

    /// Makes the DSR copy its code to >5000 again. It does so only when these marks (>5038, >503A) are missing, but
    /// after a failed boot the Geneve's boot ROM 0.98 has written over the code and left them, so a retry ran
    /// garbage. MAME hides it: its card isn't reset, so the retry doesn't find it.
    func forgetDSRCode() {
        for offset in 0x2038...0x203b { bufferRAM[offset] = 0 }
    }

    private func deviceReset() {
        romPage = 0
        ramPage = [0x08, 0, 0, 0]
        output1Latch = 0
        output2Latch = 0
        statusLatch = 0x00
        dip = false
        irq = false
        seeSwitches = false
        selected = false
        lastval = 0
        motorOnTimer.reset()
        motorOn = false
        disconnectFloppyDrives()
        disconnectHardDrives()
    }


    // MARK: DIP switches

    /// The DIP switch pair of each floppy drive, from its type: 40 track 8 ms, 80 track 2 ms, or
    /// 80 track HD (MAME's HFDCDIP port; drive 1 = bits 3-2, 2 = 1-0, 3 = 7-6, 4 = 5-4).
    private var dipSwitches: UInt8 {
        let shifts = [2, 0, 6, 4]
        var value: UInt8 = 0
        for (index, drive) in floppies.enumerated() {
            let setting: UInt8
            switch (drive.driveType) {
            case .drive525DD: setting = 0x02
            case .drive525QD, .drive35DD: setting = 0x01
            case .drive35HD: setting = 0x03
            }
            value |= setting << UInt8(shifts[index])
        }
        return value
    }


    // MARK: CRU

    /// CRU bits 0-7: the DIP switches (inverted) when CSEL is set, otherwise IRQ, DMA in progress,
    /// MON*, and WAIT for WDS1.
    override func cruBitName(_ bit: Int) -> String? {
        // Reads: bits 0-7 are status, or the DIP switches while bit 4 is written 1
        let reads = ["IRQ", "DMA in progress", "motor off", "waiting for HD1"]
        let read = (bit < 4) ? "; read: \(reads[bit]) (or DIP switch \(bit))"
                 : (bit < 8) ? "; read: DIP switch \(bit)" : ""
        // Writes decode bits 0-31, repeating
        let decoded = bit & 0x1f
        let write: String?
        switch decoded {
        case 0: write = "card select (ROM at >4000)"
        case 1: write = "controller reset (0 resets)"
        case 2: write = "floppy motor on"
        case 3: write = "ROM page bit 1"
        case 4: write = "ROM page bit 0, show DIP switches"
        case 9...23:
            let window = ["5400", "5800", "5C00"][(decoded - 9) / 5]
            write = "RAM page at >\(window), bit \((decoded - 9) % 5)"
        default: write = nil
        }
        if let write {
            return write + ((decoded != bit) ? " (as bit \(decoded))" : "") + read
        }
        return read.isEmpty ? nil : String(read.dropFirst(2))
    }

    override func readCRUBit(_ cruAddress: UInt16) -> Bool? {
        let bit = Int(cruAddress & 0x7f)
        if (bit < 8) {
            var reply: UInt8
            if (seeSwitches) {
                reply = ~dipSwitches
            } else {
                reply = 0
                if (irq) { reply |= 0x01 }
                if (dip) { reply |= 0x02 }
                if (!motorRunning) { reply |= 0x04 }
                if (waitForHD1) { reply |= 0x08 }
            }
            return ((reply >> UInt8(bit)) & 1) != 0
        }
        return false
    }

    override func writeCRUBit(_ cruAddress: UInt16, _ value: Bool) {
        let bit = Int(cruAddress & 0x1f)
        let data = value ? 1 : 0

        // Handle the page selects right here
        if (bit >= 0x09 && bit < 0x18) {
            // Index 0 stays unchanged; modify indices 1-3
            let index = (bit - 4) / 5
            let mask = 1 << ((bit - 9) % 5)
            if (value) {
                ramPage[index] |= mask
            } else {
                ramPage[index] &= ~mask
            }
            return
        }

        switch (bit) {
        case 0:
            selected = value
            if (Self.debug) {
                Self.logger.info("HFDC: card \(value ? "selected" : "unselected")")
            }
        case 1:
            // RES*: reset the controller
            hdc.reset(asserted: !value)
        case 2:
            hdc.setClockDivider(0, data)
            // Activate motor. When 1, let the motor run continuously. When 0, a simple monoflop
            // circuit keeps the line active for another 4 seconds.
            if (value) {
                motorOnTimer.reset()
                setFloppyMotorsRunning(true)
            } else {
                motorOnTimer.adjust(.msec(4230))
            }
            lastval = data
        case 3:
            hdc.setClockDivider(1, data)
            romPage = value ? (romPage | 2) : (romPage & 0xfd)
        case 4:
            seeSwitches = value
            romPage = value ? (romPage | 1) : (romPage & 0xfe)
        default:
            break
        }
    }


    // MARK: Memory

    override var dsrImageSize: Int { 0x10000 + Self.ramSize }
    override var dsrImagePageSize: Int { 0x1000 }
    override func dsrImageByte(_ offset: Int) -> UInt8 {
        if (offset >= 0x10000) { return bufferRAM[(offset - 0x10000) & (Self.ramSize - 1)] }
        return offset < Self.romSize ? dsrROM[offset] : 0xff
    }
    override func setDSRImageByte(_ offset: Int, _ value: UInt8) {
        if (offset >= 0x10000) { bufferRAM[(offset - 0x10000) & (Self.ramSize - 1)] = value }
    }

    /// ROM pages from 0, the buffer RAM from >10000; the tape, HDC and clock ports aren't memory.
    override func heatOffset(_ address: UInt16) -> Int? {
        let addr = address & 0x1fff
        if ((addr & 0x1ff0) == Self.tapeAddr || (addr & 0x1ff3) == Self.hdcReadAddr || (addr & 0x1fe1) == Self.clockAddr) {
            return nil
        }
        if ((addr & 0x1000) == Self.ramAddr) {
            let bank = Int((addr & 0x0c00) >> 10)
            return 0x10000 + (((ramPage[bank] << 10) | Int(addr & 0x03ff)) & (Self.ramSize - 1))
        }
        if ((addr & 0x0fc0) != 0x0fc0) {
            return (romPage << 12) | Int(addr & 0x0fff)
        }
        return nil
    }

    /// One byte of the card's memory space (MAME's readz). `address` is relative to >4000.
    private func readByte(_ address: UInt16, sideEffects: Bool) -> UInt8 {
        let addr = address & 0x1fff
        guard selected else {
            return 0
        }
        if ((addr & 0x1ff0) == Self.tapeAddr) {
            // Tape: not implemented
            return 0
        }
        if ((addr & 0x1ff3) == Self.hdcReadAddr) {
            let offset = Int((addr >> 2) & 1)
            return sideEffects ? hdc.read(offset) : hdc.peek(offset)
        }
        if ((addr & 0x1fe1) == Self.clockAddr) {
            let offset = Int((addr & 0x001e) >> 1)
            return sideEffects ? clock.read(offset) : clock.peek(offset)
        }
        if ((addr & 0x1000) == Self.ramAddr) {
            // The buffer is not accessible while the controller does DMA
            if (dip) {
                return 0
            }
            let bank = Int((addr & 0x0c00) >> 10)
            return bufferRAM[((ramPage[bank] << 10) | Int(addr & 0x03ff)) & (Self.ramSize - 1)]
        }
        if ((addr & 0x0fc0) != 0x0fc0) {
            return dsrROM[(romPage << 12) | Int(addr & 0x0fff)]
        }
        return 0
    }

    /// One byte written to the card (MAME's write).
    private func writeByte(_ address: UInt16, _ value: UInt8) {
        let addr = address & 0x1fff
        guard selected else {
            return
        }
        if ((addr & 0x1ff0) == Self.tapeAddr) {
            return
        }
        if ((addr & 0x1ff3) == Self.hdcWriteAddr) {
            hdc.write(Int((addr >> 2) & 1), value)
            return
        }
        if ((addr & 0x1fe1) == Self.clockAddr) {
            clock.write(Int((addr & 0x001e) >> 1), value)
            return
        }
        if ((addr & 0x1000) == Self.ramAddr) {
            if (!dip) {
                let bank = Int((addr & 0x0c00) >> 10)
                bufferRAM[((ramPage[bank] << 10) | Int(addr & 0x03ff)) & (Self.ramSize - 1)] = value
            }
        }
        // ROM: ignored
    }

    override func isWritable(_ address: UInt16) -> Bool {
        // Tape, HDC9234 and clock registers, and the buffer RAM at >5000->5FFF; see writeByte
        let addr = address & 0x1fff
        return ((addr & 0x1ff0) == Self.tapeAddr) || ((addr & 0x1ff3) == Self.hdcWriteAddr)
            || ((addr & 0x1fe1) == Self.clockAddr) || ((addr & 0x1000) == Self.ramAddr)
    }

    // The 8-bit bus sees each word access as two byte accesses, even address first (as MAME's datamux)
    override func getByte(_ address: UInt16) -> UInt8 {
        return readByte(address, sideEffects: true)
    }

    override func getWord(_ address: UInt16) -> UInt16 {
        let addr = address & 0x1ffe
        let msb = UInt16(readByte(addr, sideEffects: true))
        let lsb = UInt16(readByte(addr | 1, sideEffects: true))
        return (msb << 8) | lsb
    }

    override func peekWord(_ address: UInt16) -> UInt16 {
        let addr = address & 0x1ffe
        let msb = UInt16(readByte(addr, sideEffects: false))
        let lsb = UInt16(readByte(addr | 1, sideEffects: false))
        return (msb << 8) | lsb
    }

    override func setByte(_ address: UInt16, _ value: UInt8) {
        writeByte(address, value)
    }

    override func setWord(_ address: UInt16, _ value: UInt16) {
        let addr = address & 0x1ffe
        writeByte(addr, UInt8(value >> 8))
        writeByte(addr | 1, UInt8(value & 0x00ff))
    }


    // MARK: Drive lines

    private func floppyIndexCallback(_ floppy: FloppyDrive, _ state: Int) {
        setBits(&statusLatch, HDC9234.dsIndex, state != 0)
        signalDriveStatus()
    }

    private func harddiskIndexCallback(_ harddisk: MFMHardDisk, _ state: Bool) {
        setBits(&statusLatch, HDC9234.dsIndex, state)
        signalDriveStatus()
    }

    private func harddiskReadyCallback(_ harddisk: MFMHardDisk, _ state: Bool) {
        setBits(&statusLatch, HDC9234.dsReady, state)
        signalDriveStatus()
    }

    private func harddiskSkcomCallback(_ harddisk: MFMHardDisk, _ state: Bool) {
        setBits(&statusLatch, HDC9234.dsSkcom, state)
        signalDriveStatus()
    }

    private func setBits(_ byte: inout UInt8, _ mask: UInt8, _ set: Bool) {
        if (set) {
            byte |= mask
        } else {
            byte &= ~mask
        }
    }

    private func bitToIndex(_ value: Int) -> Int {
        if ((value & 0x01) != 0) { return 0 }
        if ((value & 0x02) != 0) { return 1 }
        if ((value & 0x04) != 0) { return 2 }
        if ((value & 0x08) != 0) { return 3 }
        return -1
    }

    /// Notify the controller about the status change
    private func signalDriveStatus() {
        var reply: UInt8 = 0

        // Floppy drives are always ready and seek complete
        if ((output1Latch & 0x10) != 0) {
            reply |= 0x22
            if let floppy = currentFloppy, !floppy.trk00R() {
                reply |= HDC9234.dsTrk00
            }
            // Not in MAME. The DSR tests it before each write
            if let floppy = currentFloppy, floppy.wptR() {
                reply |= HDC9234.dsWrprot
            }
        } else if ((output1Latch & 0xe0) != 0) {
            if let harddisk = currentHarddisk {
                if (harddisk.readyR()) {
                    statusLatch |= HDC9234.dsReady
                    setBits(&statusLatch, HDC9234.dsSkcom, harddisk.seekCompleteR())
                    setBits(&statusLatch, HDC9234.dsTrk00, harddisk.trk00R())
                }
            } else {
                setBits(&statusLatch, HDC9234.dsReady | HDC9234.dsSkcom, false)
            }
        }
        reply |= statusLatch
        hdc.auxbusIn(reply)
    }

    private func connectFloppyUnit(_ index: Int) {
        guard index >= 0 else {
            disconnectFloppyDrives()
            disconnectHardDrives()
            hdc.connectFloppyDrive(nil)
            return
        }
        if (index != currentFloppyIndex) {
            statusLatch = 0
            disconnectFloppyDrives()
            let floppy = floppies[index]
            currentFloppy = floppy
            currentFloppyIndex = index
            floppy.indexPulseCallback = { [unowned self] drive, state in self.floppyIndexCallback(drive, state) }
            hdc.connectFloppyDrive(floppy)
        }
        disconnectHardDrives()
    }

    private func connectHarddiskUnit(_ index: Int) {
        if (index != currentHDIndex) {
            statusLatch = 0
            disconnectHardDrives()
            let harddisk = harddisks[index]
            currentHarddisk = harddisk
            currentHDIndex = index
            if let harddisk = harddisk {
                harddisk.indexPulseCallback = { [unowned self] disk, state in self.harddiskIndexCallback(disk, state) }
                harddisk.readyCallback = { [unowned self] disk, state in self.harddiskReadyCallback(disk, state) }
                harddisk.seekCompleteCallback = { [unowned self] disk, state in self.harddiskSkcomCallback(disk, state) }
            }
            hdc.connectHardDrive(harddisk)
        }
        disconnectFloppyDrives()
    }

    private func disconnectFloppyDrives() {
        currentFloppy?.indexPulseCallback = nil
        currentFloppy = nil
        currentFloppyIndex = -1
    }

    private func disconnectHardDrives() {
        if let harddisk = currentHarddisk {
            harddisk.indexPulseCallback = nil
            harddisk.seekCompleteCallback = nil
        }
        currentHarddisk = nil
        currentHDIndex = -1
    }

    private func setFloppyMotorsRunning(_ run: Bool) {
        motorOn = run
        for floppy in floppies {
            floppy.monW(run ? 0 : 1)
        }
    }


    // MARK: HDC9234Host

    func hdcInterrupt(_ asserted: Bool) {
        irq = asserted
        // INTA* is the peripheral interrupt, INT1 on the 9901
        TMS9901CRU.shared.setPeripheralInterrupt(.hfdc, asserted: asserted)
    }

    func hdcDMARequest(_ asserted: Bool) {
        // The board acknowledges at once
        if (asserted) {
            hdc.dmaack(true)
        }
    }

    func hdcDMAInProgress(_ asserted: Bool) {
        dip = asserted
    }

    func hdcAuxBusOut(_ offset: Int, _ data: UInt8) {
        switch (offset) {
        case HDC9234.inputStatus:
            break
        case HDC9234.outputDMAAddr:
            // Value is dma address byte. Shift previous contents to the left.
            dmaAddress = ((dmaAddress << 8) + Int(data)) & 0xffffff
        case HDC9234.output1:
            // value is output1
            output1Latch = data
            if ((data & 0x10) != 0) {
                // Floppy selected
                connectFloppyUnit(bitToIndex(Int(data & 0x0f)))
            } else {
                let index = bitToIndex(Int((data >> 4) & 0x0f))
                if (index > 0) {
                    connectHarddiskUnit(index - 1)
                } else {
                    // No drive selected
                    disconnectFloppyDrives()
                    disconnectHardDrives()
                    setBits(&statusLatch, HDC9234.dsReady | HDC9234.dsSkcom, false)
                }
            }
        case HDC9234.output2:
            // value is output2
            output2Latch = data
            if let floppy = currentFloppy {
                floppy.ssW(Int(data & 0x01))
                floppy.dirW((data & 0x20) == 0 ? 1 : 0)
                floppy.stpW((data & 0x10) == 0 ? 1 : 0)
            }
            if let harddisk = currentHarddisk {
                harddisk.directionInW((data & 0x20) != 0)
                harddisk.stepW((data & 0x10) != 0)
                harddisk.headselW(Int(data & 0x0f))
            }
            // We are pushing the drive status after OUTPUT2
            signalDriveStatus()
            noteActivity()
        default:
            break
        }
    }

    func hdcDMARead() -> UInt8 {
        noteActivity(.write)    // buffer RAM to disk
        let value = bufferRAM[dmaAddress & 0x7fff]
        dmaAddress = (dmaAddress + 1) & 0x7fff
        return value
    }

    func hdcDMAWrite(_ data: UInt8) {
        noteActivity(.read)     // disk to buffer RAM
        bufferRAM[dmaAddress & 0x7fff] = data
        dmaAddress = (dmaAddress + 1) & 0x7fff
    }


    // MARK: Media (called on the CPU thread, at an instruction boundary)

    /// Inserts a loaded floppy image, switching the drive to the type the image needs.
    func insertFloppy(_ index: Int, image: FloppyImage, format: FloppyImageFormat, driveType: FloppyDriveType, readOnly: Bool, refusesFormat: Bool = false,
                      commit: @escaping (FloppyImage, FloppyImageFormat) -> Void) {
        let drive = floppies[index]
        ejectFloppy(index)
        drive.setDriveType(driveType)
        floppyCommitHandlers[index] = commit
        drive.insert(image, format: format, readOnly: readOnly)
        drive.refusesFormat = refusesFormat
        insertCounts[index] += 1
        if (currentFloppyIndex == index) {
            signalDriveStatus()
        }
    }

    /// Removes a floppy, saving it first if it changed.
    func ejectFloppy(_ index: Int) {
        let drive = floppies[index]
        if (drive.isImageDirty) {
            commitFloppy(drive)
        }
        drive.unload()
        floppyCommitHandlers[index] = nil
    }

    private func commitFloppy(_ drive: FloppyDrive) {
        guard let index = floppies.firstIndex(where: { $0 === drive }),
              let format = drive.outputFormat,
              let image = drive.takeImageForCommit() else {
            return
        }
        floppyCommitHandlers[index]?(image, format)
    }

    /// Saves a floppy that was edited outside the controller, without waiting for its motor to stop.
    func saveFloppy(_ index: Int) {
        commitFloppy(floppies[index])
    }

    /// Saves every changed floppy and hard disk track, as when the app quits.
    func flushAll() {
        for drive in floppies where drive.isImageDirty {
            commitFloppy(drive)
        }
        for harddisk in harddisks {
            harddisk?.flush()
        }
    }

    /// Inserts a hard disk; the drive spins up for 3 seconds (MAME's MFM_HD_CONNECTOR settings).
    func insertHardDisk(_ index: Int, chd: CHDFile) throws {
        ejectHardDisk(index)
        let disk = try MFMHardDisk(scheduler: scheduler, chd: chd, encoding: .mfmByte, spinupms: 3000, cachelines: 20)
        harddisks[index] = disk
        insertCounts[Self.floppyCount + index] += 1
    }

    func ejectHardDisk(_ index: Int) {
        guard let disk = harddisks[index] else {
            return
        }
        if (currentHDIndex == index) {
            disconnectHardDrives()
            hdc.connectHardDrive(nil)
            setBits(&statusLatch, HDC9234.dsReady | HDC9234.dsSkcom, false)
        }
        disk.unload()
        harddisks[index] = nil
    }
}


// MARK: - Saved state

extension MyarcHFDC {
    /// The card, its chips and the drives' mechanisms, on the emulated time they share with the
    /// TI Disk Controller. The images themselves are in their files (flushed before saving).
    struct SavedState: Codable {
        var now: EmuTime
        var bufferRAM: Data
        var romPage: Int
        var ramPage: [Int]
        var statusLatch: UInt8
        var dmaAddress: Int
        var output1Latch: UInt8
        var output2Latch: UInt8
        var lastval: Int
        var selected: Bool
        var seeSwitches: Bool
        var irq: Bool
        var dip: Bool
        var motorOn: Bool
        var motorOnTimer: EmulatedTimerState
        var currentFloppyIndex: Int
        var currentHDIndex: Int
        var hdc: HDC9234.SavedState
        var clock: MM58274C.SavedState
        var floppies: [FloppyDrive.SavedState]
        var harddisks: [MFMHardDisk.SavedState?]
    }

    var savedState: SavedState {
        SavedState(now: scheduler.now, bufferRAM: Data(bytes: bufferRAM, count: Self.ramSize), romPage: romPage,
                   ramPage: ramPage, statusLatch: statusLatch, dmaAddress: dmaAddress, output1Latch: output1Latch,
                   output2Latch: output2Latch, lastval: lastval, selected: selected, seeSwitches: seeSwitches, irq: irq,
                   dip: dip, motorOn: motorOn, motorOnTimer: motorOnTimer.savedState,
                   currentFloppyIndex: currentFloppyIndex, currentHDIndex: currentHDIndex,
                   hdc: hdc.savedState, clock: clock.savedState,
                   floppies: floppies.map { $0.savedState }, harddisks: harddisks.map { $0?.savedState })
    }

    /// After the disks were inserted again. Sets the emulated time the TI Disk Controller restores on too.
    func restore(_ state: SavedState) {
        scheduler.restoreNow(state.now)
        state.bufferRAM.copyBytes(to: bufferRAM, count: min(state.bufferRAM.count, Self.ramSize))
        for (drive, driveState) in zip(floppies, state.floppies) {
            drive.restore(driveState)
        }
        for (disk, diskState) in zip(harddisks, state.harddisks) {
            if let disk = disk, let diskState = diskState {
                disk.restore(diskState)
            }
        }
        disconnectFloppyDrives()
        disconnectHardDrives()
        hdc.connectFloppyDrive(nil)
        hdc.connectHardDrive(nil)
        if (state.currentFloppyIndex >= 0 && state.currentFloppyIndex < floppies.count) {
            connectFloppyUnit(state.currentFloppyIndex)
        } else if (state.currentHDIndex >= 0 && state.currentHDIndex < harddisks.count) {
            connectHarddiskUnit(state.currentHDIndex)
        }
        hdc.restore(state.hdc)
        clock.restore(state.clock)
        if (state.ramPage.count == ramPage.count) {
            ramPage = state.ramPage
        }
        romPage = state.romPage
        statusLatch = state.statusLatch
        dmaAddress = state.dmaAddress
        output1Latch = state.output1Latch
        output2Latch = state.output2Latch
        lastval = state.lastval
        selected = state.selected
        seeSwitches = state.seeSwitches
        irq = state.irq
        dip = state.dip
        motorOn = state.motorOn
        motorOnTimer.restore(state.motorOnTimer)
    }
}
