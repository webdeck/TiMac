//
//  LibraryAdder.swift
//  TiMac
//
//  Adding dropped files, folders and zips to the library: what they are is worked out first and shown
//  in a review sheet, and only then are they copied in. Also moving items between categories and
//  removing them. See docs/library.md.
//

import AppKit

/// Something dropped, as the review sheet lists it
struct LibraryAddition: Identifiable {
    enum Choice: String, CaseIterable, Identifiable {
        case keepBoth, replace, skip
        var id: Self { self }
        var title: String {
            switch self {
            case .keepBoth: return "Keep Both"
            case .replace: return "Replace"
            case .skip: return "Skip"
            }
        }
    }

    let id = UUID()
    /// Its path is only the file name until it is added
    var item: LibraryItem
    /// Where its files are now: as dropped, or taken out of a zip
    var folder: URL
    /// What was dropped, for the user
    var origin: String
    var isIncluded = true
    /// An item with the same title and kind, but other bytes
    var existing: Int64?
    /// All of those, when there are more: Replace needs to know which
    var matches: [Int64] = []
    var choice = Choice.keepBoth
    /// A picture, for this item
    var isImage = false
    var imageItem: Int64?
    /// Or for one dropped with it
    var imageAddition: UUID?

    var isUnsure: Bool { isImage ? !hasImageItem : item.needsReview }
    var isAdded: Bool { isIncluded && !(existing != nil && choice == .skip) && !(isImage && !hasImageItem) }
    private var hasImageItem: Bool { imageItem != nil || imageAddition != nil }
}

struct LibraryReview {
    var additions: [LibraryAddition] = []
    /// Files already in the library, byte for byte
    var identical: [String] = []
    /// The items those are
    var identicalItems: [Int64] = []
    /// Files that couldn't be read or aren't for the library, and why
    var leftOut: [String] = []
    /// Whether what is dropped goes in a set, and its name: one there is, or a new one
    var isLinked = false
    var setName = ""

    var addedCount: Int { additions.count(where: \.isAdded) }
    /// How many items a set of them would have, with those already in the library
    var linkedCount: Int { additions.count { $0.isAdded && !$0.isImage } + identicalItems.count }
}

/// Finds what is in dropped files, off the main thread
final class LibraryCollector {
    private struct Limits {
        static let zipDepth = 4
        static let entrySize = 1 << 30
        static let totalSize = 4 << 30
        static let files = 20_000
    }

    private let known: [LibraryItem]
    private let staging: URL
    private var review = LibraryReview()
    private var extracted = 0
    private var fileCount = 0
    private var hashes: [String: String]
    private let categories: [String: Set<String>]
    private let byKey: [String: [LibraryItem]]
    /// An item's pictures, by its number
    private let pictures: [Int64: [URL]]

    /// `staging` is an empty folder zips are unpacked in.
    init(known: [LibraryItem], pictures: [Int64: [URL]] = [:], staging: URL) {
        self.pictures = pictures
        self.known = known.filter { !$0.isMissing }
        self.staging = staging
        hashes = Dictionary(self.known.filter { !$0.sha256.isEmpty }.map { ($0.sha256, $0.path) }) { first, _ in first }
        categories = Dictionary(grouping: self.known.filter { !$0.category.isEmpty }) { $0.place.folder }.mapValues { Set($0.map(\.category)) }
        byKey = Dictionary(grouping: self.known) { LibraryRules.key($0.title) }
    }

    func collect(_ urls: [URL]) -> LibraryReview {
        for url in urls {
            if (url.isFolder && LibraryRules.fileExtension(url.lastPathComponent) != "rtfd") {
                addFolder(url, origin: url.lastPathComponent, zipDepth: 0)
            } else {
                add([url], origin: "", zipDepth: 0)
            }
        }
        for index in review.additions.indices where review.additions[index].isUnsure && review.additions[index].isImage {
            let key = LibraryRules.key(review.additions[index].item.title)
            review.additions[index].imageAddition = review.additions.first { !$0.isImage && !LibraryRules.key($0.item.title).isEmpty && key.hasPrefix(LibraryRules.key($0.item.title)) }?.id
        }
        // What needs an answer first
        review.additions.sort { a, b in
            func rank(_ addition: LibraryAddition) -> Int { addition.isUnsure ? 0 : addition.existing != nil ? 1 : 2 }
            return rank(a) != rank(b) ? rank(a) < rank(b) : a.item.title.localizedStandardCompare(b.item.title) == .orderedAscending
        }
        // The zip's or folder's name, else the cartridge's
        let items = review.additions.filter { !$0.isImage }.map(\.item) + known.filter { review.identicalItems.contains($0.id) }
        let title = urls.count == 1 ? LibraryRules.title(fileName: urls[0].lastPathComponent) : ""
        review.setName = items.count == 1 ? "" : title.isEmpty ? LibraryModel.setOrder(items).first?.title ?? "" : title
        return review
    }

