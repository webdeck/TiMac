//
//  StrangeCartBoard.swift
//  TiMac
//
//  The StrangeCart (Erik Piehl, github.com/Speccery/StrangeCart-Doc): an LPC54114 that serves
//  the cartridge port from images in its firmware and serial flash. This models its documented
//  behavior in Swift (high-level emulation); it doesn't run the ARM firmware, so StrangeBASIC
//  and the ARM demos don't run. See docs/strangecart.md.
//

import Foundation


/// One cartridge image: a record of the StrangeCart's SC21 format (`src/flash_header.h`).
struct StrangeCartImage: Equatable {
    static let flagMiniMemory: UInt32 = 1
    static let flagCartridge: UInt32 = 8
    static let flagFile: UInt32 = 16
    static let flagRAM: UInt32 = 32

    let name: String
    let flags: UInt32
    let grom: Data
    let rom: Data
    let sysgrom: Data
    /// ARM code run alongside the image; TiMac can't run it.
    let armSize: Int
    /// True for the images built into the firmware.
    let isBuiltIn: Bool

    var isMiniMemory: Bool { flags & Self.flagMiniMemory != 0 }
    var hasRAMAt6000: Bool { flags & Self.flagRAM != 0 }
    /// The CPU addresses of its RAM, as offsets from >6000: 8K at >6000, or the Mini Memory's 4K at >7000
    var ramRange: Range<Int>? { hasRAMAt6000 ? 0..<0x2000 : (isMiniMemory ? 0x1000..<0x2000 : nil) }

    /// The cartridge records in an SC21 file: a flash image (records from offset 0, each
    /// padded to 4K) or a firmware .bin (records embedded in its flash). File records are skipped.
    static func parse(_ data: Data, isBuiltIn: Bool) -> [StrangeCartImage] {
        let bytes = [UInt8](data)
        func word(_ offset: Int) -> Int {
            Int(bytes[offset]) | Int(bytes[offset + 1]) << 8 | Int(bytes[offset + 2]) << 16 | Int(bytes[offset + 3]) << 24
        }
        var images: [StrangeCartImage] = []
        var offset = 0
        while offset + 64 <= bytes.count {
            // "SC21" and a header size of 64, little-endian
            guard bytes[offset] == 0x53, bytes[offset + 1] == 0x43, bytes[offset + 2] == 0x32, bytes[offset + 3] == 0x31,
                  word(offset + 4) == 64 else {
                offset += 4
                continue
            }
            let flags = UInt32(truncatingIfNeeded: word(offset + 40))
            let sizes = [word(offset + 44), word(offset + 48), word(offset + 52), word(offset + 56)]
            let isFile = flags & flagFile != 0
            let payload = isFile ? sizes[0] : sizes.reduce(0, +)
            guard sizes.allSatisfy({ $0 >= 0 && $0 <= 0x0100_0000 }), offset + 64 + payload <= bytes.count else {
                offset += 4
                continue
            }
            if (!isFile) {
                let nameBytes = bytes[(offset + 8)..<(offset + 40)].prefix { $0 != 0 }
                var start = offset + 64
                var parts: [Data] = []
                for size in sizes {
                    parts.append(Data(bytes[start..<(start + size)]))
                    start += size
                }
                images.append(StrangeCartImage(name: String(decoding: nameBytes, as: UTF8.self), flags: flags,
                                               grom: parts[0], rom: parts[1], sysgrom: parts[2],
                                               armSize: sizes[3], isBuiltIn: isBuiltIn))
            }
            offset += (64 + payload + 0xfff) & ~0xfff
        }
        return images
    }
}


final class StrangeCartBoard: CartridgeBoard {
    static let selectionKey = "StrangeCartSelection"

