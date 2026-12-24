//
//  FolderDisk.swift
//  TiMac
//
//  A Mac folder in a drive (docs/folder-disks.md): makes its disk, and runs FolderSync when the
//  drive is idle, no TI file is open, and either side changed. DiskDrivesModel inserts and ejects it.
//

import Foundation


final class FolderDisk: @unchecked Sendable {

    enum Drive: Equatable {
        case floppy(Int)
        case hardDisk(Int)

        var name: String {
            switch self {
            case .floppy(let index): return "DSK\(index + 1)"
            case .hardDisk(let index): return "WDS\(index + 1)"
            }
        }
    }

    let url: URL
    let drive: Drive
    /// The folder can't be written, so the floppy is write-protected
    let isReadOnly: Bool
    /// A hard disk's image file, a scratch copy
    let imageURL: URL?
    /// Called on the main queue: the disk no longer holds the folder's files, and nothing more is copied
    var onReplaced: ((_ reason: String) -> Void)? = nil
    /// Called on the main queue with things to tell the user
    var onMessage: ((_ title: String, _ lines: [String]) -> Void)? = nil

    private let sync: FolderSync
    private let hfdc: MyarcHFDC
    private let queue = DispatchQueue(label: "com.webdeck.TiMac.folder-disk", qos: .utility)

    // Used on the queue
    /// A floppy's sectors as last saved by its drive
    private var image: FolderDiskImage
    private var savedWrites = 0
    private var checkedWrites = 0
    private var macChanged = false
    private var isStopped = false
    private var reportedNotes: [String: String] = [:]
    private var reportedFailure: String? = nil
    private var reportedFormat = false
    private var timer: DispatchSourceTimer? = nil
    private var events: FSEventStreamRef? = nil

    // Used on the CPU thread or in TMS9900CPU.synchronized
    private var writes = 0
    private var lastWrite = Date.distantPast
    /// Hard disk sectors written since the last complete check
    private var touched = Set<Int>()
    /// How long a hard disk must be quiet
    private static let hardDiskIdle: TimeInterval = 1

    /// Reads the folder and makes the disk. Throws FolderSync.TooBig when it can't be one.
    init(url: URL, drive: Drive, controller: DiskController, hfdc: MyarcHFDC) throws {
        self.url = url
        self.drive = drive
        self.hfdc = hfdc
        // Says why, when it can't be read
        _ = try FileManager.default.contentsOfDirectory(atPath: url.path)
        isReadOnly = !FileManager.default.isWritableFile(atPath: url.path)
        switch (drive) {
        case .floppy:
            sync = FolderSync(folder: url, media: .floppy(sizes: controller.folderFloppySizes, hasDirectories: controller.hasFloppyDirectories))
            image = try sync.build()
            imageURL = nil
        case .hardDisk(let index):
            sync = FolderSync(folder: url, media: .hardDisk)
            let disk = try sync.build()
            let folder = try FileManager.default.url(for: .cachesDirectory, in: .userDomainMask, appropriateFor: nil, create: true)
                .appendingPathComponent("Folder Disks")
            try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
            // A new name each time: the drive may still hold the last one
            let file = folder.appendingPathComponent("WDS\(index + 1) \(UUID().uuidString).chd")
            typealias Layout = FolderDiskFiles.HardDiskLayout
            try CHDFile.createHardDisk(url: file, cylinders: disk.sectorCount / (Layout.heads * Layout.sectorsPerTrack), heads: Layout.heads,
                                       sectors: Layout.sectorsPerTrack)
            let chd = try CHDFile(url: file, writable: true)
            try chd.writeUnits(0, bytes: disk.bytes.count, from: disk.bytes)
            chd.close()
            imageURL = file
            // The CHD is the disk from now on
            image = FolderDiskImage([])
        }
        reportedNotes = sync.notes
    }

