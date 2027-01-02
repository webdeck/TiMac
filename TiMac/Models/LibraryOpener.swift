//
//  LibraryOpener.swift
//  TiMac
//
//  Opening a library item or set as a favorite that isn't in the list: the current settings, with the
//  hardware it needs added and its media inserted. The setup before is kept to go back to.
//

import AppKit

extension DiskController {
    /// The ROMs the card needs
    var romSet: BIOSStore.ROMSet? {
        switch self {
        case .none: return nil
        case .tiFDC: return .tiFDC
        case .corcomp: return .corcomp
        case .corcompRevA: return .corcompRevA
        case .myarcDDCC: return .myarcDDCC
        case .bwg: return .bwg
        case .hfdc: return .hfdc
        case .hx5102: return .hx5102
        }
    }
}

extension LibraryModel {
    /// A setup ready to switch to, and what it changes
    struct Opening {
        var setup: EmulatorSetup
        /// The setup's settings while they are being changed
        var settings: [String: Any]
        /// Lines for the user: what is inserted, turned on, or left out
        var notes: [String] = []
        var manual: URL?
        var running: [Int64] = []
        var startsFinalGROM = false

        /// Puts a file in the drive or port of a settings key
        mutating func insert(_ url: URL, _ key: String, readOnly: Bool = false) throws {
            settings[key] = try url.bookmarkData(options: readOnly ? [.withSecurityScope, .securityScopeAllowOnlyReadAccess] : [.withSecurityScope],
                                                 includingResourceValuesForKeys: nil, relativeTo: nil)
            setup.media[key] = EmulatorSnapshot.MediaFile(path: url.path)
        }
    }

    static let previousSetupURL = URL.applicationSupportDirectory.appendingPathComponent("Previous Setup.\(Favorite.fileExtension)")
    /// BinModule takes no more (4096 banks)
    private static let largestDirectBin: Int64 = 0x2000000

    // MARK: Commands

    /// Opens a set, or an item by itself, after asking (it resets the console). A manual alone just opens.
    func open(_ items: [LibraryItem], name: String, completion: ((Result<String, Error>) -> Void)? = nil) {
        func fail(_ error: Error) {
            if let completion { completion(.failure(error)) } else { Self.showError("Unable to open “\(name)”", error.localizedDescription) }
        }
        do {
            if (items.allSatisfy { $0.kind == .manual }) {
                guard let item = items.first else { throw LibraryError("There is nothing in it.") }
                try openManual(fileURL(item))
                completion?(.success("Opened \(item.fileName)"))
                return
            }
            let opening = try prepare(items)
            guard Self.confirm("Open “\(name)”?", opening.notes.joined(separator: "\n") + "\n\nThis resets the console. Return to Previous Setup, in the Favorites menu, brings back what you have now.", button: "Open") else { return }
            try keepPreviousSetup()
            CartridgeModel.shared.startsFinalGROM99Image = opening.startsFinalGROM
            try FavoritesModel.shared.apply(Favorite(name: name, setup: opening.setup)) { warnings in
                self.runningItems = opening.running
                if let manual = opening.manual { try? self.openManual(manual) }
                self.report("Opened \(name)")
                if (!warnings.isEmpty && completion == nil) { Self.showError("“\(name)” was opened, with changes", warnings.joined(separator: "\n")) }
                completion?(.success((["Opened \(name)"] + opening.notes + warnings).joined(separator: "\n")))
            }
        } catch {
            fail(error)
        }
    }

    /// Goes back to what was set up before the first item was opened.
    func returnToPreviousSetup(completion: ((Result<String, Error>) -> Void)? = nil) {
        guard hasPreviousSetup, completion != nil || SettingsModel.confirmResettingChange("Return to the previous setup?") else { return }
        do {
            let favorite = try previousSetup()
            try FavoritesModel.shared.apply(favorite) { warnings in
                try? FileManager.default.removeItem(at: Self.previousSetupURL)
                self.hasPreviousSetup = false
                self.runningItems = []
                self.report("Returned to the previous setup")
                if (!warnings.isEmpty && completion == nil) { Self.showError("The previous setup is back, with changes", warnings.joined(separator: "\n")) }
                completion?(.success((["Returned to the previous setup"] + warnings).joined(separator: "\n")))
            }
        } catch {
            if let completion { completion(.failure(error)) } else { Self.showError("Unable to return to the previous setup", error.localizedDescription) }
        }
    }

