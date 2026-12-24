//
//  TI998Board.swift
//  TiMac
//
//  The TI-99/8: its memory mapper, memories, GROM libraries and 9901 pins, around a TMS9995 without on-chip RAM (MP9537).
//  See docs/ti99_8.md.
//
//  From MAME ti/ti99_8.cpp and bus/ti99/internal/998board.cpp (LGPL-2.1+, Michael Zapf), whose custom chips (Vaquerro,
//  Amigo, Mofetta and Oso) this joins into one address decoder. Wait states were measured on MAME.
//

import Foundation


/// Eight TMC0430s that share an address counter, as the 99/8 has for its speech and p-code software.
private struct GROMLibrary {
    let bytes: [UInt8]
    /// The address of the next data read
    var address: UInt16 = 0

    /// `roms` are 6K each, in 8K of address space. Reads past the 6K give what a TMC0430's do, as `loadConsoleGROMs`.
    init(roms: [Data?]) {
        bytes = roms.flatMap { rom -> [UInt8] in
            var chip = [UInt8](rom ?? Data(count: 0x1800)).prefix(0x1800) + []
            chip += [UInt8](repeating: 0, count: 0x1800 - chip.count)
            return chip + (0x1000..<0x1800).map { chip[$0] | chip[$0 - 0x0800] }
        }
    }

    func byte(_ address: UInt16) -> UInt8 { Int(address) < bytes.count ? bytes[Int(address)] : 0 }

    mutating func read(isAddress: Bool) -> UInt8 {
        if (isAddress) {
            // One ahead, for the byte it has fetched. Reading it moves the low byte up.
            let counter = Self.next(address)
            address = Self.previous(counter << 8 | (counter & 0xff))
            return UInt8(counter >> 8)
        }
        defer { address = Self.next(address) }
        return byte(address)
    }

    mutating func writeAddress(_ value: UInt8) {
        address = address << 8 | UInt16(value)
    }

    private static func next(_ address: UInt16) -> UInt16 { (address & 0xe000) | ((address &+ 1) & 0x1fff) }
    private static func previous(_ address: UInt16) -> UInt16 { (address & 0xe000) | ((address &- 1) & 0x1fff) }
}


final class TI998Board: ComputerBoard {
    static let dramSize = 0x10000
    /// The mapper's page: 4K
    static let pageSize = 0x1000
    /// CRU >1700, the Hexbus DSR, and >2700, the internal one
    private static let hexbusCRU: UInt16 = 0x1700 / 2
    private static let internalCRU: UInt16 = 0x2700 / 2
    /// The TMS9995 runs at 10.738 MHz / 4, not the TI-99/4A's 3 MHz.
    static let nanosecondsPerCycle: UInt64 = 372

    unowned let memoryBus: MemoryBus
    private(set) var chip: TMS9995!

    private let dram = fixedStorage(UInt8(0), count: dramSize)
    private let sram = fixedStorage(UInt8(0), count: 0x800)
    /// The part of the ROM the CPU sees at >0000 in TI mode, and what the mapper reaches
    private let rom0 = fixedStorage(UInt8(0), count: 0x2000)
    private let rom1 = fixedStorage(UInt8(0), count: 0x8000)
    private let pascalROM = fixedStorage(UInt8(0), count: 0x4000)
    /// The libraries at >F840, >F850 and >F860
    private var libraries: [GROMLibrary] = []
    private static let libraryROMs: [[BIOSStore.ROM]] = [BIOSStore.ROM.speechGROMs8, BIOSStore.ROM.pascalGROMs8, BIOSStore.ROM.pascalGROMs8b]

    /// The mapper's registers, one for each 4K of the CPU's space: 3 protection bits, then a 24-bit physical address
    let map = fixedStorage(UInt32(0), count: 16)
    /// The TI-99/4A's memory map (9901 P4, CRUS), rather than devices at >F800 and up
    private(set) var isTIMode = true
    /// 9901 P5 (PTGEN*) at 0 shows the speech and p-code GROMs
    private(set) var hasLibraries = false
    private(set) var isHexbusDSROn = false
    private(set) var isInternalDSROn = false
    /// P0-P3
    private(set) var keyboardColumn = 0

    let hexbus = Hexbus()
    private let oso = Oso()
    /// The cycle up to which Oso has run
    private var osoTime = 0