    private func addFolder(_ folder: URL, origin: String, zipDepth: Int) {
        guard let urls = try? FileManager.default.contentsOfDirectory(at: folder, includingPropertiesForKeys: [.isDirectoryKey, .isSymbolicLinkKey]) else {
            review.leftOut.append("\(origin): it can’t be read")
            return
        }
        var files: [URL] = []
        for url in urls.sorted(by: { $0.path < $1.path }) where !LibraryRules.isIgnored(url.lastPathComponent) {
            guard (try? url.resourceValues(forKeys: [.isSymbolicLinkKey]))?.isSymbolicLink != true else { continue }
            if (url.isFolder && LibraryRules.fileExtension(url.lastPathComponent) != "rtfd") {
                addFolder(url, origin: origin + "/" + url.lastPathComponent, zipDepth: zipDepth)
            } else {
                files.append(url)
            }
        }
        add(files, origin: origin, zipDepth: zipDepth)
    }

    /// Files of one folder: together, as .bin sets are
    private func add(_ urls: [URL], origin: String, zipDepth: Int) {
        var bins: [URL] = []
        for url in urls {
            let name = url.lastPathComponent, shown = origin.isEmpty ? name : origin + "/" + name
            fileCount += 1
            guard fileCount <= Limits.files else {
                if (fileCount == Limits.files + 1) { review.leftOut.append("Only the first \(Limits.files) files were looked at") }
                return
            }
            if (isROM(url)) {
                review.leftOut.append("\(shown): ROMs go in the ROMs folder (Settings > ROMs)")
            } else if (LibraryRules.fileExtension(name) == "zip") {
                addZip(url, origin: shown, zipDepth: zipDepth)
            } else if (LibraryModel.isImage(url)) {
                addImage(url, origin: shown)
            } else if (LibraryRules.fileExtension(name) == "bin") {
                bins.append(url)
            } else if let kind = LibraryRules.kind(droppedName: name) {
                addItem(kind, [url], origin: shown)
            } else {
                review.leftOut.append("\(shown): not a cartridge, disk, tape, manual or picture")
            }
        }
        let sizes = bins.map { (name: $0.lastPathComponent, size: (try? $0.resourceValues(forKeys: [.fileSizeKey]))?.fileSize ?? 0) }
        for names in LibraryRules.binSets(sizes) {
            let files = names.compactMap { name in bins.first { $0.lastPathComponent == name } }
            addItem(.finalGROM, files, origin: origin.isEmpty ? names[0] : origin + "/" + names[0])
        }
    }

    /// A console's or card's ROM, which isn't a cartridge
    private func isROM(_ url: URL) -> Bool {
        let name = url.lastPathComponent.lowercased()
        if (name == BIOSStore.completeZipName || BIOSStore.ROMSet.allCases.contains { $0.zipName.lowercased() == name }) { return true }
        guard let size = (try? url.resourceValues(forKeys: [.fileSizeKey]))?.fileSize, size <= 1 << 20, let sha1 = LibraryScanner.sha1(url) else { return false }
        return BIOSStore.ROM.allCases.contains { $0.sha1s.contains(sha1) }
    }

    // MARK: Zips

    private func addZip(_ url: URL, origin: String, zipDepth: Int) {
        do {
            let archive = try ZipArchive(data: Data(contentsOf: url, options: .alwaysMapped))
            let entries = archive.entries.filter { !$0.name.split(separator: "/").contains { $0 != "." && $0 != ".." && LibraryRules.isIgnored(String($0)) } }
            // A tape stays zipped
            if (!entries.isEmpty && entries.allSatisfy { LibraryRules.fileExtension($0.name) == "wav" }) { return addItem(.tape, [url], origin: origin) }
            guard zipDepth < Limits.zipDepth else { throw LibraryError("it is inside too many other zips") }
            let folder = staging.appendingPathComponent(UUID().uuidString, isDirectory: true)
            for entry in entries {
                do {
                    guard entry.uncompressedSize <= Limits.entrySize, extracted + entry.uncompressedSize <= Limits.totalSize else { throw LibraryError("it is too large") }
                    let data = try archive.contents(of: entry)
                    extracted += data.count
                    // Every part of the name is made a plain one, so an entry can't leave the folder
                    let parts = entry.name.split { $0 == "/" || $0 == "\\" }.map { LibraryRules.safeName(String($0)) }
                    guard let name = parts.last else { continue }
                    let place = parts.dropLast().reduce(folder) { $0.appendingPathComponent($1, isDirectory: true) }
                    try FileManager.default.createDirectory(at: place, withIntermediateDirectories: true)
                    try data.write(to: LibraryModel.freeURL(name, in: place))
                } catch {
                    review.leftOut.append("\(origin)/\(entry.name): \(error.localizedDescription)")
                }
            }
            if (FileManager.default.fileExists(atPath: folder.path)) { addFolder(folder, origin: origin, zipDepth: zipDepth + 1) }
        } catch {
            review.leftOut.append("\(origin): \(error.localizedDescription)")
        }
    }

