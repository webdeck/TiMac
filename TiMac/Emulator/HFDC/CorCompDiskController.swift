//
//  CorCompDiskController.swift
//  TiMac
//
//  The CorComp Disk Controller cards, CRU >1100, drives DSK1-DSK4, double density:
//  - the original PEB-DCC: a WD2793 at 1 MHz, PALs u2 (decoder) and u1 (selector), DSR v8.9 in
//    two 8K EPROMs (ti99_ccdcc.zip)
//  - the Rev A board: a WD1773 at 8 MHz, PALs u12 and u6, the Millers Graphics DSR in two 8K
//    EPROMs (ti99_ccfdc.zip)
//  Both drive their CRU through a TMS9901 on the card. Ported from MAME's
//  devices/bus/ti99/peb/cc_fdc.cpp (LGPL-2.1+, Michael Zapf).
//
//  Like the TI Disk Controller, it shares the Myarc HFDC's drives, scheduler and activity
//  records, and sits at CRU >1100, so only one controller is fitted at a time (Settings > Disks).
//

import Foundation


final class CorCompDiskController: DSRMemoryPool {
    static let cruAddress: UInt16 = 0x0880     // R12 >1100
    static let driveCount = 4
    private static let romSize = 0x4000
    private static let ramSize = 0x80
    /// The 74123 motor monoflop: 0.33 × 100 kΩ × 47 µF, retriggered no sooner than C × 220 s
    private static let motorPulse: EmuTime = .seconds(0.33 * 100_000 * 47e-6)
    private static let retriggerDelay: EmuTime = .seconds(47e-6 * 220)
    private static let cyclesToNanoseconds: EmuTime = 333
    private static let waitStepCycles = 4

    /// Head step time DIP switches: two bits per drive (DSK1 in bits 0-1), 0 = 15 ms, 1 = 10 ms,
    /// 2 = 6 ms, 3 = 3 ms. Read live by the DSR through the 9901.
    static let headStepKey = "CorCompHeadStep"
    static let defaultHeadStep = 0xaa       // 6 ms on every drive, as MAME
    static let headStepTitles = ["15 ms", "10 ms", "6 ms", "3 ms"]

    typealias DSR = (name: String, title: String, roms: [BIOSStore.ROM])

    /// The DSR choices, MAME's first. Rev A's two Millers Graphics builds of October 1986 are each also
    /// patched to leave the TI title screen alone (tools/make-corcomp-title-rom.py) and share the second
    /// EPROM. CorComp's 1984 DSR runs on both cards, with
    /// its own menu screen or in a version that skips it.
    static func dsrs(revA: Bool) -> [DSR] {
        let dsrs1984: [DSR] = [
            ("1984", "CorComp, 1984, menu screen", [.corcomp1984DSRLow, .corcomp1984DSRHigh]),
            ("1984-title", "CorComp, 1984, TI title screen", [.corcomp1984TitleDSR])]
        guard revA else {
            return [("v89", "CorComp v8.9", [.corcompDSRLow, .corcompDSRHigh])] + dsrs1984
        }
        return [
            ("oct23", "Millers Graphics, Oct 23, 1986", [.corcompRevADSRLow, .corcompRevADSRHigh]),
            ("oct23-title", "Millers Graphics, Oct 23, 1986, TI title screen", [.corcompRevATitleDSRLow, .corcompRevADSRHigh]),
            ("oct11", "Millers Graphics, Oct 11, 1986", [.corcompRevAOct11DSRLow, .corcompRevADSRHigh]),
            ("oct11-title", "Millers Graphics, Oct 11, 1986, TI title screen", [.corcompRevAOct11TitleDSRLow, .corcompRevADSRHigh])] + dsrs1984
    }

    static func dsrKey(revA: Bool) -> String { revA ? "CorCompRevADSR" : "CorCompDSR" }

    static func hasROMs(_ dsr: DSR) -> Bool { dsr.roms.allSatisfy { BIOSStore.shared.data($0) != nil } }

