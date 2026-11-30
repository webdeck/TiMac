//
//  FinalGROM99Board.swift
//  TI994A
//
//  The FinalGROM 99 cartridge (github.com/endlos99/finalgrom99, firmware 1.3): 1 MB of SRAM that a
//  microcontroller fills from an SD card. Here the SD card is a folder on the Mac.
//
//  The CPLD logic follows vhdl/src/basic.vhdl and the microcontroller follows avr/loader.c and
//  avr/finalgrom.c. The TI-side programs (image browser, GROM wrapper and help viewer from ti/)
//  come from the .rpk, assembled from the original sources; they're GPL v3.
//
//  This file is a modified Swift port of that CPLD and microcontroller code:
//  Copyright (c) 2017 Ralph Benzinger <r@0x01.de>
//  Licensed under the GNU General Public License, version 3 or (at your option) any later version
//  (https://www.gnu.org/licenses/). Distributed WITHOUT ANY WARRANTY; see the license for details.
//  See docs/licensing.md.
//
//  In menu mode, the SRAM holds the browser program at >6000, followed by the browser entries at
//  >6A00, with a GROM 3 header that starts it. The TI sends its selection back one byte at a time:
//  a write to >6000 clocks, and a write to >7xyz sends byte xyz / 2. The cartridge then loads the
//  image (or changes folder, or loads the help viewer), while the TI waits in scratchpad RAM for a
//  nonzero word to appear at >6000. Here the loading happens at once, inside that write, and the
//  time it took is charged to the CPU as wait cycles.
//

import Foundation
import Logging


final class FinalGROM99Board: CartridgeBoard {
    private static let sramSize = 0x100000
    private static let gromBase = 0xf0000          // GROM n is at >F0000 + n * >2000: the top 64K of SRAM
    private static let maxImageSize = 0x100000
    private static let maxGromImageSize = 5 * 0x2000  // GROMs 3-7

    // avr/loader.c
    private static let menuProgramSize = 0x0a00     // Entries start at >6A00
    private static let entrySize = 32
    private static let entryNameLength = 20
    private static let maxEntries = 9 * 19
    private static let selectionLength = 12         // "FILENAMEttaa"
    private static let restartAddress: UInt16 = 0x6020
    private static let maxPathLength = 127

    private static let modeRAM: UInt8 = 0x10
    private static let modeGRAM: UInt8 = 0x20

    // wire.c: the prefix a running program sends before a reload or dump selection
    private static let listenSequence: [UInt8] = [0x99, 0x4f, 0x4b, 0x46, 0x47, 0x39, 0x39, 0x99]  // >99 "OKFG99" >99

    private static let nanosecondsPerCycle: UInt64 = 333

    private static let logger = Logger(label: "ti-finalgrom99")

    // The last image loaded: its folders and file (the Mac's names, from the root) and the 12-byte
    // selection, whose type bytes are kept. Short names can change as files are added, so they're not saved.
    private static let lastSelectionFoldersKey = "FinalGROM99LastSelectionFolders"
    private static let lastSelectionFileKey = "FinalGROM99LastSelectionFile"
    private static let lastSelectionKey = "FinalGROM99LastSelection"

    // TI programs from the .rpk
    private let menuProgram: Data
    private let gromWrapper: Data
    private let helpViewer: Data

    /// The folder that plays the SD card. Changes take effect at the next cartridge reset, as with swapping cards.
    var folderURL: URL?

    /// Set before the power-on reset at launch, so it reloads the image that was running at quit.
    var restoresLastSelection = false

    private let sram = MemoryPool(capacity: FinalGROM99Board.sramSize, readOnly: false)

    // CPLD state
    private var isOnline = true
    private var bank = 0
    private var ramBank = 0
    private var bankMask = 0
    private var gromMask = 0            // Bit n: GROM 3 + n is loaded
    private var isRAMMode = false       // >7000->7FFF is RAM, with its own bank
    private var isGRAMMode = false      // Loaded GROMs are writable
    private var selectClock = false     // SCLK: follows A12 (>7000) of the last ROM-space write

    // Microcontroller state
    private enum State {
        case menu       // Waiting for a selection from the image browser
        case help       // Help viewer running; waiting for its one-byte "done" signal
        case image      // Image running; waiting for a reload or dump request
        case halted     // flash_error(): the cartridge stays offline until reset
    }
    private var state = State.menu
    private var selection = [UInt8](repeating: 0, count: 17)
    private var receivedCount = 0
    private var listenIndex = 0
    private var needsListenSequence = false
    private var isSelectionPending = false

    // The folder being browsed, as a stack of subfolders below `folderURL`
    private var folderStack: [FolderItem] = []
    private var cachedListing: (url: URL, items: [FolderItem])? = nil   // Read again for each new menu
    private var totalEntries = 0
    private var subprograms = 0
    private var entryOffset = 0

    // Files and size of the running image, for dumping
    private var romDumpURL: URL?
    private var gromDumpURL: URL?
    private var imageSize = 0

    // The running image, for the Module Explorer: its files (the Mac's names) and sizes
    private var loadedFileNames: [String] = []
    private var loadedGromSize = 0
    private var loadedRomSize = 0

