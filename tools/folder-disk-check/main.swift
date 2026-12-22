// Run by run.sh, with a temporary folder to work in.
import Foundation
setvbuf(stdout, nil, _IOLBF, 0)

let root = URL(fileURLWithPath: CommandLine.arguments[1])
var failures = 0
func check(_ ok: Bool, _ what: String, line: Int = #line) {
    if (!ok) {
        failures += 1
        print("FAILED (line \(line)): \(what)")
    }
}

// MARK: Helpers

typealias Size = FolderSync.Media.FloppySize
let dsdd = FolderSync.Media.floppy(sizes: [Size(tracks: 40, sectorsPerTrack: 18), Size(tracks: 80, sectorsPerTrack: 36)], hasDirectories: true)
let dssd = FolderSync.Media.floppy(sizes: [Size(tracks: 40, sectorsPerTrack: 9)], hasDirectories: false)

/// A folder, its disk, and the TI's side of it
final class Rig {
    let folder: URL
    let sync: FolderSync
    let disk: FolderDiskImage
    var trashed: [String] = []
    var time = Date()

    init(_ name: String, _ media: FolderSync.Media, _ contents: [String: String]) throws {
        folder = root.appendingPathComponent(name)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        for (path, text) in contents {
            let url = folder.appendingPathComponent(path)
            try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
            try Data(text.utf8).write(to: url)
        }
        sync = FolderSync(folder: folder, media: media)
        disk = try sync.build()
        sync.trash = { [unowned self] in
            trashed.append($0.lastPathComponent)
            try FileManager.default.removeItem(at: $0)
        }
    }

    var catalog: TIDiskCatalog { return TIDiskCatalog.read(disk)! }
    func directory(_ path: String) -> TIDiskDirectory {
        return path.split(separator: ".").reduce(catalog.root) { d, n in d.subdirectories.first { $0.name == n }! }
    }
    func tiFile(_ path: String) -> TIFilesImage? {
        let parts = path.split(separator: ".").map(String.init)
        guard let file = directory(parts.dropLast().joined(separator: ".")).files.first(where: { $0.name == parts.last! }) else { return nil }
        return TIDiskCatalog.tifiles(file, disk).flatMap { TIFilesImage.parse($0).image }
    }
    /// The TI saves, deletes, or renames
    func tiSave(_ image: TIFilesImage, _ name: String, in path: String = "") throws {
        disk.apply(try TIDiskWriter.importFile(image, name: name, disk: disk, catalog: catalog, directory: directory(path), replacing: true))
    }
    func tiDelete(_ name: String, in path: String = "") throws {
        let d = directory(path)
        disk.apply(try TIDiskWriter.deleteFile(d.files.first { $0.name == name }!, in: d, disk: disk, catalog: catalog))
    }
    func tiRename(_ name: String, to new: String) throws {
        disk.apply(try TIDiskWriter.renameFile(catalog.root.files.first { $0.name == name }!, to: new, in: catalog.root, disk: disk, catalog: catalog))
    }
    @discardableResult func fromTI(after seconds: TimeInterval = 0, final: Bool = false, touched: Set<Int>? = nil) -> FolderSync.Result {
        time += seconds
        return sync.copyFromTI(disk, touched: touched, isFinal: final, now: time)
    }
    func fromMac() {
        let (changes, commit) = sync.changesFromMac(disk)
        disk.apply(changes)
        commit()
        check(fromTI() == .done, "disk is consistent after Mac changes")
    }
    func mac(_ path: String) -> String? { return (try? Data(contentsOf: folder.appendingPathComponent(path))).map { String(decoding: $0, as: UTF8.self) } }
    func macWrite(_ path: String, _ text: String) throws { try Data(text.utf8).write(to: folder.appendingPathComponent(path)) }
    var macFiles: [String] { return try! FileManager.default.subpathsOfDirectory(atPath: folder.path).sorted() }
    var tiFiles: [String] { return catalog.root.files.map(\.name) }
    /// Every file and date in the folder, to see that nothing changed
    var snapshot: [String] {
        return macFiles.map { path in
            let a = try! FileManager.default.attributesOfItem(atPath: folder.appendingPathComponent(path).path)
            return "\(path) \((a[.modificationDate] as! Date).timeIntervalSince1970) \(a[.size]!) \(a[.systemFileNumber]!)"
        }
    }
}

