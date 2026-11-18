//
//  DiskExplorerViewModel.swift
//  TI994A
//
//  The Disk Explorer: the HFDC's drives with activity lights, and a sector editor for the
//  inserted disks. Sectors can be changed only while the CPU is paused.
//

import Foundation
import Observation


/// A drive of the HFDC.
enum DiskExplorerDrive: Hashable, Identifiable {
    case floppy(Int)
    case hardDisk(Int)

    static let all: [DiskExplorerDrive] = (0..<MyarcHFDC.floppyCount).map { .floppy($0) } + (0..<MyarcHFDC.hardDiskCount).map { .hardDisk($0) }

    var id: String { return name }

    var name: String {
        switch (self) {
        case .floppy(let index): return "DSK\(index + 1)"
        case .hardDisk(let index): return "WDS\(index + 1)"
        }
    }
}


/// The state of one drive's lights.
struct DriveStatus: Equatable {
    var isActive = false
    var isMotorOn = false
    var mediaName: String? = nil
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
    private static let activityHold: EmuTime = .msec(250)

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
    @ObservationIgnored private var hfdc: MyarcHFDC { return MemoryBus.shared.hfdc }

    func refresh() {
        isRefreshing = true
        defer { isRefreshing = false }

        let cpu = TMS9900CPU.shared
        update(\.isRunning, to: cpu.isRunning)

        let now = hfdc.scheduler.now
        let motorOn = hfdc.isMotorOn
        let disks = DiskDrivesModel.shared
        var newStatuses = statuses
        for (i, drive) in DiskExplorerDrive.all.enumerated() {
            switch (drive) {
            case .floppy(let index):
                newStatuses[i] = DriveStatus(isActive: now - hfdc.floppyActivity[index] < Self.activityHold,
                                             isMotorOn: motorOn, mediaName: disks.floppyNames[index])
            case .hardDisk(let index):
                newStatuses[i] = DriveStatus(isActive: now - hfdc.hardDiskActivity[index] < Self.activityHold,
                                             isMotorOn: disks.hardDiskNames[index] != nil, mediaName: disks.hardDiskNames[index])
            }
        }
        update(\.statuses, to: newStatuses)

        // A disk was inserted or ejected in the selected drive
        let media = status(of: selectedDrive).mediaName
        if (media != loadedMedia) {
            isRefreshing = false
            loadDisk()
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
        catalog = ""
        let hfdc = self.hfdc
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
            sectorCount = TMS9900CPU.shared.synchronized { hfdc.hardDiskSectorCount(index) }
            diskDescription = (sectorCount > 0) ? "\(sectorCount) sectors" : "No hard disk"
        }
        if (sector >= sectorCount) {
            sector = max(0, sectorCount - 1)
        }
        loadSector()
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

    /// The disk's catalog, as the Quick Look preview shows it.
    func readCatalog() {
        let hfdc = self.hfdc
        let layout = self.layout
        let reader: TISectorReader
        switch (selectedDrive) {
        case .floppy(let index):
            guard let layout = layout else {
                catalog = "No catalog"
                return
            }
            let dump = TMS9900CPU.shared.synchronized { hfdc.readFloppyDump(index, layout: layout) }
            reader = TISectorDump(bytes: dump)
        case .hardDisk(let index):
            let count = TMS9900CPU.shared.synchronized { hfdc.hardDiskSectorCount(index) }
            reader = LiveHardDiskReader(hfdc: hfdc, index: index, sectorCount: count)
        }
        catalog = TIDiskCatalog.read(reader)?.listing() ?? "No TI-99 file system found"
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


/// Reads a hard disk's sectors through the CPU lock, one at a time.
private struct LiveHardDiskReader: TISectorReader {
    let hfdc: MyarcHFDC
    let index: Int
    let sectorCount: Int

    func readSector(_ sector: Int) -> [UInt8]? {
        return TMS9900CPU.shared.synchronized { hfdc.readHardDiskSector(index, sector) }
    }
}
