//
//  MemoryBus.swift
//  TiMac
//
//  Created by Mike Riccio on 1/21/24.
//

import Foundation
import Logging


/// Replaces storage that windows read without the CPU lock. A window may have loaded the old reference and not
/// retained it yet, so the old value lives until the main thread's current work is done. The barrier makes the
/// new value's contents visible before the reference to it.
func replaceForReaders<T>(_ value: inout T, with new: T) {
    let old = value
    OSMemoryBarrier()
    value = new
    DispatchQueue.main.async { withExtendedLifetime(old) {} }
}

/// A property the CPU thread replaces whole while windows may be reading it (`replaceForReaders`). Not for one
/// it changes in place: every change copies.
@propertyWrapper struct ReadByWindows<T> {
    private var value: T
    init(wrappedValue: T) { value = wrappedValue }
    var wrappedValue: T {
        get { value }
        set { replaceForReaders(&value, with: newValue) }
    }
}


// MARK: MemoryPool

class MemoryPool {
    private(set) var bytes: UnsafeMutableBufferPointer<UInt8>
    private(set) var capacity: Int
    private(set) var readOnly: Bool
    
    private var buffer: UnsafeMutablePointer<UInt8>

    init(capacity: Int, readOnly: Bool, initialValue: UInt8 = UInt8(0x00)) {
        self.capacity = capacity
        self.readOnly = readOnly
        buffer = UnsafeMutablePointer<UInt8>.allocate(capacity: capacity)
        bytes = UnsafeMutableBufferPointer<UInt8>(start: buffer, count: capacity)
        bytes.initialize(repeating: initialValue)
    }
    
    func reset(toValue: UInt8 = UInt8(0x00)) {
        bytes.initialize(repeating: toValue)
    }
    
    /// Loads a ROM from the BIOS folder (`BIOSStore`). Without it, the area is filled with
    /// `fill` (no ROM). Returns whether the ROM was there.
    @discardableResult
    func loadBIOSROM(_ rom: BIOSStore.ROM, from: Int = 0, start: Int = 0, count: Int, fill: UInt8 = 0x00) -> Bool {
        let area = UnsafeMutableBufferPointer<UInt8>(start: buffer + start, count: count)
        area.initialize(repeating: fill)
        guard let data = BIOSStore.shared.data(rom) else { return false }
        guard data.count > from else { return false }
        _ = data.dropFirst(from).prefix(count).copyBytes(to: area)
        return true
    }

    /// Loads a 16-bit ROM stored as MAME stores it (ROM_LOAD16_BYTE): one file holds the even
    /// (high) bytes and the other the odd (low) bytes. `count` is the size taken from each file, at `from`.
    @discardableResult
    func loadInterleavedBIOSROMs(high: BIOSStore.ROM, low: BIOSStore.ROM, from: Int = 0, start: Int = 0, count: Int) -> Bool {
        UnsafeMutableBufferPointer<UInt8>(start: buffer + start, count: 2 * count).initialize(repeating: 0)
        guard let highData = BIOSStore.shared.data(high), let lowData = BIOSStore.shared.data(low),
              highData.count >= from + count, lowData.count >= from + count else { return false }
        for i in 0..<count {
            buffer[start + 2 * i] = highData[highData.startIndex + from + i]
            buffer[start + 2 * i + 1] = lowData[lowData.startIndex + from + i]
        }
        return true
    }
    
    func loadFile(url: URL, start: Int = 0, count: Int) -> Bool {
        do {
            let data = try Data(contentsOf: url)
            let buffer = UnsafeMutableBufferPointer<UInt8>(start: buffer + start, count: count)
            data.copyBytes(to: buffer, count: min(count, data.count))
        } catch {
            print("Unable to load  file \(String(describing: url)) \(error.localizedDescription)")
            return false
        }
        return true
    }
    
    func getByte(_ address: Int) -> UInt8 {
        return bytes[address]
    }
    
    func getByte(_ address: UInt16) -> UInt8 {
        return bytes[Int(address)]
    }
    
    func setByte(_ address: Int, _ value: UInt8) {
        if (!readOnly) {
            bytes[address] = value
        }
    }
    
    func setByte(_ address: UInt16, _ value: UInt8) {
        if (!readOnly) {
            bytes[Int(address)] = value
        }
    }
    
    func getWord(_ address: Int) -> UInt16 {
        let addr = (address >> 1) << 1
        let lsb = UInt16(bytes[addr + 1])
        let msb = UInt16(bytes[addr])
        return (msb << 8) | lsb
    }
    
    func getWord(_ address: UInt16) -> UInt16 {
        let addr = Int(address & UInt16(0xfffe))
        let lsb = UInt16(bytes[addr + 1])
        let msb = UInt16(bytes[addr])
        return (msb << 8) | lsb
    }
    
    func setWord(_ address: Int, _ value: UInt16) {
        if (!readOnly) {
            let addr = (address >> 1) << 1
            bytes[addr + 1] = UInt8(value & UInt16(0x00ff))
            bytes[addr] = UInt8(value >> 8)
        }
    }
    
    func setWord(_ address: UInt16, _ value: UInt16) {
        if (!readOnly) {
            let addr = Int(address & UInt16(0xfffe))
            bytes[addr + 1] = UInt8(value & UInt16(0x00ff))
            bytes[addr] = UInt8(value >> 8)
        }
    }
    
    func debugBytesToString(address: UInt16, count: UInt16) -> String {
        var s = ">\(address.hex()):"
        for addr in address..<(address + count) {
            s = s + " " + bytes[Int(addr)].hex()
        }
        return s
    }
}


// MARK: Device and DSR support

class DSRMemoryPool : MemoryPool {
    static let dsrMemorySize: Int = 0x2000
    static let dsrMemoryOffset: UInt16 = 0x4000
    
    var cruAddress: UInt16
    
    var isEnabled: Bool = true
    {
        didSet {
            if (oldValue != isEnabled) {
                if (isEnabled) {
                    enable()
                } else {
                    disable()
                }
            }
        }
    }
    
    
    init(cruAddress: UInt16) {
        self.cruAddress = cruAddress
        super.init(capacity: Self.dsrMemorySize, readOnly: true)
    }
    
    /// Whether bit 0 can turn it on at >4000
    var isSelectable: Bool { true }

    func readCRUBit(_ cruAddress: UInt16) -> Bool? {
        return nil
    }
    
    func writeCRUBit(_ cruAddress: UInt16, _ bit: Bool) {
        // no-op
    }

    /// What bit 0-127 of the card does, for the CRU Explorer's tooltips; nil if unknown or unused.
    func cruBitName(_ bit: Int) -> String? {
        return (bit == 0) ? "card select (ROM at >4000)" : nil
    }
    
    /// Whether a write to byte `address` (>0000->1FFF in the card's space) reaches a register or RAM,
    /// for the write-to-ROM breakpoint check. ROM by default.
    func isWritable(_ address: UInt16) -> Bool {
        return false
    }

    /// Where an access at `address` (>0000->1FFF in the card's space) lands in the card's
    /// memory, for the heat map: nil for a register or nothing. The address itself by default.
    func heatOffset(_ address: UInt16) -> Int? {
        return Int(address & 0x1fff)
    }

    /// "DSR >1100 MyarcHFDC": the heat map's space and the Memory Explorer's DSR view.
    var dsrViewName: String {
        return String(format: "DSR >%04X ", Int(cruAddress) * 2) + MemoryBus.cruDeviceName(self)
    }

    /// The card's memory numbered as `heatOffset` numbers it (ROM banks, then any RAM), for the
    /// Memory Explorer's DSR view: its size, its page (a ROM bank) and its bytes, without side effects.
    var dsrImageSize: Int { Self.dsrMemorySize }
    var dsrImagePageSize: Int { Self.dsrMemorySize }
    func dsrImageByte(_ offset: Int) -> UInt8 { bytes[offset & (Self.dsrMemorySize - 1)] }
    /// Writes the card's RAM in the image; ROM is left alone.
    func setDSRImageByte(_ offset: Int, _ value: UInt8) {}

    /// A read for the debugger and the Memory Explorer, without side effects on card registers.
    func peekWord(_ address: UInt16) -> UInt16 {
        return getWord(address)
    }
    
    /// CPU cycles the card held the CPU in wait states during the last access; clears them.
    func takeWaitCycles() -> Int {
        return 0
    }

    /// The console's RESET line, which also resets the peripheral cards.
    func resetCard() {
        // no-op
    }
    
    func enable() {
        // no-op
    }
    
    func disable() {
        // no-op
    }
}


// MARK: Module Support

class OverlayedModuleMemoryPool: MemoryPool {
    @ReadByWindows var module: Module? = nil
}


class GromMemoryPool: OverlayedModuleMemoryPool {
    static let gromMemorySize: Int = 0x10000
    static let gromMemoryBankSize: Int = 0x2000
    static let gromSize: Int = 0x1800
    static let gromMemoryBanksRequired: Int = 3
    static let gromMemoryBanksMax: Int = 8

    /// The Geneve's board, whose simulated GROMs then show in this pool's place
    @ReadByWindows var geneve: GeneveBoard?

    init() {
        super.init(capacity: Self.gromMemorySize, readOnly: true)
        loadConsoleGROMs()
    }

    /// Loads GROMs 0-2 of the console being emulated (`Console.current`) from the BIOS folder.
    func loadConsoleGROMs() {
        // MAME's console GROM dumps are the TMC0430's 6K. Reads from >1800->1FFF return the
        // OR of the bytes at >0800 and >1000 below, so that part is built here.
        let groms = Console.current.groms
        for (gromMemoryBank, grom) in groms.enumerated() {
            let start = gromMemoryBank * Self.gromMemoryBankSize
            loadBIOSROM(grom, start: start, count: Self.gromSize)
            for offset in Self.gromSize..<Self.gromMemoryBankSize {
                bytes[start + offset] = bytes[start + offset - 0x0800] | bytes[start + offset - 0x1000]
            }
        }
    }
    
    /// The console GROMs as loaded (>0000->5FFF), which seed the Grommy2's bank 0.
    var consoleGROMBytes: [UInt8] { Array(bytes[0..<0x6000]) }

    /// A GROM Explorer edit to the console GROMs. The pool is read-only to the bus.
    func patchConsoleGROM(_ address: UInt16, _ value: UInt8) {
        bytes[Int(address)] = value
    }

    override func getByte(_ address: UInt16) -> UInt8 {
        if let geneve { return geneve.physicalByte(GeneveBoard.physicalGROMOffset(address)) }
        // A GRAM Kracker answers where its switches say, unless the cartridge in its slot has a GROM there
        let gk = GRAMKracker.shared
        if gk.isEnabled, module?.decodesGrom(address) != true, let value = gk.readGrom(address) {
            return value
        }
        if (address >= 0x6000) {
            if let m = module {
                return m.getGromByte(address)
            }
        } else if Grommy2.shared.isEnabled {
            return Grommy2.shared.read(address)
        } else if let board = module?.board as? StrangeCartBoard, let value = board.readSystemGromByte(address) {
            return value
        }
        return super.getByte(address)
    }
    
    override func getWord(_ address: UInt16) -> UInt16 {
        if GRAMKracker.shared.isEnabled || geneve != nil {
            return UInt16(getByte(address)) << 8 | UInt16(getByte(address &+ 1))
        }
        if (address >= 0x6000) {
            if let m = module {
                return m.getGromWord(address)
            }
        } else if Grommy2.shared.isEnabled {
            return UInt16(Grommy2.shared.read(address)) << 8 | UInt16(Grommy2.shared.read((address + 1) % 0x6000))
        } else if module?.board is StrangeCartBoard {
            return UInt16(getByte(address)) << 8 | UInt16(getByte((address + 1) % 0x6000))
        }
        return super.getWord(address)
    }
}


/// RAM a card supplies at >2000->3FFF and >A000->FFFF in place of the 32K expansion
/// (`MainMemoryPool.cardRAM`).
/// A card that can map RAM over the cartridge at >6000->7FFF.
protocol RAMBOCard: AnyObject {
    var isRAMBOMapped: Bool { get }
    /// The byte at `address` (>6000->7FFF), or nil when the card doesn't answer there
    func ramboRead(_ address: UInt16) -> UInt8?
    func ramboWrite(_ address: UInt16, _ value: UInt8)
}

protocol ExpansionRAM: AnyObject {
    func expansionByte(_ address: UInt16) -> UInt8
    func setExpansionByte(_ address: UInt16, _ value: UInt8)
}

