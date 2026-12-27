import Foundation

var failures = 0
func check<T: Equatable>(_ name: String, _ got: T, _ want: T) {
    if (got != want) {
        failures += 1
        print("FAIL \(name): \(got), expected \(want)")
    }
}

/// A CPU with `code` at `pc`, registers 0-15 at `wp`, and an interrupt mask of 0. The first word is
/// already prefetched, as it is in a running program.
func machine(_ code: [UInt16], pc: UInt16, wp: UInt16, registers: [Int: UInt16] = [:], st: UInt16 = 0) -> TMS9900CPU {
    let cpu = TMS9900CPU()
    func poke(_ address: UInt16, _ value: UInt16) {
        if (cpu.chip.isOnChip(address)) {
            cpu.chip.pokeOnChip(address, UInt8(value >> 8))
            cpu.chip.pokeOnChip(address + 1, UInt8(value & 0xff))
        } else {
            cpu.bus.bytes[Int(address)] = UInt8(value >> 8)
            cpu.bus.bytes[Int(address) + 1] = UInt8(value & 0xff)
        }
    }
    cpu.wp = wp
    cpu.st.setRawBits(st)
    // A NOP before the code leaves its first word prefetched
    for (i, word) in ([0x1000] + code).enumerated() { poke(pc &- 2 &+ UInt16(i * 2), word) }
    for (r, value) in registers { poke(wp + UInt16(r * 2), value) }
    cpu.pc = pc - 2
    _ = cpu.step()
    cpu.bus.accesses = []
    return cpu
}

// MARK: Cycle counts (data manual, Table 9)
// (instruction, code, registers, all on the chip, words accessed). Off the chip each word costs one more
// cycle in SRAM and three more in DRAM.
let onChipPC: UInt16 = 0xf042, onChipWP: UInt16 = 0xf000
let table: [(String, [UInt16], [Int: UInt16], Int, Int)] = [
    ("A R1,R2", [0xa081], [1: 1, 2: 2], 4, 4),
    ("AB R1,R2", [0xb081], [1: 1, 2: 2], 4, 4),
    ("ABS R1", [0x0741], [1: 0xffff], 3, 3),
    ("AI R1", [0x0221, 5], [:], 4, 4),
    ("ANDI R1", [0x0241, 5], [:], 4, 4),
    ("B *R1", [0x0451], [1: 0xf060], 4, 2),
    ("BL *R1", [0x0691], [1: 0xf060], 6, 3),
    ("C R1,R2", [0x8081], [:], 4, 3),
    ("CB R1,R2", [0x9081], [:], 4, 3),
    ("CI R1", [0x0281, 5], [:], 4, 3),
    ("CLR R1", [0x04c1], [:], 3, 2),
    ("COC R1,R2", [0x2081], [:], 4, 3),
    ("DIV R1,R2, overflow", [0x3c81], [1: 1, 2: 2], 6, 3),
    ("DIV R1,R2, longest", [0x3c81], [1: 0xffff, 2: 0, 3: 0xfffe], 28, 6),
    ("DIVS R2, overflow", [0x0182], [0: 0x4000, 2: 1], 10, 4),
    ("INC R1", [0x0581], [:], 3, 3),
    ("JMP", [0x1001], [:], 3, 1),
    ("LDCR R1,4", [0x3101], [12: 0], 17, 3),
    ("LDCR R1,16", [0x3001], [12: 0], 41, 3),
    ("LI R1", [0x0201, 5], [:], 3, 3),
    ("LIMI 0", [0x0300, 0], [:], 5, 2),
    ("LST R1", [0x0081], [:], 5, 2),
    ("LWP R1", [0x0091], [1: 0xf020], 4, 2),
    ("LWPI", [0x02e0, 0xf020], [:], 4, 2),
    ("MOV R1,R2", [0xc081], [:], 3, 3),
    ("MOV *R1,R2", [0xc091], [1: 0xf020], 4, 4),
    ("MOV *R1+,R2", [0xc0b1], [1: 0xf020], 6, 5),
    ("MOV @X,R2", [0xc0a0, 0xf020], [:], 4, 4),
    ("MOV @X(R1),R2", [0xc0a1, 0xf020], [1: 0], 6, 5),
    ("MPY R1,R2", [0x3881], [1: 3, 2: 4], 23, 5),
    ("MPYS R2", [0x01c2], [0: 3, 2: 4], 25, 5),
    ("RTWP", [0x0380], [13: 0xf000, 14: 0xf060], 6, 4),
    ("SBO 0", [0x1d00], [12: 0], 8, 2),
    ("SLA R1,3", [0x0a31], [:], 8, 3),
    ("SLA R1,0 of 0", [0x0a01], [0: 0], 23, 4),
    ("SLA R1,0 of 5", [0x0a01], [0: 5], 12, 4),
    ("STCR R1,8", [0x3601], [12: 0], 27, 4),
    ("STCR R1,9", [0x3641], [12: 0], 36, 4),
    ("STCR R1,16", [0x3401], [12: 0], 43, 4),
    ("STST R1", [0x02c1], [:], 3, 2),
    ("SWPB R1", [0x06c1], [:], 13, 3),
    ("TB 0", [0x1f00], [12: 0], 8, 2),
    ("X R1", [0x0481], [1: 0x1000], 5, 2),   // X 2, and the JMP it runs 3 (its own fetch was X's)
    ("XOR R1,R2", [0x2881], [:], 4, 4),
]
for (name, code, registers, cycles, words) in table {
    check("\(name) on the chip", machine(code, pc: onChipPC, wp: onChipWP, registers: registers).step().cycles, cycles)
    // Pointers in the registers moved to the memory under test
    for (region, base, extra) in [("SRAM", UInt16(0xc000), 1), ("DRAM", UInt16(0x2000), 3)] {
        let moved = registers.mapValues { ($0 & 0xff00) == 0xf000 ? $0 - 0xf000 + base : $0 }
        let movedCode = code.map { ($0 & 0xff00) == 0xf000 ? $0 - 0xf000 + base : $0 }
        // A single byte costs half a word's extra; count the bytes that byte instructions move
        let run = machine(movedCode, pc: base + 0x42, wp: base, registers: moved).step().cycles
        var want = cycles + words * extra
        if (["AB R1,R2", "CB R1,R2", "LDCR R1,4", "STCR R1,8"].contains(name)) {
            let bytes = name.hasPrefix("AB") ? 3 : name.hasPrefix("LDCR") ? 1 : 2
            want -= bytes * (extra == 1 ? 1 : 2)
        }
        check("\(name) in \(region)", run, want)
    }
}

