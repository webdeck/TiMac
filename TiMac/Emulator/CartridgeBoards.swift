//
//  CartridgeBoards.swift
//  TiMac
//
//  Cartridge boards whose >6000->7FFF decode is more than address-latched ROM paging:
//  cartridge RAM, banks latched from the written data or through the CRU, and split ROM windows.
//  Each follows the matching board in MAME's ti99 gromport cartridges.cpp (Michael Zapf), except
//  BinRAMBoard, which follows the FinalGROM 99, and MiniwriterBoard, worked out from its ROM.
//

import Foundation


/// Cartridge RAM from an .rpk <ram> resource. Persistent (battery-backed) RAM is saved to `saveURL`.
struct CartridgeRAM {
    static let maxSize = 0x8000

    let length: Int
    let saveURL: URL?
}


class CartridgeBoard {
    // CRU bit numbers (R12 / 2) of the cartridge's CRU space, R12 = >0800
    static let cruBase: UInt16 = 0x0400

    let rom: MemoryPool?
    let ram: MemoryPool?
    private let ramInfo: CartridgeRAM?

    private let romMask: Int
    private(set) var romPage = 0
    var ramPage = 0
    /// The size of a ROM bank, as the board pages it.
    let bankSize: Int

    /// `rom` should already be a power of two in size (at least 8K), as MAME rounds it.
    init(rom: Data?, ram: CartridgeRAM?, bankSize: Int, maxBanks: Int) {
        self.bankSize = bankSize
        if let rom = rom {
            let pool = MemoryPool(capacity: max(rom.count, Module.bankSize), readOnly: true)
            rom.copyBytes(to: UnsafeMutableBufferPointer(rebasing: pool.bytes[0..<rom.count]), count: rom.count)
            self.rom = pool
            romMask = ((pool.capacity / bankSize) - 1) & (maxBanks - 1)
        } else {
            self.rom = nil
            romMask = 0
        }

        ramInfo = ram
        if let ram = ram {
            // Like MAME, always allocate the 32K maximum, so paging can't index past the end
            let pool = MemoryPool(capacity: CartridgeRAM.maxSize, readOnly: false)
            if let url = ram.saveURL, let saved = try? Data(contentsOf: url) {
                let count = min(saved.count, ram.length)
                saved.copyBytes(to: UnsafeMutableBufferPointer(rebasing: pool.bytes[0..<count]), count: count)
            }
            self.ram = pool
        } else {
            self.ram = nil
        }
    }

    /// A write or CRU bit changes nothing but `romPage`, `ramPage` and `ram`, which Step Back can undo
    var hasOnlyPagesAndRAM: Bool {
        self is Paged12kBoard || self is Paged7Board || self is PagedCRUBoard || self is MiniMemoryBoard || self is SuperSpaceBoard
    }

    func setRomPage(_ page: Int) {
        romPage = page & romMask
    }

    /// Reads ROM space; `offset` is the address minus >6000 (0->1FFF).
    func readByte(_ offset: Int) -> UInt8 {
        return 0
    }

    /// Writes ROM space; `offset` is the address minus >6000 (0->1FFF).
    func writeByte(_ offset: Int, _ value: UInt8) {
    }

    /// `bit` is a CRU bit number (R12 / 2). Returns nil when the board doesn't decode it.
    func readCRUBit(_ bit: UInt16) -> Bool? {
        return nil
    }

    func writeCRUBit(_ bit: UInt16, _ value: Bool) {
    }

    /// What bit 0-15 at R12 >0800 does, for the CRU Explorer's tooltips
    func cruBitName(_ bit: Int) -> String? {
        return nil
    }

    /// The GROM base (0-15, from address bits >003C of the GROM port) of the current GROM access.
    var gromBase = 0

    /// Whether the GROM address counts on across 8K boundaries at >6000 and up (UberGROM rollover).
    var gromRollover: Bool {
        return false
    }

    /// Reads GROM space at `address` (>6000->FFFF). Returns nil when the board doesn't decode GROM.
    func readGromByte(_ address: UInt16) -> UInt8? {
        return nil
    }

