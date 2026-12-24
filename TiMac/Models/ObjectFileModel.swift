//
//  ObjectFileModel.swift
//  TiMac
//
//  Loads Editor/Assembler option 3 object files and option 5 program files straight into the
//  running machine: from the Emulator menu, Finder, the Disk Explorer or the MCP server.
//  ObjectLoader works out the memory; this asks what to start, writes it between two
//  instructions, and leaves the screen and scratchpad as the Editor/Assembler does.
//  See docs/object-files.md.
//

import AppKit


@MainActor
@Observable
final class ObjectFileModel {
    static let shared = ObjectFileModel()

    /// The labels in the explorers and breakpoints: the last program's, and its symbol files'
    private(set) var symbols = SymbolTable() {
        didSet { SymbolTable.all = symbols }
    }
    var hasSymbols: Bool { !symbols.isEmpty || !romListings.isEmpty }
    @ObservationIgnored private var program: ObjectLoader.Program?
    @ObservationIgnored private var symbolFiles: [(fileName: String, file: SymbolFile, base: Int)] = []
    /// Listings of the console's and cartridges' ROM and GROMs, kept when a program is loaded and remembered between launches
    private var romListings: [(fileName: String, file: SymbolFile, bookmark: Data?)] = []
    // Named when there were only the console's
    private static let bookmarksKey = "ConsoleSymbolBookmarks"

    /// What to start once loaded
    enum Start {
        /// The file's own entry, else ask which DEF
        case automatic
        case address(Int)
        case none
    }

    // MARK: Files

    /// Whether to treat a file handed to the app as one of these, or their symbols: named like one, a
    /// TIFILES file, or one by its contents. Other kinds with their own extensions are checked first.
    static func isObjectFile(_ url: URL) -> Bool {
        guard url.isFileURL, !url.hasDirectoryPath else { return false }
        if (["obj", "o"].contains(url.pathExtension.lowercased())) {
            return true
        }
        return withAccess(url) {
            // Object files are far smaller; don't read a whole movie to find out
            guard let size = try? url.resourceValues(forKeys: [.fileSizeKey]).fileSize, size <= maxSize,
                  let bytes = try? Array(Data(contentsOf: url)) else { return false }
            return TIFilesImage.parse(bytes).image != nil || SymbolFile(name: "", bytes: bytes) != nil || ObjectLoader.read(bytes) != nil
        }
    }

    private static let maxSize = 1 << 23

    private static func withAccess<T>(_ url: URL, _ body: () throws -> T) rethrows -> T {
        let accessing = url.startAccessingSecurityScopedResource()
        defer {
            if (accessing) {
                url.stopAccessingSecurityScopedResource()
            }
        }
        return try body()
    }

    private static func read(_ url: URL) throws -> ObjectLoader.File {
        try withAccess(url) {
            guard (try url.resourceValues(forKeys: [.fileSizeKey]).fileSize ?? 0) <= maxSize,
                  let contents = ObjectLoader.read(Array(try Data(contentsOf: url))) else {
                throw ObjectLoaderError("\(url.lastPathComponent) isn't an option 3 object file or an option 5 program file.")
            }
            return ObjectLoader.File(name: programName(url), contents: contents)
        }
    }

    /// `GAME1.tfi` is GAME1, so its other files are found by name
    private static func programName(_ url: URL) -> String {
        return url.deletingPathExtension().lastPathComponent
    }

    func openWithPanel() {
        guard !NSApp.isShowingModal else { return }
        let panel = NSOpenPanel()
        panel.title = "Load E/A Program"
        panel.prompt = "Load"
        panel.message = "Choose an Editor/Assembler option 3 object file, or the first file of an option 5 program. "
            + "Object files chosen together are linked. Choose their listings (xas99's -L, or Asm994a's) or symbol files (xas99's -E, or a GCC map) too, to see labels in the debugger."
        panel.allowsMultipleSelection = true
        panel.canChooseDirectories = false
        let urls = Automation.run(panel)
        if (!urls.isEmpty) {
            open(urls)
        }
    }

    /// Files handed to the app or chosen in a menu, loaded together once no alert is up. Errors are alerts.
    func open(_ urls: [URL]) {
        NSApp.performWhenNoModal { [self] in
            do {
                if let result = try load(urls, start: .automatic, confirm: true) {
                    Automation.report(result)
                }
            } catch {
                showError(urls, error)
            }
        }
    }

