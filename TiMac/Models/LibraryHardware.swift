//
//  LibraryHardware.swift
//  TiMac
//
//  The hardware a library item needs, guessed from its names, contents and disk format, and what to
//  start a disk with. No emulator types, so tools/library-check compiles it by itself.
//

import Foundation

enum LibraryHardware: String, CaseIterable, Identifiable {
    case memory32K, superAMS, speech, f18a, pico9918, v9938, geneve, genmod, pfm, ti998, mbx, pcode, tipi, sidMaster, forti, doubleDensity, hfdc

    enum State: String { case detected, confirmed, rejected }

    /// Only a Geneve has it, so a disk that needs it starts there
    var isGeneve: Bool { [.geneve, .genmod, .pfm].contains(self) }

    var id: Self { self }

    var title: String {
        switch self {
        case .memory32K: return "32K memory expansion"
        case .superAMS: return "SuperAMS"
        case .speech: return "Speech Synthesizer"
        case .f18a: return "F18A"
        case .pico9918: return "PICO9918"
        case .v9938: return "V9938"
        case .geneve: return "Geneve 9640"
        case .genmod: return "Geneve 9640 GenMod"
        case .pfm: return "Geneve PFM 512 (with MDOS in it)"
        case .ti998: return "TI-99/8"
        case .mbx: return "MBX"
        case .pcode: return "P-Code card"
        case .tipi: return "TIPI"
        case .sidMaster: return "SID Master 99"
        case .forti: return "FORTi"
        case .doubleDensity: return "Double-density disk controller"
        case .hfdc: return "Myarc HFDC"
        }
    }

    /// Words of a title, file name or category that name the hardware
    private static let words: [(pattern: String, hardware: LibraryHardware)] = [
        ("f18a", .f18a), ("pico9918", .pico9918), ("v9938|evpc", .v9938), ("(super|\\b)ams\\b|\\bsams", .superAMS),
        ("\\bspeech|textspeech|\\btext to speech", .speech), ("\\bgeneve\\b|\\bmdos\\b|\\b9640", .geneve), ("\\bmbx\\b", .mbx),
        ("\\btipi\\b", .tipi), ("\\bsid\\b|sidplay|sid ?master", .sidMaster), ("\\bforti\\b", .forti),
    ]

    /// What an item needs by its looks. A guess: the user confirms or rejects each.
    static func detect(_ item: LibraryItem) -> [LibraryHardware] {
        guard [.cartridge, .finalGROM, .disk, .tape].contains(item.kind) else { return [] }
        // Not the collection's name: everything on somebody's TIPI doesn't need a TIPI
        let text = [item.title, LibraryRules.stem(item.fileName), item.category].joined(separator: " ").lowercased().replacingOccurrences(of: "_", with: " ")
        var found = words.filter { text.range(of: $0.pattern, options: .regularExpression) != nil }.map(\.hardware)
        // In FinalGROM names a last 8 is the bank order: hello40-ti99-8.bin
        if (item.kind != .finalGROM && text.range(of: "\\b99[-/]8\\b", options: .regularExpression) != nil) { found.append(.ti998) }
        if (item.kind == .cartridge && item.format.lowercased() == "mbx") { found.append(.mbx) }
        if (item.kind == .disk) {
            let format = item.format.lowercased()
            if (LibraryRules.fileExtension(item.fileName) == "chd" || format.contains("high density")) {
                found.append(.hfdc)
            } else if (format.contains("double density") || format.contains("80 tracks")) {
                found.append(.doubleDensity)
            }
            if (item.contents.hasPrefix("p-System")) { found.append(.pcode) }
            // Infocom disks have an MDOS interpreter beside the TI ones: those start on either
            if (item.contents.contains("  PROGRAM  MDOS at ") && LibraryStarter.disk(contents: item.contents) == nil) { found.append(.geneve) }
            if (LibraryStarter.disk(contents: item.contents) == .editorAssembler || found.contains(.pcode)) { found.append(.memory32K) }
        }
        return allCases.filter(found.contains)
    }
}

