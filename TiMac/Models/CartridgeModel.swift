//
//  CartridgeModel.swift
//  TiMac
//
//  Created by Mike Riccio on 2/17/24.
//

import AppKit
import Foundation
import Observation
import UniformTypeIdentifiers


/// The cartridge in the cartridge port: an .rpk file chosen with Open Cartridge…, restored at launch.
@MainActor
@Observable
final class CartridgeModel {
    static let shared = CartridgeModel()
    /// False until `shared` exists: restoring the cartridge in `init` resets the system, which
    /// refreshes the UI, and that refresh mustn't reach back for `shared`.
    private(set) static var isInitialized = false

    private(set) var loadedModuleName: String?
    /// Counts changes made from the Cartridges menu that Settings shows (folders, flash image, GRAM
    /// Kracker), so its tabs can re-read them.
    private(set) var settingsChanges = 0
    private(set) var isFinalGROM99Inserted = false
    /// The FinalGROM 99 is running an image (not its browser). Updated by `refreshFinalGROM99State()`.
    private(set) var isFinalGROM99ImageLoaded = false {
        didSet { ObjectFileModel.shared.romsChanged() }
    }
    private(set) var isStrangeCartInserted = false
    /// The StrangeCart's selected image. Updated by `refreshFinalGROM99State()` (CALL CARTS changes it).
    private(set) var strangeCartSelection = 0 {
        didSet { ObjectFileModel.shared.romsChanged() }
    }
    
    private(set) var loadedModule: Module? = nil
    
    // Security-scoped bookmark for the inserted .rpk file
    private static let loadedModuleBookmarkKey = "loadedModuleBookmark"
    // Set instead of the bookmark while the app's own FinalGROM99.rpk is inserted (the bundle moves with updates)
    private static let loadedModuleIsBundledFinalGROM99Key = "LoadedModuleIsBundledFinalGROM99"
    // Set while the StrangeCart is inserted (its images come from the ROMs folder and Settings)
    private static let loadedModuleIsStrangeCartKey = "LoadedModuleIsStrangeCart"

    /// The FinalGROM 99 cartridge's .rpk, built into the app.
    static var bundledFinalGROM99URL: URL? {
        return Bundle.main.url(forResource: "FinalGROM99", withExtension: "rpk")
    }
    
    // Look up the extension without a conformance requirement. That returns the exact type macOS
    // assigns to .rpk files (a dynamic type conforming only to public.data, unless an app declares one).
    // Requiring .zip conformance builds a different dynamic type, which grays out every .rpk file.
    private static let rpkType = UTType(filenameExtension: "rpk") ?? .data
    private static let binType = UTType(filenameExtension: "bin") ?? .data


    private init() {
        // Keep battery-backed cartridge RAM (Mini Memory, SuperSpace, MBX) across launches
        NotificationCenter.default.addObserver(forName: NSApplication.willTerminateNotification,
                                               object: nil, queue: nil) { _ in
            MainActor.assumeIsolated {
                CartridgeModel.shared.saveCartridgeRAM()
            }
        }

        restoreExpander()
        if UserDefaults.standard.bool(forKey: Self.loadedModuleIsBundledFinalGROM99Key) {
            restoreBundledFinalGROM99()
        } else if UserDefaults.standard.bool(forKey: Self.loadedModuleIsStrangeCartKey) {
            restoreStrangeCart()
        } else if let bookmark = UserDefaults.standard.data(forKey: Self.loadedModuleBookmarkKey) {
            restoreModuleFile(bookmark: bookmark)
        }
        Self.isInitialized = true
    }

    /// Inserts the cartridge the settings name (or none), after a saved state replaced them. A
    /// FinalGROM 99 starts in its browser: the state puts back the image it was running.
    func reloadFromDefaults() {
        restoreExpander()
        if UserDefaults.standard.bool(forKey: Self.loadedModuleIsBundledFinalGROM99Key) {
            restoreBundledFinalGROM99(restoresLastSelection: false)
        } else if UserDefaults.standard.bool(forKey: Self.loadedModuleIsStrangeCartKey) {
            restoreStrangeCart()
        } else if let bookmark = UserDefaults.standard.data(forKey: Self.loadedModuleBookmarkKey) {
            restoreModuleFile(bookmark: bookmark, restoresLastSelection: false)
        } else {
            loadModule(module: nil)
        }
    }
    
