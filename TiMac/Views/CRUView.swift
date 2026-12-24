//
//  CRUView.swift
//  TiMac
//
//  The CRU Explorer window.
//

import SwiftUI

struct CRUView: View {
    @Bindable private var model = AppModel.shared.cruViewModel

    var body: some View {
        ZStack {
            HostingWindowFinder { window in
                if let window = window {
                    AppModel.shared.registerWindow(.cruExplorer, window.windowNumber)
                }
            }

            ExplorerTabs(selection: $model.selectedTab, tabs: CRUTab.allCases, title: \.rawValue) { tab in
                CRUTabContent(model: model, tab: tab)
                    .padding(12)
            }
            .padding(20.0)
            .font(.body.monospaced())
        }
    }
}


private struct CRUTabContent: View {
    let model: CRUViewModel
    let tab: CRUTab

    var body: some View {
        switch tab {
        case .tms9901: CRU9901Tab(snapshot: model.snapshot)
        case .bits: CRUBitsTab(model: model)
        case .log: CRULogTab(model: model)
        }
    }
}


private func onOff(_ value: Bool) -> String { value ? "1" : "0" }

private func writtenText(_ cell: CRUCell) -> String { cell.wasWritten ? onOff(cell.written) : "·" }


private struct CRU9901Tab: View {
    let snapshot: CRUSnapshot

    var body: some View {
        let s = snapshot
        VStack(alignment: .leading, spacing: 14) {
            Grid(alignment: .leading, horizontalSpacing: 16, verticalSpacing: 4) {
                GridRow { Text("Mode:").bold(); Text(s.isTimerMode ? "Clock" : "Interrupt") }
                GridRow { Text("Clock register:").bold(); Text(verbatim: ">\(s.clockRegister.hex())  (\(s.clockRegister))") }
                GridRow { Text("Decrementer:").bold(); Text(verbatim: ">\(s.decrementer.hex())  (\(s.decrementer))") }
                GridRow { Text("Clock read register:").bold(); Text(verbatim: ">\(s.clockReadRegister.hex())  (\(s.clockReadRegister))") }
                GridRow { Text("Timer interrupt:").bold(); Text(s.isTimerInterruptPending ? "Pending" : "—") }
                GridRow { Text("INTREQ:").bold(); Text(s.isInterruptRequested ? "Asserted" : "—") }
            }

            // INT1-INT15: the line a device drives, and whether the mask lets it through
            Grid(alignment: .trailing, horizontalSpacing: 8, verticalSpacing: 4) {
                GridRow {
                    Text("INT").bold()
                    ForEach(1..<16, id: \.self) { Text("\($0)").bold() }
                }
                GridRow {
                    Text("Line")
                    ForEach(1..<16, id: \.self) { Text(onOff((s.interruptLines >> $0) & 1 != 0)) }
                }
                GridRow {
                    Text("Mask")
                    ForEach(1..<16, id: \.self) { Text(onOff((s.interruptMask >> $0) & 1 != 0)) }
                }
            }

            if let joystick = s.geneveJoystick, let chip = s.tms9995 {
                Grid(alignment: .leading, horizontalSpacing: 16, verticalSpacing: 4) {
                    GridRow { Text("Joystick select:").bold(); Text("\(joystick)") }
                    GridRow { Text("Video wait states:").bold(); Text(onOff(s.consoleCell(25).written)) }
                }
                Text("TMS9995").bold()
                TMS9995Rows(chip: chip)
            } else if s.rows.count >= 2 {
                Grid(alignment: .leading, horizontalSpacing: 16, verticalSpacing: 4) {
                    GridRow { Text("Keyboard column:").bold(); Text(Self.columnName(s.keyboardColumn)) }
                    if (s.tms9995 != nil) {     // the TI-99/8
                        GridRow { Text("TI-99/4A mode:").bold(); Text(onOff(s.consoleCell(20).written)) }
                        GridRow { Text("Speech and p-code GROMs:").bold(); Text(onOff(!s.consoleCell(21).written)) }
                    } else {
                        GridRow { Text("Alpha Lock select:").bold(); Text(onOff(!s.consoleCell(21).written)) }
                    }
                    GridRow { Text("CS1 motor:").bold(); Text(onOff(s.consoleCell(22).written)) }
                    if (s.tms9995 == nil) {
                        GridRow { Text("CS2 motor:").bold(); Text(onOff(s.consoleCell(23).written)) }
                    }
                    GridRow { Text("Audio gate:").bold(); Text(onOff(s.consoleCell(24).written)) }
                    GridRow { Text("Cassette out:").bold(); Text(onOff(s.consoleCell(25).written)) }
                    GridRow { Text("Cassette in:").bold(); Text(onOff(s.consoleCell(27).read ?? false)) }
                }
                if let chip = s.tms9995 {
                    Text("TMS9995").bold()
                    TMS9995Rows(chip: chip)
                }
            }
            Text("The Bits tab shows every pin.").foregroundStyle(.secondary)
        }
    }