    private func previousSetup() throws -> Favorite { try Favorite.read(Data(contentsOf: Self.previousSetupURL)) }

    /// The setup before the library's first item. A second one opened keeps it; once the user has gone on to something else, it's replaced.
    private func keepPreviousSetup() throws {
        guard !hasPreviousSetup || runningItem == nil else { return }
        let favorite = Favorite(name: "Previous Setup", setup: try EmulatorStateModel.shared.currentSetup())
        try FileManager.default.createDirectory(at: Self.previousSetupURL.deletingLastPathComponent(), withIntermediateDirectories: true)
        try Favorite.encoded(favorite).write(to: Self.previousSetupURL, options: .atomic)
        hasPreviousSetup = true
    }

    /// Adds one item to the machine as it is, as opening its file from Finder does.
    func insert(_ item: LibraryItem) {
        do {
            let url = try fileURL(item)
            switch item.kind {
            case .cartridge, .finalGROM:
                if (runsOnFinalGROM(item)) { open([item], name: item.title) } else { CartridgeModel.shared.openCartridgeFile(url, confirm: true) }
            case .disk: DiskDrivesModel.shared.openDiskImageURL(url)
            case .tape: TapeDecksModel.shared.openTapeURL(url)
            case .manual: try openManual(url)
            case .package: showInFinder([item])
            }
        } catch {
            Self.showError("Unable to insert “\(item.title)”", error.localizedDescription)
        }
    }

    private func openManual(_ url: URL) throws {
        let configuration = NSWorkspace.OpenConfiguration()
        configuration.activates = !Automation.isEnabled
        guard let application = NSWorkspace.shared.urlForApplication(toOpen: url) else { throw LibraryError("No app opens \(url.lastPathComponent).") }
        NSWorkspace.shared.open([url], withApplicationAt: application, configuration: configuration)
    }

    private func fileURL(_ item: LibraryItem) throws -> URL {
        guard let url = url(item), FileManager.default.fileExists(atPath: url.path) else { throw LibraryError("\(item.path) is missing.") }
        return url
    }

    func runsOnFinalGROM(_ item: LibraryItem) -> Bool {
        item.kind == .finalGROM && (item.usesFinalGROM || item.size > Self.largestDirectBin || LibraryRules.fileExtension(item.fileName) == "gcs")
    }

    // MARK: Working out the setup

