//
//  LibraryIndex.swift
//  TiMac
//
//  The library's index: Library.sqlite in the library folder, with a full-text search table. Paths in
//  it are relative to that folder, so TiMac, TiMac Test and `sqlite3` can all read it. A connection
//  is used on one thread at a time; the scanner and the window each open their own.
//

import Foundation
import SQLite3

struct LibraryError: LocalizedError {
    let message: String
    init(_ message: String) { self.message = message }
    var errorDescription: String? { message }
}

struct LibraryItem: Identifiable, Equatable {
    var id: Int64 = 0
    var kind = LibraryKind.disk
    /// Relative to the library folder; a set of .bin files' first
    var path = ""
    /// The other files of a .bin set, by name
    var companions: [String] = []
    var title = ""
    /// The title was typed, so a new scan keeps it
    var isTitleEdited = false
    var category = ""
    var collection = ""
    var version = ""
    var date = ""
    var year = ""
    var publisher = ""
    var notes = ""
    /// What's inside: program names, a disk's files
    var contents = ""
    var format = ""
    var size: Int64 = 0
    var modified = 0.0
    var sha256 = ""
    /// Where the file was copied from, and its identical copies that weren't
    var source = ""
    var identical = ""
    /// The cartridge to open a disk or tape with
    var cartridge: Int64?
    /// The favorite whose settings it opens with, by its id
    var favorite: UUID?
    var usesFinalGROM = false
    /// Categorized by a guess nobody has confirmed
    var needsReview = false
    var isMissing = false
    var tags: [String] = []
    var hardware: [LibraryHardware: LibraryHardware.State] = [:]

    /// What opening it turns on, in the order Settings has it
    var neededHardware: [LibraryHardware] { LibraryHardware.allCases.filter { hardware[$0] == .detected || hardware[$0] == .confirmed } }
    var fileName: String { (path as NSString).lastPathComponent }
    var place: LibraryRules.Place { LibraryRules.place(path: path) }
    /// Every file of it, relative to the library
    var paths: [String] {
        let folder = (path as NSString).deletingLastPathComponent
        return [path] + companions.map { (folder as NSString).appendingPathComponent($0) }
    }
}

/// A picture of an item, in images/<item id>/ so that it stays when the item moves
struct LibraryImage: Identifiable, Equatable {
    enum Kind: String, CaseIterable, Identifiable {
        case boxArt, screenshot, cartridgeLabel, diskLabel, manualCover, keypadOverlay, other
        var id: Self { self }
        var title: String {
            switch self {
            case .boxArt: return "Box art"
            case .screenshot: return "Screenshot"
            case .cartridgeLabel: return "Cartridge label"
            case .diskLabel: return "Disk label"
            case .manualCover: return "Manual cover"
            case .keypadOverlay: return "MBX keypad overlay"
            case .other: return "Other"
            }
        }
    }

    var id: Int64 = 0
    var item: Int64
    var file: String
    var kind = Kind.other
    var caption = ""
    var position = 0
    /// What was recognized in it: its words, then what it shows. Nil until it is read
    var text: String?

    /// Relative to the library
    var path: String { "images/\(item)/\(file)" }
}

final class LibraryIndex {
    static let fileName = "Library.sqlite"
    private static let currentVersion = 4

    let folder: URL
    private var database: OpaquePointer?
    private var statements: [String: OpaquePointer] = [:]

