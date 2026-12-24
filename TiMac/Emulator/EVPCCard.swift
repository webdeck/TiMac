//
//  EVPCCard.swift
//  TiMac
//
//  SNUG's Enhanced Video Processor Card, CRU >1400: a V9938 in place of the console's VDP, a 64K DSR
//  (ti99_evpc.zip) in eight pages, 256 bytes of NOVRAM at >5F00 and a palette chip at >5FF0. Ported
//  from MAME's devices/bus/ti99/peb/evpc.cpp (LGPL-2.1+, Michael Zapf). See docs/console-vdp.md.
//
//  The V9938 and the sound chip it gives a home to are the emulator's own (`VDP`, `TMS9919Sound`), so
//  the card is part of the consoles that have it (`ConsoleModel.hasEVPC`).
//

import Foundation


final class EVPCCard: DSRMemoryPool {
    static let cruBase: UInt16 = 0x1400
    /// The DIP switches, which the DSR uses unless the last one tells it to use the NOVRAM
    static let isNTSCKey = "EVPCNTSC", germanKey = "EVPCGerman", unshiftedKey = "EVPCUnshifted", usesNOVRAMKey = "EVPCUseNOVRAM"

    private static let romSize = 0x10000
    private static let novramSize = 0x100

    /// The palette chip for 256-color modes. As in MAME, its colors aren't shown.
    struct Palette: Codable {
        var colors = [UInt8](repeating: 0, count: 0x300)
        var readIndex: UInt8 = 0, writeIndex: UInt8 = 0, mask: UInt8 = 0
        var part = 0
        var isReading = false
    }

    struct SavedState: Codable {
        var novram: [UInt8]
        var page: Int
        var isRAMOn: Bool
        var palette: Palette
    }

    private var rom = [UInt8](repeating: 0xff, count: romSize)
    private var s = SavedState(novram: [UInt8](repeating: 0, count: novramSize), page: 0, isRAMOn: false, palette: Palette())
    private let file = CardFile(folder: "EVPC", name: "evpc.nvram")

    init() {
        super.init(cruAddress: Self.cruBase / 2)
        isEnabled = false
    }

    /// Inside a system reset's `prepare`
    func configure() {
        rom = [UInt8](repeating: 0xff, count: Self.romSize)
        if let data = BIOSStore.shared.data(.evpcDSR) {
            rom.replaceSubrange(0..<min(data.count, Self.romSize), with: data.prefix(Self.romSize))
        }
        file.loadOnce { [self] in if ($0.count == Self.novramSize) { s.novram = Array($0) } }
    }

    override func resetCard() {
        s.page = 0
        s.isRAMOn = false
    }

    override func disable() { saveNow() }

    func saveNow() {
        file.saveNow { [self] in Data(s.novram) }
    }

    var savedState: SavedState { s }

    func restore(_ state: SavedState) {
        guard state.novram.count == Self.novramSize, state.palette.colors.count == 0x300, (0..<8).contains(state.page),
              (0..<3).contains(state.palette.part) else { return }
        s = state
        file.modified { [self] in saveNow() }
    }


    // MARK: CRU

    override func cruBitName(_ bit: Int) -> String? {
        switch bit & 15 {
        case 0: return "card on; read: DIP 1 (50 or 60 Hz)"
        case 1: return "DSR page bit 0"
        case 2: return "read: DIP 3 (character set)"
        case 3: return "NOVRAM at >5F00; read: DIP 4 (VDP RAM shift)"
        case 4: return "DSR page bit 2"
        case 5: return "DSR page bit 1"
        case 7: return "read: DIP 8 (configuration from the NOVRAM)"
        default: return nil
        }
    }

    /// A switch that's on reads 0
    override func readCRUBit(_ cruAddress: UInt16) -> Bool? {
        let defaults = UserDefaults.standard
        switch cruAddress & 7 {
        case 0: return !defaults.bool(forKey: Self.isNTSCKey)
        case 2: return !defaults.bool(forKey: Self.germanKey)
        case 3: return !defaults.bool(forKey: Self.unshiftedKey)
        case 7: return !defaults.bool(forKey: Self.usesNOVRAMKey)
        default: return true
        }
    }

