//
//  LibraryScanner.swift
//  TiMac
//
//  Brings the library's index up to date with its folders, off the main thread: new and changed
//  files are read for their titles and contents, moved ones keep what the user added to them.
//

import CryptoKit
import Foundation

struct LibraryScanSummary: Equatable {
    var added = 0
    var changed = 0
    var moved = 0
    var missing = 0
    var total = 0

    var text: String {
        let changes = [(added, "added"), (changed, "changed"), (moved, "moved"), (missing, "missing")].filter { $0.0 > 0 }.map { "\($0.0) \($0.1)" }
        return "\(total) items" + (changes.isEmpty ? ", nothing changed" : ": " + changes.joined(separator: ", "))
    }
}

/// A file or .bin set found on disk
struct LibraryFile {
    var kind: LibraryKind
    var path: String
    var companions: [String] = []
    var size: Int64 = 0
    var modified = 0.0
}

final class LibraryScanner {
    private let folder: URL
    /// Items read and to read, called on a background thread
    private let progress: @Sendable (Int, Int) -> Void
    private let isCancelled: @Sendable () -> Bool

    init(folder: URL, progress: @escaping @Sendable (Int, Int) -> Void, isCancelled: @escaping @Sendable () -> Bool) {
        self.folder = folder
        self.progress = progress
        self.isCancelled = isCancelled
    }

    func scan() throws -> LibraryScanSummary {
        let index = try LibraryIndex(folder: folder)
        let files = try listFiles()
        let known = Dictionary(uniqueKeysWithValues: try index.items().map { ($0.path, $0) })
        var summary = LibraryScanSummary(total: files.count)

        let changed = files.filter { file in
            guard let item = known[file.path] else { return true }
            return item.isMissing || item.size != file.size || abs(item.modified - file.modified) > 0.001
                || item.companions != file.companions || item.kind != file.kind
        }
        let found = Set(files.map(\.path))
        // By hash, the items whose files are gone: one that turns up elsewhere was moved
        var gone: [String: LibraryItem] = [:]
        for item in known.values where !found.contains(item.path) && !item.sha256.isEmpty { gone[item.sha256] = item }

        // A few at a time, below the emulator's threads
        let batchSize = 200
        for start in stride(from: 0, to: changed.count, by: batchSize) {
            guard !isCancelled() else { throw CancellationError() }
            let batch = Array(changed[start..<min(changed.count, start + batchSize)])
            let read = readFiles(batch) { [progress] count in progress(start + count, changed.count) }
            try index.transaction {
                for var item in read {
                    if var old = known[item.path] {
                        Self.refresh(&old, from: item)
                        try index.save(old)
                        summary.changed += 1
                    } else if var old = item.sha256.isEmpty ? nil : gone.removeValue(forKey: item.sha256) {
                        Self.refresh(&old, from: item)
                        try index.save(old)
                        summary.moved += 1
                    } else {
                        if (item.category.isEmpty && item.kind != .rom) { item.needsReview = true }
                        try index.save(item)
                        summary.added += 1
                    }
                }
            }
        }
        try index.transaction {
            for item in known.values where !found.contains(item.path) && !item.isMissing {
                // Not one that was moved: its row has another path now
                guard try index.item(id: item.id)?.path == item.path else { continue }
                try index.run("UPDATE items SET missing = 1 WHERE id = ?", [item.id])
                summary.missing += 1
            }
        }
        try index.transaction { try index.updateSuggestions() }
        return summary
    }

    /// Takes over what the scan reads and leaves what the user typed
    private static func refresh(_ old: inout LibraryItem, from new: LibraryItem) {
        old.kind = new.kind
        old.path = new.path
        old.companions = new.companions
        old.category = new.category
        old.collection = new.collection
        old.contents = new.contents
        old.format = new.format
        old.size = new.size
        old.modified = new.modified
        old.sha256 = new.sha256
        old.isMissing = false
        // New guesses, but the user's answers stay
        old.hardware = old.hardware.filter { $0.value != .detected }.merging(new.hardware) { answer, _ in answer }
        if (!old.isTitleEdited) { old.title = new.title }
        if (old.version.isEmpty) { old.version = new.version }
        if (old.date.isEmpty) { old.date = new.date }
        if (old.year.isEmpty) { old.year = new.year }
        if (old.publisher.isEmpty) { old.publisher = new.publisher }
    }

    // MARK: Finding files

    /// Every item in the library's folders. Throws when one can't be read, rather than have
    /// everything in it look missing.
    func listFiles() throws -> [LibraryFile] {
        var result: [LibraryFile] = []
        for name in LibraryKind.folders {
            let url = folder.appendingPathComponent(name)
            guard FileManager.default.fileExists(atPath: url.path) else { continue }
            try list(name, into: &result)
        }
        return result
    }

