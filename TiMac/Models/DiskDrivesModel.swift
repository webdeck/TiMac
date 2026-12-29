//
//  DiskDrivesModel.swift
//  TiMac
//
//  The disk images in the HFDC's drives: chosen from the Disks menu, remembered with
//  security-scoped bookmarks, restored at launch, and written back when they change.
//

import AppKit
import Foundation
import Observation
import UniformTypeIdentifiers


/// A floppy image file. Saves run on a serial background queue, in order, from a snapshot of
/// the drive's image.
final class FloppyImageFile: @unchecked Sendable {
    let url: URL
    private var lastBytes: [UInt8]

    init(url: URL, bytes: [UInt8]) {
        self.url = url
        lastBytes = bytes
    }

    /// Writes the image back in its own format. HFE keeps its header and track layout, so it
    /// starts from the file's bytes; the TI formats are rewritten from scratch, as MAME does.
    func save(_ image: FloppyImage, format: FloppyImageFormat) {
        var io = (format is HFEFormat) ? ImageBytes(lastBytes) : ImageBytes()
        guard format.save(&io, variants: [], image: image) else {
            print("DiskDrivesModel: Unable to save \(url.lastPathComponent) as \(format.name)")
            return
        }
        do {
            let handle = try FileHandle(forWritingTo: url)
            defer { try? handle.close() }
            try handle.truncate(atOffset: 0)
            try handle.write(contentsOf: Data(io.bytes))
            lastBytes = io.bytes
        } catch {
            print("DiskDrivesModel: Unable to write \(url.lastPathComponent): \(error.localizedDescription)")
        }
    }
}


/// The recent lists for floppies, hard disks, tapes, cartridges, saved states, StrangeCart flash images, GRAM files and E/A programs: the last files inserted
/// by the user (not restored at launch), newest first, kept as security-scoped bookmarks so the
/// sandbox lets them open again.
@MainActor
@Observable
final class RecentFiles {
    static let shared = RecentFiles()
    static let limit = 20

    enum Kind: String, CaseIterable {
        case floppy = "RecentFloppies"
        case hardDisk = "RecentHardDisks"
        case ide = "RecentIDEDrives"
        case scsi = "RecentSCSIDevices"
        case cf = "RecentCFCards"
        case tape = "RecentTapes"
        case cartridge = "RecentCartridges"
        case state = "RecentStates"
        case strangeCartFlash = "RecentStrangeCartFlashImages"
        case gram = "RecentGRAMFiles"
        case program = "RecentPrograms"
    }

    struct Entry {
        let path: String
        let bookmark: Data
        var name: String { return (path as NSString).lastPathComponent }
    }

    private var lists: [Kind: [Entry]] = [:]

    private init() {
        for kind in Kind.allCases {
            let stored = UserDefaults.standard.array(forKey: kind.rawValue) as? [[String: Any]] ?? []
            lists[kind] = stored.compactMap { item in
                guard let path = item["path"] as? String, let bookmark = item["bookmark"] as? Data else { return nil }
                return Entry(path: path, bookmark: bookmark)
            }
        }
    }

    func entries(_ kind: Kind) -> [Entry] { return lists[kind] ?? [] }

    /// Puts `url` first in the list, read-only for all but disks and tapes.
    func note(_ url: URL, kind: Kind) {
        var options: URL.BookmarkCreationOptions = [.withSecurityScope]
        if ([.cartridge, .state, .strangeCartFlash, .gram, .program].contains(kind)) {
            options.insert(.securityScopeAllowOnlyReadAccess)
        }
        guard let bookmark = try? url.bookmarkData(options: options, includingResourceValuesForKeys: nil, relativeTo: nil) else {
            print("RecentFiles: Unable to create bookmark for \(url.path)")
            return
        }
        var list = entries(kind).filter { $0.path != url.path }
        list.insert(Entry(path: url.path, bookmark: bookmark), at: 0)
        save(Array(list.prefix(Self.limit)), kind: kind)
    }

    /// The entry's file, or nil (and the entry is dropped) when it can't be found.
    func resolve(_ entry: Entry, kind: Kind) -> URL? {
        var isStale = false
        if let url = try? URL(resolvingBookmarkData: entry.bookmark, options: [.withSecurityScope],
                              relativeTo: nil, bookmarkDataIsStale: &isStale),
           FileManager.default.fileExists(atPath: url.path) {
            return url
        }
        save(entries(kind).filter { $0.path != entry.path }, kind: kind)
        let alert = NSAlert()
        alert.alertStyle = .warning
        alert.messageText = "Unable to open \(entry.name)"
        alert.informativeText = "\(entry.path) can't be found. It was removed from the recent list."
        Automation.show(alert)
        return nil
    }

    func clear(_ kind: Kind) {
        save([], kind: kind)
    }

    private func save(_ list: [Entry], kind: Kind) {
        lists[kind] = list
        UserDefaults.standard.set(list.map { ["path": $0.path, "bookmark": $0.bookmark] }, forKey: kind.rawValue)
    }
}


@MainActor
@Observable
final class DiskDrivesModel {
    static let shared = DiskDrivesModel()

    /// File names of the inserted images, for the menu
    private(set) var floppyNames: [String?] = Array(repeating: nil, count: MyarcHFDC.floppyCount)
    private(set) var hardDiskNames: [String?] = Array(repeating: nil, count: MyarcHFDC.hardDiskCount)

    @ObservationIgnored private(set) var floppyURLs: [URL?] = Array(repeating: nil, count: MyarcHFDC.floppyCount)
    @ObservationIgnored private(set) var hardDiskURLs: [URL?] = Array(repeating: nil, count: MyarcHFDC.hardDiskCount)
    /// The IDE card's master and slave
    private(set) var ideNames: [String?] = [nil, nil]
    @ObservationIgnored private var ideURLs: [URL?] = [nil, nil]
    /// The SCSI card's devices, by ID
    private(set) var scsiNames = [String?](repeating: nil, count: WHTSCSI.deviceCount)
    @ObservationIgnored private var scsiURLs = [URL?](repeating: nil, count: WHTSCSI.deviceCount)
    /// The folder of each CUE sheet, which holds its BIN files
    @ObservationIgnored private var scsiFolders = [URL?](repeating: nil, count: WHTSCSI.deviceCount)
    /// The CF7+ or nanoPEB's CompactFlash card
    private(set) var cfName: String? = nil
    @ObservationIgnored private(set) var cfURL: URL? = nil

    @ObservationIgnored private let writeQueue = DispatchQueue(label: "com.webdeck.TiMac.disk-writer", qos: .utility)
    @ObservationIgnored private var hfdc: MyarcHFDC { return MemoryBus.shared.hfdc }
    /// The Mac folders in the drives (docs/folder-disks.md)
    @ObservationIgnored private var folders: [FolderDisk] = []

    private static func floppyBookmarkKey(_ index: Int) -> String { return "HFDCFloppyBookmark\(index + 1)" }
    private static func hardDiskBookmarkKey(_ index: Int) -> String { return "HFDCHardDiskBookmark\(index + 1)" }
    nonisolated static func ideBookmarkKey(_ index: Int) -> String { return "IDEBookmark\(index + 1)" }

    nonisolated static func scsiBookmarkKey(_ id: Int) -> String { return "SCSIBookmark\(id)" }
    private static func scsiFolderBookmarkKey(_ id: Int) -> String { return "SCSIFolderBookmark\(id)" }

    static let cfBookmarkKey = "CF7Bookmark"

    private static var floppyTypes: [UTType] {
        return DiskImageFormats.floppyExtensions.compactMap { UTType(filenameExtension: $0) }
    }
    private static var hardDiskTypes: [UTType] {
        return DiskImageFormats.hardDiskExtensions.compactMap { UTType(filenameExtension: $0) }
    }


    private init() {
        FolderDisk.removeOldImages()

        // Write back changed images when the app quits
        NotificationCenter.default.addObserver(forName: NSApplication.willTerminateNotification,
                                               object: nil, queue: nil) { _ in
            MainActor.assumeIsolated {
                DiskDrivesModel.shared.flushAll()
                DiskDrivesModel.shared.finishFolders()
            }
        }

        insertFromBookmarks()
    }

