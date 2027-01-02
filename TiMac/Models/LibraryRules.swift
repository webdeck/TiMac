//
//  LibraryRules.swift
//  TiMac
//
//  What the library works out from names and paths alone: an item's kind, category and collection,
//  which .bin files belong together, and titles. No emulator types, so tools/library-check compiles
//  it by itself. See docs/library.md.
//

import Foundation

enum LibraryKind: String, CaseIterable, Identifiable {
    case cartridge, finalGROM, disk, tape, manual
    /// A folder kept whole, with files the library doesn't list one by one
    case package

    var id: Self { self }

    var title: String {
        switch self {
        case .cartridge: return "Cartridges"
        case .finalGROM: return "FinalGROM 99"
        case .disk: return "Disks"
        case .tape: return "Tapes"
        case .manual: return "Manuals"
        case .package: return "Packages"
        }
    }

    var singular: String {
        switch self {
        case .cartridge: return "Cartridge"
        case .finalGROM: return "FinalGROM 99"
        case .disk: return "Disk"
        case .tape: return "Tape"
        case .manual: return "Manual"
        case .package: return "Package"
        }
    }

    /// The library's folder new items of this kind are copied to
    var folder: String? {
        switch self {
        case .cartridge: return "carts"
        case .finalGROM: return "FinalGROM99"
        case .disk: return "disks"
        case .tape: return "tapes"
        case .manual: return "manuals"
        case .package: return nil
        }
    }

    static let folders = allCases.compactMap(\.folder)
}

enum LibraryRules {
    static let floppyExtensions: Set<String> = ["dsk", "tdf", "dtk", "hfe"]
    static let otherDiskExtensions: Set<String> = ["chd", "cf7", "hda", "img", "iso", "cue"]
    static let manualExtensions: Set<String> = ["pdf"]
    /// Manuals only where they are filed as such: beside a package's sources they are loose files
    static let textExtensions: Set<String> = ["txt", "md", "rtf", "rtfd", "doc", "docx", "odt", "html", "a99", "xlsx"]
    /// The FinalGROM 99 loads the C, D and G files whose names differ only in that letter together
    static let setLetters = "CDG"
    static let secondBankSize = 0x2000

    static func fileExtension(_ name: String) -> String { (name as NSString).pathExtension.lowercased() }
    static func stem(_ name: String) -> String { (name as NSString).deletingPathExtension }

    /// Hidden files, and what the Mac adds to folders and zips
    static func isIgnored(_ name: String) -> Bool {
        name.hasPrefix(".") || name == "__MACOSX" || name == "Icon\r" || name == "Thumbs.db"
    }

    /// The kind of a file by its extension and the library folder it's in, or nil for one that isn't
    /// listed by itself. `isInPackage`: below its category, where text files belong to the package.
    static func kind(fileName: String, folder: String, isInPackage: Bool = false) -> LibraryKind? {
        let ext = fileExtension(fileName)
        if (ext == "rpk") { return .cartridge }
        if (floppyExtensions.contains(ext)) { return .disk }
        if (manualExtensions.contains(ext)) { return .manual }
        switch folder {
        case "carts": return ext == "bin" ? .finalGROM : nil
        case "FinalGROM99": return ["bin", "gcs"].contains(ext) ? .finalGROM : nil
        case "disks": return otherDiskExtensions.contains(ext) ? .disk : nil
        case "tapes": return ["wav", "zip"].contains(ext) ? .tape : nil
        case "manuals": return textExtensions.contains(ext) && !isInPackage ? .manual : nil
        default: return nil
        }
    }

    /// A folder that splits a long category by first letter, for the FinalGROM 99's menu: `A-L`, `0-G`, `S`
    static func isLetterRange(_ name: String) -> Bool {
        name.range(of: "^[0-9A-Z](-[0-9A-Z])?$", options: .regularExpression) != nil
    }

    struct Place: Equatable {
        var folder = ""         // carts, disks…
        var category = ""       // GAMES/SHOOTER
        var collection = ""     // the package or COLLECT folder it's in
        /// The collection's folder, relative to the library
        var collectionPath = ""
    }