do {  // BLWP, XOP and interrupts, with vectors and both workspaces on the chip
    let blwp = machine([0x0420, 0xf030], pc: onChipPC, wp: onChipWP)
    for (i, byte) in [UInt8(0xf0), 0x80, 0xf0, 0x60].enumerated() { blwp.chip.pokeOnChip(0xf030 + UInt16(i), byte) }
    check("BLWP @X", blwp.step().cycles, 12)   // 11, and 1 for the address word
    let xop = machine([0x2c41], pc: onChipPC, wp: onChipWP, st: 0x01ff)
    for (i, byte) in [UInt8(0xf0), 0x80, 0xf0, 0x60].enumerated() { xop.bus.bytes[0x44 + i] = byte }
    check("XOP R1,1", xop.step().cycles, 15 + 2 * 3)   // the vector is in DRAM
    check("XOP status", xop.st.getRawBits(), 0x020f)
}

// MARK: Results
func registers(_ cpu: TMS9900CPU, _ r: UInt16) -> UInt16 {
    UInt16(cpu.chip.peek(cpu.wp + r * 2)) << 8 | UInt16(cpu.chip.peek(cpu.wp + r * 2 + 1))
}
func signed(_ opcode: UInt16, _ r0: Int16, _ r1: UInt16, _ source: Int16) -> (UInt16, UInt16, UInt16) {
    let cpu = machine([opcode | 2], pc: onChipPC, wp: onChipWP, registers: [0: UInt16(bitPattern: r0), 1: r1, 2: UInt16(bitPattern: source)])
    _ = cpu.step()
    return (registers(cpu, 0), registers(cpu, 1), cpu.st.getRawBits())
}
check("MPYS -3 * 7", "\(signed(0x01c0, -3, 0, 7))", "\((UInt16(0xffff), UInt16(0xffeb), UInt16(0x8000)))")
check("MPYS -2 * -4", "\(signed(0x01c0, -2, 0, -4))", "\((UInt16(0), UInt16(8), UInt16(0xc000)))")
check("DIVS -7 / 2", "\(signed(0x0180, -1, 0xfff9, 2))", "\((UInt16(0xfffd), UInt16(0xffff), UInt16(0x8000)))")
check("DIVS to >8000", "\(signed(0x0180, -1, 0x8000, 1))", "\((UInt16(0x8000), UInt16(0), UInt16(0x8000)))")
check("DIVS overflow", "\(signed(0x0180, 0, 0x8000, 1))", "\((UInt16(0), UInt16(0x8000), UInt16(0x0800)))")
check("DIVS by 0", "\(signed(0x0180, 0, 5, 0))", "\((UInt16(0), UInt16(5), UInt16(0x0800)))")