    init(folder: URL) throws {
        self.folder = folder
        let path = folder.appendingPathComponent(Self.fileName).path
        guard sqlite3_open_v2(path, &database, SQLITE_OPEN_READWRITE | SQLITE_OPEN_CREATE | SQLITE_OPEN_FULLMUTEX, nil) == SQLITE_OK else {
            let message = database.map { String(cString: sqlite3_errmsg($0)) } ?? "out of memory"
            sqlite3_close_v2(database)
            throw LibraryError("Unable to open the library's index: \(message)")
        }
        sqlite3_busy_timeout(database, 10_000)
        try run("PRAGMA journal_mode = WAL")
        try run("PRAGMA foreign_keys = ON")
        try transaction {
            let version = try value("PRAGMA user_version")
            guard version <= Self.currentVersion else { throw LibraryError("The library's index was made by a newer version of TiMac.") }
            if (version == 0) {
                for statement in Self.schema { try run(statement) }
            } else {
                if (version < 2) { try run("ALTER TABLE images ADD COLUMN text TEXT") }
                if (version < 3) {
                    // ROMs were items once
                    try run("DELETE FROM search WHERE rowid IN (SELECT id FROM items WHERE kind = 'rom')")
                    try run("DELETE FROM items WHERE kind = 'rom'")
                }
                // The next scan reads disks again, for their MDOS programs
                if (version < 4) { try run("UPDATE items SET modified = 0 WHERE kind = 'disk'") }
            }
            // Not a new version, which would keep an older TiMac from opening the index
            try run("CREATE TABLE IF NOT EXISTS item_favorites (item INTEGER PRIMARY KEY REFERENCES items(id) ON DELETE CASCADE, favorite TEXT NOT NULL)")
            if (version < Self.currentVersion) { try run("PRAGMA user_version = \(Self.currentVersion)") }
        }
    }

    deinit {
        statements.values.forEach { sqlite3_finalize($0) }
        sqlite3_close_v2(database)
    }

    private static let schema = [
        """
        CREATE TABLE items (
            id INTEGER PRIMARY KEY, kind TEXT NOT NULL, path TEXT NOT NULL UNIQUE, companions TEXT NOT NULL DEFAULT '',
            title TEXT NOT NULL, title_edited INTEGER NOT NULL DEFAULT 0, category TEXT NOT NULL DEFAULT '', collection TEXT NOT NULL DEFAULT '',
            version TEXT NOT NULL DEFAULT '', date TEXT NOT NULL DEFAULT '', year TEXT NOT NULL DEFAULT '', publisher TEXT NOT NULL DEFAULT '',
            notes TEXT NOT NULL DEFAULT '', contents TEXT NOT NULL DEFAULT '', format TEXT NOT NULL DEFAULT '',
            size INTEGER NOT NULL DEFAULT 0, modified REAL NOT NULL DEFAULT 0, sha256 TEXT NOT NULL DEFAULT '',
            source TEXT NOT NULL DEFAULT '', identical TEXT NOT NULL DEFAULT '',
            cartridge INTEGER REFERENCES items(id) ON DELETE SET NULL, uses_finalgrom INTEGER NOT NULL DEFAULT 0,
            needs_review INTEGER NOT NULL DEFAULT 0, missing INTEGER NOT NULL DEFAULT 0, text_state INTEGER NOT NULL DEFAULT 0
        )
        """,
        "CREATE INDEX items_sha256 ON items(sha256)",
        "CREATE TABLE tags (item INTEGER NOT NULL REFERENCES items(id) ON DELETE CASCADE, tag TEXT NOT NULL, PRIMARY KEY (item, tag)) WITHOUT ROWID",
        // state: detected, confirmed or rejected
        "CREATE TABLE hardware (item INTEGER NOT NULL REFERENCES items(id) ON DELETE CASCADE, name TEXT NOT NULL, state TEXT NOT NULL, PRIMARY KEY (item, name)) WITHOUT ROWID",
        // state: suggested, accepted or rejected; match is a suggestion's title key, so a rejected one isn't made again
        "CREATE TABLE sets (id INTEGER PRIMARY KEY, name TEXT NOT NULL, state TEXT NOT NULL, match TEXT UNIQUE)",
        "CREATE TABLE set_items (set_id INTEGER NOT NULL REFERENCES sets(id) ON DELETE CASCADE, item INTEGER NOT NULL REFERENCES items(id) ON DELETE CASCADE, position INTEGER NOT NULL, PRIMARY KEY (set_id, item)) WITHOUT ROWID",
        "CREATE TABLE images (id INTEGER PRIMARY KEY, item INTEGER NOT NULL REFERENCES items(id) ON DELETE CASCADE, file TEXT NOT NULL, kind TEXT NOT NULL, caption TEXT NOT NULL DEFAULT '', position INTEGER NOT NULL, text TEXT)",
        // A manual's text while it is being read, a page at a time
        "CREATE TABLE pages (item INTEGER NOT NULL REFERENCES items(id) ON DELETE CASCADE, page INTEGER NOT NULL, text TEXT NOT NULL, PRIMARY KEY (item, page)) WITHOUT ROWID",
        "CREATE VIRTUAL TABLE search USING fts5(title, file, contents, labels, notes, body, tokenize = 'unicode61 remove_diacritics 2')",
    ]

