//
//  TMS9900ViewModel.swift
//  TiMac
//
//  Created by Mike Riccio on 2/3/24.
//

import Foundation

/// Display-ready strings for a decoded instruction. Built once per refresh under the
/// CPU lock so the view only compares and renders strings.
struct InstructionDisplay: Equatable {
    let address: String
    let words: String
    let description: String
    /// LOOP+4: where it is in the program loaded
    let location: String?

    init(_ instruction: TMS9900Instruction) {
        address = instruction.address.hex()
        words = instruction.wordsAsString.padding(toLength: 14, withPad: " ", startingAt: 0)
        description = instruction.symbolicDescription
        location = SymbolTable.current.location(instruction.address)
    }
}


@MainActor
@Observable
final class TMS9900ViewModel: RefreshableViewModel {
    @ObservationIgnored private let cpu = TMS9900CPU.shared

    /// True while `refresh()` is writing values read from the CPU. The editable
    /// properties below only forward user edits to the CPU when this is false.
    @ObservationIgnored private var isRefreshing = false

    private(set) var isRunning: Bool = false
    private(set) var isIdling: Bool = false
    /// Paused at a BL, BLWP or XOP
    private(set) var canStepOver: Bool = false
    private(set) var pc: UInt16 = 0
    private(set) var currentInstruction: InstructionDisplay?
    private(set) var previousInstruction: InstructionDisplay?
    /// The current instruction's line in the listing loaded: empty for none, nil without a listing
    private(set) var sourceLine: String?
    private(set) var registers: [UInt16] = [UInt16](repeating: 0, count: 16)
    /// The Geneve's CPU has a decrementer and interrupt latches of its own
    private(set) var tms9995: TMS9995Display?
    /// Sizes the window, which mustn't depend on values that change all the time
    private(set) var hasTMS9995 = TMS9900CPU.shared.tms9995 != nil

    // MARK: Editable fields
    // User edits are applied to the CPU (which only honours them while paused) and
    // then re-read, so the field always shows the value that actually took effect.

    var wp: UInt16 = 0 {
        didSet {
            guard !isRefreshing else { return }
            _ = cpu.setWPifPaused(wp)
            refresh()
        }
    }

    var st: UInt16 = 0 {
        didSet {
            guard !isRefreshing else { return }
            _ = cpu.setSTifPaused(st)
            refresh()
        }
    }

    var instrPC: UInt16 = 0 {
        didSet {
            guard !isRefreshing else { return }
            _ = cpu.setPCifPaused(instrPC)
            refresh()
        }
    }

    var vdpAddress: UInt16 = 0 {
        didSet {
            guard !isRefreshing else { return }
            _ = cpu.setVDPAddressIfPaused(vdpAddress)
            refresh()
        }
    }

    var gromAddress: UInt16 = 0 {
        didSet {
            guard !isRefreshing else { return }
            _ = cpu.setGromAddressIfPaused(gromAddress)
            refresh()
        }
    }

    // The cycle counter works running or paused
    var isCountingCycles = false { didSet { setCycleCounter() } }
    var cycleStart: UInt16 = 0 { didSet { setCycleCounter() } }
    var cycleEnd: UInt16 = 0 { didSet { setCycleCounter() } }
    private(set) var cycleResults = CycleCounter.Results()

    private func setCycleCounter() {
        guard !isRefreshing else { return }
        cpu.lock.withLock { CycleCounter.shared.set(isOn: isCountingCycles, start: cycleStart, end: cycleEnd) }
        refresh()
    }

    /// Records what each instruction changes, for Step Back
    var isRecordingUndo = false {
        didSet {
            guard !isRefreshing else { return }
            cpu.lock.withLock { UndoLog.shared.set(isOn: isRecordingUndo) }
            stepBackNote = nil
            refresh()
        }
    }
    private(set) var canStepBack = false
    /// Why the last Step Back stopped, or what it left; until the CPU moves on
    private(set) var stepBackNote: String?

    func stepBack() {
        let result = cpu.stepBack()
        stepBackNote = result.note
        refresh()
    }

    private(set) var debugLog: [String] = []

    func clearDebugLog() {
        DebugOpcodes.shared.clear()
        refresh()
    }

    func clearCycleCounter() {
        cpu.lock.withLock { CycleCounter.shared.clear() }
        refresh()
    }

