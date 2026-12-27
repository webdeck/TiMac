//
//  main.swift
//  A standalone check of ABasicReader (TiMac/Emulator/ABasic.swift) and ABASIC's tokens and saved
//  programs in TIFileDecoder. Run tools/abasic-check/run.sh.
//

import Foundation

// Stubs for what BasicInterpreter.swift references in the app
final class MemoryBus { static let shared = MemoryBus(); var gromCurrentByteAddress: UInt16 = 0; func readByte(_ a: UInt16, ignoreSideEffects: Bool) -> UInt8 { 0 }; var ti998: TI998Board? }
final class TI998Board { func physicalByte(_ offset: Int) -> UInt8 { 0 } }
enum VDP { static let current = Current(); final class Current { func liveVRAM() -> [UInt8] { [] } } }
struct Breakpoint {
    var condition: BasicCondition?, number: Double?, text: String?, low: Double?, high: Double?, lowInclusive: Bool?, highInclusive: Bool?
}

func show(_ reader: ABasicReader) {
    print(String(format: "task >%02X  top >%02X  line start >%04X  statement >%04X  line done >%04X  MEMTBL >%04X", reader.task, reader.top,
                 Int(reader.loop.lineStart), Int(reader.loop.statement), Int(reader.loop.lineDone), Int(reader.loop.pageTable)))
    let s = reader.snapshot(lines: reader.lines())
    for line in s.lines { print("\(line.number == s.currentLine ? ">" : " ") \(line.number) \(line.text)\(line.hasGosub ? "   [calls]" : "")\(line.subprogram.map { "   [SUB \($0)]" } ?? "")") }
    if let r = s.statement, let l = s.lines.first(where: { $0.number == s.currentLine }) { print("statement:", String(Array(l.text)[r])) }
    for scope in s.scopes {
        print("--", scope.name ?? "main")
        for v in scope.variables {
            print("  ", v.name, "=", v.valueText)
            for e in (v.elements ?? []).prefix(12) { print("      ", e.name, "=", e.valueText) }
        }
    }
    print("-- stack"); s.stack.forEach { print("  ", $0.address.hex(), $0.kind, $0.detail) }
    print("-- pointers"); s.pointers.forEach { print("  ", $0.name, $0.address.hex(), $0.valueText ?? $0.value.hex()) }
    print("-- files"); s.pabs.forEach { print("  ", $0) }
    print("-- links"); s.links.forEach { print("  ", $0.name, $0.address.hex()) }
    for group in s.status { print("--", group.name); group.rows.forEach { print("  ", $0.name, ":", $0.value) } }
}

// A dump: its path, then (hex) R9 and R12
if (CommandLine.arguments.count > 1) {
    let dump = [UInt8](try! Data(contentsOf: URL(fileURLWithPath: CommandLine.arguments[1])))
    let r9 = CommandLine.arguments.count > 2 ? UInt16(CommandLine.arguments[2], radix: 16)! : 0xe000
    let r12 = CommandLine.arguments.count > 3 ? UInt16(CommandLine.arguments[3], radix: 16)! : 0
    for page in 1..<256 {
        guard let loop = ABasicLoop(headerPage: page, { dump[$0] }) else { continue }
        let top = Int(dump[page * 0x2000 + 0x11b])
        if let reader = ABasicReader(task: page, top: top, loop: loop, stackTop: r9, programPointer: r12, pc: nil, byte: { dump[$0] }) { show(reader) }
    }
    exit(0)
}

var failures = 0
func check<T: Equatable>(_ what: String, _ found: T, _ wanted: T) {
    if (found != wanted) { failures += 1; print("FAILED \(what): \(found), not \(wanted)") }
}

// MARK: A made-up machine

/// Task page >40, top page >41, program pages >50->57, data pages >60->6B
struct Machine {
    var m = [UInt8](repeating: 0, count: 0x200000)
    var symbolEnd = 0, last: Int?, count = 0
    var pc: UInt16? = 0x0dda, r9: UInt16 = 0xe000, r12: UInt16 = 0xf604