/// A card's own RAM, for the Memory Explorer's card page view.
protocol PagedCardRAM: AnyObject {
    var cardRAMStatus: CardRAMStatus { get }
    func physicalByte(_ offset: Int) -> UInt8
    func setPhysicalByte(_ offset: Int, _ value: UInt8)
    /// The physical offset a CPU access at `address` reaches now, or nil when it isn't this
    /// RAM, for the heat map.
    func ramHeatOffset(_ address: UInt16) -> Int?
}


/// A card's DSR (its ROM banks and RAM, as `heatOffset` numbers them) as pages for the Memory
/// Explorer. Made on each refresh; the card is the state.
final class DSRImageView: PagedCardRAM {
    let dsr: DSRMemoryPool

    init(_ dsr: DSRMemoryPool) { self.dsr = dsr }

    var cardRAMStatus: CardRAMStatus {
        let pageSize = dsr.dsrImagePageSize
        let isMapped = MemoryBus.shared.activeDSRMemory === dsr
        let page = isMapped ? dsr.heatOffset(0).map { $0 / pageSize } : nil
        return CardRAMStatus(name: dsr.dsrViewName, mode: isMapped ? "on at >4000" : "off",
                             pageSize: pageSize, pageCount: (dsr.dsrImageSize + pageSize - 1) / pageSize,
                             blocks: [">4000"], pages: [page], isDSR: true)
    }

    func physicalByte(_ offset: Int) -> UInt8 {
        offset < dsr.dsrImageSize ? dsr.dsrImageByte(offset) : 0xff
    }

    func setPhysicalByte(_ offset: Int, _ value: UInt8) {
        if (offset < dsr.dsrImageSize) { dsr.setDSRImageByte(offset, value) }
    }

    func ramHeatOffset(_ address: UInt16) -> Int? { nil }
}


class MainMemoryPool: OverlayedModuleMemoryPool {
    static let mainMemorySize: Int = 0x10000
    static let mainMemoryBankSize: Int = 0x2000

    // When enabled, the SuperAMS supplies the expansion RAM at >2000->3FFF and >A000->FFFF
    let sams: SAMSMemory
    /// The TMS9995 when it's in the machine emulated: what it sees shows in this pool's place
    @ReadByWindows var chip: TMS9995?
    /// Otherwise a card that does (the Myarc card, the Horizon's 32K), or nil for the console's 32K
    var cardRAM: ExpansionRAM? = nil
    /// Cards whose RAMBO mode maps RAM over the cartridge at >6000->7FFF (the Horizon, the IDE card)
    var ramboCards: [RAMBOCard] = []
    
    init(sams: SAMSMemory) {
        self.sams = sams
        super.init(capacity: Self.mainMemorySize, readOnly: false)
        
        loadConsoleROM()
        
        // Initialize extended memory to 0xff00 (thanks @wavemotion)
        for addr in stride(from: UInt16(0x2000), to: UInt16(0x3fff), by: 2) {
            setByte(addr, 0xff)
        }
        for addr in stride(from: UInt16(0xa000), to: UInt16(0xffff), by: 2) {
            setByte(addr, 0xff)
        }
    }
    
    /// Loads the console ROM (>0000->1FFF) of the console being emulated (`Console.current`)
    /// from the BIOS folder.
    func loadConsoleROM() {
        let roms = Console.current.consoleROMs
        loadInterleavedBIOSROMs(high: roms.high, low: roms.low, from: Console.current.consoleROMOffset, count: Self.mainMemoryBankSize / 2)
        BasicDialect.lineStartPC = BasicDialect.findLineStart(in: bytes, count: Self.mainMemoryBankSize)
        BasicDialect.lineDonePC = BasicDialect.lineStartPC.flatMap {
            BasicDialect.findLineDone(in: bytes, count: Self.mainMemoryBankSize, lineStart: $0)
        }
    }

    private func isSAMSAddress(_ address: UInt16) -> Bool {
        return sams.isEnabled && SAMSMemory.isRAMAddress(address)
    }

    /// The card supplying the expansion RAM at `address`, if any.
    @inline(__always)
    private func cardRAM(at address: UInt16) -> ExpansionRAM? {
        guard let card = cardRAM, SAMSMemory.isRAMAddress(address) else { return nil }
        return card
    }

    /// A write at >6000->7FFF also reaches RAMBO pages, as MAME puts it on the bus for both.
    @inline(__always)
    private func ramboWrite(_ address: UInt16, _ value: UInt8) {
        for card in ramboCards { card.ramboWrite(address, value) }
    }
    
    override func getByte(_ address: UInt16) -> UInt8 {
        // A board's CPU never gets here, only the Memory Explorer
        if let chip { return chip.peek(address) }
        if (address >= 0x6000 && address < 0x8000) {
            // RAMBO pages drive the bus after the cartridge port (MAME's datamux order)
            for card in ramboCards {
                if let value = card.ramboRead(address) { return value }
            }
            if let m = module, m.decodesRom {
                return m.getRomByte(address)
            }
            if GRAMKracker.shared.isEnabled, let value = GRAMKracker.shared.readRom(Int(address) - 0x6000) {
                return value
            }
            if let m = module {
                return m.getRomByte(address)
            }
        }
        if (isSAMSAddress(address)) {
            return sams.getByte(address)
        }
        if let card = cardRAM(at: address) {
            return card.expansionByte(address)
        }
        return super.getByte(address)
    }
    
    override func getWord(_ address: UInt16) -> UInt16 {
        if (address >= 0x6000 && address < 0x8000) {
            if GRAMKracker.shared.isEnabled && module?.decodesRom != true || ramboCards.contains(where: \.isRAMBOMapped) {
                let a = address & 0xfffe
                return UInt16(getByte(a)) << 8 | UInt16(getByte(a + 1))
            }
            if let m = module {
                return m.getRomWord(address)
            }
        }
        if (isSAMSAddress(address)) {
            return sams.getWord(address)
        }
        if let card = cardRAM(at: address) {
            let a = address & 0xfffe
            return UInt16(card.expansionByte(a)) << 8 | UInt16(card.expansionByte(a + 1))
        }
        return super.getWord(address)
    }
    
    override func setByte(_ address: UInt16, _ value: UInt8) {
        if ((address >= 0x6000) && (address < 0x8000)) {
            ramboWrite(address, value)
            // Both the GRAM Kracker and the cartridge in its slot see the write
            if GRAMKracker.shared.isEnabled {
                GRAMKracker.shared.writeRom(Int(address) - 0x6000, value)
                module?.writeRomByte(address, value)
                return
            }
            if let m = module {
                m.writeRomByte(address, value)
                return
            }
            return
        }
        if (isSAMSAddress(address)) {
            sams.setByte(address, value)
            return
        }
        if let card = cardRAM(at: address) {
            card.setExpansionByte(address, value)
            return
        }
        super.setByte(address, value)
    }
    
    override func setWord(_ address: UInt16, _ value: UInt16) {
        if ((address >= 0x6000) && (address < 0x8000)) {
            if GRAMKracker.shared.isEnabled {
                let addr = address & 0xfffe
                setByte(addr + 1, UInt8(value & 0x00ff))
                setByte(addr, UInt8(value >> 8))
                return
            }
            if let m = module {
                // LSB first, as the console's 8-bit multiplexer writes it
                let addr = address & 0xfffe
                ramboWrite(addr + 1, UInt8(value & 0x00ff))
                ramboWrite(addr, UInt8(value >> 8))
                m.writeRomByte(addr + 1, UInt8(value & 0x00ff))
                m.writeRomByte(addr, UInt8(value >> 8))
                return
            }
        }
        if (isSAMSAddress(address)) {
            sams.setWord(address, value)
            return
        }
        if let card = cardRAM(at: address) {
            let a = address & 0xfffe
            card.setExpansionByte(a + 1, UInt8(value & 0x00ff))
            card.setExpansionByte(a, UInt8(value >> 8))
            return
        }
        if ((address >= 0x6000) && (address < 0x8000)) {
            // No cartridge: only a card (RAMBO, the PGRAM, the HSGPL) takes it
            let a = address & 0xfffe
            ramboWrite(a + 1, UInt8(value & 0x00ff))
            ramboWrite(a, UInt8(value >> 8))
            return
        }
        super.setWord(address, value)
    }
}



// MARK: MemoryBus

class MemoryBus {
    static let shared = MemoryBus()

    var has32kExpansion: Bool
    
    let sams = SAMSMemory()
    
    private(set) var mainMemory: MainMemoryPool
    private(set) var gromMemory: GromMemoryPool
    @ReadByWindows private(set) var dsrMemory: [UInt16:DSRMemoryPool] = [:]
    private(set) var activeDSRMemory: DSRMemoryPool? = nil
    let hfdc: MyarcHFDC
    /// The TI Disk Controller, fitted at >1100 instead of the HFDC when chosen (`DiskController`)
    let tiFDC: TIDiskController
    /// The CorComp cards, fitted at >1100 likewise
    let corcomp: CorCompDiskController
    let corcompRevA: CorCompDiskController
    let bwg: BwGDiskController
    let hx5102: HX5102
    /// The Myarc Disk Controller (DDCC-1), fitted at >1100 likewise
    let myarcDDCC: MyarcDiskController
    /// The Myarc memory card (a memory expansion choice) and the Horizon RAMdisk, each at its CRU base
    let myarcMemory = MyarcMemory()
    let pgram = PGRAMCard()
    let hsgpl = HSGPLCard()
    let evpc = EVPCCard()
    /// Enabled while the console is the SGCPU
    let sgcpu = SGCPUBoard()
    /// The two cards that answer the GROM ports, when fitted
    private var gromCards: [GROMPortCard] = []
    let corcompMemory = CorCompMemory()
    let foundationMemory = FoundationMemory()
    let horizon = HorizonRAMDisk()
    /// The Nouspikel IDE card, at its CRU base
    let ide = NouspikelIDE()
    /// The WHT SCSI host adapter, at its CRU base
    let scsi = WHTSCSI()
    /// The TI-99/4A's Hexbus Interface, fitted when the HX5102 is chosen
    let hexbusInterface = HexbusInterface()
    private var wantsHexbusInterface = false
    /// The CF7+ or nanoPEB, at its CRU base (the nanoPEB's serial half is `rs232Cards[0]`)
    let cf7 = CF7Card()
    /// The P-Code card, at >1F00 when on
    let pcodeCard = PCodeCard()
    /// RS232/PIO cards at >1300 and >1500
    let rs232Cards = [RS232Card(cardIndex: 0), RS232Card(cardIndex: 1)]
    /// The Thermal Printer sidecar, at >1800 when on
    let thermalPrinter = ThermalPrinter()
    /// CLIP and CLOCK, when on
    let hostDevices = HostDevicesCard()
    
    @ReadByWindows private(set) var module: Module?

    /// The Geneve's or TI-99/8's board, which then takes every CPU access (`Console.select` changes it, on the CPU thread)
    @ReadByWindows var board: ComputerBoard? {
        didSet {
            geneve = board as? GeneveBoard
            ti998 = board as? TI998Board
            chip = board?.chip
            mainMemory.chip = chip
            gromMemory.geneve = geneve
        }
    }
    @ReadByWindows private(set) var geneve: GeneveBoard?
    @ReadByWindows private(set) var ti998: TI998Board?
    @ReadByWindows private var chip: TMS9995?
    
    /// The VDP fitted (`VDP.select` changes it, on the CPU thread).
    var vdp: VideoDisplayProcessor = VDP.current
    private var sound: TMS9919Sound = TMS9919Sound.shared
    private let sid = SIDMaster99.shared
    private let forti = FORTi.shared
    private var speech: TMS5220Speech = TMS5220Speech.shared
    
    var gromAddress: UInt16 = UInt16(0x0000)
    /// The CPU is fetching an instruction, or reading an operand whose value it discards (a
    /// MOV's destination): not a data read for breakpoints
    var isFetching = false
    /// The CPU is fetching an instruction word (opcode or operand): the heat map's Execute layer
    var isInstructionFetch = false
    /// The first byte of a two-byte VDP address or register write, for register breakpoints.
    /// Kept here, not in the VDP, so it works the same for every VDP.
    private var vdpLatchedByte: UInt8? = nil

    /// The VDP was reset: it waits for a first byte again.
    func forgetVDPLatch() { vdpLatchedByte = nil }

    private var gromAddressChanging: Bool = false
    /// The GROM address before the last increment, while `gromAddress` is still `next`: where a data write goes.
    /// Stepping back can't tell >FFFF (which wraps to >E000) from >DFFF under UberGROM rollover.
    private var gromLastStep: (previous: UInt16, next: UInt16)? = nil
    private var gromCurrentByte: UInt8 = UInt8(0x00)
    /// Where gromCurrentByte was prefetched from, for breakpoints
    private(set) var gromCurrentByteAddress: UInt16 = 0
        
