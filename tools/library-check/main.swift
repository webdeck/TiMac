import Foundation

var failures = 0
func check<T: Equatable>(_ name: String, _ got: T, _ want: T) {
    if (got != want) { failures += 1; print("FAIL \(name): got \(got), want \(want)") }
}

// Places
func place(_ path: String) -> [String] { let p = LibraryRules.place(path: path); return [p.folder, p.category, p.collection, p.collectionPath] }
check("sub", place("carts/GAMES/MAZE/a.rpk"), ["carts", "GAMES/MAZE", "", ""])
check("flat", place("carts/DEMOS/a.rpk"), ["carts", "DEMOS", "", ""])
check("range", place("FinalGROM99/GAMES/SHOOTER/C-K/x.bin"), ["FinalGROM99", "GAMES/SHOOTER", "", ""])
check("range S", place("FinalGROM99/GAMES/SHOOTER/S/x.bin"), ["FinalGROM99", "GAMES/SHOOTER", "", ""])
check("package", place("manuals/GAMES/TEXTADV/Infocom/Zork/a.pdf"), ["manuals", "GAMES/TEXTADV", "Infocom", "manuals/GAMES/TEXTADV/Infocom"])
check("collect", place("disks/COLLECT/tipi_disk/UTIL/a.dsk"), ["disks", "COLLECT", "tipi_disk", "disks/COLLECT/tipi_disk"])
check("root", place("disks/a.dsk"), ["disks", "", "", ""])
check("C", place("manuals/BOOKS/C/a.pdf"), ["manuals", "BOOKS/C", "", ""])

// Kinds
check("dsk in manuals", LibraryRules.kind(fileName: "a.DSK", folder: "manuals"), .disk)
check("bin in manuals", LibraryRules.kind(fileName: "a.bin", folder: "manuals"), nil)
check("txt", LibraryRules.kind(fileName: "a.txt", folder: "manuals"), .manual)
check("txt in package", LibraryRules.kind(fileName: "a.txt", folder: "manuals", isInPackage: true), nil)

// .bin sets
check("C D G", LibraryRules.binSets([("parsecC.bin", 8192), ("PARSECD.BIN", 8192), ("parsecG.bin", 24576), ("x8.bin", 1)]), [["parsecC.bin", "PARSECD.BIN", "parsecG.bin"], ["x8.bin"]])
check("large D", LibraryRules.binSets([("landC.bin", 8192), ("landD.bin", 65536)]), [["landC.bin"], ["landD.bin"]])
check("D alone", LibraryRules.binSets([("wizard.bin", 8192)]), [["wizard.bin"]])

// Titles
check("header", LibraryRules.title(programs: ["PARSEC"], fileName: "x.rpk"), "PARSEC")
check("empty header", LibraryRules.title(programs: ["MOVIE TEST"], fileName: "The_Lion_King8.bin"), "The Lion King8")
check("many", LibraryRules.title(programs: ["AB", "CD", "EF"], fileName: "multi.rpk"), "multi")
check("bin title", LibraryRules.binTitle(fileName: "TI-ACID8.bin"), "TI-ACID")
check("bin title G", LibraryRules.binTitle(fileName: "phm3013G.BIN"), "phm3013")
for pair in [("Tunnels of Doom.pdf", "tunnels_of_doom.rpk"), ("Tunnels of Doom", "TunnelsOfDoom"), ("Parsec (1982)", "PARSEC"),
             ("fw_rabbit_trail", "RABBIT TRAIL"), ("Adventure Manual", "adventure"), ("Donkey Kong v1.2", "DONKEY KONG"), ("TODGAME3", "todgame3")] {
    check("key \(pair.0)", LibraryRules.key(LibraryRules.title(fileName: pair.0.contains(".pdf") ? pair.0 : pair.0 + ".x")), LibraryRules.key(LibraryRules.title(fileName: pair.1.contains(".rpk") ? pair.1 : pair.1 + ".x")))
}
check("key differs", LibraryRules.key("Video Games 1") == LibraryRules.key("Video Games 2"), false)

check("series", ["TODGAME3", "TODGAME1", "todgame"].map(LibraryRules.seriesKey), ["todgame", "todgame", "todgame"])

