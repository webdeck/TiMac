//
//  DiskCommands.swift
//  TiMac
//
//  The Disks menu: the floppy drives of the TI Disk Controller or the HFDC, and the HFDC's hard
//  disk drives.
//

import SwiftUI

struct DiskCommands: Commands {
    private let disks = DiskDrivesModel.shared
    @AppStorage(DiskController.defaultsKey) private var diskController = DiskController.saved
    @AppStorage(NouspikelIDE.enabledKey) private var ideEnabled = false
    @AppStorage(WHTSCSI.enabledKey) private var scsiEnabled = false
    @AppStorage(CF7Card.adapterKey) private var cfAdapter = ""
    private var cfAdapterFitted: Bool { CF7Card.Adapter(rawValue: cfAdapter)?.hasROM ?? false }

    var body: some Commands {
        CommandMenu("Disks") {
            Group {
                ForEach(0..<diskController.shownFloppyCount, id: \.self) { index in
                    Menu("DSK\(index + 1)") {
                        Text(disks.floppyNames[index] ?? "No disk")
                        Divider()
                        Button("Insert Disk…") {
                            disks.chooseFloppy(index)
                        }
                        Button("Insert Folder…") {
                            disks.chooseFolder(.floppy(index))
                        }
                        RecentFilesMenu(title: "Insert Recent", kind: .floppy) { url in
                            disks.insertFloppy(index, url: url, showErrors: true)
                        }
                        Button("Eject") {
                            disks.ejectFloppy(index)
                        }
                        .disabled(disks.floppyNames[index] == nil)
                        Button("Show in Finder") {
                            DiskDrivesModel.revealInFinder(disks.floppyURL(index))
                        }
                        .disabled(disks.floppyNames[index] == nil)
                    }
                }

                Divider()

                ForEach(0..<(diskController.showsHardDisks ? MyarcHFDC.hardDiskCount : 0), id: \.self) { index in
                    Menu("WDS\(index + 1)") {
                        Text(disks.hardDiskNames[index] ?? "No hard disk")
                        Divider()
                        Button("Insert Hard Disk…") {
                            disks.chooseHardDisk(index)
                        }
                        Button("Insert Folder…") {
                            disks.chooseFolder(.hardDisk(index))
                        }
                        RecentFilesMenu(title: "Insert Recent", kind: .hardDisk) { url in
                            disks.insertHardDisk(index, url: url, showErrors: true)
                        }
                        Button("Eject") {
                            disks.ejectHardDisk(index)
                        }
                        .disabled(disks.hardDiskNames[index] == nil)
                        Button("Show in Finder") {
                            DiskDrivesModel.revealInFinder(disks.hardDiskURL(index))
                        }
                        .disabled(disks.hardDiskNames[index] == nil)
                    }
                }

                if (diskController.showsHardDisks) {
                    Divider()
                }

                Button("New Floppy Image…") {
                    disks.newFloppyImage()
                }

                if (diskController.showsHardDisks) {
                    Button("New Hard Disk Image…") {
                        disks.newHardDiskImage()
                    }
                }
            }
            .disabled(diskController == .none)

            if (ideEnabled) {
                Divider()
                ForEach(0..<2, id: \.self) { index in
                    Menu("IDE \(DiskDrivesModel.ideDriveNames[index])") {
                        Text(disks.ideNames[index] ?? "No drive")
                        Divider()
                        Button("Insert IDE Drive…") {
                            disks.chooseIDE(index)
                        }
                        RecentFilesMenu(title: "Insert Recent", kind: .ide) { url in
                            disks.insertIDE(index, url: url, showErrors: true)
                        }
                        Button("Eject") {
                            disks.ejectIDE(index)
                        }
                        .disabled(disks.ideNames[index] == nil)
                        Button("Show in Finder") {
                            DiskDrivesModel.revealInFinder(disks.ideURL(index))
                        }
                        .disabled(disks.ideNames[index] == nil)
                    }
                }
                Button("New IDE Image…") {
                    disks.newIDEImage()
                }
            }
            if (scsiEnabled) {
                Divider()
                ForEach(0..<WHTSCSI.deviceCount, id: \.self) { id in
                    Menu(DiskDrivesModel.scsiTitle(id)) {
                        Text(disks.scsiNames[id] ?? "No device")
                        Divider()
                        Button("Insert Hard Disk or CD…") {
                            disks.chooseSCSI(id)
                        }
                        RecentFilesMenu(title: "Insert Recent", kind: .scsi) { url in
                            disks.insertSCSI(id, url: url, showErrors: true)
                        }
                        Button("Eject") {
                            disks.ejectSCSI(id)
                        }
                        .disabled(disks.scsiNames[id] == nil)
                        Button("Show in Finder") {
                            DiskDrivesModel.revealInFinder(disks.scsiURL(id))
                        }
                        .disabled(disks.scsiNames[id] == nil)
                    }
                }
                Button("New SCSI Image…") {
                    disks.newSCSIImage()
                }
            }
            if (cfAdapterFitted) {
                Divider()
                Menu("CF Card") {
                    Text(disks.cfName ?? "No card")
                    Divider()
                    Button("Insert CF Card…") {
                        disks.chooseCF()
                    }
                    RecentFilesMenu(title: "Insert Recent", kind: .cf) { url in
                        disks.insertCF(url: url, showErrors: true)
                    }
                    Button("Eject") {
                        disks.ejectCF()
                    }
                    .disabled(disks.cfName == nil)
                    Button("Show in Finder") {
                        DiskDrivesModel.revealInFinder(disks.cfURL)
                    }
                    .disabled(disks.cfName == nil)
                }
                Button("New CF Card Image…") {
                    disks.newCFImage()
                }
            }
        }
    }
}


