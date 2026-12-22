//
//  FolderSync.swift
//  TiMac
//
//  Keeps a Mac folder and the TI disk made from it the same (docs/folder-disks.md). It compares both
//  with what they last held, so it doesn't matter how the TI wrote. It knows nothing of drives or
//  the CPU: FolderDisk decides when it runs. Use it from one queue.
//

import CryptoKit
import Foundation


/// A disk's sectors in memory, or a disk with changes laid over it.
final class FolderDiskImage: TISectorReader {
    private(set) var bytes: [UInt8]
    init(_ bytes: [UInt8]) { self.bytes = bytes }

    var sectorCount: Int { return bytes.count / 256 }

    func readSector(_ sector: Int) -> [UInt8]? {
        guard sector >= 0, sector < sectorCount else { return nil }
        return Array(bytes[(sector * 256)..<(sector * 256 + 256)])
    }

    func apply(_ changes: TIDiskWriter.Changes) {
        for (sector, data) in changes where sector < sectorCount {
            bytes.replaceSubrange((sector * 256)..<(sector * 256 + 256), with: data)
        }
    }
}

private final class OverlaidDisk: TISectorReader {
    let disk: TISectorReader
    private(set) var written: [Int: [UInt8]] = [:]
    init(_ disk: TISectorReader) { self.disk = disk }

    var sectorCount: Int { return disk.sectorCount }
    func readSector(_ sector: Int) -> [UInt8]? { return written[sector] ?? disk.readSector(sector) }
    func apply(_ changes: TIDiskWriter.Changes) { changes.forEach { written[$0.sector] = $0.data } }
}


final class FolderSync {

    enum Media: Equatable {
        /// The formats to try, smallest first, and whether the controller reads directories on floppies
        case floppy(sizes: [FloppySize], hasDirectories: Bool)
        case hardDisk

        struct FloppySize: Equatable {
            let tracks: Int
            let sectorsPerTrack: Int
            var sectorCount: Int { return tracks * 2 * sectorsPerTrack }
        }
    }

    /// Why a folder can't be this disk
    struct TooBig: Error {
        let message: String
    }

    enum Result: Equatable {
        case done
        /// The file system is halfway through a change: try again later
        case notYet(String)
        /// A Mac file couldn't be written: try again later
        case failed(String)
        /// The disk no longer holds the folder's files: the folder was left alone
        case replaced(String)
    }

    /// A Mac file's identity, size and date: when they're the same, so are its contents
    private struct Stamp: Equatable {
        let size: Int
        let modified: Date
        let inode: UInt64
        let isLocked: Bool
    }

    private struct Entry {
        /// Relative to the folder
        var macPath: String
        var format: FolderFileFormat
        var stamp: Stamp
        /// What the TI file holds (its type and data), and its descriptor record as last seen
        var hash: SHA256.Digest
        var fdr: [UInt8]
        var isProtected: Bool
        /// Since when the file has been gone from the TI disk
        var missingSince: Date? = nil
    }

    let folder: URL
    let media: Media
    /// By TI path: "NAME" or "DIR.NAME"
    private var files: [String: Entry] = [:]
    /// Directories' Mac paths by TI path
    private var directories: [String: String] = [:]
    private var directoriesMissingSince: [String: Date] = [:]
    /// The fields of the VIB that formatting sets
    private var vib: [UInt8] = []
    /// Mac files that aren't on the disk, or not as their names suggest, and why
    private(set) var notes: [String: String] = [:]
    /// How long a file must be gone before it goes to the Trash: some software saves a file by
    /// deleting it first
    var deletionDelay: TimeInterval = 5
    /// Puts a deleted file in the Trash (the check script replaces it)
    var trash: (URL) throws -> Void = { try FileManager.default.trashItem(at: $0, resultingItemURL: nil) }

    init(folder: URL, media: Media) {
        self.folder = folder
        self.media = media
    }

    var volumeName: String {
        let name = FolderDiskFiles.tiName(folder.lastPathComponent)
        return TIDiskWriter.isValidName(name) ? name : "FOLDER"
    }

    private var isHardDisk: Bool { return media == .hardDisk }
    private var usesDirectories: Bool {
        if case .floppy(_, let hasDirectories) = media { return hasDirectories }
        return true
    }