    static func columnName(_ column: Int) -> String {
        Console.current.isTI998 ? (column >= 14 ? "\(column) (joystick \(column - 13))" : "\(column)")
            : Console.current.hasFortyKeyKeyboard
            ? ((column >= 5 && column <= 6) ? "\(column) (joystick \(column - 4))" : "\(column)")
            : ((column >= 6) ? "\(column) (joystick \(column - 5))" : "\(column)")
    }
}


private struct CRUBitsTab: View {
    let model: CRUViewModel

    var body: some View {
        let isPaused = !model.snapshot.isRunning
        VStack(alignment: .leading, spacing: 6) {
            Text("R: what the CPU reads.  ·: not yet.")
                .foregroundStyle(.secondary)
            Text(isPaused ? "W: last written; click to toggle." : "W: last written.  Pause to toggle.")
                .foregroundStyle(.secondary)
            ScrollView {
                Grid(alignment: .center, horizontalSpacing: 7, verticalSpacing: 2) {
                    GridRow {
                        Text("R12").bold().gridCellAnchor(.leading)
                        Text("")
                        ForEach(0..<16, id: \.self) { Text(String($0, radix: 16, uppercase: true)).bold() }
                    }
                    ForEach(model.snapshot.sections, id: \.title) { section in
                        Text(section.title)
                            .bold()
                            .padding(.top, 8)
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .gridCellUnsizedAxes(.horizontal)
                        ForEach(section.rows) { row in
                            GridRow {
                                Text(verbatim: ">\(row.r12.hex())").gridCellAnchor(.leading)
                                Text("R").foregroundStyle(.secondary)
                                ForEach(row.cells, id: \.bit) { cell in
                                    Text(cell.read.map(onOff) ?? "·")
                                        .help("\(cell.name), R12 >\(cell.r12.hex())")
                                }
                            }
                            GridRow {
                                Text("")
                                Text("W").foregroundStyle(.secondary)
                                ForEach(row.cells, id: \.bit) { cell in
                                    CRUWriteCell(model: model, cell: cell, isPaused: isPaused)
                                }
                            }
                        }
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
            }
        }
    }
}


private struct CRUWriteCell: View {
    let model: CRUViewModel
    let cell: CRUCell
    let isPaused: Bool

    var body: some View {
        if isPaused && cell.isWritable {
            Button(writtenText(cell)) { model.toggle(cell) }
                .buttonStyle(.borderless)
                .help("\(cell.name), R12 >\(cell.r12.hex()): click to write \(onOff(!cell.written))")
        } else {
            Text(writtenText(cell))
                .foregroundStyle(cell.isWritable ? .primary : .secondary)
                .help("\(cell.name), R12 >\(cell.r12.hex())")
        }
    }
}


extension CRULog.Entry: Identifiable {
    var id: Int { sequence }
}


private struct CRULogTab: View {
    @Bindable var model: CRUViewModel

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 12) {
                if model.isRecording {
                    Button("Stop", systemImage: "stop.fill") { model.stopRecording() }
                } else {
                    Button("Record", systemImage: "record.circle") { model.startRecording() }
                }
                Button("Clear") { model.clearLog() }
                Spacer()
                Text(model.logTotal > model.logEntries.count
                     ? "\(model.logEntries.count) of \(model.logTotal)" : "\(model.logEntries.count)")
                    .fixedSize()
                    .foregroundStyle(.secondary)
            }
            HStack(spacing: 12) {
                Toggle("Hide console bits", isOn: $model.hideConsole)
                    .fixedSize()
                    .disabled(model.isRecording)
                Spacer()
                Text("R12 from:")
                HexField(value: $model.fromR12, isEditable: !model.isRecording)
                Text("to:")
                HexField(value: $model.toR12, isEditable: !model.isRecording)
            }
            Table(model.logEntries) {
                TableColumn("#") { Text(verbatim: "\($0.sequence)") }.width(64)
                TableColumn("PC") { Text(verbatim: ">\($0.pc.hex())") }.width(48)
                TableColumn("Op") { Text($0.opcode) }.width(40)
                TableColumn("R12") { Text(verbatim: ">\($0.r12.hex())") }.width(48)
                TableColumn("Bits") { Text(verbatim: "\($0.count)") }.width(38)
                TableColumn("Value") { entry in
                    Text(verbatim: entry.count > 8 ? ">\(entry.bits.hex())" : ">\(UInt8(entry.bits & 0xff).hex())")
                }.width(48)
                TableColumn("") { Text($0.isWrite ? "Write" : "Read") }.width(44)
            }
            .font(.body.monospaced())
        }
    }
}