    /// A GROM data write at `address`, for boards with GRAM.
    func writeGromByte(_ address: UInt16, _ value: UInt8) {
    }

    /// Whether GROM `address` is writable GRAM.
    func isGRAM(_ address: UInt16) -> Bool {
        return false
    }

    /// The ROM bank at >6000, for bank-limited breakpoints.
    var currentRomBank: Int {
        return romPage
    }

    /// The cartridge's own power-on reset, for boards with more state than their RAM.
    func resetCartridge() {
    }

    /// Returns, and clears, CPU cycles spent on the last write (for boards that do slow work, like loading files).
    func takeWaitCycles() -> Int {
        return 0
    }

    /// The state a board keeps beyond its RAM and pages, for a saved state file; nil when none.
    func saveExtraState() -> Data? {
        return nil
    }

    /// Puts back `saveExtraState()`'s state, on the same board freshly inserted.
    func restoreExtraState(_ data: Data) {
    }

    /// Writes battery-backed RAM to its file. Does nothing for volatile RAM.
    func saveRAM() {
        guard let ram = ram, let info = ramInfo, let url = info.saveURL else {
            return
        }
        do {
            try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
            try Data(UnsafeBufferPointer(rebasing: ram.bytes[0..<info.length])).write(to: url, options: .atomic)
        } catch {
            print("CartridgeBoard: Unable to save cartridge RAM to \(url.path): \(error.localizedDescription)")
        }
    }

    // MARK: - Module Explorer

    /// The number of ROM banks in the image.
    var romBankCount: Int {
        return (rom?.capacity ?? 0) / bankSize
    }

    /// The RAM's size from the .rpk (the pool is always 32K).
    var ramLength: Int {
        return ram == nil ? 0 : (ramInfo?.length ?? 0)
    }

    /// The board's ROM banks at >6000, then its RAM. Boards with split windows override this.
    func inspectionBanks() -> [CartridgeBank] {
        let count = romBankCount
        var banks = (0..<count).map { bank in
            CartridgeBank(storage: .boardROM, offset: bank * bankSize, size: bankSize,
                          title: count > 1 ? "ROM bank \(bank)" : "ROM", address: 0x6000, isGROM: false, isWritable: false)
        }
        if (ramLength > 0) {
            banks.append(CartridgeBank(storage: .boardRAM, offset: 0, size: ramLength, title: "RAM",
                                       address: 0x6000, isGROM: false, isWritable: true))
        }
        return banks
    }

    /// Whether the bank is selected in its window. Call with the CPU lock held.
    func isMapped(_ bank: CartridgeBank) -> Bool {
        return bank.storage == .boardROM && romBankCount > 1 && (bank.offset / bankSize) == romPage
    }

    /// The `currentRomBank` that selects a ROM bank; nil for ROM that's always there, and for RAM
    func romBankNumber(_ bank: CartridgeBank) -> Int? {
        return bank.storage == .boardROM && !bank.isGROM && romBankCount > 1 ? bank.offset / bankSize : nil
    }

    /// The selected banks, for boards with too many to test one by one; nil to test each with `isMapped`.
    func mappedBanks() -> [CartridgeBank]? {
        return nil
    }

    /// Reads a bank's byte without side effects.
    func inspectByte(_ bank: CartridgeBank, _ index: Int) -> UInt8 {
        switch bank.storage {
        case .boardROM:
            return romByte(bank.offset + index)
        case .boardRAM:
            return ram?.getByte(bank.offset + index) ?? 0
        default:
            return 0
        }
    }

    /// Writes a RAM bank's byte, without side effects. Call with the CPU lock held.
    func inspectWrite(_ bank: CartridgeBank, _ index: Int, _ value: UInt8) {
        if (bank.storage == .boardRAM) {
            ram?.setByte(bank.offset + index, value)
        }
    }

    /// The board's paging state. Call with the CPU lock held.
    func inspectionStateRows() -> [ModuleInfoRow] {
        let count = romBankCount
        guard (count > 1) else {
            return []
        }
        return [ModuleInfoRow(label: "ROM bank", value: "\(romPage) of \(count)")]
    }

