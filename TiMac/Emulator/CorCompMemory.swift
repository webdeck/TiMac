//
//  CorCompMemory.swift
//  TiMac
//
//  The CorComp Memory Plus (RamPlus 256/512K, P-Box card). No schematic or emulator covers it: the
//  map below comes from its DSR (v2.42 and v3.1, 16K EPROM) and the board's chips. See
//  docs/memory-cards.md.
//

import Foundation

/// The CorComp card: its RAM is the 32K expansion and a RAM disk (DSKR), 32K pages at >2000 and
/// >A000->FFFF, like the Myarc card's banks. CRU bits, relative to the base (>1000, or >1400 with
/// the jumper, which makes it the second card, DSK6):
/// - 0: the DSR ROM at >4000 (the bus handles it).
/// - 1: the card's RAM on. Off, the card doesn't answer >2000/>A000 (the DSR turns it off on exit
///   only when power-up found another 32K card, the stand-alone unit's case; otherwise it leaves
///   page 0 selected, the console's 32K, and the RAM disk is pages 1-7 or 1-15).
/// - 3: the second row of chips (pages 8-15), which a 256K card doesn't have.
/// - 0-31, any write, bits 0, 1 and 3 included: latches its bit number / 4 as the page within the
///   row (the 74LS379 latches the CRU address, so the last write wins and nothing clears a page
///   bit). The DSR writes bits 2, 6 ... 30 last; v2.42's RAM test does SBO 0 at R12 + >38, >30 ... >00.
/// - 33: the ROM's second 8K bank (the RAMDISK MANAGER, which it copies into RAM).
final class CorCompMemory: DSRMemoryPool, ExpansionRAM, PagedCardRAM {
    static let sizesInKB = [256, 512]
    static let ramSize = 512 * 1024
    static let pageSize = 0x8000
    static let romSize = 0x4000
    static let defaultCRUBase: UInt16 = 0x1000
    static let cruChoices: [UInt16] = [0x1000, 0x1400]
    /// The DSR versions, newest first.
    static let versions: [(name: String, rom: BIOSStore.ROM)] = [("3.1", .corcompMemDSR31), ("2.42", .corcompMemDSR242)]

    private let ram: UnsafeMutableBufferPointer<UInt8>
    @ReadByWindows private var rom = [UInt8](repeating: 0xff, count: CorCompMemory.romSize)
    private(set) var ramOn = false
    private(set) var secondRow = false
    private(set) var pageLatch = 0
    private(set) var romBank = 0
    var sizeInKB = 512
    private(set) var hasROM = false
    /// The DSR version loaded ("3.1" or "2.42"), or nil
    private(set) var version: String? = nil
    /// Keep the RAM in `fileURL` (the card's power pack kept it with the console off).
    var keepsRAM = false
    private var fileLoaded = false
    private var saveScheduled = false

    /// The CPU's window: >2000 is the first 8K of the page, >A000->FFFF the other 24K (the DSR's
    /// sectors 0-31 and 32-127 of a page).
    private static let windowOffset: [Int] = [-1, 0x0000, -1, -1, -1, 0x2000, 0x4000, 0x6000]

    init() {
        ram = UnsafeMutableBufferPointer<UInt8>.allocate(capacity: Self.ramSize)
        ram.initialize(repeating: 0)
        super.init(cruAddress: Self.defaultCRUBase / 2)
        isEnabled = false
    }

    /// Loads the preferred DSR version, or the other one when it's missing.
    func loadDSR(preferred: String) {
        let ordered = Self.versions.filter { $0.name == preferred } + Self.versions.filter { $0.name != preferred }
        rom = [UInt8](repeating: 0xff, count: Self.romSize)
        hasROM = false
        version = nil
        for (name, romID) in ordered {
            guard let data = BIOSStore.shared.data(romID) else { continue }
            rom.withUnsafeMutableBytes { _ = data.prefix(Self.romSize).copyBytes(to: $0) }
            hasROM = true
            version = name
            break
        }
        showROMBank()
    }

    private func showROMBank() {
        let start = romBank * DSRMemoryPool.dsrMemorySize
        for i in 0..<DSRMemoryPool.dsrMemorySize { bytes[i] = rom[start + i] }
    }

    /// The page the CPU sees (0-15), or nil when the RAM is off or for the 256K card's missing row.
    var currentPage: Int? {
        guard ramOn else { return nil }
        if secondRow && sizeInKB == 256 { return nil }
        return (secondRow ? 8 : 0) | pageLatch
    }

    @inline(__always)
    private func ramOffset(_ address: UInt16) -> Int? {
        let window = Self.windowOffset[Int(address >> 13)]
        guard window >= 0, let page = currentPage else { return nil }
        return (page << 15) | window | Int(address & 0x1fff)
    }

    /// RAM off and the missing row read as an open bus.
    func expansionByte(_ address: UInt16) -> UInt8 {
        guard let offset = ramOffset(address) else { return 0xff }
        return ram[offset]
    }

    func setExpansionByte(_ address: UInt16, _ value: UInt8) {
        guard let offset = ramOffset(address) else { return }
        ram[offset] = value
        if (offset >= Self.pageSize) { changeCount &+= 1 }   // past page 0: the RAM disk's pages
        if keepsRAM && !saveScheduled { modified() }
    }

    override var dsrImageSize: Int { Self.romSize }
    override func dsrImageByte(_ offset: Int) -> UInt8 { rom[offset & (Self.romSize - 1)] }

    override func heatOffset(_ address: UInt16) -> Int? {
        return romBank * DSRMemoryPool.dsrMemorySize + Int(address & 0x1fff)
    }

