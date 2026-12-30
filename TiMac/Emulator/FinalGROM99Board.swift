//
//  FinalGROM99Board.swift
//  TiMac
//
//  The FinalGROM 99 cartridge (github.com/endlos99/finalgrom99, firmware 1.3): 1 MB of SRAM that a
//  microcontroller fills from an SD card. Here the SD card is a folder on the Mac.
//
//  The CPLD logic follows vhdl/src/basic.vhdl and the microcontroller follows avr/loader.c and
//  avr/finalgrom.c. The TI-side programs (image browser, GROM wrapper and help viewer from ti/)
//  come from the .rpk; they're GPL v3.
//
//  It also has the 2.0 Beta 1 additions (github.com/hexbus/finalgrom99, branch beta1): prepared
//  .GCR/.GCS images up to 128 MB, whose adapted programs ask for each 8K bank through a mailbox at
//  >7FF8->7FFF and wait in RAM until it's loaded (vhdl/gigacart/logic.vhdl, avr/gigacart/). The
//  cartridge holds only part of such an image in SRAM; here the whole image is at hand, so every
//  request is answered at once. The 2.0 beta drops RAM banks, GRAM, help and reload/dump for space;
//  they're all kept here.
//
//  This file is a modified Swift port of that CPLD and microcontroller code:
//  Copyright (c) 2017 Ralph Benzinger <r@0x01.de>; 2.0 beta changes from github.com/hexbus/finalgrom99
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
    // Emulator only: ROM images over 1 MB (Gigacart videos) run from the file, up to 8 data bits as GigacartBoard
    private static let maxLargeImageSize = 1 << 33
    private static let largeStorage = CartridgeBank.Storage.boardData(1)

    // avr/loader.c
    private static let menuProgramSize = 0x0a00     // Entries start at >6A00
    private static let entrySize = 32
    private static let entryNameLength = 20
    private static let maxEntries = 9 * 19
    private static let selectionLength = 12         // "FILENAMEttaa"
    private static let restartAddress: UInt16 = 0x6020
    private static let maxPathLength = 127

    // 2.0 beta: prepared images (avr/gigacart/loader-giga.inc genGigaEntry)
    private static let maxPreparedSize = 128 * 0x100000
    private static let selectPrepared: UInt8 = 0x05     // Type low nibble; the high nibble is 0 = .GCR, 1 = .GCS
    private static let preparedExtensions = ["GCR", "GCS"]
    private static let statusLength = 30                // The browser's two status rows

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
    private static let lastSelectionNameKey = "FinalGROM99LastSelectionName"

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
    fileprivate enum State: Int, Codable {
        case menu       // Waiting for a selection from the image browser
        case help       // Help viewer running; waiting for its one-byte "done" signal
        case image      // Image running; waiting for a reload or dump request
        case prepared   // Prepared (2.0) image running; serving its bank requests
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
    /// The menu name of the image running (the file's name when no menu listed it), nil in the browser
    private(set) var loadedImageName: String?
    // Each menu entry's name, by its first 12 bytes (the selection the TI sends back)
    private var entryNames: [[UInt8]: String] = [:]
    private var loadedGromSize = 0
    private var loadedRomSize = 0

    private var waitCycles = 0

    // Emulator only: the running ROM image over 1 MB, read from its file, and its bank list for the Module Explorer
    @ReadByWindows private var largeImage: MappedFile?
    private var largeBanks: [CartridgeBank]?

    // 2.0 beta: the browser's status rows (blank keeps the color stripe), and where they are in its program
    private var statusText = ""
    private var detailText = ""
    private let statusOffset: Int?
    private let detailOffset: Int?

    // 2.0 beta: the running prepared image, and the CPLD's mailbox (vhdl/gigacart/logic.vhdl)
    private var preparedImage: PreparedImage?
    private var logicalBank = 0             // 14 bits: the bank requested, then the bank selected
    private var isBankValid = true
    private var hasFault = false            // A read from a bank that isn't loaded
    private var isMailboxSession = false    // >7FF8 written: mailbox reads give the status
    private var isSelectArmed = false       // >7FFC written: the next even-byte ROM write selects a bank
    private var requestEpoch = false
    private var ackEpoch = false
    private var requestCount = 0


    init(menuProgram: Data, gromWrapper: Data, helpViewer: Data, folderURL: URL?) {
        self.menuProgram = menuProgram
        self.gromWrapper = gromWrapper
        self.helpViewer = helpViewer
        self.folderURL = folderURL
        statusOffset = menuProgram.range(of: Data("SELECT GIGACART TO PREPARE".utf8)).map { $0.lowerBound - menuProgram.startIndex }
        detailOffset = menuProgram.range(of: Data("GIGACART DETAILS".utf8)).map { $0.lowerBound - menuProgram.startIndex }
        super.init(rom: nil, ram: nil, bankSize: 0x2000, maxBanks: 1)
    }


    // MARK: - Cartridge port

    override func readByte(_ offset: Int) -> UInt8 {
        guard isOnline else {
            return 0
        }
        if (state == .prepared) {
            return readPrepared(offset)
        }
        if let image = largeImage {
            return image.byte((bank << 13) | offset)
        }
        if (isRAMMode && (offset & 0x1000) != 0) {
            return sram.bytes[(ramBank << 13) | offset]
        }
        return sram.bytes[(bank << 13) | offset]
    }

    override func writeByte(_ offset: Int, _ value: UInt8) {
        if (state == .prepared) {
            writePrepared(offset, value)
            return
        }
        // The selection latch takes A12 as the clock and A8-A1 as the byte
        let selectBit = (offset & 0x1000) != 0
        if (selectBit && !selectClock) {
            receive(UInt8((offset >> 1) & 0xff))
        }
        selectClock = selectBit

        if (largeImage != nil) {
            // Gigacart banking: both bytes latch (the even, high byte last), and the data's
            // low bits extend A14-A3 past 4096 banks
            bank = ((Int(value) << 12) | ((offset >> 1) & 0x0fff)) & bankMask
        } else if ((offset & 0x0001) != 0) {
            // Banks latch on the first (odd) byte of the write; only A7-A1 count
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
        // nil where the card doesn't drive the bus: the console reads 0 (no GROM there), and a
        // GRAM Kracker the card sits in shows through
        guard isOnline else {
            return nil
        }
        let grom = Int(address >> 13) - 3
        guard (grom >= 0), ((gromMask >> grom) & 1) != 0 else {
            return nil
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
        return state == .image || state == .prepared
    }

    /// The running image's files, for Show in Finder; they were found in the folder being browsed.
    var loadedFileURLs: [URL] {
        guard isImageLoaded, let folder = currentFolderURL else {
            return []
        }
        return loadedFileNames.map { folder.appendingPathComponent($0) }
    }

    override func inspectionBanks() -> [CartridgeBank] {
        if let banks = largeBanks {
            return banks
        }
        if let image = largeImage {
            // Up to a million banks: build the list once
            let count = bankMask + 1
            let banks = (0..<count).map { bank in
                CartridgeBank(storage: Self.largeStorage, offset: bank << 13, size: min(0x2000, max(0, image.size - (bank << 13))),
                              title: "ROM bank \(bank)", address: 0x6000, isGROM: false, isWritable: false)
            }
            largeBanks = banks
            return banks
        }
        var banks: [CartridgeBank] = []
        // The SRAM's ROM banks, as the CPLD pages them
        for bank in 0...bankMask {
            let title: String
            switch state {
            case .menu:
                title = "Image browser"
            case .help:
                title = "Help viewer"
            case .prepared:
                title = "Prepared bank \(logicalBank)"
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

    override func mappedBanks() -> [CartridgeBank]? {
        guard (largeImage != nil) else {
            return nil
        }
        let banks = inspectionBanks()
        return (bank < banks.count) ? [banks[bank]] : []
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

    override func romBankNumber(_ bank: CartridgeBank) -> Int? {
        return bank.isGROM || bank.isWritable || bankMask == 0 ? nil : bank.offset >> 13
    }

    override func inspectByte(_ bank: CartridgeBank, _ index: Int) -> UInt8 {
        switch bank.storage {
        case .boardRAM:
            let address = bank.offset + index
            return (address < sram.capacity) ? sram.bytes[address] : 0
        case .boardData(0):
            return (index < helpViewer.count) ? helpViewer[helpViewer.startIndex + index] : 0
        case Self.largeStorage:
            let address = bank.offset + index
            // One load: the CPU thread can replace the image between two
            guard let image = largeImage, address < image.size else { return 0 }
            return image.byte(address)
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
        case .prepared:
            stateText = "Running a prepared image"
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
        case .prepared:
            if let image = preparedImage {
                rows.append(ModuleInfoRow(label: "Image", value: selectionName()))
                rows.append(ModuleInfoRow(label: "Files", value: image.fileNames.joined(separator: ", ")))
                rows.append(ModuleInfoRow(label: "ROM", value: "\(Self.sizeText(image.bankCount * 0x2000)) in \(image.bankCount) banks"))
                rows.append(ModuleInfoRow(label: "Patched banks", value: "\(image.overlay.count)"))
            }
            rows.append(ModuleInfoRow(label: "Bank", value: isBankValid ? "\(logicalBank)" : "\(logicalBank) (not in the image)"))
            rows.append(ModuleInfoRow(label: "Bank requests", value: "\(requestCount)"))
            if (hasFault) {
                rows.append(ModuleInfoRow(label: "Fault", value: "Read from a bank that isn't in the image"))
            }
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

    override func saveExtraState() -> Data? {
        return encodeExtraState()
    }

    override func restoreExtraState(_ data: Data) {
        decodeExtraState(data)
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
        loadedImageName = nil
        romDumpURL = nil
        gromDumpURL = nil
        imageSize = 0
        statusText = ""
        detailText = ""
        endPrepared()
        endLargeImage()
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
              let fileName = UserDefaults.standard.string(forKey: Self.lastSelectionFileKey) else {
            return false
        }
        for name in folders {
            guard let folder = currentListing().first(where: { $0.isDirectory && $0.name == name }) else {
                folderStack = []
                return false
            }
            folderStack.append(folder)
        }
        guard var item = currentListing().first(where: { !$0.isDirectory && $0.name == fileName }) else {
            folderStack = []
            return false
        }
        var selected = UserDefaults.standard.data(forKey: Self.lastSelectionKey)
        if (selected == nil) {
            // The library names a cartridge by its C file, but only its G file loads the GROMs and the ROMs
            if (item.typeLetter == "C" || item.typeLetter == "D"), let grom = findCompanion(of: item, letter: "G"),
               let first = firstSelection(of: grom) {
                item = grom
                selected = first
            } else {
                selected = firstSelection(of: item)
            }
        }
        guard let saved = selected, (saved.count == Self.selectionLength) else {
            folderStack = []
            return false
        }
        // The file's current short name, with the saved type bytes after it
        selection.replaceSubrange(0..<Self.selectionLength, with: saved)
        let name = Array(item.shortBase.utf8.prefix(8))
        for index in 0..<8 {
            selection[index] = (index < name.count) ? name[index] : 0
        }
        // No menu was built this time to name it; loadImage() saves the selection again
        let savedName = UserDefaults.standard.string(forKey: Self.lastSelectionNameKey)
        loadImage()
        if (state != .image) {
            // The file couldn't be read: come back online in the browser instead of halting
            isOnline = true
            folderStack = []
            return false
        }
        if let name = savedName {
            loadedImageName = name
            UserDefaults.standard.set(name, forKey: Self.lastSelectionNameKey)
        }
        return true
    }

    /// The settings that start the board in an image rather than its browser (`CartridgeModel.startsFinalGROM99Image`),
    /// as if its first program had been chosen. `folders` lead to it from the card's root.
    static func startSettings(folders: [String], fileName: String) -> [String: Any] {
        [lastSelectionFoldersKey: folders, lastSelectionFileKey: fileName]
    }
    static let selectionKeys = [lastSelectionFoldersKey, lastSelectionFileKey, lastSelectionKey, lastSelectionNameKey]

    /// What the browser sends for an image's first program. Writes its entries over the menu, before an image loads there.
    private func firstSelection(of item: FolderItem) -> Data? {
        totalEntries = 0
        subprograms = 0
        entryNames = [:]
        entryOffset = 0
        guard addProgramEntries(item) > 0 else { return nil }
        return Data((0..<Self.selectionLength).map { sram.bytes[$0] })
    }

    /// Remembers the image just loaded, for `restoreLastSelection()` at the next launch.
    private func saveLastSelection() {
        // A prepared image starts from the browser, so it isn't restored
        guard (state == .image), let item = findFile(selectionName(), extension: "BIN") else {
            Self.clearLastSelection()
            return
        }
        UserDefaults.standard.set(folderStack.map { $0.name }, forKey: Self.lastSelectionFoldersKey)
        UserDefaults.standard.set(item.name, forKey: Self.lastSelectionFileKey)
        UserDefaults.standard.set(Data(selection.prefix(Self.selectionLength)), forKey: Self.lastSelectionKey)
        UserDefaults.standard.set(loadedImageName, forKey: Self.lastSelectionNameKey)
    }

    private static func clearLastSelection() {
        UserDefaults.standard.removeObject(forKey: lastSelectionFoldersKey)
        UserDefaults.standard.removeObject(forKey: lastSelectionFileKey)
        UserDefaults.standard.removeObject(forKey: lastSelectionKey)
        UserDefaults.standard.removeObject(forKey: lastSelectionNameKey)
    }


    // MARK: - Receiving (wire.c receiveBytes)

    private func receive(_ byte: UInt8) {
        switch state {
        case .menu:
            receiveSelectionByte(byte)
        case .help:
            // Any byte means the help viewer is done
            isSelectionPending = true
        case .prepared:
            break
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
            case Self.selectPrepared:
                loadPrepared()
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
        case .prepared, .halted:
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
        /// The Mac's name without its extension, upper case. Emulator only: the card applies the
        /// G/C/D rules to the 8.3 name, where TEPHOS9T9-G.BIN is TEPHOS~1 and loses its G.
        var typeBase: String {
            return (name as NSString).deletingPathExtension.uppercased()
        }
        /// G (GROM), C (ROM with a D bank to follow), D, or another letter (ROM)
        var typeLetter: Character? {
            return typeBase.last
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

    /// The image paired with `item` by its Mac name: FOO-G.bin's ROM is FOO-C.bin, whose second bank is FOO-D.bin.
    private func findCompanion(of item: FolderItem, letter: Character) -> FolderItem? {
        let typeBase = String(item.typeBase.dropLast()) + String(letter)
        return currentListing().first { !$0.isDirectory && $0.shortExtension == "BIN" && $0.typeBase == typeBase }
    }


    // MARK: - Menu (loader.c genMenu)

    /// Writes the GROM wrapper, the browser program and one entry per program found.
    /// Returns true if the root folder holds just one image, which should be loaded right away.
    private func generateMenu() -> Bool {
        endLargeImage()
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
        // 2.0 beta: the status rows, blank unless a prepared image failed to start
        if let offset = statusOffset {
            copyIntoSRAM(Self.displayText(statusText, length: Self.statusLength), at: offset)
        }
        if let offset = detailOffset {
            copyIntoSRAM(Self.displayText(detailText, length: Self.statusLength), at: offset)
        }

        cachedListing = nil
        totalEntries = 0
        entryNames = [:]
        subprograms = 0
        entryOffset = Self.menuProgramSize
        var totalImages = 0
        var hasPrepared = false
        var hasFolder = false

        if (!folderStack.isEmpty) {
            _ = addFolderEntry(name: "..", displayName: "..")
        }
        for item in currentListing() {
            guard (totalEntries < Self.maxEntries) else {
                break
            }
            let isPrepared = !item.isDirectory && Self.preparedExtensions.contains(item.shortExtension)
            let added = item.isDirectory ? addFolderEntry(name: item.shortName, displayName: item.name)
                      : isPrepared ? addPreparedEntry(item) : addProgramEntries(item)
            if (added > 0) {
                totalImages += 1
                hasPrepared = hasPrepared || isPrepared
                hasFolder = hasFolder || item.isDirectory
            }
        }

        // End of entries
        fillSRAM(0, from: entryOffset, to: entryOffset + Self.entrySize)

        if (Module.debug) {
            Self.logger.info("FinalGROM99: menu for \(currentFolderURL?.path ?? "(no folder)"): \(totalEntries) entries")
        }
        // 2.0 beta: not when that one entry is a folder or a prepared image
        return (totalImages + subprograms == 1) && folderStack.isEmpty && !hasPrepared && !hasFolder
    }

    /// genGigaEntry() (2.0 beta): one entry for a prepared image, which restarts the browser while it loads.
    private func addPreparedEntry(_ item: FolderItem) -> Int {
        guard (item.size > 0), (item.size <= Self.maxPreparedSize), (item.size % 0x2000 == 0),
              let kind = Self.preparedExtensions.firstIndex(of: item.shortExtension) else {
            return 0
        }
        var entry = Self.fileNameField(item.shortBase)
        entry.append(0xff)
        entry.append(Self.selectPrepared | UInt8(kind << 4))
        entry.append(UInt8(Self.restartAddress >> 8))
        entry.append(UInt8(Self.restartAddress & 0x00ff))
        entry.append(contentsOf: Self.displayText(item.name, length: Self.entryNameLength))
        writeEntry(entry)
        return 1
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
        guard (item.shortExtension == "BIN"), let last = item.typeLetter,
              (item.size <= Self.maxImageSize || Self.isLargeImage(item)) else {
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

            var entry = Self.fileNameField(item.shortBase)
            entry.append(UInt8(imageType >> 8))
            entry.append(UInt8(imageType & 0x00ff))
            entry.append(record[2])  // Start address
            entry.append(record[3])
            var name = Array(record[5...])
            var length = Int(record[4])
            if (Self.isLargeImage(item)) {
                // Gigacart videos all call themselves "MOVIE TEST": show the file's name instead
                name = Self.displayText((item.name as NSString).deletingPathExtension, length: Self.entryNameLength)
                length = name.count
            }
            if (length >= 2 && name.first == UInt8(ascii: "\"") && name[min(length, name.count) - 1] == UInt8(ascii: "\"")) {
                name.removeFirst()
                length -= 2
            }
            for index in 0..<Self.entryNameLength {
                let character = (index < length && index < name.count) ? name[index] : UInt8(ascii: " ")
                // 2.0 beta: upper case, as the browser's font has no lower case
                entry.append((character >= 0x61 && character <= 0x7a) ? character - 0x20 : character)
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

        // >6010 (module autostart), else >6013 (menu autostart), in the GROM holding the header.
        // 2.0 beta fix: 1.3 checked >6014 and >6017 but called them >6010 and >6013.
        var index = 4
        if (extended[index] == 0) {
            index = 7
        }
        if (extended[index] == 0) {
            return 0  // No start address
        }
        let start = 0x6000 + position + 12 + index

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
        if (entry.count > Self.selectionLength) {
            let name = String(decoding: entry[Self.selectionLength...], as: UTF8.self).trimmingCharacters(in: .whitespaces)
            entryNames[Array(entry.prefix(Self.selectionLength))] = name
        }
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
        let name = Array(selectionName())
        let config = selection[9]
        romDumpURL = nil
        gromDumpURL = nil
        endLargeImage()

        // writeSize(0x80): no GROMs
        gromMask = 0
        bank = 0
        ramBank = 0

        var fileNames: [String] = []
        var gromSize = 0
        let selected = findFile(String(name), extension: "BIN")
        var romItem = selected
        if let item = selected, (item.typeLetter == "G") {
            gromSize = loadFile(item, at: Self.gromBase + 0x6000, maxSize: Self.maxGromImageSize)
            if (gromSize > 0) {
                fileNames.append(item.name)
            }
            if (gromSize > 0 && (config & Self.modeGRAM) != 0) {
                gromDumpURL = item.url
            }
            let banks = (gromSize + 8191) / 8192
            gromMask = (1 << banks) - 1
            romItem = findCompanion(of: item, letter: "C")  // Load the matching ROM banks
        }

        // writeSize(0x00): ROM from bank 0; a C file may be followed by its D bank
        bankMask = 0
        var romSize = 0
        if (gromSize == 0), let item = romItem, Self.isLargeImage(item) {
            // Emulator only: over 1 MB, the image stays in its file and has no D bank
            largeImage = MappedFile(item.url)
            if let image = largeImage {
                romSize = image.size
                fileNames.append(item.name)
            }
        }
        for count in 0..<2 where (largeImage == nil) {
            guard let item = romItem else {
                break
            }
            let size = loadFile(item, at: romSize, maxSize: Self.maxImageSize - romSize)
            if (size == 0) {
                break
            }
            fileNames.append(item.name)
            romDumpURL = ((config & Self.modeRAM) != 0 && count == 0) ? item.url : nil
            romSize += size
            if (count > 0 || item.typeLetter != "C") {
                break
            }
            romItem = findCompanion(of: item, letter: "D")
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
        rememberImageName()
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

    private func rememberImageName() {
        let fileName = loadedFileNames.first.map { ($0 as NSString).deletingPathExtension }
        let name = entryNames[Array(selection.prefix(Self.selectionLength))] ?? fileName
        loadedImageName = (name?.isEmpty ?? true) ? fileName : name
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
        endLargeImage()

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


    // MARK: - Large images (emulator only)

    /// A ROM image over 1 MB, such as a Gigacart video: more than the card's SRAM, so it's read from the file.
    private static func isLargeImage(_ item: FolderItem) -> Bool {
        return (item.size > maxImageSize) && (item.size <= maxLargeImageSize) && (item.size % 0x2000 == 0) &&
               (item.typeLetter != "G")
    }

    private func endLargeImage() {
        largeImage = nil
        largeBanks = nil
    }

    /// A file mapped read-only into memory, so a 512 MB video isn't read in to start it.
    final class MappedFile {
        let size: Int
        private let base: UnsafeRawPointer

        init?(_ url: URL) {
            let descriptor = open(url.path, O_RDONLY)
            guard (descriptor >= 0) else {
                return nil
            }
            defer {
                close(descriptor)
            }
            var info = stat()
            guard (fstat(descriptor, &info) == 0), (info.st_size > 0) else {
                return nil
            }
            let mapped = mmap(nil, Int(info.st_size), PROT_READ, MAP_PRIVATE, descriptor, 0)
            guard let pointer = mapped, (pointer != MAP_FAILED) else {
                return nil
            }
            size = Int(info.st_size)
            base = UnsafeRawPointer(pointer)
        }

        deinit {
            munmap(UnsafeMutableRawPointer(mutating: base), size)
        }

        /// Banks past the end of an image that isn't a power of two read as >FF.
        @inline(__always) func byte(_ offset: Int) -> UInt8 {
            return (offset < size) ? base.load(fromByteOffset: offset, as: UInt8.self) : 0xff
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


// MARK: - Prepared images (2.0 beta)

extension FinalGROM99Board {
    /// A prepared .GCR/.GCS image with its companions. The GPR predictions and the card's GIR/GIS/BIX
    /// indexes only speed up SD loading, so they aren't read.
    final class PreparedImage {
        let image: Data                     // Mapped from the file: up to 128 MB
        let bankCount: Int
        let bridge: Data                    // The launch bridge from the GLP, run from slot 0
        let overlay: [Int: [(sector: Int, bytes: Data)]]   // GOV replacement sectors by bank
        let fileNames: [String]

        init(image: Data, bridge: Data, overlay: [Int: [(sector: Int, bytes: Data)]], fileNames: [String]) {
            self.image = image
            self.bankCount = image.count / 0x2000
            self.bridge = bridge
            self.overlay = overlay
            self.fileNames = fileNames
        }
    }

    private struct PreparedError: Error {
        let detail: String
    }

    // MARK: CPLD (vhdl/gigacart/logic.vhdl)

    /// The mailbox status: fault, ACK epoch, request epoch, and bit 0 set when the request is answered.
    private var mailboxStatus: UInt8 {
        return (hasFault ? 0x80 : 0) | (ackEpoch ? 0x04 : 0) | (requestEpoch ? 0x02 : 0) | ((requestEpoch == ackEpoch) ? 0x01 : 0)
    }

    fileprivate func readPrepared(_ offset: Int) -> UInt8 {
        // After SELECT is armed every read gives the status (the TMS9900 reads before it writes)
        if (isSelectArmed || (isMailboxSession && (offset & 0x1ff8) == 0x1ff8)) {
            return mailboxStatus
        }
        if (!isBankValid) {
            hasFault = true
        }
        return hasFault ? 0 : sram.bytes[offset]    // The selected bank is copied into slot 0
    }

    fileprivate func writePrepared(_ offset: Int, _ value: UInt8) {
        // Only the even (second) byte of a word write counts; raw bank writes do nothing
        guard ((offset & 0x0001) == 0) else {
            return
        }
        if (isSelectArmed) {
            // SELECT: the bank is the data's low two bits, then A3-A14
            isSelectArmed = false
            selectBank((Int(value & 0x03) << 12) | ((offset >> 1) & 0x0fff))
            return
        }
        guard ((offset & 0x1ff8) == 0x1ff8), (requestEpoch == ackEpoch) else {
            return
        }
        switch (offset & 0x0006) {
        case 0x0:       // >7FF8: bank, low byte
            logicalBank = (logicalBank & 0x3f00) | Int(value)
            isMailboxSession = true
        case 0x2:       // >7FFA: bank, high six bits
            logicalBank = (logicalBank & 0x00ff) | (Int(value & 0x3f) << 8)
        case 0x4:       // >7FFC: arm SELECT
            isMailboxSession = false
            isSelectArmed = true
        default:        // >7FFE: COMMIT
            if (isMailboxSession) {
                requestEpoch.toggle()
                serviceRequest()
            }
        }
    }

    /// The microcontroller loads the requested bank and acknowledges it. Here every bank is at hand,
    /// so the ACK is immediate. A bank past the end of the image is never acknowledged, as on the card.
    private func serviceRequest() {
        requestCount += 1
        guard let image = preparedImage, (logicalBank < image.bankCount) else {
            print("FinalGROM99: Prepared image asked for bank \(logicalBank), which it doesn't have")
            Self.logger.error("FinalGROM99: prepared image asked for bank \(logicalBank)")
            return
        }
        ackEpoch = requestEpoch
    }

    /// Maps a logical bank at >6000 by copying it, with its GOV patches, into SRAM slot 0.
    private func selectBank(_ newBank: Int) {
        logicalBank = newBank
        guard let image = preparedImage, (newBank < image.bankCount) else {
            isBankValid = false
            return
        }
        isBankValid = true
        let start = newBank * 0x2000
        image.image.withUnsafeBytes { raw in
            sram.bytes.baseAddress!.update(from: raw.baseAddress!.assumingMemoryBound(to: UInt8.self) + start, count: 0x2000)
        }
        for (sector, bytes) in image.overlay[newBank] ?? [] {
            copyIntoSRAM(bytes, at: sector * 512)
        }
    }

    // MARK: Microcontroller (avr/gigacart/video-session.inc profile_session)

    /// Starts the selected prepared image: the launch bridge goes into slot 0, where the browser,
    /// waiting at >6000, finds it and jumps to >6020. On an error the browser comes back with the
    /// reason in its status rows.
    fileprivate func loadPrepared() {
        let name = selectionName()
        let kind = Int(selection[9] >> 4) & 0x03
        do {
            guard (kind < Self.preparedExtensions.count) else {
                throw PreparedError(detail: "UNKNOWN IMAGE TYPE")
            }
            let prepared = try readPreparedImage(name, extension: Self.preparedExtensions[kind])
            endPrepared()
            endLargeImage()
            preparedImage = prepared
            gromMask = 0
            bankMask = 0
            bank = 0
            ramBank = 0
            isRAMMode = false
            isGRAMMode = false
            romDumpURL = nil
            gromDumpURL = nil
            loadedFileNames = prepared.fileNames
            rememberImageName()
            fillSRAM(0, from: 0, to: 0x2000)
            copyIntoSRAM(prepared.bridge, at: 0)
            state = .prepared
            statusText = ""
            detailText = ""
            Self.clearLastSelection()
            if (Module.debug) {
                Self.logger.info("FinalGROM99: started prepared image \(name): \(prepared.bankCount) banks, \(prepared.overlay.count) patched")
            }
        } catch let error as PreparedError {
            print("FinalGROM99: Unable to start \(name): \(error.detail)")
            statusText = "PROFILE STARTUP ERROR"
            detailText = error.detail
            enterMenu()
        } catch {
            statusText = "PROFILE STARTUP ERROR"
            detailText = error.localizedDescription
            enterMenu()
        }
    }

    /// Leaves prepared mode: the CPLD's mailbox and bank state reset with its personality.
    fileprivate func endPrepared() {
        if (state == .prepared) {
            state = .menu
        }
        preparedImage = nil
        logicalBank = 0
        isBankValid = true
        hasFault = false
        isMailboxSession = false
        isSelectArmed = false
        requestEpoch = false
        ackEpoch = false
        requestCount = 0
    }

    /// Reads and checks the image and its GLP and GOV companions.
    private func readPreparedImage(_ name: String, extension ext: String) throws -> PreparedImage {
        guard let item = findFile(name, extension: ext) else {
            throw PreparedError(detail: "MISSING \(name).\(ext)")
        }
        guard let image = try? Data(contentsOf: item.url, options: .alwaysMapped) else {
            throw PreparedError(detail: "CANNOT READ \(name).\(ext)")
        }
        guard (image.count > 0), (image.count <= Self.maxPreparedSize), (image.count % 0x2000 == 0) else {
            throw PreparedError(detail: "BAD SIZE \(name).\(ext)")
        }
        let (glpItem, glp) = try readCompanion(name, "GLP")
        let (govItem, gov) = try readCompanion(name, "GOV")
        let bridge = try Self.readBridge(glp, imageSize: image.count)
        let overlay = try Self.readOverlay(gov, image: image)
        return PreparedImage(image: image, bridge: bridge, overlay: overlay,
                             fileNames: [item.name, glpItem.name, govItem.name])
    }

    private func readCompanion(_ name: String, _ ext: String) throws -> (FolderItem, [UInt8]) {
        guard let item = findFile(name, extension: ext) else {
            throw PreparedError(detail: "MISSING \(name).\(ext)")
        }
        guard let data = try? Data(contentsOf: item.url), (data.count > 0), (data.count % 512 == 0) else {
            throw PreparedError(detail: "CANNOT READ \(name).\(ext)")
        }
        return (item, [UInt8](data))
    }

    /// giga_launch_load(): checks the GLP startup plan (policy 4) and returns its launch bridge, the
    /// last job's payload. Its other jobs fill the card's fixed banks, which here come from the image.
    private static func readBridge(_ glp: [UInt8], imageSize: Int) throws -> Data {
        let bad = PreparedError(detail: "BAD GLP STARTUP PLAN")
        let pages = glp.count / 512
        guard (glp.starts(with: Array("FGLA0001".utf8))), (u32(glp, 8) == imageSize), (u32(glp, 12) == pages),
              (crc32(glp[0..<508]) == u32(glp, 508)) else {
            throw bad
        }
        let jobs = u16(glp, 16)
        let bridgeSize = u16(glp, 22)
        guard (glp[18] == 4) else {
            throw PreparedError(detail: "GLP POLICY \(glp[18]) NOT SUPPORTED")
        }
        guard (glp[21] == 0) else {
            throw PreparedError(detail: "GLP GROMS NOT SUPPORTED")
        }
        let dataFirst = 1 + (jobs + 31) / 32
        guard (jobs > 0), (jobs <= 512), (dataFirst < pages), (bridgeSize > 0), (bridgeSize <= 512),
              (crc32(glp[512..<(dataFirst * 512)]) == u32(glp, 24)) else {
            throw bad
        }
        // The last job copies the one-sector bridge into slot 0, sector 0
        let record = 512 + (jobs - 1) * 16
        let source = u32(glp, record + 4)
        guard (crc32(glp[record..<(record + 12)]) == u32(glp, record + 12)),
              (glp[record] == 1), (glp[record + 1] == 0), (glp[record + 2] == 0), (glp[record + 3] == 1),
              (source >= dataFirst), (source < pages) else {
            throw bad
        }
        let page = glp[(source * 512)..<(source * 512 + 512)]
        guard (crc32(page) == u32(glp, record + 8)) else {
            throw bad
        }
        return Data(page.prefix(bridgeSize))
    }

    /// giga_overlay_open/read(): every replacement sector in the GOV, checked against the image.
    private static func readOverlay(_ gov: [UInt8], image: Data) throws -> [Int: [(sector: Int, bytes: Data)]] {
        let bad = PreparedError(detail: "BAD GOV OVERLAY")
        let pages = gov.count / 512
        let banks = image.count / 0x2000
        let directoryPages = (banks + 30) / 31
        func checkedPage(_ page: Int) throws -> Int {
            guard (page < pages), (crc32(gov[(page * 512)..<(page * 512 + 508)]) == u32(gov, page * 512 + 508)) else {
                throw bad
            }
            return page * 512
        }
        _ = try checkedPage(0)
        guard (gov.starts(with: Array("FGOV0001".utf8))), (u32(gov, 8) == image.count), (u32(gov, 12) == pages),
              (u16(gov, 16) == banks), (pages >= 1 + directoryPages) else {
            throw bad
        }
        var overlay: [Int: [(sector: Int, bytes: Data)]] = [:]
        for directory in 1...directoryPages {
            let base = try checkedPage(directory)
            guard (u32(gov, base) == directory) else {
                throw bad
            }
            for index in 0..<31 {
                let bank = (directory - 1) * 31 + index
                guard (bank < banks) else {
                    break
                }
                let entry = base + 4 + index * 16
                let mask = u16(gov, entry + 2)
                var page = u32(gov, entry + 4)
                guard (u16(gov, entry) == bank), (u32(gov, entry + 8) == 0), (u32(gov, entry + 12) == 0),
                      (mask != 0 || page == 0) else {
                    throw bad
                }
                for sector in 0..<16 where (mask & (1 << sector)) != 0 {
                    let header = try checkedPage(page)
                    guard (page + 1 < pages), (gov[header..<(header + 8)].elementsEqual("FGOP0001".utf8)),
                          (u16(gov, header + 8) == bank), (gov[header + 10] == sector), (gov[header + 11] == 0) else {
                        throw bad
                    }
                    let imageStart = bank * 0x2000 + sector * 512
                    guard (crc32(image[imageStart..<(imageStart + 512)]) == u32(gov, header + 12)) else {
                        throw PreparedError(detail: "GOV DOESN'T MATCH THE IMAGE")
                    }
                    let replacement = gov[(header + 512)..<(header + 1024)]
                    guard (crc32(replacement) == u32(gov, header + 16)) else {
                        throw bad
                    }
                    overlay[bank, default: []].append((sector, Data(replacement)))
                    page += 2
                }
            }
        }
        return overlay
    }

    private static func u16(_ bytes: [UInt8], _ offset: Int) -> Int {
        return Int(bytes[offset]) | (Int(bytes[offset + 1]) << 8)
    }

    private static func u32(_ bytes: [UInt8], _ offset: Int) -> Int {
        return u16(bytes, offset) | (u16(bytes, offset + 2) << 16)
    }

    private static let crcTable: [UInt32] = (0..<256).map { index in
        var value = UInt32(index)
        for _ in 0..<8 {
            value = ((value & 1) != 0) ? (0xedb88320 ^ (value >> 1)) : (value >> 1)
        }
        return value
    }

    /// The reflected IEEE CRC-32 (zlib's crc32), as avr/crc32.c.
    static func crc32<C: Collection>(_ bytes: C) -> Int where C.Element == UInt8 {
        var crc: UInt32 = 0xffffffff
        for byte in bytes {
            crc = crcTable[Int((crc ^ UInt32(byte)) & 0xff)] ^ (crc >> 8)
        }
        return Int(crc ^ 0xffffffff)
    }
}


// MARK: - Saved state

extension FinalGROM99Board {
    /// The CPLD and the microcontroller. Files are found again in the SD folder: the folders
    /// browsed by name, a large or prepared image reopened.
    private struct ExtraState: Codable {
        var sram: Data
        var isOnline: Bool
        var bank: Int
        var ramBank: Int
        var bankMask: Int
        var gromMask: Int
        var isRAMMode: Bool
        var isGRAMMode: Bool
        var selectClock: Bool
        var state: State
        var selection: [UInt8]
        var receivedCount: Int
        var listenIndex: Int
        var needsListenSequence: Bool
        var isSelectionPending: Bool
        var folders: [String]
        var totalEntries: Int
        var subprograms: Int
        var entryOffset: Int
        var romDumpPath: String?
        var gromDumpPath: String?
        var imageSize: Int
        var loadedFileNames: [String]
        var loadedGromSize: Int
        var loadedRomSize: Int
        var waitCycles: Int
        var hasLargeImage: Bool
        var statusText: String
        var detailText: String
        var hasPreparedImage: Bool
        var logicalBank: Int
        var isBankValid: Bool
        var hasFault: Bool
        var isMailboxSession: Bool
        var isSelectArmed: Bool
        var requestEpoch: Bool
        var ackEpoch: Bool
        var requestCount: Int
        var loadedImageName: String?
    }

    fileprivate func encodeExtraState() -> Data? {
        let state = ExtraState(sram: Data(UnsafeBufferPointer(sram.bytes)), isOnline: isOnline, bank: bank, ramBank: ramBank,
                               bankMask: bankMask, gromMask: gromMask, isRAMMode: isRAMMode, isGRAMMode: isGRAMMode,
                               selectClock: selectClock, state: self.state, selection: selection, receivedCount: receivedCount,
                               listenIndex: listenIndex, needsListenSequence: needsListenSequence,
                               isSelectionPending: isSelectionPending, folders: folderStack.map { $0.name },
                               totalEntries: totalEntries, subprograms: subprograms, entryOffset: entryOffset,
                               romDumpPath: romDumpURL?.path, gromDumpPath: gromDumpURL?.path, imageSize: imageSize,
                               loadedFileNames: loadedFileNames, loadedGromSize: loadedGromSize, loadedRomSize: loadedRomSize,
                               waitCycles: waitCycles, hasLargeImage: largeImage != nil, statusText: statusText,
                               detailText: detailText, hasPreparedImage: preparedImage != nil, logicalBank: logicalBank,
                               isBankValid: isBankValid, hasFault: hasFault, isMailboxSession: isMailboxSession,
                               isSelectArmed: isSelectArmed, requestEpoch: requestEpoch, ackEpoch: ackEpoch,
                               requestCount: requestCount, loadedImageName: loadedImageName)
        return try? PropertyListEncoder().encode(state)
    }

    fileprivate func decodeExtraState(_ data: Data) {
        guard let saved = try? PropertyListDecoder().decode(ExtraState.self, from: data),
              saved.selection.count == selection.count else {
            return
        }
        endPrepared()
        endLargeImage()
        cachedListing = nil
        folderStack = []
        for name in saved.folders {
            guard let folder = currentListing().first(where: { $0.isDirectory && $0.name == name }) else {
                print("FinalGROM99: Folder \(name) of the saved state is gone")
                break
            }
            folderStack.append(folder)
        }
        selection = saved.selection
        if (saved.hasLargeImage), let name = saved.loadedFileNames.first, let folder = currentFolderURL {
            largeImage = MappedFile(folder.appendingPathComponent(name))
            if (largeImage == nil) {
                print("FinalGROM99: Unable to reopen \(name) for the saved state")
            }
        }
        if (saved.hasPreparedImage) {
            let kind = Int(selection[9] >> 4) & 0x03
            if (kind < Self.preparedExtensions.count) {
                preparedImage = try? readPreparedImage(selectionName(), extension: Self.preparedExtensions[kind])
            }
            if (preparedImage == nil) {
                print("FinalGROM99: Unable to reopen the prepared image \(selectionName()) for the saved state")
            }
        }
        let count = min(saved.sram.count, sram.capacity)
        saved.sram.copyBytes(to: UnsafeMutableBufferPointer(rebasing: sram.bytes[0..<count]), count: count)
        isOnline = saved.isOnline
        bank = saved.bank
        ramBank = saved.ramBank
        bankMask = saved.bankMask
        gromMask = saved.gromMask
        isRAMMode = saved.isRAMMode
        isGRAMMode = saved.isGRAMMode
        selectClock = saved.selectClock
        state = saved.state
        receivedCount = saved.receivedCount
        listenIndex = saved.listenIndex
        needsListenSequence = saved.needsListenSequence
        isSelectionPending = saved.isSelectionPending
        totalEntries = saved.totalEntries
        subprograms = saved.subprograms
        entryOffset = saved.entryOffset
        romDumpURL = saved.romDumpPath.map { URL(fileURLWithPath: $0) }
        gromDumpURL = saved.gromDumpPath.map { URL(fileURLWithPath: $0) }
        imageSize = saved.imageSize
        loadedFileNames = saved.loadedFileNames
        loadedImageName = saved.loadedImageName
        loadedGromSize = saved.loadedGromSize
        loadedRomSize = saved.loadedRomSize
        waitCycles = saved.waitCycles
        statusText = saved.statusText
        detailText = saved.detailText
        logicalBank = saved.logicalBank
        isBankValid = saved.isBankValid
        hasFault = saved.hasFault
        isMailboxSession = saved.isMailboxSession
        isSelectArmed = saved.isSelectArmed
        requestEpoch = saved.requestEpoch
        ackEpoch = saved.ackEpoch
        requestCount = saved.requestCount
        // The reset before this cleared the selection a relaunch reloads
        saveLastSelection()
    }
}
