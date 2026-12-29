//
//  LibraryModel.swift
//  TiMac
//
//  The Library window's model: the folder chosen, the items shown and the scan. See docs/library.md.
//

import AppKit
import Observation
import UniformTypeIdentifiers

/// A sidebar row: which items the list shows
enum LibraryFilter: Hashable {
    case all, needsReview, missing, suggestions
    case set(Int64)
    case kind(LibraryKind)
    case category(String)
    case tag(String)
    case collection(String)
}

@MainActor
@Observable
final class LibraryModel {
    static let shared = LibraryModel()
    static let folderBookmarkKey = "LibraryFolderBookmark"
    static let readsManualsKey = "LibraryReadsManuals"
    static let runningItemsKey = "LibraryRunningItems"

    struct Category: Identifiable, Hashable {
        var id: String
        var title: String
        var count: Int
        var children: [Category]?
    }

    /// A category, collection or set that a search finds by its name
    struct FoundRow: Identifiable {
        var title: String
        var symbol: String
        var count: Int
        var filter: LibraryFilter
        var id: LibraryFilter { filter }
    }

    private(set) var folder: URL?
    private(set) var items: [LibraryItem] = []
    /// Accepted, suggested and rejected
    private(set) var sets: [LibrarySet] = []
    private(set) var images: [Int64: [LibraryImage]] = [:]
    /// What was opened last, in the order looked for as what is running. Kept for the next launch, as the media is
    var runningItems = (UserDefaults.standard.array(forKey: runningItemsKey) as? [Int] ?? []).map(Int64.init) {
        didSet { UserDefaults.standard.set(runningItems.map(Int.init), forKey: Self.runningItemsKey) }
    }
    var hasPreviousSetup = FileManager.default.fileExists(atPath: previousSetupURL.path)
    private(set) var shown: [LibraryItem] = []
    private(set) var foundRows: [FoundRow] = []
    private(set) var categories: [Category] = []
    private(set) var tags: [(name: String, count: Int)] = []
    private(set) var collections: [(name: String, count: Int)] = []
    /// What the window's bottom line says: the scan's progress, or its result
    var status = ""
    private(set) var isScanning = false
    /// What the manuals' reader is doing, while it does
    private(set) var reading: LibraryReader.Progress?
    /// Whether it goes on by itself after a scan. Pause turns it off.
    private(set) var readsManuals = UserDefaults.standard.savedBool(readsManualsKey) ?? true
    /// Dropped files are being looked at
    var isAdding = false
    /// What was dropped, while the review sheet shows it
    var review: LibraryReview?
    @ObservationIgnored var stagingFolder: URL?
    @ObservationIgnored var reviewedURLs: [URL] = []

    var selection: Set<Int64> = []
    var filter = LibraryFilter.all { didSet { if (filter != oldValue) { updateShown() } } }
    var searchText = "" { didSet { if (searchText != oldValue) { sortOrder = []; updateShown() } } }
    /// Empty: by title, or a search's best first
    var sortOrder: [KeyPathComparator<LibraryItem>] = [] { didSet { updateShown() } }

    @ObservationIgnored private(set) var index: LibraryIndex?
    private var itemsByID: [Int64: LibraryItem] = [:]
    @ObservationIgnored private var hasOpened = false
    @ObservationIgnored private var scanCancelled = CancelFlag()
    @ObservationIgnored private var readCancelled = CancelFlag()
    @ObservationIgnored private var scanWaiters: [(Result<LibraryScanSummary, Error>) -> Void] = []

    final class CancelFlag: @unchecked Sendable {
        private let lock = NSLock()
        private var value = false
        var isSet: Bool { lock.withLock { value } }
        func set() { lock.withLock { value = true } }
    }

    var selectedItems: [LibraryItem] { selection.compactMap { itemsByID[$0] } }
    func item(_ id: Int64) -> LibraryItem? { itemsByID[id] }
    func url(_ item: LibraryItem) -> URL? { folder?.appendingPathComponent(item.path) }

    private init() {}

    // MARK: The folder