/// An Open Recent submenu: the kind's recent files, newest first, then Clear Menu.
struct RecentFilesMenu: View {
    let title: String
    let kind: RecentFiles.Kind
    /// A submenu in the menu bar ignores an enclosing .disabled, so it's passed in
    var isEnabled = true
    /// Which of the files to list
    var accepts: (URL) -> Bool = { _ in true }
    let open: (URL) -> Void
    private let recents = RecentFiles.shared

    var body: some View {
        let entries = recents.entries(kind).filter { accepts(URL(fileURLWithPath: $0.path)) }
        Menu(title) {
            ForEach(entries, id: \.path) { entry in
                Button(entry.name) {
                    if let url = recents.resolve(entry, kind: kind) {
                        open(url)
                    }
                }
            }
            Divider()
            Button("Clear Menu") {
                recents.clear(kind)
            }
            .disabled(entries.isEmpty)
        }
        .disabled(!isEnabled)
    }
}

/// The same submenu for the title bar's AppKit menus.
extension RecentFiles {
    func menuItem(_ title: String, kind: Kind, enabled: Bool = true, accepts: (URL) -> Bool = { _ in true },
                  open: @escaping (URL) -> Void) -> NSMenuItem {
        let item = NSMenuItem(title: title, action: nil, keyEquivalent: "")
        item.isEnabled = enabled
        let submenu = NSMenu()
        submenu.autoenablesItems = false
        let entries = entries(kind).filter { accepts(URL(fileURLWithPath: $0.path)) }
        for entry in entries {
            submenu.addItem(ClosureMenuItem(entry.name) { [self] in
                NSApp.activate(ignoringOtherApps: true)
                if let url = resolve(entry, kind: kind) {
                    open(url)
                }
            })
        }
        submenu.addItem(.separator())
        let clear = ClosureMenuItem("Clear Menu") { [self] in clear(kind) }
        clear.isEnabled = !entries.isEmpty
        submenu.addItem(clear)
        item.submenu = submenu
        return item
    }
}