    private func list(_ path: String, into result: inout [LibraryFile]) throws {
        guard !isCancelled() else { throw CancellationError() }
        let keys: [URLResourceKey] = [.isDirectoryKey, .isRegularFileKey, .fileSizeKey, .contentModificationDateKey]
        let urls = try FileManager.default.contentsOfDirectory(at: folder.appendingPathComponent(path), includingPropertiesForKeys: keys)
        let top = String(path.prefix { $0 != "/" })
        let place = LibraryRules.place(path: path + "/x")
        let isInPackage = !place.collection.isEmpty
        var bins: [(name: String, size: Int)] = []
        var modified: [String: Double] = [:]
        var hasLooseFiles = false

        for url in urls {
            let name = url.lastPathComponent
            guard !LibraryRules.isIgnored(name) else { continue }
            let values = try url.resourceValues(forKeys: Set(keys))
            let itemPath = path + "/" + name
            let size = values.fileSize ?? 0
            let date = values.contentModificationDate?.timeIntervalSince1970 ?? 0
            let isDocumentFolder = values.isDirectory == true && LibraryRules.fileExtension(name) == "rtfd"
            if (values.isDirectory == true && !isDocumentFolder) {
                if (top != LibraryKind.rom.folder) { try list(itemPath, into: &result) }
                continue
            }
            guard values.isRegularFile == true || isDocumentFolder else { continue }     // links aren't followed out of the library
            guard let kind = LibraryRules.kind(fileName: name, folder: top, isInPackage: isInPackage) else {
                hasLooseFiles = true
                continue
            }
            if (kind == .finalGROM && LibraryRules.fileExtension(name) == "bin") {
                bins.append((name, size))
                modified[name] = date
            } else {
                result.append(LibraryFile(kind: kind, path: itemPath, size: Int64(size), modified: date))
            }
        }
        let sizes = Dictionary(uniqueKeysWithValues: bins.map { ($0.name, $0.size) })
        for names in LibraryRules.binSets(bins) {
            result.append(LibraryFile(kind: .finalGROM, path: path + "/" + names[0], companions: Array(names.dropFirst()),
                                      size: Int64(names.reduce(0) { $0 + (sizes[$1] ?? 0) }), modified: names.compactMap { modified[$0] }.max() ?? 0))
        }
        // The package is listed once, by its top folder, wherever in it the loose files are
        if (hasLooseFiles && isInPackage && !result.contains { $0.kind == .package && $0.path == place.collectionPath }) {
            result.append(LibraryFile(kind: .package, path: place.collectionPath))
        }
    }

    // MARK: Reading them

    func readFiles(_ files: [LibraryFile], progress: @escaping @Sendable (Int) -> Void = { _ in }) -> [LibraryItem] {
        let lock = NSLock()
        var items: [LibraryItem?] = Array(repeating: nil, count: files.count)
        var count = 0
        let queue = OperationQueue()
        queue.maxConcurrentOperationCount = 4
        queue.qualityOfService = .utility
        for (position, file) in files.enumerated() {
            queue.addOperation { [folder] in
                let item = autoreleasepool { Self.read(file, in: folder) }
                lock.withLock {
                    items[position] = item
                    count += 1
                    progress(count)
                }
            }
        }
        queue.waitUntilAllOperationsAreFinished()
        return items.compactMap { $0 }
    }

    /// An item with all that its files say. `folder` is what the file's path is relative to.
    static func read(_ file: LibraryFile, in folder: URL) -> LibraryItem {
        var item = readContents(file, in: folder)
        item.hardware = Dictionary(uniqueKeysWithValues: LibraryHardware.detect(item).map { ($0, .detected) })
        return item
    }