    /// Inserts the images the settings' bookmarks name; one that can't be read is forgotten.
    private func insertFromBookmarks() {
        for index in 0..<MyarcHFDC.floppyCount {
            if let url = Self.resolveBookmark(key: Self.floppyBookmarkKey(index)) {
                if (!insertFloppy(index, url: url, showErrors: false)) {
                    UserDefaults.standard.removeObject(forKey: Self.floppyBookmarkKey(index))
                }
            }
        }
        for index in 0..<MyarcHFDC.hardDiskCount {
            if let url = Self.resolveBookmark(key: Self.hardDiskBookmarkKey(index)) {
                if (!insertHardDisk(index, url: url, showErrors: false)) {
                    UserDefaults.standard.removeObject(forKey: Self.hardDiskBookmarkKey(index))
                }
            }
        }
        for index in 0..<2 {
            if let url = Self.resolveBookmark(key: Self.ideBookmarkKey(index)) {
                if (!insertIDE(index, url: url, showErrors: false)) {
                    UserDefaults.standard.removeObject(forKey: Self.ideBookmarkKey(index))
                }
            }
        }
        for id in 0..<WHTSCSI.deviceCount {
            if let url = Self.resolveBookmark(key: Self.scsiBookmarkKey(id)),
               !insertSCSI(id, url: url, folder: Self.resolveBookmark(key: Self.scsiFolderBookmarkKey(id)), showErrors: false) {
                UserDefaults.standard.removeObject(forKey: Self.scsiBookmarkKey(id))
                UserDefaults.standard.removeObject(forKey: Self.scsiFolderBookmarkKey(id))
            }
        }
        if let url = Self.resolveBookmark(key: Self.cfBookmarkKey), !insertCF(url: url, showErrors: false) {
            UserDefaults.standard.removeObject(forKey: Self.cfBookmarkKey)
        }
    }

    /// Replaces every drive's image with the ones the settings name, after a saved state replaced
    /// them. Images are read again from their files.
    func reloadFromDefaults() {
        let defaults = UserDefaults.standard
        let floppyBookmarks = (0..<MyarcHFDC.floppyCount).map { defaults.data(forKey: Self.floppyBookmarkKey($0)) }
        let hardDiskBookmarks = (0..<MyarcHFDC.hardDiskCount).map { defaults.data(forKey: Self.hardDiskBookmarkKey($0)) }
        // Ejecting forgets each drive's bookmark, so they're put back after
        for index in 0..<MyarcHFDC.floppyCount {
            ejectFloppy(index)
            defaults.set(floppyBookmarks[index], forKey: Self.floppyBookmarkKey(index))
        }
        for index in 0..<MyarcHFDC.hardDiskCount {
            ejectHardDisk(index)
            defaults.set(hardDiskBookmarks[index], forKey: Self.hardDiskBookmarkKey(index))
        }
        let ideBookmarks = (0..<2).map { defaults.data(forKey: Self.ideBookmarkKey($0)) }
        for index in 0..<2 {
            ejectIDE(index)
            defaults.set(ideBookmarks[index], forKey: Self.ideBookmarkKey(index))
        }
        for id in 0..<WHTSCSI.deviceCount {
            let keys = [Self.scsiBookmarkKey(id), Self.scsiFolderBookmarkKey(id)]
            let bookmarks = keys.map { defaults.data(forKey: $0) }
            ejectSCSI(id)
            for (key, bookmark) in zip(keys, bookmarks) { defaults.set(bookmark, forKey: key) }
        }
        let cfBookmark = defaults.data(forKey: Self.cfBookmarkKey)
        ejectCF()
        defaults.set(cfBookmark, forKey: Self.cfBookmarkKey)
        insertFromBookmarks()
    }

    private static func resolveBookmark(key: String) -> URL? {
        return UserDefaults.standard.data(forKey: key).flatMap(resolve)
    }

    /// The same folder with a sandbox grant of its own, which ejecting another one doesn't end
    private static func ownGrant(_ url: URL) -> URL {
        return (try? url.bookmarkData(options: [.withSecurityScope], includingResourceValuesForKeys: nil, relativeTo: nil)).flatMap(resolve) ?? url
    }

    private static func resolve(_ bookmark: Data) -> URL? {
        var isStale = false
        return try? URL(resolvingBookmarkData: bookmark, options: [.withSecurityScope], relativeTo: nil, bookmarkDataIsStale: &isStale)
    }

    private static func saveBookmark(_ url: URL, key: String) {
        if let bookmark = try? url.bookmarkData(options: [.withSecurityScope], includingResourceValuesForKeys: nil, relativeTo: nil) {
            UserDefaults.standard.set(bookmark, forKey: key)
        } else {
            print("DiskDrivesModel: Unable to create bookmark for \(url.path); it won't be restored at launch")
        }
    }

    private static func showError(_ message: String, _ detail: String) {
        let alert = NSAlert()
        alert.alertStyle = .warning
        alert.messageText = message
        alert.informativeText = detail
        Automation.show(alert)
    }


    // MARK: Opened from Finder

    static let floppyExtensions: Set<String> = ["dsk", "tdf", "dtk", "hfe"]
    static let hardDiskExtensions: Set<String> = ["chd"]
    static let cfExtension = "cf7"

    /// Whether the URL is a disk image this model opens
    static func isDiskImage(_ url: URL) -> Bool {
        let fileExtension = url.pathExtension.lowercased()
        return url.isFileURL && (floppyExtensions.contains(fileExtension) || hardDiskExtensions.contains(fileExtension)
                                  || fileExtension == cfExtension)
    }

    /// Inserts a disk image handed to the app by the system (Finder, `open -a TiMac disk.dsk`),
    /// which also grants the sandbox access to it, after asking which drive gets it (the alert lists
    /// what each drive holds). Floppy images go to DSK1-4, CHD hard disks to WDS1-3. It waits for
    /// any alert or panel already up.
    func openDiskImageURL(_ url: URL) {
        guard Self.isDiskImage(url) else {
            return
        }
        NSApp.performWhenNoModal { [self] in
            if (url.pathExtension.lowercased() == Self.cfExtension) {
                guard let adapter = CF7Card.Configuration.saved.adapter else {
                    Self.showError("Unable to insert \(url.lastPathComponent)",
                                   "No CompactFlash adapter is fitted. Choose the CF7+ or nanoPEB in Settings > Disks.")
                    return
                }
                if (Self.askDrive(message: "Insert \(url.lastPathComponent)?", detail: "\(adapter.name): \(cfName ?? "empty")",
                                  drives: ["the \(adapter.name)"], noDefault: true) != nil) {
                    insertCF(url: url, showErrors: true)
                }
                return
            }
            let controller = DiskController.saved
            guard controller != .none else {
                Self.showError("Unable to insert \(url.lastPathComponent)",
                               "No disk controller is fitted. Choose one in Settings > Disks.")
                return
            }
            let isHardDisk = Self.hardDiskExtensions.contains(url.pathExtension.lowercased())
            if (isHardDisk && !controller.hasHardDisks) {
                Self.showError("Unable to insert \(url.lastPathComponent)",
                               "Hard disks are on the Myarc HFDC, and the TI Disk Controller is fitted. Choose the HFDC in Settings > Disks.")
                return
            }
            let prefix = isHardDisk ? "WDS" : "DSK"
            let names = isHardDisk ? hardDiskNames : Array(floppyNames.prefix(controller.floppyDriveCount))
            let contents = names.enumerated()
                .map { "\(prefix)\($0.offset + 1): \($0.element ?? "empty")" }
                .joined(separator: "\n")
            guard let index = Self.askDrive(message: "Insert \(url.lastPathComponent)?",
                                            detail: contents,
                                            drives: names.indices.map { "\(prefix)\($0 + 1)" },
                                            noDefault: true,
                                            automationChoice: names.firstIndex { $0 == nil } ?? 0) else {
                return
            }
            if (isHardDisk) {
                insertHardDisk(index, url: url, showErrors: true)
            } else {
                insertFloppy(index, url: url, showErrors: true)
            }
        }
    }