    mutating func put(_ a: Int, _ words: UInt16...) { for (i, w) in words.enumerated() { m[a + i * 2] = UInt8(w >> 8); m[a + i * 2 + 1] = UInt8(w & 0xff) } }
    func top(_ a: UInt16) -> Int { 0x41 * 0x2000 + Int(a & 0x1fff) }
    mutating func own(_ a: UInt16, _ words: UInt16...) { for (i, w) in words.enumerated() { put(top(a) + i * 2, w) } }
    func program(_ a: Int) -> Int { (0x50 + a >> 13) * 0x2000 + a & 0x1fff }
    /// Data pages go down in memory, so a value over a page's end is in two places
    func data(_ a: Int) -> Int { (0x6b - a >> 13) * 0x2000 + a & 0x1fff }
    mutating func bytes(_ a: Int, _ b: [UInt8]) { for (i, x) in b.enumerated() { m[data(a + i)] = x } }
    mutating func word(_ a: Int, _ w: Int) { bytes(a, [UInt8(w >> 8 & 0xff), UInt8(w & 0xff)]) }
    mutating func address(_ a: Int, _ to: Int) { word(a, to >> 13); word(a + 2, to & 0x1fff) }

    init() {
        let t = 0x40 * 0x2000
        put(t + 0x0dd0, 0x06a0, 0x1ed4, 0xc020, 0xf224, 0x1630, 0xc80c, 0xf212)
        put(t + 0x0e1e, 0x6820, 0x0422, 0xf20a, 0x8820, 0xf20a, 0xf206, 0x14d2)
        put(t + 0x0600, 0x6820, 0x0422, 0xf20a, 0x8820, 0xf20a, 0xf206, 0x1a00)    // one of the three like it
        put(t + 0x1ed4, 0xc060, 0xf20a, 0xc081, 0x09d2, 0xd822, 0xfb08, 0xf113)
        let table = top(0xfb00)
        m[table] = 0x40; m[table + 7] = 0x41
        for i in 0..<8 { m[table + 8 + i] = UInt8(0x50 + i) }
        for i in 0..<12 { m[table + 16 + i] = UInt8(0x6b - i) }
        own(0xf222, 0xc000)
    }

    mutating func lines(_ list: [(Int, [UInt8])], current: Int) {
        var at = 0xffff
        var entries: [(Int, Int)] = []
        for (number, tokens) in list {
            at -= tokens.count + 2
            m[program(at)] = UInt8(tokens.count + 1)
            for (i, b) in tokens.enumerated() { m[program(at + 1 + i)] = b }
            entries.append((number, at + 1))
        }
        at = (at & 0xfffe) - 4 * list.count
        own(0xf206, UInt16(at), UInt16(at + 4 * (list.count - 1)))
        for (i, e) in entries.reversed().enumerated() {
            put(program(at + i * 4), UInt16(e.0), UInt16(e.1))
            if (e.0 == current) { own(0xf20a, UInt16(at + i * 4)) }
        }
    }

    /// Adds a symbol; the value's bytes start at the address returned
    mutating func symbol(_ name: String, _ header: Int, size: Int) -> Int {
        let at = symbolEnd, offset = (6 + name.count + 2) & ~1
        word(at, header | offset / 2); word(at + 2, 0x8000)
        bytes(at + 6, [UInt8(name.count)] + Array(name.utf8))
        if let last = last { address(last + 2, at) }
        last = at; count += 1
        symbolEnd = at + offset + size
        return at + offset
    }
    mutating func string(_ at: Int, _ text: String, slot: Int) {
        address(at, slot); word(at + 4, text.count); bytes(at + 6, Array(text.utf8)); word(at + 6 + (text.count + 1) & ~1, text.count)
        address(slot, at + 6)
    }

    var reader: ABasicReader? {
        guard let loop = ABasicLoop(headerPage: 0x40, { m[$0] }) else { return nil }
        return ABasicReader(task: 0x40, top: 0x41, loop: loop, stackTop: r9, programPointer: r12, pc: pc, byte: { m[$0 & 0x1fffff] })
    }
}