    /// Shows the file picker, confirms, and inserts the chosen .rpk or .bin (resetting the console).
    func openCartridge() {
        guard !NSApp.isShowingModal else { return }
        let panel = NSOpenPanel()
        panel.title = "Open Cartridge"
        panel.prompt = "Open"
        panel.allowedContentTypes = [Self.rpkType, Self.binType]
        panel.allowsMultipleSelection = false
        panel.canChooseDirectories = false
        let preview = DiskCatalogPanelPreview(placeholder: "Select a cartridge to see its contents.") { url in
            if (BinModule.isBin(url)) {
                return RPKCatalog.finalGROMListing(url: url) ?? "\(url.lastPathComponent) has no TI-99/4A cartridge header."
            }
            do {
                let catalog = try RPKCatalog.read(url: url)
                return "\(catalog.title(fileName: url.lastPathComponent))\n\n\(catalog.listing(fileName: url.lastPathComponent))"
            } catch {
                return "Not a readable RPK cartridge: \(error.localizedDescription)"
            }
        }
        preview.attach(to: panel)
        guard let url = withExtendedLifetime(preview, { Automation.run(panel).first }) else {
            return
        }
        openCartridgeFile(url, confirm: true)
    }

    /// When the app was launched, to tell a cartridge opened at launch from one opened later
    static let launchUptime = ProcessInfo.processInfo.systemUptime

    /// Opens an .rpk or .bin handed to the app by the system (Finder, `open -a TiMac cart.rpk`), which
    /// also grants the sandbox access to it. One opened at launch replaces the restored cartridge
    /// without asking; later ones confirm, as Open Cartridge… does. While an alert or panel is up
    /// (the BIOS folder chooser at first launch, say), it waits for it to close.
    func openCartridgeURL(_ url: URL) {
        guard url.isFileURL, url.pathExtension.lowercased() == "rpk" || BinModule.isBin(url) else {
            return
        }
        let isLaunching = (ProcessInfo.processInfo.systemUptime - Self.launchUptime) < 5
        NSApp.performWhenNoModal { [self] in
            openCartridgeFile(url, confirm: !isLaunching)
        }
    }

    /// Reads, optionally confirms, and inserts an .rpk or .bin (resetting the console), showing an alert if it can't be read
    func openCartridgeFile(_ url: URL, confirm: Bool) {
        guard !Console.current.isGeneve else {
            Self.showError("Unable to insert the cartridge", ConsoleModel.notOnGeneveMessage)
            return
        }
        let module: Module
        var confirm = confirm
        do {
            // Read first, so the confirmation shows the cartridge's name and bad files fail here
            if (BinModule.isBin(url)) {
                requestFolder(of: url)
            }
            do {
                module = try readModuleFile(url: url, requiresHeader: true)
            } catch let error as BinError where error.canInsertAnyway && !Automation.isEnabled {
                guard confirmHeaderless(error) else { return }
                module = try readModuleFile(url: url)
                confirm = false
            }
        } catch {
            let alert = NSAlert()
            alert.alertStyle = .warning
            alert.messageText = "Unable to load module"
            alert.informativeText = "\(url.lastPathComponent): \(error.localizedDescription)"
            Automation.show(alert)
            return
        }
        
        if (!confirm || confirmLoad(module)) {
            // The console ran on behind the alert: if this cartridge was already in, read its RAM again
            insertModuleFile((confirm ? try? readModuleFile(url: url) : nil) ?? module, url: url)
            RecentFiles.shared.note(url, kind: .cartridge)
        }
    }

    /// Inserts the FinalGROM 99 built into the app, after confirming (it resets the console).
    func insertFinalGROM99() {
        guard !NSApp.isShowingModal else { return }
        guard let url = Self.bundledFinalGROM99URL else {
            print("CartridgeModel: FinalGROM99.rpk is missing from the app bundle")
            return
        }
        let module: Module
        do {
            module = try readModuleFile(url: url)
        } catch {
            let alert = NSAlert()
            alert.alertStyle = .warning
            alert.messageText = "Unable to load the FinalGROM 99"
            alert.informativeText = error.localizedDescription
            Automation.show(alert)
            return
        }
        if (confirmLoad(module)) {
            insertBundledFinalGROM99(module)
        }
    }

