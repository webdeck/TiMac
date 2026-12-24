//
//  HSGPLCard.swift
//  TiMac
//
//  SNUG's High-Speed GPL card, ported from MAME's src/devices/bus/ti99/peb/hsgpl.cpp (LGPL-2.1+,
//  copyright Raphael Nabet, Michael Zapf). See docs/memory-cards.md.
//

import Foundation

/// 16 banks of GROM and of cartridge ROM and the DSR in flash, two banks of GRAM and cartridge RAM.
/// It answers the GROM ports from >0000 on, in place of the console's GROMs, so without a console's
/// GROMs in its flash the console doesn't start; the Flash position of its switch turns that off.
final class HSGPLCard: DSRMemoryPool, RAMBOCard, GROMPortCard {
    static let cruBase: UInt16 = 0x1b00
    static let enabledKey = "HSGPLEnabled"
    static let flashModeKey = "HSGPLFlashMode"
    /// MAME's names for the chips
    static let chipNames = ["u9_dsr", "u4_grom", "u1_grom", "u6_rom6"]
    private static let dsr = 0, gromB = 1, gromA = 2, rom6 = 3

    static var isInFlashMode: Bool { UserDefaults.standard.object(forKey: flashModeKey) as? Bool ?? true }

    private let chips = chipNames.map { _ in AT29C040A() }
    private var gram = [UInt8](repeating: 0, count: 0x20000)
    private var ram6 = [UInt8](repeating: 0, count: 0x20000)
    private let files = chipNames.map { CardFile(folder: "HSGPL", name: $0) }

    struct Latches: Codable {
        /// CRU bits 0-15; bit 9 (card on) is set at reset
        var cru: UInt16 = 1 << 9
        var port = 0
        /// The cartridge ROM's or RAM's 8K
        var bank = 0
        /// 0-15 GROM and ROM, 16-17 GRAM and RAM
        var moduleBank = 0
        var gromAddress: UInt16 = 0
        var isWritingLow = false, isReadingLow = false
    }
    private var s = Latches()
    private(set) var isFlashMode = true

    init() {
        super.init(cruAddress: Self.cruBase / 2)
        isEnabled = false
    }

    /// Inside a system reset's `prepare`
    func configure(isEnabled: Bool) {
        isFlashMode = Self.isInFlashMode && !Console.current.isSGCPU     // it has no other GROMs
        guard isEnabled else { return }
        for (chip, file) in zip(chips, files) {
            file.loadOnce {
                if (chip.load($0)) { _ = chip.takeFile() }
            }
        }
    }

    /// The setup the SGCPU was sold with: GROMs 0-2 in every bank, as the console's own answer at every GROM
    /// base (the menu looks for GROM 0 at each). Only blank GROMs are filled.
    func installConsoleGROMs(_ groms: [BIOSStore.ROM]) {
        for (i, rom) in groms.enumerated() {
            guard let data = BIOSStore.shared.data(rom) else { continue }
            for chip in [Self.gromA, Self.gromB] {
                for bank in 0..<8 {
                    chips[chip].fillBlank(bank << 16 | i << 13, count: 0x2000, with: data)
                }
            }
        }
    }

    override func resetCard() { s = Latches() }
    override func disable() { saveNow() }

    // MARK: CRU

    private func q(_ bit: Int) -> Bool { s.cru & (1 << bit) != 0 }
    private var isGRAMOn: Bool { q(1) }
    private var isBankingInhibited: Bool { q(2) }
    private var isCardOn: Bool { q(9) }
    private var isWritingOn: Bool { q(10) }
    private var isMBXOn: Bool { q(14) }

    override func writeCRUBit(_ cruAddress: UInt16, _ bit: Bool) {
        let number = Int(cruAddress & 15)
        s.cru = bit ? s.cru | (1 << number) : s.cru & ~(1 << number)
    }

    /// The SuperCart's bank bits at >0800, which the card answers in the cartridge's place
    func writeSuperCartBit(_ cruAddress: UInt16, _ bit: Bool) {
        guard isEnabled, q(11), bit, cruAddress & 0x7ff8 == 0x0400, cruAddress != 0x0400 else { return }
        UndoLog.shared.touched(.card)
        s.bank = (Int(cruAddress - 0x0401) >> 1) & 3
    }

