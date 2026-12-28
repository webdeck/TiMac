//
//  SerialExplorerView.swift
//  TiMac
//
//  The Serial Explorer window: a port picker and its connection above Log, Terminal,
//  Registers and Printer tabs.
//

import SwiftUI

struct SerialExplorerView: View {
    @Bindable private var model = AppModel.shared.serialViewModel

    var body: some View {
        ZStack {
            HostingWindowFinder { window in
                if let window = window {
                    AppModel.shared.registerWindow(.serialExplorer, window.windowNumber)
                }
            }
            VStack(alignment: .leading, spacing: 12) {
                HStack {
                    Picker("Port", selection: $model.selectedPort) {
                        ForEach(SerialPorts.all, id: \.index) { port in
                            Text(port.name + model.portNotes[port.index]).tag(port.index)
                        }
                    }
                    .fixedSize()
                    Spacer()
                    if (!model.lineSettings.isEmpty) {
                        Text(model.lineSettings).monospacedDigit().foregroundStyle(.secondary)
                    }
                }
                SerialConnectionEditor(model: model)
                ExplorerTabs(selection: $model.selectedTab, tabs: SerialTab.allCases, title: \.rawValue) { tab in
                    Group {
                        switch tab {
                        case .log: SerialLogTab(model: model)
                        case .terminal: SerialTerminalTab(model: model)
                        case .registers: SerialRegistersTab(model: model)
                        case .printer: SerialPrinterTab(model: model)
                        }
                    }
                    .padding(12)
                }
            }
            .padding()
        }
    }
}

/// The port's connection: what it is now, and the fields to change it.
private struct SerialConnectionEditor: View {
    @Bindable var model: SerialViewModel

    var body: some View {
        GroupBox {
            VStack(alignment: .leading, spacing: 8) {
                HStack(alignment: .firstTextBaseline) {
                    Text(model.connectionSummary).bold()
                    Spacer()
                    Text(model.pendingInput > 0 ? "\(model.pendingInput) bytes waiting for the TI" : "")
                        .monospacedDigit().foregroundStyle(.secondary)
                }
                Text(model.error ?? model.status)
                    .foregroundStyle(model.error == nil ? Color.secondary : Color.red)
                    .lineLimit(1)
                    .truncationMode(.middle)
                Divider()
                HStack {
                    Picker("Connect to", selection: $model.draft.kind) {
                        ForEach(SerialConnectionKind.allCases) { kind in
                            Text(kind.title).tag(kind)
                        }
                    }
                    .fixedSize()
                    Spacer()
                    Button("Disconnect") { model.disconnect() }
                    Button("Connect") { model.connect() }
                        .keyboardShortcut(.defaultAction)
                        .disabled(model.draft.kind == .none)
                }
                fields
            }
            .padding(4)
        }
    }

    private func name(_ path: String?) -> String {
        path.map { ($0 as NSString).lastPathComponent } ?? "none"
    }

    @ViewBuilder private var fields: some View {
        switch model.draft.kind {
        case .none, .loopback:
            EmptyView()
        case .file:
            HStack {
                Text("Output: \(name(model.draft.outputPath))")
                Button("Choose…") { model.chooseOutputFile() }
                Button("None") { model.draft.outputBookmark = nil; model.draft.outputPath = nil }
                Toggle("Append", isOn: $model.draft.append)
            }
            HStack {
                Text("Input: \(name(model.draft.inputPath))")
                Button("Choose…") { model.chooseInputFile() }
                Button("None") { model.draft.inputBookmark = nil; model.draft.inputPath = nil }
                Text("read once, when connected").foregroundStyle(.secondary)
            }
        case .pipe:
            HStack {
                Text("Output pipe: \(name(model.draft.outputPath))")
                Button("Choose…") { model.choosePipe(output: true) }
                Button("None") { model.draft.outputBookmark = nil; model.draft.outputPath = nil }
            }
            HStack {
                Text("Input pipe: \(name(model.draft.inputPath))")
                Button("Choose…") { model.choosePipe(output: false) }
                Button("None") { model.draft.inputBookmark = nil; model.draft.inputPath = nil }
            }
        case .device:
            Picker("Device", selection: Binding(get: { model.draft.devicePath ?? "" }, set: { model.draft.devicePath = $0 })) {
                Text("Choose…").tag("")
                ForEach(model.devices, id: \.self) { Text($0).tag($0) }
            }
            .fixedSize()
            .onAppear { model.refreshDevices() }
            Toggle("Hardware handshake", isOn: Binding(get: { model.draft.handshake == true }, set: { model.draft.handshake = $0 }))
                .help("The device's CTS tells the TI when it may send. Leave off for 3-wire cables.")
        case .tcpConnect:
            HStack {
                TextField("Host", text: Binding(get: { model.draft.host ?? "" }, set: { model.draft.host = $0 }))
                    .frame(width: 200)
                TextField("Port", value: $model.draft.port, format: .number.grouping(.never))
                    .frame(width: 70)
            }
        case .tcpListen:
            TextField("Port", value: $model.draft.port, format: .number.grouping(.never))
                .frame(width: 70)
        case .nullModem:
            Picker("Other port", selection: Binding(get: { model.draft.peer ?? -1 }, set: { model.draft.peer = $0 })) {
                Text("Choose…").tag(-1)
                ForEach(SerialPorts.all.filter { $0.index != model.selectedPort && $0.isParallel == model.port.isParallel }, id: \.index) {
                    Text($0.name + model.portNotes[$0.index]).tag($0.index)
                }
            }
            .fixedSize()
        case .printer:
            HStack {
                Picker("Print to", selection: Binding(get: { model.draft.printerName ?? "" }, set: { model.draft.printerName = $0.isEmpty ? nil : $0 })) {
                    Text("PDF files").tag("")
                    ForEach(model.printerNames, id: \.self) { Text($0).tag($0) }
                }
                .fixedSize()
                if (model.draft.printerName == nil) {
                    Text(name(model.draft.pdfFolderPath))
                    Button("Folder…") { model.choosePDFFolder() }
                }
                Spacer()
                Text("Job ends after")
                TextField("", value: $model.draft.idleSeconds, format: .number)
                    .frame(width: 40)
                Text("s idle")
            }
        }
    }
}

