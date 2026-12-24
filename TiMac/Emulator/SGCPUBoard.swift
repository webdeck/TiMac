//
//  SGCPUBoard.swift
//  TiMac
//
//  SNUG's SGCPU card (TI-99/4P), a TI-99/4A console on a card in the Peripheral Expansion Box, ported from
//  MAME's src/mame/ti/ti99_4p.cpp (LGPL-2.1+, copyright Michael Zapf). See docs/console-vdp.md.
//

import Foundation

/// What the SGCPU has beyond a TI-99/4A: a DSR at CRU >0F00, 16K of ROM at >6000, 1K of RAM at >8000,
/// a mapper with 1 MB (`MemoryBus.sams`) and a 16-bit bus to all of them. It has no cartridge port, and no
/// GROMs: the HSGPL card supplies them.
final class SGCPUBoard: DSRMemoryPool, RAMBOCard {
    static let cruBase: UInt16 = 0x0f00

    struct SavedState: Codable {
        var isROM6On = false
        var isROM6Upper = false
        var isMemory8Bit = false
    }
    private(set) var savedState = SavedState()
    private var rom6 = [UInt8](repeating: 0, count: 0x4000)

    init() {
        super.init(cruAddress: Self.cruBase / 2)
        isEnabled = false
    }

    /// The EPROMs' areas: ROM 0 at >4000 (`MainMemoryPool.loadConsoleROM`), >6000 at >6000 and >E000, the DSR at >C000
    func loadROMs() {
        loadInterleavedBIOSROMs(high: .console4PHigh, low: .console4PLow, from: 0x6000, count: Self.dsrMemorySize / 2)
        let banks = MemoryPool(capacity: 0x4000, readOnly: true)
        banks.loadInterleavedBIOSROMs(high: .console4PHigh, low: .console4PLow, from: 0x3000, count: 0x1000)
        banks.loadInterleavedBIOSROMs(high: .console4PHigh, low: .console4PLow, from: 0x7000, start: 0x2000, count: 0x1000)
        rom6 = Array(banks.bytes[0..<0x4000])
    }

    override func resetCard() { savedState = SavedState() }

    func restore(_ state: SavedState) { savedState = state }

    /// The areas on the 16-bit bus have no wait states
    @inline(__always)
    func isWide(_ address: UInt16, isDSROn: Bool, isMapperOn: Bool) -> Bool {
        switch address & 0xe000 {
        case 0x2000, 0xa000, 0xc000, 0xe000: return !savedState.isMemory8Bit
        case 0x4000: return isDSROn || isMapperOn
        case 0x6000: return savedState.isROM6On
        default: return false
        }
    }

    // MARK: CRU

    /// Bits 2 and 3 are the box's SENILA and SENILB lines, which no card here reads. MAME leaves out bits 4
    /// and 5; the DSR's CALL MEM8 sets 4 and CALL MEM16 clears it, so it's taken to put the RAM's wait states back.
    override func writeCRUBit(_ cruAddress: UInt16, _ bit: Bool) {
        switch cruAddress & 7 {
        case 1: savedState.isROM6On = bit
        case 4: savedState.isMemory8Bit = bit
        default: break
        }
    }

    override func cruBitName(_ bit: Int) -> String? {
        switch bit & 7 {
        case 0: return "DSR at >4000"
        case 1: return "ROM at >6000"
        case 2: return "SENILA"
        case 3: return "SENILB"
        case 4: return "8-bit memory (CALL MEM8)"
        case 5: return "keyboard off (CALL KBINH)"
        default: return nil
        }
    }

    // MARK: ROM at >6000

    var isRAMBOMapped: Bool { isEnabled && savedState.isROM6On }

    func ramboRead(_ address: UInt16) -> UInt8? {
        guard isRAMBOMapped else { return nil }
        return rom6[Int(address & 0x1fff) | (savedState.isROM6Upper ? 0x2000 : 0)]
    }

    func ramboWrite(_ address: UInt16, _ value: UInt8) {
        guard isRAMBOMapped else { return }
        UndoLog.shared.touched(.card)
        savedState.isROM6Upper = address & 2 != 0
    }
}
