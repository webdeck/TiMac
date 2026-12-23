//
//  GeneveBoard.swift
//  TiMac
//
//  The Myarc Geneve 9640: its memory mapper, memories, clock and 9901 pins, around a TMS9995 and a V9938.
//  See docs/geneve.md.
//
//  From MAME ti/geneve.cpp and bus/ti99/internal/genboard.cpp (LGPL-2.1+, Michael Zapf). The gate array's
//  logic is known only from measurements.
//

import Foundation


final class GeneveBoard: TMS9995Bus {
    static let pageSize = 0x2000
    static let pageCount = 256
    static let bootROMPages = 0xf0...0xff
    static let bootROMKey = "GeneveBootROM"

    /// The boot ROM versions in MAME's set, newest last, and the flash memories that replace them.
    enum BootROM: String, CaseIterable, Identifiable {
        case v0_98 = "0.98", v1_00 = "1.00", v2_00 = "2.00"
        case pfm512 = "PFM 512", pfm512A = "PFM 512A"
        var id: String { rawValue }
        static let defaultVersion = BootROM.v0_98

        static var saved: BootROM {
            UserDefaults.standard.string(forKey: GeneveBoard.bootROMKey).flatMap(BootROM.init(rawValue:)) ?? defaultVersion
        }

        var rom: BIOSStore.ROM {
            switch self {
            case .v0_98: return .geneveBoot098
            case .v1_00: return .geneveBoot100
            case .v2_00, .pfm512, .pfm512A: return .geneveBoot200   // a new PFM starts with a copy
            }
        }

        var pfm: PFM512.Chip? {
            switch self {
            case .pfm512: return .at29c040
            case .pfm512A: return .at29c040a
            default: return nil
            }
        }
    }

    private(set) var chip: TMS9995!
    unowned let memoryBus: MemoryBus

    /// The 2 MB physical space. DRAM is pages >00->3F, SRAM >E8->EF, and the 16K boot ROM repeats in
    /// >F0->FF; the rest isn't fitted, or is the Peripheral Expansion Box.
    private let memory: UnsafeMutablePointer<UInt8>

    // The gate array
    let map = fixedStorage(UInt8(0), count: 8)
    /// Memory-mapped devices at >F100->F13F, rather than at the TI-99/4A's addresses
    private(set) var isNativeMode = false
    /// Every page shows the boot ROM (until the mapper is set up)
    private(set) var isUnmapped = true
    private(set) var hasExtraWaitState = false
    private(set) var isCartridgeBanked = false
    private(set) var isCartridgeSecondBank = false
    private(set) var isCartridge6Writable = false
    private(set) var isCartridge7Writable = false
    var gromAddress: UInt16 = 0
    private var gromAddressHasByte = false
    /// The PAL holds the CPU's next external access after one to the V9938 (CRU >0032)
    private(set) var hasVideoWaitStates = false
    /// The 9901's P0-P15, bit n for Pn
    private var outputPins: UInt16 = 0

    private let scheduler = EmulatedScheduler()
    private let clock: MM58274C
    let keyboard: GeneveKeyboard
    let pfm: PFM512
    /// The PFM is in the boot ROM's socket
    private(set) var hasPFM = false

    /// What each 8K of the CPU's space reaches when no device answers there.
    private struct Page {
        var number: Int
        var memory: UnsafeMutablePointer<UInt8>?
        var isWritable: Bool
        var cycles: Int
    }
    private let pages = fixedStorage(Page(number: 0, memory: nil, isWritable: false, cycles: 2), count: 8)

    init(memoryBus: MemoryBus) {
        self.memoryBus = memoryBus
        memory = .allocate(capacity: Self.pageCount * Self.pageSize)
        memory.initialize(repeating: 0, count: Self.pageCount * Self.pageSize)
        // MAME's geneve.cpp: 24-hour mode, the week starts on Sunday
        clock = MM58274C(scheduler: scheduler, mode24: 1, day1: 0)
        keyboard = GeneveKeyboard(scheduler: scheduler) { TMS9901CRU.shared.setInterruptLine(level: 8, asserted: $0) }
        pfm = PFM512(scheduler: scheduler)
        chip = TMS9995(bus: self)
        updatePages()
    }