    /// Where a file is, from its path relative to the library.
    static func place(path: String) -> Place {
        var parts = path.split(separator: "/").map(String.init)
        guard parts.count > 1 else { return Place() }
        parts.removeLast()
        var place = Place(folder: parts[0])
        var depth = 1
        if (parts.count > 1) {
            place.category = parts[1]
            depth = 2
            // LANGUAGE/C is a category; only a range such as A-L splits one of a single name
            if (parts[1] != "COLLECT" && parts.count > 2 && !(isLetterRange(parts[2]) && parts[2].contains("-"))) {
                place.category += "/" + parts[2]
                depth = 3
            }
        }
        if (parts.count > depth && isLetterRange(parts[depth])) { depth += 1 }
        if (parts.count > depth) {
            place.collection = parts[depth]
            place.collectionPath = parts[...depth].joined(separator: "/")
        }
        return place
    }

    /// Groups .bin files that load together (the rule of `BinModule`): names equal but for a last C, D
    /// or G, in one folder. `files` are names and sizes. The first name of each group is the item's.
    static func binSets(_ files: [(name: String, size: Int)]) -> [[String]] {
        var sets: [String: [Character: (name: String, size: Int)]] = [:]
        var alone: [[String]] = []
        for file in files.sorted(by: { $0.name < $1.name }) {
            let name = stem(file.name).uppercased()
            guard fileExtension(file.name) == "bin", name.count > 1, let letter = name.last, setLetters.contains(letter),
                  sets[String(name.dropLast())]?[letter] == nil else {
                alone.append([file.name])
                continue
            }
            sets[String(name.dropLast()), default: [:]][letter] = file
        }
        for var set in sets.values {
            // A D file that isn't a second bank is a ROM whose name happens to end in D
            if let second = set["D"], set["C"] == nil || second.size > secondBankSize {
                alone.append([second.name])
                set["D"] = nil
            }
            let names = setLetters.compactMap { set[$0]?.name }
            if (!names.isEmpty) { alone.append(names) }
        }
        return alone.sorted { $0[0] < $1[0] }
    }

    /// The kind of a dropped file by its name alone. (Console and card ROMs, and zips, are told apart by what is in them.)
    static func kind(droppedName name: String) -> LibraryKind? {
        let ext = fileExtension(name)
        if (ext == "gcs") { return .finalGROM }
        if (ext == "wav") { return .tape }
        if (otherDiskExtensions.contains(ext)) { return .disk }
        return kind(fileName: name, folder: "manuals")
    }

    /// One part of a path as a plain file name, so that a zip's `../x` or `/x` stays in its folder
    static func safeName(_ name: String) -> String {
        var name = String(name.unicodeScalars.filter { $0.value >= 32 && $0.value != 127 }.map(Character.init))
            .replacingOccurrences(of: "/", with: "-").replacingOccurrences(of: ":", with: "-").replacingOccurrences(of: "\\", with: "-")
        name = String(name.drop { $0 == "." || $0 == " " })
        // The file system takes 255 bytes; room is left for a suffix
        while name.utf8.count > 200 { name = String(stem(name).dropLast(8)) + (fileExtension(name).isEmpty ? "" : "." + (name as NSString).pathExtension) }
        return name.isEmpty ? "file" : name
    }

    static func day(_ date: Date) -> String {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.dateFormat = "yyyy-MM-dd"
        return formatter.string(from: date)
    }

    /// A category as typed, or nil when it can't be a folder: one name, or two, that a scan reads back as the same
    static func categoryName(_ text: String) -> String? {
        let parts = text.split(separator: "/").map { $0.trimmingCharacters(in: .whitespaces) }
        guard (1...2).contains(parts.count), parts.allSatisfy({ !$0.isEmpty && $0 == safeName($0) }) else { return nil }
        let name = parts.joined(separator: "/")
        return place(path: "disks/\(name)/x").category == name ? name : nil
    }

