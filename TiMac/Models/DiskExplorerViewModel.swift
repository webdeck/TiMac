//
//  DiskExplorerViewModel.swift
//  TiMac
//
//  The Disk Explorer: the HFDC's drives with activity lights, and a sector editor for the
//  inserted disks. Sectors can be changed only while the CPU is paused.
//

import Foundation
import Observation
import AppKit
import UniformTypeIdentifiers


/// A floppy or hard disk drive (the HFDC's; the TI Disk Controller uses DSK1-3 of them), or a
/// memory card's RAM disk drive, by its device name (a Horizon's DSK5, the Myarc card's RD).
enum DiskExplorerDrive: Hashable, Identifiable {
    case floppy(Int)
    case hardDisk(Int)
    case ramDisk(String)

    static let all: [DiskExplorerDrive] = (0..<MyarcHFDC.floppyCount).map { .floppy($0) } + (0..<MyarcHFDC.hardDiskCount).map { .hardDisk($0) }

    var id: String {
        if case .ramDisk = self { return "RAM " + name }
        return name
    }

    /// Whether the fitted disk controller has this drive: the TI card has only DSK1-3
    func isShown(for controller: DiskController) -> Bool {
        switch (self) {
        case .floppy(let index): return index < controller.shownFloppyCount
        case .hardDisk: return controller.showsHardDisks
        case .ramDisk: return true
        }
    }

    var name: String {
        switch (self) {
        case .floppy(let index): return "DSK\(index + 1)"
        case .hardDisk(let index): return "WDS\(index + 1)"
        case .ramDisk(let name): return name
        }
    }
}


/// A RAM disk on a memory card: a Horizon drive's sectors are its RAM from `offset`, 256 bytes
/// each; the Myarc card places each one itself (`offset` unused).
struct RAMDiskDrive: Equatable {
    enum Card: String { case horizon = "Horizon RAMdisk", myarc = "Myarc RAM disk", corcomp = "CorComp Memory Plus", ide = "IDE card", scsi = "SCSI card", cf = "CompactFlash card" }
    var card: Card
    var name: String
    /// Its sectors are a drive image's: no tracks, subdirectories, and no export of the whole disk
    var isHardDisk: Bool { return card == .ide || card == .scsi }
    /// Where it starts; a CF card's volume number, a SCSI disk's ID
    var offset: Int
    var sectorCount: Int
    var volumeName: String
    /// An IDE card volume (IDE1-IDE8), its lights and image file
    var ideVolume: NouspikelIDE.Volume? = nil
    var isReading = false
    var isWriting = false

    /// A sector, read from the card (CPU lock held)
    func readSector(_ sector: Int) -> [UInt8]? {
        guard sector >= 0, sector < sectorCount else { return nil }
        switch card {
        case .horizon: return MemoryBus.shared.horizon.readSector(at: offset + sector * 256)
        case .myarc: return MemoryBus.shared.myarcMemory.readRDSector(sector)
        case .corcomp: return MemoryBus.shared.corcompMemory.readRDSector(sector)
        case .ide: return ideVolume.flatMap { MemoryBus.shared.ide.readSector($0, sector) }
        case .scsi: return MemoryBus.shared.scsi.readSector(offset, sector)
        case .cf: return MemoryBus.shared.cf7.readSector(volume: offset, sector)
        }
    }

    /// Writes a sector to the card (CPU lock held)
    func writeSector(_ sector: Int, _ data: [UInt8]) -> Bool {
        guard sector >= 0, sector < sectorCount else { return false }
        switch card {
        case .horizon: return MemoryBus.shared.horizon.writeSector(at: offset + sector * 256, data)
        case .myarc: return MemoryBus.shared.myarcMemory.writeRDSector(sector, data)
        case .corcomp: return MemoryBus.shared.corcompMemory.writeRDSector(sector, data)
        case .ide: return ideVolume.map { MemoryBus.shared.ide.writeSector($0, sector, data) } ?? false
        case .scsi: return MemoryBus.shared.scsi.writeSector(offset, sector, data)
        case .cf: return MemoryBus.shared.cf7.writeSector(volume: offset, sector, data)
        }
    }

    /// The memory cards' RAM disks, and the CF card with one of its volumes (CPU lock held)
    static func all(cfVolume: Int) -> [RAMDiskDrive] {
        let bus = MemoryBus.shared
        var drives = bus.horizon.drives.map {
            RAMDiskDrive(card: .horizon, name: "DSK\($0.letter)" + ($0.isPhoenix ? " (Phoenix)" : ""), offset: $0.offset, sectorCount: $0.sectorCount, volumeName: $0.volumeName)
        }
        if let rd = bus.myarcMemory.ramDisk {
            drives.append(RAMDiskDrive(card: .myarc, name: "RD", offset: 0, sectorCount: rd.sectorCount, volumeName: rd.volumeName))
        }
        if let rd = bus.corcompMemory.ramDisk {
            drives.append(RAMDiskDrive(card: .corcomp, name: "DSKR", offset: 0, sectorCount: rd.sectorCount, volumeName: rd.volumeName))
        }
        let ide = bus.ide
        if (ide.isEnabled) {
            for volume in ide.volumes {
                let vib = ide.readSector(volume, 0) ?? []
                let name = IDEVolumeFormat.isVolume(vib: vib)
                    ? String(decoding: vib[0..<10], as: UTF8.self).trimmingCharacters(in: .whitespaces) : "not a TI volume"
                let activity = ide.driveActivity[volume.drive]
                drives.append(RAMDiskDrive(card: .ide, name: "IDE\(volume.number)", offset: volume.start,
                                           sectorCount: volume.count * 2, volumeName: name, ideVolume: volume,
                                           isReading: ide.now - activity.lastRead < DiskExplorerViewModel.activityHold,
                                           isWriting: ide.now - activity.lastWrite < DiskExplorerViewModel.activityHold))
            }
        }
        let scsi = bus.scsi
        if (scsi.isEnabled) {
            for case let disk as SCSIDisk in scsi.devices {
                let vib = scsi.readSector(disk.id, 0) ?? []
                let name = IDEVolumeFormat.isVolume(vib: vib)
                    ? String(decoding: vib[0..<10], as: UTF8.self).trimmingCharacters(in: .whitespaces) : "not a TI volume"
                let activity = scsi.driveActivity[disk.id]
                drives.append(RAMDiskDrive(card: .scsi, name: "SCS\(disk.id + 1)", offset: disk.id,
                                           sectorCount: disk.image.sectorCount * 2, volumeName: name,
                                           isReading: scsi.now - activity.lastRead < DiskExplorerViewModel.activityHold,
                                           isWriting: scsi.now - activity.lastWrite < DiskExplorerViewModel.activityHold))
            }
        }
        let cf = bus.cf7
        if (cf.isEnabled) {
            let activity = cf.driveActivity.pointee
            drives.append(RAMDiskDrive(card: .cf, name: "CF", offset: cfVolume,
                                       sectorCount: cfVolume <= cf.volumeCount ? CF7VolumeFormat.sectorsPerVolume : 0,
                                       volumeName: cf.volumeName(cfVolume) ?? "not a TI volume",
                                       isReading: cf.now - activity.lastRead < DiskExplorerViewModel.activityHold,
                                       isWriting: cf.now - activity.lastWrite < DiskExplorerViewModel.activityHold))
        }
        return drives
    }

    /// Changes when any card's RAM disk may have changed (CPU lock held)
    static var changeCount: Int {
        MemoryBus.shared.horizon.changeCount &+ MemoryBus.shared.myarcMemory.changeCount &+ MemoryBus.shared.corcompMemory.changeCount
            &+ MemoryBus.shared.ide.diskWriteCount &+ MemoryBus.shared.scsi.diskWriteCount &+ MemoryBus.shared.cf7.diskWriteCount
    }
}


/// The state of one drive's lights and head.
struct DriveStatus: Equatable {
    var isReading = false
    var isWriting = false
    var mediaName: String? = nil
    var cylinder = 0
    var head = 0
    /// Sector ID of the last read or write; -1 before the first
    var sector = -1
}


/// The Disk Explorer's tabs.
enum DiskExplorerTab: String, CaseIterable, Identifiable {
    case catalog = "Catalog"
    case sectors = "Sectors"
    case track = "Track"
    case log = "Log"
    /// The IDE card's CRU bits, SRAM mapping and ATA task files; shown while the card is on
    case ide = "IDE"
    /// The IDE card's clock chip; shown while the card is on
    case clock = "Clock"
    /// The SCSI card's CRU bits, controller and devices; shown while the card is on
    case scsi = "SCSI"

    var id: String { return rawValue }

    /// The tabs the picker shows: a card's own only while it is on.
    static func shown(ideEnabled: Bool, scsiEnabled: Bool) -> [DiskExplorerTab] {
        return [.catalog, .sectors, .track, .log] + (ideEnabled ? [.ide, .clock] : []) + (scsiEnabled ? [.scsi] : [])
    }
}


/// A file in the catalog, with where it is on the disk.
struct CatalogFileRow: Identifiable, Equatable {
    let id: Int
    /// Directory path on a hard disk ("" for the root)
    let directory: String
    let file: TIDiskFile
    /// What the file holds, from its data ("TI BASIC", "E/A 5 at >A000", "E/A 3 object"…)
    var kind: String = ""
    /// A hard disk subdirectory, listed before the files (`file` then names it, at its DDR)
    var subdirectory: TIDiskDirectory? = nil

    var isDirectory: Bool { return subdirectory != nil }

    /// The data chain as sector ranges ("34-39, 52")
    var chainText: String {
        var parts: [String] = []
        var start = -1, last = -1
        for sector in file.dataSectors {
            if (sector == last + 1 && start >= 0) {
                last = sector
                continue
            }
            if (start >= 0) {
                parts.append(start == last ? "\(start)" : "\(start)-\(last)")
            }
            start = sector
            last = sector
        }
        if (start >= 0) {
            parts.append(start == last ? "\(start)" : "\(start)-\(last)")
        }
        return parts.joined(separator: ", ")
    }
}


/// A catalog file decoded for the contents sheet, and the archived files opened from it.
struct ViewedFile: Identifiable, Equatable {
    struct Page: Equatable {
        let name: String
        let contents: TIFileContents
    }

    let id = UUID()
    /// The catalog file, then each archived file opened inside the one before
    var pages: [Page]

    init(name: String, contents: TIFileContents) {
        pages = [Page(name: name, contents: contents)]
    }