    var isDebug = SettingsModel.getDebugMemoryBus()
    private static let logger = Logger(label: "ti-memorybus")

    
    private init() {
        self.has32kExpansion = SettingsModel.getMemory32kEnabled()
        self.mainMemory = MainMemoryPool(sams: sams)
        self.gromMemory = GromMemoryPool()
        let hfdc = MyarcHFDC()
        self.hfdc = hfdc
        self.tiFDC = TIDiskController(hfdc: hfdc)
        self.corcomp = CorCompDiskController(hfdc: hfdc, revA: false)
        self.corcompRevA = CorCompDiskController(hfdc: hfdc, revA: true)
        self.bwg = BwGDiskController(hfdc: hfdc)
        self.hx5102 = HX5102(hfdc: hfdc)
        self.myarcDDCC = MyarcDiskController(hfdc: hfdc)
        mainMemory.ramboCards = [sgcpu, horizon, ide, pgram, hsgpl]

        loadDSRs()
        hexbusInterface.loadROM()
        fitHexbusDrive(DiskController.saved)
        fitMemoryCards()
    }
    
    private func loadDSRs() {
        dsrMemory[MyarcHFDC.cruAddress] = diskCard(DiskController.saved)
        // A TIPI at >1100 takes the disk controller's place (Settings keeps the controller None then)
        dsrMemory[TIPIDSR.cruAddress] = TIPIDSR()
    }

    /// Moves the TIPI to another CRU bit address. Run it inside a system reset's `prepare`:
    /// the console finds cards' DSRs at power-up.
    func moveTIPI(to cruAddress: UInt16) {
        guard let tipi = dsrMemory[TIPIDSR.cruAddress] as? TIPIDSR else { return }
        dsrMemory[TIPIDSR.cruAddress] = nil
        if (TIPIDSR.cruAddress == MyarcHFDC.cruAddress) {
            dsrMemory[MyarcHFDC.cruAddress] = diskCard(DiskController.saved)
        }
        TIPIDSR.cruAddress = cruAddress
        tipi.cruAddress = cruAddress
        dsrMemory[cruAddress] = tipi
        activeDSRMemory = nil
        fitMemoryCards()
    }

    /// Fits the chosen disk controller at >1100 (both cards answer it). Run it inside a system
    /// reset's `prepare`: the old card lets go of the shared drives, and the new one is reset.
    func selectDiskController(_ controller: DiskController) {
        hfdc.resetCard()
        tiFDC.resetCard()
        corcomp.resetCard()
        corcompRevA.resetCard()
        corcomp.loadDSR()       // Settings > Disks picks the CorComp cards' DSRs
        corcompRevA.loadDSR()
        bwg.resetCard()
        myarcDDCC.resetCard()
        hfdc.isEnabled = (controller == .hfdc)
        tiFDC.isEnabled = (controller == .tiFDC)
        corcomp.isEnabled = (controller == .corcomp)
        corcompRevA.isEnabled = (controller == .corcompRevA)
        bwg.isEnabled = (controller == .bwg)
        myarcDDCC.isEnabled = (controller == .myarcDDCC)
        if (TIPIDSR.cruAddress != MyarcHFDC.cruAddress) {
            dsrMemory[MyarcHFDC.cruAddress] = diskCard(controller)
        }
        activeDSRMemory = nil
        fitHexbusDrive(controller)
        fitMemoryCards()
    }

    /// The HX5102 is on the TI-99/8's Hexbus, or the TI-99/4A's Hexbus Interface (which `fitMemoryCards` then
    /// fits), not in a slot, but shares the cards' drives
    private func fitHexbusDrive(_ controller: DiskController) {
        let console = Console.current
        wantsHexbusInterface = controller == .hx5102 && !console.hasTMS9995 && !console.isSGCPU && hexbusInterface.hasROM
        let bus = wantsHexbusInterface ? hexbusInterface.hexbus : console.isTI998 ? ti998?.hexbus : nil
        hx5102.fit(on: controller == .hx5102 ? bus : nil)
    }

    /// The disk controller for the machine just chosen
    func refitDiskController() {
        fitHexbusDrive(DiskController.saved)
        guard TIPIDSR.cruAddress != MyarcHFDC.cruAddress else { return }
        dsrMemory[MyarcHFDC.cruAddress] = diskCard(DiskController.saved)
    }

    /// Fits the Myarc memory card and the Horizon RAMdisk as Settings have them, after the TIPI and
    /// the disk controller (whose slots they never take: Settings refuses conflicts). Run it inside
    /// a system reset's `prepare`: the console finds the DSRs at power-up, and software sizes memory.
    func fitMemoryCards() {
        if let base = horizon.phoenixCRUAddress, dsrMemory[base] === horizon { dsrMemory[base] = nil }
        for card in [evpc, sgcpu, myarcMemory, corcompMemory, foundationMemory, horizon, pgram, hsgpl, ide, scsi, cf7, pcodeCard] + rs232Cards + [thermalPrinter, hexbusInterface, hostDevices] as [DSRMemoryPool] where dsrMemory[card.cruAddress] === card {
            dsrMemory[card.cruAddress] = nil
        }
        // Before the others, as the console doesn't work without it
        if (Console.current.hasEVPC) { evpc.configure() }
        evpc.resetCard()
        fit(evpc, Console.current.hasEVPC)
        let isSGCPU = Console.current.isSGCPU
        if (isSGCPU) { sgcpu.loadROMs() }
        sgcpu.resetCard()
        fit(sgcpu, isSGCPU)

        let myarcSize = SettingsModel.getMyarcMemSize()
        myarcMemory.cruAddress = SettingsModel.getMyarcMemCRUBase() / 2
        myarcMemory.sizeInKB = myarcSize ?? 512
        myarcMemory.loadDSR()
        myarcMemory.resetCard()
        myarcMemory.keepsRAM = SettingsModel.getMyarcMemKeepRAM()
        fit(myarcMemory, myarcSize != nil)
        if (myarcMemory.isEnabled) { myarcMemory.loadFileIfNeeded() }

        let corcompSize = SettingsModel.getCorCompMemSize()
        corcompMemory.cruAddress = SettingsModel.getCorCompMemCRUBase() / 2
        corcompMemory.sizeInKB = corcompSize ?? 512
        corcompMemory.loadDSR(preferred: SettingsModel.getCorCompMemVersion())
        corcompMemory.resetCard()
        corcompMemory.keepsRAM = SettingsModel.getCorCompMemKeepRAM()
        fit(corcompMemory, corcompSize != nil)
        if (corcompMemory.isEnabled) { corcompMemory.loadFileIfNeeded() }

        foundationMemory.loadDSR(preferred: SettingsModel.getFoundationMemVersion())
        foundationMemory.resetCard()
        fit(foundationMemory, SettingsModel.getFoundationMemEnabled())

        let config = HorizonRAMDisk.Configuration.saved
        horizon.configure(config)
        horizon.resetCard()
        fit(horizon, config.isEnabled)
        if horizon.isEnabled, let base = horizon.phoenixCRUAddress, !(dsrMemory[base].map { $0.isEnabled || $0 is TIPIDSR } ?? false) {
            dsrMemory[base] = horizon
        }

        let ideConfig = NouspikelIDE.Configuration.saved
        ide.cruAddress = ideConfig.cruBase / 2
        ide.configure(clockChip: ideConfig.clockChip)
        ide.resetCard()
        fit(ide, ideConfig.isEnabled)

        let scsiConfig = WHTSCSI.Configuration.saved
        scsi.cruAddress = scsiConfig.cruBase / 2
        scsi.loadDSR(preferred: scsiConfig.version)
        scsi.blockModeSwitch = scsiConfig.blockMode
        scsi.resetCard()
        fit(scsi, scsiConfig.isEnabled)

        let cf7Config = CF7Card.Configuration.saved
        cf7.cruAddress = cf7Config.cruBase / 2
        if let adapter = cf7Config.adapter { cf7.configure(adapter) }
        cf7.resetCard()
        fit(cf7, cf7Config.adapter != nil)

        pcodeCard.loadROMs()
        pcodeCard.resetCard()
        fit(pcodeCard, SettingsModel.getPCodeCardEnabled())

        rs232Cards[0].isNanoPEB = cf7.isEnabled && cf7.adapter == .nanoPEB
        for card in rs232Cards {
            card.loadDSR()
            card.resetCard()
            fit(card, card.isNanoPEB || SettingsModel.getRS232CardEnabled(card.cardIndex) && RS232Card.hasROM)
        }
        SerialPorts.isNanoPEB = rs232Cards[0].isNanoPEB
        SerialPorts.cardFitted = rs232Cards.map(\.isEnabled)

        thermalPrinter.loadDSR()
        thermalPrinter.resetCard()
        fit(thermalPrinter, SettingsModel.getThermalPrinterEnabled())

        hexbusInterface.resetCard()
        fit(hexbusInterface, wantsHexbusInterface)

        pgram.configure()
        pgram.resetCard()
        fit(pgram, PGRAMCard.savedSize != nil)
        let wantsHSGPL = isSGCPU || UserDefaults.standard.bool(forKey: HSGPLCard.enabledKey)
        hsgpl.configure(isEnabled: wantsHSGPL)
        if (isSGCPU) { hsgpl.installConsoleGROMs(Console.current.groms) }
        hsgpl.resetCard()
        fit(hsgpl, wantsHSGPL)
        gromCards = ([pgram, hsgpl] as [GROMPortCard]).filter(\.isEnabled)

        // Last, as it takes whatever base is left
        hostDevices.resetCard()
        if let base = HostDevicesCard.cruChoices.first(where: { dsrMemory[$0 / 2] == nil }) {
            hostDevices.cruAddress = base / 2
            fit(hostDevices, UserDefaults.standard.bool(forKey: HostDevicesCard.enabledKey))
        }

        mainMemory.cardRAM = myarcMemory.isEnabled ? myarcMemory : corcompMemory.isEnabled ? corcompMemory
            : foundationMemory.isEnabled ? foundationMemory : ((horizon.isEnabled && horizon.has32K) ? horizon : nil)
        activeDSRMemory = nil
    }

    /// The Horizon's hide switch, which works while the console runs (CPU lock held)
    func hideHorizon(_ hidden: Bool) {
        horizon.setHidden(hidden)
        if (hidden && activeDSRMemory === horizon) { activeDSRMemory = nil }
    }

    /// A board's accesses come without the instruction
    private var boardPC: UInt16? { board == nil ? nil : TMS9900CPU.shared.instrPC }

    /// Also the disk controllers, TIPI, Speech Synthesizer and sound cards work on a Geneve and a TI-99/8, not these others.
    private func fit(_ card: DSRMemoryPool, _ enable: Bool) {
        // Those that plug into a console's side or replace the SGCPU's own RAM or GROMs don't fit the SGCPU.
        let enable = enable && (board == nil || card is RS232Card || card === horizon || card === ide || card === scsi)
            && !(Console.current.isSGCPU && [myarcMemory, corcompMemory, foundationMemory, pgram, cf7, thermalPrinter].contains { $0 === card })
        if enable, let other = dsrMemory[card.cruAddress], other.isEnabled || other is TIPIDSR {
            MemoryBus.logger.warning("MemoryBus: CRU >\((card.cruAddress * 2).hex()) is taken; \(Self.cruDeviceName(card)) not fitted")
            card.isEnabled = false
            return
        }
        card.isEnabled = enable
        if (enable) {
            dsrMemory[card.cruAddress] = card
        }
    }

    /// The fitted cards with RAM of their own, for the Memory Explorer.
    var pagedCards: [PagedCardRAM] {
        if let board { return [board] }
        var cards: [PagedCardRAM] = []
        if (sams.isEnabled) { cards.append(sams) }
        if (myarcMemory.isEnabled) { cards.append(myarcMemory) }
        if (corcompMemory.isEnabled) { cards.append(corcompMemory) }
        if (foundationMemory.isEnabled) { cards.append(foundationMemory) }
        if (horizon.isEnabled) { cards.append(horizon) }
        return cards
    }

    /// The fitted cards' DSRs as pages, by CRU base, for the Memory Explorer (with `pagedCards`).
    var dsrViews: [PagedCardRAM] {
        // A split Horizon is there twice
        dsrMemory.filter { $0.key == $0.value.cruAddress }.values.filter { $0.isEnabled }.sorted { $0.cruAddress < $1.cruAddress }.map { DSRImageView($0) }
            + (pcodeCard.isEnabled ? [PCodeGROMView(pcodeCard)] : [])
    }