    private var waitCycles = 0


    init(menuProgram: Data, gromWrapper: Data, helpViewer: Data, folderURL: URL?) {
        self.menuProgram = menuProgram
        self.gromWrapper = gromWrapper
        self.helpViewer = helpViewer
        self.folderURL = folderURL
        super.init(rom: nil, ram: nil, bankSize: 0x2000, maxBanks: 1)
    }


    // MARK: - Cartridge port

    override func readByte(_ offset: Int) -> UInt8 {
        guard isOnline else {
            return 0
        }
        if (isRAMMode && (offset & 0x1000) != 0) {
            return sram.bytes[(ramBank << 13) | offset]
        }
        return sram.bytes[(bank << 13) | offset]
    }

    override func writeByte(_ offset: Int, _ value: UInt8) {
        // The selection latch takes A12 as the clock and A8-A1 as the byte
        let selectBit = (offset & 0x1000) != 0
        if (selectBit && !selectClock) {
            receive(UInt8((offset >> 1) & 0xff))
        }
        selectClock = selectBit

        // Banks latch on the first (odd) byte of the write; only A7-A1 count
        if ((offset & 0x0001) != 0) {
            let page = (offset >> 1) & 0x7f & bankMask
            if (isRAMMode) {
                if ((offset & 0x1800) == 0x0800) {
                    ramBank = page              // >68xx switches the RAM half-bank
                } else if ((offset & 0x1000) == 0) {
                    bank = page                 // >60xx switches the ROM half-bank
                }
            } else {
                bank = page
            }
        }
        if (isRAMMode && selectBit) {
            sram.bytes[(ramBank << 13) | offset] = value
        }

        // Act on a completed selection after the second byte of the word, so the write itself
        // lands in the old image (the cartridge only starts loading after the TI's write ends)
        if (isSelectionPending && (offset & 0x0001) == 0) {
            isSelectionPending = false
            let start = DispatchTime.now().uptimeNanoseconds
            processSelection()
            let elapsed = DispatchTime.now().uptimeNanoseconds - start
            waitCycles += Int(elapsed / Self.nanosecondsPerCycle)
        }
    }

    override func readGromByte(_ address: UInt16) -> UInt8? {
        guard isOnline else {
            return 0
        }
        let grom = Int(address >> 13) - 3
        guard (grom >= 0), ((gromMask >> grom) & 1) != 0 else {
            return 0
        }
        return sram.bytes[Self.gromBase | Int(address)]
    }

    override func writeGromByte(_ address: UInt16, _ value: UInt8) {
        // GRAM writes don't check which GROMs are loaded
        if (isGRAMMode) {
            sram.bytes[Self.gromBase | Int(address)] = value
        }
    }

    override func isGRAM(_ address: UInt16) -> Bool {
        return isGRAMMode && address >= 0x6000
    }

    override var currentRomBank: Int {
        return bank
    }

    // MARK: - Module Explorer

    /// Whether an image (not the browser or help viewer) is running.
    var isImageLoaded: Bool {
        return state == .image
    }

    override func inspectionBanks() -> [CartridgeBank] {
        var banks: [CartridgeBank] = []
        // The SRAM's ROM banks, as the CPLD pages them
        for bank in 0...bankMask {
            let title: String
            switch state {
            case .menu:
                title = "Image browser"
            case .help:
                title = "Help viewer"
            case .image, .halted:
                title = (bankMask > 0) ? "ROM bank \(bank)" : "ROM"
            }
            if (state == .image && isRAMMode) {
                // RAM mode splits each bank: a ROM half-bank at >6000, switched at >60xx, and a
                // RAM half-bank at >7000, switched on its own at >68xx
                banks.append(CartridgeBank(storage: .boardRAM, offset: bank << 13, size: 0x1000,
                                           title: "ROM half-bank \(bank)", address: 0x6000, isGROM: false, isWritable: false))
                banks.append(CartridgeBank(storage: .boardRAM, offset: (bank << 13) | 0x1000, size: 0x1000,
                                           title: "RAM half-bank \(bank)", address: 0x7000, isGROM: false, isWritable: true))
            } else {
                banks.append(CartridgeBank(storage: .boardRAM, offset: bank << 13, size: 0x2000, title: title,
                                           address: 0x6000, isGROM: false, isWritable: false))
            }
        }
        for grom in 0..<5 where ((gromMask >> grom) & 1) != 0 {
            let title = (state == .menu) ? "GROM 3 wrapper" : "GROM \(grom + 3)"
            banks.append(CartridgeBank(storage: .boardRAM, offset: Self.gromBase + 0x6000 + (grom << 13), size: 0x2000,
                                       title: title, address: 0x6000 + (grom << 13), isGROM: true,
                                       isWritable: state == .image && isGRAMMode))
        }
        if (state == .menu) {
            banks.append(CartridgeBank(storage: .boardData(0), offset: 0, size: helpViewer.count,
                                       title: "Help viewer (from the .rpk)", address: 0x6000, isGROM: false, isWritable: false))
        }
        return banks
    }