    /// A category with the last part of its name changed, or nil when that can't be a folder or is COLLECT, whose folders are collections
    static func renamedCategory(_ category: String, to name: String) -> String? {
        let parent = category.contains("/") ? category.prefix { $0 != "/" } + "/" : ""
        guard !name.contains("/"), let new = categoryName(parent + name), category != "COLLECT", new.uppercased() != "COLLECT" else { return nil }
        return new
    }

    /// A collection's name as typed, or nil when a scan wouldn't read its folder back as one
    static func collectionName(_ text: String) -> String? {
        let name = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard name == safeName(name), place(path: "disks/COLLECT/\(name)/x").collection == name else { return nil }
        return name
    }

    /// A category inside another, or at the top level for nil. Nil when it can't be there: categories are two deep.
    static func movedCategory(_ category: String, into parent: String?) -> String? {
        let name = category.split(separator: "/").last.map(String.init) ?? ""
        guard category != "COLLECT", let new = categoryName(parent.map { $0 + "/" + name } ?? name), new.uppercased() != "COLLECT" else { return nil }
        return new
    }

    /// The letter folder (0-B, C-K, S) a file belongs in, if a category is split that way
    static func letterFolder(for fileName: String, in folders: [String]) -> String? {
        guard let first = fileName.uppercased().unicodeScalars.first(where: { CharacterSet.alphanumerics.contains($0) }) else { return nil }
        return folders.first { isLetterRange($0) && $0.unicodeScalars.first! <= first && first <= $0.unicodeScalars.last! }
    }

    /// Words of a title that say what it is
    private static let categoryWords: [(pattern: String, category: String)] = [
        ("zork|infocom|adventure", "GAMES/TEXTADV"), ("\\bmaze|munch|pac ?man", "GAMES/MAZE"), ("invader|shoot|blast", "GAMES/SHOOTER"),
        ("chess|checkers|backgammon|othello|poker|blackjack|solitaire|\\bcards?\\b|yahtzee", "GAMES/BOARD"),
        ("football|baseball|golf|tennis|soccer|hockey|bowling|olympic", "GAMES/SPORTS"), ("\\brac(e|er|ing)\\b|grand prix", "GAMES/RACING"),
        ("puzzle|tetris|sokoban", "GAMES/PUZZLE"), ("extended basic|\\bbasic\\b|\\brxb", "LANGUAGE/BASIC"), ("forth", "LANGUAGE/FORTH"),
        ("pascal", "LANGUAGE/PASCAL"), ("\\blogo\\b", "LANGUAGE/LOGO"), ("assembl|\\bminimem|mini memory", "LANGUAGE/ASM"),
        ("terminal|telco|modem|\\bbbs\\b", "TOOLS/COMMS"), ("disk (manager|utilit|fixer|copy)|dm ?1000|sector", "TOOLS/DISK"),
        ("paint|draw|graph", "TOOLS/GRAPHICS"), ("diagnostic|\\btest", "TOOLS/TEST"), ("ti-?writer|funnel|word process|editor", "BUSINESS/WRITING"),
        ("multiplan|spreadsheet|data ?base|tibase", "BUSINESS/DATA"), ("budget|finance|checkbook|securities", "BUSINESS/FINANCE"),
        ("math|addition|subtraction|multiplication|division|fraction|algebra|numeration", "EDU/MATH"), ("reading|spelling|grammar|alphabet", "EDU/READING"),
        ("music|\\bsid\\b|song", "MUSIC"), ("\\bdemos?\\b", "DEMOS"),
    ]

    /// Where a new item goes: with those of the same title, in the category its old folder is named after, or by its words. Nil when unsure.
    static func category(kind: LibraryKind, title: String, contents: String, path: String, sameTitle: [LibraryItem], existing: Set<String>) -> String? {
        if let same = sameTitle.first(where: { $0.kind == kind && !$0.category.isEmpty }) ?? sameTitle.first(where: { existing.contains($0.category) }) {
            return same.category
        }
        let folders = path.split(separator: "/").dropLast().map { $0.uppercased() }
        for (position, name) in folders.enumerated().reversed() {
            if position > 0, let whole = existing.first(where: { $0.uppercased() == folders[position - 1] + "/" + name }) { return whole }
            if let part = existing.sorted().first(where: { $0.uppercased() == name || $0.uppercased().hasSuffix("/" + name) }), part != "COLLECT" { return part }
        }
        for text in [title, stem((path as NSString).lastPathComponent).replacingOccurrences(of: "_", with: " "), kind == .disk ? "" : contents] {
            let text = text.lowercased()
            if let found = categoryWords.first(where: { text.range(of: $0.pattern, options: .regularExpression) != nil }) { return found.category }
        }
        return nil
    }

