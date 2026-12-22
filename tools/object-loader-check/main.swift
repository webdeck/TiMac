// Checks for ObjectLoader; run with run.sh. An argument is a Mac file to load and describe.
import Foundation

var failures = 0
func check(_ ok: Bool, _ what: String) {
    if (!ok) { failures += 1 }
    print((ok ? "ok    " : "FAIL  ") + what)
}
func hex(_ v: Int) -> String { String(format: "%04X", v) }

/// A record with its checksum: `7` + two's complement of the sum through the 7
func record(_ tags: String) -> String {
    let body = tags + "7"
    let sum = body.utf8.reduce(0) { $0 + Int($1) }
    return (body + hex((0x10000 - sum) & 0xffff) + "F").padding(toLength: 80, withPad: " ", startingAt: 0)
}
let end = ":       99/4 AS".padding(toLength: 80, withPad: " ", startingAt: 0)
func object(_ records: String...) -> [UInt8] { Array((records.map(record) + [end]).joined().utf8) }
func load(_ files: [(String, [UInt8])], _ utilities: ObjectLoader.Utilities? = nil,
          sibling: [String: [UInt8]] = [:]) throws -> ObjectLoader.Program {
    let read = try files.map { name, bytes -> ObjectLoader.File in
        guard let contents = ObjectLoader.read(bytes) else { throw ObjectLoaderError("\(name) unreadable") }
        return .init(name: name, contents: contents)
    }
    return try ObjectLoader.load(read, utilities: utilities, sibling: { sibling[$0] })
}
func word(_ p: ObjectLoader.Program, _ a: Int) -> Int { (Int(p.memory[a] ?? 0xee) << 8) | Int(p.memory[a + 1] ?? 0xee) }
func fails(_ text: String, _ what: String, _ body: () throws -> ObjectLoader.Program) {
    do { _ = try body(); check(false, what + " (loaded)") }
    catch { check(error.localizedDescription.contains(text), "\(what): \(error.localizedDescription)") }
}

if CommandLine.arguments.count > 1 {
    let url = URL(fileURLWithPath: CommandLine.arguments[1])
    do {
        let p = try load([(url.lastPathComponent, Array(try Data(contentsOf: url)))])
        p.modules.forEach { print("\($0.file) \($0.name) >\(hex($0.address)) length >\(hex($0.length))") }
        p.symbols.forEach { print("\($0.name) >\(hex($0.address))") }
        print("entry", p.entry.map(hex) ?? "none", "\(p.memory.count) bytes")
    } catch { print(error.localizedDescription) }
    exit(0)
}

// The utilities, as the cartridge's GROM holds them, with the real table's first and one other entry
var table = [UInt8]("UTLTAB".utf8) + [0x20, 0x22] + [UInt8]("VMBW  ".utf8) + [0x21, 0x10]
table += [UInt8](repeating: 0x20, count: 0xc8 - table.count)
let grom: [UInt8] = [0, 8, 0x20, 0, 0xa5, 0x5a, 0, 0, 0, 0, 0, 0] + [0x06, 0x54, 0x20, 0x22]
    + [UInt8](repeating: 0, count: 0x654) + [0, 0xc8, 0x3f, 0x38] + table
let utilities = ObjectLoader.Utilities(grom: grom)!
check(grom.count == ObjectLoader.Utilities.gromLength, "utilities length")
check(ObjectLoader.Utilities(grom: [UInt8](repeating: 0, count: grom.count)) == nil, "another cartridge has no utilities")

// Relocation, an entry, a DEF, and VMBW used twice: R>0006 holds the address of R>0002, which ends the chain
let main1 = object("00010MAIN    A0000B0420B0000B0420C0002C0000", "50000START 30006VMBW  20000")
do {
    let p = try load([("MAIN", main1)], utilities)
    check(word(p, 0xa000) == 0x0420 && word(p, 0xa008) == 0xa000, "words and relocation")
    check(word(p, 0xa002) == 0x2110 && word(p, 0xa006) == 0x2110, "REF chain")
    check(p.entry == 0xa000 && p.symbols == [.init(name: "START", address: 0xa000)], "entry and DEF")
    check((0..<5).map { word(p, 0x2022 + 2 * $0) } == [0xa000, 0xa010, 0xffd7, 0x2676, 0x3f30], "pointers")
    check((0..<8).map { p.memory[0x3f30 + $0]! } == [UInt8]("START ".utf8) + [0xa0, 0], "table entry")
    var ram = [UInt8](repeating: 0, count: 0x2000)
    for (a, b) in p.memory where a < 0x4000 { ram[a - 0x2000] = b }
    check(ObjectLoader.Utilities(ram: ram)?.symbols["VMBW"] == 0x2110, "utilities from low memory")
} catch { check(false, "main: \(error.localizedDescription)") }
fails("Insert the Editor/Assembler", "utility without E/A") { try load([("MAIN", main1)]) }

// Two files: the second follows the first, and each uses the other's symbol
let sub = object("00006SUB     A0000B0460C0000B0000", "50000SUB   30004START ")
let caller = object("00004CALLER  A0000B0460B0000", "50000START 30002SUB   ")
do {
    let p = try load([("CALLER", caller), ("SUB", sub)])
    check(word(p, 0xa002) == 0xa004 && word(p, 0xa006) == 0xa004 && word(p, 0xa008) == 0xa000, "two files linked")
    check(p.entry == nil && p.memory[0x2022] == nil, "no entry, and no table without the utilities")
} catch { check(false, "two files: \(error.localizedDescription)") }
fails("SUB, which no file", "unresolved REF") { try load([("CALLER", caller)]) }
fails("already defined", "duplicate DEF") { try load([("A", caller), ("B", caller)]) }