    override func isMapped(_ bank: CartridgeBank) -> Bool {
        guard (bank.storage == .boardRAM), (bank.offset < Self.gromBase), (bankMask > 0) else {
            return false
        }
        let page = bank.offset >> 13
        if (isRAMMode && bank.address == 0x7000) {
            return page == ramBank
        }
        return page == self.bank
    }

    override func inspectByte(_ bank: CartridgeBank, _ index: Int) -> UInt8 {
        switch bank.storage {
        case .boardRAM:
            let address = bank.offset + index
            return (address < sram.capacity) ? sram.bytes[address] : 0
        case .boardData(0):
            return (index < helpViewer.count) ? helpViewer[helpViewer.startIndex + index] : 0
        default:
            return 0
        }
    }

    override func inspectWrite(_ bank: CartridgeBank, _ index: Int, _ value: UInt8) {
        let address = bank.offset + index
        if (bank.storage == .boardRAM), (address < sram.capacity) {
            sram.bytes[address] = value
        }
    }

    override func inspectionStateRows() -> [ModuleInfoRow] {
        var rows: [ModuleInfoRow] = []
        let stateText: String
        switch state {
        case .menu:
            stateText = "Image browser"
        case .help:
            stateText = "Help viewer"
        case .image:
            stateText = "Running an image"
        case .halted:
            stateText = "Halted (error; reset the FinalGROM 99)"
        }
        rows.append(ModuleInfoRow(label: "State", value: stateText))
        rows.append(ModuleInfoRow(label: "Modules folder", value: folderURL?.path ?? "None"))
        rows.append(ModuleInfoRow(label: "Folder", value: "/" + folderStack.map { $0.name }.joined(separator: "/")))

        switch state {
        case .menu:
            rows.append(ModuleInfoRow(label: "Entries", value: "\(totalEntries)"))
        case .image:
            rows.append(ModuleInfoRow(label: "Image", value: selectionName()))
            rows.append(ModuleInfoRow(label: "Files", value: loadedFileNames.joined(separator: ", ")))
            if (loadedRomSize > 0) {
                rows.append(ModuleInfoRow(label: "ROM", value: "\(Self.sizeText(loadedRomSize)) in \(bankMask + 1) bank\(bankMask > 0 ? "s" : "")"))
            }
            if (loadedGromSize > 0) {
                let groms = (0..<5).filter { ((gromMask >> $0) & 1) != 0 }.map { "\($0 + 3)" }
                rows.append(ModuleInfoRow(label: "GROM", value: "\(Self.sizeText(loadedGromSize)): GROM \(groms.joined(separator: ", "))"))
            }
            var modes: [String] = []
            if (isRAMMode) {
                modes.append("RAM (>7000 writable, bank switched at >68xx)")
            }
            if (isGRAMMode) {
                modes.append("GRAM (GROMs writable)")
            }
            rows.append(ModuleInfoRow(label: "Mode", value: modes.isEmpty ? "ROM" : modes.joined(separator: "; ")))
        case .help, .halted:
            break
        }

        if (bankMask > 0) {
            rows.append(ModuleInfoRow(label: isRAMMode ? "ROM bank at >6000" : "ROM bank", value: "\(bank) of \(bankMask + 1)"))
        }
        if (isRAMMode) {
            rows.append(ModuleInfoRow(label: "RAM bank at >7000", value: "\(ramBank) of \(bankMask + 1)"))
        }
        return rows
    }

    private static func sizeText(_ size: Int) -> String {
        return (size % 1024 == 0) ? "\(size / 1024)K" : "\(size) bytes"
    }

    override func takeWaitCycles() -> Int {
        let cycles = waitCycles
        waitCycles = 0
        return cycles
    }

    /// Power-on, or the FG RESET button: back to menu mode in the folder's root.
    override func resetCartridge() {
        isOnline = true
        isRAMMode = false
        isGRAMMode = false
        selectClock = false
        bank = 0
        ramBank = 0
        folderStack = []
        cachedListing = nil
        selection = [UInt8](repeating: 0, count: selection.count)
        isSelectionPending = false
        romDumpURL = nil
        gromDumpURL = nil
        imageSize = 0
        if (restoresLastSelection) {
            restoresLastSelection = false
            if (restoreLastSelection()) {
                return
            }
        }
        // Back in the browser, so a relaunch starts there too
        Self.clearLastSelection()
        enterMenu()
    }

    /// Reloads the image saved by `saveLastSelection()`. Returns false (and stays in the root)
    /// if there's none, or if its folder or file has gone.
    private func restoreLastSelection() -> Bool {
        guard let folders = UserDefaults.standard.stringArray(forKey: Self.lastSelectionFoldersKey),
              let fileName = UserDefaults.standard.string(forKey: Self.lastSelectionFileKey),
              let saved = UserDefaults.standard.data(forKey: Self.lastSelectionKey),
              (saved.count == Self.selectionLength) else {
            return false
        }
        for name in folders {
            guard let folder = currentListing().first(where: { $0.isDirectory && $0.name == name }) else {
                folderStack = []
                return false
            }
            folderStack.append(folder)
        }
        guard let item = currentListing().first(where: { !$0.isDirectory && $0.name == fileName }) else {
            folderStack = []
            return false
        }
        // The file's current short name, with the saved type bytes after it
        selection.replaceSubrange(0..<Self.selectionLength, with: saved)
        let name = Array(item.shortBase.utf8.prefix(8))
        for index in 0..<8 {
            selection[index] = (index < name.count) ? name[index] : 0
        }
        loadImage()
        if (state != .image) {
            // The file couldn't be read: come back online in the browser instead of halting
            isOnline = true
            folderStack = []
            return false
        }
        return true
    }