    /// The card at >1100 for a choice; the HFDC object stands in for None (it's disabled then)
    /// and for a BwG in a Geneve, where its wait states don't work (MAME leaves it out too).
    private func diskCard(_ controller: DiskController) -> DSRMemoryPool {
        switch (controller) {
        case .tiFDC: return tiFDC
        case .corcomp: return corcomp
        case .corcompRevA: return corcompRevA
        case .bwg: return geneve == nil ? bwg : hfdc
        case .myarcDDCC: return myarcDDCC
        case .hfdc, .hx5102, .none: return hfdc
        }
    }

    /// Reloads every ROM from the BIOS folder (`BIOSStore`), after the folder was chosen. Run it
    /// while the CPU is stopped or inside a system reset's `prepare`; a system reset should follow.
    func loadBIOS() {
        // The new folder may add or lose the 4QI and 99/4 sets
        Console.setCurrent(Console.effectiveSaved)
        mainMemory.loadConsoleROM()
        gromMemory.loadConsoleGROMs()
        Grommy2.shared.consoleGROMsChanged()
        GRAMKracker.shared.loadLoader()
        (dsrMemory[TIPIDSR.cruAddress] as? TIPIDSR)?.loadDSR()
        hfdc.loadDSR()
        tiFDC.loadDSR()
        corcomp.loadDSR()
        DispatchQueue.main.async {
            ObjectFileModel.shared.romsChanged()
        }
        corcompRevA.loadDSR()
        bwg.loadDSR()
        hx5102.loadROM()
        hexbusInterface.loadROM()
        fitHexbusDrive(DiskController.saved)
        myarcDDCC.loadDSR()
        myarcMemory.loadDSR()
        corcompMemory.loadDSR(preferred: SettingsModel.getCorCompMemVersion())
        foundationMemory.loadDSR(preferred: SettingsModel.getFoundationMemVersion())
        fitMemoryCards()   // the P-Code card is fitted only with its ROMs
        TMS5220Speech.shared.loadROM()
        JoystickPortDevice.plugIn()
    }
    
    /// Nanoseconds the cards haven't been given yet, on a TI-99/8
    private var cardTimeLeft: UInt64 = 0

    /// Clocks the cards that run in emulated time; called by the CPU after each instruction.
    @inline(__always)
    func advancePeripherals(cycles: Int) {
        if (HeatMap.shared.isRecording) {
            HeatMap.shared.advance(cycles: cycles)
        }
        board?.advance(cycles: cycles)
        var cycles = cycles
        if (ti998 != nil) {
            // The cards count the 4A's 333 ns cycles
            let time = UInt64(cycles) * TI998Board.nanosecondsPerCycle + cardTimeLeft
            cardTimeLeft = time % 333
            cycles = Int(time / 333)
        }
        CassettePort.shared.advance(cycles: cycles)
        MBX.shared.advance(cycles: cycles)
        IRHandsets.shared.advance(cycles: cycles)
        if (rs232Cards[0].isEnabled) { rs232Cards[0].advance(cycles: cycles) }
        if (rs232Cards[1].isEnabled) { rs232Cards[1].advance(cycles: cycles) }
        if (thermalPrinter.isEnabled) { thermalPrinter.advance(cycles: cycles) }
        if (ide.isEnabled) { ide.advance(cycles: cycles) }
        if (scsi.isEnabled) { scsi.advance(cycles: cycles) }
        if (cf7.isEnabled) { cf7.advance(cycles: cycles) }
        if (hsgpl.isEnabled) { hsgpl.advance(cycles: cycles) }
        if (hfdc.isEnabled) {
            hfdc.advance(cycles: cycles)
        } else if (tiFDC.isEnabled) {
            tiFDC.advance(cycles: cycles)
        } else if (corcomp.isEnabled) {
            corcomp.advance(cycles: cycles)
        } else if (corcompRevA.isEnabled) {
            corcompRevA.advance(cycles: cycles)
        } else if (bwg.isEnabled) {
            bwg.advance(cycles: cycles)
        } else if (myarcDDCC.isEnabled) {
            myarcDDCC.advance(cycles: cycles)
        } else if (hx5102.isEnabled) {
            hx5102.advance(cycles: cycles)
        }
    }
    
    /// Fills the RAM that loses its contents with the power with random bytes, for finding programs
    /// that count on what's there. Cards that keep their RAM in a file are left alone.
    func scrambleRAM() {
        let ram = mainMemory.bytes.baseAddress!
        arc4random_buf(ram + 0x2000, 0x2000)
        arc4random_buf(ram + 0x8000, 0x0400)
        arc4random_buf(ram + 0xa000, 0x6000)
        sams.scramble()
        if (!myarcMemory.keepsRAM) { myarcMemory.scramble() }
        if (!corcompMemory.keepsRAM) { corcompMemory.scramble() }
        foundationMemory.scramble()
        for address in 0..<0x4000 {
            VDP.current.pokeVRAM(address, UInt8.random(in: 0...255))
        }
    }

    /// System reset: every card is reset and deselected, as the cleared CRU bits deselect them.
    func resetDSRs() {
        for dsr in dsrMemory.values {
            dsr.resetCard()
        }
        if (hx5102.isEnabled) { hx5102.reset() }
        activeDSRMemory = nil
        connectCartridge()
    }

    /// The cartridge in the port, which the SGCPU doesn't have
    private var insertedModule: Module?

    /// Connects the cartridge to the bus, unless the console has no port for it
    private func connectCartridge() {
        module = Console.current.isSGCPU ? nil : insertedModule
        gromMemory.module = module
        mainMemory.module = module
    }

    public func loadModule(module: Module?) {
        // Inserting a cartridge resets the whole console. The swap happens inside the reset,
        // at an instruction boundary, so a running game can't execute code from the new module.
        TMS9900CPU.shared.resetSystem { [self] in
            insertedModule = module
            connectCartridge()
            module?.resetCartridge()
            DispatchQueue.main.async {
                ObjectFileModel.shared.romsChanged()
            }
        }
    }
    
    
    public func readByte(_ address: UInt16, instruction: TMS9900Instruction? = nil, ignoreSideEffects: Bool = false) -> UInt8 {
        if let chip {
            guard !ignoreSideEffects else { return chip.peek(address) }
            if (HeatMap.shared.isRecording && instruction != nil && !isFetching) {
                recordHeat(address, isByte: true, .read)
            }
            let byte = chip.readByte(address)
            if (isBreakpointDataRead(instruction, false)) {
                // `word` as on the TI: the byte in its half
                Breakpoints.shared.memoryRead(address, isByte: true, value: UInt16(byte), word: (address & 1) != 0 ? UInt16(byte) : UInt16(byte) << 8)
            }
            return byte
        }
        let word = readWordUnchecked(address, instruction: instruction, ignoreSideEffects: ignoreSideEffects)
        let byte: UInt8
        if (address & UInt16(0x0001) != 0) {
            // Low byte
            byte = UInt8(word & UInt16(0x00ff))
        } else {
            // High byte
            byte = UInt8((word & UInt16(0xff00)) >> 8)
        }
        if (isBreakpointDataRead(instruction, ignoreSideEffects)) {
            Breakpoints.shared.memoryRead(address, isByte: true, value: UInt16(byte), word: word)
        }
        if (HeatMap.shared.isRecording && instruction != nil && !isFetching && !ignoreSideEffects) {
            recordHeat(address, isByte: true, .read)
        }
        return byte
    }

    public func readWord(_ address: UInt16, instruction: TMS9900Instruction? = nil, ignoreSideEffects: Bool = false) -> UInt16 {
        if let chip {
            let even = address & 0xfffe
            guard !ignoreSideEffects else { return UInt16(chip.peek(even)) << 8 | UInt16(chip.peek(even | 1)) }
            if (HeatMap.shared.isRecording) {
                if (isInstructionFetch) {
                    recordHeat(address, isByte: false, .execute)
                } else if (instruction != nil && !isFetching) {
                    recordHeat(address, isByte: false, .read)
                }
            }
            let word = chip.readWord(address)
            if (isBreakpointDataRead(instruction, false)) {
                Breakpoints.shared.memoryRead(address, isByte: false, value: word, word: word)
            }
            return word
        }
        let word = readWordUnchecked(address, instruction: instruction, ignoreSideEffects: ignoreSideEffects)
        if (isBreakpointDataRead(instruction, ignoreSideEffects)) {
            Breakpoints.shared.memoryRead(address, isByte: false, value: word, word: word)
        }
        if (HeatMap.shared.isRecording && !ignoreSideEffects) {
            if (isInstructionFetch) {
                recordHeat(address, isByte: false, .execute)
            } else if (instruction != nil && !isFetching) {
                recordHeat(address, isByte: false, .read)
            }
        }
        return word
    }

    /// Only the CPU's own data reads: the debugger peeks and read-before-write pass no instruction
    private func isBreakpointDataRead(_ instruction: TMS9900Instruction?, _ ignoreSideEffects: Bool) -> Bool {
        return Breakpoints.shared.isArmed && instruction != nil && !isFetching && !ignoreSideEffects
    }

    /// A read without breakpoint checks, which run once the value is known.
    private func readWordUnchecked(_ address: UInt16, instruction: TMS9900Instruction?, ignoreSideEffects: Bool) -> UInt16 {
        var addr = UInt16(address & UInt16(0xfffe))
        
        if (addr >= UInt16(0x8000) && addr < UInt16(0x8400)) {
            // Scratchpad - no wait states - 0x80xx, 0x81xx, and 0x82xx all mapped to 0x83xx, but on the SGCPU
            if ((addr & UInt16(0xff00)) != UInt16(0x8300) && !sgcpu.isEnabled) {
                let newAddr = UInt16(0x8300) | (addr & UInt16(0x00ff))
                if (isDebug) {
                    MemoryBus.logger.info("MemoryBus: Mapping read from scratchpad RAM: address=\(address.hex()) to \(newAddr.hex()) \(instructionToString(instruction))")
                }
                addr = newAddr
            }
        }
        else if ((addr >= UInt16(0x2000)) && (instruction != nil) && !isOnWideBus(addr)) {
            // Anything other than ROM (<0x2000) or Scratchpad has 4 cycles added for wait states on 8-bit bus
            instruction!.cycles += 4
        }
        
        if (addr >= UInt16(0x4000) && addr < UInt16(0x6000)) {
            if (isSAMSMapperAddress(addr)) {
                return sams.readMapperWord(addr)
            }
            if let dsrMemory = activeDSRMemory {
                if (ignoreSideEffects) {
                    return dsrMemory.peekWord(addr - DSRMemoryPool.dsrMemoryOffset)
                }
                let word = dsrMemory.getWord(addr - DSRMemoryPool.dsrMemoryOffset)
                // A card's wait states hold the CPU (the TI Disk Controller waiting for its FDC)
                if let instr = instruction {
                    instr.cycles += dsrMemory.takeWaitCycles()
                }
                return word
            }
            else if (isDebug) {
                MemoryBus.logger.warning("MemoryBus: Ignoring read from DSR space: address=\(address.hex()) \(instructionToString(instruction))")
            }
            return UInt16(0)
        }
        else if (addr >= UInt16(0x8400) && addr < UInt16(0xa000) && !ignoreSideEffects) {
            // Mapped memory ports
            let result = UInt16(mappedRead(addr, instruction: instruction))
            return result << 8
        }
        
        // LSB is accessed first
        let lsb = UInt16(mainMemory.getByte(addr + 1))
        let msb = UInt16(mainMemory.getByte(addr))
        return (msb << 8) | lsb
    }
    