    var debugInstructions: Bool = SettingsModel.getDebugInstructions() {
        didSet {
            guard !isRefreshing else { return }
            cpu.debugInstructions = debugInstructions
        }
    }


    func pause() {
        cpu.pause()
        update(\.isRunning, to: false)
    }

    func resume() {
        stepBackNote = nil
        cpu.resume()
        update(\.isRunning, to: true)
    }

    func step() {
        stepBackNote = nil
        cpu.step()
    }

    func stepOver() {
        stepBackNote = nil
        cpu.stepOver()
        update(\.isRunning, to: cpu.isRunning)
    }

    func reset() {
        cpu.reset()
    }

    func loadInterrupt() {
        cpu.loadInterrupt()
    }


    func refresh() {
        // Take one snapshot under the CPU lock, then publish outside it.
        var newIsRunning = false
        var newIsIdling = false
        var newCanStepOver = false
        var newPc: UInt16 = 0
        var newWp: UInt16 = 0
        var newSt: UInt16 = 0
        var newInstrPC: UInt16 = 0
        var newCurrent: InstructionDisplay?
        var newPrevious: InstructionDisplay?
        var newSourceLine: String?
        var newDebug = false
        var newRegisters = [UInt16](repeating: 0, count: 16)
        var newVdpAddress: UInt16 = 0
        var newGromAddress: UInt16 = 0
        var newTMS9995: TMS9995Display?
        var newUndo = (isOn: false, canStepBack: false)
        var newCycles = (isOn: false, start: UInt16(0), end: UInt16(0), results: CycleCounter.Results())

        cpu.lock.withLock {
            newIsRunning = cpu.isRunning
            newIsIdling = cpu.isIdling
            newCanStepOver = !cpu.isRunning && cpu.isCallAtPC
            newPc = cpu.pc
            newWp = cpu.wp
            newSt = cpu.st.getRawBits()
            newInstrPC = cpu.instrPC
            newCurrent = cpu.currentInstruction.map { InstructionDisplay($0) }
            newPrevious = cpu.previousInstruction.map { InstructionDisplay($0) }
            let symbols = SymbolTable.current
            newSourceLine = symbols.hasSource ? symbols.sourceLine(at: newInstrPC) { cpu.memory.readByte($0, ignoreSideEffects: true) }?.text ?? "" : nil
            newDebug = cpu.debugInstructions
            for register in 0..<16 {
                newRegisters[register] = cpu.readRegister(UInt(register), instruction: nil, ignoreSideEffects: true)
            }
            newVdpAddress = VDP.current.address
            newGromAddress = cpu.memory.gromCounter
            newTMS9995 = cpu.tms9995.map(TMS9995Display.init)
            newUndo = (UndoLog.shared.isOn, !cpu.isRunning && UndoLog.shared.count > 0)
            let counter = CycleCounter.shared
            newCycles = (counter.isOn, counter.start, counter.end, counter.results)
        }

        isRefreshing = true
        defer { isRefreshing = false }

        update(\.isRunning, to: newIsRunning)
        update(\.isIdling, to: newIsIdling)
        update(\.canStepOver, to: newCanStepOver)
        update(\.pc, to: newPc)
        update(\.wp, to: newWp)
        update(\.st, to: newSt)
        update(\.instrPC, to: newInstrPC)
        update(\.currentInstruction, to: newCurrent)
        update(\.previousInstruction, to: newPrevious)
        update(\.sourceLine, to: newSourceLine)
        update(\.debugInstructions, to: newDebug)
        update(\.registers, to: newRegisters)
        update(\.vdpAddress, to: newVdpAddress)
        update(\.gromAddress, to: newGromAddress)
        update(\.tms9995, to: newTMS9995)
        update(\.hasTMS9995, to: newTMS9995 != nil)
        update(\.isRecordingUndo, to: newUndo.isOn)
        update(\.canStepBack, to: newUndo.canStepBack)
        update(\.isCountingCycles, to: newCycles.isOn)
        update(\.cycleStart, to: newCycles.start)
        update(\.cycleEnd, to: newCycles.end)
        update(\.cycleResults, to: newCycles.results)
        update(\.debugLog, to: DebugOpcodes.shared.log)
    }
}
