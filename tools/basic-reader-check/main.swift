//
//  main.swift
//  A standalone check of BasicReader (TiMac/Emulator/BasicInterpreter.swift) and the BASIC
//  variable breakpoint conditions. Run tools/basic-reader-check/run.sh.
//
//  The fixture is memory dumped from TiMac running this TI BASIC program, paused in line 100
//  during the GOSUB (I = 3):
//    10 DIM A(5) / 20 A$="HELLO" / 30 X=7 / 40 FOR I=1 TO 3 / 50 GOSUB 100 / 60 NEXT I
//    70 GOTO 40 / 100 A(I)=I*2 / 110 RETURN
//

import Foundation

// Stubs for what BasicInterpreter.swift references in the app
final class MemoryBus { static let shared = MemoryBus(); var gromCurrentByteAddress: UInt16 = 0; func readByte(_ a: UInt16, ignoreSideEffects: Bool) -> UInt8 { 0 } }
enum VDP { static let current = Current(); final class Current { func liveVRAM() -> [UInt8] { [] } } }
struct Breakpoint {
    var condition: BasicCondition? = nil
    var number: Double? = nil
    var text: String? = nil
    var low: Double? = nil
    var high: Double? = nil
    var lowInclusive: Bool? = nil
    var highInclusive: Bool? = nil
}
extension UInt16 { func hex() -> String { String(format: "%04X", self) } }
extension UInt8 { func hex() -> String { String(format: "%02X", self) } }


func load(_ memory: inout [UInt8], _ address: Int, _ hex: String) {
    for (i, byte) in hex.split(separator: " ").enumerated() {
        memory[address + i] = UInt8(byte, radix: 16)!
    }
}

var scratchpad = [UInt8](repeating: 0, count: 0x10000)
load(&scratchpad, 0x8310, "00 00 00 00 00 00 00 00 37 10 37 07 37 0B 00 00")
load(&scratchpad, 0x8320, "02 E6 00 00 06 F8 4D EB 4E 84 02 E5 37 9B 37 73")
load(&scratchpad, 0x8330, "37 6D 37 90 FF 93 37 6D 03 22 00 00 00 00 37 11")
load(&scratchpad, 0x8340, "37 10 00 00 01 00 00 00 00 00 49 35 00 00 37 55")
load(&scratchpad, 0x8360, "00 00 00 00 00 00 37 C9 00 00 00 01 37 9B 07 20")
load(&scratchpad, 0x8370, "37 D7 BA 8A 00 40 00 40 00 7B 00 80 D4 00 00 03")

var vram = [UInt8](repeating: 0, count: 0x4000)
load(&vram, 0x06F0, "00 00 20 54 08 00 00 00 00 00 00 00 00 00 00 00")
load(&vram, 0x0700, "40 03 00 00 00 00 00 00 40 01 00 00 00 00 00 00")
load(&vram, 0x0710, "37 11 67 00 37 17 37 83 37 7F 66 00 00 00 00 00")
load(&vram, 0x0720, "37 35 00 00 37 55 00 00 40 02 00 00 00 00 00 00")
load(&vram, 0x3700, "00 00 00 00 00 00 00 00 37 33 05 48 45 4C 4C 4F")
load(&vram, 0x3710, "05 00 01 37 1F 37 B2 40 03 00 00 00 00 00 00 00")
load(&vram, 0x3720, "01 37 2D 37 BD 40 07 00 00 00 00 00 00 80 02 37")
load(&vram, 0x3730, "35 37 C4 37 0B 01 01 00 00 37 D1 00 05 00 00 00")
load(&vram, 0x3740, "00 00 00 00 00 40 02 00 00 00 00 00 00 40 04 00")
load(&vram, 0x3750, "00 00 00 00 00 40 06 00 00 00 00 00 00 00 00 00")
load(&vram, 0x3760, "00 00 00 00 00 00 00 00 00 00 00 00 00 00 6E 37")
load(&vram, 0x3770, "92 00 64 37 95 00 46 37 A1 00 3C 37 A7 00 32 37")
load(&vram, 0x3780, "AB 00 28 37 B1 00 1E 37 BD 00 14 37 C4 00 0A 37")
load(&vram, 0x3790, "D0 02 88 00 0B 41 B7 49 B6 BE 49 C3 C8 01 32 00")
load(&vram, 0x37A0, "05 86 C9 00 28 00 03 96 49 00 05 87 C9 00 64 00")
load(&vram, 0x37B0, "0B 8C 49 BE C8 01 31 B1 C8 01 33 00 06 58 BE C8")
load(&vram, 0x37C0, "01 37 00 0B 41 24 BE C7 05 48 45 4C 4C 4F 00 08")
load(&vram, 0x37D0, "8A 41 B7 C8 01 35 B6 00 AA 3F FF 11 03 00 00 00")