    /// Opens the library chosen before, and scans it, the first time it's needed.
    func openIfNeeded() {
        guard !hasOpened else { return }
        hasOpened = true
        guard let bookmark = UserDefaults.standard.data(forKey: Self.folderBookmarkKey) else { return }
        var isStale = false
        guard let url = try? URL(resolvingBookmarkData: bookmark, options: [.withSecurityScope], relativeTo: nil, bookmarkDataIsStale: &isStale),
              url.isFolder else {
            status = "The library folder can’t be found. Choose it again."
            return
        }
        do {
            try open(url, saveBookmark: isStale)
            scan()
        } catch {
            status = error.localizedDescription
        }
    }

    private func open(_ url: URL, saveBookmark: Bool) throws {
        let accessing = url.startAccessingSecurityScopedResource()
        do {
            let index = try LibraryIndex(folder: url)
            if (saveBookmark) {
                let bookmark = try url.bookmarkData(options: [.withSecurityScope], includingResourceValuesForKeys: nil, relativeTo: nil)
                UserDefaults.standard.set(bookmark, forKey: Self.folderBookmarkKey)
            }
            readCancelled.set()
            folder?.stopAccessingSecurityScopedResource()
            folder = url
            self.index = index
            selection = []
            filter = .all
            reload()
        } catch {
            if (accessing) { url.stopAccessingSecurityScopedResource() }
            throw error
        }
    }

    func chooseFolder() {
        guard !NSApp.isShowingModal else { return }
        let panel = NSOpenPanel()
        panel.title = "Choose Library Folder"
        panel.message = "Choose the folder that holds (or will hold) your carts, FinalGROM99, disks, tapes and manuals folders."
        panel.prompt = "Choose"
        panel.canChooseDirectories = true
        panel.canChooseFiles = false
        panel.canCreateDirectories = true
        guard let url = Automation.run(panel).first else { return }
        do {
            try use(url)
        } catch {
            Self.showError("Unable to use “\(url.lastPathComponent)” as the library", error.localizedDescription)
        }
    }

    func use(_ url: URL) throws {
        guard !isScanning else { throw LibraryError("Wait for the scan to finish.") }
        guard url.isFolder else { throw LibraryError("\(url.lastPathComponent) isn’t a folder.") }
        hasOpened = true
        try open(url, saveBookmark: true)
        scan()
    }

    // MARK: Scanning

    /// Brings the index up to date in the background. `completion` gets what changed.
    func scan(completion: ((Result<LibraryScanSummary, Error>) -> Void)? = nil) {
        guard let folder else {
            completion?(.failure(LibraryError("No library folder is chosen.")))
            return
        }
        if let completion { scanWaiters.append(completion) }
        guard !isScanning else { return }
        isScanning = true
        status = "Looking for files…"
        let cancelled = CancelFlag()
        scanCancelled = cancelled
        let progress: @Sendable (Int, Int) -> Void = { done, total in
            guard done % 20 == 0 || done == total else { return }
            DispatchQueue.main.async { LibraryModel.shared.status = "Reading \(done) of \(total) new or changed items…" }
        }
        DispatchQueue.global(qos: .utility).async {
            let result = Result { try LibraryScanner(folder: folder, progress: progress, isCancelled: { cancelled.isSet }).scan() }
            DispatchQueue.main.async { LibraryModel.shared.finishScan(result) }
        }
    }

    private func finishScan(_ result: Result<LibraryScanSummary, Error>) {
        isScanning = false
        reload()
        switch result {
        case .success(let summary): status = summary.text
        case .failure(is CancellationError): status = "Scan stopped"
        case .failure(let error): status = "The scan stopped: \(error.localizedDescription)"
        }
        let waiters = scanWaiters
        scanWaiters = []
        waiters.forEach { $0(result) }
        readManuals()
    }

    func stopScan() { scanCancelled.set() }

    // MARK: Reading manuals

    /// The words around what the search found in an item's manual or pictures
    func passage(in item: LibraryItem) -> String? {
        guard !searchText.isEmpty else { return nil }
        return (try? index?.excerpt(searchText, item: item.id)).flatMap { $0 }?.replacingOccurrences(of: "\n", with: " ")
    }

