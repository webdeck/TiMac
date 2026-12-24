//
//  EmulatorStateModel.swift
//  TiMac
//
//  Save State… and Restore State… (Emulator menu, MCP save_state/load_state, .tistate files opened
//  from Finder): the settings and every chip's state, written while paused. Media is referenced
//  through the settings' bookmarks, not copied. See docs/save-state.md.
//

import AppKit
import Foundation
import UniformTypeIdentifiers


/// A saved state file (.tistate): a binary property list.
struct EmulatorSnapshot: Codable {
    static let currentVersion = 1
    static let fileExtension = "tistate"

    struct NewerVersionError: LocalizedError {
        let version: Int
        var errorDescription: String? {
            "It was saved by a newer version of TiMac (state format \(version)); this one reads format \(EmulatorSnapshot.currentVersion)."
        }
    }

    /// A referenced file as it was when saved, to tell the user it has changed or gone since.
    struct MediaFile: Codable {
        var path: String
        var size: Int64?
        var modified: Date?
    }

    var version: Int = Self.currentVersion
    var appVersion: String
    var saved: Date
    /// The app's settings, as a property list ([String: Any]), media bookmarks included
    var settings: Data
    /// By settings key: the file each media bookmark referred to
    var media: [String: MediaFile]
    var consoleModel: String
    var vdpType: String
    /// For Quick Look (TIFilePreview reads these keys itself): the screen as a PNG, and the
    /// cartridge's name (the FinalGROM 99's running image, as its menu named it)
    var screen: Data?
    var cartridge: String?

    var cpu: TMS9900CPU.SavedState
    var bus: MemoryBus.SavedState
    var sams: SAMSMemory.SavedState
    var cru: TMS9901CRU.SavedState
    var vdp: Data
    var sound: TMS9919Sound.SavedState
    var speech: TMS5220Speech.SavedState
    var mouse: MechatronicsMouse.SavedState
    var cassette: CassettePort.SavedState
    var module: Module.SavedState?
    var hfdc: MyarcHFDC.SavedState
    var tiFDC: TIDiskController.SavedState
    /// The CorComp card fitted, if one is (absent in older files)
    var corcomp: CorCompDiskController.SavedState?
    /// The Myarc Disk Controller, if it's fitted (absent in older files)
    var myarcDDCC: MyarcDiskController.SavedState?
    /// The BwG Disk Controller, if it's fitted (absent in older files)
    var bwg: BwGDiskController.SavedState?
    /// The TI-99/8's Hexbus drive, if it's fitted (absent in older files)
    var hx5102: HX5102.SavedState?
    var hexbusInterface: HexbusInterface.SavedState?
    var tipi: TIPIDSR.SavedState?
    /// The Geneve, if it's the console (absent in older files)
    var geneve: GeneveBoard.SavedState?
    var ti998: TI998Board.SavedState?
    /// The MBX, if it's plugged in (absent in older files)
    var mbx: MBXConsole.State?
    /// The SID Master 99, if it's fitted (absent in older files)
    var sid: SIDMaster99.SavedState?
    /// The FORTi card's four chips, if it's fitted (absent in older files)
    var forti: [TMS9919Sound.SavedState]?
    /// The multi-cartridge expander's slots 2 to 4 and the slot selected, if it's plugged in (absent in older files)
    var expander: Expander?
    /// The TI-99/4's handsets, if they're connected (absent in older files)
    var handsets: IRHandsets.SavedState?

    struct Expander: Codable {
        var modules: [Module.SavedState?]
        var active: Int
    }

    private struct Version: Decodable {
        var version: Int
    }

    static func read(_ data: Data) throws -> EmulatorSnapshot {
        let version = try PropertyListDecoder().decode(Version.self, from: data).version
        guard version <= currentVersion else {
            throw NewerVersionError(version: version)
        }
        return try PropertyListDecoder().decode(EmulatorSnapshot.self, from: data)
    }

