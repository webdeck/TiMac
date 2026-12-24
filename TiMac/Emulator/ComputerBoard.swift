//
//  ComputerBoard.swift
//  TiMac
//
//  What the boards built around a TMS9995 (the Geneve's and the TI-99/8's) are to the rest of the emulator. While one is
//  the machine, its CPU takes every memory access, rather than `MemoryBus`'s TI-99/4A memory map.
//

import Foundation


protocol ComputerBoard: TMS9995Bus, PagedCardRAM {
    var chip: TMS9995! { get }
    var memoryBus: MemoryBus { get }
    /// The size of what `physicalByte` reaches
    var physicalSize: Int { get }

    func reset()
    /// Emulated time for what's on the board, after each instruction
    func advance(cycles: Int)

    /// An input pin of the 9901, CRU bits 1-15
    func readPin(_ bit: UInt16, isInterruptAsserted: Bool, peek: Bool) -> Bool
    /// An output pin of the 9901, P0-P15
    func writePin(_ pin: Int, _ value: Bool)
    /// For the CRU Explorer: what the board wires to 9901 bit 0-31
    func pinName(_ bit: UInt16) -> String
    /// The TMS9995's flags, CRU >1EE0 + 2n
    var flagNames: [String] { get }

    /// Whether the debugger can edit the byte the CPU sees at `address`, and doing so
    func canEdit(_ address: UInt16) -> Bool
    func edit(_ address: UInt16, _ value: UInt8)
    func place(_ address: UInt16, isRead: Bool) -> BoardPlace
    /// A write that memory ignores
    func isReadOnlyMemory(_ address: UInt16) -> Bool
    /// For MCP `state`
    var stateLines: [String] { get }
}

/// Where a CPU access lands, for the heat map and the breakpoint checks
enum BoardPlace {
    case register, onChip
    /// `physicalByte`'s offset
    case memory(Int)
    /// The Peripheral Expansion Box, at the TI's address
    case box(UInt16)
    /// Any other memory, at the CPU's address
    case other
}

extension ComputerBoard {
    func ramHeatOffset(_ address: UInt16) -> Int? {
        guard case .memory(let offset) = place(address, isRead: true) else { return nil }
        return offset
    }


    // MARK: Peripheral Expansion Box, at the TI's addresses

    /// nil when nothing answers
    func readBox(_ address: UInt16) -> UInt8? {
        switch address {
        case 0x4000..<0x6000:
            guard let card = memoryBus.activeDSRMemory else { return nil }
            let value = card.getByte(address - DSRMemoryPool.dsrMemoryOffset)
            chip.now += card.takeWaitCycles()
            return value
        case 0x6000..<0x8000:
            for card in memoryBus.mainMemory.ramboCards {
                if let value = card.ramboRead(address) { return value }
            }
            return nil
        case 0x9000..<0x9400 where (address & 1) == 0 && TMS5220Speech.shared.isPresent:
            return memoryBus.mappedRead(address)
        default:
            return nil
        }
    }

    func writeBox(_ address: UInt16, _ value: UInt8) {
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

    /// Without side effects
    func peekBox(_ address: UInt16) -> UInt8 {
        if ((0x6000..<0x8000).contains(address)) { return readBox(address) ?? 0 }
        guard (0x4000..<0x6000).contains(address), let card = memoryBus.activeDSRMemory else { return 0 }
        let word = card.peekWord((address - DSRMemoryPool.dsrMemoryOffset) & 0xfffe)
        return UInt8(truncatingIfNeeded: (address & 1) != 0 ? word : word >> 8)
    }
}
