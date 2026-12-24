// See run.sh

import Foundation

func check(_ condition: Bool, _ what: String, line: Int = #line) {
    guard !condition else { return }
    print("FAILED at line \(line): \(what)")
    exit(1)
}

final class Memory {
    var bytes = [UInt8](repeating: 0, count: 0x200000)
    func set(_ offset: Int, _ words: UInt16...) {
        for (i, word) in words.enumerated() {
            bytes[offset + i * 2] = UInt8(word >> 8)
            bytes[offset + i * 2 + 1] = UInt8(word & 0xff)
        }
    }
    func set(_ offset: Int, text: String) { bytes.replaceSubrange(offset..<(offset + text.utf8.count), with: text.utf8) }
    /// Reading outside the memory traps, which is the point
    var reader: MDOSReader { MDOSReader { self.bytes[$0] } }
}

/// MDOS with the CLI in pages 6 and 7, a task EDIT in >21 and >22 (local 1 is a gap, 3 is shared), and free pages
func makeMDOS() -> Memory {
    let m = Memory()
    m.set(0x20, 0x0400)
    m.set(0x28, 0x1d00, 0x1d08, 0x1d04)
    m.set(0x1d00, 0x1d04, 0x0606, 0x1d00, 0x0421)
    m.set(0x428, 0x0008, 0x0409, 0x200a, 0x2002)
    m.set(0x438, 0x0005, 0xffff, 0x2002)
    m.set(0x440, 0x0001, 0x0702, 0x2002)
    m.set(0x450, 0x000a, 0xffff, 0x2002)
    let edit = 0x21 * 0x2000
    m.set(edit + 0x102, 0x0003)
    m.set(edit + 0x104, text: "EDIT    ")
    m.set(edit + 0x10c, 0xf000, 0x0a10, 0x0002, 0x3000)
    m.set(edit + 0x114, 0x21ff, 0x2240, 0xffff, 0xffff)
    m.set(edit + 0x11c, 0x012e)
    m.set(edit + 0x124, 0x0200)
    m.set(edit + 0x12a, 0x0210, 0x0000, 0x0210, 0x0218)
    m.set(edit + 0x182, 0x1234)
    // "$_$d$b$t": 5 characters, then 3
    m.set(edit + 0x200, 0x0208)
    m.bytes[edit + 0x202] = 8
    m.set(edit + 0x203, text: "$_$d$")
    m.set(edit + 0x20a, text: "b$t")
    m.bytes[edit + 0x212] = 4
    m.set(edit + 0x213, text: "DSK1")
    m.bytes[edit + 0x21a] = 2
    m.set(edit + 0x21b, text: "AB")
    m.set(6 * 0x2000 + 0x102, 0xff06)
    m.set(6 * 0x2000 + 0x112, 0x3020)
    m.set(7 * 0x2000 + 0x100, text: "Version 9.x Version 7.46, compiled")
    let mem = 5 * 0x2000 - 0x2000
    m.set(mem + 0x200e, 64, 3, 0x3040, 0x3044, 1, 0x3048, 0x3048, 0, 0, 0x3060)
    m.set(mem + 0x3000, 0x3004, 0x0021, 0x3008, 0xffff, 0x300c, 0x0022, 0x0000, 0x0740)
    m.set(mem + 0x3020, 0x3024, 0x0006, 0x0000, 0x0007)
    m.set(mem + 0x3040, 0x3044, 0x0030, 0x3048, 0x0031, 0x3040, 0x00e9)
    m.set(mem + 0x3060, 0x0000, 0x3064, 0x3068, 0x0002, 0x0000, 0x0740)
    // The I/O library's tables: step rates, drives, verify, RAM disk page, spooler pages, spoolers...
    let io = 1 * 0x2000
    m.set(io + 0x0a, 0x2f00, 0x4b42, 0x2f04, 0x2f06, 0x6894, 0x687e, 0, 0, 0x2f08, 0, 0xa260)
    m.bytes[io + 0xf06] = 0x32
    m.set(io + 0xf08, 0x5028, 0x2828)
    m.set(0x0d * 0x2000 + 0x260, 0x1100)
    m.bytes.replaceSubrange((7 * 0x2000 + 0xb42)..<(7 * 0x2000 + 0xb4c), with: [0, 1, 2, 23, 4, 5, 14, 15, 14, 99])
    m.set(2 * 0x2000 + 0x894, 0x3334)
    m.set(2 * 0x2000 + 0x87e, 0x6100)
    m.set(2 * 0x2000 + 0x100, 0, 0x0100, 0, 0x3fff, 0, 0x3ffe, 0, 0x0102)
    m.set(0x32 * 0x2000, 0xbb99, 0x3235, 0xffff)
    m.set(0x32 * 0x2000 + 0x100, text: "RAMDISK   ")
    m.set(0x32 * 0x2000 + 0x10a, 40)
    return m
}

