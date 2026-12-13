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

    func physicalByte(_ offset: Int) -> UInt8 { ram[offset & (Self.ramSize - 1)] }
    func ramHeatOffset(_ address: UInt16) -> Int? { ramOffset(address) }
    func setPhysicalByte(_ offset: Int, _ value: UInt8) {
        ram[offset & (Self.ramSize - 1)] = value
        if keepsRAM { modified() }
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
        if keepsRAM { fileLoaded = true; modified() }
    }
}