// Versions
func version(_ name: String) -> [String?] { let v = LibraryRules.versionAndDate(fileName: name); return [v.version, v.date] }
check("ros", version("ros842c_20200327.dsk"), [nil, "2020-03-27"])
check("v2.1b", version("RXB v2.1b.dsk"), ["2.1b", nil])
check("plain", version("parsec.rpk"), [nil, nil])
check("dotted", version("SAMSBase 2.0.2 manual.pdf"), ["2.0.2", nil])

// Hardware, and what starts a disk
func needs(_ kind: LibraryKind, _ path: String, _ format: String = "", _ contents: String = "") -> [LibraryHardware] {
    LibraryHardware.detect(LibraryItem(kind: kind, path: path, title: LibraryRules.title(fileName: (path as NSString).lastPathComponent), category: LibraryRules.place(path: path).category, contents: contents, format: format))
}
check("f18a", needs(.finalGROM, "FinalGROM99/DEMOS/mandelF18A.bin"), [.f18a])
check("f18a folder", needs(.finalGROM, "FinalGROM99/DEMOS/F18A/x.bin"), [.f18a])
check("bank order", needs(.finalGROM, "FinalGROM99/DEMOS/hello40-ti99-8.bin"), [])
check("collection", needs(.disk, "disks/COLLECT/tipi_disk/games.dsk"), [])
check("sams", needs(.disk, "disks/TOOLS/TEST/AMSTEST_SAMS.dsk"), [.superAMS])
check("games", needs(.disk, "disks/GAMES/MIXED/games.dsk"), [])
check("inside", needs(.disk, "disks/MUSIC/Jamsession.dsk"), [])
check("density", needs(.disk, "disks/A/x.dsk", "2 sides, 40 tracks, 18 sectors/track, double density"), [.doubleDensity])
check("E/A", needs(.disk, "disks/A/x.dsk", "", "Volume X\nGAME  PROGRAM  E/A 5 at >A000"), [.memory32K])
check("MDOS", needs(.disk, "disks/A/x.dsk", "", "Volume X\nGAME  PROGRAM  MDOS at >0400, more\nGAMF  PROGRAM  MDOS at >4300"), [.geneve])
check("MDOS and TI", needs(.disk, "disks/A/x.dsk", "", "Volume X\nINF  PROGRAM  MDOS at >0400\nZORK  PROGRAM  E/A 5 at >A000"), [.memory32K])
check("manual", needs(.manual, "manuals/HARDWARE/VIDEO/F18A.pdf"), [])
check("starts XB", LibraryStarter.disk(contents: "Volume X\nLOAD  PROGRAM  Extended BASIC\nA  DIS/FIX 80  E/A 3 object"), .extendedBASIC)
check("starts E/A", LibraryStarter.disk(contents: "Volume X\nA  DIS/FIX 80  E/A 3 object"), .editorAssembler)
check("starts nothing", LibraryStarter.disk(contents: "Volume X\nA  DIS/VAR 80"), nil)

check("percent", ["Space%20Battle.dsk", "100%.dsk"].map(LibraryRules.title(fileName:)), ["Space Battle", "100%"])
check("video", LibraryRules.title(programs: ["VIDEO TEST"], fileName: "BestOfDottie8.bin"), "BestOfDottie8")

check("versions", ["sabrewulf-v9938-2.rpk", "SAMS-Board-FRAM-V1_2025-08-27.pdf", "FuncSpec_V3_0_03_28_1983.pdf", "DKSPRING_8.20261017.bin", "Press_2.3.1_Guide.pdf", "v99probe8.bin", "rxb_v555.rpk"].map { name in
    let found = LibraryRules.versionAndDate(fileName: name)
    return "\(found.version ?? "-") \(found.date ?? "-")"
}, ["- -", "1 2025-08-27", "3.0 1983-03-28", "- 2026-10-17", "2.3.1 -", "- -", "555 -"])

check("picture kinds", ["Overlay - Honey Hunt.jpg", "Title Screen.png", "box.jpg", "x.png"].map(LibraryRules.imageKind), [.keypadOverlay, .screenshot, .boxArt, .other])