    deinit {
        memory.deallocate()
        map.deallocate()
        pages.deallocate()
    }

    func loadBootROM() {
        let data = BIOSStore.shared.data(BootROM.saved.rom)
        hasPFM = BootROM.saved.pfm != nil
        updatePages()
        if let chip = BootROM.saved.pfm {
            pfm.load(chip, bootROM: data)
            return
        }
        pfm.saveNow()
        guard let data = data else { return }
        for page in Self.bootROMPages {
            for offset in 0..<Self.pageSize {
                memory[page * Self.pageSize + offset] = data[data.startIndex + ((page & 1) * Self.pageSize + offset) % data.count]
            }
        }
    }

    /// Makes the PFM as new: a copy of boot ROM 2.00. The CPU must be resetting.
    func erasePFM() {
        pfm.erase(bootROM: BIOSStore.shared.data(BootROM.saved.rom))
    }

    /// The reset switch, and power-up. The DRAM and SRAM keep their contents.
    func reset() {
        map.update(repeating: 0)
        isNativeMode = false
        isUnmapped = true
        hasExtraWaitState = false
        isCartridgeBanked = false
        isCartridgeSecondBank = false
        isCartridge6Writable = false
        isCartridge7Writable = false
        gromAddress = 0
        gromAddressHasByte = false
        hasVideoWaitStates = false
        outputPins = 0
        pfm.reset()
        chip.reset()
        keyboard.reset()
        updatePages()
    }

    func advance(cycles: Int) {
        scheduler.advance(by: EmuTime(cycles) * 333)
    }


    // MARK: Mapper

    private static func isMemory(_ page: Int) -> Bool {
        return page < 0x40 || page >= 0xe8
    }

    private func page(_ number: Int) -> Page {
        let isSRAM = (0xe8...0xef).contains(number)
        let isPFM = hasPFM && Self.bootROMPages.contains(number)
        return Page(number: number,
                    memory: Self.isMemory(number) && !isPFM ? memory + number * Self.pageSize : nil,
                    isWritable: number < 0x40 || isSRAM || isPFM,
                    cycles: byteCycles(isSRAM: isSRAM))
    }

    /// One cycle for a byte in the SRAM, two anywhere else, and three everywhere with CRU >1EFE at 0.
    private func byteCycles(isSRAM: Bool) -> Int {
        return hasExtraWaitState ? 3 : isSRAM ? 1 : 2
    }

    /// Where the PFM shows the byte at `offset` of the physical space, or nil if that isn't its. Pages >F0->FF are one
    /// of its four banks (P4 and P13).
    @inline(__always)
    private func pfmOffset(_ offset: Int) -> Int? {
        guard hasPFM, offset >= Self.savedBytes else { return nil }
        return offset - Self.savedBytes + ((outputPins & 0x0010) != 0 ? 0x20000 : 0) + ((outputPins & 0x2000) != 0 ? 0x40000 : 0)
    }

    /// P5 turns off its output, but not its writes.
    private func readPFM(_ offset: Int) -> UInt8 { (outputPins & 0x0020) == 0 ? pfm.read(offset) : 0 }

    private func updatePages() {
        for block in 0..<8 { pages[block] = page(isUnmapped ? 0xf8 : Int(map[block])) }
    }


    // MARK: Address decoding

    private enum Device {
        case video, mapper, keyboard, sound, clock, gromData, gromAddress, cartridge
        /// The Peripheral Expansion Box at the TI's own address (speech, and >8600)
        case box
    }

