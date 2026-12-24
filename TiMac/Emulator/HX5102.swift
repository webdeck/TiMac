//
//  HX5102.swift
//  TiMac
//
//  TI's Hexbus floppy drive HX5102: a computer of its own, with a TMS9995, 16K of ROM (ti_hx5102.zip), 4K of RAM, an
//  Intel 8272A and the TP0370 bus controller. See docs/hx5102.md.
//
//  From MAME bus/hexbus/hx5102.cpp and tp0370.cpp (BSD-3-Clause, Michael Zapf).
//
//  It runs on the CPU thread, brought up to the computer's time after each of its instructions. Like the disk
//  controller cards it shares the Myarc HFDC's drives, scheduler and activity records, so only one is fitted.
//

import Foundation


/// A TMS9995 beside the computer's own, for a peripheral that has one. Nothing of the debugger sees it.
final class DriveCPU: InstructionCPU {
    private(set) var pc: UInt16 = 0
    private(set) var wp: UInt16 = 0
    private(set) var st = TMS9900Status()
    private(set) var isIdling = false
    let chip: TMS9995
    var tms9995: TMS9995? { chip }
    let isDebugged = false, debugInstructions = false
    let returnTracker: ReturnTracker? = nil
    var isFetching = false

    init(bus: TMS9995Bus) { chip = TMS9995(bus: bus) }

    func reset() {
        chip.reset()
        isIdling = false
        st.setRawBits(0)
        wp = chip.readWord(0) & 0xfffe
        pc = chip.readWord(2) & 0xfffe
    }

    /// Runs one instruction, and an interrupt if one is due. Returns its CLKOUT cycles.
    func step() -> Int {
        if (isIdling) {
            let start = chip.now
            chip.now += 2
            if let interrupt = chip.interrupt(mask: st.getInterruptMask()) { service(interrupt) }
            return chip.now - start
        }
        chip.beginInstruction(takesInterrupts: true)
        let instruction = TMS9900Instruction(cpu: self)
        instruction.execute()
        if let interrupt = chip.finish(instruction) { service(interrupt) }
        return chip.instructionCycles
    }

    private func service(_ interrupt: TMS9995.Interrupt) {
        isIdling = false
        chip.willService(interrupt)
        performBLWP(interrupt.vector, xopArgumentAddress: nil, instruction: nil)
        st.setRawBits((st.getRawBits() & 0xfe00) | interrupt.mask)
    }

    func fetchAtPC(instruction: TMS9900Instruction?) -> UInt16 {
        defer { pc = pc &+ 2 }
        return chip.prefetchedWord(at: pc) ?? chip.readWord(pc)
    }
    func setPC(_ address: UInt16, instruction: TMS9900Instruction?) { pc = address & 0xfffe }
    func setWP(_ address: UInt16, instruction: TMS9900Instruction?) { wp = address & 0xfffe }
    func setST(_ bits: UInt16) { st.setRawBits(bits) }
    func setIsIdling(_ isIdling: Bool) { self.isIdling = isIdling }
    func readByte(_ address: UInt16, instruction: TMS9900Instruction?) -> UInt8 { chip.readByte(address) }
    func readWord(_ address: UInt16, instruction: TMS9900Instruction?) -> UInt16 { chip.readWord(address) }
    func writeByte(_ address: UInt16, _ value: UInt8, instruction: TMS9900Instruction?) { chip.writeByte(address, value) }
    func writeWord(_ address: UInt16, _ value: UInt16, instruction: TMS9900Instruction?) { chip.writeWord(address, value) }
    func readRegister(_ register: UInt, instruction: TMS9900Instruction?) -> UInt16 { chip.readWord(wp &+ UInt16(register * 2)) }
    func writeRegister(_ register: UInt, _ value: UInt16, instruction: TMS9900Instruction?) {
        chip.writeWord(wp &+ UInt16(register * 2), value)
    }
    func readCRUBit(_ bit: UInt16, instruction: TMS9900Instruction?) -> Bool { chip.readCRUBit(bit) }
    func writeCRUBit(_ bit: UInt16, _ value: Bool, instruction: TMS9900Instruction?) { chip.writeCRUBit(bit, value) }