    // MARK: SQL

    private func failure() -> LibraryError { LibraryError("The library's index: \(String(cString: sqlite3_errmsg(database)))") }

    private func prepare(_ sql: String, _ arguments: [Any?]) throws -> OpaquePointer {
        var statement = statements[sql]
        if (statement == nil) {
            guard sqlite3_prepare_v2(database, sql, -1, &statement, nil) == SQLITE_OK else { throw failure() }
            statements[sql] = statement
        }
        guard let statement else { throw failure() }
        sqlite3_reset(statement)
        sqlite3_clear_bindings(statement)
        let transient = unsafeBitCast(-1, to: sqlite3_destructor_type.self)    // SQLITE_TRANSIENT: it copies the text
        for (index, argument) in arguments.enumerated() {
            let position = Int32(index + 1)
            switch argument {
            case let text as String: sqlite3_bind_text(statement, position, text, -1, transient)
            case let flag as Bool: sqlite3_bind_int64(statement, position, flag ? 1 : 0)
            case let number as Int: sqlite3_bind_int64(statement, position, Int64(number))
            case let number as Int64: sqlite3_bind_int64(statement, position, number)
            case let number as Double: sqlite3_bind_double(statement, position, number)
            default: sqlite3_bind_null(statement, position)
            }
        }
        return statement
    }

    struct Row {
        fileprivate let statement: OpaquePointer
        func int(_ column: Int) -> Int64 { sqlite3_column_int64(statement, Int32(column)) }
        func double(_ column: Int) -> Double { sqlite3_column_double(statement, Int32(column)) }
        func text(_ column: Int) -> String { sqlite3_column_text(statement, Int32(column)).map { String(cString: $0) } ?? "" }
        func isNull(_ column: Int) -> Bool { sqlite3_column_type(statement, Int32(column)) == SQLITE_NULL }
    }

    func query<T>(_ sql: String, _ arguments: [Any?] = [], _ body: (Row) throws -> T) throws -> [T] {
        let statement = try prepare(sql, arguments)
        defer { sqlite3_reset(statement) }
        var result: [T] = []
        while true {
            switch sqlite3_step(statement) {
            case SQLITE_ROW: result.append(try body(Row(statement: statement)))
            case SQLITE_DONE: return result
            default: throw failure()
            }
        }
    }

    func run(_ sql: String, _ arguments: [Any?] = []) throws {
        _ = try query(sql, arguments) { _ in }
    }

    /// The first column of the first row, as a number
    func value(_ sql: String, _ arguments: [Any?] = []) throws -> Int {
        try query(sql, arguments) { Int($0.int(0)) }.first ?? 0
    }

    var lastInsertedID: Int64 { sqlite3_last_insert_rowid(database) }

    func transaction<T>(_ body: () throws -> T) throws -> T {
        try run("BEGIN IMMEDIATE")
        do {
            let result = try body()
            try run("COMMIT")
            return result
        } catch {
            try? run("ROLLBACK")
            throw error
        }
    }

    // MARK: Items

    private static let columns = "id, kind, path, companions, title, title_edited, category, collection, version, date, year, publisher, notes, "
        + "contents, format, size, modified, sha256, source, identical, cartridge, uses_finalgrom, needs_review, missing"

    private static func item(_ row: Row) -> LibraryItem {
        LibraryItem(id: row.int(0), kind: LibraryKind(rawValue: row.text(1)) ?? .disk, path: row.text(2),
                    companions: row.text(3).split(separator: "\n").map(String.init), title: row.text(4), isTitleEdited: row.int(5) != 0,
                    category: row.text(6), collection: row.text(7), version: row.text(8), date: row.text(9), year: row.text(10),
                    publisher: row.text(11), notes: row.text(12), contents: row.text(13), format: row.text(14), size: row.int(15),
                    modified: row.double(16), sha256: row.text(17), source: row.text(18), identical: row.text(19),
                    cartridge: row.isNull(20) ? nil : row.int(20), usesFinalGROM: row.int(21) != 0, needsReview: row.int(22) != 0,
                    isMissing: row.int(23) != 0)
    }

