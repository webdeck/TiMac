//
//  MBXConsole.swift
//  TiMac
//
//  The board of the Milton Bradley MBX: a 6809 at 1.5 MHz, 4K of RAM, 8K of ROM, a 6821 PIA, an
//  ADC0809 and an SP1000, from photos of the board and a disassembly of its ROM. `MBX` connects
//  it to the TI's joystick port. See docs/mbx.md.
//

import Foundation

final class MBXConsole {
    static let romSize = 0x2000
    static let clockHz = 1_500_000

    /// What the player is doing; written by the main thread
    struct Input: Equatable {
        /// Closed keys of each PIA port B column, a bit per port A row
        var keys = [UInt8](repeating: 0, count: 8)
        /// ADC0809 channels: 0-3 right joystick, 4-7 left joystick (Y, X, knob, buttons)
        var analog: [UInt8] = [0x80, 0x80, 0x80, 0xff, 0x80, 0x80, 0x80, 0xff]
    }

    struct State: Codable {
        var cpu = M6809CPU.State()
        var speech = SP1000.State()
        var ram = Data(count: 0x1000)
        // 6821 PIA
        var directionA: UInt8 = 0, outputA: UInt8 = 0, controlA: UInt8 = 0
        var directionB: UInt8 = 0, outputB: UInt8 = 0, controlB: UInt8 = 0
        var endOfConversion = false
        // ADC0809
        var channel = 0
        var conversionCycles = 0
        var conversion: UInt8 = 0
        /// The 74LS74 that interrupts the 6809 when the TI selects stick 1
        var attention = false
        var select = 0
        var clockRemainder = 0
    }

    private let rom: [UInt8]
    private var ram = [UInt8](repeating: 0, count: 0x1000)
    private var state = State()
    private(set) lazy var cpu = M6809CPU(bus: self)
    let speech = SP1000()
    private var waitCycles = 0
    /// Cycles still to run. A step or a breakpoint stops the board inside the TI instruction's
    /// share and leaves the rest here for later, so the TI is at most one instruction ahead.
    private var budget = 0

    // Debugging
    private enum Step {
        case into
        /// Until the call returns here, with the stack back where it was
        case over(returnAddress: UInt16, stack: UInt16)
    }
    private var step: Step?
    /// Set when a breakpoint stopped at the PC, so going on doesn't stop there again at once
    private var skipPCBreakpoint = false
    /// The instruction that ran last, or is running; nil after a reset
    private(set) var instructionPC: UInt16?

    /// Reads the keypad and joysticks; called when the 6809 scans them
    var input: () -> Input = { Input() }
    /// The speaker line that clicks the keypad (PIA CB2)
    var onClick: ((Bool) -> Void)?

    init(rom: [UInt8]) {
        precondition(rom.count == Self.romSize)
        self.rom = rom
        reset()
    }

    /// Power-up
    func reset() {
        state = State()
        ram = [UInt8](repeating: 0, count: 0x1000)
        speech.reset()
        budget = 0
        instructionPC = nil
        skipPCBreakpoint = false
        cpu.irq = false
        cpu.firq = false
        cpu.reset()
    }

    /// Runs the board for `cycles` of its 1.5 MHz clock.
    func advance(cycles: Int) {
        budget += cycles
        if (run()) {
            TMS9900CPU.shared.stopAfterMBXStep()
        }
    }

    /// Uses up the budget. Stops early at a breakpoint, or when a step is done (true).
    private func run() -> Bool {
        while (budget > 0) {
            let isIdle = cpu.r.isWaiting || cpu.r.isSyncing
            if (Breakpoints.shared.isArmed && !isIdle) {
                if (Breakpoints.shared.isStopping) {
                    return false
                }
                if (!skipPCBreakpoint && Breakpoints.shared.checkMBXPC(cpu.r)) {
                    skipPCBreakpoint = true
                    return false
                }
                skipPCBreakpoint = false
            }
            if (!isIdle) {
                if (MBXLinkLog.shared.isRecording) {
                    MBXLinkLog.shared.trace(cpu.r, board: self)
                }
                instructionPC = cpu.r.pc
            }
            waitCycles = 0
            cpu.irq = state.attention
            cpu.firq = speech.isInterrupting
            let used = cpu.step()
            elapse(used)
            budget -= used + waitCycles
            if (step != nil && !(isIdle && (cpu.r.isWaiting || cpu.r.isSyncing)) && isStepDone()) {
                step = nil
                skipPCBreakpoint = true
                return true
            }
        }
        return false
    }

    private func isStepDone() -> Bool {
        if case .over(let returnAddress, let stack) = step {
            return cpu.r.pc == returnAddress && cpu.r.s >= stack
        }
        return true
    }

    // MARK: Stepping (CPU paused, under its lock)

    var isCallAtPC: Bool { M6809Disassembler.isCall(at: cpu.r.pc, read: peek) }

    /// Runs one 6809 instruction (or interrupt entry), or a whole call. False when the board needs
    /// the TI to run on before it can finish.
    func startStep(over: Bool) -> Bool {
        if (over && isCallAtPC) {
            let length = M6809Disassembler.line(at: cpu.r.pc, read: peek).bytes.count
            step = .over(returnAddress: cpu.r.pc &+ UInt16(length), stack: cpu.r.s)
        }
        else {
            step = .into
        }
        skipPCBreakpoint = true
        return run()
    }

    /// The CPU stopped for another reason
    func cancelStep() {
        step = nil
    }

    private func elapse(_ cycles: Int) {
        let clocks = cycles * SP1000.clockHz + state.clockRemainder
        state.clockRemainder = clocks % Self.clockHz
        speech.advance(clocks: clocks / Self.clockHz)
        if (state.conversionCycles > 0) {
            state.conversionCycles -= cycles
            if (state.conversionCycles <= 0) {
                state.conversion = input().analog[state.channel]
                state.endOfConversion = true
            }
        }
    }