let memory = BasicMemory(cpuByte: { scratchpad[Int($0)] }, byte: { vram[Int($0 & 0x3fff)] })
let d = BasicDialect.tiBasic
var failures = 0

func expect<T: Equatable>(_ got: T, _ wanted: T, _ what: String) {
    if (got != wanted) {
        failures += 1
        print("FAIL \(what): got \(got), wanted \(wanted)")
    }
}

// Line start search
var rom = [UInt8](repeating: 0, count: 0x2000)
rom.replaceSubrange(0x1990..<0x1996, with: BasicDialect.lineStartInstruction)
rom.withUnsafeMutableBufferPointer { expect(BasicDialect.findLineStart(in: $0, count: 0x2000), 0x1990, "line start") }
// Line done: the 99/4A's MOV @>18C6,*9 at >19A6, >19CA at >18C6, MOV @>8344,R0 at >19CC
expect(rom.withUnsafeMutableBufferPointer { BasicDialect.findLineDone(in: $0, count: 0x2000, lineStart: 0x1990) }, nil, "no line done")
rom.replaceSubrange(0x19a6..<0x19aa, with: [0xc6, 0x60, 0x18, 0xc6])
rom.replaceSubrange(0x18c6..<0x18c8, with: [0x19, 0xca])
expect(rom.withUnsafeMutableBufferPointer { BasicDialect.findLineDone(in: $0, count: 0x2000, lineStart: 0x1990) }, nil, "line done without MOV @>8344")
rom.replaceSubrange(0x19cc..<0x19d0, with: [0xc0, 0x20, 0x83, 0x44])
expect(rom.withUnsafeMutableBufferPointer { BasicDialect.findLineDone(in: $0, count: 0x2000, lineStart: 0x1990) }, 0x19cc, "line done")

// Program
expect(BasicReader.isActive(d, memory), true, "active")
let lines = BasicReader.lines(d, memory)
expect(lines.map(\.number), [10, 20, 30, 40, 50, 60, 70, 100, 110], "line numbers")
expect(lines.first { $0.number == 100 }?.text, "41 B7 49 B6 BE 49 C3 C8 01 32", "line 100 tokens")
expect(BasicReader.currentLineNumber(d, memory), 100, "current line")
expect(BasicReader.nextLineNumber(d, memory), 110, "next line after 100")
// >832E at the first entry (line 110, the highest): the program ends after it
let saved832E = (scratchpad[0x832e], scratchpad[0x832f])
let firstEntry = memory.cpuWord(d.lineTableStart) &+ 2
(scratchpad[0x832e], scratchpad[0x832f]) = (UInt8(firstEntry >> 8), UInt8(firstEntry & 0xff))
expect(BasicReader.currentLineNumber(d, memory), 110, "current line 110")
expect(BasicReader.nextLineNumber(d, memory), nil, "no line after 110")
(scratchpad[0x832e], scratchpad[0x832f]) = saved832E
expect(lines.filter(\.hasGosub).map(\.number), [50], "GOSUB lines")
// GOSUB inside a quoted string and after REM doesn't count; ON X GOSUB does
expect(BasicReader.hasGosub([0x9c, 0xc7, 0x01, 0x87]), false, "GOSUB byte inside a string")
expect(BasicReader.hasGosub([0x9a, 0x87]), false, "GOSUB after REM")
expect(BasicReader.hasGosub([0x9b, 0x58, 0x87, 0xc9, 0x00, 0x64]), true, "ON X GOSUB 100")

