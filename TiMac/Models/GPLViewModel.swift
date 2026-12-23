//
//  GPLViewModel.swift
//  TiMac
//
//  The GPL Explorer's state: the console ROM's GPL interpreter, read from the CPU (the GPL PC it
//  tracks at `GPL.fetchPC`), the GROM and CPU RAM (Status Block >8370->837F, the stacks, the GPL
//  workspace at >83E0, FAC and ARG). See docs/gpl-explorer.md.
//

import Foundation


/// Display-ready strings for one disassembled GPL instruction.
struct GPLInstructionDisplay: Equatable {
    let address: String
    let bytes: String
    let text: String
    /// The label it's at or after: EXEC20+4
    let location: String?

    init(_ line: GPLDisassembler.Line, location: String?) {
        self.location = location
        address = line.address.hex()
        // Up to 6 bytes; FMT and MOVE can be longer, so the rest is elided
        let shown = line.bytes.prefix(6).map { $0.hex() }.joined(separator: " ") + (line.bytes.count > 6 ? "…" : "")
        bytes = shown.padding(toLength: 18, withPad: " ", startingAt: 0)
        text = line.text
    }
}


@MainActor
@Observable
final class GPLViewModel: RefreshableViewModel {
    @ObservationIgnored private let cpu = TMS9900CPU.shared

    /// True while `refresh()` writes values read from the CPU; edits are only forwarded when false.
    @ObservationIgnored private var isRefreshing = false

    static let statusBlockStart: UInt16 = 0x8370
    static let workspace: UInt16 = 0x83e0
    static let fac: UInt16 = 0x834a
    static let arg: UInt16 = 0x835c
    /// The stack pointers' values when empty, as the console sets them (the stacks grow upward)
    static let subroutineStackEmpty: UInt8 = 0x7e
    static let dataStackEmpty: UInt8 = 0x9f
    // shortcut: shows at most this many entries, from the empty value up; enough for the console's stacks
    static let maxStackEntries = 16

    private(set) var isRunning = false
    /// Paused where the interpreter is about to fetch the next GPL instruction
    private(set) var isAtFetch = false
    private(set) var canStepOver = false
    private(set) var hasGPLPC = false
    private(set) var currentInstruction: GPLInstructionDisplay?
    private(set) var previousInstruction: GPLInstructionDisplay?
    /// The current instruction's line in the listing loaded: empty for none, nil without a listing
    private(set) var sourceLine: String?
    /// >8370->837F
    private(set) var statusBlock = [UInt8](repeating: 0, count: 16)
    /// Return addresses, top first
    private(set) var subroutineStack: [UInt16] = []
    /// Bytes, top first
    private(set) var dataStack: [UInt8] = []
    private(set) var registers = [UInt16](repeating: 0, count: 16)
    private(set) var facBytes = [UInt8](repeating: 0, count: 8)
    private(set) var argBytes = [UInt8](repeating: 0, count: 8)

    // MARK: Editable fields (applied while paused, then re-read)

    var gplPC: UInt16 = 0 {
        didSet {
            guard !isRefreshing else { return }
            _ = cpu.setGPLPCIfPaused(gplPC)
            refresh()
        }
    }

    var status: UInt8 = 0 {
        didSet { edit(GPL.status, status) }
    }

    var dataStackPointer: UInt8 = 0 {
        didSet { edit(GPL.dataStackPointer, dataStackPointer) }
    }

    var subroutineStackPointer: UInt8 = 0 {
        didSet { edit(GPL.subroutineStackPointer, subroutineStackPointer) }
    }

    private func edit(_ address: UInt16, _ value: UInt8) {
        guard !isRefreshing else { return }
        cpu.setGPLBytesIfPaused(address, [value])
        refresh()
    }

    /// FAC or ARG set from a decimal number; ignored if it isn't one (the field then shows the old value).
    func setFloat(at address: UInt16, _ text: String) {
        guard let bytes = TISectorDecoder.radix100Bytes(text) else { return }
        cpu.setGPLBytesIfPaused(address, bytes)
        refresh()
    }


    func pause() {
        cpu.pause()
        update(\.isRunning, to: false)
    }

    func resume() {
        cpu.resume()
        update(\.isRunning, to: true)
    }

    func step() {
        cpu.stepGPL()
        update(\.isRunning, to: cpu.isRunning)
    }

    func stepOver() {
        cpu.stepOverGPL()
        update(\.isRunning, to: cpu.isRunning)
    }