    // MARK: The Mac folder

    private struct MacItem {
        let path: String
        let stamp: Stamp
        let isDirectory: Bool
        var name: String { return (path as NSString).lastPathComponent }
        var parent: String { return (path as NSString).deletingLastPathComponent }
    }

    /// More files than a hard disk has allocation units
    private static let mostItems = 0xf800

    private func url(_ path: String) -> URL { return folder.appendingPathComponent(path) }

    private func stamp(_ path: String) -> Stamp? {
        guard let a = try? FileManager.default.attributesOfItem(atPath: url(path).path) else { return nil }
        return Stamp(size: (a[.size] as? Int) ?? 0, modified: (a[.modificationDate] as? Date) ?? .distantPast,
                     inode: (a[.systemFileNumber] as? UInt64) ?? 0, isLocked: (a[.immutable] as? Bool) ?? false)
    }

    /// Everything the TI can see, parents first and each folder in name order: no hidden files,
    /// packages or symbolic links. Nil when the folder can't be read, which isn't the same as empty,
    /// or holds more than any disk could.
    private func scan() -> [MacItem]? {
        var items: [MacItem] = []
        func add(_ parent: String) -> Bool {
            guard let names = try? FileManager.default.contentsOfDirectory(atPath: parent.isEmpty ? folder.path : url(parent).path) else {
                return false
            }
            for name in names.sorted() where !name.hasPrefix(".") {
                guard items.count < Self.mostItems else { return false }
                let path = parent.isEmpty ? name : "\(parent)/\(name)"
                guard let values = try? url(path).resourceValues(forKeys: [.isRegularFileKey, .isDirectoryKey, .isPackageKey, .isSymbolicLinkKey, .isHiddenKey]),
                      values.isSymbolicLink != true, values.isHidden != true, values.isPackage != true, let stamp = stamp(path) else {
                    continue
                }
                if (values.isDirectory == true) {
                    if (!usesDirectories) {
                        notes[path] = "folder left out: this disk controller has no directories on floppies"
                        continue
                    }
                    items.append(MacItem(path: path, stamp: stamp, isDirectory: true))
                    // A subfolder that can't be read must not look empty
                    guard add(path) else { return false }
                } else if (values.isRegularFile == true) {
                    items.append(MacItem(path: path, stamp: stamp, isDirectory: false))
                }
            }
            return true
        }
        return add("") ? items : nil
    }

    private func load(_ item: MacItem) throws -> (file: TIFilesImage, format: FolderFileFormat) {
        guard item.stamp.size <= FolderDiskFiles.largestFile * 256 else {
            throw TIDiskWriteError(message: "left out: a TI file holds 16 MB at most")
        }
        let decoded: (file: TIFilesImage, format: FolderFileFormat, note: String?)
        do {
            decoded = FolderDiskFiles.decode([UInt8](try Data(contentsOf: url(item.path))), fileName: item.name)
        } catch {
            throw TIDiskWriteError(message: "left out: \(error.localizedDescription)")
        }
        notes[item.path] = decoded.note.map { "shown as text, not a program: \($0)" }
        return (decoded.file.protected(item.stamp.isLocked), decoded.format)
    }


    // MARK: Building the disk