    /// The device answering at `address`, or nil for the page mapped there.
    @inline(__always)
    private func device(_ address: UInt16, isRead: Bool) -> Device? {
        if (isNativeMode) {
            guard (address & 0xffc0) == 0xf100 else { return nil }
            switch address & 0x3f {
            case 0x00...0x0f: return (address & 1) == 0 ? .video : nil
            case 0x10...0x17: return .mapper
            case 0x18...0x1f: return .keyboard
            case 0x20...0x2f: return (address & 1) == 0 ? .sound : nil
            default: return .clock
            }
        }
        guard address >= 0x6000 && address < 0xa000 else { return nil }
        if (address < 0x8000) { return .cartridge }
        // The TI's ports: reads and writes are >0400 apart, and only even addresses answer
        let port = isRead ? address : address &- 0x0400
        switch address & 0xfc00 {
        case 0x8000:
            switch address & 0x3ff {
            case 0x00...0x07: return .mapper
            case 0x08...0x0f: return .keyboard
            case 0x10...0x1f: return .clock
            default: return nil
            }
        case 0x8400: return (address & 0x0200) == 0 ? .sound : .box
        default: break
        }
        guard (port & 1) == 0 else { return nil }
        switch port & 0xfc00 {
        case 0x8800: return .video
        case 0x9000: return .box
        case 0x9800: return (port & 2) == 0 ? .gromData : .gromAddress
        default: return nil
        }
    }

    func cycles(for address: UInt16, isRead: Bool) -> Int {
        if (device(address, isRead: isRead) != nil) {
            return byteCycles(isSRAM: false)
        }
        return pages[Int(address >> 13)].cycles
    }


    // MARK: CPU access

    func read(_ address: UInt16) -> UInt8 {
        guard let device = device(address, isRead: true) else {
            let page = pages[Int(address >> 13)]
            let offset = Int(address & 0x1fff)
            if let memory = page.memory { return memory[offset] }
            if let offset = pfmOffset(page.number * Self.pageSize + offset) { return readPFM(offset) }
            return boxAddress(page: page.number, address).map(readBox) ?? 0
        }
        switch device {
        case .video:
            let value = memoryBus.mappedRead(0x8800 | (address & 0x0006))
            holdNextAccess()
            return value
        case .mapper: return map[Int(address & 7)]
        case .keyboard: return keyboard.scanCode
        case .sound: return 0
        case .clock: return clock.read(Int(address & 0xf)) | clockHighNibble(address)
        case .gromData:
            guard hasGROMs else { return 0 }
            let value = memory[gromOffset]
            memoryBus.watchGeneveGROM(gromReadAddress, value, isWrite: false)
            advanceGROMAddress()
            return value
        case .gromAddress:
            let value = UInt8(gromAddress >> 8)
            gromAddress = (gromAddress & 0xff) * 0x0101
            gromAddressHasByte = false
            return value
        case .cartridge:
            let offset = cartridgeOffset(address)
            return pfmOffset(offset).map(readPFM) ?? memory[offset]
        case .box: return readBox(address)
        }
    }

