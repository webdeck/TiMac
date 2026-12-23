//
//  ModuleExplorerViewModel.swift
//  TiMac
//
//  The Module Explorer: the inserted cartridge's description, board state, and a dump of any
//  of its ROM, GROM or RAM banks. Cartridge RAM can be edited while the CPU is paused.
//

import Foundation


@MainActor
@Observable
final class ModuleExplorerViewModel: RefreshableViewModel, HexEditable {
    static let size = 0x100
    static let bytesPerRow = 16

    private(set) var moduleName: String? = nil
    /// From the .rpk: file, board, meta-inf.xml, sockets and RAM. Changes only with the cartridge.
    private(set) var infoRows: [ModuleInfoRow] = []
    /// The board's live state: banks selected, and the FinalGROM 99's image.
    private(set) var stateRows: [ModuleInfoRow] = []
    /// The .rpk, unless it's the FinalGROM 99 built into the app.
    private(set) var rpkURL: URL? = nil
    /// The FinalGROM 99's running image files.
    private(set) var imageURLs: [URL] = []
    /// The FinalGROM 99's running image, as its menu named it.
    private(set) var imageName: String? = nil
    private(set) var banks: [CartridgeBank] = []
    private(set) var mappedBankIDs: Set<String> = []
    /// The first program named in each bank's header, by bank ID.
    private(set) var bankPrograms: [String: String] = [:]

    var selectedBankID: String? = nil {
        didSet {
            if (!isRefreshing && selectedBankID != oldValue) {
                disassemblyHistory.removeAll()
                resetHexEditing()
                startAddress = UInt16(selectedBank?.address ?? 0x6000)
            }
        }
    }

    /// The first address shown, within the selected bank.
    var startAddress: UInt16 = 0x6000 {
        didSet {
            if (!isRefreshing) {
                if (startAddress != oldValue) { disassemblyHistory.removeAll() }
                let clamped = clampedStart(startAddress)
                if (clamped != startAddress) {
                    startAddress = clamped
                    return
                }
                refresh(force: true)
            }
        }
    }

    /// Shows a disassembly from the start address instead of the hex rows: GPL for a GROM
    /// bank, TMS9900 for ROM and RAM.
    var showsDisassembly = false {
        didSet {
            if (!isRefreshing && showsDisassembly != oldValue) {
                disassemblyHistory.removeAll()
                // Back in hex, the start snaps to a row again
                let clamped = clampedStart(startAddress)
                if (clamped != startAddress) {
                    startAddress = clamped
                } else {
                    refresh(force: true)
                }
            }
        }
    }

    /// Shows the listing's source lines, where one is loaded, in the disassembly
    var showsListing = false {
        didSet {
            if (showsListing != oldValue) {
                refresh(force: true)
            }
        }
    }
    /// A listing of the bank's kind is loaded
    private(set) var hasListing = false
    var isListing: Bool { showsDisassembly && showsListing && hasListing }

    private(set) var disassembly: [MemoryPoolViewModel.DisassemblyLine] = []
    /// Find in the disassembly: `found` is the address of the line found
    @ObservationIgnored private(set) lazy var disassemblyFinder: TextFinder = {
        let finder = TextFinder()
        finder.search = { [weak self] text, forward in self?.searchDisassembly(text, forward: forward) }
        return finder
    }()

    /// Start addresses left by the forward arrow, for the back arrow. Any other change of start,
    /// bank or cartridge empties it.
    private(set) var disassemblyHistory: [UInt16] = []

    /// The arrows. In the disassembly, forward continues after the last line (until it's past
    /// the end of the bank) and back retraces forward's steps. In hex they move 256 bytes,
    /// stopping at the bank's first and last full window.
    var canPageBack: Bool {
        showsDisassembly ? !disassemblyHistory.isEmpty : (selectedBank.map { Int(startAddress) > $0.address } ?? false)
    }
    var canPageForward: Bool {
        showsDisassembly ? nextDisassemblyStart != nil : (lastHexStart.map { Int(startAddress) < $0 } ?? false)
    }

    /// The start of the bank's last full window.
    private var lastHexStart: Int? {
        selectedBank.map { $0.address + max(0, $0.size - Self.size) }
    }

    private var nextDisassemblyStart: UInt16? {
        guard let bank = selectedBank, let last = disassembly.last else { return nil }
        let next = Int(last.address) + last.length
        return (next < bank.address + bank.size) ? clampedStart(UInt16(truncatingIfNeeded: next)) : nil
    }

