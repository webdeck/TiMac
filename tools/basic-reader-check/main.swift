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
final class MemoryBus { static let shared = MemoryBus(); var gromCurrentByteAddress: UInt16 = 0; func readByte(_ a: UInt16, ignoreSideEffects: Bool) -> UInt8 { 0 }; var ti998: TI998Board? }
final class TI998Board { func physicalByte(_ offset: Int) -> UInt8 { 0 } }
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

// Extended BASIC's line loop in the cartridge ROM: 1.1's place and 1.00's
for (start, done) in [(0x6516, 0x65ae), (0x64ee, 0x6586)] as [(UInt16, UInt16)] {
    var cartridge = [UInt16: UInt8]()
    for (i, byte) in BasicDialect.lineStartInstruction.enumerated() { cartridge[start + UInt16(i)] = byte }
    for (i, byte) in ([0xd0, 0x20, 0x83, 0x44] as [UInt8]).enumerated() { cartridge[done + UInt16(i)] = byte }
    let read: (UInt16) -> UInt8 = { cartridge[$0] ?? 0 }
    for pc in [0x6516, 0x65ae, 0x64ee, 0x6586] as [UInt16] {
        let xb = BasicDialect.atHook(pc, read), isHook = pc == start || pc == done
        expect(xb?.isExtended, isHook ? true : nil, "XB hook at \(pc) for the loop at \(start)")
        expect(xb?.lineDone, isHook ? done : nil, "XB line done")
        expect(xb?.returnMarker, isHook ? done - 8 : nil, "XB return marker")
    }
}

