//
//  PCodeCard.swift
//  TiMac
//
//  The TI P-Code card (UCSD p-System IV.0), ported from MAME's
//  src/devices/bus/ti99/peb/pcode.cpp (LGPL-2.1+, copyright Michael Zapf).
//

import Foundation

/// 12K of ROM at >4000 (the second 4K banked) and 48K of GROM behind ports of its own in the card's
/// space, so the console's GROM address is untouched. Fixed at CRU >1F00. When on, its power-up
/// routine takes over the console.
final class PCodeCard: DSRMemoryPool {
    static let enabledKey = "PCodeCardEnabled"
    static let cruBase: UInt16 = 0x1f00
    static let romSize = 0x3000
    static let gromROMs: [BIOSStore.ROM] = [.pcodeGROM0, .pcodeGROM1, .pcodeGROM2, .pcodeGROM3,
                                            .pcodeGROM4, .pcodeGROM5, .pcodeGROM6, .pcodeGROM7]

    /// Whether the ROMs folder has the card's whole ROM set.
    static var hasROMs: Bool { BIOSStore.ROMSet.pcode.roms.allSatisfy { BIOSStore.shared.data($0) != nil } }

    /// >4000->4FFF, then the two banks of >5000->5FFF
    private let rom = MemoryPool(capacity: PCodeCard.romSize, readOnly: true)
    private let grom = MemoryPool(capacity: 0x10000, readOnly: true)
    /// 0 or 1: the 4K ROM bank at >5000
    private(set) var romBank = 0
    /// One byte ahead of `gromCurrentAddress`, as in the console's GROMs
    private(set) var gromAddress: UInt16 = 0
    private var gromAddressChanging = false
    private var gromCurrentByte: UInt8 = 0
    /// The GROM address the next data read returns
    private(set) var gromCurrentAddress: UInt16 = 0
    private var waitCycles = 0

    init() {
        super.init(cruAddress: Self.cruBase / 2)
        isEnabled = false
    }

    func loadROMs() {
        rom.loadBIOSROM(.pcodeROM0, start: 0, count: 0x1000, fill: 0xff)
        rom.loadBIOSROM(.pcodeROM1, start: 0x1000, count: 0x2000, fill: 0xff)
        for (i, chip) in Self.gromROMs.enumerated() {
            let base = i * 0x2000
            grom.loadBIOSROM(chip, start: base, count: 0x1800)
            // A 6K TMC0430 answers its last 2K with the OR of the two 2K below (as the console's)
            for offset in 0..<0x800 {
                grom.bytes[base + 0x1800 + offset] = grom.bytes[base + 0x0800 + offset] | grom.bytes[base + 0x1000 + offset]
            }
        }
    }

    func gromByte(_ address: UInt16) -> UInt8 { grom.bytes[Int(address)] }

    // MARK: CRU

    /// The 74LS259 takes its bit number from A8, A13 and A14: bit 4 is R12 + >80. Bit 0 pages in
    /// the card, which the bus handles. Write-only.
    private static func latchBit(_ bit: Int) -> Int { ((bit & 0x40) >> 4) | (bit & 0x03) }

    override func writeCRUBit(_ cruAddress: UInt16, _ bit: Bool) {
        if (Self.latchBit(Int(cruAddress)) == 4) { romBank = bit ? 1 : 0 }
    }

    override func cruBitName(_ bit: Int) -> String? {
        switch bit {
        case 0: return "card select (ROM and GROM ports at >4000)"
        case 0x40: return "ROM bank at >5000"
        case 0x43: return "LED"
        default: return nil
        }
    }

    override func resetCard() {
        romBank = 0
        gromAddress = 0
        gromAddressChanging = false
        gromCurrentByte = 0
        gromCurrentAddress = 0
        waitCycles = 0
    }

    // MARK: Memory

    /// shortcut: fixed waits, the console's GROM costs at this card's 375 kHz GROM clock instead of
    /// 447 kHz (to the nearest cycle); port MAME's TMC0430 READY if software needs exact phase.
    private func wait(_ consoleCycles: Int) { waitCycles += (consoleCycles * 447 + 187) / 375 }

    override func takeWaitCycles() -> Int {
        defer { waitCycles = 0 }
        return waitCycles
    }

    private func romOffset(_ address: UInt16) -> Int {
        let offset = Int(address & 0x1fff)
        return offset < 0x1000 ? offset : offset + romBank * 0x1000
    }

    /// The GROM ports, >5BFC/>5BFE and >5FFC/>5FFE. A read with A5 set (>5FFx) reaches the ROM instead.
    private func isGROMPort(_ address: UInt16) -> Bool { (address & 0x1bfd) == 0x1bfc }

    override func getByte(_ address: UInt16) -> UInt8 { rom.bytes[romOffset(address)] }

    override func peekWord(_ address: UInt16) -> UInt16 {
        let offset = romOffset(address & 0x1ffe)
        return UInt16(rom.bytes[offset]) << 8 | UInt16(rom.bytes[offset + 1])
    }

    override func getWord(_ address: UInt16) -> UInt16 {
        let word = peekWord(address)
        guard isGROMPort(address & 0x1ffe), (address & 0x0400) == 0 else { return word }
        return UInt16(readGROM(address)) << 8 | (word & 0x00ff)
    }

    override func setWord(_ address: UInt16, _ value: UInt16) {
        if isGROMPort(address & 0x1ffe) { writeGROM(address, UInt8(value >> 8)) }
    }

    override func isWritable(_ address: UInt16) -> Bool { isGROMPort(address & 0x1ffe) }

    private func prefetch() {
        gromCurrentByte = grom.bytes[Int(gromAddress)]
        gromCurrentAddress = gromAddress
        gromAddress = (gromAddress & 0xe000) | ((gromAddress &+ 1) & 0x1fff)
    }