    /// Reads the folder and lays its files out on a new disk.
    func build() throws -> FolderDiskImage {
        notes = [:]
        guard let items = scan() else {
            throw TooBig(message: "The folder can't be read, or holds too many files.")
        }
        // Before reading them: text takes up to twice its size, for lines of one character
        let size = items.reduce(0) { $0 + ($1.isDirectory || $1.stamp.size > FolderDiskFiles.largestFile * 256 ? 0 : $1.stamp.size) }
        let capacity = isHardDisk ? 248 << 20 : 1440 << 10
        guard size <= capacity * 2 else {
            throw TooBig(message: "It holds \(size >> 20) MB, and a \(isHardDisk ? "hard disk" : "floppy") holds \(isHardDisk ? "248 MB" : "1.44 MB") at most.")
        }
        files = [:]
        directories = [:]
        takenNames = [:]
        var loaded: [(item: MacItem, file: TIFilesImage, format: FolderFileFormat)] = []
        for item in items where !item.isDirectory {
            do {
                let (file, format) = try load(item)
                loaded.append((item, file, format))
            } catch let error as TIDiskWriteError {
                notes[item.path] = error.message
            }
        }
        let folders = items.filter(\.isDirectory)
        func sectors(_ auSize: Int) -> Int {
            // A descriptor for each file and two sectors for each directory, in allocation units
            return loaded.reduce(0) { $0 + (1 + ($1.file.sectors + auSize - 1) / auSize) * auSize } + folders.count * 2 * auSize
        }

        let image: FolderDiskImage
        switch (media) {
        case .floppy(let sizes, _):
            let nested = folders.contains { !$0.parent.isEmpty }
            guard folders.count <= 3, !nested else {
                throw TooBig(message: "A floppy holds up to three folders, with only files in them.")
            }
            let counts = Dictionary(grouping: loaded, by: { $0.item.parent }).mapValues(\.count)
            guard counts.values.allSatisfy({ $0 <= 127 }) else {
                throw TooBig(message: "It has \(counts.values.max()!) files, and a floppy holds up to 127 in a folder.")
            }
            func used(_ size: Media.FloppySize) -> Int {
                let auSize = max(1, (size.sectorCount + 1599) / 1600)
                return 2 + sectors(auSize)
            }
            guard let size = sizes.first(where: { used($0) <= $0.sectorCount }) else {
                let largest = sizes.last!
                throw TooBig(message: "Its files need \(used(largest) / 4) KB, and the largest floppy this disk controller reads holds \(largest.sectorCount / 4) KB (\((used(largest) - largest.sectorCount + 3) / 4) KB too much).")
            }
            image = FolderDiskImage(FolderDiskFiles.blankFloppy(name: volumeName, tracks: size.tracks, sectorsPerTrack: size.sectorsPerTrack))
        case .hardDisk:
            // At least 20 MB free, for what the TI and the Mac add
            guard let layout = FolderDiskFiles.HardDiskLayout.fitting(free: 20 * 4096, { 65 + $0 + sectors($0) }) else {
                throw TooBig(message: "Its files need \(sectors(16) / 4096) MB, and an HFDC hard disk holds 248 MB.")
            }
            image = FolderDiskImage(FolderDiskFiles.blankHardDisk(name: volumeName, layout: layout))
        }
        vib = image.readSector(0)!
        for item in folders {
            attempt(item.path) { try addDirectory(item, to: image) { image.apply($0) } }
        }
        for (item, file, format) in loaded {
            attempt(item.path) { try add(item, file, format, to: image) { image.apply($0) } }
        }
        return image
    }

    /// Runs one file's change; a failure is noted and leaves the file off the disk.
    private func attempt(_ path: String, _ change: () throws -> Void) {
        do {
            try change()
        } catch let error as TIDiskWriteError {
            notes[path] = "left out: \(error.message)"
        } catch {
            notes[path] = "left out: \(error.localizedDescription)"
        }
    }

    /// The TI path of the directory for a Mac folder; nil when it isn't on the disk
    private func tiDirectory(_ macPath: String) -> String? {
        return macPath.isEmpty ? "" : directories.first { $0.value == macPath }?.key
    }

    private static func join(_ directory: String, _ name: String) -> String {
        return directory.isEmpty ? name : "\(directory).\(name)"
    }
    private static func split(_ path: String) -> (directory: String, name: String) {
        guard let dot = path.lastIndex(of: ".") else { return ("", path) }
        return (String(path[..<dot]), String(path[path.index(after: dot)...]))
    }

