//
//  TMS9900View.swift
//  TiMac
//
//  Created by Mike Riccio on 1/22/24.
//

import SwiftUI

struct TMS9900View: View {
    private let model = AppModel.shared.cpuViewModel

    // Each part is a view of its own that reads only its own model values. In one body, every
    // 20 Hz refresh re-rendered the whole window, updating its buttons, checkbox and fields too.
    var body: some View {
        ZStack {
            HostingWindowFinder { window in
                if let window = window {
                    AppModel.shared.registerWindow(.cpuExplorer, window.windowNumber)
                }
            }

            HStack(alignment: .top) {
                VStack(alignment: .leading) {
                    HStack {
                        Text("ST:").bold()
                        CPUHexField(model: model, value: \.st)
                        Spacer().frame(width: 10)
                        CPUStatusBits(model: model)
                    }

                    Spacer().frame(height: 20)

                    HStack {
                        Text("PC:").bold()
                        CPUHexField(model: model, value: \.instrPC)
                        TMS9900RunButtons(model: model)

                        Spacer()

                        TMS9900IdleLight(model: model)

                        TMS9900ResetButtons(model: model)
                    }

                    TMS9900Instructions(model: model)

                    Spacer().frame(height: 20)

                    HStack {
                        Text("WP:").bold()
                        CPUHexField(model: model, value: \.wp)
                        Spacer()
                        if SettingsModel.isDebugEnabled {
                            TMS9900DebugToggle(model: model)
                        }
                    }

                    TMS9900Registers(model: model)

                    Spacer().frame(height: 20)

                    HStack {
                        Text("VDP Address:").bold()
                        CPUHexField(model: model, value: \.vdpAddress)
                        Spacer()
                    }

                    Spacer().frame(height: 20)

                    HStack {
                        Text("GROM Address:").bold()
                        CPUHexField(model: model, value: \.gromAddress)
                        Spacer()
                    }

                    CPUTMS9995(model: model)
                    Spacer().frame(height: 20)

                    TMS9900CycleCounter(model: model)
                    TMS9900StepBack(model: model)

                    TMS9900DebugLog(model: model)
                }

                Spacer()
            }
            .padding(20.0)
            .font(.body.monospaced())
        }
        .padding(20.0)
    }
}


/// One of the model's hex values, editable while paused.
private struct CPUHexField: View {
    let model: TMS9900ViewModel
    let value: ReferenceWritableKeyPath<TMS9900ViewModel, UInt16>

    var body: some View {
        HexField(value: Binding(get: { model[keyPath: value] }, set: { model[keyPath: value] = $0 }),
                 isEditable: !model.isRunning)
    }
}


private struct CPUTMS9995: View {
    let model: TMS9900ViewModel

    var body: some View {
        if let chip = model.tms9995 {
            Spacer().frame(height: 20)
            TMS9995Rows(chip: chip)
        }
    }
}


/// The Geneve's decrementer and interrupts, also in the CRU Explorer
struct TMS9995Rows: View {
    let chip: TMS9995Display

    var body: some View {
        Grid(alignment: .leading, horizontalSpacing: 16, verticalSpacing: 4) {
            ForEach(chip.rows, id: \.name) { row in
                GridRow { Text(row.name).bold(); Text(row.value) }
            }
        }
        .fixedSize()
    }
}


/// Counts cycles between two addresses, running or stepped.
private struct TMS9900CycleCounter: View {
    @Bindable var model: TMS9900ViewModel

    var body: some View {
        let results = model.cycleResults
        HStack {
            Toggle("Count Cycles", isOn: $model.isCountingCycles)
                .help("Count CPU cycles from the first address until the second is reached")
            Text("From:").bold()
            HexField(value: $model.cycleStart, isEditable: true)
            Text("To:").bold()
            HexField(value: $model.cycleEnd, isEditable: true)
            Button("Clear") { model.clearCycleCounter() }
                .disabled(results.count == 0)
            Spacer()
        }
        Text(verbatim: "Last \(results.last)  Min \(results.minimum)  Max \(results.maximum)  Average \(results.average)  Count \(results.count)")
            .foregroundColor(model.isCountingCycles ? .primary : .secondary)
    }
}