    func encoded() throws -> Data {
        let encoder = PropertyListEncoder()
        encoder.outputFormat = .binary
        return try encoder.encode(self)
    }
}


/// Every setting and what's inserted, without the machine's state: a favorite (`Favorite`), and the
/// part of a saved state that is applied first.
struct EmulatorSetup: Codable {
    var appVersion: String
    var saved: Date
    /// As in `EmulatorSnapshot`
    var settings: Data
    var media: [String: EmulatorSnapshot.MediaFile]
    var consoleModel: String
    var vdpType: String
    var screen: Data?
    var cartridge: String?

    func readSettings() throws -> [String: Any] {
        guard let settings = try PropertyListSerialization.propertyList(from: settings, format: nil) as? [String: Any] else {
            throw StateError("Its settings are unreadable.")
        }
        return settings
    }
}


@MainActor
final class EmulatorStateModel {
    static let shared = EmulatorStateModel()

    static let stateType = UTType(exportedAs: "com.webdeck.timac.state", conformingTo: .data)

    /// Settings that aren't saved or restored: the Mac's folders, the recent files, Sparkle's (SU), the windows' places and the joystick controls
    private static let localKeys: Set<String> = [
        BIOSStore.folderBookmarkKey, "DiskPreviewFolderBookmarks", SettingsView.tabKey, "EmulatorWindowScale", ScreenSpeaker.speaksChangesKey,
        SettingsModel.breakpoints, KeyboardMatrix.joystickKeysKey, KeyboardMatrix.keyMapKeys[0], KeyboardMatrix.keyMapKeys[1], KeyboardMatrix.keyMapKeys[2], KeyboardMatrix.keyMapKeys[3], KeyboardMatrix.alphaLockOppositeKey, GameControllerJoysticks.buttonActionsKey, GameControllerJoysticks.mbxButtonActionsKey, "Debug", "MCPServer", "MCPPort", "AutomationMenu",
    ]
    private static let localPrefixes = ["NS", "Apple", "com.apple.", "com_apple_", "SU", "Recent", SerialConnections.defaultsPrefix]

    /// The settings that are bookmarks of files in the drives and cartridge port
    static var mediaKeys: [String] {
        ["loadedModuleBookmark"]
            + (1...MyarcHFDC.floppyCount).map { "HFDCFloppyBookmark\($0)" }
            + (1...MyarcHFDC.hardDiskCount).map { "HFDCHardDiskBookmark\($0)" }
            + (1...CassettePort.driveCount).map { "CassetteBookmark\($0)" }
            + (0..<2).map(DiskDrivesModel.ideBookmarkKey)
            + (0..<WHTSCSI.deviceCount).map(DiskDrivesModel.scsiBookmarkKey)
            + [DiskDrivesModel.cfBookmarkKey]
            + (2...MultiCartridge.slotCount).map(MultiCartridge.bookmarkKey)
    }

    private init() {}

    private static func isSaved(_ key: String) -> Bool {
        !localKeys.contains(key) && !localPrefixes.contains { key.hasPrefix($0) }
    }

    private static var domainName: String { Bundle.main.bundleIdentifier ?? "com.webdeck.TiMac" }


    // MARK: Saving

    /// Asks for a file and saves the state. Paused only.
    func saveWithPanel() {
        guard !NSApp.isShowingModal, !TMS9900CPU.shared.isRunning else { return }
        let panel = NSSavePanel()
        panel.title = "Save State"
        panel.prompt = "Save"
        let name = (Self.cartridgeTitle() ?? "TI-99 4A")
            .replacingOccurrences(of: "/", with: "-").replacingOccurrences(of: ":", with: "-")
        panel.nameFieldStringValue = name + ".\(EmulatorSnapshot.fileExtension)"
        panel.allowedContentTypes = [Self.stateType]
        guard let url = Automation.run(panel).first else {
            return
        }
        do {
            try save(to: url)
            RecentFiles.shared.note(url, kind: .state)
            Automation.report("Saved state \(url.lastPathComponent)")
        } catch {
            Self.showError("Unable to save the state", "\(url.lastPathComponent): \(error.localizedDescription)")
        }
    }