    /// The directory at a TI path, without its files: enough to add to it.
    private func locate(_ path: String, on disk: TISectorReader) throws -> TIDiskDirectory {
        let missing = TIDiskWriteError(message: "its directory isn't on the disk")
        guard let vib = disk.readSector(0) else { throw missing }
        func word(_ b: [UInt8], _ i: Int) -> Int { return Int(b[i]) << 8 | Int(b[i + 1]) }
        func name(_ b: [UInt8], _ i: Int) -> String { return String(decoding: b[i..<(i + 10)], as: UTF8.self).trimmingCharacters(in: .whitespaces) }
        if (!isHardDisk) {
            guard !path.isEmpty else { return TIDiskDirectory(name: name(vib, 0), files: [], subdirectories: []) }
            guard let slot = (0..<3).first(where: { word(vib, 0x1e + $0 * 12) > 1 && name(vib, 0x14 + $0 * 12) == path }) else { throw missing }
            return TIDiskDirectory(name: path, files: [], subdirectories: [], ddrSector: 0, fdirSector: word(vib, 0x1e + slot * 12))
        }
        let auSize = Int(vib[0x10] >> 4) + 1
        var ddr = vib, sector = 0
        for component in path.split(separator: ".") {
            let next = (0..<min(Int(ddr[0x17]), 114)).map { word(ddr, 0x1c + $0 * 2) * auSize }
                .first { disk.readSector($0).map { name($0, 0) } == String(component) }
            guard let found = next, let contents = disk.readSector(found) else { throw missing }
            (ddr, sector) = (contents, found)
        }
        return TIDiskDirectory(name: path.isEmpty ? name(vib, 0) : Self.split(path).name, files: [], subdirectories: [],
                               ddrSector: sector, fdirSector: word(ddr, 0x18) * auSize)
    }

    /// The writer only looks at whether the disk is a hard disk
    private var emptyCatalog: TIDiskCatalog {
        return TIDiskCatalog(volumeName: "", isHardDisk: isHardDisk, totalSectors: 0, usedSectors: 0, geometry: "",
                             root: TIDiskDirectory(name: "", files: [], subdirectories: []))
    }

    /// The names in use in each directory, while files are added
    private var takenNames: [String: Set<String>] = [:]

    private func collectTakenNames() {
        takenNames = Dictionary(grouping: (Array(files.keys) + Array(directories.keys)).map(Self.split), by: \.directory)
            .mapValues { Set($0.map(\.name)) }
    }

    /// A Mac item's TI path, unique in its directory
    private func newTIPath(_ item: MacItem) throws -> (directory: String, name: String) {
        guard let directory = tiDirectory(item.parent) else {
            throw TIDiskWriteError(message: "its folder isn't on the disk")
        }
        let name = FolderDiskFiles.uniqueTIName(FolderDiskFiles.tiName(item.name), taken: takenNames[directory] ?? [])
        return (directory, name)
    }

    private func addDirectory(_ item: MacItem, to disk: TISectorReader, apply: (TIDiskWriter.Changes) -> Void) throws {
        let (parent, name) = try newTIPath(item)
        apply(try TIDiskWriter.createDirectory(named: name, in: locate(parent, on: disk), disk: disk, catalog: emptyCatalog))
        directories[Self.join(parent, name)] = item.path
        takenNames[parent, default: []].insert(name)
    }

    /// Puts a Mac file on the disk, in place of the one at `path` when it's given.
    private func add(_ item: MacItem, _ file: TIFilesImage, _ format: FolderFileFormat, replacing path: String? = nil,
                     to disk: TISectorReader, apply: (TIDiskWriter.Changes) -> Void) throws {
        let (directory, name) = try path.map(Self.split) ?? newTIPath(item)
        let changes = try TIDiskWriter.importFile(file, name: name, disk: disk, catalog: emptyCatalog, directory: locate(directory, on: disk),
                                                  replacing: path != nil, date: item.stamp.modified)
        apply(changes)
        // The descriptor record is the changed sector with the file's name, count and flags
        let fdr = changes.first { change in
            change.data.starts(with: Array(name.utf8) + [UInt8](repeating: 0x20, count: 10 - name.utf8.count))
                && change.data[0x0c] == file.flags && Int(change.data[0x0e]) << 8 | Int(change.data[0x0f]) == file.sectors
        }?.data ?? []
        files[Self.join(directory, name)] = Entry(macPath: item.path, format: format, stamp: item.stamp, hash: file.contentHash, fdr: fdr,
                                                  isProtected: item.stamp.isLocked)
        takenNames[directory, default: []].insert(name)
    }


    // MARK: TI to Mac

    private struct TIFile {
        let file: TIDiskFile
        let path: String
        var image: TIFilesImage?
        var hash: SHA256.Digest
    }