/// Records what the CPU does, so Step Back can undo it.
private struct TMS9900StepBack: View {
    @Bindable var model: TMS9900ViewModel

    var body: some View {
        HStack {
            Toggle("Record for Step Back", isOn: $model.isRecordingUndo)
                .notOnGeneve()
                .help("Keep what the last million instructions changed. Sound, speech, disks, the timer and the screen's timing aren't undone.")
            Text(verbatim: model.stepBackNote ?? "")
                .foregroundColor(.secondary)
                .lineLimit(1)
                .truncationMode(.middle)
                .help(model.stepBackNote ?? "")
            Spacer()
        }
    }
}


/// What the program printed with Classic99's c99_dbg, while Settings > Emulator has the opcodes on.
private struct TMS9900DebugLog: View {
    let model: TMS9900ViewModel
    @AppStorage(DebugOpcodes.enabledKey) private var isOn = false
    @State private var isShowingLog = false

    var body: some View {
        if (isOn) {
            HStack {
                Text("Debug Log:").bold()
                Text(verbatim: model.debugLog.last ?? "").lineLimit(1)
                Spacer()
                Button("Show") { isShowingLog = true }
                    .disabled(model.debugLog.isEmpty)
                    .popover(isPresented: $isShowingLog) {
                        ScrollView {
                            Text(verbatim: model.debugLog.joined(separator: "\n"))
                                .font(.body.monospaced())
                                .textSelection(.enabled)
                                .frame(maxWidth: .infinity, alignment: .leading)
                                .padding()
                        }
                        .defaultScrollAnchor(.bottom)
                        .frame(width: 480, height: 300)
                    }
                Button("Clear") { model.clearDebugLog() }
                    .disabled(model.debugLog.isEmpty)
            }
        }
    }
}


private struct CPUStatusBits: View {
    let model: TMS9900ViewModel

    var body: some View {
        TMS9900StatusView(st: model.st)
    }
}


private struct TMS9900RunButtons: View {
    let model: TMS9900ViewModel

    var body: some View {
        if (model.isRunning) {
            Button {
                model.pause()
            } label: { RunButtonLabel(isPause: true) }
            .labelStyle(.iconOnly)
        }
        else {
            Button {
                model.resume()
            } label: { RunButtonLabel(isPause: false) }
            .labelStyle(.iconOnly)
        }
        Button("Step Back", systemImage: "backward.end.fill") {
            model.stepBack()
        }
        .disabled(!model.canStepBack)
        .labelStyle(.iconOnly)
        .help("Step Back: undo the last instruction (turn on Record for Step Back first)")
        Button("Step", systemImage: "forward.end.fill") {
            model.step();
        }
        .disabled(model.isRunning)
        .labelStyle(.iconOnly)
        Button("Step Over", systemImage: "forward.end.alt.fill") {
            model.stepOver()
        }
        .disabled(model.isRunning || !model.canStepOver)
        .labelStyle(.iconOnly)
        .help("Step Over: run a BL, BLWP or XOP until it returns")
    }
}


private struct TMS9900IdleLight: View {
    let model: TMS9900ViewModel

    var body: some View {
        HStack(spacing: 0.0) {
            Text("Idle").bold()
            Image(systemName: model.isIdling ? "circle.fill": "circle")
                .foregroundColor(model.isIdling ? .green : .primary)
        }
    }
}


/// The previous and current instructions.
private struct TMS9900Instructions: View {
    let model: TMS9900ViewModel

    var body: some View {
        HStack {
            if let previousInstruction = model.previousInstruction {
                Text(verbatim: previousInstruction.address).bold()
                Text(verbatim: previousInstruction.words)
                Text(verbatim: previousInstruction.description)
                InstructionLocation(location: previousInstruction.location)
            }
            else {
                Text(" ")
                Spacer()
            }
        }
        .foregroundColor(.gray)

        HStack {
            Text(model.instrPC.hex()).bold()
            if let currentInstruction = model.currentInstruction {
                Text(verbatim: currentInstruction.words).foregroundColor(.gray)
                Text(verbatim: currentInstruction.description)
                InstructionLocation(location: currentInstruction.location)
            }
            else {
                Spacer()
            }
        }

        InstructionSource(line: model.sourceLine)
    }
}