    func performBLWP(_ address: UInt16, xopArgumentAddress: UInt16?, instruction: TMS9900Instruction?) {
        let old = (wp, pc, st.getRawBits())
        chip.forgetPrefetch()
        wp = chip.readWord(address) & 0xfffe
        writeRegister(15, old.2, instruction: nil)
        writeRegister(14, old.1, instruction: nil)
        writeRegister(13, old.0, instruction: nil)
        if let xopArgumentAddress {
            writeRegister(11, xopArgumentAddress, instruction: nil)
            st.setBit(.X, true)
        }
        pc = chip.readWord(address &+ 2) & 0xfffe
    }

    struct SavedState: Codable {
        fileprivate var pc: UInt16, wp: UInt16, st: UInt16, isIdling: Bool, chip: TMS9995.SavedState
    }
    var savedState: SavedState { SavedState(pc: pc, wp: wp, st: st.getRawBits(), isIdling: isIdling, chip: chip.savedState) }
    func restore(_ state: SavedState) {
        (pc, wp, isIdling) = (state.pc, state.wp, state.isIdling)
        st.setRawBits(state.st)
        chip.restore(state.chip)
    }
}


final class HX5102: HexbusDevice, TMS9995Bus {
    static let driveCount = 4
    /// The monoflops for the motors and the watchdog of a transfer (200 kΩ with 47 and 10 µF), as the TI Disk Controller's
    private static let motorPulse: EmuTime = .seconds(0.33 * 200_000 * 47e-6), motorRetrigger: EmuTime = .seconds(47e-6 * 220)
    private static let watchdogPulse: EmuTime = .seconds(0.33 * 200_000 * 10e-6), watchdogRetrigger: EmuTime = .seconds(10e-6 * 220)

    /// The TP0370's registers
    fileprivate struct BusController: Codable {
        var transmit: UInt8 = 0xf0, received: UInt8 = 0
        var isInhibited = true, isDisabled = true
        var isBAVLow = false, isHSKLow = false
        var hasInterrupt = false, isMessageComing = false, hasMessageStarted = false, isAnswering = false
    }

    private unowned let hfdc: MyarcHFDC
    private var scheduler: EmulatedScheduler { hfdc.scheduler }
    private var cpu: DriveCPU! = nil
    private let fdc: I8272A
    private var motorTimer: EmulatedTimer! = nil, watchdogTimer: EmulatedTimer! = nil

    private var rom = [UInt8](repeating: 0xff, count: 0x4000)
    private var ram = [UInt8](repeating: 0, count: 0x1000)
    private var controller = BusController()
    /// Two 74LS259s: 1 motor, 3 step inward, 5 step, 6 watchdog, 7 releases the 8272A's reset, 8-11 drives, 14 wait states
    private var latch: UInt16 = 0
    private var motorStart: EmuTime = -.infinity, watchdogStart: EmuTime = -.infinity
    private var isMotorOn = false, isWatchdogOn = false
    private var hasIRQ = false, hasDRQ = false
    /// READY is low: the CPU waits for the 8272A
    private var isHeld = false
    /// The computer's time, in the scheduler's
    private var target: EmuTime = 0
    private var thirdsLeft = 0

    /// Fitted: chosen in Settings > Disks, on a computer with a Hexbus
    private(set) var isEnabled = false
    private(set) var hasROM = false
    private var selectedFloppy: Int? {
        let selected = latch >> 8 & 0x0f
        return selected.nonzeroBitCount == 1 ? selected.trailingZeroBitCount : nil
    }