    func pageForward() {
        guard showsDisassembly else {
            if let last = lastHexStart {
                show(at: UInt16(min(Int(startAddress) + Self.size, last)))
            }
            return
        }
        guard let next = nextDisassemblyStart else { return }
        disassemblyHistory.append(startAddress)
        show(at: next)
    }

    func pageBack() {
        guard showsDisassembly else {
            if let bank = selectedBank {
                show(at: UInt16(max(Int(startAddress) - Self.size, bank.address)))
            }
            return
        }
        guard let previous = disassemblyHistory.popLast() else { return }
        show(at: previous)
    }

    /// Moves the start without the observer, which would empty the history.
    private func show(at address: UInt16) {
        isRefreshing = true
        startAddress = address
        isRefreshing = false
        refresh(force: true)
    }

    private(set) var headerSummary: String? = nil
    private(set) var rows: [MemoryRow] = []
    private(set) var isEditing = false

    @ObservationIgnored let hexEdit = HexEditState()
    var selection: Range<Int>? = nil {
        didSet {
            if (selection != oldValue && !isRefreshing) { refresh(force: true) }
        }
    }
    /// The selection the rows were built with
    @ObservationIgnored private var rowsSelection: Range<Int>? = nil

    var selectedBank: CartridgeBank? {
        return banks.first { $0.id == selectedBankID }
    }

    /// Weak, so a freed module reads as nil: an ObjectIdentifier can be reused by the next module at the same address
    @ObservationIgnored private weak var shownModule: Module? = nil
    @ObservationIgnored private var bytes: [UInt8] = []
    @ObservationIgnored private var bankImage = Data()
    @ObservationIgnored private var isRefreshing = false


    func refresh() {
        hexEdit.expireUndo()   // the history ends when the program runs
        refresh(force: false)
    }

    func refresh(force: Bool) {
        isRefreshing = true
        defer { isRefreshing = false }

        guard let module = CartridgeModel.shared.loadedModule else {
            shownModule = nil
            update(\.moduleName, to: nil)
            update(\.infoRows, to: [])
            update(\.stateRows, to: [])
            update(\.rpkURL, to: nil)
            update(\.imageURLs, to: [])
            update(\.imageName, to: nil)
            update(\.banks, to: [])
            update(\.mappedBankIDs, to: [])
            update(\.bankPrograms, to: [:])
            update(\.selectedBankID, to: nil)
            update(\.headerSummary, to: nil)
            update(\.rows, to: [])
            update(\.disassembly, to: [])
            bytes = []
            return
        }

        let isNewModule = (module !== shownModule)
        if (isNewModule) {
            disassemblyHistory.removeAll()
            resetHexEditing()
            shownModule = module
            update(\.moduleName, to: module.displayName)
            update(\.infoRows, to: Self.describe(module))
            let url = module.getURL()
            update(\.rpkURL, to: (url == CartridgeModel.bundledFinalGROM99URL) ? nil : url)
            // A bank of the old cartridge can share an ID with one of the new
            update(\.selectedBankID, to: nil)
        }

        // Board state changes on the CPU thread; read it in one go between instructions
        let (newBanks, mapped, state, imageFiles, imageTitle) = TMS9900CPU.shared.synchronized {
            let banks = module.inspectionBanks()
            let mapped = Set(module.mappedBanks(in: banks).map { $0.id })
            let finalGROM = module.board as? FinalGROM99Board
            return (banks, mapped, module.inspectionStateRows(), finalGROM?.loadedFileURLs ?? [],
                    finalGROM.flatMap { $0.isImageLoaded ? $0.loadedImageName : nil })
        }
        update(\.stateRows, to: state)
        update(\.imageURLs, to: imageFiles)
        update(\.imageName, to: imageTitle)
        update(\.mappedBankIDs, to: mapped)
        if (isNewModule || newBanks != banks) {
            update(\.banks, to: newBanks)
            update(\.bankPrograms, to: Self.programs(in: newBanks, of: module))
        }
        if (selectedBank == nil) {
            disassemblyHistory.removeAll()
            resetHexEditing()
            update(\.selectedBankID, to: newBanks.first?.id)
            update(\.startAddress, to: UInt16(newBanks.first?.address ?? 0x6000))
        }

        guard let bank = selectedBank else {
            update(\.headerSummary, to: nil)
            update(\.rows, to: [])
            update(\.disassembly, to: [])
            bytes = []
            return
        }

        // The whole bank, for its header (8K at most, so cheap at 20 Hz)
        let image = Data((0..<bank.size).map { module.inspectByte(bank, $0) })
        if (image != bankImage) {
            bankImage = image
            update(\.headerSummary, to: RPKCatalog.Header(image: image, at: 0, base: bank.address)?.summary)
        }

        if (showsDisassembly) {
            update(\.hasListing, to: (bank.isGROM ? SymbolTable.currentGPL : SymbolTable.current).hasSource)
            update(\.disassembly, to: buildDisassembly(bank: bank, image: image))
        }

        let start = Int(clampedStart(startAddress)) - bank.address
        let newBytes = (0..<Self.size).map { index -> UInt8 in
            let offset = start + index
            return (offset >= 0 && offset < bank.size) ? image[offset] : 0
        }
        let editing = bank.isWritable && !TMS9900CPU.shared.isRunning
        if (force || newBytes != bytes || editing != isEditing || rows.isEmpty || rowsSelection != selection) {
            bytes = newBytes
            rowsSelection = selection
            update(\.isEditing, to: editing)
            update(\.rows, to: buildRows(bank: bank, start: start))
        }
    }

