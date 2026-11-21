//
//  CartridgeBank.swift
//  TI994A
//
//  What the Module Explorer shows of a cartridge: its ROM, GROM and RAM areas, and labeled
//  values describing its board's state.
//

import Foundation


/// One ROM, GROM or RAM area of the inserted cartridge, read without side effects.
struct CartridgeBank: Identifiable, Hashable {
    /// Where the bytes live. `offset` in the bank is relative to the start of this storage.
    enum Storage: Hashable {
        case moduleROM          // Address-latched ROM banks (no board)
        case moduleGROM         // Cartridge GROMs, GROM 3 at offset 0
        case boardROM           // The board's ROM image
        case boardRAM           // The board's RAM (the FinalGROM 99's SRAM)
        case boardData(Int)     // Other board data, such as the FinalGROM 99's own programs
    }

    let storage: Storage
    let offset: Int
    let size: Int
    let title: String
    /// The CPU address (ROM and RAM) or GROM address where the bank's first byte appears.
    let address: Int
    let isGROM: Bool
    /// Cartridge RAM, which the Module Explorer edits while the CPU is paused.
    let isWritable: Bool

    var id: String {
        return "\(storage):\(offset):\(isGROM):\(address)"
    }
}


/// A label and value in the Module Explorer's description of a cartridge.
struct ModuleInfoRow: Identifiable, Hashable {
    let label: String
    let value: String

    var id: String {
        return "\(label)=\(value)"
    }
}