    init(hfdc: MyarcHFDC) {
        self.hfdc = hfdc
        fdc = I8272A(scheduler: hfdc.scheduler)
        super.init()
        cpu = DriveCPU(bus: self)
        motorTimer = scheduler.makeTimer { [unowned self] in self.setMotor(false) }
        watchdogTimer = scheduler.makeTimer { [unowned self] in
            self.isWatchdogOn = false
            self.isHeld = false
        }
        fdc.irqCallback = { [unowned self] state in
            self.hasIRQ = state
            if (state) { self.isHeld = false }
        }
        fdc.drqCallback = { [unowned self] state in
            self.hasDRQ = state
            if (state) { self.isHeld = false }
        }
        fdc.transferCallback = { [unowned self] isRead in self.noteActivity(isRead ? .read : .write, id: self.fdc.lastID) }
        fdc.commandLogger = { [unowned self] text, isError in
            let drive = self.selectedFloppy.map { "DSK\($0 + 1) side \(self.hfdc.floppies[$0].side)" } ?? "no drive"
            DiskCommandLog.shared.add(time: self.scheduler.now, source: "8272A " + drive, text, isError: isError)
        }
        loadROM()
    }

    func loadROM() {
        rom = [UInt8](repeating: 0xff, count: 0x4000)
        let parts = [BIOSStore.shared.data(.hx5102ROM1), BIOSStore.shared.data(.hx5102ROM2)]
        for (i, part) in parts.enumerated() {
            if let part { rom.replaceSubrange(i * 0x2000..<i * 0x2000 + min(part.count, 0x2000), with: part.prefix(0x2000)) }
        }
        hasROM = parts.allSatisfy { $0 != nil }
    }

    /// Plugs the drive into `newBus`, or unplugs it. Run it on the CPU thread, inside a system reset's `prepare`.
    func fit(on newBus: Hexbus?) {
        if (bus !== newBus) { bus?.disconnect(self) }
        isEnabled = newBus != nil && hasROM
        if (isEnabled) { newBus?.connect(self) }
        reset()
    }

    func reset() {
        latch = 0
        controller = BusController()
        releaseLines()
        motorTimer.reset()
        watchdogTimer.reset()
        (motorStart, watchdogStart) = (-.infinity, -.infinity)
        (isWatchdogOn, isHeld) = (false, false)
        fdc.setFloppy(nil)
        fdc.setReset(true)
        guard isEnabled else { return }
        ram = [UInt8](repeating: 0, count: 0x1000)
        for floppy in hfdc.floppies { floppy.reset() }
        setMotor(false)
        target = scheduler.now
        cpu.reset()
    }

    /// Runs the drive for the computer's last instruction, `cycles` of 333 ns.
    func advance(cycles: Int) {
        target += EmuTime(cycles) * 333
        while (scheduler.now < target) {
            // A held CPU looks at READY each cycle
            let steps = isHeld ? 1 : cpu.step()
            // A cycle is 333⅓ ns, but the scheduler's times must be whole ones
            let time = steps * 1000 + thirdsLeft
            thirdsLeft = time % 3
            scheduler.advance(by: EmuTime(time / 3))
        }
    }


    /// Whether a file is open: the ROM keeps the TI Disk Controller's file buffers, but in its RAM at >E1D2 (found by
    /// opening and closing files). Each has 6 bytes, a descriptor record and a sector, and closing one clears its name.
    var hasOpenFiles: Bool {
        let base = 0x01d2
        guard ram[base + 1] == 0xaa else { return false }
        return (0..<Int(min(4, ram[base + 5]))).contains { ram[base + 12 + 518 * $0] != 0 }
    }


    /// For the MCP server's `state`
    var stateDescription: String {
        "HX5102 PC >\(cpu.pc.hex()) WP >\(cpu.wp.hex())  drive \(selectedFloppy.map { "DSK\($0 + 1)" } ?? "none")  motor \(isMotorOn ? "on" : "off")"
            + "  \(isHeld ? "waiting for the 8272A" : "running")  file open \(hasOpenFiles)"
    }


    // MARK: The CPU's bus

    /// READY is high at a reset, which turns the automatic wait states off
    func cycles(for address: UInt16, isRead: Bool) -> Int { 1 }