    /// Removes hard disk images a crash left behind.
    static func removeOldImages() {
        guard let caches = FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask).first else { return }
        try? FileManager.default.removeItem(at: caches.appendingPathComponent("Folder Disks"))
    }

    /// What was left out of the disk or converted, one line per file
    var notes: [String] { return Self.lines(sync.notes) }

    private static func lines(_ notes: [String: String]) -> [String] {
        return notes.sorted { $0.key < $1.key }.map { "\($0.key): \($0.value)" }
    }

    /// The floppy's sectors, a V9T9 image. Before `start` or after `finish`.
    var floppyBytes: [UInt8] { return image.bytes }


    // MARK: The drive

    /// The drive saved its floppy, on the CPU thread.
    func floppyWasSaved(_ saved: FloppyImage) {
        writes += 1
        let count = writes
        queue.async { [self] in
            if let bytes = MyarcHFDC.completeDump(saved) {
                image = FolderDiskImage(bytes)
                savedWrites = count
            }
            // Else a track lacks sectors: `image` keeps the last whole disk, and stays out of date
        }
    }

    /// Hard disk sectors were written, on the CPU thread.
    func hardDiskWasWritten(_ sectors: Range<Int>) {
        writes += 1
        lastWrite = Date()
        touched.formUnion(sectors)
    }

    /// Whether the TI is using the drive. In TMS9900CPU.synchronized.
    private var isDriveBusy: Bool {
        switch (drive) {
        case .floppy(let index):
            guard !hfdc.floppies[index].isMotorOn else { return true }
            guard hfdc.floppies[index].isImageDirty else { return false }
            // Edited in the Disk Explorer: the drive only saves when its motor stops. The next check has it.
            hfdc.saveFloppy(index)
            return true
        case .hardDisk(let index):
            let quiet = hfdc.scheduler.now - hfdc.driveActivity[MyarcHFDC.floppyCount + index].lastAccess
            guard quiet >= Self.hardDiskIdle * 1e9 else { return true }
            // Tracks the drive hasn't written back yet
            hfdc.harddisks[index]?.flush()
            return Date().timeIntervalSince(lastWrite) < Self.hardDiskIdle
        }
    }

    private func write(_ changes: TIDiskWriter.Changes) -> Bool {
        switch (drive) {
        case .floppy(let index):
            guard let layout = hfdc.floppyLayout(index), hfdc.writeFloppySectors(index, changes, layout: layout, ignoringWriteProtect: true) else {
                return false
            }
            hfdc.saveFloppy(index)
            hfdc.folderChangeCounts[index] += 1
            return true
        case .hardDisk(let index):
            hfdc.folderChangeCounts[MyarcHFDC.floppyCount + index] += 1
            return hfdc.writeHardDiskSectors(index, changes)
        }
    }


    // MARK: Checking for changes

    /// Starts watching the folder and the drive, once the disk is inserted.
    func start() {
        queue.async { [self] in
            let timer = DispatchSource.makeTimerSource(queue: queue)
            timer.schedule(deadline: .now() + 1, repeating: 1, leeway: .milliseconds(200))
            timer.setEventHandler { [weak self] in self?.check() }
            timer.resume()
            self.timer = timer

            var context = FSEventStreamContext(version: 0, info: Unmanaged.passUnretained(self).toOpaque(), retain: nil, release: nil, copyDescription: nil)
            // Runs on `queue`, where `stop` also releases the stream
            let callback: FSEventStreamCallback = { _, info, _, _, _, _ in
                Unmanaged<FolderDisk>.fromOpaque(info!).takeUnretainedValue().macChanged = true
            }
            if let stream = FSEventStreamCreate(nil, callback, &context, [url.path] as CFArray, FSEventStreamEventId(kFSEventStreamEventIdSinceNow),
                                                0.5, FSEventStreamCreateFlags(kFSEventStreamCreateFlagNone)) {
                FSEventStreamSetDispatchQueue(stream, queue)
                FSEventStreamStart(stream)
                events = stream
            }
            // Anything that changed while the disk was made
            macChanged = true
        }
    }

    private func stop() {
        isStopped = true
        timer?.cancel()
        timer = nil
        if let stream = events {
            FSEventStreamStop(stream)
            FSEventStreamInvalidate(stream)
            FSEventStreamRelease(stream)
            events = nil
        }
    }

    /// The disk as last written, for FolderSync
    private func reader() -> TISectorReader? {
        guard let imageURL = imageURL else { return image }
        guard let chd = try? CHDFile(url: imageURL, writable: false), let geometry = try? chd.readGeometry() else { return nil }
        return TICHDSectors(chd: chd, geometry: geometry)
    }

    /// Copies changes both ways, if the drive is idle and no TI file is open.
    private func check() {
        guard !isStopped else { return }
        // Myarc's disk manager doesn't expect a hard disk to refuse, and retries until a reset
        if case .hardDisk(let index) = drive, !reportedFormat,
           TMS9900CPU.shared.synchronized({ hfdc.harddisks[index]?.hasRefusedFormat ?? false }) {
            reportedFormat = true
            tell("\(url.lastPathComponent) in \(drive.name) can't be formatted",
                 ["It's a folder on this Mac, and nothing was changed. If the TI keeps trying, reset the console."])
        }
        let state = TMS9900CPU.shared.synchronized { () -> (writes: Int, touched: Set<Int>)? in
            guard !isDriveBusy else { return nil }
            // The disk controller's copies of an open file's sectors would overwrite changes
            guard !DiskController.saved.hasOpenFiles(hfdc) else { return nil }
            return (writes, touched)
        }
        guard let state = state else { return }
        guard state.writes != checkedWrites || macChanged || sync.hasPendingDeletions else { return }
        if case .floppy = drive, savedWrites != state.writes {
            // Being saved, or a track lacks sectors
            return
        }
        guard let disk = reader() else { return }

        func isCurrent() -> Bool { return TMS9900CPU.shared.synchronized { writes == state.writes } }
        switch (sync.copyFromTI(disk, touched: imageURL == nil ? nil : state.touched, stillCurrent: isCurrent)) {
        case .done:
            checkedWrites = state.writes
            reportedFailure = nil
            TMS9900CPU.shared.synchronized {
                if (writes == state.writes) { touched = [] }
            }
        case .notYet:
            return
        case .failed(let message):
            if (reportedFailure != message) {
                reportedFailure = message
                tell("Unable to copy the TI's changes to \(url.lastPathComponent)", [message, "TiMac keeps trying while the disk is inserted."])
            }
            return
        case .replaced(let reason):
            replaced(reason)
            return
        }

        guard macChanged else { return }
        macChanged = false
        let (changes, commit) = sync.changesFromMac(disk)
        if (!changes.isEmpty) {
            let isWritten = TMS9900CPU.shared.synchronized {
                writes == state.writes && !isDriveBusy && !DiskController.saved.hasOpenFiles(hfdc) && write(changes)
            }
            guard isWritten else {
                macChanged = true
                return
            }
        }
        commit()
        if (imageURL == nil) {
            // A write-protected drive doesn't save it
            image.apply(changes)
        }
        let new = sync.notes.filter { reportedNotes[$0.key] != $0.value }
        reportedNotes = sync.notes
        if (!new.isEmpty) {
            tell("Some files in \(url.lastPathComponent) aren't on \(drive.name) as they are on the Mac", Self.lines(new))
        }
    }

    private func tell(_ title: String, _ lines: [String]) {
        DispatchQueue.main.async { [self] in onMessage?(title, lines) }
    }

    private func replaced(_ reason: String) {
        stop()
        DispatchQueue.main.async { [self] in onReplaced?(reason) }
    }

    /// Checks right away, before a saved state.
    func checkNow() {
        queue.sync { check() }
    }


    // MARK: Ejecting

    /// Copies the last changes, after the disk left the drive. Returns why the folder doesn't have
    /// everything that's on the disk, if so: offer to save the image, then call `discard`.
    func finish() -> String? {
        return queue.sync {
            let wasReplaced = isStopped
            stop()
            guard !wasReplaced else { return nil }
            if case .floppy = drive, savedWrites != writes {
                return "Some of its tracks lack sectors."
            }
            guard let disk = reader() else { return "Its image can't be read." }
            switch (sync.copyFromTI(disk, touched: imageURL == nil ? nil : touched, isFinal: true)) {
            case .done: return nil
            case .notYet(let reason), .failed(let reason), .replaced(let reason): return reason
            }
        }
    }

    /// Writes the disk as an image file, after `finish`.
    func saveImage(to file: URL) throws {
        if let imageURL = imageURL {
            if (FileManager.default.fileExists(atPath: file.path)) {
                try FileManager.default.removeItem(at: file)
            }
            try FileManager.default.copyItem(at: imageURL, to: file)
        } else {
            try Data(image.bytes).write(to: file)
        }
    }

    func discard() {
        if let imageURL = imageURL {
            try? FileManager.default.removeItem(at: imageURL)
        }
    }
}