    /// Reads and loads Mac files as one program, with the symbol files among or beside them. Symbol
    /// files alone are added to the program loaded. Returns what was loaded, or nil if cancelled.
    func load(_ allURLs: [URL], start: Start, confirm: Bool, startSymbol: String? = nil) throws -> String? {
        var picked: [(url: URL, file: SymbolFile)] = []
        var urls: [URL] = []
        for url in allURLs {
            if let file = Self.readSymbols(url) {
                picked.append((url, file))
            } else {
                urls.append(url)
            }
        }
        if (urls.isEmpty && !picked.isEmpty) {
            return try picked.map { try addSymbols($0.url, $0.file) }.joined(separator: "\n")
        }
        guard !Console.current.isGeneve else { throw ObjectLoaderError(ConsoleModel.notOnGeneveMessage) }
        guard !Console.current.isTI998 else { throw ObjectLoaderError(ConsoleModel.notOnTI998Message) }
        let files = try urls.map(Self.read)
        if let first = urls.first, !Automation.isEnabled, needsSiblings(files) {
            requestFolder(of: first)
        }
        let result = try load(files, start: start, confirm: confirm, startSymbol: startSymbol) { name in
            guard let first = urls.first else { return nil }
            let url = first.deletingLastPathComponent().appendingPathComponent(ObjectLoader.siblingFileName(name, of: first.lastPathComponent))
            guard let data = try? Data(contentsOf: url), case .image(let image)? = ObjectLoader.read(Array(data)) else { return nil }
            return image
        }
        guard var result = result else { return nil }
        urls.forEach { RecentFiles.shared.note($0, kind: .program) }
        // The program runs without its symbols, so a problem with them only adds to the reply
        for (url, file) in picked + symbolsBeside(urls, except: picked.map(\.file.name)) {
            do {
                result += "\n" + (try addSymbols(url, file))
            } catch {
                result += "\nNo symbols from \(url.lastPathComponent): \(error.localizedDescription)"
                if (confirm) {
                    showError(url.lastPathComponent, error)
                }
            }
        }
        return result
    }

    // MARK: Symbols

    private static func readSymbols(_ url: URL) -> SymbolFile? {
        withAccess(url) {
            guard let size = try? url.resourceValues(forKeys: [.fileSizeKey]).fileSize, size <= maxSize,
                  let data = try? Data(contentsOf: url) else { return nil }
            return SymbolFile(name: programName(url), bytes: Array(data))
        }
    }

    /// `HELLO.lst`, else `.elf`, `.sym`, `.equ` or `.map`, beside each of the program's files, where the sandbox lets the app read it
    private func symbolsBeside(_ urls: [URL], except picked: [String]) -> [(url: URL, file: SymbolFile)] {
        guard let first = urls.first, let program = program else { return [] }
        DiskPreviewFolders.startAccessing()
        var names = picked.map { $0.uppercased() }
        return program.modules.compactMap { module in
            guard !names.contains(module.file.uppercased()) else { return nil }
            names.append(module.file.uppercased())
            let folder = (urls.first { Self.programName($0) == module.file } ?? first).deletingLastPathComponent()
            for suffix in ["lst", "elf", "sym", "equ", "map"] {
                let url = folder.appendingPathComponent("\(module.file).\(suffix)")
                if let file = Self.readSymbols(url) {
                    return (url, file)
                }
            }
            return nil
        }
    }

    /// Relocates a file's symbols and shows them. Returns what was added.
    private func addSymbols(_ url: URL, _ file: SymbolFile) throws -> String {
        let fileName = url.lastPathComponent
        if (file.isConsole || file.isCartridge) {
            let kind = (file.isCartridge ? "cartridge " : "console ") + (file.isGPL ? "GROM" : "ROM")
            guard Self.placed(file) != nil else {
                throw ObjectLoaderError(file.isCartridge
                    ? "\(fileName) is the listing of a cartridge's \(file.isGPL ? "GROMs" : "ROM"), and "
                        + (MemoryBus.shared.module.map { "\($0.displayName) doesn't match it\(file.bankBytes.isEmpty ? "" : " in every bank")." }
                            ?? "no cartridge is inserted. Insert it first.")
                    : "\(fileName) doesn't match the \(Console.current.title)'s \(kind)\(file.isGPL ? "s" : "").")
            }
            romListings.removeAll { $0.fileName == fileName }
            romListings.append((fileName, file, Self.bookmark(url)))
            saveROMListings()
            showSymbols()
            return "Loaded \(file.symbols.count) \(kind) symbols from \(fileName)"
        }
        let base = try file.base(in: program, fileName: fileName)
        symbolFiles.removeAll { $0.fileName == fileName }
        symbolFiles.append((fileName, file, base))
        showSymbols()
        let count = file.symbols.count
        return "Loaded \(count) symbol\(count == 1 ? "" : "s") from \(fileName)" + (file.needsModule ? String(format: " at >%04X", base) : "")
    }