    /// Asks once for the folder of a .bin that may have other files (C, D and G) beside it, which the
    /// sandbox doesn't let the app read. If refused, the file is tried alone.
    private func requestFolder(of url: URL) {
        DiskPreviewFolders.startAccessing()
        let folder = url.deletingLastPathComponent()
        guard BinModule.mayHaveOtherFiles(url), !Automation.isEnabled,
              !FileManager.default.isReadableFile(atPath: folder.path) else {
            return
        }
        _ = DiskPreviewFolders.requestAccess(to: folder, title: "Allow Cartridge Files",
            message: "\(url.lastPathComponent) may be one of several files (C, D and G) that make up a cartridge. "
                + "Allow TiMac to read this folder to load them together.")
    }

    /// Offers to insert a .bin that doesn't look like a cartridge
    private func confirmHeaderless(_ error: BinError) -> Bool {
        let alert = NSAlert()
        alert.alertStyle = .warning
        alert.messageText = "This doesn't look like a cartridge"
        alert.informativeText = "\(error.localizedDescription)\n\nInserting it will reset the console."
        alert.addButton(withTitle: "Cancel")
        alert.addButton(withTitle: "Insert Anyway")
        return alert.runModal() == .alertSecondButtonReturn
    }

    private func confirmLoad(_ module: Module) -> Bool {
        guard !Automation.isEnabled else { return true }  // automation launch: no confirmation
        let alert = NSAlert()
        alert.messageText = "Insert module \(module.displayName)?"
        alert.informativeText = "This will reset the console"
        alert.addButton(withTitle: "OK")
        alert.addButton(withTitle: "Cancel")
        return alert.runModal() == .alertFirstButtonReturn
    }

    static let resetFinalGROM99Message = "Reset the FinalGROM99?"
    static let resetFinalGROM99Detail = "This will reset the console and return to the FinalGROM99 menu"

    /// Asks before a reset that loses the running program (a stray ⌘R would otherwise throw it away).
    /// Returns true to go ahead.
    func confirmReset(_ message: String, detail: String, button: String = "Reset") -> Bool {
        guard !Automation.isEnabled else { return true }  // automation launch: no confirmation
        guard !NSApp.isShowingModal else { return false }
        let alert = NSAlert()
        alert.messageText = message
        alert.informativeText = detail
        alert.addButton(withTitle: button)
        alert.addButton(withTitle: "Cancel")
        return alert.runModal() == .alertFirstButtonReturn
    }

    /// Pulls the cartridge out (resetting the console), so the next launch starts without one too.
    func removeCartridge() {
        loadModule(module: nil)
        UserDefaults.standard.removeObject(forKey: Self.loadedModuleBookmarkKey)
        UserDefaults.standard.removeObject(forKey: Self.loadedModuleIsBundledFinalGROM99Key)
        UserDefaults.standard.removeObject(forKey: Self.loadedModuleIsStrangeCartKey)
    }

    private func insertBundledFinalGROM99(_ module: Module) {
        loadModule(module: module)
        UserDefaults.standard.removeObject(forKey: Self.loadedModuleBookmarkKey)
        UserDefaults.standard.set(true, forKey: Self.loadedModuleIsBundledFinalGROM99Key)
        UserDefaults.standard.removeObject(forKey: Self.loadedModuleIsStrangeCartKey)
    }

    // MARK: StrangeCart

    /// The StrangeCart with the firmware's images (ROMs folder) and the flash image's (Settings).
    func makeStrangeCartModule() throws -> Module {
        let flashURL = SettingsModel.getStrangeCartFlashURL()
        var images = BIOSStore.shared.strangeCartFirmware.map { StrangeCartImage.parse($0.data, isBuiltIn: true) } ?? []
        if let url = flashURL {
            let accessing = url.startAccessingSecurityScopedResource()
            defer {
                if (accessing) {
                    url.stopAccessingSecurityScopedResource()
                }
            }
            images += StrangeCartImage.parse(try Data(contentsOf: url), isBuiltIn: false)
        }
        guard !images.isEmpty else {
            throw RPKError.invalidLayout("No StrangeCart images: put the StrangeCart firmware (firmware-*.bin) in the ROMs folder, or choose a flash image in Settings > StrangeCart.")
        }
        let board = StrangeCartBoard(images: images, scd1Folder: SettingsModel.getStrangeCartSCD1FolderURL())
        let source = flashURL ?? BIOSStore.shared.folderURL ?? SettingsModel.getStrangeCartSCD1FolderURL()
        return Module(baseFilename: "StrangeCart", sourceURL: source, gromImage: nil, romImage: nil,
                      board: board, displayName: "StrangeCart")
    }