    /// The cartridge's name: the FinalGROM 99's running image as its menu named it, rather than
    /// the card's own name
    static func cartridgeTitle() -> String? {
        let image = (CartridgeModel.shared.loadedModule?.board as? FinalGROM99Board).flatMap { $0.isImageLoaded ? $0.loadedImageName : nil }
        return image ?? CartridgeModel.shared.loadedModuleName
    }

    /// Writes the state to `url`. Changed disks, tapes and cartridge RAM are written back first,
    /// so the files the state refers to match it.
    func save(to url: URL) throws {
        let cpu = TMS9900CPU.shared
        guard !cpu.isRunning else {
            throw StateError("Pause the emulator first.")
        }
        let setup = try currentSetup()
        let bus = MemoryBus.shared
        let vdp = try VDP.current.saveState()
        let snapshot = cpu.synchronized {
            EmulatorSnapshot(
                appVersion: setup.appVersion, saved: setup.saved, settings: setup.settings, media: setup.media,
                consoleModel: setup.consoleModel, vdpType: setup.vdpType, screen: setup.screen, cartridge: setup.cartridge,
                cpu: cpu.savedState, bus: bus.savedState, sams: bus.sams.savedState, cru: TMS9901CRU.shared.savedState,
                vdp: vdp, sound: TMS9919Sound.shared.savedState,
                speech: TMS5220Speech.shared.savedState, mouse: MechatronicsMouse.shared.savedState,
                cassette: CassettePort.shared.savedState, module: MultiCartridge.shared.modules[0]?.savedState,
                hfdc: bus.hfdc.savedState, tiFDC: bus.tiFDC.savedState,
                corcomp: [bus.corcomp, bus.corcompRevA].first(where: \.isEnabled)?.savedState,
                myarcDDCC: bus.myarcDDCC.isEnabled ? bus.myarcDDCC.savedState : nil,
                bwg: bus.bwg.isEnabled ? bus.bwg.savedState : nil, hx5102: bus.hx5102.isEnabled ? bus.hx5102.savedState : nil,
                hexbusInterface: bus.hexbusInterface.isEnabled ? bus.hexbusInterface.savedState : nil,
                tipi: (bus.dsrMemory[TIPIDSR.cruAddress] as? TIPIDSR)?.savedState,
                geneve: bus.geneve?.savedState, ti998: bus.ti998?.savedState, mbx: MBX.shared.savedState, sid: SIDMaster99.shared.savedState,
                forti: FORTi.shared.savedState,
                expander: MultiCartridge.shared.isEnabled ? .init(modules: MultiCartridge.shared.modules.dropFirst().map { $0?.savedState }, active: MultiCartridge.shared.active) : nil,
                handsets: IRHandsets.shared.isAttached ? IRHandsets.shared.state : nil)
        }
        try snapshot.encoded().write(to: url, options: .atomic)
    }

    /// The settings and media now in use. Changed disks, tapes and cartridge RAM are written back first.
    func currentSetup() throws -> EmulatorSetup {
        flushMedia()
        let defaults = UserDefaults.standard.persistentDomain(forName: Self.domainName) ?? [:]
        let settings = try PropertyListSerialization.data(fromPropertyList: defaults.filter { Self.isSaved($0.key) }, format: .binary, options: 0)
        var media: [String: EmulatorSnapshot.MediaFile] = [:]
        for key in Self.mediaKeys {
            if let bookmark = defaults[key] as? Data, let file = Self.mediaFile(bookmark) {
                media[key] = file
            }
        }
        let screen = VDP.current.latestFrame(ifNewerThan: -1)?.image.flatMap {
            NSBitmapImageRep(cgImage: $0).representation(using: .png, properties: [:])
        }
        return EmulatorSetup(appVersion: Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String ?? "",
                             saved: Date(), settings: settings, media: media,
                             consoleModel: Console.current.rawValue, vdpType: VDP.currentType.rawValue,
                             screen: screen, cartridge: Self.cartridgeTitle())
    }