    fileprivate func romByte(_ index: Int) -> UInt8 {
        guard let rom = rom else {
            return 0
        }
        return rom.getByte(index)
    }
}


/// paged12k: a 4K ROM at >6000 and an 8K ROM paged as two 4K banks at >7000.
/// Writing to >6000 + 4n selects bank 0; >6002 + 4n selects bank 1.
/// The ROM image is 16K: ROM1 at 0000, ROM2 at 2000.
final class Paged12kBoard: CartridgeBoard {
    init(rom: Data?) {
        super.init(rom: rom, ram: nil, bankSize: 0x2000, maxBanks: 2)
    }

    override func readByte(_ offset: Int) -> UInt8 {
        if ((offset & 0x1000) == 0) {
            return romByte(offset & 0x0fff)
        }
        return romByte((offset & 0x0fff) | 0x2000 | (romPage << 12))
    }

    override func writeByte(_ offset: Int, _ value: UInt8) {
        setRomPage(offset >> 1)
    }

    override func inspectionBanks() -> [CartridgeBank] {
        return [
            CartridgeBank(storage: .boardROM, offset: 0, size: 0x1000, title: "ROM", address: 0x6000, isGROM: false, isWritable: false),
            CartridgeBank(storage: .boardROM, offset: 0x2000, size: 0x1000, title: "ROM bank 0", address: 0x7000, isGROM: false, isWritable: false),
            CartridgeBank(storage: .boardROM, offset: 0x3000, size: 0x1000, title: "ROM bank 1", address: 0x7000, isGROM: false, isWritable: false),
        ]
    }

    override func isMapped(_ bank: CartridgeBank) -> Bool {
        return bank.offset >= 0x2000 && ((bank.offset - 0x2000) >> 12) == romPage
    }

    override func romBankNumber(_ bank: CartridgeBank) -> Int? {
        return bank.offset >= 0x2000 ? (bank.offset - 0x2000) >> 12 : nil
    }

    override func inspectionStateRows() -> [ModuleInfoRow] {
        return [ModuleInfoRow(label: "ROM bank at >7000", value: "\(romPage) of 2")]
    }
}


/// minimem (Mini Memory): a 4K ROM at >6000 and 4K of battery-backed RAM at >7000.
final class MiniMemoryBoard: CartridgeBoard {
    init(rom: Data?, ram: CartridgeRAM?) {
        super.init(rom: rom, ram: ram, bankSize: 0x2000, maxBanks: 1)
    }

    override func readByte(_ offset: Int) -> UInt8 {
        if ((offset & 0x1000) == 0) {
            return romByte(offset & 0x0fff)
        }
        return ram?.getByte(offset & 0x0fff) ?? 0
    }

    override func writeByte(_ offset: Int, _ value: UInt8) {
        if ((offset & 0x1000) != 0) {
            ram?.setByte(offset & 0x0fff, value)
        }
    }

    override func inspectionBanks() -> [CartridgeBank] {
        var banks = [CartridgeBank(storage: .boardROM, offset: 0, size: 0x1000, title: "ROM", address: 0x6000,
                                   isGROM: false, isWritable: false)]
        if (ramLength > 0) {
            banks.append(CartridgeBank(storage: .boardRAM, offset: 0, size: min(ramLength, 0x1000), title: "RAM",
                                       address: 0x7000, isGROM: false, isWritable: true))
        }
        return banks
    }
}


/// super (SuperSpace II): up to 32K of RAM in four 8K banks at >6000, no ROM.
/// Setting CRU bit 1, 3, 5 or 7 at R12 = >0800 selects bank 0, 1, 2 or 3.
final class SuperSpaceBoard: CartridgeBoard {
    init(ram: CartridgeRAM?) {
        super.init(rom: nil, ram: ram, bankSize: 0x2000, maxBanks: 1)
    }

    override func readByte(_ offset: Int) -> UInt8 {
        return ram?.getByte((ramPage << 13) | (offset & 0x1fff)) ?? 0
    }