    /// Remembers the image just loaded, for `restoreLastSelection()` at the next launch.
    private func saveLastSelection() {
        guard let item = findFile(selectionName(), extension: "BIN") else {
            Self.clearLastSelection()
            return
        }
        UserDefaults.standard.set(folderStack.map { $0.name }, forKey: Self.lastSelectionFoldersKey)
        UserDefaults.standard.set(item.name, forKey: Self.lastSelectionFileKey)
        UserDefaults.standard.set(Data(selection.prefix(Self.selectionLength)), forKey: Self.lastSelectionKey)
    }

    private static func clearLastSelection() {
        UserDefaults.standard.removeObject(forKey: lastSelectionFoldersKey)
        UserDefaults.standard.removeObject(forKey: lastSelectionFileKey)
        UserDefaults.standard.removeObject(forKey: lastSelectionKey)
    }


    // MARK: - Receiving (wire.c receiveBytes)

    private func receive(_ byte: UInt8) {
        switch state {
        case .menu:
            receiveSelectionByte(byte)
        case .help:
            // Any byte means the help viewer is done
            isSelectionPending = true
        case .image:
            if (needsListenSequence) {
                // A wrong byte restarts the sequence (and isn't tried as its first byte)
                if (byte == Self.listenSequence[listenIndex]) {
                    listenIndex += 1
                    if (listenIndex == Self.listenSequence.count) {
                        needsListenSequence = false
                        listenIndex = 0
                        receivedCount = 0
                    }
                } else {
                    listenIndex = 0
                }
            } else {
                receiveSelectionByte(byte)
            }
        case .halted:
            break
        }
    }

    private func receiveSelectionByte(_ byte: UInt8) {
        selection[receivedCount] = byte
        receivedCount += 1
        if (receivedCount == Self.selectionLength) {
            receivedCount = 0
            isSelectionPending = true
        }
    }

    private func startReceiving(_ newState: State) {
        state = newState
        receivedCount = 0
        listenIndex = 0
        needsListenSequence = (newState == .image)
    }


    // MARK: - Main loop (finalgrom.c)

    private func processSelection() {
        switch state {
        case .menu:
            if (Module.debug) {
                Self.logger.info("FinalGROM99: selected \(selectionName()) type >\(String(format: "%02X%02X", selection[8], selection[9]))")
            }
            switch (selection[9] & 0x0f) {
            case 0x01:  // Folder
                changeFolder()
                enterMenu()
            case 0x02:  // Help viewer
                if (loadHelp()) {
                    startReceiving(.help)
                } else {
                    startReceiving(.menu)
                }
            case 0x03:  // Dump (meaningless from the menu)
                startReceiving(.menu)
            default:
                loadImage()
            }
        case .help:
            enterMenu()
        case .image:
            if ((selection[9] & 0x0f) == 0x03) {
                dumpImage()
            } else {
                loadImage()
            }
        case .halted:
            break
        }
    }

    /// Generates the menu, then loads the only image instead if the root folder has just one.
    private func enterMenu() {
        if (generateMenu()) {
            loadImage()
        } else {
            startReceiving(.menu)
        }
    }

    /// flash_error(): the LED blinks and the cartridge stays offline until it's reset.
    private func halt(_ reason: String) {
        print("FinalGROM99: \(reason)")
        Self.logger.error("FinalGROM99: \(reason)")
        isOnline = false
        state = .halted
    }


    // MARK: - Folders and short names

    private struct FolderItem {
        let name: String        // The Mac's (long) name
        let shortName: String   // FAT 8.3 name, as the FinalGROM's SD card library reports it
        let url: URL
        let isDirectory: Bool
        let size: Int

        var shortBase: String {
            return String(shortName.split(separator: ".", maxSplits: 1, omittingEmptySubsequences: false).first ?? "")
        }
        var shortExtension: String {
            let parts = shortName.split(separator: ".", maxSplits: 1, omittingEmptySubsequences: false)
            return (parts.count > 1) ? String(parts[1]) : ""
        }
    }

    private var currentFolderURL: URL? {
        return folderStack.last?.url ?? folderURL
    }

    private var pathLength: Int {
        return folderStack.reduce(0) { $0 + $1.shortName.count } + max(0, folderStack.count - 1)
    }

    private func currentListing() -> [FolderItem] {
        guard let url = currentFolderURL else {
            return []
        }
        if let cached = cachedListing, (cached.url == url) {
            return cached.items
        }
        let items = listFolder(url)
        cachedListing = (url, items)
        return items
    }

