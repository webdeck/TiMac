//
//  FoundationMemory.swift
//  TiMac
//
//  The Foundation 128K Memory Card (P-Box card), from its manual ("128K Card Documentation") and its
//  DSR; MAME doesn't have it. See docs/memory-cards.md.
//

import Foundation

/// Four 32K banks at >2000 and >A000->FFFF; bank 0 is the console's 32K. CRU >1E00, which the DSR
/// has built in: bit 0 the DSR ROM at >4000 (the bus handles it), bits 1 and 2 the bank number, low
/// bit first. A reset selects bank 0. The DSR makes record files of banks 1-3 (MEM96, MEM96A-C) and
/// keeps its own code and data in the last 8K of bank 3; the later one adds a three-file RAM disk, DSKX.
final class FoundationMemory: DSRMemoryPool, ExpansionRAM, PagedCardRAM {
    static let cruBase: UInt16 = 0x1e00
    static let ramSize = 128 * 1024
    static let bankSize = 0x8000

    private let ram: UnsafeMutableBufferPointer<UInt8>
    private(set) var bank = 0
    private(set) var hasROM = false

    /// The CPU's window: >2000 is the first 8K of the bank, >A000->FFFF the other 24K.
    private static let windowOffset: [Int] = [-1, 0x0000, -1, -1, -1, 0x2000, 0x4000, 0x6000]

    init() {
        ram = UnsafeMutableBufferPointer<UInt8>.allocate(capacity: Self.ramSize)
        ram.initialize(repeating: 0)
        super.init(cruAddress: Self.cruBase / 2)
        isEnabled = false
    }

    /// The DSR with the Disk File Emulator (DSKX, MMM) if the ROMs folder has it, else the plain one.
    static var dsr: Data? { BIOSStore.shared.data(.foundationMemDiskDSR) ?? BIOSStore.shared.data(.foundationMemDSR) }

    func loadDSR() {
        for i in 0..<DSRMemoryPool.dsrMemorySize { bytes[i] = 0xff }
        let data = Self.dsr
        hasROM = (data != nil)
        for (i, byte) in (data ?? Data()).prefix(DSRMemoryPool.dsrMemorySize).enumerated() { bytes[i] = byte }
    }

    @inline(__always)
    private func ramOffset(_ address: UInt16) -> Int? {
        let window = Self.windowOffset[Int(address >> 13)]
        return window < 0 ? nil : (bank << 15) | window | Int(address & 0x1fff)
    }

    func expansionByte(_ address: UInt16) -> UInt8 {
        guard let offset = ramOffset(address) else { return 0xff }
        return ram[offset]
    }

    func setExpansionByte(_ address: UInt16, _ value: UInt8) {
        guard let offset = ramOffset(address) else { return }
        ram[offset] = value
    }

    override func writeCRUBit(_ cruAddress: UInt16, _ bit: Bool) {
        guard cruAddress == 1 || cruAddress == 2 else { return }
        let mask = Int(cruAddress)      // bit 1 is worth 1, bit 2 is worth 2
        bank = bit ? (bank | mask) : (bank & ~mask)
    }

    override func cruBitName(_ bit: Int) -> String? {
        switch bit {
        case 0: return "DSR ROM at >4000"
        case 1: return "bank bit 0 (1)"
        case 2: return "bank bit 1 (2)"
        default: return nil
        }
    }

    override func resetCard() { bank = 0 }

    // MARK: PagedCardRAM

    var cardRAMStatus: CardRAMStatus {
        CardRAMStatus(name: "Foundation", mode: "128K", pageSize: Self.bankSize, pageCount: 4,
                      blocks: [">2000, >A000"], pages: [bank])
    }

    func scramble() { arc4random_buf(ram.baseAddress!, Self.ramSize) }

    func physicalByte(_ offset: Int) -> UInt8 { ram[offset & (Self.ramSize - 1)] }
    func ramHeatOffset(_ address: UInt16) -> Int? { ramOffset(address) }
    func setPhysicalByte(_ offset: Int, _ value: UInt8) { ram[offset & (Self.ramSize - 1)] = value }

    // MARK: Saved state

    struct SavedState: Codable {
        var bank: Int
        var ram: Data
    }

    var savedState: SavedState { SavedState(bank: bank, ram: Data(buffer: ram)) }

    func restore(_ state: SavedState) {
        bank = state.bank & 3
        _ = state.ram.prefix(Self.ramSize).copyBytes(to: ram)
    }
}
