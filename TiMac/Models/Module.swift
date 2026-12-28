//
//  Module.swift
//  TiMac
//
//  Created by Mike Riccio on 2/17/24.
//

import Foundation
import Logging


class ModuleMemoryPool {
    var pool: MemoryPool
    var numBanks: Int
    var currentBank: Int
    // 379i-style boards select banks in reverse: the write at >6000 selects the last bank
    var invertedBanks: Bool
    
    init(pool: MemoryPool, numBanks: Int, currentBank: Int, invertedBanks: Bool = false) {
        self.pool = pool
        self.numBanks = numBanks
        self.currentBank = currentBank
        self.invertedBanks = invertedBanks
    }
}


/// A cartridge plugged into the cartridge port, usually read from an .rpk or .bin file.
class Module {
    static let bankSize = 8192
    static var debug: Bool = SettingsModel.getDebugModules()

    let moduleAddressOffset: UInt16 = UInt16(0x6000)  // Both module GROMs and ROMs are based at >6000
    let maxNumGromBanks = 5
    
    private(set) var displayName: String
    private var baseFilename: String
    
    private var grom: ModuleMemoryPool? = nil
    /// The GROM image's size: GROMs past it aren't fitted (a GRAM Kracker shows through there)
    private var gromLength = 0
    private var rom: ModuleMemoryPool? = nil
    
    // The file the module was read from, such as an .rpk
    private var sourceURL: URL? = nil
    
    // Boards with RAM, data- or CRU-latched paging, or split ROM windows decode ROM space themselves
    private(set) var board: CartridgeBoard? = nil

    /// The .rpk's description (board type, meta-inf.xml, sockets), for the Module Explorer.
    var catalog: RPKCatalog? = nil
    
    private static let logger = Logger(label: "ti-module")


    
    var description: String {
        return "Module: displayName=\(displayName) baseFilename=\(baseFilename) " +
               "grom=\(String(describing: grom)) rom=\(String(describing: rom)) board=\(String(describing: board))"
    }
    
    
    /// Creates a module from images already in memory, such as the contents of an .rpk file.
    /// Without a board, the ROM image is banked in 8K pages selected by the write address;
    /// its size should be a whole number of banks. With a board, the board owns ROM space,
    /// and GROM space too if it decodes it.
    init(baseFilename: String, sourceURL: URL, gromImage: Data?, romImage: Data?, invertedRomBanks: Bool = false,
         board: CartridgeBoard? = nil, displayName: String? = nil) {
        self.baseFilename = baseFilename
        self.sourceURL = sourceURL
        // No layout says a Miniwriter has a parallel port, so its ROM does
        let board = board ?? romImage.flatMap { MiniwriterBoard(image: $0) }
        self.board = board
        self.displayName = "\(baseFilename)*"
        
        if let gromImage = gromImage {
            grom = Self.makePool(image: gromImage, capacity: maxNumGromBanks * Module.bankSize)
            gromLength = gromImage.count
        }
        if (board == nil), let romImage = romImage {
            rom = Self.makePool(image: romImage)
            rom?.invertedBanks = invertedRomBanks
            // Some inverted images have their header only in the last bank, which the console must find
            if (invertedRomBanks), let rom = rom, (rom.pool.bytes[0] != UInt8(0xaa)) {
                rom.currentBank = rom.numBanks - 1
            }
        }
        self.displayName = displayName ?? determineDisplayName()
    }
    
    private static func makePool(image: Data, capacity: Int? = nil) -> ModuleMemoryPool {
        let numBanks = max(1, (image.count + Module.bankSize - 1) / Module.bankSize)
        let pool = MemoryPool(capacity: max(capacity ?? 0, numBanks * Module.bankSize), readOnly: true)
        let count = min(image.count, pool.capacity)
        image.copyBytes(to: UnsafeMutableBufferPointer(rebasing: pool.bytes[0..<count]), count: count)
        return ModuleMemoryPool(pool: pool, numBanks: numBanks, currentBank: 0)
    }
    