func program(_ source: String) -> TIFilesImage {
    return try! BasicTokenizer.file(try! BasicTokenizer.parse(source.split(separator: "\n").map { Array($0.utf8) }))
}
func text(_ s: String) -> TIFilesImage { return FolderDiskFiles.decode(Array(s.utf8), fileName: "x.txt").file }

// MARK: Names, compared with tipi-to-chd.py

let names = ["hello.txt", "HELLO", "a.b.c", "LONGFILENAME", "longfilename.txt", "naïve.txt", "ß", "with space", "TENLETTERS", "ELEVENLETTR", "日本語.txt", "Ünïcödé-name.a99", "x~{}", "a`b"]
let python = Process()
python.executableURL = URL(fileURLWithPath: "/usr/bin/env")
python.arguments = ["python3", "-c", "import runpy,sys\nm=runpy.run_path('tools/tipi-to-chd.py')\nprint('\\n'.join(m['tipi_name'](n) for n in sys.stdin.buffer.read().decode().split('\\n')))"]
let pipe = Pipe()
python.standardOutput = pipe
// Not as arguments, which Foundation decomposes
let input = Pipe()
python.standardInput = input
try python.run()
input.fileHandleForWriting.write(Data(names.joined(separator: "\n").utf8))
try input.fileHandleForWriting.close()
let expected = String(decoding: pipe.fileHandleForReading.readDataToEndOfFile(), as: UTF8.self).split(separator: "\n").map(String.init)
check(expected.count == names.count, "tipi-to-chd.py ran")
for (name, tipi) in zip(names, expected) {
    check(FolderDiskFiles.tiName(name) == tipi, "\(name): \(FolderDiskFiles.tiName(name)), the TIPI says \(tipi)")
}
check(FolderDiskFiles.uniqueTIName("TENLETTERS", taken: ["TENLETTERS", "TENLETTER1"]) == "TENLETTER2", "unique names")
check(FolderDiskFiles.macName("/HIDDEN") == "_.HIDDEN" && FolderDiskFiles.macName("A/B") == "A.B", "Mac names")

// MARK: Formats

func roundTrip(_ bytes: [UInt8], _ name: String, _ format: FolderFileFormat) {
    let decoded = FolderDiskFiles.decode(bytes, fileName: name)
    check(decoded.format == format, "\(name) is \(format), not \(decoded.format)")
    let encoded = FolderDiskFiles.encode(decoded.file, tiName: "X", fileName: name, preferred: format, replacing: bytes)
    check(encoded.format == format && encoded.bytes == bytes, "\(name) as \(format) comes back the same")
}
roundTrip(Array("one\n\nthree\n".utf8), "a.txt", .text)
roundTrip(Array("one\r\ntwo\r\n".utf8), "a.a99", .text)
roundTrip([], "empty.txt", .text)
roundTrip(Array("10 PRINT \"HI\"\n20 GOTO 10\n".utf8), "a.bas", .basic)
roundTrip((0..<1000).map { UInt8($0 & 0xff) }, "a.bin", .raw)
roundTrip([], "empty", .raw)
let v9t9 = Array("HELLO     ".utf8) + [0, 0, 0x80, 3, 0, 1, 4, 80, 1, 0] + [UInt8](repeating: 0, count: 108) + [3, 65, 66, 67, 0xff] + [UInt8](repeating: 0, count: 251)
roundTrip(v9t9.enumerated().map { $0.offset < 10 ? Array("X         ".utf8)[$0.offset] : $0.element }, "v", .v9t9)
let tifiles = FolderDiskFiles.encode(program("10 PRINT 1"), tiName: "X", fileName: "p", preferred: .tifiles, replacing: nil).bytes
roundTrip(tifiles, "p", .tifiles)
let unnumbered = FolderDiskFiles.decode(Array("PRINT 1\n".utf8), fileName: "a.bas")
check(unnumbered.format == .text && unnumbered.note != nil, "unnumbered BASIC is text, with a note")
check(FolderDiskFiles.encode(program("10 PRINT 1"), tiName: "X", fileName: "a.txt", preferred: .text, replacing: nil).format == .tifiles, "a program saved over text is TIFILES")

