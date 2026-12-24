//
//  MyarcMemory.swift
//  TiMac
//
//  The Myarc memory expansion MEXP-1, 128K or 512K, ported from MAME's
//  src/devices/bus/ti99/peb/myarcmem.cpp (LGPL-2.1+, copyright Michael Zapf).
//

import Foundation

/// The Myarc card: its RAM is the 32K expansion, banked 32K at a time by CRU bits 1-4, and its
/// DSR ROM (bit 0) adds a RAM disk. The card answers one base, chosen in Settings: >1000, or >1900
/// on a revised card (MAME decodes both). A later card kept its RAM through console power off, on its own external power supply: `keepsRAM`
/// saves it to a file, like the Horizon's.
final class MyarcMemory: DSRMemoryPool, ExpansionRAM, PagedCardRAM {
    static let sizesInKB = [128, 512]
    static let ramSize = 512 * 1024
    static let bankSize = 0x8000
    static let defaultCRUBase: UInt16 = 0x1000
    static let cruChoices: [UInt16] = [0x1000, 0x1900]
    /// Where the DSR (myarc512k_xb2_dsr.bin) holds R12 = >1000: the power-up's CI R12,>1000 (only
    /// at >1000 does it install its menu entry), the menu stub's LI R12,>1000, and the RAM disk
    /// directory listing's LI R12,>1000 before it returns. Patched to the chosen base.
    static let basePatchOffsets = [0x00c2, 0x1ce6, 0x12dc]

    private let ram: UnsafeMutableBufferPointer<UInt8>
    private(set) var bank = 0
    private var bankMask = 0x0f
    var sizeInKB = 512 {
        didSet { bankMask = (sizeInKB == 128) ? 0x03 : 0x0f }
    }
    private(set) var hasROM = false
    /// Keep the RAM in `fileURL` (the later card on its own external power supply).
    var keepsRAM = false
    private var fileLoaded = false
    private var saveScheduled = false

    /// The CPU's window: >2000 is the first 8K of the bank, >A000->FFFF the other 24K (MAME's sects 1, 5-7).
    private static let windowOffset: [Int] = [-1, 0x0000, -1, -1, -1, 0x2000, 0x4000, 0x6000]

    init() {
        ram = UnsafeMutableBufferPointer<UInt8>.allocate(capacity: Self.ramSize)
        ram.initialize(repeating: 0)
        super.init(cruAddress: Self.defaultCRUBase / 2)
        isEnabled = false
    }

    /// The DSR, patched for the base (`cruAddress` is R12 / 2).
    func loadDSR() {
        hasROM = loadBIOSROM(.myarcMemDSR, count: Self.dsrMemorySize, fill: 0xff)
        let base = cruAddress * 2
        guard hasROM, base != 0x1000 else { return }
        for offset in Self.basePatchOffsets {
            guard bytes[offset] == 0x10, bytes[offset + 1] == 0x00 else {
                print("MyarcMemory: DSR at >\(String(format: "%04X", 0x4000 + offset)) isn't >1000, not patched")
                continue
            }
            bytes[offset] = UInt8(base >> 8)
            bytes[offset + 1] = UInt8(base & 0xff)
        }
    }

    @inline(__always)
    private func ramOffset(_ address: UInt16) -> Int? {
        let window = Self.windowOffset[Int(address >> 13)]
        guard window >= 0 else { return nil }
        return ((bank & bankMask) << 15) | window | Int(address & 0x1fff)
    }

    func expansionByte(_ address: UInt16) -> UInt8 {
        guard let offset = ramOffset(address) else { return 0 }
        return ram[offset]
    }

    func setExpansionByte(_ address: UInt16, _ value: UInt8) {
        guard let offset = ramOffset(address) else { return }
        ram[offset] = value
        if (offset >= Self.bankSize) { changeCount &+= 1 }   // past bank 0: the RAM disk's banks
        if keepsRAM && !saveScheduled { modified() }
    }

    /// Bits 1-4 are bank bits 0-3 (only 0-1 count on the 128K card); they repeat every 8 bits, as
    /// MAME decodes them. Bit 0 pages in the DSR, which the bus handles.
    override func writeCRUBit(_ cruAddress: UInt16, _ bit: Bool) {
        let index = Int(cruAddress & 0x07)
        guard (1...4).contains(index) else { return }
        let mask = 1 << (index - 1)
        bank = bit ? (bank | mask) : (bank & ~mask)
    }

    override func cruBitName(_ bit: Int) -> String? {
        let index = bit & 0x07
        switch index {
        case 0: return (bit == 0) ? "DSR ROM at >4000" : nil
        case 1, 2: return "RAM bank bit \(index - 1)"
        case 3, 4: return sizeInKB == 512 ? "RAM bank bit \(index - 1)" : nil
        default: return nil
        }
    }

    override func resetCard() {
        bank = 0
    }

    var currentBank: Int { bank & bankMask }

    // MARK: PagedCardRAM