    /// When each GROM port (the system's, then the libraries') and the VDP can take their next access
    private let recoveredAt = fixedStorage(0, count: 5)

    init(memoryBus: MemoryBus) {
        self.memoryBus = memoryBus
        chip = TMS9995(bus: self, hasOnChipMemory: false)
        hexbus.connect(oso)
    }

    deinit {
        dram.deallocate()
        sram.deallocate()
        rom0.deallocate()
        rom1.deallocate()
        pascalROM.deallocate()
        map.deallocate()
        recoveredAt.deallocate()
    }

    func loadROMs() {
        func load(_ rom: BIOSStore.ROM, _ storage: UnsafeMutableBufferPointer<UInt8>) {
            storage.update(repeating: 0)
            _ = BIOSStore.shared.data(rom)?.copyBytes(to: storage)
        }
        load(.console8ROM0, rom0)
        load(.console8ROM1, rom1)
        load(.console8Pascal, pascalROM)
        libraries = Self.libraryROMs.map { GROMLibrary(roms: $0.map(BIOSStore.shared.data)) }
    }

    /// The memories and the mapper keep their contents.
    func reset() {
        isTIMode = true
        hasLibraries = false
        isHexbusDSROn = false
        isInternalDSROn = false
        keyboardColumn = 0
        recoveredAt.update(repeating: 0)
        oso.reset()
        chip.reset()
    }

    func advance(cycles: Int) { clockOso() }

    /// Brings Oso up to the CPU's time.
    private func clockOso() {
        while (osoTime < chip.now && !oso.isIdle) {
            oso.clock()
            osoTime += 1
        }
        osoTime = chip.now
    }


    // MARK: Address decoding

    private enum Device: Equatable {
        case rom0, sram, mapper, video, sound, speech, systemGROM
        case library(Int)
        /// What the mapper reaches, by the offset in each
        case dram(Int), rom1(Int), pascal(Int), hexbus(Int), cartridge(UInt16)
        case box(UInt16)
    }

    private func device(_ address: UInt16, isRead: Bool) -> Device {
        // Chip selects ignore address lines A12 to A14, the last of which picks a register
        let port = address & 0xfff1
        if (hasLibraries) {
            switch port {
            case 0xf840: return .library(0)
            case 0xf850: return .library(1)
            case 0xf860: return .library(2)
            default: break
            }
        }
        if (isTIMode) {
            if (address < 0x2000 && isRead) { return .rom0 }
            if (address >= 0x8000 && address < 0xa000) {
                switch port {
                case 0x8400 where !isRead: return .sound
                case 0x8800 where isRead, 0x8c00 where !isRead: return .video
                case 0x8810: return .mapper
                case 0x9000 where isRead, 0x9400 where !isRead: return .speech
                case 0x9800 where isRead, 0x9c00 where !isRead: return .systemGROM
                default: break
                }
                if (address < 0x8800) { return .sram }
            }
        } else if (address >= 0xf000) {
            if (address < 0xf800) { return .sram }
            switch port {
            case 0xf800 where !isRead: return .sound
            case 0xf810: return .video
            case 0xf820: return .speech
            case 0xf830: return .systemGROM
            case 0xf870: return .mapper
            default: break
            }
        }
        return physicalDevice(physicalAddress(address), isRead: isRead)
    }

    func physicalAddress(_ address: UInt16) -> Int {
        return (Int(address & 0x0fff) + Int(map[Int(address >> 12)])) & 0xffffff
    }

    private func physicalDevice(_ address: Int, isRead: Bool) -> Device {
        let offset = address & 0xffff
        switch address >> 16 {
        case 0x00: return .dram(offset)
        case 0xf0 where offset < 0x4000: return .pascal(offset)
        case 0xff:
            switch offset >> 13 {
            case 2 where isHexbusDSROn:
                return (offset & 0x1ff0) == 0x1ff0 ? .hexbus((offset >> 1) & 3) : .rom1(0x6000 | (offset & 0x1fff))
            case 2 where isInternalDSROn: return .rom1(0x4000 | (offset & 0x1fff))
            case 3, 4: return .cartridge(0x6000 | UInt16(offset & 0x1fff))
            case 5 where isRead: return .rom1(offset & 0x1fff)
            case 6 where isRead: return .rom1(0x2000 | (offset & 0x1fff))
            default: break
            }
        default: break
        }
        // The box doesn't see the high byte
        return .box(UInt16(offset))
    }

