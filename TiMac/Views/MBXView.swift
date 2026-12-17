//
//  MBXView.swift
//  TiMac
//
//  The MBX Explorer window: a strip with the run buttons and the state of the 6809, the link and
//  the speech chip, above CPU, Speech, I/O, Memory and Log tabs. See docs/mbx.md.
//

import SwiftUI

struct MBXView: View {
    @Bindable private var model = AppModel.shared.mbxViewModel
    private let memory = AppModel.shared.mbxMemoryViewModel

    var body: some View {
        ZStack {
            HostingWindowFinder { window in
                if let window = window {
                    AppModel.shared.registerWindow(.mbxExplorer, window.windowNumber)
                }
            }

            Group {
                if (model.isPresent) {
                    VStack(alignment: .leading, spacing: 12) {
                        MBXStatusStrip(model: model)
                        TabView(selection: $model.selectedTab) {
                            ForEach(MBXTab.allCases) { tab in
                                Group {
                                    // Only the tab on screen renders
                                    if (model.selectedTab == tab) {
                                        switch tab {
                                        case .cpu: MBXCPUTab(model: model).padding(12)
                                        case .speech: MBXSpeechTab(model: model).padding(12)
                                        case .io: MBXIOTab(model: model).padding(12)
                                        case .memory: MemoryPoolView(model: memory, id: .mbxExplorer, title: "MBX")
                                            // Its ZStack would center in the tab
                                            .fixedSize(horizontal: false, vertical: true)
                                        case .log: MBXLogTab(model: model).padding(12)
                                        }
                                    } else {
                                        Color.clear
                                    }
                                }
                                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
                                .tabItem { Text(tab.rawValue) }
                                .tag(tab)
                            }
                        }
                        .tabsBelowTitle()
                    }
                } else {
                    VStack(alignment: .leading, spacing: 8) {
                        Text("No MBX").font(.title2)
                        Text(model.hasROM
                             ? "Choose the Milton Bradley MBX for the joystick port in Settings > Emulator."
                             : "Add mbx_MM52664MBX-N_ROM.bin to the ROMs folder (Settings > ROMs).")
                    }
                    .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
                }
            }
            .padding(20.0)
            .font(.body.monospaced())
        }
        // Set here: a value set inside the TabView's pages doesn't reach the menu
        .focusedSceneValue(\.hexEditable, model.isPresent && model.selectedTab == .memory ? memory : nil)
        .focusedSceneValue(\.textFinder, finder)
    }

    private var finder: TextFinder? {
        guard model.isPresent else { return nil }
        switch model.selectedTab {
        case .log: return model.logFinder
        case .memory: return memory.showsDisassembly ? memory.disassemblyFinder : nil
        default: return nil
        }
    }
}


/// Text that is bold when on, so nothing shifts.
private struct MBXFlag: View {
    let label: String
    let isOn: Bool
    let help: String

    var body: some View {
        Text(label)
            .fontWeight(isOn ? .bold : .regular)
            .foregroundStyle(isOn ? .primary : .tertiary)
            .help(help + (isOn ? ": on" : ": off"))
    }
}


private struct MBXValue: View {
    let label: String
    let value: String
    var help = ""

    var body: some View {
        HStack(spacing: 4) {
            Text(label).bold()
            Text(verbatim: value)
        }
        .help(help)
    }
}


private struct MBXStatusStrip: View {
    let model: MBXViewModel

    private static let selections = ["none", "1", "2", "both"]