    private func readGROM(_ address: UInt16) -> UInt8 {
        gromAddressChanging = false
        if ((address & 0x0002) != 0) {
            // Reading the address destroys it, as on the console's GROMs
            let result = UInt8(gromAddress >> 8)
            gromAddress = (gromAddress << 8) | (gromAddress & 0x00ff)
            wait(13)
            return result
        }
        let result = gromCurrentByte
        if (HeatMap.shared.isRecording) {
            HeatMap.shared.recordBanked(PCodeGROMView.name, size: 0x10000, offset: Int(gromCurrentAddress), .read, pc: TMS9900CPU.shared.instrPC)
        }
        if (Breakpoints.shared.isArmed) {
            Breakpoints.shared.pcodeGROMRead(gromCurrentAddress, result)
        }
        prefetch()
        wait(19)
        return result
    }

    private func writeGROM(_ address: UInt16, _ value: UInt8) {
        if ((address & 0x0002) != 0) {
            gromAddress = (gromAddress << 8) | UInt16(value)
            if (gromAddressChanging) { prefetch() }
            wait(gromAddressChanging ? 21 : 15)
            gromAddressChanging.toggle()
        } else {
            // GROM: the write only steps the address
            gromAddressChanging = false
            prefetch()
            wait(22)
        }
    }

    // MARK: Memory Explorer and Heat Map

    override func heatOffset(_ address: UInt16) -> Int? {
        isGROMPort(address & 0x1ffe) ? nil : romOffset(address)
    }

    override var dsrImageSize: Int { Self.romSize }
    override var dsrImagePageSize: Int { 0x1000 }
    override func dsrImageByte(_ offset: Int) -> UInt8 { rom.bytes[offset] }

    var statusText: String {
        guard isEnabled else { return "off" }
        let selected = MemoryBus.shared.activeDSRMemory === self
        return "on, \(selected ? "selected" : "not selected"), ROM bank \(romBank), next GROM byte G>\(gromCurrentAddress.hex())"
    }

    // MARK: Saved state

    struct SavedState: Codable {
        var romBank: Int
        var gromAddress: UInt16
        var gromAddressChanging: Bool
        var gromCurrentByte: UInt8
        var gromCurrentAddress: UInt16
    }

    var savedState: SavedState {
        SavedState(romBank: romBank, gromAddress: gromAddress, gromAddressChanging: gromAddressChanging,
                   gromCurrentByte: gromCurrentByte, gromCurrentAddress: gromCurrentAddress)
    }

    func restore(_ state: SavedState) {
        romBank = state.romBank & 1
        gromAddress = state.gromAddress
        gromAddressChanging = state.gromAddressChanging
        gromCurrentByte = state.gromCurrentByte
        gromCurrentAddress = state.gromCurrentAddress
        waitCycles = 0
    }
}


/// The card's GROMs for the Memory Explorer: one page, so an offset is a GROM address.
final class PCodeGROMView: PagedCardRAM {
    static let name = "P-Code GROM"
    let card: PCodeCard

    init(_ card: PCodeCard) { self.card = card }

    var cardRAMStatus: CardRAMStatus {
        CardRAMStatus(name: Self.name, mode: "next byte G>\(card.gromCurrentAddress.hex())", pageSize: 0x10000, pageCount: 1,
                      blocks: [], pages: [], isDSR: true, isPCode: true)
    }

    func physicalByte(_ offset: Int) -> UInt8 { card.gromByte(UInt16(truncatingIfNeeded: offset)) }
    func setPhysicalByte(_ offset: Int, _ value: UInt8) {}
    func ramHeatOffset(_ address: UInt16) -> Int? { nil }
}


/// A place in p-code: an address in the memory the interpreter is fetching from.
struct PCodeLocation: Equatable {
    /// Raw values are saved as a p-code PC breakpoint's bank
    enum Memory: Int, CaseIterable {
        case cpuRAM, vram, cardGROM, consoleGROM

        var name: String {
            switch self {
            case .cpuRAM: return "CPU RAM"
            case .vram: return "VDP RAM"
            case .cardGROM: return "P-Code GROM"
            case .consoleGROM: return "console GROM"
            }
        }
    }

    let memory: Memory
    let address: UInt16

    /// `port` is the interpreter's R13: the port it reads code from, or 0 for CPU RAM.
    init(port: UInt16, address: UInt16) {
        switch port {
        case 0x0000: memory = .cpuRAM
        case 0x8800: memory = .vram
        case 0x5bfc: memory = .cardGROM
        default: memory = .consoleGROM
        }
        self.address = address
    }

    init(memory: Memory, address: UInt16) {
        self.memory = memory
        self.address = address
    }

    /// Reads bytes of that memory without side effects. Call it on a stopped CPU or under its lock.
    func reader() -> (Int) -> UInt8 {
        let bus = MemoryBus.shared
        switch memory {
        case .cpuRAM: return { bus.readByte(UInt16(truncatingIfNeeded: $0), ignoreSideEffects: true) }
        case .cardGROM: return { bus.pcodeCard.gromByte(UInt16(truncatingIfNeeded: $0)) }
        case .consoleGROM: return { bus.gromMemory.getByte(UInt16(truncatingIfNeeded: $0)) }
        case .vram:
            let vram = VDP.current.liveVRAM()
            return { vram.isEmpty ? 0 : vram[($0 & 0xffff) % vram.count] }
        }
    }
}

/// The p-System's interpreter, which the card loads into RAM.
enum PME {
    /// Both its fetch loops (CPU RAM, and a port) are copied here, and start each instruction here
    static let fetchPC: UInt16 = 0x8300
    static let workspace: UInt16 = 0x8380
}