    /// Reads the text of manuals and pictures not read yet, in the background, unless it was paused.
    func readManuals() {
        guard readsManuals, reading == nil, let folder, let index, (try? index.nextUnread()) != nil || (try? index.nextUnreadImage()) != nil else { return }
        let cancelled = CancelFlag()
        readCancelled = cancelled
        reading = LibraryReader.Progress()
        // Below the emulator, so that it keeps its timing. (.background took 3 times as long, and minutes to start.)
        DispatchQueue.global(qos: .utility).async {
            let result = Result {
                try LibraryReader(folder: folder, progress: { progress in
                    DispatchQueue.main.async { if (!cancelled.isSet) { LibraryModel.shared.reading = progress } }
                }, isCancelled: { cancelled.isSet }).read()
            }
            DispatchQueue.main.async {
                let model = LibraryModel.shared
                model.reading = nil
                var hasFailed = false
                if case .failure(let error) = result {
                    hasFailed = true
                    model.status = "Reading the manuals stopped: \(error.localizedDescription)"
                }
                model.reload()
                // Another folder was chosen meanwhile, reading was resumed before it had stopped, or a picture was added at the end
                if (cancelled.isSet || !hasFailed) { model.readManuals() }
            }
        }
    }

    func setReadsManuals(_ reads: Bool) {
        readsManuals = reads
        UserDefaults.standard.set(reads, forKey: Self.readsManualsKey)
        if (reads) { readManuals() } else { readCancelled.set() }
    }

    // MARK: What's shown

    /// Reads the items again after the index changed.
    func reload() {
        guard let index else { return }
        do {
            items = try index.items()
            sets = try index.sets()
            images = try index.images()
        } catch {
            status = error.localizedDescription
            return
        }
        itemsByID = Dictionary(uniqueKeysWithValues: items.map { ($0.id, $0) })
        selection = selection.filter { itemsByID[$0] != nil }

        var counts: [String: Int] = [:], tagCounts: [String: Int] = [:], collectionCounts: [String: Int] = [:]
        for item in items where !item.isMissing {
            counts[item.category, default: 0] += 1
            item.tags.forEach { tagCounts[$0, default: 0] += 1 }
            if (!item.collection.isEmpty) { collectionCounts[item.collection, default: 0] += 1 }
        }
        // COLLECT's folders are listed as collections instead
        let byTop = Dictionary(grouping: counts.keys.filter { !$0.isEmpty && $0 != "COLLECT" }) { String($0.prefix { $0 != "/" }) }
        categories = byTop.keys.sorted(using: .localizedStandard).map { top in
            let names = byTop[top]!.sorted(using: .localizedStandard)
            let children = names.filter { $0 != top }.map { Category(id: $0, title: String($0.dropFirst(top.count + 1)), count: counts[$0]!) }
            return Category(id: top, title: top, count: names.reduce(0) { $0 + counts[$1]! }, children: children.isEmpty ? nil : children)
        }
        tags = tagCounts.sorted { $0.key.localizedStandardCompare($1.key) == .orderedAscending }.map { ($0.key, $0.value) }
        collections = collectionCounts.sorted { $0.key.localizedStandardCompare($1.key) == .orderedAscending }.map { ($0.key, $0.value) }
        updateShown()
    }

    /// Changes the index, then shows it as it is now.
    @discardableResult
    func change(_ body: (LibraryIndex) throws -> Void) -> Bool {
        guard let index else { return false }
        defer { reload() }
        do {
            try index.transaction { try body(index) }
            return true
        } catch {
            Self.showError("Unable to change the library", error.localizedDescription)
            return false
        }
    }

    func report(_ message: String) {
        status = message
        Automation.report(message)
    }

    func isShown(_ item: LibraryItem) -> Bool {
        if case .missing = filter { return item.isMissing }
        guard !item.isMissing else { return false }
        switch filter {
        case .all, .missing, .suggestions: return true
        case .set(let id): return set(id)?.items.contains(item.id) == true
        case .needsReview: return item.needsReview
        case .kind(let kind): return item.kind == kind
        case .category(let name): return item.category == name || item.category.hasPrefix(name + "/")
        case .tag(let tag): return item.tags.contains(tag)
        case .collection(let name): return item.collection == name
        }
    }

    private func updateShown() {
        var result = items
        if (LibraryRules.searchQuery(searchText) != nil) {
            result = ((try? index?.search(searchText)) ?? []).compactMap { itemsByID[$0] }
        }
        result = result.filter(isShown)
        if case .set(let id) = filter, let order = set(id)?.items, LibraryRules.searchQuery(searchText) == nil {
            result.sort { order.firstIndex(of: $0.id)! < order.firstIndex(of: $1.id)! }
        }
        shown = sortOrder.isEmpty ? result : result.sorted(using: sortOrder)
        foundRows = rows(named: searchText)
    }