    // MARK: Floppies

    func chooseFloppy(_ index: Int) {
        guard !NSApp.isShowingModal else { return }
        let panel = NSOpenPanel()
        panel.title = "Insert Disk in DSK\(index + 1)"
        panel.prompt = "Insert"
        panel.allowedContentTypes = Self.floppyTypes
        panel.allowsMultipleSelection = false
        panel.canChooseDirectories = false
        let preview = DiskCatalogPanelPreview()
        preview.attach(to: panel)
        guard let url = withExtendedLifetime(preview, { Automation.run(panel).first }) else {
            return
        }
        _ = insertFloppy(index, url: url, showErrors: true)
    }

    /// Reads, identifies, and loads the image here, then swaps it into the drive at the CPU's next
    /// instruction boundary. The disk changes without a reset, as on hardware.
    @discardableResult
    func insertFloppy(_ index: Int, url: URL, showErrors: Bool) -> Bool {
        if (url.isFolder) {
            return insertFolder(url, in: .floppy(index), showErrors: showErrors)
        }
        let accessing = url.startAccessingSecurityScopedResource()
        func fail(_ detail: String) -> Bool {
            if (accessing) {
                url.stopAccessingSecurityScopedResource()
            }
            if (showErrors) {
                Self.showError("Unable to insert disk", "\(url.lastPathComponent): \(detail)")
            } else {
                print("DiskDrivesModel: Unable to restore \(url.lastPathComponent): \(detail)")
            }
            return false
        }

        let bytes: [UInt8]
        do {
            bytes = [UInt8](try Data(contentsOf: url))
        } catch {
            return fail(error.localizedDescription)
        }
        let io = ImageBytes(bytes)
        guard let format = DiskImageFormats.identify(io, fileExtension: url.pathExtension) else {
            return fail("The file is not a V9T9, PC99, or HFE floppy image.")
        }
        let driveType = DiskImageFormats.driveType(for: io, format: format)
        guard let image = FloppyDrive.loadImage(io, format: format, driveType: driveType) else {
            return fail("The \(format.name) image is corrupt or has an unsupported geometry.")
        }
        let controller = DiskController.saved
        if (showErrors && controller.checksFloppies) {
            let problems = FloppyCompatibility.problems(image, driveType: driveType, singleDensityOnly: controller.readsSingleDensityOnly, maxTracks: controller.maxFloppyTracks)
            if (!problems.isEmpty && !Self.confirmIncompatibleInsert(url.lastPathComponent, drive: index, problems: problems, controller: controller)) {
                if (accessing) {
                    url.stopAccessingSecurityScopedResource()
                }
                return false
            }
        }
        let readOnly = !FileManager.default.isWritableFile(atPath: url.path)
        ejectFolder(.floppy(index))

        let file = FloppyImageFile(url: url, bytes: bytes)
        let queue = writeQueue
        let oldURL = floppyURLs[index]
        let hfdc = self.hfdc
        TMS9900CPU.shared.performAtInstructionBoundary {
            hfdc.insertFloppy(index, image: image, format: format, driveType: driveType, readOnly: readOnly) { image, format in
                queue.async { file.save(image, format: format) }
            }
            // The old image's last save runs first
            if let oldURL = oldURL, oldURL != url {
                queue.async { oldURL.stopAccessingSecurityScopedResource() }
            }
        }

        floppyURLs[index] = url
        floppyNames[index] = url.lastPathComponent + (readOnly ? " (read-only)" : "")
        Self.saveBookmark(url, key: Self.floppyBookmarkKey(index))
        if (showErrors) {
            RecentFiles.shared.note(url, kind: .floppy)
        }
        if (Self.debugEnabled) {
            print("DiskDrivesModel: DSK\(index + 1) = \(url.lastPathComponent), \(format.name), \(driveType.displayName)")
        }
        return true
    }

    /// Asks before inserting a disk the disk controller can't read.
    private static func confirmIncompatibleInsert(_ name: String, drive index: Int, problems: [String], controller: DiskController) -> Bool {
        guard !Automation.isEnabled else { return true }  // automation launch: no confirmation
        let alert = NSAlert()
        alert.alertStyle = .warning
        alert.messageText = "The \(controller.title) can't read \(name)."
        alert.informativeText = "Insert it in DSK\(index + 1) anyway?"
        alert.accessoryView = warningAccessory(FloppyCompatibility.sentence(problems) + " " + controller.floppyLimits
                                               + " To use this disk, choose the Myarc HFDC in Settings > Disks.")
        alert.addButton(withTitle: "Insert Anyway")
        alert.addButton(withTitle: "Cancel")
        return alert.runModal() == .alertFirstButtonReturn
    }

    /// A darker orange than systemOrange, which is hard to read on an alert's frosted background
    /// in light mode; dark mode keeps systemOrange.
    static let warningColor = NSColor(name: nil) { appearance in
        if (appearance.bestMatch(from: [.aqua, .darkAqua]) == .darkAqua) {
            return .systemOrange
        }
        return NSColor(srgbRed: 0.70, green: 0.33, blue: 0.0, alpha: 1)
    }

    /// An alert accessory with the warning icon and text in orange. Its width also widens the alert.
    static func warningAccessory(_ text: String, width: CGFloat = 420) -> NSView {
        let iconSize: CGFloat = 18
        let gap: CGFloat = 8
        let icon = NSImageView()
        if let symbol = NSImage(systemSymbolName: "exclamationmark.triangle.fill", accessibilityDescription: "Warning") {
            icon.image = symbol.withSymbolConfiguration(NSImage.SymbolConfiguration(pointSize: 15, weight: .regular))
        }
        icon.contentTintColor = Self.warningColor
        let label = NSTextField(wrappingLabelWithString: text)
        label.textColor = Self.warningColor
        label.font = NSFont.systemFont(ofSize: NSFont.systemFontSize)
        label.isSelectable = false
        let labelWidth = width - iconSize - gap
        label.preferredMaxLayoutWidth = labelWidth
        let labelHeight = ceil(label.fittingSize.height)
        let height = max(labelHeight, iconSize)
        let view = NSView(frame: NSRect(x: 0, y: 0, width: width, height: height))
        icon.frame = NSRect(x: 0, y: height - iconSize, width: iconSize, height: iconSize)
        label.frame = NSRect(x: iconSize + gap, y: height - labelHeight, width: labelWidth, height: labelHeight)
        view.addSubview(icon)
        view.addSubview(label)
        return view
    }

    /// The image file in DSKn, if any
    func floppyURL(_ index: Int) -> URL? { return floppyURLs[index] }
    /// The image file in WDSn, if any
    func hardDiskURL(_ index: Int) -> URL? { return hardDiskURLs[index] }

    /// Shows a disk image file in the Finder.
    static func revealInFinder(_ url: URL?) {
        guard let url = url else { return }
        NSWorkspace.shared.activateFileViewerSelecting([url])
    }

    /// Why the disk controller can't read the disk in DSKn; empty when it can, or with no disk.
    func floppyProblems(_ index: Int, controller: DiskController = .saved) -> [String] {
        // A folder's floppy is made again for the new controller
        guard controller.checksFloppies, !folders.contains(where: { $0.drive == .floppy(index) }) else { return [] }
        let hfdc = self.hfdc
        return TMS9900CPU.shared.synchronized { () -> [String] in
            guard let image = hfdc.floppies[index].image else {
                return []
            }
            return FloppyCompatibility.problems(image, driveType: hfdc.floppies[index].driveType,
                                                singleDensityOnly: controller.readsSingleDensityOnly, maxTracks: controller.maxFloppyTracks)
        }
    }

    func ejectFloppy(_ index: Int) {
        guard !ejectFolder(.floppy(index)), let url = floppyURLs[index] else {
            return
        }
        let queue = writeQueue
        let hfdc = self.hfdc
        TMS9900CPU.shared.performAtInstructionBoundary {
            hfdc.ejectFloppy(index)
            queue.async { url.stopAccessingSecurityScopedResource() }
        }
        floppyURLs[index] = nil
        floppyNames[index] = nil
        UserDefaults.standard.removeObject(forKey: Self.floppyBookmarkKey(index))
    }