    override func cruBitName(_ bit: Int) -> String? {
        switch bit & 15 {
        case 0: return "DSR at >4000"
        case 1: return "GRAM in GROM banks 0 and 1"
        case 2: return "bank switching off"
        case 3...8: return "DSR page bit \((bit & 15) - 3)"
        case 9: return "card on"
        case 10: return "writing on"
        case 11: return "SuperCart banking"
        case 12: return "LED"
        case 14: return "MBX banking"
        case 15: return "RAM at >6000 in banks 0 and 1"
        default: return nil
        }
    }

    // MARK: DSR

    override func getByte(_ address: UInt16) -> UInt8 {
        chips[Self.dsr].read(Int(address & 0x1fff) | Int((s.cru >> 3) & 0x3f) << 13)
    }
    override func setByte(_ address: UInt16, _ value: UInt8) {}
    override func getWord(_ address: UInt16) -> UInt16 {
        let a = address & 0xfffe
        return UInt16(getByte(a)) << 8 | UInt16(getByte(a + 1))
    }
    override func setWord(_ address: UInt16, _ value: UInt16) {}

    // MARK: Cartridge space

    var isRAMBOMapped: Bool { isEnabled && isCardOn && !isFlashMode }

    func ramboRead(_ address: UInt16) -> UInt8? {
        guard isRAMBOMapped else { return nil }
        let offset = Int(address & 0x1fff) | s.bank << 13
        if (s.moduleBank < 16) {
            // As MAME, which takes the bank from the port last read; the DSR and ROM ports leave the module's alone
            return chips[Self.rom6].read(offset | s.port << 15)
        }
        return ram6[offset | (s.moduleBank & 1) << 15]
    }

    func ramboWrite(_ address: UInt16, _ value: UInt8) {
        guard isRAMBOMapped else { return }
        UndoLog.shared.touched(.card)
        if (!isBankingInhibited && s.moduleBank < 16) {
            if (address & 1 == 0) { s.bank = Int(address >> 1) & 3 }
            return
        }
        if (isMBXOn && address == 0x6ffe) {
            s.bank = Int(value & 3)
            return
        }
        guard isWritingOn || (isMBXOn && address & 0xfc00 == 0x6c00) else { return }
        let offset = Int(address & 0x1fff) | s.bank << 13
        if (s.moduleBank < 2 && q(15)) {
            ram6[offset | s.moduleBank << 15] = value
        } else if (s.moduleBank >= 16) {
            ram6[offset | (s.moduleBank - 16) << 15] = value
        }
    }

    // MARK: GROM ports

    /// What a data port's address reaches, and the module bank it selects
    private enum Target { case flash(Int, Int), gram(Int), ram6(Int) }

    private func target(port: Int) -> (target: Target, moduleBank: Int?)? {
        let offset = Int(s.gromAddress) | (port & 7) << 16
        switch port {
        case 0, 1:    return isGRAMOn ? (.gram(offset), port + 16) : (.flash(Self.gromA, offset), port)
        case 0..<8:   return (.flash(Self.gromA, offset), port)
        case 8..<16:  return (.flash(Self.gromB, offset), port)
        case 16..<24: return (.flash(Self.dsr, offset), nil)
        case 24..<32: return (.flash(Self.rom6, offset), nil)
        case 32, 33:  return (.gram(offset), port - 16)
        case 48, 49:  return (.ram6(offset), nil)
        default:      return nil
        }
    }

    func gromPortRead(_ address: UInt16) -> UInt8? {
        guard isEnabled else { return nil }
        UndoLog.shared.touched(.card)
        if (address & 2 != 0) {
            // As a GROM's, one ahead of the byte to be read; here whether the card is on or not
            s.isWritingLow = false
            defer { s.isReadingLow.toggle() }
            let next = s.gromAddress &+ 1
            return s.isReadingLow ? UInt8(next & 0xff) : UInt8(next >> 8)
        }
        let port = Int(address >> 2) & 0xff
        s.port = port
        defer { step() }
        guard isCardOn || s.gromAddress < 0x6000, let (target, moduleBank) = target(port: port) else { return nil }
        switch target {
        case .flash(let chip, let offset):
            // Flash mode leaves the console its own GROMs
            if (chip == Self.gromA && isFlashMode) { return nil }
            if let bank = moduleBank { s.moduleBank = bank }
            return chips[chip].read(offset)
        case .gram(let offset):
            if let bank = moduleBank { s.moduleBank = bank }
            return gram[offset]
        case .ram6(let offset):
            return ram6[offset]
        }
    }