    /// Inserts the StrangeCart, after confirming (it resets the console). With `confirm` false
    /// (the MCP server), it neither asks nor shows an alert, and returns the error instead.
    @discardableResult
    func insertStrangeCart(confirm: Bool = true) -> String? {
        guard !Console.current.isGeneve else { return ConsoleModel.notOnGeneveMessage }
        guard !confirm || !NSApp.isShowingModal else { return nil }
        do {
            let module = try makeStrangeCartModule()
            if (!confirm || confirmLoad(module)) {
                insertStrangeCartModule(module)
            }
            return nil
        } catch {
            if (confirm) {
                let alert = NSAlert()
                alert.alertStyle = .warning
                alert.messageText = "Unable to insert the StrangeCart"
                alert.informativeText = error.localizedDescription
                Automation.show(alert)
            }
            return error.localizedDescription
        }
    }

    private func insertStrangeCartModule(_ module: Module) {
        loadModule(module: module)
        UserDefaults.standard.removeObject(forKey: Self.loadedModuleBookmarkKey)
        UserDefaults.standard.removeObject(forKey: Self.loadedModuleIsBundledFinalGROM99Key)
        UserDefaults.standard.set(true, forKey: Self.loadedModuleIsStrangeCartKey)
    }

    private func restoreStrangeCart() {
        do {
            insertStrangeCartModule(try makeStrangeCartModule())
        } catch {
            print("CartridgeModel: Unable to restore the StrangeCart: \(error.localizedDescription)")
            loadModule(module: nil)
        }
    }

    /// Rebuilds the inserted StrangeCart after its flash image changed (resetting the console).
    func reloadStrangeCart() {
        guard isStrangeCartInserted else { return }
        restoreStrangeCart()
    }

    var strangeCartBoard: StrangeCartBoard? {
        loadedModule?.board as? StrangeCartBoard
    }

    /// Selects image `index`, as the cart's buttons or CALL CARTS(n) do, with a console reset.
    func selectStrangeCartImage(_ index: Int) {
        guard let board = strangeCartBoard else { return }
        TMS9900CPU.shared.resetSystem {
            board.select(index)
        }
        strangeCartSelection = board.selected
    }

    private func restoreBundledFinalGROM99(restoresLastSelection: Bool = true) {
        do {
            guard let url = Self.bundledFinalGROM99URL else {
                throw RPKError.invalidLayout("FinalGROM99.rpk is missing from the app bundle")
            }
            let module = try readModuleFile(url: url)
            (module.board as? FinalGROM99Board)?.restoresLastSelection = restoresLastSelection
            insertBundledFinalGROM99(module)
        } catch {
            print("CartridgeModel: Unable to restore the FinalGROM 99: \(error.localizedDescription)")
            loadModule(module: nil)
        }
    }
    
    /// Reads an .rpk or .bin cartridge without inserting it, so its name and any errors can be shown first.
    /// `requiresHeader` refuses a .bin with no TI header; one inserted anyway is restored without it.
    func readModuleFile(url: URL, requiresHeader: Bool = false) throws -> Module {
        // The inserted cartridge may be this one, whose saved RAM is read here
        loadedModule?.saveRAM()
        let accessing = url.startAccessingSecurityScopedResource()
        defer {
            if (accessing) {
                url.stopAccessingSecurityScopedResource()
            }
        }
        if (BinModule.isBin(url)) {
            DiskPreviewFolders.startAccessing()  // for the other files of its set
            return try BinModule.load(url: url, requiresHeader: requiresHeader)
        }
        let module = try RPKModule.load(url: url)
        module.catalog = try? RPKCatalog.read(url: url)
        return module
    }
    