    func getURL() -> URL? {
        return sourceURL
    }
    
    
    private func determineDisplayName() -> String {
        if let grom = grom {
            let numGroms = grom.numBanks
            for bank in (0..<numGroms) {
                if let name = checkForModuleName(grom.pool, atOffset: bank * Module.bankSize) {
                    return name
                }
            }
        }
        
        if let romPool = rom?.pool ?? board?.rom {
            if let name = checkForModuleName(romPool, imageOffset: (rom?.currentBank ?? 0) * Module.bankSize) {
                return name
            }
        }
        
        return "\(baseFilename)*"
    }
    
    private func checkForModuleName(_ pool: MemoryPool?, atOffset headerOffset: Int = 0, imageOffset: Int = 0) -> String? {
        guard let pool = pool else {
            return nil
        }
        
        // A ROM bank's addresses are from its own start, a GROM's from the image's
        let atOffset = headerOffset + imageOffset
        guard (atOffset + 8 <= pool.capacity), (pool.bytes[atOffset] == UInt8(0xaa)) else {
            return nil
        }
        
        var nameAddr = 0
        var offset = 0
        var nextEntryAddr = (Int(pool.bytes[atOffset + 6]) << 8) | Int(pool.bytes[atOffset + 7])
        var entriesVisited = 0
        while (nextEntryAddr > 0) {
            offset = nextEntryAddr - Int(moduleAddressOffset) + imageOffset
            // Stop on pointers outside the image, and on lists that loop
            guard (offset >= 0 && offset + 5 <= pool.capacity), (entriesVisited < 256) else {
                return nil
            }
            entriesVisited += 1
            nameAddr = nextEntryAddr
            nextEntryAddr = (Int(pool.bytes[offset]) << 8) | Int(pool.bytes[offset + 1])
        }
        if (nameAddr > 0) {
            offset += 4
            let nameLen = Int(pool.bytes[offset])
            guard (nameLen > 0 && offset + nameLen < pool.capacity) else {
                return nil
            }
            var name = ""
            for index in 1...nameLen {
                let s = String(UnicodeScalar(pool.bytes[offset + index]))
                if (s != "\"") {
                    name.append(s)
                }
            }
            return name.trimmingCharacters(in: .whitespaces)
        }
        return nil
    }
    
    
    private func getBankedByte(address: UInt16, pool: ModuleMemoryPool?) -> UInt8 {
        if let pool = pool {
            let offset = pool.currentBank * Module.bankSize
            return pool.pool.getByte(Int(address - moduleAddressOffset) + offset)
        }
        return UInt8(0x00)
    }
    
    private func getBankedWord(address: UInt16, pool: ModuleMemoryPool?) -> UInt16 {
        if let pool = pool {
            let offset = pool.currentBank * Module.bankSize
            return pool.pool.getWord(Int(address - moduleAddressOffset) + offset)
        }
        return UInt16(0x0000)
    }
    
    private func setCurrentBank(address: UInt16, pool: ModuleMemoryPool?) {
        guard let p = pool else {
            if (Self.debug) {
                Module.logger.warning("Module: setCurrentBank for non-existant pool")
            }
            return
        }
        
        guard (p.numBanks > 0) else {
            if (Self.debug) {
                Module.logger.warning("Module: setCurrentBank: no banks available to switch to: address=\(address.hex()), pool=\(String(describing: pool))")
            }
            return
        }
        
        let bank = Int((address - moduleAddressOffset) >> 1) % p.numBanks
        p.currentBank = p.invertedBanks ? (p.numBanks - 1 - bank) : bank
        if (Self.debug) {
            Module.logger.info("Module: setCurrentBank: address=\(address.hex()) -> bank=\(p.currentBank)")
        }
    }

    
    /// The GROM base of the current GROM port access; only boards that decode bases use it.
    func setGromBase(_ base: Int) {
        board?.gromBase = base
    }

    var gromRollover: Bool {
        return board?.gromRollover ?? false
    }

    func getGromByte(_ address: UInt16) -> UInt8 {
        if let board = board, let value = board.readGromByte(address) {
            return value
        }
        return getBankedByte(address: address, pool: grom)
    }
    