    /// The current setup, or the items' favorite, with these items in it. Changes nothing itself; throws when it can't work.
    func prepare(_ items: [LibraryItem]) throws -> Opening {
        let programs = items.filter { $0.kind == .cartridge || $0.kind == .finalGROM }
        let disks = items.filter { $0.kind == .disk }, tapes = items.filter { $0.kind == .tape }
        guard !(programs + disks + tapes).isEmpty else {
            throw LibraryError("It has no cartridge, disk or tape. Its files are in the Finder.")
        }
        var favorite: Favorite?
        if let item = items.first(where: { $0.favorite != nil }) {
            favorite = FavoritesModel.shared.favorites.first { $0.id == item.favorite }
            guard favorite != nil else { throw LibraryError("The favorite “\(item.title)” opens with was removed. Choose another under Settings in its details.") }
        }
        // The user's setup, not the item running: the F18A of a demo isn't kept for the next game
        let current = try favorite?.setup ?? (hasPreviousSetup && runningItem != nil ? previousSetup().setup : EmulatorStateModel.shared.currentSetup())
        var opening = Opening(setup: current, settings: try current.readSettings())
        if let favorite {
            // Its cartridge, disks and tapes stay where the items don't go
            opening.notes.append("Settings: \(favorite.name)")
        } else {
            opening.setup.media = [:]
            for key in EmulatorStateModel.mediaKeys + FinalGROM99Board.selectionKeys where key != CartridgeModel.loadedModuleBookmarkKey { opening.settings[key] = nil }
        }
        let keepsCartridge = favorite != nil && !(favorite?.setup.cartridge ?? "").isEmpty

        // The cartridge: the set's, the one chosen for its disk, or what the disk's programs need
        var program = programs.first
        if (program == nil) {
            program = (disks + tapes).lazy.compactMap(\.cartridge).compactMap(self.item).first
            // (a Geneve starts from the disk)
            if program == nil, !keepsCartridge, !disks.contains(where: { $0.neededHardware.contains(where: \.isGeneve) }), let starter = disks.lazy.compactMap({ LibraryStarter.disk(contents: $0.contents) }).first {
                program = cartridge(for: starter)
                if (program == nil) { opening.notes.append("It needs \(starter.title), which isn’t in the library: the cartridge in now stays") }
            }
        }
        if let program {
            let url = try fileURL(program)
            opening.setup.media[CartridgeModel.loadedModuleBookmarkKey] = nil
            for key in FinalGROM99Board.selectionKeys { opening.settings[key] = nil }
            for key in [CartridgeModel.loadedModuleBookmarkKey, CartridgeModel.loadedModuleIsBundledFinalGROM99Key, CartridgeModel.loadedModuleIsStrangeCartKey] { opening.settings[key] = nil }
            if (runsOnFinalGROM(program)) {
                opening.settings[CartridgeModel.loadedModuleIsBundledFinalGROM99Key] = true
                var folders = program.path.split(separator: "/").map(String.init)
                let root = LibraryRules.fileExtension(program.fileName) == "gcs" ? url.deletingLastPathComponent() : folder!.appendingPathComponent(folders.removeFirst())
                opening.settings[SettingsModel.finalGROM99FolderBookmark] = try root.bookmarkData(options: [.withSecurityScope], includingResourceValuesForKeys: nil, relativeTo: nil)
                if (LibraryRules.fileExtension(program.fileName) == "gcs") {
                    opening.notes.append("Cartridge: the FinalGROM 99, showing \(program.fileName)’s folder")
                } else {
                    opening.settings.merge(FinalGROM99Board.startSettings(folders: folders.dropLast(), fileName: program.fileName)) { $1 }
                    opening.startsFinalGROM = true
                    opening.notes.append("Cartridge: \(program.title), on the FinalGROM 99")
                }
            } else {
                try opening.insert(url, CartridgeModel.loadedModuleBookmarkKey, readOnly: true)
                opening.notes.append("Cartridge: \(program.title)")
            }
            opening.setup.cartridge = program.title
        } else if (favorite == nil && opening.notes.isEmpty) {
            opening.notes.append("The cartridge in now stays")
        }
        if let tape = tapes.first {
            try opening.insert(try fileURL(tape), "CassetteBookmark1")
            opening.notes.append("CS1: \(tape.title)")
        }

        // Hardware, with what the user confirmed or didn't answer
        let used = [program].compactMap { $0 } + disks + tapes.prefix(1)
        var needed: [LibraryHardware: Bool] = [:]       // true: only a guess
        for item in used { for hardware in item.neededHardware { needed[hardware] = (needed[hardware] ?? true) && item.hardware[hardware] == .detected } }
        // A guess doesn't change a favorite the user chose
        try turnOn(favorite == nil ? needed : needed.filter { !$0.value }, hasCartridge: program != nil || keepsCartridge, &opening)
        try insertDisks(disks, needed, &opening)
        try chooseOverlay(items, needsMBX: needed[.mbx] != nil, &opening)

        opening.running = (programs.prefix(1) + disks + tapes).map(\.id)
        opening.manual = try items.first { $0.kind == .manual }.map(fileURL)
        let left = programs.dropFirst().map(\.title) + tapes.dropFirst().map(\.title)
        if (!left.isEmpty) { opening.notes.append("Not inserted: " + left.joined(separator: ", ")) }
        opening.setup.settings = try PropertyListSerialization.data(fromPropertyList: opening.settings, format: .binary, options: 0)
        return opening
    }