    /// The folder's visible items, with FAT-style short names: names that fit 8.3 keep them
    /// (in upper case); longer names become the first characters plus ~N, as the card would show them.
    private func listFolder(_ url: URL?) -> [FolderItem] {
        guard let url = url else {
            return []
        }
        let keys: [URLResourceKey] = [.isDirectoryKey, .isRegularFileKey, .fileSizeKey]
        guard let contents = try? FileManager.default.contentsOfDirectory(at: url, includingPropertiesForKeys: keys,
                                                                            options: [.skipsHiddenFiles]) else {
            print("FinalGROM99: Unable to read folder \(url.path)")
            return []
        }
        let sorted = contents.sorted {
            $0.lastPathComponent.localizedStandardCompare($1.lastPathComponent) == .orderedAscending
        }

        var items: [FolderItem] = []
        var usedNames = Set<String>()
        var pendingLossy: [(URL, Bool, Int, String, String)] = []
        for itemURL in sorted {
            guard let values = try? itemURL.resourceValues(forKeys: Set(keys)) else {
                continue
            }
            let isDirectory = values.isDirectory ?? false
            guard isDirectory || (values.isRegularFile ?? false) else {
                continue
            }
            let size = values.fileSize ?? 0
            let (base, ext, isLossless) = Self.shortNameParts(itemURL.lastPathComponent)
            let shortName = ext.isEmpty ? base : "\(base).\(ext)"
            if (isLossless && !usedNames.contains(shortName)) {
                usedNames.insert(shortName)
                items.append(FolderItem(name: itemURL.lastPathComponent, shortName: shortName, url: itemURL,
                                        isDirectory: isDirectory, size: size))
            } else {
                pendingLossy.append((itemURL, isDirectory, size, base, ext))
            }
        }
        // Numbered names go after the names that fit, so those never collide
        for (itemURL, isDirectory, size, base, ext) in pendingLossy {
            var number = 1
            var shortName = ""
            repeat {
                let tail = "~\(number)"
                let stem = String(base.prefix(max(1, 8 - tail.count)))
                shortName = ext.isEmpty ? "\(stem)\(tail)" : "\(stem)\(tail).\(ext)"
                number += 1
            } while (usedNames.contains(shortName))
            usedNames.insert(shortName)
            items.append(FolderItem(name: itemURL.lastPathComponent, shortName: shortName, url: itemURL,
                                    isDirectory: isDirectory, size: size))
        }
        return items.sorted {
            $0.name.localizedStandardCompare($1.name) == .orderedAscending
        }
    }

    /// Splits a name into an upper-case 8.3 base and extension, and whether they hold the whole name.
    private static func shortNameParts(_ name: String) -> (String, String, Bool) {
        var baseName = name
        var extName = ""
        if let dot = name.lastIndex(of: "."), (dot != name.startIndex) {
            baseName = String(name[name.startIndex..<dot])
            extName = String(name[name.index(after: dot)...])
        }
        let base = fatCharacters(baseName)
        let ext = fatCharacters(extName)
        let isLossless = (base == baseName.uppercased()) && (ext == extName.uppercased()) &&
                         !base.isEmpty && (base.count <= 8) && (ext.count <= 3)
        return (String(base.prefix(8)), String(ext.prefix(3)), isLossless)
    }

    /// Upper case; spaces and dots dropped; characters FAT doesn't allow become "_".
    private static func fatCharacters(_ name: String) -> String {
        let allowed = Set("ABCDEFGHIJKLMNOPQRSTUVWXYZ0123456789$%'-_@~`!(){}^#&")
        var result = ""
        for character in name.uppercased() {
            if (character == " " || character == ".") {
                continue
            }
            result.append(allowed.contains(character) ? character : "_")
        }
        return result
    }

    /// The file name sent in the selection: up to 8 characters, ending at the first zero.
    private func selectionName() -> String {
        var name = ""
        for byte in selection.prefix(8) {
            if (byte == 0) {
                break
            }
            name.append(Character(UnicodeScalar(byte)))
        }
        return name.uppercased()
    }

    /// saveFile(): remembers an image's name in case it's the only one and gets loaded right away.
    private func saveFile(_ item: FolderItem) {
        let name = Array(item.shortBase.utf8.prefix(8))
        for (index, byte) in name.enumerated() {
            selection[index] = byte
        }
        selection[name.count] = 0
    }

    private func changeFolder() {
        let name = selectionName()
        if (name == "..") {
            if (!folderStack.isEmpty) {
                folderStack.removeLast()
            }
            return
        }
        if let folder = currentListing().first(where: { $0.isDirectory && $0.shortName == name }) {
            folderStack.append(folder)
        } else {
            print("FinalGROM99: No folder \(name) in \(currentFolderURL?.path ?? "(none)")")
        }
    }

    private func findFile(_ name: String, extension ext: String) -> FolderItem? {
        let shortName = "\(name).\(ext)"
        return currentListing().first { !$0.isDirectory && $0.shortName == shortName }
    }


    // MARK: - Menu (loader.c genMenu)