    func getGromWord(_ address: UInt16) -> UInt16 {
        if let board = board, let msb = board.readGromByte(address & 0xfffe),
           let lsb = board.readGromByte(address | 0x0001) {
            return (UInt16(msb) << 8) | UInt16(lsb)
        }
        return getBankedWord(address: address, pool: grom)
    }

    /// Whether the cartridge has a GROM at this address (>6000->FFFF), so it drives the bus there
    func decodesGrom(_ address: UInt16) -> Bool {
        guard address >= moduleAddressOffset else { return false }
        if let board = board, board.readGromByte(address) != nil { return true }
        return grom != nil && Int(address) - Int(moduleAddressOffset) < gromLength
    }

    /// Whether the cartridge has ROM or a board at >6000->7FFF
    var decodesRom: Bool { board != nil || rom != nil }

    /// A GROM data write (GRAM), at the GROM address being written
    func writeGromByte(_ address: UInt16, _ value: UInt8) {
        board?.writeGromByte(address, value)
    }


    func getRomByte(_ address: UInt16) -> UInt8 {
        if let board = board {
            return board.readByte(Int(address - moduleAddressOffset))
        }
        return getBankedByte(address: address, pool: rom)
    }
    
    func getRomWord(_ address: UInt16) -> UInt16 {
        if let board = board {
            let offset = Int((address - moduleAddressOffset) & 0xfffe)
            return (UInt16(board.readByte(offset)) << 8) | UInt16(board.readByte(offset + 1))
        }
        return getBankedWord(address: address, pool: rom)
    }
    
    /// The ROM bank at >6000, for bank-limited breakpoints.
    var currentRomBank: Int {
        return board?.currentRomBank ?? rom?.currentBank ?? 0
    }

    /// One ROM bank and no board: a write to ROM space changes nothing.
    var isUnbankedROM: Bool {
        return board == nil && (rom?.numBanks ?? 0) == 1
    }

    /// Whether GROM `address` is writable GRAM.
    func isGRAM(_ address: UInt16) -> Bool {
        return board?.isGRAM(address) ?? false
    }

    /// A write to ROM space: cartridge RAM or a bank switch, depending on the board.
    /// The banks selected, for Step Back; nil for a board with more state than its banks and RAM
    var undoPage: UInt64? {
        get {
            guard let board = board else { return UInt64(rom?.currentBank ?? 0) }
            guard board.hasOnlyPagesAndRAM else { return nil }
            return UInt64(board.romPage) | UInt64(board.ramPage) << 32
        }
        set {
            guard let page = newValue else { return }
            if let board = board {
                board.setRomPage(Int(page & 0xffffffff))
                board.ramPage = Int(page >> 32)
            } else {
                rom?.currentBank = Int(page)
            }
        }
    }

    func writeRomByte(_ address: UInt16, _ value: UInt8) {
        if let board = board {
            board.writeByte(Int(address - moduleAddressOffset), value)
            return
        }
        setCurrentBank(address: address, pool: rom)
    }
    
    /// CPU cycles the board spent on the last ROM-space write, such as loading an image from disk.
    func takeWaitCycles() -> Int {
        return board?.takeWaitCycles() ?? 0
    }
    
    /// `cruAddress` is a CRU bit number (R12 / 2). Returns nil when the cartridge doesn't decode it.
    func readCRUBit(_ cruAddress: UInt16) -> Bool? {
        return board?.readCRUBit(cruAddress)
    }
    
    func writeCRUBit(_ cruAddress: UInt16, _ bit: Bool) {
        board?.writeCRUBit(cruAddress, bit)
    }
    
    /// Power-on for the cartridge itself, when it's inserted (or its own reset button is pressed).
    func resetCartridge() {
        board?.resetCartridge()
    }
    
    /// Saves battery-backed cartridge RAM, if the module has any.
    func saveRAM() {
        board?.saveRAM()
    }
}


// MARK: - Module Explorer