// Variables
// Program running: the run flag plus the line loop (substack bytes from a 4A paused mid-statement)
expect(BasicReader.isProgramRunning(d, memory, pc: 0x0f5a), true, "running, no line loop addresses: the run flag")
BasicDialect.lineStartPC = 0x1990
BasicDialect.lineDonePC = 0x19cc
load(&scratchpad, 0x8373, "8C")
load(&scratchpad, 0x8380, "21 6F 00 00 00 00 00 00 00 00 19 CA 1C 00")
expect(BasicReader.isProgramRunning(d, memory, pc: 0x0f5a), true, "running: the marker on the substack")
load(&scratchpad, 0x838a, "21 E0")
expect(BasicReader.isProgramRunning(d, memory, pc: 0x0f5a), false, "a line number in >8344 at the prompt")
expect(BasicReader.isProgramRunning(d, memory, pc: 0x1990), true, "running: at the line start")
expect(BasicReader.isProgramRunning(d, memory, pc: 0x19cc), true, "running: at the line done return")
load(&scratchpad, 0x83dc, "19 7A")
expect(BasicReader.isProgramRunning(d, memory, pc: 0x0900), true, "running: in the ISR, from the line loop")
load(&scratchpad, 0x83dc, "00 00")
load(&scratchpad, 0x8373, "8A")
load(&scratchpad, 0x838a, "19 CA")
expect(BasicReader.isProgramRunning(d, memory, pc: 0x0f5a), true, "running: the marker at the top")
let savedRunFlag = (scratchpad[0x8344], scratchpad[0x8345])
(scratchpad[0x8344], scratchpad[0x8345]) = (0, 0)
expect(BasicReader.isProgramRunning(d, memory, pc: 0x1990), false, "run flag clear")
(scratchpad[0x8344], scratchpad[0x8345]) = savedRunFlag
let snapshot = BasicReader.snapshot(d, memory, lines: lines, pc: 0x1990)
let byName = Dictionary(uniqueKeysWithValues: snapshot.variables.map { ($0.name, $0) })
expect(snapshot.variables.map(\.name), ["I", "X", "A$", "A"], "variable order")
expect(byName["I"]?.value, .number(3), "I")
expect(byName["X"]?.value, .number(7), "X")
expect(byName["A$"]?.value, .string("HELLO"), "A$")
expect(byName["A"]?.elements?.map(\.valueText), ["0", "2", "4", "6", "0", "0"], "A(0..5)")
expect(byName["A"]?.elements?.map(\.name).last, "A(5)", "A's last element")

// Value stack, top first
expect(snapshot.stack.map(\.kind), ["Variable", "GOSUB", "FOR"], "stack kinds")
expect(snapshot.stack.map(\.detail), ["A, value at >3755", "return to line 50", "I TO 3 STEP 1, line 40"], "stack entries")

// Breakpoint targets
expect(BasicReader.resolve("a(3)", d, memory)?.ranges.map { $0.range }, [0x3755...0x375C], "A(3) bytes")
expect(BasicReader.resolve("A$", d, memory)?.ranges.map { $0.range }, [0x3733...0x3734], "A$ pointer slot")
expect(BasicReader.resolve("A", d, memory)?.ranges.count, 6, "whole array")
expect(BasicReader.resolve("Z", d, memory) == nil, true, "unknown variable")