    /// Applies an edited row of cartridge RAM while the CPU is paused. Values that aren't hex,
    /// and bytes past the end of the bank, are left as they were.
    func edit(row: Int, text: String) {
        guard !TMS9900CPU.shared.isRunning, let bank = selectedBank, bank.isWritable,
              (row >= 0), (row < Self.size / Self.bytesPerRow) else {
            return
        }
        let start = Int(clampedStart(startAddress)) - bank.address
        let rowOffset = row * Self.bytesPerRow
        var newBytes = Array(bytes[rowOffset..<(rowOffset + Self.bytesPerRow)])
        let tokens = text.split(whereSeparator: { $0.isWhitespace })
        for (index, token) in tokens.prefix(Self.bytesPerRow).enumerated() {
            guard (token.count <= 2), let value = UInt8(token, radix: 16) else { continue }
            newBytes[index] = value
        }
        apply(start + rowOffset, newBytes, actionName: "Typing", select: false)
    }

    /// Keeps the dump inside the selected bank, on a 16-byte boundary (an instruction boundary
    /// in the disassembly: any byte for GPL, a word for TMS9900).
    private func clampedStart(_ address: UInt16) -> UInt16 {
        guard let bank = selectedBank else {
            return address
        }
        let alignment = showsDisassembly ? (bank.isGROM ? 1 : 2) : Self.bytesPerRow
        let last = bank.address + max(0, bank.size - (showsDisassembly ? alignment : Self.size))
        let aligned = Int(address) & ~(alignment - 1)
        return UInt16(min(max(aligned, bank.address), last))
    }

    /// Decodes from the start address up to the bank's last byte. An instruction that runs past
    /// the end reads 0 for the missing bytes.
    private func buildDisassembly(bank: CartridgeBank, image: Data) -> [MemoryPoolViewModel.DisassemblyLine] {
        disassemble(bank: bank, image: image, from: clampedStart(startAddress), count: MemoryPoolViewModel.disassemblyLines)
    }

