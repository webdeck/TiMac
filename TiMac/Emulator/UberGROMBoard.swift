//
//  UberGROMBoard.swift
//  TiMac
//
//  Tursi's UberGROM: https://harmlesslion.com/software/ubergrom/
//  An AVR that simulates GROMs at >6000->FFFF on all 16 GROM bases, with 120K of
//  reprogrammable flash GROM, 15K of GRAM, a 4K configuration EEPROM, and GPIO/ADC/UART/timer registers.
//  Behavior follows the firmware (github.com/tursilion/ubergrom) and Classic99's addons/ubergrom.cpp.
//  As in Classic99, GPIO, ADC and UART are stubs and the timer counts real time. The firmware's
//  space-bar boot override (built-in EasyBug and E/A loader) isn't emulated.
//  The board's optional ROM socket (U2, up to 512K) is paged at >6000 like paged378: a write to
//  >6000 + 2n selects 8K bank n.
//  Used with permission from Tursi.
//

import Foundation


final class UberGROMBoard: CartridgeBoard {
    static let flashSize = 0x20000         // 128K: 120K of GROM pages, then the AVR's own 8K
    static let gromPages = 15
    static let eepromSize = 0x1000
    static let ramSize = 15 * 1024

    // Device types, the high nibble of a block's configuration byte
    private static let typeRAM = 0, typeGROM = 1, typeEEPROM = 2, typeGPIO = 3
    private static let typeADC = 4, typeUART = 5, typeFlash = 6, typeTimer = 7
    private static let typeNames = ["RAM", "GROM", "EEPROM", "GPIO", "ADC", "UART", "Flash", "Timer"]

    private var flash: [UInt8]
    private var eeprom: [UInt8]
    private var gram = [UInt8](repeating: 0, count: UberGROMBoard.ramSize)
    private let flashURL: URL?
    private let eepromURL: URL?
    private var flashChanged = false
    private var eepromChanged = false

    // Flash programming registers (type 6): >000->0FF buffer, >100 subpage, >101 command, >103 result, >104 block
    private var flashBuffer = [UInt8](repeating: 0xff, count: 256)
    private var flashSubpage: UInt8 = 0
    private var flashCommand: UInt8 = 0
    private var flashResult: UInt8 = 0
    private var flashBlock: UInt8 = 0

    /// EEPROM writes unlock after >55, >AA, >5A are written to >FFFF; 3 means unlocked.
    private var eepromUnlockStep = 0
    private var timerMSB: UInt8 = 0
    private var uartRegisters: [UInt8] = [0, 0, 0]
    private var gpioDirection: UInt8 = 0
    private var gpioOutput: UInt8 = 0

    static let maxRomBanks = 64

    /// Uses the saved flash and EEPROM (at `flashURL`, `eepromURL`) over the .rpk's images when they exist.
    /// `rom` (U2) should already be padded to a power of two, at least 8K.
    init(flash flashImage: Data, eeprom eepromImage: Data?, rom: Data?, flashURL: URL?, eepromURL: URL?) {
        self.flashURL = flashURL
        self.eepromURL = eepromURL
        flash = Self.image(flashURL.flatMap { try? Data(contentsOf: $0) } ?? flashImage, size: Self.flashSize)
        eeprom = Self.image(eepromURL.flatMap { try? Data(contentsOf: $0) } ?? eepromImage ?? Data(), size: Self.eepromSize)
        super.init(rom: rom, ram: nil, bankSize: 0x2000, maxBanks: Self.maxRomBanks)
        powerUp()
    }

    private static func image(_ data: Data, size: Int) -> [UInt8] {
        var bytes = [UInt8](data.prefix(size))
        bytes.append(contentsOf: [UInt8](repeating: 0xff, count: size - bytes.count))
        return bytes
    }

    /// The AVR's power-up. It never sees the console's reset, so only insertion runs this.
    private func powerUp() {
        if (eeprom.allSatisfy { $0 == 0xff }) {
            // Firmware defaults: no bases, >6000 is GROM page 1, >8000 is GROM page 2
            eeprom[0] = 0x00; eeprom[1] = 0xff
            eeprom[5] = 0x11; eeprom[0x0d] = ~0x11
            eeprom[6] = 0x12; eeprom[0x0e] = ~0x12
            eepromChanged = true
        }
        gram = [UInt8](repeating: 0, count: Self.ramSize)
        flashBuffer = [UInt8](repeating: 0xff, count: 256)
        flashSubpage = 0; flashCommand = 0; flashResult = 0; flashBlock = 0
        eepromUnlockStep = 0
        timerMSB = 0
        uartRegisters = [0, 0, 0]
        gpioDirection = 0; gpioOutput = 0
    }