    var cardRAMStatus: CardRAMStatus {
        CardRAMStatus(name: "Myarc", mode: "\(sizeInKB)K", pageSize: Self.bankSize, pageCount: sizeInKB / 32,
                      blocks: [">2000, >A000"], pages: [currentBank])
    }

    func scramble() { arc4random_buf(ram.baseAddress!, Self.ramSize) }

    func physicalByte(_ offset: Int) -> UInt8 { ram[offset & (Self.ramSize - 1)] }
    func ramHeatOffset(_ address: UInt16) -> Int? { ramOffset(address) }
    func setPhysicalByte(_ offset: Int, _ value: UInt8) {
        ram[offset & (Self.ramSize - 1)] = value
        changeCount &+= 1
        if keepsRAM { modified() }
    }

    // MARK: RAM disk (RD), for the Disk Explorer

    /// CALL PART's header (>A55A, then the card's free K, RD K and spool K) and the RD's sectors,
    /// placed as the DSR's routine at >452E does: unit u = sector + 1 (the header is unit 0); past
    /// the FDIR (u > 2) it skips the OS's extra K × 4; bank = the byte at >4584 + (u >> 7) + 1
    /// (1, 2, 3, 4, 8, >C, 5, …), offset (u & >7F) × 256. Checked with PART(32,400,80) (all in
    /// bank 1) and PART(128,384,0) (VIB and FDIR in bank 1, sector 2 at bank 4 + >300, sector 127
    /// at bank 8). Only for a DSR with that LDCR @>4584(R1),4 at >455C.
    private static let unitBankTable = 0x584

    /// Counts writes past bank 0, so the Disk Explorer can tell when to read RD again.
    private(set) var changeCount = 0

    private var hasRDMapping: Bool {
        hasROM && bytes[0x55c] == 0x31 && bytes[0x55d] == 0x21 && bytes[0x55e] == 0x45 && bytes[0x55f] == 0x84
    }

    private func word(_ offset: Int) -> Int { Int(ram[offset]) << 8 | Int(ram[offset + 1]) }

    /// The physical offset of RD unit `u` (CPU lock held).
    private func unitOffset(_ u: Int) -> Int? {
        let index = (u >> 7) + 1
        guard u >= 0, index < 16 else { return nil }
        let bank = Int(bytes[Self.unitBankTable + index]) & bankMask
        return bank * Self.bankSize + (u & 0x7f) * 256
    }

    /// The physical offset of RD sector `sector`, from the header (CPU lock held).
    private func sectorOffset(_ sector: Int, header: Int) -> Int? {
        var u = sector + 1
        if (u > 2) { u += max(0, word(header + 2) - word(header + 4) - word(header + 6)) * 4 }
        return unitOffset(u)
    }

    /// The partitioned RAM disk: its VIB's sector count and name (CPU lock held).
    var ramDisk: (sectorCount: Int, volumeName: String)? {
        guard isEnabled, hasRDMapping, let header = unitOffset(0),
              ram[header] == 0xa5, ram[header + 1] == 0x5a, let vib = sectorOffset(0, header: header),
              ram[vib + 13] == 0x44, ram[vib + 14] == 0x53, ram[vib + 15] == 0x4b else { return nil }   // "DSK"
        // No more sectors than the partition's K × 4, less the header
        let count = min(word(vib + 10), word(header + 4) * 4 - 1)
        guard count > 0 else { return nil }
        let name = String((0..<10).map { Character(UnicodeScalar(ram[vib + $0])) })
        return (count, name.trimmingCharacters(in: .whitespaces))
    }

    /// An RD sector (CPU lock held).
    func readRDSector(_ sector: Int) -> [UInt8]? {
        guard let header = unitOffset(0), let offset = sectorOffset(sector, header: header) else { return nil }
        return Array(ram[offset..<(offset + 256)])
    }

    /// Writes an RD sector (CPU lock held).
    func writeRDSector(_ sector: Int, _ data: [UInt8]) -> Bool {
        guard data.count == 256, let header = unitOffset(0), let offset = sectorOffset(sector, header: header) else { return false }
        for i in 0..<256 { ram[offset + i] = data[i] }
        changeCount &+= 1
        if keepsRAM { modified() }
        return true
    }

    // MARK: RAM file (the later card on its own external power supply)

    static var fileURL: URL? {
        guard let support = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first else { return nil }
        return support.appendingPathComponent("Myarc", isDirectory: true).appendingPathComponent("myarc.nvram")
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
            print("MyarcMemory: couldn't save \(url.path): \(error)")
        }
    }

    // MARK: Saved state

    struct SavedState: Codable {
        var bank: Int
        var ram: Data
    }

    var savedState: SavedState { SavedState(bank: bank, ram: Data(buffer: ram)) }

    func restore(_ state: SavedState) {
        bank = state.bank & 0x0f
        _ = state.ram.copyBytes(to: ram)
        changeCount &+= 1
        if keepsRAM { fileLoaded = true; modified() }
    }
}