    /// Inserts a cartridge read by `readModuleFile` (resetting the console) and remembers it for the next launch.
    func insertModuleFile(_ module: Module, url: URL) {
        let accessing = url.startAccessingSecurityScopedResource()
        defer {
            if (accessing) {
                url.stopAccessingSecurityScopedResource()
            }
        }
        
        let bookmark = try? url.bookmarkData(options: [.withSecurityScope, .securityScopeAllowOnlyReadAccess],
                                             includingResourceValuesForKeys: nil, relativeTo: nil)
        if (bookmark == nil) {
            print("CartridgeModel: Unable to create bookmark for \(url.path); it won't be restored at launch")
        }
        loadModule(module: module)
        UserDefaults.standard.set(bookmark, forKey: Self.loadedModuleBookmarkKey)
        UserDefaults.standard.removeObject(forKey: Self.loadedModuleIsBundledFinalGROM99Key)
        UserDefaults.standard.removeObject(forKey: Self.loadedModuleIsStrangeCartKey)
    }
    
    private func restoreModuleFile(bookmark: Data, restoresLastSelection: Bool = true) {
        do {
            var isStale = false
            let url = try URL(resolvingBookmarkData: bookmark, options: [.withSecurityScope],
                              relativeTo: nil, bookmarkDataIsStale: &isStale)
            var module = try readModuleFile(url: url)
            let isFinalGROM99 = module.board is FinalGROM99Board
            // A FinalGROM 99 .rpk from elsewhere (it used to live in the repository) becomes the built-in one
            if isFinalGROM99, let bundledURL = Self.bundledFinalGROM99URL,
               let bundled = try? readModuleFile(url: bundledURL) {
                module = bundled
            }
            // A FinalGROM 99 picks up the image it was running when the app quit
            (module.board as? FinalGROM99Board)?.restoresLastSelection = restoresLastSelection
            if (isFinalGROM99 && module.getURL() == Self.bundledFinalGROM99URL) {
                insertBundledFinalGROM99(module)
            } else {
                // Saves a fresh bookmark, which also replaces a stale one
                insertModuleFile(module, url: url)
            }
        } catch {
            print("CartridgeModel: Unable to restore module file: \(error.localizedDescription)")
            loadModule(module: nil)
        }
    }
    
    // MARK: Multi-cartridge expander (slots 2 to 4; slot 1 is the cartridge port's)

    /// Of every slot
    func saveCartridgeRAM() {
        MultiCartridge.shared.modules.forEach { $0?.saveRAM() }
        loadedModule?.saveRAM()
    }

    /// Plugs in or removes the expander, after confirming (it resets the console). Its cartridges stay in it.
    @discardableResult
    func setExpanderEnabled(_ enable: Bool) -> Bool {
        guard enable != UserDefaults.standard.bool(forKey: MultiCartridge.enabledKey),
              SettingsModel.confirmResettingChange(enable ? "Plug the multi-cartridge expander into the cartridge port? The cartridge goes in slot 1."
                                                          : "Remove the multi-cartridge expander?") else { return false }
        UserDefaults.standard.set(enable, forKey: MultiCartridge.enabledKey)
        TMS9900CPU.shared.resetSystem { MultiCartridge.shared.reloadSettings() }
        settingsChanges += 1
        return true
    }

    /// The expander's switch, 0 for Auto; it applies at once
    func setExpanderSwitch(_ position: Int) {
        UserDefaults.standard.set(position, forKey: MultiCartridge.switchKey)
        TMS9900CPU.shared.synchronized {
            MultiCartridge.shared.reloadSettings()
            MemoryBus.shared.resetExpander()
        }
        settingsChanges += 1
    }

    /// Puts a cartridge in slot 2 to 4, or with nil empties it. Resets the console.
    func setExpanderCartridge(_ url: URL?, slot: Int) throws {
        let expander = MultiCartridge.shared
        expander.modules[slot - 1]?.saveRAM()
        guard let url = url else {
            UserDefaults.standard.removeObject(forKey: MultiCartridge.bookmarkKey(slot))
            MemoryBus.shared.loadModule(module: nil, slot: slot - 1)
            settingsChanges += 1
            return
        }
        let module = try readModuleFile(url: url, requiresHeader: true)
        // Their images come from the settings' folder, and only one can use it
        guard !(module.board is FinalGROM99Board) else {
            throw StateError("A FinalGROM99 works only in slot 1.")
        }
        let accessing = url.startAccessingSecurityScopedResource()
        defer {
            if (accessing) { url.stopAccessingSecurityScopedResource() }
        }
        let bookmark = try? url.bookmarkData(options: [.withSecurityScope, .securityScopeAllowOnlyReadAccess],
                                             includingResourceValuesForKeys: nil, relativeTo: nil)
        UserDefaults.standard.set(bookmark, forKey: MultiCartridge.bookmarkKey(slot))
        MemoryBus.shared.loadModule(module: module, slot: slot - 1)
        settingsChanges += 1
    }