    override func resetCartridge() {
        powerUp()
        setRomPage(0)
    }

    override func saveExtraState() -> Data? {
        return encodeExtraState()
    }

    override func restoreExtraState(_ data: Data) {
        decodeExtraState(data)
    }

    override func readByte(_ offset: Int) -> UInt8 {
        return rom?.getByte((romPage << 13) | (offset & 0x1fff)) ?? 0
    }

    override func writeByte(_ offset: Int, _ value: UInt8) {
        setRomPage(offset >> 1)
    }

    /// EEPROM byte 0, when byte 1 confirms it; otherwise 0.
    private var globalConfig: UInt8 {
        return eeprom[1] == ~eeprom[0] ? eeprom[0] : 0
    }

    override var gromRollover: Bool {
        return (globalConfig & 0x04) != 0
    }

    /// The device answering at `address` on `base`: its type, page and offset; nil when nothing answers.
    private func device(_ address: UInt16, base: Int) -> (type: Int, page: Int, offset: Int)? {
        if (base == 15 && address >= 0xf800) {
            return (Self.typeEEPROM, 0, Int(address - 0xf800))
        }
        guard (address >= 0x6000) else {
            return nil
        }
        let index = ((globalConfig & 0x01) != 0 ? base << 4 : 0) + Int(address >> 13) + 2
        let config = eeprom[index]
        guard (eeprom[index + 8] == ~config) else {
            return nil
        }
        return (Int(config >> 4), Int(config & 0x0f), Int(address & 0x1fff))
    }

    override func readGromByte(_ address: UInt16) -> UInt8? {
        guard let (type, page, offset) = device(address, base: gromBase) else {
            return nil
        }
        switch type {
        case Self.typeRAM:
            let index = (page << 13) + offset
            return index < Self.ramSize ? gram[index] : nil
        case Self.typeGROM:
            return page < Self.gromPages ? flash[(page << 13) + offset] : nil
        case Self.typeEEPROM:
            let index = (page << 13) + offset
            return index < Self.eepromSize ? eeprom[index] : nil
        case Self.typeGPIO:
            guard (page == 0) else { return nil }
            if (offset < 0x20) { return 0 }
            // Inputs have pull-ups and nothing drives them
            return offset == 0x20 ? gpioDirection : (gpioOutput & gpioDirection) | (~gpioDirection & 0x0f)
        case Self.typeADC:
            guard (page < 4) else { return nil }
            return offset < 0x20 ? 0 : UInt8(page << 4)
        case Self.typeUART:
            guard (page == 0) else { return nil }
            switch offset {
            case 0x20: return 0x06          // TX has room and is empty; nothing received
            case 0x21...0x23: return uartRegisters[offset - 0x21]
            case 0x25: return 0xff          // TX free bytes
            default: return 0               // RX count, and the empty RX buffer
            }
        case Self.typeFlash:
            switch offset {
            case 0..<0x100: return 0
            case 0x100: return flashSubpage
            case 0x101: return flashCommand
            case 0x103: return flashResult
            case 0x104: return flashBlock
            default: return nil
            }
        case Self.typeTimer:
            guard (page == 0) else { return nil }
            if (offset < 0x20) { return 0 }
            if ((offset & 1) != 0) { return timerMSB }
            let ticks = DispatchTime.now().uptimeNanoseconds / 128_000   // CLK/1024 at 8 MHz: 7812.5 Hz
            timerMSB = UInt8(truncatingIfNeeded: ticks >> 8)
            return UInt8(truncatingIfNeeded: ticks)
        default:
            return nil
        }
    }