    func write(_ address: UInt16, _ value: UInt8) {
        guard let device = device(address, isRead: false) else {
            let page = pages[Int(address >> 13)]
            if let memory = page.memory {
                if (page.isWritable) { memory[Int(address & 0x1fff)] = value }
            } else if let offset = pfmOffset(page.number * Self.pageSize + Int(address & 0x1fff)) {
                pfm.write(offset, value)
            } else if let boxAddress = boxAddress(page: page.number, address) {
                writeBox(boxAddress, value)
            }
            return
        }
        switch device {
        case .video:
            memoryBus.mappedWrite(0x8c00 | (address & 0x0006), value)
            holdNextAccess()
        case .mapper:
            map[Int(address & 7)] = value
            updatePages()
        case .keyboard: break
        case .sound:
            memoryBus.mappedWrite(0x8400, value)
            // READY stays low until the sound chip has taken the byte: 32 of its 3.58 MHz clocks
            chip.now += 27
        case .clock: clock.write(Int(address & 0xf), value)
        case .gromData:
            // The simulated GROMs are DRAM, so they can be written
            guard hasGROMs else { return }
            memoryBus.watchGeneveGROM(gromReadAddress, value, isWrite: true)
            memory[gromOffset] = value
            advanceGROMAddress()
        case .gromAddress:
            gromAddress = gromAddress << 8 | UInt16(value)
            if (gromAddressHasByte) {
                advanceGROMAddress()
            } else {
                gromAddressHasByte = true
            }
        case .cartridge:
            if (isCartridgeBanked) {
                isCartridgeSecondBank = (address & 2) != 0
            } else if (!isUnmapped && ((address & 0x1000) == 0 ? isCartridge6Writable : isCartridge7Writable)) {
                memory[cartridgeOffset(address)] = value
            }
        case .box: writeBox(address, value)
        }
    }

    /// What `read` would return, without side effects. Ports whose reads change them give 0.
    func peek(_ address: UInt16) -> UInt8 {
        guard let device = device(address, isRead: true) else {
            let page = pages[Int(address >> 13)]
            if (page.memory != nil || page.isWritable) { return physicalByte(page.number * Self.pageSize + Int(address & 0x1fff)) }
            guard let boxAddress = boxAddress(page: page.number, address) else { return 0 }
            if ((0x6000..<0x8000).contains(boxAddress)) { return readBox(boxAddress) }
            guard (0x4000..<0x6000).contains(boxAddress), let card = memoryBus.activeDSRMemory else { return 0 }
            let word = card.peekWord((boxAddress - DSRMemoryPool.dsrMemoryOffset) & 0xfffe)
            return UInt8(truncatingIfNeeded: (address & 1) != 0 ? word : word >> 8)
        }
        switch device {
        case .mapper: return map[Int(address & 7)]
        case .keyboard: return keyboard.scanCode
        case .clock: return clock.peek(Int(address & 0xf)) | clockHighNibble(address)
        case .cartridge: return physicalByte(cartridgeOffset(address))
        case .gromData: return hasGROMs ? memory[gromOffset] : 0
        default: return 0
        }
    }

    /// After a V9938 access the PAL counts 14 cycles (measured on MAME, whose timing this matches) before READY returns; the access itself is over.
    private func holdNextAccess() {
        if (hasVideoWaitStates) { chip.readyAt = chip.now + 14 }
    }

    /// The clock drives four data lines; these are the other four's values as measured (MAME)
    private func clockHighNibble(_ address: UInt16) -> UInt8 {
        return isNativeMode ? 0xf0 : UInt8(((address & 0x1f) + 1) & 0xf0)
    }

    /// Cartridge ROM is in DRAM pages >36 and >37, wherever the mapper points.
    private func cartridgeOffset(_ address: UInt16) -> Int {
        let page = isUnmapped ? 0xf8 : (isCartridgeBanked && isCartridgeSecondBank) ? 0x37 : 0x36
        return page * Self.pageSize + Int(address & 0x1fff)
    }

    /// The gate array answers GROM data accesses only while page 6 is mapped to >03.
    private var hasGROMs: Bool { map[6] == 0x03 }

    /// TI software is running in GPL mode, so keys are read by calling KSCAN. GPL's own title screen reads scan
    /// codes, in TI mode but without the GROMs.
    var runsTISoftware: Bool { !isNativeMode && hasGROMs }

    func willScanKeyboard() {
        guard runsTISoftware else { return }
        KeyboardMatrix.shared.geneveKSCANStarted(half: Int(chip.peek(0x8374)))
    }

    /// GROMs are in DRAM pages >38->3F.
    private var gromOffset: Int { 0x38 * Self.pageSize + Int(gromAddress) }