    override func writeByte(_ offset: Int, _ value: UInt8) {
        ram?.setByte((ramPage << 13) | (offset & 0x1fff), value)
    }

    override func readCRUBit(_ bit: UInt16) -> Bool? {
        guard ((bit & 0xfff8) == Self.cruBase) else {
            return nil
        }
        // Reads back the bank's select pattern: >02, >08, >20 or >80
        let pattern = 0x02 << (ramPage << 1)
        return ((pattern >> Int(bit & 0x0007)) & 1) != 0
    }

    override func cruBitName(_ bit: Int) -> String? {
        return (bit % 2 == 1 && bit < 8) ? "select RAM bank \(bit >> 1)" : nil
    }

    override func writeCRUBit(_ bit: UInt16, _ value: Bool) {
        let index = Int(bit & 0x0007)
        if ((bit & 0xfff8) == Self.cruBase && value && index > 0) {
            ramPage = (index - 1) >> 1
        }
    }

    private var ramBankCount: Int {
        return min(4, max(1, ramLength / 0x2000))
    }

    override func inspectionBanks() -> [CartridgeBank] {
        return (0..<ramBankCount).map { bank in
            CartridgeBank(storage: .boardRAM, offset: bank << 13, size: 0x2000, title: "RAM bank \(bank)",
                          address: 0x6000, isGROM: false, isWritable: true)
        }
    }

    override func isMapped(_ bank: CartridgeBank) -> Bool {
        return (bank.offset >> 13) == ramPage
    }

    override func inspectionStateRows() -> [ModuleInfoRow] {
        return [ModuleInfoRow(label: "RAM bank", value: "\(ramPage) of \(ramBankCount) (CRU >0800)")]
    }
}


/// mbx: up to 16K of ROM in 4K banks. >6000->6FFF always shows bank 0 and >7000->7FFF the
/// selected bank, chosen by writing its number to >6FFE (also decoded at >6FFF).
/// Optional 1K RAM at >6C00->6FFF overrides the ROM there, and also holds the bank number.
final class MBXBoard: CartridgeBoard {
    init(rom: Data?, ram: CartridgeRAM?) {
        super.init(rom: rom, ram: ram, bankSize: 0x1000, maxBanks: 4)
    }

    override func readByte(_ offset: Int) -> UInt8 {
        if let ram = ram, ((offset & 0x1c00) == 0x0c00) {
            return ram.getByte(offset & 0x03ff)
        }
        if ((offset & 0x1000) == 0) {
            return romByte(offset)
        }
        return romByte((offset & 0x0fff) | (romPage << 12))
    }

    override func writeByte(_ offset: Int, _ value: UInt8) {
        guard ((offset & 0x1c00) == 0x0c00) else {
            return
        }
        if ((offset & 0x0ffe) == 0x0ffe) {
            setRomPage(Int(value))
        }
        ram?.setByte(offset & 0x03ff, value)
    }

    override func inspectionBanks() -> [CartridgeBank] {
        var banks = fourKBanks(self)
        if (ramLength > 0) {
            banks.append(CartridgeBank(storage: .boardRAM, offset: 0, size: min(ramLength, 0x400), title: "RAM",
                                       address: 0x6c00, isGROM: false, isWritable: true))
        }
        return banks
    }

    override func isMapped(_ bank: CartridgeBank) -> Bool {
        return bank.storage == .boardROM && (bank.offset >> 12) == romPage
    }

    override func romBankNumber(_ bank: CartridgeBank) -> Int? {
        return fourKBankNumber(bank)
    }

    override func inspectionStateRows() -> [ModuleInfoRow] {
        return [ModuleInfoRow(label: "ROM bank at >7000", value: "\(romPage) of \(romBankCount)")]
    }
}


/// MBX and paged7 ROM: bank 0 is always at >6000, and any bank can be selected at >7000.
/// The bank at >6000 is always there
private func fourKBankNumber(_ bank: CartridgeBank) -> Int? {
    return bank.storage == .boardROM && bank.address == 0x7000 ? bank.offset >> 12 : nil
}