/// Drive icons with activity dots in the emulator window's title bar: DSK1-4, then WDS1-3, then
/// the IDE card's master and slave.
///
/// Each drive is dimmed with no disk, plain when idle, red while writing and green while
/// reading. The Disks menu's title can't show those colors (the menu bar draws a
/// top-level item's image in gray). Its menu lists the drives, with Insert and
/// Eject, and opens the Disk Explorer.
///
/// `AppModel`'s display link calls `refresh()` every tick; the image is redrawn only when a dot
/// or an inserted disk changes.
@MainActor
final class DiskMenuLights: NSObject, NSMenuDelegate {
    static let shared = DiskMenuLights()

    private struct DriveLights: Equatable {
        var isFloppy = true
        var isInserted = false
        var isReading = false
        var isWriting = false
    }

    // Layout, in points
    private static let iconSize = NSSize(width: 12, height: 13)
    private static let slotWidth: CGFloat = 15         // icon and space
    private static let groupGap: CGFloat = 4           // between floppies and hard disks
    private static let height: CGFloat = 16

    /// Opens the Disk Explorer window; set by the app, which has SwiftUI's openWindow.
    var openDiskExplorer: (() -> Void)? = nil

    /// The drives the controller has: DSK1-3 on the TI card, DSK1-4 and WDS1-3 otherwise
    private var lights: [DriveLights] = []
    private(set) lazy var light = TitlebarLight(toolTip: "Disk drives", delegate: self)
    private var hasImage = false

    private override init() {}

    func refresh() {
        // refreshAllModels also runs during the app's init (a restored cartridge resets the
        // system), before NSApplication exists
        guard NSApp as NSApplication? != nil else { return }
        let hfdc = MemoryBus.shared.hfdc
        let disks = DiskDrivesModel.shared
        let now = hfdc.scheduler.now
        let hold = DiskExplorerViewModel.activityHold
        let controller = DiskController.saved
        var newLights: [DriveLights] = []
        for i in 0..<controller.shownFloppyCount {
            let activity = hfdc.driveActivity[i]
            newLights.append(DriveLights(isFloppy: true, isInserted: disks.floppyNames[i] != nil,
                                         isReading: now - activity.lastRead < hold,
                                         isWriting: now - activity.lastWrite < hold))
        }
        if (controller.showsHardDisks) {
            for i in 0..<MyarcHFDC.hardDiskCount {
                let activity = hfdc.driveActivity[MyarcHFDC.floppyCount + i]
                newLights.append(DriveLights(isFloppy: false, isInserted: disks.hardDiskNames[i] != nil,
                                             isReading: now - activity.lastRead < hold,
                                             isWriting: now - activity.lastWrite < hold))
            }
        }
        let ide = MemoryBus.shared.ide
        if (ide.isEnabled) {
            for i in 0..<2 {
                let activity = ide.driveActivity[i]
                newLights.append(DriveLights(isFloppy: false, isInserted: disks.ideNames[i] != nil,
                                             isReading: ide.now - activity.lastRead < hold,
                                             isWriting: ide.now - activity.lastWrite < hold))
            }
        }
        let scsi = MemoryBus.shared.scsi
        if (scsi.isEnabled) {
            // Only the IDs in use: seven would crowd the title bar
            for id in 0..<WHTSCSI.deviceCount where disks.scsiNames[id] != nil {
                let activity = scsi.driveActivity[id]
                newLights.append(DriveLights(isFloppy: false, isInserted: true,
                                             isReading: scsi.now - activity.lastRead < hold,
                                             isWriting: scsi.now - activity.lastWrite < hold))
            }
        }
        let cf = MemoryBus.shared.cf7
        if (cf.isEnabled) {
            let activity = cf.driveActivity.pointee
            newLights.append(DriveLights(isFloppy: false, isInserted: disks.cfName != nil,
                                         isReading: cf.now - activity.lastRead < hold,
                                         isWriting: cf.now - activity.lastWrite < hold))
        }

        if (newLights != lights || !hasImage) {
            lights = newLights
            light.show(makeImage())
            hasImage = true
        }
    }