    // The mailbox in the Mini Memory RAM (>7000->7FFF), from the cart's mm/mmr2.asm and mm/strange.gpl
    private static let fnameLen = 0x7010, saveLen = 0x7012, blkCount = 0x7014, nameStr = 0x7018
    private static let fileBuffer = 0x7080, vdpBuf = 0x7800, vdpDestA = 0x7FE0
    private static let runCmd = 0x7FF0, waitFlag = 0x7FF2

    /// Firmware images first (image 0 is the Mini Memory with the CALL extensions), then the flash image's.
    let images: [StrangeCartImage]
    /// The SCD1 drive: a folder on the Mac in place of the 2 MB SPIFFS in serial flash.
    let scd1Folder: URL?

    private(set) var selected = 0
    /// False until the first `select`, so there's no previous image's RAM to save
    private var hasSelected = false
    /// A CALL CARTS(n) choice, applied when the console's reset first touches GROM (the cart's
    /// ROM is still running the code that resets the console).
    private var pendingSelection: Int? = nil

    @ReadByWindows private var romImage: [UInt8] = []
    private var romBankMask = 0
    private var romBank = 0
    private var cartGROM = [UInt8](repeating: 0, count: 0xa000)  // >6000->FFFF
    @ReadByWindows private var sysGROM: [UInt8]? = nil

    // CALL GRAM: a RAM copy of the system GROMs
    private var gram = [UInt8](repeating: 0, count: 0x6000)
    private var gramReads = false
    /// Bit n: GROM n (>n000 * 2) takes writes
    private var gramWriteMask: UInt8 = 0

    // SCD1 transfers in progress
    private var saving = Data()
    private var loading: Data? = nil

    init(images: [StrangeCartImage], scd1Folder: URL?) {
        self.images = images
        self.scd1Folder = scd1Folder
        super.init(rom: nil, ram: CartridgeRAM(length: 0x2000, saveURL: nil), bankSize: 0x2000, maxBanks: 1)
        select(UserDefaults.standard.integer(forKey: Self.selectionKey))
    }

    var selectedName: String {
        images.indices.contains(selected) ? images[selected].name : "None"
    }

    /// Maps image `index` (out of range: image 0) into the cartridge port.
    func select(_ index: Int) {
        if (hasSelected) {
            saveRAM()
        }
        hasSelected = true
        selected = images.indices.contains(index) ? index : 0
        pendingSelection = nil
        let image = images.indices.contains(selected) ? images[selected] : nil
        romImage = [UInt8](image?.rom ?? Data())
        var banks = 1
        while banks * 0x2000 < romImage.count {
            banks <<= 1
        }
        romBankMask = banks - 1
        romBank = 0
        replaceForReaders(&cartGROM, with: [UInt8](repeating: 0, count: 0xa000))
        if let grom = image?.grom {
            let count = min(grom.count, cartGROM.count)
            grom.copyBytes(to: &cartGROM, count: count)
        }
        sysGROM = (image?.sysgrom.isEmpty ?? true) ? nil : [UInt8](image!.sysgrom)
        gramReads = false
        gramWriteMask = 0
        saving = Data()
        loading = nil
        if let ram = ram {
            ram.bytes.update(repeating: 0)
            // RAM at >6000 starts with the image's ROM (the ARM demos run from it)
            if (image?.hasRAMAt6000 ?? false) {
                for (i, byte) in romImage.prefix(0x2000).enumerated() {
                    ram.bytes[i] = byte
                }
            }
            // RAM is kept per image, as if battery-backed (over the ROM copy above)
            if let range = image?.ramRange, let url = nvramURL, let saved = try? Data(contentsOf: url) {
                for (i, byte) in saved.prefix(range.count).enumerated() {
                    ram.bytes[range.lowerBound + i] = byte
                }
            }
        }
        UserDefaults.standard.set(selected, forKey: Self.selectionKey)
    }

    private var image: StrangeCartImage? {
        images.indices.contains(selected) ? images[selected] : nil
    }