private func fourKBanks(_ board: CartridgeBoard) -> [CartridgeBank] {
    return (0..<board.romBankCount).map { bank in
        CartridgeBank(storage: .boardROM, offset: bank << 12, size: 0x1000, title: "ROM bank \(bank)",
                      address: bank == 0 ? 0x6000 : 0x7000, isGROM: false, isWritable: false)
    }
}


/// paged7: like mbx without RAM; writing to >7000, >7002, >7004 or >7006 selects the 4K bank at >7000.
final class Paged7Board: CartridgeBoard {
    init(rom: Data?) {
        super.init(rom: rom, ram: nil, bankSize: 0x1000, maxBanks: 4)
    }

    override func readByte(_ offset: Int) -> UInt8 {
        if ((offset & 0x1000) == 0) {
            return romByte(offset)
        }
        return romByte((offset & 0x0fff) | (romPage << 12))
    }

    override func writeByte(_ offset: Int, _ value: UInt8) {
        if ((offset & 0x1ff9) == 0x1000) {
            setRomPage(offset >> 1)
        }
    }

    override func inspectionBanks() -> [CartridgeBank] {
        return fourKBanks(self)
    }

    override func isMapped(_ bank: CartridgeBank) -> Bool {
        return (bank.offset >> 12) == romPage
    }

    override func romBankNumber(_ bank: CartridgeBank) -> Int? {
        return fourKBankNumber(bank)
    }

    override func inspectionStateRows() -> [ModuleInfoRow] {
        return [ModuleInfoRow(label: "ROM bank at >7000", value: "\(romPage) of \(romBankCount)")]
    }
}


/// Gigacart (Tursi's, github.com/tursilion/gigacart; gigacart-rom/-grom/-cpld from MAME PR 16092 by
/// Jon Guidry (hexbus), BSD-3-Clause; the behavior follows it, no code is ported):
/// 8K banks at >6000, numbered by the address of a ROM-space write (bits 0-11, (A3-A14))
/// and 1-8 low bits of the written byte above them. Both bytes of a word write latch the bank;
/// the TI writes the odd byte first, so the word's high byte wins. Images past the decoded range mirror.
/// The CPLD board (the only one released; Dragon's Lair) answers GROM reads at >8000->9FFF with the
/// last 256 bytes of its 128 MiB chip, whatever the ROM bank, so the console menu finds its boot program.
/// gigacart-grom's grom_socket is the MAME PR's own; no released cart has a separate GROM (Tursi).
final class GigacartBoard: CartridgeBoard {
    let dataBits: Int
    let initialBank: Int
    let hasBootGROM: Bool
    private var cachedBanks: [CartridgeBank]? = nil

    static func bankCount(dataBits: Int) -> Int {
        return 1 << (12 + dataBits)
    }

    init(rom: Data?, dataBits: Int, initialBank: Int, hasBootGROM: Bool) {
        self.dataBits = dataBits
        self.initialBank = initialBank
        self.hasBootGROM = hasBootGROM
        super.init(rom: rom, ram: nil, bankSize: Module.bankSize, maxBanks: Self.bankCount(dataBits: dataBits))
        setRomPage(initialBank)
    }

    override func readByte(_ offset: Int) -> UInt8 {
        return romByte((romPage << 13) | (offset & 0x1fff))
    }

    override func writeByte(_ offset: Int, _ value: UInt8) {
        let high = Int(value) & ((1 << dataBits) - 1)
        setRomPage((high << 12) | ((offset >> 1) & 0x0fff))
    }

    override func readGromByte(_ address: UInt16) -> UInt8? {
        guard hasBootGROM, let rom = rom else {
            return nil
        }
        // GROM 4 only (address bits 15-13 = 100). The real CPLD has no room for a GROM address
        // counter: the first address byte only sets a "matched" bit and only the second byte is
        // counted (8 bits, wrapping). Here the console's 16-bit counter decides, so it differs
        // only when reads count across >7FFF->8000 or >9FFF->A000, which no cartridge does (Tursi).
        guard ((address & 0xe000) == 0x8000) else {
            return nil
        }
        return rom.getByte(bootGROMOffset(rom) + Int(address & 0x00ff))
    }