    // MARK: Items

    private func addItem(_ kind: LibraryKind, _ urls: [URL], origin: String) {
        let folder = urls[0].deletingLastPathComponent()
        let values = urls.compactMap { try? $0.resourceValues(forKeys: [.fileSizeKey, .contentModificationDateKey]) }
        let file = LibraryFile(kind: kind, path: urls[0].lastPathComponent, companions: urls.dropFirst().map(\.lastPathComponent),
                               size: Int64(values.reduce(0) { $0 + ($1.fileSize ?? 0) }),
                               modified: values.compactMap { $0.contentModificationDate?.timeIntervalSince1970 }.max() ?? 0)
        var item = LibraryScanner.read(file, in: folder)
        guard !item.sha256.isEmpty else {
            review.leftOut.append("\(origin): it can’t be read")
            return
        }
        if let same = hashes[item.sha256] {
            review.identical.append("\(origin) is \(same)")
            if let id = known.first(where: { $0.path == same })?.id, !review.identicalItems.contains(id) { review.identicalItems.append(id) }
            return
        }
        hashes[item.sha256] = origin
        item.source = origin
        let key = LibraryRules.key(item.title)
        let sameTitle = key.isEmpty ? [] : byKey[key] ?? []
        let guess = LibraryRules.category(kind: kind, title: item.title, contents: item.contents, path: origin,
                                          sameTitle: sameTitle.filter { $0.category != "COLLECT" }, existing: categories[kind.folder ?? ""] ?? [])
        item.category = guess ?? "MISC"
        item.needsReview = guess == nil
        var addition = LibraryAddition(item: item, folder: folder, origin: origin)
        // Another version of it, unless it is a disk among somebody's collection
        let matches = sameTitle.filter { $0.kind == kind && $0.collection.isEmpty }
        addition.matches = matches.map(\.id)
        // The one with the same file name, else any
        addition.existing = (matches.first { $0.fileName.lowercased() == item.fileName.lowercased() } ?? matches.first)?.id
        review.additions.append(addition)
    }

    private func addImage(_ url: URL, origin: String) {
        var item = LibraryItem(path: url.lastPathComponent, title: LibraryRules.title(fileName: url.lastPathComponent))
        item.source = origin
        // For the item whose title it starts with: "Parsec box.jpg"
        let words = LibraryRules.words(item.title)
        let match = (1...max(1, words.count)).reversed().lazy.compactMap { [byKey] count in byKey[words.prefix(count).joined()]?.first { $0.collection.isEmpty } }.first
        if let match, (pictures[match.id] ?? []).contains(where: { FileManager.default.contentsEqual(atPath: $0.path, andPath: url.path) }) {
            review.identical.append("\(origin) is a picture of \(match.title)")
            return
        }
        review.additions.append(LibraryAddition(item: item, folder: url.deletingLastPathComponent(), origin: origin, isImage: true, imageItem: match?.id))
    }
}

extension LibraryModel {
    // MARK: Adding

    /// Works out what dropped files are, then shows the review sheet.
    func review(_ urls: [URL], completion: (() -> Void)? = nil) {
        guard folder != nil, !isAdding, review == nil else { return }
        isAdding = true
        status = "Looking at \(urls.count == 1 ? urls[0].lastPathComponent : "\(urls.count) files")…"
        let scoped = urls.filter { $0.startAccessingSecurityScopedResource() }
        reviewedURLs = scoped
        let known = items, pictures = images.mapValues { $0.compactMap(url) }
        let staging = FileManager.default.temporaryDirectory.appendingPathComponent("Library \(UUID().uuidString)", isDirectory: true)
        stagingFolder = staging
        DispatchQueue.global(qos: .userInitiated).async {
            let result = LibraryCollector(known: known, pictures: pictures, staging: staging).collect(urls)
            DispatchQueue.main.async {
                self.isAdding = false
                self.status = ""
                self.review = result
                completion?()
            }
        }
    }

    func chooseFiles() {
        guard !NSApp.isShowingModal else { return }
        let panel = NSOpenPanel()
        panel.title = "Add to Library"
        panel.prompt = "Add"
        panel.allowsMultipleSelection = true
        panel.canChooseDirectories = true
        let urls = Automation.run(panel)
        if (!urls.isEmpty) { review(urls) }
    }