// Conditions
func cond(_ c: BasicCondition, n: Double? = nil, t: String? = nil, low: Double? = nil, high: Double? = nil, li: Bool = false, hi: Bool = false) -> Breakpoint {
    Breakpoint(condition: c, number: n, text: t, low: low, high: high, lowInclusive: li, highInclusive: hi)
}
let cases: [(Breakpoint, BasicValue, Bool)] = [
    (Breakpoint(), .number(1), true),
    (cond(.any), .string("X"), true),
    (cond(.eq, n: 5), .number(5), true), (cond(.eq, n: 5), .number(4), false),
    (cond(.ne, n: 1), .number(1), false), (cond(.ne, n: 1), .number(2), true),
    (cond(.lt, n: 3), .number(2), true), (cond(.lt, n: 3), .number(3), false),
    (cond(.le, n: 3), .number(3), true), (cond(.le, n: 3), .number(4), false),
    (cond(.gt, n: 6), .number(6), false), (cond(.gt, n: 6), .number(8), true),
    (cond(.ge, n: 6), .number(6), true), (cond(.ge, n: 6), .number(5), false),
    (cond(.range, low: 3, high: 6), .number(3), false), (cond(.range, low: 3, high: 6), .number(4), true),
    (cond(.range, low: 3, high: 6), .number(6), false),
    (cond(.range, low: 3, high: 6, li: true, hi: true), .number(3), true),
    (cond(.range, low: 3, high: 6, li: true, hi: true), .number(6), true),
    (cond(.range, low: 3, high: 6, li: true, hi: true), .number(7), false),
    (cond(.range, low: 3), .number(4), false),
    (cond(.eq, t: "AB"), .string("AB"), true), (cond(.eq, t: "AB"), .string("ABC"), false),
    (cond(.ne, t: "AB"), .string("A"), true),
    (cond(.gt, n: 1), .string("Z"), false),
]
for (i, (bp, value, wanted)) in cases.enumerated() {
    expect(bp.basicConditionMatches(value), wanted, "condition case \(i): \(bp.basicConditionText) on \(value)")
}
expect(cond(.range, low: 3, high: 6, li: true).basicConditionText, "3 <= x < 6", "range text")

// Extended BASIC's value stack without 32K, dumped from TiMac in SUB S: 20 FOR I=1 TO 9 STEP 2::FOR J=8 TO -5 STEP -1.5
// 30 A=1::GOSUB 60 / 60 CALL S(A) / 80 SUB S(X)
var pad3 = [UInt8](repeating: 0, count: 0x10000), vram3 = [UInt8](repeating: 0, count: 0x4000)
for (address, word) in [(0x8324, 0x0958), (0x836e, 0x09b0), (0x8330, 0x3740), (0x8332, 0x3767)] {
    pad3[address] = UInt8(word >> 8); pad3[address + 1] = UInt8(word & 0xff)
}
load(&vram3, 0x0960, "40 09 00 00 00 00 00 00 40 02 00 00 00 00 00 00 37 62 37 B7 00 00 00 00 37 2A 67 00 37 30 00 0B")
load(&vram3, 0x0980, "BF FB 00 00 00 00 00 00 BF FF 32 00 00 00 00 00 37 62 37 CA 00 00 00 00 37 1C 67 00 37 22 00 0B")
load(&vram3, 0x09a0, "00 00 66 00 37 A1 37 5E 37 89 37 52 37 0E 37 0E 36 FE 6A 00 37 0E 00 00")
load(&vram3, 0x3740, "00 64 37 69 00 5A 37 6C 00 50 37 75 00 46 37 7E 00 3C 37 81 00 32 37 8A 00 28 37 90 00 1E 37 97")
load(&vram3, 0x3760, "00 14 37 A9 00 0A 37 CC")
let memory3 = BasicMemory(cpuByte: { pad3[Int($0)] }, byte: { vram3[Int($0 & 0x3fff)] })
let xbStart = BasicDialect.lineStartInstruction, xbDone: [UInt8] = [0xd0, 0x20, 0x83, 0x44]
let d3 = BasicDialect.atHook(0x6516) { a in
    a >= 0x65ae && a < 0x65b2 ? xbDone[Int(a - 0x65ae)] : a >= 0x6516 && a < 0x651c ? xbStart[Int(a - 0x6516)] : 0
}!
expect(BasicReader.stack(d3, memory3, variables: []).map { "\($0.kind) \($0.detail)" },
       ["SUB CALL >36FE, returns to line 60", "GOSUB return to line 30", "FOR >371C TO -5 STEP -1.5, line 20",
        "FOR >372A TO 9 STEP 2, line 20"], "XB stack")

print(failures == 0 ? "All checks passed" : "\(failures) failed")
exit(failures == 0 ? 0 : 1)
