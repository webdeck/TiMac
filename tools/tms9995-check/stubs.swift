// What TMS9900Instruction.swift and TMS9995.swift need of the app.
import Foundation

final class Breakpoints {
    static let shared = Breakpoints()
    let isArmed = false
    func invalidInstruction() {}
    func unsupportedInstruction() {}
    func cruTransfer(isWrite: Bool, bitAddress: UInt16, count: Int, bits: UInt16) {}
}
final class CRULog {
    static let shared = CRULog()
    let isRecording = false
    func record(pc: UInt16, opcode: String, isWrite: Bool, bitAddress: UInt16, count: UInt16, bits: UInt16) {}
}
struct SymbolTable {
    static let current = SymbolTable()
    func operand(_ value: UInt16, _ use: TMS9900Disassembler.OperandUse, at address: UInt16) -> String? { nil }
}
final class ReturnTracker {
    func isMarked(_ address: UInt16) -> Bool { false }
    func mark(_ address: UInt16) {}
}

/// 64K: >C000 up is SRAM (one cycle a byte), the rest DRAM (two, or three with extra waits); a write to
/// `videoPort` holds READY for 15 cycles.
final class StubBus: TMS9995Bus {
    static let videoPort: UInt16 = 0xf100
    var bytes = [UInt8](repeating: 0, count: 0x10000)
    var cru: [UInt16: Bool] = [:]
    var accesses: [String] = []
    unowned var chip: TMS9995!
    func cycles(for address: UInt16, isRead: Bool) -> Int { address >= 0xc000 && address != Self.videoPort ? 1 : 2 }
    func read(_ address: UInt16) -> UInt8 {
        accesses.append("r" + String(address, radix: 16))
        return bytes[Int(address)]
    }
    func write(_ address: UInt16, _ value: UInt8) {
        accesses.append("w" + String(address, radix: 16))
        bytes[Int(address)] = value
        if (address == Self.videoPort) { chip.readyAt = chip.now + 15 }
    }
    /// Not in `accesses`, which are those that take time
    func writeBehindChip(_ address: UInt16, _ value: UInt8) { bytes[Int(address)] = value }
    func peek(_ address: UInt16) -> UInt8 { bytes[Int(address)] }
    func readCRUBit(_ bit: UInt16) -> Bool { cru[bit] ?? false }
    func writeCRUBit(_ bit: UInt16, _ value: Bool) { cru[bit] = value }
    func willScanKeyboard() {}
}

/// The parts of the app's CPU that run one instruction on a TMS9995.
final class TMS9900CPU: InstructionCPU {
    var pc: UInt16 = 0, wp: UInt16 = 0
    var st = TMS9900Status()
    var isFetching = false
    let isDebugged = true
    let debugInstructions = false
    var returnTracker: ReturnTracker? = nil
    var tms9995: TMS9995?
    var isIdling = false
    let bus = StubBus()

    init() {
        tms9995 = TMS9995(bus: bus)
        bus.chip = tms9995
    }
    var chip: TMS9995 { tms9995! }

    /// Runs one instruction, and its interrupt if one is due. Returns its cycles.
    func step() -> (cycles: Int, interrupt: TMS9995.Interrupt?) {
        chip.beginInstruction(takesInterrupts: true)
        let instruction = TMS9900Instruction(cpu: self)
        instruction.execute()
        let interrupt = chip.finish(instruction)
        if let interrupt {
            isIdling = false
            chip.willService(interrupt)
            performBLWP(interrupt.vector, xopArgumentAddress: nil, instruction: nil)
            st.setRawBits((st.getRawBits() & 0xfe00) | interrupt.mask)
        }
        return (chip.instructionCycles, interrupt)
    }

    func fetchAtPC(instruction: TMS9900Instruction?) -> UInt16 {
        defer { pc = pc &+ 2 }
        return chip.prefetchedWord(at: pc) ?? chip.readWord(pc)
    }
    func setPC(_ address: UInt16, instruction: TMS9900Instruction?) { pc = address & 0xfffe }
    func setWP(_ address: UInt16, instruction: TMS9900Instruction?) { wp = address & 0xfffe }
    func setST(_ bits: UInt16) { st.setRawBits(bits) }
    func setIsIdling(_ idling: Bool) { isIdling = idling }
    func readByte(_ a: UInt16, instruction: TMS9900Instruction?) -> UInt8 { chip.readByte(a) }
    func readWord(_ a: UInt16, instruction: TMS9900Instruction?) -> UInt16 { chip.readWord(a) }
    func writeByte(_ a: UInt16, _ v: UInt8, instruction: TMS9900Instruction?) { chip.writeByte(a, v) }
    func writeWord(_ a: UInt16, _ v: UInt16, instruction: TMS9900Instruction?) { chip.writeWord(a, v) }
    func readRegister(_ r: UInt, instruction: TMS9900Instruction?) -> UInt16 { chip.readWord(wp &+ UInt16(r * 2)) }
    func writeRegister(_ r: UInt, _ v: UInt16, instruction: TMS9900Instruction?) { chip.writeWord(wp &+ UInt16(r * 2), v) }
    func readCRUBit(_ b: UInt16, instruction: TMS9900Instruction?) -> Bool { chip.readCRUBit(b) }
    func writeCRUBit(_ b: UInt16, _ v: Bool, instruction: TMS9900Instruction?) { chip.writeCRUBit(b, v) }
    func performBLWP(_ address: UInt16, xopArgumentAddress: UInt16?, instruction: TMS9900Instruction?) {
        let old = (wp, pc, st.getRawBits())
        chip.forgetPrefetch()
        wp = chip.readWord(address) & 0xfffe
        writeRegister(15, old.2, instruction: nil)
        writeRegister(14, old.1, instruction: nil)
        writeRegister(13, old.0, instruction: nil)
        if let xopArgumentAddress { writeRegister(11, xopArgumentAddress, instruction: nil) }
        pc = chip.readWord(address &+ 2) & 0xfffe
    }
}

/// Off, as in a Geneve
final class DebugOpcodes {
    static let shared = DebugOpcodes()
    let isOn = false
    static func name(_ opcode: UInt16) -> String? { nil }
    func execute(_ opcode: UInt16, at address: UInt16, cpu: TMS9900CPU) {}
}
