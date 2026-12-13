//
//  TIDiskController.swift
//  TiMac
//
//  The TI Disk Controller card (PHP1240): an FD1771 at >5FF0->5FFE, CRU >1100, three
//  single-density drives (DSK1-DSK3), and an 8K DSR ROM. Ported from MAME's
//  devices/bus/ti99/peb/ti_fdc.cpp (LGPL-2.1+, Michael Zapf).
//
//  It shares the Myarc HFDC's drives, scheduler and activity records, so the Disks menu, the
//  Disk Explorer and the menu bar lights work with either card. Both answer CRU >1100, so only one
//  is fitted at a time (Settings > Disks).
//

import Foundation


final class TIDiskController: DSRMemoryPool {
    static let cruAddress: UInt16 = 0x0880     // R12 >1100
    static let driveCount = 3
    private static let romSize = 0x2000
    /// The 74123 motor monoflop: 0.33 × 200 kΩ × 47 µF, retriggered no sooner than C × 220 s
    private static let motorPulse: EmuTime = .seconds(0.33 * 200_000 * 47e-6)
    private static let retriggerDelay: EmuTime = .seconds(47e-6 * 220)
    private static let cyclesToNanoseconds: EmuTime = 333
    /// How far the wait loop advances emulated time per step, in CPU cycles
    private static let waitStepCycles = 4

    private unowned let hfdc: MyarcHFDC
    private var scheduler: EmulatedScheduler { return hfdc.scheduler }
    let fdc: WDFDC
    private let dsrROM: UnsafeMutablePointer<UInt8>

    private var motorTimer: EmulatedTimer! = nil
    private var motorTriggerTime: EmuTime = -.infinity

    /// The 74LS259 CRU latch (U23): bit 0 card select, 1 motor trigger, 2 wait states, 3 head
    /// load, 4-6 drive selects, 7 side
    private var crulatch: UInt8 = 0
    private var selected: Bool { return (crulatch & 0x01) != 0 }
    private var dvena = false
    private var drqLine = false
    private var irqLine = false
    private var hldLine = false
    private var selectedFloppy = 0      // 1-3, 0 = none

    /// CPU cycles spent in wait states during the last access, already run on the scheduler
    private var waitCycles = 0
    private var prepaidCycles = 0

    var isMotorOn: Bool { return dvena }


    init(hfdc: MyarcHFDC) {
        self.hfdc = hfdc
        fdc = WDFDC(variant: .fd1771, clockPeriod: 1000, scheduler: hfdc.scheduler)
        dsrROM = UnsafeMutablePointer<UInt8>.allocate(capacity: Self.romSize)
        dsrROM.initialize(repeating: 0xff, count: Self.romSize)
        super.init(cruAddress: Self.cruAddress)

        loadDSR()

        motorTimer = scheduler.makeTimer { [unowned self] in self.dvenaW(false) }
        fdc.intrqCallback = { [unowned self] state in self.irqLine = state }
        fdc.drqCallback = { [unowned self] state in self.drqLine = state }
        fdc.hldCallback = { [unowned self] state in self.hldLine = state }
        fdc.transferCallback = { [unowned self] isRead in self.noteTransfer(isRead) }
        fdc.commandLogger = { [unowned self] text, isError in
            let drive = (self.selectedFloppy > 0) ? "DSK\(self.selectedFloppy) side \(self.hfdc.floppies[self.selectedFloppy - 1].side)" : "no drive"
            DiskCommandLog.shared.add(time: self.scheduler.now, source: "FD1771 " + drive, text, isError: isError)
        }

        deviceReset()
        fdc.deviceReset()
        isEnabled = (DiskController.saved == .tiFDC)
    }

    deinit {
        dsrROM.deallocate()
    }

    /// Loads the DSR ROM (`ti99_fdc.zip`). Without it the ROM reads >FF and the console finds no
    /// DSR on the card.
    func loadDSR() {
        dsrROM.initialize(repeating: 0xff, count: Self.romSize)
        if let low = BIOSStore.shared.data(.tiFDCDSRLow) {
            low.copyBytes(to: dsrROM, count: min(low.count, 0x1000))
        }
        if let high = BIOSStore.shared.data(.tiFDCDSRHigh) {
            high.copyBytes(to: dsrROM + 0x1000, count: min(high.count, 0x1000))
        }
    }


    // MARK: Emulated time

