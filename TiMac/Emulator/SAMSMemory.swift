//
//  SAMSMemory.swift
//  TiMac
//
//  Up to 8 MB SuperAMS memory expansion card. Behavior follows MAME samsmem.cpp (Michael Zapf).
//

import Foundation


// The SuperAMS replaces the 32K memory expansion. Its RAM (1, 2, 4 or 8 MB) is split into 4K
// pages. Sixteen mapper registers, one per 4K block of the CPU address space, select the page
// each block shows. Only the blocks at >2000->3FFF and >A000->FFFF are RAM, so only registers
// 2, 3 and 10-15 matter.
//
// CRU base >1E00:
//   bit 0 = 1: the mapper registers appear at >4000->401F (mirrored through >5FFF)
//   bit 1 = 1: mapping mode; 0 is transparent mode, where block n shows page n
//
// The 1 MB card has an 8-bit data path to the mapper: a register read returns the page number
// in both bytes, and in a word write the even (high) byte, written last, wins (MAME).
// Larger cards latch the odd (low) byte separately and use it for the page's high bits, as
// Classic99 and js99er do: page = ((odd byte << 8) | even byte) & (pages - 1). Reads return
// the even byte in the high half and the odd byte in the low half. Software that writes the
// page number byte-swapped as a word (>0201 for page >102) works on every size.
class SAMSMemory: PagedCardRAM {
    static let cruAddress: UInt16 = 0x0f00      // R12 = >1E00
    static let cruAddressMask: UInt16 = 0x0f80  // The card's CRU space is >1E00->1EFE
    static let pageSize: Int = 0x1000
    static let registerCount: Int = 16
    /// The sizes offered, in megabytes.
    static let sizesInMB: [Int] = [1, 2, 4, 8, 16, 32]
    static let maxMemorySize: Int = 32 * 0x100000

    /// The SGCPU has its own, always 1 MB
    static var fittedSize: Int { Console.current.isSGCPU ? 1 : SettingsModel.getSAMSSize() }
    var isEnabled: Bool = Console.current.isSGCPU || (SettingsModel.getSAMSEnabled() && !Console.current.isTI998)

    /// The card's size in megabytes, one of `sizesInMB`. Changing it keeps the RAM and the
    /// registers; pages past the new size wrap. Read without a lock on the CPU thread.
    var sizeInMB: Int = SAMSMemory.fittedSize {
        didSet {
            let mask = Self.pageMask(forMB: sizeInMB)
            fillWithPowerUpPattern(to: (mask + 1) * Self.pageSize)
            pageMask = mask
        }
    }

    /// The card's page count less one: page numbers wrap at the card's size.
    private(set) var pageMask: Int = SAMSMemory.pageMask(forMB: SAMSMemory.fittedSize)

    var pageCount: Int { pageMask + 1 }
    var memorySize: Int { pageCount * Self.pageSize }

    private(set) var isMapperAccessEnabled: Bool = false
    private(set) var isMappingEnabled: Bool = false
    /// Each register's even (high) byte: the page's low 8 bits.
    private var mapperLow = [UInt8](repeating: 0, count: SAMSMemory.registerCount)
    /// Each register's odd (low) byte: the page's high bits on cards over 1 MB.
    private var mapperHigh = [UInt8](repeating: 0, count: SAMSMemory.registerCount)
    // Allocated at the largest size, so a size change never reallocates under the CPU thread. Only the
    // part a chosen size needs is written, so the Mac gives no memory to the rest.
    private let ram: UnsafeMutableBufferPointer<UInt8>

    init() {
        ram = UnsafeMutableBufferPointer<UInt8>.allocate(capacity: Self.maxMemorySize)
        fillWithPowerUpPattern(to: memorySize)
        for i in 0..<Self.registerCount {
            mapperLow[i] = UInt8(i)
        }
    }

    func scramble() { arc4random_buf(ram.baseAddress!, memorySize) }

    private var filledSize = 0

    /// The same >FF00 pattern as the 32K expansion in MainMemoryPool, in RAM not used until now.
    private func fillWithPowerUpPattern(to size: Int) {
        guard size > filledSize else { return }
        for i in filledSize..<size {
            ram[i] = (i & 1 == 0) ? UInt8(0xff) : UInt8(0x00)
        }
        filledSize = size
    }

    private static func pageMask(forMB megabytes: Int) -> Int {
        let size = sizesInMB.contains(megabytes) ? megabytes : 1
        return size * 256 - 1
    }

    /// More than 1 MB: the odd byte of each register holds the page's high bits.
    private var hasWideMapper: Bool { pageMask > 0xff }

    // Hardware reset clears the CRU latch (back to transparent mode, registers hidden).
    // The mapper registers and RAM keep their contents.
    func reset() {
        isMapperAccessEnabled = false
        isMappingEnabled = false
    }

    static func isRAMAddress(_ address: UInt16) -> Bool {
        return (address >= UInt16(0x2000) && address < UInt16(0x4000)) || (address >= UInt16(0xa000))
    }


    // MARK: CRU

    /// What bit 0-127 does, for the CRU Explorer's tooltips (bits repeat every 16)
    static func cruBitName(_ bit: Int) -> String? {
        let decoded = bit & 0x0f
        let repeated = (decoded != bit) ? " (as bit \(decoded))" : ""
        switch decoded {
        case 0: return "mapper registers at >4000" + repeated
        case 1: return "mapping on" + repeated
        default: return nil
        }
    }