    /// The file shown
    var name: String { return pages[pages.count - 1].name }
    var contents: TIFileContents { return pages[pages.count - 1].contents }
}


/// One line of the raw track dump, with which bytes are address marks.
struct RawTrackRow: Identifiable, Equatable {
    let id: Int
    let bytes: [UInt8]
    let marks: [Bool]
}


/// One line of a sector dump.
struct SectorRow: Identifiable, Equatable {
    let id: Int
    let offset: String
    let hex: String
    let ascii: String
}


@MainActor
@Observable
final class DiskExplorerViewModel: RefreshableViewModel, HexEditable {
    /// Lights stay on this long after an access, in emulated time
    nonisolated static let activityHold: EmuTime = .msec(250)

    private(set) var statuses: [DriveStatus] = Array(repeating: DriveStatus(), count: DiskExplorerDrive.all.count)
    private(set) var isRunning = false

    var selectedDrive: DiskExplorerDrive = .floppy(0) {
        didSet {
            if (!isRefreshing && oldValue != selectedDrive) {
                sectorHistory = []
                update(\.canGoBack, to: false)
                sector = 0
                update(\.catalogPath, to: [])
                loadDisk()
            }
        }
    }

    var sector: Int = 0 {
        didSet {
            if (!isRefreshing && oldValue != sector) {
                loadSector()
            }
        }
    }

    private static let tabKey = "DiskExplorerTab"

    /// Catalog at first, then the tab last shown, across launches
    var tab: DiskExplorerTab = UserDefaults.standard.string(forKey: tabKey).flatMap(DiskExplorerTab.init(rawValue:)) ?? .catalog {
        didSet {
            UserDefaults.standard.set(tab.rawValue, forKey: Self.tabKey)
            if (oldValue != tab && tab == .track) {
                loadTrack()
            } else if (oldValue != tab && tab == .log) {
                loadLog()
            }
        }
    }

    private(set) var sectorCount = 0
    private(set) var diskDescription = ""
    private(set) var rows: [SectorRow] = []
    private(set) var message = ""
    @ObservationIgnored let hexEdit = HexEditState()
    /// Bytes selected in the Sectors tab, by position on the disk (sector × 256 + offset)
    var selection: Range<Int>? = nil
    /// The directory the catalog shows, as names from the root (empty for the root); files are
    /// imported into it
    private(set) var catalogPath: [String] = []
    /// Every row of the catalog: each directory's subdirectories and files, by path
    private var allCatalogRows: [CatalogFileRow] = []
    /// Whether the selected disk has a file system to import into
    private(set) var canImportFiles = false
    /// A UCSD p-System volume: its files can be viewed, not changed or exported as TIFILES
    private(set) var catalogIsPSystem = false
    /// Whether a directory can be made in the shown one: any hard disk directory; on a floppy, the
    /// root while it has fewer than three (Myarc HFDC)
    private(set) var canCreateDirectory = false
    /// The last import's or change's result, shown under the catalog
    private(set) var catalogMessage = ""
    private(set) var catalog = ""

    /// What the shown sector holds, decoded into fields
    private(set) var sectorDescription = TISectorDescription()
    /// The field index of each byte (-1 for none)
    private(set) var fieldOfByte: [Int] = []
    /// The field selected in the details or the dump
    var selectedSectorField: Int? = nil
    /// The field under the pointer, in the details or the dump
    var hoveredSectorField: Int? = nil
    /// The dump row being edited (CPU paused only)
    var editingRow: Int? = nil
    private(set) var canGoBack = false
    /// Sectors left by following links, for Back
    @ObservationIgnored private var sectorHistory: [Int] = []
    /// The selected disk's file system map, from its catalog
    @ObservationIgnored private var diskMap: TIDiskMap? = nil
    /// The sector whose bytes are shown, so a reload of it keeps the selected field
    @ObservationIgnored private var loadedSector = -1

    // MARK: Track tab

    /// Physical cylinder and head shown in the Track tab
    var trackCylinder = 0 {
        didSet {
            if (!isRefreshing && oldValue != trackCylinder) {
                loadTrack()
            }
        }
    }
    var trackHead = 0 {
        didSet {
            if (!isRefreshing && oldValue != trackHead) {
                loadTrack()
            }
        }
    }
    /// The Track tab moves with the drive's head
    var followsHead = true {
        didSet {
            if (followsHead && !oldValue) {
                followHead()
            }
        }
    }
    private(set) var trackCylinderCount = 0
    private(set) var trackHeadCount = 0
    private(set) var trackDump: FloppyTrackDump? = nil
    private(set) var trackMessage = ""
    var selectedFieldID: Int? = nil {
        didSet {
            if (oldValue != selectedFieldID) {
                updateFieldRows()
            }
        }
    }
    /// The field whose ID the controller read or wrote last
    private(set) var activeFieldID: Int? = nil
    private(set) var fieldRows: [SectorRow] = []
    /// Show the whole track's bytes instead of the selected field's data
    var trackShowsRaw = false {
        didSet {
            if (oldValue != trackShowsRaw) {
                updateRawRows()
            }
        }
    }
    private(set) var rawRows: [RawTrackRow] = []
    /// The Track tab's bytes for Find (read only)
    @ObservationIgnored private(set) lazy var trackHex = TrackHexDump(model: self)
    /// Find in the Catalog and Log tabs
    @ObservationIgnored let catalogFinder = TextFinder()
    @ObservationIgnored let logFinder = TextFinder()

    // MARK: Catalog tab

    private(set) var catalogHeader = ""
    /// Why the TI Disk Controller can't read the selected disk, while it's the controller; or ""
    private(set) var floppyWarning = ""
    /// Why the TI Disk Controller couldn't read the selected disk, found when its catalog is read
    @ObservationIgnored private var selectedDiskProblems: [String] = []
    private(set) var catalogFiles: [CatalogFileRow] = []
    /// The file shown in the contents sheet
    var viewedFile: ViewedFile? = nil
    private(set) var catalogIsHardDisk = false
    /// Whether the catalog has directories to browse (hard disks, and floppies with Myarc HFDC directories)
    private(set) var catalogHasDirectories = false

    // MARK: Log tab

    private(set) var logEntries: [DiskCommandLog.Entry] = []
    /// Show only the selected drive's commands
    var logSelectedDriveOnly = false {
        didSet {
            if (oldValue != logSelectedDriveOnly) {
                loadLog()
            }
        }
    }
    @ObservationIgnored private var logVersion = -1

    @ObservationIgnored private var bytes: [UInt8] = []
    @ObservationIgnored private var layout: FloppySectorLayout? = nil
    @ObservationIgnored private var loadedMedia: String? = nil
    /// MyarcHFDC's counts for the selected drive, as last seen
    @ObservationIgnored private var insertCount = 0
    @ObservationIgnored private var folderChangeCount = 0
    @ObservationIgnored private var isRefreshing = false
    /// The selected drive's last write when its catalog was read
    @ObservationIgnored private var catalogWriteTime: EmuTime = -.infinity
    /// The selected drive's last read or write that the sector display followed
    @ObservationIgnored private var followedTransferTime: EmuTime = -.infinity
    @ObservationIgnored private var needsSectorReload = false
    /// The selected drive's last write when its track was decoded
    @ObservationIgnored private var trackWriteTime: EmuTime = -.infinity
    @ObservationIgnored private var hardDiskGeometry: (cylinders: Int, heads: Int, sectors: Int)? = nil
    @ObservationIgnored private var hfdc: MyarcHFDC { return MemoryBus.shared.hfdc }
    /// The memory cards' RAM disks, read on each refresh
    private(set) var ramDrives: [RAMDiskDrive] = []
    /// The cards' change count when last seen, and whether a change waits for it to settle
    @ObservationIgnored private var ramChangeCount = 0
    @ObservationIgnored private var ramChangePending = false

    private func ramDrive(_ name: String) -> RAMDiskDrive? {
        return ramDrives.first { $0.name == name }
    }

    // MARK: CF card volumes

    /// The CF card's volume the CF drive shows, from 1
    private(set) var cfVolume = 1
    private(set) var cfVolumeCount = 0
    /// The card's formatted volumes, for the pop-up, and the DSK drives they're mounted in
    private(set) var cfVolumes: [CFVolumeItem] = []
    /// shortcut: the pop-up names only the first 500 volumes; the number field reaches the rest
    private static let maxNamedVolumes = 500

    struct CFVolumeItem: Equatable, Identifiable {
        var number: Int
        var name: String
        var drives: [Int]
        var id: Int { number }
        var title: String {
            "\(number)  \(name)" + (drives.isEmpty ? "" : " (" + drives.map { "DSK\($0)" }.joined(separator: ", ") + ")")
        }
    }

    var isCFSelected: Bool {
        if case .ramDisk(let name) = selectedDrive { return ramDrive(name)?.card == .cf }
        return false
    }

    func selectCFVolume(_ number: Int) {
        let volume = min(max(1, number), max(1, cfVolumeCount))
        guard volume != cfVolume else { return }
        cfVolume = volume
        ramDrives = TMS9900CPU.shared.synchronized { RAMDiskDrive.all(cfVolume: volume) }
        guard isCFSelected else { return }
        sectorHistory = []
        update(\.canGoBack, to: false)
        update(\.catalogPath, to: [])
        isRefreshing = true
        sector = 0
        isRefreshing = false
        loadDisk()
    }

    private func readCFVolumes() {
        let cpu = TMS9900CPU.shared
        let card = MemoryBus.shared.cf7
        let mounts = cpu.synchronized { card.mounts }
        var items: [CFVolumeItem] = []
        for number in 0..<min(cfVolumeCount, Self.maxNamedVolumes) {
            let drives = (0..<mounts.count).filter { mounts[$0] == number + 1 }.map { $0 + 1 }
            // One volume at a time, so a running CPU is held up only briefly
            if let name = cpu.synchronized({ card.volumeName(number + 1) }) {
                items.append(CFVolumeItem(number: number + 1, name: name, drives: drives))
            }
        }
        update(\.cfVolumes, to: items)
    }

