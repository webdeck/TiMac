//
//  MDOSView.swift
//  TiMac
//
//  The MDOS Explorer: the Geneve's operating system, its tasks, memory pages, system calls and files.
//  See docs/mdos-explorer.md.
//

import SwiftUI

struct MDOSView: View {
    @Bindable private var model = AppModel.shared.mdosViewModel

    // Each part reads only its own model values, so a refresh re-renders only what changed
    var body: some View {
        ZStack {
            HostingWindowFinder { window in
                if let window = window {
                    AppModel.shared.registerWindow(.mdosExplorer, window.windowNumber)
                }
            }

            VStack(alignment: .leading) {
                HStack {
                    MDOSRunButtons(model: model)
                    MDOSStatusText(model: model)
                    Spacer()
                    MDOSCallLight(model: model)
                }
                ExplorerTabs(selection: $model.selectedTab, tabs: MDOSTab.allCases, title: \.rawValue) { tab in
                    MDOSTabContent(model: model, tab: tab)
                        .padding(12)
                }
            }
            .font(.body.monospaced())
        }
        .padding(20.0)
    }
}


private struct MDOSRunButtons: View {
    let model: MDOSViewModel

    var body: some View {
        if (model.isRunning) {
            Button { model.pause() } label: { RunButtonLabel(isPause: true) }
                .labelStyle(.iconOnly)
        } else {
            Button { model.resume() } label: { RunButtonLabel(isPause: false) }
                .labelStyle(.iconOnly)
        }
        Button("Step Call", systemImage: "forward.end.fill") { model.step() }
            .disabled(model.isRunning || model.status != .running)
            .labelStyle(.iconOnly)
            .help("Step Call: run until a task makes its next system call")
        Button("Step Over", systemImage: "forward.end.alt.fill") { model.stepOver() }
            .disabled(model.isRunning || !model.isAtCall)
            .labelStyle(.iconOnly)
            .help("Step Over: run a system call until it returns to its task. Available at a call; Step Call gets to one")
    }
}


private struct MDOSStatusText: View {
    let model: MDOSViewModel

    var body: some View {
        Text(verbatim: text)
            .lineLimit(1)
            .truncationMode(.tail)
            .textSelection(.enabled)
    }

    private var text: String {
        switch model.status {
        case .noGeneve: return "The MDOS Explorer needs a Geneve 9640 (Settings > Emulator)"
        case .notRunning: return "MDOS isn't running"
        case .running: return "MDOS " + model.version + (model.callText.isEmpty ? "" : "  " + model.callText)
        }
    }
}


private struct MDOSCallLight: View {
    let model: MDOSViewModel

    var body: some View {
        HStack(spacing: 0.0) {
            Text("At Call").bold()
            Image(systemName: model.isAtCall ? "circle.fill" : "circle")
                .foregroundColor(model.isAtCall ? .green : .primary)
        }
        .fixedSize()
        .help("Paused at >0080 in a task's header page, where a system call (XOP) enters MDOS")
    }
}


private struct MDOSTabContent: View {
    let model: MDOSViewModel
    let tab: MDOSTab

    var body: some View {
        switch tab {
        case .tasks: MDOSTasksTab(model: model)
        case .memory: MDOSMemoryTab(model: model)
        case .calls: MDOSCallsTab(model: model)
        case .files: MDOSFilesTab(model: model)
        }
    }
}


// MARK: Tasks

private struct MDOSTasksTab: View {
    @Bindable var model: MDOSViewModel

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            Table(model.tasks, selection: $model.selectedTask) {
                TableColumn("") { Text($0.isCurrent ? "▶" : "").help("The current task") }.width(16)
                TableColumn("Page") { Text(verbatim: ">\(UInt8($0.page).hex())") }.width(44)
                TableColumn("Name") { Text(verbatim: $0.displayName) }.width(90)
                TableColumn("State") { Text(verbatim: "\($0.stateName) (>\($0.state.hex()))") }.width(230)
                TableColumn("Slices") { Text(verbatim: "\($0.slices)") }.width(56)
                TableColumn("Parent") { Text(verbatim: $0.parent == 0 ? "" : ">\(UInt8($0.parent).hex())") }.width(60)
            }
            .font(.body.monospaced())
            .frame(height: 130)
            .contextMenu(forSelectionType: Int.self) { pages in
                if let page = pages.first {
                    Button("Break on Switch to This Task") { model.addTaskBreakpoint(page) }
                }
            }
            if let detail = model.detail {
                MDOSTaskDetailView(model: model, detail: detail, isEditable: !model.isRunning)
            }
        }
    }
}