    /// Two cycles for what the CPU's address selects, and four through the mapper, which READY waits for. The GROMs and
    /// the VDP also need time to recover after each access.
    func cycles(for address: UInt16, isRead: Bool) -> Int {
        switch device(address, isRead: isRead) {
        case .rom0, .sram, .mapper, .sound, .speech: return 2
        case .video: return recoveringCycles(4, recovery: 6) { $0 + 2 }
        case .systemGROM: return gromCycles(0, isRead: isRead)
        case .library(let n): return gromCycles(n + 1, isRead: isRead)
        default: return 4
        }
    }

    private func recoveringCycles(_ port: Int, recovery: Int, _ end: (Int) -> Int) -> Int {
        let end = end(max(chip.now, recoveredAt[port]))
        recoveredAt[port] = end + recovery
        return end - chip.now
    }

    /// READY returns at the fourth rising edge of the GROMs' clock (CLKOUT / 6) for a read, the third for a write.
    private func gromCycles(_ port: Int, isRead: Bool) -> Int {
        return recoveringCycles(port, recovery: 16) { start in (start / 6 + (isRead ? 4 : 3)) * 6 + 2 }
    }


    // MARK: CPU access

    func read(_ address: UInt16) -> UInt8 {
        let isRegister = (address & 2) != 0
        switch device(address, isRead: true) {
        case .rom0: return rom0[Int(address)]
        case .sram: return sram[Int(address & 0x07ff)]
        case .dram(let offset): return dram[offset]
        case .rom1(let offset): return rom1[offset]
        case .pascal(let offset): return pascalROM[offset]
        case .mapper: return 0      // MAME: the protection bits aren't acted on
        case .sound: return 0
        case .video: return memoryBus.mappedRead(isRegister ? 0x8802 : 0x8800)
        case .speech:
            let value = memoryBus.mappedRead(0x9000)
            chip.readyAt = chip.now + 33
            return value
        case .systemGROM: return memoryBus.mappedRead(isRegister ? 0x9802 : 0x9800)
        case .library(let n): return libraries[n].read(isAddress: isRegister)
        case .hexbus(let register):
            clockOso()
            return oso.read(register)
        case .cartridge(let address): return memoryBus.module.flatMap { $0.decodesRom ? $0.getRomByte(address) : nil } ?? 0
        case .box(let address): return readBox(address) ?? 0
        }
    }

    func write(_ address: UInt16, _ value: UInt8) {
        let isRegister = (address & 2) != 0
        switch device(address, isRead: false) {
        case .sram: sram[Int(address & 0x07ff)] = value
        case .dram(let offset): dram[offset] = value
        case .rom0, .rom1, .pascal: break
        case .hexbus(let register):
            clockOso()
            oso.write(register, value)
        case .mapper: writeMapper(value)
        case .sound:
            memoryBus.mappedWrite(0x8400, value)
            chip.readyAt = chip.now + 23
        case .video: memoryBus.mappedWrite(isRegister ? 0x8c02 : 0x8c00, value)
        case .speech: memoryBus.mappedWrite(0x9400, value)
        case .systemGROM: memoryBus.mappedWrite(isRegister ? 0x9c02 : 0x9c00, value)
        case .library(let n): if (isRegister) { libraries[n].writeAddress(value) }
        case .cartridge(let address):
            guard let module = memoryBus.module, module.decodesRom else { return }
            module.writeRomByte(address, value)
            chip.now += module.takeWaitCycles()
        case .box(let address): writeBox(address, value)
        }
    }

    /// Loads the mapper from one of eight files of 64 bytes in the SRAM (bit 0 set), or saves it there, while holding the CPU.
    private func writeMapper(_ value: UInt8) {
        guard (value & 0xf0) == 0 else { return }
        let file = Int(value & 0x0e) << 5
        for register in 0..<16 {
            let bytes = (0..<4).map { file + register * 4 + $0 }
            if ((value & 1) != 0) {
                map[register] = bytes.reduce(0) { $0 << 8 | UInt32(sram[$1]) }
            } else {
                for (n, offset) in bytes.enumerated() { sram[offset] = UInt8(truncatingIfNeeded: map[register] >> (24 - 8 * n)) }
            }
        }
        chip.now += 64
    }