    /// Replaces the volume shown with a floppy image the user picks.
    func chooseDiskForCFVolume() {
        guard !NSApp.isShowingModal else { return }
        let number = cfVolume
        guard !TMS9900CPU.shared.isRunning else {
            Self.showProblem("Pause the CPU to change the card.", "The card is only changed while the emulated computer is paused, so a running program doesn't see it change under it.")
            return
        }
        let panel = NSOpenPanel()
        panel.title = "Load Disk into Volume \(number)"
        panel.prompt = "Load"
        panel.allowedContentTypes = DiskImageFormats.floppyExtensions.compactMap { UTType(filenameExtension: $0) }
        panel.allowsMultipleSelection = false
        panel.canChooseDirectories = false
        guard let url = Automation.run(panel).first else { return }
        if let name = TMS9900CPU.shared.synchronized({ MemoryBus.shared.cf7.volumeName(number) }), !Automation.isEnabled {
            let alert = NSAlert()
            alert.alertStyle = .warning
            alert.messageText = "Replace volume \(number), \(name.isEmpty ? "(no name)" : name)?"
            alert.informativeText = "Everything in the volume is replaced with \(url.lastPathComponent). This can't be undone."
            alert.addButton(withTitle: "Replace")
            alert.addButton(withTitle: "Cancel")
            guard alert.runModal() == .alertFirstButtonReturn else { return }
        }
        if let problem = DiskDrivesModel.loadCFVolume(number, from: url) {
            Self.showProblem("Unable to load the disk into volume \(number)", problem)
            return
        }
        loadDisk()
    }

    func refresh() {
        hexEdit.expireUndo()   // the history ends when the program runs
        // The controller changed to one without the selected drive
        if (!selectedDrive.isShown(for: DiskController.saved)) {
            selectedDrive = .floppy(0)
        }

        isRefreshing = true
        defer { isRefreshing = false }

        let cpu = TMS9900CPU.shared
        update(\.isRunning, to: cpu.isRunning)
        let controller = DiskController.saved
        let warning = selectedDiskProblems.isEmpty ? ""
            : "The \(controller.title) can't read this disk: " + FloppyCompatibility.sentence(selectedDiskProblems)
                + " " + controller.floppyLimits
        update(\.floppyWarning, to: warning)
        if (cpu.isRunning && editingRow != nil) {
            editingRow = nil
        }

        let now = hfdc.scheduler.now
        let disks = DiskDrivesModel.shared
        var newStatuses = statuses
        for (i, drive) in DiskExplorerDrive.all.enumerated() {
            let activity = hfdc.driveActivity[i]
            let mediaName: String?
            switch (drive) {
            case .floppy(let index):
                mediaName = disks.floppyNames[index]
            case .hardDisk(let index):
                mediaName = disks.hardDiskNames[index]
            case .ramDisk:
                mediaName = nil   // not in `all`
            }
            newStatuses[i] = DriveStatus(isReading: now - activity.lastRead < Self.activityHold,
                                         isWriting: now - activity.lastWrite < Self.activityHold,
                                         mediaName: mediaName,
                                         cylinder: activity.cylinder, head: activity.head, sector: activity.sector)
        }
        update(\.statuses, to: newStatuses)
        let shownCFVolume = cfVolume
        let (volumes, volume, drives, changes) = TMS9900CPU.shared.synchronized { () -> (Int, Int, [RAMDiskDrive], Int) in
            // A smaller card may not have the volume
            let count = MemoryBus.shared.cf7.volumeCount
            let volume = shownCFVolume <= count ? shownCFVolume : 1
            return (count, volume, RAMDiskDrive.all(cfVolume: volume), RAMDiskDrive.changeCount)
        }
        update(\.cfVolumeCount, to: volumes)
        update(\.cfVolume, to: volume)
        update(\.ramDrives, to: drives)
        if case .ramDisk(let letter) = selectedDrive {
            guard let drive = ramDrive(letter) else {
                isRefreshing = false
                selectedDrive = .floppy(0)
                return
            }
            // Repartitioned or reformatted under the same name
            if (drive.sectorCount != sectorCount) {
                isRefreshing = false
                loadDisk()
                return
            }
        }

        // A disk was inserted or ejected in the selected drive
        let media = status(of: selectedDrive).mediaName
        let counts = DiskExplorerDrive.all.firstIndex(of: selectedDrive).map { index in
            TMS9900CPU.shared.synchronized { (inserts: hfdc.insertCounts[index], changes: hfdc.folderChangeCounts[index]) }
        }
        let isReinserted = counts.map { $0.inserts != insertCount } ?? false
        insertCount = counts?.inserts ?? 0
        if (media != loadedMedia || isReinserted) {
            isRefreshing = false
            loadDisk()
            return
        }

        // A RAM drive has no activity to follow: read it again once its card stops changing
        if case .ramDisk = selectedDrive {
            isRefreshing = false
            if (changes != ramChangeCount) {
                ramChangeCount = changes
                ramChangePending = true
            } else if (ramChangePending) {
                ramChangePending = false
                loadSector()
                readCatalog()
            }
            return
        }

        guard let index = DiskExplorerDrive.all.firstIndex(of: selectedDrive) else { return }
        let activity = hfdc.driveActivity[index]
        let isQuiet = now - activity.lastAccess >= Self.activityHold
        isRefreshing = false

        // The Mac changed a folder's disk
        if let changes = counts?.changes, changes != folderChangeCount {
            folderChangeCount = changes
            needsSectorReload = true
            readCatalog()
        }

        // Show the sector the controller is reading or writing. Unsaved edits are kept.
        let transfer = max(activity.lastRead, activity.lastWrite)
        if (transfer != followedTransferTime) {
            followedTransferTime = transfer
            if let logical = logicalSector(of: activity), logical != sector {
                isRefreshing = true
                sector = logical
                isRefreshing = false
                loadSector()
            }
            // A sector being written may still be changing; read it again once it's done
            if (activity.lastWrite == transfer) {
                needsSectorReload = true
            }
        }
        if (needsSectorReload && isQuiet) {
            needsSectorReload = false
            loadSector()
        }

        // The selected disk was written: reread its catalog once the drive goes quiet, so a
        // multi-sector save is read once, after its last sector.
        if (activity.lastWrite != catalogWriteTime && isQuiet) {
            readCatalog()
        }

        if (tab == .track) {
            refreshTrack(activity, isQuiet: isQuiet)
        } else if (tab == .log) {
            loadLog(force: false)
        }
    }

    private func refreshTrack(_ activity: DriveActivity, isQuiet: Bool) {
        if (followsHead && (activity.cylinder != trackCylinder || activity.head != trackHead)) {
            followHead()
            return
        }
        if (activity.lastWrite != trackWriteTime && isQuiet) {
            loadTrack()
            return
        }
        // Point at the field of the last ID the controller read or wrote
        let active = activeField(activity)
        if (active != activeFieldID) {
            activeFieldID = active
            if (followsHead && active != nil) {
                selectedFieldID = active
            }
        }
    }

    private func activeField(_ activity: DriveActivity) -> Int? {
        guard activity.sector >= 0, activity.cylinder == trackCylinder, activity.head == trackHead else {
            return nil
        }
        return trackDump?.fields.last(where: {
            $0.cylinder == activity.idCylinder && $0.head == activity.idHead && Int($0.sector) == activity.sector
        })?.id
    }

    /// Moves the Track tab to the drive's head.
    private func followHead() {
        guard let index = DiskExplorerDrive.all.firstIndex(of: selectedDrive) else { return }
        let activity = hfdc.driveActivity[index]
        let wasRefreshing = isRefreshing
        isRefreshing = true
        trackCylinder = activity.cylinder
        trackHead = activity.head
        isRefreshing = wasRefreshing
        loadTrack()
    }

    /// Decodes the physical track shown in the Track tab.
    func loadTrack() {
        if case .ramDisk = selectedDrive {
            trackCylinderCount = 0
            trackHeadCount = 0
            trackDump = nil
            trackMessage = isCFSelected ? "A CF card's sectors have no tracks to show." : (ramDrive(selectedDrive.name)?.isHardDisk == true) ? "A hard drive's sectors have no tracks to show." : "A RAM disk has no tracks."
            selectedFieldID = nil
            updateFieldRows()
            updateRawRows()
            return
        }
        guard let driveIndex = DiskExplorerDrive.all.firstIndex(of: selectedDrive) else { return }
        let hfdc = self.hfdc
        let activity = hfdc.driveActivity[driveIndex]
        trackWriteTime = activity.lastWrite
        let cylinder = trackCylinder
        let head = trackHead
        let preferred = layout?.cellSize
        let dump: FloppyTrackDump?
        let tracks: Int, heads: Int
        switch (selectedDrive) {
        case .floppy(let index):
            (dump, tracks, heads) = TMS9900CPU.shared.synchronized { () -> (FloppyTrackDump?, Int, Int) in
                guard let image = hfdc.floppies[index].image else {
                    return (nil, 0, 0)
                }
                return (FloppyTrackDecoder.decode(image, cylinder: cylinder, head: head, preferredCellSize: preferred),
                        image.tracks, image.heads)
            }
        case .hardDisk(let index):
            // Copy the track's words under the lock, decode them outside it
            let (words, geometry) = TMS9900CPU.shared.synchronized { () -> ([UInt16]?, (cylinders: Int, heads: Int, sectors: Int)?) in
                guard let disk = hfdc.harddisks[index], let geometry = hfdc.hardDiskGeometry(index),
                      cylinder < geometry.cylinders, head < geometry.heads else {
                    return (nil, hfdc.hardDiskGeometry(index))
                }
                return (disk.inspectTrack(cylinder, head), geometry)
            }
            tracks = geometry?.cylinders ?? 0
            heads = geometry?.heads ?? 0
            dump = words.map { Self.decodeHardDiskTrack($0) }
        case .ramDisk:
            return   // handled above
        }
        trackCylinderCount = tracks
        trackHeadCount = heads
        let previous = selectedFieldID
        trackDump = dump
        if (tracks == 0) {
            trackMessage = "No disk"
        } else if (dump == nil) {
            trackMessage = "The disk has no cylinder \(cylinder), head \(head)."
        } else if (dump!.isUnformatted) {
            trackMessage = "Unformatted track"
        } else {
            trackMessage = ""
        }
        activeFieldID = activeField(activity)
        let fields = dump?.fields ?? []
        if let active = activeFieldID, followsHead {
            selectedFieldID = active
        } else if let previous = previous, previous < fields.count {
            selectedFieldID = previous
        } else {
            selectedFieldID = fields.first?.id
        }
        updateFieldRows()
        updateRawRows()
    }