    /// Writes the GROM wrapper, the browser program and one entry per program found.
    /// Returns true if the root folder holds just one image, which should be loaded right away.
    private func generateMenu() -> Bool {
        // writeSize(0x81): GROM 3 only
        gromMask = 0x01
        copyIntoSRAM(gromWrapper, at: Self.gromBase + 0x6000)

        // writeSize(0x00): ROM, one bank
        bankMask = 0
        bank = 0
        ramBank = 0
        copyIntoSRAM(menuProgram.prefix(Self.menuProgramSize), at: 0)
        if (menuProgram.count < Self.menuProgramSize) {
            fillSRAM(0, from: menuProgram.count, to: Self.menuProgramSize)
        }

        cachedListing = nil
        totalEntries = 0
        subprograms = 0
        entryOffset = Self.menuProgramSize
        var totalImages = 0

        if (!folderStack.isEmpty) {
            _ = addFolderEntry(name: "..", displayName: "..")
        }
        for item in currentListing() {
            guard (totalEntries < Self.maxEntries) else {
                break
            }
            let added = item.isDirectory ? addFolderEntry(name: item.shortName, displayName: item.name)
                                         : addProgramEntries(item)
            if (added > 0) {
                totalImages += 1
            }
        }

        // End of entries
        fillSRAM(0, from: entryOffset, to: entryOffset + Self.entrySize)

        if (Module.debug) {
            Self.logger.info("FinalGROM99: menu for \(currentFolderURL?.path ?? "(no folder)"): \(totalEntries) entries")
        }
        return (totalImages + subprograms == 1) && folderStack.isEmpty
    }

    private func addFolderEntry(name: String, displayName: String) -> Int {
        guard (pathLength + 13 <= Self.maxPathLength) else {
            return 0  // Too deep
        }
        // Folders with a dot in their name are skipped, but ".." is kept
        if (name != ".." && name.contains(".")) {
            return 0
        }
        var entry = Self.fileNameField(name)
        entry.append(0xff)                                      // Folder type
        entry.append(0x01)
        entry.append(UInt8(Self.restartAddress >> 8))           // Restart the browser
        entry.append(UInt8(Self.restartAddress & 0x00ff))
        // The card shows the short name; this shows the Mac's name, in the browser's character set
        entry.append(contentsOf: Self.displayText("/ " + displayName, length: Self.entryNameLength))
        writeEntry(entry)
        return 1
    }

    /// genProgEntries(): one entry per program in the image's menu, or one "NAME*" entry for an
    /// autostarting GROM image. Returns the number of entries added.
    private func addProgramEntries(_ item: FolderItem) -> Int {
        let base = item.shortBase
        guard (item.shortExtension == "BIN"), (item.size <= Self.maxImageSize), let last = base.last else {
            return 0
        }
        // A second ROM bank isn't an image of its own
        if (last == "D" && item.size == 8192) {
            return 0
        }
        let isGrom = (last == "G")
        var imageType: UInt16 = isGrom ? 0x0000 : 0xff00

        guard let file = try? FileHandle(forReadingFrom: item.url) else {
            return 0
        }
        defer {
            try? file.close()
        }

        // Find the header: ROM images have it at the start; GROM images in any 8K bank
        var position = 0
        var header: [UInt8] = []
        var next = 0
        while (true) {
            header = Self.read(file, at: position, count: 12)
            if (header.count < 8) {
                return 0  // Bad image
            }
            header += [UInt8](repeating: 0, count: 12 - header.count)
            if (!isGrom && (header[0] != 0xaa || header[6] < 0x60 || header[6] >= 0x80)) {
                return 0  // Not a ROM image
            }
            if (isGrom && header[0] == 0xaa && header[1] >= 0x80) {
                return addAutostartEntry(item, file: file, header: header, position: position)
            }
            next = (Int(header[6]) << 8) | Int(header[7])
            if (!isGrom || (header[0] == 0xaa && next >= 0x6000)) {
                break
            }
            position += 0x2000
        }

        if (isGrom && header[10] >= 0x60) {
            subprograms += 1
        }

        switch (header[3]) {
        case UInt8(ascii: "G"):
            imageType |= UInt16(Self.modeGRAM)
        case UInt8(ascii: "R"):
            imageType |= UInt16(Self.modeRAM)
        case UInt8(ascii: "X"):
            imageType |= UInt16(Self.modeRAM | Self.modeGRAM)
        default:
            break
        }

        var added = 0
        while (next != 0) {
            if (totalEntries == 0) {
                saveFile(item)  // Might be the only image
            }
            let offset = next - 0x6000
            if (offset < 0 || offset > item.size || totalEntries >= Self.maxEntries) {
                break
            }
            var record = Self.read(file, at: offset, count: 6 + Self.entryNameLength)
            record += [UInt8](repeating: 0, count: 6 + Self.entryNameLength - record.count)
            next = (Int(record[0]) << 8) | Int(record[1])

            var entry = Self.fileNameField(base)
            entry.append(UInt8(imageType >> 8))
            entry.append(UInt8(imageType & 0x00ff))
            entry.append(record[2])  // Start address
            entry.append(record[3])
            var name = Array(record[5...])
            var length = Int(record[4])
            if (length >= 2 && name.first == UInt8(ascii: "\"") && name[min(length, name.count) - 1] == UInt8(ascii: "\"")) {
                name.removeFirst()
                length -= 2
            }
            for index in 0..<Self.entryNameLength {
                entry.append((index < length && index < name.count) ? name[index] : UInt8(ascii: " "))
            }
            writeEntry(entry)
            added += 1
        }
        return added
    }