// MARK: BASIC

for source in ["100 CALL CLEAR :: PRINT \"A\"\"B\"::GOTO 100", "10 IF A=1 THEN 20 ELSE 30", "10 ON X GOSUB 100,200,300", "10 DATA 1,, \"a,b\",HELLO THERE ,3",
               "10 REM anything :: goes", "10 ! tail", "10 A$=SEG$(B$,1,2)&\"X\"", "10 IMAGE ###.##", "10 PRINT : :\"X\"", "10 X=1.5E-3", "10 GO TO 20",
               "10 SUB MYSUB(A,B())", "10 OPEN #1:\"DSK1.X\",INPUT ,VARIABLE 80", "10 IF EOF(1)THEN 20"] {
    let image = program(source)
    let listing = BasicTokenizer.source(image)
    check(listing != nil, "\(source) can be listed and read back")
    check(listing.map { program($0.joined(separator: "\n")).data == image.data } == true, "\(source) comes back the same")
}
check(program((1...1000).map { "\($0) PRINT \"SOME TEXT\"" }.joined(separator: "\n")).flags == 0x82, "a long program is INT/VAR 254")
check(BasicTokenizer.source(program((1...1000).map { "\($0) PRINT \"SOME TEXT\"" }.joined(separator: "\n")))?.count == 1000, "a long program can be listed")
check((try? BasicTokenizer.parse([Array("10 PRINT \"X".utf8)])) == nil, "an open string is refused")

// MARK: Both directions, on a floppy and a hard disk