    /// What `read` would return, without side effects. Ports whose reads change them give 0.
    func peek(_ address: UInt16) -> UInt8 {
        switch device(address, isRead: true) {
        case .rom0: return rom0[Int(address)]
        case .sram: return sram[Int(address & 0x07ff)]
        case .dram(let offset): return dram[offset]
        case .rom1(let offset): return rom1[offset]
        case .pascal(let offset): return pascalROM[offset]
        case .cartridge(let address): return memoryBus.module.flatMap { $0.decodesRom ? $0.getRomByte(address) : nil } ?? 0
        case .box(let address): return peekBox(address)
        default: return 0
        }
    }

    func willScanKeyboard() {}


    // MARK: CRU

    func readCRUBit(_ bit: UInt16) -> Bool {
        SIDMaster99.shared.cruAccess(bit)
        return bit < 0x1000 && TMS9901CRU.shared.readBit(bit)
    }

    func writeCRUBit(_ bit: UInt16, _ value: Bool) {
        SIDMaster99.shared.cruAccess(bit)
        switch bit & 0x7f80 {
        case Self.hexbusCRU: isHexbusDSROn = value
        case Self.internalCRU:
            if ((bit & 1) != 0) {
                TMS9900CPU.shared.performAtInstructionBoundary {
                    TMS9901CRU.shared.reset()
                    TMS9900CPU.shared.reset()
                }
            } else {
                isInternalDSROn = value
            }
        default: break
        }
        if (bit < 0x1000) { TMS9901CRU.shared.writeBit(bit, value) }
    }

    func readPin(_ bit: UInt16, isInterruptAsserted: Bool, peek: Bool) -> Bool {
        switch bit {
        case 6...10:
            guard keyboardColumn >= 14 else {
                return !KeyboardMatrix.shared.is998KeyPressed(row: Int(bit) - 6, col: keyboardColumn, peek: peek)
            }
            if MechatronicsMouse.shared.isAttached {
                // Fire, left, right, down, up are the port's bits 0-4
                return ((MechatronicsMouse.shared.readPort() >> Self.joystickRows[Int(bit) - 6]) & 1) != 0
            }
            return !KeyboardMatrix.shared.isKeyPressed(row: Self.joystickRows[Int(bit) - 6], col: keyboardColumn - 8, peek: peek)
        case 11: return CassettePort.shared.input()
        default: return !isInterruptAsserted
        }
    }

    /// INT6* to INT10* are fire, up, left, right and down
    private static let joystickRows = [0, 4, 1, 2, 3]

    func writePin(_ pin: Int, _ value: Bool) {
        switch pin {
        case 0...3:
            keyboardColumn = value ? keyboardColumn | 1 << pin : keyboardColumn & ~(1 << pin)
            if (MechatronicsMouse.shared.isAttached) { MechatronicsMouse.shared.writePort(max(keyboardColumn - 13, 0)) }
        case 4: isTIMode = value
        case 5: hasLibraries = !value
        case 6, 8, 9: CassettePort.shared.cruWrite(UInt16(16 + pin), value)
        default: break
        }
    }

    let flagNames = ["decrementer counts INT4 pulses", "decrementer on", "INT1 latched", "decrementer interrupt", "INT4 latched"]
        + [String](repeating: "", count: 11)

    func pinName(_ bit: UInt16) -> String {
        let names = ["Clock mode", "INT1 peripheral", "INT2 VDP", "INT3", "INT4", "INT5", "INT6 joystick fire", "INT7 key row 1, joystick up",
                     "INT8 key row 2, joystick left", "INT9 key row 3, joystick right", "INT10 key row 4, joystick down", "INT11 cassette in",
                     "INT12", "INT13", "INT14", "INT15",
                     "P0 key column (1)", "P1 key column (2)", "P2 key column (4)", "P3 key column (8)", "P4 TI-99/4A memory map (CRUS)",
                     "P5 speech and p-code GROMs off (PTGEN)", "P6 cassette motor", "P7", "P8 audio gate", "P9 cassette out",
                     "P10", "P11", "P12", "P13", "P14", "P15"]
        return bit < names.count ? names[Int(bit)] : ""
    }


    // MARK: Debugger

    private static func hex(_ value: Int, _ digits: Int) -> String { ">" + String(format: "%0\(digits)X", value) }