    var body: some View {
        HStack(spacing: 16) {
            HStack {
                if (model.isRunning) {
                    Button("Pause", systemImage: "pause.fill") { model.pause() }
                } else {
                    Button("Play", systemImage: "play.fill") { model.resume() }
                }
                Button("Step", systemImage: "forward.end.fill") { model.step() }
                    .disabled(model.isRunning)
                    .help("Step: run one 6809 instruction. The TI runs along, up to one instruction ahead")
                Button("Step Over", systemImage: "forward.end.alt.fill") { model.step(over: true) }
                    .disabled(!model.canStepOver)
                    .help("Step Over: run a BSR, JSR or SWI until it returns")
            }
            .labelStyle(.iconOnly)
            .frame(height: 21)   // the play and pause symbols differ by a point
            MBXValue(label: "PC:", value: ">" + model.registers.pc.hex())
            MBXFlag(label: "Port Open", isOn: model.isPortOpen, help: "The joystick port is connected to the TI, not to the keypad")
            MBXValue(label: "TI Selects:", value: Self.selections[model.select & 3].padding(toLength: 4, withPad: " ", startingAt: 0),
                     help: "The joystick the TI selects")
            Text(model.isSynthesizing ? "Synthesis  " : "Recognition").help("What the SP1000 speech chip is set to do")
            Spacer()
            MBXValue(label: "Self-Test:", value: model.selfTestErrors == 0 ? "OK " : ">" + model.selfTestErrors.hex(),
                     help: "The firmware's self-test result at >3879")
        }
    }
}


// MARK: CPU

private struct MBXRegister<Value: FixedWidthInteger & UnsignedInteger>: View {
    let model: MBXViewModel
    let label: String
    let register: WritableKeyPath<M6809CPU.State, Value>

    var body: some View {
        HStack(spacing: 4) {
            Text(label).bold()
            HexField(value: Binding(get: { model.registers[keyPath: register] },
                                    set: { model.set(register, to: $0) }),
                     isEditable: !model.isRunning)
        }
    }
}


private struct MBXCPUTab: View {
    let model: MBXViewModel

    private static let flags = [
        ("E", "Entire: an interrupt stacked all the registers"), ("F", "FIRQ masked"), ("H", "Half carry"), ("I", "IRQ masked"),
        ("N", "Negative"), ("Z", "Zero"), ("V", "Overflow"), ("C", "Carry")
    ]

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(spacing: 14) {
                MBXRegister(model: model, label: "A", register: \.a)
                MBXRegister(model: model, label: "B", register: \.b)
                MBXRegister(model: model, label: "DP", register: \.dp)
                MBXRegister(model: model, label: "CC", register: \.cc)
                HStack(spacing: 4) {
                    ForEach(0..<8, id: \.self) { i in
                        MBXFlag(label: Self.flags[i].0, isOn: (model.registers.cc >> (7 - i)) & 1 != 0, help: Self.flags[i].1)
                    }
                }
                Spacer()
                MBXFlag(label: "IRQ", isOn: model.irq, help: "Interrupt from the TI selecting joystick 1")
                MBXFlag(label: "FIRQ", isOn: model.firq, help: "Interrupt from the SP1000's timers")
                MBXFlag(label: "WAIT", isOn: model.registers.isWaiting || model.registers.isSyncing,
                        help: "Stopped by CWAI or SYNC until an interrupt")
            }
            HStack(spacing: 14) {
                MBXRegister(model: model, label: "X", register: \.x)
                MBXRegister(model: model, label: "Y", register: \.y)
                MBXRegister(model: model, label: "U", register: \.u)
                MBXRegister(model: model, label: "S", register: \.s)
                MBXRegister(model: model, label: "PC", register: \.pc)
            }
            VStack(alignment: .leading, spacing: 2) {
                line(model.previousInstruction).foregroundStyle(.secondary)
                    .help("The instruction that ran last")
                ForEach(0...MBXViewModel.followingLines, id: \.self) { i in
                    line(i < model.instructions.count ? model.instructions[i] : nil).bold(i == 0)
                }
            }
            Text("Stack, top first:").bold()
            VStack(alignment: .leading, spacing: 2) {
                ForEach(0..<(MBXViewModel.stackBytes / 16), id: \.self) { row in
                    Text(verbatim: stackText(row))
                }
            }
            .textSelection(.enabled)
        }
    }

    private func line(_ line: M6809InstructionDisplay?) -> some View {
        Text(verbatim: line?.text ?? " ").textSelection(.enabled)
    }

    private func stackText(_ row: Int) -> String {
        let bytes = model.stack.dropFirst(row * 16).prefix(16).map { $0.hex() }.joined(separator: " ")
        return ">" + (model.registers.s &+ UInt16(row * 16)).hex() + ":  " + bytes
    }
}