    /// genAutostartEntry(): GROM images that start themselves usually have no menu.
    private func addAutostartEntry(_ item: FolderItem, file: FileHandle, header: [UInt8], position: Int) -> Int {
        let imageType: UInt16 = (header[3] == UInt8(ascii: "G")) ? (0xff00 | UInt16(Self.modeGRAM)) : 0x0000
        let extended = Self.read(file, at: position + 12, count: 16)
        guard (extended.count == 16) else {
            return 0
        }
        saveFile(item)

        // The firmware checks offsets 8 and 11 of these bytes, and calls them >6010 and >6013
        var index = 8
        if (extended[index] == 0) {
            index = 11
        }
        if (extended[index] == 0) {
            return 0  // No start address
        }
        let start = 0x6008 + index

        var entry = Self.fileNameField(item.shortBase)
        entry.append(UInt8(imageType >> 8))
        entry.append(UInt8(imageType & 0x00ff))
        entry.append(UInt8(start >> 8))
        entry.append(UInt8(start & 0xff))
        let name = (item.name as NSString).deletingPathExtension
        entry.append(contentsOf: Self.displayText(String(name.prefix(Self.entryNameLength - 1)) + "*",
                                                  length: Self.entryNameLength))
        writeEntry(entry)
        return 1
    }

    private func writeEntry(_ entry: [UInt8]) {
        guard (totalEntries < Self.maxEntries) else {
            return
        }
        copyIntoSRAM(Data(entry), at: entryOffset)
        entryOffset += Self.entrySize
        totalEntries += 1
    }

    /// The 8-byte file name field: the short name, zero-padded.
    private static func fileNameField(_ name: String) -> [UInt8] {
        var field = Array(name.utf8.prefix(8))
        field += [UInt8](repeating: 0, count: 8 - field.count)
        return field
    }

    /// Text for the browser's font, which only has characters >20->5F: upper case, space-padded.
    private static func displayText(_ text: String, length: Int) -> [UInt8] {
        var bytes: [UInt8] = []
        for scalar in text.uppercased().unicodeScalars {
            if (bytes.count == length) {
                break
            }
            bytes.append((scalar.value >= 0x20 && scalar.value <= 0x5f) ? UInt8(scalar.value) : UInt8(ascii: "_"))
        }
        bytes += [UInt8](repeating: UInt8(ascii: " "), count: length - bytes.count)
        return bytes
    }


    // MARK: - Loading (loader.c loadImage)

    private func loadImage() {
        var name = Array(selectionName())
        let config = selection[9]
        romDumpURL = nil
        gromDumpURL = nil

        // writeSize(0x80): no GROMs
        gromMask = 0
        bank = 0
        ramBank = 0

        var fileNames: [String] = []
        var gromSize = 0
        if (name.last == "G") {
            let item = findFile(String(name), extension: "BIN")
            gromSize = loadFile(item, at: Self.gromBase + 0x6000, maxSize: Self.maxGromImageSize)
            if (gromSize > 0), let item = item {
                fileNames.append(item.name)
            }
            if (gromSize > 0 && (config & Self.modeGRAM) != 0) {
                gromDumpURL = item?.url
            }
            let banks = (gromSize + 8191) / 8192
            gromMask = (1 << banks) - 1
            name[name.count - 1] = "C"  // Load the matching ROM banks
        }

        // writeSize(0x00): ROM from bank 0; a C file may be followed by its D bank
        bankMask = 0
        var romSize = 0
        for count in 0..<2 {
            guard let lastCharacter = name.last else {
                break
            }
            let item = findFile(String(name), extension: "BIN")
            let size = loadFile(item, at: romSize, maxSize: Self.maxImageSize - romSize)
            if (size == 0) {
                break
            }
            if let item = item {
                fileNames.append(item.name)
            }
            romDumpURL = ((config & Self.modeRAM) != 0 && count == 0) ? item?.url : nil
            romSize += size
            if (count > 0 || lastCharacter != "C") {
                break
            }
            name[name.count - 1] = "D"
        }

        let banks = (romSize + 8191) / 8192
        if (banks > 0) {
            // The next power of two, less one
            var mask = 1
            while (mask < banks) {
                mask <<= 1
            }
            bankMask = mask - 1
        } else {
            // GROM only: >6000 reads >9999, which the TI looks for to know the load is done
            sram.bytes[0] = 0x99
            sram.bytes[1] = 0x99
        }
        bank = 0
        ramBank = 0

        imageSize = gromSize + romSize
        loadedFileNames = fileNames
        loadedGromSize = gromSize
        loadedRomSize = romSize
        if (imageSize == 0) {
            halt("Unable to load image \(String(name)) from \(currentFolderURL?.path ?? "(no folder)")")
            return
        }

        // setConfig(): RAM and GRAM modes come from the type the TI sent
        isRAMMode = ((config >> 4) & 0x01) != 0
        isGRAMMode = ((config >> 4) & 0x02) != 0
        if (Module.debug) {
            Self.logger.info("FinalGROM99: loaded \(String(name)): GROM \(gromSize) bytes, ROM \(romSize) bytes, mask >\(bankMask), RAM \(isRAMMode), GRAM \(isGRAMMode)")
        }
        startReceiving(.image)
        saveLastSelection()
    }