    /// Application Support/NVRAM/StrangeCart/<image name>.nv, for an image with RAM
    private var nvramURL: URL? {
        guard let image = image, image.ramRange != nil,
              let support = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first else {
            return nil
        }
        let name = image.name.replacingOccurrences(of: "/", with: "_") + (image.isBuiltIn ? " (firmware)" : "")
        return support.appendingPathComponent("NVRAM/StrangeCart", isDirectory: true)
            .appendingPathComponent(name.isEmpty || name.hasPrefix(".") ? "_\(name)" : name, isDirectory: false)
            .appendingPathExtension("nv")
    }

    /// Writes the selected image's RAM to its NVRAM file.
    override func saveRAM() {
        guard let ram = ram, let range = image?.ramRange, let url = nvramURL else { return }
        do {
            try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
            try Data(UnsafeBufferPointer(rebasing: ram.bytes[range])).write(to: url, options: .atomic)
        } catch {
            print("StrangeCartBoard: Unable to save the RAM to \(url.path): \(error.localizedDescription)")
        }
    }

    override func resetCartridge() {
        select(selected)
    }

    override var gromBase: Int {
        didSet {
            if let next = pendingSelection {
                select(next)
            }
        }
    }

    // MARK: ROM space

    override func readByte(_ offset: Int) -> UInt8 {
        guard let image = image else { return 0 }
        if (image.hasRAMAt6000) {
            return ram?.bytes[offset] ?? 0
        }
        if (image.isMiniMemory && offset >= 0x1000) {
            return ram?.bytes[offset] ?? 0
        }
        let index = romBank * 0x2000 + offset
        let rom = romImage   // One load: a window can read while select() replaces it
        return index < rom.count ? rom[index] : 0
    }

    override func writeByte(_ offset: Int, _ value: UInt8) {
        guard let image = image else { return }
        if (image.hasRAMAt6000 || (image.isMiniMemory && offset >= 0x1000)) {
            ram?.bytes[offset] = value
            if (image.isMiniMemory && offset == Self.runCmd - 0x6000) {
                runCommand(value)
            }
            return
        }
        // Banked ROM: a write to >6000 + 2n selects 8K bank n
        romBank = (offset >> 1) & romBankMask
    }

    override var currentRomBank: Int {
        romBank
    }

    // MARK: GROM space

    override func readGromByte(_ address: UInt16) -> UInt8? {
        return cartGROM[Int(address) - 0x6000]
    }

    override func writeGromByte(_ address: UInt16, _ value: UInt8) {
        if (isGRAM(address)) {
            cartGROM[Int(address) - 0x6000] = value
        }
    }

    override func isGRAM(_ address: UInt16) -> Bool {
        gramWriteMask & (1 << (address >> 13)) != 0
    }

    /// The system GROMs (>0000->5FFF), when the image overrides them or GRAM is on; nil reads the console's.
    func readSystemGromByte(_ address: UInt16) -> UInt8? {
        if (gramReads) {
            return gram[Int(address)]
        }
        if let sys = sysGROM, Int(address) < sys.count {
            return sys[Int(address)]
        }
        return nil
    }

    /// A GROM data write below >6000: kept when CALL GRAM made that GROM writable.
    func writeSystemGromByte(_ address: UInt16, _ value: UInt8) {
        if (isGRAM(address)) {
            gram[Int(address)] = value
        }
    }

    // MARK: Mailbox

    private func ramByte(_ address: Int) -> UInt8 {
        ram?.bytes[address - 0x6000] ?? 0
    }

    private func setRAMByte(_ address: Int, _ value: UInt8) {
        ram?.bytes[address - 0x6000] = value
    }

    private func ramWord(_ address: Int) -> Int {
        Int(ramByte(address)) << 8 | Int(ramByte(address + 1))
    }

    private func setRAMWord(_ address: Int, _ value: Int) {
        setRAMByte(address, UInt8((value >> 8) & 0xff))
        setRAMByte(address + 1, UInt8(value & 0xff))
    }