if CommandLine.arguments.count > 1 {
    let bytes = [UInt8](try! Data(contentsOf: URL(fileURLWithPath: CommandLine.arguments[1])))
    let r = MDOSReader { bytes[$0] }
    print("present \(r.isPresent)  version \(r.version ?? "?")  counts \(r.pageCounts)  RAM disk \(String(describing: r.ramDisk))")
    for task in r.tasks { print(task, r.environment(of: task.page), r.localPages(of: task.page).map { $0.map { "\($0.type):\(String($0.page, radix: 16))" } ?? "-" }) }
    for (page, owner) in r.owners.enumerated() where owner != .reserved { print(String(page, radix: 16), owner) }
    print(r.drives.map { "\($0.name) \($0.mapping) \($0.deviceName)" }, r.floppies, r.spoolers)
    exit(0)
}

let m = makeMDOS()
var r = m.reader
check(r.isPresent, "present")
check(r.version == "7.46", "version")
var v670 = m
v670.set(7 * 0x2000 + 0x100, text: "MDOS v6.70, compiled October 04, 2009")
check(v670.reader.version == "6.70", "6.70's version")
check(r.hardDisks.map(\.deviceName) == Array(repeating: "No HFDC found", count: 3), "no HFDC")
let cards = makeMDOS()
cards.set(0x15 * 0x2000, 0x4844)
cards.set(0x15 * 0x2000 + 0x16, 0x1100, 0)
cards.set(0x12 * 0x2000 + 0x400, text: "SCSI V7.42")
cards.set(0x12 * 0x2000 + 0x40a, 0, 7, 8, 9, 24, 99, 6)
cards.set(0x400 + 12 * 8, 0x0016, 0xffff, 0x2018)
check(cards.reader.hardDisks.map(\.deviceName) == ["HFDC at >1100, drive 1", "HFDC at >1100, drive 2", "HFDC at >1100, drive 3", "SCSI ID 0, no card found",
    "IDE, IDE1", "Horizon at >1400", "Horizon at >1600", "IDE, IDE8", "None", "No TIPI found"], "hard disks")
cards.set(0x15 * 0x2000 + 0x16, 0, 0x1200)
cards.set(0x12 * 0x2000 + 0x400, text: "SCSI V2.00")
cards.set(0x16 * 0x2000, 0x100d, 0, 0x6100, 0x6200, 0x1800)
check(cards.reader.hardDisks.map(\.name) == ["HDS1", "HDS2", "HDS3", "SCS1", "SCS2", "SCS3", "TIP1"], "6.x's SCSI drives")
check(cards.reader.hardDisks[0].deviceName == "No HFDC found" && cards.reader.hardDisks[3].deviceName == "SCSI at >1200, ID 0"
    && cards.reader.hardDisks[6].deviceName == "TIPI at >1800, disabled", "cards found")
check(r.tasks.map(\.page) == [6, 0x21] && r.currentTaskPage == 0x21, "tasks")
let edit = r.tasks[1]
check(edit.displayName == "EDIT" && edit.stateName == "Ready" && edit.slice == 3 && edit.slices == 4 && edit.pc == 0x0a10, "task")
check(r.tasks[0].stateName == "Command line", "CLI")
check(r.registerOffset(edit, 1).map(r.word) == 0x1234, "saved register")
var moved = edit
moved.wp = 0x4100
check(r.registerOffset(moved, 2) == 0x22 * 0x2000 + 0x104, "register in memory")
moved.wp = 0x2100
check(r.registerOffset(moved, 0) == nil, "register in no page")
let environment = r.environment(of: 0x21)
check(environment.prompt?.text == "$_$d$b$t" && environment.currentDrive == "B" && environment.path == nil, "strings")
check(environment.aliases.map(\.device.text) == ["DSK1", "DSK1"] && environment.aliases[1].directory?.text == "AB", "aliases")
check(environment.prompt?.offsets[5] == 0x21 * 0x2000 + 0x20a, "character offsets")
check(r.pageCounts == (64, 3, 1), "counts")
let owners = r.owners
check(owners[0x21] == .task(page: 0x21, local: 0) && owners[0x22] == .task(page: 0x21, local: 2), "task pages")
check(owners[0x40] == .shared(type: 7, users: 2), "shared page")
check(owners[0x30] == .freeSlow && owners[0x31] == .freeSlow && owners[0xe9] == .freeFast, "free pages")
check(owners[0x32] == .ramDisk && owners[0x35] == .ramDisk && owners[0x33] == .spooler && owners[0x34] == .spooler, "RAM disk and spooler")
check(owners[0] == .system("Kernel") && owners[5] == .system("Memory manager") && owners[0x50] == .reserved, "system pages")
check(r.drives.map(\.mapping) == [1, 2, 23, 4, 5, 14, 15, 14, 99] && r.drives[2].deviceName == "TIPI, DSK1" && r.drives[8].deviceName == "None", "drives")
check(r.floppies[0].track == 0x11 && r.floppies[0].tracks == 80, "floppies")
check(r.spoolers == [MDOSReader.Spooler(name: "RS232/1 out", size: 0x3f00, queued: 4)], "spooler that wraps: \(r.spoolers)")

