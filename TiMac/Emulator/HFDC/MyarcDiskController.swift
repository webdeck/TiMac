//
//  MyarcDiskController.swift
//  TiMac
//
//  The Myarc Disk Controller Card (DDCC-1), CRU >1100, drives DSK1-DSK4, double density: a
//  WD1770 or WD1772 at 8 MHz, a 74LS259 CRU latch, a 74LS251 CRU read multiplexer, an 8K DSR
//  EPROM in two 4K banks at >4000 (ti99_ddcc1.zip), 2K of SRAM at >5000, and the controller at
//  the odd addresses >5F01->5F07. Ported from MAME's devices/bus/ti99/peb/myarcfdc.cpp
//  (LGPL-2.1+, Michael Zapf).
//
//  Like the TI Disk Controller, it shares the Myarc HFDC's drives, scheduler and activity
//  records, and sits at CRU >1100, so only one controller is fitted at a time (Settings > Disks).
//

import Foundation


final class MyarcDiskController: DSRMemoryPool {
    static let cruAddress: UInt16 = 0x0880     // R12 >1100
    static let driveCount = 4
    private static let romSize = 0x2000
    private static let ramSize = 0x800
    private static let cyclesToNanoseconds: EmuTime = 333

    /// Settings > Disks: the controller chip (WD1772 when true), read at reset as MAME does
    static let chipKey = "MyarcDDCCWD1772"
    /// SW2, the Turbo switch (not on every card)
    static let turboKey = "MyarcDDCCTurbo"
    /// SW1, head step time per drive (DSK1 in bit 0): set = 20 ms on the WD1770, 2 ms on the
    /// WD1772; clear = 6 ms
    static let headStepKey = "MyarcDDCCHeadStep"

    private unowned let hfdc: MyarcHFDC
    private var scheduler: EmulatedScheduler { return hfdc.scheduler }
    /// Cards were built with either chip; `fdc` is the one the setting chose at the last reset
    private let wd1770: WDFDC
    private let wd1772: WDFDC
    private(set) var fdc: WDFDC
    private let dsrROM: UnsafeMutablePointer<UInt8>
    private var ram = [UInt8](repeating: 0, count: MyarcDiskController.ramSize)

    /// The 74LS259's outputs: 0 card enable, 1 WD reset (active low), 2 side, 3 ROM bank and
    /// DDEN, 4-7 DSK1-DSK4 select
    private var latch: UInt8 = 0
    private var selectedFloppy = 0      // 1-4, 0 = none

    var name: String { return "Myarc Disk Controller" }
    var isWD1772: Bool { return fdc === wd1772 }
    private var cardSelected: Bool { return (latch & 0x01) != 0 }
    private var bankSelected: Bool { return (latch & 0x08) != 0 }


    init(hfdc: MyarcHFDC) {
        self.hfdc = hfdc
        wd1770 = WDFDC(variant: .wd1770, clockPeriod: 125, scheduler: hfdc.scheduler)
        wd1772 = WDFDC(variant: .wd1772, clockPeriod: 125, scheduler: hfdc.scheduler)
        fdc = UserDefaults.standard.bool(forKey: Self.chipKey) ? wd1772 : wd1770
        dsrROM = UnsafeMutablePointer<UInt8>.allocate(capacity: Self.romSize)
        dsrROM.initialize(repeating: 0xff, count: Self.romSize)
        super.init(cruAddress: Self.cruAddress)

        loadDSR()

        for chip in [wd1770, wd1772] {
            chip.disableMotorControl = true
            chip.monCallback = { [unowned self] state in self.monW(state) }
            chip.transferCallback = { [unowned self] isRead in self.noteTransfer(isRead) }
            chip.commandLogger = { [unowned self, unowned chip] text, isError in
                let drive = (self.selectedFloppy > 0) ? "DSK\(self.selectedFloppy) side \(self.hfdc.floppies[self.selectedFloppy - 1].side)" : "no drive"
                DiskCommandLog.shared.add(time: self.scheduler.now, source: "\(chip.variant.name) " + drive, text, isError: isError)
            }
        }

        deviceReset()
        fdc.deviceReset()
        isEnabled = (DiskController.saved == .myarcDDCC)
    }