private struct MDOSTaskDetailView: View {
    let model: MDOSViewModel
    let detail: MDOSTaskDetail
    let isEditable: Bool

    var body: some View {
        let task = detail.task, environment = detail.environment
        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 10) {
                Text(verbatim: "\(task.displayName) (>\(UInt8(task.page).hex()))").bold()
                    .help(task.isCurrent ? "The current task: its registers are the CPU's" : "Swapped out: its registers are the ones MDOS saved")
                field("WP", task.wp) { model.setWP($0) }
                field("PC", task.pc) { model.setPC($0) }
                field("ST", task.st) { model.setST($0) }
                Spacer()
                Text("State").foregroundColor(.gray)
                HexField(value: Binding(get: { task.state }, set: { model.setState($0) }), isEditable: isEditable)
                Text("Slices").foregroundColor(.gray)
                    .help("Video interrupts the task runs for before the next one's turn")
                HexField(value: Binding(get: { task.slices }, set: { model.setSlices($0) }), isEditable: isEditable)
            }
            Grid(alignment: .leading, horizontalSpacing: 10, verticalSpacing: 4) {
                ForEach(0..<2, id: \.self) { row in
                    GridRow {
                        ForEach(0..<8, id: \.self) { column in
                            let i = row * 8 + column
                            HStack(spacing: 4) {
                                Text(verbatim: "R\(i)").foregroundColor(.gray).frame(width: 26, alignment: .trailing)
                                HexField(value: Binding(get: { detail.registers[i] ?? 0 }, set: { model.setRegister(i, $0) }),
                                         isEditable: isEditable && detail.registers[i] != nil)
                            }
                        }
                    }
                }
            }
            Text(verbatim: "Map  " + task.map.enumerated().map { ">\(UInt8($0.offset * 0x20).hex())00:\($0.element.hex())" }.joined(separator: "  "))
                .help("The physical page at each 8K of the task's addresses")
            Text(verbatim: "Handles  " + environment.handles.map { $0.hex() }.joined(separator: " "))
                .help("Where input and output go: 0000 is the keyboard or the screen")
            ScrollView {
                Grid(alignment: .leading, horizontalSpacing: 10, verticalSpacing: 4) {
                    GridRow {
                        Text("Drive").foregroundColor(.gray)
                        Text(verbatim: environment.currentDrive.isEmpty ? "" : environment.currentDrive + ":")
                    }
                    stringRow("Prompt", environment.prompt)
                    stringRow("Path", environment.path)
                    stringRow("Command line", environment.commandLine)
                    ForEach(environment.aliases) { alias in
                        stringRow("\(alias.letter): device", alias.device)
                        if let directory = alias.directory { stringRow("\(alias.letter): directory", directory) }
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
            }
        }
    }

    private func field(_ name: String, _ value: UInt16, _ set: @escaping (UInt16) -> Void) -> some View {
        HStack(spacing: 4) {
            Text(name).foregroundColor(.gray)
            HexField(value: Binding(get: { value }, set: set), isEditable: isEditable)
        }
    }

    private static let stringWidth: CGFloat = 640
    private static let stringHeight: CGFloat = 22

    @ViewBuilder
    private func stringRow(_ name: String, _ string: MDOSReader.NodeString?) -> some View {
        GridRow {
            Text(name).foregroundColor(.gray)
            if let string, isEditable, !string.offsets.isEmpty {
                CommitTextField(text: string.text) { model.setString(string, $0) }
                    .frame(width: Self.stringWidth, height: Self.stringHeight)
                    .help("Same length only: \(string.offsets.count) characters")
            } else {
                HiddenTextFieldSizer(width: Self.stringWidth)
                    .frame(height: Self.stringHeight)
                    .overlay(alignment: .leading) {
                        Text(verbatim: string?.text ?? "")
                            .lineLimit(1)
                            .truncationMode(.tail)
                            .padding(.leading, 6)   // line up with the field's text inset
                    }
            }
        }
    }
}


// MARK: Memory

