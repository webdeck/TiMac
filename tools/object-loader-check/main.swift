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

if CommandLine.arguments.count > 1, !CommandLine.arguments[1].hasPrefix("-") {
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

// Symbols, from xas99 3.6.5's own output for two modules, two of these assembled together, and an -E file
let header = "XAS99 CROSS-ASSEMBLER   VERSION 3.6.5\n"
let callerListing = """
     **** ****     > caller.a99
0001                      DEF  MAIN
0002                      REF  SUB
0003 0000 02E0  10 MAIN   LWPI >8300
     0002 8300     
0004 0004 04C5  10        CLR  R5
0005 0006 06A0  24 M1     BL   @SUB
     0008 0000e    
0006 000A 10FD  10        JMP  M1
0007                      END  MAIN

"""
let subListing = """
     **** ****     > sub.a99
0001                      DEF  SUB
0002 0000 0585  10 SUB    INC  R5
0003 0002 C805  30        MOV  R5,@>A900
     0004 A900     
0004 0006 045B  16        RT
0005                      END

"""
func symbolFile(_ name: String, _ text: String) -> SymbolFile { SymbolFile(name: name, bytes: Array(text.utf8))! }
func symbolFails(_ text: String, _ what: String, _ body: () throws -> Int) {
    do { check(false, what + " (>\(hex(try body())))") }
    catch { check(error.localizedDescription.contains(text), "\(what): \(error.localizedDescription)") }
}
do {
    // MAIN's REF chain ends at once, so its use of SUB holds 0 as the listing says
    let mainObject = object("0000CCALLER  A0000B02E0B8300B04C5B06A0B0000B10FD", "50000MAIN  30008SUB   ")
    let subObject = object("00008SUB     A0000B0585BC805BA900B045B", "50000SUB   ")
    let p = try load([("CALLER", mainObject), ("SUB", subObject)])
    let c = symbolFile("caller", header + callerListing), s = symbolFile("SUB", header + subListing)
    let bases = [try c.base(in: p, fileName: "caller.lst"), try s.base(in: p, fileName: "SUB.lst")]
    check(bases == [0xa000, 0xa00c], "two modules, each at its own address")
    check(try symbolFile("x", header + subListing).base(in: p, fileName: "x.lst") == 0xa00c, "a listing with another name finds its module by its bytes")
    symbolFails("doesn't match", "old listing") { try symbolFile("SUB", header + subListing.replacingOccurrences(of: "0585", with: "0586")).base(in: p, fileName: "SUB.lst") }
    symbolFails("Load its program first", "no program") { try s.base(in: nil, fileName: "SUB.lst") }

    let table = SymbolTable(program: p, files: [(c, bases[0]), (s, bases[1])])
    check(table.label(at: 0xa006) == "M1" && table.label(at: 0xa00c) == "SUB", "relocated labels")
    check(table.location(0xa008) == "M1+2" && table.location(0xa014) == nil && table.location(0x9ffe) == nil, "offsets stay in the program")
    check(table.address(of: "sub+>2") == 0xa00e && table.address(of: "M1+4") == 0xa00a && table.address(of: "NOPE") == nil
          && table.address(of: "M1+X") == nil && table.address(of: "") == nil, "names to addresses")
    let lines = TMS9900Disassembler.disassemble(from: 0xa000, count: 4, f18a: false, symbol: table.operand) { UInt16(word(p, Int($0))) }
    check(lines.map(\.text) == ["LWPI >8300", "CLR  R5", "BL   @SUB", "JMP  M1"], "disassembly: \(lines.map(\.text))")

    // One listing of both, linked by xas99
    let both = symbolFile("BOTH", header + callerListing + subListing + "    sub................. >0000 : rel \n")
    check(both.symbols.first { $0.name == "SUB" }?.value == 0xc && both.symbols.filter { $0.name == "SUB" }.count == 1, "two sources in one listing")

    let e = symbolFile("SUB", "       ref  vmbw\nsub:\n       equ  >0000  ; rel \ncount:\n       equ  >0005  ;     \nfast:\n       equ  >8300  ;     \n")
    check(try e.base(in: p, fileName: "SUB.sym") == 0xa00c, "-E file by name")
    check(try symbolFile("x", "SUB    EQU  >0000    * REL \n").base(in: p, fileName: "x.sym") == 0xa00c, "-E file (strict) by its DEFs")
    symbolFails("could belong", "-E file of either module") { try symbolFile("x", "FOO    EQU  >0002    * REL \n").base(in: p, fileName: "x.sym") }
    let et = SymbolTable(program: p, files: [(e, 0xa00c)])
    check(et.operand(5, .number, at: 0xa000) == nil && et.operand(0x8300, .address, at: 0xa000) == "FAST" && et.label(at: 0x8300) == nil, "-E numbers aren't labels")
} catch { check(false, "symbols: \(error.localizedDescription)") }

let odd = symbolFile("M", header + """
     **** ****     > m.a99
0001               * comment AORG
0008      8C02     VDPWA  EQU >8C02
0009      0005     COUNT  EQU 5
0010               START:
0011 0000 0200  12        LI R0,COUNT
     0002 0005     
0012 0004 0600  10 !      DEC R0
0013 0006 16FE  10        JNE -!
0014 0008 1000  10 !      JMP !
0015 000A 3132     MSG    TEXT '123'
     000C 33       
0016 000D   01     MSG2   BYTE 1
0017      000Ar    ALIAS  EQU MSG
0028                      DORG >2000
0029 2000          D1     BSS 2
0031                      XORG >8300
0032 000E 04C4  10 X1     CLR R4
0033                      AORG >A800
10034 A800 0460  24 ABS1   B @START
     A802 0000r    
0035                      END START
    x1.................. >8300 :     
    msg................. >000a : rel 
    count............... >0005 :     

""")
func symbol(_ name: String) -> SymbolFile.Symbol? { odd.symbols.first { $0.name == name } }
check(symbol("START") == .init(name: "START", value: 0, isRelocatable: true), "a label on its own line")
check(symbol("COUNT")?.isEquate == true && symbol("VDPWA")?.isEquate == true && symbol("ALIAS")?.isRelocatable == true, "EQU numbers and addresses")
check(symbol("MSG2")?.value == 0xd && odd.relocatableBytes[0xc] == 0x33 && odd.relocatableBytes[0xd] == 1, "single bytes")
check(symbol("D1") == .init(name: "D1", value: 0x2000, isRelocatable: false), "DORG")
check(symbol("X1") == .init(name: "X1", value: 0x8300, isRelocatable: false), "XORG label from the symbol table")
check(symbol("ABS1")?.value == 0xa800 && odd.absoluteBytes[0xa800] == 4 && odd.absoluteBytes[0xa802] == nil, "AORG, and a line number over 9999")
let oddTable = SymbolTable(program: nil, files: [(odd, 0xa000)])
check(oddTable.address(of: "!") == nil && oddTable.label(at: 0xa004) == "!", "a local label used twice has no one address")
check(oddTable.operand(5, .number, at: 0xa000) == nil && oddTable.operand(0x8c02, .address, at: 0xa000) == "VDPWA", "an EQU names addresses, not numbers")
check(SymbolFile(name: "x", bytes: Array("hello\nworld\n".utf8)) == nil && SymbolFile(name: "x", bytes: []) == nil
      && SymbolFile(name: "x", bytes: main1) == nil, "other files aren't symbols")

// A console ROM listing as the TI assembler writes it
let console = symbolFile("ROM", """
 99/4 ASSEMBLER\r
                                                             PAGE 0001\r
  0001                   IDT  'ROM'\r
  0002      8374  KEYBRD EQU  >8374\r
  0003      0006  SIX    EQU  6\r
  0004 0000              AORG >0000\r
  0005 0000 83E0         DATA >83E0,>0024\r
       0002 0024  \r
  0006 0004   30  CLOCK  BYTE >30\r
  0007 0005   AA         BYTE >AA\r
\u{c}\r
 99/4 ASSEMBLER\r
FIRST                                                        PAGE 0002\r
  0008            FETCH\r
  0009 0006 04E0         CLR  @KEYBRD\r
       0008 8374  \r
  0010 000A 10FD         JMP  FETCH\r
  0011                   END\r
\r
 99/4 ASSEMBLER\r
                                                             PAGE 0003\r
    CLOCK   0004      FETCH   0006      KEYBRD  8374      SIX     0006    \r
  0000 ERRORS\r

""")
var rom = [UInt8](repeating: 0, count: 0x2000)
rom.replaceSubrange(0..<12, with: [0x83, 0xe0, 0, 0x24, 0x30, 0xaa, 0x04, 0xe0, 0x83, 0x74, 0x10, 0xfd])
check(console.isConsole && !odd.isConsole && console.symbols.count == 4 && console.absoluteBytes.count == 12, "TI listing: \(console.symbols.map(\.name))")
/// Whether a listing matches banks of 8K, each at an address
func matches(_ file: SymbolFile, _ banks: [(address: Int, bytes: [UInt8])]) -> Bool {
    file.matches(banks.map { ($0.address, $0.bytes.count) }) { banks[$0].bytes[$1] }
}
check(matches(console, [(0, rom)]), "console ROM matches")
rom[6] = 5
check(!matches(console, [(0, rom)]), "another console ROM doesn't")
let withConsole = SymbolTable(program: nil, files: [(odd, 0xa000)], firmware: [console])
let readROM: (UInt16) -> UInt8 = { rom.indices.contains(Int($0)) ? rom[Int($0)] : 0 }
rom[6] = 4
let fetch = withConsole.sourceLine(at: 6, read: readROM)
check(fetch?.text == "       CLR  @KEYBRD" && fetch?.above == ["FETCH"] && fetch?.length == 4
      && withConsole.sourceLine(at: 0xa, read: readROM)?.text == "       JMP  FETCH", "TI 9900 source lines: \(String(describing: fetch))")
rom[6] = 5
check(withConsole.sourceLine(at: 6, read: readROM) == nil, "no source line where the ROM differs")
check(withConsole.label(at: 6) == "FETCH" && withConsole.address(of: "keybrd") == 0x8374, "console labels beside a program's")
check(withConsole.operand(0x8374, .address, at: 6) == "KEYBRD" && withConsole.operand(0x8374, .address, at: 0xa000) == nil, "console EQUs only in the console's code")
check(withConsole.operand(6, .address, at: 0xa000) == "FETCH" && withConsole.operand(6, .address, at: 10) == "FETCH" && withConsole.operand(6, .number, at: 6) == nil, "a small number isn't a console label")

// A cartridge's ROM, as the TI assembler lists one with RORG >6000
let cartridge = symbolFile("CART", """
 99/4 ASSEMBLER
  0001                   RORG >6000
  0002      6004  GRMTAB EQU  >6004
  0003      000E  SCAN   EQU  >000E
  0004      8374  KEY    EQU  >8374
  0005 6000 0200  FETCH  LI   R0,GRMTAB
       6002 6004
  0006 6004 0420  LOOP   BLWP @FETCH
       6006 6000'
  0007 6008 D820         MOVB @KEY,@SCAN
       600A 8374
       600C 000E
  0008                   END
    FETCH   6000'     GRMTAB  6004      KEY     8374      LOOP    6004'     SCAN    000E
  0000 ERRORS

""")
var cartridgeROM = [UInt8](repeating: 0, count: 0x2000)
cartridgeROM.replaceSubrange(0..<14, with: [2, 0, 0x60, 4, 4, 0x20, 0x60, 0, 0xd8, 0x20, 0x83, 0x74, 0, 0x0e])
check(cartridge.isCartridge && !cartridge.isConsole && !console.isCartridge && !odd.isCartridge && !cartridge.needsModule, "cartridge listing")
let otherROM = [UInt8](repeating: 1, count: 0x2000)
check(matches(cartridge, [(0x6000, cartridgeROM)]) && matches(cartridge, [(0x6000, cartridgeROM), (0x6000, cartridgeROM)])
      && !matches(cartridge, [(0x6000, cartridgeROM), (0x6000, otherROM)]) && !matches(cartridge, [(0x6000, otherROM)]) && !matches(cartridge, []),
      "a cartridge listing matches every bank")
let withCartridge = SymbolTable(program: nil, files: [(odd, 0xa000)], firmware: [cartridge, console])
check(withCartridge.operand(0x6004, .address, at: 0x6004) == "LOOP" && withCartridge.operand(0x6004, .number, at: 0x6000) == nil
      && withCartridge.operand(0x6000, .number, at: 0x6000) == "FETCH", "a cartridge's GROM address isn't its ROM label")
check(withCartridge.operand(0x8374, .address, at: 0x6008) == "KEY" && withCartridge.operand(0x8374, .address, at: 6) == "KEYBRD"
      && withCartridge.operand(0x8374, .address, at: 0xa000) == nil && withCartridge.operand(0xe, .address, at: 0x6008) == "SCAN", "each ROM's own EQUs")
check(withCartridge.address(of: "fetch") == 0x6000 && withCartridge.address(of: "KEYBRD") == 0x8374
      && withCartridge.location(0x600c) == "LOOP+8", "the cartridge's names come first")

// The console GROMs' GPL listing: two sections, whose names are their own
let gpl = symbolFile("GROM", """
; A heading, then GPL ASSEMBLER 79.150 pages

GPL ASSEMBLER 79.150        MONITOR    08/25/82  13:42:58      PAGE    1

                1         GROM 0
     004A       2  FAC    EQU  >4A
     0005       3  FIVE   EQU  5
     0040       4  EXIT   EQU  >40
                5  START
0020 BE4C05     6         ST   FIVE,@FAC+2       PUT 5 IN FAC
0023 06002B     7         CALL SUB$LONG
0026 D64A05     8         $IF  @FAC .EQ. FIVE GOTO EXIT
0029 6040
002B 00         9  SUB$LO RTN

GPL CROSS REFERENCE         MONITOR    08/25/82

SYMBOL VALUE  DEF     REFERENCE TABLE

FAC    004A     2       6    8

GPL ASSEMBLER 79.150        EXEC       08/25/82  13:32:56      PAGE    1

     004A       1  OTHER  EQU  >4A
002C BE4A05     2  START  ST   5,@OTHER

""")
var groms = [UInt8](repeating: 0, count: 0x6000)
groms.replaceSubrange(0x20..<0x2f, with: [0xbe, 0x4c, 5, 6, 0, 0x2b, 0xd6, 0x4a, 5, 0x60, 0x40, 0, 0xbe, 0x4a, 5])
// Another program's code, in a cartridge
groms.replaceSubrange(0x40..<0x46, with: [0xbe, 0x4a, 5, 6, 0, 0x2b])
check(gpl.isGPL && gpl.isConsole && matches(gpl, [(0, groms)]) && !matches(gpl, [(0, [UInt8](repeating: 1, count: 0x6000))]), "GPL listing")
let gplTable = SymbolTable(gpl: [gpl])
func gplText(_ start: UInt16, _ count: Int) -> [String] {
    let read: (UInt16) -> UInt8 = { groms[Int($0)] }
    return GPLDisassembler.disassemble(from: start, count: count, symbol: { gplTable.gplOperand($0, $1, at: $2, read: read) }, read: read).map(\.text)
}
let gplLines = gplText(0x20, 6)
check(gplLines == ["ST   FIVE,@FAC+2", "CALL SUB$LO", "CEQ  FIVE,@FAC", "BS   EXIT", "RTN", "ST   >05,@OTHER"], "GPL operands: \(gplLines)")
check(gplText(0x40, 2) == ["ST   >05,@>4A", "CALL SUB$LO"], "other code gets only the console's labels")
let readGROM: (UInt16) -> UInt8 = { groms[Int($0)] }
check(gplTable.gplLocation(0x23, read: readGROM) == "START+3" && gplTable.gplAddress(of: "sub$lo", read: readGROM) == 0x2b
      && gplTable.gplAddress(of: "START", read: readGROM) == nil && gplTable.gplAddress(of: "FAC", read: readGROM) == nil, "GPL locations and addresses")
groms[0x2b] = 1
check(gplTable.gplLabel(at: 0x2b, read: readGROM) == nil && gplText(0x43, 1) == ["CALL >002B"], "no label where the GROM differs")

// A cartridge's, by an assembler that doesn't give its version, beside the console's
let gplCartridge = symbolFile("GAME", """
GPL ASSEMBLER        GAME      PAGE    2
     004A       1  SCORE  EQU  >4A
6000 BE4A05     2  START  ST   5,@SCORE
GPL ASSEMBLER        GAME      PAGE    3
6003 056000     3         B    START

""")
var gameGROM = [UInt8](repeating: 0, count: 0x2000)
gameGROM.replaceSubrange(0..<6, with: [0xbe, 0x4a, 5, 5, 0x60, 0])
check(gplCartridge.isCartridge && !gplCartridge.isConsole && !gpl.isCartridge && matches(gplCartridge, [(0x6000, gameGROM), (0x8000, otherROM)])
      && !matches(gplCartridge, [(0x6000, otherROM), (0x8000, gameGROM)]) && !matches(gplCartridge, []), "cartridge GPL listing")
let bothGROMs = SymbolTable(gpl: [gplCartridge, gpl])
let readBoth: (UInt16) -> UInt8 = { $0 < 0x6000 ? groms[Int($0)] : gameGROM[Int($0 - 0x6000)] }
check(bothGROMs.gplOperand(0x4a, .ram, at: 0x6000, read: readBoth) == "SCORE" && bothGROMs.gplOperand(0x6000, .grom, at: 0x6003, read: readBoth) == "START"
      && bothGROMs.gplAddress(of: "START", read: readBoth) == 0x6000 && bothGROMs.gplAddress(of: "EXIT", read: readBoth) == nil
      && bothGROMs.gplLocation(0x23, read: readBoth) == "START+3", "cartridge GPL labels beside the console's")

// xas99's BANK (tests/assembly-symbols/banks.a99), found in the cartridge's banks by their code
let bankListing = """
XAS99 CROSS-ASSEMBLER   VERSION 3.6.5
     **** ****     > banks.a99
0001               * Two ROM banks, with shared code, and code that runs from RAM
0002      8300     count  equ  >8300
0003                      bank all, >6000
0004 6000 AA01            data >aa01,0,0,menu,0,0,0,0
     6002 0000     
     6004 0000     
     6006 6010     
     6008 0000     
     600A 0000     
     600C 0000     
     600E 0000     
0005 6010 0000     menu   data 0,start
     6012 601A     
0006 6014 05              byte 5
0007 6015   42            text 'BANKS'
     6016 414E     
     6018 4B53     
0008                      even
0009 601A 0300  22 start  limi 0
     601C 0000     
0010 601E 02E0  18        lwpi >8320
     6020 8320     
0011 6022 04E0  26        clr  @count
     6024 8300     
0012 6026 04E0  34 main   clr  @>6000            ; select bank 0
     6028 6000     
0013 602A 06A0  32        bl   @x#work0
     602C 6038     
0014 602E 04E0  34        clr  @>6002            ; select bank 1
     6030 6002     
0015 6032 06A0  32        bl   @x#work1
     6034 6038     
0016 6036 10F7  14        jmp  main
0017               
0018                      bank 0
0019               * only in bank 0
0020 6038 05A0  26 work0  inc  @count            ; one more
     603A 8300     
0021 603C 0601  14 !      dec  r1
0022 603E 16FE  14        jne  -!
0023 6040 045B  20        rt
0024 6042 0001     only0  data 1,2,3
     6044 0002     
     6046 0003     
0025               
0026                      bank 1
0027               * only in bank 1
0028 6038 0202  20 work1  li   r2,only1          ; in the other bank
     603A 6046     
0029 603C 0620  26        dec  @count
     603E 8300     
0030 6040 0602  14 loop1  dec  r2
0031 6042 16FE  14        jne  loop1
0032 6044 045B  20        rt
0033 6046 4F4E     only1  text 'ONE'
     6048 45       
0034                      end
    count............... >8300 :     
    loop1............... >6040 :     b>01
    main................ >6026 :     
    menu................ >6010 :     
    only0............... >6042 :     b>00
    only1............... >6046 :     b>01
    start............... >601a :     
    work0............... >6038 :     b>00
    work1............... >6038 :     b>01

"""
let banked = symbolFile("BANKS", bankListing)
func bankImage(_ file: SymbolFile, _ bank: Int) -> [UInt8] {
    var bytes = [UInt8](repeating: 0, count: 0x2000)
    file.inBank(bank).absoluteBytes.forEach { bytes[$0.key - 0x6000] = $0.value }
    return bytes
}
func romBanks(_ file: SymbolFile, _ images: [[UInt8]]) -> [Int: Int]? {
    file.romBanks(images.indices.map { ($0, 0x6000, 0x2000) }) { images[$0][$1] }
}
let bank0 = bankImage(banked, 0), bank1 = bankImage(banked, 1)
check(banked.isCartridge && !banked.isConsole && banked.bankBytes.keys.sorted() == [0, 1] && bank0[0x38] == 0x05 && bank1[0x38] == 0x02, "BANK bytes")
check(romBanks(banked, [bank0, bank1]) == [0: 0, 1: 1] && romBanks(banked, [bank1, bank0]) == [0: 1, 1: 0]
      && romBanks(banked, [bank0, bank1, bank0, bank1]) == [0: 0, 1: 1, 2: 0, 3: 1], "banks in order, inverted, and repeated")
check(romBanks(banked, [bank0, rom]) == nil && romBanks(banked, [bank0, bank1, rom]) == [0: 0, 1: 1], "a bank missing, and one the listing doesn't have")
// 4K of ROM that's always there, and 4K banks at >7000
let split = symbolFile("SPLIT", """
XAS99 CROSS-ASSEMBLER   VERSION 3.6.5
     **** ****     > s.a99
0001                      bank all, >6000
0002 6000 04C1  14 s0     clr  r1
0003                      bank 1, >7000
0004 7000 04C2  14 s1     clr  r2
0005                      end
""")
check(split.romBanks([(nil, 0x6000, 0x1000), (1, 0x7000, 0x1000), (2, 0x7000, 0x1000)]) { [[4, 0xc1], [4, 0xc2], [0, 0]][$0][$1] } == [1: 1], "banks at >7000 beside fixed ROM")
let banksTable = SymbolTable(program: nil, files: [], listings: [(banked, [0: 1, 1: 0, 3: 1])])
let first = banksTable.inBank(1), second = banksTable.inBank(0)
check(first.label(at: 0x6038) == "work0" && second.label(at: 0x6038) == "work1" && first.location(0x603a) == "work0+2" && second.location(0x6040) == "loop1"
      && banksTable.inBank(3).label(at: 0x6038) == "work1" && first.label(at: 0x6026) == "main" && second.label(at: 0x6026) == "main", "labels by ROM bank")
check(first.sourceLine(at: 0x6038) { bank0[Int($0 - 0x6000)] }?.text == "work0  inc  @count            ; one more"
      && second.sourceLine(at: 0x6038) { bank1[Int($0 - 0x6000)] }?.above.contains("* only in bank 1") == true
      && second.sourceLine(at: 0x6038) { bank0[Int($0 - 0x6000)] } == nil, "source lines by ROM bank")
check(banksTable.inBank(2).label(at: 0x6026) == nil && banksTable.inBank(2).hasSource && !banksTable.inBank(2).isEmpty, "a ROM bank without a listing")
let found = [banksTable.find("WORK1+4", bank: 1), banksTable.find("work0", bank: 1), banksTable.find("main", bank: 1), banksTable.find("main", bank: 2), banksTable.find("nope", bank: 0)]
check(found.map { $0?.address } == [0x603c, 0x6038, 0x6026, 0x6026, nil] && found.map { $0?.bank } == [0, 1, nil, nil, nil], "a label's bank: \(found)")
check(banksTable.location(0x6038, bank: 1) == "work0" && banksTable.location(0x6038, bank: nil) == nil && banksTable.location(0x6028, bank: nil) == "main+2", "breakpoint labels by bank")

// One bank assembled by itself
let alone = symbolFile("ONE", """
XAS99 CROSS-ASSEMBLER   VERSION 3.6.5
     **** ****     > one-bank.a99
0001               * Bank 1 of one.rpk assembled by itself, without BANK
0002                      aorg >6100
0003 6100 0203  20 second li   r3,>1234          ; only in this bank
     6102 1234     
0004 6104 045B  20        rt
0005                      end

""")
let aloneBank = bankImage(alone, 0)
check(romBanks(alone, [rom, aloneBank]) == [1: 0] && romBanks(alone, [aloneBank, aloneBank]) == [0: 0, 1: 0] && romBanks(alone, [rom, rom]) == nil, "a listing of one bank")
let aloneTable = SymbolTable(program: nil, files: [], listings: [(alone.ofOneBank(), [1: 0])])
check(aloneTable.inBank(1).label(at: 0x6100) == "second" && aloneTable.inBank(0).label(at: 0x6100) == nil && aloneTable.find("second", bank: 0)?.bank == 1
      && aloneTable.location(0x6100, bank: nil) == nil && aloneTable.inBank(1).sourceLine(at: 0x6100) { aloneBank[Int($0 - 0x6000)] } != nil, "labels in one bank only")

// Its -E file, and code that runs from RAM or is in banks elsewhere
let bankSymbols = symbolFile("BANKS", """
count:
       equ  >8300  ;     
loop1:
       equ  >6040  ;     b>01
main:
       equ  >6026  ;     
menu:
       equ  >6010  ;     
only0:
       equ  >6042  ;     b>00
only1:
       equ  >6046  ;     b>01
start:
       equ  >601a  ;     
work0:
       equ  >6038  ;     b>00
work1:
       equ  >6038  ;     b>01

""")
let bankSymbolTable = SymbolTable(program: nil, files: [(bankSymbols, 0)], listings: [])
check(bankSymbolTable.inBank(1).label(at: 0x6038) == "WORK1" && bankSymbolTable.inBank(0).label(at: 0x6038) == "WORK0"
      && bankSymbolTable.find("work1", bank: 0)?.bank == 1 && bankSymbolTable.inBank(0).address(of: "count") == 0x8300, "banks in an -E file")
let moved = symbolFile("MOVED", """
XAS99 CROSS-ASSEMBLER   VERSION 3.6.5
     **** ****     > m.a99
0001                      bank 1, >6000
0002 6000 04C1  14 s1     clr  r1
0003                      xorg >8320
0004 6002 0581  10 fast   inc  r1
0005                      end
    fast................ >8320 :     b>01
    s1.................. >6000 :     b>01
""")
check(moved.isCartridge && moved.bankBytes[1]?.count == 4 && SymbolTable(program: nil, files: [], listings: [(moved, [1: 1])]).inBank(0).label(at: 0x8320) == "fast", "XORG code in a bank")
let paged = symbolFile("PAGED", """
XAS99 CROSS-ASSEMBLER   VERSION 3.6.5
     **** ****     > p.a99
0001                      bank 1, >c000
0002 C000 04C1  14 s1     clr  r1
0003                      end
    s1.................. >C000 :     b>01
""")
check(paged.symbols.isEmpty && paged.bankBytes.isEmpty && paged.source.isEmpty, "banks outside the cartridge")

// xga99's, whose CPU RAM addresses are the CPU's; without -S, and with it
let xgaLines = """
XGA99 CROSS-ASSEMBLER   VERSION 3.6.5
              > game.gpl
0001          count   equ  >8310              ; CPU RAM
0002          corner  equ  33
0003          size_x  equ  corner-27
0004 6030 31  start:  move size_x, g@title, v@corner
     6031 00  
     6032 06
     6033 A0  
     6034 21
     6035 60  
     6036 45
0005          loop
              > BUMP
0001 6037 90          inc  @COUNT
     6038 10  
              < game.gpl
0006 6039 D6          ceq  ';', @count         ; CORNER no label
     603A 10  
     603B 3B  
0007 603C 40          br   !
     603D 3E  
0008 603E BC  !       st   @count, v@corner+1(@count)
     603F E0  
     6040 22
     6041 10
     6042 10  
9999          before
10000 6043405          br   loop
     6044 37  
10001 6045 54  title   text 'T'
0011                  grom >8000
0012 8000 00          data 0
     8001 00
0013                  end

"""
let xgaPlain = symbolFile("GAME", xgaLines)
let xga = symbolFile("GAME", xgaLines + """
    COUNT............... >8310
    CORNER.............. >0021
    SIZE_X.............. >0006
    BEFORE.............. >6043
    LOOP................ >6037
    START............... >6030
    TITLE............... >6045
""")
var xgaGROM = [UInt8](repeating: 0, count: 0x2002)
xga.absoluteBytes.forEach { xgaGROM[$0.key - 0x6000] = $0.value }
let readXGA: (UInt16) -> UInt8 = { $0 >= 0x6000 && $0 < 0x8002 ? xgaGROM[Int($0 - 0x6000)] : 0 }
check(xga.absoluteBytes.count == 24 && xga.absoluteBytes[0x6043] == 0x40 && xga.isCartridge && !xga.isConsole, "xga99 listing: \(xga.absoluteBytes.count) bytes")
let xgaTable = SymbolTable(gpl: [xga])
let xgaText = GPLDisassembler.disassemble(from: 0x6030, count: 6, symbol: { xgaTable.gplOperand($0, $1, at: $2, read: readXGA) }, read: readXGA).map(\.text)
check(xgaText == ["MOVE SIZE_X FROM ROM(TITLE) TO RAM(CORNER)", "INC  @COUNT", "CEQ  >3B,@COUNT", "BR   !", "ST   @COUNT,RAM(CORNER+1(COUNT))", "BR   LOOP"],
      "xga99 operands: \(xgaText)")
check(xgaTable.gplAddress(of: "loop", read: readXGA) == 0x6037 && xgaTable.gplAddress(of: "count", read: readXGA) == nil
      && xgaTable.gplLabel(at: 0x603e, read: readXGA) == "!", "xga99 addresses")
check(!xgaPlain.symbols.contains { $0.name == "SIZE_X" } && Set(xgaPlain.symbols.map(\.name)).union(["SIZE_X"]) == Set(xga.symbols.map(\.name)), "xga99 listing without -S")
check(SymbolFile(name: "GAME", bytes: Array("COUNT:\n       EQU  >8310\nLOOP:\n       EQU  >6037".utf8)) == nil
      && SymbolFile(name: "GAME", bytes: Array("COUNT  EQU >8310\n".utf8)) != nil, "an xga99 symbol file is refused")

// Source lines, with the comments above them
let xgaSource = xgaTable.sourceLine(at: 0x6037, read: readXGA)
check(xgaSource?.text == "        inc  @COUNT" && xgaSource?.above == ["loop"] && xgaSource?.length == 2, "xga99 source line: \(String(describing: xgaSource))")
check(xgaTable.sourceLine(at: 0x6030, read: readXGA)?.above.first == "count   equ  >8310              ; CPU RAM"
      && xgaTable.sourceLine(at: 0x6030, read: readXGA)?.length == 7 && xgaTable.sourceLine(at: 0x6031, read: readXGA) == nil
      && xgaTable.sourceLine(at: 0x6037, read: { _ in 0 }) == nil, "source lines only where the code matches")
check(gplTable.sourceLine(at: 0x20, read: readGROM)?.text.contains("FIVE,@FAC+2") == true, "TI GPL source line")
let sourceFile = symbolFile("PROG", """
XAS99 CROSS-ASSEMBLER   VERSION 3.6.5
     **** ****     > prog.a99
0001               * Start here
0002 0000 02E0  10 START  LWPI WS      ; workspace
     0002 0010r    
0003 0004 10FF  10        JMP  $
0004 0006 41       MSG    BYTE 'A'     one byte
0005                      EVEN
0006 0008 4142     TWO    TEXT 'ABC'
     000A 43       
0007 000C          BUF    BSS  4
0008 0010          WS     BSS  32

""")
let sourceTable = SymbolTable(program: nil, files: [(sourceFile, 0xa000)])
let sourceMemory: [UInt8] = [2, 0xe0, 0xa0, 0x10, 0x10, 0xff, 9, 0, 0x41, 0x42, 0x43]
let readSource: (UInt16) -> UInt8 = { let i = Int($0) - 0xa000; return sourceMemory.indices.contains(i) ? sourceMemory[i] : 0 }
let sourceLines = [0, 4, 6, 8, 0xc, 0x10].map { sourceTable.sourceLine(at: 0xa000 + $0, read: readSource) }
check(sourceLines.map { $0?.length } == [4, 2, 1, 3, 4, 32] && sourceLines[0]?.text == "START  LWPI WS      ; workspace"
      && sourceLines[0]?.above == ["* Start here"] && sourceLines[3]?.above == ["       EVEN"], "xas99 source lines, relocated: \(sourceLines.map { $0?.length })")

// With `-gpl listing`, a real one: every label against its cross-reference, if it has one
if let index = CommandLine.arguments.firstIndex(of: "-gpl"), let data = FileManager.default.contents(atPath: CommandLine.arguments[index + 1]) {
    let started = Date()
    guard let listing = SymbolFile(name: "GROM", bytes: Array(data)) else { fatalError("not a GPL listing") }
    let time = Date().timeIntervalSince(started)
    var expected: [String] = [], inTable = false
    for line in String(decoding: data, as: UTF8.self).split(separator: "\n") {
        if (line.hasPrefix("GPL ")) {
            inTable = line.hasPrefix("GPL CROSS")
        } else if inTable, !line.hasPrefix(" "), !line.hasPrefix("SYMBOL VALUE") {
            let fields = line.split(separator: " ")
            // Line 1: the assembler's own names, such as TABLE
            if (fields.count > 2 && fields[2] != "1") {
                expected.append(fields.prefix(2).joined(separator: " "))
            }
        }
    }
    let found = listing.symbols.map { "\($0.name.prefix(6)) \(String(format: "%04X", $0.value))" }
    check(expected.isEmpty || found.sorted() == expected.sorted(), "\(found.count) symbols, \(expected.count) in the cross-reference: \(Set(found).symmetricDifference(expected).sorted().prefix(20))")
    let table = SymbolTable(gpl: [listing]), read: (UInt16) -> UInt8 = { listing.absoluteBytes[Int($0)] ?? 0 }
    var named = 0, lines = 0
    for statement in listing.gplLines where !statement.names.isEmpty {
        let text = GPLDisassembler.disassemble(from: statement.address, count: 1, symbol: { table.gplOperand($0, $1, at: $2, read: read) }, read: read)[0].text
        lines += 1
        named += statement.names.contains { text.contains($0.text) } ? 1 : 0
        if CommandLine.arguments.contains("-v") { print(String(format: "%04X", statement.address), text, "|", statement.names.map(\.text)) }
    }
    print(String(format: "%.0f ms, %d symbols, %d of %d lines with names show one", time * 1000, found.count, named, lines))
}

// Asm994a's and A99's listings, in the columns of real ones
let asm994a = symbolFile("GAME", """
Asm994a TMS99000 Assembler - v3.010

                * Asm994a Generated Register Equates
      0000 0001 R1      EQU     1
   1            * A comment
   2  0000 8310 COUNT   EQU   >8310
   3                    AORG  >A000
   4  A000 0201 START   LI    R1,>1234        ; Load
   4  A002 1234
  68b A004 C0   MASK    BYTE  >C0
  69b A005 0000         EVEN     *>>> Assembler Auto-Generated <<<
  70b A006 0000 A_LONG_NAME BSS 32
  71b A026 10FF LOOP    JMP   LOOP
  72                    END

 Assembly Complete - Errors: 0,  Warnings: 0

 ------ Symbol Listing ------

 A_LONG ABS:A006 A_LONG_NAME
 COUNT  ABS:8310 COUNT
 LOOP   ABS:A026 LOOP
 MASK   ABS:A004 MASK
 R1     ABS:0001 R1
 START  ABS:A000 START
""".replacingOccurrences(of: "\n", with: "\r\n"))
func values(_ file: SymbolFile) -> [String] { file.symbols.map { "\($0.name)=\(String($0.value, radix: 16))\($0.isEquate ? "e" : "")\($0.isRelocatable ? "r" : "")\($0.bank.map { "b\($0)" } ?? "")" }.sorted() }
check(values(asm994a) == ["A_LONG_NAME=a006", "COUNT=8310e", "LOOP=a026", "MASK=a004", "START=a000"], "Asm994a symbols \(values(asm994a))")
check(asm994a.absoluteBytes == [0xa000: 2, 0xa001: 1, 0xa002: 0x12, 0xa003: 0x34, 0xa004: 0xc0, 0xa026: 0x10, 0xa027: 0xff], "Asm994a bytes \(asm994a.absoluteBytes)")
check(asm994a.source.map { [$0.address, $0.length] } == [[0xa000, 4], [0xa004, 1], [0xa005, 1], [0xa006, 32], [0xa026, 2]], "Asm994a source \(asm994a.source)")
check(asm994a.source.first?.above == ["* A comment", "COUNT   EQU   >8310", "        AORG  >A000"], "Asm994a comments")
let oddWords = symbolFile("GAME", """
Asm994a TMS99000 Assembler - v3.010
   1                    AORG  >A000
   2  A000 01   ONE     BYTE  1
   3  A001 0203 TWO     BYTE  2,3,4
   3  A003 04
   4  A004 10FF         JMP   $
""")
check(oddWords.absoluteBytes == [0xa000: 1, 0xa001: 2, 0xa002: 3, 0xa003: 4, 0xa004: 0x10, 0xa005: 0xff], "Asm994a words at odd addresses \(oddWords.absoluteBytes)")
let movable = symbolFile("GAME", """
Asm994a TMS99000 Assembler - v3.010
   1  0000 0420 START   BLWP  @LOOP
   1  0002 0006'
   2  0004 0006'HERE    EQU   $
   3  0006 10FF LOOP    JMP   LOOP
 ------ Symbol Listing ------

 START  REL:0000 START
 LOOP   REL:0006 LOOP
""")
check(values(movable) == ["HERE=6r", "LOOP=6r", "START=0r"], "Asm994a relocatable symbols \(values(movable))")
check(movable.relocatableBytes == [0: 4, 1: 0x20, 6: 0x10, 7: 0xff], "Asm994a words the linker changes \(movable.relocatableBytes)")
let a99 = symbolFile("GAME", """
\u{0c}9640 and 99/4A Assembler
                                                    Page    1
   1                         TITL    'Example'
   4 0000   A000         DEF START,CEND
   4 0000   A0AC
   7 0000   2110     VMBW    EQU >2110
  12                     AORG >A000
  14                 START
  15 A000   C80B         MOV  R11,@SAVRTN
  15 A002   A004
  62 A004   0000     SAVRTN  DATA >0000
  67 A006   0000     PNTANS  BSS  2
  72                     END
""")
check(values(a99) == ["PNTANS=a006", "SAVRTN=a004", "START=a000", "VMBW=2110e"], "A99 symbols \(values(a99))")
check(a99.absoluteBytes == [0xa000: 0xc8, 0xa001: 0x0b, 0xa002: 0xa0, 0xa003: 4, 0xa004: 0, 0xa005: 0] && a99.relocatableBytes.isEmpty, "A99 bytes \(a99.absoluteBytes)")

// GenASM 1.03 and GenLINK, as they write them (run on the Geneve, MDOS 7.46)
let genasm = symbolFile("TEST", """

0 undefined symbol(s),
4 global symbol(s) used.
Symbol listing:
0032  D COUNT
DSK2.TEST, Line #19
__DSK2.TEST, Line #12
0019 A  MAX
DSK2.TEST, Line #20
0018  R OTHER
DSK2.TEST, Line #3
000A A  R10
DSK2.TEST, Line #0
0022    SUBR
DSK2.TEST, Line #14

End of assembly
Statement #22, Line #22, File:DSK2.TEST
""")
check(genasm.symbols.map { "\($0.name)=\($0.value) \($0.isRelocatable) \($0.isEquate)" }
      == ["COUNT=50 true false", "MAX=25 false true", "SUBR=34 true false"], "GenASM symbols \(genasm.symbols)")
let genlink = symbolFile("LINKLST", "SYMTAB\r\nDEF table listing:\r\n0400 OTHER\r\n0432 COUNT\r\nUNDEF\r\nUndefined REF listing:\r\nSTATUS\r\n"
    + "Start Current End\r\n0400  040A    FF80\r\n")
check(values(genlink) == ["COUNT=432", "OTHER=400"], "GenLINK symbols \(values(genlink))")
var genlinkDebug: [UInt8] = []
for (numbers, text) in [([4, 4, 0, 3, 0, 1, 0, 0, 4], "HERE"), ([0, 25, 0, 20, 0, 0, 0, 0, 3], "MAX"), ([10, 0, 1, 10], "DSK2.TEST2"), ([0, 0, 9], "DSK2.TEST")] as [([UInt8], String)] {
    genlinkDebug += numbers + Array(text.utf8) + [10]
}
let genlinkFile = SymbolFile(name: "TESTS", bytes: genlinkDebug)!
check(genlinkFile.symbols.map(\.name) == ["HERE", "MAX"] && genlinkFile.symbols[0].value == 0x404 && genlinkFile.symbols[1].isEquate, "GenLINK debug file")
for length in 0..<genlinkDebug.count { _ = SymbolFile(name: "TESTS", bytes: Array(genlinkDebug.prefix(length))) }

// GCC: a map in an older linker's columns, one from tests/assembly-symbols/gcc with C++ lines added, and an ELF of two banks at >6000 with data in RAM
let gccMap = symbolFile("GAME", """
Memory Configuration
Linker script and memory map
                0x0000000000006000                . = 0x6000
 .text          0x0000000000006000     0x1a12
                0x0000000000006040                _start
                0x0000000000006050                L4
                0x000000000000a000                PROVIDE (__x, .)
                0x000000000000a192                _end = .
""")
check(values(gccMap) == ["_end=a192", "_start=6040"], "GCC map \(values(gccMap))")
let gcc14Map = symbolFile("GAME", """
rom              0x00006000         0x00002000         xr
Linker script and memory map
.text           0x00006000      0x1c8
 .text          0x00006000       0x4c start.o
                0x0000601a                _start
 .text.show_number
                0x0000606e       0x9e main.o
                0x0000606e                show_number
                0x0000634a                add_up(unsigned int)
                0x00006360                game::draw(char const*, int)
                0x000061c8                        . = ALIGN (0x2)
.data           0x0000a000        0xa load address 0x000061c8
                0x0000a00a                        __data_end = .
                0x000061c8                        __data_load = LOADADDR (.data)
 *fill*         0x0000a009        0x1 
                [!provide]                        PROVIDE (unused_name = .)
""")
check(values(gcc14Map) == ["__data_end=a00a", "__data_load=61c8", "_start=601a", "add_up=634a", "game::draw=6360", "show_number=606e"],
      "GCC 14 map \(values(gcc14Map))")
func elf(_ type: Int = 2) -> [UInt8] {
    func be(_ value: Int, _ size: Int) -> [UInt8] { (0..<size).reversed().map { UInt8(value >> ($0 * 8) & 255) } }
    let strings = Array("\0start\0two\0data\0L4\0NUM\0".utf8)
    var body: [UInt8] = [0xaa, 1, 2, 3] + [0xaa, 9, 8, 7] + [5, 5]
    let symbols: [(Int, Int, Int, Int)] = [(0, 0, 0, 0), (1, 0x6000, 0x12, 1), (7, 0x6002, 0x12, 2), (11, 0xa000, 0x11, 3), (16, 0x6001, 0, 1), (19, 0x20, 0, 0xfff1)]
    let symbolsAt = 52 + body.count
    symbols.forEach { body += be($0.0, 4) + be($0.1, 4) + be(0, 4) + be($0.2, 1) + [0] + be($0.3, 2) }
    let stringsAt = 52 + body.count
    body += strings
    let table = 52 + body.count
    for s in [[0, 0, 0, 0, 0, 0], [1, 6, 0x6000, 52, 4, 0], [1, 6, 0x6000, 56, 4, 0], [1, 3, 0xa000, 60, 2, 0], [2, 0, 0, symbolsAt, symbols.count * 16, 5], [3, 0, 0, stringsAt, strings.count, 0]] {
        body += be(0, 4) + s.flatMap { be($0, 4) } + be(0, 12)
    }
    return [0x7f, 0x45, 0x4c, 0x46, 1, 2, 1] + be(0, 9) + be(type, 2) + be(0xabba, 2) + be(1, 4) + be(0x6000, 4) + be(0, 4) + be(table, 4) + be(0, 4) + be(52, 2) + be(0, 4) + be(40, 2) + be(6, 2) + be(5, 2) + body
}
let gcc = SymbolFile(name: "GAME", bytes: elf())!
check(values(gcc) == ["NUM=20e", "data=a000", "start=6000b0", "two=6002b1"], "GCC ELF symbols \(values(gcc))")
check(gcc.isCartridge && gcc.bankBytes[1]?[0x6001] == 9 && gcc.absoluteBytes.isEmpty, "GCC ELF banks")
check(SymbolFile(name: "GAME", bytes: elf(1)) == nil, "an object file of GCC's isn't linked")
for length in stride(from: 4, to: elf().count, by: 7) { _ = SymbolFile(name: "GAME", bytes: Array(elf().prefix(length))) }

// `-real <listing or ELF> <image> <address>`: how much of the image it describes
if let index = CommandLine.arguments.firstIndex(of: "-real") {
    let a = Array(CommandLine.arguments[(index + 1)...])
    let file = SymbolFile(name: "X", bytes: Array(try! Data(contentsOf: URL(fileURLWithPath: a[0]))))!
    let image = Array(try! Data(contentsOf: URL(fileURLWithPath: a[1]))), base = Int(a[2], radix: 16)!
    let bytes = file.absoluteBytes.merging(file.relocatableBytes) { $1 }
    let same = bytes.filter { image.indices.contains($0.key - base) && image[$0.key - base] == $0.value }.count
    let wrong = bytes.keys.filter { !(image.indices.contains($0 - base) && image[$0 - base] == bytes[$0]) }.sorted().prefix(8)
    print("differing:", wrong.map { String($0, radix: 16) }.joined(separator: " "))
    print("\(file.symbols.count) symbols, \(file.source.count) statements, \(same) of \(bytes.count) bytes match; cartridge \(file.isCartridge), console \(file.isConsole)")
}

// `-map <linker map> <ELF>`: a real map's symbols against those of the program it was written with. C++ names differ, since
// the ELF has them mangled.
if let index = CommandLine.arguments.firstIndex(of: "-map") {
    let files = CommandLine.arguments[(index + 1)...].prefix(2).map { path in
        // A map doesn't tell a constant from an address
        Set(SymbolFile(name: "X", bytes: Array(try! Data(contentsOf: URL(fileURLWithPath: path))))!.symbols.map { "\($0.name)=\(String($0.value, radix: 16))" })
    }
    print("map: \(files[0].sorted().joined(separator: " "))")
    print("only in the ELF: \(files[1].subtracting(files[0]).sorted().joined(separator: " "))")
    check(!files[0].isEmpty && files[0].isSubset(of: files[1]), "map symbols the ELF doesn't have: \(files[0].subtracting(files[1]).sorted())")
}

print(failures == 0 ? "All passed" : "\(failures) failed")
exit(failures == 0 ? 0 : 1)
