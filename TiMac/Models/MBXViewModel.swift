//
//  MBXViewModel.swift
//  TiMac
//
//  The MBX Explorer's state: the MBX's 6809, its SP1000, its I/O and the log of its link with the
//  TI (MBXLinkLog). The Memory tab is a MemoryPoolViewModel on `MBXMemoryPool`. See docs/mbx.md.
//

import Foundation

enum MBXTab: String, CaseIterable, Identifiable {
    case cpu = "CPU"
    case speech = "Speech"
    case io = "I/O"
    case memory = "Memory"
    case log = "Log"

    var id: String { rawValue }
}


/// The 6809's address space: RAM and ROM, >00 for the I/O.
final class MBXMemoryPool: MemoryPool {
    init() {
        super.init(capacity: 0x10000, readOnly: true)
    }

    override func getByte(_ address: UInt16) -> UInt8 {
        TMS9900CPU.shared.synchronized { MBX.shared.board?.peek(address) ?? 0 }
    }
}


/// One 6809 instruction, ready to show.
struct M6809InstructionDisplay: Equatable {
    let text: String

    init(_ line: M6809Disassembler.Line) {
        let bytes = line.bytes.map { $0.hex() }.joined(separator: " ").padding(toLength: 14, withPad: " ", startingAt: 0)
        text = "\(line.address.hex())  \(bytes)  \(line.text)"
    }
}


@MainActor
@Observable
final class MBXViewModel: RefreshableViewModel {
    @ObservationIgnored private let cpu = TMS9900CPU.shared

    static let followingLines = 12
    static let stackBytes = 32

    struct SpeechState: Equatable {
        var control: UInt8 = 0
        var isSynthesizing = false
        var sampleRate = 0
        var timerFlags: UInt8 = 0
        var timer1 = 0
        var timer2 = 0
        var isBusy = false
        var first = [Int](repeating: 0, count: 16)
        var second = [Int](repeating: 0, count: 16)
        var gainStep = 0
        var energy = 0
    }

    struct IOState: Equatable {
        var directionA: UInt8 = 0, outputA: UInt8 = 0, controlA: UInt8 = 0
        var directionB: UInt8 = 0, outputB: UInt8 = 0, controlB: UInt8 = 0
        var channel = 0
        var conversion: UInt8 = 0
        var endOfConversion = false
        var analog = [UInt8](repeating: 0, count: 8)
        /// The interrupt latch set when the TI selects joystick 1
        var attention = false
        var keys = ""
    }

    private(set) var isRunning = false
    private(set) var isPresent = false
    private(set) var hasROM = false
    private(set) var canStepOver = false
    private(set) var registers = M6809CPU.State()
    private(set) var irq = false
    private(set) var firq = false
    private(set) var isPortOpen = false
    /// The joystick the TI selects: 1, 2, 0 for neither, 3 for both
    private(set) var select = 0
    private(set) var selfTestErrors: UInt8 = 0
    private(set) var isSynthesizing = false

    private(set) var previousInstruction: M6809InstructionDisplay?
    private(set) var instructions: [M6809InstructionDisplay] = []
    private(set) var stack: [UInt8] = []

    private(set) var speech = SpeechState()
    private(set) var scope: [Int8] = []
    private(set) var io = IOState()

    private(set) var isRecording = false
    private(set) var logEntries: [MBXLinkLog.Entry] = []
    private(set) var logTotal = 0
    var showsJoysticks = true
    var ignoresIdle = MBXLinkLog.shared.ignoresIdle {
        didSet { MBXLinkLog.shared.ignoresIdle = ignoresIdle }
    }
    @ObservationIgnored let logFinder = TextFinder()

    var selectedTab: MBXTab = .cpu {
        didSet { refresh() }
    }

    var filteredLogEntries: [MBXLinkLog.Entry] {
        showsJoysticks ? logEntries : logEntries.filter { !$0.isJoystick }
    }

    func pause() {
        cpu.pause()
        update(\.isRunning, to: false)
    }