// MARK: - What the disk controllers do with floppies and files

extension DiskController {
    /// The formats for a folder's floppy, smallest first: two-sided, and what the card's DSR reads
    var folderFloppySizes: [FolderSync.Media.FloppySize] {
        let double = [(40, 18), (80, 18)], high = [(80, 36)]
        let sizes = readsSingleDensityOnly ? [(40, 9)] : self == .hx5102 ? [(40, 18)] : self == .hfdc ? double + high : double
        return sizes.map { FolderSync.Media.FloppySize(tracks: $0.0, sectorsPerTrack: $0.1) }
    }

    /// Whether the card's DSR reads the three directories a floppy can have
    var hasFloppyDirectories: Bool { return self == .hfdc }

    /// Whether a TI program has a file open on any of the card's drives, from the DSR's own
    /// records. While one is open the DSR keeps the bitmap, the file index or the file's descriptor
    /// record in RAM, and writes them back over whatever is on the disk. In TMS9900CPU.synchronized.
    func hasOpenFiles(_ hfdc: MyarcHFDC) -> Bool {
        func isName(_ bytes: [UInt8]) -> Bool {
            return TIDiskWriter.isValidName(String(decoding: bytes, as: UTF8.self).trimmingCharacters(in: .whitespaces))
        }
        switch (self) {
        case .none:
            return false
        case .hx5102:
            return MemoryBus.shared.hx5102.hasOpenFiles
        case .tiFDC, .corcomp, .corcompRevA, .bwg:
            // The disk buffers in VDP RAM, after the address in >8370: >AA, their end, the CRU base and
            // how many files; then for each file 6 bytes, its descriptor record and a sector. The
            // name is cleared when the file is closed.
            let vram = VDP.current.vram.bytes
            func byte(_ address: UInt16) -> Int { return Int(MemoryBus.shared.readByte(address, ignoreSideEffects: true)) }
            let base = byte(0x8370) << 8 | byte(0x8371)
            guard base + 6 < vram.count, vram[base + 1] == 0xaa else { return false }
            return (0..<min(16, Int(vram[base + 5]))).contains { file in
                let name = base + 6 + 518 * file + 6
                return name < 0x4000 && name < vram.count && vram[name] != 0
            }
        case .myarcDDCC:
            // Up to six files in the card's RAM: the drive (0 when closed) 7 bytes before the
            // descriptor record
            let card = MemoryBus.shared.myarcDDCC
            return (0..<6).contains { file in
                let name = 0x2000 + 0x1d8 + 0x108 * file
                return (1...4).contains(card.dsrImageByte(name - 7)) && isName((0..<10).map { card.dsrImageByte(name + $0) })
            }
        case .hfdc:
            // Up to 14 files in the buffer RAM from the top down: >FF while open, >FE once written to, 0 when closed; >20 further on
            // the path's length and the path
            return (0..<14).contains { file in
                let record = 0x10000 + 0x3d5e - 0x252 * file
                guard hfdc.dsrImageByte(record) != 0, (5...40).contains(hfdc.dsrImageByte(record + 0x20)) else { return false }
                let device = String(decoding: (0..<3).map { hfdc.dsrImageByte(record + 0x21 + $0) }, as: UTF8.self)
                return ["DSK", "WDS"].contains(device.uppercased())
            }
        }
    }
}