    override func writeGromByte(_ address: UInt16, _ value: UInt8) {
        guard let (type, page, offset) = device(address, base: gromBase) else {
            return
        }
        switch type {
        case Self.typeRAM:
            let index = (page << 13) + offset
            if (index < Self.ramSize) { gram[index] = value }
        case Self.typeEEPROM:
            writeEEPROM(address, (page << 13) + offset, value)
        case Self.typeGPIO:
            if (page == 0 && offset == 0x20) { gpioDirection = value & 0x0f }
            else if (page == 0 && offset > 0x20) { gpioOutput = value & 0x0f }
        case Self.typeUART:
            if (page == 0 && (0x21...0x23).contains(offset)) { uartRegisters[offset - 0x21] = value }
        case Self.typeFlash:
            writeFlashRegister(offset, value)
        default:
            break
        }
    }

    private func writeEEPROM(_ address: UInt16, _ index: Int, _ value: UInt8) {
        if (address == 0xffff && gromBase == 15) {     // The unlock register, in the base-15 window only
            if (eepromUnlockStep == 3) {
                eepromUnlockStep = (value == 0x5a) ? 3 : 0
            } else {
                let expected: [UInt8] = [0x55, 0xaa, 0x5a]
                eepromUnlockStep = (value == expected[eepromUnlockStep]) ? eepromUnlockStep + 1 : 0
            }
            return
        }
        guard (eepromUnlockStep == 3) else {
            eepromUnlockStep = 0
            return
        }
        if (index < Self.eepromSize && eeprom[index] != value) {
            eeprom[index] = value
            eepromChanged = true
        }
    }

    private func writeFlashRegister(_ offset: Int, _ value: UInt8) {
        switch offset {
        case 0..<0x100:
            flashBuffer[offset] = value
        case 0x100:
            flashSubpage = value
        case 0x101:
            flashCommand = value
            flashResult = 0
        case 0x102:
            // The confirm byte is the command's complement: >31 erases a 256-byte page, >D2 writes the buffer
            guard (value == ~flashCommand), (flashCommand == 0x31 || flashCommand == 0xd2),
                  (Int(flashBlock) < Self.gromPages), (flashSubpage < 32) else {
                flashResult = 3
                return
            }
            let start = (Int(flashBlock) << 13) + (Int(flashSubpage) << 8)
            flash.replaceSubrange(start..<(start + 256),
                                  with: flashCommand == 0x31 ? [UInt8](repeating: 0xff, count: 256) : flashBuffer)
            flashChanged = true
            flashResult = 0
        case 0x104:
            flashBlock = value
        default:
            flashResult = 3
        }
    }

    override func isGRAM(_ address: UInt16) -> Bool {
        return device(address, base: gromBase)?.type == Self.typeRAM
    }

    /// Writes the flash and EEPROM, when the TI changed them, to their NVRAM files.
    override func saveRAM() {
        if (flashChanged), let url = flashURL, Self.save(flash, to: url) {
            flashChanged = false
        }
        if (eepromChanged), let url = eepromURL, Self.save(eeprom, to: url) {
            eepromChanged = false
        }
    }

    private static func save(_ bytes: [UInt8], to url: URL) -> Bool {
        do {
            try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
            try Data(bytes).write(to: url, options: .atomic)
            return true
        } catch {
            print("UberGROMBoard: Unable to save to \(url.path): \(error.localizedDescription)")
            return false
        }
    }

    // MARK: - Module Explorer

    private static let flashStorage = CartridgeBank.Storage.boardData(0)
    private static let ramStorage = CartridgeBank.Storage.boardData(1)
    private static let eepromStorage = CartridgeBank.Storage.boardData(2)

    override func inspectionBanks() -> [CartridgeBank] {
        var banks = super.inspectionBanks() + (0..<Self.gromPages).map { page in
            CartridgeBank(storage: Self.flashStorage, offset: page << 13, size: 0x2000, title: "Flash GROM page \(page)",
                          address: 0x6000, isGROM: true, isWritable: false)
        }
        banks.append(CartridgeBank(storage: Self.ramStorage, offset: 0, size: Self.ramSize, title: "GRAM (15K)",
                                   address: 0x6000, isGROM: true, isWritable: true))
        banks.append(CartridgeBank(storage: Self.eepromStorage, offset: 0, size: Self.eepromSize, title: "EEPROM (config)",
                                   address: 0xf800, isGROM: true, isWritable: true))
        return banks
    }