    func resume() {
        cpu.resume()
        update(\.isRunning, to: true)
    }

    func step(over: Bool = false) {
        cpu.stepMBX(over: over)
        update(\.isRunning, to: cpu.isRunning)
    }

    /// Sets a register while paused.
    func set<Value>(_ register: WritableKeyPath<M6809CPU.State, Value>, to value: Value) {
        guard !cpu.isRunning else { return }
        cpu.synchronized { MBX.shared.board?.setRegisters { $0[keyPath: register] = value } }
        refresh()
    }

    func startRecording() {
        MBXLinkLog.shared.start()
        refresh()
    }

    func stopRecording() {
        MBXLinkLog.shared.stop()
        refresh()
    }

    func clearLog() {
        MBXLinkLog.shared.clear()
        refresh()
    }

    func refresh() {
        update(\.isRunning, to: cpu.isRunning)
        update(\.isRecording, to: MBXLinkLog.shared.isRecording)
        update(\.hasROM, to: MBX.hasROM)
        let tab = selectedTab
        cpu.synchronized {
            guard MBX.shared.isAttached, let board = MBX.shared.board else {
                update(\.isPresent, to: false)
                update(\.canStepOver, to: false)
                return
            }
            update(\.isPresent, to: true)
            let state = board.savedState
            update(\.registers, to: state.cpu)
            update(\.irq, to: state.attention)
            update(\.firq, to: board.speech.isInterrupting)
            update(\.isPortOpen, to: board.isPortOpen)
            update(\.select, to: state.select)
            update(\.selfTestErrors, to: board.selfTestErrors)
            update(\.isSynthesizing, to: board.speech.isSynthesizing)
            update(\.canStepOver, to: !cpu.isRunning && board.isCallAtPC)
            board.speech.isScopeOn = (tab == .speech)
            switch tab {
            case .cpu:
                refreshCPU(board, state)
            case .speech:
                refreshSpeech(board.speech)
            case .io:
                refreshIO(board, state)
            case .memory, .log:
                break
            }
        }
        if (tab == .log), MBXLinkLog.shared.total != logTotal {
            let (entries, total) = MBXLinkLog.shared.snapshot()
            update(\.logEntries, to: entries)
            update(\.logTotal, to: total)
        }
    }

    private func refreshCPU(_ board: MBXConsole, _ state: MBXConsole.State) {
        update(\.previousInstruction, to: board.instructionPC.map {
            M6809InstructionDisplay(M6809Disassembler.line(at: $0, read: board.peek))
        })
        update(\.instructions, to: M6809Disassembler.disassemble(from: state.cpu.pc, count: Self.followingLines + 1, read: board.peek)
            .map { M6809InstructionDisplay($0) })
        update(\.stack, to: (0..<Self.stackBytes).map { board.peek(state.cpu.s &+ UInt16($0)) })
    }

    private func refreshSpeech(_ chip: SP1000) {
        let s = chip.s
        update(\.speech, to: SpeechState(
            control: s.control, isSynthesizing: chip.isSynthesizing, sampleRate: Int(chip.sampleRate),
            timerFlags: s.timerFlags, timer1: s.timer1, timer2: s.timer2, isBusy: s.busyClocks > 0,
            first: s.first, second: s.second, gainStep: s.gainStep, energy: chip.energyCode))
        update(\.scope, to: chip.scopeSamples)
    }

    private func refreshIO(_ board: MBXConsole, _ state: MBXConsole.State) {
        let held = MBX.shared.heldKeys
        update(\.io, to: IOState(
            directionA: state.directionA, outputA: state.outputA, controlA: state.controlA,
            directionB: state.directionB, outputB: state.outputB, controlB: state.controlB,
            channel: state.channel, conversion: state.conversion, endOfConversion: state.endOfConversion,
            analog: board.analogInputs, attention: state.attention,
            keys: (0..<64).filter { (held >> $0) & 1 != 0 }.map(MBXLinkLog.keyName).joined(separator: ", ")))
    }
}