    func chooseExpanderCartridge(slot: Int) {
        guard !NSApp.isShowingModal else { return }
        let panel = NSOpenPanel()
        panel.title = "Cartridge for Slot \(slot)"
        panel.prompt = "Insert"
        panel.allowedContentTypes = [Self.rpkType, Self.binType]
        guard let url = Automation.run(panel).first else { return }
        do {
            try setExpanderCartridge(url, slot: slot)
        } catch {
            Self.showError("Unable to load module", "\(url.lastPathComponent): \(error.localizedDescription)")
        }
    }

    /// The expander as the settings have it, at launch and after they're replaced
    private func restoreExpander() {
        let expander = MultiCartridge.shared
        for slot in 2...MultiCartridge.slotCount {
            var module: Module? = nil
            if let bookmark = UserDefaults.standard.data(forKey: MultiCartridge.bookmarkKey(slot)) {
                var isStale = false
                do {
                    let url = try URL(resolvingBookmarkData: bookmark, options: [.withSecurityScope], relativeTo: nil, bookmarkDataIsStale: &isStale)
                    module = try readModuleFile(url: url)
                } catch {
                    print("CartridgeModel: Unable to restore slot \(slot): \(error.localizedDescription)")
                }
            }
            if (module != nil || expander.modules[slot - 1] != nil) {
                expander.modules[slot - 1]?.saveRAM()
                MemoryBus.shared.loadModule(module: module, slot: slot - 1)
            }
        }
        settingsChanges += 1
    }

    private func loadModule(module: Module?) {
        loadedModuleName = module?.displayName
        isFinalGROM99Inserted = module?.board is FinalGROM99Board
        isFinalGROM99ImageLoaded = false
        isStrangeCartInserted = module?.board is StrangeCartBoard
        strangeCartSelection = (module?.board as? StrangeCartBoard)?.selected ?? 0
        
        loadedModule?.saveRAM()
        loadedModule = module
        MemoryBus.shared.loadModule(module: module)
    }
    
    
    /// The console's RESET: the cartridge keeps its contents (a FinalGROM 99 stays in its image).
    func resetConsole() {
        TMS9900CPU.shared.resetSystem()
    }
    
    /// The FinalGROM 99's own reset button, back to its menu, together with a console reset.
    /// Resetting only the cartridge would pull its ROM out from under the running program.
    func resetFinalGROM99(folderURL: URL? = nil) {
        guard let board = loadedModule?.board as? FinalGROM99Board else {
            return
        }
        TMS9900CPU.shared.resetSystem {
            if let folderURL = folderURL {
                board.folderURL = folderURL
            }
            board.resetCartridge()
        }
    }

    /// Follows whether the FinalGROM 99 is running an image. Called on every UI refresh; the state
    /// is read without the CPU lock, like the other values the UI polls.
    func refreshFinalGROM99State() {
        let isLoaded = (loadedModule?.board as? FinalGROM99Board)?.isImageLoaded ?? false
        if (isLoaded != isFinalGROM99ImageLoaded) {
            isFinalGROM99ImageLoaded = isLoaded
        }
        if let board = strangeCartBoard, board.selected != strangeCartSelection {
            strangeCartSelection = board.selected
        }
    }
}

extension NSApplication {
    /// Whether a modal alert or panel is up. Commands that open one return early while one is:
    /// `runModal()` runs inside the action that opened it, and a second click on the same
    /// button or menu item (or an accessibility press, which doesn't return until the first
    /// alert closes) would otherwise stack a second alert on the first.
    var isShowingModal: Bool {
        modalWindow != nil
    }