private struct SerialLogTab: View {
    let model: SerialViewModel

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack {
                Toggle("Pause", isOn: Binding(get: { model.isLogPaused }, set: { model.setLogPaused($0) }))
                Button("Clear") { model.clearLog() }
                Button("Export…") { model.exportLog() }
                Spacer()
                Text("TX: from the TI · RX: to the TI · last \(SerialViewModel.shownBytes) bytes").foregroundStyle(.secondary)
            }
            ScrollViewReader { proxy in
                ScrollView {
                    LazyVStack(alignment: .leading, spacing: 0) {
                        ForEach(Array(model.logLines.enumerated()), id: \.offset) { i, line in
                            Text(line).font(.system(.body, design: .monospaced)).textSelection(.enabled).id(i)
                        }
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                }
                .onChange(of: model.logLines.count) { _, count in
                    if (count > 0) { proxy.scrollTo(count - 1, anchor: .bottom) }
                }
            }
        }
    }
}

private struct SerialTerminalTab: View {
    let model: SerialViewModel
    @State private var typed = ""

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            ScrollViewReader { proxy in
                ScrollView {
                    Text(model.terminalText)
                        .font(.system(.body, design: .monospaced))
                        .textSelection(.enabled)
                        .frame(maxWidth: .infinity, alignment: .leading)
                    Color.clear.frame(height: 1).id("end")
                }
                .onChange(of: model.terminalText) { _, _ in proxy.scrollTo("end", anchor: .bottom) }
            }
            HStack {
                TextField("Type a line for the TI; Return sends it with CR", text: $typed)
                    .onSubmit {
                        model.send(typed + "\n")
                        typed = ""
                    }
                Button("Send without CR") {
                    model.send(typed)
                    typed = ""
                }
            }
            .disabled(model.port.card == nil)
            Text(model.port.card == nil ? "Shows what the TI sent; the Miniwriter III+'s port only sends."
                 : "Shows what the TI sent; what you type goes to the TI as if from the other end of the line.")
                .font(.caption).foregroundStyle(.secondary)
        }
    }
}

private struct SerialRegistersTab: View {
    let model: SerialViewModel

    var body: some View {
        if model.registerRows.isEmpty {
            Text(model.port.card.map { "Card \($0 + 1) isn't fitted (Settings > Emulator)." } ?? "The Miniwriter III+ isn't inserted.").foregroundStyle(.secondary)
        } else {
            Grid(alignment: .leadingFirstTextBaseline, horizontalSpacing: 16, verticalSpacing: 6) {
                ForEach(model.registerRows) { row in
                    GridRow {
                        Text(row.name).foregroundStyle(.secondary)
                        Text(row.value).monospacedDigit().textSelection(.enabled)
                    }
                }
            }
        }
    }
}

private struct SerialPrinterTab: View {
    let model: SerialViewModel

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack {
                Button("Print Now") { model.printNow() }.disabled(!model.isPrinter)
                Button("Discard Job") { model.discardJob() }.disabled(!model.isPrinter)
                Text(model.printerMessage ?? (model.isPrinter ? "\(model.pages.count) page\(model.pages.count == 1 ? "" : "s") in this job" : "Connect the port to the printer to see its pages."))
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
                    .truncationMode(.middle)
            }
            ScrollView {
                VStack(spacing: 12) {
                    ForEach(Array(model.pages.enumerated()), id: \.offset) { _, page in
                        Image(decorative: page, scale: 1)
                            .resizable()
                            .interpolation(.medium)
                            .aspectRatio(CGFloat(page.width) / CGFloat(page.height), contentMode: .fit)
                            .background(Color.white)
                            .border(Color.gray.opacity(0.5))
                    }
                }
                .frame(maxWidth: .infinity)
            }
        }
    }
}