extension Module {
    /// The cartridge's ROM, GROM and RAM areas. Call with the CPU lock held.
    func inspectionBanks() -> [CartridgeBank] {
        if (rom == nil), (grom == nil), let board = board {
            // The board's own array, so an unchanged list compares by identity (a Gigacart has 16384 banks or more)
            return board.inspectionBanks()
        }
        var banks: [CartridgeBank] = []
        if let rom = rom {
            banks += (0..<rom.numBanks).map { bank in
                CartridgeBank(storage: .moduleROM, offset: bank * Module.bankSize, size: Module.bankSize,
                              title: rom.numBanks > 1 ? "ROM bank \(bank)" : "ROM", address: 0x6000,
                              isGROM: false, isWritable: false)
            }
        }
        if let board = board {
            banks += board.inspectionBanks()
        }
        if let grom = grom {
            banks += (0..<grom.numBanks).map { bank in
                CartridgeBank(storage: .moduleGROM, offset: bank * Module.bankSize, size: Module.bankSize,
                              title: "GROM \(bank + 3)", address: 0x6000 + bank * Module.bankSize,
                              isGROM: true, isWritable: false)
            }
        }
        return banks
    }

    /// The banks selected in their windows. Call with the CPU lock held.
    func mappedBanks(in banks: [CartridgeBank]) -> [CartridgeBank] {
        // With a board, the module has no ROM of its own and its GROMs are never "mapped"
        if let mapped = board?.mappedBanks() {
            return mapped
        }
        return banks.filter { isMapped($0) }
    }

    /// The `currentRomBank` that selects a ROM bank; nil for ROM that's always there, and for GROM and RAM
    func romBankNumber(_ bank: CartridgeBank) -> Int? {
        switch bank.storage {
        case .moduleROM:  return (rom?.numBanks ?? 0) > 1 ? bank.offset / Module.bankSize : nil
        case .moduleGROM: return nil
        default:          return board?.romBankNumber(bank)
        }
    }

    /// Whether a banked area is the one selected in its window. Call with the CPU lock held.
    func isMapped(_ bank: CartridgeBank) -> Bool {
        switch bank.storage {
        case .moduleROM:
            guard let rom = rom, rom.numBanks > 1 else {
                return false
            }
            return bank.offset / Module.bankSize == rom.currentBank
        case .moduleGROM:
            return false
        default:
            return board?.isMapped(bank) ?? false
        }
    }

    /// Reads a bank's byte without side effects.
    func inspectByte(_ bank: CartridgeBank, _ index: Int) -> UInt8 {
        switch bank.storage {
        case .moduleROM:
            return rom?.pool.getByte(bank.offset + index) ?? 0
        case .moduleGROM:
            return grom?.pool.getByte(bank.offset + index) ?? 0
        default:
            return board?.inspectByte(bank, index) ?? 0
        }
    }

    /// Writes a RAM bank's byte without side effects. Call with the CPU lock held.
    func inspectWrite(_ bank: CartridgeBank, _ index: Int, _ value: UInt8) {
        if (bank.isWritable) {
            board?.inspectWrite(bank, index, value)
        }
    }

    /// The cartridge's paging state. Call with the CPU lock held.
    func inspectionStateRows() -> [ModuleInfoRow] {
        if let board = board {
            return board.inspectionStateRows()
        }
        guard let rom = rom, rom.numBanks > 1 else {
            return []
        }
        let inverted = rom.invertedBanks ? " (inverted: >6000 selects the last bank)" : ""
        return [ModuleInfoRow(label: "ROM bank", value: "\(rom.currentBank) of \(rom.numBanks)\(inverted)")]
    }
}


// MARK: - Saved state

extension Module {
    struct SavedState: Codable {
        var gromBank: Int?
        var romBank: Int?
        var board: CartridgeBoard.SavedState?
    }

    var savedState: SavedState {
        SavedState(gromBank: grom?.currentBank, romBank: rom?.currentBank, board: board?.savedState)
    }

    /// Put back onto the same cartridge, freshly inserted. Banks past this image's end are ignored.
    func restore(_ state: SavedState) {
        if let grom = grom, let bank = state.gromBank, bank >= 0, bank < grom.numBanks {
            grom.currentBank = bank
        }
        if let rom = rom, let bank = state.romBank, bank >= 0, bank < rom.numBanks {
            rom.currentBank = bank
        }
        if let board = board, let boardState = state.board {
            board.restore(boardState)
        }
    }
}