    private func disassemble(bank: CartridgeBank, image: Data, from start: UInt16, count: Int) -> [MemoryPoolViewModel.DisassemblyLine] {
        func byte(_ address: UInt16) -> UInt8 {
            let offset = Int(address) - bank.address
            return (offset >= 0 && offset < image.count) ? image[offset] : 0
        }
        // Also stops at a wrap past >FFFF (a bank ending there)
        func isInBank(_ address: UInt16) -> Bool { (bank.address..<(bank.address + bank.size)) ~= Int(address) }
        if (bank.isGROM) {
            let symbols = SymbolTable.currentGPL
            // A branch can go to a label in another GROM
            func grom(_ address: UInt16) -> UInt8 { isInBank(address) ? byte(address) : MemoryBus.shared.gromMemory.getByte(address) }
            func decode(_ start: UInt16, _ count: Int) -> [MemoryPoolViewModel.DisassemblyLine] {
                GPLDisassembler.disassemble(from: start, count: count,
                                            symbol: { symbols.gplOperand($0, $1, at: $2, read: grom) }, read: byte)
                    .prefix { isInBank($0.address) }
                    .map { .init(label: ">" + $0.address.hex() + ":", line: $0,
                                 symbol: symbols.isEmpty ? nil : symbols.gplLabel(at: $0.address, read: grom) ?? "") }
            }
            return showsListing && symbols.hasSource
                ? MemoryPoolViewModel.DisassemblyLine.listing(from: start, rows: count, symbols: symbols, wordAligned: false, read: byte) { decode($0, 1).first }
                    .filter { isInBank($0.address) }
                : decode(start, count)
        }
        // Right for any bank: a cartridge's listing matches all of them
        let module = MemoryBus.shared.module
        let symbols = SymbolTable.all.inBank(module?.romBankNumber(bank) ?? module?.currentRomBank)
        func decode(_ start: UInt16, _ count: Int) -> [MemoryPoolViewModel.DisassemblyLine] {
            TMS9900Disassembler.disassemble(from: start, count: count, f18a: false, symbol: symbols.operand) { address in
                UInt16(byte(address)) << 8 | UInt16(byte(address &+ 1))
            }.prefix { isInBank($0.address) }
                .map { .init(label: ">" + $0.address.hex() + ":", line: $0,
                             symbol: symbols.isEmpty ? nil : symbols.label(at: $0.address) ?? "") }
        }
        return showsListing && symbols.hasSource
            ? MemoryPoolViewModel.DisassemblyLine.listing(from: start, rows: count, symbols: symbols, wordAligned: true, read: byte) { decode($0, 1).first }
                .filter { isInBank($0.address) }
            : decode(start, count)
    }

    /// Finds text in the bank's disassembly, from the line found (or the first shown) to the
    /// bank's end, then round from its start. Backward decodes from the bank's start.
    private func searchDisassembly(_ text: String, forward: Bool) -> (found: AnyHashable, wrapped: Bool)? {
        guard let bank = selectedBank else { return nil }
        let image = bankImage
        let end = bank.address + bank.size
        let viewStart = Int(clampedStart(startAddress))
        let found = (disassemblyFinder.found as? Int).flatMap { (bank.address..<end) ~= $0 ? $0 : nil }

        func lines(from address: Int, count: Int) -> [MemoryPoolViewModel.DisassemblyLine] {
            disassemble(bank: bank, image: image, from: UInt16(truncatingIfNeeded: address), count: count)
        }
        /// The first (or last) matching line starting in from..<to
        func scan(_ from: Int, _ to: Int, last: Bool) -> Int? {
            var address = from
            var hit: Int? = nil
            while (address < to) {
                let chunk = lines(from: address, count: 512)
                guard !chunk.isEmpty else { break }
                for line in chunk {
                    guard address < to else { break }
                    if line.searchText.localizedCaseInsensitiveContains(text) {
                        hit = address
                        if (!last) { return hit }
                    }
                    address += max(1, line.length)
                }
            }
            return hit
        }

        var hit: Int?
        var wrapped = false
        if (forward) {
            let from = found.map { $0 + max(1, lines(from: $0, count: 1).first?.length ?? 1) } ?? viewStart
            hit = scan(min(from, end), end, last: false)
            if (hit == nil) {
                hit = scan(bank.address, min(from, end), last: false)
                wrapped = true
            }
        } else {
            let before = min(found ?? viewStart, end)
            hit = scan(bank.address, before, last: true)
            if (hit == nil) {
                hit = scan(before, end, last: true)
                wrapped = true
            }
        }
        guard let hit else { return nil }
        if (!disassembly.contains { Int($0.address) == hit }) {
            disassemblyHistory.append(startAddress)
            show(at: UInt16(hit))
        }
        return (hit, wrapped)
    }

    private func buildRows(bank: CartridgeBank, start: Int) -> [MemoryRow] {
        let rowCount = Self.size / Self.bytesPerRow
        return (0..<rowCount).map { row in
            let rowOffset = row * Self.bytesPerRow
            let address = ">" + UInt16(truncatingIfNeeded: bank.address + start + rowOffset).hex() + ":"
            let slice = bytes[rowOffset..<(rowOffset + Self.bytesPerRow)]
            let hex = slice.map { $0.hex() }.joined(separator: " ")
            let ascii = String(slice.map { byte -> Character in
                (byte >= 32 && byte < 127) ? Character(UnicodeScalar(byte)) : "\u{2727}"
            })
            let isEditable = isEditing && (start + rowOffset < bank.size)
            return MemoryRow(id: row, address: address, hex: hex, ascii: ascii, isEditable: isEditable,
                             selected: selectedColumns(rowStart: start + rowOffset, count: Self.bytesPerRow))
        }
    }