for (label, media) in [("floppy", dsdd), ("hd", .hardDisk)] {
    let rig = try Rig("both-\(label)", media, ["hello.txt": "hello\n", "PROG.bas": "10 PRINT 1\n", "data": "raw", ".hidden": "x", "SUB/inner.txt": "inner\n"])
    check(rig.tiFiles == ["PROG/bas", "data", "hello/txt"], "\(label): files \(rig.tiFiles)")
    check(rig.directory("SUB").files.map(\.name) == ["inner/txt"], "\(label): directory")
    let before = rig.snapshot
    check(rig.fromTI() == .done && rig.snapshot == before, "\(label): nothing to copy at first")
    rig.fromMac()
    check(rig.snapshot == before, "\(label): nothing to copy back either")

    // The TI's changes
    try rig.tiSave(program("10 PRINT 2"), "PROG/bas")
    try rig.tiSave(program("10 PRINT 3"), "NEW")
    try rig.tiSave(text("changed\n"), "inner/txt", in: "SUB")
    rig.fromTI()
    check(rig.mac("PROG.bas") == "10 PRINT 2\n", "\(label): the TI's program is source again")
    check(rig.mac("NEW")?.contains("TIFILES") == true, "\(label): a new file is TIFILES")
    check(rig.mac("SUB/inner.txt") == "changed\n", "\(label): in a directory")
    try rig.tiRename("hello/txt", to: "BYE/txt")
    rig.fromTI()
    check(rig.mac("BYE.txt") == "hello\n" && rig.mac("hello.txt") == nil && rig.trashed.isEmpty, "\(label): rename")
    try rig.tiRename("BYE/txt", to: "BYE")
    rig.fromTI()
    check(rig.mac("BYE")?.contains("TIFILES") == true, "\(label): text renamed without its extension keeps its type")
    try rig.tiDelete("data")
    rig.fromTI()
    check(rig.trashed.isEmpty && rig.sync.hasPendingDeletions, "\(label): a deletion waits")
    try rig.tiSave(text("back\n"), "data")
    rig.fromTI(after: 10)
    check(rig.trashed.isEmpty && rig.mac("data") != nil, "\(label): deleted and saved again is a save")
    try rig.tiDelete("data")
    rig.fromTI()
    rig.fromTI(after: 6)
    check(rig.trashed == ["data"], "\(label): a deleted file goes to the Trash")
    rig.disk.apply(try TIDiskWriter.createDirectory(named: "MADE", in: rig.catalog.root, disk: rig.disk, catalog: rig.catalog))
    try rig.tiSave(text("x\n"), "FILE", in: "MADE")
    rig.fromTI()
    check(rig.mac("MADE/FILE") != nil, "\(label): a new directory")
    rig.disk.apply(try TIDiskWriter.renameDirectory(rig.directory("MADE"), to: "MOVED", in: rig.catalog.root, disk: rig.disk, catalog: rig.catalog))
    rig.fromTI()
    check(rig.mac("MOVED/FILE") != nil && rig.mac("MADE/FILE") == nil, "\(label): a renamed directory")
    rig.disk.apply(try TIDiskWriter.deleteDirectory(rig.directory("MOVED"), in: rig.catalog.root, disk: rig.disk, catalog: rig.catalog))
    rig.fromTI(final: true)
    check(!rig.macFiles.contains { $0.hasPrefix("MOVED") }, "\(label): a deleted directory \(rig.macFiles)")

    // The Mac's changes
    try rig.macWrite("added.txt", "added\n")
    try rig.macWrite("PROG.bas", "10 PRINT 4\n")
    try FileManager.default.removeItem(at: rig.folder.appendingPathComponent("BYE"))
    try FileManager.default.createDirectory(at: rig.folder.appendingPathComponent("MORE"), withIntermediateDirectories: true)
    try rig.macWrite("MORE/deep.txt", "deep\n")
    rig.fromMac()
    check(rig.tiFile("PROG/bas")?.data == program("10 PRINT 4").data, "\(label): a Mac edit")
    check(rig.tiFiles == ["NEW", "PROG/bas", "added/txt"], "\(label): Mac add and delete \(rig.tiFiles)")
    check(rig.directory("MORE").files.map(\.name) == ["deep/txt"], "\(label): Mac folder")
    try FileManager.default.removeItem(at: rig.folder.appendingPathComponent("MORE"))
    rig.fromMac()
    check(!rig.catalog.root.subdirectories.contains { $0.name == "MORE" }, "\(label): deleted Mac folder")

    // Both at once
    try rig.macWrite("added.txt", "from the Mac\n")
    try rig.tiSave(text("from the TI\n"), "added/txt")
    rig.fromTI()
    rig.fromMac()
    check(rig.mac("added.txt") == "from the TI\n" && rig.mac("added (Mac copy).txt") == "from the Mac\n", "\(label): a conflict keeps both")
    try rig.macWrite("added.txt", "kept, not deleted\n")
    try rig.tiDelete("added/txt")
    rig.fromTI(final: true)
    check(rig.mac("added.txt") == "kept, not deleted\n", "\(label): a file the Mac changed isn't deleted")

    // Protection
    rig.fromMac()
    let file = rig.catalog.root.files.first { $0.name == "NEW" }!
    rig.disk.apply(try TIDiskWriter.setProtected(file, true, in: rig.catalog.root, disk: rig.disk, catalog: rig.catalog))
    rig.fromTI()
    let newURL = rig.folder.appendingPathComponent("NEW")
    check(try FileManager.default.attributesOfItem(atPath: newURL.path)[.immutable] as? Bool == true, "\(label): protected is locked")
    try FileManager.default.setAttributes([.immutable: false], ofItemAtPath: newURL.path)
    rig.fromMac()
    check(rig.catalog.root.files.first { $0.name == "NEW" }?.isProtected == false, "\(label): unlocked is unprotected")

    // Moving a file's sectors, and writes that don't touch any file
    let quiet = rig.snapshot
    let image = rig.tiFile("PROG/bas")!
    try rig.tiDelete("PROG/bas")
    try rig.tiSave(text(String(repeating: "filler\n", count: 60)), "PAD")
    try rig.tiSave(image, "PROG/bas")
    try rig.tiDelete("PAD")
    check(rig.fromTI() == .done && rig.snapshot == quiet, "\(label): moving a file changes nothing")
    // Only touched sectors are read again
    let sector = rig.catalog.root.files.first { $0.name == "PROG/bas" }!.dataSectors[0]
    var data = rig.disk.readSector(sector)!
    data[255] ^= 1
    rig.disk.apply([(sector, data)])
    check(rig.fromTI(touched: []) == .done && rig.snapshot == quiet, "\(label): untouched sectors aren't read")
    rig.fromTI(touched: [sector])
    check(rig.snapshot != quiet, "\(label): a sector written in place is copied")
}