// Broken lists end
m.set(5 * 0x2000 + 0x1004, 0x3000)
check(m.reader.localPages(of: 0x21).count == 512, "circular page list")
m.set(0x21 * 0x2000 + 0x200, 0x0200)
check(m.reader.string(at: 0x200, in: 0x21)?.offsets.count == 8, "circular string")
m.set(0x21 * 0x2000 + 0x200, 0xfffe)
check(m.reader.string(at: 0x200, in: 0x21) == nil, "string out of the page")
m.set(0x1d04, 0x1d04)
check(m.reader.tasks.isEmpty && !m.reader.isPresent, "circular task list")
check(!Memory().reader.isPresent, "empty memory")
// Garbage in every table, as while MDOS loads
var generator = SystemRandomNumberGenerator()
for _ in 0..<200 {
    let m = makeMDOS()
    for page in [0, 1, 2, 5, 7, 0x21] {
        for _ in 0..<60 { m.bytes[page * 0x2000 + Int.random(in: 0..<0x2000, using: &generator)] = UInt8.random(in: 0...255, using: &generator) }
    }
    for offset in 0x200e..<0x2024 where Bool.random() { m.bytes[5 * 0x2000 - 0x2000 + offset] = UInt8.random(in: 0...255) }
    for offset in 0x0a..<0x24 where Bool.random() { m.bytes[0x2000 + offset] = UInt8.random(in: 0...255) }
    r = m.reader
    _ = (r.isPresent, r.owners, r.drives, r.floppies, r.spoolers, r.version)
    for task in r.tasks { _ = (r.environment(of: task.page), r.registerOffset(task, 15)) }
}

// Calls
var caller = [UInt8](repeating: 0, count: 0x10000)
func set(_ address: Int, _ bytes: [UInt8]) { caller.replaceSubrange(address..<(address + bytes.count), with: bytes) }
let read: (UInt16) -> UInt8 = { caller[Int($0)] }
set(0xa000, [0, 0x14, 0, 0, 0, 0, 0, 0, 0, 80, 0, 0, 0, 0, 0, 9] + Array("DSK1.NOTE".utf8))
let open = MDOSCall(library: 8, registers: [0xa000, 0, 0, 0, 0, 0, 0, 0], read: read)
check(open.name == "I/O: Open" && open.code == 0x0800 && open.arguments == "DSK1.NOTE  input display variable 80", "open: \(open.arguments)")
caller[0xa002] = 0xe0
check(open.result(registers: open.registers, read: read) == ("File error", true), "open's error")
let pages = MDOSCall(library: 7, registers: [1, 2, 3, 0, 0, 0, 0, 0], read: read)
check(pages.name == "Memory: Get pages" && pages.arguments == "R1 >0002  R2 >0003  R3 >0000", "pages: \(pages.arguments)")
check(pages.result(registers: [1, 0, 0, 0, 0, 0, 0, 0], read: read) == ("Not enough free pages", true), "pages' error")
set(0xb000, Array("Hi\r\n".utf8))
check(MDOSCall(library: 6, registers: [0x27, 0xb000, 0, 0, 0, 0, 0, 0], read: read).arguments == "\"Hi..\"", "TTY")
check(MDOSCall.name(code: 0x0630) == "Video: Set mouse" && MDOSCall.name(code: 0x0638) == "Video: Get palette", "video names line up")
check(MDOSCall.name(code: 0x0504) == "Keyboard: Scan, mode 4" && MDOSCall.name(code: 0) == "End task", "names")
print("OK")