    public func writeByte(_ address: UInt16, _ value: UInt8, instruction: TMS9900Instruction? = nil) {
        if let chip {
            if (Breakpoints.shared.isArmed && instruction != nil) {
                // An 8-bit bus: no read before the write, so the other byte of `word` is 0
                Breakpoints.shared.memoryWrite(address, isByte: true, value: UInt16(value), word: (address & 1) != 0 ? UInt16(value) : UInt16(value) << 8)
            }
            if (HeatMap.shared.isRecording && instruction != nil) {
                recordHeat(address, isByte: true, .write)
            }
            chip.writeByte(address, value)
            return
        }
        if (isSAMSMapperAddress(address)) {
            // The mapper latches whichever byte is written, even or odd
            if (instruction != nil) {
                instruction!.cycles += 4
            }
            if (isDebug) {
                MemoryBus.logger.info("MemoryBus: SAMS mapper register \(((address >> 1) & 0x000f).hex()) = \(value.hex()) \(instructionToString(instruction))")
            }
            if (UndoLog.shared.isOn) { UndoLog.shared.add(.samsRegister, address & 0xfffe, UInt64(sams.readMapperWord(address))) }
            sams.writeMapperByte(address, value)
            return
        }
        
        // Implement read-before-write semantics
        var word: UInt16 = UInt16(0x0000)
        if (address < UInt16(0x8400) || address >= UInt16(0xa000)) {
            // Not a mapped memory address, so read before write
            word = readWord(address)
        }
        
        if (address & UInt16(0x0001) != 0) {
            // Low byte
            word = (word & UInt16(0xff00)) | UInt16(value)
        } else {
            // High byte
            word = (word & UInt16(0x00ff)) | (UInt16(value) << 8)
        }
        if (Breakpoints.shared.isArmed && instruction != nil) {
            // Mapped I/O has no read-before-write: the other byte of `word` is 0
            Breakpoints.shared.memoryWrite(address, isByte: true, value: UInt16(value), word: word)
        }
        if (HeatMap.shared.isRecording && instruction != nil) {
            recordHeat(address, isByte: true, .write)
        }
        writeWord(address, word, instruction: instruction, isByte: true)
    }
    
    public func writeWord(_ address: UInt16, _ value: UInt16, instruction: TMS9900Instruction? = nil, isByte: Bool = false) {
        if let chip {
            if (Breakpoints.shared.isArmed && instruction != nil) {
                Breakpoints.shared.memoryWrite(address, isByte: false, value: value, word: value)
            }
            if (HeatMap.shared.isRecording && instruction != nil) {
                recordHeat(address, isByte: false, .write)
            }
            chip.writeWord(address, value)
            return
        }
        var addr = UInt16(address & UInt16(0xfffe))
        if (!isByte && Breakpoints.shared.isArmed && instruction != nil) {
            Breakpoints.shared.memoryWrite(address, isByte: false, value: value, word: value)
        }
        if (!isByte && HeatMap.shared.isRecording && instruction != nil) {
            recordHeat(address, isByte: false, .write)
        }
        
        if (addr >= UInt16(0x8000) && addr < UInt16(0x8400)) {
            // Scratchpad - no wait states - 0x80xx, 0x81xx, and 0x82xx all mapped to 0x83xx, but on the SGCPU
            if ((addr & UInt16(0xff00)) != UInt16(0x8300) && !sgcpu.isEnabled) {
                let newAddr = UInt16(0x8300) | (addr & UInt16(0x00ff))
                if (isDebug) {
                    MemoryBus.logger.info("MemoryBus: Mapping write to scratchpad RAM: address=\(address.hex()) to \(newAddr.hex()), value=\(value.hex()) \(instructionToString(instruction))")
                }
                addr = newAddr
            }
        }
        else if (addr < UInt16(0x2000)) {
            if (isDebug) {
                MemoryBus.logger.warning("MemoryBus: Ignoring write to ROM: address=\(address.hex()), value=\(value.hex()) \(instructionToString(instruction))")
            }
            return
        }
        else if (instruction != nil && !isOnWideBus(addr)) {
            // Anything other than ROM (<0x2000) or Scratchpad has 4 cycles added for wait states on 8-bit bus
            instruction!.cycles += 4
        }
        
        if (!self.has32kExpansion && !sams.isEnabled && mainMemory.cardRAM == nil && ((addr >= UInt16(0x2000) && addr < UInt16(0x4000)) || addr >= UInt16(0xa000))) {
            if (isDebug) {
                MemoryBus.logger.warning("MemoryBus: Ignoring write to missing 32k expansion: address=\(address.hex()), value=\(value.hex()) \(instructionToString(instruction))")
            }
            return
        }
        if (addr >= UInt16(0x4000) && addr < UInt16(0x6000)) {
            if (sid.isMapped(addr)) {
                if (UndoLog.shared.isOn) { UndoLog.shared.touched(.sound) }
                // The card sees each byte the multiplexer writes (odd, then even); a byte write's
                // other byte is the read-before-write's, which it isn't given
                if (!isByte) {
                    sid.write(addr, UInt8(value & 0xff), pc: instruction?.address)
                    sid.write(addr, UInt8(value >> 8), pc: instruction?.address)
                } else {
                    sid.write(addr, (address & 1) != 0 ? UInt8(value & 0xff) : UInt8(value >> 8), pc: instruction?.address)
                }
            }
            if (isSAMSMapperAddress(addr)) {
                if (isDebug) {
                    MemoryBus.logger.info("MemoryBus: SAMS mapper register \(((addr >> 1) & 0x000f).hex()) = \(UInt8(value >> 8).hex()) \(instructionToString(instruction))")
                }
                if (UndoLog.shared.isOn) { UndoLog.shared.add(.samsRegister, addr, UInt64(sams.readMapperWord(addr))) }
                sams.writeMapperWord(addr, value)
                return
            }
            if let dsrMemory = activeDSRMemory {
                if (UndoLog.shared.isOn) { UndoLog.shared.touched(.card) }
                dsrMemory.setWord(addr - DSRMemoryPool.dsrMemoryOffset, value)
                if let instr = instruction {
                    instr.cycles += dsrMemory.takeWaitCycles()
                }
                return
            }
            if (isDebug) {
                MemoryBus.logger.warning("MemoryBus: Ignoring write to unmapped DSR space: address=\(address.hex()), value=\(value.hex()) \(instructionToString(instruction))")
            }
            return
        }
        if (isDebug && addr >= UInt16(0x6000) && addr < UInt16(0x8000)) {
            MemoryBus.logger.info("MemoryBus: Writing to module ROM: address=\(address.hex()), value=\(value.hex()) \(instructionToString(instruction))")
        }
        if (addr >= UInt16(0x8400) && addr < UInt16(0xa000)) {
            // Mapped memory ports
            mappedWrite(addr, UInt8(value >> 8), instruction: instruction)
            // Fall through so write is logged to mainMemory for debugging
        }
        
        let isUndoLogged = UndoLog.shared.isOn && !(addr >= 0x8400 && addr < 0xa000)
        let isCartridgeWrite = addr >= 0x6000 && addr < 0x8000
        let undoPage = isUndoLogged && isCartridgeWrite ? module?.undoPage : nil
        // A read of a board that does more than hold banks and RAM could change it
        let undoWord = !isUndoLogged || isCartridgeWrite && undoPage == nil && module != nil ? 0 : wordForUndo(addr)
        mainMemory.setByte(addr + 1, UInt8(value & UInt16(0x00ff)))
        mainMemory.setByte(addr, UInt8(value >> 8))
        if (isUndoLogged) {
            if (isCartridgeWrite) {
                logCartridgeWrite(addr, word: undoWord, page: undoPage)
            } else {
                UndoLog.shared.add(.memory, addr, UInt64(undoWord))
            }
        }
        
        if (addr >= UInt16(0x6000) && addr < UInt16(0x8000)), let m = module {
            // A cartridge that did slow work for this write (the FinalGROM99 loading an image)
            // holds the CPU for that long, so the CPU's schedule doesn't race to catch up
            let waitCycles = m.takeWaitCycles()
            if (waitCycles > 0), let instr = instruction {
                instr.cycles += waitCycles
            }
        }
    }
    
    
    
    /// On the SGCPU's 16-bit bus, without wait states
    @inline(__always)
    private func isOnWideBus(_ address: UInt16) -> Bool {
        sgcpu.isEnabled && sgcpu.isWide(address, isDSROn: activeDSRMemory === sgcpu, isMapperOn: sams.isMapperAccessEnabled)
    }

    /// The SGCPU's DSR hides its mapper registers
    private func isSAMSMapperAddress(_ address: UInt16) -> Bool {
        return sams.isEnabled && sams.isMapperAccessEnabled && !(sgcpu.isEnabled && activeDSRMemory === sgcpu) && address >= UInt16(0x4000) && address < UInt16(0x6000)
    }
    
    public func getDSRfor(cruAddress: UInt16) -> DSRMemoryPool? {
        if let dsr = dsrMemory[cruAddress] {
            if (dsr.isEnabled) {
                return dsr
            }
        }
        return nil
    }
    
    public func setDSREnabled(cruAddress: UInt16, isEnabled: Bool) {
        if let dsr = dsrMemory[cruAddress] {
            dsr.isEnabled = isEnabled
        }
    }
    
    public func updateActiveDSR(cruAddress: UInt16, cruBit: Bool) {
        if (isDebug) {
            MemoryBus.logger.info("MemoryBus.updateActiveDSR(\(cruAddress.hex()), \(cruBit))")
        }
        
        if let activeDSR = self.activeDSRMemory {
            if (activeDSR.cruAddress == cruAddress || dsrMemory[cruAddress] === activeDSR) {
                if (cruBit) {
                    // This DSR is already active, so skip
                    return
                } else {
                    activeDSRMemory = nil
                }
            }
            else {
                if (cruBit) {
                    if (isDebug) {
                        MemoryBus.logger.warning("MemoryBus: Trying to activate DSR at \(cruAddress.hex()) when DSR at \(activeDSR.cruAddress.hex()) is already active")
                    }
                } else {
                    // Turning off a DSR that isn't active, so skip
                    return
                }
            }
        }
        
        if (cruBit) {
            if let newDSR = getDSRfor(cruAddress: cruAddress) {
                if (newDSR.isSelectable) { activeDSRMemory = newDSR }
            } else if (isDebug) {
                MemoryBus.logger.info("MemoryBus: No DSR to load for address \(cruAddress.hex())")
            }
        }
    }
    
    /// A card or cartridge that answers CRU bits, for the CRU Explorer. `cruBase` is a bit number (R12 / 2).
    struct CRUDevice: Equatable {
        var name: String
        var cruBase: UInt16
        var bitCount: UInt16
        var isROMMapped: Bool?
        /// What each bit does, "" where unknown, for tooltips
        var bitNames: [String] = []
        static let tms9995Name = "TMS9995 flags"
    }

    /// The installed CRU devices, in address order. Call under the CPU lock or while paused.
    var installedCRUDevices: [CRUDevice] {
        var devices = dsrMemory.filter { $0.value.isEnabled }.map { base, card in
            CRUDevice(name: Self.cruDeviceName(card) + (base == card.cruAddress ? "" : " (Phoenix)"), cruBase: base, bitCount: 0x80,
                      isROMMapped: card === activeDSRMemory, bitNames: Self.names(0x80, card.cruBitName))
        }
        if let board {
            devices.append(CRUDevice(name: CRUDevice.tms9995Name, cruBase: TMS9995.flagCRUBase, bitCount: 0x10, bitNames: board.flagNames))
        }
        if (sams.isEnabled) {
            devices.append(CRUDevice(name: "SuperAMS \(sams.sizeInMB) MB", cruBase: SAMSMemory.cruAddress, bitCount: 0x80,
                                     bitNames: Self.names(0x80, SAMSMemory.cruBitName)))
        }
        if Console.current.routesCRUToCartridge, let board = module?.board,
           (board is SuperSpaceBoard) || (board is PagedCRUBoard) {
            devices.append(CRUDevice(name: "Cartridge", cruBase: CartridgeBoard.cruBase, bitCount: 0x10,
                                     bitNames: Self.names(0x10, board.cruBitName)))
        }
        if (TMS9900CPU.shared.singleStepBoard) {
            devices.append(CRUDevice(name: "Single-step board", cruBase: TMS9900CPU.singleStepCRUBit, bitCount: 0x10,
                                     bitNames: ["Step one instruction (DEBUG's S command), then LOAD"]))
        }
        return devices.sorted { $0.cruBase < $1.cruBase }
    }

    private static func names(_ count: Int, _ name: (Int) -> String?) -> [String] {
        (0..<count).map { name($0) ?? "" }
    }