    /// The DSR `loadDSR` uses for a choice: MAME's when a file for it is missing
    static func loadedDSR(_ preferred: String?, revA: Bool) -> DSR {
        let all = dsrs(revA: revA)
        return all.first { $0.name == preferred && hasROMs($0) } ?? all[0]
    }

    let isRevA: Bool
    private unowned let hfdc: MyarcHFDC
    private var scheduler: EmulatedScheduler { return hfdc.scheduler }
    let fdc: WDFDC
    private let dsrROM: UnsafeMutablePointer<UInt8>
    private var ram = [UInt8](repeating: 0, count: CorCompDiskController.ramSize)

    private var motorTimer: EmulatedTimer! = nil
    private var motorTriggerTime: EmuTime = -.infinity
    private var motorOn = false

    // The card's TMS9901: P0-P15 latches and which pins are outputs
    private var pioOutput: UInt16 = 0
    private var pioDirection: UInt16 = 0
    private var clockMode = false
    /// The 9901's interrupt mask (bits 1-15); its INTREQ isn't connected
    private var intMask: UInt16 = 0

    /// Set by writes to P0 and P11 only, as MAME's callbacks set them
    private var cardSelected = false
    private var bankSelected = false
    private var drqLine = false
    private var irqLine = false
    private var hldLine = false
    private var selectedFloppy = 0      // 1-4, 0 = none

    private var waitCycles = 0
    private var prepaidCycles = 0

    var isMotorOn: Bool { return motorOn }
    var name: String { return isRevA ? "CorComp Disk Controller Rev A" : "CorComp Disk Controller" }


    init(hfdc: MyarcHFDC, revA: Bool) {
        self.hfdc = hfdc
        self.isRevA = revA
        fdc = revA ? WDFDC(variant: .wd1773, clockPeriod: 125, scheduler: hfdc.scheduler)
                   : WDFDC(variant: .wd2793, clockPeriod: 1000, scheduler: hfdc.scheduler)
        dsrROM = UnsafeMutablePointer<UInt8>.allocate(capacity: Self.romSize)
        dsrROM.initialize(repeating: 0xff, count: Self.romSize)
        super.init(cruAddress: Self.cruAddress)

        loadDSR()

        motorTimer = scheduler.makeTimer { [unowned self] in self.motorW(false) }
        fdc.intrqCallback = { [unowned self] state in self.irqLine = state }
        fdc.drqCallback = { [unowned self] state in self.drqLine = state }
        fdc.hldCallback = { [unowned self] state in self.hldLine = state }
        fdc.transferCallback = { [unowned self] isRead in self.noteTransfer(isRead) }
        fdc.commandLogger = { [unowned self] text, isError in
            let drive = (self.selectedFloppy > 0) ? "DSK\(self.selectedFloppy) side \(self.hfdc.floppies[self.selectedFloppy - 1].side)" : "no drive"
            DiskCommandLog.shared.add(time: self.scheduler.now, source: "\(self.fdc.variant.name) " + drive, text, isError: isError)
        }

        deviceReset()
        fdc.deviceReset()
        isEnabled = (DiskController.saved == (revA ? .corcompRevA : .corcomp))
    }

    deinit {
        dsrROM.deallocate()
    }

    /// Loads the DSR, two 8K EPROMs. Without them the ROM reads >FF and the console finds no
    /// DSR on the card.
    func loadDSR() {
        dsrROM.initialize(repeating: 0xff, count: Self.romSize)
        let roms = Self.loadedDSR(UserDefaults.standard.string(forKey: Self.dsrKey(revA: isRevA)), revA: isRevA).roms
        var offset = 0
        for rom in roms {      // two 8K files or one of 16K
            guard let data = BIOSStore.shared.data(rom) else { break }
            let count = min(data.count, Self.romSize - offset)
            data.copyBytes(to: dsrROM + offset, count: count)
            offset += count
        }
    }

    static var headSteps: Int {
        let value = UserDefaults.standard.object(forKey: headStepKey) as? Int
        return (value ?? defaultHeadStep) & 0xff
    }


    // MARK: Emulated time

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