    /// The plainest of the library's cartridges with that title: extended_basic.rpk before extended_basic_25.rpk
    private func cartridge(for starter: LibraryStarter) -> LibraryItem? {
        items.filter { $0.kind == .cartridge && !$0.isMissing && starter.keys.contains(LibraryRules.key($0.title)) }
            .min { ($0.path.count, $0.path) < ($1.path.count, $1.path) }
    }

    private func turnOn(_ needed: [LibraryHardware: Bool], hasCartridge: Bool, _ opening: inout Opening) throws {
        func on(_ key: String, default isOn: Bool = false) -> Bool { opening.settings[key] as? Bool ?? isOn }
        func note(_ hardware: LibraryHardware) { opening.notes.append("Turned on: \(hardware.title)" + (needed[hardware] == true ? " (a guess)" : "")) }
        func requireROMs(_ set: BIOSStore.ROMSet, _ name: String) throws {
            guard BIOSStore.shared.isAvailable(set) else { throw LibraryError("It needs the \(name), whose ROMs (\(set.zipName)) aren’t in the ROMs folder.") }
        }

        // The console first: the rest depends on it
        let saved = (opening.settings[ConsoleModel.defaultsKey] as? String).flatMap(ConsoleModel.init(rawValue:)) ?? .defaultModel
        let old = saved.isAvailable ? saved : .defaultModel
        var console = old
        if (needed[.genmod] != nil) {
            console = .genmod
        } else if (needed.keys.contains(where: \.isGeneve)) {
            if (!console.isGeneve) { console = .geneve }
        } else if (needed[.ti998] != nil) {
            console = .ti99_8
        } else if (hasCartridge && console.noCartridgeMessage != nil)
                    || (console.requiredVDP != nil && (needed[.f18a] != nil || needed[.pico9918] != nil || (needed[.v9938] != nil && console.requiredVDP != .v9938)))
                    || (console.hasTMS9995 && (needed[.mbx] != nil || needed[.superAMS] != nil || needed[.pcode] != nil)) {
            console = .ti99_4a
        }
        guard console.isAvailable else { throw LibraryError("It needs the \(console.title), whose ROMs (\(console.missingZipNames.joined(separator: ", "))) aren’t in the ROMs folder.") }
        if (console != old) {
            opening.settings[ConsoleModel.defaultsKey] = console.rawValue
            opening.notes.append("Console: \(console.title)")
        }
        opening.setup.consoleModel = console.rawValue
        // A PFM 512A stays
        let bootROM = (opening.settings[GeneveBoard.bootROMKey] as? String).flatMap(GeneveBoard.BootROM.init(rawValue:))
        if (needed[.pfm] != nil && bootROM?.pfm == nil) {
            opening.settings[GeneveBoard.bootROMKey] = GeneveBoard.BootROM.pfm512.rawValue
            opening.notes.append("Boot ROM: PFM 512, which must have MDOS in it")
        }

        let vdp = (opening.settings[VDPType.defaultsKey] as? String).flatMap(VDPType.init(rawValue:)) ?? .defaultType
        for (hardware, type) in [(LibraryHardware.f18a, VDPType.f18a), (.pico9918, .pico9918), (.v9938, .v9938)]
            where needed[hardware] != nil && console.requiredVDP == nil && vdp != type && !(type == .pico9918 && vdp == .pico9918Pro) {
            opening.settings[VDPType.defaultsKey] = type.rawValue
            note(hardware)
        }
        opening.setup.vdpType = (console.requiredVDP ?? (opening.settings[VDPType.defaultsKey] as? String).flatMap(VDPType.init(rawValue:)) ?? .defaultType).rawValue

        let isTI = !console.hasTMS9995
        if (needed[.memory32K] != nil && isTI && !on(SettingsModel.memory32kEnabled, default: true)) {
            opening.settings[SettingsModel.memory32kEnabled] = true
            note(.memory32K)
        }
        if (needed[.superAMS] != nil && isTI && !console.isSGCPU && !on(SettingsModel.samsEnabled)) {
            opening.settings[SettingsModel.samsEnabled] = true
            note(.superAMS)
        }
        if (needed[.speech] != nil && !on(SettingsModel.speechEnabled, default: true)) {
            try requireROMs(.speech, "Speech Synthesizer")
            opening.settings[SettingsModel.speechEnabled] = true
            note(.speech)
        }
        if (needed[.mbx] != nil && !on(MBX.defaultsKey)) {
            try requireROMs(.mbx, "MBX")
            opening.settings[MBX.defaultsKey] = true
            note(.mbx)
        }
        if (needed[.pcode] != nil && !on(PCodeCard.enabledKey)) {
            try requireROMs(.pcode, "P-Code card")
            opening.settings[PCodeCard.enabledKey] = true
            note(.pcode)
        }
        if (needed[.tipi] != nil && !on(SettingsModel.tipiEnabled)) {
            try requireROMs(.tipi, "TIPI")
            opening.settings[SettingsModel.tipiEnabled] = true
            note(.tipi)
        }
        for (hardware, key) in [(LibraryHardware.sidMaster, SIDMaster99.enabledKey), (.forti, FORTi.enabledKey)] where needed[hardware] != nil && !on(key) {
            opening.settings[key] = true
            note(hardware)
        }
    }