    static func cruDeviceName(_ dsr: DSRMemoryPool) -> String {
        switch dsr {
        case is TIPIDSR: return "TIPI"
        case is MyarcHFDC: return "Myarc HFDC"
        case is TIDiskController: return "TI Disk Controller"
        case let card as CorCompDiskController: return card.name
        case let card as MyarcDiskController: return card.name
        case is BwGDiskController: return "BwG Disk Controller"
        case is EVPCCard: return "EVPC"
        case is SGCPUBoard: return "SGCPU"
        case let card as MyarcMemory: return "Myarc \(card.sizeInKB)K memory"
        case let card as CorCompMemory: return "CorComp \(card.sizeInKB)K memory"
        case is FoundationMemory: return "Foundation 128K memory"
        case is HorizonRAMDisk: return "Horizon RAMdisk"
        case is NouspikelIDE: return "IDE card"
        case let card as PGRAMCard: return card.isPlus ? "PGRAM+" : "PGRAM"
        case is HSGPLCard: return "HSGPL"
        case is WHTSCSI: return "SCSI card"
        case let card as CF7Card: return card.adapter.name
        case let card as RS232Card where card.isNanoPEB: return "nanoPEB RS232"
        case is PCodeCard: return "P-Code card"
        case let card as RS232Card: return card.title
        case is ThermalPrinter: return "Thermal Printer"
        case is HexbusInterface: return "Hexbus Interface"
        case is HostDevicesCard: return "CLIP and CLOCK"
        default: return String(describing: type(of: dsr))
        }
    }

    /// The GROM address of the next data read: the GPL PC, when the interpreter is about to fetch an opcode
    var gromReadAddress: UInt16 { geneve?.gromReadAddress ?? gromCurrentByteAddress }

    /// The GROM address counter, for the CPU Explorer: one ahead of `gromReadAddress`
    var gromCounter: UInt16 {
        get { geneve?.gromAddress ?? gromAddress }
        set { if let geneve { geneve.gromAddress = newValue } else { gromAddress = newValue } }
    }

    /// The GPL interpreter is at >0024 in memory: always on a TI, in GPL mode on a Geneve. The TI-99/8's is another one.
    var runsGPL: Bool { geneve?.runsTISoftware ?? (ti998 == nil) }

    /// A data access to the Geneve's simulated GROMs
    func watchGeneveGROM(_ address: UInt16, _ value: UInt8, isWrite: Bool) {
        if (Breakpoints.shared.isArmed) {
            if (isWrite) { Breakpoints.shared.gromWrite(address, value) } else { Breakpoints.shared.gromRead(address, value) }
        }
        if (HeatMap.shared.isRecording) {
            recordGROMHeat(address, base: 0, isWrite ? .write : .read)
        }
    }

    /// The VRAM address the VDP data port is at, for the heat map and VRAM breakpoints; nil with no memory there.
    private func watchedVRAMAddress(_ portAddress: UInt16, readAhead: Bool) -> Int? {
        guard !vdp.isV9938Port(portAddress) else { return nil }
        let address = vdp.dataPortAddress(readAhead: readAhead)
        return address < V9938Registers.vramSize ? address : nil
    }

    /// Breakpoints on a V9938's palette port (>8C04) or indirect register port (>8C06, the register R#17 names).
    private func watchV9938Port(_ portAddress: UInt16, _ value: UInt8) {
        guard let registers = vdp.v9938State?.registers else { return }
        if ((portAddress & 0x0002) != 0) {
            watchV9938Register(registers[17] & 0x3f, value, registers)
        } else if let first = vdp.v9938PaletteLatch {
            // 0RRR0BBB, then 00000GGG
            let rgb = UInt16(first & 0x70) << 4 | UInt16(value & 0x07) << 4 | UInt16(first & 0x07)
            Breakpoints.shared.v9938PaletteWrite(registers[16] & 0x0f, rgb)
        }
    }

    private func watchV9938Register(_ register: UInt8, _ value: UInt8, _ registers: V9938Registers) {
        Breakpoints.shared.vdpRegisterWrite(Int(register), value, isUnlocked: true, numberWritten: Int(register))
        if (register == 46) {
            Breakpoints.shared.v9938Command(value, registers)
        }
    }

    func readDeviceCRUBit(cruAddress: UInt16) -> Bool? {
        // The TI-99/4QI doesn't pass CRU accesses to the cartridge slot
        if (Console.current.routesCRUToCartridge), let result = module?.readCRUBit(cruAddress) {
            return result
        }
        // Each card spans 128 CRU bits (R12 >1000, >1100, ...) and answers whether or not
        // its ROM is selected
        if let dsrMemory = getDSRfor(cruAddress: cruAddress & 0x0f80) {
            return dsrMemory.readCRUBit(cruAddress & 0x007f)
        }
        return nil
    }
    
    func writeDeviceCRUBit(cruAddress: UInt16, cruBit: Bool) {
        let undoLog = UndoLog.shared
        // The console's own bits aren't a cartridge's or a card's
        if (undoLog.isOn && cruAddress >= ConsoleCRUBit.count.rawValue) {
            if (Console.current.routesCRUToCartridge), module?.board != nil {
                logCartridgePage(module?.undoPage)
            }
            if (sams.isEnabled && (cruAddress & SAMSMemory.cruAddressMask) == SAMSMemory.cruAddress) {
                if (undoLog.needs(.samsFlags)) {
                    undoLog.add(.samsFlags, 0, (sams.isMapperAccessEnabled ? 1 : 0) | (sams.isMappingEnabled ? 2 : 0))
                }
            } else if (getDSRfor(cruAddress: cruAddress & 0x0f80) != nil) {
                undoLog.touched(.card)
            }
        }
        if (Console.current.routesCRUToCartridge) {
            module?.writeCRUBit(cruAddress, cruBit)
        }
        hsgpl.writeSuperCartBit(cruAddress, cruBit)
        if (sams.isEnabled && (cruAddress & SAMSMemory.cruAddressMask) == SAMSMemory.cruAddress) {
            if (isDebug) {
                MemoryBus.logger.info("MemoryBus: SAMS CRU bit \((cruAddress & 0x007f).hex()) = \(cruBit)")
            }
            sams.writeCRUBit(cruAddress & UInt16(0x007f), cruBit)
        }
        if let dsrMemory = getDSRfor(cruAddress: cruAddress & 0x0f80) {
            if (dsrMemory === horizon) { horizon.selectHalf(cruAddress: cruAddress) }
            dsrMemory.writeCRUBit(cruAddress & 0x007f, cruBit)
        }
    }
    
    
    /// A read of a memory-mapped device at the TI-99/4A's address (the Geneve's board calls it too).
    func mappedRead(_ address: UInt16, instruction: TMS9900Instruction? = nil) -> UInt8 {
        switch (address & UInt16(0xfc00)) {
        case 0x8400: // Sound Write
            // Nothing answers, but a PGRAM's clock
            if let register = pgram.clockRegister(address) { return pgram.readClock(register) }
            return UInt8(0x00)
        case 0x8800: // VDP Read
            if (UndoLog.shared.isOn && instruction != nil) { logVDPRead(address) }
            vdpLatchedByte = nil
            if ((address & 0x0002) == 0), HeatMap.shared.isRecording, let vramAddress = watchedVRAMAddress(address, readAhead: true) {
                recordVRAMHeat(vramAddress, .read)  // the byte prefetched behind the address register
            }
            if ((address & 0x0002) == 0), Breakpoints.shared.isArmed, let vramAddress = watchedVRAMAddress(address, readAhead: true) {
                // The data port returns the byte prefetched behind the address register
                let value = vdp.mappedRead(address, instruction: instruction)
                Breakpoints.shared.vramRead(vramAddress, value)
                return value
            }
            return vdp.mappedRead(address, instruction: instruction)
        case 0x8c00: // VDP Write
            // Ignore
            return UInt8(0x00)
        case 0x9000: // Speech Read
            if (speech.isPresent) {
                if let instr = instruction {
                    instr.cycles += 48
                }
                if (UndoLog.shared.isOn) { UndoLog.shared.touched(.speech) }
                return speech.readByte()
            }
            if (isDebug) {
                MemoryBus.logger.warning("MemoryBus: Speech read with no speech synthesizer attached: address=\(address.hex()) \(instructionToString(instruction))")
            }
            return UInt8(0x00)
        case 0x9400: // Speech Write
            // Ignore
            return UInt8(0x00)
        case 0x9800: // GROM Read
            return readGROM(address, instruction: instruction)
        case 0x9c00: // GROM Write
            // Ignore
            return UInt8(0x00)
        default:
            fatalError("Not reached")
        }
    }
    
    /// How long the console's GROMs hold a TMS9900 with READY: until the `clocks`th tick of their own clock
    /// (3.579545 MHz / 8) after they're selected, as in MAME's tmc0430.cpp. The bus's four wait states, already
    /// counted, overlap the last two cycles.
    /// shortcut: the access is placed as if the other operand were a register, so an instruction using two GROM
    /// ports (CB @>9800,@>9800) is a few cycles off; pass the operand's position if one ever matters.
    private func gromWaitCycles(_ instruction: TMS9900Instruction, isRead: Bool, clocks: Int = 4) -> Int {
        // The two clocks line up again every 24,000,000 CPU cycles
        let now = Int(CassettePort.shared.cycles % 24_000_000)
        let selected = now + instruction.cycles - 4 - (isRead ? 10 : 2)
        let tick = selected * 3_579_545 / 24_000_000 + clocks
        return (tick * 24_000_000 + 3_579_544) / 3_579_545 - selected - 2
    }

    private func readGROM(_ address: UInt16, instruction: TMS9900Instruction? = nil) -> UInt8 {
        if (UndoLog.shared.isOn) { logGROMState() }
        gromAddressChanging = false // Reading resets address setting
        module?.setGromBase(Int((address >> 2) & 0x000f))
        if Grommy2.shared.isEnabled {
            Grommy2.shared.gromBase = Int((address >> 2) & 0x000f)
        }
        
        if ((address & UInt16(0x0002)) != 0) {
            // Read GROM address
            let result: UInt8 = UInt8(gromAddress >> 8)
            // Destroys the current GROM address in the process
            gromAddress = UInt16(gromAddress << 8) | UInt16(gromAddress & UInt16(0x00ff))
            if let instr = instruction {
                instr.cycles += gromWaitCycles(instr, isRead: true)
            }
            return gromCardRead(address) ?? result
        }
        else {
            // Read GROM data
            var result: UInt8 = gromCurrentByte
            // The GRAM Kracker has no prefetch (MAME): it drives its byte at read time, so a switch
            // flipped after the address was set (the loader's Save Console) shows at once
            let gk = GRAMKracker.shared
            if gk.isEnabled, module?.decodesGrom(gromCurrentByteAddress) != true {
                if let live = gk.readGrom(gromCurrentByteAddress) {
                    result = live
                } else if gromCurrentByteAddress < 0x6000 {
                    result = gromMemory.getByte(gromCurrentByteAddress)  // switched back to the console's GROM
                }
            }
            if let value = gromCardRead(address) {
                result = value
            }
            if Grommy2.shared.isEnabled {
                Grommy2.shared.noteDataRead()  // breaks off a command being written
            }
            if (Breakpoints.shared.isArmed) {
                Breakpoints.shared.gromRead(gromCurrentByteAddress, result)
            }
            if (HeatMap.shared.isRecording) {
                recordGROMHeat(gromCurrentByteAddress, base: Int((address >> 2) & 0x000f), .read)
            }
            // Pre-fetch next byte - GROM address is always one byte ahead of what's been read
            gromCurrentByte = gromMemory.getByte(gromAddress)
            gromCurrentByteAddress = gromAddress
            advanceGromAddress()
            if let instr = instruction {
                instr.cycles += gromWaitCycles(instr, isRead: true)
            }
            return result
        }
    }
    
    
    func mappedWrite(_ address: UInt16, _ value: UInt8, instruction: TMS9900Instruction? = nil) {
        switch (address & UInt16(0xfc00)) {
        case 0x8400: // Sound Write
            if let instr = instruction {
                instr.cycles += 28
            }
            if (UndoLog.shared.isOn) { UndoLog.shared.touched(.sound) }
            if let register = pgram.clockRegister(address) { pgram.writeClock(register, value) }
            let (register, newValue) = sound.writeByte(value)
            if Breakpoints.shared.isArmed {
                Breakpoints.shared.soundRegisterWrite(register, newValue)
            }
            if SoundLog.shared.isRecording {
                SoundLog.shared.record(pc: instruction?.address ?? boardPC, byte: value, register: register, value: newValue)
            }
            if forti.isEnabled {
                forti.write(address, value, pc: instruction?.address ?? boardPC)
            }
            break
        case 0x8800: // VDP Read
            // Ignore
            break
        case 0x8c00: // VDP Write
            if (UndoLog.shared.isOn) { logVDPWrite(address, value) }
            if (vdp.isV9938Port(address)) {
                // The palette or an indirect register: the address latch isn't involved
                if (Breakpoints.shared.isArmed) {
                    watchV9938Port(address, value)
                }
            } else if ((address & 0x0002) == 0) {
                vdpLatchedByte = nil
                if (Breakpoints.shared.isArmed || HeatMap.shared.isRecording), let vramAddress = watchedVRAMAddress(address, readAhead: false) {
                    if (Breakpoints.shared.isArmed) {
                        Breakpoints.shared.vramWrite(vramAddress, value)
                    }
                    if (HeatMap.shared.isRecording) {
                        recordVRAMHeat(vramAddress, .write)
                    }
                }
            } else if let first = vdpLatchedByte {
                vdpLatchedByte = nil
                if (Breakpoints.shared.isArmed && (value & 0x80) != 0) {
                    if let registers = vdp.v9938State?.registers {
                        // A V9938 ignores a second byte of 11xxxxxx
                        if ((value & 0x40) == 0) {
                            watchV9938Register(value & 0x3f, first, registers)
                        }
                    } else {
                        Breakpoints.shared.vdpRegisterWrite(Int(value & (vdp.isUnlocked ? 0x3f : 0x07)), first, isUnlocked: vdp.isUnlocked,
                                                            numberWritten: Int(value & 0x3f))
                    }
                }
            } else {
                vdpLatchedByte = value
            }
            vdp.mappedWrite(address, value, instruction: instruction)
        case 0x9000: // Speech Read
            // Ignore
            break
        case 0x9400: // Speech Write
            if (speech.isPresent) {
                if let instr = instruction {
                    instr.cycles += 64
                }
                if (UndoLog.shared.isOn) { UndoLog.shared.touched(.speech) }
                // Writes are held off while the Speak External FIFO is full
                let (waitCycles, result) = speech.writeByte(value)
                if let instr = instruction {
                    instr.cycles += waitCycles
                }
                if let result {
                    if Breakpoints.shared.isArmed, case .command(let code, let commandValue, _) = result {
                        Breakpoints.shared.speechCommand(code, commandValue)
                    }
                    if SpeechLog.shared.isRecording {
                        SpeechLog.shared.recordWrite(pc: instruction?.address, byte: value, result: result)
                    }
                }
            } else if (isDebug) {
                MemoryBus.logger.warning("MemoryBus: Speech write with no speech synthesizer attached: address=\(address.hex()) value=\(value.hex()) \(instructionToString(instruction))")
            }
        case 0x9800: // GROM Read
            // Ignore
            break
        case 0x9c00: // GROM write
            writeGROM(address, value, instruction: instruction)
        default:
            fatalError("Not reached")
        }
    }
    