    private static func stepGROM(_ address: UInt16, by step: UInt16) -> UInt16 {
        return (address & 0xe000) | ((address &+ step) & 0x1fff)
    }

    private func advanceGROMAddress() {
        gromAddress = Self.stepGROM(gromAddress, by: 1)
        gromAddressHasByte = false
    }

    /// The GROM address of the next data access. The counter is one ahead of it, as setting it steps it, so GROM
    /// files are loaded one byte up in their 8K.
    var gromReadAddress: UInt16 { Self.stepGROM(gromAddress, by: 0xffff) }

    func setGROMReadAddress(_ address: UInt16) {
        gromAddress = Self.stepGROM(address, by: 1)
        gromAddressHasByte = false
    }

    /// Where the simulated GROMs keep the byte at a GROM address
    static func physicalGROMOffset(_ address: UInt16) -> Int { 0x38 * pageSize + Int(stepGROM(address, by: 1)) }


    // MARK: Peripheral Expansion Box

    /// Pages >B8->BF are the 64K a TI-99/4A gives the box.
    private func boxAddress(page: Int, _ address: UInt16) -> UInt16? {
        return (0xb8...0xbf).contains(page) ? UInt16(page & 7) << 13 | (address & 0x1fff) : nil
    }

    private func readBox(_ address: UInt16) -> UInt8 {
        switch address {
        case 0x4000..<0x6000:
            guard let card = memoryBus.activeDSRMemory else { return 0 }
            let value = card.getByte(address - DSRMemoryPool.dsrMemoryOffset)
            chip.now += card.takeWaitCycles()
            return value
        case 0x6000..<0x8000:
            for card in memoryBus.mainMemory.ramboCards {
                if let value = card.ramboRead(address) { return value }
            }
            return 0
        case 0x9000..<0x9400 where (address & 1) == 0:
            return memoryBus.mappedRead(address)
        default:
            return 0
        }
    }

    private func writeBox(_ address: UInt16, _ value: UInt8) {
        switch address {
        case 0x4000..<0x6000:
            let sid = SIDMaster99.shared
            if (sid.isMapped(address)) { sid.write(address, value, pc: TMS9900CPU.shared.instrPC) }
            guard let card = memoryBus.activeDSRMemory else { return }
            card.setByte(address - DSRMemoryPool.dsrMemoryOffset, value)
            chip.now += card.takeWaitCycles()
        case 0x6000..<0x8000:
            for card in memoryBus.mainMemory.ramboCards { card.ramboWrite(address, value) }
        case 0x8400..<0x8800 where (address & 1) == 0 && FORTi.shared.isEnabled:
            FORTi.shared.write(address, value, pc: TMS9900CPU.shared.instrPC)
        case 0x9400..<0x9800 where (address & 1) == 0:
            memoryBus.mappedWrite(address, value)
        default:
            break
        }
    }


    // MARK: CRU

    func readCRUBit(_ bit: UInt16) -> Bool {
        // Nothing decodes >2000 and up; `TMS9901CRU` handles the 9901 and the cards
        return bit < 0x1000 && TMS9901CRU.shared.readBit(bit)
    }

    func writeCRUBit(_ bit: UInt16, _ value: Bool) {
        if ((bit & 0x7ff0) == TMS9995.flagCRUBase) {
            writeControl(Int(bit & 0xf), value)
        }
        if (bit < 0x1000) {
            TMS9901CRU.shared.writeBit(bit, value)
        }
    }

    /// The gate array listens to writes to the TMS9995's own flags, CRU >1EE0 + 2n.
    private func writeControl(_ flag: Int, _ value: Bool) {
        switch flag {
        case 8:
            keyboard.setClock(value)
            return
        case 9:
            keyboard.setShiftRegisterEnabled(value)
            return
        case 10: isNativeMode = value
        case 11: isUnmapped = value
        case 12: isCartridgeBanked = !value
        case 13: isCartridge6Writable = value
        case 14: isCartridge7Writable = value
        case 15: hasExtraWaitState = !value
        default: return   // 5: PAL video, 7: Caps Lock (software only)
        }
        updatePages()
    }