    static func imageKind(fileName: String) -> LibraryImage.Kind {
        let name = fileName.lowercased()
        let words: [(String, LibraryImage.Kind)] = [("overlay", .keypadOverlay), ("screen", .screenshot), ("box", .boxArt), ("disk", .diskLabel), ("manual", .manualCover), ("cover", .boxArt),
                                                    ("cart", .cartridgeLabel), ("label", .cartridgeLabel)]
        return words.first { name.contains($0.0) }?.1 ?? .other
    }

    // MARK: Titles

    /// A file name as a title: `tunnels_of_doom.rpk` is `tunnels of doom`
    static func title(fileName: String) -> String {
        // Downloaded files may have %20 for a space
        let stem = stem(fileName)
        let name = (stem.removingPercentEncoding ?? stem).replacingOccurrences(of: "_", with: " ")
        return name.split(separator: " ").joined(separator: " ")
    }

    /// Names in a cartridge's header that say nothing about it
    private static let emptyNames: Set<String> = ["MOVIE TEST", "VIDEO TEST", "MOVIE", "TEST", "PROGRAM", "RUN", "START", "GAME", "MENU", "PLAY"]

    /// A cartridge's title: its header's program name, unless that says nothing or there are many
    static func title(programs: [String], fileName: String) -> String {
        let names = programs.map { $0.trimmingCharacters(in: CharacterSet(charactersIn: " .\"'")) }
            .reduce(into: [String]()) { if (!$0.contains($1)) { $0.append($1) } }
            .filter { name in
                name.filter(\.isLetter).count > 1 && !emptyNames.contains(name.uppercased())
            }
        return (1...2).contains(names.count) ? names.joined(separator: " / ") : title(fileName: fileName)
    }

    /// Words that name the kind of thing rather than the program
    private static let noiseWords: Set<String> = ["manual", "manuals", "instructions", "instruction", "guide", "users", "user",
                                                  "docs", "doc", "documentation", "ocr", "ocred", "readme", "disk", "disks", "side", "cart", "cartridge",
                                                  "module", "ti", "99", "ti99", "4a", "994a", "phm", "phd", "db", "fw", "sf", "mb", "tape", "program"]

    /// A title reduced to what two items of the same program share, for matching: lower case,
    /// without a version, a number of a set or words such as "manual". Empty when nothing is left.
    static func key(_ title: String) -> String {
        words(title).joined()
    }

    static func words(_ title: String) -> [String] {
        var text = title.lowercased()
        for pattern in ["\\([^)]*\\)", "\\[[^\\]]*\\]", "\\bphm ?\\d+\\w?\\b", "\\bv?\\d+\\.\\d+[\\w.]*", "\\b(19|20)\\d\\d\\b", "['’]"] {
            text = text.replacingOccurrences(of: pattern, with: pattern == "['’]" ? "" : " ", options: .regularExpression)
        }
        // TunnelsOfDoom is three words only in its original case; joined keys make both alike
        var words = text.split { !$0.isLetter && !$0.isNumber }.map(String.init).filter { !noiseWords.contains($0) }
        if (words.count > 1 && ["the", "a"].contains(words[0])) { words.removeFirst() }
        return words
    }

    /// A title's words, small ones included, for its initials
    static func titleWords(_ title: String) -> [String] {
        title.lowercased().split { !$0.isLetter && !$0.isNumber }.map(String.init)
    }

    /// The key without the number or letter that tells a set's disks apart: `TODGAME3`, `Zork disk 2`, `CF1A`
    static func seriesKey(_ title: String) -> String {
        let key = key(title)
        guard let end = key.range(of: "([0-9]{1,2}[a-d]?|(?<=[0-9])[a-d])$", options: .regularExpression),
              key.distance(from: key.startIndex, to: end.lowerBound) >= 3 else { return key }
        return String(key[..<end.lowerBound])
    }