/// The instruction's own label (LOOP+4), at the right
struct InstructionLocation: View {
    let location: String?

    var body: some View {
        Spacer()
        Text(verbatim: location ?? "")
            .foregroundColor(.gray)
            .lineLimit(1)
    }
}


/// The current instruction's line in the listing, a row that stays while one is loaded
struct InstructionSource: View {
    let line: String?

    var body: some View {
        if let line = line {
            ListingScroller {
                Text(verbatim: line.isEmpty ? " " : line)
                    .foregroundStyle(.secondary)
            }
            // Back to its start at each instruction, and as tall with the scroll bar as without
            .id(line)
            .frame(height: 34, alignment: .top)
        }
    }
}


private struct TMS9900DebugToggle: View {
    @Bindable var model: TMS9900ViewModel

    var body: some View {
        Toggle(isOn: $model.debugInstructions) {
            Text("Debug Output")
        }
        .toggleStyle(.checkbox)
    }
}


private struct TMS9900Registers: View {
    let model: TMS9900ViewModel

    var body: some View {
        ForEach((0...3), id: \.self) { row in
            HStack {
                ForEach((0...3), id: \.self) { col in
                    let reg = row + (col * 4)
                    Text(String(format: "R%02d:", reg)).bold()
                    Text(model.registers[reg].hex())
                    Spacer().frame(width: 36)
                }
                Spacer()
            }
        }
    }
}


/// Reset and Load Interrupt buttons with their confirmation alerts. Kept in their own
/// view that reads no model state, so the 20 Hz explorer refresh never re-evaluates
/// the alerts while one is on screen (which made its buttons unresponsive).
struct TMS9900ResetButtons: View {
    let model: TMS9900ViewModel
    @State private var showingResetAlert = false
    @State private var showingLoadInterruptAlert = false

    var body: some View {
        Button("Reset") {
            showingResetAlert = true
        }
        .alert("Are you sure you want to reset the CPU?", isPresented: $showingResetAlert) {
            Button("Yes", role: .destructive) {
                model.reset()
            }
            Button("No", role: .cancel) { }
        } message: {
            Text("This action cannot be undone")
        }

        Button("Load Int") {
            showingLoadInterruptAlert = true
        }
        .alert("Are you sure you want to issue a Load Interrupt?", isPresented: $showingLoadInterruptAlert) {
            Button("Yes", role: .destructive) {
                model.loadInterrupt()
            }
            Button("No", role: .cancel) { }
        } message: {
            Text("This action cannot be undone")
        }
    }
}


/// Status word indicators. Takes the raw status bits by value so it only re-renders
/// when the status word itself changes.
struct TMS9900StatusView: View {
    let st: UInt16

    var body: some View {
        HStack {
            TMS9900StatusBitView(st: st, label: "L>", bit: .L)
            TMS9900StatusBitView(st: st, label: "A>", bit: .A)
            TMS9900StatusBitView(st: st, label: "=", bit: .EQ)
            TMS9900StatusBitView(st: st, label: "C", bit: .C)
            TMS9900StatusBitView(st: st, label: "O", bit: .OV)
            TMS9900StatusBitView(st: st, label: "P", bit: .OP)
            TMS9900StatusBitView(st: st, label: "X", bit: .X)
            Text("IntMask:")
                .bold()
            Text("\(String(describing: (st & TMS9900StatusBit.INT.rawValue)))")
        }
    }
}


struct TMS9900StatusBitView: View {
    let st: UInt16
    let label: String
    let bit: TMS9900StatusBit

    private var isSet: Bool { (st & bit.rawValue) != 0 }

    var body: some View {
        HStack(spacing: 0.0) {
            Text(label)
                .bold()
            Image(systemName: isSet ? "circle.fill" : "circle")
                .foregroundColor(isSet ? .green : .primary)
        }
    }
}


#Preview {
    TMS9900View()
}
