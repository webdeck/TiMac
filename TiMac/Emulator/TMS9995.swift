//
//  TMS9995.swift
//  TiMac
//
//  What the Geneve's TMS9995 has that the TMS9900 doesn't: on-chip RAM, decrementer, flag register,
//  prefetch, interrupt levels and its own timing. `TMS9900CPU` runs the instructions for both.
//
//  From MAME tms9995.cpp (BSD-3-Clause, Michael Zapf), with the cycle counts and status bits of the
//  TMS9995 Data Manual, Table 9, where MAME marks its own as unverified.
//

import Foundation


/// The bus outside the chip.
protocol TMS9995Bus: AnyObject {
    /// CLKOUT cycles for a byte at `address`, wait states included. Called before each access.
    func cycles(for address: UInt16, isRead: Bool) -> Int
    func read(_ address: UInt16) -> UInt8
    func write(_ address: UInt16, _ value: UInt8)
    /// A write to the chip's own memory, which the bus sees as a write of one meaningless byte (data manual, 2.3.1.2)
    func writeBehindChip(_ address: UInt16, _ value: UInt8)
    /// A read without side effects, for the debugger
    func peek(_ address: UInt16) -> UInt8
    /// CRU by bit address (R12 / 2), 15 bits. Writes to the chip's own flags also appear here.
    func readCRUBit(_ bit: UInt16) -> Bool
    func writeCRUBit(_ bit: UInt16, _ value: Bool)
    /// The instruction at >02B2 is being fetched: the TI's KSCAN, which GPL mode's console ROM keeps there
    func willScanKeyboard()
}

extension TMS9995Bus {
    func writeBehindChip(_ address: UInt16, _ value: UInt8) {}
}


/// Storage that never moves, for state the CPU thread writes while a window reads it: an array written while another
/// thread copies it can be freed under the reader.
func fixedStorage<T>(_ value: T, count: Int) -> UnsafeMutableBufferPointer<T> {
    let storage = UnsafeMutableBufferPointer<T>.allocate(capacity: count)
    storage.initialize(repeating: value)
    return storage
}

/// Cycles are counted on an absolute clock (`now`), access by access in the order the chip makes
/// them, so a wait that outlasts its access (the V9938's) holds only the next access off the chip.
final class TMS9995 {
    struct Interrupt: Equatable {
        var vector: UInt16
        var mask: UInt16
        var cause: String

        static let nmi = Interrupt(vector: 0xfffc, mask: 0, cause: "NMI")
        static let level1 = Interrupt(vector: 0x0004, mask: 0, cause: "INT1")
        /// Level 2, on the chip: an undefined opcode or an arithmetic overflow
        static let mid = Interrupt(vector: 0x0008, mask: 1, cause: "undefined opcode")
        static let overflow = Interrupt(vector: 0x0008, mask: 1, cause: "overflow")
        static let decrementer = Interrupt(vector: 0x000c, mask: 2, cause: "decrementer")
        static let level4 = Interrupt(vector: 0x0010, mask: 3, cause: "INT4")
    }

    /// The status bit that enables the overflow interrupt
    static let overflowEnable: UInt16 = 0x0020
    static let decrementerAddress: UInt16 = 0xfffa
    static let flagCRUBase: UInt16 = 0x1ee0 / 2
    static let midCRUBit: UInt16 = 0x1fda / 2

    unowned let bus: TMS9995Bus

    /// CLKOUT cycles since the app started
    var now = 0
    /// The cycle at which READY returns: the next access off the chip waits for it
    var readyAt = 0
    /// >F000->F0FB and >FFFC->FFFF, indexed by the address's low byte
    let ram = fixedStorage(UInt8(0), count: 256)
    /// The internal flags but 2 and 4, which `flag(_:)` adds
    private let flags = fixedStorage(false, count: 16)
    private(set) var hasMIDFlag = false

    private(set) var decrementer: UInt16 = 0
    private(set) var decrementerStart: UInt16 = 0
    /// The clock up to which the decrementer has counted
    private var decrementerTime = 0

    // Set from other threads (the VDP's, a card's), as `isInterruptRequested` is in `TMS9900CPU`
    private(set) var isInt1Asserted = false
    private(set) var isInt4Asserted = false
    /// Flags 2 and 4: an edge is remembered until its interrupt is serviced
    private var isInt1Latched = false
    private var isInt4Latched = false