// Adding
check("escape", ["../x", "..", "/etc", "a:b", ".hidden", "ok.dsk"].map(LibraryRules.safeName), ["-x", "file", "-etc", "a-b", "hidden", "ok.dsk"])
check("long", LibraryRules.safeName(String(repeating: "é", count: 300) + ".dsk").utf8.count <= 200, true)
check("collection names", ["My Disks ", "A-L", "S", "", "a/b", ".x", "blank"].map(LibraryRules.collectionName), ["My Disks", nil, nil, nil, nil, nil, "blank"])
check("renamed categories", [("GAMES", "PLAY"), ("GAMES/RPG", " Role "), ("GAMES/RPG", "A/B"), ("GAMES/RPG", "A-L"), ("GAMES", ""), ("GAMES", ".x"), ("COLLECT", "X"), ("GAMES", "Collect"), ("GAMES/RPG", "COLLECT")]
    .map { LibraryRules.renamedCategory($0.0, to: $0.1) }, ["PLAY", "GAMES/Role", nil, nil, nil, nil, nil, nil, "GAMES/COLLECT"])
check("moved categories", [("MUSIC", "GAMES"), ("GAMES/RPG", nil), ("GAMES/RPG", "EDU"), ("GAMES/RPG", "GAMES"), ("GAMES/RPG", "COLLECT"), ("COLLECT", "GAMES"), ("A-L", "GAMES"), ("X/COLLECT", nil), ("X", "A/B")]
    .map { LibraryRules.movedCategory($0.0, into: $0.1) }, ["GAMES/MUSIC", "RPG", "EDU/RPG", "GAMES/RPG", nil, nil, nil, nil, nil])
check("categories", ["GAMES", "GAMES/MAZE", " Mine / Two ", "", "A/B/C", "../x", "GAMES/A-L", "BOOKS/C"].map(LibraryRules.categoryName), ["GAMES", "GAMES/MAZE", "Mine/Two", nil, nil, nil, nil, "BOOKS/C"])
check("letters", ["dragon.bin", "S1.bin", "4aflyer.bin", "zed.bin"].map { LibraryRules.letterFolder(for: $0, in: ["0-B", "C-K", "S", "T-Z", "old"]) }, ["C-K", "S", "0-B", "T-Z"])
let existing: Set<String> = ["GAMES/MAZE", "GAMES/SHOOTER", "TOOLS/DISK", "MISC"]
func guess(_ title: String, _ path: String, _ same: [LibraryItem] = []) -> String? { LibraryRules.category(kind: .disk, title: title, contents: "", path: path, sameTitle: same, existing: existing) }
check("same title", guess("x", "x.dsk", [LibraryItem(kind: .manual, path: "manuals/GAMES/MAZE/x.pdf", title: "x", category: "GAMES/MAZE")]), "GAMES/MAZE")
check("folder", guess("x", "stuff.zip/games/shooter/x.dsk"), "GAMES/SHOOTER")
check("word", guess("Disk Manager 1000", "a.dsk"), "TOOLS/DISK")
check("unsure", guess("QXZ", "a.dsk"), nil)

// Sets
let library = [LibraryItem(id: 1, kind: .cartridge, path: "carts/GAMES/RPG/tod.rpk", title: "Tunnels of Doom"),
               LibraryItem(id: 2, kind: .manual, path: "manuals/GAMES/RPG/x.pdf", title: "TUNNELS OF DOOM manual"),
               LibraryItem(id: 3, kind: .disk, path: "disks/GAMES/TOD/quest.dsk", title: "quest", category: "GAMES/TOD"),
               LibraryItem(id: 4, kind: .disk, path: "disks/COLLECT/a/tunnelsofdoom2.dsk", title: "tunnelsofdoom2", category: "COLLECT", collection: "a"),
               LibraryItem(id: 5, kind: .disk, path: "disks/GAMES/RPG/other.dsk", title: "other", category: "GAMES/RPG"),
               LibraryItem(id: 6, kind: .manual, path: "manuals/a.pdf", title: "alone")]
check("sets", LibrarySet.suggestions(library).map(\.items), [[1, 4, 3, 2]])

// CSV
check("csv", LibraryRules.csvRow(["a,b", "say \"hi\"", "=1+1", "-5", "two\nlines", ""]), "\"a,b\",\"say \"\"hi\"\"\",'=1+1,-5,\"two\nlines\",\r\n")