    func floppyDriveType(_ index: Int) -> FloppyDriveType {
        return hfdc.floppies[index].driveType
    }


    // MARK: Hard disks

    func chooseHardDisk(_ index: Int) {
        guard !NSApp.isShowingModal else { return }
        let panel = NSOpenPanel()
        panel.title = "Insert Hard Disk in WDS\(index + 1)"
        panel.prompt = "Insert"
        panel.allowedContentTypes = Self.hardDiskTypes
        panel.allowsMultipleSelection = false
        panel.canChooseDirectories = false
        let preview = DiskCatalogPanelPreview()
        preview.attach(to: panel)
        guard let url = withExtendedLifetime(preview, { Automation.run(panel).first }) else {
            return
        }
        _ = insertHardDisk(index, url: url, showErrors: true)
    }

    @discardableResult
    func insertHardDisk(_ index: Int, url: URL, showErrors: Bool) -> Bool {
        if (url.isFolder) {
            return insertFolder(url, in: .hardDisk(index), showErrors: showErrors)
        }
        let accessing = url.startAccessingSecurityScopedResource()
        func fail(_ detail: String) -> Bool {
            if (accessing) {
                url.stopAccessingSecurityScopedResource()
            }
            if (showErrors) {
                Self.showError("Unable to insert hard disk", "\(url.lastPathComponent): \(detail)")
            } else {
                print("DiskDrivesModel: Unable to restore \(url.lastPathComponent): \(detail)")
            }
            return false
        }

        let chd: CHDFile
        do {
            chd = try CHDFile(url: url, writable: true)
            _ = try chd.readGeometry()
        } catch {
            return fail(error.localizedDescription)
        }
        ejectFolder(.hardDisk(index))

        let oldURL = hardDiskURLs[index]
        let hfdc = self.hfdc
        TMS9900CPU.shared.performAtInstructionBoundary {
            do {
                try hfdc.insertHardDisk(index, chd: chd)
            } catch {
                DispatchQueue.main.async {
                    DiskDrivesModel.shared.hardDiskFailed(index, url: url, error: error)
                }
            }
            if let oldURL = oldURL, oldURL != url {
                oldURL.stopAccessingSecurityScopedResource()
            }
        }

        hardDiskURLs[index] = url
        hardDiskNames[index] = url.lastPathComponent + (chd.isWritable ? "" : " (read-only)")
        Self.saveBookmark(url, key: Self.hardDiskBookmarkKey(index))
        if (showErrors) {
            RecentFiles.shared.note(url, kind: .hardDisk)
        }
        return true
    }

    private func hardDiskFailed(_ index: Int, url: URL, error: Error) {
        if (hardDiskURLs[index] == url) {
            hardDiskURLs[index] = nil
            hardDiskNames[index] = nil
            UserDefaults.standard.removeObject(forKey: Self.hardDiskBookmarkKey(index))
            url.stopAccessingSecurityScopedResource()
        }
        Self.showError("Unable to insert hard disk", "\(url.lastPathComponent): \(error.localizedDescription)")
    }

    func ejectHardDisk(_ index: Int) {
        guard !ejectFolder(.hardDisk(index)), let url = hardDiskURLs[index] else {
            return
        }
        let hfdc = self.hfdc
        TMS9900CPU.shared.performAtInstructionBoundary {
            hfdc.ejectHardDisk(index)
            url.stopAccessingSecurityScopedResource()
        }
        hardDiskURLs[index] = nil
        hardDiskNames[index] = nil
        UserDefaults.standard.removeObject(forKey: Self.hardDiskBookmarkKey(index))
    }


    // MARK: IDE drives (the Nouspikel IDE card)

    nonisolated static let ideDriveNames = ["Master", "Slave"]
    static let ideExtensions = ["img", "hda", "chd", "ide", "raw"]

    func ideURL(_ index: Int) -> URL? { return ideURLs[index] }

    func chooseIDE(_ index: Int) {
        guard !NSApp.isShowingModal else { return }
        let panel = NSOpenPanel()
        panel.title = "Insert IDE \(Self.ideDriveNames[index]) Drive"
        panel.prompt = "Insert"
        panel.allowedContentTypes = Self.ideExtensions.compactMap { UTType(filenameExtension: $0) }
        panel.allowsMultipleSelection = false
        panel.canChooseDirectories = false
        guard let url = Automation.run(panel).first else { return }
        _ = insertIDE(index, url: url, showErrors: true)
    }

    /// Attaches a CHD (512-byte sectors) or raw image to the master (0) or slave (1).
    @discardableResult
    func insertIDE(_ index: Int, url: URL, showErrors: Bool) -> Bool {
        let accessing = url.startAccessingSecurityScopedResource()
        let image: ATAImage
        do {
            image = try openATAImage(url: url)
        } catch {
            if (accessing) { url.stopAccessingSecurityScopedResource() }
            if (showErrors) {
                Self.showError("Unable to insert IDE drive", "\(url.lastPathComponent): \(error.localizedDescription)")
            } else {
                print("DiskDrivesModel: Unable to restore \(url.lastPathComponent): \(error.localizedDescription)")
            }
            return false
        }
        let oldURL = ideURLs[index]
        let drive = MemoryBus.shared.ide.drives[index]
        TMS9900CPU.shared.performAtInstructionBoundary {
            drive.attach(image, url: url)
            if let oldURL = oldURL, oldURL != url {
                oldURL.stopAccessingSecurityScopedResource()
            }
        }
        ideURLs[index] = url
        ideNames[index] = url.lastPathComponent + (image.isWritable ? "" : " (read-only)")
        Self.saveBookmark(url, key: Self.ideBookmarkKey(index))
        if (showErrors) {
            RecentFiles.shared.note(url, kind: .ide)
        }
        return true
    }

    func ejectIDE(_ index: Int) {
        guard let url = ideURLs[index] else { return }
        let drive = MemoryBus.shared.ide.drives[index]
        TMS9900CPU.shared.performAtInstructionBoundary {
            drive.attach(nil, url: nil)
            url.stopAccessingSecurityScopedResource()
        }
        ideURLs[index] = nil
        ideNames[index] = nil
        UserDefaults.standard.removeObject(forKey: Self.ideBookmarkKey(index))
    }

    /// Sizes for New IDE Image, in 512-byte sectors (Du2k's table; 260 MB is the DSR's most)
    nonisolated static let ideImageSizes: [(name: String, sectors: Int)] = [
        ("16 MB", 0x8000), ("32 MB", 0x10000), ("64 MB", 0x20000), ("128 MB", 0x40000), ("260 MB", 0x7c000),
    ]

    /// Creates a raw IDE image, formatted as an empty IDE DSR volume, and offers to insert it.
    func newIDEImage() {
        newVolumeImage(kind: "IDE", volumeName: "IDEDISK", drives: Self.ideDriveNames.map { "the IDE \($0)" }) { self.insertIDE($0, url: $1, showErrors: true) }
    }

    /// The same for the SCSI card, whose DSR uses the same volume layout; offered to its free IDs.
    func newSCSIImage() {
        let free = (0..<WHTSCSI.deviceCount).filter { scsiNames[$0] == nil }.prefix(3)
        let ids = free.isEmpty ? [0] : Array(free)
        newVolumeImage(kind: "SCSI", volumeName: "SCSIDISK", drives: ids.map(Self.scsiTitle)) { self.insertSCSI(ids[$0], url: $1, showErrors: true) }
    }

