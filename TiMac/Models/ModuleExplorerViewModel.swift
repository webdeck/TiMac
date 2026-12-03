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
final class ModuleExplorerViewModel: RefreshableViewModel {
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
    private(set) var banks: [CartridgeBank] = []
    private(set) var mappedBankIDs: Set<String> = []
    /// The first program named in each bank's header, by bank ID.
    private(set) var bankPrograms: [String: String] = [:]

    var selectedBankID: String? = nil {
        didSet {
            if (!isRefreshing && selectedBankID != oldValue) {
                startAddress = UInt16(selectedBank?.address ?? 0x6000)
            }
        }
    }

    /// The first address shown, within the selected bank.
    var startAddress: UInt16 = 0x6000 {
        didSet {
            if (!isRefreshing) {
                let clamped = clampedStart(startAddress)
                if (clamped != startAddress) {
                    startAddress = clamped
                    return
                }
                refresh(force: true)
            }
        }
    }

    private(set) var headerSummary: String? = nil
    private(set) var rows: [MemoryRow] = []
    private(set) var isEditing = false

    var selectedBank: CartridgeBank? {
        return banks.first { $0.id == selectedBankID }
    }

    /// Weak, so a freed module reads as nil: an ObjectIdentifier can be reused by the next module at the same address
    @ObservationIgnored private weak var shownModule: Module? = nil
    @ObservationIgnored private var bytes: [UInt8] = []
    @ObservationIgnored private var bankImage = Data()
    @ObservationIgnored private var isRefreshing = false


    func refresh() {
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
            update(\.banks, to: [])
            update(\.mappedBankIDs, to: [])
            update(\.bankPrograms, to: [:])
            update(\.selectedBankID, to: nil)
            update(\.headerSummary, to: nil)
            update(\.rows, to: [])
            bytes = []
            return
        }

        let isNewModule = (module !== shownModule)
        if (isNewModule) {
            shownModule = module
            update(\.moduleName, to: module.displayName)
            update(\.infoRows, to: Self.describe(module))
            let url = module.getURL()
            update(\.rpkURL, to: (url == CartridgeModel.bundledFinalGROM99URL) ? nil : url)
            // A bank of the old cartridge can share an ID with one of the new
            update(\.selectedBankID, to: nil)
        }

        // Board state changes on the CPU thread; read it in one go between instructions
        let (newBanks, mapped, state, imageFiles) = TMS9900CPU.shared.synchronized {
            let banks = module.inspectionBanks()
            let mapped = Set(module.mappedBanks(in: banks).map { $0.id })
            return (banks, mapped, module.inspectionStateRows(), (module.board as? FinalGROM99Board)?.loadedFileURLs ?? [])
        }
        update(\.stateRows, to: state)
        update(\.imageURLs, to: imageFiles)
        update(\.mappedBankIDs, to: mapped)
        if (isNewModule || newBanks != banks) {
            update(\.banks, to: newBanks)
            update(\.bankPrograms, to: Self.programs(in: newBanks, of: module))
        }
        if (selectedBank == nil) {
            update(\.selectedBankID, to: newBanks.first?.id)
            update(\.startAddress, to: UInt16(newBanks.first?.address ?? 0x6000))
        }

        guard let bank = selectedBank else {
            update(\.headerSummary, to: nil)
            update(\.rows, to: [])
            bytes = []
            return
        }

        // The whole bank, for its header (8K at most, so cheap at 20 Hz)
        let image = Data((0..<bank.size).map { module.inspectByte(bank, $0) })
        if (image != bankImage) {
            bankImage = image
            update(\.headerSummary, to: RPKCatalog.Header(image: image, at: 0, base: bank.address)?.summary)
        }

        let start = Int(clampedStart(startAddress)) - bank.address
        let newBytes = (0..<Self.size).map { index -> UInt8 in
            let offset = start + index
            return (offset >= 0 && offset < bank.size) ? image[offset] : 0
        }
        let editing = bank.isWritable && !TMS9900CPU.shared.isRunning
        if (force || newBytes != bytes || editing != isEditing || rows.isEmpty) {
            bytes = newBytes
            update(\.isEditing, to: editing)
            update(\.rows, to: buildRows(bank: bank, start: start))
        }
    }

    /// Applies an edited row of cartridge RAM while the CPU is paused. Values that aren't hex,
    /// and bytes past the end of the bank, are left as they were.
    func edit(row: Int, text: String) {
        guard !TMS9900CPU.shared.isRunning, let module = CartridgeModel.shared.loadedModule,
              let bank = selectedBank, bank.isWritable,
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
        TMS9900CPU.shared.synchronized {
            for i in 0..<Self.bytesPerRow where newBytes[i] != bytes[rowOffset + i] {
                let offset = start + rowOffset + i
                if (offset >= 0 && offset < bank.size) {
                    module.inspectWrite(bank, offset, newBytes[i])
                }
            }
        }
        refresh(force: true)
    }

    /// Keeps the dump inside the selected bank, on a 16-byte boundary.
    private func clampedStart(_ address: UInt16) -> UInt16 {
        guard let bank = selectedBank else {
            return address
        }
        let last = bank.address + max(0, bank.size - Self.size)
        let aligned = Int(address) & ~(Self.bytesPerRow - 1)
        return UInt16(min(max(aligned, bank.address), last))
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
            return MemoryRow(id: row, address: address, hex: hex, ascii: ascii, isEditable: isEditable)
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