    private func makeImage() -> NSImage {
        let lights = self.lights
        let hasHardDisks = lights.contains { !$0.isFloppy }
        let width = Self.slotWidth * CGFloat(lights.count) + (hasHardDisks ? Self.groupGap : 0) - 3
        // Drawn when the title bar draws, in solid black or white to match it
        let image = NSImage(size: NSSize(width: width, height: Self.height), flipped: false) { _ in
            let isDark = NSAppearance.currentDrawing().bestMatch(from: [.aqua, .darkAqua]) == .darkAqua
            let ink: NSColor = isDark ? .white : .black
            for (i, drive) in lights.enumerated() {
                let x = Self.slotWidth * CGFloat(i) + (drive.isFloppy ? 0 : Self.groupGap)
                Self.drawDrive(drive, isFloppy: drive.isFloppy, at: x, ink: ink)
            }
            return true
        }
        image.isTemplate = false
        image.accessibilityDescription = "Disk drive activity"
        return image
    }

    /// One drive in one of four states: dimmed with no disk, plain when idle, red while writing
    /// and green while reading (a write wins when it does both).
    private static func drawDrive(_ drive: DriveLights, isFloppy: Bool, at x: CGFloat, ink: NSColor) {
        let color: NSColor
        if (drive.isWriting) {
            color = .systemRed
        } else if (drive.isReading) {
            color = .systemGreen
        } else {
            color = drive.isInserted ? ink : ink.withAlphaComponent(0.35)
        }
        color.set()
        let iconY = (height - iconSize.height) / 2
        if (isFloppy) {
            // A 5.25" floppy: jacket, hub, and head slot
            let jacket = NSRect(x: x + 0.5, y: iconY + 0.5, width: iconSize.width - 1, height: iconSize.width - 1)
            let path = NSBezierPath(rect: jacket)
            path.lineWidth = 1
            path.stroke()
            let center = NSPoint(x: jacket.midX, y: jacket.midY + 1.5)
            NSBezierPath(ovalIn: NSRect(x: center.x - 2, y: center.y - 2, width: 4, height: 4)).fill()
            NSBezierPath(roundedRect: NSRect(x: center.x - 1, y: jacket.minY + 1, width: 2, height: 3), xRadius: 1, yRadius: 1).fill()
        } else {
            // A hard drive: a case with a platter
            let body = NSRect(x: x + 0.5, y: iconY + 2.5, width: iconSize.width - 1, height: iconSize.height - 5)
            let path = NSBezierPath(roundedRect: body, xRadius: 1.5, yRadius: 1.5)
            path.lineWidth = 1
            path.stroke()
            NSBezierPath(rect: NSRect(x: body.minX + 2, y: body.midY - 0.5, width: body.width - 4, height: 1)).fill()
        }
    }


    // MARK: Menu