    /// Every item with its tags, by title
    func items() throws -> [LibraryItem] {
        var tags: [Int64: [String]] = [:]
        _ = try query("SELECT item, tag FROM tags ORDER BY tag") { tags[$0.int(0), default: []].append($0.text(1)) }
        var hardware: [Int64: [LibraryHardware: LibraryHardware.State]] = [:]
        _ = try query("SELECT item, name, state FROM hardware") { row in
            guard let name = LibraryHardware(rawValue: row.text(1)), let state = LibraryHardware.State(rawValue: row.text(2)) else { return }
            hardware[row.int(0), default: [:]][name] = state
        }
        let favorites = Dictionary(uniqueKeysWithValues: try query("SELECT item, favorite FROM item_favorites") { ($0.int(0), UUID(uuidString: $0.text(1))) })
        return try query("SELECT \(Self.columns) FROM items ORDER BY title COLLATE NOCASE, path") { row in
            var item = Self.item(row)
            item.favorite = favorites[item.id] ?? nil
            item.hardware = hardware[item.id] ?? [:]
            item.tags = tags[item.id] ?? []
            return item
        }
    }

    func item(id: Int64) throws -> LibraryItem? {
        var item = try query("SELECT \(Self.columns) FROM items WHERE id = ?", [id], Self.item).first
        for (name, state) in try query("SELECT name, state FROM hardware WHERE item = ?", [id], { ($0.text(0), $0.text(1)) }) {
            if let name = LibraryHardware(rawValue: name) { item?.hardware[name] = LibraryHardware.State(rawValue: state) }
        }
        item?.tags = try query("SELECT tag FROM tags WHERE item = ? ORDER BY tag", [id]) { $0.text(0) }
        item?.favorite = try query("SELECT favorite FROM item_favorites WHERE item = ?", [id]) { UUID(uuidString: $0.text(0)) }.first ?? nil
        return item
    }

    /// Adds or updates an item with its tags, and what a search finds it by.
    @discardableResult
    func save(_ item: LibraryItem) throws -> Int64 {
        var id = item.id
        let values: [Any?] = [item.kind.rawValue, item.path, item.companions.joined(separator: "\n"), item.title, item.isTitleEdited,
                              item.category, item.collection, item.version, item.date, item.year, item.publisher, item.notes, item.contents,
                              item.format, item.size, item.modified, item.sha256, item.source, item.identical, item.cartridge,
                              item.usesFinalGROM, item.needsReview, item.isMissing]
        let names = Self.columns.components(separatedBy: ", ").dropFirst()
        if (id == 0) {
            try run("INSERT INTO items (\(names.joined(separator: ", "))) VALUES (\(names.map { _ in "?" }.joined(separator: ", ")))", values)
            id = lastInsertedID
            try run("INSERT INTO search (rowid, body) VALUES (?, '')", [id])
        } else {
            // A file with other bytes has other text
            if (try value("SELECT COUNT(*) FROM items WHERE id = ? AND sha256 <> ?", [id, item.sha256]) > 0) { try forgetText(of: id) }
            try run("UPDATE items SET \(names.map { "\($0) = ?" }.joined(separator: ", ")) WHERE id = ?", values + [id])
        }
        try run("DELETE FROM tags WHERE item = ?", [id])
        for tag in Set(item.tags) { try run("INSERT INTO tags (item, tag) VALUES (?, ?)", [id, tag]) }
        try run("DELETE FROM item_favorites WHERE item = ?", [id])
        if let favorite = item.favorite { try run("INSERT INTO item_favorites (item, favorite) VALUES (?, ?)", [id, favorite.uuidString]) }
        try run("DELETE FROM hardware WHERE item = ?", [id])
        for (hardware, state) in item.hardware { try run("INSERT INTO hardware (item, name, state) VALUES (?, ?, ?)", [id, hardware.rawValue, state.rawValue]) }
        try run("UPDATE search SET title = ?, file = ?, contents = ?, labels = ?, notes = ? WHERE rowid = ?",
                [item.title, ([item.path] + item.companions).joined(separator: " "), item.contents,
                 ([item.category, item.collection, item.publisher, item.year] + item.tags).joined(separator: " "), item.notes, id])
        return id
    }