    /// The ARM's answer: the TI polls the wait flag's high byte (1 = done, show the screen buffer).
    private func done() {
        setRAMWord(Self.waitFlag, 0x0100)
    }

    /// A command byte written to >7FF0 (TMS9900_CMD / RUN_CMD), answered at once.
    private func runCommand(_ command: UInt8) {
        switch command {
        case 0x43:  // 'C' CALL CARTS: list the images
            snapshotScreen()
            for (index, image) in images.enumerated() {
                printLine((index < 10 ? " " : "") + "\(index) \(image.name.uppercased())")
            }
            done()
        case 0x2a:  // '*' CALL CARTS(n): select image n, then the TI resets the console
            snapshotScreen()
            let index = ramWord(Self.vdpDestA)
            if (images.indices.contains(index)) {
                printLine("CALL CARTS(\(index))")
                pendingSelection = index
            } else {
                printLine("INVALID CART NUMBER")
            }
            done()
        case 0x44:  // 'D' CALL DIR: list SCD1
            snapshotScreen()
            for (name, size) in scd1Files() {
                printLine(name.padding(toLength: max(14, name.count), withPad: " ", startingAt: 0) + " 00 \(size)")
            }
            done()
        case 0x4c, 0x52:  // 'L' CALL LIST, 'R' CALL RUN: StrangeBASIC, which runs on the ARM
            snapshotScreen()
            done()
        case 0x41:  // 'A' CALL GRAM: high byte write-only chips (while the TI copies), low byte GRAM chips
            let value = ramWord(Self.vdpDestA)
            if (value >> 8 != 0) {
                gramReads = false
                gramWriteMask = UInt8(value >> 8)
            } else {
                gramReads = true
                gramWriteMask = UInt8(value & 0xff)
            }
            done()
        case 0x53:  // 'S' SAVE: one 128-byte block in FILE_BUFFER
            let offset = ramWord(Self.blkCount) * 128
            if (saving.count < offset + 128) {
                saving.append(Data(count: offset + 128 - saving.count))
            }
            for i in 0..<128 {
                saving[offset + i] = ramByte(Self.fileBuffer + i)
            }
            done()
        case 0x45:  // 'E' end of SAVE or OLD
            if (!saving.isEmpty) {
                writeSCD1File(saving.prefix(ramWord(Self.saveLen)))
            }
            saving = Data()
            loading = nil
            done()
        case 0x4f:  // 'O' OLD: the first opens the file (length in SAVE_LEN, 0 = error), then one block each
            if let file = loading {
                let offset = ramWord(Self.blkCount) * 128
                for i in 0..<128 {
                    setRAMByte(Self.fileBuffer + i, offset + i < file.count ? file[file.startIndex + offset + i] : 0)
                }
            } else {
                let file = readSCD1File()
                loading = file ?? Data()
                setRAMWord(Self.saveLen, file?.count ?? 0)
            }
            done()
        case 0x65:  // 'e' the TI gave up on OLD
            loading = nil
            done()
        case 0x57:  // 'W' DELETE
            deleteSCD1File()
            done()
        default:
            break
        }
    }

    // MARK: Screen buffer (>7800, copied to the TI's screen by MM2SCR)

    /// Starts from the TI's screen, as the ARM's own copy would be.
    private func snapshotScreen() {
        let vram = VDP.current.liveVRAM()
        for i in 0..<0x300 {
            setRAMByte(Self.vdpBuf + i, vram[i])
        }
    }

    /// Scrolls the buffer up and prints `text` on the bottom row, as TI BASIC does (columns 3–30,
    /// characters offset by >60).
    private func printLine(_ text: String) {
        var chars = Array(text.utf8).map { $0 >= 0x20 && $0 < 0x7f ? $0 : 0x20 }
        repeat {
            let row = Array(chars.prefix(28))
            chars.removeFirst(row.count)
            for i in 0..<(0x300 - 32) {
                setRAMByte(Self.vdpBuf + i, ramByte(Self.vdpBuf + i + 32))
            }
            for col in 0..<32 {
                let char: UInt8 = (col >= 2 && col - 2 < row.count) ? row[col - 2] : 0x20
                setRAMByte(Self.vdpBuf + 0x2e0 + col, char &+ 0x60)
            }
        } while !chars.isEmpty
    }