    /// The first program in each bank's header, for the bank list.
    private static func programs(in banks: [CartridgeBank], of module: Module) -> [String: String] {
        // Read without the CPU lock, like the dumps: only RAM changes under it
        var result: [String: String] = [:]
        for bank in banks where module.inspectByte(bank, 0) == 0xaa {
            let image = Data((0..<bank.size).map { module.inspectByte(bank, $0) })
            if let header = RPKCatalog.Header(image: image, at: 0, base: bank.address),
               let program = header.programs.first {
                result[bank.id] = program
            }
        }
        return result
    }

    /// The .rpk's own description of the cartridge.
    private static func describe(_ module: Module) -> [ModuleInfoRow] {
        var rows: [ModuleInfoRow] = []
        if let url = module.getURL() {
            let isBuiltIn = (url == CartridgeModel.bundledFinalGROM99URL)
            rows.append(ModuleInfoRow(label: "File", value: url.lastPathComponent + (isBuiltIn ? " (built into the app)" : "")))
        }
        guard let catalog = module.catalog else {
            return rows
        }
        rows.append(ModuleInfoRow(label: "Board", value: "\(catalog.pcbType): \(RPKCatalog.boardDescription(catalog.pcbType))"))
        if let name = catalog.name {
            rows.append(ModuleInfoRow(label: "Title", value: name))
        }
        if let year = catalog.year {
            rows.append(ModuleInfoRow(label: "Year", value: year))
        }
        if let distributor = catalog.distributor {
            rows.append(ModuleInfoRow(label: "Distributor", value: distributor))
        }
        for socket in catalog.sockets {
            let size = socket.size.map { sizeText($0) } ?? "missing"
            rows.append(ModuleInfoRow(label: "Socket \(socket.id)", value: "\(socket.file), \(size)"))
        }
        for ram in catalog.ram {
            let persistence = ram.persistentFile.map { "battery-backed, saved as \($0)" } ?? "volatile"
            rows.append(ModuleInfoRow(label: "RAM \(ram.id)", value: "\(ram.length) bytes, \(persistence)"))
        }
        return rows
    }

    private static func sizeText(_ size: Int) -> String {
        return (size >= 1024 && size % 1024 == 0) ? "\(size / 1024)K" : "\(size) bytes"
    }
}


// MARK: - HexEditable: positions count from the start of the selected bank

extension ModuleExplorerViewModel {
    var hexSpaceSize: Int { selectedBank?.size ?? 0 }

    var hexViewStart: Int {
        selectedBank.map { Int(clampedStart(startAddress)) - $0.address } ?? 0
    }

    func hexPosition(row: Int, column: Int) -> Int? {
        let position = hexViewStart + row * Self.bytesPerRow + column
        return (position < hexSpaceSize) ? position : nil
    }

    func readBytes(_ range: Range<Int>) -> [UInt8] {
        guard let module = CartridgeModel.shared.loadedModule, let bank = selectedBank else {
            return [UInt8](repeating: 0, count: range.count)
        }
        return TMS9900CPU.shared.synchronized { range.map { module.inspectByte(bank, $0) } }
    }

    /// Cartridge RAM only; only bytes that change are written.
    func writeBytes(_ position: Int, _ newBytes: [UInt8]) -> Bool {
        guard let module = CartridgeModel.shared.loadedModule, let bank = selectedBank, bank.isWritable else { return false }
        TMS9900CPU.shared.synchronized {
            for (i, byte) in newBytes.enumerated() where position + i < bank.size && module.inspectByte(bank, position + i) != byte {
                module.inspectWrite(bank, position + i, byte)
            }
        }
        refresh(force: true)
        return true
    }

    func revealHex(_ position: Int) {
        guard let bank = selectedBank else { return }
        if (showsDisassembly) {
            showsDisassembly = false
        }
        let start = hexViewStart
        guard !(start..<(start + Self.size)).contains(position) else { return }
        let row = min(position & ~(Self.bytesPerRow - 1), max(0, bank.size - Self.size))
        isRefreshing = true
        startAddress = UInt16(truncatingIfNeeded: bank.address + row)
        isRefreshing = false
        refresh(force: true)
    }
}