// MARK: Speech

private struct MBXSpeechTab: View {
    let model: MBXViewModel

    private static let synthesis = (1...10).reversed().map { "K\($0)" } + ["Type", "Ampl", "T1", "T2", "SR", "–"]
    private static let recognition = (1...8).map { "KR\($0)" } + ["Energy", "T1", "T2", "SR", "–", "–", "–", "–"]

    var body: some View {
        let s = model.speech
        VStack(alignment: .leading, spacing: 12) {
            HStack(spacing: 16) {
                MBXValue(label: "Control:", value: ">" + s.control.hex())
                MBXFlag(label: "Synthesis", isOn: s.isSynthesizing, help: "Speaking rather than listening")
                MBXFlag(label: "T1 On", isOn: (s.control & 0x20) != 0, help: "Timer 1 interrupts")
                MBXFlag(label: "T2 On", isOn: (s.control & 0x10) != 0, help: "Timer 2 interrupts")
                MBXFlag(label: "T1 Done", isOn: (s.timerFlags & 0x20) != 0, help: "Timer 1 ran out")
                MBXFlag(label: "T2 Done", isOn: (s.timerFlags & 0x10) != 0, help: "Timer 2 ran out")
                MBXFlag(label: "Busy", isOn: s.isBusy, help: "The processor interface is busy")
            }
            HStack(spacing: 16) {
                MBXValue(label: "Rate:", value: "\(s.sampleRate) Hz")
                MBXValue(label: "Timer 1:", value: "\(s.timer1)".padding(toLength: 4, withPad: " ", startingAt: 0))
                MBXValue(label: "Timer 2:", value: "\(s.timer2)".padding(toLength: 4, withPad: " ", startingAt: 0))
                MBXValue(label: "Gain:", value: "step \(s.gainStep)", help: "The microphone's automatic gain, 0 to 7 in steps of 6 dB")
                MBXValue(label: "Energy:", value: "\(s.energy)", help: "The microphone's level, 0 to 63")
            }
            Text("Parameters, in use above, next below (9 bits):").bold()
            Grid(alignment: .trailing, horizontalSpacing: 10, verticalSpacing: 4) {
                ForEach(0..<2, id: \.self) { half in
                    GridRow {
                        ForEach(0..<8, id: \.self) { i in
                            Text((s.isSynthesizing ? Self.synthesis : Self.recognition)[half * 8 + i]).foregroundStyle(.secondary)
                        }
                    }
                    ForEach([s.first, s.second], id: \.self) { values in
                        GridRow {
                            ForEach(0..<8, id: \.self) { i in
                                Text(verbatim: String(format: ">%03X", values[half * 8 + i] & 0x1ff))
                            }
                        }
                    }
                }
            }
            Text(verbatim: "\(s.isSynthesizing ? "Output" : "Microphone"), the last \(SP1000.scopeSize) samples:").bold()
            ScopeTrace(samples: model.scope, fullScale: 127, floor: -128, height: 160)
        }
    }
}


// MARK: I/O

private struct MBXIOTab: View {
    let model: MBXViewModel

    private static let channels = ["Right Y", "Right X", "Right Knob", "Right Buttons", "Left Y", "Left X", "Left Knob", "Left Buttons"]

