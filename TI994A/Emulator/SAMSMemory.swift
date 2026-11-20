//
//  SAMSMemory.swift
//  TI994A
//
//  1 MB SuperAMS memory expansion card. Behavior follows MAME samsmem.cpp.
//

import Foundation


// The SuperAMS replaces the 32K memory expansion. Its 1 MB of RAM is split into 256 4K pages.
// Sixteen mapper registers, one per 4K block of the CPU address space, select the page each
// block shows. Only the blocks at >2000->3FFF and >A000->FFFF are RAM, so only registers
// 2, 3 and 10-15 matter.
//
// CRU base >1E00:
//   bit 0 = 1: the mapper registers appear at >4000->401F (mirrored through >5FFF)
//   bit 1 = 1: mapping mode; 0 is transparent mode, where block n shows page n
//
// The card has an 8-bit data path to the mapper: a register read returns the page number
// in both bytes, and in a word write the even (high) byte, written last, wins.
class SAMSMemory {
    static let cruAddress: UInt16 = 0x0f00      // R12 = >1E00
    static let cruAddressMask: UInt16 = 0x0f80  // The card's CRU space is >1E00->1EFE
    static let memorySize: Int = 0x100000
    static let pageSize: Int = 0x1000
    static let registerCount: Int = 16

    var isEnabled: Bool = SettingsModel.getSAMSEnabled()
    
    private(set) var isMapperAccessEnabled: Bool = false
    private(set) var isMappingEnabled: Bool = false
    private var mapper = [UInt8](repeating: 0, count: SAMSMemory.registerCount)
    private let ram: UnsafeMutableBufferPointer<UInt8>
    
    init() {
        ram = UnsafeMutableBufferPointer<UInt8>.allocate(capacity: Self.memorySize)
        // Same >FF00 power-up pattern as the 32K expansion in MainMemoryPool
        for i in 0..<Self.memorySize {
            ram[i] = (i & 1 == 0) ? UInt8(0xff) : UInt8(0x00)
        }
        for i in 0..<Self.registerCount {
            mapper[i] = UInt8(i)
        }
    }
    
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
        let page = UInt16(mapper[registerIndex(address)])
        return (page << 8) | page
    }
    
    func writeMapperByte(_ address: UInt16, _ value: UInt8) {
        mapper[registerIndex(address)] = value
    }
    
    func writeMapperWord(_ address: UInt16, _ value: UInt16) {
        mapper[registerIndex(address)] = UInt8(value >> 8)
    }
    
    /// The CPU address blocks (address >> 12) that are SAMS RAM: >2000, >3000, >A000->F000.
    static let ramBlocks: [Int] = [0x2, 0x3, 0xa, 0xb, 0xc, 0xd, 0xe, 0xf]

    /// The page a CPU address block shows now: its mapper register in mapping mode, otherwise
    /// the block number. For the Memory Explorer; read without a lock.
    func page(forBlock block: Int) -> UInt8 {
        return isMappingEnabled ? mapper[block & 0xf] : UInt8(block & 0xf)
    }

    /// A byte at a physical RAM offset (0->FFFFF), for the Memory Explorer.
    func physicalByte(_ offset: Int) -> UInt8 {
        return ram[offset & (Self.memorySize - 1)]
    }

    /// Writes a byte at a physical RAM offset (0->FFFFF): a Memory Explorer edit while paused.
    func setPhysicalByte(_ offset: Int, _ value: UInt8) {
        ram[offset & (Self.memorySize - 1)] = value
    }

    private func registerIndex(_ address: UInt16) -> Int {
        return Int((address >> 1) & UInt16(0x000f))
    }
    
    
    // MARK: RAM
    
    private func ramOffset(_ address: UInt16) -> Int {
        let block = Int(address >> 12)
        let page = isMappingEnabled ? Int(mapper[block]) : block
        return (page * Self.pageSize) | Int(address & UInt16(0x0fff))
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