    func cancelReview() {
        review = nil
        // Only copies made for the review are in it
        if let stagingFolder { try? FileManager.default.removeItem(at: stagingFolder) }
        stagingFolder = nil
        reviewedURLs.forEach { $0.stopAccessingSecurityScopedResource() }
        reviewedURLs = []
    }

    /// Copies what the review sheet says into the library. Returns what was done, and what couldn't be.
    @discardableResult
    func addReviewed() -> (summary: String, problems: [String]) {
        guard let review, let index, let folder else { return ("Nothing to add", []) }
        var problems: [String] = [], added = 0, pictures = 0, replaced = 0
        var addedIDs: [UUID: Int64] = [:]
        // shortcut: files are copied and checked on the main thread, so the window waits; move it off if people drop many gigabytes
        for addition in review.additions.sorted(by: { !$0.isImage && $1.isImage }) where addition.isAdded {
            do {
                if (addition.isImage) {
                    guard let id = addition.imageItem ?? addition.imageAddition.flatMap({ addedIDs[$0] }), let item = try index.item(id: id) else { continue }
                    try addImages([addition.folder.appendingPathComponent(addition.item.path)], to: item)
                    pictures += 1
                    continue
                }
                let old = addition.existing.flatMap(item)
                addedIDs[addition.id] = try add(addition, replacing: addition.choice == .replace ? old : nil, keeping: addition.choice == .keepBoth ? old : nil, in: folder, index)
                if (old != nil && addition.choice == .replace) { replaced += 1 } else { added += 1 }
            } catch {
                problems.append("\(addition.origin): \(error.localizedDescription)")
            }
        }
        do {
            try index.transaction {
                if (review.isLinked) {
                    let items = LibraryModel.setOrder(try (review.identicalItems + addedIDs.values).compactMap(index.item))
                    let name = review.setName.trimmingCharacters(in: .whitespacesAndNewlines)
                    if var set = set(named: name) {
                        set.items += items.map(\.id).filter { !set.items.contains($0) }
                        try index.save(set)
                    } else if (items.count > 1) { try index.save(LibrarySet(name: name.isEmpty ? items[0].title : name, items: items.map(\.id))) }
                }
                try index.updateSuggestions()
            }
        } catch { problems.append(error.localizedDescription) }
        cancelReview()
        reload()
        let parts = [(added, "added"), (replaced, "replaced"), (pictures, pictures == 1 ? "picture" : "pictures"), (review.identical.count, "already here"), (problems.count, "failed")]
        let summary = parts.filter { $0.0 > 0 }.map { "\($0.0) \($0.1)" }.joined(separator: ", ")
        report(summary.isEmpty ? "Nothing added" : summary)
        readManuals()
        return (status, problems)
    }

    private func add(_ addition: LibraryAddition, replacing old: LibraryItem?, keeping other: LibraryItem?, in folder: URL, _ index: LibraryIndex) throws -> Int64 {
        var item = addition.item
        if let old, isInserted(old) { throw LibraryError("“\(old.title)” is inserted. Eject it first.") }
        let destination = try old.map { folder.appendingPathComponent($0.path).deletingLastPathComponent() }
            ?? categoryFolder(item.category, kindFolder: item.kind.folder!, fileName: item.fileName)
        try FileManager.default.createDirectory(at: destination, withIntermediateDirectories: true)

        let sources = ([item.path] + item.companions).map(addition.folder.appendingPathComponent)
        let names = ([item.path] + item.companions).map(LibraryRules.safeName)
        // What tells it from another there already, which one that takes a third one's place can meet too
        let isTaken = names.map(destination.appendingPathComponent).contains { file in
            FileManager.default.fileExists(atPath: file.path)
                && old?.paths.contains { folder.appendingPathComponent($0).path.lowercased() == file.path.lowercased() } == false
        }
        let needsSuffix = other != nil || isTaken
        if (needsSuffix && item.version.isEmpty && item.date.isEmpty) {
            item.date = LibraryRules.day(Date(timeIntervalSince1970: item.modified))
        }
        let suffix = !needsSuffix ? "" : item.version.isEmpty ? " (\(item.date))" : " (v\(item.version))"
        // Under other names until all of them are here and whole
        let temporary = names.map { _ in destination.appendingPathComponent(".adding-\(UUID().uuidString)") }
        defer { temporary.forEach { try? FileManager.default.removeItem(at: $0) } }
        for (source, copy) in zip(sources, temporary) { try FileManager.default.copyItem(at: source, to: copy) }
        guard LibraryScanner.hash(temporary) == item.sha256 else { throw LibraryError("The copy differs from the original.") }

        if let old { for path in old.paths { try FileManager.default.trashItem(at: folder.appendingPathComponent(path), resultingItemURL: nil) } }
        let newNames = try Self.freeNames(names, suffix: suffix, in: destination)
        for (copy, name) in zip(temporary, newNames) { try FileManager.default.moveItem(at: copy, to: destination.appendingPathComponent(name)) }

        item.path = Self.relativePath(destination.appendingPathComponent(newNames[0]), in: folder)
        item.companions = Array(newNames.dropFirst())
        // The title isn't "MGAMES-I (1983-05-01)" after the next scan
        if (newNames[0] != names[0]) { item.isTitleEdited = true }
        item.collection = item.place.collection
        item.category = item.place.category
        if let old {
            // It takes the old one's place: its tags, notes, sets and pictures stay
            item.id = old.id
            item.tags = old.tags
            item.notes = old.notes
            item.category = old.category
            item.cartridge = old.cartridge
            item.favorite = old.favorite
            item.usesFinalGROM = old.usesFinalGROM
            item.needsReview = old.needsReview
            item.hardware = old.hardware.filter { $0.value != .detected }.merging(item.hardware) { answer, _ in answer }
            if (old.isTitleEdited) { (item.title, item.isTitleEdited) = (old.title, true) }
        }
        return try index.transaction { try index.save(item) }
    }