    private func showSymbols() {
        // The cartridge's first: its names come before the console's
        let files = romListings.map(\.file)
        let listings = (files.filter(\.isCartridge) + files.filter(\.isConsole)).compactMap { Self.placed($0) }
        SymbolTable.currentGPL = SymbolTable(gpl: listings.map(\.file).filter(\.isGPL))
        symbols = SymbolTable(program: program, files: symbolFiles.map { ($0.file, $0.base) }, listings: listings.filter { !$0.file.isGPL })
        if (!TMS9900CPU.shared.isRunning) {
            AppModel.shared.refreshAllModels(force: true)
        }
    }

    /// A console listing if it's of the ROM or GROMs fitted, a cartridge's if it's of the one inserted; else nil.
    /// `banks` has the listing's bank in each of the cartridge's ROM banks, nil if it's the same in all.
    private static func placed(_ file: SymbolFile) -> (file: SymbolFile, banks: [Int: Int]?)? {
        let bus = MemoryBus.shared
        return TMS9900CPU.shared.synchronized {
            guard file.isCartridge else {
                let grom = bus.gromMemory.consoleGROMBytes
                return file.matches([(0, file.isGPL ? grom.count : 0x2000)]) { file.isGPL ? grom[$1] : bus.mainMemory.getByte(UInt16($1)) } ? (file, nil) : nil
            }
            guard let module = bus.module else { return nil }
            let areas = module.inspectionBanks().filter { $0.isGROM == file.isGPL }
            if (file.isGPL) {
                return file.matches(areas.map { ($0.address, $0.size) }) { module.inspectByte(areas[$0], $1) } ? (file, nil) : nil
            }
            let numbers = areas.map { module.romBankNumber($0) }
            guard let banks = file.romBanks(zip(numbers, areas).map { ($0, $1.address, $1.size) }, read: { module.inspectByte(areas[$0], $1) }) else { return nil }
            let isEverywhere = file.bankBytes.isEmpty && banks.count == max(1, Set(numbers.compactMap { $0 }).count)
            return isEverywhere ? (file, nil) : (file.ofOneBank(), banks)
        }
    }

    private static func bookmark(_ url: URL) -> Data? {
        withAccess(url) {
            try? url.bookmarkData(options: [.withSecurityScope, .securityScopeAllowOnlyReadAccess],
                                  includingResourceValuesForKeys: nil, relativeTo: nil)
        }
    }

    private func saveROMListings() {
        UserDefaults.standard.set(romListings.compactMap(\.bookmark), forKey: Self.bookmarksKey)
    }

    /// Loads the console's and cartridges' listings again at launch, as they are now. One that can't be read
    /// stays remembered, since its disk may only be missing; one that doesn't match the ROM stays hidden.
    func restoreROMListings() {
        for bookmark in UserDefaults.standard.array(forKey: Self.bookmarksKey) as? [Data] ?? [] {
            var isStale = false
            guard let url = try? URL(resolvingBookmarkData: bookmark, options: [.withSecurityScope],
                                     relativeTo: nil, bookmarkDataIsStale: &isStale),
                  let file = Self.readSymbols(url), file.isConsole || file.isCartridge else {
                print("ObjectFileModel: Unable to read a remembered ROM listing")
                continue
            }
            romListings.append((url.lastPathComponent, file, isStale ? Self.bookmark(url) ?? bookmark : bookmark))
        }
        romsChanged()
    }

    /// Another console model, ROM set or cartridge: a listing's labels show only while the ROM matches
    func romsChanged() {
        if (!romListings.isEmpty) {
            showSymbols()
        }
    }