    /// Flash pages and the GRAM mapped at >6000->FFFF on the current base.
    override func isMapped(_ bank: CartridgeBank) -> Bool {
        let type: Int
        switch bank.storage {
        case Self.flashStorage: type = Self.typeGROM
        case Self.ramStorage: type = Self.typeRAM
        default: return super.isMapped(bank)
        }
        return (3...7).contains { block in
            guard let d = device(UInt16(block << 13), base: gromBase) else { return false }
            return d.type == type && (type == Self.typeRAM || d.page == bank.offset >> 13)
        }
    }

    override func inspectByte(_ bank: CartridgeBank, _ index: Int) -> UInt8 {
        switch bank.storage {
        case Self.flashStorage: return flash[bank.offset + index]
        case Self.ramStorage: return gram[bank.offset + index]
        case Self.eepromStorage: return eeprom[bank.offset + index]
        default: return super.inspectByte(bank, index)
        }
    }

    override func inspectWrite(_ bank: CartridgeBank, _ index: Int, _ value: UInt8) {
        switch bank.storage {
        case Self.ramStorage:
            gram[bank.offset + index] = value
        case Self.eepromStorage:
            eeprom[bank.offset + index] = value
            eepromChanged = true
        default:
            break
        }
    }

    override func inspectionStateRows() -> [ModuleInfoRow] {
        let config = globalConfig
        var rows = super.inspectionStateRows() + [
            ModuleInfoRow(label: "Config", value: String(format: ">%02X (bases %@, rollover %@)", config,
                                                         (config & 0x01) != 0 ? "on" : "off", (config & 0x04) != 0 ? "on" : "off")),
            ModuleInfoRow(label: "GROM base", value: "\(gromBase)"),
            ModuleInfoRow(label: "EEPROM", value: eepromUnlockStep == 3 ? "Unlocked" : "Locked"),
            ModuleInfoRow(label: "Flash result", value: "\(flashResult)"),
        ]
        for block in 3...7 {
            let address = UInt16(block << 13)
            let value: String
            if let d = device(address, base: gromBase) {
                value = d.type < Self.typeNames.count ? "\(Self.typeNames[d.type]) page \(d.page)" : "Invalid type \(d.type)"
            } else {
                value = "None"
            }
            rows.append(ModuleInfoRow(label: String(format: ">%04X", address), value: value))
        }
        return rows
    }
}


// MARK: - Saved state

extension UberGROMBoard {
    private struct ExtraState: Codable {
        var flash: [UInt8]
        var eeprom: [UInt8]
        var gram: [UInt8]
        var flashBuffer: [UInt8]
        var flashSubpage: UInt8
        var flashCommand: UInt8
        var flashResult: UInt8
        var flashBlock: UInt8
        var eepromUnlockStep: Int
        var timerMSB: UInt8
        var uartRegisters: [UInt8]
        var gpioDirection: UInt8
        var gpioOutput: UInt8
    }

    fileprivate func encodeExtraState() -> Data? {
        let state = ExtraState(flash: flash, eeprom: eeprom, gram: gram, flashBuffer: flashBuffer,
                               flashSubpage: flashSubpage, flashCommand: flashCommand, flashResult: flashResult,
                               flashBlock: flashBlock, eepromUnlockStep: eepromUnlockStep, timerMSB: timerMSB,
                               uartRegisters: uartRegisters, gpioDirection: gpioDirection, gpioOutput: gpioOutput)
        return try? PropertyListEncoder().encode(state)
    }

    fileprivate func decodeExtraState(_ data: Data) {
        guard let state = try? PropertyListDecoder().decode(ExtraState.self, from: data),
              state.flash.count == flash.count, state.eeprom.count == eeprom.count, state.gram.count == gram.count,
              state.flashBuffer.count == flashBuffer.count, state.uartRegisters.count == uartRegisters.count else {
            return
        }
        // Flash and EEPROM are saved to their files as they change, so a difference is written back too
        flashChanged = flashChanged || (state.flash != flash)
        eepromChanged = eepromChanged || (state.eeprom != eeprom)
        flash = state.flash
        eeprom = state.eeprom
        gram = state.gram
        flashBuffer = state.flashBuffer
        flashSubpage = state.flashSubpage
        flashCommand = state.flashCommand
        flashResult = state.flashResult
        flashBlock = state.flashBlock
        eepromUnlockStep = state.eepromUnlockStep
        timerMSB = state.timerMSB
        uartRegisters = state.uartRegisters
        gpioDirection = state.gpioDirection
        gpioOutput = state.gpioOutput
    }
}