    /// Copies a file into SRAM. Returns its size, or 0 if it's missing.
    private func loadFile(_ item: FolderItem?, at address: Int, maxSize: Int) -> Int {
        guard let item = item, (maxSize > 0), let data = try? Data(contentsOf: item.url) else {
            return 0
        }
        let count = min(data.count, maxSize)
        copyIntoSRAM(data.prefix(count), at: address)
        return count
    }


    // MARK: - Help viewer (loader.c loadHelp)

    /// Loads the help viewer and the image's .TXT file. Returns false (keeping the menu) if there's no text.
    private func loadHelp() -> Bool {
        guard let item = findFile(selectionName(), extension: "TXT"), let text = try? Data(contentsOf: item.url) else {
            return false
        }

        gromMask = 0
        bankMask = 0
        bank = 0
        ramBank = 0

        // DIS/VAR 38 text becomes 40-column lines: a space, 38 characters and a space
        var output = [UInt8](helpViewer)
        let maxLines = (0x2000 - helpViewer.count - 44) / 40
        var mode = 2            // 0 = text, 1 = line break, 2 = color line
        var color: UInt8 = 0x17
        var line = 0
        var totalLines = 0
        textLoop: for (index, byte) in text.enumerated() {
            if (byte == 10 || byte == 13) {
                mode = 1
            }
            if (mode == 2) {
                // An optional first line ">fb" sets the colors
                if (index == 0 && byte != UInt8(ascii: ">")) {
                    mode = 0
                } else if let digit = Self.hexDigit(byte) {
                    color = (color << 4) &+ digit
                }
            }
            if (mode == 1) {
                if (line > 0) {
                    while (line < 40) {
                        output.append(UInt8(ascii: " "))
                        line += 1
                    }
                    line = 0
                }
                if (byte != 10 && byte != 13) {
                    mode = 0
                }
            }
            if (mode == 0) {
                if (line == 0) {
                    output.append(UInt8(ascii: " "))
                    line += 1
                    totalLines += 1
                    if (totalLines > maxLines) {
                        break textLoop
                    }
                }
                output.append(byte)
                line += 1
                if (line == 39) {
                    output.append(UInt8(ascii: " "))
                    line = 0
                }
            }
        }
        // Finish the last line, then the end-of-text marker and the color
        for _ in line..<max(line, 38) {
            output.append(UInt8(ascii: " "))
        }
        output += [0x7f, UInt8(ascii: " "), 0x00, 0x00, 0x07, color]

        copyIntoSRAM(Data(output.prefix(0x2000)), at: 0)
        return true
    }

    private static func hexDigit(_ byte: UInt8) -> UInt8? {
        switch byte {
        case UInt8(ascii: "0")...UInt8(ascii: "9"):
            return byte - UInt8(ascii: "0")
        case UInt8(ascii: "A")...UInt8(ascii: "F"):
            return byte - UInt8(ascii: "A") + 10
        case UInt8(ascii: "a")...UInt8(ascii: "f"):
            return byte - UInt8(ascii: "a") + 10
        default:
            return nil
        }
    }


    // MARK: - Dumping (loader.c dumpImage)

    /// Writes RAM and/or GRAM back over the files they came from. As on the card, files keep their size.
    private func dumpImage() {
        guard (romDumpURL != nil || gromDumpURL != nil) else {
            halt("Nothing to dump: the image wasn't loaded in RAM or GRAM mode")
            return
        }
        if let url = gromDumpURL {
            dump(to: url, from: Self.gromBase + 0x6000)
        }
        if let url = romDumpURL {
            dump(to: url, from: 0)
        }
        startReceiving(.image)
    }

    private func dump(to url: URL, from address: Int) {
        do {
            let file = try FileHandle(forWritingTo: url)
            defer {
                try? file.close()
            }
            let fileSize = Int(try file.seekToEnd())
            let count = min(fileSize, imageSize, Self.sramSize - address)
            try file.seek(toOffset: 0)
            try file.write(contentsOf: Data(UnsafeBufferPointer(rebasing: sram.bytes[address..<(address + count)])))
            if (Module.debug) {
                Self.logger.info("FinalGROM99: dumped \(count) bytes to \(url.path)")
            }
        } catch {
            print("FinalGROM99: Unable to dump to \(url.path): \(error.localizedDescription)")
        }
    }


    // MARK: - SRAM helpers

    private func copyIntoSRAM<D: DataProtocol>(_ data: D, at address: Int) {
        var target = address
        for byte in data {
            guard (target < Self.sramSize) else {
                break
            }
            sram.bytes[target] = byte
            target += 1
        }
    }

    private func fillSRAM(_ value: UInt8, from start: Int, to end: Int) {
        for address in start..<min(end, Self.sramSize) {
            sram.bytes[address] = value
        }
    }

    private static func read(_ file: FileHandle, at offset: Int, count: Int) -> [UInt8] {
        do {
            try file.seek(toOffset: UInt64(offset))
            return [UInt8](try file.read(upToCount: count) ?? Data())
        } catch {
            return []
        }
    }
}