    deinit {
        dsrROM.deallocate()
    }

    /// Loads the DSR EPROM. Without it the ROM reads >FF and the console finds no DSR.
    func loadDSR() {
        dsrROM.initialize(repeating: 0xff, count: Self.romSize)
        if let data = BIOSStore.shared.data(.myarcDDCCDSR) {
            data.copyBytes(to: dsrROM, count: min(data.count, Self.romSize))
        }
    }


    // MARK: Emulated time

    @inline(__always)
    func advance(cycles: Int) {
        scheduler.advance(by: EmuTime(cycles) * Self.cyclesToNanoseconds)
    }


    // MARK: Reset

    override func resetCard() {
        deviceReset()
        for floppy in hfdc.floppies {
            floppy.reset()
        }
        // MAME picks the chip from the CONTROLLER setting at reset
        fdc.setFloppy(nil)
        fdc = UserDefaults.standard.bool(forKey: Self.chipKey) ? wd1772 : wd1770
        fdc.deviceReset()
    }

    private func deviceReset() {
        latch = 0
        selectedFloppy = 0
        fdc.setFloppy(nil)
    }

    override func disable() {
        fdc.setFloppy(nil)
        selectedFloppy = 0
    }


    // MARK: CRU

    /// The LS251 and LS259 answer >1100->11FE; A12-A14 pick the bit, so it repeats every 8
    override func cruBitName(_ bit: Int) -> String? {
        let names = ["card enable / INTRQ", "WD reset / DRQ", "side select / Turbo switch", "ROM bank and DDEN",
                     "select DSK1 / DSK4 head step", "select DSK2 / DSK3 head step",
                     "select DSK3 / DSK2 head step", "select DSK4 / DSK1 head step"]
        return names[bit & 7]
    }

    override func readCRUBit(_ cruAddress: UInt16) -> Bool? {
        let bit = Int(cruAddress & 7)
        switch (bit) {
        case 0: return fdc.intrq
        case 1: return fdc.drq
        case 2: return UserDefaults.standard.bool(forKey: Self.turboKey)
        case 3: return false    // not connected
        default:
            // Bit 4 reads DSK4's switch ... bit 7 DSK1's; a closed switch (20 ms/2 ms) reads 0
            let steps = UserDefaults.standard.integer(forKey: Self.headStepKey)
            return (steps & (1 << (7 - bit))) == 0
        }
    }

    override func writeCRUBit(_ cruAddress: UInt16, _ value: Bool) {
        let bit = Int(cruAddress & 7)
        let mask = UInt8(1) << bit
        let old = (latch & mask) != 0
        guard old != value else {
            return
        }
        if (value) { latch |= mask } else { latch &= ~mask }

        switch (bit) {
        case 1:
            fdc.mrW(value)
        case 2:
            if (selectedFloppy > 0) {
                hfdc.floppies[selectedFloppy - 1].ssW(value ? 1 : 0)
            }
        case 3:
            fdc.ddenW(value)
        case 4...7:
            selectDrive(value)
        default:
            // 0: card enable, read by the memory decode
            break
        }
    }

    /// MAME's drivesel_w: the lowest-numbered selected drive wins; the DSR selects the new drive
    /// before it unselects the old one, so drives are unselected only when no bit is set.
    private func selectDrive(_ state: Bool) {
        let selects = (latch >> 4) & 0x0f
        if (!state) {
            if (selects == 0) {
                fdc.setFloppy(nil)
                selectedFloppy = 0
            }
        } else if (selects != 0) {
            let index = selects.trailingZeroBitCount
            selectedFloppy = index + 1
            let floppy = hfdc.floppies[index]
            fdc.setFloppy(floppy)
            floppy.ssW((latch & 0x04) != 0 ? 1 : 0)
            noteSeek()
        }
    }

    /// All the drives' MON lines are tied to the chip's; the motors start only while a drive is
    /// selected, but can always stop. `state` is active low.
    private func monW(_ state: Bool) {
        guard (selectedFloppy != 0 || state) else {
            return
        }
        for floppy in hfdc.floppies.prefix(Self.driveCount) {
            floppy.monW(state ? 1 : 0)
        }
    }