    /// Names that are free in a folder, for the files of one item: a suffix goes before a .bin set's last letter
    static func freeNames(_ names: [String], suffix: String, in folder: URL) throws -> [String] {
        func renamed(_ name: String, _ suffix: String) -> String {
            guard !suffix.isEmpty else { return name }
            let stem = LibraryRules.stem(name), ext = (name as NSString).pathExtension
            let isSet = names.count > 1 || (ext.lowercased() == "bin" && stem.count > 1 && LibraryRules.setLetters.contains(stem.uppercased().last!))
            let new = isSet ? "\(stem.dropLast())\(suffix)\(stem.last!)" : stem + suffix
            return ext.isEmpty ? new : new + "." + ext
        }
        for number in 1...1000 {
            let candidate = names.map { renamed($0, number == 1 ? suffix : "\(suffix) \(number)") }
            if (!candidate.contains { FileManager.default.fileExists(atPath: folder.appendingPathComponent($0).path) }) { return candidate }
        }
        throw LibraryError("There are too many files named \(names[0]).")
    }

    static func relativePath(_ url: URL, in folder: URL) -> String {
        String(url.standardizedFileURL.path.dropFirst(folder.standardizedFileURL.path.count + 1))
    }

    /// A category's folder, in the letter folder (A-L) for the name when it has them
    private func categoryFolder(_ category: String, kindFolder: String, fileName: String) throws -> URL {
        guard let folder else { throw LibraryError("No library folder is chosen.") }
        let url = folder.appendingPathComponent(kindFolder, isDirectory: true)
        let place = url.appendingPathComponent(try categoryName(category), isDirectory: true)
        let subfolders = (try? FileManager.default.contentsOfDirectory(at: place, includingPropertiesForKeys: nil))?.filter(\.isFolder).map(\.lastPathComponent) ?? []
        guard let range = LibraryRules.letterFolder(for: fileName, in: subfolders) else { return place }
        return place.appendingPathComponent(range, isDirectory: true)
    }

    /// A category as typed, spelled as the one that exists, or its first part as an existing one's: to the Mac
    /// they are one folder. Throws for one that can't be a folder.
    func categoryName(_ text: String) throws -> String {
        guard let name = LibraryRules.categoryName(text) else {
            throw LibraryError("A category is a name, or two with a slash between them, such as GAMES/MAZE.")
        }
        let names = categoryNames + ["COLLECT"]
        if let same = names.first(where: { $0.caseInsensitiveCompare(name) == .orderedSame }) { return same }
        let top = name.prefix { $0 != "/" }
        let existing = names.lazy.map { $0.prefix { $0 != "/" } }.first { $0.lowercased() == top.lowercased() }
        return String((existing ?? top) + name.dropFirst(top.count))
    }

    /// The categories in use, by items of any kind
    var categoryNames: [String] {
        Set(items.filter { !$0.isMissing && !["", "COLLECT"].contains($0.category) }.map(\.category)).sorted(using: .localizedStandard)
    }

    // MARK: Moving and removing