    func gromPortWrite(_ address: UInt16, _ value: UInt8) {
        guard isEnabled else { return }
        UndoLog.shared.touched(.card)
        if (address & 2 != 0) {
            s.isReadingLow = false
            s.gromAddress = s.isWritingLow ? (s.gromAddress & 0xff00) | UInt16(value) : UInt16(value) << 8 | (s.gromAddress & 0xff)
            s.isWritingLow.toggle()
            return
        }
        let port = Int(address >> 2) & 0xff
        s.port = port
        defer { step() }
        guard isCardOn || s.gromAddress < 0x6000, isWritingOn, let (target, moduleBank) = target(port: port) else { return }
        if let bank = moduleBank { s.moduleBank = bank }
        switch target {
        case .flash(let chip, let offset): chips[chip].write(offset, value)
        case .gram(let offset): gram[offset] = value
        case .ram6(let offset): ram6[offset] = value
        }
    }

    private func step() {
        s.gromAddress &+= 1
        s.isReadingLow = false
        s.isWritingLow = false
    }

    func advance(cycles: Int) {
        for (chip, file) in zip(chips, files) where chip.state.timer > 0 {
            chip.advance(cycles: cycles)
            if (chip.isModified) { file.modified { [self] in saveNow() } }
        }
    }

    // MARK: Files (MAME's nvram layout, one a chip)

    func saveNow() {
        for (chip, file) in zip(chips, files) { file.saveNow { chip.takeFile() } }
    }

    /// A chip's image: 512K, or with MAME's two bytes before it. CPU lock held.
    func load(chip name: String, _ data: Data) -> Bool {
        guard let index = Self.chipNames.firstIndex(of: name), chips[index].load(data) else { return false }
        files[index].loadOnce { _ in }      // this replaces it
        files[index].modified { [self] in saveNow() }
        return true
    }

    /// For the MCP tool: a chip's bytes
    func peek(chip name: String, _ address: Int, _ count: Int) -> [UInt8]? {
        Self.chipNames.firstIndex(of: name).map { i in (0..<count).map { chips[i].peek(address + $0) } }
    }

    var statusText: String {
        String(format: "HSGPL at CRU >%04X, switch at %@: card %@, DSR %@ page %d, module bank %d, 8K %d, writing %@, GRAM %@, GROM address >%04X",
               Int(Self.cruBase), isFlashMode ? "Flash" : "Normal", isCardOn ? "on" : "off", q(0) ? "on" : "off", Int((s.cru >> 3) & 0x3f),
               s.moduleBank, s.bank, isWritingOn ? "on" : "off", isGRAMOn ? "on" : "off", Int(s.gromAddress))
            + "\n" + zip(Self.chipNames, chips).map { name, chip in
                "\(name): \(chip.memory.lazy.filter { $0 != 0xff }.count) bytes used" + (chip.state.isIdentifying ? ", identifying" : "")
            }.joined(separator: ", ")
    }

    /// The flash stays in its files
    struct SavedState: Codable {
        var latches: Latches
        var gram: Data
        var ram6: Data
        var chips: [AT29C040A.State]
    }
    var savedState: SavedState {
        SavedState(latches: s, gram: Data(gram), ram6: Data(ram6), chips: chips.map(\.state))
    }
    func restore(_ state: SavedState) {
        guard state.gram.count == gram.count, state.ram6.count == ram6.count, state.chips.count == chips.count else { return }
        s = state.latches
        gram = [UInt8](state.gram)
        ram6 = [UInt8](state.ram6)
        for (chip, saved) in zip(chips, state.chips) where saved.buffer.count == 256 { chip.state = saved }
    }
}