    /// Hard disk track words hold one byte's 16 cells each, clock cell first.
    private static func decodeHardDiskTrack(_ words: [UInt16]) -> FloppyTrackDump {
        var cells = [Bool](repeating: false, count: words.count * 16)
        for (i, word) in words.enumerated() {
            for bit in 0..<16 {
                cells[i * 16 + bit] = (word & (0x8000 >> UInt16(bit))) != 0
            }
        }
        return FloppyTrackDecoder.decode(cells, isMFM: true, cellSize: 100, isHardDisk: true)
    }

    private func updateRawRows() {
        guard trackShowsRaw, let dump = trackDump else {
            if (!rawRows.isEmpty) {
                rawRows = []
            }
            return
        }
        var rows: [RawTrackRow] = []
        rows.reserveCapacity(dump.raw.count / 16 + 1)
        var start = 0
        while (start < dump.raw.count) {
            let end = min(start + 16, dump.raw.count)
            rows.append(RawTrackRow(id: start, bytes: Array(dump.raw[start..<end]), marks: Array(dump.rawMarks[start..<end])))
            start = end
        }
        if (rows != rawRows) { trackHex.selection = nil }
        rawRows = rows
    }

    /// The logical sector a track field's ID names, if it fits the disk's layout.
    func logicalSector(of field: FloppyTrackField) -> Int? {
        switch (selectedDrive) {
        case .floppy:
            return layout?.logicalSector(track: field.cylinder, head: field.head, id: Int(field.sector))
        case .hardDisk:
            guard let geometry = hardDiskGeometry, field.cylinder < geometry.cylinders, field.head < geometry.heads,
                  Int(field.sector) < geometry.sectors else {
                return nil
            }
            return (field.cylinder * geometry.heads + field.head) * geometry.sectors + Int(field.sector)
        case .ramDisk:
            return nil
        }
    }

    /// Shows a sector in the Sectors tab.
    func showSector(_ sector: Int) {
        guard sector >= 0, sector < sectorCount else { return }
        tab = .sectors
        self.sector = sector
    }

    /// Follows a field's link, remembering the current sector for Back.
    func openLink(_ target: Int) {
        guard target >= 0, target < sectorCount, target != sector else { return }
        sectorHistory.append(sector)
        update(\.canGoBack, to: true)
        showSector(target)
    }

    /// Returns to the sector a link was followed from.
    func goBack() {
        guard let previous = sectorHistory.popLast() else { return }
        update(\.canGoBack, to: !sectorHistory.isEmpty)
        showSector(min(previous, max(0, sectorCount - 1)))
    }

    private func updateFieldRows() {
        guard let id = selectedFieldID, let fields = trackDump?.fields, id < fields.count else {
            fieldRows = []
            return
        }
        let rows = Self.dumpRows(fields[id].data)
        if (rows != fieldRows) { trackHex.selection = nil }
        fieldRows = rows
    }

    /// The logical sector of the drive's last read or write, from its ID field.
    private func logicalSector(of activity: DriveActivity) -> Int? {
        guard activity.sector >= 0 else { return nil }
        switch (selectedDrive) {
        case .floppy:
            return layout?.logicalSector(track: activity.idCylinder, head: activity.idHead, id: activity.sector)
        case .hardDisk:
            guard let geometry = hardDiskGeometry,
                  activity.idCylinder < geometry.cylinders, activity.idHead < geometry.heads, activity.sector < geometry.sectors else {
                return nil
            }
            return (activity.idCylinder * geometry.heads + activity.idHead) * geometry.sectors + activity.sector
        case .ramDisk:
            return nil
        }
    }

    func status(of drive: DiskExplorerDrive) -> DriveStatus {
        if case .ramDisk(let letter) = drive {
            let drive = ramDrive(letter)
            return DriveStatus(isReading: drive?.isReading ?? false, isWriting: drive?.isWriting ?? false,
                               mediaName: drive.flatMap { $0.sectorCount == 0 ? nil : $0.volumeName.isEmpty ? "(no name)" : $0.volumeName })
        }
        guard let index = DiskExplorerDrive.all.firstIndex(of: drive) else {
            return DriveStatus()
        }
        return statuses[index]
    }

    /// Reads the layout of the selected disk and its current sector.
    func loadDisk() {
        resetHexEditing()
        loadedMedia = status(of: selectedDrive).mediaName
        layout = nil
        hardDiskGeometry = nil
        needsSectorReload = false
        let hfdc = self.hfdc
        // Follow only accesses made from now on
        if let index = DiskExplorerDrive.all.firstIndex(of: selectedDrive) {
            let activity = hfdc.driveActivity[index]
            followedTransferTime = max(activity.lastRead, activity.lastWrite)
        }
        switch (selectedDrive) {
        case .floppy(let index):
            let found = TMS9900CPU.shared.synchronized { hfdc.floppyLayout(index) }
            layout = found
            sectorCount = found?.sectorCount ?? 0
            if let found = found {
                let density = (found.cellSize == 4000) ? "FM" : "MFM"
                diskDescription = "\(found.sides) side\(found.sides == 1 ? "" : "s"), \(found.tracksPerSide) tracks, \(found.sectorsPerTrack) sectors/track, \(density)\(found.doubleStep ? ", double-stepped" : "")"
            } else {
                diskDescription = (loadedMedia == nil) ? "No disk" : "Unformatted or unreadable disk"
            }
        case .hardDisk(let index):
            let geometry = TMS9900CPU.shared.synchronized { hfdc.hardDiskGeometry(index) }
            hardDiskGeometry = geometry
            sectorCount = geometry.map { $0.cylinders * $0.heads * $0.sectors } ?? 0
            diskDescription = (sectorCount > 0) ? "\(sectorCount) sectors" : "No hard disk"
        case .ramDisk(let letter):
            let drive = ramDrive(letter)
            sectorCount = drive?.sectorCount ?? 0
            diskDescription = "\(drive?.card.rawValue ?? "RAM disk"), \(sectorCount) sectors"
            ramChangeCount = TMS9900CPU.shared.synchronized { RAMDiskDrive.changeCount }
            ramChangePending = false
        }
        if (sector >= sectorCount) {
            sector = max(0, sectorCount - 1)
        }
        loadSector()
        readCatalog()
        if (tab == .log) {
            loadLog()
        }
        if (tab == .track) {
            if (followsHead) {
                followHead()
            } else {
                loadTrack()
            }
        }
    }

    /// Reads the current sector from the disk.
    func loadSector() {
        message = ""
        update(\.editingRow, to: nil)
        if (sectorDescription.title.isEmpty || loadedSector != sector) {
            update(\.selectedSectorField, to: nil)
            update(\.hoveredSectorField, to: nil)
        }
        loadedSector = sector
        guard sectorCount > 0 else {
            setBytes([])
            return
        }
        if let data = readSectorData(sector) {
            setBytes(data)
        } else {
            setBytes([])
            message = "Sector \(sector) can't be read."
        }
    }

    /// Writes an edited row of hex bytes to the disk at once (CPU paused only); Undo puts it back.
    func editRow(_ row: Int, hex: String) {
        guard !TMS9900CPU.shared.isRunning, bytes.count == 256 else {
            return
        }
        let values = hex.split(whereSeparator: { $0 == " " || $0 == "," }).compactMap { UInt8($0, radix: 16) }
        guard values.count == 16 else {
            message = "A row needs 16 hex bytes."
            setBytes(bytes)
            return
        }
        apply(sector * 256 + row * 16, values, actionName: "Typing", select: false)
    }

    /// A sector's bytes, or nil if it can't be read.
    private func readSectorData(_ sector: Int) -> [UInt8]? {
        let hfdc = self.hfdc
        let layout = self.layout
        switch (selectedDrive) {
        case .floppy(let index):
            return layout.flatMap { layout in TMS9900CPU.shared.synchronized { hfdc.readFloppySector(index, sector, layout: layout) } }
        case .hardDisk(let index):
            return TMS9900CPU.shared.synchronized { hfdc.readHardDiskSector(index, sector) }
        case .ramDisk(let letter):
            return ramDrive(letter).flatMap { drive in TMS9900CPU.shared.synchronized { drive.readSector(sector) } }
        }
    }

    private func writeSectorData(_ sector: Int, _ data: [UInt8]) -> Bool {
        let hfdc = self.hfdc
        let layout = self.layout
        switch (selectedDrive) {
        case .floppy(let index):
            return layout.map { layout in TMS9900CPU.shared.synchronized { hfdc.writeFloppySector(index, sector, layout: layout, data: data) } } ?? false
        case .hardDisk(let index):
            return TMS9900CPU.shared.synchronized { hfdc.writeHardDiskSector(index, sector, data: data) }
        case .ramDisk(let letter):
            return ramDrive(letter).map { drive in TMS9900CPU.shared.synchronized { drive.writeSector(sector, data) } } ?? false
        }
    }