    override func writeCRUBit(_ cruAddress: UInt16, _ bit: Bool) {
        let index = Int(cruAddress)
        if index < 32 { pageLatch = index >> 2 }
        switch index {
        case 1: ramOn = bit
        case 3: secondRow = bit
        case 33:
            let bank = bit ? 1 : 0
            if bank != romBank { romBank = bank; showROMBank() }
        default: break
        }
    }

    override func cruBitName(_ bit: Int) -> String? {
        switch bit {
        case 0: return "DSR ROM at >4000"
        case 1: return "RAM on at >2000 and >A000"
        case 3: return "second row of chips (pages 8-15)"
        case 32: return "pulsed at power-up"
        case 33: return "ROM bank 2"
        case 2, 4...31: return "select page \(bit >> 2) of the row (any bit 0-31 does)"
        default: return nil
        }
    }

    override func resetCard() {
        ramOn = false
        secondRow = false
        pageLatch = 0
        if romBank != 0 { romBank = 0; showROMBank() }
    }

    // MARK: PagedCardRAM

    var cardRAMStatus: CardRAMStatus {
        CardRAMStatus(name: "CorComp", mode: "\(sizeInKB)K", pageSize: Self.pageSize, pageCount: sizeInKB / 32,
                      blocks: [">2000, >A000"], pages: [currentPage])
    }

    func scramble() { arc4random_buf(ram.baseAddress!, Self.ramSize) }

    func physicalByte(_ offset: Int) -> UInt8 { ram[offset & (Self.ramSize - 1)] }
    func ramHeatOffset(_ address: UInt16) -> Int? { ramOffset(address) }
    func setPhysicalByte(_ offset: Int, _ value: UInt8) {
        ram[offset & (Self.ramSize - 1)] = value
        changeCount &+= 1
        if keepsRAM { modified() }
    }

    // MARK: RAM disk (DSKR)

    private(set) var changeCount = 0

    /// The DSR's RAM disk: 128 sectors a page from page 1 (sectors 0-31 at >2000, 32-127 at >A000), so
    /// linear from >8000. Nil until its VIB says "DSK".
    var ramDisk: (sectorCount: Int, volumeName: String)? {
        let vib = Self.pageSize
        guard isEnabled, ram[vib + 13] == 0x44, ram[vib + 14] == 0x53, ram[vib + 15] == 0x4b else { return nil }   // "DSK"
        let count = min(Int(ram[vib + 10]) << 8 | Int(ram[vib + 11]), (sizeInKB / 32 - 1) * 128)
        guard count > 0 else { return nil }
        let name = String((0..<10).map { Character(UnicodeScalar(ram[vib + $0])) })
        return (count, name.trimmingCharacters(in: .whitespaces))
    }

    /// A RAM disk sector (CPU lock held).
    func readRDSector(_ sector: Int) -> [UInt8]? {
        let offset = Self.pageSize + sector * 256
        guard sector >= 0, offset + 256 <= sizeInKB * 1024 else { return nil }
        return Array(ram[offset..<(offset + 256)])
    }

    /// Writes a RAM disk sector (CPU lock held).
    func writeRDSector(_ sector: Int, _ data: [UInt8]) -> Bool {
        let offset = Self.pageSize + sector * 256
        guard data.count == 256, sector >= 0, offset + 256 <= sizeInKB * 1024 else { return false }
        for i in 0..<256 { ram[offset + i] = data[i] }
        changeCount &+= 1
        if keepsRAM { modified() }
        return true
    }

    // MARK: RAM file (the card's power pack)

    static var fileURL: URL? {
        guard let support = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first else { return nil }
        return support.appendingPathComponent("CorComp", isDirectory: true).appendingPathComponent("corcomp.nvram")
    }

    /// Loads the file once per launch, when the card is fitted with `keepsRAM`.
    func loadFileIfNeeded() {
        guard keepsRAM, !fileLoaded else { return }
        fileLoaded = true
        guard let url = Self.fileURL, let data = try? Data(contentsOf: url) else { return }
        ram.initialize(repeating: 0)
        _ = data.prefix(Self.ramSize).copyBytes(to: ram)
    }

    /// Erases the RAM (Settings' Clear RAM).
    func clear() {
        fileLoaded = true
        ram.initialize(repeating: 0)
        changeCount &+= 1
        if keepsRAM { modified() }
    }

    override func disable() {
        if saveScheduled { saveNow() }
    }

    /// Called with the CPU lock held: saves within 5 s.
    private func modified() {
        guard !saveScheduled else { return }
        saveScheduled = true
        DispatchQueue.main.asyncAfter(deadline: .now() + 5) { self.saveNow() }
    }

    /// Writes the file now (quit, removing the card, the timer).
    func saveNow() {
        let data: Data? = TMS9900CPU.shared.synchronized {
            guard saveScheduled else { return nil }
            saveScheduled = false
            return Data(buffer: ram)
        }
        guard let data = data, let url = Self.fileURL else { return }
        try? FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        do {
            try data.write(to: url, options: .atomic)
        } catch {
            print("CorCompMemory: couldn't save \(url.path): \(error)")
        }
    }

    // MARK: Saved state

    struct SavedState: Codable {
        var ramOn: Bool
        var secondRow: Bool
        var pageLatch: Int
        var romBank: Int
        var ram: Data
    }

    var savedState: SavedState {
        SavedState(ramOn: ramOn, secondRow: secondRow, pageLatch: pageLatch, romBank: romBank, ram: Data(buffer: ram))
    }

    func restore(_ state: SavedState) {
        ramOn = state.ramOn
        secondRow = state.secondRow
        pageLatch = state.pageLatch & 7
        romBank = state.romBank & 1
        showROMBank()
        _ = state.ram.copyBytes(to: ram)
        changeCount &+= 1
        if keepsRAM { fileLoaded = true; modified() }
    }
}