    /// The selector PAL's READY output (MAME's ready_out): with wait states armed (P2), an access
    /// to the controller at an address ending in 6 or E holds READY low while no DRQ or INTRQ is
    /// pending and the motor turns. Emulated time runs on; the cycles go into the instruction.
    private func waitWhileNotReady(_ addr: UInt16) {
        // The original card's u1 checks the address ends in 6 or E; the Rev A's U10 checks A13-A14
        // and the selector PAL A15 = 0, which come to the same
        guard pin(2), (addr & 7) == 6 else {
            return
        }
        while (!drqLine && !irqLine && motorOn) {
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
        // The 9901's reset makes every pin an input
        pioOutput = 0
        pioDirection = 0
        cardSelected = false
        bankSelected = false
        clockMode = false
        intMask = 0
        selectedFloppy = 0
        fdc.setFloppy(nil)
        waitCycles = 0
    }

    override func disable() {
        fdc.setFloppy(nil)
        selectedFloppy = 0
    }


    // MARK: The card's TMS9901

    /// A P pin: its latch if it's an output, else what drives it (MAME's read_bit for P0-P15)
    private func pin(_ n: Int) -> Bool {
        if ((pioDirection & (1 << n)) != 0) {
            return (pioOutput & (1 << n)) != 0
        }
        return input(n <= 6 ? 16 + n : 22 - n)
    }

    /// The 9901's inputs (MAME's tms9901_input): INT1-INT8 the head step switches (closed reads
    /// 0), INT10/P12 the WD's HLD, INT13/P9 the motor monoflop off; the rest float high.
    private func input(_ line: Int) -> Bool {
        let switches = Self.headSteps
        // Switch n is bit n-1 of the setting
        let switchForLine = [1: 8, 2: 1, 3: 7, 4: 5, 5: 3, 6: 2, 7: 4, 8: 6]
        if let sw = switchForLine[line] {
            return (switches & (1 << (sw - 1))) == 0
        }
        switch (line) {
        case 10: return hldLine
        case 13: return !motorOn
        default: return true
        }
    }

    /// The decoder PAL: the original card answers >1100->117E, the Rev A >1100->113E. Its
    /// inverted S0 puts P0 (the card select, by convention) at CRU >1100: 9901 bit = bit ^ 16.
    private func ninetyOhOneBit(_ cruBit: UInt16) -> Int? {
        let bit = Int(cruBit & 0x7f)
        guard bit < (isRevA ? 32 : 64) else {
            return nil
        }
        return (bit & 0x1f) ^ 0x10
    }

    override func cruBitName(_ bit: Int) -> String? {
        guard let n = ninetyOhOneBit(UInt16(bit)) else {
            return nil
        }
        if (n == 0) {
            return "9901 control bit (clock mode)"
        }
        if (n < 16) {
            let inputs = [1: "head step switch 8", 2: "head step switch 1", 3: "head step switch 7", 4: "head step switch 5",
                          5: "head step switch 3", 6: "head step switch 2", 7: "head step switch 4", 8: "head step switch 6",
                          10: "HLD", 13: "motor off"]
            return "9901 INT\(n)" + (inputs[n].map { ": \($0)" } ?? "")
        }
        let p = n - 16
        let outputs = ["card select (ROM at >4000)", "motor strobe", "wait states", isRevA ? "not connected" : "HLT",
                       "select DSK1", "select DSK2", "select DSK3", "side select", "select DSK4", "motor off (read)",
                       "DDEN (single density)", "ROM bank", "HLD (read)", "", "", ""]
        return "9901 P\(p)" + (outputs[p].isEmpty ? "" : ": \(outputs[p])")
    }

    override func readCRUBit(_ cruAddress: UInt16) -> Bool? {
        guard let n = ninetyOhOneBit(cruAddress) else {
            return false
        }
        if (n == 0) {
            return clockMode
        }
        if (n > 15) {
            return pin(n - 16)
        }
        // shortcut: no clock mode reads (the decrementer); the DSRs don't use the card's timer.
        // Port MAME's tms9901 clock if one does.
        if (n > 6 && (pioDirection & (1 << (22 - n))) != 0) {
            return (pioOutput & (1 << (22 - n))) != 0
        }
        return input(n)
    }

    override func writeCRUBit(_ cruAddress: UInt16, _ value: Bool) {
        guard let n = ninetyOhOneBit(cruAddress) else {
            return
        }
        if (n == 0) {
            clockMode = value
            return
        }
        if (n < 16) {
            if (!clockMode) {
                if (value) { intMask |= 1 << n } else { intMask &= ~(1 << n) }
            }
            return
        }
        let p = n - 16
        let mask = UInt16(1) << p
        let old = pin(p)
        pioDirection |= mask
        if (value) { pioOutput |= mask } else { pioOutput &= ~mask }

        switch (p) {
        case 0:
            cardSelected = value
        case 11:
            bankSelected = value
        case 1:
            // The motor monoflop triggers on a rising edge
            if (value && !old) {
                triggerMotor()
            }
        case 3:
            if (!isRevA) {
                fdc.hltW(value)
            }
        case 4, 5, 6, 8:
            selectDrive(value)
        case 7:
            if (selectedFloppy > 0) {
                hfdc.floppies[selectedFloppy - 1].ssW(value ? 1 : 0)
            }
        case 10:
            fdc.ddenW(value)
        default:
            // 2: wait states (read by waitWhileNotReady)
            break
        }
    }

    private func triggerMotor() {
        let now = scheduler.now
        if (motorTimer.isEnabled) {
            if (now - motorTriggerTime >= Self.retriggerDelay) {
                motorTimer.adjust(Self.motorPulse)
                motorTriggerTime = now
            }
        } else {
            motorTimer.adjust(Self.motorPulse)
            motorTriggerTime = now
            motorW(true)
        }
    }

    /// All the motors run from the monoflop, which also forces the controller ready
    private func motorW(_ state: Bool) {
        motorOn = state
        fdc.forceReady = state
        for floppy in hfdc.floppies.prefix(Self.driveCount) {
            floppy.monW(state ? 0 : 1)
        }
    }

    /// MAME's select_dsk: a set bit selects the lowest-numbered drive whose bit is set; the
    /// drives are unselected only when no bit is set.
    private func selectDrive(_ state: Bool) {
        let selects = [pin(4), pin(5), pin(6), pin(8)]
        if (!state) {
            if (!selects.contains(true)) {
                fdc.setFloppy(nil)
                selectedFloppy = 0
            }
        } else if let index = selects.firstIndex(of: true) {
            selectedFloppy = index + 1
            let floppy = hfdc.floppies[index]
            fdc.setFloppy(floppy)
            floppy.ssW(pin(7) ? 1 : 0)
            noteSeek()
        }
    }


    // MARK: Memory

    private enum Target { case ram, wdc, rom, none }

    /// The PALs' selection (MAME's selectram, selectwdc and selectdsr). `addr` is >0000->1FFF.
    private func target(_ addr: UInt16, write: Bool) -> Target {
        guard cardSelected else {
            return .none
        }
        let full = addr | 0x4000
        let ramAddressed = (full & 0xff80) == 0x4000 && bankSelected
        let wdcAddressed = (full & 0xff80) == 0x5f80
        if (ramAddressed) {
            return .ram
        }
        // Rev A: A12 must match /WE (reads >5FF0-6, writes >5FF8-E). MAME's u1 for the original
        // card ignores A12, but then the 9900's read-before-write of MOVB *R2,@>5FFE reads the
        // data register and drops DRQ, so every byte is written twice: reads at >5FF8-E are kept
        // off the chip here too. The DSR reads only at >5FF0-6.
        let a12 = (addr & 8) != 0
        if (wdcAddressed && (addr & 1) == 0 && (isRevA ? a12 == write : (write || !a12))) {
            return .wdc
        }
        // The original card's u1 keeps the whole controller block off the EPROM
        if (wdcAddressed && !isRevA) {
            return .none
        }
        return write ? .none : .rom
    }

    override var dsrImageSize: Int { Self.romSize + Self.ramSize }
    override func dsrImageByte(_ offset: Int) -> UInt8 {
        offset < Self.romSize ? dsrROM[offset] : ram[(offset - Self.romSize) & (Self.ramSize - 1)] & 0xf0
    }
    override func setDSRImageByte(_ offset: Int, _ value: UInt8) {
        if (offset >= Self.romSize) { ram[(offset - Self.romSize) & (Self.ramSize - 1)] = value }
    }

    /// ROM (both banks) and the card's RAM; the WD2793's ports aren't memory.
    override func heatOffset(_ address: UInt16) -> Int? {
        let addr = address & 0x1fff
        switch (target(addr, write: false)) {
        case .rom: return (bankSelected ? 0x2000 : 0) | Int(addr)
        case .ram: return 0x4000 | Int(addr & 0x7f)
        case .wdc, .none: return nil
        }
    }

    private func readByte(_ address: UInt16, sideEffects: Bool) -> UInt8 {
        let addr = address & 0x1fff
        if (sideEffects && cardSelected && ((addr | 0x4000) & 0xff80) == 0x5f80 && (addr & 1) == 0) {
            waitWhileNotReady(addr)
        }
        switch (target(addr, write: false)) {
        case .ram:
            return ram[Int(addr & 0x7f)] & 0xf0     // a 1K × 4 SRAM: the high nibble only
        case .wdc:
            let reg = Int((addr >> 1) & 3)
            return sideEffects ? fdc.read(reg) : fdc.peek(reg)
        case .rom:
            return dsrROM[(bankSelected ? 0x2000 : 0) | Int(addr)]
        case .none:
            return 0
        }
    }

    private func writeByte(_ address: UInt16, _ value: UInt8) {
        let addr = address & 0x1fff
        if (cardSelected && ((addr | 0x4000) & 0xff80) == 0x5f80 && (addr & 1) == 0) {
            waitWhileNotReady(addr)
        }
        switch (target(addr, write: true)) {
        case .ram:
            ram[Int(addr & 0x7f)] = value & 0xf0
        case .wdc:
            let reg = Int((addr >> 1) & 3)
            fdc.write(reg, value)
            if (reg == 0) {
                noteSeek()
            }
        default:
            break
        }
    }

    override func isWritable(_ address: UInt16) -> Bool {
        let addr = address & 0x1fff
        return (addr & 0x1f80) == 0x1f80 || (addr & 0x1f80) == 0
    }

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

extension CorCompDiskController {
    /// Restored after the HFDC, which sets the emulated time and the drives' mechanisms.
    struct SavedState: Codable {
        var motorTimer: EmulatedTimerState
        var motorTriggerTime: EmuTime
        var motorOn: Bool
        var pioOutput: UInt16
        var pioDirection: UInt16
        var cardSelected: Bool
        var bankSelected: Bool
        var clockMode: Bool
        var intMask: UInt16
        var ram: [UInt8]
        var drqLine: Bool
        var irqLine: Bool
        var hldLine: Bool
        var selectedFloppy: Int
        var waitCycles: Int
        var prepaidCycles: Int
        var fdc: WDFDC.SavedState
    }

    var savedState: SavedState {
        SavedState(motorTimer: motorTimer.savedState, motorTriggerTime: motorTriggerTime, motorOn: motorOn,
                   pioOutput: pioOutput, pioDirection: pioDirection, cardSelected: cardSelected, bankSelected: bankSelected, clockMode: clockMode, intMask: intMask, ram: ram,
                   drqLine: drqLine, irqLine: irqLine, hldLine: hldLine, selectedFloppy: selectedFloppy,
                   waitCycles: waitCycles, prepaidCycles: prepaidCycles, fdc: fdc.savedState)
    }

    func restore(_ state: SavedState) {
        motorTimer.restore(state.motorTimer)
        motorTriggerTime = state.motorTriggerTime
        motorOn = state.motorOn
        fdc.forceReady = motorOn
        pioOutput = state.pioOutput
        pioDirection = state.pioDirection
        cardSelected = state.cardSelected
        bankSelected = state.bankSelected
        clockMode = state.clockMode
        intMask = state.intMask
        if (state.ram.count == Self.ramSize) {
            ram = state.ram
        }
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