// The index
do {
    let folder = URL(fileURLWithPath: CommandLine.arguments[1])
    let index = try LibraryIndex(folder: folder)
    var item = LibraryItem(kind: .cartridge, path: "carts/GAMES/SHOOTER/parsec.rpk", title: "PARSEC", category: "GAMES/SHOOTER", contents: "PARSEC", tags: ["mine", "arcade"])
    item.id = try index.save(item)
    let disk = try index.save(LibraryItem(kind: .disk, path: "disks/a_maze-ing.dsk", title: "it's; DROP TABLE items", contents: "TELCO PROGRAM"))
    check("saved", try index.items().map(\.title), ["it's; DROP TABLE items", "PARSEC"])
    check("prefix", try index.search("pars"), [item.id])
    check("two words", try index.search("shooter parsec"), [item.id])
    check("tag", try index.search("arcade"), [item.id])
    check("file name", try index.search("maze ing"), [disk])
    check("punctuation", try index.search("\"* OR ("), try index.search("or"))
    item.title = "Beyond"; item.tags = []
    try index.save(item)
    check("changed", try index.search("arcade"), [])
    check("two connections", try LibraryIndex(folder: folder).item(id: item.id)?.title, "Beyond")
    try? index.transaction { try index.remove(disk); throw LibraryError("stop") }
    check("rolled back", try index.items().count, 2)
    let set = try index.save(LibrarySet(name: "Pair", items: [disk, item.id]))
    check("set's name", try index.search("PAI"), [disk, item.id])
    try index.save(LibrarySet(id: set, name: "Pair", state: .suggested, items: [disk, item.id]))
    check("suggested set's name", try index.search("pair"), [])
    try index.save(LibrarySet(id: set, name: "Pair", items: [disk, item.id]))
    check("name", ["shoot games", "shooters", "", "ame"].map { LibraryRules.isFound("GAMES/Shooter", by: $0) }, [true, false, false, false])
    check("name's accents", LibraryRules.isFound("Café", by: "cafe"), true)
    check("set order", try index.sets().map(\.items), [[disk, item.id]])
    item.hardware = [.f18a: .rejected]
    try index.save(item)
    check("hardware", try index.item(id: item.id)?.hardware, [.f18a: .rejected])
    let favorite = UUID()
    item.favorite = favorite
    try index.save(item)
    check("favorite", [try index.item(id: item.id)?.favorite, try index.items().first { $0.id == item.id }?.favorite], [favorite, favorite])
    item.favorite = nil
    try index.save(item)
    check("no favorite", try index.item(id: item.id)?.favorite == nil, true)
    check("hardware for a Geneve", [LibraryHardware.geneve, .genmod, .pfm, .ti998].map(\.isGeneve), [true, true, true, false])
    var picture = LibraryImage(item: disk, file: "box.png")
    picture.id = try index.save(picture)
    check("unread picture", try index.nextUnreadImage()?.remaining, 1)
    try index.saveText("Texas Instruments\nspacecraft, blue sky", of: picture)
    check("picture read", try index.nextUnreadImage() == nil, true)
    check("picture text", try index.search("spacecraft"), [disk])
    picture.caption = "front cover"
    try index.save(picture)
    check("caption", try index.search("front cover spacecraft"), [disk])
    try index.forgetText(of: disk)
    check("picture text stays", try index.search("spacecraft"), [disk])
    try index.remove(picture)
    check("picture removed", try index.search("spacecraft"), [])
    // An index of version 1 gets the pictures' text column, and loses its ROMs
    let old = folder.appendingPathComponent("old", isDirectory: true)
    try FileManager.default.createDirectory(at: old, withIntermediateDirectories: true)
    do {
        let index = try LibraryIndex(folder: old)
        try index.save(LibraryImage(item: try index.save(LibraryItem(kind: .disk, path: "disks/a.dsk", title: "a", modified: 5)), file: "a.png"))
        try index.save(LibraryItem(path: "roms/telco.zip", title: "telco"))
        try index.run("UPDATE items SET kind = 'rom' WHERE title = 'telco'")
        try index.run("ALTER TABLE images DROP COLUMN text")
        try index.run("PRAGMA user_version = 1")
    }
    check("version 1", try LibraryIndex(folder: old).nextUnreadImage()?.image.file, "a.png")
    check("version 1 ROMs", try LibraryIndex(folder: old).items().map(\.title), ["a"])
    // and has its disks read again
    check("version 1 disks", try LibraryIndex(folder: old).items().map(\.modified), [0])
    check("version 1 ROMs' search", try LibraryIndex(folder: old).search("telco"), [])
    try index.remove(disk)
    check("set after removal", try index.sets().first { $0.id == set }?.items, [item.id])
    check("removed", try index.search("telco"), [])
} catch {
    failures += 1
    print("FAIL index: \(error.localizedDescription)")
}
print(failures == 0 ? "All library checks passed" : "\(failures) failed")
exit(failures == 0 ? 0 : 1)