    /// The disk's catalog, as the Quick Look preview shows it. Read when the disk is loaded and
    /// again after each write to it. Sectors are read one at a time, each under the CPU lock, so
    /// a running CPU is held up only briefly.
    func readCatalog() {
        let hfdc = self.hfdc
        if let index = DiskExplorerDrive.all.firstIndex(of: selectedDrive) {
            catalogWriteTime = hfdc.driveActivity[index].lastWrite
        }
        if case .floppy(let index) = selectedDrive {
            selectedDiskProblems = DiskDrivesModel.shared.floppyProblems(index)
        } else {
            selectedDiskProblems = []
        }
        let reader: TISectorReader
        switch (selectedDrive) {
        case .floppy(let index):
            guard let layout = layout else {
                update(\.catalog, to: (loadedMedia == nil) ? "" : "No catalog")
                clearCatalogRows((loadedMedia == nil) ? "No disk" : "No catalog")
                return
            }
            reader = LiveFloppyReader(hfdc: hfdc, index: index, layout: layout)
        case .hardDisk(let index):
            let count = TMS9900CPU.shared.synchronized { hfdc.hardDiskSectorCount(index) }
            guard count > 0 else {
                update(\.catalog, to: "")
                clearCatalogRows("No disk")
                return
            }
            reader = LiveHardDiskReader(hfdc: hfdc, index: index, sectorCount: count)
        case .ramDisk(let letter):
            guard let drive = ramDrive(letter) else {
                update(\.catalog, to: "")
                clearCatalogRows("No disk")
                return
            }
            reader = RAMDiskReader(drive: drive)
            if (drive.card == .cf) { readCFVolumes() }
        }
        let catalog = catalogIfVolume(reader)
        update(\.canImportFiles, to: catalog != nil)
        update(\.catalogIsPSystem, to: catalog?.isPSystem ?? false)
        update(\.catalog, to: catalog?.listing() ?? "No TI-99 file system found")
        update(\.catalogIsHardDisk, to: catalog?.isHardDisk ?? false)
        update(\.catalogHasDirectories, to: (catalog?.isHardDisk ?? false) || !(catalog?.root.subdirectories.isEmpty ?? true))
        diskMap = catalog?.map
        describeSector()
        var rows: [CatalogFileRow] = []
        var header = "No TI-99 file system found"
        if let catalog = catalog {
            header = "Volume \(catalog.volumeName): \(catalog.freeSectors) free (\(catalog.totalSectors > 0 ? String(format: "%.0f%%", Double(catalog.freeSectors) * 100 / Double(catalog.totalSectors)) : "0%")), \(catalog.usedSectors) used of \(catalog.totalSectors) sectors. \(catalog.geometry)"
            func add(_ directory: TIDiskDirectory, path: String) {
                for sub in directory.subdirectories {
                    let entries = sub.files.count + sub.subdirectories.count
                    // Its DDR on a hard disk; a floppy directory (Myarc HFDC) has only its file index
                    let entry = TIDiskFile(name: sub.name, sectors: 0, type: "Directory", isProtected: false,
                                           fdrSector: sub.ddrSector != 0 ? sub.ddrSector : sub.fdirSector)
                    rows.append(CatalogFileRow(id: rows.count, directory: path, file: entry,
                                               kind: "\(entries) entr\(entries == 1 ? "y" : "ies")", subdirectory: sub))
                }
                for file in directory.files {
                    let kind = TIFileDecoder.identify(file) { count in Self.readData(file, reader, limit: count).data }
                    rows.append(CatalogFileRow(id: rows.count, directory: path, file: file, kind: kind))
                }
                for sub in directory.subdirectories {
                    add(sub, path: path.isEmpty ? sub.name : "\(path).\(sub.name)")
                }
            }
            add(catalog.root, path: "")
        }
        allCatalogRows = rows
        // Stay in the shown directory, or the nearest one above it that's still there
        var path = catalogPath
        while (!path.isEmpty && !rows.contains(where: { $0.isDirectory && $0.directory == path.dropLast().joined(separator: ".")
                                                         && $0.file.name == path.last })) {
            path.removeLast()
        }
        update(\.catalogHeader, to: header)
        showCatalogDirectory(path)
    }

    /// Shows the hard disk directory at `path` (names from the root) in the catalog.
    func showCatalogDirectory(_ path: [String]) {
        let joined = path.joined(separator: ".")
        let rows = allCatalogRows.filter { $0.directory == joined }.enumerated().map { index, row in
            CatalogFileRow(id: index, directory: row.directory, file: row.file, kind: row.kind, subdirectory: row.subdirectory)
        }
        update(\.catalogPath, to: path)
        update(\.catalogFiles, to: rows)
        let directories = rows.filter { $0.isDirectory }.count
        // Floppy directories are the Myarc HFDC's; the RAM disks' DSRs don't read them
        var isRAMDisk = false
        if case .ramDisk(let letter) = selectedDrive, ramDrive(letter)?.isHardDisk != true { isRAMDisk = true }
        update(\.canCreateDirectory, to: canImportFiles && !catalogIsPSystem && !isRAMDisk && (catalogIsHardDisk ? directories < 114 : (path.isEmpty && directories < 3)))
    }

    /// Opens a subdirectory row of the catalog.
    func openCatalogDirectory(_ row: CatalogFileRow) {
        guard row.isDirectory else { return }
        showCatalogDirectory(catalogPath + [row.file.name])
    }

    private func clearCatalogRows(_ header: String) {
        update(\.canImportFiles, to: false)
        update(\.catalogIsPSystem, to: false)
        update(\.canCreateDirectory, to: false)
        update(\.catalogHeader, to: header)
        allCatalogRows = []
        update(\.catalogFiles, to: [])
        diskMap = nil
        describeSector()
    }

    /// Decodes the shown bytes as the structure the disk map says the sector holds.
    private func describeSector() {
        let description = TISectorDecoder.describe(sector: sector, bytes: bytes, map: diskMap)
        update(\.sectorDescription, to: description)
        update(\.fieldOfByte, to: description.fieldOfByte)
        if let selected = selectedSectorField, selected >= description.fields.count {
            update(\.selectedSectorField, to: nil)
        }
        if let hovered = hoveredSectorField, hovered >= description.fields.count {
            update(\.hoveredSectorField, to: nil)
        }
    }

    // MARK: Import

    /// Asks for TIFILES files (any files on a p-System volume) and imports them into the selected disk.
    func chooseImportFiles() {
        guard !NSApp.isShowingModal else { return }
        let panel = NSOpenPanel()
        panel.title = catalogIsPSystem ? "Import Files into \(importTargetName)" : "Import TIFILES Files into \(importTargetName)"
        panel.prompt = "Import"
        panel.allowsMultipleSelection = true
        panel.canChooseDirectories = false
        let urls = Automation.run(panel)
        guard !urls.isEmpty else { return }
        importFiles(urls)
    }

    /// The drive and directory imports go into ("WDS1.C"): the one the catalog shows
    private var importTargetName: String {
        return ([selectedDrive.name] + catalogPath).joined(separator: ".")
    }