    private func newVolumeImage(kind: String, volumeName: String, drives: [String], insert: (Int, URL) -> Void) {
        guard !NSApp.isShowingModal else { return }
        let panel = NSSavePanel()
        panel.title = "New \(kind) Image"
        panel.nameFieldStringValue = "Untitled.img"
        if let type = UTType(filenameExtension: "img") {
            panel.allowedContentTypes = [type]
        }
        let popup = NSPopUpButton(frame: .zero, pullsDown: false)
        for size in Self.ideImageSizes {
            popup.addItem(withTitle: size.name)
        }
        popup.selectItem(at: 1)
        let name = NSTextField(string: volumeName)
        name.widthAnchor.constraint(equalToConstant: 110).isActive = true
        let stack = NSStackView(views: [NSTextField(labelWithString: "Size:"), popup,
                                        NSTextField(labelWithString: "Volume name:"), name])
        stack.orientation = .horizontal
        stack.edgeInsets = NSEdgeInsets(top: 8, left: 8, bottom: 8, right: 8)
        panel.accessoryView = stack
        guard let url = Automation.run(panel).first else { return }
        let sectors = Self.ideImageSizes[max(0, popup.indexOfSelectedItem)].sectors
        if let problem = Self.createIDEImage(url: url, sectors: sectors, volumeName: name.stringValue) {
            Self.showError("Unable to create \(kind) image", "\(url.lastPathComponent): \(problem)")
            return
        }
        let choice = Self.askDrive(message: "Insert \(url.lastPathComponent)?",
                                   detail: "The new drive holds an empty volume, ready for the \(kind) DSR.",
                                   drives: drives)
        if let index = choice {
            insert(index, url)
        }
    }

    /// Writes a raw image of `sectors` 512-byte sectors holding an empty volume; nil, or the problem.
    nonisolated static func createIDEImage(url: URL, sectors: Int, volumeName: String) -> String? {
        do {
            try RawATAImage.create(url: url, sectors: sectors)
            let image = try RawATAImage(url: url)
            defer { image.close() }
            var isWritten = true
            IDEVolumeFormat.format(name: volumeName, tiSectors: sectors * 2) { sector, bytes in
                var data = image.read(sector / 2) ?? [UInt8](repeating: 0, count: 512)
                data.replaceSubrange((sector & 1) * 256..<(sector & 1) * 256 + 256, with: bytes)
                if !image.write(sector / 2, data) { isWritten = false }
            }
            return isWritten ? nil : "The volume could not be written. The disk may be full."
        } catch {
            return error.localizedDescription
        }
    }


    // MARK: SCSI devices (docs/scsi.md)

    static let scsiExtensions = ["img", "hda", "chd", "raw", "hd", "iso", "cue"]
    static func scsiTitle(_ id: Int) -> String { return "SCSI ID \(id) (SCS\(id + 1))" }

    func scsiURL(_ id: Int) -> URL? { return scsiURLs[id] }

    func chooseSCSI(_ id: Int) {
        guard !NSApp.isShowingModal else { return }
        let panel = NSOpenPanel()
        panel.title = "Insert \(Self.scsiTitle(id))"
        panel.message = "Choose a hard disk image, or a CD image (.iso, .cue)."
        panel.prompt = "Insert"
        panel.allowedContentTypes = Self.scsiExtensions.compactMap { UTType(filenameExtension: $0) }
        panel.allowsMultipleSelection = false
        panel.canChooseDirectories = false
        guard let url = Automation.run(panel).first else { return }
        insertSCSI(id, url: url, showErrors: true)
    }

    /// Asks for a CUE sheet's folder: opening the sheet alone doesn't let the sandbox read its BIN files.
    private func chooseCUEFolder(_ url: URL) -> URL? {
        guard !NSApp.isShowingModal else { return nil }
        let panel = NSOpenPanel()
        panel.title = "Allow the CUE Sheet's Folder"
        panel.message = "\(url.lastPathComponent) names its data files, which TiMac isn't allowed to read yet. Choose the folder that holds them."
        panel.prompt = "Allow"
        panel.directoryURL = url.deletingLastPathComponent()
        panel.canChooseFiles = false
        panel.canChooseDirectories = true
        return Automation.run(panel).first
    }

    /// Attaches a hard disk (raw or CHD, 512-byte sectors) or a CD-ROM (.iso, .cue) at a SCSI ID.
    @discardableResult
    func insertSCSI(_ id: Int, url: URL, folder savedFolder: URL? = nil, showErrors: Bool) -> Bool {
        let accessing = url.startAccessingSecurityScopedResource()
        var folder = savedFolder.flatMap { $0.startAccessingSecurityScopedResource() ? $0 : nil }
        let device: SCSIDevice
        do {
            do {
                device = try openSCSIDevice(id: id, url: url)
            } catch CDImageError.missingFile(let name) where showErrors && folder == nil {
                guard let chosen = chooseCUEFolder(url) else { throw CDImageError.missingFile(name) }
                folder = chosen.startAccessingSecurityScopedResource() ? chosen : nil
                device = try openSCSIDevice(id: id, url: url)
            }
        } catch {
            if (accessing) { url.stopAccessingSecurityScopedResource() }
            folder?.stopAccessingSecurityScopedResource()
            if (showErrors) {
                Self.showError("Unable to insert SCSI device", "\(url.lastPathComponent): \(error.localizedDescription)")
            } else {
                print("DiskDrivesModel: Unable to open \(url.lastPathComponent): \(error.localizedDescription)")
            }
            return false
        }
        if (folder == nil && url.pathExtension.lowercased() == "cue") {
            // Readable already in this session, so keep a grant for the next launch
            let granted = Self.ownGrant(url.deletingLastPathComponent())
            folder = granted.startAccessingSecurityScopedResource() ? granted : nil
        }
        let oldURL = scsiURLs[id]
        let oldFolder = scsiFolders[id]
        TMS9900CPU.shared.performAtInstructionBoundary {
            MemoryBus.shared.scsi.attach(device, id: id)
            if let oldURL = oldURL, oldURL != url { oldURL.stopAccessingSecurityScopedResource() }
            if let oldFolder = oldFolder, oldFolder != folder { oldFolder.stopAccessingSecurityScopedResource() }
        }
        scsiURLs[id] = url
        scsiFolders[id] = folder
        scsiNames[id] = url.lastPathComponent + ((device as? SCSIDisk)?.image.isWritable == false ? " (read-only)" : "")
        Self.saveBookmark(url, key: Self.scsiBookmarkKey(id))
        if let folder {
            Self.saveBookmark(folder, key: Self.scsiFolderBookmarkKey(id))
        } else {
            UserDefaults.standard.removeObject(forKey: Self.scsiFolderBookmarkKey(id))
        }
        if (showErrors) {
            RecentFiles.shared.note(url, kind: .scsi)
        }
        return true
    }

    func ejectSCSI(_ id: Int) {
        guard let url = scsiURLs[id] else { return }
        let folder = scsiFolders[id]
        TMS9900CPU.shared.performAtInstructionBoundary {
            MemoryBus.shared.scsi.attach(nil, id: id)
            url.stopAccessingSecurityScopedResource()
            folder?.stopAccessingSecurityScopedResource()
        }
        scsiURLs[id] = nil
        scsiFolders[id] = nil
        scsiNames[id] = nil
        UserDefaults.standard.removeObject(forKey: Self.scsiBookmarkKey(id))
        UserDefaults.standard.removeObject(forKey: Self.scsiFolderBookmarkKey(id))
    }


    // MARK: CompactFlash card (docs/cf7.md)

    static let cfExtensions = [cfExtension, "img", "raw", "ide", "chd"]
    /// The most volumes New CF Card Image makes (800 MB); an existing card can have more
    nonisolated static let maxNewCFVolumes = 1000

    func chooseCF() {
        guard !NSApp.isShowingModal else { return }
        let panel = NSOpenPanel()
        panel.title = "Insert CF Card"
        panel.prompt = "Insert"
        panel.allowedContentTypes = Self.cfExtensions.compactMap { UTType(filenameExtension: $0) }
        panel.allowsMultipleSelection = false
        panel.canChooseDirectories = false
        guard let url = Automation.run(panel).first else { return }
        insertCF(url: url, showErrors: true)
    }