    /// Files items under another category, which moves their files.
    func move(_ items: [LibraryItem], toCategory text: String) {
        var problems: [String] = []
        defer { if (problems.count < items.count) { report("Moved \(items.count - problems.count == 1 ? "1 item" : "\(items.count - problems.count) items") to \((try? categoryName(text)) ?? text)") } }
        for item in items {
            do { try move(item, to: text) } catch { problems.append("\(item.title): \(error.localizedDescription)") }
        }
        trashEmptyCollections(of: items)
        reload()
        if (!problems.isEmpty) { Self.showError("Unable to move \(problems.count == 1 ? "it" : "\(problems.count) items")", problems.prefix(12).joined(separator: "\n")) }
    }

    /// Items that were moved or removed may have been the last in their collections' folders.
    private func trashEmptyCollections(of items: [LibraryItem]) {
        guard let folder else { return }
        for path in Set(items.map(\.place.collectionPath)) where !path.isEmpty {
            let url = folder.appendingPathComponent(path)
            if (Self.holdsNoFiles(url)) { try? FileManager.default.trashItem(at: url, resultingItemURL: nil) }
        }
    }

    /// Only folders, and what the Finder and Windows leave in them. Other hidden files count: a .git is someone's work.
    private static func holdsNoFiles(_ url: URL) -> Bool {
        var isReadable = true
        guard url.isFolder, let files = FileManager.default.enumerator(at: url, includingPropertiesForKeys: [.isDirectoryKey], errorHandler: { _, _ in isReadable = false; return false }) else { return false }
        for case let file as URL in files where ![".DS_Store", "Icon\r", "Thumbs.db"].contains(file.lastPathComponent) {
            guard (try? file.resourceValues(forKeys: [.isDirectoryKey]).isDirectory) == true else { return false }
        }
        return isReadable
    }

    private func move(_ old: LibraryItem, to text: String) throws {
        guard let folder, let index else { throw LibraryError("No library folder is chosen.") }
        guard old.kind != .package else { throw LibraryError("Move a package in the Finder, then choose Scan Again.") }
        guard !isInserted(old) else { throw LibraryError("It is inserted. Eject it first.") }
        let kindFolder = old.place.folder
        let destination = try categoryFolder(text, kindFolder: kindFolder, fileName: old.fileName)
        let source = folder.appendingPathComponent(old.path).deletingLastPathComponent()
        var item = old
        if (destination.standardizedFileURL.path != source.standardizedFileURL.path) {
            let names = [old.fileName] + old.companions
            guard !names.contains(where: { FileManager.default.fileExists(atPath: destination.appendingPathComponent($0).path) }) else {
                throw LibraryError("\(LibraryRules.place(path: Self.relativePath(destination, in: folder) + "/x").category) already has a \(old.fileName).")
            }
            try FileManager.default.createDirectory(at: destination, withIntermediateDirectories: true)
            var moved: [String] = []
            do {
                for name in names {
                    try FileManager.default.moveItem(at: source.appendingPathComponent(name), to: destination.appendingPathComponent(name))
                    moved.append(name)
                }
            } catch {
                for name in moved { try? FileManager.default.moveItem(at: destination.appendingPathComponent(name), to: source.appendingPathComponent(name)) }
                throw error
            }
            item.path = Self.relativePath(destination.appendingPathComponent(old.fileName), in: folder)
            item.category = item.place.category
            item.collection = item.place.collection
        }
        item.needsReview = false
        _ = try index.transaction { try index.save(item) }
    }

    func moveWithPrompt(_ items: [LibraryItem]) {
        guard let first = items.first, !NSApp.isShowingModal,
              let category = askCategory(items.count == 1 ? "Move “\(first.title)” to a category" : "Move \(items.count) items to a category",
                                         "The file moves to that folder.", first.category, button: "Move") else { return }
        move(items, toCategory: category)
    }

    private func askCategory(_ message: String, _ detail: String, _ category: String, button: String) -> String? {
        askChoice(message, "Choose one or type a new one, such as GAMES or GAMES/MAZE. " + detail, category, from: categoryNames, button: button)
    }

    func askChoice(_ message: String, _ detail: String, _ value: String, from names: [String], button: String) -> String? {
        let alert = NSAlert()
        alert.messageText = message
        alert.informativeText = detail
        let box = CompletingComboBox(names: names)
        box.stringValue = value
        alert.accessoryView = box
        alert.addButton(withTitle: button)
        alert.addButton(withTitle: "Cancel")
        alert.window.initialFirstResponder = box
        return alert.runModal() == .alertFirstButtonReturn ? box.stringValue : nil
    }

    /// One item to go in a set that isn't there: one alone doesn't make a set
    var isReviewSetMissing: Bool { review.map { $0.isLinked && $0.linkedCount == 1 && set(named: $0.setName) == nil } ?? false }