    // MARK: Step Back

    private func logVDPAddress() {
        guard UndoLog.shared.needs(.vdpAddress) else { return }
        UndoLog.shared.add(.vdpAddress, 0, UInt64(vdp.address) | UInt64(vdpLatchedByte ?? 0) << 16 | (vdpLatchedByte == nil ? 0 : 1 << 24))
    }

    private func logVDPRead(_ address: UInt16) {
        logVDPAddress()
        // Reading the status clears its flags; an F18A's other status registers clear none
        if ((address & 0x0002) != 0), !(vdp.isUnlocked && (vdp.f18aState?.registers[15] ?? 0) & 0x0f != 0) {
            UndoLog.shared.add(.vdpStatus, 0, UInt64(vdp.statusRegister))
        }
    }

    private func logVDPWrite(_ address: UInt16, _ value: UInt8) {
        logVDPAddress()
        if (vdp.isV9938Port(address) || vdp.dataPortAddress(readAhead: false) > 0x3fff) {
            UndoLog.shared.touched(.f18a)
        } else if ((address & 0x0002) == 0) {
            let vramAddress = vdp.address & 0x3fff
            UndoLog.shared.add(.vram, vramAddress, UInt64(vdp.liveVRAMByte(Int(vramAddress))))
        } else if (vdpLatchedByte != nil && (value & 0x80) != 0) {
            // VR57 unlocks an F18A, and from VR8 on they start the GPU, move the palette port and the like
            let number = Int(value & 0x3f)
            if (number == 57 || (vdp.isUnlocked || VDP.currentType == .v9938) && number > 7) {
                UndoLog.shared.touched(.f18a)
            } else {
                UndoLog.shared.add(.vdpRegister, UInt16(number & 7), UInt64(vdp.registers[number & 7]))
            }
        }
    }

    private func logGROMState() {
        guard UndoLog.shared.needs(.grom) else { return }
        UndoLog.shared.add(.grom, gromAddress, UInt64(gromCurrentByteAddress) | UInt64(gromCurrentByte) << 16 | (gromAddressChanging ? 1 << 24 : 0))
        UndoLog.shared.add(.gromStep, 0, gromLastStep.map { UInt64($0.previous) | UInt64($0.next) << 16 | 1 << 32 } ?? 0)
    }

    private func wordForUndo(_ address: UInt16) -> UInt16 {
        UInt16(mainMemory.getByte(address)) << 8 | UInt16(mainMemory.getByte(address + 1))
    }

    private func logCartridgePage(_ page: UInt64?) {
        if let page = page {
            UndoLog.shared.add(.cartridgePage, 0, page)
        } else {
            UndoLog.shared.touched(.cartridge)
        }
    }

    /// After the write: one that left the banks alone and changed the word went to the cartridge's RAM
    private func logCartridgeWrite(_ address: UInt16, word: UInt16, page: UInt64?) {
        if (GRAMKracker.shared.isEnabled || mainMemory.cardRAM != nil || module != nil && page == nil) {
            UndoLog.shared.touched(.cartridge)
        } else if (page != module?.undoPage) {
            logCartridgePage(page)
        } else if (wordForUndo(address) != word) {
            UndoLog.shared.add(.cartridgeRAM, address, UInt64(word))
        }
    }

    /// Puts back what one change replaced. The VDP's address is `undoVDPAddress`'s. Paused only.
    func undo(_ change: UndoLog.Change) {
        let value = change.value
        switch change.kind {
        case .memory, .cartridgeRAM:
            mainMemory.setByte(change.address + 1, UInt8(value & 0xff))
            mainMemory.setByte(change.address, UInt8(value >> 8))
        case .cartridgePage:
            module?.undoPage = value
        case .vram:
            vdp.pokeVRAM(Int(change.address), UInt8(value))
        case .vdpRegister:
            vdp.setRegister(Int(change.address), UInt8(value))
        case .vdpStatus:
            vdp.setStatusRegister(0, UInt8(value))
        case .vdpAddress:
            break
        case .grom:
            gromAddress = change.address
            gromCurrentByteAddress = UInt16(truncatingIfNeeded: value)
            gromCurrentByte = UInt8(truncatingIfNeeded: value >> 16)
            gromAddressChanging = (value >> 24) != 0
        case .gromStep:
            gromLastStep = value == 0 ? nil : (UInt16(truncatingIfNeeded: value), UInt16(truncatingIfNeeded: value >> 16))
        case .cruBit, .cruOutputs, .cruState:
            TMS9900CPU.shared.cru.undo(change)
        case .samsRegister:
            sams.writeMapperWord(change.address, UInt16(value))
        case .samsFlags:
            sams.writeCRUBit(0, (value & 1) != 0)
            sams.writeCRUBit(1, (value & 2) != 0)
        case .gpl, .pcode:
            TMS9900CPU.shared.undoExplorers(change)
        }
    }

    /// Through the ports, so that the VDP's read-ahead byte is right for a read address. (After a write address,
    /// the chip would have an older byte there, as with saved states.)
    func undoVDPAddress(_ value: UInt64) {
        let address = (UInt16(truncatingIfNeeded: value) &- 1) & 0x3fff
        _ = vdp.mappedRead(0x8800, instruction: nil)    // drops half an address
        vdp.mappedWrite(0x8c02, UInt8(address & 0xff), instruction: nil)
        vdp.mappedWrite(0x8c02, UInt8(address >> 8), instruction: nil)
        vdpLatchedByte = nil
        if ((value >> 24) != 0) {
            let first = UInt8(truncatingIfNeeded: value >> 16)
            vdp.mappedWrite(0x8c02, first, instruction: nil)
            vdpLatchedByte = first
        }
    }

    /// The GROM address `delta` bytes on, wrapping within its 8K GROM, unless the cartridge rolls over (UberGROM).
    private func gromStep(_ address: UInt16, by delta: Int16) -> UInt16 {
        let next = UInt16(bitPattern: Int16(bitPattern: address) &+ delta)
        if (address >= 0x6000), (next >= 0x6000), let m = module, m.gromRollover {
            return next
        }
        return (address & UInt16(0xe000)) | (next & UInt16(0x1fff))
    }

    private func advanceGromAddress() {
        let previous = gromAddress
        gromAddress = gromStep(gromAddress, by: 1)
        gromLastStep = (previous, gromAddress)
    }

    /// The PGRAM's or HSGPL's answer, which wins over the console's GROMs and the cartridge
    private func gromCardRead(_ address: UInt16) -> UInt8? {
        var result: UInt8?
        for card in gromCards {
            if let value = card.gromPortRead(address) { result = value }
        }
        return result
    }

    private func writeGROM(_ address: UInt16, _ value: UInt8, instruction: TMS9900Instruction? = nil) {
        for card in gromCards { card.gromPortWrite(address, value) }
        if (UndoLog.shared.isOn) {
            logGROMState()
            // GRAM, or a board that takes commands there
            if ((address & 0x0002) == 0) { UndoLog.shared.touched(.grom) }
        }
        module?.setGromBase(Int((address >> 2) & 0x000f))
        if Grommy2.shared.isEnabled {
            Grommy2.shared.gromBase = Int((address >> 2) & 0x000f)
        }
        if ((address & UInt16(0x0002)) != 0) {
            // Write GROM address - first byte is MSB, second byte is LSB
            gromAddress = UInt16(gromAddress << 8) | UInt16(value)
            if (gromAddressChanging) {
                // LSB being written - have full address now, so pre-fetch next byte - GROM address is always one byte ahead of what's been read
                gromCurrentByte = gromMemory.getByte(gromAddress)
                gromCurrentByteAddress = gromAddress
                advanceGromAddress()
                if let instr = instruction {
                    instr.cycles += gromWaitCycles(instr, isRead: false, clocks: 3)
                }
            }
            else if let instr = instruction {
                instr.cycles += gromWaitCycles(instr, isRead: false)
            }
            gromAddressChanging = !gromAddressChanging
        }
        else {
            // Write GROM data
            gromAddressChanging = false
            if let instr = instruction {
                instr.cycles += gromWaitCycles(instr, isRead: false)
            }
            // The address register runs one byte ahead (prefetch), so the write goes to the byte
            // behind it: right after the address is set, that's the address itself (GRAM, MAME gromemu)
            let writeAddress: UInt16
            if let step = gromLastStep, (step.next == gromAddress) {
                writeAddress = step.previous
            } else {
                writeAddress = gromStep(gromAddress, by: -1)
            }
            if (isDebug) {
                MemoryBus.logger.info("MemoryBus: GROM Write Data: address=\(address.hex()) gromAddress=\(writeAddress.hex()) value=\(value.hex()) \(instructionToString(instruction))")
            }
            if (Breakpoints.shared.isArmed) {
                Breakpoints.shared.gromWrite(writeAddress, value)
            }
            if (HeatMap.shared.isRecording) {
                recordGROMHeat(writeAddress, base: Int((address >> 2) & 0x000f), .write)
            }
            if GRAMKracker.shared.isEnabled {
                GRAMKracker.shared.writeGrom(writeAddress, value)
            }
            if (writeAddress >= 0x6000), let m = module {
                m.writeGromByte(writeAddress, value)
            } else if (writeAddress < 0x6000), Grommy2.shared.isEnabled {
                Grommy2.shared.write(writeAddress, value, pc: instruction?.address)
            } else if (writeAddress < 0x6000), let board = module?.board as? StrangeCartBoard {
                board.writeSystemGromByte(writeAddress, value)
            }
            advanceGromAddress()
        }
    }
    
    
    private func instructionToString(_ instruction: TMS9900Instruction?) -> String {
        if let instr = instruction {
            return instr.debugDescription
        } else {
            return ""
        }
    }
}


// MARK: Memory Explorer edits