    /// The first keypad overlay among the items' pictures. An MBX game without one uses the keypad's
    /// own top row, so the last game's goes, but not one that came with a favorite.
    private func chooseOverlay(_ items: [LibraryItem], needsMBX: Bool, _ opening: inout Opening) throws {
        let overlays = items.lazy.flatMap { self.images[$0.id] ?? [] }.filter { $0.kind == .keypadOverlay }.compactMap(self.url)
        if let url = overlays.first(where: { FileManager.default.fileExists(atPath: $0.path) }) {
            opening.settings[MBX.overlayBookmarkKey] = try url.bookmarkData(options: [.withSecurityScope, .securityScopeAllowOnlyReadAccess],
                                                                            includingResourceValuesForKeys: nil, relativeTo: nil)
            opening.notes.append("Keypad overlay: \(url.deletingPathExtension().lastPathComponent)")
        } else if (needsMBX && !items.contains { $0.favorite != nil }) {
            opening.settings[MBX.overlayBookmarkKey] = nil
        }
    }

    /// The disks in their drives, on the controller there is if it reads them, else on one that does
    private func insertDisks(_ disks: [LibraryItem], _ needed: [LibraryHardware: Bool], _ opening: inout Opening) throws {
        let ext = { (item: LibraryItem) in LibraryRules.fileExtension(item.fileName) }
        let floppies = disks.filter { LibraryRules.floppyExtensions.contains(ext($0)) }
        // shortcut: every .chd is taken for an HFDC hard disk; an IDE or SCSI one is inserted from the Disks menu
        let hardDisks = disks.filter { ext($0) == "chd" }, cards = disks.filter { ext($0) == "cf7" }
        if let other = disks.first(where: { !["chd", "cf7"].contains(ext($0)) && !LibraryRules.floppyExtensions.contains(ext($0)) }) {
            throw LibraryError("\(other.fileName) is for an IDE or SCSI card. Turn the card on in Settings > Disks and insert it from the Disks menu.")
        }
        let console = ConsoleModel(rawValue: opening.setup.consoleModel) ?? .ti99_4a
        func conflict(_ controller: DiskController) -> String? {
            SettingsModel.cruConflict(diskController: controller, samsEnabled: opening.settings[SettingsModel.samsEnabled] as? Bool ?? false,
                                      pcodeCard: (opening.settings[PCodeCard.enabledKey] as? Bool ?? false) && PCodeCard.hasROMs, console: console)
        }

        var controller = (opening.settings[DiskController.defaultsKey] as? String).flatMap(DiskController.init(rawValue:)) ?? .saved
        let needsHFDC = !hardDisks.isEmpty || needed[.hfdc] != nil, needsDouble = needed[.doubleDensity] != nil
        func reads(_ controller: DiskController) -> Bool {
            controller != .none && (!needsHFDC || controller == .hfdc) && (!needsDouble || !controller.readsSingleDensityOnly)
        }
        if (!(floppies + hardDisks).isEmpty && !reads(controller)) {
            let choices = ([.tiFDC, .hfdc, .corcomp, .corcompRevA, .myarcDDCC, .bwg] as [DiskController]).filter(reads)
            let available = choices.filter { $0.romSet.map(BIOSStore.shared.isAvailable) ?? true }
            guard !available.isEmpty else {
                throw LibraryError("It needs a disk controller that reads its disks. None of these has its ROMs in the ROMs folder: \(choices.map(\.title).joined(separator: ", ")).")
            }
            controller = available.first { conflict($0) == nil } ?? available[0]
            opening.settings[DiskController.defaultsKey] = controller.rawValue
            opening.notes.append("Disk controller: \(controller.title)")
        }
        if let problem = conflict(controller) { throw LibraryError(problem) }

        let drives = controller.floppyDriveCount
        for (index, disk) in floppies.prefix(drives).enumerated() {
            try opening.insert(try fileURL(disk), "HFDCFloppyBookmark\(index + 1)")
            opening.notes.append("DSK\(index + 1): \(disk.title)")
        }
        for (index, disk) in hardDisks.prefix(MyarcHFDC.hardDiskCount).enumerated() {
            try opening.insert(try fileURL(disk), "HFDCHardDiskBookmark\(index + 1)")
            opening.notes.append("WDS\(index + 1): \(disk.title)")
        }
        if let card = cards.first {
            guard CF7Card.Configuration.saved.adapter != nil else { throw LibraryError("\(card.fileName) needs a CF7+ or nanoPEB. Choose one in Settings > Disks first.") }
            try opening.insert(try fileURL(card), DiskDrivesModel.cfBookmarkKey)
            opening.notes.append("CF card: \(card.title)")
        }
        let left = floppies.dropFirst(drives) + hardDisks.dropFirst(MyarcHFDC.hardDiskCount) + cards.dropFirst()
        if (!left.isEmpty) { opening.notes.append("For later (Insert puts them in a drive): " + left.map(\.title).joined(separator: ", ")) }
    }