    /// Advances emulated time by the CPU cycles of the last instruction, less any wait states
    /// that were already run during it.
    @inline(__always)
    func advance(cycles: Int) {
        var cycles = cycles
        if (prepaidCycles > 0) {
            let used = min(prepaidCycles, cycles)
            prepaidCycles -= used
            cycles -= used
        }
        if (cycles > 0) {
            scheduler.advance(by: EmuTime(cycles) * Self.cyclesToNanoseconds)
        }
    }

    override func takeWaitCycles() -> Int {
        let cycles = waitCycles
        waitCycles = 0
        return cycles
    }

    /// The card's wait state logic (MAME's operate_ready_line): an access to the chip with wait
    /// states armed (CRU bit 2) holds READY low while no DRQ or INTRQ is pending and the motor
    /// turns. The CPU is held here while emulated time runs on; the cycles are added to the
    /// instruction so the CPU keeps its absolute schedule.
    private func waitWhileNotReady() {
        while ((crulatch & 0x04) != 0 && !drqLine && !irqLine && dvena) {
            scheduler.advance(by: EmuTime(Self.waitStepCycles) * Self.cyclesToNanoseconds)
            waitCycles += Self.waitStepCycles
            prepaidCycles += Self.waitStepCycles
        }
    }


    // MARK: Reset

    override func resetCard() {
        deviceReset()
        for floppy in hfdc.floppies {
            floppy.reset()
        }
        fdc.deviceReset()
    }

    private func deviceReset() {
        drqLine = false
        irqLine = false
        motorTimer.reset()
        motorTriggerTime = -.infinity
        dvenaW(false)
        crulatch = 0
        selectedFloppy = 0
        fdc.setFloppy(nil)
        waitCycles = 0
    }

    override func disable() {
        // Hand the drives back: stop listening to them
        fdc.setFloppy(nil)
        selectedFloppy = 0
    }


    // MARK: CRU

    /// CRU read bits: 0 HLD, 1-3 drive 1-3 selected (with the motor on), 4 DVENA*, 5 0, 6 1,
    /// 7 side.
    override func cruBitName(_ bit: Int) -> String? {
        let writes = ["card select (ROM at >4000)", "motor strobe", "wait states", "HLT (not wired)",
                      "select drive 1", "select drive 2", "select drive 3", "side select"]
        let reads = ["head loaded", "drive 1 selected", "drive 2 selected", "drive 3 selected",
                     "motor off", "always 0", "always 1", "side"]
        return (bit < 8) ? "\(writes[bit]); read: \(reads[bit])" : nil
    }

    override func readCRUBit(_ cruAddress: UInt16) -> Bool? {
        let bit = Int(cruAddress & 0x7f)
        guard bit < 8 else {
            return false
        }
        switch (bit) {
        case 0: return hldLine
        case 1: return (crulatch & 0x10) != 0 && dvena
        case 2: return (crulatch & 0x20) != 0 && dvena
        case 3: return (crulatch & 0x40) != 0 && dvena
        case 4: return !dvena
        case 5: return false
        case 6: return true
        default: return (crulatch & 0x80) != 0
        }
    }

    override func writeCRUBit(_ cruAddress: UInt16, _ value: Bool) {
        let bit = Int(cruAddress & 0x7f)
        guard bit < 8 else {
            return
        }
        let mask = UInt8(1 << bit)
        let old = (crulatch & mask) != 0
        if (value) {
            crulatch |= mask
        } else {
            crulatch &= ~mask
        }
        if (old == value) {
            return
        }

        switch (bit) {
        case 1:
            // KACLK: a rising edge triggers the motor monoflop
            if (value) {
                triggerMotor()
            }
        case 4, 5, 6:
            selectDrive(bit - 3, value)
        case 7:
            // Side select
            if (selectedFloppy > 0) {
                hfdc.floppies[selectedFloppy - 1].ssW(value ? 1 : 0)
            }
        default:
            // 0: card select (the memory bus maps the ROM); 2: wait states; 3: HLT, not wired
            break
        }
    }

    private func triggerMotor() {
        let now = scheduler.now
        if (motorTimer.isEnabled) {
            // Retriggering, but not if called too quickly
            if (now - motorTriggerTime >= Self.retriggerDelay) {
                motorTimer.adjust(Self.motorPulse)
                motorTriggerTime = now
            }
        } else {
            motorTimer.adjust(Self.motorPulse)
            motorTriggerTime = now
            dvenaW(true)
        }
    }

    private func dvenaW(_ state: Bool) {
        dvena = state
        // The monoflop is connected to the READY line
        fdc.forceReady = state
        for floppy in hfdc.floppies.prefix(Self.driveCount) {
            floppy.monW(state ? 0 : 1)
        }
    }