    func loadSymbolsWithPanel() {
        guard !NSApp.isShowingModal else { return }
        let panel = NSOpenPanel()
        panel.title = "Load Symbols"
        panel.prompt = "Load"
        panel.message = "Choose listings (xas99's -L, or Asm994a's), xas99 symbol files (-E), or GCC's .elf or map file of the program in memory, or a listing (also xga99's -L, or TI's) or .elf file of the ROM or GROMs of the console or the cartridge inserted."
        panel.allowsMultipleSelection = true
        panel.canChooseDirectories = false
        for url in Automation.run(panel) {
            do {
                guard let file = Self.readSymbols(url) else {
                    throw ObjectLoaderError("It isn't an assembler listing (xas99's or xga99's -L, Asm994a's, or TI's), an xas99 symbol file (-E), or a linked .elf or map file from GCC.")
                }
                Automation.report(try addSymbols(url, file))
            } catch {
                showError([url], error)
            }
        }
    }

    func removeSymbols() {
        program = nil
        symbolFiles = []
        romListings = []
        saveROMListings()
        showSymbols()
    }

    /// An option 5 program picked by one file, with others that must be beside it
    private func needsSiblings(_ files: [ObjectLoader.File]) -> Bool {
        guard files.count == 1, case .image(let image) = files[0].contents else { return false }
        return TIFileDecoder.memoryImageHeader(image)?.more == true
    }

    /// Asks for the folder, which the sandbox doesn't let the app read when one file was opened
    private func requestFolder(of url: URL) {
        DiskPreviewFolders.startAccessing()
        let folder = url.deletingLastPathComponent()
        guard !FileManager.default.isReadableFile(atPath: folder.path) else { return }
        _ = DiskPreviewFolders.requestAccess(to: folder, title: "Allow Program Files",
            message: "\(url.lastPathComponent) is one of several files that make up a program. "
                + "Allow TiMac to read this folder to load them together.")
    }

    func showError(_ urls: [URL], _ error: Error) {
        showError(urls.count == 1 ? urls[0].lastPathComponent : "the files", error)
    }

    func showError(_ name: String, _ error: Error) {
        let alert = NSAlert()
        alert.alertStyle = .warning
        alert.messageText = "Unable to load \(name)"
        alert.informativeText = error.localizedDescription
        Automation.show(alert)
    }

    // MARK: Loading

    /// Links the files, asks (`confirm`), and loads them. Returns what was loaded, or nil if cancelled.
    func load(_ files: [ObjectLoader.File], start: Start, confirm: Bool, startSymbol: String? = nil,
              sibling: (String) -> [UInt8]?) throws -> String? {
        let cartridge = cartridgeUtilities()
        let program = try ObjectLoader.load(files, utilities: cartridge ?? utilitiesInRAM(), sibling: sibling)
        let bus = MemoryBus.shared
        guard program.memory.keys.allSatisfy({ bus.canEditCPUByte(UInt16($0)) }) else {
            throw ObjectLoaderError("It needs the 32K memory expansion, which is off. Choose it in Settings > Memory.")
        }

        var entry: Int?
        switch start {
        case .automatic: entry = program.entry
        case .address(let address): entry = address
        case .none: entry = nil
        }
        if let startSymbol = startSymbol {
            guard let symbol = program.symbols.first(where: { $0.name == startSymbol.uppercased() }) else {
                throw ObjectLoaderError("\(startSymbol) isn't one of its DEFs"
                    + (program.symbols.isEmpty ? "." : " (\(program.symbols.map(\.name).joined(separator: ", ")))."))
            }
            entry = symbol.address
        }
        let name = files.map(\.name).joined(separator: ", ")
        if (confirm && !Automation.isEnabled) {
            let answer = ask(name, program, entry)
            guard answer.isLoading else { return nil }
            entry = answer.entry
        }

        let isOptionFive = files.contains { if case .image = $0.contents { return true } else { return false } }
        install(program, entry: entry, isOptionFive: isOptionFive, hasCartridge: cartridge != nil)
        self.program = program
        symbolFiles = []
        showSymbols()
        return description(name, program, entry)
    }

    /// The Editor/Assembler's utilities, when its cartridge is inserted
    private func cartridgeUtilities() -> ObjectLoader.Utilities? {
        TMS9900CPU.shared.synchronized {
            let start = ObjectLoader.Utilities.gromAddress
            return ObjectLoader.Utilities(grom: (start..<(start + ObjectLoader.Utilities.gromLength)).map {
                MemoryBus.shared.gromMemory.getByte(UInt16($0))
            })
        }
    }

    /// The same, as it left them in low memory
    private func utilitiesInRAM() -> ObjectLoader.Utilities? {
        TMS9900CPU.shared.synchronized {
            ObjectLoader.Utilities(ram: (0x2000..<0x4000).map { MemoryBus.shared.readByte(UInt16($0), ignoreSideEffects: true) })
        }
    }