    private var prefetched: (address: UInt16, word: UInt16)?
    private var hasPrefetched = false
    private var pendingInterrupt: Interrupt?
    private var startTime = 0
    /// Off while single-stepping, which takes no interrupts
    private var takesInterrupts = true

    /// The TI-99/8's MP9537 has no RAM or decrementer of its own
    let hasOnChipMemory: Bool

    init(bus: TMS9995Bus, hasOnChipMemory: Bool = true) {
        self.bus = bus
        self.hasOnChipMemory = hasOnChipMemory
    }

    deinit {
        ram.deallocate()
        flags.deallocate()
    }

    func reset() {
        flags.update(repeating: false)
        isInt1Latched = false
        isInt4Latched = false
        hasMIDFlag = false
        decrementer = 0
        decrementerStart = 0
        decrementerTime = now
        readyAt = now
        prefetched = nil
        pendingInterrupt = nil
    }


    // MARK: Memory

    @inline(__always)
    func isOnChip(_ address: UInt16) -> Bool {
        return hasOnChipMemory && ((address >= 0xf000 && address < 0xf0fc) || address >= Self.decrementerAddress)
    }

    private func access(_ address: UInt16, isRead: Bool) {
        if (now < readyAt) { now = readyAt }
        now += bus.cycles(for: address, isRead: isRead)
    }

    func readByte(_ address: UInt16) -> UInt8 {
        if (isOnChip(address)) {
            now += 1
            return onChipByte(address)
        }
        access(address, isRead: true)
        return bus.read(address)
    }

    func readWord(_ address: UInt16) -> UInt16 {
        let even = address & 0xfffe
        if (isOnChip(even)) {
            now += 1
            return UInt16(onChipByte(even)) << 8 | UInt16(onChipByte(even | 1))
        }
        access(even, isRead: true)
        let high = bus.read(even)
        access(even | 1, isRead: true)
        return UInt16(high) << 8 | UInt16(bus.read(even | 1))
    }

    /// The time of a read whose value the chip doesn't use: STCR's of its destination.
    func spendRead(_ address: UInt16, isByte: Bool) {
        if (isOnChip(address)) {
            now += 1
            return
        }
        access(isByte ? address : address & 0xfffe, isRead: true)
        if (!isByte) { access(address | 1, isRead: true) }
    }

    func writeByte(_ address: UInt16, _ value: UInt8) {
        if (isOnChip(address)) {
            now += 1
            if ((address & 0xfffe) == Self.decrementerAddress) {
                // On the real chip both bytes get the value (MAME)
                setDecrementer(UInt16(value) << 8 | UInt16(value))
            } else {
                ram[Int(address & 0xff)] = value
            }
            bus.writeBehindChip(address, ~value)
            return
        }
        access(address, isRead: false)
        bus.write(address, value)
    }

    func writeWord(_ address: UInt16, _ value: UInt16) {
        let even = address & 0xfffe
        if (isOnChip(even)) {
            now += 1
            if (even == Self.decrementerAddress) {
                setDecrementer(value)
            } else {
                ram[Int(even & 0xff)] = UInt8(value >> 8)
                ram[Int(even & 0xff) + 1] = UInt8(value & 0xff)
            }
            bus.writeBehindChip(even, ~UInt8(value >> 8))
            return
        }
        access(even, isRead: false)
        bus.write(even, UInt8(value >> 8))
        access(even | 1, isRead: false)
        bus.write(even | 1, UInt8(value & 0xff))
    }

    /// The byte the CPU would read, without side effects or time.
    func peek(_ address: UInt16) -> UInt8 {
        return isOnChip(address) ? onChipByte(address) : bus.peek(address)
    }

    /// A debugger's edit of an on-chip byte. `forgetPrefetch` must follow any edit of memory.
    func pokeOnChip(_ address: UInt16, _ value: UInt8) {
        if ((address & 0xfffe) == Self.decrementerAddress) {
            let isLow = (address & 1) != 0
            setDecrementer(isLow ? (decrementer & 0xff00) | UInt16(value) : (decrementer & 0x00ff) | UInt16(value) << 8)
        } else {
            ram[Int(address & 0xff)] = value
        }
    }

    private func onChipByte(_ address: UInt16) -> UInt8 {
        if ((address & 0xfffe) == Self.decrementerAddress) {
            countDecrementer()
            return UInt8(truncatingIfNeeded: (address & 1) != 0 ? decrementer : decrementer >> 8)
        }
        return ram[Int(address & 0xff)]
    }


    // MARK: Decrementer