    /// One category for everything in the review sheet
    func setReviewCategoryWithPrompt() {
        guard let review, let first = review.additions.first(where: { !$0.isImage }),
              let category = askCategory("Set the category of all the files", "You can still change each one.", first.item.category, button: "Set") else { return }
        do { try setReviewCategory(category) } catch { Self.showError("Unable to set the category", error.localizedDescription) }
    }

    func setReviewCategory(_ text: String) throws {
        let name = try categoryName(text)
        for index in (review?.additions ?? []).indices where review?.additions[index].isImage == false {
            review?.additions[index].item.category = name
            review?.additions[index].item.needsReview = false
        }
    }

    /// Renames a category's folder below each kind's, with all that is in it. `name` replaces the last part: RPG in GAMES/RPG.
    func renameCategory(_ old: String, to name: String) throws {
        guard let new = LibraryRules.renamedCategory(old, to: name) else {
            throw LibraryError(old == "COLLECT" || name.uppercased() == "COLLECT" ? "COLLECT is where TiMac looks for collections."
                               : "A category’s name can’t be empty, have a slash in it, start with a period, or, inside another category, be a range of letters such as A-L.")
        }
        try relocate(old, to: new)
        report("Renamed \(old) to \(new)")
    }

    /// Moves a category into another, or out to the top level for nil.
    func moveCategory(_ old: String, into parent: String?) throws {
        guard let new = LibraryRules.movedCategory(old, into: parent) else { throw LibraryError("\(old) can’t be \(parent.map { "in \($0)" } ?? "at the top level").") }
        if (new.contains("/") && items.contains { $0.category.hasPrefix(old + "/") }) {
            throw LibraryError("\(old) has subcategories, and a subcategory can’t have its own. Move them first.")
        }
        guard new != old else { return }
        try relocate(old, to: new)
        report("Moved \(old) to \(new)")
    }

    /// Moves a category's folder below each kind's, and changes the index to match.
    private func relocate(_ old: String, to new: String) throws {
        guard let folder else { throw LibraryError("No library folder is chosen.") }
        guard new != old else { return }
        let kinds = LibraryKind.folders
        // Spelled as the index has it: the Mac would find the folder in any case, and its items would keep their old paths
        guard items.contains(where: { $0.category == old || $0.category.hasPrefix(old + "/") }) else { throw LibraryError("There is no category \(old).") }
        // An empty folder of the new name that another kind has goes too
        try moveFolders(kinds.filter { folder.appendingPathComponent("\($0)/\(old)").isFolder }.map { ("\($0)/\(old)", "\($0)/\(new)") },
                        alsoFree: kinds.map { "\($0)/\(new)" },
                        taken: "There is already a category named \(new). To join the two, select this one’s items and use Move to Category.") { item, oldPath in
            item.category = new + item.category.dropFirst(old.count)
            // RPG/<package> would be a category, where GAMES/RPG/<package> wasn't
            guard item.place.category == item.category, item.place.collection == LibraryRules.place(path: oldPath).collection else {
                throw LibraryError("\(old) has folders in it, such as the one with “\(item.title)”, that would turn into categories of their own.")
            }
        }
        if case .category(let shown) = filter, shown == old || shown.hasPrefix(old + "/") { filter = .category(new + shown.dropFirst(old.count)) }
        reload()
    }

    /// Renames a collection's folders: those of that name in COLLECT and in categories, below every kind's.
    func renameCollection(_ old: String, to name: String) throws {
        guard let folder else { throw LibraryError("No library folder is chosen.") }
        guard let new = LibraryRules.collectionName(name) else {
            throw LibraryError("A collection’s name can’t be empty, have a slash in it, start with a period, or be a letter or a range of letters such as A-L.")
        }
        guard new != old else { return }
        let paths = Set(items.filter { $0.collection == old }.map(\.place.collectionPath)).filter { folder.appendingPathComponent($0).isFolder }.sorted()
        guard !paths.isEmpty else { throw LibraryError("There is no collection \(old).") }
        let taken = "There is already a collection named \(new)."
        guard !items.contains(where: { $0.collection != old && $0.collection.lowercased() == new.lowercased() }) else { throw LibraryError(taken) }
        let moves = paths.map { ($0, ($0 as NSString).deletingLastPathComponent + "/" + new) }
        try moveFolders(moves, alsoFree: moves.map(\.1), taken: taken) { item, oldPath in
            // The item of a package is its folder
            if (!paths.contains(oldPath)) {
                item.collection = new
            } else {
                item.sha256 = LibraryScanner.packageID(new)
                if (!item.isTitleEdited) { item.title = LibraryRules.title(fileName: new) }
            }
        }
        if (filter == .collection(old)) { filter = .collection(new) }
        reload()
        report("Renamed \(old) to \(new)")
    }