    /// Asks before replacing what's running, and which DEF to start when the file doesn't say.
    /// A nil `entry` loads without starting.
    private func ask(_ name: String, _ program: ObjectLoader.Program, _ entry: Int?) -> (isLoading: Bool, entry: Int?) {
        let alert = NSAlert()
        alert.messageText = "Load \(name)?"
        if (entry != nil || program.symbols.isEmpty) {
            alert.informativeText = entry != nil ? "The running program will be lost."
                                                 : "It doesn't say where it starts, so it will be loaded without running."
            alert.addButton(withTitle: "Load")
            alert.addButton(withTitle: "Cancel")
            return (alert.runModal() == .alertFirstButtonReturn, entry)
        }
        alert.informativeText = "It doesn't say where it starts. Choose one of its DEFs to start; the running program will be lost."
        let popup = NSPopUpButton(frame: NSRect(x: 0, y: 0, width: 220, height: 26))
        for symbol in program.symbols {
            popup.menu?.addItem(withTitle: "\(symbol.name)  " + String(format: ">%04X", symbol.address), action: nil, keyEquivalent: "")
        }
        popup.setAccessibilityLabel("Start at")
        alert.accessoryView = popup
        alert.addButton(withTitle: "Start")
        alert.addButton(withTitle: "Load Without Running")
        alert.addButton(withTitle: "Cancel")
        switch alert.runModal() {
        case .alertFirstButtonReturn: return (true, program.symbols[max(0, popup.indexOfSelectedItem)].address)
        case .alertSecondButtonReturn: return (true, nil)
        default: return (false, nil)
        }
    }

    private func description(_ name: String, _ program: ObjectLoader.Program, _ entry: Int?) -> String {
        var lines = ["Loaded \(name)" + (entry.map { String(format: ", %@ at >%04X", TMS9900CPU.shared.isRunning ? "started" : "stopped", $0) }
                                         ?? ", not started")]
        lines += program.modules.map { String(format: "%@ >%04X, >%04X bytes", $0.name.isEmpty ? $0.file : "\($0.file) \($0.name)", $0.address, $0.length) }
        if (!program.symbols.isEmpty) {
            lines.append("DEF " + program.symbols.map { "\($0.name) " + String(format: ">%04X", $0.address) }.joined(separator: ", "))
        }
        return lines.joined(separator: "\n")
    }

    /// Writes the program between two instructions, and starts it at `entry`
    private func install(_ program: ObjectLoader.Program, entry: Int?, isOptionFive: Bool, hasCartridge: Bool) {
        let cpu = TMS9900CPU.shared
        cpu.performAtInstructionBoundary {
            let bus = MemoryBus.shared
            UndoLog.shared.clear()
            if (entry != nil) {
                Self.setUpMachine(isOptionFive: isOptionFive)
            }
            for (address, byte) in program.memory {
                bus.editCPUByte(UInt16(address), byte)
            }
            if let entry = entry {
                let workspace: UInt16 = isOptionFive ? 0x83e0 : 0x20ba
                Self.setUpReturn(workspace, program, hasCartridge: hasCartridge, isOptionFive: isOptionFive)
                cpu.startProgram(at: UInt16(entry), workspace: workspace)
            }
        }
        if (!cpu.isRunning) {
            AppModel.shared.refreshAllModels(force: true)
        }
    }

    private nonisolated static func setWord(_ address: UInt16, _ word: UInt16) {
        MemoryBus.shared.editCPUByte(address, UInt8(word >> 8))
        MemoryBus.shared.editCPUByte(address + 1, UInt8(word & 0xff))
    }

    /// Where a program that ends with B *R11 goes. With the Editor/Assembler inserted, back to its
    /// menu, through what its own start leaves: the console ROM's return from the GPL XML
    /// instruction (also at >2030, where GPLLNK looks for it) and the GROM address after that XML.
    /// Without it, the console restarts, through a BLWP @>0000 in USRWS's last two registers.
    private nonisolated static func setUpReturn(_ workspace: UInt16, _ program: ObjectLoader.Program, hasCartridge: Bool, isOptionFive: Bool) {
        let bus = MemoryBus.shared
        /// Unless the program loads there
        func set(_ address: UInt16, _ word: UInt16) {
            if ((program.memory[Int(address)] ?? 0) == 0 && (program.memory[Int(address) + 1] ?? 0) == 0) {
                setWord(address, word)
            }
        }
        let r11 = workspace + 22
        if hasCartridge, let xmlReturn = xmlReturn() {
            if (isOptionFive) {
                set(r11, xmlReturn)
                bus.setGromReadAddress(0x65ae)
            } else {
                set(0x2030, xmlReturn)
                set(r11, 0x216a)
                bus.setGromReadAddress(0x6892)
            }
        } else {
            set(0x20d6, 0x0420)
            set(0x20d8, 0x0000)
            set(r11, 0x20d6)
        }
    }