    override func writeCRUBit(_ cruAddress: UInt16, _ value: Bool) {
        func setPage(_ bit: Int) { s.page = value ? s.page | bit : s.page & ~bit }
        switch cruAddress & 15 {
        case 1: setPage(1)
        case 3: s.isRAMOn = value
        case 4: setPage(4)
        case 5: setPage(2)
        default: break
        }
    }


    // MARK: Memory

    override var dsrImageSize: Int { Self.romSize + Self.novramSize }
    override func dsrImageByte(_ offset: Int) -> UInt8 {
        offset < Self.romSize ? rom[offset] : s.novram[offset & 0xff]
    }
    override func setDSRImageByte(_ offset: Int, _ value: UInt8) {
        guard offset >= Self.romSize else { return }
        s.novram[offset & 0xff] = value
        file.modified { [self] in saveNow() }
    }

    private func isPalette(_ address: UInt16) -> Bool { address & 0x1ff0 == 0x1ff0 }
    private func isNOVRAM(_ address: UInt16) -> Bool { s.isRAMOn && address & 0x1f00 == 0x1f00 }

    override func isWritable(_ address: UInt16) -> Bool { isPalette(address) || isNOVRAM(address) }

    /// ROM from 0, the NOVRAM at >10000
    override func heatOffset(_ address: UInt16) -> Int? {
        if (isPalette(address)) { return nil }
        return isNOVRAM(address) ? Self.romSize + Int(address & 0xff) : s.page << 13 | Int(address & 0x1fff)
    }

    private func readByte(_ address: UInt16, sideEffects: Bool) -> UInt8 {
        guard isPalette(address) else {
            return isNOVRAM(address) ? s.novram[Int(address & 0xff)] : rom[s.page << 13 | Int(address & 0x1fff)]
        }
        switch address & 0x0f {
        case 0: return s.palette.writeIndex
        case 2:
            guard s.palette.isReading else { return 0 }
            let value = s.palette.colors[Int(s.palette.readIndex) * 3 + s.palette.part]
            if (sideEffects) { nextPart(\.readIndex) }
            return value
        case 4: return s.palette.mask
        case 6: return s.palette.isReading ? 0 : 3
        default: return 0
        }
    }

    /// Red, green, blue, then the next color
    private func nextPart(_ index: WritableKeyPath<Palette, UInt8>) {
        s.palette.part += 1
        if (s.palette.part == 3) {
            s.palette.part = 0
            s.palette[keyPath: index] &+= 1
        }
    }

    private func writeByte(_ address: UInt16, _ value: UInt8) {
        guard isPalette(address) else {
            guard isNOVRAM(address), s.novram[Int(address & 0xff)] != value else { return }
            s.novram[Int(address & 0xff)] = value
            file.modified { [self] in saveNow() }
            return
        }
        switch address & 0x0f {
        case 0x08:
            s.palette.writeIndex = value
            s.palette.part = 0
            s.palette.isReading = false
        case 0x0a:
            guard !s.palette.isReading else { return }
            s.palette.colors[Int(s.palette.writeIndex) * 3 + s.palette.part] = value
            nextPart(\.writeIndex)
        case 0x0c:
            s.palette.mask = value
        case 0x0e:
            s.palette.readIndex = value
            s.palette.part = 0
            s.palette.isReading = true
        default:
            break
        }
    }

    override func getByte(_ address: UInt16) -> UInt8 { readByte(address, sideEffects: true) }

    override func getWord(_ address: UInt16) -> UInt16 {
        let addr = address & 0x1ffe
        let lsb = UInt16(readByte(addr | 1, sideEffects: true))
        return UInt16(readByte(addr, sideEffects: true)) << 8 | lsb
    }

    override func peekWord(_ address: UInt16) -> UInt16 {
        let addr = address & 0x1ffe
        return UInt16(readByte(addr, sideEffects: false)) << 8 | UInt16(readByte(addr | 1, sideEffects: false))
    }

    override func setByte(_ address: UInt16, _ value: UInt8) { writeByte(address, value) }

    override func setWord(_ address: UInt16, _ value: UInt16) {
        let addr = address & 0x1ffe
        writeByte(addr | 1, UInt8(value & 0x00ff))
        writeByte(addr, UInt8(value >> 8))
    }
}