    // MARK: What runs

    /// The item opened from the library that is still inserted: the set's cartridge, else its first disk or tape
    var runningItem: LibraryItem? {
        // Read so that a menu item that depends on it follows what is inserted: the URLs aren't observed
        _ = (DiskDrivesModel.shared.floppyNames, DiskDrivesModel.shared.hardDiskNames, TapeDecksModel.shared.decks.map(\.name))
        return runningItems.lazy.compactMap(item).first(where: isInserted)
    }

    func isInserted(_ item: LibraryItem) -> Bool {
        guard let path = url(item)?.standardizedFileURL.path else { return false }
        return insertedPaths.contains(path)
    }

    /// The files, and folder disks, that the cartridge port, drives and cassette decks have open
    var insertedPaths: [String] {
        let cartridges = CartridgeModel.shared, drives = DiskDrivesModel.shared
        var urls: [URL?] = cartridges.isFinalGROM99ImageLoaded ? (cartridges.loadedModule?.board as? FinalGROM99Board)?.loadedFileURLs ?? [] : [cartridges.loadedModule?.getURL()]
        urls += (0..<MyarcHFDC.floppyCount).map(drives.floppyURL) + (0..<MyarcHFDC.hardDiskCount).map(drives.hardDiskURL)
        urls += (0..<WHTSCSI.deviceCount).map(drives.scsiURL) + (0..<2).map(drives.ideURL) + [drives.cfURL]
        urls += (0..<CassettePort.driveCount).map(TapeDecksModel.shared.url)
        return urls.compactMap { $0?.standardizedFileURL.path }
    }

    // MARK: Hardware and sets

    func setHardware(_ hardware: LibraryHardware, _ state: LibraryHardware.State?, of item: LibraryItem) {
        var item = item
        item.hardware[hardware] = state
        save(item)
    }

    func save(_ item: LibraryItem) { change { try $0.save(item) } }

    func set(_ id: Int64) -> LibrarySet? { sets.first { $0.id == id } }
    func items(of set: LibrarySet) -> [LibraryItem] { set.items.compactMap(item) }
    func sets(with item: LibraryItem) -> [LibrarySet] { sets.filter { $0.state == .accepted && $0.items.contains(item.id) } }