    /// Copies what the TI changed to the folder. `touched` is the sectors written since the last
    /// time this returned `.done`; nil checks every file. `stillCurrent` is asked before the first
    /// Mac file changes. `isFinal` doesn't wait to see whether deleted files come back.
    func copyFromTI(_ disk: TISectorReader, touched: Set<Int>? = nil, isFinal: Bool = false, now: Date = Date(),
                    stillCurrent: () -> Bool = { true }) -> Result {
        guard let sector0 = disk.readSector(0) else { return .notYet("The disk can't be read.") }
        // Everything formatting sets but the names, the bitmap and the floppy's directory slots
        let fields = isHardDisk ? [0x0a, 0x0b, 0x0c, 0x10] : Array(0x0a...0x0f) + Array(0x11...0x13)
        guard fields.allSatisfy({ sector0[$0] == vib[$0] }) else {
            return .replaced("The TI copied another disk over it, or damaged its file system.")
        }
        guard let catalog = TIDiskCatalog.read(disk), !catalog.isPSystem, catalog.isHardDisk == isHardDisk else {
            return .replaced("It no longer has a TI file system.")
        }

        // The TI's files, read again where they may have changed
        var current: [String: TIFile] = [:]
        var currentDirectories: [String] = []
        var problem: String? = nil
        func collect(_ directory: TIDiskDirectory, _ path: String) {
            for file in directory.files {
                let filePath = Self.join(path, file.name)
                guard TIDiskWriter.isValidName(file.name), current[filePath] == nil else {
                    problem = problem ?? "\(filePath) is listed twice or has an invalid name"
                    continue
                }
                let known = files[filePath]
                if let known = known, let touched = touched, known.fdr == file.fdr, touched.isDisjoint(with: file.dataSectors),
                   touched.isDisjoint(with: file.continuationFDRs) {
                    current[filePath] = TIFile(file: file, path: filePath, image: nil, hash: known.hash)
                } else if let bytes = TIDiskCatalog.tifiles(file, disk), let image = TIFilesImage.parse(bytes).image {
                    current[filePath] = TIFile(file: file, path: filePath, image: image, hash: image.contentHash)
                } else {
                    problem = problem ?? "\(filePath) can't be read"
                }
            }
            for sub in directory.subdirectories {
                let subPath = Self.join(path, sub.name)
                guard TIDiskWriter.isValidName(sub.name), !currentDirectories.contains(subPath) else {
                    problem = problem ?? "directory \(subPath) is listed twice or has an invalid name"
                    continue
                }
                currentDirectories.append(subPath)
                collect(sub, subPath)
            }
        }
        collect(catalog.root, "")

        // One pass that loses every file isn't deleting: a delete a second is
        let allGone = files.values.filter { $0.missingSince == nil }.count >= 2 && files.keys.allSatisfy { current[$0] == nil }
        if (allGone && Set(files.values.map(\.hash)).isDisjoint(with: current.values.map(\.hash))) {
            return .replaced("All its files disappeared at once.")
        }
        if let problem = problem ?? inconsistency(catalog) {
            return .notYet(problem)
        }
        guard stillCurrent() else { return .notYet("The TI is using the disk") }

        do {
            try update(current, directories: currentDirectories, isFinal: isFinal, now: now)
        } catch {
            return .failed((error as? TIDiskWriteError)?.message ?? error.localizedDescription)
        }
        return .done
    }

    /// Files that share sectors, or whose sectors the bitmap says are free
    private func inconsistency(_ catalog: TIDiskCatalog) -> String? {
        let map = catalog.map
        var owners: [Int: String] = [:]
        for (index, file) in map.files.enumerated() {
            let name = map.fullName(index)
            for sector in Set([file.fdrSector] + file.continuationFDRs + file.dataSectors) {
                if let other = owners.updateValue(name, forKey: sector) {
                    return "\(other) and \(name) share a sector"
                }
                // A floppy's bitmap has a bit per allocation unit too, on disks over 1600 sectors
                let unit = sector / (isHardDisk ? map.auSize : max(1, (catalog.totalSectors + 1599) / 1600))
                if (unit < map.used.count && !map.used[unit]) {
                    return "\(name) has a sector that's marked free"
                }
            }
        }
        return nil
    }

