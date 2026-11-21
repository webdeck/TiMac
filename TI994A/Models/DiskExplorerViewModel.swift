//
//  DiskExplorerViewModel.swift
//  TI994A
//
//  The Disk Explorer: the HFDC's drives with activity lights, and a sector editor for the
//  inserted disks. Sectors can be changed only while the CPU is paused.
//

import Foundation
import Observation


/// A floppy or hard disk drive (the HFDC's; the TI Disk Controller uses DSK1-3 of them).
enum DiskExplorerDrive: Hashable, Identifiable {
    case floppy(Int)
    case hardDisk(Int)

    static let all: [DiskExplorerDrive] = (0..<MyarcHFDC.floppyCount).map { .floppy($0) } + (0..<MyarcHFDC.hardDiskCount).map { .hardDisk($0) }

    var id: String { return name }

    /// Whether the fitted disk controller has this drive: the TI card has only DSK1-3
    func isShown(for controller: DiskController) -> Bool {
        switch (self) {
        case .floppy(let index): return index < controller.shownFloppyCount
        case .hardDisk: return controller.showsHardDisks
        }
    }

    var name: String {
        switch (self) {
        case .floppy(let index): return "DSK\(index + 1)"
        case .hardDisk(let index): return "WDS\(index + 1)"
        }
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


/// One line of a sector dump.
struct SectorRow: Identifiable, Equatable {
    let id: Int
    let offset: String
    let hex: String
    let ascii: String
}


@MainActor
@Observable
final class DiskExplorerViewModel: RefreshableViewModel {
    /// Lights stay on this long after an access, in emulated time
    static let activityHold: EmuTime = .msec(250)

    private(set) var statuses: [DriveStatus] = Array(repeating: DriveStatus(), count: DiskExplorerDrive.all.count)
    private(set) var isRunning = false

    var selectedDrive: DiskExplorerDrive = .floppy(0) {
        didSet {
            if (!isRefreshing && oldValue != selectedDrive) {
                sector = 0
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

    private(set) var sectorCount = 0
    private(set) var diskDescription = ""
    private(set) var rows: [SectorRow] = []
    private(set) var isModified = false
    private(set) var message = ""
    private(set) var catalog = ""

    @ObservationIgnored private var bytes: [UInt8] = []
    @ObservationIgnored private var layout: FloppySectorLayout? = nil
    @ObservationIgnored private var loadedMedia: String? = nil
    @ObservationIgnored private var isRefreshing = false
    /// The selected drive's last write when its catalog was read
    @ObservationIgnored private var catalogWriteTime: EmuTime = -.infinity
    /// The selected drive's last read or write that the sector display followed
    @ObservationIgnored private var followedTransferTime: EmuTime = -.infinity
    @ObservationIgnored private var needsSectorReload = false
    @ObservationIgnored private var hardDiskGeometry: (cylinders: Int, heads: Int, sectors: Int)? = nil
    @ObservationIgnored private var hfdc: MyarcHFDC { return MemoryBus.shared.hfdc }

    func refresh() {
        // The controller changed to one without the selected drive
        if (!selectedDrive.isShown(for: DiskController.saved)) {
            selectedDrive = .floppy(0)
        }

        isRefreshing = true
        defer { isRefreshing = false }

        let cpu = TMS9900CPU.shared
        update(\.isRunning, to: cpu.isRunning)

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
            }
            newStatuses[i] = DriveStatus(isReading: now - activity.lastRead < Self.activityHold,
                                         isWriting: now - activity.lastWrite < Self.activityHold,
                                         mediaName: mediaName,
                                         cylinder: activity.cylinder, head: activity.head, sector: activity.sector)
        }
        update(\.statuses, to: newStatuses)

        // A disk was inserted or ejected in the selected drive
        let media = status(of: selectedDrive).mediaName
        if (media != loadedMedia) {
            isRefreshing = false
            loadDisk()
            return
        }

        guard let index = DiskExplorerDrive.all.firstIndex(of: selectedDrive) else { return }
        let activity = hfdc.driveActivity[index]
        let isQuiet = now - activity.lastAccess >= Self.activityHold
        isRefreshing = false

        // Show the sector the controller is reading or writing. Unsaved edits are kept.
        let transfer = max(activity.lastRead, activity.lastWrite)
        if (transfer != followedTransferTime && !isModified) {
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
        if (needsSectorReload && isQuiet && !isModified) {
            needsSectorReload = false
            loadSector()
        }

        // The selected disk was written: reread its catalog once the drive goes quiet, so a
        // multi-sector save is read once, after its last sector.
        if (activity.lastWrite != catalogWriteTime && isQuiet) {
            readCatalog()
        }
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
        }
    }

    func status(of drive: DiskExplorerDrive) -> DriveStatus {
        guard let index = DiskExplorerDrive.all.firstIndex(of: drive) else {
            return DriveStatus()
        }
        return statuses[index]
    }

    /// Reads the layout of the selected disk and its current sector.
    func loadDisk() {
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
        }
        if (sector >= sectorCount) {
            sector = max(0, sectorCount - 1)
        }
        loadSector()
        readCatalog()
    }

    /// Reads the current sector from the disk, dropping unsaved changes.
    func loadSector() {
        message = ""
        isModified = false
        guard sectorCount > 0 else {
            setBytes([])
            return
        }
        let hfdc = self.hfdc
        let sector = self.sector
        let layout = self.layout
        let data: [UInt8]?
        switch (selectedDrive) {
        case .floppy(let index):
            data = layout.flatMap { layout in TMS9900CPU.shared.synchronized { hfdc.readFloppySector(index, sector, layout: layout) } }
        case .hardDisk(let index):
            data = TMS9900CPU.shared.synchronized { hfdc.readHardDiskSector(index, sector) }
        }
        if let data = data {
            setBytes(data)
        } else {
            setBytes([])
            message = "Sector \(sector) can't be read."
        }
    }

    /// Writes the edited sector back to the disk (CPU paused only).
    func writeSector() {
        guard !TMS9900CPU.shared.isRunning, bytes.count == 256 else {
            return
        }
        let hfdc = self.hfdc
        let sector = self.sector
        let bytes = self.bytes
        let layout = self.layout
        let ok: Bool
        switch (selectedDrive) {
        case .floppy(let index):
            ok = layout.map { layout in TMS9900CPU.shared.synchronized { hfdc.writeFloppySector(index, sector, layout: layout, data: bytes) } } ?? false
        case .hardDisk(let index):
            ok = TMS9900CPU.shared.synchronized { hfdc.writeHardDiskSector(index, sector, data: bytes) }
        }
        if (ok) {
            loadSector()
            readCatalog()
            message = "Sector \(sector) written."
        } else {
            message = "Sector \(sector) can't be written (the disk may be write-protected)."
        }
    }

    /// Applies an edited row of hex bytes (CPU paused only).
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
        var newBytes = bytes
        for i in 0..<16 {
            newBytes[row * 16 + i] = values[i]
        }
        if (newBytes != bytes) {
            isModified = true
            message = "Not written yet."
        }
        setBytes(newBytes)
    }

    /// The disk's catalog, as the Quick Look preview shows it. Read when the disk is loaded and
    /// again after each write to it. Sectors are read one at a time, each under the CPU lock, so
    /// a running CPU is held up only briefly.
    func readCatalog() {
        let hfdc = self.hfdc
        if let index = DiskExplorerDrive.all.firstIndex(of: selectedDrive) {
            catalogWriteTime = hfdc.driveActivity[index].lastWrite
        }
        let reader: TISectorReader
        switch (selectedDrive) {
        case .floppy(let index):
            guard let layout = layout else {
                update(\.catalog, to: (loadedMedia == nil) ? "" : "No catalog")
                return
            }
            reader = LiveFloppyReader(hfdc: hfdc, index: index, layout: layout)
        case .hardDisk(let index):
            let count = TMS9900CPU.shared.synchronized { hfdc.hardDiskSectorCount(index) }
            guard count > 0 else {
                update(\.catalog, to: "")
                return
            }
            reader = LiveHardDiskReader(hfdc: hfdc, index: index, sectorCount: count)
        }
        update(\.catalog, to: TIDiskCatalog.read(reader)?.listing() ?? "No TI-99 file system found")
    }

    private func setBytes(_ newBytes: [UInt8]) {
        bytes = newBytes
        var newRows: [SectorRow] = []
        for row in 0..<(newBytes.count / 16) {
            let slice = newBytes[(row * 16)..<(row * 16 + 16)]
            let hex = slice.map { String(format: "%02X", $0) }.joined(separator: " ")
            let ascii = String(slice.map { ($0 >= 0x20 && $0 < 0x7f) ? Character(UnicodeScalar($0)) : "." })
            newRows.append(SectorRow(id: row, offset: String(format: "%02X", row * 16), hex: hex, ascii: ascii))
        }
        rows = newRows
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


/// Reads a hard disk's sectors through the CPU lock, one at a time.
private struct LiveHardDiskReader: TISectorReader {
    let hfdc: MyarcHFDC
    let index: Int
    let sectorCount: Int

    func readSector(_ sector: Int) -> [UInt8]? {
        return TMS9900CPU.shared.synchronized { hfdc.readHardDiskSector(index, sector) }
    }
}