    func remove(_ id: Int64) throws {
        try run("DELETE FROM search WHERE rowid = ?", [id])
        try run("DELETE FROM items WHERE id = ?", [id])
    }

    // MARK: Manuals' text

    enum TextState: Int { case unread, read, failed }

    /// The next manual to read, the smallest first so that most can be searched soonest, and how many there are
    func nextUnread() throws -> (id: Int64, path: String, remaining: Int)? {
        let unread = "FROM items WHERE kind = 'manual' AND text_state = 0 AND missing = 0"
        guard let next = try query("SELECT id, path \(unread) ORDER BY size, id LIMIT 1", [], { ($0.int(0), $0.text(1)) }).first else { return nil }
        return (next.0, next.1, try value("SELECT COUNT(*) \(unread)"))
    }

    func pagesRead(of item: Int64) throws -> Set<Int> { Set(try query("SELECT page FROM pages WHERE item = ?", [item]) { Int($0.int(0)) }) }

    /// Keeps a page's text, if its manual wasn't removed meanwhile
    func saveText(_ text: String, page: Int, of item: Int64) throws {
        try run("INSERT OR REPLACE INTO pages (item, page, text) SELECT id, ?, ? FROM items WHERE id = ?", [page, text.replacingOccurrences(of: "\0", with: ""), item])
    }

    /// Lets searches find a manual's pages, all of them read
    func finishText(of item: Int64, _ state: TextState) throws {
        try transaction {
            try updateBody(of: item)
            try run("UPDATE items SET text_state = ? WHERE id = ?", [state.rawValue, item])
        }
    }

    func forgetText(of item: Int64) throws {
        try run("DELETE FROM pages WHERE item = ?", [item])
        try updateBody(of: item)
        try run("UPDATE items SET text_state = 0 WHERE id = ?", [item])
    }

    /// What a search finds inside an item: its pages, and its pictures' captions and text
    private func updateBody(of item: Int64) throws {
        let pages = try query("SELECT text FROM pages WHERE item = ? ORDER BY page", [item]) { $0.text(0) }
        let pictures = try query("SELECT caption, IFNULL(text, '') FROM images WHERE item = ? ORDER BY position, id", [item]) { [$0.text(0), $0.text(1)] }
        try run("UPDATE search SET body = ? WHERE rowid = ?", [(pages + pictures.joined().filter { !$0.isEmpty }).joined(separator: "\n"), item])
    }

    /// A file that isn't there any more, until a scan finds it again
    /// Not one that was moved to another path meanwhile
    func setMissing(_ item: Int64, path: String) throws { try run("UPDATE items SET missing = 1 WHERE id = ? AND path = ?", [item, path]) }

    // MARK: Images

    /// Every item's images, in order
    func images() throws -> [Int64: [LibraryImage]] {
        Dictionary(grouping: try query("SELECT id, item, file, kind, caption, position, text FROM images ORDER BY item, position, id") { row in
            LibraryImage(id: row.int(0), item: row.int(1), file: row.text(2), kind: LibraryImage.Kind(rawValue: row.text(3)) ?? .other,
                         caption: row.text(4), position: Int(row.int(5)), text: row.isNull(6) ? nil : row.text(6))
        }, by: \.item)
    }

    @discardableResult
    func save(_ image: LibraryImage) throws -> Int64 {
        if (image.id == 0) {
            let last = try value("SELECT IFNULL(MAX(position), -1) FROM images WHERE item = ?", [image.item])
            try run("INSERT INTO images (item, file, kind, caption, position) VALUES (?, ?, ?, ?, ?)", [image.item, image.file, image.kind.rawValue, image.caption, last + 1])
            return lastInsertedID
        }
        try run("UPDATE images SET kind = ?, caption = ?, position = ? WHERE id = ?", [image.kind.rawValue, image.caption, image.position, image.id])
        try updateBody(of: image.item)
        return image.id
    }