    /// Makes the folder match the TI's files.
    private func update(_ current: [String: TIFile], directories currentDirectories: [String], isFinal: Bool, now: Date) throws {
        // Directories, parents first. One that vanished as another with the same files appeared was renamed.
        func contents(_ path: String, _ hashes: [(String, SHA256.Digest)]) -> Set<String> {
            return Set(hashes.filter { $0.0.hasPrefix(path + ".") }.map { "\($0.0.dropFirst(path.count + 1)) \($0.1)" })
        }
        for path in currentDirectories where directories[path] == nil {
            let (parent, name) = Self.split(path)
            guard let macParent = parent.isEmpty ? "" : directories[parent] else { continue }
            let new = contents(path, current.map { ($0.key, $0.value.hash) })
            let old = directories.keys.first {
                !currentDirectories.contains($0) && Self.split($0).directory == parent && contents($0, files.map { ($0.key, $0.value.hash) }) == new
            }
            let macName = FolderDiskFiles.uniqueMacName(FolderDiskFiles.macName(name), in: url(macParent))
            let macPath = macParent.isEmpty ? macName : "\(macParent)/\(macName)"
            if let old = old, let oldMacPath = directories[old] {
                try FileManager.default.moveItem(at: url(oldMacPath), to: url(macPath))
                renameDirectory(old, to: path, macPath: oldMacPath, to: macPath)
            } else {
                try FileManager.default.createDirectory(at: url(macPath), withIntermediateDirectories: false)
                directories[path] = macPath
            }
        }

        // Renamed files: gone from one name, the same under another
        for (path, entry) in files where current[path] == nil {
            guard let new = current.values.first(where: { files[$0.path] == nil && $0.hash == entry.hash }),
                  stamp(entry.macPath) == entry.stamp else { continue }
            let (directory, name) = Self.split(new.path)
            guard let macDirectory = directory.isEmpty ? "" : directories[directory] else { continue }
            let macName = FolderDiskFiles.uniqueMacName(FolderDiskFiles.macName(name), in: url(macDirectory))
            let macPath = macDirectory.isEmpty ? macName : "\(macDirectory)/\(macName)"
            try unlocked(entry.macPath) { try FileManager.default.moveItem(at: url(entry.macPath), to: url(macPath)) }
            var moved = entry
            moved.macPath = macPath
            moved.missingSince = nil
            moved.stamp = stamp(macPath) ?? entry.stamp
            files[path] = nil
            files[new.path] = moved
            // Text called README would come back as another type: keep the type in a header
            let bytes = [UInt8](try Data(contentsOf: url(macPath)))
            if (FolderDiskFiles.decode(bytes, fileName: macName).format != entry.format), let image = new.image {
                try write(image, new, macPath: macPath, preferred: entry.format, old: bytes)
            }
        }

        for (path, tiFile) in current.sorted(by: { $0.key < $1.key }) {
            guard var entry = files[path] else {
                // A new file
                guard let image = tiFile.image else { continue }
                let (directory, name) = Self.split(path)
                guard let macDirectory = directory.isEmpty ? "" : directories[directory] else { continue }
                let macName = FolderDiskFiles.uniqueMacName(FolderDiskFiles.macName(name), in: url(macDirectory))
                try write(image, tiFile, macPath: macDirectory.isEmpty ? macName : "\(macDirectory)/\(macName)", preferred: .tifiles, old: nil)
                continue
            }
            if (entry.hash != tiFile.hash), let image = tiFile.image {
                var old = try? [UInt8](Data(contentsOf: url(entry.macPath)))
                if let bytes = old, stamp(entry.macPath) != entry.stamp {
                    // Both changed it: the Mac's goes beside the TI's, unless they agree
                    let mac = FolderDiskFiles.decode(bytes, fileName: (entry.macPath as NSString).lastPathComponent).file
                    if (mac.contentHash != entry.hash && mac.contentHash != tiFile.hash) {
                        try keepMacCopy(entry.macPath)
                        old = nil
                    }
                }
                try write(image, tiFile, macPath: entry.macPath, preferred: entry.format, old: old)
                continue
            }
            entry.missingSince = nil
            entry.fdr = tiFile.file.fdr
            if (entry.isProtected != tiFile.file.isProtected) {
                try? FileManager.default.setAttributes([.immutable: tiFile.file.isProtected], ofItemAtPath: url(entry.macPath).path)
                entry.isProtected = tiFile.file.isProtected
                // The next Mac scan mustn't take this for a change
                if let new = stamp(entry.macPath), new.modified == entry.stamp.modified, new.size == entry.stamp.size {
                    entry.stamp = new
                }
            }
            files[path] = entry
        }

        // Deleted files and directories, once they've stayed away
        for (path, var entry) in files where current[path] == nil {
            let since = entry.missingSince ?? now
            entry.missingSince = since
            files[path] = entry
            guard isFinal || now.timeIntervalSince(since) >= deletionDelay else { continue }
            // One the Mac changed meanwhile stays, and goes back on the disk as a new file
            if (stamp(entry.macPath) == entry.stamp) {
                try unlocked(entry.macPath) { try trash(url(entry.macPath)) }
            }
            files[path] = nil
        }
        for (path, macPath) in directories.sorted(by: { $0.key.count > $1.key.count }) where !currentDirectories.contains(path) {
            let since = directoriesMissingSince[path] ?? now
            directoriesMissingSince[path] = since
            guard isFinal || now.timeIntervalSince(since) >= deletionDelay else { continue }
            // Not while it holds anything the TI couldn't see
            let left = (try? FileManager.default.contentsOfDirectory(atPath: url(macPath).path)) ?? []
            if (left.allSatisfy { $0 == ".DS_Store" }) {
                try? trash(url(macPath))
            }
            directories[path] = nil
        }
        directoriesMissingSince = directoriesMissingSince.filter { directories[$0.key] != nil && !currentDirectories.contains($0.key) }
    }