    private func setDecrementer(_ value: UInt16) {
        decrementer = value
        decrementerStart = value
        decrementerTime = now
    }

    /// Brings the decrementer up to `now`: it counts every fourth cycle while flag 1 enables it as a
    /// timer. A start of 0 turns it off.
    private func countDecrementer() {
        guard flags[1], !flags[0], decrementerStart != 0 else {
            decrementerTime = now
            return
        }
        var counts = (now - decrementerTime) / 4
        decrementerTime += counts * 4
        while (counts > 0) {
            counts -= 1
            decrement()
        }
    }

    private func decrement() {
        guard decrementerStart != 0 else { return }
        decrementer &-= 1
        if (decrementer == 0) {
            decrementer = decrementerStart
            if (flags[1]) { flags[3] = true }
        }
    }


    // MARK: CRU

    /// CRU >1EE0 + 2n, without side effects
    func flag(_ n: Int) -> Bool {
        return n == 2 ? isInt1Latched : n == 4 ? isInt4Latched : flags[n]
    }

    func readCRUBit(_ bit: UInt16) -> Bool {
        let bit = bit & 0x7fff
        if (bit == Self.midCRUBit) { return hasMIDFlag }
        if ((bit & 0x7ff0) == Self.flagCRUBase) {
            countDecrementer()
            return flag(Int(bit & 0xf))
        }
        // External cycles wait for READY; the chip's own flags don't
        if (now < readyAt) { now = readyAt }
        return bus.readCRUBit(bit)
    }

    func writeCRUBit(_ bit: UInt16, _ value: Bool) {
        let bit = bit & 0x7fff
        if (bit == Self.midCRUBit) {
            hasMIDFlag = value
        } else if ((bit & 0x7ff0) == Self.flagCRUBase) {
            countDecrementer()
            // Flags 2-4 show the interrupts present and are read-only
            let flag = Int(bit & 0xf)
            if (!(2...4).contains(flag)) { flags[flag] = value }
        } else if (now < readyAt) {
            now = readyAt
        }
        bus.writeCRUBit(bit, value)
    }


    // MARK: Interrupts

    func setInt1(_ isAsserted: Bool) {
        isInt1Asserted = isAsserted
        if (isAsserted) { isInt1Latched = true }
    }

    /// INT4*, or the event counter's input when flag 0 is set
    func setInt4(_ isAsserted: Bool) {
        if (flags[0]) {
            if (isAsserted) { decrement() }
            return
        }
        isInt4Asserted = isAsserted
        if (isAsserted) { isInt4Latched = true }
    }

    /// The interrupt that `mask` lets through now, highest priority first. A line or its latch requests it.
    func interrupt(mask: Int) -> Interrupt? {
        countDecrementer()
        if ((isInt1Asserted || isInt1Latched) && mask >= 1) { return .level1 }
        if (flags[3] && mask >= 3) { return .decrementer }
        if ((isInt4Asserted || isInt4Latched) && mask >= 4) { return .level4 }
        return nil
    }

    /// Clears the latch of an interrupt being serviced, and spends its context switch's internal
    /// cycles (14 in all, on the chip).
    func willService(_ interrupt: Interrupt) {
        switch interrupt {
        case .level1: isInt1Latched = false
        case .decrementer: flags[3] = false
        case .level4: isInt4Latched = false
        default: break
        }
        now += 8
    }


    // MARK: Instructions

    func beginInstruction(takesInterrupts: Bool) {
        startTime = now
        hasPrefetched = false
        pendingInterrupt = nil
        self.takesInterrupts = takesInterrupts
    }

    /// The word fetched ahead for `address`, or nil when it wasn't (after an interrupt or a jump by the debugger).
    func prefetchedWord(at address: UInt16) -> UInt16? {
        guard let prefetched, prefetched.address == address else { return nil }
        return prefetched.word
    }

    private static let kscanAddress: UInt16 = 0x02b2

    func forgetPrefetch() {
        prefetched = nil
    }

    /// Fetches the next instruction's first word, at the point where the chip does: before the
    /// current one's last write. A write to that word, or one that maps its page out, comes too late.
    /// An interrupt that's due takes the fetch's place.
    func prefetch(for instruction: TMS9900Instruction) {
        guard !hasPrefetched else { return }
        hasPrefetched = true
        prefetched = nil
        now += Self.internalCycles(instruction.opcode)
        // The chip takes no interrupts right after XOP and BLWP
        let isContextSwitch = (instruction.opcode & 0xffc0) == 0x0400 || (instruction.opcode & 0xfc00) == 0x2c00
        if (takesInterrupts && !isContextSwitch), let interrupt = interrupt(mask: instruction.cpu.st.getInterruptMask()) {
            pendingInterrupt = interrupt
            return
        }
        let address = instruction.cpu.pc
        prefetched = (address, readWord(address))
        if (address == Self.kscanAddress) { bus.willScanKeyboard() }
    }

