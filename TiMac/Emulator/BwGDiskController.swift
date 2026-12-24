//
//  BwGDiskController.swift
//  TiMac
//
//  SNUG's BwG disk controller, CRU >1100, drives DSK1-DSK4, double density: a WD1773 at 8 MHz, a
//  32K DSR EPROM in four banks (ti99_bwg.zip), 2K of SRAM in two at >5C00, and an MM58274C clock.
//  Ported from MAME's devices/bus/ti99/peb/bwg.cpp (LGPL-2.1+, Michael Zapf).
//
//  Like the TI Disk Controller, it shares the Myarc HFDC's drives, scheduler and activity records,
//  and sits at CRU >1100, so only one controller is fitted at a time (Settings > Disks).
//

import Foundation


final class BwGDiskController: DSRMemoryPool {
    static let cruAddress: UInt16 = 0x0880     // R12 >1100
    static let driveCount = 4
    /// The DIP switches, read by the DSR through the CRU
    static let slowStepKey = "BwGSlowStep"          // 1: 20 ms instead of 6
    static let showClockKey = "BwGShowClock"        // 2: date and time on the title screen
    static let drivesKey = "BwGDrives"              // 3 and 4: DSK1 to this one (1-4)

    private static let romSize = 0x8000
    private static let ramSize = 0x800
    /// The motor monoflop, as the TI Disk Controller's
    private static let motorPulse: EmuTime = .seconds(0.33 * 200_000 * 47e-6)
    private static let retriggerDelay: EmuTime = .seconds(47e-6 * 220)
    private static let cyclesToNanoseconds: EmuTime = 333
    private static let waitStepCycles = 4

    private unowned let hfdc: MyarcHFDC
    private var scheduler: EmulatedScheduler { return hfdc.scheduler }
    let fdc: WDFDC
    private let clock: MM58274C
    private var dsrROM = [UInt8](repeating: 0xff, count: romSize)
    private var ram = [UInt8](repeating: 0, count: ramSize)

    private var motorTimer: EmulatedTimer! = nil
    private var motorTriggerTime: EmuTime = -.infinity
    private var isMotorOn = false
    private var drqLine = false
    private var irqLine = false
    private var selectedFloppy = 0      // 1-4, 0 = none

    /// The two 74HC259s: 0 card on, 1 motor strobe, 2 wait states, 3 head load, 4-6 DSK1-DSK3,
    /// 7 side, 8 DSK4, 10 single density, 11 and 15 ROM bank, 13 RAM bank, 14 clock
    private var latch: UInt16 = 0

    /// CPU cycles spent in wait states during the last access, already run on the scheduler
    private var waitCycles = 0
    private var prepaidCycles = 0

    private func q(_ bit: Int) -> Bool { latch & (1 << bit) != 0 }
    private var romBank: Int { (q(15) ? 0x4000 : 0) | (q(11) ? 0x2000 : 0) }
    private var ramBank: Int { q(13) ? 0x400 : 0 }


    init(hfdc: MyarcHFDC) {
        self.hfdc = hfdc
        fdc = WDFDC(variant: .wd1773, clockPeriod: 125, scheduler: hfdc.scheduler)
        // MAME starts the week on Sunday here, but the DSR's day names start on Monday (it shows Friday on a Thursday)
        clock = MM58274C(scheduler: hfdc.scheduler, mode24: 1, day1: 1)
        super.init(cruAddress: Self.cruAddress)
        loadDSR()

        motorTimer = scheduler.makeTimer { [unowned self] in self.motorW(false) }
        fdc.intrqCallback = { [unowned self] state in self.irqLine = state }
        fdc.drqCallback = { [unowned self] state in self.drqLine = state }
        fdc.transferCallback = { [unowned self] isRead in self.noteActivity(isRead ? .read : .write, id: self.fdc.lastID) }
        fdc.commandLogger = { [unowned self] text, isError in
            let drive = (self.selectedFloppy > 0) ? "DSK\(self.selectedFloppy) side \(self.hfdc.floppies[self.selectedFloppy - 1].side)" : "no drive"
            DiskCommandLog.shared.add(time: self.scheduler.now, source: "WD1773 " + drive, text, isError: isError)
        }

        deviceReset()
        fdc.deviceReset()
        isEnabled = (DiskController.saved == .bwg)
    }

    /// Without its ROM the card reads >FF and the console finds no DSR.
    func loadDSR() {
        dsrROM = [UInt8](repeating: 0xff, count: Self.romSize)
        if let data = BIOSStore.shared.data(.bwgDSR) {
            dsrROM.replaceSubrange(0..<min(data.count, Self.romSize), with: data.prefix(Self.romSize))
        }
    }


    // MARK: Emulated time (as TIDiskController)

    @inline(__always)
    func advance(cycles: Int) {
        let used = min(prepaidCycles, cycles)
        prepaidCycles -= used
        if (cycles > used) {
            scheduler.advance(by: EmuTime(cycles - used) * Self.cyclesToNanoseconds)
        }
    }