    func read(_ address: UInt16) -> UInt8 {
        switch address {
        case 0xf7e0: return fdc.status()
        case 0xf7e4: return fdc.readData()
        case 0xf7e2, 0xf7ea: return fdc.readDMA()
        case 0xf7f0, 0xf7f8: return controller.received << 4
        case 0xf7f2, 0xf7fa: return readControllerStatus()
        default: return peek(address)
        }
    }

    func write(_ address: UInt16, _ value: UInt8) {
        switch address {
        case 0xe000..<0xf000: ram[Int(address & 0xfff)] = value
        case 0xf7e8: fdc.writeData(value)
        case 0xf7ec: isHeld = isMotorOn && isWatchdogOn && q(14) && !hasIRQ && !hasDRQ
        case 0xf7e2, 0xf7ea: fdc.writeDMA(value)
        case 0xf7f0, 0xf7f8: controller.transmit = value
        case 0xf7f2, 0xf7fa: writeControl(value)
        default: break
        }
    }

    func peek(_ address: UInt16) -> UInt8 {
        switch address {
        case ..<0xc000: return rom[Int(address & 0x3fff)]
        case 0xe000..<0xf000: return ram[Int(address & 0xfff)]
        default: return 0
        }
    }

    func willScanKeyboard() {}


    // MARK: CRU (>17E0)

    private func q(_ bit: Int) -> Bool { latch & (1 << bit) != 0 }

    func readCRUBit(_ bit: UInt16) -> Bool {
        switch bit {
        case 0x0bf0: return hasIRQ
        case 0x0bf1: return isMotorOn
        case 0x0bf2: return isWatchdogOn
        case 0x0bf4...0x0bf7: return true     // the DIP switches: 40 tracks
        default: return false
        }
    }

    func writeCRUBit(_ bit: UInt16, _ value: Bool) {
        guard bit & 0xfff0 == 0x0bf0 else { return }
        let n = Int(bit & 0x0f)
        let old = q(n)
        latch = value ? latch | (1 << n) : latch & ~(1 << n)
        let floppy = selectedFloppy.map { hfdc.floppies[$0] }
        switch n {
        case 1: if (value && !old) { triggerMotor() }
        case 3: floppy?.dirW(value ? 0 : 1)
        case 5:
            floppy?.stpW(value ? 0 : 1)
            if (value) { noteActivity(.seek) }
        case 6: if (value && !old) { triggerWatchdog() }
        case 7: fdc.setReset(!value)
        case 8...11:
            fdc.setFloppy(floppy)
            if (floppy != nil) { noteActivity(.seek) }
        case 14: if (!value) { isHeld = false }
        default: break
        }
    }

    private func triggerMotor() {
        guard scheduler.now - motorStart >= Self.motorRetrigger else { return }
        motorStart = scheduler.now
        motorTimer.adjust(Self.motorPulse)
        setMotor(true)
    }

    private func setMotor(_ isOn: Bool) {
        isMotorOn = isOn
        if (!isOn) { isHeld = false }
        for floppy in hfdc.floppies { floppy.monW(isOn ? 0 : 1) }
    }

    private func triggerWatchdog() {
        guard scheduler.now - watchdogStart >= Self.watchdogRetrigger else { return }
        watchdogStart = scheduler.now
        watchdogTimer.adjust(Self.watchdogPulse)
        isWatchdogOn = true
    }

    private func noteActivity(_ kind: DriveActivity.Kind, id: (cylinder: Int, head: Int, sector: Int)? = nil) {
        guard let selectedFloppy else { return }
        hfdc.noteFloppyActivity(selectedFloppy, kind: kind, id: id)
    }


    // MARK: Bus controller (TP0370, or 1052911)

    private func readControllerStatus() -> UInt8 {
        let state: UInt8
        if (controller.hasMessageStarted) { state = 0xc0 }
        else if (controller.hasInterrupt) { state = 0x80 }
        else { state = controller.isDisabled || controller.isInhibited ? 0x40 : 0 }
        controller.hasMessageStarted = false
        return state | (controller.isBAVLow ? 0x20 : 0) | (controller.isHSKLow ? 0x10 : 0)
    }