func ascii(_ s: String) -> [UInt8] { Array(s.utf8) }
func number(_ s: String) -> [UInt8] { [0xc8, UInt8(s.count)] + ascii(s) }
func quoted(_ s: String) -> [UInt8] { [0xc7, UInt8(s.count)] + ascii(s) }

var machine = Machine()
let line10: [UInt8] = ascii("X") + [0xbe] + number("1") + [0x82, 0xad, 0x87] + ascii("X") + [0xb3] + ascii("Y") + [0x82] + ascii("T$") + [0xbe, 0xe3, 0x82, 0xb7] + quoted("a::b") + [0xb3] + number("2") + [0xb6]
machine.lines([(10, line10), (20, [0x87, 0xc9, 0, 10]), (30, [0x9d] + number("FOO") + [0xb7] + ascii("X") + [0xb6]), (40, [0xab] + ascii("X") + [0xbf] + number("3") + [0x82, 0xac]),
               (50, [0xa1] + number("FOO") + [0xb7] + ascii("P") + [0xb6, 0x82, 0xa8]), (60, [0x9a] + ascii(" END"))], current: 10)

let real = TISectorDecoder.radix100Bytes("-12.5")!
let x = machine.symbol("X", 0x0400, size: 8); machine.bytes(x, real)
let i = machine.symbol("I%", 0x0100, size: 2); machine.word(i, 0xfffb)
let sText = 0x5f00, s = machine.symbol("S$", 0x0500, size: 4); machine.string(sText, "HELLO", slot: s)
let empty = machine.symbol("E$", 0x0500, size: 4)
_ = machine.symbol("F", 0x8400, size: 8)
let n = machine.symbol("N", 0x0190, size: 16 + 3 * 2); machine.word(n, 3); machine.bytes(n + 16, [0, 1, 0, 2, 0, 3])
let b = machine.symbol("B$", 0x05a0, size: 16 + 6 * 4); machine.word(b, 3); machine.word(b + 2, 2); machine.string(0x5e00, "ARR", slot: b + 16 + 3 * 4)
machine.symbolEnd = 0x1ff4                                    // R's value goes over the first page's end
let r = machine.symbol("R", 0x0400, size: 8); machine.bytes(r, real)
machine.symbolEnd = 0x2010
let mainCount = machine.count

check("tokens", machine.reader?.lines().map(\.text), ["X=1 :: SWAP X,Y :: T$=LEFT$(\"a::b\",2)", "GOSUB 10", "CALL FOO(X)", "WHILE X<3 :: WEND", "SUB FOO(P) :: SUBEND", "REM END"])
check("SUB lines", machine.reader?.lines().map(\.subprogram), [nil, nil, nil, nil, "FOO", nil])
check("Step Over lines", machine.reader?.lines().map(\.hasGosub), [false, true, true, false, false, false])

machine.own(0xf2ba, UInt16(mainCount), 0, 0, 0)
machine.own(0xf2c6, UInt16(machine.symbolEnd >> 13), UInt16(machine.symbolEnd & 0x1fff))
func value(_ name: String) -> String? { machine.reader?.resolve(name)?.valueText }
check("real", value("X"), "-12.5")
check("integer", value("I%"), "-5")
check("string", value("S$"), "\"HELLO\"")
check("empty string", value("E$"), "\"\"")
check("function", value("F"), "DEF function")
check("over a page's end", value("R"), "-12.5")
check("its cells", machine.reader?.resolve("R")?.cells, (0..<8).map { machine.data(r + $0) })
check("two pages", Set(machine.reader!.resolve("R")!.cells.map { $0 >> 13 }).count, 2)
check("array", value("N"), "array (0 TO 2)")
check("element", value("N(2)"), "3")
check("string element", value("B$(1,1)"), "\"ARR\"")
check("string's cells", machine.reader?.resolve("S$")?.stringCells, (0..<5).map { machine.data(sText + 6 + $0) })
machine.own(0xf25a, 1)
check("array, OPTION BASE 1", value("N"), "array (1 TO 2)")
check("element, OPTION BASE 1", value("N(2)"), "2")
check("index 0, OPTION BASE 1", value("N(0)"), nil)
machine.own(0xf25a, 0)