    func open(_ set: LibrarySet, completion: ((Result<String, Error>) -> Void)? = nil) {
        open(items(of: set).filter { !$0.isMissing }, name: set.name, completion: completion)
    }

    var acceptedSets: [LibrarySet] { sets.filter { $0.state == .accepted } }
    var suggestedSets: [LibrarySet] { sets.filter { $0.state == .suggested } }

    func showSet(_ set: LibrarySet) { show(.set(set.id)) }

    /// The cartridges a disk or tape can be opened with: the languages, and the one chosen
    func languageCartridges(with chosen: Int64?) -> [LibraryItem] {
        items.filter { $0.id == chosen || ($0.kind == .cartridge && !$0.isMissing && $0.category.uppercased().hasPrefix("LANGUAGE")) }
    }

    /// Drops items whose files are gone.
    func forget(_ items: [LibraryItem]) {
        let items = items.filter(\.isMissing)
        change { index in try items.forEach { try index.remove($0.id) } }
        items.forEach { trashImages(of: $0.id) }
    }

    func save(_ set: LibrarySet) { change { try $0.save(set) } }

    func answer(_ sets: [LibrarySet], _ state: LibrarySet.State) {
        change { index in
            for var set in sets {
                set.state = state
                try index.save(set)
            }
        }
    }

    /// Asks for a name and links the items, cartridge first, then disks, tapes and manuals.
    func link(_ items: [LibraryItem]) {
        let sorted = Self.setOrder(items)
        guard !NSApp.isShowingModal, let name = FavoritesModel.askName("Link \(items.count) items as a set", "Opening the set inserts its cartridge, disks and tape, and opens its manual.",
                                                                       sorted.first?.title ?? "", button: "Link") else { return }
        link(sorted, name: name)
    }

    /// As a set opens them: the cartridge, then the disks by name
    nonisolated static func setOrder(_ items: [LibraryItem]) -> [LibraryItem] {
        let order: [LibraryKind] = [.cartridge, .finalGROM, .disk, .tape, .manual, .package]
        return items.sorted { a, b in
            let (x, y) = (order.firstIndex(of: a.kind)!, order.firstIndex(of: b.kind)!)
            return x != y ? x < y : a.path.localizedStandardCompare(b.path) == .orderedAscending
        }
    }

    var setNames: [String] { acceptedSets.map(\.name) }

    // shortcut: of sets with the same name, the first; choose by id if people have such sets
    func set(named name: String) -> LibrarySet? {
        let name = name.trimmingCharacters(in: .whitespacesAndNewlines)
        return acceptedSets.first { $0.name.caseInsensitiveCompare(name) == .orderedSame }
    }

    func addToSetWithPrompt(_ items: [LibraryItem]) {
        guard !items.isEmpty, !NSApp.isShowingModal,
              let name = askChoice(items.count == 1 ? "Add “\(items[0].title)” to a set" : "Add \(items.count) items to a set", "Type the start of its name, or choose it.",
                                   "", from: setNames, button: "Add") else { return }
        guard let set = set(named: name) else { return Self.showError("There is no set named “\(name)”", "To make a new one, select two or more items and choose Link as Set….") }
        add(items, to: set)
    }

    /// After those in it, whose order stays: the first disk goes in DSK1.
    func add(_ items: [LibraryItem], to set: LibrarySet) {
        let new = items.filter { !set.items.contains($0.id) }
        var changed = set
        changed.items += Self.setOrder(new).map(\.id)
        guard new.isEmpty || change({ try $0.save(changed) }) else { return }
        report(new.isEmpty ? "Already in \(set.name)" : "Added \(new.count) to \(set.name)")
    }

    func link(_ items: [LibraryItem], name: String) { save(LibrarySet(name: name, items: items.map(\.id))) }

    func removeSet(_ set: LibrarySet) {
        // One TiMac suggested isn't suggested again
        if (set.match != nil) { answer([set], .rejected) } else { change { try $0.removeSet(set.id) } }
        if (filter == .set(set.id)) { filter = .all }
    }

    static func confirm(_ message: String, _ detail: String, button: String) -> Bool { FavoritesModel.confirm(message, detail, button: button) }
}