    /// Rebuilt each time it opens, from the drives' current disks.
    func menuNeedsUpdate(_ menu: NSMenu) {
        menu.removeAllItems()
        let disks = DiskDrivesModel.shared
        let controller = DiskController.saved
        for index in 0..<controller.shownFloppyCount {
            menu.addItem(driveItem("DSK\(index + 1)", media: disks.floppyNames[index], enabled: index < controller.floppyDriveCount,
                                   insertTitle: "Insert Disk…", insert: { disks.chooseFloppy(index) },
                                   insertFolder: { disks.chooseFolder(.floppy(index)) },
                                   recent: RecentFiles.shared.menuItem("Insert Recent", kind: .floppy, enabled: index < controller.floppyDriveCount) {
                                       disks.insertFloppy(index, url: $0, showErrors: true)
                                   },
                                   eject: { disks.ejectFloppy(index) },
                                   reveal: { DiskDrivesModel.revealInFinder(disks.floppyURL(index)) }))
        }
        for index in 0..<(controller.showsHardDisks ? MyarcHFDC.hardDiskCount : 0) {
            if (index == 0) {
                menu.addItem(.separator())
            }
            menu.addItem(driveItem("WDS\(index + 1)", media: disks.hardDiskNames[index], enabled: controller.hasHardDisks,
                                   insertTitle: "Insert Hard Disk…", insert: { disks.chooseHardDisk(index) },
                                   insertFolder: { disks.chooseFolder(.hardDisk(index)) },
                                   recent: RecentFiles.shared.menuItem("Insert Recent", kind: .hardDisk, enabled: controller.hasHardDisks) {
                                       disks.insertHardDisk(index, url: $0, showErrors: true)
                                   },
                                   eject: { disks.ejectHardDisk(index) },
                                   reveal: { DiskDrivesModel.revealInFinder(disks.hardDiskURL(index)) }))
        }
        if (MemoryBus.shared.ide.isEnabled) {
            menu.addItem(.separator())
            for index in 0..<2 {
                menu.addItem(driveItem("IDE \(DiskDrivesModel.ideDriveNames[index])", media: disks.ideNames[index], enabled: true,
                                       insertTitle: "Insert IDE Drive…", insert: { disks.chooseIDE(index) },
                                       recent: RecentFiles.shared.menuItem("Insert Recent", kind: .ide) {
                                           disks.insertIDE(index, url: $0, showErrors: true)
                                       },
                                       eject: { disks.ejectIDE(index) },
                                       reveal: { DiskDrivesModel.revealInFinder(disks.ideURL(index)) }))
            }
        }
        if (MemoryBus.shared.scsi.isEnabled) {
            menu.addItem(.separator())
            for id in 0..<WHTSCSI.deviceCount {
                menu.addItem(driveItem(DiskDrivesModel.scsiTitle(id), media: disks.scsiNames[id], enabled: true,
                                       insertTitle: "Insert Hard Disk or CD…", insert: { disks.chooseSCSI(id) },
                                       recent: RecentFiles.shared.menuItem("Insert Recent", kind: .scsi) {
                                           disks.insertSCSI(id, url: $0, showErrors: true)
                                       },
                                       eject: { disks.ejectSCSI(id) },
                                       reveal: { DiskDrivesModel.revealInFinder(disks.scsiURL(id)) }))
            }
        }
        if (MemoryBus.shared.cf7.isEnabled) {
            menu.addItem(.separator())
            menu.addItem(driveItem("CF Card", media: disks.cfName, enabled: true,
                                   insertTitle: "Insert CF Card…", insert: { disks.chooseCF() },
                                   recent: RecentFiles.shared.menuItem("Insert Recent", kind: .cf) {
                                       disks.insertCF(url: $0, showErrors: true)
                                   },
                                   eject: { disks.ejectCF() },
                                   reveal: { DiskDrivesModel.revealInFinder(disks.cfURL) }))
        }
        menu.addItem(.separator())
        menu.addItem(ClosureMenuItem("Show Disk Explorer") { [weak self] in
            NSApp.activate(ignoringOtherApps: true)
            self?.openDiskExplorer?()
        })
    }

    private func driveItem(_ name: String, media: String?, enabled: Bool, insertTitle: String,
                           insert: @escaping () -> Void, insertFolder: (() -> Void)? = nil, recent: NSMenuItem, eject: @escaping () -> Void,
                           reveal: @escaping () -> Void) -> NSMenuItem {
        let item = NSMenuItem(title: "\(name): \(media ?? "Empty")", action: nil, keyEquivalent: "")
        let submenu = NSMenu()
        submenu.autoenablesItems = false
        let insertItem = ClosureMenuItem(insertTitle) {
            NSApp.activate(ignoringOtherApps: true)
            insert()
        }
        insertItem.isEnabled = enabled
        submenu.addItem(insertItem)
        if let insertFolder = insertFolder {
            let folderItem = ClosureMenuItem("Insert Folder…") {
                NSApp.activate(ignoringOtherApps: true)
                insertFolder()
            }
            folderItem.isEnabled = enabled
            submenu.addItem(folderItem)
        }
        submenu.addItem(recent)
        let ejectItem = ClosureMenuItem("Eject", eject)
        ejectItem.isEnabled = enabled && media != nil
        submenu.addItem(ejectItem)
        let revealItem = ClosureMenuItem("Show in Finder") {
            NSApp.activate(ignoringOtherApps: true)
            reveal()
        }
        revealItem.isEnabled = media != nil
        submenu.addItem(revealItem)
        item.submenu = submenu
        return item
    }
}