    /// An undefined opcode traps to level 2, whatever the mask.
    func trapUndefinedOpcode() {
        hasMIDFlag = true
        hasPrefetched = true
        prefetched = nil
        pendingInterrupt = .mid
    }

    /// Ends an instruction (its status is in the CPU by now) and returns the interrupt to service.
    func finish(_ instruction: TMS9900Instruction) -> Interrupt? {
        prefetch(for: instruction)
        let status = instruction.cpu.st
        if (pendingInterrupt == nil && takesInterrupts && Self.setsOverflow(instruction.opcode)
            && status.testBit(.OV) && (status.getRawBits() & Self.overflowEnable) != 0 && status.getInterruptMask() >= 2) {
            prefetched = nil
            pendingInterrupt = .overflow
        }
        return pendingInterrupt
    }

    /// The cycles since `beginInstruction`
    var instructionCycles: Int { now - startTime }

    private static func setsOverflow(_ opcode: UInt16) -> Bool {
        switch opcode {
        case 0xa000...0xbfff, 0x6000...0x7fff,          // A, AB, S, SB
             0x3c00...0x3fff, 0x0180...0x01bf,          // DIV, DIVS
             0x0a00...0x0aff, 0x0220...0x022f,          // SLA, AI
             0x0500...0x053f, 0x0580...0x067f, 0x0740...0x077f:  // NEG, INC, INCT, DEC, DECT, ABS
            return true
        default:
            return false
        }
    }

    /// An instruction's cycles beside its memory accesses: Table 9's all-on-chip count less one for
    /// each access. Shifts, DIV and DIVS add their own as they run (`shiftCycles`, `divideCycles`),
    /// and so do the addressing modes: *R+ and @X(R) take one more.
    static func internalCycles(_ opcode: UInt16) -> Int {
        switch opcode {
        case 0x4000...0x7fff, 0xa000...0xffff: return 0     // SZC, S, A, MOV, SOC
        case 0x8000...0x9fff: return 1                      // C, CB
        case 0x2000...0x27ff: return 1                      // COC, CZC
        case 0x2800...0x2bff: return 0                      // XOR
        case 0x2c00...0x2fff: return 8                      // XOP
        case 0x3000...0x37ff:                               // LDCR (9+2C), STCR (19+C, 27+C)
            let count = Int((opcode >> 6) & 0xf) == 0 ? 16 : Int((opcode >> 6) & 0xf)
            if ((opcode & 0x0400) == 0) { return 6 + 2 * count }
            return (count <= 8 ? 15 : 23) + count
        case 0x3800...0x3bff: return 18                     // MPY
        case 0x3c00...0x3fff: return 0                      // DIV
        case 0x1000...0x1cff: return 2                      // jumps
        case 0x1d00...0x1fff: return 6                      // SBO, SBZ, TB
        case 0x0800...0x0bff: return 2                      // shifts
        case 0x0400...0x043f: return 5                      // BLWP
        case 0x0440...0x047f: return 2                      // B
        case 0x0480...0x04bf: return 1                      // X
        case 0x04c0...0x04ff, 0x0700...0x073f: return 1     // CLR, SETO
        case 0x0680...0x06bf: return 3                      // BL
        case 0x06c0...0x06ff: return 10                     // SWPB
        case 0x0280...0x02df: return 1                      // CI, STWP, STST
        case 0x02e0...0x02ff: return 2                      // LWPI
        case 0x0300...0x031f: return 3                      // LIMI
        case 0x0380...0x039f: return 2                      // RTWP
        case 0x0340...0x03ff: return 6                      // IDLE, RSET, CKON, CKOF, LREX
        case 0x0080...0x008f: return 3                      // LST
        case 0x0090...0x009f: return 2                      // LWP
        case 0x01c0...0x01ff: return 20                     // MPYS
        default: return 0
        }
    }

    static func shiftCycles(count: Int, isFromR0: Bool) -> Int {
        return isFromR0 ? count + 1 : count
    }