    var stateLines: [String] {
        [
            "TI-99/8 \(isTIMode ? "TI-99/4A" : "native") mode  speech and p-code GROMs \(hasLibraries ? "on" : "off")  "
                + "Hexbus DSR \(isHexbusDSROn ? "on" : "off")  internal DSR \(isInternalDSROn ? "on" : "off")  key column \(keyboardColumn)",
            "map " + map.map { Self.hex(Int($0 & 0xffffff), 6) }.joined(separator: " "),
            "library GROM addresses " + libraries.map { Self.hex(Int($0.address), 4) }.joined(separator: " "),
        ] + hexbus.devices.compactMap { ($0 as? HX5102)?.stateDescription }
    }

    func canEdit(_ address: UInt16) -> Bool {
        switch device(address, isRead: true) {
        case .rom0, .sram, .dram, .rom1, .pascal: return true
        default: return false
        }
    }

    func edit(_ address: UInt16, _ value: UInt8) {
        switch device(address, isRead: true) {
        case .rom0: rom0[Int(address)] = value
        case .sram: sram[Int(address & 0x07ff)] = value
        case .dram(let offset): dram[offset] = value
        case .rom1(let offset): rom1[offset] = value
        case .pascal(let offset): pascalROM[offset] = value
        default: return
        }
        chip.forgetPrefetch()
    }

    /// The DRAM, for the Memory Explorer and MCP
    var physicalSize: Int { Self.dramSize }

    var cardRAMStatus: CardRAMStatus {
        CardRAMStatus(name: "TI-99/8", mode: isTIMode ? "TI-99/4A mode" : "native mode", pageSize: Self.pageSize,
                      pageCount: Self.dramSize / Self.pageSize, blocks: (0..<16).map { Self.hex($0 << 12, 4) },
                      pages: (0..<16).map { block in
                          guard case .dram(let offset) = device(UInt16(block << 12), isRead: true) else { return nil }
                          return offset / Self.pageSize
                      })
    }

    func physicalByte(_ offset: Int) -> UInt8 { offset < Self.dramSize ? dram[offset] : 0 }

    func setPhysicalByte(_ offset: Int, _ value: UInt8) {
        guard offset < Self.dramSize else { return }
        dram[offset] = value
        chip.forgetPrefetch()
    }

    func place(_ address: UInt16, isRead: Bool) -> BoardPlace {
        switch device(address, isRead: isRead) {
        case .rom0, .sram, .rom1, .pascal, .cartridge: return .other
        case .dram(let offset): return .memory(offset)
        case .box(let address): return .box(address)
        default: return .register
        }
    }

    func isReadOnlyMemory(_ address: UInt16) -> Bool {
        // A cartridge's bank switch is a write to its ROM
        switch device(address, isRead: true) {
        case .rom0, .rom1, .pascal: return true
        default: return false
        }
    }
}


// MARK: - Saved state

extension TI998Board {
    struct SavedState: Codable {
        fileprivate var dram: Data
        fileprivate var sram: Data
        fileprivate var map: [UInt32]
        fileprivate var isTIMode: Bool
        fileprivate var hasLibraries: Bool
        fileprivate var isHexbusDSROn: Bool
        fileprivate var isInternalDSROn: Bool
        fileprivate var keyboardColumn: Int
        fileprivate var libraryAddresses: [UInt16]
        fileprivate var oso: Oso.State
        fileprivate var chip: TMS9995.SavedState
    }

    var savedState: SavedState {
        SavedState(dram: Data(UnsafeBufferPointer(dram)), sram: Data(UnsafeBufferPointer(sram)), map: Array(map), isTIMode: isTIMode,
                   hasLibraries: hasLibraries, isHexbusDSROn: isHexbusDSROn, isInternalDSROn: isInternalDSROn,
                   keyboardColumn: keyboardColumn, libraryAddresses: libraries.map(\.address), oso: oso.state, chip: chip.savedState)
    }

    func restore(_ state: SavedState) {
        _ = state.dram.copyBytes(to: dram)
        _ = state.sram.copyBytes(to: sram)
        for (block, value) in state.map.prefix(map.count).enumerated() { map[block] = value }
        isTIMode = state.isTIMode
        hasLibraries = state.hasLibraries
        isHexbusDSROn = state.isHexbusDSROn
        isInternalDSROn = state.isInternalDSROn
        keyboardColumn = state.keyboardColumn & 0xf
        for (n, address) in state.libraryAddresses.prefix(libraries.count).enumerated() { libraries[n].address = address }
        oso.restore(state.oso)
        recoveredAt.update(repeating: 0)
        chip.restore(state.chip)
    }
}