/// TIPI traffic in the emulator window's title bar, after the disk lights: an up arrow for bytes the TI
/// sends to the Pi and a down arrow for bytes it takes from the Pi. Like the disk icons, an
/// arrow is red while sending and green while receiving (for 250 ms after a byte), plain
/// while connected, and dimmed while the WebSocket isn't connected. Hidden while the TIPI is off.
@MainActor
final class TIPIMenuLight: NSObject, NSMenuDelegate {
    static let shared = TIPIMenuLight()

    private struct Lights: Equatable {
        var isEnabled = false
        var isConnected = false
        var isSending = false
        var isReceiving = false
    }

    private static let hold: UInt64 = 250_000_000     // nanoseconds, as DiskExplorerViewModel.activityHold
    private static let size = NSSize(width: 13, height: 16)

    private var lights = Lights()
    private(set) lazy var light = TitlebarLight(toolTip: "TIPI", delegate: self)
    private var hasImage = false

    private override init() {}

    private var tipi: TIPIDSR? {
        return MemoryBus.shared.getDSRfor(cruAddress: TIPIDSR.cruAddress) as? TIPIDSR
    }

    func refresh() {
        guard NSApp as NSApplication? != nil else { return }
        var newLights = Lights()
        if let tipi = tipi {
            let now = DispatchTime.now().uptimeNanoseconds
            newLights.isEnabled = true
            newLights.isConnected = tipi.isConnected
            newLights.isSending = now &- tipi.lastSendTime < Self.hold
            newLights.isReceiving = now &- tipi.lastReceiveTime < Self.hold
        }

        if (newLights != lights || !hasImage) {
            lights = newLights
            light.show(makeImage(), isHidden: !newLights.isEnabled)
            hasImage = true
        }
    }

    private func makeImage() -> NSImage {
        let lights = self.lights
        let image = NSImage(size: Self.size, flipped: false) { _ in
            let isDark = NSAppearance.currentDrawing().bestMatch(from: [.aqua, .darkAqua]) == .darkAqua
            let ink: NSColor = isDark ? .white : .black
            let idle = lights.isConnected ? ink : ink.withAlphaComponent(0.35)
            Self.drawArrow(up: true, at: 0.5, color: lights.isSending ? .systemRed : idle)
            Self.drawArrow(up: false, at: 7, color: lights.isReceiving ? .systemGreen : idle)
            return true
        }
        image.isTemplate = false
        image.accessibilityDescription = "TIPI activity"
        return image
    }

    /// A 5.5-point-wide arrow, 12 points tall, pointing up or down.
    private static func drawArrow(up: Bool, at x: CGFloat, color: NSColor) {
        color.set()
        let width: CGFloat = 5.5
        let bottom: CGFloat = 2, top: CGFloat = 14, headLength: CGFloat = 4
        let midX = x + width / 2
        let shaft = up ? NSRect(x: midX - 0.75, y: bottom, width: 1.5, height: top - bottom - headLength)
                       : NSRect(x: midX - 0.75, y: bottom + headLength, width: 1.5, height: top - bottom - headLength)
        NSBezierPath(rect: shaft).fill()
        let head = NSBezierPath()
        if (up) {
            head.move(to: NSPoint(x: x, y: top - headLength))
            head.line(to: NSPoint(x: midX, y: top))
            head.line(to: NSPoint(x: x + width, y: top - headLength))
        } else {
            head.move(to: NSPoint(x: x, y: bottom + headLength))
            head.line(to: NSPoint(x: midX, y: bottom))
            head.line(to: NSPoint(x: x + width, y: bottom + headLength))
        }
        head.close()
        head.fill()
    }

    // MARK: Menu