    /// The console ROM's address after the BL *R4 of the XML instruction, which looks its routine up
    /// in the table at >0CFA: >061C, or >0610 in the 99/4
    private nonisolated static func xmlReturn() -> UInt16? {
        let bus = MemoryBus.shared
        return stride(from: UInt16(0x0500), to: 0x0800, by: 2).first {
            bus.readWord($0, ignoreSideEffects: true) == 0x0cfa && bus.readWord($0 + 2, ignoreSideEffects: true) == 0xc114
                && bus.readWord($0 + 4, ignoreSideEffects: true) == 0x0694
        }.map { $0 + 6 }
    }

    /// The machine as the Editor/Assembler hands it over: its video registers and tables, the
    /// console's characters, a blank screen, and the scratchpad the console's interrupt routine,
    /// keyboard scan and GPL need. As captured at the first instruction of a program it started;
    /// the two options have different colors.
    private nonisolated static func setUpMachine(isOptionFive: Bool) {
        let bus = MemoryBus.shared
        // Switch off a card left paged in. Not a reset: disk controllers need their power-up routine after one
        if let card = bus.activeDSRMemory {
            bus.updateActiveDSR(cruAddress: card.cruAddress, cruBit: false)
        }
        TMS9919Sound.shared.reset()

        let vdp = VDP.current
        vdp.reset()
        bus.forgetVDPLatch()
        for (register, value) in [0x00, 0xe0, 0x00, 0x0e, 0x01, 0x06, 0x00, isOptionFive ? 0xf3 : 0xf5].enumerated() {
            vdp.setRegister(register, UInt8(value))
        }
        var vram = [UInt8](repeating: 0x20, count: 0x300) + [UInt8](repeating: 0, count: 0xd00)
        vram[0x300] = 0xd0  // no sprites
        vram.replaceSubrange(0x380..<0x3a0, with: [UInt8](repeating: isOptionFive ? 0x13 : 0xf5, count: 32))
        // GROM's >0018 branches to the routine that loads the characters, which starts by naming
        // them: 7 bytes each, without the blank top row. The 99/4 has no lower case.
        let grom = bus.gromMemory.consoleGROMBytes
        let font = TIFileDecoder.u16(grom, (TIFileDecoder.u16(grom, 0x18) & 0x1fff) + 3)
        for character in 0x20..<(Console.current == .ti99_4 ? 0x60 : 0x7f) {
            for row in 0..<7 {
                vram[0x801 + character * 8 + row] = grom[font + (character - 0x20) * 7 + row]
            }
        }
        // The copyright sign, cursor and edge character
        for (character, rows) in [0x0a: [0x3c, 0x42, 0x99, 0xa1, 0xa1, 0x99, 0x42, 0x3c], 0x1e: [UInt8](repeating: 0x70, count: 8),
                                  0x1f: [0x00, 0x7e, 0x42, 0x42, 0x42, 0x42, 0x7e, 0x00]] as [Int: [UInt8]] {
            vram.replaceSubrange((0x800 + character * 8)..<(0x808 + character * 8), with: rows)
        }
        for (address, byte) in vram.enumerated() {
            vdp.pokeVRAM(address, byte)
        }

        // >8370 (the top of free VRAM, below the disk buffers) stays as the disk controller set it
        for address in UInt16(0x8300)..<0x8400 where address != 0x8370 && address != 0x8371 {
            bus.editCPUByte(address, 0)
        }
        for (address, word) in [(0x8372, 0x9e7e), (0x83c6, 0x0204), (0x83c8, 0x05ff), (0x83ca, 0xff00), (0x83d4, 0xe000),
                                (0x83fa, 0x9800), (0x83fc, 0x0108), (0x83fe, 0x8c02)] as [(UInt16, UInt16)] {
            setWord(address, word)
        }
    }
}


extension SymbolTable {
    /// The labels and source as memory is now, with the cartridge's ROM bank selected
    static var current: SymbolTable { all.inBank(MemoryBus.shared.module?.currentRomBank) }
}