// Equates without the utilities, and absolute code
let absolute = object("00000ABS     93000B0201B0000", "43002VDPWA 13000")
do {
    let p = try load([("ABS", absolute)])
    check(word(p, 0x3002) == 0x8c02 && p.entry == 0x3000, "absolute code, equate")
} catch { check(false, "absolute: \(error.localizedDescription)") }
fails("isn't in the memory", "absolute code in ROM") { try load([("ROM", object("00000ROM     90100B0000"))]) }

// Low memory when high memory is full, then neither
do {
    let p = try load([("BIG", object("05F00BIG     A0000B1111")), ("NEXT", object("00200NEXT    A0000B2222"))])
    check(p.modules.map(\.address) == [0xa000, 0x2676], "second module in low memory")
} catch { check(false, "low memory: \(error.localizedDescription)") }
fails("more than is free", "overflow") { try load([("HUGE", object("0F000HUGE    A0000B1111"))]) }

// Damaged files
var bad = main1; bad[20] ^= 1
fails("bad checksum", "bad checksum") { try load([("BAD", bad)], utilities) }
fails("end-of-file", "truncated") { try load([("CUT", Array(main1.prefix(160)))], utilities) }
fails("load bias", "load bias") { try load([("BIAS", object("00002BIAS    D1000"))]) }
fails("unknown tag", "unknown tag") { try load([("TAG", object("00002TAG     Z1000"))]) }
fails("damaged", "REF chain outside the code") { try load([("REF", object("00002REF     A0000B0000", "30100SCAN  "))]) }
check((try? load([("WRAP", object("0FFFEBIG     A0000B0000"))])) == nil, "relocated past >FFFF doesn't trap")
_ = TIObjectDecoder.decode([Array(record("0F000A       ").utf8), Array(record("0F000B       AF000CF000").utf8)])
check(true, "View Contents of a value past >FFFF doesn't trap")

// Lines of text, and compressed records
check((try? load([("TEXT", Array((record("00002TEXT    A0000B1234") + "\r\n" + end + "\n").utf8))])).map { word($0, 0xa000) } == 0x1234, "lines")
func compressed(_ tags: [UInt8]) -> [UInt8] {
    let body = tags + [0x37]
    let sum = (0x10000 - body.reduce(0) { $0 + Int($1) }) & 0xffff
    let bytes = body + [UInt8(sum >> 8), UInt8(sum & 0xff), 0x46]
    return bytes + [UInt8](repeating: 0x20, count: 80 - bytes.count)
}
let packed = compressed([1, 0, 4] + [UInt8]("PACKED  ".utf8) + [0x41, 0, 0, 0x42, 0x12, 0x34, 0x43, 0, 2]) + [UInt8](end.utf8)
check((try? load([("PACKED", packed)])).map { word($0, 0xa000) == 0x1234 && word($0, 0xa002) == 0xa002 } == true, "compressed")
check(ObjectLoader.read([1] + [UInt8](repeating: 7, count: 500)) == nil, "not every file starting with >01 is object code")

// Option 5
func image(_ more: Bool, _ load: Int, _ bytes: [UInt8]) -> [UInt8] {
    let flag: UInt8 = more ? 0xff : 0
    let length = bytes.count + 6
    return [flag, flag, UInt8(length >> 8), UInt8(length & 0xff), UInt8(load >> 8), UInt8(load & 0xff)] + bytes
}
let g1 = image(true, 0xa000, [1, 2, 3, 4]), g2 = image(false, 0x2700, [5, 6])
do {
    let one = try load([("G", image(false, 0xb000, [9, 9]))])
    check(one.entry == 0xb000 && one.memory.count == 2, "one image")
    for (what, files, near) in [("chain beside it", [("GAME", g1)], ["GAMF": g2]), ("chain from its second file", [("GAMF", g2)], ["GAME": g1]),
                                ("chain picked in any order", [("GAMF", g2), ("GAME", g1)], [:])] {
        let p = try load(files, sibling: near)
        check(p.entry == 0xa000 && word(p, 0xa002) == 0x0304 && word(p, 0x2700) == 0x0506, what)
    }
    // A length that doesn't count the header: TI's loader copies that many bytes after it
    let short = try load([("G", [0, 0, 0, 8, 0xb0, 0, 1, 2, 3, 4, 5, 6, 7, 8])])
    check(short.memory.count == 8 && word(short, 0xb006) == 0x0708, "length without the header")
    let padded = try load([("G", image(false, 0x3ffe, [9, 9]) + [0, 0, 0, 0, 0, 0])])
    check(padded.memory.count == 2, "padding past the end of RAM is left out")
} catch { check(false, "option 5: \(error.localizedDescription)") }
fails("GAMF isn't in", "missing file") { try load([("GAME", g1)]) }
fails("isn't part", "two programs") { try load([("GAME", g1), ("GAMF", g2), ("OTHER", image(false, 0xc000, [1, 2]))]) }
fails("can't be loaded together", "mixed kinds") { try load([("GAMF", g2), ("MAIN", main1)]) }
fails("isn't in the memory", "image in cartridge space") { try load([("CART", image(false, 0x6000, [1, 2]))]) }
check(ObjectLoader.read([0x00, 0x10, 0x37, 0xd7, 0x37, 0xc7, 0x37, 0xd7] + [UInt8](repeating: 0, count: 40)) == nil, "BASIC program refused")

print(failures == 0 ? "All passed" : "\(failures) failed")
exit(failures == 0 ? 0 : 1)