    private func flushMedia() {
        DiskDrivesModel.shared.flushAll()
        TapeDecksModel.shared.flushAll()
        CartridgeModel.shared.saveCartridgeRAM()
    }

    /// The file a bookmark refers to, with its size and date
    private static func mediaFile(_ bookmark: Data) -> EmulatorSnapshot.MediaFile? {
        withMediaURL(bookmark) { url in
            let attributes = try? FileManager.default.attributesOfItem(atPath: url.path)
            return EmulatorSnapshot.MediaFile(path: url.path, size: (attributes?[.size] as? NSNumber)?.int64Value,
                                              modified: attributes?[.modificationDate] as? Date)
        }
    }

    /// Runs `body` with the file a media bookmark refers to, with the sandbox's access to it
    nonisolated static func withMediaURL<T>(_ bookmark: Data, _ body: (URL) -> T) -> T? {
        var isStale = false
        guard let url = try? URL(resolvingBookmarkData: bookmark, options: [.withSecurityScope],
                                 relativeTo: nil, bookmarkDataIsStale: &isStale) else {
            return nil
        }
        let accessing = url.startAccessingSecurityScopedResource()
        defer {
            if (accessing) {
                url.stopAccessingSecurityScopedResource()
            }
        }
        return body(url)
    }


    // MARK: Restoring

    /// Asks for a file, confirms, and restores it. Paused only.
    func restoreWithPanel() {
        guard !NSApp.isShowingModal, !TMS9900CPU.shared.isRunning else { return }
        let panel = NSOpenPanel()
        panel.title = "Restore State"
        panel.prompt = "Restore"
        panel.allowedContentTypes = [Self.stateType]
        panel.allowsMultipleSelection = false
        panel.canChooseDirectories = false
        guard let url = Automation.run(panel).first else {
            return
        }
        restore(from: url, confirm: true)
    }

    static func isStateFile(_ url: URL) -> Bool {
        url.isFileURL && url.pathExtension.lowercased() == EmulatorSnapshot.fileExtension
    }

    /// A .tistate handed to the app (Finder, `open -a TiMac`): restored after confirming, once no
    /// alert is up. Refused while running.
    func openStateURL(_ url: URL) {
        NSApp.performWhenNoModal { [self] in
            guard !TMS9900CPU.shared.isRunning else {
                Self.showError("Unable to restore \(url.lastPathComponent)", "Pause the emulator first.")
                return
            }
            restore(from: url, confirm: true)
        }
    }

    /// Reads, confirms (`confirm`, skipped under automation) and restores. Errors are shown as alerts
    /// (reported under automation). Returns whether it restored.
    @discardableResult
    func restore(from url: URL, confirm: Bool) -> Bool {
        do {
            let warnings = try restore(from: url) { confirm ? Self.confirmRestore(url) : true }
            if let warnings = warnings {
                RecentFiles.shared.note(url, kind: .state)
                Automation.report("Restored state \(url.lastPathComponent)")
                if (!warnings.isEmpty) {
                    let alert = NSAlert()
                    alert.alertStyle = .warning
                    alert.messageText = "The state was restored, with changes"
                    alert.informativeText = warnings.joined(separator: "\n")
                    Automation.show(alert)
                }
                return true
            }
        } catch {
            Self.showError("Unable to restore the state", "\(url.lastPathComponent): \(error.localizedDescription)")
        }
        return false
    }