    /// Moves folders, all or none, and changes the items in them to match; the caller reloads. `free` are the paths that must hold nothing.
    /// `change` gets each item with its new path, and the old one.
    private func moveFolders(_ moves: [(from: String, to: String)], alsoFree free: [String], taken: String, change: (inout LibraryItem, String) throws -> Void) throws {
        guard let folder, let index else { throw LibraryError("No library folder is chosen.") }
        guard !isScanning else { throw LibraryError("Wait for the scan to finish.") }
        let manager = FileManager.default
        for move in moves {
            let path = folder.appendingPathComponent(move.from).standardizedFileURL.path
            if let inserted = insertedPaths.first(where: { $0 == path || $0.hasPrefix(path + "/") }) {
                throw LibraryError("“\((inserted as NSString).lastPathComponent)” is inserted. Eject it first.")
            }
        }
        // Another spelling, such as Games for GAMES, is the same folder to the Mac
        let there = free.filter { path in !moves.contains { $0.from.lowercased() == path.lowercased() } }
            .map { folder.appendingPathComponent($0) }.filter { manager.fileExists(atPath: $0.path) }
        guard try there.allSatisfy({ try $0.isFolder && manager.contentsOfDirectory(atPath: $0.path).allSatisfy(LibraryRules.isIgnored) }) else { throw LibraryError(taken) }
        var changed: [LibraryItem] = []
        for var item in items {
            let oldPath = item.path
            guard let move = moves.first(where: { oldPath == $0.from || oldPath.hasPrefix($0.from + "/") }) else { continue }
            item.path = move.to + oldPath.dropFirst(move.from.count)
            try change(&item, oldPath)
            changed.append(item)
        }
        let ids = Set(changed.map(\.id)), paths = Set(changed.map(\.path))
        if let missing = items.first(where: { paths.contains($0.path) && !ids.contains($0.id) }) {
            throw LibraryError("The missing “\(missing.title)” was there under the same file name. Remove it from Missing first.")
        }
        for url in there { try manager.trashItem(at: url, resultingItemURL: nil) }      // left empty when its items were moved
        var done: [(from: String, to: String)] = []
        do {
            // The folders within the transaction: the manuals' reader waits, rather than look for files at their old paths
            try index.transaction {
                for move in moves {
                    let place = folder.appendingPathComponent(move.to)
                    try manager.createDirectory(at: place.deletingLastPathComponent(), withIntermediateDirectories: true)
                    try manager.moveItem(at: folder.appendingPathComponent(move.from), to: place)
                    done.append(move)
                }
                for item in changed { try index.save(item) }
            }
        } catch {
            for move in done { try? manager.moveItem(at: folder.appendingPathComponent(move.to), to: folder.appendingPathComponent(move.from)) }
            throw error
        }
    }

    func addTagWithPrompt(_ items: [LibraryItem]) {
        guard !NSApp.isShowingModal, let tag = FavoritesModel.askName("Tag \(items.count) items", "", "", button: "Add Tag") else { return }
        addTag(tag, to: items)
    }

    func addTag(_ text: String, to items: [LibraryItem]) {
        let tag = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !tag.isEmpty else { return }
        change { index in
            for var item in items where !item.tags.contains(tag) {
                item.tags.append(tag)
                try index.save(item)
            }
        }
    }

    /// Moves items' files to the Trash and forgets them, after asking.
    func removeWithPrompt(_ items: [LibraryItem]) {
        guard Self.confirm("Move \(items.count == 1 ? "“\(items[0].title)”" : "\(items.count) items") to the Trash?",
                           "Its files and pictures go to the Trash. Its tags, notes and place in sets are lost.", button: "Move to Trash") else { return }
        let problems = trash(items)
        if (!problems.isEmpty) { Self.showError("Unable to remove \(problems.count == 1 ? "it" : "\(problems.count) items")", problems.prefix(12).joined(separator: "\n")) }
    }

    func trash(_ items: [LibraryItem]) -> [String] {
        guard let folder, let index else { return [] }
        var problems: [String] = []
        for item in items {
            do {
                if (isInserted(item)) { throw LibraryError("It is inserted. Eject it first.") }
                // It holds other items, which would only look missing
                if (item.kind == .package) { throw LibraryError("Remove a package in the Finder, then choose Scan Again.") }
                if (!item.isMissing) { for path in item.paths { try FileManager.default.trashItem(at: folder.appendingPathComponent(path), resultingItemURL: nil) } }
                try index.transaction { try index.remove(item.id) }
                trashImages(of: item.id)
            } catch {
                problems.append("\(item.title): \(error.localizedDescription)")
            }
        }
        trashEmptyCollections(of: items)
        reload()
        return problems
    }
}