    /// The connection state and address, rebuilt each time it opens.
    func menuNeedsUpdate(_ menu: NSMenu) {
        menu.removeAllItems()
        let state: String
        var reason: String? = nil
        switch TIPIDSR.status {
        case .off: state = "Off"
        case .connecting: state = "Connecting…"
        case .connected: state = (tipi?.isConnected ?? false) ? "Connected" : "Not connected"
        case .failed(let why):
            state = "Not connected"
            reason = why
        }
        let stateItem = NSMenuItem(title: "TIPI: \(state)", action: nil, keyEquivalent: "")
        stateItem.isEnabled = false
        menu.addItem(stateItem)
        if let reason {
            let reasonItem = NSMenuItem(title: reason, action: nil, keyEquivalent: "")
            reasonItem.isEnabled = false
            menu.addItem(reasonItem)
        }
        let addressItem = NSMenuItem(title: TIPIDSR.tipiAddress, action: nil, keyEquivalent: "")
        addressItem.isEnabled = false
        menu.addItem(addressItem)
        menu.addItem(.separator())
        menu.addItem(ClosureMenuItem("Open TIPI Web Page") {
            if let url = SettingsModel.tipiWebPageURL() {
                NSWorkspace.shared.open(url)
            }
        })
    }
}


/// A menu item that runs a closure.
final class ClosureMenuItem: NSMenuItem {
    private let handler: () -> Void

    init(_ title: String, _ handler: @escaping () -> Void) {
        self.handler = handler
        super.init(title: title, action: #selector(run), keyEquivalent: "")
        target = self
    }

    required init(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    @objc private func run() {
        handler()
    }
}


/// A light in the emulator window's title bar: an image that pops up its menu when clicked.
/// The tape, disk and TIPI lights each own one; `TitlebarLights.attach(to:)` places them.
@MainActor
final class TitlebarLight: NSObject {
    let button = NSButton()
    let menu = NSMenu()

    init(toolTip: String, delegate: NSMenuDelegate) {
        super.init()
        button.isBordered = false
        button.imagePosition = .imageOnly
        button.toolTip = toolTip
        button.target = self
        button.action = #selector(showMenu)
        menu.delegate = delegate
    }

    /// Sets the image (and visibility), and resizes the title bar's row of lights to fit
    func show(_ image: NSImage, isHidden: Bool = false) {
        button.image = image
        button.isHidden = isHidden
        TitlebarLights.fit()
    }

    @objc private func showMenu() {
        // NSButton is flipped: just below its bottom edge
        menu.popUp(positioning: nil, at: NSPoint(x: 0, y: button.bounds.height + 4), in: button)
    }
}

/// The lights, left to right: tapes, disks (floppies, then hard disks), TIPI.
@MainActor
enum TitlebarLights {
    private static let identifier = NSUserInterfaceItemIdentifier("TitlebarLights")
    private static var rows: [(stack: NSStackView, window: NSWindow)] = []

    /// A trailing accessory takes its view's frame, which constraints don't set: as wide as the
    /// lights and as tall as the title bar, so they center beside the window buttons
    static func fit() {
        for (stack, window) in rows {
            let titlebarHeight = window.frame.height - window.contentLayoutRect.height
            stack.setFrameSize(NSSize(width: stack.fittingSize.width, height: max(titlebarHeight, stack.fittingSize.height)))
        }
    }

    static func attach(to window: NSWindow) {
        guard !window.titlebarAccessoryViewControllers.contains(where: { $0.identifier == identifier }) else { return }
        let stack = NSStackView(views: [MovieRecorder.shared.button,
                                        TapeMenuLights.shared.light.button,
                                        DiskMenuLights.shared.light.button,
                                        TIPIMenuLight.shared.light.button])
        stack.orientation = .horizontal
        stack.spacing = 8
        stack.edgeInsets = NSEdgeInsets(top: 0, left: 0, bottom: 0, right: 8)
        stack.alignment = .centerY
        stack.detachesHiddenViews = true
        let controller = NSTitlebarAccessoryViewController()
        controller.identifier = identifier
        controller.layoutAttribute = .trailing
        controller.view = stack
        rows.append((stack, window))
        fit()
        window.addTitlebarAccessoryViewController(controller)
    }
}