    /// Runs the action now, or once no modal alert or panel is up (checked every half second).
    /// Files opened from Finder use it, so each one's alert waits for the one before it. One that
    /// starts the app also waits for the launch to finish, which its alert would hold up.
    func performWhenNoModal(_ action: @escaping () -> Void) {
        let isLaunched = AppDelegate.hasLaunched
        if (isShowingModal || !isLaunched) {
            DispatchQueue.main.asyncAfter(deadline: .now() + (isLaunched ? 0.5 : 0.1)) { [self] in
                performWhenNoModal(action)
            }
        } else {
            action()
        }
    }
}


// MARK: - Cartridges menu: FinalGROM 99 folder, StrangeCart flash and SCD1, GRAM Kracker files
// (Settings uses the same actions)

extension CartridgeModel {
    static func showError(_ message: String, _ detail: String) {
        let alert = NSAlert()
        alert.alertStyle = .warning
        alert.messageText = message
        alert.informativeText = detail
        Automation.show(alert)
    }

    /// Asks for a folder. Panel cancelled: nil.
    private static func chooseFolder(_ title: String) -> URL? {
        guard !NSApp.isShowingModal else { return nil }
        let panel = NSOpenPanel()
        panel.title = title
        panel.prompt = "Choose"
        panel.canChooseDirectories = true
        panel.canChooseFiles = false
        panel.allowsMultipleSelection = false
        return Automation.run(panel).first
    }

    /// Makes `url` the FinalGROM 99's modules folder, after confirming when it's inserted (then it resets the
    /// console). Returns whether it did.
    @discardableResult
    func useFinalGROM99Folder(_ url: URL) -> Bool {
        if (isFinalGROM99Inserted) {
            guard confirmReset("Use “\(url.lastPathComponent)” as the modules folder?", detail: Self.resetFinalGROM99Detail) else { return false }
        }
        do {
            try SettingsModel.setFinalGROM99Folder(url)
            settingsChanges += 1
            return true
        } catch {
            Self.showError("Unable to use folder", "\(url.lastPathComponent): \(error.localizedDescription)")
            return false
        }
    }

    func chooseFinalGROM99Folder() {
        if let url = Self.chooseFolder("Choose FinalGROM99 Folder") {
            useFinalGROM99Folder(url)
        }
    }

    /// Asks for a flash image (an SC21 file), then inserts the StrangeCart with it.
    func insertStrangeCartChoosingFlash() {
        guard !NSApp.isShowingModal else { return }
        let panel = NSOpenPanel()
        panel.title = "Insert StrangeCart"
        panel.message = "Choose the StrangeCart's flash image (an SC21 file made with flash_creator)."
        panel.prompt = "Insert"
        panel.allowsMultipleSelection = false
        panel.canChooseDirectories = false
        if let url = Automation.run(panel).first {
            insertStrangeCart(flash: url)
        }
    }

    /// Inserts the StrangeCart with the firmware's images only, clearing any flash image; with it already in,
    /// asks, then reloads it without the flash image.
    func insertStrangeCartWithoutFlash() {
        if (isStrangeCartInserted) {
            guard confirmReset("Remove the flash image?", detail: "The StrangeCart keeps the firmware's images. This will reset the console", button: "Remove") else { return }
        }
        do {
            try SettingsModel.setStrangeCartFlash(nil)
        } catch {
            Self.showError("Unable to clear the flash image", error.localizedDescription)
            return
        }
        settingsChanges += 1
        if (isStrangeCartInserted) {
            reloadStrangeCart()
        } else {
            insertStrangeCart()
        }
    }

    /// Uses `url` as the flash image and inserts the StrangeCart, or reloads it (asking first) when it's in.
    func insertStrangeCart(flash url: URL) {
        if (isStrangeCartInserted) {
            guard confirmReset("Use the flash image \(url.lastPathComponent)?", detail: "This will reset the console", button: "Use") else { return }
        }
        do {
            try SettingsModel.setStrangeCartFlash(url)
        } catch {
            Self.showError("Unable to use the flash image", "\(url.lastPathComponent): \(error.localizedDescription)")
            return
        }
        RecentFiles.shared.note(url, kind: .strangeCartFlash)
        settingsChanges += 1
        if (isStrangeCartInserted) {
            reloadStrangeCart()
        } else {
            insertStrangeCart()
        }
    }