    private func writeControl(_ value: UInt8) {
        let isBAVLow = value & 0x20 != 0, isHSKLow = value & 0x10 != 0
        controller.isDisabled = value & 0x80 != 0
        controller.isInhibited = value & 0x40 != 0
        if (isHSKLow && controller.hasInterrupt) {
            controller.hasInterrupt = false
            return
        }
        // Answering: the handshake it makes itself isn't a nibble to take
        if (isHSKLow) { controller.isAnswering = true }
        let lines = Hexbus.lines(nibble: controller.transmit >> 4, isBAVLow: isBAVLow, isHSKLow: isHSKLow)
        let level = otherLines & lines
        controller.isBAVLow = level & Hexbus.bav == 0
        controller.isHSKLow = level & Hexbus.hsk == 0
        setLines(lines)
    }

    override func busChanged(_ bus: Hexbus) {
        let (wasBAVLow, wasHSKLow) = (controller.isBAVLow, controller.isHSKLow)
        controller.isBAVLow = bus.isBAVLow
        controller.isHSKLow = bus.isHSKLow
        guard !controller.isDisabled else { return }
        if (controller.isBAVLow && !wasBAVLow) {
            controller.isInhibited = false
            controller.isMessageComing = true
        } else if (!controller.isBAVLow && wasBAVLow) {
            controller.isAnswering = false
        }
        guard !controller.isInhibited, controller.isHSKLow, !wasHSKLow, !controller.isAnswering else { return }
        controller.received = bus.nibble
        controller.hasMessageStarted = controller.isMessageComing && !controller.hasMessageStarted
        if (controller.hasMessageStarted) { controller.isMessageComing = false }
        // It holds the handshake until its CPU has taken the nibble
        latchHSK()
        controller.hasInterrupt = true
    }


    // MARK: Saved state

    /// Restored after the HFDC, which sets the emulated time and the drives' mechanisms.
    struct SavedState: Codable {
        fileprivate var cpu: DriveCPU.SavedState, fdc: I8272A.SavedState, controller: BusController
        fileprivate var ram: [UInt8], latch: UInt16, ownLines: UInt8
        fileprivate var motorTimer: EmulatedTimerState, watchdogTimer: EmulatedTimerState
        fileprivate var motorStart: EmuTime, watchdogStart: EmuTime, target: EmuTime
        fileprivate var isMotorOn: Bool, isWatchdogOn: Bool, hasIRQ: Bool, hasDRQ: Bool, isHeld: Bool
    }

    var savedState: SavedState {
        SavedState(cpu: cpu.savedState, fdc: fdc.savedState, controller: controller, ram: ram, latch: latch, ownLines: ownLines,
                   motorTimer: motorTimer.savedState, watchdogTimer: watchdogTimer.savedState,
                   motorStart: motorStart, watchdogStart: watchdogStart, target: target,
                   isMotorOn: isMotorOn, isWatchdogOn: isWatchdogOn, hasIRQ: hasIRQ, hasDRQ: hasDRQ, isHeld: isHeld)
    }

    func restore(_ state: SavedState) {
        guard state.ram.count == ram.count else { return }
        (ram, latch) = (state.ram, state.latch)
        cpu.restore(state.cpu)
        fdc.setFloppy(selectedFloppy.map { hfdc.floppies[$0] })
        fdc.restore(state.fdc)
        motorTimer.restore(state.motorTimer)
        watchdogTimer.restore(state.watchdogTimer)
        (motorStart, watchdogStart, target) = (state.motorStart, state.watchdogStart, state.target)
        (isMotorOn, isWatchdogOn, hasIRQ, hasDRQ, isHeld) = (state.isMotorOn, state.isWatchdogOn, state.hasIRQ, state.hasDRQ, state.isHeld)
        restoreLines(state.ownLines)
        controller = state.controller
    }
}