    /// Whether a deletion is waiting to be sure of
    var hasPendingDeletions: Bool {
        return files.values.contains { $0.missingSince != nil } || !directoriesMissingSince.isEmpty
    }

    private func renameDirectory(_ old: String, to new: String, macPath oldMac: String, to newMac: String) {
        func moved(_ path: String, _ from: String, _ to: String, _ separator: String) -> String {
            return path == from ? to : path.hasPrefix(from + separator) ? to + path.dropFirst(from.count) : path
        }
        directories = Dictionary(uniqueKeysWithValues: directories.map { (moved($0, old, new, "."), moved($1, oldMac, newMac, "/")) })
        files = Dictionary(uniqueKeysWithValues: files.map { path, entry in
            var entry = entry
            entry.macPath = moved(entry.macPath, oldMac, newMac, "/")
            return (moved(path, old, new, "."), entry)
        })
    }

    private func keepMacCopy(_ path: String) throws {
        let name = (path as NSString).lastPathComponent, parent = url((path as NSString).deletingLastPathComponent)
        let ext = (name as NSString).pathExtension
        let copy = (name as NSString).deletingPathExtension + " (Mac copy)" + (ext.isEmpty ? "" : ".\(ext)")
        try unlocked(path) {
            try FileManager.default.moveItem(at: url(path), to: parent.appendingPathComponent(FolderDiskFiles.uniqueMacName(copy, in: parent)))
        }
    }

    /// Unlocks a file for a change that a lock would refuse.
    private func unlocked(_ path: String, _ change: () throws -> Void) throws {
        if (stamp(path)?.isLocked == true) {
            try FileManager.default.setAttributes([.immutable: false], ofItemAtPath: url(path).path)
        }
        try change()
    }

    private func write(_ image: TIFilesImage, _ tiFile: TIFile, macPath: String, preferred: FolderFileFormat, old: [UInt8]?) throws {
        let fileName = (macPath as NSString).lastPathComponent
        let (bytes, format) = FolderDiskFiles.encode(image, tiName: tiFile.file.name, fileName: fileName, preferred: preferred, replacing: old)
        try unlocked(macPath) { try Data(bytes).write(to: url(macPath), options: .atomic) }
        if (tiFile.file.isProtected) {
            try? FileManager.default.setAttributes([.immutable: true], ofItemAtPath: url(macPath).path)
        }
        guard let stamp = stamp(macPath) else {
            throw TIDiskWriteError(message: "\(fileName) disappeared after it was written")
        }
        files[tiFile.path] = Entry(macPath: macPath, format: format, stamp: stamp, hash: tiFile.hash, fdr: tiFile.file.fdr,
                                   isProtected: tiFile.file.isProtected)
    }


    // MARK: Mac to TI