    /// Reads and restores `url` once `confirm` agrees. Returns nil if it didn't, otherwise what
    /// couldn't be restored as saved (files missing or changed since).
    func restore(from url: URL, confirm: () -> Bool) throws -> [String]? {
        guard !TMS9900CPU.shared.isRunning else {
            throw StateError("Pause the emulator first.")
        }
        let accessing = url.startAccessingSecurityScopedResource()
        defer {
            if (accessing) {
                url.stopAccessingSecurityScopedResource()
            }
        }
        let snapshot = try EmulatorSnapshot.read(Data(contentsOf: url))
        guard let settings = try PropertyListSerialization.propertyList(from: snapshot.settings, format: nil) as? [String: Any] else {
            throw StateError("Its settings are unreadable.")
        }
        guard confirm() else {
            return nil
        }
        return apply(snapshot, settings: settings)
    }

    private static func confirmRestore(_ url: URL) -> Bool {
        guard !Automation.isEnabled else { return true }  // automation launch: no confirmation
        guard !NSApp.isShowingModal else { return false }
        let alert = NSAlert()
        alert.messageText = "Restore the state in \(url.lastPathComponent)?"
        alert.informativeText = "The running program, the settings and the cartridge, disks and tapes inserted are replaced by the saved ones."
        alert.addButton(withTitle: "Restore")
        alert.addButton(withTitle: "Cancel")
        return alert.runModal() == .alertFirstButtonReturn
    }

    /// The settings, the console they configure (reset), then the media. Returns what couldn't be set
    /// up as saved. `isExact`: a saved state, which also needs the media unchanged since.
    func applySetup(_ setup: EmulatorSetup, settings: [String: Any], isExact: Bool) -> [String] {
        var warnings = mediaWarnings(setup.media, settings: settings, isExact: isExact)
        // A paste can't go on: the keys it holds are released after, and it would wait for them forever
        TextPaster.shared.stop()
        flushMedia()    // nothing waiting to be written is lost

        let defaults = UserDefaults.standard
        let current = defaults.persistentDomain(forName: Self.domainName) ?? [:]
        for key in current.keys where Self.isSaved(key) && settings[key] == nil {
            defaults.removeObject(forKey: key)
        }
        for (key, value) in settings where Self.isSaved(key) {
            defaults.set(value, forKey: key)
        }

        TMS9900CPU.shared.resetSystem {
            SettingsModel.applySavedSettings()
        }
        CartridgeModel.shared.reloadFromDefaults()
        DiskDrivesModel.shared.reloadFromDefaults()
        TapeDecksModel.shared.reloadFromDefaults()

        if (Console.current.rawValue != setup.consoleModel) {
            let saved = ConsoleModel(rawValue: setup.consoleModel)?.title ?? setup.consoleModel
            warnings.append("The \(saved)'s ROMs aren't in the BIOS folder: it starts as the \(Console.current.title).")
        }
        return warnings
    }