/// Edits from the Memory and GROM Explorers, made while the CPU is paused. They go straight
/// into the memory that holds the byte, without the bus's side effects (I/O ports, bank
/// switches, wait states).
extension MemoryBus {
    /// Whether the CPU Memory Explorer can edit this byte: the console ROM (patched in memory
    /// until the BIOS is next loaded), the scratchpad at >8300, and the 32K expansion or SuperAMS
    /// RAM. DSR space, cartridge space, the scratchpad mirrors and the I/O ports aren't editable.
    func canEditCPUByte(_ address: UInt16) -> Bool {
        if let board { return board.canEdit(address) }
        switch address {
        case 0x0000..<0x2000, 0x8300..<0x8400:
            return true
        case 0x8000..<0x8300:
            return sgcpu.isEnabled
        case 0x2000..<0x4000, 0xa000...0xffff:
            return has32kExpansion || sams.isEnabled || mainMemory.cardRAM != nil
        case 0x4000..<0x6000:
            // The Horizon's ROS and page are RAM (other cards' RAM sits beside registers)
            // The IDE card's SRAM (not its registers, which reach the drive and clock)
            if let ide = activeDSRMemory as? NouspikelIDE { return ide.heatOffset(address - DSRMemoryPool.dsrMemoryOffset) != nil }
            guard let horizon = activeDSRMemory as? HorizonRAMDisk else { return false }
            return horizon.isWritable(address - DSRMemoryPool.dsrMemoryOffset)
        default:
            return false
        }
    }

    func editCPUByte(_ address: UInt16, _ value: UInt8) {
        guard canEditCPUByte(address) else { return }
        if let board {
            board.edit(address, value)
            Breakpoints.shared.markCPUByteEdited(address)
            return
        }
        if (address >= 0x4000 && address < 0x6000), let dsr = activeDSRMemory {
            dsr.setByte(address - DSRMemoryPool.dsrMemoryOffset, value)
            Breakpoints.shared.markCPUByteEdited(address)
            return
        }
        // MainMemoryPool sends SuperAMS addresses to the card's mapped page
        mainMemory.setByte(address, value)
        Breakpoints.shared.markCPUByteEdited(address)
    }

    /// Whether the GROM Explorer can edit this byte: the console GROMs (>0000->5FFF), patched in
    /// memory until the BIOS is next loaded. Cartridge GROMs aren't editable.
    func canEditGROMByte(_ address: UInt16) -> Bool {
        return address < 0x6000 || geneve != nil || isGRAMKrackerGRAM(address)
    }

    /// A GRAM Kracker GRAM byte the console reads (the cartridge in its slot has no GROM there)
    private func isGRAMKrackerGRAM(_ address: UInt16) -> Bool {
        GRAMKracker.shared.isEnabled && module?.decodesGrom(address) != true && GRAMKracker.shared.isGRAM(address)
    }

    func editGROMByte(_ address: UInt16, _ value: UInt8) {
        guard canEditGROMByte(address) else { return }
        if let geneve {
            geneve.setPhysicalByte(GeneveBoard.physicalGROMOffset(address), value)
        } else if isGRAMKrackerGRAM(address) {
            GRAMKracker.shared.patch(Int(address), value)
        } else if Grommy2.shared.isEnabled {
            Grommy2.shared.patch(address, value)
        } else {
            gromMemory.patchConsoleGROM(address, value)
        }
    }

    /// A GPL Explorer edit of the GPL PC: sets the GROM address as the CPU does (address then
    /// prefetch), so the next data read returns the byte at `address`.
    func setGromReadAddress(_ address: UInt16) {
        if let geneve {
            geneve.setGROMReadAddress(address)
            return
        }
        gromAddressChanging = false
        gromCurrentByte = gromMemory.getByte(address)
        gromCurrentByteAddress = address
        gromAddress = address
        advanceGromAddress()
    }
}


// MARK: - Saved state

extension MemoryBus {
    struct SavedState: Codable {
        /// >2000->3FFF, >8000->83FF and >A000->FFFF of the 64K pool (the expansion RAM when the
        /// SuperAMS isn't supplying it, and the scratchpad)
        var lowRAM: Data
        var scratchpad: Data
        var highRAM: Data
        var gromAddress: UInt16
        var gromAddressChanging: Bool
        var gromLastStepPrevious: UInt16?
        var gromLastStepNext: UInt16?
        var gromCurrentByte: UInt8
        var gromCurrentByteAddress: UInt16
        var vdpLatchedByte: UInt8?
        /// The CRU address of the card whose DSR is paged in, if any
        var activeDSR: UInt16?
        /// The Grommy2's mode, banks and GRAM (its flash stays in its file); nil when it was off
        var grommy2: Grommy2.SavedState? = nil
        /// The GRAM Kracker's page and 80K RAM; nil when it was off
        var gramKracker: GRAMKracker.SavedState? = nil
        /// The Myarc memory card's bank and RAM, the Horizon's latches and RAM; nil when not fitted
        var myarcMemory: MyarcMemory.SavedState? = nil
        var corcompMemory: CorCompMemory.SavedState? = nil
        var foundationMemory: FoundationMemory.SavedState? = nil
        var horizon: HorizonRAMDisk.SavedState? = nil
        /// The PGRAM's RAM, latches and clock, the HSGPL's RAM and latches (its flash stays in its files); nil when not fitted
        var pgram: PGRAMCard.SavedState? = nil
        var hsgpl: HSGPLCard.SavedState? = nil
        /// The EVPC's NOVRAM, latches and palette; nil when the console has none
        var evpc: EVPCCard.SavedState? = nil
        var sgcpu: SGCPUBoard.SavedState? = nil
        /// The P-Code card's ROM bank and GROM address; nil when it was off
        var pcodeCard: PCodeCard.SavedState? = nil
        /// The RS232/PIO cards' chips and latches; nil for a card that was off (host connections aren't saved)
        var rs232Cards: [RS232Card.SavedState?]? = nil
        /// The Thermal Printer's latches and paper stepper; nil when it was off (the paper isn't saved)
        var thermalPrinter: ThermalPrinter.SavedState? = nil
        /// CLIP's and CLOCK's open files; nil when they were off
        var hostDevices: HostDevicesCard.SavedState? = nil
        /// The IDE card's latches, SRAM, clocks and drive registers; nil when it was off (the drives' images aren't saved)
        var ide: NouspikelIDE.SavedState? = nil
        /// The SCSI card's latches, SRAM, controller and transfer; nil when it was off (the devices' images aren't saved)
        var scsi: WHTSCSI.SavedState? = nil
        /// The CF7+ or nanoPEB's CF registers; nil when it was off (the card's image isn't saved)
        var cf7: CF7Card.SavedState? = nil
    }

    private static func range(_ pool: MemoryPool, _ range: Range<Int>) -> Data {
        return Data(UnsafeBufferPointer(rebasing: pool.bytes[range]))
    }

    private static func load(_ data: Data, into pool: MemoryPool, at start: Int) {
        let count = min(data.count, pool.capacity - start)
        data.copyBytes(to: UnsafeMutableBufferPointer(rebasing: pool.bytes[start..<(start + count)]), count: count)
    }

    var savedState: SavedState {
        SavedState(lowRAM: Self.range(mainMemory, 0x2000..<0x4000),
                   scratchpad: Self.range(mainMemory, 0x8000..<0x8400),
                   highRAM: Self.range(mainMemory, 0xa000..<0x10000),
                   gromAddress: gromAddress,
                   gromAddressChanging: gromAddressChanging,
                   gromLastStepPrevious: gromLastStep?.previous,
                   gromLastStepNext: gromLastStep?.next,
                   gromCurrentByte: gromCurrentByte,
                   gromCurrentByteAddress: gromCurrentByteAddress,
                   vdpLatchedByte: vdpLatchedByte,
                   activeDSR: activeDSRMemory?.cruAddress,
                   grommy2: Grommy2.shared.isEnabled ? Grommy2.shared.savedState : nil,
                   gramKracker: GRAMKracker.shared.isEnabled ? GRAMKracker.shared.savedState : nil,
                   myarcMemory: myarcMemory.isEnabled ? myarcMemory.savedState : nil,
                   corcompMemory: corcompMemory.isEnabled ? corcompMemory.savedState : nil,
                   foundationMemory: foundationMemory.isEnabled ? foundationMemory.savedState : nil,
                   horizon: horizon.isEnabled ? horizon.savedState : nil,
                   pgram: pgram.isEnabled ? pgram.savedState : nil,
                   hsgpl: hsgpl.isEnabled ? hsgpl.savedState : nil,
                   evpc: evpc.isEnabled ? evpc.savedState : nil,
                   sgcpu: sgcpu.isEnabled ? sgcpu.savedState : nil,
                   pcodeCard: pcodeCard.isEnabled ? pcodeCard.savedState : nil,
                   rs232Cards: rs232Cards.map { $0.isEnabled ? $0.savedState : nil },
                   thermalPrinter: thermalPrinter.isEnabled ? thermalPrinter.savedState : nil,
                   hostDevices: hostDevices.isEnabled ? hostDevices.savedState : nil,
                   ide: ide.isEnabled ? ide.savedState : nil,
                   scsi: scsi.isEnabled ? scsi.savedState : nil,
                   cf7: cf7.isEnabled ? cf7.savedState : nil)
    }

    func restore(_ state: SavedState) {
        Self.load(state.lowRAM, into: mainMemory, at: 0x2000)
        Self.load(state.scratchpad, into: mainMemory, at: 0x8000)
        Self.load(state.highRAM, into: mainMemory, at: 0xa000)
        gromAddress = state.gromAddress
        gromAddressChanging = state.gromAddressChanging
        if let previous = state.gromLastStepPrevious, let next = state.gromLastStepNext {
            gromLastStep = (previous, next)
        } else {
            gromLastStep = nil
        }
        gromCurrentByte = state.gromCurrentByte
        gromCurrentByteAddress = state.gromCurrentByteAddress
        vdpLatchedByte = state.vdpLatchedByte
        activeDSRMemory = state.activeDSR.flatMap { getDSRfor(cruAddress: $0) }.flatMap { $0.isSelectable ? $0 : nil }
        if let grommy2 = state.grommy2 {
            Grommy2.shared.restore(grommy2)
        }
        if let gramKracker = state.gramKracker {
            GRAMKracker.shared.restore(gramKracker)
        }
        if let saved = state.pgram, pgram.isEnabled { pgram.restore(saved) }
        if let saved = state.hsgpl, hsgpl.isEnabled { hsgpl.restore(saved) }
        if let saved = state.evpc, evpc.isEnabled { evpc.restore(saved) }
        if let saved = state.sgcpu, sgcpu.isEnabled { sgcpu.restore(saved) }
        if let myarc = state.myarcMemory, myarcMemory.isEnabled {
            myarcMemory.restore(myarc)
        }
        if let corcomp = state.corcompMemory, corcompMemory.isEnabled {
            corcompMemory.restore(corcomp)
        }
        if let foundation = state.foundationMemory, foundationMemory.isEnabled {
            foundationMemory.restore(foundation)
        }
        if let horizonState = state.horizon, horizon.isEnabled {
            horizon.restore(horizonState)
        }
        if let ideState = state.ide, ide.isEnabled {
            ide.restore(ideState)
        }
        if let scsiState = state.scsi, scsi.isEnabled {
            scsi.restore(scsiState)
        }
        if let cf7State = state.cf7, cf7.isEnabled {
            cf7.restore(cf7State)
        }
        if let pcode = state.pcodeCard, pcodeCard.isEnabled {
            pcodeCard.restore(pcode)
        }
        for (card, cardState) in zip(rs232Cards, state.rs232Cards ?? []) where card.isEnabled {
            if let cardState { card.restore(cardState) }
        }
        if let printer = state.thermalPrinter, thermalPrinter.isEnabled {
            thermalPrinter.restore(printer)
        }
        if let devices = state.hostDevices, hostDevices.isEnabled {
            hostDevices.restore(devices)
        }
    }

    /// Which cards hold INTA*, for the 9901's restore
    var peripheralInterruptSources: UInt8 {
        var sources: UInt8 = 0
        if (hfdc.isEnabled && hfdc.irq) { sources |= 1 << TMS9901CRU.PeripheralInterruptSource.hfdc.rawValue }
        if (rs232Cards[0].isInterruptAsserted) { sources |= 1 << TMS9901CRU.PeripheralInterruptSource.rs232Card1.rawValue }
        if (rs232Cards[1].isInterruptAsserted) { sources |= 1 << TMS9901CRU.PeripheralInterruptSource.rs232Card2.rawValue }
        if (thermalPrinter.isInterruptAsserted) { sources |= 1 << TMS9901CRU.PeripheralInterruptSource.thermalPrinter.rawValue }
        if (scsi.isEnabled && scsi.isInterruptAsserted) { sources |= 1 << TMS9901CRU.PeripheralInterruptSource.scsi.rawValue }
        if (ide.isEnabled && ide.isInterruptAsserted) { sources |= 1 << TMS9901CRU.PeripheralInterruptSource.ide.rawValue }
        return sources
    }
}