private struct MDOSMemoryTab: View {
    let model: MDOSViewModel
    @Environment(\.openWindow) private var openWindow

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text(verbatim: model.pageCounts.isEmpty ? " " : model.pageCounts)
            Grid(horizontalSpacing: 2, verticalSpacing: 2) {
                ForEach(0..<16, id: \.self) { row in
                    GridRow {
                        Text(verbatim: ">\(UInt8(row * 16).hex())").foregroundColor(.gray)
                        ForEach(0..<16, id: \.self) { column in
                            cell(row * 16 + column)
                        }
                    }
                }
            }
            HStack(spacing: 12) {
                ForEach(MDOSPage.Kind.allCases, id: \.self) { kind in
                    HStack(spacing: 4) {
                        RoundedRectangle(cornerRadius: 2).fill(Self.color(kind)).frame(width: 10, height: 10)
                        Text(kind.rawValue).font(.caption)
                    }
                    .fixedSize()
                }
            }
            HStack {
                Text(verbatim: "Page >\(UInt8(model.selectedPage).hex()): "
                     + (model.selectedPage < model.pages.count ? model.pages[model.selectedPage].text : ""))
                Spacer()
                Button("Show in Memory Explorer") {
                    openWindow(id: AppWindowId.memoryExplorer.rawValue)
                    AppModel.shared.cpuMemoryViewModel.showCardPage("Geneve", model.selectedPage)
                }
                .disabled(model.pages.isEmpty)
            }
        }
    }

    private func cell(_ page: Int) -> some View {
        let shown = page < model.pages.count ? model.pages[page] : nil
        let isSelected = page == model.selectedPage
        return Button { model.selectedPage = page } label: {
            Text(verbatim: UInt8(page).hex())
                .font(.caption.monospaced())
                .frame(width: 46, height: 25)
                .background(Self.color(shown?.kind ?? .none), in: RoundedRectangle(cornerRadius: 3))
                .overlay { RoundedRectangle(cornerRadius: 3).stroke(isSelected ? Color.primary : .clear, lineWidth: 2) }
        }
        .buttonStyle(.plain)
        .help(shown.map { "Page >\(UInt8(page).hex()): \($0.text)" } ?? "")
        .accessibilityLabel("Page \(UInt8(page).hex()), \(shown?.text ?? "unknown")")
    }

    private static func color(_ kind: MDOSPage.Kind) -> Color {
        switch kind {
        case .freeFast: return .green.opacity(0.55)
        case .freeSlow: return .green.opacity(0.25)
        case .task: return .blue.opacity(0.5)
        case .shared: return .purple.opacity(0.5)
        case .system: return .orange.opacity(0.5)
        case .ramDisk: return .teal.opacity(0.5)
        case .spooler: return .pink.opacity(0.5)
        case .other: return .gray.opacity(0.35)
        case .none: return .gray.opacity(0.1)
        }
    }
}


// MARK: Calls

private struct MDOSCallsTab: View {
    @Bindable var model: MDOSViewModel

    var body: some View {
        let shown = model.shownEntries
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 12) {
                if model.isRecording {
                    Button("Stop", systemImage: "stop.fill") { model.stopRecording() }
                } else {
                    Button("Record", systemImage: "record.circle") { model.startRecording() }
                }
                Button("Clear") { model.clearLog() }
                Toggle("Hide keyboard polling", isOn: $model.hideKeyboard)
                    .fixedSize()
                    .disabled(model.isRecording)
                Spacer()
                Text(model.logTotal > shown.count ? "\(shown.count) of \(model.logTotal)" : "\(shown.count)")
                    .fixedSize()
                    .foregroundStyle(.secondary)
            }
            HStack(spacing: 12) {
                Picker("Task:", selection: $model.taskFilter) {
                    Text("All").tag(Int?.none)
                    ForEach(taskChoices, id: \.page) { task in
                        Text(verbatim: "\(task.name) (>\(UInt8(task.page).hex()))").tag(Int?.some(task.page))
                    }
                }
                .fixedSize()
                Picker("Library:", selection: $model.libraryFilter) {
                    Text("All").tag(UInt8?.none)
                    ForEach(MDOSCall.libraryNames.sorted { $0.key < $1.key }, id: \.key) { library, name in
                        Text(verbatim: name).tag(UInt8?.some(UInt8(library)))
                    }
                }
                .fixedSize()
            }
            Table(shown) {
                TableColumn("#") { Text(verbatim: "\($0.sequence)") }.width(56)
                TableColumn("Task") { Text(verbatim: $0.taskName) }.width(74)
                TableColumn("PC") { Text(verbatim: ">\($0.pc.hex())") }.width(48)
                TableColumn("Call") { Text(verbatim: $0.call.name) }.width(200)
                TableColumn("Arguments") { Text(verbatim: $0.call.arguments).help($0.call.arguments) }
                TableColumn("Result") { entry in
                    Text(verbatim: entry.result ?? "…").foregroundStyle(entry.isError ? .red : .primary)
                        .help(entry.result ?? "Hasn't returned")
                }.width(150)
            }
            .font(.body.monospaced())
            .contextMenu(forSelectionType: Int.self) { ids in
                if let id = ids.first, let entry = model.entries.first(where: { $0.id == id }) {
                    Button("Break on \(entry.call.name)") { model.addCallBreakpoint(UInt32(entry.call.code)) }
                    Button("Break on Any \(MDOSCall.libraryNames[Int(entry.call.library)] ?? "Library \(entry.call.library)") Call") {
                        let first = UInt32(entry.call.library) << 8
                        model.addCallBreakpoint(first, through: first | 0xff)
                    }
                }
            }
        }
    }

    /// The tasks that run and those in the log, whose pages can have been another's before
    private var taskChoices: [(page: Int, name: String)] {
        var names = Dictionary(model.entries.map { ($0.task, $0.taskName) }, uniquingKeysWith: { _, last in last })
        for task in model.tasks { names[task.page] = task.displayName }
        if let page = model.taskFilter, names[page] == nil { names[page] = "Ended" }
        return names.sorted { $0.key < $1.key }.map { ($0.key, $0.value) }
    }
}