    /// The joystick P2 selects, 1 or 2
    var joystick: Int { (outputPins & 0x0004) != 0 ? 1 : 2 }

    /// An input pin of the 9901, CRU bits 1-15. Interrupts are active low.
    func readPin(_ bit: UInt16, isInterruptAsserted: Bool, peek: Bool) -> Bool {
        if (3...7).contains(bit) {      // the joystick P2 selects: fire, left, right, down, up
            // The TI's QUIT check reads these lines too, so in GPL mode only KSCAN says a stick is in use
            return !KeyboardMatrix.shared.isKeyPressed(row: Int(bit) - 3, col: 5 + joystick, peek: peek || !isNativeMode)
        }
        if (bit == 10) { return !GeneveMouse.shared.isLeftButtonDown }
        return !isInterruptAsserted
    }

    /// An output pin of the 9901, P0-P15 (CRU >0020 up).
    func writePin(_ pin: Int, _ value: Bool) {
        let bit = UInt16(1) << UInt16(pin)
        guard ((outputPins & bit) != 0) != value else { return }
        outputPins ^= bit
        switch pin {
        case 0:
            guard value else { return }
            memoryBus.resetDSRs()
            (memoryBus.dsrMemory[MyarcHFDC.cruAddress] as? MyarcHFDC)?.forgetDSRCode()
        case 1: if (value) { VDP.current.reset(); memoryBus.forgetVDPLatch() }
        case 9: hasVideoWaitStates = value
        default: break
        }
    }

    /// The TMS9995's flags, CRU >1EE0 + 2n, most of which work the gate array too
    static let flagNames = ["decrementer counts INT4 pulses", "decrementer on", "INT1 latched", "decrementer interrupt", "INT4 latched",
                            "PAL video", "", "Caps Lock (software)", "keyboard clock", "keyboard shift register on", "native mode", "unmapped (boot ROM)",
                            "cartridge not banked", "cartridge >6000 writable", "cartridge >7000 writable", "no extra wait state"]

    /// For the CRU Explorer: what the Geneve wires to 9901 bit 0-31.
    static func pinName(_ bit: UInt16) -> String {
        let names = ["Clock mode", "INT1 peripheral (INTA)", "INT2 video", "INT3 joystick fire", "INT4 joystick left",
                     "INT5 joystick right", "INT6 joystick down", "INT7 joystick up", "INT8 keyboard", "INT9",
                     "INT10 left mouse button", "INT11 clock", "INT12 peripheral (INTB)", "INT13", "INT14", "INT15",
                     "P0 box reset", "P1 video reset", "P2 joystick select", "P3", "P4 PFM bank (1)", "P5 PFM output enable",
                     "P6 keyboard reset", "P7 system clock", "P8", "P9 video wait states", "P10", "P11", "P12", "P13 PFM bank (2)",
                     "P14", "P15"]
        return bit < names.count ? names[Int(bit)] : ""
    }


    // MARK: Debugger

    private static func hex(_ value: Int, _ digits: Int) -> String {
        return ">" + String(format: "%0\(digits)X", value)
    }