    /// Imports TIFILES files into the selected disk (CPU paused only): each becomes a new file in
    /// the directory the catalog shows. A p-System volume takes any file (`PSystemVolume.importable`). A name already in use asks whether
    /// to replace that file or use another name.
    func importFiles(_ urls: [URL]) {
        guard !NSApp.isShowingModal else { return }
        guard !TMS9900CPU.shared.isRunning else {
            let alert = NSAlert()
            alert.messageText = "Pause the CPU to import files."
            alert.informativeText = "Files are only added to a disk while the emulated computer is paused, so a running program doesn't see the disk change under it."
            Automation.show(alert)
            return
        }
        var imported: [String] = []
        var problems: [String] = []
        let target = importTargetName
        fileLoop: for url in urls {
            let fileName = url.lastPathComponent
            let accessing = url.startAccessingSecurityScopedResource()
            defer {
                if (accessing) { url.stopAccessingSecurityScopedResource() }
            }
            guard let data = try? Data(contentsOf: url) else {
                problems.append("\(fileName): it can't be read.")
                continue
            }
            guard let reader = sectorReader(), let catalog = catalogIfVolume(reader) else {
                problems.append("\(fileName): \(selectedDrive.name) has no TI file system.")
                break
            }
            let rule = catalog.isPSystem ? NameRule.pSystem : .ti
            var image: TIFilesImage? = nil
            var pSystemFile: (name: String, kind: Int, data: [UInt8])? = nil
            if (catalog.isPSystem) {
                pSystemFile = PSystemVolume.importable(fileName: fileName, bytes: [UInt8](data))
            } else {
                let parsed = TIFilesImage.parse([UInt8](data))
                guard let parsedImage = parsed.image else {
                    problems.append("\(fileName): \(parsed.problem ?? "it isn't a TIFILES file.")")
                    continue
                }
                image = parsedImage
            }
            var directory = catalog.root
            for component in catalogPath {
                guard let sub = directory.subdirectories.first(where: { $0.name == component }) else { break }
                directory = sub
            }
            var name = pSystemFile?.name ?? image?.name ?? TIFilesImage.nameFromFileName(fileName)
            var replacing = false
            let existing = TIDiskWriter.names(in: directory)
            let directoryNames = Set(directory.subdirectories.map { $0.name })
            var note: String? = nil
            while (existing.contains(name) && !replacing) || !rule.isValid(name) || directoryNames.contains(name) {
                if (directoryNames.contains(name)) {
                    note = "\(target) has a directory named \(name): use another name."
                }
                switch (Self.askName(name, fileName: fileName, target: target, clashes: existing.contains(name),
                                     existing: existing.union(directoryNames), note: note, rule: rule)) {
                case .replace:
                    replacing = true
                case .rename(let newName):
                    note = rule.isValid(newName) ? nil
                        : "\"\(newName)\" isn't a valid \(rule.kind) file name: use \(rule.text)."
                    name = newName
                case .skip:
                    continue fileLoop
                }
            }
            do {
                let changes = try pSystemFile.map {
                    try PSystemVolume.importFile($0.data, name: name, kind: $0.kind, disk: reader, replacing: replacing)
                } ?? TIDiskWriter.importFile(image!, name: name, disk: reader, catalog: catalog,
                                             directory: directory, replacing: replacing)
                guard writeSectors(changes) else {
                    problems.append("\(fileName): \(selectedDrive.name) can't be written (it may be write-protected or read-only).")
                    break fileLoop
                }
                imported.append(name)
            } catch let error as TIDiskWriteError {
                problems.append("\(fileName): \(error.message)")
            } catch {
                problems.append("\(fileName): \(error.localizedDescription)")
            }
        }
        if (!imported.isEmpty) {
            loadSector()
            readCatalog()
        }
        let summary = imported.isEmpty ? "No files imported."
            : "Imported into \(target): " + imported.joined(separator: ", ") + "."
        update(\.catalogMessage, to: summary)
        if (!problems.isEmpty) {
            let alert = NSAlert()
            alert.alertStyle = .warning
            alert.messageText = imported.isEmpty ? "Nothing was imported." : "Some files weren't imported."
            alert.informativeText = problems.joined(separator: "\n")
            Automation.show(alert)
        }
    }

    /// What a file name may be: a TI one, or a p-System one (upper case; typed names are upper-cased)
    private struct NameRule {
        let isValid: (String) -> Bool
        let fromFileName: (String) -> String
        let normalize: (String) -> String
        let maxLength: Int
        let kind: String
        let text: String

        static let ti = NameRule(isValid: TIDiskWriter.isValidName, fromFileName: TIFilesImage.nameFromFileName, normalize: { $0 },
                                 maxLength: 10, kind: "TI", text: "1 to 10 characters, without spaces or periods")
        static let pSystem = NameRule(isValid: PSystemVolume.isValidName, fromFileName: PSystemVolume.nameFromFileName,
                                      normalize: { $0.uppercased() }, maxLength: 15, kind: "p-System",
                                      text: "1 to 15 characters, without spaces or $ = ? , :")
    }

    private enum NameChoice {
        case replace
        case rename(String)
        case skip
    }

    /// Asks what to do about a file name that's taken (or isn't a valid TI name).
    private static func askName(_ name: String, fileName: String, target: String, clashes: Bool,
                                existing: Set<String>, note: String?, rule: NameRule) -> NameChoice {
        let alert = NSAlert()
        if (clashes) {
            alert.messageText = "\(target) already has a file named \(name)."
            alert.informativeText = "Replace it with \(fileName), or import \(fileName) under another name."
        } else {
            alert.messageText = "\(fileName) needs a \(rule.kind) file name."
            alert.informativeText = "Type a name of \(rule.text)."
        }
        if let note = note {
            alert.informativeText += "\n\n" + note
        }
        let field = NSTextField(string: suggestedName(name, existing: existing, rule: rule))
        field.frame = NSRect(x: 0, y: 0, width: 260, height: 24)
        alert.accessoryView = field
        if (clashes) {
            alert.addButton(withTitle: "Replace")
        }
        alert.addButton(withTitle: "Import as New Name")
        let skip = alert.addButton(withTitle: "Skip")
        skip.keyEquivalent = "\u{1b}"
        alert.window.initialFirstResponder = field
        let response = alert.runModal().rawValue - NSApplication.ModalResponse.alertFirstButtonReturn.rawValue
        let renameIndex = clashes ? 1 : 0
        if (clashes && response == 0) {
            return .replace
        }
        if (response == renameIndex) {
            return .rename(rule.normalize(field.stringValue.trimmingCharacters(in: .whitespaces)))
        }
        return .skip
    }

    /// A name like `name` that isn't taken: a number replaces its end
    private static func suggestedName(_ name: String, existing: Set<String>, rule: NameRule) -> String {
        let base = rule.isValid(name) ? name : rule.fromFileName(name)
        guard existing.contains(base) else { return base }
        for number in 1..<1000 {
            let suffix = String(number)
            let candidate = String(base.prefix(rule.maxLength - suffix.count)) + suffix
            if (!existing.contains(candidate)) {
                return candidate
            }
        }
        return base
    }

    /// Writes an import's sectors to the selected drive in one batch.
    private func writeSectors(_ changes: TIDiskWriter.Changes) -> Bool {
        let hfdc = self.hfdc
        switch (selectedDrive) {
        case .floppy(let index):
            guard let layout = layout else { return false }
            return TMS9900CPU.shared.synchronized { hfdc.writeFloppySectors(index, changes, layout: layout) }
        case .hardDisk(let index):
            return TMS9900CPU.shared.synchronized { hfdc.writeHardDiskSectors(index, changes) }
        case .ramDisk(let letter):
            guard let drive = ramDrive(letter) else { return false }
            return TMS9900CPU.shared.synchronized { changes.allSatisfy { drive.writeSector($0.sector, $0.data) } }
        }
    }

    // MARK: New directory, rename and delete

    /// The selected disk's catalog, read again, and the directory the catalog shows; nil, after
    /// saying why, while the CPU runs or without a file system.
    private func editableCatalog(allowPSystem: Bool = false) -> (reader: TISectorReader, catalog: TIDiskCatalog, directory: TIDiskDirectory)? {
        guard !NSApp.isShowingModal else { return nil }
        guard !TMS9900CPU.shared.isRunning else {
            let alert = NSAlert()
            alert.messageText = "Pause the CPU to change files."
            alert.informativeText = "Files and directories are only changed while the emulated computer is paused, so a running program doesn't see the disk change under it."
            Automation.show(alert)
            return nil
        }
        guard let reader = sectorReader(), let catalog = catalogIfVolume(reader), allowPSystem || !catalog.isPSystem else {
            Self.showProblem("\(selectedDrive.name) has no TI file system.", nil)
            return nil
        }
        var directory = catalog.root
        for component in catalogPath {
            guard let sub = directory.subdirectories.first(where: { $0.name == component }) else { break }
            directory = sub
        }
        return (reader, catalog, directory)
    }

    /// Writes a change made by `change`, then rereads the sector and the catalog.
    private func applyCatalogChange(_ failure: String, done summary: String, _ change: () throws -> TIDiskWriter.Changes) {
        do {
            let changes = try change()
            guard writeSectors(changes) else {
                Self.showProblem(failure, "\(selectedDrive.name) can't be written (it may be write-protected or read-only).")
                return
            }
            loadSector()
            readCatalog()
            update(\.catalogMessage, to: summary)
        } catch let error as TIDiskWriteError {
            Self.showProblem(failure, error.message)
        } catch {
            Self.showProblem(failure, error.localizedDescription)
        }
    }

    private static func showProblem(_ message: String, _ detail: String?) {
        let alert = NSAlert()
        alert.alertStyle = .warning
        alert.messageText = message
        alert.informativeText = detail ?? ""
        Automation.show(alert)
    }

    /// Asks for a new TI name until it's valid and not taken in the directory, or nil when
    /// cancelled (or left unchanged).
    private static func askNewName(_ title: String, info: String, initial: String, button: String, taken: Set<String>,
                                   rule: NameRule = .ti) -> String? {
        var name = initial
        var note: String? = nil
        while (true) {
            let alert = NSAlert()
            alert.messageText = title
            alert.informativeText = info + (note.map { "\n\n" + $0 } ?? "")
            let field = NSTextField(string: name)
            field.frame = NSRect(x: 0, y: 0, width: 260, height: 24)
            alert.accessoryView = field
            alert.addButton(withTitle: button)
            let cancel = alert.addButton(withTitle: "Cancel")
            cancel.keyEquivalent = "\u{1b}"
            alert.window.initialFirstResponder = field
            guard alert.runModal() == .alertFirstButtonReturn else { return nil }
            name = rule.normalize(field.stringValue.trimmingCharacters(in: .whitespaces))
            if (!initial.isEmpty && name == initial) {
                return nil
            }
            if (!rule.isValid(name)) {
                note = "\"\(name)\" isn't a valid \(rule.kind) name: use \(rule.text)."
            } else if (taken.contains(name)) {
                note = "\(name) is already used in this directory."
            } else {
                return name
            }
        }
    }

    private static func takenNames(_ directory: TIDiskDirectory) -> Set<String> {
        return TIDiskWriter.names(in: directory).union(directory.subdirectories.map { $0.name })
    }

    /// Makes a directory in the one the catalog shows.
    func createDirectory() {
        guard let target = editableCatalog() else { return }
        let place = importTargetName
        guard let name = Self.askNewName("New directory in \(place)", info: "Type a name of 1 to 10 characters, without spaces or periods.",
                                         initial: "", button: "Create", taken: Self.takenNames(target.directory)) else { return }
        applyCatalogChange("\(name) wasn't created.", done: "Created directory \(place).\(name).") {
            try TIDiskWriter.createDirectory(named: name, in: target.directory, disk: target.reader, catalog: target.catalog)
        }
    }

    /// Makes a directory in the one the catalog shows and writes an archive's files into it.
    func extractArchive(_ row: CatalogFileRow) {
        guard let target = editableCatalog() else { return }
        guard let members = TIFileDecoder.decode(row.file, data: Self.readData(row.file, target.reader).data).members,
              !members.isEmpty else {
            Self.showProblem("\(row.file.name) can't be extracted.", "It isn't an archive, or it holds no files.")
            return
        }
        let place = importTargetName
        guard let name = Self.askNewName("Extract \(row.file.name) into a new directory in \(place)",
                                         info: "Type a name of 1 to 10 characters, without spaces or periods.",
                                         initial: "", button: "Extract", taken: Self.takenNames(target.directory)) else { return }
        let failure = "\(row.file.name) wasn't extracted."
        let unwritable = "\(selectedDrive.name) can't be written (it may be write-protected or read-only)."
        var extracted: [String] = []
        var problems: [String] = []
        do {
            guard writeSectors(try TIDiskWriter.createDirectory(named: name, in: target.directory, disk: target.reader,
                                                                catalog: target.catalog)) else {
                Self.showProblem(failure, unwritable)
                return
            }
            for member in members {
                let fileName = member.file.name
                // Reread after each write, as importFiles does, so the next file sees the allocation
                guard let reader = sectorReader(), let catalog = catalogIfVolume(reader),
                      let directory = catalogPath.reduce(Optional(catalog.root), { dir, component in
                          dir?.subdirectories.first(where: { $0.name == component }) })?
                        .subdirectories.first(where: { $0.name == name }),
                      let image = TIFilesImage.parse(TIDiskCatalog.tifilesHeader(member.file.fdr) + member.data).image else {
                    problems.append("\(fileName): it can't be written.")
                    continue
                }
                do {
                    let changes = try TIDiskWriter.importFile(image, name: fileName, disk: reader, catalog: catalog,
                                                              directory: directory, replacing: false)
                    guard writeSectors(changes) else {
                        problems.append(unwritable)
                        break
                    }
                    extracted.append(fileName)
                } catch {
                    problems.append("\(fileName): \((error as? TIDiskWriteError)?.message ?? error.localizedDescription)")
                }
            }
        } catch let error as TIDiskWriteError {
            Self.showProblem(failure, error.message)
            return
        } catch {
            Self.showProblem(failure, error.localizedDescription)
            return
        }
        loadSector()
        readCatalog()
        update(\.catalogMessage, to: "Extracted \(extracted.count) of \(members.count) files into \(place).\(name).")
        if (!problems.isEmpty) {
            Self.showProblem(extracted.isEmpty ? "Nothing was extracted." : "Some files weren't extracted.",
                             problems.joined(separator: "\n"))
        }
    }

    /// Renames a catalog row's file or directory.
    func renameCatalogRow(_ row: CatalogFileRow) {
        guard let target = editableCatalog(allowPSystem: true) else { return }
        let place = importTargetName
        let kind = row.isDirectory ? "directory" : "file"
        let rule = target.catalog.isPSystem ? NameRule.pSystem : .ti
        guard let name = Self.askNewName("Rename the \(kind) \(place).\(row.file.name)", info: "Type its new name: \(rule.text).",
                                         initial: row.file.name, button: "Rename",
                                         taken: Self.takenNames(target.directory).subtracting([row.file.name]), rule: rule) else { return }
        applyCatalogChange("\(row.file.name) wasn't renamed.", done: "Renamed \(place).\(row.file.name) to \(name).") {
            if (row.isDirectory) {
                guard let directory = target.directory.subdirectories.first(where: { $0.name == row.file.name }) else {
                    throw TIDiskWriteError(message: "\(row.file.name) isn't in \(place) any more.")
                }
                return try TIDiskWriter.renameDirectory(directory, to: name, in: target.directory, disk: target.reader, catalog: target.catalog)
            }
            guard let file = target.directory.files.first(where: { $0.fdrSector == row.file.fdrSector && $0.name == row.file.name }) else {
                throw TIDiskWriteError(message: "\(row.file.name) isn't in \(place) any more.")
            }
            if (target.catalog.isPSystem) {
                return try PSystemVolume.renameFile(file, to: name, disk: target.reader)
            }
            return try TIDiskWriter.renameFile(file, to: name, in: target.directory, disk: target.reader, catalog: target.catalog)
        }
    }

    /// Protects a catalog row's file, or unprotects it if it's protected.
    func toggleCatalogRowProtection(_ row: CatalogFileRow) {
        guard let target = editableCatalog() else { return }
        let place = importTargetName
        let protect = !row.file.isProtected
        let verb = protect ? "protected" : "unprotected"
        applyCatalogChange("\(row.file.name) wasn't \(verb).", done: "\(protect ? "Protected" : "Unprotected") \(place).\(row.file.name).") {
            guard let file = target.directory.files.first(where: { $0.fdrSector == row.file.fdrSector }) else {
                throw TIDiskWriteError(message: "\(row.file.name) isn't in \(place) any more.")
            }
            return try TIDiskWriter.setProtected(file, protect, in: target.directory, disk: target.reader, catalog: target.catalog)
        }
    }

    /// Deletes a catalog row's file, or its directory with everything in it, after asking.
    func deleteCatalogRow(_ row: CatalogFileRow) {
        guard let target = editableCatalog(allowPSystem: true) else { return }
        let place = importTargetName
        let alert = NSAlert()
        alert.alertStyle = .warning
        var directory: TIDiskDirectory? = nil
        var file: TIDiskFile? = nil
        if (row.isDirectory) {
            directory = target.directory.subdirectories.first { $0.name == row.file.name }
            guard let directory = directory else {
                Self.showProblem("\(row.file.name) wasn't deleted.", "It isn't in \(place) any more.")
                return
            }
            func count(_ directory: TIDiskDirectory) -> (files: Int, directories: Int) {
                return directory.subdirectories.map(count).reduce((directory.files.count, directory.subdirectories.count)) {
                    ($0.files + $1.files, $0.directories + $1.directories)
                }
            }
            let contents = count(directory)
            alert.messageText = "Delete the directory \(place).\(row.file.name)?"
            if (contents.files + contents.directories == 0) {
                alert.informativeText = "It's empty. This can't be undone."
            } else {
                var parts = ["\(contents.files) file\(contents.files == 1 ? "" : "s")"]
                if (contents.directories > 0) {
                    parts.append("\(contents.directories) director\(contents.directories == 1 ? "y" : "ies")")
                }
                alert.informativeText = "Everything in it is deleted too: \(parts.joined(separator: " and ")). This can't be undone."
            }
        } else {
            // p-System entries share directory sectors: the name tells them apart
            file = target.directory.files.first { $0.fdrSector == row.file.fdrSector && $0.name == row.file.name }
            guard let file = file else {
                Self.showProblem("\(row.file.name) wasn't deleted.", "It isn't in \(place) any more.")
                return
            }
            alert.messageText = "Delete \(place).\(row.file.name)?"
            let freed = file.pSystem.map { "\($0.blocks) block\($0.blocks == 1 ? " is" : "s are")" }
                ?? "\(file.sectors) sector\(file.sectors == 1 ? " is" : "s are")"
            alert.informativeText = "Its \(freed) freed."
                + (file.isProtected ? " The file is protected." : "") + " This can't be undone."
        }
        let delete = alert.addButton(withTitle: "Delete")
        delete.hasDestructiveAction = true
        let cancel = alert.addButton(withTitle: "Cancel")
        cancel.keyEquivalent = "\u{1b}"
        guard alert.runModal() == .alertFirstButtonReturn else { return }
        applyCatalogChange("\(row.file.name) wasn't deleted.", done: "Deleted \(place).\(row.file.name).") {
            if let directory = directory {
                return try TIDiskWriter.deleteDirectory(directory, in: target.directory, disk: target.reader, catalog: target.catalog)
            }
            if (target.catalog.isPSystem) {
                return try PSystemVolume.deleteFile(file!, disk: target.reader)
            }
            return try TIDiskWriter.deleteFile(file!, in: target.directory, disk: target.reader, catalog: target.catalog)
        }
    }

    // MARK: Export

    private func sectorReader() -> TISectorReader? {
        let hfdc = self.hfdc
        switch (selectedDrive) {
        case .floppy(let index):
            return layout.map { LiveFloppyReader(hfdc: hfdc, index: index, layout: $0) }
        case .hardDisk(let index):
            let count = TMS9900CPU.shared.synchronized { hfdc.hardDiskSectorCount(index) }
            return (count > 0) ? LiveHardDiskReader(hfdc: hfdc, index: index, sectorCount: count) : nil
        case .ramDisk(let letter):
            return ramDrive(letter).map { RAMDiskReader(drive: $0) }
        }
    }

    private func save(_ bytes: [UInt8], name: String, title: String) {
        let panel = NSSavePanel()
        panel.title = title
        panel.nameFieldStringValue = name
        panel.canCreateDirectories = true
        guard let url = Automation.run(panel).first else {
            return
        }
        do {
            try Data(bytes).write(to: url)
        } catch {
            let alert = NSAlert(error: error)
            Automation.show(alert)
        }
    }

    /// Saves a file from the catalog in TIFILES format (a 128-byte header, then its sectors).
    func exportFile(_ row: CatalogFileRow) {
        guard !NSApp.isShowingModal, let reader = sectorReader() else { return }
        guard let bytes = TIDiskCatalog.tifiles(row.file, reader) else {
            let alert = NSAlert()
            alert.messageText = "\(row.file.name) can't be read."
            alert.informativeText = "Its data chain doesn't match its size, or one of its sectors can't be read."
            Automation.show(alert)
            return
        }
        save(bytes, name: row.file.name + ".tfi", title: "Export \(row.file.name) as TIFILES")
    }

    /// Reads a catalog file's data sectors and decodes them for the contents sheet.
    func viewContents(_ row: CatalogFileRow) {
        guard let reader = sectorReader() else { return }
        let (data, unreadable) = Self.readData(row.file, reader)
        // The other files of the same directory, for an option 5 chain
        let siblings = allCatalogRows.filter { $0.directory == row.directory && !$0.isDirectory }
        var contents = TIFileDecoder.decode(row.file, data: data) { name in
            guard let other = siblings.first(where: { $0.file.name == name }) else { return nil }
            return (other.file, Self.readData(other.file, reader).data)
        }
        var notes: [String] = []
        if (row.file.dataSectors.count != row.file.expectedDataSectors) {
            notes.append("the data chain has \(row.file.dataSectors.count) of \(row.file.expectedDataSectors) sectors")
        }
        if (unreadable > 0) {
            notes.append("\(unreadable) sector\(unreadable == 1 ? "" : "s") couldn't be read (shown as zeros)")
        }
        if (!notes.isEmpty) {
            contents.description += ". Note: " + notes.joined(separator: "; ")
        }
        let name = row.directory.isEmpty ? row.file.name : "\(row.directory).\(row.file.name)"
        viewedFile = ViewedFile(name: "\(selectedDrive.name).\(name)", contents: contents)
    }

    /// Loads an option 3 object file or option 5 program straight into memory, from a drive in use too
    func loadIntoMemory(_ row: CatalogFileRow) {
        guard let reader = sectorReader() else { return }
        let siblings = allCatalogRows.filter { $0.directory == row.directory && !$0.isDirectory }
        do {
            let (data, unreadable) = Self.readData(row.file, reader)
            guard unreadable == 0, let contents = ObjectLoader.read(row.file, data: data) else {
                throw ObjectLoaderError(unreadable > 0 ? "Some of its sectors can't be read." : "It isn't an option 3 object file or an option 5 program file.")
            }
            let file = ObjectLoader.File(name: row.file.name, contents: contents)
            let result = try ObjectFileModel.shared.load([file], start: .automatic, confirm: true) { name in
                guard let other = siblings.first(where: { $0.file.name == name })?.file else { return nil }
                let (data, unreadable) = Self.readData(other, reader)
                guard unreadable == 0, case .image(let image)? = ObjectLoader.read(other, data: data) else { return nil }
                return image
            }
            if let result = result {
                Automation.report(result)
            }
        } catch {
            ObjectFileModel.shared.showError(row.file.name, error)
        }
    }

    /// A file's data sectors, the first `limit` of them, in file order; unreadable ones are zeros.
    private static func readData(_ file: TIDiskFile, _ reader: TISectorReader, limit: Int = Int.max) -> (data: [UInt8], unreadable: Int) {
        var data: [UInt8] = []
        var unreadable = 0
        for sector in file.dataSectors.prefix(limit) {
            if let bytes = reader.readSector(sector), bytes.count == 256 {
                data += bytes
            } else {
                data += [UInt8](repeating: 0, count: 256)
                unreadable += 1
            }
        }
        return (data, unreadable)
    }

    /// Opens a file of the viewed archive in the contents sheet, over the archive.
    func openArchiveMember(_ index: Int) {
        guard var file = viewedFile, let members = file.contents.members, index < members.count else { return }
        let member = members[index]
        let contents = TIFileDecoder.decode(member.file, data: member.data) { name in
            guard let other = members.first(where: { $0.file.name == name }) else { return nil }
            return (other.file, other.data)
        }
        file.pages.append(ViewedFile.Page(name: "\(file.name) › \(member.file.name)", contents: contents))
        viewedFile = file
    }

    /// Goes back from an archived file to its archive.
    func closeArchiveMember() {
        guard var file = viewedFile, file.pages.count > 1 else { return }
        file.pages.removeLast()
        viewedFile = file
    }

    /// Saves a file of the viewed archive in TIFILES format.
    func exportArchiveMember(_ index: Int) {
        guard !NSApp.isShowingModal, let members = viewedFile?.contents.members, index < members.count else { return }
        let member = members[index]
        save(TIDiskCatalog.tifilesHeader(member.file.fdr) + member.data,
             name: member.file.name.replacingOccurrences(of: "/", with: "_") + ".tfi", title: "Export \(member.file.name) as TIFILES")
    }

    /// Saves the viewed file's GIF image, without its record padding.
    func saveViewedFileImage() {
        guard !NSApp.isShowingModal, let file = viewedFile, let image = file.contents.image else { return }
        save(image, name: file.name.replacingOccurrences(of: "/", with: "_") + ".gif", title: "Save \(file.name) as GIF")
    }

    /// Saves the viewed file's lines as a text file.
    func saveViewedFileText() {
        guard !NSApp.isShowingModal, let file = viewedFile else { return }
        let text = file.contents.lines.joined(separator: "\n") + "\n"
        save(Array(text.utf8), name: file.name.replacingOccurrences(of: "/", with: "_") + ".txt",
             title: "Save \(file.name) as Text")
    }

    /// Whether the selected disk can be saved as a sector dump
    var canExportDisk: Bool {
        if case .hardDisk = selectedDrive { return false }
        // An IDE or SCSI volume is its image file (or part of it), up to 260 MB
        if case .ramDisk(let letter) = selectedDrive, ramDrive(letter)?.isHardDisk == true { return false }
        return sectorCount > 0
    }

    /// The selected drive's image file, if a disk is inserted
    var selectedImageURL: URL? {
        switch (selectedDrive) {
        case .floppy(let index): return DiskDrivesModel.shared.floppyURL(index)
        case .hardDisk(let index): return DiskDrivesModel.shared.hardDiskURL(index)
        case .ramDisk where isCFSelected: return DiskDrivesModel.shared.cfURL
        case .ramDisk(let letter):
            guard let drive = ramDrive(letter) else { return nil }
            if drive.card == .scsi { return DiskDrivesModel.shared.scsiURL(drive.offset) }
            return drive.ideVolume.flatMap { DiskDrivesModel.shared.ideURL($0.drive) }
        }
    }

    /// Shows the selected drive's image file in the Finder.
    func revealDisk() {
        DiskDrivesModel.revealInFinder(selectedImageURL)
    }

    /// Saves the selected floppy as a V9T9 sector dump (missing sectors are zeros).
    func exportDisk() {
        guard !NSApp.isShowingModal else { return }
        if case .ramDisk(let letter) = selectedDrive, let drive = ramDrive(letter) {
            let reader = RAMDiskReader(drive: drive)
            let bytes = (0..<reader.sectorCount).flatMap { reader.readSector($0) ?? [UInt8](repeating: 0, count: 256) }
            save(bytes, name: (drive.volumeName.isEmpty ? selectedDrive.name : drive.volumeName) + ".dsk",
                 title: "Export \(selectedDrive.name) as a Sector Dump")
            return
        }
        guard case .floppy(let index) = selectedDrive, let layout = layout else { return }
        let hfdc = self.hfdc
        let bytes = TMS9900CPU.shared.synchronized { hfdc.readFloppyDump(index, layout: layout) }
        let base = (loadedMedia as NSString?)?.deletingPathExtension ?? selectedDrive.name
        save(bytes, name: base + ".dsk", title: "Export \(selectedDrive.name) as a Sector Dump")
    }

    // MARK: Log

    /// Reads the command log again if it changed.
    func loadLog(force: Bool = true) {
        let log = DiskCommandLog.shared
        let version = log.version
        guard force || version != logVersion else { return }
        logVersion = version
        var entries = log.snapshot()
        if (logSelectedDriveOnly) {
            let name = selectedDrive.name
            entries = entries.filter { $0.source.contains(name) }
        }
        update(\.logEntries, to: entries)
    }

    func clearLog() {
        DiskCommandLog.shared.clear()
        loadLog()
    }

    private func setBytes(_ newBytes: [UInt8]) {
        bytes = newBytes
        rows = Self.dumpRows(newBytes)
        describeSector()
    }

    /// The shown sector's byte at an offset (0 when there isn't one)
    func byte(at offset: Int) -> UInt8 {
        return (offset < bytes.count) ? bytes[offset] : 0
    }

    /// Hex and ASCII lines of 16 bytes (a short last line is padded out).
    static func dumpRows(_ newBytes: [UInt8]) -> [SectorRow] {
        var newRows: [SectorRow] = []
        for row in 0..<((newBytes.count + 15) / 16) {
            let slice = newBytes[(row * 16)..<min(row * 16 + 16, newBytes.count)]
            let hex = slice.map { String(format: "%02X", $0) }.joined(separator: " ")
            let ascii = String(slice.map { ($0 >= 0x20 && $0 < 0x7f) ? Character(UnicodeScalar($0)) : "." })
            newRows.append(SectorRow(id: row, offset: String(format: newBytes.count > 256 ? "%03X" : "%02X", row * 16), hex: hex, ascii: ascii))
        }
        return newRows
    }
}


/// Reads a floppy's sectors through the CPU lock, decoding each track once.
private final class LiveFloppyReader: TISectorReader {
    let hfdc: MyarcHFDC
    let index: Int
    let layout: FloppySectorLayout
    private var tracks: [Int: [Int: [UInt8]]] = [:]