    override func takeWaitCycles() -> Int {
        let cycles = waitCycles
        waitCycles = 0
        return cycles
    }

    /// MAME's operate_ready_line: the CPU is held while no DRQ or INTRQ is pending and the motor turns.
    private func waitWhileNotReady() {
        while (q(2) && !drqLine && !irqLine && isMotorOn) {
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
        motorW(false)
        latch = 0
        fdc.ddenW(false)
        selectedFloppy = 0
        fdc.setFloppy(nil)
        waitCycles = 0
    }

    override func disable() {
        fdc.setFloppy(nil)
        selectedFloppy = 0
    }


    // MARK: CRU

    override func cruBitName(_ bit: Int) -> String? {
        let writes = ["card on", "motor strobe", "wait states", "head load (not wired)", "select DSK1", "select DSK2",
                      "select DSK3", "side select", "select DSK4", nil, "single density", "ROM bank bit 0", nil,
                      "RAM bank", "clock at >5FE0", "ROM bank bit 1"]
        let reads = ["DSK4 connected", "DSK1 connected", "DSK2 connected", "DSK3 connected", "DIP 1 (step rate)",
                     "DIP 2 (show clock)", "DIP 3 (drives)", "DIP 4 (drives)"]
        guard bit < 16, let write = writes[bit] else { return nil }
        return bit < 8 ? "\(write); read: \(reads[bit])" : write
    }

    override func readCRUBit(_ cruAddress: UInt16) -> Bool? {
        let defaults = UserDefaults.standard
        let drives = (defaults.object(forKey: Self.drivesKey) as? Int ?? Self.driveCount) - 1
        // A switch that's on reads 0; all four drives are connected
        switch cruAddress & 0x7f {
        case 0...3: return true
        case 4: return !defaults.bool(forKey: Self.slowStepKey)
        case 5: return !defaults.bool(forKey: Self.showClockKey)
        case 6: return drives & 1 == 0
        case 7: return drives & 2 == 0
        default: return false
        }
    }

    override func writeCRUBit(_ cruAddress: UInt16, _ value: Bool) {
        let bit = Int(cruAddress & 0x0f)
        guard q(bit) != value else { return }
        latch = value ? latch | (1 << bit) : latch & ~(1 << bit)
        switch bit {
        case 1:
            if (value) { triggerMotor() }
        case 4, 5, 6:
            selectDrive(bit - 3, value)
        case 7:
            if (selectedFloppy > 0) { hfdc.floppies[selectedFloppy - 1].ssW(value ? 1 : 0) }
        case 8:
            selectDrive(4, value)
        case 10:
            fdc.ddenW(value)
        default:
            break
        }
    }

    private func triggerMotor() {
        let now = scheduler.now
        // Retriggering, but not if called too quickly
        if (motorTimer.isEnabled && now - motorTriggerTime < Self.retriggerDelay) { return }
        motorTimer.adjust(Self.motorPulse)
        motorTriggerTime = now
        if (!isMotorOn) { motorW(true) }
    }

    private func motorW(_ state: Bool) {
        isMotorOn = state
        fdc.forceReady = state      // the monoflop is the chip's READY line
        for floppy in hfdc.floppies.prefix(Self.driveCount) {
            floppy.monW(state ? 0 : 1)
        }
    }

    private func selectDrive(_ n: Int, _ state: Bool) {
        if (state) {
            selectedFloppy = n
            let floppy = hfdc.floppies[n - 1]
            fdc.setFloppy(floppy)
            floppy.ssW(q(7) ? 1 : 0)
            noteActivity(.seek)
        } else if (latch & 0x0170) == 0 {
            // The DSR selects the new drive before it unselects the old one
            fdc.setFloppy(nil)
            selectedFloppy = 0
        }
    }


    // MARK: Memory

    override var dsrImageSize: Int { Self.romSize + Self.ramSize }
    override func dsrImageByte(_ offset: Int) -> UInt8 {
        offset < Self.romSize ? dsrROM[offset] : ram[(offset - Self.romSize) & (Self.ramSize - 1)]
    }
    override func setDSRImageByte(_ offset: Int, _ value: UInt8) {
        if (offset >= Self.romSize) { ram[(offset - Self.romSize) & (Self.ramSize - 1)] = value }
    }

    private enum Target { case rom(Int), ram(Int), fdcRead(Int), fdcWrite(Int), clock(Int) }

    private func target(_ address: UInt16) -> Target {
        let addr = Int(address & 0x1fff)
        guard addr & 0x1c00 == 0x1c00 else { return .rom(romBank | addr) }
        if (q(14)) {
            if (addr & 0x1fe1 == 0x1fe0) { return .clock((addr & 0x1e) >> 1) }
        } else if (addr & 0x1ff1 == 0x1ff0) {
            return addr & 8 == 0 ? .fdcRead((addr >> 1) & 3) : .fdcWrite((addr >> 1) & 3)
        }
        return .ram(ramBank | (addr & 0x3ff))
    }

    /// ROM from 0, the RAM at >8000; the chips' ports aren't memory.
    override func heatOffset(_ address: UInt16) -> Int? {
        switch target(address) {
        case .rom(let offset): return offset
        case .ram(let offset): return Self.romSize + offset
        default: return nil
        }
    }

    private func readByte(_ address: UInt16, sideEffects: Bool) -> UInt8 {
        guard q(0) else { return 0 }
        // The console's multiplexer reads the odd byte first; >5FF7 is the one that waits
        if (sideEffects && address & 0x1fff == 0x1ff7 && !q(14)) { waitWhileNotReady() }
        switch target(address) {
        case .rom(let offset): return dsrROM[offset]
        case .fdcRead(let register): return sideEffects ? fdc.read(register) : fdc.peek(register)
        case .clock(let register): return sideEffects ? clock.read(register) : clock.peek(register)
        case .ram(let offset): return ram[offset]
        case .fdcWrite: return ram[ramBank | Int(address & 0x3ff)]   // as MAME: RAM shows through
        }
    }

    private func writeByte(_ address: UInt16, _ value: UInt8) {
        guard q(0) else { return }
        if (address & 0x1fff == 0x1fff && !q(14)) { waitWhileNotReady() }
        switch target(address) {
        case .fdcWrite(let register):
            fdc.write(register, value)
            if (register == 0) { noteActivity(.seek) }
        case .clock(let register): clock.write(register, value)
        case .ram(let offset): ram[offset] = value
        case .fdcRead: ram[ramBank | Int(address & 0x3ff)] = value
        case .rom: break
        }
    }

    override func isWritable(_ address: UInt16) -> Bool { address & 0x1c00 == 0x1c00 }

    override func getByte(_ address: UInt16) -> UInt8 { readByte(address, sideEffects: true) }

    override func getWord(_ address: UInt16) -> UInt16 {
        let addr = address & 0x1ffe
        let lsb = UInt16(readByte(addr | 1, sideEffects: true))
        return UInt16(readByte(addr, sideEffects: true)) << 8 | lsb
    }

    override func peekWord(_ address: UInt16) -> UInt16 {
        let addr = address & 0x1ffe
        return UInt16(readByte(addr, sideEffects: false)) << 8 | UInt16(readByte(addr | 1, sideEffects: false))
    }

    override func setByte(_ address: UInt16, _ value: UInt8) { writeByte(address, value) }

    override func setWord(_ address: UInt16, _ value: UInt16) {
        let addr = address & 0x1ffe
        writeByte(addr | 1, UInt8(value & 0x00ff))
        writeByte(addr, UInt8(value >> 8))
    }

    private func noteActivity(_ kind: DriveActivity.Kind, id: (cylinder: Int, head: Int, sector: Int)? = nil) {
        guard selectedFloppy > 0 else { return }
        hfdc.noteFloppyActivity(selectedFloppy - 1, kind: kind, id: id)
    }


    // MARK: Saved state

    /// Restored after the HFDC, which sets the emulated time and the drives' mechanisms.
    struct SavedState: Codable {
        var motorTimer: EmulatedTimerState
        var motorTriggerTime: EmuTime
        var latch: UInt16
        var ram: [UInt8]
        var isMotorOn: Bool, drqLine: Bool, irqLine: Bool
        var selectedFloppy: Int
        var waitCycles: Int
        var prepaidCycles: Int
        var fdc: WDFDC.SavedState
        var clock: MM58274C.SavedState
    }

    var savedState: SavedState {
        SavedState(motorTimer: motorTimer.savedState, motorTriggerTime: motorTriggerTime, latch: latch, ram: ram,
                   isMotorOn: isMotorOn, drqLine: drqLine, irqLine: irqLine, selectedFloppy: selectedFloppy,
                   waitCycles: waitCycles, prepaidCycles: prepaidCycles, fdc: fdc.savedState, clock: clock.savedState)
    }

    func restore(_ state: SavedState) {
        motorTimer.restore(state.motorTimer)
        motorTriggerTime = state.motorTriggerTime
        latch = state.latch
        if (state.ram.count == Self.ramSize) { ram = state.ram }
        isMotorOn = state.isMotorOn
        drqLine = state.drqLine
        irqLine = state.irqLine
        waitCycles = state.waitCycles
        prepaidCycles = state.prepaidCycles
        selectedFloppy = (1...Self.driveCount).contains(state.selectedFloppy) ? state.selectedFloppy : 0
        fdc.setFloppy(selectedFloppy > 0 ? hfdc.floppies[selectedFloppy - 1] : nil)
        fdc.restore(state.fdc)
        clock.restore(state.clock)
    }
}