    /// The setup, then each chip's state.
    private func apply(_ snapshot: EmulatorSnapshot, settings: [String: Any]) -> [String] {
        let setup = EmulatorSetup(appVersion: snapshot.appVersion, saved: snapshot.saved, settings: snapshot.settings, media: snapshot.media,
                                  consoleModel: snapshot.consoleModel, vdpType: snapshot.vdpType)
        var warnings = applySetup(setup, settings: settings, isExact: true)
        let cpu = TMS9900CPU.shared
        let bus = MemoryBus.shared
        cpu.synchronized {
            if let state = snapshot.expander, MultiCartridge.shared.isEnabled {
                for (module, state) in zip(MultiCartridge.shared.modules.dropFirst(), state.modules) {
                    if let state = state { module?.restore(state) }
                }
                bus.restoreExpander(slot: state.active)
            }
            bus.restore(snapshot.bus)
            bus.sams.restore(snapshot.sams)
            if let module = MultiCartridge.shared.modules[0], let state = snapshot.module {
                module.restore(state)
            }
            if (VDP.currentType.rawValue == snapshot.vdpType) {
                do {
                    try VDP.current.restoreState(snapshot.vdp)
                } catch {
                    warnings.append("The VDP's state is unreadable: \(error.localizedDescription)")
                }
            } else {
                let saved = VDPType(rawValue: snapshot.vdpType)?.title ?? snapshot.vdpType
                warnings.append("The VDP is the \(VDP.currentType.title), not the \(saved) saved: it starts from reset.")
            }
            TMS9919Sound.shared.restore(snapshot.sound)
            TMS5220Speech.shared.restore(snapshot.speech)
            MechatronicsMouse.shared.restore(snapshot.mouse)
            CassettePort.shared.restore(snapshot.cassette)
            bus.hfdc.restore(snapshot.hfdc)
            bus.tiFDC.restore(snapshot.tiFDC)
            if let state = snapshot.corcomp, let card = [bus.corcomp, bus.corcompRevA].first(where: \.isEnabled) {
                card.restore(state)
            }
            if let state = snapshot.bwg, bus.bwg.isEnabled { bus.bwg.restore(state) }
            if let state = snapshot.myarcDDCC, bus.myarcDDCC.isEnabled {
                bus.myarcDDCC.restore(state)
            }
            if let tipi = bus.dsrMemory[TIPIDSR.cruAddress] as? TIPIDSR, let state = snapshot.tipi {
                tipi.restore(state)
            }
            if let state = snapshot.sid {
                SIDMaster99.shared.restore(state)
            }
            if let states = snapshot.forti {
                FORTi.shared.restore(states)
            }
            if let state = snapshot.mbx {
                MBX.shared.restore(state)
            }
            TMS9901CRU.shared.restore(snapshot.cru)
            if let state = snapshot.geneve {
                bus.geneve?.restore(state)
            }
            if let state = snapshot.ti998 {
                bus.ti998?.restore(state)
            }
            // After the board, whose end of the Hexbus it answers
            if let state = snapshot.hexbusInterface, bus.hexbusInterface.isEnabled { bus.hexbusInterface.restore(state) }
            if let state = snapshot.hx5102, bus.hx5102.isEnabled { bus.hx5102.restore(state) }
            if let state = snapshot.handsets, IRHandsets.shared.isAttached {
                IRHandsets.shared.restore(state)
            }
            cpu.restore(snapshot.cpu)
        }
        KeyboardMatrix.shared.releaseAllKeys()
        AppModel.shared.refreshAllModels(force: true)
        return warnings
    }

    /// The media files that are gone or have changed since the state was saved
    private func mediaWarnings(_ media: [String: EmulatorSnapshot.MediaFile], settings: [String: Any], isExact: Bool) -> [String] {
        var warnings: [String] = []
        for key in Self.mediaKeys {
            guard let saved = media[key] else {
                continue
            }
            let name = (saved.path as NSString).lastPathComponent
            guard let bookmark = settings[key] as? Data, let now = Self.mediaFile(bookmark), now.size != nil else {
                warnings.append("\(name) is missing, so \(key == "loadedModuleBookmark" ? "no cartridge is inserted" : key.hasPrefix("MultiCartridge") ? "its slot is empty" : "its drive is empty").")
                continue
            }
            guard isExact else { continue }
            let isSameDate = (now.modified == nil && saved.modified == nil)
                || (now.modified.flatMap { a in saved.modified.map { abs(a.timeIntervalSince($0)) < 0.001 } } ?? false)
            if (now.size != saved.size || !isSameDate) {
                warnings.append("\(name) has changed since the state was saved.")
            }
        }
        return warnings
    }

    private static func showError(_ message: String, _ detail: String) {
        let alert = NSAlert()
        alert.alertStyle = .warning
        alert.messageText = message
        alert.informativeText = detail
        Automation.show(alert)
    }
}


struct StateError: LocalizedError {
    let message: String
    init(_ message: String) {
        self.message = message
    }
    var errorDescription: String? { message }
}