    init(hfdc: MyarcHFDC, index: Int, layout: FloppySectorLayout) {
        self.hfdc = hfdc
        self.index = index
        self.layout = layout
    }

    var sectorCount: Int { return layout.sectorCount }

    func readSector(_ sector: Int) -> [UInt8]? {
        guard sector >= 0, sector < layout.sectorCount else {
            return nil
        }
        let logical = sector / layout.sectorsPerTrack
        if (tracks[logical] == nil) {
            let hfdc = self.hfdc, index = self.index, layout = self.layout
            tracks[logical] = TMS9900CPU.shared.synchronized { hfdc.readFloppyTrack(index, logicalTrack: logical, layout: layout) }
        }
        return tracks[logical]?[sector % layout.sectorsPerTrack]
    }
}


/// Reads a RAM disk's sectors through the CPU lock, one at a time.
/// The catalog, but none for an IDE or SCSI volume the DSR wouldn't accept (a FAT drive, say), whose
/// sector 0 would otherwise be read as a floppy's VIB
private func catalogIfVolume(_ reader: TISectorReader) -> TIDiskCatalog? {
    if let ram = reader as? RAMDiskReader, ram.drive.isHardDisk, !IDEVolumeFormat.isVolume(vib: ram.readSector(0) ?? []) {
        return nil
    }
    if let ram = reader as? RAMDiskReader, ram.drive.card == .cf, !CF7VolumeFormat.isVolume(vib: ram.readSector(0) ?? []) {
        return nil
    }
    return TIDiskCatalog.read(reader)
}

private struct RAMDiskReader: TISectorReader {
    let drive: RAMDiskDrive

