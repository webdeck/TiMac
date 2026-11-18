//
//  CartridgeModel.swift
//  TI994A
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

    private(set) var loadedModuleName: String?
    private(set) var isFinalGROM99Inserted = false
    
    private var loadedModule: Module? = nil
    
    // Security-scoped bookmark for the inserted .rpk file
    private static let loadedModuleBookmarkKey = "loadedModuleBookmark"
    
    // Look up the extension without a conformance requirement. That returns the exact type macOS
    // assigns to .rpk files (a dynamic type conforming only to public.data, unless an app declares one).
    // Requiring .zip conformance builds a different dynamic type, which grays out every .rpk file.
    private static let rpkType = UTType(filenameExtension: "rpk") ?? .data


    private init() {
        // Keep battery-backed cartridge RAM (Mini Memory, SuperSpace, MBX) across launches
        NotificationCenter.default.addObserver(forName: NSApplication.willTerminateNotification,
                                               object: nil, queue: nil) { _ in
            MainActor.assumeIsolated {
                CartridgeModel.shared.loadedModule?.saveRAM()
            }
        }

        if let bookmark = UserDefaults.standard.data(forKey: Self.loadedModuleBookmarkKey) {
            restoreModuleFile(bookmark: bookmark)
        }
    }
    
    /// Shows the file picker, confirms, and inserts the chosen .rpk (resetting the console).
    func openCartridge() {
        let panel = NSOpenPanel()
        panel.title = "Open Cartridge"
        panel.prompt = "Open"
        panel.allowedContentTypes = [Self.rpkType]
        panel.allowsMultipleSelection = false
        panel.canChooseDirectories = false
        let preview = DiskCatalogPanelPreview(placeholder: "Select a cartridge to see its contents.") { url in
            do {
                let catalog = try RPKCatalog.read(url: url)
                return "\(catalog.title(fileName: url.lastPathComponent))\n\n\(catalog.listing(fileName: url.lastPathComponent))"
            } catch {
                return "Not a readable RPK cartridge: \(error.localizedDescription)"
            }
        }
        preview.attach(to: panel)
        guard (panel.runModal() == .OK), let url = panel.url else {
            return
        }
        
        let module: Module
        do {
            // Read first, so the confirmation shows the cartridge's name and bad files fail here
            module = try readModuleFile(url: url)
        } catch {
            let alert = NSAlert()
            alert.alertStyle = .warning
            alert.messageText = "Unable to load module"
            alert.informativeText = "\(url.lastPathComponent): \(error.localizedDescription)"
            alert.runModal()
            return
        }
        
        let alert = NSAlert()
        alert.messageText = "Load module \(module.displayName)?"
        alert.informativeText = "This will reset the console"
        alert.addButton(withTitle: "OK")
        alert.addButton(withTitle: "Cancel")
        if (alert.runModal() == .alertFirstButtonReturn) {
            insertModuleFile(module, url: url)
        }
    }
    
    /// Reads an .rpk cartridge without inserting it, so its name and any errors can be shown first.
    func readModuleFile(url: URL) throws -> Module {
        let accessing = url.startAccessingSecurityScopedResource()
        defer {
            if (accessing) {
                url.stopAccessingSecurityScopedResource()
            }
        }
        return try RPKModule.load(url: url)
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
    }
    
    private func restoreModuleFile(bookmark: Data) {
        do {
            var isStale = false
            let url = try URL(resolvingBookmarkData: bookmark, options: [.withSecurityScope],
                              relativeTo: nil, bookmarkDataIsStale: &isStale)
            let module = try readModuleFile(url: url)
            // A FinalGROM 99 picks up the image it was running when the app quit
            (module.board as? FinalGROM99Board)?.restoresLastSelection = true
            // Saves a fresh bookmark, which also replaces a stale one
            insertModuleFile(module, url: url)
        } catch {
            print("CartridgeModel: Unable to restore module file: \(error.localizedDescription)")
            loadModule(module: nil)
        }
    }
    
    private func loadModule(module: Module?) {
        loadedModuleName = module?.displayName
        isFinalGROM99Inserted = module?.board is FinalGROM99Board
        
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
}