// MARK: Files

private struct MDOSFilesTab: View {
    let model: MDOSViewModel

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text("Open files").bold()
                .help("From the calls tasks made since the console started, or since the saved state")
            Table(model.openFiles) {
                TableColumn("Task") { Text(verbatim: "\($0.taskName) (>\(UInt8($0.task).hex()))") }.width(120)
                TableColumn("Name") { Text(verbatim: $0.name).help($0.name) }
                TableColumn("Mode") { Text(verbatim: $0.mode) }.width(56)
                TableColumn("Format") { Text(verbatim: $0.format) }.width(96)
                TableColumn("Record") { Text(verbatim: "\($0.record)") }.width(60)
                TableColumn("Reads") { Text(verbatim: "\($0.reads)") }.width(52)
                TableColumn("Writes") { Text(verbatim: "\($0.writes)") }.width(60)
                TableColumn("Error") { Text(verbatim: $0.error == 0 ? "" : ">\($0.error.hex())") }.width(52)
            }
            .font(.body.monospaced())
            .frame(height: 170)
            HStack(alignment: .top, spacing: 30) {
                VStack(alignment: .leading, spacing: 4) {
                    Text("Drives").bold().help("What REMAP has set each drive to")
                    ForEach(model.drives) { drive in
                        Text(verbatim: "\(drive.name)  \(drive.deviceName)")
                    }
                }
                VStack(alignment: .leading, spacing: 4) {
                    Text("Hard disks and TIPI").bold()
                        .help("The HFDC, SCSI card and TIPI MDOS found when it started, and what SCSMAP has set each SCS drive to")
                    ForEach(model.hardDisks) { disk in
                        Text(verbatim: "\(disk.name)  \(disk.deviceName)")
                    }
                }
                VStack(alignment: .leading, spacing: 4) {
                    Text("Floppy drives").bold()
                    ForEach(model.floppies) { floppy in
                        Text(verbatim: "\(floppy.number)  " + (floppy.track == 0xff ? "track unknown" : "track \(floppy.track)")
                             + " of \(floppy.tracks), step rate \(floppy.stepRate)")
                    }
                    Text("RAM disk").bold().padding(.top, 8)
                    Text(verbatim: model.ramDisk.map { "\($0.name)  \($0.sectors) sectors, \($0.pages.count) pages" } ?? "None")
                }
            }
            Text("Spoolers").bold().padding(.top, 4)
            Grid(alignment: .leading, horizontalSpacing: 24, verticalSpacing: 2) {
                ForEach(0..<((model.spoolers.count + 1) / 2), id: \.self) { row in
                    GridRow {
                        ForEach(model.spoolers[(row * 2)..<min(row * 2 + 2, model.spoolers.count)]) { spooler in
                            Text(verbatim: "\(spooler.name)  \(spooler.queued) of \(spooler.size) bytes")
                        }
                    }
                }
            }
        }
    }
}