    var body: some View {
        let io = model.io
        VStack(alignment: .leading, spacing: 16) {
            Text("68A21 PIA (>A600):").bold()
            Grid(alignment: .leading, horizontalSpacing: 20, verticalSpacing: 4) {
                GridRow {
                    ForEach(["Port", "Direction", "Output", "Control"], id: \.self) { Text($0).foregroundStyle(.secondary) }
                }
                GridRow {
                    Text("A")
                    ForEach([io.directionA, io.outputA, io.controlA].indices, id: \.self) { i in
                        Text(verbatim: ">" + [io.directionA, io.outputA, io.controlA][i].hex())
                    }
                }
                GridRow {
                    Text("B")
                    ForEach([io.directionB, io.outputB, io.controlB].indices, id: \.self) { i in
                        Text(verbatim: ">" + [io.directionB, io.outputB, io.controlB][i].hex())
                    }
                }
            }
            HStack(spacing: 16) {
                Text("From the TI:").bold()
                MBXFlag(label: "Joystick 1", isOn: (model.select & 1) != 0, help: "Select line for joystick 1 (PA6), low when on")
                MBXFlag(label: "Joystick 2", isOn: (model.select & 2) != 0, help: "Select line for joystick 2 (PA7), low when on")
                MBXFlag(label: "Interrupt", isOn: io.attention, help: "Latched when the TI selects joystick 1 while the port is closed")
            }
            HStack(spacing: 16) {
                Text("To the TI:").bold()
                ForEach(0..<4, id: \.self) { i in
                    MBXFlag(label: ["Fire", "Left", "Right", "Down"][i],
                            isOn: model.isPortOpen && ((io.outputB | ~io.directionB) >> i) & 1 == 0,
                            help: "PB\(i), low when on, only while the port is open")
                }
            }
            Text("ADC0809 (>8000):").bold()
            Grid(alignment: .leading, horizontalSpacing: 20, verticalSpacing: 4) {
                GridRow {
                    ForEach(["Channel", "Input", "Now"], id: \.self) { Text($0).foregroundStyle(.secondary) }
                }
                ForEach(0..<8, id: \.self) { i in
                    GridRow {
                        Text("\(i)")
                        Text(Self.channels[i])
                        Text(verbatim: ">" + io.analog[i].hex())
                    }
                    .bold(i == io.channel)
                }
            }
            HStack(spacing: 16) {
                MBXValue(label: "Last conversion:", value: "channel \(io.channel), >" + io.conversion.hex())
                MBXFlag(label: "Done", isOn: io.endOfConversion, help: "End of conversion, cleared when the 6809 reads port A")
            }
            MBXValue(label: "Keypad keys held:", value: io.keys.isEmpty ? "none" : io.keys)
        }
    }
}


// MARK: Log

private struct MBXLogTab: View {
    @Bindable var model: MBXViewModel

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 12) {
                if (model.isRecording) {
                    Button("Stop", systemImage: "stop.fill") { model.stopRecording() }
                } else {
                    Button("Record", systemImage: "record.circle") { model.startRecording() }
                }
                Button("Clear") { model.clearLog() }
                Toggle("Joystick Reports", isOn: $model.showsJoysticks)
                    .help("The MBX sends one on every poll, up to 60 a second")
                Toggle("Ignore Idle Reports", isOn: $model.ignoresIdle)
                    .help("Don't record keypad and joystick reports with no key or button held, the stick centered and the knob not moved")
                Spacer()
                Text(model.logTotal > model.logEntries.count
                     ? "\(model.logEntries.count) of \(model.logTotal)" : "\(model.logEntries.count)")
                    .fixedSize()
                    .foregroundStyle(.secondary)
            }
            Table(model.filteredLogEntries, selection: model.logFinder.selection(Int.self)) {
                TableColumn("#") { Text(verbatim: "\($0.sequence)") }.width(48)
                TableColumn("ms") { Text(verbatim: String(format: "%.1f", $0.time)) }.width(72)
                TableColumn("Direction") { Text($0.direction.rawValue) }.width(88)
                TableColumn("Message") { Text($0.text).help($0.text) }.width(min: 200, ideal: 300)
                TableColumn("Raw") { Text(verbatim: $0.raw).help($0.raw) }
            }
            .font(.body.monospaced())
            .textFind(model.logFinder) { [model] in
                model.filteredLogEntries.map { (AnyHashable($0.sequence), "\($0.direction.rawValue) \($0.text) \($0.raw)") }
            }
        }
    }
}