    /// The CPLD reads its boot GROM from the top of the released 128 MiB chip; smaller images mirror.
    private func bootGROMOffset(_ rom: MemoryPool) -> Int {
        return (0x800_0000 - 256) % rom.capacity
    }

    override func resetCartridge() {
        setRomPage(initialBank)
    }

    override func inspectionBanks() -> [CartridgeBank] {
        // Up to a million banks: build the list once
        if let banks = cachedBanks {
            return banks
        }
        var banks = super.inspectionBanks()
        if hasBootGROM, let rom = rom {
            banks.append(CartridgeBank(storage: .boardROM, offset: bootGROMOffset(rom), size: 256,
                                       title: "Boot GROM (last 256 bytes)", address: 0x8000, isGROM: true, isWritable: false))
        }
        cachedBanks = banks
        return banks
    }

    override func isMapped(_ bank: CartridgeBank) -> Bool {
        return !bank.isGROM && super.isMapped(bank)
    }

    override func mappedBanks() -> [CartridgeBank]? {
        let banks = inspectionBanks()
        return (romBankCount > 1) ? [banks[romPage]] : []
    }

    override func inspectionStateRows() -> [ModuleInfoRow] {
        return [ModuleInfoRow(label: "ROM bank", value: String(format: ">%04X of %d", romPage, romBankCount)),
                ModuleInfoRow(label: "Bank data bits", value: "\(dataBits)")]
    }
}


/// A .bin image that asks for cartridge RAM, as the FinalGROM 99 runs it (basic.vhdl). RAM mode puts RAM at
/// >7000->7FFF, starting with the image's contents, in its own half-banks: >60xx selects the ROM's, >68xx the
/// RAM's. GRAM mode makes the GROMs writable. Unlike the card's, this RAM is saved to `saveURL`.
final class BinRAMBoard: CartridgeBoard {
    private static let gramStorage = CartridgeBank.Storage.boardData(0)
    private static let gramSize = 5 * Module.bankSize

    private let hasRAM: Bool
    private let saveURL: URL?
    private let bankMask: Int
    private let gramLength: Int     // Reads past the loaded GROMs aren't decoded
    private var memory: [UInt8]     // The ROM image, with RAM in the upper half of each bank
    private var gram: [UInt8]
    private var hasChanged = false

    /// `rom` should be a power of two in size, at least 8K.
    init(rom: Data, gram: Data?, hasRAM: Bool, saveURL: URL?) {
        self.hasRAM = hasRAM
        self.saveURL = saveURL
        bankMask = rom.count / Module.bankSize - 1
        memory = [UInt8](rom)
        gramLength = ((gram?.count ?? 0) + Module.bankSize - 1) / Module.bankSize * Module.bankSize
        self.gram = [UInt8](gram ?? Data()) + [UInt8](repeating: 0, count: gram.map { Self.gramSize - $0.count } ?? 0)
        super.init(rom: rom, ram: nil, bankSize: Module.bankSize, maxBanks: rom.count / Module.bankSize)
        if let url = saveURL, let saved = try? Data(contentsOf: url) {
            load(saved)
        }
    }

    override func readByte(_ offset: Int) -> UInt8 {
        let page = (hasRAM && (offset & 0x1000) != 0) ? ramPage : romPage
        return memory[(page << 13) | offset]
    }

    override func writeByte(_ offset: Int, _ value: UInt8) {
        // Banks latch on the first (odd) byte of the write; only A7-A1 count
        if ((offset & 0x0001) != 0) {
            let page = (offset >> 1) & 0x7f & bankMask
            if (!hasRAM || (offset & 0x1800) == 0) {
                setRomPage(page)
            } else if ((offset & 0x1800) == 0x0800) {
                ramPage = page
            }
        }
        if (hasRAM && (offset & 0x1000) != 0) {
            memory[(ramPage << 13) | offset] = value
            hasChanged = true
        }
    }