    /// The sector changes that bring the Mac's changes to the disk. Call it when `copyFromTI` has
    /// just returned `.done` for the same disk. The changes count as made only once `commit` is
    /// called, so if the TI used the disk meanwhile, drop them and ask again.
    func changesFromMac(_ disk: TISectorReader) -> (changes: TIDiskWriter.Changes, commit: () -> Void) {
        // The work is done on copies, put back unless it's committed
        let saved = (files, directories, notes)
        defer { (files, directories, notes) = saved }
        let overlay = OverlaidDisk(disk)
        notes = [:]
        guard let items = scan() else {
            return ([], {})
        }
        let macPaths = Set(items.map(\.path))

        // Gone from the Mac. Files the TI deleted, waiting for the Trash, are left alone.
        let goneFiles = files.filter { $0.value.missingSince == nil && !macPaths.contains($0.value.macPath) }.keys
        let goneDirectories = directories.filter { !macPaths.contains($0.value) && directoriesMissingSince[$0.key] == nil }.keys
        if (!goneFiles.isEmpty || !goneDirectories.isEmpty) {
            for path in goneFiles {
                attempt(path) {
                    guard let catalog = TIDiskCatalog.read(overlay), let directory = Self.directory(Self.split(path).directory, in: catalog),
                          let file = directory.files.first(where: { $0.name == Self.split(path).name }) else { return }
                    overlay.apply(try TIDiskWriter.deleteFile(file, in: directory, disk: overlay, catalog: catalog))
                }
                files[path] = nil
            }
            // Children first
            for path in goneDirectories.sorted(by: { $0.count > $1.count }) {
                attempt(path) {
                    guard let catalog = TIDiskCatalog.read(overlay), let parent = Self.directory(Self.split(path).directory, in: catalog),
                          let directory = Self.directory(path, in: catalog) else { return }
                    overlay.apply(try TIDiskWriter.deleteDirectory(directory, in: parent, disk: overlay, catalog: catalog))
                }
                directories[path] = nil
            }
        }

        collectTakenNames()
        let byMacPath = Dictionary(uniqueKeysWithValues: files.map { ($0.value.macPath, $0.key) })
        let macDirectories = Set(directories.values)
        for item in items {
            if (item.isDirectory) {
                if (!macDirectories.contains(item.path)) {
                    attempt(item.path) { try addDirectory(item, to: overlay) { overlay.apply($0) } }
                }
                continue
            }
            let path = byMacPath[item.path]
            if let path = path, let entry = files[path], entry.stamp == item.stamp || entry.missingSince != nil {
                notes[item.path] = saved.2[item.path]
                continue
            }
            attempt(item.path) {
                let (file, format) = try load(item)
                if let path = path, let entry = files[path], entry.hash == file.contentHash, entry.isProtected == item.stamp.isLocked {
                    // Only its date changed
                    files[path]!.stamp = item.stamp
                    files[path]!.format = format
                    return
                }
                try add(item, file, format, replacing: path, to: overlay) { overlay.apply($0) }
            }
        }

        let result = (files, directories, notes)
        let changes = overlay.written.sorted { $0.key < $1.key }.map { (sector: $0.key, data: $0.value) }
        return (changes, { [self] in (files, directories, notes) = result })
    }

    private static func directory(_ path: String, in catalog: TIDiskCatalog) -> TIDiskDirectory? {
        return path.split(separator: ".").reduce(catalog.root) { directory, name in
            directory?.subdirectories.first { $0.name == name }
        }
    }
}


private extension TIFilesImage {
    /// What makes the file the same for the TI: its type and data, but not its name, whether it's
    /// protected, or the flag that it changed since its last backup
    var contentHash: SHA256.Digest {
        var hash = SHA256()
        hash.update(data: [flags & 0xe7, recordsPerSector, UInt8((sectors >> 8) & 0xff), UInt8(sectors & 0xff), eofOffset, recordLength,
                           level3.0, level3.1])
        hash.update(data: data)
        return hash.finalize()
    }

    func protected(_ isProtected: Bool) -> TIFilesImage {
        return TIFilesImage(name: name, flags: isProtected ? flags | 0x08 : flags & ~0x08, recordsPerSector: recordsPerSector, sectors: sectors,
                            eofOffset: eofOffset, recordLength: recordLength, level3: level3, data: data)
    }
}