    // MARK: Memory

    override var dsrImageSize: Int { 0x2000 + Self.ramSize }
    override var dsrImagePageSize: Int { 0x1000 }
    override func dsrImageByte(_ offset: Int) -> UInt8 {
        offset < 0x2000 ? dsrROM[offset] : ram[(offset - 0x2000) & (Self.ramSize - 1)]
    }
    override func setDSRImageByte(_ offset: Int, _ value: UInt8) {
        if (offset >= 0x2000) { ram[(offset - 0x2000) & (Self.ramSize - 1)] = value }
    }

    /// ROM (both banks) at 0, the card's RAM at >2000; the FDC's ports aren't memory.
    override func heatOffset(_ address: UInt16) -> Int? {
        let addr = Int(address & 0x1fff)
        if ((addr & 0x1f01) == 0x1f01) { return nil }
        if ((addr & 0x1800) == 0x1000) { return 0x2000 | (addr & 0x7ff) }
        if (addr < 0x1000) { return (bankSelected ? 0x1000 : 0) | addr }
        return nil
    }

    private func readByte(_ address: UInt16, sideEffects: Bool) -> UInt8 {
        guard cardSelected else {
            return 0
        }
        let addr = Int(address & 0x1fff)
        if ((addr & 0x1f01) == 0x1f01) {
            let reg = (addr >> 1) & 3
            return sideEffects ? fdc.read(reg) : fdc.peek(reg)
        }
        if ((addr & 0x1800) == 0x1000) {
            return ram[addr & 0x7ff]
        }
        if (addr < 0x1000) {
            return dsrROM[(bankSelected ? 0x1000 : 0) | addr]
        }
        return 0
    }

    private func writeByte(_ address: UInt16, _ value: UInt8) {
        guard cardSelected else {
            return
        }
        let addr = Int(address & 0x1fff)
        if ((addr & 0x1f01) == 0x1f01) {
            let reg = (addr >> 1) & 3
            fdc.write(reg, value)
            if (reg == 0) {
                noteSeek()
            }
        } else if ((addr & 0x1800) == 0x1000) {
            ram[addr & 0x7ff] = value
        }
    }

    override func isWritable(_ address: UInt16) -> Bool {
        let addr = address & 0x1fff
        return (addr & 0x1800) == 0x1000 || (addr & 0x1f00) == 0x1f00
    }

    override func getByte(_ address: UInt16) -> UInt8 {
        return readByte(address, sideEffects: true)
    }

    override func getWord(_ address: UInt16) -> UInt16 {
        let addr = address & 0x1ffe
        return (UInt16(readByte(addr, sideEffects: true)) << 8) | UInt16(readByte(addr | 1, sideEffects: true))
    }

    override func peekWord(_ address: UInt16) -> UInt16 {
        let addr = address & 0x1ffe
        return (UInt16(readByte(addr, sideEffects: false)) << 8) | UInt16(readByte(addr | 1, sideEffects: false))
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

extension MyarcDiskController {
    /// Restored after the HFDC, which sets the emulated time and the drives' mechanisms.
    struct SavedState: Codable {
        var isWD1772: Bool
        var latch: UInt8
        var ram: [UInt8]
        var selectedFloppy: Int
        var fdc: WDFDC.SavedState
    }

    var savedState: SavedState {
        SavedState(isWD1772: isWD1772, latch: latch, ram: ram, selectedFloppy: selectedFloppy, fdc: fdc.savedState)
    }

    func restore(_ state: SavedState) {
        fdc.setFloppy(nil)
        fdc = state.isWD1772 ? wd1772 : wd1770
        latch = state.latch
        if (state.ram.count == Self.ramSize) {
            ram = state.ram
        }
        selectedFloppy = (1...Self.driveCount).contains(state.selectedFloppy) ? state.selectedFloppy : 0
        fdc.setFloppy(selectedFloppy > 0 ? hfdc.floppies[selectedFloppy - 1] : nil)
        fdc.restore(state.fdc)
    }
}