    func writeCRUBit(_ bit: UInt16, _ value: Bool) {
        switch (bit & UInt16(0x000f)) {
        case 0:
            isMapperAccessEnabled = value
        case 1:
            isMappingEnabled = value
        default:
            break
        }
    }


    // MARK: Mapper registers

    func readMapperWord(_ address: UInt16) -> UInt16 {
        let index = registerIndex(address)
        let low = UInt16(mapperLow[index])
        return (low << 8) | (hasWideMapper ? UInt16(mapperHigh[index]) : low)
    }

    func writeMapperByte(_ address: UInt16, _ value: UInt8) {
        let index = registerIndex(address)
        if (hasWideMapper && (address & 1) != 0) {
            mapperHigh[index] = value
        } else {
            // The 1 MB card latches whichever byte is written, even or odd
            mapperLow[index] = value
        }
    }

    func writeMapperWord(_ address: UInt16, _ value: UInt16) {
        let index = registerIndex(address)
        mapperLow[index] = UInt8(value >> 8)
        if (hasWideMapper) {
            mapperHigh[index] = UInt8(value & 0x00ff)
        }
    }

    /// The CPU address blocks (address >> 12) that are SAMS RAM: >2000, >3000, >A000->F000.
    static let ramBlocks: [Int] = [0x2, 0x3, 0xa, 0xb, 0xc, 0xd, 0xe, 0xf]

    /// The page a CPU address block shows now: its mapper register in mapping mode, otherwise
    /// the block number. For the Memory Explorer; read without a lock.
    func page(forBlock block: Int) -> Int {
        return isMappingEnabled ? mappedPage(block & 0xf) : (block & 0xf)
    }

    /// A byte at a physical RAM offset (wrapping at the card's size), for the Memory Explorer.
    func physicalByte(_ offset: Int) -> UInt8 {
        return ram[offset & (memorySize - 1)]
    }

    /// Writes a byte at a physical RAM offset: a Memory Explorer edit while paused.
    func setPhysicalByte(_ offset: Int, _ value: UInt8) {
        ram[offset & (memorySize - 1)] = value
    }

    /// The mapper as the Memory Explorer shows it.
    var cardRAMStatus: CardRAMStatus {
        CardRAMStatus(name: "SAMS",
                      mode: (isMappingEnabled ? "Mapping" : "Transparent") + (isMapperAccessEnabled ? " · registers at >4000" : ""),
                      pageSize: Self.pageSize, pageCount: pageCount,
                      blocks: Self.ramBlocks.map { String(format: ">%X000", $0) },
                      pages: Self.ramBlocks.map { page(forBlock: $0) })
    }

    private func registerIndex(_ address: UInt16) -> Int {
        return Int((address >> 1) & UInt16(0x000f))
    }

    private func mappedPage(_ index: Int) -> Int {
        let low = Int(mapperLow[index])
        return hasWideMapper ? ((Int(mapperHigh[index]) << 8) | low) & pageMask : low
    }


    // MARK: RAM

    /// The physical RAM offset a CPU address maps to now.
    func ramOffset(_ address: UInt16) -> Int {
        let block = Int(address >> 12)
        let page = isMappingEnabled ? mappedPage(block) : block
        return (page * Self.pageSize) | Int(address & UInt16(0x0fff))
    }

    func ramHeatOffset(_ address: UInt16) -> Int? {
        return Self.isRAMAddress(address) ? ramOffset(address) : nil
    }

    func getByte(_ address: UInt16) -> UInt8 {
        return ram[ramOffset(address)]
    }
    
    func setByte(_ address: UInt16, _ value: UInt8) {
        ram[ramOffset(address)] = value
    }
    
    func getWord(_ address: UInt16) -> UInt16 {
        let offset = ramOffset(address & UInt16(0xfffe))
        return (UInt16(ram[offset]) << 8) | UInt16(ram[offset + 1])
    }
    
    func setWord(_ address: UInt16, _ value: UInt16) {
        let offset = ramOffset(address & UInt16(0xfffe))
        ram[offset] = UInt8(value >> 8)
        ram[offset + 1] = UInt8(value & UInt16(0x00ff))
    }
}


// MARK: - Saved state

extension SAMSMemory {
    struct SavedState: Codable {
        var isMapperAccessEnabled: Bool
        var isMappingEnabled: Bool
        var mapperLow: [UInt8]
        var mapperHigh: [UInt8]
        /// The card's RAM at its size when saved
        var ram: Data
    }

    var savedState: SavedState {
        SavedState(isMapperAccessEnabled: isMapperAccessEnabled, isMappingEnabled: isMappingEnabled,
                   mapperLow: mapperLow, mapperHigh: mapperHigh,
                   ram: Data(UnsafeBufferPointer(rebasing: ram[0..<memorySize])))
    }

    func restore(_ state: SavedState) {
        isMapperAccessEnabled = state.isMapperAccessEnabled
        isMappingEnabled = state.isMappingEnabled
        if (state.mapperLow.count == Self.registerCount && state.mapperHigh.count == Self.registerCount) {
            mapperLow = state.mapperLow
            mapperHigh = state.mapperHigh
        }
        let count = min(state.ram.count, Self.maxMemorySize)
        filledSize = max(filledSize, count)
        state.ram.copyBytes(to: UnsafeMutableBufferPointer(rebasing: ram[0..<count]), count: count)
    }
}