    func remove(_ image: LibraryImage) throws {
        try run("DELETE FROM images WHERE id = ?", [image.id])
        try updateBody(of: image.item)
    }

    /// The next picture to recognize, and how many there are
    func nextUnreadImage() throws -> (image: LibraryImage, remaining: Int)? {
        let unread = "FROM images WHERE text IS NULL"
        guard let next = try query("SELECT id, item, file \(unread) ORDER BY id LIMIT 1", [], { LibraryImage(id: $0.int(0), item: $0.int(1), file: $0.text(2)) }).first else { return nil }
        return (next, try value("SELECT COUNT(*) \(unread)"))
    }

    func saveText(_ text: String, of image: LibraryImage) throws {
        try transaction {
            try run("UPDATE images SET text = ? WHERE id = ?", [text.replacingOccurrences(of: "\0", with: ""), image.id])
            try updateBody(of: image.item)
        }
    }

    // MARK: Sets

    func sets() throws -> [LibrarySet] {
        var items: [Int64: [Int64]] = [:]
        _ = try query("SELECT set_id, item FROM set_items ORDER BY set_id, position") { items[$0.int(0), default: []].append($0.int(1)) }
        return try query("SELECT id, name, state, match FROM sets ORDER BY name COLLATE NOCASE") { row in
            LibrarySet(id: row.int(0), name: row.text(1), state: LibrarySet.State(rawValue: row.text(2)) ?? .suggested,
                       match: row.isNull(3) ? nil : row.text(3), items: items[row.int(0)] ?? [])
        }
    }

    @discardableResult
    func save(_ set: LibrarySet) throws -> Int64 {
        var id = set.id
        if (id == 0) {
            try run("INSERT INTO sets (name, state, match) VALUES (?, ?, ?)", [set.name, set.state.rawValue, set.match])
            id = lastInsertedID
        } else {
            try run("UPDATE sets SET name = ?, state = ? WHERE id = ?", [set.name, set.state.rawValue, id])
            try run("DELETE FROM set_items WHERE set_id = ?", [id])
        }
        for (position, item) in set.items.enumerated() {
            try run("INSERT OR IGNORE INTO set_items (set_id, item, position) VALUES (?, ?, ?)", [id, item, position])
        }
        return id
    }

    func removeSet(_ id: Int64) throws { try run("DELETE FROM sets WHERE id = ?", [id]) }

    /// Replaces the suggestions with new ones, but for those already answered and what an accepted set holds.
    func updateSuggestions() throws {
        let old = try sets()
        let answered = Set(old.filter { $0.state != .suggested }.compactMap(\.match))
        let accepted = old.filter { $0.state == .accepted }.map { Set($0.items) }
        for set in old where set.state == .suggested { try removeSet(set.id) }
        for set in LibrarySet.suggestions(try items()) where !answered.contains(set.match ?? "") {
            if (!accepted.contains { $0.isSuperset(of: set.items) }) { try save(set) }
        }
    }

    /// The items a search finds, best first, then those of the accepted sets whose name it finds
    func search(_ text: String) throws -> [Int64] {
        guard let match = LibraryRules.searchQuery(text) else { return [] }
        let found = try query("SELECT rowid FROM search WHERE search MATCH ? ORDER BY bm25(search, 20, 10, 5, 5, 5, 1)", [match]) { $0.int(0) }
        var known = Set(found)
        return found + (try sets().filter { $0.state == .accepted && LibraryRules.isFound($0.name, by: text) }.flatMap(\.items).filter { known.insert($0).inserted })
    }

    /// Where a search was found in a manual's text, with the words in brackets
    func excerpt(_ text: String, item: Int64) throws -> String? {
        guard let match = LibraryRules.searchQuery(text) else { return nil }
        return try query("SELECT snippet(search, 5, '[', ']', '…', 16) FROM search WHERE rowid = ? AND search MATCH ?",
                         [item, "body : (\(match))"]) { $0.text(0) }.first
    }
}