    // MARK: SCD1

    /// The file name after "SCD1." in NAME_STR; nil for another device or no name.
    private func scd1Name() -> String? {
        let length = min(ramWord(Self.fnameLen), 0x60)
        let bytes = (0..<length).map { ramByte(Self.nameStr + $0) }
        let text = String(decoding: bytes, as: UTF8.self)
        guard let dot = text.firstIndex(of: "."), text[..<dot].uppercased() == "SCD1" else { return nil }
        let name = String(text[text.index(after: dot)...])
        guard !name.isEmpty, !name.contains("/"), !name.hasPrefix(".") else { return nil }
        return name
    }

    private func withFolder<T>(_ body: (URL) throws -> T) -> T? {
        guard let folder = scd1Folder else { return nil }
        let accessing = folder.startAccessingSecurityScopedResource()
        defer {
            if (accessing) {
                folder.stopAccessingSecurityScopedResource()
            }
        }
        do {
            try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
            return try body(folder)
        } catch {
            print("StrangeCartBoard: SCD1: \(error.localizedDescription)")
            return nil
        }
    }

    private func scd1Files() -> [(String, Int)] {
        withFolder { folder in
            try FileManager.default.contentsOfDirectory(at: folder, includingPropertiesForKeys: [.fileSizeKey],
                                                        options: [.skipsHiddenFiles])
                .map { ($0.lastPathComponent, (try? $0.resourceValues(forKeys: [.fileSizeKey]).fileSize) ?? 0) }
                .sorted { $0.0 < $1.0 }
        } ?? []
    }

    private func readSCD1File() -> Data? {
        guard let name = scd1Name() else { return nil }
        return withFolder { try Data(contentsOf: $0.appendingPathComponent(name)) }
    }

    private func writeSCD1File(_ data: Data) {
        guard let name = scd1Name() else { return }
        _ = withFolder { try data.write(to: $0.appendingPathComponent(name), options: .atomic) }
    }

    private func deleteSCD1File() {
        guard let name = scd1Name() else { return }
        _ = withFolder { try FileManager.default.removeItem(at: $0.appendingPathComponent(name)) }
    }

    // MARK: Saved state

    private struct ExtraState: Codable {
        var selected: Int
        var pendingSelection: Int?
        var romBank: Int
        var cartGROM: Data
        var gram: Data
        var gramReads: Bool
        var gramWriteMask: UInt8
    }

    override func saveExtraState() -> Data? {
        try? PropertyListEncoder().encode(ExtraState(selected: selected, pendingSelection: pendingSelection,
                                                     romBank: romBank, cartGROM: Data(cartGROM), gram: Data(gram),
                                                     gramReads: gramReads, gramWriteMask: gramWriteMask))
    }

    override func restoreExtraState(_ data: Data) {
        guard let state = try? PropertyListDecoder().decode(ExtraState.self, from: data) else { return }
        // select() clears RAM, so keep the RAM the base class just restored
        let savedRAM = ram.map { Array($0.bytes) }
        select(state.selected)
        if let ram = ram, let savedRAM = savedRAM {
            for (i, byte) in savedRAM.enumerated() {
                ram.bytes[i] = byte
            }
        }
        pendingSelection = state.pendingSelection
        romBank = state.romBank & romBankMask
        if (state.cartGROM.count == cartGROM.count) {
            cartGROM = [UInt8](state.cartGROM)
        }
        if (state.gram.count == gram.count) {
            gram = [UInt8](state.gram)
        }
        gramReads = state.gramReads
        gramWriteMask = state.gramWriteMask
    }
}