    /// For MCP `state`
    var stateLines: [String] {
        let flags = (0..<16).map { chip.flag($0) ? "1" : "0" }.joined()
        return [
            "Geneve \(isNativeMode ? "native" : "TI") mode  \(isUnmapped ? "unmapped (boot ROM)" : "mapped")  map "
                + map.map { Self.hex(Int($0), 2) }.joined(separator: " ")
                + "  extra wait state \(hasExtraWaitState)  video wait states \(hasVideoWaitStates)",
            "TMS9995 flags 0-15 \(flags)  MID \(chip.hasMIDFlag)  decrementer \(Self.hex(Int(chip.decrementer), 4)) from "
                + "\(Self.hex(Int(chip.decrementerStart), 4))",
            "GROM address \(Self.hex(Int(gromReadAddress), 4))  cartridge bank \(isCartridgeSecondBank ? 2 : 1) of \(isCartridgeBanked ? 2 : 1)  "
                + "writable >6000 \(isCartridge6Writable) >7000 \(isCartridge7Writable)",
            BootROM.saved.pfm == nil ? "boot ROM \(BootROM.saved.rawValue)"
                : "boot ROM \(BootROM.saved.rawValue) bank \((pfmOffset(Self.savedBytes) ?? 0) >> 17)  output \((outputPins & 0x0020) == 0 ? "on" : "off")",
            "keyboard shift register \(keyboard.isShiftRegisterEnabled ? "on" : "off")  scan code \(Self.hex(Int(keyboard.scanCode), 2))"
                + "\(keyboard.hasScanCode ? " waiting" : "")  \(keyboard.queueLength) queued",
        ]
    }

    /// Whether the debugger can edit the byte: any memory, the boot ROM included, until it's next loaded (the PFM keeps it).
    func canEdit(_ address: UInt16) -> Bool {
        if (TMS9995.isOnChip(address)) { return true }
        switch device(address, isRead: true) {
        case nil: return pages[Int(address >> 13)].memory != nil || pages[Int(address >> 13)].isWritable
        case .mapper, .cartridge: return true
        default: return false
        }
    }

    func edit(_ address: UInt16, _ value: UInt8) {
        guard canEdit(address) else { return }
        if (TMS9995.isOnChip(address)) {
            chip.pokeOnChip(address, value)
        } else if (device(address, isRead: true) == .mapper) {
            map[Int(address & 7)] = value
            updatePages()
        } else if (device(address, isRead: true) == .cartridge) {
            setPhysicalByte(cartridgeOffset(address), value)
        } else {
            setPhysicalByte(pages[Int(address >> 13)].number * Self.pageSize + Int(address & 0x1fff), value)
        }
        chip.forgetPrefetch()
    }
}


/// The physical pages, for the Memory Explorer and MCP
extension GeneveBoard: PagedCardRAM {
    static let physicalSize = pageCount * pageSize

    var cardRAMStatus: CardRAMStatus {
        CardRAMStatus(name: "Geneve", mode: isUnmapped ? "unmapped: the boot ROM is everywhere" : isNativeMode ? "mapped, native mode" : "mapped, TI mode",
                      pageSize: Self.pageSize, pageCount: Self.pageCount,
                      blocks: (0..<8).map { Self.hex($0 << 13, 4) }, pages: pages.map(\.number))
    }

    func physicalByte(_ offset: Int) -> UInt8 {
        guard offset < Self.physicalSize else { return 0 }
        return pfmOffset(offset).map(pfm.peek) ?? memory[offset]
    }

    func setPhysicalByte(_ offset: Int, _ value: UInt8) {
        let page = offset / Self.pageSize
        guard page < Self.pageCount, Self.isMemory(page) else { return }
        if let offset = pfmOffset(offset) {
            pfm.poke(offset, value)
        } else if (Self.bootROMPages.contains(page)) {
            // One 16K chip, seen eight times
            for mirror in stride(from: 0xf0 | (page & 1), through: 0xff, by: 2) {
                memory[mirror * Self.pageSize + offset % Self.pageSize] = value
            }
        } else {
            memory[offset] = value
        }
        chip.forgetPrefetch()
    }

    func ramHeatOffset(_ address: UInt16) -> Int? {
        guard case .memory(let offset) = place(address, isRead: true) else { return nil }
        return offset
    }

    /// Where a CPU access lands, for the heat map and the breakpoint checks
    enum Place {
        case register, onChip
        case memory(Int)
        /// The Peripheral Expansion Box, at the TI's address
        case box(UInt16)
    }