    private static func readContents(_ file: LibraryFile, in folder: URL) -> LibraryItem {
        var item = LibraryItem(kind: file.kind, path: file.path, companions: file.companions, size: file.size, modified: file.modified)
        let place = item.place
        item.category = place.category
        item.collection = file.kind == .package ? "" : place.collection
        item.title = LibraryRules.title(fileName: item.fileName)
        let url = folder.appendingPathComponent(file.path)
        let found = LibraryRules.versionAndDate(fileName: item.fileName)
        item.version = found.version ?? ""
        item.date = found.date ?? ""
        if (file.kind == .package) {
            item.sha256 = "package " + item.fileName     // what a package moved in the Finder is known by
            item.category = place.category.isEmpty ? LibraryRules.place(path: file.path + "/x").category : place.category
            return item
        }
        item.sha256 = hash(item.paths.map(folder.appendingPathComponent)) ?? ""

        switch file.kind {
        case .cartridge:
            guard let catalog = try? RPKCatalog.read(url: url) else {
                item.format = "Not readable"
                break
            }
            item.title = catalog.name ?? LibraryRules.title(programs: catalog.programs, fileName: item.fileName)
            item.contents = unique(catalog.programs).joined(separator: "\n")
            item.format = catalog.pcbType
            item.year = catalog.year ?? ""
            item.publisher = catalog.distributor ?? ""
        case .finalGROM:
            let programs = binPrograms(item.paths.map(folder.appendingPathComponent))
            let title = LibraryRules.title(programs: programs, fileName: item.fileName)
            item.title = title == item.title ? LibraryRules.binTitle(fileName: item.fileName) : title
            item.contents = unique(programs).joined(separator: "\n")
            item.format = LibraryRules.fileExtension(item.fileName) == "gcs" ? "Prepared image" : "\(file.size / 1024)K"
        case .disk:
            let ext = LibraryRules.fileExtension(item.fileName)
            let catalogs: [TIDiskCatalog]
            var disk: TISectorDump?
            if (ext == "cf7") {
                catalogs = TIDiskCatalog.readCF7(url: url)?.volumes.map(\.catalog) ?? []
            } else if (["chd", "hda"].contains(ext)), let volumes = TIDiskCatalog.readIDE(url: url) {
                catalogs = volumes.compactMap(\.catalog)
            } else if (ext == "chd") {
                catalogs = [TIDiskCatalog.read(url: url)].compactMap { $0 }
            } else if (LibraryRules.floppyExtensions.contains(ext)) {
                disk = (try? Data(contentsOf: url)).flatMap { TISectorDump.load(floppyFile: [UInt8]($0), fileExtension: ext) }
                catalogs = [disk.flatMap { TIDiskCatalog.read($0) }].compactMap { $0 }
            } else {
                catalogs = []
            }
            item.contents = catalogs.map { contents($0, disk) }.joined(separator: "\n")
            item.format = catalogs.first?.geometry ?? ext.uppercased()
        case .rom:
            if (LibraryRules.fileExtension(item.fileName) == "zip"), let data = try? Data(contentsOf: url), let archive = try? ZipArchive(data: data) {
                item.contents = archive.entries.map(\.name).joined(separator: "\n")
            } else if let data = try? Data(contentsOf: url) {
                let sha1 = sha1(data)
                let names = BIOSStore.ROM.allCases.filter { $0.sha1s.contains(sha1) }
                item.contents = unique(names.map { "\($0)" }).joined(separator: "\n")
                item.format = names.first.map { $0.versionName(sha1: sha1) ?? "Recognized" } ?? "Not used by TiMac"
            }
        case .tape, .manual, .package:
            item.format = LibraryRules.fileExtension(item.fileName).uppercased()
        }
        return item
    }

    private static func sha1(_ data: Data) -> String { Insecure.SHA1.hash(data: data).map { String(format: "%02x", $0) }.joined() }
    static func sha1(_ url: URL) -> String? { (try? Data(contentsOf: url)).map(sha1) }

    private static func unique(_ names: [String]) -> [String] {
        names.reduce(into: []) { if (!$0.contains($1) && !$1.isEmpty) { $0.append($1) } }
    }

    /// A disk's volume name, then each file with its type, which says what can run it
    private static func contents(_ catalog: TIDiskCatalog, _ disk: TISectorDump?) -> String {
        var lines = ["\(catalog.isPSystem ? "p-System volume" : "Volume") \(catalog.volumeName)"]
        func add(_ directory: TIDiskDirectory, _ path: String) {
            lines += directory.files.map { file in
                let kind = disk.map { disk in
                    TIFileDecoder.identify(file) { count in file.dataSectors.prefix(count).flatMap { disk.readSector($0) ?? [UInt8](repeating: 0, count: 256) } }
                } ?? ""
                return "\(path)\(file.name)  \(file.type)" + (kind.isEmpty ? "" : "  \(kind)")
            }
            for sub in directory.subdirectories where lines.count < 20_000 { add(sub, "\(path)\(sub.name).") }
        }
        add(catalog.root, "")
        return lines.joined(separator: "\n")
    }

    /// The programs in a .bin set's headers: any 8K of a GROM file, the first or last bank of a ROM
    private static func binPrograms(_ urls: [URL]) -> [String] {
        let bank = 0x2000
        return urls.flatMap { url -> [String] in
            guard let data = try? Data(contentsOf: url, options: .alwaysMapped), !data.isEmpty else { return [] }
            let isGROM = LibraryRules.stem(url.lastPathComponent).uppercased().hasSuffix("G")
            let banks = (data.count + bank - 1) / bank
            let starts = isGROM ? Array(0..<min(banks, 5)) : (banks > 1 ? [0, banks - 1] : [0])
            return starts.flatMap { number -> [String] in
                if (isGROM) { return RPKCatalog.Header(image: data.prefix(5 * bank), at: number * bank)?.programs ?? [] }
                let part = data.subdata(in: (number * bank)..<min(data.count, (number + 1) * bank))
                return RPKCatalog.Header(image: part, at: 0)?.programs ?? []
            }
        }
    }

    /// The SHA-256 of files one after the other; of a document that is a folder, of the files in it
    static func hash(_ urls: [URL]) -> String? {
        var hasher = SHA256()
        for url in urls {
            var files = [url]
            if (url.isFolder) {
                files = (try? FileManager.default.contentsOfDirectory(at: url, includingPropertiesForKeys: nil))?.sorted { $0.path < $1.path } ?? []
            }
            for file in files {
                guard let handle = try? FileHandle(forReadingFrom: file) else { return nil }
                defer { try? handle.close() }
                while let data = try? handle.read(upToCount: 1 << 20), !data.isEmpty { hasher.update(data: data) }
            }
        }
        return hasher.finalize().map { String(format: "%02x", $0) }.joined()
    }
}