    /// The manual gives only the longest divide (28, or 33 signed). How the rest depend on the operands
    /// isn't known; as MAME does, count the remainder's bits.
    static func divideCycles(remainder: UInt16, isSigned: Bool) -> Int {
        return (isSigned ? 11 : 6) + 16 - remainder.leadingZeroBitCount
    }
    static func divideOverflowCycles(isSigned: Bool) -> Int {
        return isSigned ? 6 : 3
    }

    /// Whether the chip has the instruction. TMS9900 opcodes with stray bits set trap here.
    static func isDefined(_ opcode: UInt16) -> Bool {
        switch opcode {
        case 0x0000...0x007f, 0x00a0...0x017f, 0x0780...0x07ff, 0x0c00...0x0fff: return false
        case 0x0200...0x031f: return (opcode & 0x0010) == 0
        case 0x0320...0x033f: return false
        case 0x0340...0x03ff: return (opcode & 0x001f) == 0
        default: return true
        }
    }
}


// MARK: - Saved state

extension TMS9995 {
    /// Times are cycles from `now`, which starts over with the app
    struct SavedState: Codable {
        var ram: Data
        var flags: [Bool]
        var hasMIDFlag: Bool
        var readyIn: Int
        var decrementer: UInt16
        var decrementerStart: UInt16
        var decrementerAge: Int
        /// INT1 and INT4: asserted, then latched
        var interruptLines: [Bool]
        var prefetchedAddress: UInt16?
        var prefetchedWord: UInt16?
    }

    var savedState: SavedState {
        SavedState(ram: Data(UnsafeBufferPointer(ram)), flags: Array(flags), hasMIDFlag: hasMIDFlag, readyIn: readyAt - now,
                   decrementer: decrementer, decrementerStart: decrementerStart, decrementerAge: now - decrementerTime,
                   interruptLines: [isInt1Asserted, isInt4Asserted, isInt1Latched, isInt4Latched],
                   prefetchedAddress: prefetched?.address, prefetchedWord: prefetched?.word)
    }

    /// Restore after the 9901, whose INTREQ* this overrides.
    func restore(_ state: SavedState) {
        guard state.interruptLines.count == 4 else { return }
        _ = state.ram.copyBytes(to: ram)
        for (n, flag) in state.flags.prefix(flags.count).enumerated() { flags[n] = flag }
        hasMIDFlag = state.hasMIDFlag
        readyAt = now + state.readyIn
        decrementer = state.decrementer
        decrementerStart = state.decrementerStart
        decrementerTime = now - state.decrementerAge
        isInt1Asserted = state.interruptLines[0]
        isInt4Asserted = state.interruptLines[1]
        isInt1Latched = state.interruptLines[2]
        isInt4Latched = state.interruptLines[3]
        prefetched = state.prefetchedAddress.flatMap { address in state.prefetchedWord.map { (address, $0) } }
        pendingInterrupt = nil
    }
}


/// The TMS9995's own registers, for the CPU and CRU Explorers. Take it under the CPU lock.
struct TMS9995Display: Equatable {
    var decrementer: UInt16
    var decrementerStart: UInt16
    var isDecrementerOn: Bool
    var countsINT4: Bool
    /// Asserted and latched
    var int1: (Bool, Bool)
    var int4: (Bool, Bool)
    var isDecrementerPending: Bool
    var hasMIDFlag: Bool

    init(_ chip: TMS9995) {
        (decrementer, decrementerStart) = (chip.decrementer, chip.decrementerStart)
        (isDecrementerOn, countsINT4, isDecrementerPending) = (chip.flag(1), chip.flag(0), chip.flag(3))
        (int1, int4) = ((chip.isInt1Asserted, chip.flag(2)), (chip.isInt4Asserted, chip.flag(4)))
        hasMIDFlag = chip.hasMIDFlag
    }

    static func == (a: Self, b: Self) -> Bool { a.rows.map(\.value) == b.rows.map(\.value) }

    var rows: [(name: String, value: String)] {
        func line(_ state: (Bool, Bool)) -> String { (state.0 ? "asserted" : "—") + (state.1 ? ", latched" : "") }
        return [
            ("Decrementer:", ">\(decrementer.hex()) from >\(decrementerStart.hex()), " + (!isDecrementerOn ? "off" : countsINT4 ? "counts INT4" : "on")),
            ("INT1 (level 1):", line(int1)),
            ("Decrementer (level 3):", isDecrementerPending ? "pending" : "—"),
            ("INT4 (level 4):", line(int4)),
            ("Undefined opcode (MID):", hasMIDFlag ? "flagged" : "—"),
        ]
    }
}