    override func readGromByte(_ address: UInt16) -> UInt8? {
        let offset = Int(address) - 0x6000
        return (0..<gramLength).contains(offset) ? gram[offset] : nil
    }

    override func writeGromByte(_ address: UInt16, _ value: UInt8) {
        if (isGRAM(address)) {
            gram[Int(address) - 0x6000] = value
            hasChanged = true
        }
    }

    override func isGRAM(_ address: UInt16) -> Bool {
        return !gram.isEmpty && address >= 0x6000
    }

    // MARK: - Saved RAM

    private var contents: Data { Data(memory) + Data(gram) }

    private func load(_ data: Data) {
        guard data.count == memory.count + gram.count else {
            return
        }
        memory = [UInt8](data.prefix(memory.count))
        gram = [UInt8](data.suffix(gram.count))
    }

    override func saveRAM() {
        guard hasChanged, let url = saveURL else {
            return
        }
        do {
            try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
            try contents.write(to: url, options: .atomic)
            hasChanged = false
        } catch {
            print("BinRAMBoard: Unable to save cartridge RAM to \(url.path): \(error.localizedDescription)")
        }
    }

    override func saveExtraState() -> Data? {
        return contents
    }

    override func restoreExtraState(_ data: Data) {
        load(data)
        ramPage &= bankMask
        hasChanged = true
    }

    // MARK: - Module Explorer

    override func inspectionBanks() -> [CartridgeBank] {
        var banks: [CartridgeBank] = []
        for bank in 0..<romBankCount {
            let number = romBankCount > 1 ? " bank \(bank)" : ""
            banks.append(CartridgeBank(storage: .boardROM, offset: bank * bankSize, size: hasRAM ? 0x1000 : bankSize,
                                       title: "ROM" + number, address: 0x6000, isGROM: false, isWritable: false))
            if (hasRAM) {
                banks.append(CartridgeBank(storage: .boardRAM, offset: bank * bankSize + 0x1000, size: 0x1000,
                                           title: "RAM" + number, address: 0x7000, isGROM: false, isWritable: true))
            }
        }
        for offset in stride(from: 0, to: gramLength, by: Module.bankSize) {
            banks.append(CartridgeBank(storage: Self.gramStorage, offset: offset, size: Module.bankSize,
                                       title: "GRAM \(offset / Module.bankSize + 3)", address: 0x6000 + offset,
                                       isGROM: true, isWritable: true))
        }
        return banks
    }

    override func isMapped(_ bank: CartridgeBank) -> Bool {
        if (bank.storage == .boardRAM) {
            return romBankCount > 1 && bank.offset / bankSize == ramPage
        }
        return super.isMapped(bank)
    }

    override func inspectByte(_ bank: CartridgeBank, _ index: Int) -> UInt8 {
        return bank.storage == Self.gramStorage ? gram[bank.offset + index] : memory[bank.offset + index]
    }

    override func inspectWrite(_ bank: CartridgeBank, _ index: Int, _ value: UInt8) {
        if (bank.storage == Self.gramStorage) {
            gram[bank.offset + index] = value
        } else if (bank.storage == .boardRAM) {
            memory[bank.offset + index] = value
        } else {
            return
        }
        hasChanged = true
    }

    override func inspectionStateRows() -> [ModuleInfoRow] {
        var rows = super.inspectionStateRows()
        if (hasRAM && romBankCount > 1) {
            rows.append(ModuleInfoRow(label: "RAM bank", value: "\(ramPage) of \(romBankCount)"))
        }
        return rows
    }
}


/// DataBioTics' Miniwriter: an 8K ROM and, on the III+, a parallel port to a printer. The Miniwriter II has the
/// same software without the port, which it notices by reading the ROM's >FAFA at >7FFC. So the port shows
/// only while it's connected to something; otherwise this is a Miniwriter II. Not in MAME (docs/cartridges.md).
final class MiniwriterBoard: CartridgeBoard {
    /// MOV @>7FFC,R0 / CI R0,>FAFA: the software's test for the port, in every version
    private static let portTest = Data([0xc0, 0x20, 0x7f, 0xfc, 0x02, 0x80, 0xfa, 0xfa])
    private static let statusOffset = 0x1ffc
    private static let dataOffset = 0x1ffe