/// The cartridge that starts what is on a disk
enum LibraryStarter {
    case extendedBASIC, editorAssembler

    /// By the keys of a cartridge's title
    var keys: [String] { self == .extendedBASIC ? ["extendedbasic"] : ["editorassembler"] }
    var title: String { self == .extendedBASIC ? "Extended BASIC" : "Editor/Assembler" }

    /// From a disk's catalog, a line per file: `NAME  PROGRAM  Extended BASIC`
    static func disk(contents: String) -> LibraryStarter? {
        let files = contents.split(separator: "\n").map(String.init)
        if (files.contains { $0.hasPrefix("LOAD  PROGRAM") || $0.hasPrefix("LOAD  INT/VAR 254") } ) { return .extendedBASIC }
        let hasBASIC = files.contains { $0.hasSuffix("  Extended BASIC") || $0.hasSuffix("  TI BASIC") }
        if (files.contains { $0.contains("  E/A ") } && !hasBASIC) { return .editorAssembler }
        return files.contains { $0.hasSuffix("  Extended BASIC") } ? .extendedBASIC : nil
    }
}

/// Items that belong together: a cartridge, its disks and its manual
struct LibrarySet: Identifiable, Equatable {
    enum State: String { case suggested, accepted, rejected }
    var id: Int64 = 0
    var name = ""
    var state = State.accepted
    /// The title key a suggestion came from
    var match: String?
    /// In the order opened: the first disk goes in DSK1
    var items: [Int64] = []

    /// Items of at least two kinds that share a title, or a disk folder with its initials (GAMES/TOD: Tunnels of Doom)
    static func suggestions(_ items: [LibraryItem]) -> [LibrarySet] {
        let items = items.filter { !$0.isMissing }
        let disks = items.filter { $0.kind == .disk && LibraryRules.floppyExtensions.contains(LibraryRules.fileExtension($0.fileName)) }
        let disksByKey = Dictionary(grouping: disks) { LibraryRules.seriesKey($0.title) }
        let disksByFolder = Dictionary(grouping: disks.filter { $0.collection.isEmpty && $0.category.contains("/") }) {
            String($0.category.split(separator: "/").last!).lowercased()
        }
        let others = Dictionary(grouping: items.filter { [.cartridge, .finalGROM, .manual, .tape].contains($0.kind) }) { LibraryRules.key($0.title) }

        return others.keys.sorted().compactMap { key in
            guard key.count >= 3, let group = others[key] else { return nil }
            func pick(_ kind: LibraryKind) -> [LibraryItem] { group.filter { $0.kind == kind }.sorted { ($0.path.count, $0.path) < ($1.path.count, $1.path) } }
            // One cartridge: a set opens one. The FinalGROM image is the same program
            let program = Array((pick(.cartridge) + pick(.finalGROM)).prefix(1))
            let manuals = pick(.manual), tapes = pick(.tape)
            let title = (program + manuals + tapes)[0].title
            let words = LibraryRules.titleWords(title)
            let initials = String(words.compactMap(\.first))
            var found = words.count >= 3 ? disksByFolder[initials] ?? [] : []
            // One folder's copy of the disks, a sorted folder's before a collection's
            let folders = Dictionary(grouping: disksByKey[key] ?? []) { ($0.path as NSString).deletingLastPathComponent }
            if let best = folders.min(by: { (($0.value[0].collection.isEmpty ? 0 : 1), -$0.value.count, $0.key) < (($1.value[0].collection.isEmpty ? 0 : 1), -$1.value.count, $1.key) }) {
                found = best.value + found.filter { !best.value.contains($0) }
            }
            found.sort { $0.path.localizedStandardCompare($1.path) == .orderedAscending }
            guard [program, manuals, tapes, found].filter({ !$0.isEmpty }).count >= 2 else { return nil }
            // Not "Ballyhoo Manual" for a disk and its manual
            let name = program.first?.title ?? (found + tapes + manuals).map(\.title).min { $0.count < $1.count } ?? title
            return LibrarySet(name: name, state: .suggested, match: key, items: (program + found + tapes + manuals).map(\.id))
        }
    }
}