do {  // An 8-bit bus: no read before a byte write, no read of a MOV's destination
    let cpu = machine([0xd801, 0x3001], pc: onChipPC, wp: onChipWP, registers: [1: 0xab00])
    _ = cpu.step()
    check("MOVB accesses", cpu.bus.accesses, ["w3001"])
    let mov = machine([0xc801, 0x3000], pc: onChipPC, wp: onChipWP)
    _ = mov.step()
    check("MOV accesses", mov.bus.accesses, ["w3000", "w3001"])
}
do {  // A write on the chip trashes one byte behind it, not the RAM on the chip; reads leave it alone
    let cpu = machine([0xc801, 0xf080, 0xd801, 0xf083, 0xc0a0, 0xf084], pc: onChipPC, wp: onChipWP, registers: [1: 0x1234])
    _ = cpu.step()
    _ = cpu.step()
    _ = cpu.step()
    check("on the chip", (0..<4).map { cpu.chip.peek(0xf080 + $0) }, [0x12, 0x34, 0, 0x12])
    check("behind the chip", Array(cpu.bus.bytes[0xf080...0xf085]), [0xed, 0, 0, 0xed, 0, 0])
}
do {  // The next instruction is fetched before the write that changes it
    let cpu = machine([0xc801, onChipPC + 4, 0x0582], pc: onChipPC, wp: onChipWP, registers: [1: 0x0583, 2: 0, 3: 0])
    _ = cpu.step()
    _ = cpu.step()
    check("prefetch: old instruction ran", [registers(cpu, 2), registers(cpu, 3)], [1, 0])
}
do {  // After a video write, only an access off the chip waits
    let code: [UInt16] = [0xd801, StubBus.videoPort, 0x0582, 0x0583, 0xc120, 0x3000]
    let cpu = machine(code, pc: onChipPC, wp: onChipWP)
    check("video write", cpu.step().cycles, 5)       // read R1 1, prefetch 1, address word 1, write 2
    check("on the chip after it", cpu.step().cycles + cpu.step().cycles, 6)
    check("off the chip after it", cpu.step().cycles, (15 - 6 - 1) + 1 + 4 + 2)
}

// MARK: Interrupts
do {
    let cpu = machine([0x0300, 1, 0x1000, 0x1000], pc: onChipPC, wp: onChipWP)
    cpu.chip.setInt1(true)
    cpu.chip.setInt1(false)
    let hit = cpu.step()
    check("INT1 is latched", hit.interrupt, .level1)
    check("LIMI and the switch", hit.cycles, (5 - 1) + (14 - 1) + 5 * 3)   // neither fetches ahead; two vector words and WP >0000's R13-R15 in DRAM
}
do {
    let cpu = machine([0x0000, 0x1000], pc: onChipPC, wp: onChipWP)
    for (i, byte) in [UInt8(0xf0), 0x80, 0xf0, 0x60].enumerated() { cpu.bus.bytes[8 + i] = byte }
    check("undefined opcode", cpu.step().interrupt, .mid)
    check("MID: PC, WP, ST", [cpu.pc, cpu.wp, cpu.st.getRawBits()], [0xf060, 0xf080, 1])
    check("MID: return address", registers(cpu, 14), onChipPC + 2)
    check("MID flag", cpu.chip.readCRUBit(0x1fda / 2), true)
}
for opcode in [UInt16(0x0010), 0x0100, 0x0210, 0x0320, 0x0341, 0x0780, 0x07c0, 0x0c00, 0x0fff] {
    check(String(format: "trap >%04X", opcode), machine([opcode], pc: onChipPC, wp: onChipWP).step().interrupt, .mid)
}
check("overflow", machine([0xa081], pc: onChipPC, wp: onChipWP, registers: [1: 0x7fff, 2: 1], st: 0x0022).step().interrupt, .overflow)
check("overflow, not enabled", machine([0xa081], pc: onChipPC, wp: onChipWP, registers: [1: 0x7fff, 2: 1], st: 0x0002).step().interrupt, nil)
check("overflow, masked", machine([0xa081], pc: onChipPC, wp: onChipWP, registers: [1: 0x7fff, 2: 1], st: 0x0021).step().interrupt, nil)

do {  // The decrementer: 100 counts of four cycles
    let cpu = machine([0x10ff], pc: onChipPC, wp: onChipWP, st: 3)
    cpu.chip.writeWord(0xfffa, 100)
    cpu.chip.writeCRUBit(0x1ee2 / 2, true)
    let start = cpu.chip.now
    var interrupt: TMS9995.Interrupt?
    while (interrupt == nil && cpu.chip.now - start < 1000) { interrupt = cpu.step().interrupt }
    check("decrementer", interrupt, .decrementer)
    check("decrementer's time", (400...432).contains(cpu.chip.now - start), true)   // up to one JMP late, then the switch: 13 + 5 words in DRAM
}
do {  // CRU addresses have 15 bits
    let cpu = machine([0x1d01], pc: onChipPC, wp: onChipWP, registers: [12: 0x4000])
    _ = cpu.step()
    check("SBO at >4002", cpu.bus.cru[0x2001], true)
}
print(failures == 0 ? "OK: \(table.count * 3) timings, and the rest" : "\(failures) failures")
exit(failures == 0 ? 0 : 1)