    @discardableResult
    func insertCF(url: URL, showErrors: Bool) -> Bool {
        let accessing = url.startAccessingSecurityScopedResource()
        let image: ATAImage
        do {
            image = try openATAImage(url: url)
        } catch {
            if (accessing) { url.stopAccessingSecurityScopedResource() }
            if (showErrors) {
                Self.showError("Unable to insert CF card", "\(url.lastPathComponent): \(error.localizedDescription)")
            } else {
                print("DiskDrivesModel: Unable to restore \(url.lastPathComponent): \(error.localizedDescription)")
            }
            return false
        }
        let oldURL = cfURL
        TMS9900CPU.shared.performAtInstructionBoundary {
            MemoryBus.shared.cf7.attach(image, url: url)
            if let oldURL = oldURL, oldURL != url {
                oldURL.stopAccessingSecurityScopedResource()
            }
        }
        cfURL = url
        cfName = url.lastPathComponent + (image.isWritable ? "" : " (read-only)")
        Self.saveBookmark(url, key: Self.cfBookmarkKey)
        if (showErrors) {
            RecentFiles.shared.note(url, kind: .cf)
        }
        return true
    }

    func ejectCF() {
        guard let url = cfURL else { return }
        TMS9900CPU.shared.performAtInstructionBoundary {
            MemoryBus.shared.cf7.attach(nil, url: nil)
            url.stopAccessingSecurityScopedResource()
        }
        cfURL = nil
        cfName = nil
        UserDefaults.standard.removeObject(forKey: Self.cfBookmarkKey)
    }

    /// Creates a card image whose volumes are all formatted, and offers to insert it.
    func newCFImage() {
        guard !NSApp.isShowingModal else { return }
        let panel = NSSavePanel()
        panel.title = "New CF Card Image"
        panel.nameFieldStringValue = "Untitled.cf7"
        if let type = UTType(filenameExtension: Self.cfExtension) {
            panel.allowedContentTypes = [type]
        }
        let count = NSTextField(string: "40")
        count.widthAnchor.constraint(equalToConstant: 50).isActive = true
        count.setAccessibilityLabel("Volumes")
        let stack = NSStackView(views: [NSTextField(labelWithString: "Volumes (400K each, 3 to \(Self.maxNewCFVolumes)):"), count])
        stack.orientation = .horizontal
        stack.edgeInsets = NSEdgeInsets(top: 8, left: 8, bottom: 8, right: 8)
        panel.accessoryView = stack
        guard let url = Automation.run(panel).first else { return }
        if let problem = Self.createCFImage(url: url, volumes: count.integerValue) {
            Self.showError("Unable to create CF card image", "\(url.lastPathComponent): \(problem)")
            return
        }
        if (Self.askDrive(message: "Insert \(url.lastPathComponent)?", detail: "The new card holds \(count.integerValue) empty volumes.",
                          drives: ["the CF adapter"]) != nil) {
            insertCF(url: url, showErrors: true)
        }
    }

    /// Writes a card image of empty volumes, named VOL1, VOL2…; nil, or the problem.
    nonisolated static func createCFImage(url: URL, volumes: Int) -> String? {
        guard (3...maxNewCFVolumes).contains(volumes) else { return "It can have 3 to \(maxNewCFVolumes) volumes." }
        do {
            try RawATAImage.create(url: url, sectors: volumes * CF7VolumeFormat.sectorsPerVolume)
            let image = try RawATAImage(url: url)
            defer { image.close() }
            for number in 1...volumes {
                var data = [UInt8](repeating: 0, count: 512)
                CF7VolumeFormat.pack(CF7VolumeFormat.emptyVIB(name: "VOL\(number)"), into: &data)
                guard image.write(CF7VolumeFormat.cardSector(volume: number, sector: 0), data) else {
                    return "Volume \(number) can't be written."
                }
            }
            return nil
        } catch {
            return error.localizedDescription
        }
    }

    /// Replaces a volume of the inserted card with a floppy image's contents (CPU paused); nil, or the problem.
    nonisolated static func loadCFVolume(_ number: Int, from url: URL) -> String? {
        let accessing = url.startAccessingSecurityScopedResource()
        defer { if (accessing) { url.stopAccessingSecurityScopedResource() } }
        guard let data = try? Data(contentsOf: url),
              let disk = TISectorDump.load(floppyFile: [UInt8](data), fileExtension: url.pathExtension) else {
            return "\(url.lastPathComponent) isn't a readable floppy image."
        }
        let cpu = TMS9900CPU.shared
        guard !cpu.isRunning else { return "Pause the CPU to change the card." }
        return cpu.synchronized {
            let card = MemoryBus.shared.cf7
            guard (1...max(1, card.volumeCount)).contains(number), let old = card.readSector(volume: number, 0) else {
                return "The card has no volume \(number)."
            }
            guard card.drive.image?.isWritable == true else { return "The card is read-only." }
            let (sectors, problem) = CF7VolumeFormat.volume(from: disk, number: number, oldVIB: old)
            guard let sectors else { return "\(url.lastPathComponent): \(problem ?? "")" }
            for (sector, bytes) in sectors.enumerated() where !card.writeSector(volume: number, sector, bytes) {
                return "Sector \(sector) can't be written."
            }
            return nil
        }
    }


    // MARK: Quitting

    /// Saves changed floppies and hard disk tracks, and waits for the writes to finish.
    func flushAll() {
        let hfdc = self.hfdc
        TMS9900CPU.shared.synchronized {
            hfdc.flushAll()
        }
        writeQueue.sync {}
        folders.forEach { $0.checkNow() }
    }

    private static var debugEnabled: Bool {
        return MyarcHFDC.debug
    }


    // MARK: New images

    /// Creates a blank V9T9 image, which the TI then formats, and offers to insert it.
    func newFloppyImage() {
        guard !NSApp.isShowingModal else { return }
        let panel = NSSavePanel()
        panel.title = "New Floppy Image"
        panel.nameFieldStringValue = "Untitled.dsk"
        if let type = UTType(filenameExtension: "dsk") {
            panel.allowedContentTypes = [type]
        }

        let popup = NSPopUpButton(frame: .zero, pullsDown: false)
        for blank in DiskImageFormats.blankFloppies {
            popup.addItem(withTitle: blank.name)
        }
        popup.selectItem(at: 2)
        panel.accessoryView = Self.accessory(label: "Size:", control: popup)

        guard let url = Automation.run(panel).first else {
            return
        }
        let blank = DiskImageFormats.blankFloppies[max(0, popup.indexOfSelectedItem)]
        do {
            try Data(count: blank.bytes).write(to: url)
        } catch {
            Self.showError("Unable to create disk image", "\(url.lastPathComponent): \(error.localizedDescription)")
            return
        }

        let choice = Self.askDrive(message: "Insert \(url.lastPathComponent)?",
                                   detail: "The new disk is blank; format it from the TI before use.",
                                   drives: (0..<MyarcHFDC.floppyCount).map { "DSK\($0 + 1)" })
        if let index = choice {
            insertFloppy(index, url: url, showErrors: true)
        }
    }

    /// Creates a blank, uncompressed CHD hard disk with the chosen geometry, and offers to insert it.
    func newHardDiskImage() {
        guard !NSApp.isShowingModal else { return }
        let panel = NSSavePanel()
        panel.title = "New Hard Disk Image"
        panel.nameFieldStringValue = "Untitled.chd"
        if let type = UTType(filenameExtension: "chd") {
            panel.allowedContentTypes = [type]
        }

        // Seagate ST-225 (20 MB): 615 cylinders, 4 heads, 32 sectors of 256 bytes
        let cylinders = NSTextField(string: "615")
        let heads = NSTextField(string: "4")
        let sectors = NSTextField(string: "32")
        for field in [cylinders, heads, sectors] {
            field.widthAnchor.constraint(equalToConstant: 60).isActive = true
        }
        let grid = NSGridView(views: [
            [NSTextField(labelWithString: "Cylinders (1–2048):"), cylinders],
            [NSTextField(labelWithString: "Heads (1–16):"), heads],
            [NSTextField(labelWithString: "Sectors per track (1–32):"), sectors],
            [NSTextField(labelWithString: "Sector size:"), NSTextField(labelWithString: "256 bytes")],
        ])
        grid.column(at: 0).xPlacement = .trailing
        grid.translatesAutoresizingMaskIntoConstraints = false
        let container = NSView(frame: NSRect(x: 0, y: 0, width: 360, height: 120))
        container.addSubview(grid)
        NSLayoutConstraint.activate([
            grid.centerXAnchor.constraint(equalTo: container.centerXAnchor),
            grid.centerYAnchor.constraint(equalTo: container.centerYAnchor),
        ])
        panel.accessoryView = container

        guard let url = Automation.run(panel).first else {
            return
        }
        guard let c = Int(cylinders.stringValue), (1...2048).contains(c),
              let h = Int(heads.stringValue), (1...16).contains(h),
              let s = Int(sectors.stringValue), (1...32).contains(s) else {
            Self.showError("Unable to create hard disk image", "The geometry is out of range.")
            return
        }
        do {
            try CHDFile.createHardDisk(url: url, cylinders: c, heads: h, sectors: s)
        } catch {
            Self.showError("Unable to create hard disk image", "\(url.lastPathComponent): \(error.localizedDescription)")
            return
        }

        let choice = Self.askDrive(message: "Insert \(url.lastPathComponent)?",
                                   detail: "The new hard disk is blank; format it from the TI (for example with MDM5) before use.",
                                   drives: (0..<MyarcHFDC.hardDiskCount).map { "WDS\($0 + 1)" })
        if let index = choice {
            insertHardDisk(index, url: url, showErrors: true)
        }
    }