    /// The sidebar's categories, collections and accepted sets that a search finds by their names
    func rows(named text: String) -> [FoundRow] {
        guard LibraryRules.searchQuery(text) != nil else { return [] }
        func isFound(_ name: String) -> Bool { LibraryRules.isFound(name, by: text) }
        // A found category stands for its subcategories
        let found = categories.flatMap { isFound($0.id) ? [$0] : ($0.children ?? []).filter { isFound($0.id) } }
        return found.map { FoundRow(title: $0.id, symbol: "folder", count: $0.count, filter: .category($0.id)) }
            + collections.filter { isFound($0.name) }.map { FoundRow(title: $0.name, symbol: "shippingbox", count: $0.count, filter: .collection($0.name)) }
            + sets.filter { $0.state == .accepted && isFound($0.name) }.map { FoundRow(title: $0.name, symbol: "link", count: $0.items.count, filter: .set($0.id)) }
    }

    /// Shows all of a sidebar row, with no search in it.
    func show(_ row: LibraryFilter) {
        selection = []
        searchText = ""
        filter = row
    }

    func showInFinder(_ items: [LibraryItem]) {
        let urls = items.compactMap(url)
        if (!urls.isEmpty) { NSWorkspace.shared.activateFileViewerSelecting(urls) }
    }

    // MARK: The catalog

    /// Every item as CSV, for a spreadsheet: UTF-8 with the mark Excel needs to read it as such
    func catalog() -> Data {
        var text = LibraryRules.csvRow(["Title", "Kind", "Category", "Collection", "Tags", "Version", "Date", "Year", "Publisher", "Format",
                                        "Hardware", "Sets", "File", "Other files", "Size", "SHA-256", "Contents", "Notes", "Images", "Copied from", "Identical copies", "Missing"])
        var setNames: [Int64: [String]] = [:]
        for set in sets where set.state == .accepted { set.items.forEach { setNames[$0, default: []].append(set.name) } }
        for item in items {
            let hardware = item.neededHardware.map { $0.title + (item.hardware[$0] == .detected ? " (guess)" : "") }
            text += LibraryRules.csvRow([item.title, item.kind.singular, item.category, item.collection, item.tags.joined(separator: "; "),
                                         item.version, item.date, item.year, item.publisher, item.format,
                                         hardware.joined(separator: "; "), (setNames[item.id] ?? []).joined(separator: "; "), item.path,
                                         item.companions.joined(separator: "; "), String(item.size), item.sha256,
                                         item.contents.replacingOccurrences(of: "\n", with: "; "), item.notes, String(images[item.id]?.count ?? 0), item.source, item.identical,
                                         item.isMissing ? "Yes" : ""])
        }
        return Data("\u{FEFF}".utf8) + Data(text.utf8)
    }

    func exportCatalog() {
        guard !NSApp.isShowingModal else { return }
        let panel = NSSavePanel()
        panel.title = "Export Catalog"
        panel.prompt = "Export"
        panel.nameFieldStringValue = "TI-99 Library.csv"
        panel.allowedContentTypes = [.commaSeparatedText]
        guard let url = Automation.run(panel).first else { return }
        do {
            try catalog().write(to: url, options: .atomic)
            status = "Exported \(items.count) items to \(url.lastPathComponent)"
        } catch {
            Self.showError("Unable to export the catalog", error.localizedDescription)
        }
    }

    // MARK: Files

    /// `name`, or `name 2`, `name 3`… when that is taken in the folder
    nonisolated static func freeURL(_ name: String, in folder: URL) -> URL {
        let stem = LibraryRules.stem(name), ext = (name as NSString).pathExtension
        return (1...).lazy.map { folder.appendingPathComponent((($0 == 1) ? stem : "\(stem) \($0)") + (ext.isEmpty ? "" : ".\(ext)")) }
            .first { !FileManager.default.fileExists(atPath: $0.path) }!
    }

    static func showError(_ message: String, _ detail: String) {
        CartridgeModel.showError(message, detail)
    }
}