    func refresh() {
        var newIsRunning = false
        var newIsAtFetch = false
        var newCanStepOver = false
        var newCurrentAddress: UInt16?
        var newPreviousAddress: UInt16?
        var newCurrent: GPLInstructionDisplay?
        var newPrevious: GPLInstructionDisplay?
        var newSourceLine: String?
        var newStatusBlock = [UInt8](repeating: 0, count: 16)
        var newSubroutineStack: [UInt16] = []
        var newDataStack: [UInt8] = []
        var newRegisters = [UInt16](repeating: 0, count: 16)
        var newFac = [UInt8](repeating: 0, count: 8)
        var newArg = [UInt8](repeating: 0, count: 8)

        let memory = cpu.memory
        cpu.lock.withLock {
            func byte(_ address: UInt16) -> UInt8 { memory.readByte(address, ignoreSideEffects: true) }
            func word(_ address: UInt16) -> UInt16 { memory.readWord(address, ignoreSideEffects: true) }
            let symbols = SymbolTable.currentGPL
            func read(_ address: UInt16) -> UInt8 { memory.gromMemory.getByte(address) }
            func line(_ address: UInt16?) -> GPLInstructionDisplay? {
                guard let address = address,
                      let line = GPLDisassembler.disassemble(from: address, count: 1,
                                                             symbol: { symbols.gplOperand($0, $1, at: $2, read: read) }, read: read).first
                else { return nil }
                return GPLInstructionDisplay(line, location: symbols.gplLocation(address, read: read))
            }

            newIsRunning = cpu.isRunning
            newIsAtFetch = !cpu.isRunning && cpu.pc == GPL.fetchPC
            newCanStepOver = !cpu.isRunning && cpu.isGPLCallAtPC
            newCurrentAddress = cpu.gplInstructionAddress
            newPreviousAddress = newIsAtFetch ? cpu.gplPC : cpu.previousGPLPC
            newCurrent = line(newCurrentAddress)
            newPrevious = line(newPreviousAddress)
            newSourceLine = symbols.hasSource ? newCurrentAddress.flatMap { symbols.sourceLine(at: $0, read: read)?.text } ?? "" : nil

            for i in 0..<16 {
                newStatusBlock[i] = byte(Self.statusBlockStart + UInt16(i))
                newRegisters[i] = word(Self.workspace + UInt16(i * 2))
            }
            for i in 0..<8 {
                newFac[i] = byte(Self.fac + UInt16(i))
                newArg[i] = byte(Self.arg + UInt16(i))
            }

            // Both stacks are pre-incremented: the pointer is the offset in >8300 of the last item pushed
            let substk = newStatusBlock[Int(GPL.subroutineStackPointer - Self.statusBlockStart)]
            var offset = Int(substk)
            while (offset > Int(Self.subroutineStackEmpty) && offset <= 0xfe && newSubroutineStack.count < Self.maxStackEntries) {
                newSubroutineStack.append(word(0x8300 + UInt16(offset & 0xfe)))
                offset -= 2
            }
            let datstk = newStatusBlock[Int(GPL.dataStackPointer - Self.statusBlockStart)]
            offset = Int(datstk)
            while (offset > Int(Self.dataStackEmpty) && newDataStack.count < Self.maxStackEntries) {
                newDataStack.append(byte(0x8300 + UInt16(offset)))
                offset -= 1
            }
        }

        isRefreshing = true
        defer { isRefreshing = false }

        update(\.isRunning, to: newIsRunning)
        update(\.isAtFetch, to: newIsAtFetch)
        update(\.canStepOver, to: newCanStepOver)
        update(\.hasGPLPC, to: newCurrentAddress != nil)
        update(\.gplPC, to: newCurrentAddress ?? 0)
        update(\.currentInstruction, to: newCurrent)
        update(\.previousInstruction, to: newPrevious)
        update(\.sourceLine, to: newSourceLine)
        update(\.statusBlock, to: newStatusBlock)
        update(\.status, to: newStatusBlock[Int(GPL.status - Self.statusBlockStart)])
        update(\.dataStackPointer, to: newStatusBlock[Int(GPL.dataStackPointer - Self.statusBlockStart)])
        update(\.subroutineStackPointer, to: newStatusBlock[Int(GPL.subroutineStackPointer - Self.statusBlockStart)])
        update(\.subroutineStack, to: newSubroutineStack)
        update(\.dataStack, to: newDataStack)
        update(\.registers, to: newRegisters)
        update(\.facBytes, to: newFac)
        update(\.argBytes, to: newArg)
    }
}