    private func selectDrive(_ n: Int, _ state: Bool) {
        if (!state) {
            // Only when no select bit is set, unselect all drives
            if ((crulatch & 0x70) == 0) {
                fdc.setFloppy(nil)
                selectedFloppy = 0
            }
        } else {
            selectedFloppy = n
            let floppy = hfdc.floppies[n - 1]
            fdc.setFloppy(floppy)
            floppy.ssW((crulatch & 0x80) != 0 ? 1 : 0)
            noteSeek()
        }
    }


    // MARK: Memory

    override func dsrImageByte(_ offset: Int) -> UInt8 { dsrROM[offset & (Self.romSize - 1)] }

    /// The FD1771's ports at >5FF0->5FFF aren't memory.
    override func heatOffset(_ address: UInt16) -> Int? {
        let addr = address & 0x1fff
        return (addr & 0x1ff0) == 0x1ff0 ? nil : Int(addr)
    }

    /// One byte of the card's memory space (MAME's readz). `address` is relative to >4000.
    private func readByte(_ address: UInt16, sideEffects: Bool) -> UInt8 {
        let addr = address & 0x1fff
        guard selected else {
            return 0
        }
        // Read ports of the 1771 at >5FF0, 2, 4, 6 (data inverted on the card)
        if ((addr & 0x1ff1) == 0x1ff0) {
            if (sideEffects) {
                waitWhileNotReady()
            }
            if ((addr & 9) == 0) {
                let reg = Int((addr >> 1) & 3)
                return sideEffects ? fdc.read(reg) : fdc.peek(reg)
            }
            // The write ports read the ROM's last bytes on the card, as in MAME
        }
        return dsrROM[Int(addr)]
    }

    /// One byte written to the card (MAME's write): the 1771's write ports at >5FF8, A, C, E.
    private func writeByte(_ address: UInt16, _ value: UInt8) {
        let addr = address & 0x1fff
        guard selected else {
            return
        }
        if ((addr & 0x1ff1) == 0x1ff0) {
            waitWhileNotReady()
            if ((addr & 9) == 8) {
                let reg = Int((addr >> 1) & 3)
                fdc.write(reg, value)
                if (reg == 0) {
                    noteSeek()
                }
            }
        }
    }

    override func isWritable(_ address: UInt16) -> Bool {
        // The 1771's write ports, >5FF8, A, C and E
        return (address & 0x1ff9) == 0x1ff8
    }

    // The 8-bit bus sees each word access as two byte accesses, even address first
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


    // MARK: Activity (Disk Explorer and menu bar lights)

    private func noteSeek() {
        guard selectedFloppy > 0 else {
            return
        }
        hfdc.noteFloppyActivity(selectedFloppy - 1, kind: .seek, id: nil)
    }

    private func noteTransfer(_ isRead: Bool) {
        guard selectedFloppy > 0 else {
            return
        }
        hfdc.noteFloppyActivity(selectedFloppy - 1, kind: isRead ? .read : .write, id: fdc.lastID)
    }
}


// MARK: - Saved state

extension TIDiskController {
    /// Restored after the HFDC, which sets the emulated time and the drives' mechanisms.
    struct SavedState: Codable {
        var motorTimer: EmulatedTimerState
        var motorTriggerTime: EmuTime
        var crulatch: UInt8
        var dvena: Bool
        var drqLine: Bool
        var irqLine: Bool
        var hldLine: Bool
        var selectedFloppy: Int
        var waitCycles: Int
        var prepaidCycles: Int
        var fdc: WDFDC.SavedState
    }

    var savedState: SavedState {
        SavedState(motorTimer: motorTimer.savedState, motorTriggerTime: motorTriggerTime, crulatch: crulatch,
                   dvena: dvena, drqLine: drqLine, irqLine: irqLine, hldLine: hldLine, selectedFloppy: selectedFloppy,
                   waitCycles: waitCycles, prepaidCycles: prepaidCycles, fdc: fdc.savedState)
    }

    func restore(_ state: SavedState) {
        motorTimer.restore(state.motorTimer)
        motorTriggerTime = state.motorTriggerTime
        crulatch = state.crulatch
        dvena = state.dvena
        drqLine = state.drqLine
        irqLine = state.irqLine
        hldLine = state.hldLine
        waitCycles = state.waitCycles
        prepaidCycles = state.prepaidCycles
        selectedFloppy = (1...Self.driveCount).contains(state.selectedFloppy) ? state.selectedFloppy : 0
        fdc.setFloppy(selectedFloppy > 0 ? hfdc.floppies[selectedFloppy - 1] : nil)
        fdc.restore(state.fdc)
    }
}