// Extended BASIC II's memory dumped from TiMac's TI-99/8, paused at line 70 the first time (I = 1):
//    10 OPTION BASE 1::INTEGER I::DIM A(2),N$(2) / 20 N$(2)="HI"::A(2)=2.5 / 30 FOR I=1 TO 3::GOSUB 40
//    40 CALL S(N$(),I) / 50 NEXT I::END / 55 SUB S(P$(),K) / 60 K=7 / 70 SUBEND
// The file entry and its PAB were added by hand, as an OPEN #3:"DSK1.F" leaves them.
var pad2 = [UInt8](repeating: 0, count: 0x10000), dram = pad2
for (address, word) in [(0x8300, 0x0900), (0x8302, 0x091f), (0x8304, 0x0992), (0x830e, 0x09d4), (0x8312, 0x0900), (0x832e, 0x09e8),
                        (0x8346, 0x0046), (0x836e, 0xaec8), (0x8372, 0x008c), (0x838a, 0x6166), (0x853a, 0xedf9)] {
    pad2[address] = UInt8(word >> 8); pad2[address + 1] = UInt8(word & 0xff)
}
load(&dram, 0x0900, "00 46 09 90 00 3C 09 89 00 37 09 7B 00 32 09 75")
load(&dram, 0x0910, "00 28 09 67 00 1E 09 56 00 14 09 3B 00 0A 09 21")
load(&dram, 0x0920, "19 9E F1 C8 01 31 82 AE 49 82 8A 41 B7 C8 01 32")
load(&dram, 0x0930, "B6 B3 4E 24 B7 C8 01 32 B6 00 1A 4E 24 B7 C8 01")
load(&dram, 0x0940, "32 B6 BE C7 02 48 49 82 41 B7 C8 01 32 B6 BE C8")
load(&dram, 0x0950, "03 32 2E 35 00 10 8C 49 BE C8 01 31 B1 C8 01 33")
load(&dram, 0x0960, "82 87 C9 00 28 00 0D 9D C8 01 53 B7 4E 24 B7 B6")
load(&dram, 0x0970, "B3 49 B6 00 05 96 49 82 8B 00 0D A1 C8 01 53 B7")
load(&dram, 0x0980, "50 24 B7 B6 B3 4B B6 00 06 4B BE C8 01 37 00 02")
load(&dram, 0x0990, "A8 00 80 01 00 00 00 00 49 00 00 01 00 00 00 00")
load(&dram, 0x09A0, "00 00 00 00 40 02 32 00 00 00 00 00 01 01 00 00")
load(&dram, 0x09B0, "09 92 41 01 00 00 09 9C 00 02 00 02 00 00 00 00")
load(&dram, 0x09C0, "00 00 0A 0E 41 02 00 00 09 AC 4E 24 00 00 09 BC")
load(&dram, 0x09D0, "00 02 00 02 C5 01 00 00 00 00 53 24 09 08 B0 0C")
load(&dram, 0x09E0, "00 00 00 00 00 00 09 E8 61 02 00 00 09 F4 50 24")
load(&dram, 0x09F0, "00 00 09 CC 20 01 00 00 00 00 4B 02 00 00 0A 00")
load(&dram, 0x0A00, "40 07 00 00 00 00 00 00 00 00 09 C0 00 02 48 49")
load(&dram, 0xFCC1, "B0 0D 6D 00 00 00 09 D4 09 10 00 00 00 00 09 C4")
load(&dram, 0xFCD1, "00 00 67 69 B0 0C 09 14 09 14 68 00 00 00 09 92")
load(&dram, 0xFCE1, "B0 0A 6B 00 00 00 09 9A 00 01 6B 00 00 00 00 00")
load(&dram, 0xFCF1, "00 03 6B 00 00 00 00 00")
load(&dram, 0xfcf9, "00 16 81 03 00 00 0B 00 00 50 81 00 00 00 0B 40")
load(&dram, 0x0b00, "00 00 03 12 C0 00 00 05 00 02 00 50 00 FA 00 06 44 53 4B 31 2E 46")
let memory2 = BasicMemory(cpuByte: { pad2[Int($0)] }, byte: { dram[Int($0)] }, vram: { _ in 0xd0 })
let d2 = BasicDialect.basicII
expect(BasicReader.isActive(d2, memory2), true, "BASIC II active")
expect(BasicReader.isActive(d2, memory), false, "BASIC II not active in TI BASIC's memory")
let lines2 = BasicReader.lines(d2, memory2)
expect(lines2.map { $0.number }, [10, 20, 30, 40, 50, 55, 60, 70], "BASIC II lines")
expect(lines2.map { $0.subprogram }, [nil, nil, nil, nil, nil, "S", "S", "S"], "BASIC II SUBs")
let snapshot2 = BasicReader.snapshot(d2, memory2, lines: lines2, pc: 0x05d0)
expect(snapshot2.isRunning, true, "BASIC II running: the marker on the substack")
expect(snapshot2.currentLine, 70, "BASIC II current line")
expect(snapshot2.optionBase, 1, "BASIC II OPTION BASE")
expect(snapshot2.scopes.map { $0.name }, [nil, "S"], "BASIC II scopes")
expect(snapshot2.scopes.map { $0.variables.map { "\($0.name)=\($0.valueText)" } },
       [["N$=array (1 TO 2)", "A=array (1 TO 2)", "I=1"], ["P$=array (1 TO 2)", "K=7"]], "BASIC II variables")
expect(snapshot2.scopes[1].variables[0].elements?.map { $0.valueText }, ["\"\"", "\"HI\""], "BASIC II array by reference")
expect(snapshot2.stack.map { "\($0.kind) \($0.detail)" }, ["SUB CALL S, returns to line 40", "GOSUB return to line 30",
                                                          "FOR I TO 3 STEP 1, line 30"], "BASIC II stack")
expect(snapshot2.pabs.map { "\($0.fileNumber) \($0.fileName) \($0.recordLength) \($0.record)" }, ["3 DSK1.F 80 2"], "BASIC II files")
expect(BasicReader.resolve("P$(2)", d2, memory2)?.ranges.map { $0.range }, [0x09c0...0x09c3], "BASIC II string slot")
pad2[0x838a] = 0
expect(BasicReader.isProgramRunning(d2, memory2, pc: 0x05d0), false, "BASIC II at the prompt after an error, run flag set")
for (pc, code) in [(0x60e8, [0x04, 0xe0, 0x83, 0x10, 0x2c, 0xe0, 0x83, 0x10]), (0x616e, [0xc0, 0x20, 0x83, 0x46])] as [(UInt16, [UInt8])] {
    expect(BasicDialect.atHook(pc) { code.indices.contains(Int($0 &- pc)) ? code[Int($0 &- pc)] : 0 }?.isBasicII, true, "BASIC II hook at \(pc)")
    expect(BasicDialect.atHook(pc) { _ in 0 } == nil, true, "no BASIC II hook without its code")
}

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