// The statement about to run, from R12 at the hook
func statement() -> String? { machine.reader.flatMap { r in r.lines().first.flatMap { l in r.statementRange(in: l.text).map { String(Array(l.text)[$0]) } } } }
let odd = UInt16(0xffff - line10.count - 2 + 1) & 1
machine.r12 = 0xf604 + odd
check("statement 1", statement(), "X=1")
machine.r12 += 5
check("statement 2", statement(), "SWAP X,Y")
machine.r12 += 6
check("statement 3", statement(), "T$=LEFT$(\"a::b\",2)")
check("current line", machine.reader?.currentLine, 10)
machine.pc = 0x0e1e
check("next line", machine.reader?.nextLine, 20)

// FOO called: its symbols are the current ones, the main program's are in the stack's mark
machine.last = nil; machine.count = 0
let foo = machine.symbol("FOO", 0x4400, size: 32)
let record = foo + 8
machine.word(foo, 0); machine.address(foo + 2, record)
machine.last = nil
let p = machine.symbol("X", 0x0400, size: 8); machine.bytes(p, TISectorDecoder.radix100Bytes("7")!)
let subTable = foo - 10, fooTable = p - 8
machine.address(record + 10, fooTable); machine.word(record + 14, 1); machine.word(record + 16, 1)
machine.own(0xf2bc, 1); machine.own(0xf2c2, UInt16(subTable >> 13), UInt16(subTable & 0x1fff))
machine.own(0xe010, 0x0017, 20, 0, 0, 0, 0, 0, 0)
machine.own(0xe020, 0x001b, 1, 0, 0, UInt16(record >> 13), UInt16(record & 0x1fff), 0, 0)
machine.own(0xe030, 0x2004, 0, UInt16(x >> 13), UInt16(x & 0x1fff), 0, 0, 0, 0)
machine.own(0xe040, 0x001c, 30, 0, 0, UInt16(mainCount), 0, 0, 0)
machine.r9 = 0xe040
machine.own(0xf2b8, 1); machine.own(0xf2ba, 1); machine.own(0xf2be, UInt16(fooTable >> 13), UInt16(fooTable & 0x1fff))
let scopes = machine.reader!.scopes()
check("scopes", scopes.map(\.name), [nil, "FOO"])
check("main's X in a CALL", scopes[0].variables.first?.valueText, "-12.5")
check("FOO's X", scopes[1].variables.map(\.valueText), ["7"])
check("X now", value("X"), "7")
check("S$ not in FOO", value("S$"), nil)
check("stack", machine.reader!.stack(scopes: scopes).map { "\($0.kind) \($0.detail)" }, ["CALL from line 30", "Variable X", "SUB FOO, 1 argument", "GOSUB from line 20"])

// Broken lists end, and another program isn't ABASIC
var broken = machine
broken.address(fooTable + 2, fooTable)
broken.own(0xf2ba, 0xffff)
check("a list that loops", broken.reader?.scopes().count, 2)
broken = machine
for a in 0xf200..<0xf300 { broken.m[broken.top(UInt16(a))] = 0xff }
_ = broken.reader?.snapshot(lines: broken.reader!.lines())
broken.m[broken.top(0xfb00)] = 0x33
check("pages of another program", broken.reader == nil, true)
broken = machine
broken.m[0x40 * 0x2000 + 0x0dd0] = 0
check("no line loop", broken.reader == nil, true)

// MARK: Tokens

check("words after >E3", TIFileDecoder.detokenize([0xa2, 0xe3, 0x94, 0xb7] + number("1") + [0xb6], isABASIC: true).0, "DISPLAY BLINK(1)")
check("MOD", TIFileDecoder.detokenize(ascii("A") + [0xbe] + ascii("B") + [0xe3, 0x86] + ascii("C"), isABASIC: true).0, "A=B MOD C")
check("ABASIC only", TIFileDecoder.detokenize([0x91]).0, "UNTRACE")
check("ABASIC's own", TIFileDecoder.detokenize([0x91], isABASIC: true).0, "LTRACE")

print(failures == 0 ? "All checks passed" : "\(failures) failed")
exit(failures == 0 ? 0 : 1)