    private var lastByte: UInt8?
    private var hasPort: Bool { SerialPorts.miniwriter.isConnected }

    /// nil for any other cartridge
    init?(image: Data) {
        guard image.count == Module.bankSize, image.range(of: Self.portTest) != nil else { return nil }
        super.init(rom: image, ram: nil, bankSize: Module.bankSize, maxBanks: 1)
    }

    override func readByte(_ offset: Int) -> UInt8 {
        // Bit 7 (the lowest) is the printer's busy line; the other bits aren't known. Bytes queue on the Mac, so it's never busy
        return offset == Self.statusOffset && hasPort ? 0 : romByte(offset)
    }

    override func writeByte(_ offset: Int, _ value: UInt8) {
        if (offset == Self.dataOffset && hasPort) {
            lastByte = value
            SerialPorts.miniwriter.transmit(value)
        }
    }

    /// Call with the CPU lock held.
    var portRows: [ModuleInfoRow] {
        return [ModuleInfoRow(label: "Parallel port", value: hasPort ? "connected, status >\(readByte(Self.statusOffset).hex()) at >7FFC" : "not connected"),
                ModuleInfoRow(label: "Last byte sent", value: lastByte.map { ">\($0.hex())" } ?? "none")]
    }

    override func inspectionStateRows() -> [ModuleInfoRow] {
        return portRows
    }
}


/// pagedcru: a 16K, 32K or 64K ROM in 8K banks at >6000, selected through the CRU:
/// setting bit 1, 3, 5, ... 15 at R12 = >0800 selects bank 0, 1, 2, ... 7. Memory writes do nothing.
final class PagedCRUBoard: CartridgeBoard {
    init(rom: Data?) {
        super.init(rom: rom, ram: nil, bankSize: 0x2000, maxBanks: 8)
    }

    override func readByte(_ offset: Int) -> UInt8 {
        return romByte((romPage << 13) | (offset & 0x1fff))
    }

    // The board decodes R12 = >0800->0FFF, repeating every 16 bits
    private func isBoardBit(_ bit: UInt16) -> Bool {
        return (bit & 0xfc00) == Self.cruBase
    }

    override func readCRUBit(_ bit: UInt16) -> Bool? {
        guard isBoardBit(bit) else {
            return nil
        }
        // The selected bank's bit reads back as set
        return Int(bit & 0x000f) == (romPage << 1) + 1
    }

    override func cruBitName(_ bit: Int) -> String? {
        return (bit % 2 == 1) ? "select ROM bank \(bit >> 1)" : nil
    }

    override func writeCRUBit(_ bit: UInt16, _ value: Bool) {
        let index = Int(bit & 0x000f)
        if (isBoardBit(bit) && value && index > 0) {
            setRomPage((index - 1) >> 1)
        }
    }
}


// MARK: - Saved state

extension CartridgeBoard {
    struct SavedState: Codable {
        var ram: Data?
        var romPage: Int
        var ramPage: Int
        var gromBase: Int
        /// A board's own state (`saveExtraState()`)
        var extra: Data?
    }

    var savedState: SavedState {
        SavedState(ram: ram.map { Data(UnsafeBufferPointer($0.bytes)) }, romPage: romPage, ramPage: ramPage,
                   gromBase: gromBase, extra: saveExtraState())
    }

    func restore(_ state: SavedState) {
        if let ram = ram, let data = state.ram {
            let count = min(data.count, ram.capacity)
            data.copyBytes(to: UnsafeMutableBufferPointer(rebasing: ram.bytes[0..<count]), count: count)
        }
        setRomPage(state.romPage)
        ramPage = state.ramPage
        gromBase = state.gromBase
        if let extra = state.extra {
            restoreExtraState(extra)
        }
    }
}