    func chooseStrangeCartSCD1Folder() {
        guard let url = Self.chooseFolder("Choose StrangeCart SCD1 Folder") else { return }
        do {
            try SettingsModel.setStrangeCartSCD1Folder(url)
            settingsChanges += 1
        } catch {
            Self.showError("Unable to use folder", "\(url.lastPathComponent): \(error.localizedDescription)")
        }
    }

    func clearGRAM() {
        guard SettingsModel.confirmResettingChange("Erase the GRAM Kracker's GRAM and RAM banks? They go back to the self-test menu.") else { return }
        TMS9900CPU.shared.resetSystem { GRAMKracker.shared.clear() }
        settingsChanges += 1
    }

    /// Plugs in or removes the GRAM Kracker, after confirming (it resets the console). Returns whether it did.
    @discardableResult
    func setGRAMKrackerEnabled(_ enable: Bool) -> Bool {
        guard enable != UserDefaults.standard.bool(forKey: GRAMKracker.enabledKey),
              SettingsModel.confirmResettingChange(enable ? "Plug the GRAM Kracker into the cartridge port? The cartridge goes in its slot."
                                                          : "Remove the GRAM Kracker?") else { return false }
        UserDefaults.standard.set(enable, forKey: GRAMKracker.enabledKey)
        TMS9900CPU.shared.resetSystem { GRAMKracker.shared.setEnabled(enable) }
        settingsChanges += 1
        return true
    }

    /// Sets a front switch; it applies at once, as the real switches do.
    func setGRAMKrackerSwitch(_ sw: GRAMKracker.Switch, to value: Int) {
        UserDefaults.standard.set(value, forKey: sw.key)
        TMS9900CPU.shared.synchronized { GRAMKracker.shared.reloadSwitches() }
        settingsChanges += 1
    }

    /// Selects StrangeCart image `index` after confirming (it resets the console).
    func confirmSelectStrangeCartImage(_ index: Int) {
        guard let board = strangeCartBoard, board.images.indices.contains(index),
              confirmReset("Select \(board.images[index].name)?", detail: "This will reset the console", button: "Select") else { return }
        selectStrangeCartImage(index)
    }

    func saveGRAM() {
        guard !NSApp.isShowingModal else { return }
        let panel = NSSavePanel()
        panel.title = "Save GRAM"
        panel.prompt = "Save"
        panel.nameFieldStringValue = "gkracker.nvram"
        guard let url = Automation.run(panel).first else { return }
        let data = TMS9900CPU.shared.synchronized { GRAMKracker.shared.ramData }
        do {
            try data.write(to: url, options: .atomic)
            RecentFiles.shared.note(url, kind: .gram)
            Automation.report("Saved GRAM \(url.lastPathComponent)")
        } catch {
            Self.showError("Unable to save the GRAM", "\(url.lastPathComponent): \(error.localizedDescription)")
        }
    }

    func restoreGRAMWithPanel() {
        guard !NSApp.isShowingModal else { return }
        let panel = NSOpenPanel()
        panel.title = "Restore GRAM"
        panel.prompt = "Restore"
        panel.allowsMultipleSelection = false
        panel.canChooseDirectories = false
        if let url = Automation.run(panel).first {
            restoreGRAM(from: url)
        }
    }

    /// Resets the console, as Clear GRAM does: what's running may be in the GRAM.
    func restoreGRAM(from url: URL) {
        let accessing = url.startAccessingSecurityScopedResource()
        defer {
            if (accessing) {
                url.stopAccessingSecurityScopedResource()
            }
        }
        let data: Data
        do {
            data = try GRAMKracker.readFile(url)
        } catch {
            Self.showError("Unable to restore the GRAM", error is GRAMKracker.FileError ? error.localizedDescription
                                                                                     : "\(url.lastPathComponent): \(error.localizedDescription)")
            return
        }
        guard SettingsModel.confirmResettingChange("Replace the GRAM Kracker's GRAM and RAM banks with \(url.lastPathComponent)?") else { return }
        TMS9900CPU.shared.resetSystem { GRAMKracker.shared.load(data) }
        RecentFiles.shared.note(url, kind: .gram)
        settingsChanges += 1
        Automation.report("Restored GRAM \(url.lastPathComponent)")
    }
}