    // MARK: TI side

    /// CA2 low connects the port to the TI instead of the keypad
    var isPortOpen: Bool { (state.controlA & 0x38) == 0x30 }

    /// Both select lines low, as while the console is off
    static let consoleOff = 3

    /// The stick the TI selects: 1, 2, 0 for neither, or `consoleOff`.
    func select(_ stick: Int) {
        if (stick == 1) && (state.select != 1) && !isPortOpen {
            state.attention = true
        }
        state.select = stick
    }

    /// The levels of the up, down, right, left and fire lines (bits 4 to 0).
    func readPort() -> UInt8 {
        guard isPortOpen else {
            return 0x1f
        }
        return 0x10 | (portB & 0x0f)
    }

    // MARK: 6809 bus (a 74LS138 decodes A13-A15)

    private var portB: UInt8 { state.outputB | ~state.directionB }

    func read(_ address: UInt16) -> UInt8 {
        switch address >> 13 {
        case 1: return ram[Int(address & 0x07ff)]
        case 2: return ram[0x0800 | Int(address & 0x07ff)]
        case 3: return state.conversion
        case 5: return readPIA(Int(address & 3))
        case 6:
            wait(address: Int(address & 3), isWrite: false)
            return speech.read(Int(address & 3))
        case 7: return rom[Int(address & 0x1fff)]
        default: return 0xff
        }
    }

    func write(_ address: UInt16, _ value: UInt8) {
        switch address >> 13 {
        case 1: ram[Int(address & 0x07ff)] = value
        case 2: ram[0x0800 | Int(address & 0x07ff)] = value
        case 4:
            state.channel = Int(address & 7)
            // 64 clocks of 750 kHz, plus the start
            state.conversionCycles = 144
        case 5: writePIA(Int(address & 3), value)
        case 6:
            wait(address: Int(address & 3), isWrite: true)
            speech.write(Int(address & 3), value)
        default: break
        }
    }

    /// The SP1000 holds the 6809 (MRDY) while its interface is busy.
    private func wait(address: Int, isWrite: Bool) {
        let clocks = speech.waitClocks(address: address, isWrite: isWrite)
        guard (clocks > 0) else {
            return
        }
        let cycles = (clocks * Self.clockHz + SP1000.clockHz - 1) / SP1000.clockHz
        waitCycles += cycles
        elapse(cycles)
    }

    private func readPIA(_ register: Int) -> UInt8 {
        switch register {
        case 0:
            guard ((state.controlA & 4) != 0) else { return state.directionA }
            state.endOfConversion = false
            return (state.outputA & state.directionA) | (portA & ~state.directionA)
        case 1:
            return (state.controlA & 0x3f) | (state.endOfConversion ? 0x80 : 0)
        case 2:
            return (state.controlB & 4) != 0 ? portB : state.directionB
        default:
            return state.controlB & 0x3f
        }
    }

    private var portA: UInt8 {
        if (isPortOpen) {
            return 0x3f | (state.select & 1 != 0 ? 0 : 0x40) | (state.select & 2 != 0 ? 0 : 0x80)
        }
        let columns = portB
        guard (columns != 0xff) else {
            return 0xff
        }
        let keys = input().keys
        var rows: UInt8 = 0
        for column in 0..<8 where (columns & (1 << column)) == 0 {
            rows |= keys[column]
        }
        return ~rows
    }

    private func writePIA(_ register: Int, _ value: UInt8) {
        switch register {
        case 0:
            if ((state.controlA & 4) != 0) { state.outputA = value } else { state.directionA = value }
        case 1:
            state.controlA = value & 0x3f
            if (isPortOpen) {
                state.attention = false
            }
        case 2:
            if ((state.controlB & 4) != 0) { state.outputB = value } else { state.directionB = value }
        default:
            let wasHigh = (state.controlB & 0x38) == 0x38
            state.controlB = value & 0x3f
            let isHigh = (state.controlB & 0x38) == 0x38
            if (isHigh != wasHigh) {
                onClick?(isHigh)
            }
        }
    }

    // MARK: Inspection and saved state

    /// RAM and ROM without side effects; 0 for the I/O
    func peek(_ address: UInt16) -> UInt8 {
        let page = address >> 13
        return (page == 1 || page == 2 || page == 7) ? read(address) : 0
    }

    static func isRAM(_ address: UInt16) -> Bool { (0x3800...0x47ff).contains(address) }

    /// An edit: RAM only
    func poke(_ address: UInt16, _ value: UInt8) {
        guard Self.isRAM(address) else {
            return
        }
        write(address, value)
    }

    /// An edit of the registers
    func setRegisters(_ change: (inout M6809CPU.State) -> Void) {
        let pc = cpu.r.pc
        change(&cpu.r)
        if (cpu.r.pc != pc) {
            cpu.r.isWaiting = false
            cpu.r.isSyncing = false
            skipPCBreakpoint = false
        }
    }

    /// The ADC's inputs now
    var analogInputs: [UInt8] { input().analog }

    /// The self-test's result at >3879: 0 when it passed
    var selfTestErrors: UInt8 { peek(0x3879) }

    var savedState: State {
        var saved = state
        saved.cpu = cpu.r
        saved.speech = speech.s
        saved.ram = Data(ram)
        return saved
    }

    func restore(_ saved: State) {
        guard (saved.ram.count == ram.count) else {
            return
        }
        state = saved
        cpu.r = saved.cpu
        speech.restore(saved.speech)
        ram = [UInt8](saved.ram)
        budget = 0
        step = nil
        instructionPC = nil
        skipPCBreakpoint = false
    }
}