    /// Several C, D, G or bank-order letters end a FinalGROM file's name: `TI-ACID8`, `parsecG`
    static func binTitle(fileName: String) -> String {
        var name = stem(fileName)
        if let match = name.range(of: "[-_ ]?[8937]$", options: .regularExpression), name.distance(from: name.startIndex, to: match.lowerBound) > 2 {
            name.removeSubrange(match)
        } else if name.count > 3, let last = name.last, "CDG".contains(last), name.dropLast().last?.isLowercase == true || name.dropLast().last?.isNumber == true {
            name.removeLast()
        }
        return title(fileName: name + ".bin")
    }

    /// A version or date in a file name: `ros842c_20200327` is (nil, 2020-03-27), `RXB v2.1b` is (2.1b, nil)
    static func versionAndDate(fileName: String) -> (version: String?, date: String?) {
        var name = stem(fileName)
        func match(_ pattern: String) -> [String]? {
            guard let regex = try? NSRegularExpression(pattern: pattern, options: .caseInsensitive),
                  let found = regex.firstMatch(in: name, range: NSRange(name.startIndex..., in: name)) else { return nil }
            return (1..<found.numberOfRanges).map { Range(found.range(at: $0), in: name).map { String(name[$0]) } ?? "" }
        }
        let month = "(0[1-9]|1[0-2])", day = "(0[1-9]|[12]\\d|3[01])", year = "((?:19|20)\\d\\d)"
        var date: String?
        for (pattern, order) in [("(?<!\\d)\(year)[-_.]?\(month)[-_.]?\(day)(?!\\d)", [0, 1, 2]), ("(?<!\\d)\(month)[-_.]\(day)[-_.]\(year)(?!\\d)", [2, 0, 1])] {
            guard date == nil, let found = match(pattern), let range = name.range(of: pattern, options: .regularExpression) else { continue }
            date = order.map { found[$0] }.joined(separator: "-")
            // Its numbers aren't the version's: V1_2025-08-27
            name.replaceSubrange(range, with: " ")
        }
        // V9938 and its like are video chips
        let version = match("(?:^|[^a-z0-9])v(?!99[1-5]8)(?:er(?:sion)?)?[ ._-]?(\\d+(?:[._]\\d+)*[a-z]?)(?![a-z0-9])")?.first
            ?? match("(?:^|[^\\d.])(\\d+\\.\\d+(?:\\.\\d+)*[a-z]?)(?![\\d])")?.first
        return (version?.replacingOccurrences(of: "_", with: "."), date)
    }

    // MARK: CSV

    /// One row as RFC 4180 has it. A cell a spreadsheet would run as a formula gets an apostrophe first.
    static func csvRow(_ cells: [String]) -> String {
        cells.map { cell in
            var text = cell
            if let first = text.first, "=+-@\t\r".contains(first), Double(text) == nil { text = "'" + text }
            guard text.contains(where: { ",\"\n\r\r\n".contains($0) }) else { return text }
            return "\"" + text.replacingOccurrences(of: "\"", with: "\"\"") + "\""
        }.joined(separator: ",") + "\r\n"
    }

    /// A search as FTS5 reads it: every word, each as the start of one. Nil when it has none.
    static func searchQuery(_ text: String) -> String? {
        let words = text.split { !$0.isLetter && !$0.isNumber }
        return words.isEmpty ? nil : words.map { "\"\($0)\"*" }.joined(separator: " ")
    }

    /// Whether a search finds a set's, collection's or category's name: every word begins one of the name's, as in the index
    static func isFound(_ name: String, by text: String) -> Bool {
        func words(_ text: String) -> [Substring] {
            text.folding(options: [.caseInsensitive, .diacriticInsensitive], locale: nil).split { !$0.isLetter && !$0.isNumber }
        }
        let wanted = words(text), names = words(name)
        return !wanted.isEmpty && wanted.allSatisfy { word in names.contains { $0.hasPrefix(word) } }
    }
}