    func place(_ address: UInt16, isRead: Bool) -> Place {
        if (TMS9995.isOnChip(address)) { return .onChip }
        switch device(address, isRead: isRead) {
        case nil:
            let page = pages[Int(address >> 13)]
            if (page.memory != nil || page.isWritable) { return .memory(page.number * Self.pageSize + Int(address & 0x1fff)) }
            return boxAddress(page: page.number, address).map(Place.box) ?? .register
        case .cartridge:
            // A write to a banked cartridge switches it
            return isRead || !isCartridgeBanked ? .memory(cartridgeOffset(address)) : .register
        default:
            return .register
        }
    }

    /// A write that memory ignores: the boot ROM, or a cartridge that's protected
    func isReadOnlyMemory(_ address: UInt16) -> Bool {
        guard case .memory = place(address, isRead: false) else { return false }
        if (device(address, isRead: false) == .cartridge) {
            return isUnmapped || !((address & 0x1000) == 0 ? isCartridge6Writable : isCartridge7Writable)
        }
        return !pages[Int(address >> 13)].isWritable
    }
}


// MARK: - Saved state

extension GeneveBoard {
    struct SavedState: Codable {
        /// Pages >00->EF: the boot ROM comes from its file
        fileprivate var memory: Data
        fileprivate var map: [UInt8]
        fileprivate var isNativeMode: Bool
        fileprivate var isUnmapped: Bool
        fileprivate var hasExtraWaitState: Bool
        fileprivate var isCartridgeBanked: Bool
        fileprivate var isCartridgeSecondBank: Bool
        fileprivate var isCartridge6Writable: Bool
        fileprivate var isCartridge7Writable: Bool
        fileprivate var gromAddress: UInt16
        fileprivate var gromAddressHasByte: Bool
        fileprivate var hasVideoWaitStates: Bool
        fileprivate var outputPins: UInt16
        fileprivate var time: EmuTime
        fileprivate var clock: MM58274C.SavedState
        fileprivate var keyboard: GeneveKeyboard.SavedState
        fileprivate var chip: TMS9995.SavedState
    }

    private static let savedBytes = bootROMPages.lowerBound * pageSize

    var savedState: SavedState {
        SavedState(memory: Data(bytes: memory, count: Self.savedBytes), map: Array(map), isNativeMode: isNativeMode,
                   isUnmapped: isUnmapped, hasExtraWaitState: hasExtraWaitState, isCartridgeBanked: isCartridgeBanked,
                   isCartridgeSecondBank: isCartridgeSecondBank, isCartridge6Writable: isCartridge6Writable,
                   isCartridge7Writable: isCartridge7Writable, gromAddress: gromAddress,
                   gromAddressHasByte: gromAddressHasByte, hasVideoWaitStates: hasVideoWaitStates, outputPins: outputPins,
                   time: scheduler.now, clock: clock.savedState, keyboard: keyboard.savedState, chip: chip.savedState)
    }

    func restore(_ state: SavedState) {
        state.memory.copyBytes(to: memory, count: min(state.memory.count, Self.savedBytes))
        for (block, page) in state.map.prefix(map.count).enumerated() { map[block] = page }
        isNativeMode = state.isNativeMode
        isUnmapped = state.isUnmapped
        hasExtraWaitState = state.hasExtraWaitState
        isCartridgeBanked = state.isCartridgeBanked
        isCartridgeSecondBank = state.isCartridgeSecondBank
        isCartridge6Writable = state.isCartridge6Writable
        isCartridge7Writable = state.isCartridge7Writable
        gromAddress = state.gromAddress
        gromAddressHasByte = state.gromAddressHasByte
        hasVideoWaitStates = state.hasVideoWaitStates
        outputPins = state.outputPins
        scheduler.restoreNow(state.time)
        clock.restore(state.clock)
        keyboard.restore(state.keyboard)
        chip.restore(state.chip)
        updatePages()
    }
}