    private static func accessory(label: String, control: NSView) -> NSView {
        let stack = NSStackView(views: [NSTextField(labelWithString: label), control])
        stack.orientation = .horizontal
        stack.edgeInsets = NSEdgeInsets(top: 8, left: 8, bottom: 8, right: 8)
        return stack
    }

    /// Asks which drive gets an image; nil for none. With `noDefault`, Return picks no drive (an
    /// alert lists its Return button first, which would put the drives out of order) and Escape
    /// is Don't Insert.
    /// Under automation there's no question: `automationChoice` gets the image.
    static func askDrive(message: String, detail: String, drives: [String], noDefault: Bool = false,
                                 automationChoice: Int = 0) -> Int? {
        guard !Automation.isEnabled else { return automationChoice }
        let alert = NSAlert()
        alert.messageText = message
        alert.informativeText = detail
        for drive in drives {
            alert.addButton(withTitle: "Insert in \(drive)")
        }
        alert.addButton(withTitle: "Don't Insert")
        if (noDefault) {
            alert.buttons[0].keyEquivalent = ""
            alert.buttons[drives.count].keyEquivalent = "\u{1b}"
        }
        let response = alert.runModal().rawValue - NSApplication.ModalResponse.alertFirstButtonReturn.rawValue
        return (response >= 0 && response < drives.count) ? response : nil
    }
}


// MARK: - Folders (docs/folder-disks.md)

extension URL {
    /// A folder on this Mac, not a package
    var isFolder: Bool {
        let values = isFileURL ? try? resourceValues(forKeys: [.isDirectoryKey, .isPackageKey]) : nil
        return values?.isDirectory == true && values?.isPackage != true
    }
}

extension DiskDrivesModel {

    func chooseFolder(_ drive: FolderDisk.Drive) {
        guard !NSApp.isShowingModal else { return }
        let panel = NSOpenPanel()
        panel.title = "Insert Folder in \(drive.name)"
        panel.message = "The TI sees the folder's files as a disk. What it saves, renames and deletes changes in the folder too."
        panel.prompt = "Insert"
        panel.canChooseFiles = false
        panel.canChooseDirectories = true
        panel.allowsMultipleSelection = false
        guard let url = Automation.run(panel).first else { return }
        insertFolder(url, in: drive, showErrors: true)
    }

    private func url(in drive: FolderDisk.Drive) -> URL? {
        switch (drive) {
        case .floppy(let index): return floppyURLs[index]
        case .hardDisk(let index): return hardDiskURLs[index]
        }
    }

    /// The controller's drives, floppies first
    private func drives(of controller: DiskController) -> [FolderDisk.Drive] {
        return (0..<controller.floppyDriveCount).map { .floppy($0) }
            + (controller.hasHardDisks ? (0..<MyarcHFDC.hardDiskCount).map { .hardDisk($0) } : [])
    }

    private func contents(of drives: [FolderDisk.Drive]) -> String {
        return drives.map { drive in
            switch (drive) {
            case .floppy(let index): return "\(drive.name): \(floppyNames[index] ?? "empty")"
            case .hardDisk(let index): return "\(drive.name): \(hardDiskNames[index] ?? "empty")"
            }
        }.joined(separator: "\n")
    }

    /// Inserts a folder dropped on the emulator window in the first free drive it fits in, or asks
    /// which drive when none is free. It waits for any alert or panel already up.
    func openFolderURL(_ url: URL) {
        NSApp.performWhenNoModal { [self] in
            let controller = DiskController.saved
            guard controller != .none else {
                Self.showError("Unable to insert \(url.lastPathComponent)", "No disk controller is fitted. Choose one in Settings > Disks.")
                return
            }
            let accessing = url.startAccessingSecurityScopedResource()
            defer {
                if (accessing) { url.stopAccessingSecurityScopedResource() }
            }
            let hfdc = self.hfdc
            // Which kinds of drive it fits in
            var problems: [String] = []
            func fits(_ drive: FolderDisk.Drive) -> Bool {
                do {
                    try FolderDisk(url: url, drive: drive, controller: controller, hfdc: hfdc).discard()
                    return true
                } catch {
                    problems.append((error as? FolderSync.TooBig)?.message ?? error.localizedDescription)
                    return false
                }
            }
            var candidates = drives(of: controller)
            if (!fits(.floppy(0))) {
                candidates.removeAll { if case .floppy = $0 { return true } else { return false } }
            }
            let free = candidates.filter { self.url(in: $0) == nil }
            if (free.isEmpty && !candidates.isEmpty && controller.hasHardDisks && !fits(.hardDisk(0))) {
                candidates.removeAll { if case .hardDisk = $0 { return true } else { return false } }
            }
            guard !candidates.isEmpty else {
                Self.showError("Unable to insert \(url.lastPathComponent)", problems.joined(separator: "\n"))
                return
            }
            if let drive = free.first {
                insertFolder(url, in: drive, showErrors: true)
            } else if let choice = Self.askDrive(message: "Insert \(url.lastPathComponent)?", detail: contents(of: candidates),
                                                 drives: candidates.map(\.name), noDefault: true) {
                insertFolder(url, in: candidates[choice], showErrors: true)
            }
        }
    }