// MARK: The guard

func guarded(_ name: String, _ media: FolderSync.Media = dsdd, _ change: (Rig) throws -> Void) throws -> (Rig, FolderSync.Result, Bool) {
    let rig = try Rig("guard-\(name)", media, ["A.txt": "a\n", "B.txt": "b\n", "C.txt": "c\n"])
    let before = rig.snapshot
    try change(rig)
    let result = rig.fromTI(final: true)
    return (rig, result, rig.snapshot == before && rig.trashed.isEmpty)
}
func isReplaced(_ r: FolderSync.Result) -> Bool { if case .replaced = r { return true } else { return false } }
func isFailed(_ r: FolderSync.Result) -> Bool { if case .failed = r { return true } else { return false } }
func isNotYet(_ r: FolderSync.Result) -> Bool { if case .notYet = r { return true } else { return false } }

for media in [dsdd, .hardDisk] {
    let label = media == .hardDisk ? "hd" : "floppy"
    var (_, result, same) = try guarded("zeros-\(label)", media) { $0.disk.apply([(0, [UInt8](repeating: 0xe5, count: 256))]) }
    check(isReplaced(result) && same, "\(label): formatted, no file system")
    (_, result, same) = try guarded("blank-\(label)", media) { rig in
        let index = media == .hardDisk ? rig.catalog.root.fdirSector : 1
        rig.disk.apply([(index, [UInt8](repeating: 0, count: 256))])
    }
    check(isReplaced(result) && same, "\(label): formatted, every file gone")
    (_, result, same) = try guarded("crossed-\(label)", media) { rig in
        let (a, b) = (rig.catalog.root.files[0], rig.catalog.root.files[1])
        var fdr = a.fdr
        let clusters = media == .hardDisk ? 0x28 : 0x1c
        fdr.replaceSubrange(clusters..<(clusters + 4), with: b.fdr[clusters..<(clusters + 4)])
        rig.disk.apply([(a.fdrSector, fdr)])
    }
    check(isNotYet(result) && same, "\(label): crossed files \(result)")
    (_, result, same) = try guarded("bitmap-\(label)", media) { rig in
        let sector = media == .hardDisk ? 1 : 0
        var map = rig.disk.readSector(sector)!
        for i in (media == .hardDisk ? 0 : 0x38)..<0x80 { map[i] = 0 }
        rig.disk.apply([(sector, map)])
    }
    check(isNotYet(result) && same, "\(label): bitmap doesn't match")
    (_, result, same) = try guarded("volume-\(label)", media) { rig in
        var vib = rig.disk.readSector(0)!
        vib.replaceSubrange(0..<4, with: "NAME".utf8)
        rig.disk.apply([(0, vib)])
    }
    check(result == .done && same, "\(label): a new volume name is allowed")
}
var (_, result, same) = try guarded("copy") { rig in
    let other = try Rig("guard-other", dsdd, ["X.txt": "x\n", "Y.txt": "y\n"])
    rig.disk.apply((0..<other.disk.sectorCount).map { ($0, other.disk.readSector($0)!) })
}
check(isReplaced(result) && same, "another disk copied over it")