    var sectorCount: Int { return drive.sectorCount }
    /// Past the VIB's 1600 sectors (the 512K card's 1920), the CorComp DSR keeps its bitmap in
    /// sector 2, a bit per sector; the 256K card's 896 use the VIB's
    var floppyBitmapSector: Int { return drive.card == .corcomp && drive.sectorCount > 1600 ? 2 : 0 }

    func readSector(_ sector: Int) -> [UInt8]? {
        return TMS9900CPU.shared.synchronized { drive.readSector(sector) }
    }
}


/// Reads a hard disk's sectors through the CPU lock, one at a time.
private struct LiveHardDiskReader: TISectorReader {
    let hfdc: MyarcHFDC
    let index: Int
    let sectorCount: Int

    func readSector(_ sector: Int) -> [UInt8]? {
        return TMS9900CPU.shared.synchronized { hfdc.readHardDiskSector(index, sector) }
    }
}


// MARK: - HexEditable: positions count bytes from the start of the disk

extension DiskExplorerViewModel {
    var hexSpaceSize: Int { sectorCount * 256 }

    var hexViewStart: Int { sector * 256 }

    func hexPosition(row: Int, column: Int) -> Int? {
        let position = sector * 256 + row * 16 + column
        return (position < hexSpaceSize) ? position : nil
    }

    /// A sector that can't be read reads as zeros.
    func readBytes(_ range: Range<Int>) -> [UInt8] {
        var result: [UInt8] = []
        result.reserveCapacity(range.count)
        var position = range.lowerBound
        while position < range.upperBound {
            let sector = position / 256
            let data = readSectorData(sector) ?? []
            let end = min(range.upperBound, (sector + 1) * 256)
            for p in position..<end {
                let offset = p - sector * 256
                result.append(offset < data.count ? data[offset] : 0)
            }
            position = end
        }
        return result
    }

    /// Writes each sector touched (read, changed, written back) and reloads the one shown.
    func writeBytes(_ position: Int, _ newBytes: [UInt8]) -> Bool {
        var position = position
        var remaining = newBytes[...]
        var written: [Int] = []
        while !remaining.isEmpty {
            let sector = position / 256
            guard var data = readSectorData(sector), data.count == 256 else {
                message = "Sector \(sector) can't be read."
                return false
            }
            let offset = position - sector * 256
            let count = min(remaining.count, 256 - offset)
            data.replaceSubrange(offset..<(offset + count), with: remaining.prefix(count))
            guard writeSectorData(sector, data) else {
                loadSector()
                message = "Sector \(sector) can't be written (the disk may be write-protected)."
                return false
            }
            written.append(sector)
            remaining = remaining.dropFirst(count)
            position += count
        }
        loadSector()
        readCatalog()
        message = (written.count == 1) ? "Sector \(written[0]) written." : "Sectors \(written.first!)–\(written.last!) written."
        return true
    }

    func revealHex(_ position: Int) {
        let target = position / 256
        if (tab != .sectors || target != sector) {
            showSector(target)
        }
    }
}


/// The Track tab's bytes, for Find and Copy: the raw track, or the selected field's data.
/// Only read; positions count from the first byte shown.
@MainActor
@Observable
final class TrackHexDump: HexEditable {
    @ObservationIgnored let hexEdit = HexEditState()
    var selection: Range<Int>? = nil
    @ObservationIgnored private weak var model: DiskExplorerViewModel?

    init(model: DiskExplorerViewModel) {
        self.model = model
    }

    private var bytes: [UInt8] {
        guard let model, let dump = model.trackDump else { return [] }
        if (model.trackShowsRaw) { return dump.raw }
        guard let id = model.selectedFieldID, id < dump.fields.count else { return [] }
        return dump.fields[id].data
    }

    var isHexWritable: Bool { false }
    var hexSpaceSize: Int { bytes.count }
    var hexViewStart: Int { 0 }
    func hexPosition(row: Int, column: Int) -> Int? { nil }

    func readBytes(_ range: Range<Int>) -> [UInt8] {
        let bytes = self.bytes
        return Array(bytes[range.clamped(to: 0..<bytes.count)])
    }

    func writeBytes(_ position: Int, _ bytes: [UInt8]) -> Bool { false }
    /// The Track tab scrolls to the selection itself
    func revealHex(_ position: Int) {}
}