    /// Makes a disk of the folder and inserts it. One that's too big for a floppy can go in a hard
    /// disk drive instead.
    @discardableResult
    func insertFolder(_ url: URL, in drive: FolderDisk.Drive, showErrors: Bool) -> Bool {
        let url = Self.ownGrant(url)
        let accessing = url.startAccessingSecurityScopedResource()
        func fail(_ detail: String) -> Bool {
            if (accessing) { url.stopAccessingSecurityScopedResource() }
            if (showErrors) {
                Self.showError("Unable to insert folder", "\(url.lastPathComponent): \(detail)")
            } else {
                print("DiskDrivesModel: Unable to restore \(url.lastPathComponent): \(detail)")
            }
            return false
        }

        // Two disks must not copy the same files
        let path = url.resolvingSymlinksInPath().path + "/"
        for other in folders where other.drive != drive {
            let otherPath = other.url.resolvingSymlinksInPath().path + "/"
            if (path.hasPrefix(otherPath) || otherPath.hasPrefix(path)) {
                guard drives(of: .saved).contains(other.drive) else {
                    // Left in a drive that another disk controller has
                    ejectFolder(other.drive)
                    continue
                }
                return fail(path == otherPath ? "It's already in \(other.drive.name)."
                            : "\(other.url.lastPathComponent), in \(other.drive.name), \(path.hasPrefix(otherPath) ? "contains it" : "is inside it").")
            }
        }
        // The same folder again, or one around it: its last changes are copied first
        if let old = folders.first(where: { $0.drive == drive }) {
            let oldPath = old.url.resolvingSymlinksInPath().path + "/"
            if (path.hasPrefix(oldPath) || oldPath.hasPrefix(path)) {
                ejectFolder(drive)
            }
        }

        let hfdc = self.hfdc
        let folder: FolderDisk
        do {
            folder = try FolderDisk(url: url, drive: drive, controller: .saved, hfdc: hfdc)
        } catch let error as FolderSync.TooBig {
            guard showErrors, case .floppy = drive, DiskController.saved.hasHardDisks, !Automation.isEnabled else {
                return fail(error.message)
            }
            let hardDisks = drives(of: .saved).filter { if case .hardDisk = $0 { return true } else { return false } }
            let choice = Self.askDrive(message: "\(url.lastPathComponent) is too big for a floppy. Insert it as a hard disk?",
                                       detail: "\(error.message)\n\n\(contents(of: hardDisks))", drives: hardDisks.map(\.name), noDefault: true)
            if (accessing) { url.stopAccessingSecurityScopedResource() }
            return choice.map { insertFolder(url, in: hardDisks[$0], showErrors: true) } ?? false
        } catch {
            return fail(error.localizedDescription)
        }

        let name: String
        switch (drive) {
        case .floppy(let index):
            let io = ImageBytes(folder.floppyBytes), format = DiskImageFormats.sectorDump
            let driveType = DiskImageFormats.driveType(for: io, format: format)
            guard let image = FloppyDrive.loadImage(io, format: format, driveType: driveType) else {
                return fail("Its disk can't be made.")
            }
            ejectFloppy(index)
            TMS9900CPU.shared.synchronized {
                hfdc.insertFloppy(index, image: image, format: format, driveType: driveType, readOnly: folder.isReadOnly, refusesFormat: true) { image, _ in
                    folder.floppyWasSaved(image)
                }
            }
            name = url.lastPathComponent + (folder.isReadOnly ? " (folder, read-only)" : " (folder)")
            floppyURLs[index] = url
            floppyNames[index] = name
            Self.saveBookmark(url, key: Self.floppyBookmarkKey(index))
        case .hardDisk(let index):
            do {
                let chd = try CHDFile(url: folder.imageURL!, writable: true)
                ejectHardDisk(index)
                try TMS9900CPU.shared.synchronized { () -> Result<Void, Error> in
                    Result {
                        try hfdc.insertHardDisk(index, chd: chd)
                        hfdc.harddisks[index]?.refusesFormat = true
                        hfdc.harddisks[index]?.writeCallback = { folder.hardDiskWasWritten($0) }
                    }
                }.get()
            } catch {
                folder.discard()
                return fail(error.localizedDescription)
            }
            name = url.lastPathComponent + " (folder)"
            hardDiskURLs[index] = url
            hardDiskNames[index] = name
            Self.saveBookmark(url, key: Self.hardDiskBookmarkKey(index))
        }

        folder.onMessage = { title, lines in
            NSApp.performWhenNoModal { Self.showLines(title, lines) }
        }
        folder.onReplaced = { [weak self, weak folder] reason in
            NSApp.performWhenNoModal {
                guard let self = self, let folder = folder, self.folders.contains(where: { $0 === folder }) else { return }
                self.ejectFolder(folder.drive, reason: reason)
            }
        }
        folders.append(folder)
        folder.start()
        if (showErrors) {
            if case .floppy = drive {
                RecentFiles.shared.note(url, kind: .floppy)
            } else {
                RecentFiles.shared.note(url, kind: .hardDisk)
            }
            if (!folder.notes.isEmpty) {
                Self.showLines("Some files in \(url.lastPathComponent) aren't on \(drive.name) as they are on the Mac", folder.notes)
            }
        }
        if (Self.debugEnabled) {
            print("DiskDrivesModel: \(drive.name) = \(name)")
        }
        return true
    }

    /// Ejects the folder in a drive, after copying the TI's last changes to it; false when there's
    /// none. `reason` says why the disk isn't the folder's any more. What can't be copied can be
    /// saved as a disk image.
    @discardableResult
    private func ejectFolder(_ drive: FolderDisk.Drive, reason: String? = nil) -> Bool {
        guard let position = folders.firstIndex(where: { $0.drive == drive }) else { return false }
        let folder = folders.remove(at: position)
        let hfdc = self.hfdc
        TMS9900CPU.shared.synchronized {
            switch (drive) {
            case .floppy(let index): hfdc.ejectFloppy(index)
            case .hardDisk(let index): hfdc.ejectHardDisk(index)
            }
        }
        switch (drive) {
        case .floppy(let index):
            floppyURLs[index] = nil
            floppyNames[index] = nil
            UserDefaults.standard.removeObject(forKey: Self.floppyBookmarkKey(index))
        case .hardDisk(let index):
            hardDiskURLs[index] = nil
            hardDiskNames[index] = nil
            UserDefaults.standard.removeObject(forKey: Self.hardDiskBookmarkKey(index))
        }
        let problem = folder.finish()
        if let reason = reason ?? problem {
            offerImage(of: folder, reason: reason)
        }
        folder.discard()
        folder.url.stopAccessingSecurityScopedResource()
        return true
    }

    /// When the app quits: the drives keep their bookmarks for the next launch.
    private func finishFolders() {
        let keys = (0..<MyarcHFDC.floppyCount).map(Self.floppyBookmarkKey) + (0..<MyarcHFDC.hardDiskCount).map(Self.hardDiskBookmarkKey)
        let bookmarks = keys.map { UserDefaults.standard.data(forKey: $0) }
        folders.map(\.drive).forEach { ejectFolder($0) }
        zip(keys, bookmarks).forEach { UserDefaults.standard.set($1, forKey: $0) }
    }

    /// Makes the floppies again for another disk controller, which may read other sizes.
    func rebuildFolderFloppies() {
        for folder in folders {
            guard case .floppy(let index) = folder.drive else { continue }
            let url = Self.ownGrant(folder.url)
            _ = url.startAccessingSecurityScopedResource()
            ejectFloppy(index)
            if (index < DiskController.saved.floppyDriveCount) {
                insertFolder(url, in: .floppy(index), showErrors: true)
            }
            url.stopAccessingSecurityScopedResource()
        }
    }

    /// The folder doesn't have what's on the disk: offers to keep the disk as an image file. Under
    /// automation it's kept in Application Support.
    private func offerImage(of folder: FolderDisk, reason: String) {
        let fileExtension = folder.imageURL == nil ? "dsk" : "chd"
        let fileName = "\(folder.url.lastPathComponent).\(fileExtension)"
        do {
            if (Automation.isEnabled) {
                let directory = try FileManager.default.url(for: .applicationSupportDirectory, in: .userDomainMask, appropriateFor: nil, create: true)
                    .appendingPathComponent("Folder Disks")
                try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
                let file = directory.appendingPathComponent(FolderDiskFiles.uniqueMacName(fileName, in: directory))
                try folder.saveImage(to: file)
                Automation.report("\(folder.url.lastPathComponent) was ejected from \(folder.drive.name): \(reason) The disk is in \(file.path)")
                return
            }
            while (true) {
                let alert = NSAlert()
                alert.alertStyle = .warning
                alert.messageText = "\(folder.url.lastPathComponent) was ejected from \(folder.drive.name)."
                alert.informativeText = "\(reason) The disk's last changes weren't copied to the folder, which was left as it is. You can keep the disk as an image file."
                alert.addButton(withTitle: "Save as Disk Image…")
                alert.addButton(withTitle: "Discard").hasDestructiveAction = true
                guard alert.runModal() == .alertFirstButtonReturn else { return }
                let panel = NSSavePanel()
                panel.nameFieldStringValue = fileName
                panel.allowedContentTypes = [UTType(filenameExtension: fileExtension)].compactMap { $0 }
                // Cancel goes back to the question
                if (panel.runModal() == .OK), let file = panel.url {
                    try folder.saveImage(to: file)
                    return
                }
            }
        } catch {
            Self.showError("Unable to save the disk image", error.localizedDescription)
        }
    }

    /// An alert with up to a dozen lines.
    private static func showLines(_ title: String, _ lines: [String]) {
        let shown = lines.prefix(12)
        showError(title, shown.joined(separator: "\n") + (lines.count > shown.count ? "\nand \(lines.count - shown.count) more" : ""))
    }
}