// A folder that can't be written: nothing is lost, and it says so
do {
    let rig = try Rig("readonly", dsdd, ["A.txt": "a\n", "B.txt": "b\n"])
    try FileManager.default.setAttributes([.posixPermissions: 0o555], ofItemAtPath: rig.folder.path)
    try rig.tiSave(text("new\n"), "NEW")
    check(isFailed(rig.fromTI()), "a folder that refuses writes")
    // Unreadable isn't empty
    try FileManager.default.setAttributes([.posixPermissions: 0o000], ofItemAtPath: rig.folder.path)
    check(rig.sync.changesFromMac(rig.disk).changes.isEmpty, "an unreadable folder deletes nothing on the TI")
    try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: rig.folder.path)
    check(rig.fromTI() == .done && rig.mac("NEW") != nil, "and tries again")
}

// MARK: Limits

func tooBig(_ name: String, _ media: FolderSync.Media, _ contents: [String: String]) -> String? {
    do {
        _ = try Rig(name, media, contents)
        return nil
    } catch {
        return (error as? FolderSync.TooBig)?.message
    }
}
let many = Dictionary(uniqueKeysWithValues: (0..<128).map { ("F\($0)", "x") })
check(tooBig("many", dsdd, many) != nil, "128 files on a floppy")
check(tooBig("many-hd", .hardDisk, many) == nil, "128 files on a hard disk: the last is left out")
check(tooBig("large", dssd, ["BIG": String(repeating: "x", count: 200_000)]) != nil, "200 KB on 180 KB")
check(tooBig("large2", dsdd, ["BIG": String(repeating: "x", count: 1_000_000)]) == nil, "1 MB on 1.44 MB")
check(tooBig("nested", dsdd, ["A/B/c": "x"]) != nil, "nested folders on a floppy")
check(tooBig("nested-hd", .hardDisk, ["A/B/c": "x"]) == nil, "nested folders on a hard disk")
check(tooBig("four", dsdd, ["A/a": "x", "B/a": "x", "C/a": "x", "D/a": "x"]) != nil, "four folders on a floppy")
do {
    let rig = try Rig("plain", dssd, ["A/a": "x", "b": "x"])
    check(rig.tiFiles == ["b"] && rig.sync.notes["A"] != nil, "folders are left out, with a note, without directories")
    rig.fromTI(final: true)
    check(rig.mac("A/a") == "x", "and stay on the Mac")
}

// MARK: Many files

let count = 3000
try FileManager.default.createDirectory(at: root.appendingPathComponent("big"), withIntermediateDirectories: true)
let big = try Rig("big", .hardDisk, Dictionary(uniqueKeysWithValues: (0..<count).map { ("D\($0 / 100)/F\($0).txt", "file \($0)\n") }))
let start = Date()
_ = try FolderSync(folder: big.folder, media: .hardDisk).build()
let built = Date()
check(big.fromTI(touched: []) == .done, "big: consistent")
let synced = Date()
check(big.sync.changesFromMac(big.disk).changes.isEmpty, "big: no changes")
print(String(format: "%d files: build %.2f s, TI scan %.2f s, Mac scan %.2f s", count, built.timeIntervalSince(start),
             synced.timeIntervalSince(built), Date().timeIntervalSince(synced)))
check(big.catalog.root.subdirectories.reduce(0) { $0 + $1.files.count } == count, "big: every file")

print(failures == 0 ? "All checks passed" : "\(failures) checks failed")
exit(failures == 0 ? 0 : 1)
